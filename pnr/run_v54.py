"""RadLink-130 v5.4, RTL to GDS in LibreLane 3.1.1 (Colab or local): SKY130A, 50 MHz, 20 parts, each one with its box and its clock tree.

    python pnr/run_v54.py [work folder] ['{"SETTING": value}'] ['{"SETTING": value}' only for the last routing]
    python pnr/run_v54.py [work folder] '{"BIGGER": "make"}'       makes local/bigger_v54.txt again before: it routes twice, in some two hours

The way is the one of v5.3.1 (run_v531.py): a list of bigger cells for the slow wires, which comes from the wires of a first layout (margins/bigger.py), a slower first
cell in the trees of the samplers, and routing that sets aside less room. What is new:
* The corner of -40 C and 1.60 V. The slow corners of the flow are all at 100 C, and with so little voltage slow transistors are slower in the cold. It is in the final
  analysis and in the list of bigger cells. The steps that place and route still work with the nine corners of the flow.
* No antenna diode takes a wire of one part inside another one. The router hangs them next to the gate that listens, so the wire of a lane that the other two hear had a
  diode, a piece of that lane, inside each of them: one particle there reaches two lanes. In v5.3.1 there are 32 of those. See local/antennas.tcl, and antennas.py, which
  checks the rule with another program.
* The boxes of the lanes end 16 microns lower, and those of the samplers are wider. The tools add buffers at those edges, and some went out and came near another part. The
  middle of each lane is emptier than its ends (_middle, in local/config_v54.json): the wires crowd there.
* The PDK of LibreLane 3.1.1 allows 58 small cells that the one of 3.0.19 leaves out. They stay out: with them, some pins are slow in nominal conditions too, and more wires
  have an antenna.
* The wire of the clock pin, which all the parts share, keeps its neighbours three times as far away.
* The repair steps ask for less margin. With 50 % of the slew, as in v5.3, OpenROAD.RepairDesignPostGPL (in LibreLane 3.0.19) did not end with this circuit: it added buffers
  until there was no memory left. With 60, 45, 40, 30 or 25 % it took seconds.
resultados/v5.4_variantes.json has the layouts that were tried.
"""
import json
import os
import subprocess
import sys
from pathlib import Path

from parts_flow import run
from run_v53 import HERE, SETTINGS

TOP = "radlink_soc_v54_top"
BIGGER, LAST = "local/bigger_v54.txt", dict(RT_CLOCK_MIN_LAYER="met3")
# How much of each metal the global routing sets aside. LibreLane takes 30 %, and the wires that cross the lane in the middle, which find no room, go around: up to a millimeter more
ROUTING = dict(GRT_ADJUSTMENT=0.25)
CLOCK = dict(NON_DEFAULT_RULES={"clock_pin": {"spacing": ["*3"], "width": ["*1"], "via": None}}, DRT_ASSIGN_NDR={"^clk$": "clock_pin"})
REPAIR = dict(DESIGN_REPAIR_MAX_SLEW_PCT=25, DESIGN_REPAIR_MAX_CAP_PCT=25)
# The leaves of the clock trees are clkbuf_8, as in v5.3. The PDK of LibreLane 3.1.1 takes clkbuf_16, and the clock spends a fifth more
CTS = dict(CTS_APPLY_NDR="none", CTS_CLK_BUFFERS=[f"sky130_fd_sc_hd__clkbuf_{n}" for n in (8, 4, 2)])
# There are nanoseconds to spare in the slow corners, and the hold is what gives in first if two of the 20 trees drift apart
HOLD = dict(PL_RESIZER_HOLD_SLACK_MARGIN=0.3)
# There are no pads here, and the libraries of the pads do not have the corner of -40 C and 1.60 V
NO_PADS = dict(PAD_LIBS={}, PAD_LEFS=[], PAD_GDS=[], PAD_VERILOG_MODELS=[], PAD_CDLS=[])
# Each round makes room for a few diodes and gates, and the wires that it moves may need one more
ANTENNAS = dict(DRT_ANTENNA_REPAIR_ITERS=20)
# The first layout only has to say how long each wire is: some wires may still touch each other
DRAFT = dict(DRT_OPT_ITERS=3, DRT_ANTENNA_REPAIR_ITERS=0, ERROR_ON_TR_DRC=False)
LIBRARY = "pdk_dir::libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__{}.lib"
CORNERS = [f"{w}_{c}" for w in ("nom", "min", "max") for c in ("tt_025C_1v80", "ss_100C_1v60", "ff_n40C_1v95", "ss_n40C_1v60")]
COLD = dict(LIB={f"*_{c}": [LIBRARY.format(c)] for c in ("tt_025C_1v80", "ss_100C_1v60", "ff_n40C_1v95", "ss_n40C_1v60")}, STA_CORNERS=CORNERS,
            PNR_CORNERS=[c for c in CORNERS if "ss_n40C" not in c])


def v54(work="run_v54", settings="{}", last="null", pdk_root=None, to=None):
    settings = {"BIGGER": BIGGER, **SETTINGS, **ROUTING, **ANTENNAS, **REPAIR, **CTS, **HOLD, **NO_PADS, **CLOCK, **COLD, **json.loads(settings)}
    bigger, config = settings.pop("BIGGER"), HERE / "local/config_v54.json"
    if bigger == "make":
        base, bigger = run(config, Path(work) / "first", "v54", pdk_root, "OpenROAD.RCX", jumpers=True, **{**settings, **DRAFT}), "local/bigger_v54.txt"
        env = {**os.environ, "PDK_ROOT": str(pdk_root or os.environ.get("PDK_ROOT") or Path.home() / ".ciel")}
        subprocess.run([sys.executable, HERE / "margins/bigger.py", "--top", TOP, "--netlist", base / f"nl/{TOP}.nl.v", "--def", base / f"def/{TOP}.def", "--cold", "1.3", "--hold", str(settings["PL_RESIZER_HOLD_SLACK_MARGIN"]), "--out", HERE / bigger], check=True, env=env)
    return run(config, work, "v54", pdk_root, to, bigger and HERE / bigger, LAST if last == "null" else json.loads(last), True, **settings)


if __name__ == "__main__":
    print(v54(*sys.argv[1:4]))
