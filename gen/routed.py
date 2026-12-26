#!/usr/bin/env python3
"""The proof of tools/lanecheck.py on the two chips as they left the router: every part lost, one at a time, and what the cells of no part can do on their own.

    python gen/routed.py radlink          pnr/resultados/v5.4.nl.v.gz, a minute and a half
    python gen/routed.py watchdog         watchdog/results/wdt_top.nl.v.gz

It needs yosys and yices. The functions of the cells are in examples/published/lib, so there is no need for the PDK. With PDK_ROOT it also measures
the distance between parts, in the DEF. More options, such as --json FILE, go to lanecheck.
"""
import argparse
import os
import subprocess
import sys
from pathlib import Path

import gates_v53
import gates_v54

ROOT = Path(__file__).resolve().parent.parent
CHIPS = {"radlink": ("pnr/resultados/v5.4.nl.v.gz", "gds/radlink_v54.def.gz", gates_v54.OPTIONS),
         "v5.3.1": ("pnr/resultados/v5.3.1.nl.v.gz", "gds/radlink_v531.def.gz", gates_v53.OPTIONS),
         "watchdog": ("watchdog/results/wdt_top.nl.v.gz", "watchdog/results/wdt_top.def.gz",
                      ["--top", "wdt_top", "--reset", "rst_n=0", "--part", r"u_(smp_[abc])\b", "--may-differ", r"u_lane_[abc]\.seu$|^dis_q\[", "--must", "sys_rst_n,pwr_cut,warn"])}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("chip", choices=CHIPS)
    ap.add_argument("--netlist")
    ap.add_argument("--def", dest="layout")
    a, more = ap.parse_known_args()
    netlist, layout, options = CHIPS[a.chip]
    cmd = [sys.executable, ROOT / "tools/lanecheck.py", a.netlist or ROOT / netlist, "--liberty", os.environ.get("LIB") or ROOT / "examples/published/lib/sky130.lib", *options, "--attack"]
    if os.environ.get("PDK_ROOT"):
        lef = Path(os.environ["PDK_ROOT"]) / "sky130A/libs.ref/sky130_fd_sc_hd/lef"
        cmd += ["--def", a.layout or ROOT / layout, "--lef", lef / "sky130_fd_sc_hd.lef", lef / "sky130_ef_sc_hd.lef"]
    return subprocess.run([*map(str, cmd), *more]).returncode


if __name__ == "__main__":
    sys.exit(main())
