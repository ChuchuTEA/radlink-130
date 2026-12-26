#!/usr/bin/env python3
"""The 20 parts of the final layout lost, one by one, without lanecheck: another reader, the functions of the cells that SkyWater publishes, and a simulator
instead of a proof. Only one idea is the same: the name of a cell says which part it belongs to, and one without a name goes with the part that it feeds.

    python gen/noise.py [v5.4 | v5.3.1] [--netlist FILE] [--cycles 10000] [--only col[3]]      some minutes with two cores

Icarus Verilog simulates the netlist that left the router. Since the power comes on, every output of every cell of the lost part is noise that changes some ten times
per cycle, clock tree included. Next to it runs a healthy chip with the same inputs, while a host loads frames by SPI, the chip sends them, and the host asks for
everything that the chip can report. The pins of the frame are compared all the time, every quarter of a nanosecond, and the answers bit by bit. As a control, two
parts are lost at once: then the pins of the frame have to differ, or this test could not see anything.
The inputs change half a cycle before the clock edge, and the cells have no delay, so no register reads a value in motion: that case is in tools/lanecheck.py and in
pnr/margins. It needs iverilog, and PDK_ROOT (or PDK_VERILOG, the folder of the PDK with the models).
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

TOP = {"v5.4": "radlink_soc_v54_top", "v5.3.1": "radlink_soc_v53_top"}
INPUTS = ["clk", "rst_n", "tx_en", "spi_cs_n", "spi_sck", "spi_mosi"]
FRAME, LOOK = ["tx_valid", "tx_c1", "tx_c2", "tx_busy"], ["tx_valid", "tx_c1", "tx_c2", "tx_busy", "mbu_detected"]
REPORT = ["seu_detected", "spi_miso"]        # they say that something is wrong, so they are meant to change
ASK = [0x03, 0x04, 0x06, 0x07, 0x08, 0x09, 0x0B, 0x0E, 0x10, 0x11]        # the numbers of the commands. In v5.4 they go with a check bit
COUNTS = {0x03, 0x04, 0x0B}                  # the answers that show a count of hits or of words repaired. The others have to be right
NAMES = r"u_lane_([abc])\b|u_(smp_[abc])\b|gen_(col\[\d+\])"
BENCH = """module tb; reg clk = 0, rst_n = 0, tx_en = 0, spi_cs_n = 1, spi_sck = 0, spi_mosi = 0; wire %s;
 always #5 clk = ~clk;
 integer i, k, n, s = 3, looks = 0, frame = 0, bad = 0, pairs = 0, asked = 0; reg on = 0, off; reg [255:0] wrong = 0; reg [79:0] all = 80'h%s, one;
 always #0.25 if (on) begin looks = looks + 1; if (%s) bad = bad + 1; if (%s) frame = frame + 1; end
 always @(posedge clk) if (on && g_tx_valid === 1'b1) pairs = pairs + 1;
 task send(input [7:0] b); for (k = 7; k >= 0; k = k - 1) begin spi_mosi = b[k]; repeat (7) @(negedge clk); if (g_spi_miso !== t_spi_miso) off = 1; spi_sck = 1; repeat (7) @(negedge clk); spi_sck = 0; end endtask
 task open; begin spi_cs_n = 0; repeat (6) @(negedge clk); end endtask
 task close; begin repeat (6) @(negedge clk); spi_cs_n = 1; repeat (12) @(negedge clk); end endtask
 initial begin repeat (14) @(negedge clk); rst_n = 1; repeat (12) @(negedge clk); on = 1; tx_en = 1;
  open; send(8'h0F); send(8'd15); close;
  forever begin open; send(8'h%02x); for (i = 0; i < 4 + $unsigned($random(s)) %% 8; i = i + 1) send($random(s)); close; open; send(8'h0A); close;
   for (n = 0; n < 10; n = n + 1) begin one = all >> (72 - 8 * n); open; send(one[7:0]); off = 0; send(8'h00); close; asked = asked + 1; if (off) wrong[one[6:0]] = 1; end end end
 initial begin #%d $display("LOOKS %%0d BAD %%0d FRAME %%0d PAIRS %%0d ASKED %%0d WRONG %%h", looks, bad, frame, pairs, asked, wrong); $finish; end
"""


def lost(netlist, cycles=10000, only=None, control=(("a", "b"), ("col[3]", "col[7]")), chip="v5.4"):
    """For each part: its name, cells turned into noise, looks at the pins, how many differ, how many differ in the pins of the frame, pairs of symbols that the healthy
    chip sent, times that it was asked something, and the commands that got a wrong answer."""
    text, cells = so.read(netlist)
    top, code = TOP[chip], lambda n: n | (n.bit_count() % 2 << 7 if chip == "v5.4" else 0)
    who = so.parts(cells, NAMES, {*INPUTS, *LOOK, *REPORT})
    assert len(who) == 20, sorted(who)
    pins = lambda v: ", ".join(f".{p}({p})" for p in INPUTS) + ", " + ", ".join(f".{p}({v}_{p})" for p in [*LOOK, *REPORT])
    differ = lambda some: "{" + ", ".join("g_" + p for p in some) + "} !== {" + ", ".join("t_" + p for p in some) + "}"

    def run(names):
        gone = set().union(*(who[n] for n in names))
        out = so.simulate(so.module(text, cells, "good", top=top) + so.module(text, cells, "test", gone, "v[{k}]", so.noise(len(gone)), top)
                          + BENCH % (", ".join(f"{v}_{p}" for v in "gt" for p in [*LOOK, *REPORT]), bytes(map(code, ASK)).hex(), differ(LOOK), differ(FRAME), code(1), 10 * cycles)
                          + f" good g ({pins('g')});\n test t ({pins('t')});\nendmodule\n")
        *numbers, wrong = re.search(r"LOOKS (\d+) BAD (\d+) FRAME (\d+) PAIRS (\d+) ASKED (\d+) WRONG (\w+)", out).groups()
        return " and ".join(names), len(gone), *map(int, numbers), {c for c in ASK if int(wrong, 16) >> c & 1}

    with ThreadPoolExecutor(os.cpu_count()) as pool:
        yield from pool.map(run, [(only,)] if only else [(n,) for n in who] + list(control))


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("chip", nargs="?", choices=TOP, default="v5.4")
    ap.add_argument("--netlist")
    ap.add_argument("--cycles", type=int, default=10000)
    ap.add_argument("--only")
    a = ap.parse_args()
    right = True
    for name, n, looks, bad, frame, pairs, asked, wrong in lost(a.netlist or ROOT / f"pnr/resultados/{a.chip}.nl.v.gz", a.cycles, a.only, chip=a.chip):
        right &= pairs > 0 and asked >= len(ASK) and (frame > 0 if " and " in name else bad == 0 and wrong <= COUNTS)
        print(f"lost: {name:17s} {n:4d} cells of noise, {looks:,} looks at the pins, {bad:,} differences, {frame:,} of them in the frame ({pairs} pairs of symbols); "
              f"{asked} questions by SPI, wrong answers to {', '.join(f'{c:02X}' for c in sorted(wrong)) or 'none'}", flush=True)
    print("no part can be noticed at the pins of the frame, nor in any answer that does not count hits or repairs" if right else "WRONG")
    raise SystemExit(not right)
