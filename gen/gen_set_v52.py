#!/usr/bin/env python3
"""Prepara la campana de pulsos transitorios (SET) sobre el netlist ruteado: lista la salida de cada compuerta.
El arbol de reloj queda afuera: con retardo cero no se puede simular un pulso en el reloj de forma realista.
    python gen/gen_set_v52.py <netlist.nl.v>   -> sim/set_sites_v52.vh y sim/set_sites_v52.csv
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
src = Path(sys.argv[1]).read_text()
sites, reloj = [], 0
for m in re.finditer(r"sky130_fd_sc_hd__(\w+?)_\d+\s+(\\\S+\s|\w+)\s*\((.*?)\);", src, re.S):
    tipo, nombre = m[1], m[2].strip().lstrip("\\")
    if re.match(r"(df|decap|fill|diode|tap|conb)", tipo): continue
    for pin in ("X", "Y", "COUT", "SUM"):
        q = re.search(r"\.%s\(\s*(.*?)\s*\)\s*[,)]" % pin, m[3] + ")", re.S)
        if not q or not q[1]: continue
        if "clknet" in q[1] or nombre.startswith("clkbuf_") or nombre.startswith("clkload"): reloj += 1; continue
        sites.append((nombre, tipo, q[1]))
ref = lambda q: f"dut.{q} " if q.startswith("\\") else f"dut.{q}"
o = ["// Generado por gen/gen_set_v52.py. No editar a mano.", f"localparam integer N_SITES = {len(sites)};", "reg hit_val;",
     "task hit(input integer k);", "    case (k)"]
o += [f"        {k}: begin hit_val = ~{ref(q)}; force {ref(q)} = hit_val; end" for k, (_, _, q) in enumerate(sites)]
o += ["        default: ;", "    endcase", "endtask", "task unhit(input integer k);", "    case (k)"]
o += [f"        {k}: release {ref(q)};" for k, (_, _, q) in enumerate(sites)]
o += ["        default: ;", "    endcase", "endtask", ""]
(ROOT / "sim/set_sites_v52.vh").write_text("\n".join(o), encoding="utf-8", newline="\n")
(ROOT / "sim/set_sites_v52.csv").write_text("sitio,celda,tipo,red\n" + "".join(f'{k},"{a}",{b},"{c}"\n' for k, (a, b, c) in enumerate(sites)), encoding="utf-8", newline="\n")
print(f"{len(sites)} salidas de compuerta; {reloj} del arbol de reloj quedan afuera")
