#!/usr/bin/env python3
"""xor_gds.py <magic.gds> <klayout.gds> [salida.gds]
Compara, capa por capa, los dos GDS que arma el flujo. La 235/4 (borde del chip) queda afuera: Magic la escribe
al doble de tamano con esta version. Con [salida.gds] guarda el de Magic con ese borde corregido."""
import sys
import klayout.db as db
a, b = db.Layout(), db.Layout(); a.read(sys.argv[1]); b.read(sys.argv[2])
assert a.dbu == b.dbu
ca, cb = a.top_cell(), b.top_cell(); n = 0
capas = {(i.layer, i.datatype) for l in (a, b) for i in l.layer_infos()} - {(235, 4)}
for c in sorted(capas):
    r = db.Region(ca.begin_shapes_rec(a.layer(*c))) ^ db.Region(cb.begin_shapes_rec(b.layer(*c)))
    r.merge()
    if r.count(): print(c, r.count()); n += r.count()
print("diferencias:", n, "en", len(capas), "capas")
if len(sys.argv) > 3:
    a.layer(235, 4); ca.shapes(a.layer(235, 4)).clear()
    ca.shapes(a.layer(235, 4)).insert(cb.bbox_per_layer(b.layer(235, 4)) if not cb.bbox_per_layer(b.layer(235, 4)).empty() else cb.bbox()); a.write(sys.argv[3])
raise SystemExit(n > 0)
