"""
RadLink-130 v4.1b - LibreLane Anti-MBU Triangular P&R Flow Runner (SKY130A @ 50 MHz)
Extracted from pnr/Radlinkv3.ipynb (Cell 65).
"""

import json
from pathlib import Path

from librelane.flows import Flow
from librelane.steps import OpenROADStep

PNR_DIR = Path(__file__).resolve().parent
TCL_PATH = PNR_DIR / "tmr_regions_v41b.tcl"
CFG_PATH = PNR_DIR / "config_v41b.json"

Classic = Flow.factory.get("Classic")


class ApplyTMRRegionsTri(OpenROADStep):
    id = "Custom.ApplyTMRRegionsTri"
    name = "Apply Anti-MBU Triangular TMR Regions"

    def get_script_path(self):
        return str(TCL_PATH)


class ClassicAntiMBUTri(Classic):
    Steps = []
    for s in Classic.Steps:
        if s.id == "OpenROAD.GlobalPlacement":
            Steps.append(ApplyTMRRegionsTri)
        Steps.append(s)


def load_config(rtl_dir: Path | None = None) -> dict:
    raw = json.loads(CFG_PATH.read_text(encoding="utf-8"))
    raw.pop("_metadata", None)
    if rtl_dir is not None:
        raw["VERILOG_FILES"] = sorted(str(p) for p in rtl_dir.glob("*.v"))
    else:
        raw["VERILOG_FILES"] = [str((PNR_DIR / f).resolve()) for f in raw["VERILOG_FILES"]]
    return raw


if __name__ == "__main__":
    tag = "radlink_v41b_50mhz_tri"
    work_dir = PNR_DIR / f"runs_{tag}"
    work_dir.mkdir(exist_ok=True)
    cfg = load_config()
    flow = ClassicAntiMBUTri(cfg, design_dir=str(work_dir))
    flow.start(tag=tag, overwrite=True)
