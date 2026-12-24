"""A second opinion on the laid-out watchdog that shares no code with lanecheck: neither its reader, nor the functions of the cells, nor the proof. Icarus Verilog
simulates the netlist as place-and-route wrote it, with the Verilog models of the cells that SkyWater publishes in the PDK. Only one idea is the same: the name of a
cell says which part it belongs to.

    python notebook/second_opinion.py [netlist]        both things, on watchdog/results/wdt_top.nl.v.gz if it does not say another

    hits(netlist)      each cell is wrong for one cycle, one at a time, clock buffers too. Which ones do harm?
    lost(netlist)      every output of every cell of a part is noise since the power comes on. Do the pins ever differ from those of a healthy chip?

It needs iverilog, and PDK_ROOT, or PDK_VERILOG with the folder of the PDK that has primitives.v and sky130_fd_sc_hd.v
"""
import gzip
import os
import re
import subprocess
import tempfile
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

OUT = {"X", "Y", "Q", "Q_N", "HI", "LO", "COUT", "SUM"}  # the output pins of the cells of this library
CELL = re.compile(r"^\s*(sky130_\w+)\s+(\\\S+\s|\w+)\s*\((.*?)\);", re.S | re.M)
PINS = ["clk", "en", "kick", "rst_n", "win", "tsel"]
LOOK = ["sys_rst_n", "pwr_cut", "warn"]  # `seu` says that a part disagrees, so it is meant to change


def read(netlist):
    """The text, and {cell: (type, [(pin, net), ...])} of the cells that drive something. Diodes, taps and fill are out."""
    text = (gzip.open(netlist) if str(netlist).endswith(".gz") else open(netlist, "rb")).read().decode()
    cells = {}
    for m in CELL.finditer(text):
        pins = [(p, n.strip()) for p, n in re.findall(r"\.(\w+)\s*\((.*?)\)", m[3], re.S)]
        if any(p in OUT and n for p, n in pins):
            cells[m[2].strip()] = (m[1], pins)
    return text, cells


def module(text, cells, name, broken=(), how="", more="", top="wdt_top"):
    """The netlist again. The outputs of the cells in `broken` go through `how`, a Verilog expression of w, what the cell says, and k, its number. more: the
    declarations that `how` needs, with N where the number of cells goes."""
    head, body = CELL.sub("", text).rstrip().removesuffix("endmodule").replace(f"module {top}", f"module {name}", 1).split(";", 1)
    out, k = [head + ";", more.replace("N", str(len(broken))), body], 0
    for i, (cell, (kind, pins)) in enumerate(cells.items()):
        nets = []
        for p, n in pins:
            if cell in broken and p in OUT and n:
                out.append(f" wire w{i}_{p}; assign {n} = {how.format(w=f'w{i}_{p}', k=k)};")
                nets.append(f".{p}(w{i}_{p})")
            else:
                nets.append(f".{p}({n} )")
        k += cell in broken
        out.append(f" {kind} {cell} ({', '.join(nets)});")
    return "\n".join(out) + "\nendmodule\n"


def simulate(verilog, arguments=()):
    models = Path(os.environ.get("PDK_VERILOG") or Path(os.environ["PDK_ROOT"]) / "sky130A/libs.ref/sky130_fd_sc_hd/verilog")
    with tempfile.TemporaryDirectory() as d:
        (Path(d) / "t.v").write_text("`timescale 1ns/1ps\n" + verilog)
        subprocess.run(["iverilog", "-g2005", "-DFUNCTIONAL", "-DUNIT_DELAY=#1", "-s", "tb", "-o", "t", "t.v", str(models / "primitives.v"), str(models / "sky130_fd_sc_hd.v")], cwd=d, check=True)
        return subprocess.run(["vvp", "-n", "t"], cwd=d, capture_output=True, text=True).stdout


CHIP = lambda name, v: f" {name} {v} (" + ", ".join(f".{p}({p})" for p in PINS) + ", " + ", ".join(f".{p}({v}_{p})" for p in [*LOOK, "seu"]) + ");"
BENCH = "module tb; reg clk = 0, rst_n = 0, en = 1, win = 0, kick = 0; reg [1:0] tsel = 0; wire " + ", ".join(f"{v}_{p}" for v in "gt" for p in [*LOOK, "seu"]) + ";\n always #5 clk = ~clk;\n"
DIFFER = "{" + ", ".join("g_" + p for p in LOOK) + "} !== {" + ", ".join("t_" + p for p in LOOK) + "}"


def hits(netlist, rounds=8):
    """{cell: how many of its `rounds` hits did harm}, and the number of cells. A hit does harm if a pin changes, or if a register is still wrong four cycles later."""
    text, cells = read(netlist)
    n = len(cells)
    state = [f"{c} .Q" for c, (kind, _) in cells.items() if "__df" in kind]
    wrong = " || ".join(f"g.{q} !== t.{q}" for q in state)
    out = simulate(module(text, cells, "good") + module(text, cells, "test", cells, "{w} ^ h[{k}]", "reg [N-1:0] h = 0;") + f"""
{BENCH}{CHIP('good', 'g')}{CHIP('test', 't')}
 integer c = 0, i, r, e, s = 11, next = 100; reg bad;
 function state(input x); state = {wrong}; endfunction
 always @(negedge clk) begin c = c + 1; if (c == next) kick = 1; if (c == next + 6) begin kick = 0; next = c + 20 + $unsigned($random(s)) % (c / 20000 % 2 ? 900 : 300); end end
 task boot; begin rst_n = 0; repeat (12) @(negedge clk); rst_n = 1; repeat (30) @(negedge clk); end endtask
 initial begin boot;
  for (r = 0; r < {rounds}; r = r + 1) begin tsel = r; win = r >> 2; repeat (400 + $unsigned($random(s)) % 400) @(negedge clk);
   for (i = 0; i < {n}; i = i + 1) begin repeat (1 + $unsigned($random(s)) % 3) @(negedge clk); #1 t.h[i] = 1; bad = 0;
    for (e = 0; e < 5; e = e + 1) begin #3 if ({DIFFER}) bad = 1; @(negedge clk); #1 t.h[i] = 0; #1 if (e && {DIFFER}) bad = 1; end
    if (state(0)) begin bad = 1; boot; end
    if (bad) $display("BAD %0d", i); end end
  $finish; end
endmodule""")
    names, count = [c.lstrip("\\") for c in cells], defaultdict(int)
    for i in re.findall(r"BAD (\d+)", out):
        count[names[int(i)]] += 1
    return dict(count), n


def parts(cells, names=r"u_lane_([abc])\b|u_(smp_[abc])\b", chip=(*PINS, *LOOK, "seu")):
    """{part: its cells}. By name, and the buffers that the flow added go with the only part that reads them or, if several do, with the only one that drives them."""
    drives, reads, mine = {}, defaultdict(set), {}
    for c, (_, pins) in cells.items():
        for p, n in pins:
            if p in OUT:
                drives[n] = c
            else:
                reads[n].add(c)
        if m := re.search(names, c):
            mine[c] = m[m.lastindex]
    inside = lambda n: n.startswith("\\") or re.fullmatch(r"\w+", n) and n not in chip  # not a pin of the chip
    while True:
        new = {}
        for look in (lambda pins: {mine.get(u) for p, n in pins if p in OUT for u in (reads[n] if inside(n) and reads[n] else {None})},
                     lambda pins: {mine.get(drives.get(n)) for p, n in pins if p not in OUT}):
            for c, (_, pins) in cells.items():
                if c not in mine and len(who := look(pins)) == 1 and None not in who:
                    new[c] = who.pop()
            if new:
                break
        if not new:
            return {k: {c for c in mine if mine[c] == k} for k in sorted(set(mine.values()))}
        mine.update(new)


def noise(n):
    """Declarations for `module`: v, a bit of noise for each one of n cells. Every 0.05 to 2 ns something changes: all of them at random, one, or all at once, by turns."""
    return f"""reg [{n - 1}:0] v = 0; integer s = 7, j, mode = 0; always #20000 mode = mode + 1;
 always begin #((1 + $unsigned($random(s)) % 40) * 0.05); j = $unsigned($random(s)) % {n};
  case (mode % 3) 0: v = {{{", ".join(["$random(s)"] * (n // 32 + 1))}}}; 1: v[j] = ~v[j]; 2: v = ~v; endcase end"""


def lost(netlist, cycles=20000, control=("a", "b")):
    """One line for each part, and a last one with two lanes lost, which has to go wrong: (parts lost, cells turned into noise, looks at the pins, differences)."""
    text, cells = read(netlist)
    who = parts(cells)

    def run(names):
        gone = set().union(*(who[n] for n in names))
        out = simulate(module(text, cells, "good") + module(text, cells, "test", gone, "v[{k}]", noise(len(gone))) + f"""
{BENCH}{CHIP('good', 'g')}{CHIP('test', 't')}
 integer c = 0, s = 3, next = 100, looks = 0, bad = 0, resets = 0; reg on = 0;
 always @(negedge clk) begin c = c + 1; if (c == next) kick = 1; if (c == next + 6) begin kick = 0; next = c + 20 + $unsigned($random(s)) % (c / 4000 % 2 ? 2500 : 400); end
  if (c % 3000 == 0) begin tsel = $unsigned($random(s)) % 4 == 0; win = $random(s); end end
 always @(negedge g_sys_rst_n) resets = resets + 1;
 always #0.25 if (on) begin looks = looks + 1; if ({DIFFER}) bad = bad + 1; end
 initial begin repeat (14) @(negedge clk); rst_n = 1; repeat (12) @(negedge clk); on = 1; repeat ({cycles}) @(negedge clk);
  $display("LOOKS %0d BAD %0d RESETS %0d", looks, bad, resets); $finish; end
endmodule""")
        looks, bad, resets = map(int, re.search(r"LOOKS (\d+) BAD (\d+) RESETS (\d+)", out).groups())
        return names, len(gone), looks, bad, resets

    with ThreadPoolExecutor(os.cpu_count()) as pool:
        return list(pool.map(run, [(n,) for n in who] + [control]))


if __name__ == "__main__":
    import sys

    chip = sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / "watchdog/results/wdt_top.nl.v.gz"
    harm, n = hits(chip)
    print(f"{n} cells, one hit at a time: {len(harm)} do harm:", ", ".join(sorted(harm)))
    for names, k, looks, bad, resets in lost(chip):
        print(f"lost: {' and '.join(names):8s} {k:4d} cells of noise, {looks:,} looks at the pins, {bad:,} differences. The healthy chip gave {resets} resets meanwhile")
