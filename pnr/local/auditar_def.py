#!/usr/bin/env python3
"""Auditoria espacial sobre el DEF final ruteado: auditar_def.py <def> [minimo_um]

Mide la distancia de borde a borde entre flip-flops de ramas distintas (no entre esquinas, que exagera
la separacion) y lista los flip-flops que no pertenecen a ninguna rama, para que no quede uno sin explicar.
"""
import json
import re
import sys
from collections import Counter

H = 2.72
ANCHO = {"dfxtp_1": 7.36, "dfxtp_2": 7.82, "dfxtp_4": 8.74}


def leer(path):
    t = open(path, errors="ignore").read()
    dbu = float(re.search(r"UNITS DISTANCE MICRONS (\d+)", t)[1])
    die = [int(v) / dbu for v in re.search(r"DIEAREA \( (-?\d+) (-?\d+) \) \( (-?\d+) (-?\d+) \)", t).groups()]
    ff = []
    for m in re.finditer(r"^\s*- (\S+) sky130_fd_sc_hd__(df\w+) .*?(?:PLACED|FIXED) \( (-?\d+) (-?\d+) \)", t, re.M):
        n = m[1].replace("\\", "")
        r = re.search(r"u_(?:lane|pipe)_([abc])", n)
        ff.append((n, r[1] if r else "-", int(m[3]) / dbu, int(m[4]) / dbu, ANCHO.get(m[2], 8.0)))
    return die, ff


def dist(p, q):
    dx = max(p[2] - (q[2] + q[4]), q[2] - (p[2] + p[4]), 0)
    dy = max(p[3] - (q[3] + H), q[3] - (p[3] + H), 0)
    return (dx * dx + dy * dy) ** 0.5


def auditar(path):
    die, ff = leer(path)
    g = {l: [f for f in ff if f[1] == l] for l in "abc"}
    d = {a + b: min(dist(p, q) for p in g[a] for q in g[b]) if g[a] and g[b] else None for a, b in ("ab", "bc", "ac")}
    otros = Counter(re.sub(r"_\d+_$", "", f[0]).rstrip(".") or "(tope)" for f in ff if f[1] == "-")
    return {"die_um": die[2:], "ff": len(ff), "ramas": {l: len(g[l]) for l in "abc"},
            "separacion_um": {k: round(v, 2) if v is not None else None for k, v in d.items()}, "sin_rama": dict(otros)}


if __name__ == "__main__":
    r = auditar(sys.argv[1])
    minimo = float(sys.argv[2]) if len(sys.argv) > 2 else 20.0
    print(json.dumps(r, indent=1, ensure_ascii=False))
    ok = len(set(r["ramas"].values())) == 1 and all(v and v >= minimo for v in r["separacion_um"].values())
    print(f"Ramas iguales y separadas al menos {minimo:g} um:", "PASS" if ok else "NO")
    raise SystemExit(0 if ok else 1)
