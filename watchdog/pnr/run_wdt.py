"""Watchdog, RTL to GDS in LibreLane (Colab or local): SKY130A, 50 MHz, six parts, each one with its box and its clock tree.
    python watchdog/pnr/run_wdt.py [work folder]"""
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "pnr"))
from parts_flow import run  # noqa: E402


def wdt(work="run_wdt", pdk_root=None, to=None):
    return run(HERE / "config.json", work, "wdt", pdk_root, to)


if __name__ == "__main__":
    print(wdt(*sys.argv[1:2]))
