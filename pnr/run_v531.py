"""RadLink-130 v5.3.1, RTL to GDS in LibreLane: the Verilog and the boxes of v5.3, with three changes in what moves the wires and in where they go.

    python pnr/run_v531.py [work folder] ['{"SETTING": value}']

This makes the published layout, gds/radlink_v531.gds.gz, in a bit more than an hour.
* Bigger cells for the slow wires. In v5.3, 1,854 pins had a transition above the 0.75 ns that we ask for in the slowest corner, and 53 of them above
  1.5 ns, the most that the library recommends. The repair steps of the flow put buffers halfway, and here each buffer goes back to its part, so some wires
  stay long. The list in local/bigger_v531.txt comes from the wires of the finished layout: margins/bigger.py makes it and takes care of the hold margin.
  The cells change right before the last routing.
* A more even clock. The wire from the pin to the 20 trees goes in met3 and up. In met1 and met2, with some five times the resistance, the clock got to some
  parts up to 0.1 ns before the others in the fastest corner, and that depended on the way that the router chose. And the tree of a sampler is shorter than
  the one of a lane, so its first cell is a slower one now.
* The last global routing sets aside 25 % of the room, instead of 30 %. It makes fewer detours, and the chip has 4 % less wire.
"""
import json
import sys

from parts_flow import run
from run_v53 import HERE, SETTINGS

BIGGER, LAST = "local/bigger_v531.txt", dict(RT_CLOCK_MIN_LAYER="met3", GRT_ADJUSTMENT=0.25)


def v531(work="run_v531", settings="{}", pdk_root=None, to=None, bigger=BIGGER, last=LAST):
    return run(HERE / "local/config_v53.json", work, "v531", pdk_root, to, bigger and HERE / bigger, last, **{**SETTINGS, **json.loads(settings)})


if __name__ == "__main__":
    print(v531(*sys.argv[1:3]))
