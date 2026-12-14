"""
RadLink-130 v5.0 - LibreLane Anti-MBU Triangular P&R Flow Runner (SKY130A @ 50 MHz)
Compatible con Google Colab (usando /content/radlink_rtl_v5.zip) y ejecucion local con LibreLane.
"""

import glob
import json
import math
import re
import zipfile
from pathlib import Path

from librelane.flows import Flow
from librelane.steps import OpenROADStep

PNR_DIR = Path(__file__).resolve().parent
TCL_PATH = PNR_DIR / "tmr_regions_v5.tcl"
CFG_PATH = PNR_DIR / "config_v5.json"

Classic = Flow.factory.get("Classic")


class ApplyTMRRegionsV5(OpenROADStep):
    id = "Custom.ApplyTMRRegionsV5"
    name = "Apply Anti-MBU Triangular TMR Regions (v5.0)"

    def get_script_path(self):
        return str(TCL_PATH)


class ClassicAntiMBUV5(Classic):
    Steps = []
    for s in Classic.Steps:
        if s.id == "OpenROAD.GlobalPlacement":
            Steps.append(ApplyTMRRegionsV5)
        Steps.append(s)


def load_config(rtl_dir: Path | None = None) -> dict:
    raw = json.loads(CFG_PATH.read_text(encoding="utf-8"))
    raw.pop("_notes", None)
    if rtl_dir is not None:
        raw["VERILOG_FILES"] = sorted(str(p) for p in rtl_dir.glob("*.v"))
    else:
        raw["VERILOG_FILES"] = [str((PNR_DIR / f).resolve()) for f in raw["VERILOG_FILES"]]
    return raw


def audit_def_antimbu(def_path: Path) -> None:
    def_txt = def_path.read_text(errors="ignore")
    m_unit = re.search(r"UNITS DISTANCE MICRONS (\d+)", def_txt)
    dbu = float(m_unit.group(1)) if m_unit else 1000.0
    lanes = {"a": [], "b": [], "c": []}
    for m in re.finditer(r"-\s+(\S+)\s+(sky130_fd_sc_hd__df\S+).*?\(\s*(-?\d+)\s+(-?\d+)\s*\)", def_txt, re.S):
        name, _, x, y = m.groups()
        xu, yu = int(x) / dbu, int(y) / dbu
        if "u_lane_a" in name or "u_pipe_a" in name:
            lanes["a"].append((xu, yu))
        elif "u_lane_b" in name or "u_pipe_b" in name:
            lanes["b"].append((xu, yu))
        elif "u_lane_c" in name or "u_pipe_c" in name:
            lanes["c"].append((xu, yu))

    def min_dist(p1, p2):
        if not p1 or not p2:
            return None
        return min(math.hypot(a[0] - b[0], a[1] - b[1]) for a in p1 for b in p2)

    print(f"\n--- Auditoria espacial anti-MBU v5.0 ({def_path.name}) ---")
    print(f"FFs ubicados: lane_a={len(lanes['a'])} | lane_b={len(lanes['b'])} | lane_c={len(lanes['c'])}")
    for k1, k2 in [("a", "b"), ("b", "c"), ("a", "c")]:
        d = min_dist(lanes[k1], lanes[k2])
        print(f"Distancia minima FF lane_{k1} <-> lane_{k2}: {d:.2f} um" if d is not None else f"lane_{k1} <-> lane_{k2}: N/A")


def run_v5(rtl_zip: Path | None = None, work_root: Path | None = None) -> None:
    tag = "radlink_v5_50mhz_tri"
    base_dir = work_root if work_root is not None else PNR_DIR
    work_dir = base_dir / f"runs_{tag}"
    work_dir.mkdir(parents=True, exist_ok=True)

    rtl_dir = None
    if rtl_zip is not None and rtl_zip.exists():
        rtl_dir = base_dir / "rtl_v5"
        rtl_dir.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(rtl_zip, "r") as z:
            z.extractall(rtl_dir)

    cfg = load_config(rtl_dir=rtl_dir)
    assert len(cfg["VERILOG_FILES"]) == 13, f"Esperaba 13 archivos RTL v5.0, encontre {len(cfg['VERILOG_FILES'])}"

    flow = ClassicAntiMBUV5(cfg, design_dir=str(work_dir))
    flow.start(tag=tag, overwrite=True)

    def_files = sorted(glob.glob(f"{work_dir}/**/final/def/*.def", recursive=True))
    if def_files:
        audit_def_antimbu(Path(def_files[-1]))


if __name__ == "__main__":
    colab_zip = Path("/content/radlink_rtl_v5.zip")
    if colab_zip.exists():
        run_v5(rtl_zip=colab_zip, work_root=Path("/content"))
    else:
        run_v5()
