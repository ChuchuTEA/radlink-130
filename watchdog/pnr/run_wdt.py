"""Watchdog, RTL to GDS in LibreLane (Colab or local): SKY130A, 50 MHz, one column per lane.
    python watchdog/pnr/run_wdt.py [work folder]"""
import json, sys
from pathlib import Path
from librelane.flows import Flow
from librelane.steps import OpenROADStep

HERE = Path(__file__).resolve().parent
COLUMNS, TOP = (0.0, 0.249, 0.3765, 0.6235, 0.751, 1.0), 0.9         # fractions of the core: corridors of about 33 um
Classic = Flow.factory.get("Classic")


class LaneRegions(OpenROADStep):
    id = "Custom.LaneRegions"; name = "One region per lane"
    def get_script_path(self): return str(HERE / "regions.tcl")
    def run(self, state_in, **kwargs):
        kwargs, env = self.extract_env(kwargs); env["LANE_COLUMNS"] = " ".join(map(str, COLUMNS)); env["LANE_TOP"] = str(TOP)
        return super().run(state_in, env=env, **kwargs)


class LaneBuffers(LaneRegions):
    """Buffers added by the flow (clock, hold, repeaters) go back to the column of their lane."""
    id = "Custom.LaneBuffers"; name = "Buffers back to their lane"
    def get_script_path(self): return str(HERE.parents[1] / "pnr/local/lane_buffers.tcl")


ROUTE = next(s for s in Classic.Steps if s.id == "OpenROAD.GlobalRouting")
AFTER = {"OpenROAD.RepairDesignPostGPL": [LaneBuffers], "OpenROAD.ResizerTimingPostCTS": [LaneBuffers], "OpenROAD.RepairDesignPostGRT": [LaneBuffers, ROUTE]}


class LaneFlow(Classic):
    Steps = [p for s in Classic.Steps for p in ([LaneRegions] if s.id == "OpenROAD.GlobalPlacement" else []) + [s] + AFTER.get(s.id, [])]


def config():
    base = json.loads((HERE / "config.json").read_text())
    cfg = {k: base[k] for k in ("PDK", "CLOCK_PORT", "CLOCK_PERIOD", "SYNTH_PARAMETERS", "DESIGN_NAME", "SYNTH_STRATEGY", "EXTRA_EXCLUDED_CELLS", "FP_CORE_UTIL", "FP_ASPECT_RATIO", "PL_TARGET_DENSITY_PCT")}
    cfg["VERILOG_FILES"] = [str((HERE / f).resolve()) for f in base["VERILOG_FILES"]]; cfg["SYNTH_EXTRA_MAPPING_FILE"] = str((HERE / base["SYNTH_EXTRA_MAPPING_FILE"]).resolve())
    cfg.update(SYNTH_HIERARCHY_MODE="deferred_flatten", PL_RESIZER_HOLD_SLACK_MARGIN=0.15, DESIGN_REPAIR_MAX_SLEW_PCT=50, DESIGN_REPAIR_MAX_CAP_PCT=50,
               RUN_POST_GRT_DESIGN_REPAIR=True, GRT_DESIGN_REPAIR_MAX_SLEW_PCT=50, GRT_DESIGN_REPAIR_MAX_CAP_PCT=30)
    return cfg


def run(work, pdk_root=None):
    work = Path(work); work.mkdir(parents=True, exist_ok=True)
    LaneFlow(config(), design_dir=str(work), **({"pdk_root": pdk_root} if pdk_root else {})).start(tag="wdt", overwrite=True)
    return work / "runs/wdt/final"


if __name__ == "__main__": print(run(sys.argv[1] if len(sys.argv) > 1 else "run_wdt"))
