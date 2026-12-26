import argparse
import datetime
import json
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

SUITE_GROUPS = {
    "v1": [
        "fv_tmr_voter.sby",
        "fv_spi_slave.sby",
        "fv_frame_fifo.sby",
        "fv_radlink_top.sby",
        "fv_radlink_soc.sby",
    ],
    "v2": [
        "fv_ecc_secded.sby",
        "fv_frame_fifo_ecc.sby",
        "fv_soc_v1_v2.sby",
        "fv_radlink_soc_v2.sby",
    ],
    "v3": [
        "fv_crc16_ccitt.sby",
        "fv_telemetry_tmr.sby",
        "fv_radlink_soc_v3.sby",
    ],
    "v4": [
        "fv_frame_fifo_ecc_v4.sby",
        "fv_telemetry_v4_tmr.sby",
        "fv_radlink_soc_v4.sby",
    ],
    "v5": [
        "fv_telemetry_v5_tmr.sby",
        "fv_tx_crc_v5.sby",
        "fv_frame_fifo_ecc_v5.sby",
        "fv_radlink_soc_v5.sby",
    ],
    "v51": [
        "fv_heal_v51.sby",
        "fv_fifo_v51.sby",
        "fv_telemetry_v51.sby",
        "fv_tx_equiv_v51.sby",
        "fv_framer_v51.sby",
    ],
    "v52": [
        "fv_rama_v52.sby",
        "fv_cura_v52.sby",
        "fv_fifo_v52.sby",
        "fv_telemetry_v52.sby",
        "fv_tx_equiv_v52.sby",
        "fv_framer_v52.sby",
    ],
    # The blocks that v5.3 did not change keep their v52 suites. fv_async_v52 is a control: the same question asked to v5.2, and it has to fail
    "v53": [
        "fv_parts_v53.sby",
        "fv_cura_v53.sby",
        "fv_fifo_v53.sby",
        "fv_start_v53.sby",
        "fv_async_v52.sby",
    ],
    "v54": [
        "fv_parts_v54.sby",
        "fv_cura_v54.sby",
        "fv_fifo_v54.sby",
        "fv_start_v54.sby",
        "fv_odd_v54.sby",
    ],
}

DONE_RE = re.compile(r"\[([^\]]+)\]\s+DONE\s+\((\w+),\s*rc=(\d+)\)")


def discover_suites(only: str) -> list[tuple[str, Path]]:
    formal_dir = Path("formal")
    all_sby = {p.name: p for p in sorted(formal_dir.glob("*.sby"))}
    if not all_sby:
        raise SystemExit("No se encontraron archivos .sby en formal\\")

    ordered: list[tuple[str, Path]] = []
    seen: set[str] = set()

    for ver, names in SUITE_GROUPS.items():
        for name in names:
            if name in all_sby:
                ordered.append((ver, all_sby[name]))
                seen.add(name)

    # Cualquier suite nueva no listada explicitamente se clasifica por sufijo o como "other"
    for name, path in all_sby.items():
        if name not in seen:
            m = re.search(r"_(v\d+)(?:_|\.sby$)", name)
            ver = m.group(1) if m else "other"
            ordered.append((ver, path))

    if only == "all":
        return ordered
    return [(ver, p) for ver, p in ordered if ver == only]


def needs_formal_cwd(sby_path: Path) -> bool:
    text = sby_path.read_text(encoding="utf-8", errors="replace")
    return "../rtl/" in text or "..\\rtl\\" in text


def run_suite(sby_bin: str, version: str, sby_path: Path) -> dict:
    t0 = time.perf_counter()
    if needs_formal_cwd(sby_path):
        cwd = sby_path.parent
        cmd = [sby_bin, "-f", sby_path.name]
    else:
        cwd = Path.cwd()
        cmd = [sby_bin, "-f", str(sby_path)]

    proc = subprocess.run(
        cmd,
        cwd=str(cwd),
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        errors="replace",
    )
    elapsed = round(time.perf_counter() - t0, 2)

    tasks = []
    stem = sby_path.stem
    for m in DONE_RE.finditer(proc.stdout):
        raw_name = Path(m.group(1)).name
        task_name = raw_name[len(stem) + 1 :] if raw_name.startswith(stem + "_") else raw_name
        tasks.append(
            {
                "task": task_name,
                "status": m.group(2),
                "rc": int(m.group(3)),
            }
        )

    tasks_passed = sum(1 for t in tasks if t["rc"] == 0)  # rc 0: the result that the suite expects
    ok = (proc.returncode == 0) and (len(tasks) > 0) and (tasks_passed == len(tasks))

    return {
        "suite": stem,
        "version": version,
        "file": sby_path.as_posix(),
        "status": "PASS" if ok else "FAIL",
        "returncode": proc.returncode,
        "elapsed_sec": elapsed,
        "tasks_passed": tasks_passed,
        "tasks_total": len(tasks),
        "tasks": tasks,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="RadLink-130 Formal Verification Runner (v1 - v5+)")
    parser.add_argument(
        "--only",
        choices=["all", "v1", "v2", "v3", "v4", "v5", "v51", "v52", "v53", "v54"],
        default="all",
        help="Filtrar suites a ejecutar",
    )
    args = parser.parse_args()

    sby_bin = shutil.which("sby")
    if not sby_bin:
        print("ERROR: 'sby' no esta en PATH. Corre este script desde la consola de OSS CAD Suite.")
        return 1

    suites = discover_suites(args.only)
    print(f"\nRadLink-130 Formal Audit | Suites a ejecutar: {len(suites)} (modo: {args.only})")
    print("-" * 78)

    results = []
    t_all = time.perf_counter()

    for idx, (ver, path) in enumerate(suites, 1):
        print(f"[{idx}/{len(suites)}] ({ver}) {path.stem} ... ", end="", flush=True)
        res = run_suite(sby_bin, ver, path)
        results.append(res)
        print(
            f"{res['status']} "
            f"({res['tasks_passed']}/{res['tasks_total']} tareas, {res['elapsed_sec']:.1f}s)"
        )

    total_elapsed = round(time.perf_counter() - t_all, 2)
    passed_suites = sum(1 for r in results if r["status"] == "PASS")
    total_tasks = sum(r["tasks_total"] for r in results)
    passed_tasks = sum(r["tasks_passed"] for r in results)
    all_passed = passed_suites == len(results)

    print("\n" + "=" * 78)
    print(f"{'Suite':<26} | {'Ver':^4} | {'Tareas':^10} | {'Tiempo':>8} | {'Estado':^6}")
    print("-" * 78)
    for r in results:
        t_str = f"{r['tasks_passed']}/{r['tasks_total']}"
        print(
            f"{r['suite']:<26} | {r['version']:^4} | {t_str:^10} | "
            f"{r['elapsed_sec']:>7.1f}s | {r['status']:^6}"
        )
    print("-" * 78)
    print(
        f"TOTAL: {passed_suites}/{len(results)} suites PASS | "
        f"{passed_tasks}/{total_tasks} tareas PASS | {total_elapsed:.1f}s"
    )
    print("=" * 78)

    audit = {
        "project": "RadLink-130",
        "timestamp_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "mode": args.only,
        "summary": {
            "suites_passed": passed_suites,
            "suites_total": len(results),
            "tasks_passed": passed_tasks,
            "tasks_total": total_tasks,
            "all_passed": all_passed,
            "elapsed_sec": total_elapsed,
        },
        "suites": results,
    }

    # Correr un solo grupo no pisa la auditoria completa
    out_path = Path("gen/formal_audit.json" if args.only == "all" else f"gen/formal_audit_{args.only}.json")
    out_path.parent.mkdir(exist_ok=True)
    out_path.write_text(json.dumps(audit, indent=2), encoding="utf-8")
    print(f"Reporte guardado en: {out_path}\n")

    return 0 if all_passed else 1


if __name__ == "__main__":
    sys.exit(main())
