import glob
import json
import subprocess
from pathlib import Path

rtl_files = sorted(p.replace("\\", "/") for p in glob.glob("rtl/*.v"))
if not rtl_files:
    raise SystemExit("No se encontraron archivos en rtl/*.v")

def synth_soc(label: str, fifo_ecc: int) -> dict:
    out_json = Path(f"gen/soc_{label}_stat.json")
    files_str = " ".join(rtl_files)
    cmd = (
        f"read_verilog {files_str}; "
        f"chparam -set TMR 1 -set FIFO_ECC {fifo_ecc} radlink_soc_top; "
        f"synth -top radlink_soc_top; "
        f"tee -o {out_json.as_posix()} stat -json -top radlink_soc_top"
    )
    res = subprocess.run(["yosys", "-q", "-p", cmd], capture_output=True, text=True)
    if res.returncode != 0:
        print(res.stdout)
        print(res.stderr)
        raise SystemExit(f"Error sintetizando {label}")

    data = json.loads(out_json.read_text(encoding="utf-8"))
    d = data.get("design", data["modules"]["\\radlink_soc_top"])
    by_type = d.get("num_cells_by_type", {})

    ffs = sum(v for k, v in by_type.items() if "DFF" in k)
    mux = sum(v for k, v in by_type.items() if "MUX" in k)
    return {
        "cells": d["num_cells"],
        "ffs": ffs,
        "mux": mux,
        "wires": d["num_wires"],
        "wire_bits": d["num_wire_bits"],
    }

v1 = synth_soc("v1", 0)
v2 = synth_soc("v2", 1)

print("\n" + "=" * 72)
print(f"{'Metrica SoC Completo (Yosys)':<30} | {'v1 (TMR)':>10} | {'v2 (ECC)':>10} | {'Cambio':>12}")
print("-" * 72)
for name, key in [
    ("Flip-flops totales (FF)", "ffs"),
    ("Celdas genericas totales", "cells"),
    ("Multiplexores (MUX)", "mux"),
    ("Bits de cableado (wire bits)", "wire_bits"),
]:
    a, b = v1[key], v2[key]
    diff = b - a
    pct = (diff / a) * 100.0 if a else 0.0
    print(f"{name:<30} | {a:>10} | {b:>10} | {diff:+5d} ({pct:+5.1f}%)")
print("=" * 72)