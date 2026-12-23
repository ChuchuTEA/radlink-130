"""LibreLane for a chip made of parts that have to be able to fail alone. It adds three things to the Classic flow: each part is placed in its own box,
gets its own clock tree, and takes back the buffers that the flow adds (repeaters, clock, hold), which otherwise end up next to another part."""
import json
from pathlib import Path

from librelane.flows import Flow
from librelane.steps import OpenROADStep

HERE = Path(__file__).resolve().parent
Classic = Flow.factory.get("Classic")
step = {s.id: s for s in Classic.Steps}


def parts_flow(parts):
    """parts: [[name, text that appears in the names of its cells, x0, y0, x1, y1, density], ...], in microns."""
    def with_parts(base, ident, title, tcl):
        class Step(base):
            id, name = ident, title

            def get_script_path(self):
                return str(HERE / tcl)

            def run(self, state_in, **kw):
                kw, env = self.extract_env(kw)
                env["PARTS"] = " ".join(str(x) for p in parts for x in p)
                return super().run(state_in, env=env, **kw)

        return Step

    regions = with_parts(OpenROADStep, "Custom.PartRegions", "One region for each part", "part_regions.tcl")
    buffers = with_parts(OpenROADStep, "Custom.PartBuffers", "Buffers back to their part", "local/part_buffers.tcl")
    cts = with_parts(step["OpenROAD.CTS"], "Custom.PartClocks", "One clock tree for each part", "part_clocks.tcl")
    steps = []
    for s in Classic.Steps:
        steps += [regions] if s.id == "OpenROAD.GlobalPlacement" else []
        steps.append(cts if s.id == "OpenROAD.CTS" else s)
        steps += [buffers] if s.id in ("OpenROAD.RepairDesignPostGPL", "OpenROAD.ResizerTimingPostCTS") else []
        steps += [buffers, step["OpenROAD.GlobalRouting"]] if s.id == "OpenROAD.RepairDesignPostGRT" else []       # moved, so routed again

    class PartsFlow(Classic):
        Steps = steps
        gating_config_vars = {k: v for k, v in Classic.gating_config_vars.items() if any(s.id == k for s in steps)}

    return PartsFlow


def run(config_file, work, tag, pdk_root=None, to=None, **extra):
    """config_file: the one of pnr/local/run_pnr.py. The keys that LibreLane needs different go in `extra`. Returns the folder with the results."""
    config_file, work = Path(config_file).resolve(), Path(work).resolve()
    base = json.loads(config_file.read_text(encoding="utf-8"))
    keep = ("PDK", "CLOCK_PORT", "CLOCK_PERIOD", "SYNTH_PARAMETERS", "DESIGN_NAME", "SYNTH_STRATEGY", "EXTRA_EXCLUDED_CELLS", "FP_SIZING", "DIE_AREA",
            "PL_TARGET_DENSITY_PCT")
    cfg = {k: base[k] for k in keep}
    cfg["VERILOG_FILES"] = [str((config_file.parent / f).resolve()) for f in base["VERILOG_FILES"]]
    cfg["SYNTH_EXTRA_MAPPING_FILE"] = str((config_file.parent / base["SYNTH_EXTRA_MAPPING_FILE"]).resolve())
    # Input buffers would be shared by several parts. The repeaters go back to their part, so adding one every so many microns is of no use
    cfg.update(SYNTH_HIERARCHY_MODE="deferred_flatten", DESIGN_REPAIR_BUFFER_INPUT_PORTS=False, PL_RESIZER_HOLD_SLACK_MARGIN=0.1,
               DESIGN_REPAIR_MAX_SLEW_PCT=50, DESIGN_REPAIR_MAX_CAP_PCT=50, RUN_POST_GRT_DESIGN_REPAIR=True,
               GRT_DESIGN_REPAIR_MAX_SLEW_PCT=40, GRT_DESIGN_REPAIR_MAX_CAP_PCT=40)
    cfg.update(extra)
    work.mkdir(parents=True, exist_ok=True)
    parts_flow(base["_parts"])(cfg, design_dir=str(work), **({"pdk_root": pdk_root} if pdk_root else {})).start(tag=tag, overwrite=True, to=to)
    return work / "runs" / tag / "final"
