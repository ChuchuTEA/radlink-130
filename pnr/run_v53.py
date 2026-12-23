"""RadLink-130 v5.3, RTL to GDS in LibreLane (Colab or local): SKY130A, 50 MHz, 20 parts, each one with its box and its clock tree.

    python pnr/run_v53.py [work folder]

Second opinion on the published layout, which was made with pnr/local.
"""
import sys
from pathlib import Path

from parts_flow import run

HERE = Path(__file__).resolve().parent


def v53(work="run_v53", pdk_root=None, to=None):
    return run(HERE / "local/config_v53.json", work, "v53", pdk_root, to)


if __name__ == "__main__":
    print(v53(*sys.argv[1:2]))
