"""Helpers for the notebook: tables, figures, RTL proofs and fault injection in simulation. The method itself is in tools/lanecheck.py."""

import contextlib
import csv
import gzip
import io
import os
import re
import subprocess
import sys
import tempfile
from collections import Counter
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.collections import LineCollection, PolyCollection
from matplotlib.lines import Line2D
from matplotlib.patches import Rectangle

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "tools"), str(ROOT / "examples/published")]
import lanecheck as lc
import published

WDT = [ROOT / f for f in ("rtl/tmr_maj_v51.v", "rtl/clk_root_v53.v", "rtl/io_sync_v53.v", "watchdog/rtl/wdt_lane.v", "watchdog/rtl/wdt_top.v")]
SAMPLERS = r"u_(smp_[abc])\b"
INK, GREY, GRID, RED = "#191919", "#666666", "#e7e7e7", "#c62f30"
COLOR = {"a": "#257de0", "b": "#f47230", "c": "#00b894", "other": "#6b5b95", "shared": "#8f8f8f"}
NAME = {"a": "lane A", "b": "lane B", "c": "lane C", "other": "other parts", "shared": "no part"}
plt.rcParams.update(
    {
        "font.size": 10,
        "axes.edgecolor": "#c2c2c2",
        "axes.labelcolor": GREY,
        "xtick.color": GREY,
        "ytick.color": INK,
        "text.color": INK,
        "axes.spines.top": False,
        "axes.spines.right": False,
        "figure.dpi": 110,
        "savefig.bbox": "tight",
        "axes.axisbelow": True,
    }
)


def yosys(script, cwd="."):
    r = subprocess.run(["yosys", "-q", "-p", script], cwd=cwd, capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(r.stdout[-1500:] + r.stderr[-1500:])


def table(rows, head):
    from IPython.display import HTML, display

    c = lambda v, t="td", a="right": f"<{t} style='text-align:{a};padding:3px 12px'>{v}</{t}>"
    row = lambda r, t="td": "<tr>" + "".join(c(v, t, "left" if i == 0 else "right") for i, v in enumerate(r)) + "</tr>"
    display(HTML("<table>" + row(head, "th") + "".join(map(row, rows)) + "</table>"))


def netlist(path, top="wdt_top", lane=r"u_lane_([abc])", parts=(SAMPLERS,), shared=None):
    nl = lc.Netlist([path], [os.environ["LIB"]], top, lane, tempfile.mkdtemp(), shared, parts)
    nl.path_in = str(path)
    return nl


def area(nl):
    """Sum of the cell areas in the Liberty file, in square microns."""
    t = Path(nl.liberty[0]).read_text()
    a = {m[1]: float(m[2]) for m in re.finditer(r'\n\s*cell \("?(\w+)"?\) \{.*?\n\s*area :\s*([\d.]+);', t, re.S)}
    return sum(a[c[0]] for c in nl.cells.values())


# ---- 1. Copies that are not there ----
def fig_copies(count):
    """count: {chip: (copies in the Verilog, copies in the gates, unit)}."""
    fig, ax = plt.subplots(figsize=(8, 0.62 * len(count) + 1.0))
    for y, (name, (rtl, gates, unit)) in enumerate(reversed(count.items())):
        ax.barh(y, 100, height=0.5, color="#ffffff", edgecolor="#a9a9a9", linewidth=1)
        ax.barh(y, 100 * gates / rtl, height=0.5, color=COLOR["a"])
        ax.text(102, y, f"{gates:,} of {rtl:,} {unit}", va="center", fontsize=9.5)
    ax.set_yticks(range(len(count)), list(reversed(count)))
    ax.set_xlim(0, 100)
    ax.set_xlabel("% of the triplicated part that is still there")
    ax.tick_params(axis="y", length=0)
    fig.legend(
        [Rectangle((0, 0), 1, 1, facecolor="white", edgecolor="#a9a9a9"), Rectangle((0, 0), 1, 1, color=COLOR["a"])],
        ["in the authors' Verilog", "in the gates that they published"],
        loc="lower left", bbox_to_anchor=(0.1, 0.98), ncol=2, frameon=False,
    )
    plt.show()


def flip_flops(verilog, top, how):
    """Synthesis for SKY130. Returns the flip-flops that are left and the names r_a, r_b, r_c that are left."""
    with tempfile.TemporaryDirectory() as d:
        (Path(d) / "t.v").write_text(verilog)
        lib = os.environ["LIB"]
        yosys(f"read_verilog t.v; synth -top {top} {how}; dfflibmap -liberty {lib}; abc -liberty {lib}; opt_clean; setattr -unset keep_hierarchy */c:*; setattr -mod -unset keep_hierarchy *; flatten; write_verilog -noattr n.v", d)
        t = (Path(d) / "n.v").read_text()
    return len(re.findall(r"sky130_fd_sc_hd__e?df\w+ ", t)), sorted(set(re.findall(r"\br_[abc]\b", t)))


# ---- 2. Why at any time ----
def fig_voters():
    """Transistor level: two voters, and a healthy register behind each one, when the lost lane moves just before the clock edge. Stored waveforms."""
    rows = list(csv.DictReader(open(ROOT / "examples/voters/waves.csv")))
    t = [float(r["ns"]) for r in rows]
    v = lambda k: [float(r[k]) for r in rows]
    fig, axes = plt.subplots(1, 2, figsize=(10.5, 2.9), sharey=True)
    for ax, k, title in zip(axes, ("mux", "maj"), ("an XOR and a multiplexer: the register stores a 0", "a majority cell: the register stores a 1")):
        ax.plot(t, v("ck"), color="#c2c2c2", lw=1.2, label="clock")
        ax.plot(t, v("b"), color=RED, lw=1.2, ls=(0, (3, 2)), label="lane B, lost")
        ax.plot(t, v(f"y_{k}"), color=COLOR["a"], lw=2, label="vote (A and C hold a 1)")
        ax.plot(t, v(f"q_{k}"), color=INK, lw=2, label="healthy register")
        ax.set_title(title, loc="left", fontsize=10.5)
        ax.set_xlim(t[0], t[-1])
        ax.set_xlabel("ns after lane B moves")
    axes[0].set_ylabel("V")
    fig.legend(*axes[0].get_legend_handles_labels(), loc="lower center", bbox_to_anchor=(0.5, 0.98), ncol=4, frameon=False)
    plt.tight_layout()
    plt.show()


# ---- 3. The chip ----
def fig_parts():
    """The six parts of the watchdog. Hatched: one of them is lost, with its clock."""
    fig, ax = plt.subplots(figsize=(10.5, 4.2))
    X, W = (1.7, 5.0, 8.3), 2.75

    def box(x, y, w, h, text, color, lost=False):
        ax.add_patch(Rectangle((x, y), w, h, facecolor=color, edgecolor="white", linewidth=1.5, hatch="////" if lost else None, alpha=0.45 if lost else 1))
        ax.text(x + w / 2, y + h / 2, text, ha="center", va="center", color=INK if lost else "white", fontsize=9)

    line = lambda a, b, c=GREY: ax.annotate("", b, a, arrowprops=dict(arrowstyle="-|>", color=c, lw=1, shrinkA=0, shrinkB=0))
    for i, (x, k) in enumerate(zip(X, "abc")):
        lost = k == "a"
        box(x, 4.0, W, 0.6, f"sampler {k.upper()}", COLOR["other"])
        box(x, 1.55, W, 1.25, f"lane {k.upper()}\nvotes samples and states,\ncomputes the next state", COLOR[k], lost)
        line((x + W / 2, 5.05), (x + W / 2, 4.6))
        for z in X:
            line((x + W / 2 + 0.12 * (z - x), 4.0), (z + W / 2 - 0.16 * (z - x), 2.8), "#a9a9a9")
        line((x + W / 2, 1.55), (x + W / 2, 0.95))
        for y0, h in ((4.0, 0.6), (1.55, 1.25)):  # its own clock tree
            ax.plot([x - 0.28, x], [y0 + h / 2] * 2, color=INK, lw=1.1, ls=(0, (3, 2)) if lost and h > 1 else "-")
            ax.plot([x - 0.28], [y0 + h / 2], marker=(3, 0, -90), ms=8, color="white", mec=INK)
    ax.plot([X[0] + W / 2, X[2] + W / 2], [5.05] * 2, color=GREY, lw=1)
    ax.text((X[0] + X[2] + W) / 2, 5.12, "the same six pins", ha="center", color=GREY, fontsize=9)
    box(X[0], 0.4, X[2] + W - X[0], 0.55, "final vote of each pin: one wire has to drive it, so it belongs to no part", COLOR["shared"])
    ax.text(X[0] - 0.42, 4.3, "clk", ha="right", va="center", fontsize=9)
    ax.text(X[0] - 0.42, 2.17, "clk", ha="right", va="center", fontsize=9)
    ax.text(X[2] + W + 0.15, 2.17, "each triangle is a\nclock tree of its own,\nfrom the clock pin", va="center", fontsize=8.5, color=GREY)
    ax.set_xlim(0.7, 13.2)
    ax.set_ylim(0.2, 5.5)
    ax.axis("off")
    plt.show()


def rtl_proof(task, steps=4, solver="yices"):
    """One proof of watchdog/formal/fv_wdt.v, on the Verilog: base case and induction."""
    with tempfile.TemporaryDirectory() as d:
        files = " ".join(str(f) for f in (WDT[0], WDT[1], WDT[3], ROOT / "watchdog/formal/fv_wdt.v"))
        yosys(f"read_verilog -formal {files}; hierarchy -top fv_wdt_{task}; proc; setattr -unset keep_hierarchy */c:*; setattr -mod -unset keep_hierarchy *; flatten; opt_clean; "
              f"prep -top fv_wdt_{task}; async2sync; dffunmap; formalff -setundef -clk2ff -ff2anyinit; opt_clean; write_smt2 -wires p.smt2", d)
        run = lambda m: subprocess.run(["yosys-smtbmc", "-s", solver, "--presat", *m, "-t", str(steps), "p.smt2"], cwd=d, capture_output=True, text=True).stdout
        return "PASS" if all("Status: PASSED" in run(m) for m in ((), ("-i",))) else "FAIL"


# ---- Simulation and waveforms ----
def bench(verilog, sources, cycles, drive, show):
    """Runs `cycles` clock cycles and returns {signal: [value per cycle]}. `drive` is Verilog executed on every falling edge, with the cycle number in t."""
    d = Path(tempfile.mkdtemp())
    (d / "tb.v").write_text(
        f"`timescale 1ns/1ps\n{verilog}\nmodule tb; reg clk = 0, rst_n = 0, en = 1, win = 0, kick = 0; reg [1:0] tsel = 0; wire sys_rst_n, pwr_cut, warn, seu; integer t = 0;\n"
        f" {drive[0]}\n always #5 clk = ~clk;\n always @(negedge clk) begin t = t + 1; rst_n = t > 8; {drive[1]} $display(\"@ {' '.join(['%0d'] * len(show))}\", {', '.join(show)}); if (t == {cycles}) $finish; end\nendmodule\n"
    )
    subprocess.run(["iverilog", "-g2005", "-s", "tb", "-o", "tb", "tb.v", *map(str, sources)], cwd=d, check=True)
    out = subprocess.run(["vvp", "-n", "tb"], cwd=d, capture_output=True, text=True).stdout.splitlines()
    rows = [l.split()[1:] for l in out if l[0] == "@"]
    return {k: [int(r[i]) if r[i].isdigit() else float("nan") for r in rows] for i, k in enumerate(show)}


def wave(sig, names, marks=(), title="", unit=32, xlabel="time (ticks, about 1 ms each with a 32.768 kHz crystal)"):
    fig, ax = plt.subplots(figsize=(8, 0.55 * len(names) + 1.0))
    n = len(next(iter(sig.values())))
    for y, (k, label, c) in enumerate(reversed(names)):
        ax.step([i / unit for i in range(n)], [0.62 * v + y for v in sig[k]], where="post", color=c, lw=1.4)
    for i, (t, text) in enumerate(marks):  # the first of two labels goes to the left of its line
        ax.axvline(t / unit, color=RED, lw=1, ls=(0, (3, 2)))
        ax.text(t / unit, len(names) - 0.12, f" {text} ", color=INK, fontsize=9, va="bottom", ha="right" if i + 1 < len(marks) else "left")
    ax.set_yticks([y + 0.3 for y in range(len(names))], [l for _, l, _ in reversed(names)])
    ax.tick_params(axis="y", length=0)
    ax.set_xlabel(xlabel)
    ax.set_xlim(0, n / unit)
    ax.set_title(title, loc="left", fontsize=11, pad=20 if marks else 8)
    plt.show()


def demo_rtl():
    """A computer that works, then hangs for good: three resets and then the power is cut. All along, lane A has no clock."""
    dut = "(.clk(clk), .rst_n(rst_n), .en(en), .win(win), .tsel(tsel), .kick(kick), .sys_rst_n(sys_rst_n), .pwr_cut(pwr_cut), .warn(warn), .seu(seu));"
    stop = "initial begin wait (t == 1000) force dut.u_lane_a.u_ck.y = 1'b0; end"
    s = bench("", WDT, 7300, (f"wdt_top dut {dut}\n integer up = 0;\n {stop}", "up = (sys_rst_n === 1) ? up + 1 : 0; kick = (t < 2000) ? (t % 300) < 8 : (up > 60 && up < 70);"), ["kick", "warn", "sys_rst_n", "pwr_cut"])
    wave(
        s,
        [("kick", "kick (from the computer)", INK), ("warn", "warn", GREY), ("sys_rst_n", "sys_rst_n", COLOR["a"]), ("pwr_cut", "pwr_cut", RED)],
        [(1000, "the clock of lane A stops"), (2000, "the computer hangs")],
        "After each reset the computer kicks once and hangs again. After three, its power is cut",
    )


# ---- Fault injection on the gates, without lanecheck's engine ----
def verilog(nl, name, flip=()):
    """The netlist as a flat Verilog module with the state on output lc_q. While lc_x[k] is 1, the k-th output of the cells in `flip` is wrong: inverted if lc_m is
    0, always 0 if it is 2 and always 1 if it is 3."""
    net = lambda b: f"lc_n[{b}]" if isinstance(b, int) else f"1'b{b}"
    nets = [b for c in nl.cells.values() for b in c[1].values() if isinstance(b, int)] + [b for p in nl.ports.values() for b in p["bits"] if isinstance(b, int)]
    o, k, raw = [], 0, {}
    for i, (n, (t, con, out)) in enumerate(nl.cells.items()):
        pins = ", ".join(f".{p}(" + (f"lc_y{i}[{j}]" if n in flip and p in out else net(b)) + ")" for j, (p, b) in enumerate(con.items()))
        o.append(f" wire [{len(con)}:0] lc_y{i}; \\{t} lc_u{i} ({pins});")
        for j, p in enumerate(con):
            if n in flip and p in out:
                o.append(f" assign {net(con[p])} = lc_x[{k}] ? (lc_m[1] ? lc_m[0] : ~lc_y{i}[{j}]) : lc_y{i}[{j}];")
                raw[con[p]] = f"lc_y{i}[{j}]"
                k += 1
    for p, d in nl.ports.items():
        for j, b in enumerate(d["bits"]):
            o.append(f" assign {net(b)} = \\{p} [{j}];" if d["direction"] == "input" else f" assign \\{p} [{j}] = {net(b)};")
    q = [nl.q(n) for n in nl.ff]
    io = ", ".join(f"{d['direction']} [{len(d['bits']) - 1}:0] \\{p} " for p, d in nl.ports.items())
    state = ", ".join(raw.get(b, net(b)) for b in reversed(q))
    head = f"module {name}({io}, input [{max(k, 1) - 1}:0] lc_x, input [1:0] lc_m, output [{len(q) - 1}:0] lc_q);\n wire [{max(nets)}:0] lc_n;\n"
    return head + "\n".join(o) + f"\n assign lc_q = {{{state}}};\nendmodule\n", k


def hit_every_gate(nl, rounds=8, ignore=("seu",), inputs="en:1", vary=("win", "tsel"), reset="rst_n=0", kick="kick", forever=False):
    """Fault injection in Icarus Verilog, one cell at a time, the ones of the clock tree too: its output is wrong during one clock cycle, at `rounds` different moments.
    A hit counts as harmful if an output changes or if, four cycles later, any register still differs from a copy of the chip that was not hit. forever: the
    cell is wrong from reset on (inverted, always 0, always 1), and only the outputs count. Returns {cell: how many hits did harm}."""
    reset, on = reset.split("=")
    off = 1 - int(on)
    kicks = f"{kick} = (c % 211) < 5;" if kick else ""
    cells = list(nl.cells)
    good, _ = verilog(nl, "good")
    test, k = verilog(nl, "test", set(cells))
    d, n = Path(tempfile.mkdtemp()), len(nl.ff)
    owner = [i for i, c in enumerate(cells) for p in nl.cells[c][1] if p in nl.cells[c][2]]
    ins = [p for p, v in nl.ports.items() if v["direction"] == "input"]
    outs = [p for p, v in nl.ports.items() if v["direction"] == "output"]
    w = lambda p: len(nl.ports[p]["bits"])
    clk = next(p for p in ins if "clk" in p)
    con = ", ".join(f".\\{p} ({p})" for p in ins)
    chk = " || ".join(f"g_{p} !== t_{p}" for p in outs if p not in ignore)
    always = f"""  for (i = 0; i < {k}; i = i + 1) for (r = 0; r < 3; r = r + 1) begin m = r ? r + 1 : 0; x[i] = 1; bad = 0; {reset} = {on}; repeat (9) @(negedge {clk}); {reset} = {off};
   for (e = 0; e < {25 * rounds}; e = e + 1) begin @(negedge {clk}); #3 if ({chk}) bad = 1; end
   x[i] = 0; if (bad) $display("BAD %0d", i); end"""
    cycle = f"""  for (r = 0; r < {rounds}; r = r + 1) begin {' '.join(f'{v} = r;' if v == 'tsel' else f'{v} = r >> 2;' for v in vary)} repeat (337 + $unsigned($random(s)) % 200) @(negedge {clk});
   for (i = 0; i < {k}; i = i + 1) begin repeat (1 + $unsigned($random(s)) % 3) @(negedge {clk}); #1 x[i] = 1; bad = 0;
    for (e = 0; e < 5; e = e + 1) begin #3 if ({chk}) bad = 1; @(negedge {clk}); #1 x[i] = 0; end
    #1 if (qg !== qt) bad = 1; if (bad) $display("BAD %0d", i);
    if (qg !== qt) begin {reset} = {on}; repeat (9) @(negedge {clk}); {reset} = {off}; repeat (12) @(negedge {clk}); end end end"""
    pins = lambda v: ", ".join(f".\\{p} ({v}_{p})" for p in outs)
    (d / "tb.v").write_text(
        "`timescale 1ns/1ps\n" + good + test + f"""module tb; {' '.join(f'reg [{w(p) - 1}:0] {p} = 0;' for p in ins)}
 reg [{k - 1}:0] x = 0; reg [1:0] m = 0; wire [{n - 1}:0] qg, qt; {' '.join(f'wire [{w(p) - 1}:0] g_{p}, t_{p};' for p in outs)}
 good g ({con}, {pins('g')}, .lc_x(1'b0), .lc_m(2'd0), .lc_q(qg)); test t ({con}, {pins('t')}, .lc_x(x), .lc_m(m), .lc_q(qt));
 integer i, r, e, s = 5, c = 0; reg bad; always #5 {clk} = ~{clk};
 always @(negedge {clk}) begin c = c + 1; {kicks} end
 initial begin {' '.join(f'{a} = {b};' for a, b in (x.split(':') for x in inputs.split()))} {reset} = {on}; repeat (12) @(negedge {clk}); {reset} = {off}; repeat (30) @(negedge {clk});
{cycle if not forever else always}
  $finish; end
endmodule
"""
    )
    yosys(nl.lib.replace("\n", "; ") + "proc; write_verilog -noattr lib.v", d)
    used = {c[0] for c in nl.cells.values()}
    models = re.finditer(r"^module (\S+?)\s*\(.*?^endmodule", (d / "lib.v").read_text(), re.S | re.M)
    (d / "lib.v").write_text("\n".join(m[0] for m in models if m[1].lstrip("\\") in used))
    subprocess.run(["iverilog", "-g2005", "-s", "tb", "-o", "tb", "tb.v", "lib.v"], cwd=d, check=True)
    out = subprocess.run(["vvp", "-n", "tb"], cwd=d, capture_output=True, text=True).stdout
    bad = Counter(owner[int(x)] for x in re.findall(r"BAD (\d+)", out))
    return {cells[i]: v for i, v in bad.items()}


def synth(files, top, protect="hierarchy", param="", maps=""):
    """Verilog to SKY130 gates. protect: 'hierarchy' (each module on its own), 'registers' (flat, and only the flip-flops are marked keep) or 'nothing'."""
    out, lib = Path(tempfile.mkdtemp()) / "n.v", os.environ["LIB"]
    s = f"read_liberty -lib {lib}; " + "".join(f"read_verilog {f}; " for f in files) + f"hierarchy -top {top} {param}; "
    if protect != "hierarchy":
        s += "setattr -mod -unset keep_hierarchy *; setattr -unset keep_hierarchy */c:*; "
    if protect == "registers":
        s += "proc; opt_expr; simplemap */t:$dff */t:$sdff; rename -wire */t:$_DFF_P_ */t:$_SDFF_*; setattr -set keep 1 */t:$_DFF_P_ */t:$_SDFF_*; "
    s += f"synth -top {top}; " if protect == "hierarchy" else f"flatten; synth -top {top} -flatten; "
    yosys(s + f"{maps}dfflibmap -liberty {lib}; abc -liberty {lib}; opt_clean; write_verilog -noattr {out}")
    return out


def synth_watchdog(six_parts=True):
    """The watchdog with its six parts, or with a single lane and nothing to vote."""
    if six_parts:
        return netlist(synth(WDT, "wdt_top", maps=f"techmap -map {ROOT}/pnr/map_v53.v; "))
    return netlist(synth(WDT, "wdt_top", "nothing", "-chparam TMR 0"), parts=())


def try_chip(text, top, lane, protect, reset, shared):
    """(gates that do harm on their own in simulation, what lanecheck says) for a small chip written in the notebook."""
    d = Path(tempfile.mkdtemp())
    (d / "chip.v").write_text(text)
    shared = shared if protect == "hierarchy" else None  # a flat netlist has no name left for the last choice before the pin
    nl = netlist(synth([d / "chip.v"], top, protect), top, lane, parts=(), shared=shared)
    hits = [hit_every_gate(nl, 40, (), vary=(), reset=reset, kick=None, forever=f) for f in (False, True)]
    harm = {n for h in hits for n in h}
    with contextlib.redirect_stdout(io.StringIO()) as out:
        lc.main([nl.path_in, "--liberty", os.environ["LIB"], "--top", top, "--lane", lane, "--reset", reset, "--attack", "--brief", *(["--shared", shared] if shared else [])])
    return f"{len(harm)} of {len(nl.cells)}", out.getvalue().strip().splitlines()[-1].removeprefix("VERDICT: ")


# ---- Layout ----
def clock_tree(nl, box):
    """Segments of the clock tree, from each buffer to the next: [(x0, y0), (x1, y1)]. In every branch, up to the last buffer."""
    c = lambda n: ((box[n][0] + box[n][2]) / 2, (box[n][1] + box[n][3]) / 2)
    out, reach = [], nl.clock_reach()
    for n in reach:
        up = nl.drv.get(nl.through(n)[0])
        if up in box and n in box:
            out.append((n, [c(up), c(n)]))
    return out, {n: c(n) for n in reach if n in box}


def fig_gds(gds, width=900, stored=None):
    """The GDS, layer by layer, drawn by KLayout. stored: a picture to show if its Python module is not here."""
    from IPython.display import Image, display

    try:
        import klayout.lay as lay
    except ImportError:
        return display(Image(str(stored), width=width))
    view = lay.LayoutView()
    for k, v in {"background-color": "#0b0e13", "grid-visible": "false", "text-visible": "false"}.items():
        view.set_config(k, v)
    view.load_layout(str(gds), False)
    view.clear_layers()  # polysilicon and diffusion, local interconnect, and five metals. Hollow patterns in the last two
    for n, color, pattern in ((64, 0x1C2430, 0), (65, 0x2F6B4F, 0), (66, 0xB5483A, 0), (67, 0x5B6B8C, 0), (68, 0x3F7FD0, 0), (69, 0xD9A23B, 0), (70, 0x58B6A6, 0), (71, 0xC46FB0, 4), (72, 0xE9EDF2, 5)):
        p = lay.LayerProperties()
        p.source, p.fill_color, p.frame_color, p.dither_pattern, p.width, p.transparent = f"{n}/20", color, color, pattern, 1, False
        view.insert_layer(view.end_layers(), p)
    view.max_hier()
    box = view.active_cellview().cell.dbbox()
    view.zoom_box(box.enlarged(box.width() / 100, box.width() / 100))
    out = Path(tempfile.mkdtemp()) / "gds.png"
    view.save_image(str(out), 2 * width, round(2 * width * box.height() / box.width()))
    display(Image(str(out), width=width))


def fig_layout(def_file, lef_files, nl, title="", ax=None, height=7.5, legend=True, clock=False):
    """Placed cells, read from the DEF that the flow wrote, coloured by the part that lanecheck gave them. clock: also the buffers of the clock tree."""
    box, die = lc.placement(def_file, lef_files)
    key = lambda n: "shared" if n not in nl.lane_of else nl.lane_of[n] if nl.lane_of[n] in nl.lanes else "other"
    rect = {k: [] for k in COLOR}
    for n in nl.cells:
        if n in box:
            x0, y0, x1, y1 = box[n]
            rect[key(n)].append([(x0, y0), (x1, y0), (x1, y1), (x0, y1)])
    W, H = die[2] - die[0], die[3] - die[1]
    if ax is None:
        fig, ax = plt.subplots(figsize=(height * W / H + 0.6, height))
    for k, v in rect.items():
        ax.add_collection(PolyCollection(v, facecolor=COLOR[k], edgecolor="white", linewidth=0.15, alpha=0.45 if clock else 1))
    marks = [Rectangle((0, 0), 1, 1, color=COLOR[k], alpha=0.45 if clock else 1) for k in COLOR if rect[k]]
    names = [NAME[k] for k in COLOR if rect[k]]
    if clock:
        lines, dots = clock_tree(nl, box)
        ax.add_collection(LineCollection([s for n, s in lines], colors=[RED if n not in nl.lane_of else INK for n, s in lines], linewidths=0.9))
        for own, c in ((True, INK), (False, RED)):
            p = [xy for n, xy in dots.items() if (n in nl.lane_of) == own]
            if p:
                ax.plot(*zip(*p), "o", ms=4, color=c)
                marks.append(Line2D([], [], marker="o", ls="-", lw=0.9, ms=4, color=c))
                names.append("clock buffers of one part" if own else "clock buffers that feed several")
    ax.add_patch(Rectangle((die[0], die[1]), W, H, fill=False, color="#c2c2c2"))
    ax.set_xlim(die[0] - 2, die[2] + 2)
    ax.set_ylim(die[1] - 2, die[3] + 2)
    ax.set_aspect("equal")
    ax.set_xlabel("µm")
    ax.set_ylabel("µm")
    ax.set_title(title, loc="left", fontsize=11)
    if legend:
        ax.legend(marks, names, loc="upper left", bbox_to_anchor=(1.01, 1), frameon=False)
    return ax


def before_and_after(before, after, lefs, titles):
    """Two layouts side by side, with their clock trees: (netlist, DEF) each."""
    fig, axes = plt.subplots(1, 2, figsize=(12.5, 4.2))
    for ax, (nl, d), t in zip(axes, (before, after), titles):
        fig_layout(d, lefs, nl, t, ax, legend=False, clock=True)
    h, l = [], []
    for k in COLOR:
        h.append(Rectangle((0, 0), 1, 1, color=COLOR[k], alpha=0.45))
        l.append(NAME[k])
    for c, t in ((INK, "clock buffers of one part"), (RED, "clock buffers that feed several")):
        h.append(Line2D([], [], marker="o", ls="-", lw=0.9, ms=4, color=c))
        l.append(t)
    fig.legend(h, l, loc="lower center", bbox_to_anchor=(0.5, 0.97), ncol=7, frameon=False, columnspacing=1.2, handletextpad=0.5)
    plt.tight_layout()
    plt.show()


# ---- RadLink-130 ----
def some_parts(options, parts):
    """lanecheck on a few parts of a big netlist: all that it says of the first one, and one line for each of the others."""
    for part in parts:
        text = io.StringIO()
        with contextlib.redirect_stdout(text):
            lc.main([*options, "--only", part])
        print("\n".join(l for l in text.getvalue().splitlines() if part == parts[0] or " lost: " in l))
    print()


def campaign(folder):
    """{kind: rows} of a campaign made by gen/fault_campaign.py."""
    return {k: list(csv.DictReader(gzip.open(Path(folder) / f"{k}.csv.gz", "rt"))) for k in ("gate", "register", "clock_extra", "clock_missing")}


def campaigns(root, versions):
    """One row for each kind of fault, one column for each version."""
    total = lambda t, k: sum(int(x[k]) for x in t)
    data = {v: campaign(Path(root) / v) for v in versions}
    rows = []
    for what, kinds in (("a gate is wrong for one cycle", ["gate"]), ("a register flips", ["register"]), ("a clock buffer gives one edge too many, or misses one", ["clock_extra", "clock_missing"])):
        row = [what]
        for v in versions:
            n, b = (sum(total(data[v][k], c) for k in kinds) for c in ("faults", "frame_corrupted"))
            row.append(f"{b:,} of {n:,} ({100 * b / n:.2f} %)" if b else f"0 of {n:,}")
        rows.append(row)
    rows.append(["gates that can corrupt a frame on their own", *(f"{sum(int(x['frame_corrupted']) > 0 for x in data[v]['gate'])} of {len(data[v]['gate']):,}" for v in versions)])
    table(rows, ["frames corrupted, one fault per chip", *versions])
    return data
