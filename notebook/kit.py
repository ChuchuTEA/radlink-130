"""Helpers for the notebook: synthesis, RTL proof, gate-by-gate fault injection and figures. The method itself is in tools/lanecheck.py."""
import os, re, subprocess, sys, tempfile, time
from collections import Counter
from pathlib import Path
import matplotlib.pyplot as plt
from matplotlib.collections import PolyCollection
from matplotlib.patches import Rectangle

ROOT = Path(__file__).resolve().parents[1]; sys.path.insert(0, str(ROOT / "tools"))
import lanecheck as lc

WDT = [ROOT / "rtl/tmr_maj_v51.v", ROOT / "watchdog/rtl/wdt_lane.v", ROOT / "watchdog/rtl/wdt_top.v"]
INK, GREY, GRID = "#191919", "#666666", "#e7e7e7"
COLOR = {"a": "#257de0", "b": "#f47230", "c": "#00b894", "shared": "#8f8f8f"}
plt.rcParams.update({"font.size": 10, "axes.edgecolor": "#c2c2c2", "axes.labelcolor": GREY, "xtick.color": GREY, "ytick.color": INK, "text.color": INK,
                     "axes.spines.top": False, "axes.spines.right": False, "figure.dpi": 110, "savefig.bbox": "tight", "axes.axisbelow": True})


def yosys(script, cwd="."):
    r = subprocess.run(["yosys", "-q", "-p", script], cwd=cwd, capture_output=True, text=True)
    if r.returncode: raise RuntimeError(r.stdout[-1500:] + r.stderr[-1500:])


def synth(out, protect, files=WDT, top="wdt_top", lib=None, param=""):
    """RTL to gates. protect: 'hierarchy' (each lane is synthesised on its own), 'registers' (only the flip-flops are marked
    keep) or 'nothing'. Same RTL and same cells in the three cases."""
    lib = lib or os.environ["LIB"]; read = "".join(f"read_verilog {f}; " for f in files) + f"hierarchy -top {top} {param}; "
    end = f"dfflibmap -liberty {lib}; abc -liberty {lib}; hilomap -hicell sky130_fd_sc_hd__conb_1 HI -locell sky130_fd_sc_hd__conb_1 LO; opt_clean; write_verilog -noattr {out}"
    if protect == "hierarchy": s = read + f"synth -top {top}; " + end
    else:
        s = read + "setattr -mod -unset keep_hierarchy *; setattr -unset keep_hierarchy */c:*; proc; opt_expr; simplemap */t:$dff */t:$sdff; rename -wire */t:$_DFF_P_ */t:$_SDFF_*; "
        if protect == "registers": s += "setattr -set keep 1 */t:$_DFF_P_ */t:$_SDFF_*; "
        s += f"flatten; synth -top {top} -flatten; " + end
    yosys(s); return Path(out)


def netlist(path, top="wdt_top", lane=r"u_lane_([abc])", lib=None):
    nl = lc.Netlist([path], [lib or os.environ["LIB"]], top, lane, tempfile.mkdtemp()); nl.twins(); return nl


def area(nl):
    """Sum of the cell areas in the Liberty file, in square microns."""
    t = Path(nl.liberty[0]).read_text(); a = {m[1]: float(m[2]) for m in re.finditer(r'\n\s*cell \("?(\w+)"?\) \{.*?\n\s*area :\s*([\d.]+);', t, re.S)}
    return sum(a[c[0]] for c in nl.cells.values())


def pin_cone(nl):
    """Cells between the last register and an output pin: the final vote and whatever follows it. An error there is never stored."""
    out, todo = set(), [b for d in nl.ports.values() if d["direction"] == "output" for b in d["bits"]]
    while todo:
        n = nl.drv.get(todo.pop())
        if n and n not in nl.ffs and n not in out: out.add(n); t, con, o = nl.cells[n]; todo += [b for p, b in con.items() if p not in o]
    return out - set(nl.lane_of)


def rtl_proof(task="lane", steps=4, solver="z3"):
    """watchdog/formal/fv_wdt.v on the RTL: base case and induction."""
    with tempfile.TemporaryDirectory() as d:
        yosys(f"read_verilog -formal {WDT[0]} {WDT[1]} {ROOT}/watchdog/formal/fv_wdt.v; prep -top fv_wdt_{task}; async2sync; dffunmap; formalff -setundef -clk2ff -ff2anyinit; opt_clean; write_smt2 -wires p.smt2", d)
        ok = all("Status: PASSED" in subprocess.run(["yosys-smtbmc", "-s", solver, "--presat", *m, "-t", str(steps), "p.smt2"], cwd=d, capture_output=True, text=True).stdout for m in ((), ("-i",)))
    return "PASS" if ok else "FAIL"


def hit_every_gate(nl, rounds=12, ignore=("seu",), inputs="en:1", vary=("win", "tsel"), reset="rst_n", kick="kick"):
    """Fault injection, one cell at a time: its output is wrong during one clock cycle, at `rounds` different moments. A hit counts
    as harmful if an output changes or if, four cycles later, any register still differs from a copy of the chip that was not hit."""
    cells = list(nl.cells); good, _ = nl.module("good"); test, k = nl.module("test", flip=cells); d = Path(tempfile.mkdtemp()); n = len(nl.ff); owner = [i for i, c in enumerate(cells) for _ in nl.cells[c][2]]
    ins = [p for p, v in nl.ports.items() if v["direction"] == "input"]; outs = [p for p, v in nl.ports.items() if v["direction"] == "output"]
    fixed = dict(x.split(":") for x in inputs.split()); w = lambda p: len(nl.ports[p]["bits"])
    clk = next(p for p in ins if "clk" in p); con = ", ".join(f".\\{p} ({p})" for p in ins)
    chk = " || ".join(f"g_{p} !== t_{p}" for p in outs if p not in ignore)
    (d / "tb.v").write_text("`timescale 1ns/1ps\n" + good + test + f"""module tb; {' '.join(f'reg [{w(p) - 1}:0] {p} = 0;' for p in ins)}
 reg [{k - 1}:0] x = 0; wire [{n - 1}:0] qg, qt; {' '.join(f'wire [{w(p) - 1}:0] g_{p}, t_{p};' for p in outs)}
 good g ({con}, {', '.join(f'.{chr(92)}{p} (g_{p})' for p in outs)}, .lc_x(1'b0), .lc_q(qg)); test t ({con}, {', '.join(f'.{chr(92)}{p} (t_{p})' for p in outs)}, .lc_x(x), .lc_q(qt));
 integer i, r, e, s = 5, c = 0; reg bad; always #5 {clk} = ~{clk};
 always @(negedge {clk}) begin c = c + 1; {kick} = (c % 211) < 5; end
 initial begin {' '.join(f'{a} = {b};' for a, b in fixed.items())} {reset} = 0; repeat (12) @(negedge {clk}); {reset} = 1; repeat (30) @(negedge {clk});
  for (r = 0; r < {rounds}; r = r + 1) begin {' '.join(f'{v} = r;' if v == 'tsel' else f'{v} = r >> 2;' for v in vary)} repeat (337 + $unsigned($random(s)) % 200) @(negedge {clk});
   for (i = 0; i < {k}; i = i + 1) begin repeat (1 + $unsigned($random(s)) % 3) @(negedge {clk}); #1 x[i] = 1; bad = 0;
    for (e = 0; e < 5; e = e + 1) begin #3 if ({chk}) bad = 1; @(negedge {clk}); #1 x[i] = 0; end
    #1 if (qg !== qt) bad = 1; if (bad) $display("BAD %0d", i);
    if (qg !== qt) begin {reset} = 0; repeat (9) @(negedge {clk}); {reset} = 1; repeat (12) @(negedge {clk}); end end end $finish; end
endmodule
""")
    lib = d / "lib.v"; yosys(nl.lib.replace("\n", "; ") + "proc; write_verilog -noattr lib.v", d)
    used = {c[0] for c in nl.cells.values()}; t = lib.read_text(); lib.write_text("\n".join(m[0] for m in re.finditer(r"^module (\S+?)\s*\(.*?^endmodule", t, re.S | re.M) if m[1].lstrip("\\") in used))
    subprocess.run(["iverilog", "-g2005", "-s", "tb", "-o", "tb", "tb.v", "lib.v"], cwd=d, check=True)
    bad = Counter(owner[int(x)] for x in re.findall(r"BAD (\d+)", subprocess.run(["vvp", "-n", "tb"], cwd=d, capture_output=True, text=True).stdout))
    role = {n: f"lane {l.upper()}" for n, l in nl.lane_of.items()}; role.update({n: r for r, v in nl.shared().items() for n in v}); role.update({n: "output vote and buffers" for n in pin_cone(nl)})
    res = {}
    for i, c in enumerate(cells): a = res.setdefault(role[c], [0, 0]); a[0] += 1; a[1] += i in bad
    return {"cells": len(cells), "hits": rounds * k, "harmful_cells": len(bad), "by_role": {r: {"cells": a, "harmful": b} for r, (a, b) in sorted(res.items())}, "names": [cells[i] for i in bad]}


# ---- Figures ----
def fig_cells(rows, title="Where the cells of each netlist are"):
    """rows: {label: Netlist}. Stacked bars, cells per lane and shared."""
    fig, ax = plt.subplots(figsize=(8, 0.62 * len(rows) + 1.3)); keys = ["a", "b", "c", "shared"]
    for y, (name, nl) in enumerate(reversed(rows.items())):
        n = Counter(nl.lane_of.get(c, "shared") for c in nl.cells); x = 0
        for k in keys:
            if n[k]:
                ax.barh(y, n[k], left=x, height=0.55, color=COLOR[k], edgecolor="white", linewidth=1.5)
                if n[k] > 0.05 * 800: ax.text(x + n[k] / 2, y, str(n[k]), ha="center", va="center", color="white", fontsize=9)
                x += n[k]
        ax.text(x + 8, y, f"{len(nl.ff)} registers", va="center", color=GREY, fontsize=9)
    ax.set_yticks(range(len(rows)), list(reversed(rows))); ax.set_xlabel("standard cells"); ax.set_xlim(0, ax.get_xlim()[1] * 1.12); ax.tick_params(axis="y", length=0); ax.grid(axis="x", color=GRID)
    fig.legend([Rectangle((0, 0), 1, 1, color=COLOR[k]) for k in keys], ["lane A", "lane B", "lane C", "shared by the three"], loc="lower center", bbox_to_anchor=(0.5, 1.0), ncol=4, frameon=False); ax.set_title(title, loc="left", fontsize=11, pad=8); plt.show()


def harmful_in_logic(r):
    """(cells that did harm, cells hit) in a result of hit_every_gate, without the input buffers and the final vote."""
    logic = [v for k, v in r["by_role"].items() if not k.startswith(("input", "output"))]
    return sum(v["harmful"] for v in logic), sum(v["cells"] for v in logic)


def fig_hits(rows):
    """rows: {label: result of hit_every_gate}. Cells that did harm, out of all of them."""
    fig, ax = plt.subplots(figsize=(8, 0.55 * len(rows) + 1.1))
    for y, (name, r) in enumerate(reversed(rows.items())):
        inner, tot = harmful_in_logic(r)
        ax.barh(y, 100 * inner / tot, height=0.5, color="#257de0"); ax.text(100 * inner / tot + 0.8, y, f"{inner} of {tot} cells", va="center", fontsize=9)
    ax.set_yticks(range(len(rows)), list(reversed(rows))); ax.set_xlim(0, 100); ax.set_xlabel("% of the cells"); ax.set_title("Cells that do harm on their own: one wrong value, one clock cycle (pins and final vote not counted)", loc="left", fontsize=10.5); ax.tick_params(axis="y", length=0); ax.grid(axis="x", color=GRID); plt.show()


def fig_layout(def_file, lef_files, nl, title="", ax=None, height=7.5, legend=True):
    """Placed cells, read from the DEF that the flow wrote, coloured by the lane that lanecheck gave them."""
    box, die = lc.placement(def_file, lef_files); rect = {k: [] for k in COLOR}
    for n in nl.cells:
        if n in box: x0, y0, x1, y1 = box[n]; rect[nl.lane_of.get(n, "shared")].append([(x0, y0), (x1, y0), (x1, y1), (x0, y1)])
    W, H = die[2] - die[0], die[3] - die[1]
    if ax is None: fig, ax = plt.subplots(figsize=(height * W / H + 0.6, height))
    for k, v in rect.items(): ax.add_collection(PolyCollection(v, facecolor=COLOR[k], edgecolor="white", linewidth=0.15))
    ax.add_patch(Rectangle((die[0], die[1]), W, H, fill=False, color="#c2c2c2")); ax.set_xlim(die[0] - 2, die[2] + 2); ax.set_ylim(die[1] - 2, die[3] + 2); ax.set_aspect("equal"); ax.set_xlabel("µm"); ax.set_ylabel("µm"); ax.set_title(title, loc="left", fontsize=11)
    if legend: ax.legend([Rectangle((0, 0), 1, 1, color=COLOR[k]) for k in COLOR], ["lane A", "lane B", "lane C", "shared"], loc="upper left", bbox_to_anchor=(1.01, 1), frameon=False)
    return ax


def before_and_after(before, after, lefs, limit=20):
    """Two layouts side by side: (netlist, DEF) each. Added buffers closer than `limit` microns to another lane are circled."""
    fig, axes = plt.subplots(1, 2, figsize=(12, 3.9))
    for ax, (nl, d), name, last in zip(axes, (before, after), ("Before", "After"), (False, True)):
        box = lc.placement(d, lefs)[0]; best, _ = lc.separation(nl, box, 40); near = lc.separation(nl, box, limit)[1]
        added = [n for n in near if not nl.tag.search(n)]         # buffers: their names do not carry the lane
        fig_layout(d, lefs, nl, f"{name}: closest cells of two lanes {best[0]:.1f} µm apart", ax, legend=last)
        for n in added: ax.plot((box[n][0] + box[n][2]) / 2, (box[n][1] + box[n][3]) / 2, "o", ms=11, mfc="none", mec="#191919", mew=1.2)
        if added: print(f"{name}: {len(added)} buffers added by the tools sit less than {limit} µm from another lane (circled)")
        else: print(f"{name}: {len(near) or 'no'} cells of a lane are closer than {limit} µm to another lane")
    plt.tight_layout(); plt.show()


# ---- Simulation and waveforms ----
def _bench(verilog, sources, cycles, drive, show, name="tb"):
    """Runs `cycles` clock cycles and returns {signal: [value per cycle]}. `drive` is Verilog executed on every falling edge, with the cycle number in t."""
    d = Path(tempfile.mkdtemp()); (d / "tb.v").write_text(f"`timescale 1ns/1ps\n{verilog}\nmodule tb; reg clk = 0, rst_n = 0, en = 1, win = 0, kick = 0; reg [1:0] tsel = 0; wire sys_rst_n, pwr_cut, warn, seu; integer t = 0;\n"
        f" {drive[0]}\n always #5 clk = ~clk;\n always @(negedge clk) begin t = t + 1; rst_n = t > 8; {drive[1]} $display(\"@ {' '.join(['%0d'] * len(show))}\", {', '.join(show)}); if (t == {cycles}) $finish; end\nendmodule\n")
    subprocess.run(["iverilog", "-g2005", "-s", "tb", "-o", "tb", "tb.v", *map(str, sources)], cwd=d, check=True)
    rows = [l.split()[1:] for l in subprocess.run(["vvp", "-n", "tb"], cwd=d, capture_output=True, text=True).stdout.splitlines() if l[0] == "@"]
    return {k: [int(r[i]) if r[i].isdigit() else float("nan") for r in rows] for i, k in enumerate(show)}


def wave(sig, names, marks=(), title="", unit=32, xlabel="time (ticks, about 1 ms each with a 32.768 kHz crystal)", span=None):
    fig, ax = plt.subplots(figsize=(8, 0.55 * len(names) + 1.0)); n = len(next(iter(sig.values()))); x = [i / unit for i in range(n)]
    for y, (k, label, c) in enumerate(reversed(names)): ax.step(x, [0.62 * v + y for v in sig[k]], where="post", color=c, lw=1.4)
    for t, text in marks: ax.axvline(t / unit, color="#dc3c3d", lw=1, ls=(0, (3, 2))); ax.text(t / unit, len(names) - 0.12, " " + text, color=INK, fontsize=9, va="bottom")
    ax.set_yticks([y + 0.3 for y in range(len(names))], [l for _, l, _ in reversed(names)]); ax.tick_params(axis="y", length=0); ax.set_xlabel(xlabel); ax.set_xlim(*(span or (0, n / unit))); ax.set_title(title, loc="left", fontsize=11, pad=20 if marks else 8); plt.show()


def demo_rtl():
    """A computer that works, then hangs for good: three resets and then the power is cut."""
    s = _bench("", WDT, 6600, ("wdt_top dut (.clk(clk), .rst_n(rst_n), .en(en), .win(win), .tsel(tsel), .kick(kick), .sys_rst_n(sys_rst_n), .pwr_cut(pwr_cut), .warn(warn), .seu(seu));\n integer up = 0;",
        "up = (sys_rst_n === 1) ? up + 1 : 0; kick = (t < 1400) ? (t % 300) < 8 : (t > 1400 && up > 60 && up < 70);"), ["kick", "warn", "sys_rst_n", "pwr_cut"])
    wave(s, [("kick", "kick (from the computer)", INK), ("warn", "warn", GREY), ("sys_rst_n", "sys_rst_n", "#257de0"), ("pwr_cut", "pwr_cut", "#dc3c3d")], [(1400, "the computer hangs")], "Every time the computer wakes up it kicks once and hangs again")


def glitch_demo(nets, cells, T=720):
    """One wrong value, one cycle, on one cell of each netlist, while the computer is working. cells: {label: candidates}; keeps the first that resets the computer."""
    out = {}
    for label, nl in nets.items():
        lib = nl.work / "cells.v"
        if not lib.exists(): yosys(nl.lib.replace("\n", "; ") + "proc; write_verilog -noattr cells.v", nl.work)
        for c in cells[label]:
            test, _ = nl.module("test", flip=[c])
            inst = f"wire h = (t == {T}); wire [{len(nl.ff) - 1}:0] q; test dut (" + ", ".join(f".\\{p} ({p})" for p in nl.ports) + ", .lc_x(h), .lc_q(q));"
            s = _bench(test, [lib], 3600, (inst, "kick = (t % 300) < 8;"), ["kick", "sys_rst_n", "pwr_cut"])
            if s["sys_rst_n"][100:].count(0) > 200 and max(s["pwr_cut"][100:]) == 0: break
        out[label] = (c, nl.cells[c][0].split("__")[-1], s)
    (a, (ca, ta, sa)), (b, (cb, tb, sb)) = out.items()
    wave({"kick": sb["kick"], "a": sa["sys_rst_n"], "b": sb["sys_rst_n"]}, [("kick", "kick (the computer is fine)", INK), ("a", f"sys_rst_n, {a}", "#257de0"), ("b", f"sys_rst_n, {b}", "#f47230")], [(T, f"one gate ({tb}) is wrong for one clock cycle")], "Same RTL, one wrong gate in each")


def table(rows, head):
    from IPython.display import HTML, display
    c = lambda v, t="td", a="right": f"<{t} style='text-align:{a};padding:3px 12px'>{v}</{t}>"
    display(HTML("<table><tr>" + "".join(c(h, "th", "left" if i == 0 else "right") for i, h in enumerate(head)) + "</tr>" + "".join("<tr>" + "".join(c(v, "td", "left" if i == 0 else "right") for i, v in enumerate(r)) + "</tr>" for r in rows) + "</table>"))


def report(nl, must, reset="rst_n=0", assume=None, solver="yices"):
    """lanecheck on an open netlist, as one row of a table."""
    sh = nl.shared(); lanes = [lc.check(nl, l, assume, reset, solver, must) for l in nl.lanes]; sp, role, _ = lc.shared_attack(nl, sh, lanes, solver=solver, must=must)
    cone = pin_cone(nl); inner = [n for n in sp if not role[n].startswith(("input", "output")) and n not in cone]
    ok = len(nl.lanes) == 3 and all(r["verdict"] == "PASS" for r in lanes)
    return {"lanes": lanes, "lanes_found": len(nl.lanes), "covered": 100 * sum(1 for n in nl.cells if n in nl.lane_of) / len(nl.cells), "single_gates": inner, "input_buffers": [n for n in sp if role[n].startswith("input") and n not in cone], "final_vote": [n for n in sp if n not in inner and not (role[n].startswith("input") and n not in cone)], "outputs": sp,
            "verdict": "NOT PROVEN" if not ok else f"FAIL: {len(inner)} single gates" if inner else "PASS"}
