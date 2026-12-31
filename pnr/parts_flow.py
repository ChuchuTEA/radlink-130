"""LibreLane for a chip made of parts that have to be able to fail alone. It changes three things in the Classic flow: each part is placed in its own
box, gets its own clock tree, and takes back the buffers that the flow adds (repeaters, clock, hold), which otherwise end up next to another part."""
import json
import subprocess
import sys
from pathlib import Path

from librelane.flows import Flow
from librelane.steps import OpenROADStep

HERE = Path(__file__).resolve().parent
Classic = Flow.factory.get("Classic")
step = {s.id: s for s in Classic.Steps}


def parts_flow(parts, placer, bigger=None, last=None, jumpers=False, middle=0):
    """parts: [[name, text that appears in the names of its cells, x0, y0, x1, y1, density], ...], in microns. placer: local/place_parts.c, compiled.
    bigger: a list of cells to change for a bigger size of the same one, see local/bigger_cells.tcl. last: settings only for the last global routing. jumpers: antennas
    without diodes where they would take a wire of one part inside another one, see local/antennas.tcl. middle: see local/place_parts.c."""
    def with_parts(base, ident, title, tcl=None, **settings):
        class Step(base):
            id, name = ident, title

            def get_script_path(self):
                return str(HERE / tcl) if tcl else super().get_script_path()

            def run(self, state_in, **kw):
                kw, env = self.extract_env(kw)
                env["PARTS"], env["PLACE_PARTS_BIN"], env["PART_MARGIN"] = " ".join(str(x) for p in parts for x in p), str(placer), "8"
                env["BIGGER_CELLS"], env["PARTS_TCL"], env["MIDDLE"] = str(bigger), str(HERE / "local/parts.tcl"), str(middle)
                env["PYTHON"], env["ANTENNAS_PY"] = sys.executable, str(HERE / "antennas.py")
                return super().run(state_in, env=env, **kw)

            def prepare_env(self, env, state):
                return {**super().prepare_env(env, state), **settings}

        return Step

    # The placer of OpenROAD diverges with regions as small as a sampler, so this one is ours: annealing, 109 lines of C
    new = {"OpenROAD.GlobalPlacement": with_parts(step["OpenROAD.GlobalPlacement"], "Custom.PlaceParts", "One box for each part", "local/place_parts.tcl"),
           "OpenROAD.CTS": with_parts(step["OpenROAD.CTS"], "Custom.PartClocks", "One clock tree for each part", "part_clocks.tcl")}
    back = with_parts(OpenROADStep, "Custom.PartBuffers", "Buffers back to their part", "local/part_buffers.tcl")
    size = [with_parts(OpenROADStep, "Custom.BiggerCells", "Bigger drivers for the slow wires", "local/bigger_cells.tcl")] if bigger else []
    if jumpers:
        low, last = dict(RT_MAX_LAYER="met4"), {**(last or {}), "RT_MAX_LAYER": "met4"}
        new.update({s: with_parts(step[s], s, step[s].name, **low) for s in ("OpenROAD.GlobalRouting", "OpenROAD.RepairDesignPostGRT")})
        new["OpenROAD.RepairAntennasPostGRT"] = with_parts(step["OpenROAD.GlobalRouting"], "Custom.Antennas", "Antennas, with no part inside another", "local/antennas.tcl")
        after = step["OpenROAD.RepairAntennasPostDRT"].Steps[0]
        new["OpenROAD.RepairAntennasPostDRT"] = with_parts(after, "Custom.AntennasPostDRT", "The same, on the final wires", "local/antennas.tcl", AFTER_ROUTING="1")
    route = with_parts(step["OpenROAD.GlobalRouting"], "Custom.LastRouting", "Global routing, the last one", **last) if last else step["OpenROAD.GlobalRouting"]
    steps = []
    for s in Classic.Steps:
        if s.id.startswith("OpenROAD.STAMidPNR"):   # only a report, and in LibreLane 3.1.1 it stops with more than one corner
            continue
        steps.append(new.get(s.id, s))
        steps += [back] if s.id in ("OpenROAD.RepairDesignPostGPL", "OpenROAD.ResizerTimingPostCTS") else []
        steps += [back, *size, route] if s.id == "OpenROAD.RepairDesignPostGRT" else []       # moved, so routed again

    class PartsFlow(Classic):
        Steps = steps
        gating_config_vars = {k: v for k, v in Classic.gating_config_vars.items() if any(s.id == k for s in steps)}

    return PartsFlow


def run(config_file, work, tag, pdk_root=None, to=None, bigger=None, last=None, jumpers=False, **extra):
    """config_file: the one of pnr/local/run_pnr.py. The keys that LibreLane needs different go in `extra`; there, `_parts` and `_middle` replace the ones of the file.
    Returns the folder with the results."""
    config_file, work = Path(config_file).resolve(), Path(work).resolve()
    work.mkdir(parents=True, exist_ok=True)
    # The kind of processor is fixed (any PC since 2013) because the compiler of each system picks another one, the sums round differently and the cells
    # end up somewhere else. This way the layout is the same everywhere
    subprocess.run(["gcc", "-O3", "-ffast-math", "-march=x86-64-v3", "-o", str(work / "place_parts"), str(HERE / "local/place_parts.c"), "-lm"], check=True)
    base = {**json.loads(config_file.read_text(encoding="utf-8")), **{k: extra.pop(k) for k in list(extra) if k.startswith("_")}}
    keep = ("PDK", "CLOCK_PORT", "CLOCK_PERIOD", "SYNTH_PARAMETERS", "DESIGN_NAME", "SYNTH_STRATEGY", "EXTRA_EXCLUDED_CELLS", "FP_SIZING", "DIE_AREA",
            "PL_TARGET_DENSITY_PCT", "SYNTH_CLK_DRIVING_CELL", "RSZ_DONT_TOUCH_RX")
    cfg = {k: base[k] for k in keep if k in base}
    cfg["VERILOG_FILES"] = [str((config_file.parent / f).resolve()) for f in base["VERILOG_FILES"]]
    cfg["SYNTH_EXTRA_MAPPING_FILE"] = str((config_file.parent / base["SYNTH_EXTRA_MAPPING_FILE"]).resolve())
    # Input buffers would be shared by several parts. The repeaters go back to their part, so adding one every so many microns is of no use
    cfg.update(SYNTH_HIERARCHY_MODE="deferred_flatten", DESIGN_REPAIR_BUFFER_INPUT_PORTS=False, PL_RESIZER_HOLD_SLACK_MARGIN=0.1,
               DESIGN_REPAIR_MAX_SLEW_PCT=50, DESIGN_REPAIR_MAX_CAP_PCT=50, RUN_POST_GRT_DESIGN_REPAIR=True,
               GRT_DESIGN_REPAIR_MAX_SLEW_PCT=40, GRT_DESIGN_REPAIR_MAX_CAP_PCT=40)
    cfg.update(extra)
    parts_flow(base["_parts"], work / "place_parts", bigger, last, jumpers, base.get("_middle", 0))(cfg, design_dir=str(work), **({"pdk_root": pdk_root} if pdk_root else {})).start(tag=tag, overwrite=True, to=to)
    return work / "runs" / tag / "final"
