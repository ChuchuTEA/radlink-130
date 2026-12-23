"""RadLink-130 v5.3, RTL to GDS in LibreLane (Colab or local): SKY130A, 50 MHz, 20 parts, each one with its box and its clock tree.

    python pnr/run_v53.py [work folder] ['{"SETTING": value}']

Second opinion on the published layout, which was made with pnr/local.
"""
import json
import sys
from pathlib import Path

from parts_flow import run

HERE = Path(__file__).resolve().parent
SETTINGS = dict(
    # The clock pin feeds the 20 trees through 3 mm of wire, 0.45 pF. The default source, inv_2, takes 2.3 ns to move that in the slowest corner
    SYNTH_CLK_DRIVING_CELL="sky130_fd_sc_hd__clkbuf_16/X",
    # The wires come out slower than the estimate from which the repair steps work
    PL_RESIZER_SETUP_SLACK_MARGIN=3, PL_RESIZER_HOLD_SLACK_MARGIN=0.2, DESIGN_REPAIR_MAX_SLEW_PCT=60, DESIGN_REPAIR_MAX_CAP_PCT=60,
    GRT_DESIGN_REPAIR_MAX_SLEW_PCT=50, GRT_DESIGN_REPAIR_MAX_CAP_PCT=50, DRT_ANTENNA_REPAIR_ITERS=10)


def v53(work="run_v53", settings="{}", pdk_root=None, to=None):
    return run(HERE / "local/config_v53.json", work, "v53", pdk_root, to, **{**SETTINGS, **json.loads(settings)})


if __name__ == "__main__":
    print(v53(*sys.argv[1:3]))
