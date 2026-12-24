#!/usr/bin/env python3
"""Receptor CCSDS en Python para lo que transmite el chip: Viterbi, busqueda del ASM, quita el
aleatorizador y controla el CRC. No comparte codigo con el RTL ni con la referencia de Verilog.

    python sim/receptor_ccsds.py sim/simbolos_v51.txt [--error 0.02]

--error invierte al azar esa fraccion de los simbolos, para ver trabajar al codigo convolucional.
"""
import argparse
import random

G1, G2 = 0o171, 0o133


def viterbi(sym):
    """Decision dura, K=7. sym = lista de pares (c1, c2); c2 llega invertido (CCSDS 131.0-B)."""
    par = [bin(i).count("1") & 1 for i in range(128)]
    out = [(par[w & G1], par[w & G2] ^ 1) for w in range(128)]   # w = bit nuevo (bit 6) + estado (6 bits)
    inf = 1 << 30
    cost = [0] + [inf] * 63
    hist = []
    for a, b in sym:
        new, back = [inf] * 64, [0] * 64
        for w in range(128):
            s = w & 63
            c = cost[s] + (out[w][0] != a) + (out[w][1] != b)
            n = w >> 1
            if c < new[n]:
                new[n], back[n] = c, w
        cost = new
        hist.append(back)
    s = min(range(64), key=cost.__getitem__)
    fixed, bits = cost[s], []
    for back in reversed(hist):
        w = back[s]
        bits.append(w >> 6)
        s = w & 63
    return bits[::-1], fixed


def pn(n):
    seq = [1] * 8                                   # x(k+8) = x(k+7)+x(k+5)+x(k+3)+x(k)
    while len(seq) < n:
        k = len(seq) - 8
        seq.append(seq[k + 7] ^ seq[k + 5] ^ seq[k + 3] ^ seq[k])
    return seq


def crc16(data):
    c = 0xFFFF
    for byte in data:
        c ^= byte << 8
        for _ in range(8):
            c = ((c << 1) ^ 0x1021) & 0xFFFF if c & 0x8000 else (c << 1) & 0xFFFF
    return c


def tramas(sym, largo=80, fijo=None):
    """Lo que hay en una lista de simbolos: (tramas, errores de canal). Cada trama es sus bytes, o None si el CRC no da.
    fijo: cuantos bytes trae cada una. Si no se dice, son de largo variable: se prueba con cada ASM siguiente como final, y despues de `largo` bytes se la da por perdida."""
    bits, fixed = viterbi(sym)
    txt = "".join(map(str, bits))
    asm = f"{0x1ACFFC1D:032b}"
    seq = pn(8 * (fijo or largo) + 128)

    def bytes_de(desde, hasta):
        raw = [int(b) ^ p for b, p in zip(txt[desde:hasta], seq)]
        return bytes(int("".join(map(str, raw[i:i + 8])), 2) for i in range(0, len(raw) - 7, 8))

    out, pos = [], txt.find(asm)
    while pos >= 0:
        body = pos + 32
        good, end = None, body
        ends = [body + 8 * (fijo + 2)] if fijo else []
        while not ends or ends[-1] < len(txt) and not fijo:
            nxt = txt.find(asm, ends[-1] + 1 if ends else body)
            ends.append(nxt if nxt >= 0 else len(txt))
            if ends[-1] - body > 8 * (largo + 2):
                break
        for e in ends:
            data = bytes_de(body, e) if (e - body) % 8 == 0 and e <= len(txt) else b""
            if len(data) > 2 and crc16(data) == 0:
                good, end = data[:-2], e
                break
        out.append(good)
        pos = txt.find(asm, end)
    return out, fixed


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("archivo")
    ap.add_argument("--error", type=float, default=0.0)
    ap.add_argument("--semilla", type=int, default=1)
    a = ap.parse_args()
    sym = [(int(x[0]), int(x[1])) for x in open(a.archivo, encoding="ascii").read().split()]
    rnd = random.Random(a.semilla)
    sym = [tuple(b ^ (rnd.random() < a.error) for b in s) for s in sym]
    hay, fixed = tramas(sym)
    bad = hay.count(None)
    print(f"Receptor: {len(sym)} simbolos, {fixed} errores de canal vistos por Viterbi, "
          f"{len(hay) - bad} tramas con CRC correcto, {bad} rechazadas")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
