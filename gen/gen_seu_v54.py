#!/usr/bin/env python3
"""Writes sim/seu_sites_v54.vh: a task that flips bit number k of v5.4, for every flip-flop of the chip, and another one
that takes over the clock of part number p, for each of its 20 parts.

The list comes from the `reg` declarations of the modules. With --check the total is compared with the flip-flops
that Yosys finds, to make sure that the campaign leaves none out.
"""
import argparse
import json
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RTL = ROOT / "rtl"
TOP = "radlink_soc_v54_top"
FILES = [
    "tmr_maj_v51.v", "ecc_secded_14_9_v5.v", "clk_root_v53.v", "io_sync_v54.v", "spi_slave_v54.v", "crc16_ccitt_v52.v",
    "fifo_ctrl_v54.v", "ecc_mem_v53.v", "asm_framer_v52.v", "scrambler_v52.v", "conv_encoder_v52.v", "telemetry_v52.v",
    "radlink_lane_v54.v", "radlink_soc_v54_top.v",
]
# (module, file, path inside the lane)
BLOCKS = [
    ("io_filter_v54", "io_sync_v54.v", "u_filter."), ("spi_slave_core_v54", "spi_slave_v54.v", "u_spi."),
    ("crc16_ccitt_core_v52", "crc16_ccitt_v52.v", "u_crc."), ("fifo_ctrl_v54", "fifo_ctrl_v54.v", "u_fifo."),
    ("asm_framer_core_v52", "asm_framer_v52.v", "u_framer."), ("radlink_lane_v54", "radlink_lane_v54.v", ""),
    ("scrambler_core_v52", "scrambler_v52.v", "u_scrambler."), ("conv_encoder_core_v52", "conv_encoder_v52.v", "u_conv."),
    ("telemetry_core_v52", "telemetry_v52.v", "u_telem."),
]
LANES = ["u_lane_a", "gen_tmr.u_lane_b", "gen_tmr.u_lane_c"]
SAMPLERS = ["u_smp_a", "gen_tmr.u_smp_b", "gen_tmr.u_smp_c"]
COLUMNS = [f"u_mem.gen_col[{b}].u_col" for b in range(14)]
PARTS = LANES + SAMPLERS + COLUMNS


def regs_of(module, fname):
    """[(name, bits)] of every `reg` of a module. The width can be a number or an expression with its parameters."""
    body = re.search(rf"\bmodule {module}\b.*?\bendmodule\b", (RTL / fname).read_text(encoding="utf-8"), re.S)[0]
    body = re.sub(r"//[^\n]*", "", re.sub(r"\bfunction\b.*?\bendfunction\b", "", body, flags=re.S))
    par = {k: int(v) for k, v in re.findall(r"\bparameter\s+(?:integer\s+)?(\w+)\s*=\s*(\d+)", body)}
    found = list(re.finditer(r"\breg\s*(?:\[([^\]:]+):0\])?\s*(\w+(?:\s*,\s*\w+)*)\s*[;,\n)]", body))
    assert len(found) == len(re.findall(r"\breg\b", body)), f"a register of {module} is written in a way that this program does not read"
    return [
        (n.strip(), eval(m[1] or "0", {"__builtins__": {}}, par) + 1) for m in found for n in m[2].split(",") if n.strip() != "reg"
    ]


def sites():
    """(name, bit, kind). kind 0: register of a lane, 1: sampler, 2: memory."""
    s = [(f"{l}.{path}{n}", b if w > 1 else None, 0)
         for mod, f, path in BLOCKS for n, w in regs_of(mod, f) for l in LANES for b in range(w)]
    s += [(f"{p}.{n}", b if w > 1 else None, 1) for n, w in regs_of("sampler_v54", "io_sync_v54.v") for p in SAMPLERS for b in range(w)]
    return s + [(f"{c}.mem", a, 2) for a in range(16) for c in COLUMNS]


def yosys_ffs():
    with tempfile.TemporaryDirectory() as d:
        out = Path(d) / "n.json"
        subprocess.run(["yosys", "-q", "-p", f"read_verilog {' '.join((RTL / f).as_posix() for f in FILES)}; hierarchy -top {TOP}; "
                        "proc; memory; setattr -mod -unset keep_hierarchy *; setattr -unset keep_hierarchy */c:*; "
                        f"flatten; opt_clean; write_json {out.as_posix()}"], check=True)
        top = next(v for k, v in json.loads(out.read_text())["modules"].items() if TOP in k)
        return len({b for c in top["cells"].values() if "dff" in c["type"] for b in c["connections"]["Q"] if isinstance(b, int)})


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="compare the total with Yosys")
    a = ap.parse_args()
    s = sites()
    first = [next(i for i, x in enumerate(s) if x[2] == k) for k in range(3)]
    ref = [f"dut.{n}" + ("" if b is None else f"[{b}]") for n, b, _ in s]
    lines = [
        "// Written by gen/gen_seu_v54.py. Do not edit by hand.",
        f"localparam integer N_SITES = {len(s)}, N_PARTS = {len(PARTS)};",
        "// 0: register of a lane, 1: sampler, 2: memory",
        f"function integer site_kind(input integer k); site_kind = k < {first[1]} ? 0 : k < {first[2]} ? 1 : 2; endfunction",
        "task flip(input integer k);", "    case (k)", *(f"        {i}: {r} = ~{r};" for i, r in enumerate(ref)),
        "        default: ;", "    endcase", "endtask",
        "// The clock of a part stops being the clock: it is what the bench says",
        "reg bad_ck = 0;",
        "task take_clock(input integer p);", "    case (p)", *(f"        {i}: force dut.{p}.u_ck.y = bad_ck;" for i, p in enumerate(PARTS)),
        "        default: ;", "    endcase", "endtask",
        "task give_clock(input integer p);", "    case (p)", *(f"        {i}: release dut.{p}.u_ck.y;" for i, p in enumerate(PARTS)),
        "        default: ;", "    endcase", "endtask", "",
    ]
    (ROOT / "sim" / "seu_sites_v54.vh").write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print(f"{len(s)} flip-flops in the campaign, {len(PARTS)} parts")
    if a.check:
        n = yosys_ffs()
        print(f"{n} flip-flops according to Yosys ->", "same" if n == len(s) else "DIFFERENT")
        raise SystemExit(n != len(s))


if __name__ == "__main__":
    main()
