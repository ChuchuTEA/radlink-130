#!/usr/bin/env python3
"""Arma la lista de retoques para eco.tcl con los reportes de una corrida: eco_lista.py <carpeta de la corrida> [reporte de antenas] > lista.txt
El reporte opcional es el de antenas_cerca.py: suma diodos en las entradas que pasan, pero con poco margen."""
import re, sys
from pathlib import Path
run = Path(sys.argv[1])
ultimo = lambda p: sorted(run.glob(p))[-1]
txt = ultimo("*-openroad-stapostpnr/max_ss_100C_1v60/checks.rpt").read_text()
fuerte, medio, diodo = {}, {}, {}
for m in re.finditer(r"^(\S+)/(X|Y|Q|HI|LO)\s+([\d.]+)\s+([\d.]+)\s+-[\d.]+ \(VIOLATED\)", txt, re.M):
    celda, pin, lim, val = m[1], m[2], float(m[3]), float(m[4])
    if celda.startswith("clkbuf") or lim >= 1: continue            # ni el arbol de reloj ni los avisos de fanout
    debil = (lim == 0.75 and val > 1.1) or lim < 0.19             # transicion muy lenta, o celda de poca salida
    (fuerte if debil else medio)[(celda, pin)] = 1
for k in fuerte: medio.pop(k, None)
pin = None
antenas = Path(sys.argv[2]) if len(sys.argv) > 2 else ultimo("*-openroad-checkantennas-1/reports/antenna.rpt")
for l in antenas.read_text().splitlines():
    if m := re.match(r"\s+Pin: (\S+)/(\S+) ", l): pin = (m[1], m[2])
    if "VIOLATED" in l: diodo[pin] = 1
for n, d in (("fuerte", fuerte), ("medio", medio), ("diodo", diodo)):
    for c, p in d: print(n, c, p)
    print(n, len(d), file=sys.stderr)
