#!/usr/bin/env python3
"""Comprueba que cada entrada asincronica del chip llegue solo a la primera etapa de un sincronizador.

Una simulacion sin retardos no ve este problema, por eso se revisa la estructura con Yosys.
    python gen/check_cdc_v51.py [carpeta_rtl]
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "gen"))
from gen_seu_v51 import FILES  # noqa: E402

TOP = "radlink_soc_v51_top"
ASYNC = ["rst_n", "tx_en", "spi_cs_n", "spi_sck", "spi_mosi"]
FIRST = ("rst_sync", "en_sync", "sync_1")


def check(rtl: Path) -> bool:
    with tempfile.TemporaryDirectory() as d:
        out = Path(d) / "n.json"
        src = " ".join((rtl / f).as_posix() for f in FILES)
        subprocess.run(["yosys", "-q", "-p",
                        f"read_verilog {src}; hierarchy -top {TOP}; proc; memory -nomap; "
                        f"setattr -mod -unset keep_hierarchy *; setattr -unset keep_hierarchy */c:*; "
                        f"flatten; opt_clean; write_json {out.as_posix()}"], check=True)
        mod = next(v for k, v in json.loads(out.read_text())["modules"].items() if TOP in k)
    names = {}
    for n, net in mod["netnames"].items():
        for i, b in enumerate(net["bits"]):
            names.setdefault(b, []).append((n, i))
    good = True
    for pin in ASYNC:
        bit, sinks = mod["ports"][pin]["bits"][0], []
        for cname, c in mod["cells"].items():
            if c["type"] == "$scopeinfo":
                continue
            for port, bits in c["connections"].items():
                if c["port_directions"][port] == "input" and bit in bits:
                    q = ""
                    if "dff" in c["type"] and port == "D":
                        k = bits.index(bit)
                        q = next((n for n, _ in names[c["connections"]["Q"][k]] if n.split(".")[-1] in FIRST), "")
                    sinks.append(q or f"{c['type']}.{port} (logica directa)")
        ok = len(sinks) == 3 and all(s.split(".")[-1] in FIRST for s in sinks)
        good &= ok
        print(f"[{'PASS' if ok else 'FALLA'}] {pin:9s} -> {len(sinks)} destinos: {', '.join(sorted(sinks))}")
    return good


if __name__ == "__main__":
    ok = check(Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "rtl")
    print("Entradas asincronicas ->", "PASS" if ok else "FALLA")
    raise SystemExit(0 if ok else 1)
