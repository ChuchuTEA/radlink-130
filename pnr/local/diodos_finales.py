"""Ultimas antenas de un chip ya ruteado, sin volver a rutear: un diodo en un hueco libre al lado de cada entrada en riesgo y un
tramo corto de met1/met2 hasta el cable que ya llega a ella. Nada de lo que habia se mueve. Despues hay que repetir DRC y LVS.
uso: diodos_finales.py <ruteado.def> <final.gds> <celdas.lef> <lista> <salida.txt>     (python de KLayout)
Lista, una linea por antena: celda pin [x y]. Con x y (nm) se une al cable de met1 o met2 que pasa por ese punto y no al
que esta junto a la entrada. Ese cable tiene que llegar a la entrada sin pasar por una capa superior a la de la antena."""
import heapq, re, sys
from pathlib import Path
import klayout.db as kdb
sys.path.insert(0, str(Path(__file__).resolve().parent)); sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
import lanecheck as lc, figuras_def
DEF, GDS, LEF, LISTA, OUT = sys.argv[1:6]; texto = open(DEF).read()
W, H, P, R = 920, 2720, 50, 7000                                 # diodo, paso de la grilla y radio de busqueda (nm)
MET, M1, M2 = {"met1": (68, 20), "met2": (69, 20)}, 0, 1
caja, _ = lc.placement(DEF, [LEF]); caja = {k: tuple(round(1000 * v) for v in b) for k, b in caja.items()}
filas = [(int(m[1]), int(m[2]), m[3], int(m[4])) for m in re.finditer(r"^ROW \S+ \S+ (\d+) (\d+) (\S+) DO (\d+)", texto, re.M)]
ly = kdb.Layout(); ly.read(GDS); top = ly.top_cell()
def figuras(capa, v): return kdb.Region(top.begin_shapes_rec_overlapping(ly.layer(*MET[capa]), v))
def caja_c(x, y, hx, hy): return kdb.Box(x - hx, y - hy, x + hx, y + hy)
redes = dict(figuras_def.redes(texto)); sal = []; usados = []
for n, linea in enumerate(open(LISTA).read().split("\n"), 1):
    if not linea.strip(): continue
    celda, pin, *otro = linea.split(); red = next(r for r, t in figuras_def.nombres(texto) if f"( {celda} {pin} )" in t)
    b = caja[celda]; x0, y0 = map(int, otro) if otro else ((b[0] + b[2]) // 2, (b[1] + b[3]) // 2); v = kdb.Box(x0 - R - 2000, y0 - R - 2000, x0 + R + 2000, y0 + R + 2000)
    propia = [kdb.Region(), kdb.Region()]
    for f in redes[red]:
        if f[0] in MET: propia[(M1, M2)[f[0] == "met2"]].insert(kdb.Box(*f[1:]))
        elif f[0] == "via" and f[1].startswith("L1M1"): propia[M1].insert(caja_c(f[2], f[3], 145, 115))
        elif f[0] == "via" and f[1].startswith("M1M2"): propia[M1].insert(caja_c(f[2], f[3], 160, 130)); propia[M2].insert(caja_c(f[2], f[3], 130, 160))
        elif f[0] == "via" and f[1].startswith("M2M3"): propia[M2].insert(caja_c(f[2], f[3], 185, 185))
    propia = [r.merged() & kdb.Region(v) for r in propia]; meta = [r.interacting(kdb.Region(caja_c(x0, y0, 5, 5))) if otro else r for r in propia]; todo = [figuras(c, v).merged() for c in MET]
    ajeno = [(todo[c] - propia[c]).merged() for c in (M1, M2)]
    bloq = {"w1": ajeno[M1].sized(209, 209), "w2": ajeno[M2].sized(209, 209), "v1": ajeno[M1].sized(299, 269) + ajeno[M2].sized(269, 299), "c1": ajeno[M1].sized(284, 254)}
    bloq = {k: r.merged() for k, r in bloq.items()}; toca = lambda r, x, y: not r.interacting(kdb.Region(kdb.Box(x - 1, y - 1, x + 1, y + 1))).is_empty(); memo = {}
    def libre(k, x, y):
        if (k, x, y) not in memo: memo[k, x, y] = not toca(bloq[k], x, y)
        return memo[k, x, y]
    cerca = [c for c in list(caja.values()) + usados if c[0] < x0 + R and c[2] > x0 - R and c[1] < y0 + R and c[3] > y0 - R]; lugares = []
    for fx, fy, o, k in filas:
        if abs(fy + H // 2 - y0) < R:
            for x in range(fx + max(0, (x0 - R - fx) // 460) * 460, min(x0 + R, fx + k * 460 - W), 460):
                if not any(c[0] < x + W and c[2] > x and c[1] < fy + H and c[3] > fy for c in cerca): lugares.append((abs(x + W // 2 - x0) + abs(fy + H // 2 - y0), x, fy, o))
    hecho = None
    for d, x, y, o in sorted(lugares)[:150]:
        ly0, ly1 = (255, 2465) if o in ("N", "FN") else (H - 2465, H - 255); lx0, lx1 = (85, 835) if o in ("N", "S") and o == "N" or o == "FS" else (W - 835, W - 85)
        ini = [(x + a, y + c) for a in range(lx0 + 90, lx1 - 89, P) for c in range(ly0 + 90, ly1 - 89, P) if libre("c1", x + a, y + c)]
        cola = [(0, (M1, *p), None) for p in ini]; heapq.heapify(cola); de = {}; fin = None
        while cola:
            g, e, ant = heapq.heappop(cola)
            if e in de: continue
            de[e] = ant; c, px, py = e
            if toca(meta[c], px, py): fin = e; break
            for dx, dy in ((P, 0), (-P, 0), (0, P), (0, -P)):
                q = (c, px + dx, py + dy); giro = ant and (px - ant[1], py - ant[2]) != (dx, dy)
                if q not in de and abs(q[1] - x0) < R and abs(q[2] - y0) < R and libre(("w1", "w2")[c], q[1], q[2]): heapq.heappush(cola, (g + P + 120 * bool(giro), q, e))
            q = (1 - c, px, py)
            if q not in de and libre("v1", px, py) and libre(("w1", "w2")[1 - c], px, py): heapq.heappush(cola, (g + 1500, q, e))
        if not fin: continue
        cam = [fin]
        while de[cam[-1]]: cam.append(de[cam[-1]])
        cam.reverse(); tramos, ult = [], cam[0]; nuevas = [kdb.Region(caja_c(*cam[0][1:], 145, 115)), kdb.Region()]; vias = [("L1M1_PR_MR", *cam[0][1:])]
        for i in range(1, len(cam)):
            if cam[i][0] != cam[i - 1][0]:
                if ult != cam[i - 1]: tramos.append((ult, cam[i - 1]))
                vias.append(("M1M2_PR", *cam[i][1:])); nuevas[M1].insert(caja_c(*cam[i][1:], 160, 130)); nuevas[M2].insert(caja_c(*cam[i][1:], 130, 160)); ult = cam[i]
            elif i + 1 == len(cam) or cam[i + 1][0] != cam[i][0] or (cam[i + 1][1] - cam[i][1], cam[i + 1][2] - cam[i][2]) != (cam[i][1] - cam[i - 1][1], cam[i][2] - cam[i - 1][2]):
                tramos.append((ult, cam[i])); ult = cam[i]
        for (c, ax, ay), (_, bx, by) in tramos: nuevas[c].insert(kdb.Box(min(ax, bx) - 70, min(ay, by) - 70, max(ax, bx) + 70, max(ay, by) + 70))
        mal = 0
        for c in (M1, M2):                                        # control local, contra lo propio y lo ajeno
            t = (todo[c] + nuevas[c]).merged(); antes = todo[c]
            mal += sum(max(0, getattr(t, k)(140).count() - getattr(antes, k)(140).count()) for k in ("width_check", "space_check")) + (nuevas[c] & ajeno[c]).count()
            mal += sum(1 for p in t.interacting(nuevas[c]).each() if p.area() < (83000, 67600)[c]) + max(0, t.holes().with_area(0, 140000, False).count() - antes.holes().with_area(0, 140000, False).count())
        if not mal: hecho = (d, x, y, o, tramos, vias); break
    if not hecho: print("SIN SOLUCION", celda, pin); continue
    d, x, y, o, tramos, vias = hecho; usados.append((x, y, x + W, y + H)); largo = sum(abs(a[1] - b[1]) + abs(a[2] - b[2]) for a, b in tramos)
    print(f"{red}: diodo a {d / 1000:.1f} um de {celda}/{pin}, {largo / 1000:.2f} um de cable, {len(vias) - 1} vias")
    sal.append(f"diodo ANTENNA_fin_{n} {x} {y} {o} {red}"); sal += [f"tramo met{a[0] + 1} {a[1]} {a[2]} {b[1]} {b[2]}" for a, b in tramos] + [f"via {v} {vx} {vy}" for v, vx, vy in vias]
open(OUT, "w").write("\n".join(sal) + "\n")
