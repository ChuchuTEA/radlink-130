#!/usr/bin/env python3
"""
RadLink-130 - Auditor automatico de sintesis TMR (Yosys)
Compara TMR=0 vs TMR=1, descarta celdas virtuales ($scopeinfo),
verifica que Yosys no haya colapsado los flip-flops redundantes
y exporta las metricas a JSON.
"""

import argparse
import json
import subprocess
import sys
from pathlib import Path


def extract_yosys_json(stdout_text: str) -> dict:
    """Extrae el objeto JSON emitido por `stat -json` ignorando logs previos."""
    decoder = json.JSONDecoder()
    idx = stdout_text.find("{")
    while idx != -1:
        try:
            obj, _ = decoder.raw_decode(stdout_text, idx)
            if isinstance(obj, dict) and "modules" in obj:
                return obj
        except json.JSONDecodeError:
            pass
        idx = stdout_text.find("{", idx + 1)
    raise RuntimeError("No se encontro el bloque JSON de `stat -json` en la salida de Yosys.")


def run_yosys_stat(rtl_files: list[str], top: str, tmr_val: int) -> dict:
    """Sintetiza el modulo en Yosys con `-flatten` y devuelve el JSON de estadisticas."""
    rtl_posix = " ".join(Path(f).as_posix() for f in rtl_files)
    yosys_cmd = (
        f"read_verilog {rtl_posix}; "
        f"chparam -set TMR {tmr_val} {top}; "
        f"synth -top {top} -flatten; "
        f"stat -json"
    )

    proc = subprocess.run(
        ["yosys", "-p", yosys_cmd],
        capture_output=True,
        text=True,
        check=False,
    )

    if proc.returncode != 0:
        print(proc.stderr or proc.stdout, file=sys.stderr)
        raise RuntimeError(f"Yosys fallo al sintetizar {top} con TMR={tmr_val}.")

    return extract_yosys_json(proc.stdout)


def analyze_netlist(stat_data: dict, top: str) -> dict:
    """Calcula conteo real de celdas fisicas, flip-flops y logica combinacional."""
    modules = stat_data.get("modules", {})
    module_names = {name.lstrip("\\") for name in modules.keys()}

    # Cuando hay submodulos preservados, Yosys agrega el resumen global en "design".
    # Si el diseno quedo aplanado en un unico modulo, tomamos ese modulo.
    summary = stat_data.get("design") or next(iter(modules.values()))
    raw_cells = summary.get("num_cells_by_type", {})

    physical_cells = {}
    virtual_cells = 0
    ff_count = 0
    comb_count = 0

    for ctype, count in raw_cells.items():
        clean_name = ctype.lstrip("\\")
        if clean_name == "$scopeinfo":
            virtual_cells += count
            continue
        if clean_name in module_names:
            continue

        physical_cells[clean_name] = count
        is_ff = ("DFF" in clean_name.upper()) or ("__DF" in clean_name.upper())
        if is_ff:
            ff_count += count
        else:
            comb_count += count

    # Cuenta cuantas instancias de submodulos quedaron preservadas en el top
    top_mod = modules.get(f"\\{top}") or modules.get(top) or {}
    top_cells = top_mod.get("num_cells_by_type", {})
    preserved_submodules = {
        k.lstrip("\\"): v
        for k, v in top_cells.items()
        if k.lstrip("\\") in module_names
    }

    return {
        "total_physical_cells": ff_count + comb_count,
        "flip_flops": ff_count,
        "combinational_cells": comb_count,
        "virtual_scopeinfo": virtual_cells,
        "preserved_submodules": preserved_submodules,
        "cells_by_type": dict(sorted(physical_cells.items())),
    }


def ratio_str(tmr_val: int, base_val: int) -> str:
    if base_val == 0:
        return "N/A"
    return f"{tmr_val / base_val:.2f}x"


def print_report(top: str, base: dict, tmr: dict) -> bool:
    ff_ok = base["flip_flops"] > 0 and tmr["flip_flops"] >= 3 * base["flip_flops"]
    sub_str = ", ".join(f"{v}x {k}" for k, v in tmr["preserved_submodules"].items()) or "Ninguno"

    print(f"\n=== RADLINK-130 | AUDITORIA DE SINTESIS TMR ({top}) ===\n")
    print(f"{'Metrica (netlist Yosys)':<30} | {'TMR = 0':>9} | {'TMR = 1':>9} | {'Factor':>8}")
    print("-" * 66)
    print(
        f"{'Flip-flops (secuencial)':<30} | {base['flip_flops']:>9} | "
        f"{tmr['flip_flops']:>9} | {ratio_str(tmr['flip_flops'], base['flip_flops']):>8}"
    )
    print(
        f"{'Compuertas combinacionales':<30} | {base['combinational_cells']:>9} | "
        f"{tmr['combinational_cells']:>9} | "
        f"{ratio_str(tmr['combinational_cells'], base['combinational_cells']):>8}"
    )
    print(
        f"{'Total celdas fisicas reales':<30} | {base['total_physical_cells']:>9} | "
        f"{tmr['total_physical_cells']:>9} | "
        f"{ratio_str(tmr['total_physical_cells'], base['total_physical_cells']):>8}"
    )
    print(
        f"{'Metadatos ignorados ($scope)':<30} | {base['virtual_scopeinfo']:>9} | "
        f"{tmr['virtual_scopeinfo']:>9} | {'0 area':>8}"
    )
    print("-" * 66)
    print(f"Submodulos preservados (TMR=1) : {sub_str}")

    if ff_ok:
        print(
            f"Veredicto anti-colapso         : [PASS] Flip-flops >= 3x "
            f"({base['flip_flops']} -> {tmr['flip_flops']})"
        )
    else:
        print(
            f"Veredicto anti-colapso         : [FAIL] Yosys fusiono registros "
            f"({base['flip_flops']} -> {tmr['flip_flops']})"
        )

    return ff_ok


def main() -> int:
    parser = argparse.ArgumentParser(description="Audita sintesis TMR=0 vs TMR=1 en Yosys.")
    parser.add_argument("--top", default="conv_encoder_tmr", help="Modulo top parametrizado con TMR")
    parser.add_argument(
        "--rtl",
        nargs="+",
        default=["rtl/conv_encoder.v", "rtl/tmr_voter.v", "rtl/conv_encoder_tmr.v"],
        help="Lista de archivos Verilog RTL",
    )
    parser.add_argument("--out", default="gen/tmr_audit_report.json", help="Archivo JSON de salida")
    args = parser.parse_args()

    print(f"[1/2] Sintetizando {args.top} con TMR=0 ...")
    raw_json = run_yosys_stat(args.rtl, args.top, tmr_val=0)
    base_metrics = analyze_netlist(raw_json, args.top)

    print(f"[2/2] Sintetizando {args.top} con TMR=1 ...")
    tmr_json = run_yosys_stat(args.rtl, args.top, tmr_val=1)
    tmr_metrics = analyze_netlist(tmr_json, args.top)

    passed = print_report(args.top, base_metrics, tmr_metrics)

    report = {
        "top_module": args.top,
        "rtl_files": args.rtl,
        "tmr_0": base_metrics,
        "tmr_1": tmr_metrics,
        "overhead": {
            "flip_flops_factor": round(tmr_metrics["flip_flops"] / base_metrics["flip_flops"], 3)
            if base_metrics["flip_flops"]
            else None,
            "total_cells_factor": round(
                tmr_metrics["total_physical_cells"] / base_metrics["total_physical_cells"], 3
            )
            if base_metrics["total_physical_cells"]
            else None,
        },
        "anti_collapse_pass": passed,
    }

    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(f"\nReporte guardado en: {out_path}")

    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())