#!/usr/bin/env python3
"""The antenna rule once more, on the masks. KLayout reads the GDS and works out what is connected to what; nothing comes from OpenROAD, which made the layout and says that it is fine.

    python pnr/antennas.py [chip.gds]     by default gds/radlink_v54.gds.gz. It needs PDK_ROOT and the package klayout of Python

While a metal is etched, each piece of wire collects charge, and it only has what hangs from it through the layers that are already there. If that is a gate and nothing else, the side of the
wire can be 400 times the gate at most (75 in li1); for a contact, its area counts, and the limit is 3 or 6. With a junction, which lets the charge go, it is 2,609 or more. The numbers come from
the technology file of the PDK. v5.4 does two things that need checking in another way: wires that go up to met5 just before they arrive, and gates that are there only to add area.
"""
import argparse
import os
import re
import sys
from pathlib import Path

import klayout.db as k

ROOT = Path(__file__).resolve().parents[1]
LAYERS = {"diff": (65, 20), "poly": (66, 20), "licon": (66, 44), "li1": (67, 20), "mcon": (67, 44), "met1": (68, 20), "via": (68, 44), "met2": (69, 20), "via2": (69, 44),
          "met3": (70, 20), "via3": (70, 44), "met4": (71, 20), "via4": (71, 44), "met5": (72, 20)}
STACK = ["li1", "mcon", "met1", "via", "met2", "via2", "met3", "via3", "met4", "via4", "met5"]


def rules(text):
    """{layer: (thickness, or None if what counts is the area, limit without a junction, limit with one, and how much it grows with each square micron of it)}"""
    out = {}
    for name, body in re.findall(r"\nLAYER (\S+)\n(.*?)\nEND \1", text, re.S):
        m = re.search(r"ANTENNADIFF(SIDE)?AREARATIO PWL \( \( 0 (\S+) \) \( \S+ \S+ \) \( (\S+) (\S+) \) \( (\S+) (\S+) \) \)", body)
        if m:
            alone, x0, y0, x1, y1 = map(float, m.groups()[1:])
            out[name] = (float(re.search(r"THICKNESS (\S+)", body)[1]) if m[1] else None, alone, y0 - x0 * (y1 - y0) / (x1 - x0), (y1 - y0) / (x1 - x0))
    return out


def check(gds, rule):
    """[(layer, with a junction, shape of the wire in microns)] of every piece that breaks the rule."""
    layout = k.Layout()
    layout.read(str(gds))
    bad = []
    for n, name in enumerate(STACK):
        nets = k.LayoutToNetlist(k.RecursiveShapeIterator(layout, layout.top_cell(), []))
        nets.threads = os.cpu_count()
        shape = {x: nets.make_polygon_layer(layout.layer(*LAYERS[x]), x) for x in ["diff", "poly", "licon"] + STACK[:n + 1]}
        gate, junction = shape["diff"] & shape["poly"], shape["diff"] - shape["poly"]
        nets.register(gate, "gate")
        nets.register(junction, "junction")
        chain = ["licon"] + STACK[:n + 1]
        for r in [gate, junction, shape["poly"]] + [shape[x] for x in chain]:
            nets.connect(r)
        nets.connect(gate, shape["poly"])
        nets.connect(shape["poly"], shape["licon"])
        nets.connect(junction, shape["licon"])
        for a, b in zip(chain, chain[1:]):
            nets.connect(shape[a], shape[b])
        nets.extract_netlist()
        thick, alone, helped, more = rule[name]
        how = (0.0, thick) if thick else (1.0, 0.0)
        for limit, with_junction, junctions in ((alone, False, [junction]), (helped, True, [[junction, more]])):
            r = nets.antenna_check(gate, 1.0, 0.0, shape[name], *how, limit, junctions)
            bad += [(name, with_junction, p.to_dtype(layout.dbu)) for p in r.each_merged()]
        print(f"{name}: {sum(b[0] == name for b in bad)}", flush=True)
    return bad


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("gds", nargs="?", default=ROOT / "gds/radlink_v54.gds.gz")
    a = ap.parse_args()
    tlef = Path(os.environ["PDK_ROOT"]) / "sky130A/libs.ref/sky130_fd_sc_hd/techlef/sky130_fd_sc_hd__nom.tlef"
    bad = check(a.gds, rules(tlef.read_text()))
    for name, junction, p in bad[:40]:
        print(f"  {name}, {'with' if junction else 'without'} a junction: {p.bbox()}")
    print(f"pieces of wire that break the antenna rule: {len(bad)}")
    sys.exit(bool(bad))


if __name__ == "__main__":
    main()
