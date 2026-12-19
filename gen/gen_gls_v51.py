#!/usr/bin/env python3
"""Prepara la campana de golpes sobre el netlist ruteado: lista la salida Q de cada flip-flop fisico.
    python gen/gen_gls_v51.py <netlist.nl.v>   -> sim/gls_sites_v51.vh
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
src = Path(sys.argv[1]).read_text()
sites = []
for m in re.finditer(r"sky130_fd_sc_hd__df\w+\s+(\\\S+\s|\w+)\s*\((.*?)\);", src, re.S):
    q = re.search(r"\.Q\(\s*(.*?)\s*\)\s*[,)]", m.group(2) + ")", re.S).group(1)
    sites.append((m.group(1).strip().lstrip("\\"), q))


def ref(q):                       # \a.b[3]  -> dut.\a.b[3]  (con su espacio final obligatorio)
    return f"dut.{q} " if q.startswith("\\") else f"dut.{q}"


def kind(name, q):
    s = name + " " + q
    if "u_sync." in s or "sync_1" in s or "sync_2" in s or ".sy_" in s:
        return 1
    if re.search(r"u_(lane|pipe)_[abc]", name):
        return 0
    return 2                      # memoria con ECC y registro del scrubber


out = ["// Generado por gen/gen_gls_v51.py. No editar a mano.", f"localparam integer N_SITES = {len(sites)};",
       "reg hit_val;", "function integer site_kind(input integer k);", "    case (k)"]
for k, (n, q) in enumerate(sites):
    if kind(n, q):
        out.append(f"        {k}: site_kind = {kind(n, q)};")
out += ["        default: site_kind = 0;", "    endcase", "endfunction", "task hit(input integer k);", "    case (k)"]
out += [f"        {k}: begin hit_val = ~{ref(q)}; force {ref(q)} = hit_val; end" for k, (_, q) in enumerate(sites)]
out += ["        default: ;", "    endcase", "endtask", "task unhit(input integer k);", "    case (k)"]
out += [f"        {k}: release {ref(q)};" for k, (_, q) in enumerate(sites)]
out += ["        default: ;", "    endcase", "endtask", ""]
(ROOT / "sim" / "gls_sites_v51.vh").write_text("\n".join(out), encoding="utf-8", newline="\n")
c = [sum(kind(n, q) == t for n, q in sites) for t in range(3)]
print(f"{len(sites)} flip-flops en el netlist: {c[0]} en ramas, {c[1]} sincronizadores, {c[2]} de memoria con ECC")
