#!/usr/bin/env python3
"""The 20 parts of the final layout lost, one by one, without lanecheck: its reader, its functions of the cells and its idea of the parts are not used.

    python gen/noise_v53.py [--netlist FILE] [--cycles 10000] [--only col[3]]      some minutes with two cores

Icarus Verilog simulates the netlist that left the router with the Verilog models of the cells that SkyWater publishes. Since the power comes on, every output of
every cell of the lost part is noise that changes some ten times per cycle, clock tree included. Next to it runs a healthy chip with the same inputs, while a host
loads frames by SPI and the chip sends them. The pins of the frame are compared all the time, every quarter of a nanosecond. As a control, two parts are lost at once:
then the pins have to differ, or this test could not see anything.
It needs iverilog, and PDK_ROOT (or PDK_VERILOG, the folder of the PDK with the models).
"""
import argparse
import os
import re
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "notebook"))
import second_opinion as so  # noqa: E402

TOP, INPUTS = "radlink_soc_v53_top", ["clk", "rst_n", "tx_en", "spi_cs_n", "spi_sck", "spi_mosi"]
LOOK, REPORT = ["tx_valid", "tx_c1", "tx_c2", "tx_busy", "mbu_detected"], ["seu_detected", "spi_miso"]        # the last two say that something is wrong, so they are meant to change
NAMES = r"u_lane_([abc])\b|u_(smp_[abc])\b|gen_(col\[\d+\])"
BENCH = """module tb; reg clk = 0, rst_n = 0, tx_en = 0, spi_cs_n = 1, spi_sck = 0, spi_mosi = 0; wire %s;
 always #5 clk = ~clk;
 integer i, k, s = 3, looks = 0, bad = 0, pairs = 0, first = 0; reg on = 0;
 always #0.25 if (on) begin looks = looks + 1; if (%s) begin bad = bad + 1; if (!first) first = $time; end end
 always @(posedge clk) if (on && g_tx_valid === 1'b1) pairs = pairs + 1;
 task send(input [7:0] b); for (k = 7; k >= 0; k = k - 1) begin spi_mosi = b[k]; repeat (6) @(negedge clk); spi_sck = 1; repeat (6) @(negedge clk); spi_sck = 0; end endtask
 task open; begin spi_cs_n = 0; repeat (6) @(negedge clk); end endtask
 task close; begin repeat (6) @(negedge clk); spi_cs_n = 1; repeat (12) @(negedge clk); end endtask
 initial begin repeat (14) @(negedge clk); rst_n = 1; repeat (12) @(negedge clk); on = 1; tx_en = 1;
  open; send(8'h0F); send(8'd12); close;
  forever begin open; send(8'h01); for (i = 0; i < 4 + $unsigned($random(s)) %% 8; i = i + 1) send($random(s)); close; open; send(8'h0A); close; end end
 initial begin #%d $display("LOOKS %%0d BAD %%0d PAIRS %%0d", looks, bad, pairs); $finish; end
"""


def lost(netlist, cycles=10000, only=None, control=(("a", "b"), ("col[3]", "col[7]"))):
    """For each part: (its name, cells turned into noise, looks at the pins, differences, pairs of symbols that the healthy chip sent)."""
    text, cells = so.read(netlist)
    who = so.parts(cells, NAMES, {*INPUTS, *LOOK, *REPORT})
    assert len(who) == 20, sorted(who)
    pins = lambda v: ", ".join(f".{p}({p})" for p in INPUTS) + ", " + ", ".join(f".{p}({v}_{p})" for p in [*LOOK, *REPORT])
    differ = "{" + ", ".join("g_" + p for p in LOOK) + "} !== {" + ", ".join("t_" + p for p in LOOK) + "}"

    def run(names):
        gone = set().union(*(who[n] for n in names))
        out = so.simulate(so.module(text, cells, "good", top=TOP) + so.module(text, cells, "test", gone, "v[{k}]", so.noise(len(gone)), TOP)
                          + BENCH % (", ".join(f"{v}_{p}" for v in "gt" for p in [*LOOK, *REPORT]), differ, 10 * cycles) + f" good g ({pins('g')});\n test t ({pins('t')});\nendmodule\n")
        looks, bad, pairs = map(int, re.search(r"LOOKS (\d+) BAD (\d+) PAIRS (\d+)", out).groups())
        return " and ".join(names), len(gone), looks, bad, pairs

    with ThreadPoolExecutor(os.cpu_count()) as pool:
        yield from pool.map(run, [(only,)] if only else [(n,) for n in who] + list(control))


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--netlist", default=ROOT / "pnr/resultados/v5.3.1.nl.v.gz")
    ap.add_argument("--cycles", type=int, default=10000)
    ap.add_argument("--only")
    a = ap.parse_args()
    right = True
    for name, n, looks, bad, pairs in lost(a.netlist, a.cycles, a.only):
        right &= pairs > 0 and (bad > 0) == (" and " in name)
        print(f"lost: {name:17s} {n:4d} cells of noise, {looks:,} looks at the pins, {bad:,} differences, {pairs} pairs of symbols sent", flush=True)
    print("no part can be noticed at the pins of the frame" if right else "WRONG")
    raise SystemExit(not right)
