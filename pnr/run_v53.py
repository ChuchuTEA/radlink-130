"""RadLink-130 v5.3, RTL to GDS in LibreLane (Colab or local): SKY130A, 50 MHz, 20 parts, each one with its box and its clock tree.

    python pnr/run_v53.py [work folder] ['{"SETTING": value}']

This makes gds/radlink_v53.gds.gz in a bit more than an hour. The current layout, v5.3.1, comes from run_v531.py. Two lines of local/config_v53.json need a word:
* The clock pin feeds the 20 trees through 2.2 mm of wire, 0.44 pF in all. The analysis takes a source as strong as clkbuf_16. With the default one,
  inv_2, the clock gets to the whole chip more than 2 ns later in the slowest corner. The registers do not mind, but tx_busy comes out too late.
* tx_valid, tx_c1 and tx_c2 get no buffer after the last vote. The chip reads them back, and this way it reads the pin itself.
  The input pins get none either: it would be shared by the three samplers.
"""
import json
import sys
from pathlib import Path

from parts_flow import run

HERE = Path(__file__).resolve().parent
# The wires come out slower than the estimate from which the repair steps work, so they are asked for some margin. More margin (3, 0.25, 60, 60, 50, 50)
# halves the pins with a slow transition and leaves the slowest corner with +1.06 ns instead of +1.63
SETTINGS = dict(PL_RESIZER_SETUP_SLACK_MARGIN=1.5, PL_RESIZER_HOLD_SLACK_MARGIN=0.2, DESIGN_REPAIR_MAX_SLEW_PCT=50, DESIGN_REPAIR_MAX_CAP_PCT=50,
                GRT_DESIGN_REPAIR_MAX_SLEW_PCT=40, GRT_DESIGN_REPAIR_MAX_CAP_PCT=40, DRT_ANTENNA_REPAIR_ITERS=10,
                GRT_ALLOW_CONGESTION=True)               # the detailed router solves what little is left


def v53(work="run_v53", settings="{}", pdk_root=None, to=None):
    return run(HERE / "local/config_v53.json", work, "v53", pdk_root, to, **{**SETTINGS, **json.loads(settings)})


if __name__ == "__main__":
    print(v53(*sys.argv[1:3]))
