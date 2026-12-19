#!/usr/bin/env python3
"""Genera sim/seu_sites_v52.vh: una tarea que invierte el bit numero k de la v5.2, para cada flip-flop del chip.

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
    "tmr_maj_v51.v", "ecc_secded_14_9_v5.v", "io_sync_v52.v", "spi_slave_v52.v", "crc16_ccitt_v52.v",
    "fifo_ctrl_v52.v", "ecc_mem_v52.v", "asm_framer_v52.v", "scrambler_v52.v", "conv_encoder_v52.v",
    "telemetry_v52.v", "radlink_lane_v52.v", "radlink_soc_v52_top.v",
]
# (modulo, archivo, camino dentro de la rama)
BLOQUES = [
    ("io_sync_v52", "io_sync_v52.v", "u_sync."), ("spi_slave_core_v52", "spi_slave_v52.v", "u_spi."),
    ("crc16_ccitt_core_v52", "crc16_ccitt_v52.v", "u_crc."), ("fifo_ctrl_v52", "fifo_ctrl_v52.v", "u_fifo."),
    ("asm_framer_core_v52", "asm_framer_v52.v", "u_framer."), ("radlink_lane_v52", "radlink_lane_v52.v", ""),
    ("scrambler_core_v52", "scrambler_v52.v", "u_scrambler."), ("conv_encoder_core_v52", "conv_encoder_v52.v", "u_conv."),
    ("telemetry_core_v52", "telemetry_v52.v", "u_telem."),
]
RAMAS = {"a": "u_lane_a.", "b": "gen_tmr.u_lane_b.", "c": "gen_tmr.u_lane_c."}
COMB = set()                                  # reg usados como logica combinacional
SYNC = {"s1", "s2"}                           # sincronizadores: se votan, no se cuentan


def regs_of(module: str, fname: str):
    src = (RTL / fname).read_text(encoding="utf-8")
    body = re.search(rf"\bmodule {module}\b.*?\bendmodule\b", src, re.S).group(0)
    body = re.sub(r"\bfunction\b.*?\bendfunction\b", "", body, flags=re.S)
    out = []
    for m in re.finditer(r"\breg\s*(?:\[(\d+):0\])?\s*(\w+(?:\s*,\s*\w+)*)\s*[;,\n)]", body):
        out += [(n.strip(), int(m.group(1) or 0) + 1) for n in m.group(2).split(",") if n.strip() not in COMB | {"reg"}]
    return out


def sites():
    s = []
    for mod, f, path in BLOQUES:
        for name, w in regs_of(mod, f):
            for rama in RAMAS.values():
                for b in range(w):
                    s.append((f"{rama}{path}{name}", b if w > 1 else None, 1 if name in SYNC else 0))
    s += [(f"u_mem.gen_col[{b}].u_col.mem", a, 2) for a in range(16) for b in range(14)]
    return s


def yosys_ffs() -> int:
    with tempfile.TemporaryDirectory() as d:
        out = Path(d) / "n.json"
        cmd = (f"read_verilog {' '.join((RTL / f).as_posix() for f in FILES)}; hierarchy -top radlink_soc_v52_top; "
               f"proc; memory; setattr -mod -unset keep_hierarchy *; setattr -unset keep_hierarchy */c:*; "
               f"flatten; opt_clean; write_json {out.as_posix()}")
        subprocess.run(["yosys", "-q", "-p", cmd], check=True)
        mods = json.loads(out.read_text())["modules"]
        top = next(v for k, v in mods.items() if "radlink_soc_v52_top" in k)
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
    lines = ["// Generado por gen/gen_seu_v52.py. No editar a mano.",
             f"localparam integer N_SITES = {len(s)};",
             "// tipo: 0 = registro de rama, 1 = sincronizador, 2 = memoria con ECC",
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
    (ROOT / "sim" / "seu_sites_v52.vh").write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print(f"{len(s)} flip-flops en la campana")
    if a.check:
        n = yosys_ffs()
        print(f"{n} flip-flops segun Yosys ->", "coincide" if n == len(s) else "NO COINCIDE")
        raise SystemExit(0 if n == len(s) else 1)


if __name__ == "__main__":
    main()
