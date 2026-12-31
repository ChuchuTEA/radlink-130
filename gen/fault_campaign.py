#!/usr/bin/env python3
"""Fault campaign on the routed netlist of RadLink-130: 512 chips at once, in C.

Each simulated chip gets one fault, in a random cycle of a frame, and its pins are compared with those of a healthy chip:
  gate            the output of a gate is inverted during one clock edge (a pulse, SET)
  register        a flip-flop changes its value (an upset, SEU)
  clock_extra     a buffer of the clock tree gives one edge too many: its flip-flops load too early
  clock_missing   a buffer of the clock tree misses one edge: its flip-flops do not load
For each cell it counts the frames that change (frame_corrupted), those that the chip itself reports as damaged (reported, command 0x11, since v5.2),
and the faults that raise seu_detected (noticed).
There are no delays. A real pulse is shorter and often is not stored, so this is the worst case. The healthy chip is compared
with a CCSDS encoder written apart (`symbols`) in every batch.

    python gen/fault_campaign.py                                            v5.4, less than an hour
    python gen/fault_campaign.py <netlist.v[.gz]> <tt.lib> <top> <folder>   another one [--moments 200] [--kind gate,register]

Writes <kind>.csv.gz, one line per cell, and summary.json. Needs yosys, gcc and numpy, and PDK_ROOT if no library is given.
"""

import argparse
import csv
import ctypes
import gzip
import io
import json
import os
import re
import subprocess
import sys
import tempfile
from functools import reduce
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import lanecheck as lc

KINDS = {"gate": 0, "register": 1, "clock_extra": 2, "clock_missing": 3}
INPUTS = ["rst_n", "tx_en", "spi_cs_n", "spi_sck", "spi_mosi"]
COLUMNS = ["cell", "type", "net", "lane", "faults", "frame_corrupted", "next_frame_corrupted", "reported", "noticed"]
ONES = np.uint64(0xFFFFFFFFFFFFFFFF)

parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ROOT = Path(__file__).resolve().parents[1]
PARTS = [r"u_(smp_[abc])\b", r"gen_(col\[\d+\])"]  # since v5.3, besides the lanes
parser.add_argument("netlist", nargs="?", default=ROOT / "pnr/resultados/v5.4.nl.v.gz")
parser.add_argument("liberty", nargs="?", default=Path(os.environ.get("PDK_ROOT", ".")) / "sky130A/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib")
parser.add_argument("top", nargs="?", default="radlink_soc_v54_top")
parser.add_argument("output", nargs="?", default="faults")
parser.add_argument("--moments", type=int, help="faults per cell. Without it, the ones of the published tables: 200 pulses in each gate, and 1000 of the others")
parser.add_argument("--kind", default=",".join(KINDS))
parser.add_argument("--seed", type=int, default=1)
parser.add_argument("--only", default="", help="only the cells whose name matches this expression")
parser.add_argument("--lane", default=r"u_(?:lane|pipe)_([abc])\b")
parser.add_argument("--part", action="append", default=[], help="the other parts of the chip, as in lanecheck")
args = parser.parse_args()
VERSION = int(re.search(r"v(\d+)", args.top)[1])
args.part = args.part or (PARTS if VERSION >= 53 else [])

tmp, out, source = Path(tempfile.mkdtemp()), Path(args.output), Path(args.netlist)
out.mkdir(parents=True, exist_ok=True)
if source.suffix == ".gz":
    (tmp / "n.v").write_bytes(gzip.decompress(source.read_bytes()))
    source = tmp / "n.v"
(tmp / "w").mkdir()
nl = lc.Netlist([source], [args.liberty], args.top, args.lane, tmp / "w", parts=args.part)

# ---- Clock tree: which flip-flops hang from each buffer ----
clock = {}
for f in nl.ff:
    t, con, _ = nl.cells[f]
    ff = next(c for c in nl.lib_json[t]["cells"].values() if "DFF" in c["type"])
    net = con[next(p for p, d in nl.lib_json[t]["ports"].items() if d["bits"][0] == ff["connections"]["C"][0])]
    while net in nl.drv:
        clock.setdefault(nl.drv[net], []).append(f)
        net = nl.through(nl.drv[net])[0]

# ---- The netlist in C: one 512-bit word per net ----
OPS = {
    "$_NOT_": "~{A}",
    "$_BUF_": "{A}",
    "$_AND_": "({A}&{B})",
    "$_OR_": "({A}|{B})",
    "$_XOR_": "({A}^{B})",
    "$_XNOR_": "~({A}^{B})",
    "$_NAND_": "~({A}&{B})",
    "$_NOR_": "~({A}|{B})",
    "$_ANDNOT_": "({A}&~{B})",
    "$_ORNOT_": "({A}|~{B})",
    "$_MUX_": "(({A}&~{S})|({B}&{S}))",
}
number = {}


def word(b):
    """The C variable of net b."""
    return (
        {"0": "ZERO", "1": "ONE", "x": "ZERO"}[b] if b in ("0", "1", "x") else f"v[{number.setdefault(b, len(number))}]"
    )


def expression(m, b, con, own={}):
    """The value of net b, inside cell type m, as a function of its pins. own: what the cell itself keeps, for a register with an enable pin."""
    if b in own:
        return own[b]
    for p, d in m["ports"].items():
        if d["direction"] == "input" and d["bits"][0] == b:
            return word(con[p])
    if b in ("0", "1"):
        return word(b)
    c = next(c for c in m["cells"].values() if b in c["connections"].get("Y", ()))
    return OPS[c["type"]].format(**{p: expression(m, v[0], con, own) for p, v in c["connections"].items() if p != "Y"})


index = {f: i for i, f in enumerate(nl.ff)}
gates, code, needs, load = [], {}, {}, []
for n, (t, con, outputs) in nl.cells.items():
    m = nl.lib_json[t]
    if n in clock:
        continue
    if n in index:
        i, ff = index[n], next(c for c in m["cells"].values() if "DFF" in c["type"])
        assert ff["type"] == "$_DFF_P_", (n, ff["type"])
        load.append(
            f"d = {expression(m, ff['connections']['D'][0], con, {ff['connections']['Q'][0]: f'q[{i}]'})}; q[{i}] = (d & en[{i}]) | (q[{i}] & ~en[{i}]);"
        )
        for p in outputs:
            sign = "" if m["ports"][p]["bits"][0] == ff["connections"]["Q"][0] else "~"
            code[con[p]], needs[con[p]] = f"{word(con[p])} = {sign}q[{i}];", []
        continue
    for p in outputs:
        code[con[p]] = f"{word(con[p])} = {expression(m, m['ports'][p]['bits'][0], con)} ^ f[{len(gates)}];"
        needs[con[p]] = [b for q, b in con.items() if q not in outputs]
        gates.append((n, t.split("__")[-1], nl.nets[con[p]][0]))

order, seen = [], set()  # each net after the ones it needs
for root in code:
    stack = [(root, False)]
    while stack:
        b, done = stack.pop()
        if done:
            order.append(b)
        elif b not in seen:
            seen.add(b)
            stack.append((b, True))
            stack += [(x, False) for x in needs[b] if x in code and x not in seen]

pin = lambda p: word(nl.ports[p]["bits"][0])
set_inputs = " ".join(f"{pin(p)} = (e >> {i} & 1) ? ONE : ZERO;" for i, p in enumerate(INPUTS))
pieces = lambda lines: [lines[i : i + 600] for i in range(0, len(lines), 600)]
function = (
    lambda name, i, lines: f"static __attribute__((noinline)) void {name}{i}(void) {{ V d; (void)d;\n"
    + "\n".join(lines)
    + "\n}\n"
)
logic, loads = pieces([code[b] for b in order]), pieces(load)
(tmp / "sim.c").write_text(f"""#include <stdint.h>
#include <string.h>
#include <stdlib.h>
typedef uint64_t V __attribute__((vector_size(64), aligned(64)));
#define NF {len(index)}
static V v[{len(number) + 1}], q[NF], en[NF], f[{len(gates)}], ONE; static const V ZERO = {{0}};
{"".join(function("g", i, x) for i, x in enumerate(logic))}{"".join(function("d", i, x) for i, x in enumerate(loads))}
static void eval(uint32_t e) {{ {set_inputs} {' '.join(f'g{i}();' for i in range(len(logic)))} }}
static void edge(void) {{ {' '.join(f'd{i}();' for i in range(len(loads)))} }}
static inline void flip(V *x, int l) {{ ((uint64_t *)x)[l >> 6] ^= 1ull << (l & 63); }}

/* n cycles with inputs e[]. Chip l (1 to 511) gets a fault of kind[l] on cell site[l] in cycle when[l]; chip 0 is healthy.
   first/list: flip-flops of each clock buffer. pins: valid, c1, c2, miso and seu_detected of every cycle. */
void run(int n, const uint32_t *e, const int32_t *kind, const int32_t *site, const int32_t *when, const int32_t *first, const int32_t *list, const uint64_t *q0, V *pins) {{
  memset(&ONE, 255, sizeof ONE); memset(v, 0, sizeof v); memset(f, 0, sizeof f);
  for (int i = 0; i < NF; i++) {{ q[i] = q0[i] ? ONE : ZERO; en[i] = ONE; }}
  int *next = malloc(sizeof(int) * 512), *head = malloc(sizeof(int) * (n + 1));
  for (int c = 0; c <= n; c++) head[c] = -1;
  for (int l = 1; l < 512; l++) if (kind[l] >= 0) {{ next[l] = head[when[l]]; head[when[l]] = l; }}
  #define FAULTS for (int l = head[c]; l >= 0; l = next[l])
  #define CLOCKED for (int k = first[site[l]]; k < first[site[l] + 1]; k++)
  for (int c = 0; c < n; c++) {{
    int extra = 0;
    FAULTS {{ if (kind[l] == 0) flip(&f[site[l]], l); if (kind[l] == 1) flip(&q[site[l]], l); extra |= kind[l] == 2; }}
    eval(e[c]);
    if (extra) {{                                          /* one more edge, with the data of this cycle already there */
      memset(en, 0, sizeof en); FAULTS if (kind[l] == 2) CLOCKED flip(&en[list[k]], l);
      edge(); for (int i = 0; i < NF; i++) en[i] = ONE; eval(e[c]);
    }}
    V *s = pins + 5 * c; s[0] = {pin('tx_valid')}; s[1] = {pin('tx_c1')}; s[2] = {pin('tx_c2')}; s[3] = {pin('spi_miso')}; s[4] = {pin('seu_detected')};
    FAULTS if (kind[l] == 3) CLOCKED flip(&en[list[k]], l);
    edge();
    FAULTS {{ if (kind[l] == 0) flip(&f[site[l]], l); if (kind[l] == 3) CLOCKED flip(&en[list[k]], l); }}
  }}
  free(next); free(head);
}}
""")
subprocess.run(
    ["gcc", "-O1", "-march=native", "-shared", "-fPIC", "-Wno-psabi", "-o", str(tmp / "sim.so"), str(tmp / "sim.c")],
    check=True,
)
sim = ctypes.CDLL(str(tmp / "sim.so"))
pointer = lambda x: x.ctypes.data_as(ctypes.c_void_p)

# ---- The reference, and a host that talks SPI. Both are written apart from the Verilog test bench ----
PN = bytes.fromhex(
    "FF480EC09A0D70BC8E2C93ADA7B746CE5A977DCC32A2BF3E0A10F18894CDEAB1FE901D81341AE1791C59275B4F6E8D9CB52EFB9865457E7C1421E311299BD563"
)


def crc16(data):
    c = 0xFFFF
    for x in data:
        for i in range(7, -1, -1):
            c = (c << 1 ^ (0x1021 if (c >> 15 ^ x >> i) & 1 else 0)) & 0xFFFF
    return c


def symbols(data, state=0):
    """CCSDS: sync marker, data and CRC through the scrambler, convolutional encoder K=7. Returns the symbol pairs and the final state."""
    c, pairs = crc16(data), []
    for x in [0x1A, 0xCF, 0xFC, 0x1D] + [x ^ PN[i % 64] for i, x in enumerate([*data, c >> 8, c & 255])]:
        for i in range(7, -1, -1):
            state = (x >> i & 1) << 6 | state >> 1
            pairs.append((bin(state & 0o171).count("1") & 1, 1 ^ bin(state & 0o133).count("1") & 1))
    return pairs, state


class Host:
    """The value of every input pin in every cycle."""

    HALF, READ = 5, 7 if VERSION >= 54 else 5  # clock cycles in half a period of SCK, to write and to read

    def __init__(self):
        self.cycles, self.samples = [], []
        self.pin = dict(rst_n=0, tx_en=0, spi_cs_n=1, spi_sck=0, spi_mosi=0)

    def wait(self, n):
        self.cycles += [sum(self.pin[p] << i for i, p in enumerate(INPUTS))] * n

    def command(self, data, read=None):
        """Sends the bytes. `read`: number of the byte during which MISO is sampled."""
        self.pin["spi_cs_n"], half = 0, self.HALF if read is None else self.READ
        self.wait(5)
        for k, b in enumerate(data):
            for i in range(7, -1, -1):
                self.pin["spi_mosi"] = b >> i & 1
                self.wait(half)
                if k == read:
                    self.samples.append(len(self.cycles) - 1)
                self.pin["spi_sck"] = 1
                self.wait(half)
                self.pin["spi_sck"] = 0
        self.wait(5)
        self.pin["spi_cs_n"] = 1
        self.wait(6)

    def frame(self, data):
        """Loads a frame with the output off, and then sends it. At one symbol per cycle, SPI cannot keep up: loaded on the fly, the frame would be cut,
        and the chip would report it as damaged with no fault at all."""
        self.pin["tx_en"] = 0
        self.command([0x81 if VERSION >= 54 else 0x01, *data])
        self.command([0x0A])
        self.pin["tx_en"] = 1
        self.wait(900)


# ---- The campaign ----
CAN_REPORT = VERSION >= 52  # command 0x11, damaged frames, exists since v5.2
buffers = sorted(clock)
first = np.array([0, *np.cumsum([len(clock[b]) for b in buffers])], np.int32)
members = np.array([index[x] for b in buffers for x in clock[b]], np.int32)
everyone = lambda x: np.where(x[:, :1] & 1, ONES, np.uint64(0))  # the bit of the healthy chip, copied to the 512
chips = lambda row: np.unpackbits(row.view(np.uint8), bitorder="little").astype(bool)
any_cycle = lambda x: chips(np.bitwise_or.reduce(x, 0))
summary = {}
for kind in args.kind.split(","):
    rng = np.random.default_rng(args.seed)  # each kind on its own, so that it gives the same alone or with the others
    moments = args.moments or (200 if kind == "gate" else 1000)
    if kind == "gate":
        sites = gates
    elif kind == "register":
        sites = [(x, nl.cells[x][0].split("__")[-1], nl.nets[nl.q(x)][0]) for x in nl.ff]
    else:
        sites = [(b, nl.cells[b][0].split("__")[-1], f"{len(clock[b])} flip-flops") for b in buffers]
    chosen = np.array([i for i, x in enumerate(sites) if re.search(args.only, x[0])])
    count = np.zeros((len(sites), 5), np.int64)
    todo = np.concatenate([chosen[rng.permutation(len(chosen))] for _ in range(moments)])
    for k in range(0, len(todo), 511):
        batch, host = todo[k : k + 511], Host()
        host.wait(int(rng.integers(10, 20)))
        host.pin["rst_n"] = 1
        host.wait(8)
        one, two = rng.bytes(5), rng.bytes(5)
        start = len(host.cycles)
        host.frame(one)
        end = len(host.cycles)
        if CAN_REPORT:
            host.command([0x11, 0], read=1)
        second = len(host.cycles)
        host.frame(two)
        e = np.array(host.cycles, np.uint32)
        fault, site, when = np.full(512, -1, np.int32), np.zeros(512, np.int32), np.zeros(512, np.int32)
        memory = np.zeros(len(e) * 40 + 8, np.uint64)
        shift = (-memory.ctypes.data % 64) // 8
        pins = memory[shift : shift + len(e) * 40]
        state = rng.integers(0, 2, len(index)).astype(np.uint64)

        def run():
            sim.run(len(e), *map(pointer, (e, fault, site, when, first, members, state, pins)))
            return pins.reshape(len(e), 5, 8)

        if k == 0:  # how long a frame lasts
            length = max(np.nonzero(run()[:end, 0, 0] & 1)[0]) + 1 - start
        fault[1 : 1 + len(batch)], site[1 : 1 + len(batch)] = KINDS[kind], batch
        when[1 : 1 + len(batch)] = rng.integers(start, start + length, len(batch))
        s = run()
        healthy = [(int(x[1, 0] & 1), int(x[2, 0] & 1)) for x in s[start:] if x[0, 0] & 1]
        frame, last = symbols(one)
        assert healthy == frame + symbols(two, last)[0], "the healthy chip does not match the reference"
        valid = everyone(s[:, 0])
        wrong = (s[:, 0] ^ valid) | valid & ((s[:, 1] ^ everyone(s[:, 1])) | (s[:, 2] ^ everyone(s[:, 2])))
        clean = second + np.nonzero(s[second:, 0, 0] & 1)[0][6]  # six symbols still depend on the frame before
        corrupted = any_cycle(wrong[start:end])
        reported = any_cycle(s[host.samples[:4], 3]) if CAN_REPORT else np.zeros(512, bool)
        assert not (reported[0] or corrupted[0]), "the healthy chip reports a damaged frame"
        for j, hit in enumerate(
            (np.ones(512, bool), corrupted, any_cycle(wrong[clean:]), corrupted & reported, any_cycle(s[start:end, 4]))
        ):
            np.add.at(count[:, j], batch, hit[1 : 1 + len(batch)])
    text = io.StringIO()
    table = csv.writer(text, lineterminator="\n")
    table.writerow(COLUMNS)
    table.writerows([*sites[i], nl.lane_of.get(sites[i][0], "-"), *count[i]] for i in chosen)
    (out / f"{kind}.csv.gz").write_bytes(gzip.compress(text.getvalue().encode(), mtime=0))
    total = dict(zip(COLUMNS[4:], map(int, count.sum(0))))
    summary[kind] = {"cells": len(chosen), **total, "cells_that_corrupt": int((count[:, 1] > 0).sum())}
    print(kind, summary[kind], flush=True)
summary["cycles_per_frame"] = int(length)
(out / "summary.json").write_text(json.dumps(summary, indent=1) + "\n")
