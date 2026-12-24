#!/usr/bin/env python3
"""Questions about the routed chip that the usual timing report does not answer.

    tables      is any delay outside of what the library measured?
    coupling    what if the neighbours of every wire switch against it, all of them, at the same time?
    clocks      how far apart can two of the twenty clock trees drift before a path fails? And with the neighbours moving too?
    power       how much does it take while it waits, and while it sends frames?
    trunk       the wire of the clock pin is common to every part. Can its neighbours fake a clock edge?
    flipflop    a pin, or a part that is lost, may change right at the clock edge. How long does a flip-flop stay undecided?
    wires       how long is the wire between two gates of the same part?
    cost        how much more area does the chip take than the same one with a single lane and no votes? The watchdog too

    python pnr/margins/margins.py [--only coupling,clocks,...] [--json FILE]           v5.3.1
    python pnr/margins/margins.py --top NAME --netlist chip.nl.v --def chip.def        another layout with the same pins

It needs openroad, sta, iverilog, magic, ngspice and yosys in the PATH, and PDK_ROOT with sky130A. `trunk` and `flipflop` use the transistors of the PDK.
"""
import argparse
import gzip
import json
import math
import os
import re
import statistics
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PDK = Path(os.environ.get("PDK_ROOT", ".")) / "sky130A"
HD = PDK / "libs.ref/sky130_fd_sc_hd"
SS, TT, FF = "ss_100C_1v60", "tt_025C_1v80", "ff_n40C_1v95"
CORNERS = [(SS, "max"), (TT, "nom"), (FF, "min"), (FF, "max")]       # transistors, wires
SPICE = {SS: ("ss", 100, 1.6), TT: ("tt", 25, 1.8), FF: ("ff", -40, 1.95)}
PART = re.compile(r"u_lane_[abc]\b|u_smp_[abc]\b|gen_col\[\d+\]")
CLOCK = re.compile(r"(^clk$|clknet|u_ck|\.ck$|(^|\.)ck$|delaynet)")

SDC = """
create_clock -name clk -period 20 [get_ports clk]
set ins {}; foreach p [all_inputs] { if {[get_property $p full_name] ne "clk"} { lappend ins $p } }
set_input_delay 4 -clock clk $ins; set_output_delay 4 -clock clk [all_outputs]
set_driving_cell -lib_cell sky130_fd_sc_hd__inv_2 -pin Y $ins
CLOCK_SOURCE
set_load 0.033442 [all_outputs]
set_max_transition 0.75 [current_design]; set_max_capacitance 0.2 [current_design]
set_clock_uncertainty 0.25 [get_clocks clk]; set_clock_transition 0.15 [get_clocks clk]
set_timing_derate -early 0.95; set_timing_derate -late 1.05
set_propagated_clock [get_clocks clk]
"""
SOURCE = "set_driving_cell -lib_cell sky130_fd_sc_hd__%s -pin %s [get_ports clk]"
SDC, WEAK, SLOW_EDGE = (SDC.replace("CLOCK_SOURCE", x) for x in (SOURCE % ("clkbuf_16", "X"), SOURCE % ("inv_2", "Y"), "set_input_transition 3.0 [get_ports clk]"))


def run(cmd, cwd, **kw):
    p = subprocess.run([str(c) for c in cmd], cwd=cwd, capture_output=True, text=True, **kw)
    if p.returncode:
        raise SystemExit(f"{cmd[0]} failed:\n{(p.stdout + p.stderr)[-1500:]}")
    return p.stdout


class Chip:
    def __init__(self, top, netlist, layout, work):
        self.top, self.work = top, Path(work)
        self.nl, self.df = self.work / "chip.nl.v", self.work / "chip.def"
        for src, dst in ((netlist, self.nl), (layout, self.df)):
            dst.write_bytes(gzip.open(src).read() if str(src).endswith(".gz") else Path(src).read_bytes())
        self.done = {}

    def spef(self, wires, coupled=False):
        """Resistance and capacitance of the wires. coupled: with the capacitance to each neighbour on its own."""
        out = self.work / f"{wires}{'_coupled' if coupled else ''}.spef"
        if not out.exists():
            (self.work / "rcx.tcl").write_text(
                f"read_lef {HD}/techlef/sky130_fd_sc_hd__{wires}.tlef\nread_lef {HD}/lef/sky130_fd_sc_hd.lef\nread_lef {HD}/lef/sky130_ef_sc_hd.lef\n"
                f"read_def {self.df}\ndefine_process_corner -ext_model_index 0 X\n"
                f"extract_parasitics -ext_model_file {PDK}/libs.tech/openlane/rules.openrcx.sky130A.{wires}.calibre -lef_res"
                f"{' -coupling_threshold 0.0 -context_depth 5' if coupled else ''}\nwrite_spef {out}\n")
            run(["openroad", "-exit", "rcx.tcl"], self.work)
        return out

    def neighbours(self, wires, factor):
        """The same wires, with the capacitance to the neighbours multiplied and sent to ground: 1 if they are quiet, 2 if they move against, 0 if they move along."""
        src, out = self.spef(wires, True), self.work / f"{wires}_x{factor:.3f}.spef"
        if not out.exists():
            text, total, coupled = lump(src.read_text(), factor)
            out.write_text(text)
            self.done[f"coupled_{wires}"] = coupled / total
        return out

    def sta(self, corner, spef, body, slow=None, sdc=SDC):
        """slow: other wires for the paths whose delay is the largest one."""
        (self.work / "sta.tcl").write_text(f"read_liberty {HD}/lib/sky130_fd_sc_hd__{corner}.lib\nread_verilog {self.nl}\nlink_design {self.top}\n{sdc}\n"
                                           + (f"read_spef -min {spef}\nread_spef -max {slow}\n" if slow else f"read_spef {spef}\n") + f"{body}\nexit\n")
        return run(["sta", "-exit", "sta.tcl"], self.work)

    def slack(self, corner, spef, slow=None):
        s = re.search(r"== (\S+) (\S+)", self.sta(corner, spef, 'puts "== [worst_slack -max] [worst_slack -min]"', slow))
        return float(s[1]), float(s[2])


def lump(text, factor):
    """SPEF without couplings: each one goes to ground on its own node. The node of a coupling is the one of the net that is being described."""
    out, cap, own, head, total, coupled = [], None, set(), 0, 0.0, 0.0

    def close():
        nonlocal cap
        out[head] = " ".join(out[head].split()[:2] + [f"{sum(max(c, 1e-6) for c in cap.values()):.6g}"])
        out.extend(f"{i} {n} {max(c, 1e-6):.6g}" for i, (n, c) in enumerate(cap.items(), 1))
        cap = None

    for line in text.split("\n"):
        w = line.split()
        if line.startswith("*D_NET"):
            net, own, head = w[1], set(), len(out)
        elif line.startswith(("*P ", "*I ")):
            own.add(w[1])
        elif line.startswith("*CAP"):
            out.append(line)
            cap = {}
            continue
        elif line.startswith(("*RES", "*END")) and cap is not None:
            close()
        if cap is None:
            out.append(line)
        elif len(w) == 3:
            cap[w[1]] = cap.get(w[1], 0) + float(w[2])
            total += float(w[2])
        elif len(w) == 4:
            node = w[1] if w[1].startswith(net + ":") or w[1] in own else w[2]
            cap[node] = cap.get(node, 0) + factor * float(w[3])
            total += float(w[3])
            coupled += float(w[3])
    return "\n".join(out), total, coupled


def library(corner):
    """{cell: {pin: [is an output, capacitance, largest load of its tables, slowest edge of its tables]}}"""
    lib, stack = {}, []
    for line in (HD / f"lib/sky130_fd_sc_hd__{corner}.lib").read_text().split("\n"):
        m = re.match(r"\s*(\w+)\s*\((.*)\)\s*\{", line)
        if m:
            stack.append((m[1], m[2].strip('" ')))
        elif line.strip() == "}":
            stack.pop()
        if len(stack) > 2 and stack[1][0] == "cell" and stack[2][0] == "pin":
            pin = lib.setdefault(stack[1][1], {}).setdefault(stack[2][1], [False, 0.0, 0.0, 0.0])
            if len(stack) == 3 and (m := re.match(r"\s*capacitance : ([\d.]+);", line)):
                pin[1] = float(m[1])
            elif len(stack) == 3 and re.match(r'\s*direction : "output"', line):
                pin[0] = True
            elif stack[-1][0].endswith(("_rise", "_fall", "_transition")) and (m := re.match(r'\s*index_([12])\("([^"]+)"', line)):
                pin[4 - int(m[1])] = max(pin[4 - int(m[1])], *map(float, m[2].split(",")))
    return lib


def parts(c):
    """What part each cell belongs to, for tools/lanecheck.py: the buffers that the flow added have no name, and they go with the part that they feed."""
    sys.path.insert(0, str(ROOT / "tools"))
    import lanecheck
    return lanecheck.Netlist([c.nl], [HD / f"lib/sky130_fd_sc_hd__{TT}.lib"], c.top, r"u_lane_([abc])\b", c.work, parts=[r"u_(smp_[abc])\b", r"gen_(col\[\d+\])"]).lane


def tables(c):
    """A delay table has two sides: how slow the input is, and how much the output has to move. Outside of them the program can only guess.
    Each corner has its own library, and the tables of the slow one reach further than the others."""
    used, r, part = set(re.findall(r"^\s*(sky130_fd_sc_hd__\w+) ", c.nl.read_text(), re.M)), {}, parts(c)
    for corner, wires in CORNERS:
        lib, names, net_of, load, net, t = library(corner), {}, {}, 0.0, None, {"nets": 0, "largest_load_pF": 0.0, "closest_to_its_end": 0.0, "nets_outside": 0}
        cells = defaultdict(set)
        for line in c.spef(wires).read_text().split("\n"):
            w = line.split()
            if len(w) == 2 and re.fullmatch(r"\*\d+", w[0]):
                names[w[0]] = w[1]
            elif line.startswith("*D_NET"):
                net, load, end = w[1], float(w[2]), None
            elif net and line.startswith("*I "):
                cell, pin = w[1].split(":")
                net_of[f"{names[cell]}/{pin}".replace("\\", "")] = net
                cells[net].add(names[cell].replace("\\", ""))
                out, cap, most, _ = lib[w[-1]][pin]
                load, end = load + (0 if out else cap), most if out else end
            elif net and line.startswith("*P "):
                port = names.get(w[1], w[1])
                net_of[port] = net
                end = lib["sky130_fd_sc_hd__clkbuf_16"]["X"][2] if port == "clk" else end
            elif net and line.startswith("*CAP"):
                if end:
                    t["nets"] += 1
                    t["largest_load_pF"] = max(t["largest_load_pF"], load)
                    t["closest_to_its_end"] = max(t["closest_to_its_end"], load / end)
                    t["nets_outside"] += load > end
                net = None
        # every pin, with the limit that only a wire without any delay meets
        o = c.sta(corner, c.spef(wires), "set_max_transition 0.01 [current_design]\nreport_check_types -max_slew -violators -digits 5")
        slow = {m[0].replace("\\", ""): float(m[1]) for m in re.findall(r"^(\S+)\s+0\.01000\s+([\d.]+)\s+\S+ \(VIOLATED\)", o, re.M)}
        over = [{p for p, x in slow.items() if x > limit} for limit in (0.75, 1.5)]
        nets = [{net_of[p] for p in pins} for pins in over]
        t.update({"slowest_edge_ns": max(slow.values()), "slowest_edge_in_the_tables_ns": min(p[3] for n in used & set(lib) for p in lib[n].values() if p[3]),
                  "pins_over_0.75_ns": len(over[0]), "in_nets": len(nets[0]), "pins_over_1.5_ns": len(over[1]), "in_those_nets": len(nets[1])})
        where = Counter(len({part(x) for x in cells[n]} - {None}) > 1 for n in nets[0])
        t["of_those_nets_between_two_parts_or_more"] = where[True]
        r[f"{corner} {wires}"] = t
    return r


def coupling(c):
    """A share of the neighbours of every wire in the chip switches at the same time as the wire, always in the way that hurts: against it where the path should hurry,
    along with it where the path should wait. The clock wires too. No real chip does this at once, so it is a bound and not a prediction."""
    def slack(corner, wires, share):
        return c.slack(corner, c.neighbours(wires, 1 - share), c.neighbours(wires, 1 + share))

    r = {"all_the_neighbours": {}, "setup_ns_with_quiet_neighbours": slack(SS, "max", 0)[0], "hold_ns_with_quiet_neighbours": slack(FF, "min", 0)[1]}
    for corner, wires in CORNERS:
        r["all_the_neighbours"][f"{corner} {wires}"] = dict(zip(("setup_ns", "hold_ns"), slack(corner, wires, 1)))
    for k, cases, side in (("setup", ((SS, "max"),), 0), ("hold", ((FF, "min"), (FF, "max")), 1)):
        lo, hi = 0.0, 1.0
        while hi - lo > 0.01:
            mid = (lo + hi) / 2
            lo, hi = (mid, hi) if min(slack(*x, mid)[side] for x in cases) >= 0 else (lo, mid)
        r[f"share_with_which_{k}_still_holds"] = lo
    r["share_of_wire_capacitance_to_neighbours"] = c.done["coupled_max"]
    return r


def clocks(c):
    """Every clock path a bit faster if that hurts, and a bit slower if that hurts. Two trees have nothing in common but the pin, so this is two trees that drift apart.
    The 0.25 ns that the analysis keeps in reserve are there for this and for the neighbours, so there is an answer with both: half of the neighbours against every path.
    The last ones are about whatever moves the clock pin: an edge that takes 3 ns, and an inverter instead of the clkbuf_16 that we ask for."""
    loop = """
foreach u {%s} { set_clock_uncertainty $u [get_clocks clk]
  for {set x 5} {$x <= 60} {incr x} { set_timing_derate -clock -early [expr 1-$x/100.0]; set_timing_derate -clock -late [expr 1+$x/100.0]
    if {[worst_slack -min] < 0 || [worst_slack -max] < 0} break }
  puts "== $u [expr $x-1]" }"""
    whole, reserve, both = "percent_with_the_reserve_untouched", "percent_using_the_reserve_of_0.25_ns", "percent_using_the_reserve_and_with_half_of_the_neighbours_against"
    r = {whole: {}, reserve: {}, both: {}, "hold_ns": {}, "setup_and_hold_with_a_slow_edge_at_the_clock_pin": {}}
    for corner, wires in CORNERS:
        o, k = c.sta(corner, c.spef(wires), f'puts "hold [worst_slack -min]"\n{loop % "0.25 0.0"}'), f"{corner} {wires}"
        for u, x in re.findall(r"== (\S+) (\d+)", o):
            r[whole if float(u) else reserve][k] = int(x)
        r["hold_ns"][k] = float(re.search(r"hold (\S+)", o)[1])
        o = c.sta(corner, c.neighbours(wires, 0.5), loop % "0.0", c.neighbours(wires, 1.5))
        r[both][k] = int(re.search(r"== \S+ (\d+)", o)[1])
        r["setup_and_hold_with_a_slow_edge_at_the_clock_pin"][k] = [float(x) for x in re.search(r"== (\S+) (\S+)", c.sta(corner, c.spef(wires), 'puts "== [worst_slack -max] [worst_slack -min]"', sdc=SLOW_EDGE)).groups()]
    inside = "\n".join('puts "== [get_property [lindex [find_timing_paths -from [all_registers -clock_pins] -to [all_registers -data_pins] -path_delay %s] 0] slack]"' % x for x in ("max", "min"))
    for name, sdc in (("clkbuf_16", SDC), ("inv_2", WEAK)):
        o = c.sta(SS, c.spef("max"), 'puts "== [worst_slack -max]"\n' + inside, sdc=sdc)
        r[f"slow_corner_with_{name}_at_the_clock_pin"] = dict(zip(("setup_ns", "setup_between_registers_ns", "hold_between_registers_ns"), map(float, re.findall(r"== (\S+)", o))))
    return r


def power(c):
    """No glitches are counted: the simulation has no delays."""
    v, r = HD / "verilog", {}
    run(["iverilog", "-g2012", "-DFUNCTIONAL", "-DUNIT_DELAY=#0", f"-DTOP={c.top}", "-s", "bench", "-o", "bench.vvp", Path(__file__).with_name("bench.v"),
         c.nl, v / "primitives.v", v / "sky130_fd_sc_hd.v"], c.work)
    for use, arg in (("wait", "+wait"), ("send", "+send")):
        pairs, gap = re.search(r"(\d+) pairs of symbols, the longest gap (\d+) cycles", run(["vvp", "bench.vvp", arg], c.work)).groups()
        assert (int(pairs) > 300 and gap == "13") if use == "send" else pairs == "0", (pairs, gap)
        o = c.sta(TT, c.spef("nom"), f"read_power_activities -scope bench/dut -vcd {use}.vcd\nreport_power")
        r[use + "_mW"] = 1000 * float(re.search(r"^Total\s+\S+\s+\S+\s+\S+\s+(\S+)", o, re.M)[1])
        r["clock_mW"] = 1000 * float(re.search(r"^Clock\s+\S+\s+\S+\s+\S+\s+(\S+)", o, re.M)[1])
    return r


def spice(c, name, deck):
    (c.work / f"{name}.sp").write_text(deck)
    return subprocess.run(["ngspice", "-b", f"{name}.sp"], cwd=c.work, capture_output=True, text=True).stdout


def models(corner):
    k, temp, v = SPICE[corner]
    return f"* {corner}\n.lib {PDK}/libs.tech/ngspice/sky130.lib.spice {k}\n.include {HD}/spice/sky130_fd_sc_hd.spice\n.temp {temp}\nVdd vdd 0 {v}\n", v


def length(c, net):
    """Microns of wire of a net, from the DEF."""
    text = c.df.read_text()
    units, body = int(re.search(r"UNITS DISTANCE MICRONS (\d+)", text)[1]), re.search(rf"\n\s*- {re.escape(net)} \(.*?;", text, re.S)[0]
    total = 0
    for piece in re.split(r"\b(?:ROUTED|NEW)\b", body)[1:]:
        x = y = None
        for a, b in re.findall(r"\(\s*(\S+)\s+(\S+)(?:\s+\d+)?\s*\)", piece.split("RECT")[0]):
            a, b = int(a) if a != "*" else x, int(b) if b != "*" else y
            total += abs(a - x) + abs(b - y) if x is not None else 0
            x, y = a, b
    return total / units


def trunk(c, edge=0.05):
    """The clock pin with its wire as it was routed, moved by a clkbuf_16. Its neighbours switch together, in `edge` ns, while the clock is quiet."""
    names, rows, sec, on = {}, {"r": [], "c": [], "x": [], "i": []}, None, False
    for line in c.spef("max", True).read_text().split("\n"):
        w = line.split()
        if len(w) == 2 and re.fullmatch(r"\*\d+", w[0]):
            names[w[0]] = w[1]
        elif line.startswith("*D_NET"):
            on, net = names.get(w[1], w[1]) == "clk", w[1]
        elif on and line.startswith(("*CAP", "*RES")):
            sec = line[1]
        elif on and line.startswith("*END"):
            break
        elif on and line.startswith("*I "):
            rows["i"].append((w[1], w[-1]))
        elif on and sec == "R" and len(w) == 4:
            rows["r"].append((w[1], w[2], float(w[3])))
        elif on and sec == "C" and len(w) == 3:
            rows["c"].append((w[1], float(w[2])))
        elif on and sec == "C" and len(w) == 4:
            mine = w[1] if w[1].startswith(net + ":") or w[1] == "clk" or w[1] in dict(rows["i"]) else w[2]
            rows["x"].append((mine, float(w[3])))
    n = lambda x: "n_" + re.sub(r"\W", "_", x)
    first = [i for i in rows["i"] if "diode" not in i[1]]
    r = {"first_gates": len(first), "length_mm": length(c, "clk") / 1000, "capacitance_fF": 1000 * sum(v for _, v in rows["c"] + rows["x"]), "to_neighbours_fF": 1000 * sum(v for _, v in rows["x"]),
         "largest_bump_V": 0.0, "largest_bump_after_the_first_gate_V": 0.0}
    for corner in (TT, FF):
        for level in (0, 1):
            head, v = models(corner)
            at = v * level
            deck = head + f"Va agg 0 PWL(0 {at} 2n {at} {2 + edge}n {v - at})\nVi in 0 {at}\nXd in 0 0 vdd vdd {n('clk')} sky130_fd_sc_hd__clkbuf_16\n"
            deck += "".join(f"R{q} {n(a)} {n(b)} {max(x, 1e-3)}\n" for q, (a, b, x) in enumerate(rows["r"]))
            deck += "".join(f"C{q} {n(a)} 0 {x}p\n" for q, (a, x) in enumerate(rows["c"]) if x > 0)
            deck += "".join(f"Cx{q} {n(a)} agg {x}p\n" for q, (a, x) in enumerate(rows["x"]) if x > 0)
            deck += "".join(f"X{q} {n(a)} 0 0 vdd vdd o{q} {b}\nCo{q} o{q} 0 10f\n" for q, (a, b) in enumerate(first))
            deck += ".tran 5p 6n\n.control\nrun\n" + "".join(f"meas tran {k}{q} {'MIN' if level else 'MAX'} v({s}) from=1.9n to=6n\n" for q, (a, _) in enumerate(first)
                                                               for k, s in (("in", n(a)), ("out", f"o{q}"))) + "quit\n.endc\n.end\n"
            got = {k: [abs(float(x) - at) for x in re.findall(rf"^{k}\d+\s*=\s*([-\d.e+]+)", spice(c, "trunk", deck), re.M)] for k in ("in", "out")}
            assert len(got["in"]) == len(got["out"]) == len(first), "ngspice did not answer"
            r["largest_bump_V"] = max(r["largest_bump_V"], *got["in"])
            r["largest_bump_after_the_first_gate_V"] = max(r["largest_bump_after_the_first_gate_V"], *got["out"])
    return r


def with_its_wires(c, cell):
    """The transistors of a cell with the capacitance of its own wires, extracted from its layout. The netlist that comes with the PDK leaves them out, and here they count."""
    out = c.work / f"{cell}.spice"
    if not out.exists():
        (c.work / "cell.tcl").write_text(f"drc off\ncrashbackups stop\ngds read {HD}/gds/sky130_fd_sc_hd.gds\nload {cell}\nselect top cell\nextract all\n"
                                         f"ext2spice lvs\next2spice cthresh 0\next2spice -o {out}\nquit -noprompt\n")
        run(["magic", "-dnull", "-noconsole", "-rcfile", PDK / "libs.tech/magic/sky130A.magicrc", "cell.tcl"], c.work, stdin=subprocess.DEVNULL)
    text = out.read_text()
    return text, re.search(rf"\.subckt {cell} (.*)", text)[1].split()


def tau(c, corner, cell):
    """Bisection of the moment at which D changes, until the flip-flop does not know what to do. The time that it takes to decide grows with the logarithm of how
    close that moment is, and the slope is tau."""
    head, v = models(corner)
    sub, order = with_its_wires(c, cell)
    head = head.replace(f".include {HD}/spice/sky130_fd_sc_hd.spice\n", sub)
    drive, _ = with_its_wires(c, "sky130_fd_sc_hd__buf_2")
    at = {"CLK": "ck", "D": "d", "Q": "q", "VGND": "0", "VNB": "0", "VPWR": "vdd", "VPB": "vdd", "A": "din", "X": "d"}
    buf = " ".join(at[p] for p in with_its_wires(c, "sky130_fd_sc_hd__buf_2")[1])
    lo, hi, points = 5.0e-9, 6.3e-9, []
    while hi - lo > 4e-22 and len(points) < 46:
        t = (lo + hi) / 2
        deck = head + drive + (f".option method=gear reltol=1e-5 abstol=1e-14 vntol=1e-8\nVd din 0 PWL(0 0 {t:.21e} 0 {t + 1e-10:.21e} {v})\n"
                               f"Vk ck 0 PWL(0 0 1n 0 1.1n {v} 3n {v} 3.1n 0 6n 0 6.1n {v} 16n {v})\nXb {buf} sky130_fd_sc_hd__buf_2\n"
                               f"Xq {' '.join(at[p] for p in order)} {cell}\nCq q 0 20f\n.tran 2p 14n\n.control\nrun\nlinearize v(q)\nwrdata q.dat v(q)\nquit\n.endc\n.end\n")
        spice(c, "flipflop", deck)
        wave = [tuple(map(float, l.split()[:2])) for l in (c.work / "q.dat").read_text().splitlines()]
        took = [x for (x, y), (_, z) in zip(wave, wave[1:]) if x > 6e-9 and (y - v / 2) * (z - v / 2) <= 0]
        one = wave[-1][1] > v / 2
        points.append((t, took[-1] - 6.05e-9 if one and took else None))
        lo, hi = (t, hi) if one else (lo, t)
    edge = (lo + hi) / 2
    xy = [(math.log(edge - t), d) for t, d in points if d and 1e-17 < edge - t < 3e-12]
    mx, my = (statistics.mean(z) for z in zip(*xy))
    return -sum((x - mx) * (y - my) for x, y in xy) / sum((x - mx) ** 2 for x, _ in xy)


def flipflop(c, rate=5e6, window=1e-10):
    """How long do the registers that may read a signal in motion have to decide, and how often is that too short? Two kinds of them matter (tools/lanecheck.py proves that
    the others may stay undecided forever): the first flip-flops of the samplers, that read the pins, and the ones of the lanes that read a column of the memory, when that
    column is lost. The time is the slack of the paths that start in each one.
    rate: how many times per second a pin changes. The lost column changes in every cycle. window: a generous guess of the time in which a flip-flop is at risk."""
    types = {n.strip().lstrip("\\"): t for t, n in re.findall(r"\n\s*(sky130_fd_sc_hd__\w+)\s+(\\\S+ |\w+)\s*\(", c.nl.read_text())}
    quote = lambda n: re.sub(r"[][]", lambda m: "\\" + m[0], n)
    ffs = [n for n in types if "__df" in types[n]]
    pins, columns, r = [n for n in ffs if "u_smp_" in n], {}, {}
    for n in ffs:
        if "gen_col[" in n:
            columns.setdefault(PART.search(n)[0], []).append(n)
    ask = "\n".join("puts \"== %s [lmap p [get_fanout -flat -endpoints_only -from [get_pins {%s}]] {get_full_name $p}]\"" % (k, " ".join(quote(n) + "/Q" for n in v)) for k, v in columns.items())
    readers = {k: sorted({p.rpartition("/")[0].replace("\\", "") for p in v.split() if "u_lane_" in p}) for k, v in re.findall(r"== (\S+) (.*)", c.sta(TT, c.spef("nom"), ask))}
    assert len(readers) == 14 and all(readers.values())
    regs = sorted(set(pins).union(*readers.values()))
    for corner, wires in ((SS, "max"), (TT, "nom")):
        k = {t: tau(c, corner, t) for t in sorted({types[n] for n in regs})}
        o = c.sta(corner, c.spef(wires), "\n".join('puts "== %d [get_property [lindex [find_timing_paths -from [get_cells {%s}] -path_delay max] 0] slack]"' % x for x in enumerate(map(quote, regs))))
        left = {regs[int(i)]: float(x) * 1e-9 for i, x in re.findall(r"== (\d+) (\S+)", o)}
        risk = lambda names: sum(window / 20e-9 * math.exp(-left[n] / k[types[n]]) for n in names)       # that one change, at any moment of the cycle, is not decided in time
        worst = max(readers.values(), key=risk)
        r[corner] = {"tau_ps": {t: 1e12 * x for t, x in k.items()},
                     "pins": {"registers": len(pins), "time_to_decide_ns": 1e9 * min(left[n] for n in pins), "log10_of_the_seconds_between_failures": -math.log10(risk(pins) * rate)},
                     "a column lost": {"registers": len(worst), "time_to_decide_ns": 1e9 * min(left[n] for v in readers.values() for n in v),
                                       "log10_of_the_chance_in_one_change": math.log10(risk(worst)), "log10_of_the_seconds_between_failures": -math.log10(risk(worst) * 50e6)}}
    return r


def wires(c):
    """Nets with two pins whose cells are in the same part."""
    names, caps, net, pins = {}, [], None, []
    for line in c.spef("nom").read_text().split("\n"):
        w = line.split()
        if len(w) == 2 and re.fullmatch(r"\*\d+", w[0]):
            names[w[0]] = w[1].replace("\\", "")
        elif line.startswith("*D_NET"):
            net, total, pins = names.get(w[1], w[1]), float(w[2]), []
        elif line.startswith("*I "):
            pins.append(names.get(w[1].split(":")[0], w[1]))
        elif line.startswith(("*RES", "*END")) and net:
            own = {(PART.search(p) or [None])[0] for p in pins}
            if len(pins) == 2 and len(own) == 1 and None not in own and not CLOCK.search(net):
                caps.append(1000 * total)
            net = None
    return {"nets": len(caps), "median_fF": statistics.median(caps), "over_10_fF": sum(x > 10 for x in caps) / len(caps), "over_20_fF": sum(x > 20 for x in caps) / len(caps)}


def cost(c):
    """Area of the cells after the synthesis. The memory of RadLink-130 has its error-correcting code in both. With one lane there is nothing to keep apart, so everything is flat."""
    lib, r = HD / f"lib/sky130_fd_sc_hd__{TT}.lib", {}
    never = " ".join(f"-dont_use {x}" for x in json.loads((ROOT / "pnr/local/config_v53.json").read_text())["EXTRA_EXCLUDED_CELLS"])
    rtl = ROOT / "rtl"
    dog = [*sorted((ROOT / "watchdog/rtl").glob("*.v")), rtl / "tmr_maj_v51.v", rtl / "clk_root_v53.v", rtl / "io_sync_v53.v"]
    chip = [(ROOT / "pnr/local" / f).resolve() for f in json.loads((ROOT / "pnr/local/config_v53.json").read_text())["VERILOG_FILES"]]
    for name, top, files in (("RadLink-130 v5.3", "radlink_soc_v53_top", chip), ("watchdog", "wdt_top", dog)):
        area = []
        for lanes in (1, 0):
            flat = "" if lanes else "setattr -mod -unset keep_hierarchy *\nsetattr -unset keep_hierarchy */*\nflatten\n"
            (c.work / "cost.ys").write_text(f"read_verilog -sv {' '.join(map(str, files))}\nhierarchy -check -top {top} -chparam TMR {lanes}\nproc\n{flat}synth -top {top}\n"
                                            f"techmap -map {ROOT}/pnr/map_v53.v\ndfflibmap {never} -liberty {lib}\nabc {never} -liberty {lib} -D 20000\nopt_clean -purge\nstat -liberty {lib}\n")
            area.append(float(re.findall(r"Chip area for .*: ([\d.]+)", run(["yosys", "cost.ys"], c.work))[-1]))
        r[name] = {"three_lanes_um2": area[0], "one_lane_um2": area[1], "times": area[0] / area[1]}
    return r


ALL = {f.__name__: f for f in (tables, coupling, clocks, power, trunk, flipflop, wires, cost)}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--top", default="radlink_soc_v53_top")
    ap.add_argument("--netlist", default=ROOT / "pnr/resultados/v5.3.1.nl.v.gz")
    ap.add_argument("--def", dest="layout", default=ROOT / "gds/radlink_v531.def.gz")
    ap.add_argument("--only", default=",".join(ALL))
    ap.add_argument("--json")
    a = ap.parse_args()
    answer = {}
    with tempfile.TemporaryDirectory() as work:
        chip = Chip(a.top, a.netlist, a.layout, work)
        for name in a.only.split(","):
            answer[name] = ALL[name](chip)
            print(name, json.dumps(answer[name], indent=1), flush=True)
    if a.json:
        old = json.loads(Path(a.json).read_text()) if Path(a.json).exists() else {}
        Path(a.json).write_text(json.dumps({**old, **answer}, indent=1) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
