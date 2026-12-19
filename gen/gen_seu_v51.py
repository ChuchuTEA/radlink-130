#!/usr/bin/env python3
"""Genera sim/seu_sites_v51.vh: una tarea que invierte el bit numero k de la v5.1, para cada flip-flop del chip.

La lista sale de los `reg` de los modulos que van dentro de las ramas. Con --check se compara el total
contra los flip-flops que encuentra Yosys, para asegurar que no quede ninguno afuera de la campana.
"""
import argparse
import json
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RTL = ROOT / "rtl"
FILES = [
    "tmr_maj_v51.v", "io_sync_v51.v", "ecc_secded_14_9_v5.v", "frame_fifo_ecc_v51.v",
    "crc16_ccitt_v51_tmr.v", "asm_framer_v51_tmr.v", "scrambler_v51_tmr.v",
    "conv_encoder_v51_tmr.v", "radlink_top_v51.v", "spi_slave_v51_tmr.v",
    "telemetry_v51_tmr.v", "radlink_soc_v51_top.v",
]
# (modulo, archivo, camino con {l} = rama)
LANES = [
    ("io_sync_lane_v51", "io_sync_v51.v", "u_sync.gen_tmr.u_lane_{l}"),
    ("spi_slave_core_v51", "spi_slave_v51_tmr.v", "u_spi.gen_tmr.u_lane_{l}"),
    ("crc16_ccitt_core_v51", "crc16_ccitt_v51_tmr.v", "u_crc.gen_tmr.u_lane_{l}"),
    ("fifo_ctrl_core_v51", "frame_fifo_ecc_v51.v", "u_fifo.gen_ctrl_tmr.u_lane_{l}"),
    ("asm_framer_core_v51", "asm_framer_v51_tmr.v", "u_tx.u_framer.gen_tmr.u_lane_{l}"),
    ("bit_pipe_v51", "radlink_top_v51.v", "u_tx.gen_pipe_tmr.u_pipe_{l}"),
    ("scrambler_core_v51", "scrambler_v51_tmr.v", "u_tx.u_scrambler.gen_tmr.u_lane_{l}"),
    ("conv_encoder_core_v51", "conv_encoder_v51_tmr.v", "u_tx.u_conv.gen_tmr.u_lane_{l}"),
    ("telemetry_core_v51", "telemetry_v51_tmr.v", "u_telem.gen_tmr.u_lane_{l}"),
]
COMB = {"next_mem_cnt"}                       # reg usados como logica combinacional
SYNC = {"sync_1", "sync_2", "en_sync", "rst_sync", "rst_q"}   # sincronizadores: se votan, no se cuentan


def regs_of(module: str, fname: str):
    src = (RTL / fname).read_text(encoding="utf-8")
    body = re.search(rf"\bmodule {module}\b.*?\bendmodule\b", src, re.S).group(0)
    body = re.sub(r"\bfunction\b.*?\bendfunction\b", "", body, flags=re.S)
    out = []
    for m in re.finditer(r"\breg\s*(?:\[(\d+):0\])?\s*(\w+)\s*[;,\n)]", body):
        if m.group(2) not in COMB:
            out.append((m.group(2), int(m.group(1) or 0) + 1))
    return out


def sites():
    s = []
    for mod, f, path in LANES:
        for name, w in regs_of(mod, f):
            for lane in "abc":
                for b in range(w):
                    kind = 1 if name in SYNC else 0
                    s.append((f"{path.format(l=lane)}.{name}", b if w > 1 else None, kind))
    for a in range(16):
        s += [(f"u_fifo.mem[{a}]", b, 2) for b in range(14)]
    s += [("u_fifo.s1_code_fixed", b, 3) for b in range(14)]
    return s


def yosys_ffs() -> int:
    with tempfile.TemporaryDirectory() as d:
        out = Path(d) / "n.json"
        cmd = (f"read_verilog {' '.join((RTL / f).as_posix() for f in FILES)}; hierarchy -top radlink_soc_v51_top; "
               f"proc; memory; setattr -mod -unset keep_hierarchy *; setattr -unset keep_hierarchy */c:*; "
               f"flatten; opt_clean; write_json {out.as_posix()}")
        subprocess.run(["yosys", "-q", "-p", cmd], check=True)
        mods = json.loads(out.read_text())["modules"]
        top = next(v for k, v in mods.items() if "radlink_soc_v51_top" in k)
        q = set()
        for c in top["cells"].values():
            if "dff" in c["type"]:
                q |= {b for b in c["connections"]["Q"] if isinstance(b, int)}
        return len(q)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true", help="comparar el total con Yosys")
    a = ap.parse_args()
    s = sites()
    lines = ["// Generado por gen/gen_seu_v51.py. No editar a mano.",
             f"localparam integer N_SITES = {len(s)};",
             "// tipo: 0 = registro de rama, 1 = sincronizador, 2 = memoria con ECC, 3 = registro del scrubber",
             "function integer site_kind(input integer k);", "    begin", "        site_kind = 0;"]
    runs, start = [], 0
    for i in range(1, len(s) + 1):
        if i == len(s) or s[i][2] != s[start][2]:
            runs.append((start, i - 1, s[start][2]))
            start = i
    lines += [f"        if (k >= {x} && k <= {y}) site_kind = {z};" for x, y, z in runs if z]
    lines += ["    end", "endfunction", "task flip(input integer k);", "    case (k)"]
    for i, (n, b, _) in enumerate(s):
        ref = f"dut.{n}" + (f"[{b}]" if b is not None else "")
        lines.append(f"        {i}: {ref} = ~{ref};")
    lines += ["        default: ;", "    endcase", "endtask", ""]
    (ROOT / "sim" / "seu_sites_v51.vh").write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print(f"{len(s)} flip-flops en la campana")
    if a.check:
        n = yosys_ffs()
        print(f"{n} flip-flops segun Yosys ->", "coincide" if n == len(s) else "NO COINCIDE")
        raise SystemExit(0 if n == len(s) else 1)


if __name__ == "__main__":
    main()
