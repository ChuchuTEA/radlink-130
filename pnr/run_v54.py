"""RadLink-130 v5.4, RTL to GDS in LibreLane (Colab or local): SKY130A, 50 MHz, 20 parts, each one with its box and its clock tree.

    python pnr/run_v54.py [work folder] ['{"SETTING": value}'] ['{"SETTING": value}' only for the last routing]
"""
import json
import sys

from parts_flow import run
from run_v53 import HERE, SETTINGS

BIGGER, LAST = None, None
# The slow corners of the flow are all at 100 C, and at 1.60 V slow transistors are slower in the cold: that corner goes with the other nine in the final analysis,
# and the steps that place and route work with the nine
LIBRARY = "pdk_dir::libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__{}.lib"
CORNERS = ("tt_025C_1v80", "ss_100C_1v60", "ff_n40C_1v95", "ss_n40C_1v60")
COLD = dict(LIB={f"*_{c}": [LIBRARY.format(c)] for c in CORNERS}, STA_CORNERS=[f"{w}_{c}" for w in ("nom", "min", "max") for c in CORNERS],
            PNR_CORNERS=[f"{w}_{c}" for w in ("nom", "min", "max") for c in CORNERS[:3]])


def v54(work="run_v54", settings="{}", last="null", pdk_root=None, to=None):
    settings = {"BIGGER": BIGGER, **SETTINGS, **COLD, **json.loads(settings)}
    bigger = settings.pop("BIGGER")
    return run(HERE / "local/config_v54.json", work, "v54", pdk_root, to, bigger and HERE / bigger, LAST if last == "null" else json.loads(last), **settings)


if __name__ == "__main__":
    print(v54(*sys.argv[1:4]))
