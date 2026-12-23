"""RadLink-130 v5.3, RTL to GDS in LibreLane (Colab or local): SKY130A, 50 MHz, 20 parts, each one with its box and its clock tree.

    python pnr/run_v53.py [work folder]

Second opinion on the published layout, which was made with pnr/local.
"""
import sys
from pathlib import Path

from parts_flow import run

HERE = Path(__file__).resolve().parent


def v53(work="run_v53", pdk_root=None, to=None):
    # The wires come out slower than the estimate from which this step repairs: with the usual margin, the path to tx_busy missed by 1.7 ns in the slowest corner
    return run(HERE / "local/config_v53.json", work, "v53", pdk_root, to, PL_RESIZER_SETUP_SLACK_MARGIN=3, DESIGN_REPAIR_MAX_SLEW_PCT=60, DESIGN_REPAIR_MAX_CAP_PCT=60,
               GRT_DESIGN_REPAIR_MAX_SLEW_PCT=50, GRT_DESIGN_REPAIR_MAX_CAP_PCT=50)


if __name__ == "__main__":
    print(v53(*sys.argv[1:2]))
