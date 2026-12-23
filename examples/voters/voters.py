#!/usr/bin/env python3
"""Two healthy lanes agree, and the vote blinks. Two voters at transistor level, with the SKY130 models, in ngspice.

    python examples/voters/voters.py        writes waves.csv, and says what a healthy register stores for each moment of the clock edge (about ten minutes)

Lanes A and C hold a 1. Lane B is lost, and it falls in the middle of the cycle. The first voter is the one of Ban and Naviner (NEWCAS 2010): if a and b
agree, b; if not, c. The second one is the majority cell of the library. Behind each of them there is a register that belongs to a healthy lane.
With a short wire between the XOR and the multiplexer nothing happens. With 20 fF, about 0.1 mm of wire, the multiplexer lets the lost lane through before
it knows that it has to look at the other one. It needs ngspice and PDK_ROOT."""
import csv
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SIGNALS = ["ck", "b", "n", "y_mux", "q_mux", "y_maj", "q_maj"]
DECK = """* two voters and a register behind each one. Lane B falls at 3 ns, and the clock edge comes {edge} ns later
.lib {pdk}/libs.tech/ngspice/sky130.lib.spice tt
.include {pdk}/libs.ref/sky130_fd_sc_hd/spice/sky130_fd_sc_hd.spice
Vdd vdd 0 1.8
Va ain 0 1.8
Vc cin 0 1.8
Vb bin 0 PWL(0 1.8 3n 1.8 3.05n 0)
Vk ck 0 PWL(0 0 1n 0 1.05n 1.8 2n 1.8 2.05n 0 {t0}n 0 {t1}n 1.8 9n 1.8)
Xa ain 0 0 vdd vdd a sky130_fd_sc_hd__buf_1
Xb bin 0 0 vdd vdd b sky130_fd_sc_hd__buf_1
Xc cin 0 0 vdd vdd c sky130_fd_sc_hd__buf_1
* the voter of Ban and Naviner, with {wire} fF of wire in the middle
Xx a b 0 0 vdd vdd n sky130_fd_sc_hd__xor2_1
Cn n 0 {wire}f
Xm b c n 0 0 vdd vdd y_mux sky130_fd_sc_hd__mux2_1
Xq ck y_mux 0 0 vdd vdd q_mux sky130_fd_sc_hd__dfxtp_1
* the majority cell
Xj a b c 0 0 vdd vdd y_maj sky130_fd_sc_hd__maj3_1
Xr ck y_maj 0 0 vdd vdd q_maj sky130_fd_sc_hd__dfxtp_1
.tran 5p 5n
.control
run
linearize {signals}
wrdata waves.dat {signals}
quit
.endc
.end
"""


def simulate(edge, wire=20.0):
    """Waveforms as [[time in ns after lane B falls, voltage of each signal], ...]."""
    pdk, sig = f"{os.environ['PDK_ROOT']}/sky130A", " ".join(f"v({s})" for s in SIGNALS)
    with tempfile.TemporaryDirectory() as d:
        Path(d, "v.sp").write_text(DECK.format(pdk=pdk, edge=edge, wire=wire, t0=f"{3 + edge:.3f}", t1=f"{3.05 + edge:.3f}", signals=sig))
        subprocess.run([os.environ.get("NGSPICE", "ngspice"), "-b", "v.sp"], cwd=d, check=True, capture_output=True)
        rows = [[float(x) for x in l.split()] for l in Path(d, "waves.dat").read_text().splitlines()]
    return [[1e9 * r[0] - 3, *r[1::2]] for r in rows]


def main():
    for wire in (5, 20):
        print(f"{wire:>2} fF in the select wire: the vote of the multiplexer goes down to {min(r[4] for r in simulate(1.5, wire) if r[0] > 0):.2f} V", flush=True)
    for edge in [0.1 * i for i in range(1, 9)]:
        last = simulate(edge)[-1]
        print(f"clock edge {edge:.1f} ns after lane B falls: the register behind the multiplexer stores {int(last[5] > 0.9)}, the one behind the majority cell {int(last[7] > 0.9)}", flush=True)
    with open(HERE / "waves.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["ns", *SIGNALS])
        w.writerows([[f"{r[0]:.3f}", *(f"{v:.3f}" for v in r[1:])] for r in simulate(0.45) if -0.3 < r[0] < 1.5])


if __name__ == "__main__":
    sys.exit(main())
