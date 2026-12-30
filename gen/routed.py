#!/usr/bin/env python3
"""The proof of tools/lanecheck.py on the two chips as they left the router: every part lost, one at a time, and what the cells of no part can do on their own.

    python gen/routed.py radlink          pnr/resultados/v5.4.nl.v.gz, a minute and a half
    python gen/routed.py watchdog         watchdog/results/wdt_top.nl.v.gz

It needs yosys and yices. The functions of the cells are in examples/published/lib, so there is no need for the PDK. With PDK_ROOT it also measures
the distance between parts, in the DEF, and it fails if two of them are closer than 20 microns, or if an antenna diode puts a wire of one part inside another one.
Up to v5.3.1 nobody looked at those diodes, and there are some: there they are counted, and no more. More options, such as --brief, go to lanecheck.
"""
import argparse
import json
import os
import subprocess
import sys
import tempfile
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
    ap.add_argument("--json")
    a, more = ap.parse_known_args()
    netlist, layout, options = CHIPS[a.chip]
    cmd = [sys.executable, ROOT / "tools/lanecheck.py", a.netlist or ROOT / netlist, "--liberty", os.environ.get("LIB") or ROOT / "examples/published/lib/sky130.lib", *options, "--attack"]
    if os.environ.get("PDK_ROOT"):
        lef = Path(os.environ["PDK_ROOT"]) / "sky130A/libs.ref/sky130_fd_sc_hd/lef"
        cmd += ["--def", a.layout or ROOT / layout, "--lef", lef / "sky130_fd_sc_hd.lef", lef / "sky130_ef_sc_hd.lef"]
    with tempfile.TemporaryDirectory() as d:
        out = Path(a.json or Path(d) / "out.json")
        bad = subprocess.run([*map(str, cmd), "--json", str(out), *more]).returncode
        j = json.loads(out.read_text()) if out.exists() else {}
    close = {**j.get("distance_between_parts", {}).get("closer", {}), **(j["antenna_diodes"].get("inside_another_part", {}) if a.chip == "radlink" and j.get("antenna_diodes") else {})}
    for n, m in sorted(close.items()):
        print(f"  too close: {n} - {m}")
    return bad or int(bool(close))


if __name__ == "__main__":
    sys.exit(main())
