#!/usr/bin/env python3
"""Las figuras de la hoja de datos y las nuevas del informe, en SVG para GitHub y en PDF para los documentos.

    python docs/src/figuras.py                  necesita matplotlib y las fuentes TeX Gyre
    python docs/src/figuras.py layout           el layout pintado por partes. Necesita además yosys, y el PDK en PDK_ROOT
"""
import glob
import gzip
import os
import sys
import tempfile
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib import font_manager as fm
from matplotlib.patches import Circle, FancyBboxPatch, Polygon, Rectangle

OUT = Path(__file__).resolve().parent / "fig"
for f in glob.glob("/usr/share/tex*/**/texgyreheros-*.otf", recursive=True):
    fm.fontManager.addfont(f)
INK, SOFT, FILL, PALE, BLUE, SKY = "#1a1a1a", "#6b6b6b", "#ececec", "#f7f7f7", "#1f4e79", "#dfe9f3"
plt.rcParams.update({"font.family": ["TeX Gyre Heros", "DejaVu Sans"], "font.size": 8.5, "text.color": INK, "svg.fonttype": "path", "axes.linewidth": 0.7, "svg.hashsalt": "radlink"})


def page(w, h, x, y):
    """Una hoja de w x h pulgadas con coordenadas propias."""
    fig = plt.figure(figsize=(w, h), facecolor="white")
    ax = fig.add_axes([0, 0, 1, 1])
    ax.set_xlim(*x), ax.set_ylim(*y), ax.axis("off")
    return fig, ax


def save(fig, name):
    for ext in ("svg", "pdf"):
        fig.savefig(OUT / f"{name}.{ext}", facecolor="white", metadata={"Date": None} if ext == "svg" else {"CreationDate": None, "ModDate": None})
    plt.close(fig)


def box(ax, x, y, w, h, text="", fill=FILL, edge=INK, size=8.5, lw=0.9, color=INK, weight="normal", va="center", z=2):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0,rounding_size=0.05", fc=fill, ec=edge, lw=lw, zorder=z))
    if text:
        ax.text(x + w / 2, y + (h / 2 if va == "center" else h - 0.09), text, ha="center", va=va, fontsize=size, color=color, weight=weight, zorder=z + 1, linespacing=1.25)


def arrow(ax, *points, color=INK, lw=0.9, head=True, both=False, z=4):
    xs, ys = zip(*points)
    ax.plot(xs, ys, color=color, lw=lw, zorder=z, solid_capstyle="butt", solid_joinstyle="miter")
    for (x0, y0), (x1, y1) in ([(points[-2], points[-1])] if head else []) + ([(points[1], points[0])] if both else []):
        d = ((x1 - x0) ** 2 + (y1 - y0) ** 2) ** 0.5
        u, v = (x1 - x0) / d, (y1 - y0) / d
        ax.add_patch(Polygon([(x1, y1), (x1 - 0.1 * u + 0.035 * v, y1 - 0.1 * v - 0.035 * u), (x1 - 0.1 * u - 0.035 * v, y1 - 0.1 * v + 0.035 * u)], fc=color, ec="none", zorder=z))


def blocks():
    fig, ax = page(6.5, 2.85, (-0.12, 6.72), (0.1, 3.1))
    # tres ramas, una detras de otra
    for k, (name, fill) in enumerate((("C", "#e6e6e6"), ("B", "#efefef"), ("A", PALE))):
        d = 0.09 * (2 - k)
        ax.add_patch(FancyBboxPatch((1.12 + d, 0.98 + d), 4.02, 1.62, boxstyle="round,pad=0,rounding_size=0.05", fc=fill, ec=SOFT, lw=0.8, zorder=1))
    ax.text(1.2, 2.5, "Rama A (B y C son iguales): un transmisor entero, con su voto y su reloj", fontsize=7.4, color=SOFT, va="center", zorder=3)
    y, h = 1.72, 0.5
    for x, w, t in ((1.24, 0.62, "SPI"), (2.08, 0.66, "Control de\nla memoria"), (2.96, 0.62, "ASM\ny bits"), (3.78, 0.56, "Aleato-\nrizador"), (4.52, 0.56, "Convolu-\ncional")):
        box(ax, x, y, w, h, t, "white", size=7.4)
    for a, b in ((1.86, 2.08), (2.74, 2.96), (3.58, 3.78), (4.34, 4.52)):
        arrow(ax, (a, y + h / 2), (b, y + h / 2))
    box(ax, 1.24, 1.08, 0.62, 0.42, "CRC-16", "white", size=7.4)
    box(ax, 2.96, 1.08, 2.12, 0.42, "Cuentas y avisos: golpes, reparaciones,\ntramas enviadas y dañadas", "white", size=7)
    arrow(ax, (1.55, y), (1.55, 1.5), both=True)
    # muestreadores
    for k in range(3):
        box(ax, 0.6, 2.02 - 0.42 * k, 0.32, 0.3, "ABC"[k], SKY, BLUE, 7.6, color=BLUE)
        arrow(ax, (0.92, 2.17 - 0.42 * k), (1.12, 2.17 - 0.42 * k), color=BLUE)
    ax.text(0.68, 2.42, "3 muestreadores", ha="center", va="bottom", fontsize=6.9, color=BLUE)
    ax.plot([0.46, 0.46], [1.33, 2.17], color=INK, lw=0.9)
    for k in range(3):
        arrow(ax, (0.46, 2.17 - 0.42 * k), (0.6, 2.17 - 0.42 * k))
    arrow(ax, (0.2, 1.12), (0.2, 1.75), (0.46, 1.75), head=False)
    ax.text(-0.05, 1.04, "spi_cs_n, spi_sck,\nspi_mosi, tx_en,\nrst_n", fontsize=6.6, va="top", linespacing=1.35, family="monospace")
    # memoria
    for k in range(14):
        ax.add_patch(Rectangle((1.62 + 0.115 * k, 0.24), 0.085, 0.42, fc=SKY, ec=BLUE, lw=0.7, zorder=2))
    ax.text(3.33, 0.45, "Memoria: 14 columnas, una por bit. Guardan 16 palabras\nde 9 bits con 5 de código, que repara 1 bit por palabra", fontsize=7, color=BLUE, va="center", linespacing=1.25)
    arrow(ax, (2.41, 0.66), (2.41, y), both=True, color=BLUE)
    # salida
    box(ax, 5.52, 1.68, 0.4, 0.58, "Voto\nfinal", "white", size=7.2)
    arrow(ax, (5.08, 1.97), (5.52, 1.97))
    arrow(ax, (5.92, 1.97), (6.08, 1.97), head=False)
    ax.text(6.1, 1.98, "tx_valid\ntx_c1\ntx_c2", fontsize=6.6, va="center", linespacing=1.3, family="monospace")
    arrow(ax, (6.0, 1.97), (6.0, 1.29), (5.32, 1.29), color=SOFT)
    ax.text(5.42, 1.13, "el chip lee sus\npropios pines", fontsize=6.6, color=SOFT, va="top", linespacing=1.2)
    save(fig, "bloques")


PACK = ["VDDIO", "spi_cs_n", "tx_en", "spi_mosi", "spi_miso", "tx_valid", "rst_n", "VSS", "clk", "VSS", "VDD", "NC", "NC", "VDDIO", "VSS", "NC",
        "VDD", "VSS", "tx_c2", "tx_c1", "tx_busy", "mbu_detected", "VSS", "VDDIO", "NC", "seu_detected", "VSS", "VDD", "NC", "spi_sck", "VSS", "NC"]


def package():
    fig, ax = page(6.5, 3.5, (0, 6.5), (0, 3.5))
    # vista de arriba
    cx, cy, half, step = 1.95, 1.72, 1.02, 0.225
    ax.add_patch(Rectangle((cx - half, cy - half), 2 * half, 2 * half, fc=PALE, ec=INK, lw=1.1))
    ax.add_patch(Circle((cx - half + 0.13, cy + half - 0.13), 0.045, fc=INK))
    ax.text(cx, cy + 0.1, "RadLink-130", ha="center", fontsize=9.5, weight="bold")
    ax.text(cx, cy - 0.1, "QFN-32, 5 × 5 mm\nvista de arriba", ha="center", va="top", fontsize=7.2, color=SOFT, linespacing=1.3)
    for k, name in enumerate(PACK):
        side, i = divmod(k, 8)
        t = (3.5 - i) * step
        x, y, rot = [(cx - half, cy + t, 0), (cx - t, cy - half, 90), (cx + half, cy - t, 0), (cx + t, cy + half, 90)][side]
        dx, dy = [(-1, 0), (0, -1), (1, 0), (0, 1)][side]
        color = {"VSS": INK, "VDD": BLUE, "VDDIO": BLUE, "NC": "#a0a0a0"}.get(name, INK)
        ax.add_patch(Rectangle((x - 0.05 + 0.03 * dx, y - 0.05 + 0.03 * dy), 0.1, 0.1, fc={"NC": "white", "VDD": SKY, "VDDIO": SKY, "VSS": "#d0d0d0"}.get(name, "white"), ec=INK, lw=0.6, zorder=3))
        ax.text(x - 0.13 * dx, y - 0.13 * dy, str(k + 1), ha="center", va="center", fontsize=5.6, color=SOFT)
        ax.text(x + 0.13 * dx, y + 0.13 * dy, name, rotation=rot, fontsize=6.3, color=color, ha={-1: "right", 1: "left", 0: "center"}[dx], va={-1: "top", 1: "bottom", 0: "center"}[dy])
    # lo de adentro, a escala
    s, ox, oy = 0.5, 3.82, 0.47                      # pulgadas por milimetro
    ax.add_patch(Rectangle((ox, oy), 5 * s, 5 * s, fc=PALE, ec=INK, lw=1.1))
    ax.add_patch(Rectangle((ox + 0.75 * s, oy + 0.75 * s), 3.5 * s, 3.5 * s, fc="white", ec=SOFT, lw=0.8, ls=(0, (3, 2))))
    w, h = 0.93, 1.432
    x0, y0 = ox + (2.5 - w / 2) * s, oy + (2.5 - h / 2) * s
    ax.add_patch(Rectangle((x0, y0), w * s, h * s, fc="#d9d9d9", ec=INK, lw=0.8, zorder=3))
    ax.add_patch(Rectangle((x0 + 0.251 * s, y0 + 0.251 * s), 0.428 * s, 0.93 * s, fc=BLUE, ec="none", zorder=4))
    ax.plot([x0 + 0.6 * s, ox + 3.12 * s, ox + 3.12 * s], [oy + 2.2 * s, oy + 2.2 * s, oy + 1.62 * s], color=BLUE, lw=0.7, zorder=5)
    ax.text(ox + 3.12 * s, oy + 1.57 * s, "el bloque,\n0,43 × 0,93", color=BLUE, ha="center", fontsize=6.8, va="top", linespacing=1.2)
    ax.plot([ox + 2.5 * s, ox + 2.5 * s], [y0 + h * s, oy + 3.45 * s], color=INK, lw=0.7, zorder=5)
    ax.text(ox + 2.5 * s, oy + 3.5 * s, "el chip con sus pads, 0,93 × 1,43", ha="center", fontsize=6.8, va="bottom")
    ax.text(ox + 0.85 * s, oy + 0.85 * s, "base de\nmetal, a VSS", ha="left", va="bottom", fontsize=6.6, color=SOFT, linespacing=1.2)
    ax.text(ox + 2.5 * s, oy + 5 * s + 0.07, "Lo de adentro, a escala (mm)", ha="center", fontsize=7.4, color=SOFT)
    ax.plot([ox, ox + 5 * s], [oy - 0.12] * 2, color=INK, lw=0.7)
    for x in (ox, ox + 5 * s):
        ax.plot([x, x], [oy - 0.16, oy - 0.08], color=INK, lw=0.7)
    ax.text(ox + 2.5 * s, oy - 0.17, "5 mm", ha="center", va="top", fontsize=7)
    save(fig, "encapsulado")


def connection():
    fig, ax = page(6.5, 2.75, (0, 6.5), (0, 2.75))
    mono = dict(fontsize=6.8, family="monospace", va="center")
    box(ax, 0.1, 0.4, 1.35, 1.7, "", PALE)
    ax.text(0.775, 1.97, "Computadora", ha="center", fontsize=8.4, weight="bold")
    ax.text(0.775, 1.83, "ESP32, STM32 o cualquiera\ncon SPI, a 3,3 V", ha="center", va="top", fontsize=6.6, color=SOFT, linespacing=1.25)
    box(ax, 2.95, 0.4, 1.55, 1.7, "", SKY, BLUE)
    ax.text(3.725, 1.97, "RadLink-130", ha="center", fontsize=8.4, weight="bold", color=BLUE)
    box(ax, 5.25, 1.05, 1.12, 0.7, "Modulador\nBPSK o QPSK", PALE, size=8)
    for k, (name, right) in enumerate((("spi_cs_n", 1), ("spi_sck", 1), ("spi_mosi", 1), ("spi_miso", 0), ("tx_en", 1), ("rst_n", 1))):
        y = 1.6 - 0.2 * k
        arrow(ax, *(((1.45, y), (2.95, y)) if right else ((2.95, y), (1.45, y))))
        ax.text(3.0, y, name, **mono)
    for x, y, up in ((1.75, 1.6, 1), (1.95, 0.8, 0), (2.25, 0.6, 0)):      # resistencias
        top = y + 0.5 if up else 0.14
        ax.plot([x, x], [y, top], color=SOFT, lw=0.8, zorder=1)
        ax.add_patch(Rectangle((x - 0.035, (y + top) / 2 - 0.1 if up else 0.22), 0.07, 0.2, fc="white", ec=SOFT, lw=0.8, zorder=2))
        ax.add_patch(Circle((x, y), 0.018, fc=INK, zorder=6))
        if up:
            ax.text(x, top + 0.02, "3,3 V", ha="center", va="bottom", fontsize=6.4, color=SOFT)
        else:
            ax.plot([x - 0.06, x + 0.06], [top, top], color=SOFT, lw=1.2)
    ax.text(1.83, 1.86, "10 kΩ", fontsize=6.4, color=SOFT, va="center")
    ax.text(2.38, 0.26, "10 kΩ a masa: hasta que la computadora arranca, el chip queda en reset y no transmite", fontsize=6.4, color=SOFT, va="center")
    for k, name in enumerate(("tx_valid", "tx_c1", "tx_c2")):
        y = 1.6 - 0.2 * k
        arrow(ax, (4.5, y), (5.25, y))
        ax.text(4.45, y, name, ha="right", **mono)
    for k, name in enumerate(("tx_busy", "seu_detected", "mbu_detected")):
        y = 0.92 - 0.17 * k
        arrow(ax, (4.5, y), (4.85, y))
        ax.text(4.45, y, name, ha="right", **mono)
    ax.text(4.92, 0.75, "opcionales", fontsize=6.6, color=SOFT, va="center")
    box(ax, 2.62, 2.33, 0.78, 0.32, "Oscilador\n50 MHz", "white", size=6.8)
    arrow(ax, (3.2, 2.33), (3.2, 2.1))
    ax.text(3.24, 2.215, "clk", **mono)
    for x, v, name in ((3.75, "3,3 V", "VDDIO"), (4.2, "1,8 V", "VDD")):
        arrow(ax, (x, 2.42), (x, 2.1))
        ax.text(x, 2.45, v, ha="center", va="bottom", fontsize=6.8)
    ax.text(4.42, 2.26, "100 nF al lado de cada pata de alimentación,\ny 10 µF por cada tensión", fontsize=6.4, color=SOFT, va="center", linespacing=1.25)
    save(fig, "conexion")


def wave(ax, y, points, h=0.2, color=INK):
    """points: (x, nivel). El nivel 'x' es un dato cualquiera; un texto, el nombre del dato; None, desconocido."""
    e = 0.025
    for k, (x, v) in enumerate(points[:-1]):
        x1, prev = points[k + 1][0], points[k - 1][1] if k else v
        if v in (0, 1):
            if k and prev in (0, 1) and prev != v:
                ax.plot([x - e, x + e], [y + h * prev, y + h * v], color=color, lw=1)
            ax.plot([x + (e if k else 0), x1 - e if k < len(points) - 2 else x1], [y + h * v] * 2, color=color, lw=1)
        else:
            ax.add_patch(Polygon([(x - (e if k else 0), y + h / 2), (x + e, y + h), (x1 - e, y + h), (x1 + (e if k < len(points) - 2 else 0), y + h / 2), (x1 - e, y), (x + e, y)],
                                 fc="#dcdcdc" if v is None else "white", ec=color, lw=1))
            if v:
                ax.text((x + x1) / 2, y + h / 2 - 0.005, v, ha="center", va="center", fontsize=6.6)


def measure(ax, x0, x1, y, text, side="center"):
    ax.plot([x0, x1], [y, y], color=BLUE, lw=0.7)
    for x, d in ((x0, 1), (x1, -1)):
        ax.add_patch(Polygon([(x, y), (x + 0.06 * d, y + 0.022), (x + 0.06 * d, y - 0.022)], fc=BLUE, ec="none"))
    if side == "right":
        ax.text(x1 + 0.05, y, text, fontsize=6.8, color=BLUE, va="center")
    else:
        ax.text((x0 + x1) / 2, y + 0.03, text, fontsize=6.8, color=BLUE, ha="center", va="bottom")


def spi():
    fig, ax = page(6.5, 2.08, (0, 6.5), (0.17, 2.25))
    names = dict(fontsize=7.2, family="monospace", ha="right", va="center")
    cs, sck, mosi, miso = 1.72, 1.2, 0.72, 0.24
    for y, n in ((cs, "spi_cs_n"), (sck, "spi_sck"), (mosi, "spi_mosi"), (miso, "spi_miso")):
        ax.text(0.82, y + 0.1, n, **names)
    a, b = 1.25, 5.75
    wave(ax, cs, [(0.92, 1), (a, 0), (b, 1), (6.4, 1)])
    r = [1.75 + 0.5 * k for k in range(8)]
    clock = [(0.92, 0)]
    for x in r:
        clock += [(x, 1), (x + 0.25, 0)]
    wave(ax, sck, clock + [(6.4, 0)])
    bits = [(0.92, None), (1.45, "b7")] + [(x + 0.25, f"b{6 - k}") for k, x in enumerate(r[:-1])] + [(r[-1] + 0.25, None), (6.4, None)]
    wave(ax, mosi, bits)
    wave(ax, miso, [(0.92, None), (1.45, "b7")] + [(x + 0.4, f"b{6 - k}") for k, x in enumerate(r[:-1])] + [(r[-1] + 0.4, None), (6.4, None)])
    for x, y0, y1 in ((a, cs, 2.15), (r[0], sck, 2.15), (b, cs, 2.15), (r[1], sck, 1.62), (r[1] + 0.25, sck, 1.62), (r[2], sck, 1.62), (r[-1], sck, 2.15), (r[3], mosi + 0.02, sck), (r[3] + 0.25, mosi + 0.24, mosi + 0.4), (r[2] + 0.25, mosi + 0.24, mosi + 0.4)):
        ax.plot([x, x], [y0, y1], color=BLUE, lw=0.5, ls=(0, (2, 2)), zorder=0)
    measure(ax, a, r[0], 2.08, "$t_1$"), measure(ax, r[-1], b, 2.08, "$t_2$"), measure(ax, b, 6.4, 2.08, "$t_3$")
    measure(ax, r[1], r[1] + 0.25, 1.52, "$t_4$"), measure(ax, r[1] + 0.25, r[2], 1.52, "$t_5$")
    measure(ax, r[2] + 0.25, r[3], mosi + 0.31, "$t_6$"), measure(ax, r[3], r[3] + 0.25, mosi + 0.31, "$t_7$")
    save(fig, "spi")


def symbols():
    fig, ax = page(6.5, 1.5, (0, 6.5), (0.12, 1.62))
    names = dict(fontsize=7.2, family="monospace", ha="right", va="center")
    for y, n in ((1.25, "clk"), (0.85, "tx_valid"), (0.45, "tx_c1, tx_c2")):
        ax.text(0.98, y + 0.1, n, **names)
    t = 0.19
    x0, c = 1.08, [(1.08, 0)]
    k = 0
    while x0 + t * (k + 1) < 6.35:
        c += [(x0 + t * (k + 0.5), 1), (x0 + t * (k + 1), 0)]
        k += 1
    wave(ax, 1.25, c + [(6.4, 0)], 0.18)
    s = [x0 + t * (0.5 + j) + 0.05 for j in (3, 11, 19)]
    v = [(1.08, 0)]
    for x in s:
        v += [(x, 1), (x + t, 0)]
    wave(ax, 0.85, v + [(6.4, 0)])
    wave(ax, 0.45, [(1.08, "símbolos k − 1"), (s[0], "k"), (s[1], "k + 1"), (s[2], "k + 2"), (6.4, 0)])
    for x in (s[0], s[1]):
        ax.plot([x, x], [0.3, 0.45], color=BLUE, lw=0.5, ls=(0, (2, 2)))
    measure(ax, s[0], s[1], 0.32, "")
    ax.text((s[0] + s[1]) / 2, 0.27, "N + 1 ciclos", fontsize=6.8, color=BLUE, ha="center", va="top")
    save(fig, "simbolos")


def antenna():
    """El diodo de antena que quedaba en la rama equivocada, y como llega ahora el cable."""
    fig, ax = page(6.5, 2.35, (0, 6.5), (0, 2.35))
    for x0, title, now in ((0.08, "Versión 5.3.1", False), (3.36, "Versión 5.4", True)):
        ax.text(x0, 2.24, title, fontsize=8.5, weight="bold", va="center")
        for k, name in enumerate("ABC"):
            ax.add_patch(FancyBboxPatch((x0 + 1.06 * k, 0.5), 0.94, 1.55, boxstyle="round,pad=0,rounding_size=0.05", fc=PALE, ec=SOFT, lw=0.8, zorder=1))
            ax.text(x0 + 1.06 * k + 0.07, 1.96, f"Rama {name}", fontsize=7.2, color=SOFT, va="center", zorder=3)
        box(ax, x0 + 1.31, 1.42, 0.44, 0.28, "registro", "white", size=6.8)
        # el cable de B, que escuchan los tres votadores
        ax.plot([x0 + 1.53, x0 + 1.53], [1.42, 1.18], color=BLUE, lw=1.3, zorder=4)
        ax.plot([x0 + 0.47, x0 + 2.59], [1.18, 1.18], color=BLUE, lw=1.3, zorder=4)
        for k in range(3):
            x = x0 + 1.06 * k + 0.47
            box(ax, x - 0.2, 0.6, 0.4, 0.26, "voto", "white", size=6.8)
            if now:                                                     # sube a otro metal justo antes de llegar
                ax.plot([x, x], [1.18, 1.05], color=BLUE, lw=1.3, zorder=4)
                ax.plot([x, x], [1.05, 0.95], color=BLUE, lw=3.4, zorder=5, solid_capstyle="butt")
                ax.plot([x, x], [0.95, 0.86], color=BLUE, lw=1.3, zorder=4)
                ax.text(x + 0.06, 1.0, "otro\nmetal", fontsize=5.8, color=BLUE, va="center", linespacing=1.05, zorder=5)
            else:
                ax.plot([x, x], [1.18, 0.86], color=BLUE, lw=1.3, zorder=4)
        if not now:                                                     # el diodo, junto al votador de A, y la particula
            x, y = x0 + 0.17, 1.02
            ax.plot([x0 + 0.47, x], [y, y], color=BLUE, lw=1.3, zorder=4)
            ax.add_patch(Polygon([(x - 0.07, y - 0.17), (x + 0.07, y - 0.17), (x, y - 0.05)], fc=SKY, ec=BLUE, lw=0.9, zorder=5))
            ax.plot([x - 0.07, x + 0.07], [y - 0.05, y - 0.05], color=BLUE, lw=1, zorder=5)
            ax.plot([x, x], [y, y - 0.05], color=BLUE, lw=1.3, zorder=4)
            ax.plot([x, x], [y - 0.17, y - 0.25], color=BLUE, lw=1, zorder=4)
            ax.plot([x - 0.06, x + 0.06], [y - 0.25, y - 0.25], color=BLUE, lw=1, zorder=4)
            arrow(ax, (x0 + 0.42, 1.76), (x + 0.03, 0.99), color=INK, lw=1.1, z=6)
            ax.text(x0 + 0.44, 1.8, "partícula", fontsize=6.8, ha="center", va="center", zorder=6)
    ax.text(0.08, 0.36, "El diodo es un pedazo del cable de B adentro de A.\nUn golpe ahí toca A y le cambia a C lo que lee de B.", fontsize=7.4, va="top", linespacing=1.3)
    ax.text(3.36, 0.36, "El cable sube a otro metal justo antes de llegar.\nNo hace falta el diodo, y nada de B queda en A.", fontsize=7.4, va="top", linespacing=1.3)
    save(fig, "antena")


def layout():
    """El layout de la v5.3.1, visto dos veces: el metal, como queda dibujado, y las celdas, pintadas según la parte a la que pertenecen, con los veinte árboles de reloj."""
    root = OUT.parents[2]
    sys.path[:0] = [str(root / "notebook"), str(root / "gen"), str(root / "tools")]
    import kit
    import lanecheck as lc
    from gates_v53 import OPTIONS
    from matplotlib.collections import LineCollection, PolyCollection
    tmp = Path(tempfile.mkdtemp())
    for name, f in (("nl.v", "pnr/resultados/v5.3.1.nl.v.gz"), ("def", "gds/radlink_v531.def.gz")):
        (tmp / name).write_bytes(gzip.decompress((root / f).read_bytes()))
    pdk = Path(os.environ["PDK_ROOT"]) / "sky130A/libs.ref/sky130_fd_sc_hd"
    get = lambda k: [v for o, v in zip(OPTIONS, OPTIONS[1:]) if o == k]
    nl = lc.Netlist([str(tmp / "nl.v")], [os.environ.get("LIB") or str(root / "examples/published/lib/sky130.lib")], get("--top")[0], r"u_lane_([abc])", str(tmp), None, tuple(get("--part")))
    where, die = lc.placement(str(tmp / "def"), sorted((pdk / "lef").glob("*.lef")))
    group = lambda n: next((g for g, k in (("rama A", "a"), ("rama B", "b"), ("rama C", "c")) if nl.lane_of.get(n) == k), None) or ("ninguna" if n not in nl.lane_of else "muestreadores" if "smp" in nl.lane_of[n] else "memoria")
    colors = {"rama A": "#8fb8dd", "rama B": "#f0b48c", "rama C": "#93cfb6", "memoria": "#c3b6d9", "muestreadores": "#e2cf7d", "ninguna": "#9a9a9a"}
    W, H = die[2] - die[0], die[3] - die[1]
    h = 5.6
    w = h * W / H
    fig = plt.figure(figsize=(6.5, h + 0.12), facecolor="white")
    left, right = 0.12, 0.12 + w + 0.62
    a = fig.add_axes([left / 6.5, 0.06 / (h + 0.12), w / 6.5, h / (h + 0.12)])
    a.imshow(plt.imread(root / "docs/layouts/v5.3.1.png"), extent=(0, W, 0, H), interpolation="none")
    a.set_xticks([]), a.set_yticks([])
    b = fig.add_axes([right / 6.5, 0.06 / (h + 0.12), w / 6.5, h / (h + 0.12)])
    shapes = {}
    for n in nl.cells:
        if n in where:
            x0, y0, x1, y1 = where[n]
            shapes.setdefault(group(n), []).append([(x0, y0), (x1, y0), (x1, y1), (x0, y1)])
    for g, v in shapes.items():
        b.add_collection(PolyCollection(v, facecolor=colors[g], edgecolor="none"))
    lines, dots = kit.clock_tree(nl, where)
    assert all(n in nl.lane_of for n in dots), "hay relojes de más de una parte"
    b.add_collection(LineCollection([s for _, s in lines], colors=INK, linewidths=0.45))
    b.plot(*zip(*dots.values()), "o", ms=1.7, color=INK)
    b.set_xlim(die[0], die[2]), b.set_ylim(die[1], die[3]), b.set_xticks([]), b.set_yticks([])
    for ax in (a, b):
        ax.spines[:].set_visible(True), ax.spines[:].set_color("#8a8a8a"), ax.spines[:].set_linewidth(0.6)
    x = (right + w + 0.16) / 6.5
    for i, (g, t) in enumerate((("memoria", "memoria:\n14 columnas"), ("muestreadores", "3 muestreadores"), ("rama A", "rama A"), ("rama B", "rama B"), ("rama C", "rama C"), ("ninguna", "de ninguna parte"))):
        y = 0.93 - 0.062 * i - (0.022 if i else 0)
        fig.add_artist(Rectangle((x, y - 0.011), 0.022, 0.022, fc=colors[g], ec="none", transform=fig.transFigure))
        fig.text(x + 0.032, y, t, fontsize=7.4, va="center", linespacing=1.2)
    y = 0.93 - 0.062 * 6 - 0.022
    fig.add_artist(plt.Line2D([x - 0.002, x + 0.024], [y, y], color=INK, lw=0.7, marker="o", ms=2.4, transform=fig.transFigure))
    fig.text(x + 0.032, y, "árboles de reloj", fontsize=7.4, va="center")
    fig.add_artist(plt.Line2D([x, x + 100 / W * w / 6.5], [0.05, 0.05], color=INK, lw=1.4, transform=fig.transFigure))
    fig.text(x, 0.066, "100 µm", fontsize=7.4)
    fig.savefig(OUT / "layout.pdf", facecolor="white", metadata={"CreationDate": None, "ModDate": None})
    plt.close(fig)
    print({g: len(v) for g, v in shapes.items()}, len(dots), "amplificadores de reloj")


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    for f in [layout] if "layout" in sys.argv else (blocks, package, connection, spi, symbols, antenna):
        f()
