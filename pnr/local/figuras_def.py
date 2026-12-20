"""Figuras de las redes ya ruteadas de un DEF, en nanometros: ("met1", x1, y1, x2, y2) o ("via", nombre, x, y)."""
import re
ANCHO = {"li1": 170, "met1": 140, "met2": 140, "met3": 300, "met4": 300, "met5": 1600}


def nombres(texto):
    t = texto[re.search(r"^NETS ", texto, re.M).start():texto.index("END NETS")]
    return [(r.split()[0], r) for r in re.split(r"\n    - ", t)[1:]]


def figuras(red):
    out = []
    for tramo in re.split(r"\bNEW\b|\bROUTED\b", red)[1:]:
        tok = tramo.replace("TAPER", "").split(";")[0].split("+")[0].split(); capa, i, pts, via, rect = tok[0], 1, [], [], None
        while i < len(tok):
            if tok[i] == "RECT": rect = [int(v) for v in tok[i + 2:i + 6]]; i += 7
            elif tok[i] == "(":
                k = tok.index(")", i); p = tok[i + 1:k]; x = pts[-1][0] if p[0] == "*" else int(p[0]); y = pts[-1][1] if p[1] == "*" else int(p[1])
                pts.append((x, y, int(p[2]) if len(p) > 2 else ANCHO[capa] // 2)); i = k + 1
            else: via.append(tok[i]); i += 1
        if rect: x, y, _ = pts[0]; out.append((capa, x + rect[0], y + rect[1], x + rect[2], y + rect[3]))
        for (x1, y1, e1), (x2, y2, e2) in zip(pts, pts[1:]):
            h = ANCHO[capa] // 2
            if (x1, y1) > (x2, y2): x1, y1, e1, x2, y2, e2 = x2, y2, e2, x1, y1, e1
            out.append((capa, *((x1 - h, y1 - e1, x2 + h, y2 + e2) if x1 == x2 else (x1 - e1, y1 - h, x2 + e2, y2 + h))))
        out += [("via", v, *pts[-1][:2]) for v in via]
    return out


def redes(texto): return [(n, figuras(r)) for n, r in nombres(texto)]
