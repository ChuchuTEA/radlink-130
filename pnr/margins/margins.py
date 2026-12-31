#!/usr/bin/env python3
"""Questions about the routed chip that the usual timing report does not answer.

    tables      is any delay outside of what the library measured?
    coupling    what if the neighbours of every wire switch against it, all of them, at the same time?
    clocks      how far apart can two of the twenty clock trees drift before a path fails? And with the neighbours moving too?
    power       how much does it take while it waits, and while it sends frames?
    trunk       the wire of the clock pin is common to every part. Can its neighbours fake a clock edge, or break one in two?
    supply      how much does the voltage of the chip fall after each clock edge, in the package that docs/datasheet.md proposes?
    flipflop    a pin, or a part that is lost, may change right at the clock edge. How long does a flip-flop stay undecided?
    wires       how long is the wire between two gates of the same part?
    cost        how much more area does the chip take than the same one with a single lane and no votes? The watchdog too

    python pnr/margins/margins.py [--only coupling,clocks,...] [--json FILE]           v5.4
    python pnr/margins/margins.py --top NAME --netlist chip.nl.v --def chip.def        another layout with the same pins

It needs openroad, sta, iverilog, magic, ngspice and yosys in the PATH, and PDK_ROOT with sky130A. `trunk`, `supply` and `flipflop` use the transistors of the PDK.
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
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PDK = Path(os.environ.get("PDK_ROOT", ".")) / "sky130A"
HD = PDK / "libs.ref/sky130_fd_sc_hd"
TECH = next((PDK / "libs.tech" / x for x in ("librelane", "openlane") if (PDK / "libs.tech" / x / "rules.openrcx.sky130A.max.calibre").exists()), PDK / "libs.tech/openlane")
SS, TT, FF, COLD, COOL = "ss_100C_1v60", "tt_025C_1v80", "ff_n40C_1v95", "ss_n40C_1v60", "ss_n40C_1v76"
CORNERS = [(SS, "max"), (TT, "nom"), (FF, "min"), (FF, "max"), (COLD, "max")]       # transistors, wires
# The flow looks at the first four. With so little voltage the slow transistors are slower in the cold than in the heat, so at 1.60 V the slowest corner is COLD.
SPICE = {SS: ("ss", 100, 1.6), TT: ("tt", 25, 1.8), FF: ("ff", -40, 1.95), COLD: ("ss", -40, 1.6), COOL: ("ss", -40, 1.76)}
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
NOT_BUSY = SDC + "set_false_path -to [get_ports tx_busy]\n"        # in v5.3, the pin that takes the longest only says that the chip is at work: what is left without it?
HALF = SDC.replace("-period 20", "-period 40")                    # below 0 C, the datasheet of v5.4 asks for 25 MHz
LABEL = {SDC: "", NOT_BUSY: ", but for tx_busy", HALF: ", at 25 MHz"}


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
                f"extract_parasitics -ext_model_file {TECH}/rules.openrcx.sky130A.{wires}.calibre -lef_res"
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

    def slack(self, corner, spef, slow=None, sdc=SDC):
        s = re.search(r"== (\S+) (\S+)", self.sta(corner, spef, 'puts "== [worst_slack -max] [worst_slack -min]"', slow, sdc))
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
    def slack(corner, wires, share, sdc=SDC):
        return c.slack(corner, c.neighbours(wires, 1 - share), c.neighbours(wires, 1 + share), sdc)

    r = {"all_the_neighbours": {}, "setup_ns_with_quiet_neighbours": slack(SS, "max", 0)[0], "hold_ns_with_quiet_neighbours": slack(FF, "min", 0)[1]}
    for corner, wires in CORNERS:
        r["all_the_neighbours"][f"{corner} {wires}"] = dict(zip(("setup_ns", "hold_ns"), slack(corner, wires, 1)))
    r["all_the_neighbours"][f"{COLD} max{LABEL[HALF]}"] = dict(zip(("setup_ns", "hold_ns"), slack(COLD, "max", 1, HALF)))
    r["setup_ns_with_quiet_neighbours_in_the_cold"] = slack(COLD, "max", 0)[0]
    for k, cases, side, sdc in (("setup", ((SS, "max"),), 0, SDC), ("setup_in_the_cold", ((COLD, "max"),), 0, SDC), ("setup_in_the_cold_but_for_tx_busy", ((COLD, "max"),), 0, NOT_BUSY), ("setup_in_the_cold_at_25_MHz", ((COLD, "max"),), 0, HALF),
                                ("hold", ((FF, "min"), (FF, "max")), 1, SDC)):
        lo, hi = 0.0, 1.0
        while hi - lo > 0.01:
            mid = (lo + hi) / 2
            lo, hi = (mid, hi) if min(slack(*x, mid, sdc)[side] for x in cases) >= 0 else (lo, mid)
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
  puts "== $u [expr $x > 5 ? $x-1 : 0]" }"""      # 0: not even the 5 % that the flow always supposes
    whole, reserve, both = "percent_with_the_reserve_untouched", "percent_using_the_reserve_of_0.25_ns", "percent_using_the_reserve_and_with_half_of_the_neighbours_against"
    r = {whole: {}, reserve: {}, both: {}, "hold_ns": {}, "setup_and_hold_with_a_slow_edge_at_the_clock_pin": {}}
    for corner, wires, sdc in [(*x, SDC) for x in CORNERS] + [(COLD, "max", x) for x in (NOT_BUSY, HALF)]:
        k = f"{corner} {wires}{LABEL[sdc]}"
        o = c.sta(corner, c.spef(wires), f'puts "hold [worst_slack -min]"\n{loop % "0.25 0.0"}', sdc=sdc)
        for u, x in re.findall(r"== (\S+) (\d+)", o):
            r[whole if float(u) else reserve][k] = int(x)
        hold = float(re.search(r"hold (\S+)", o)[1])
        o = c.sta(corner, c.neighbours(wires, 0.5), loop % "0.0", c.neighbours(wires, 1.5), sdc)
        r[both][k] = int(re.search(r"== \S+ (\d+)", o)[1])
        if sdc is not SDC:
            continue
        r["hold_ns"][k] = hold
        r["setup_and_hold_with_a_slow_edge_at_the_clock_pin"][k] = [float(x) for x in re.search(r"== (\S+) (\S+)", c.sta(corner, c.spef(wires), 'puts "== [worst_slack -max] [worst_slack -min]"', sdc=SLOW_EDGE)).groups()]
    inside = "\n".join('puts "== [get_property [lindex [find_timing_paths -from [all_registers -clock_pins] -to [all_registers -data_pins] -path_delay %s] 0] slack]"' % x for x in ("max", "min"))
    for where, corner in (("slow", SS), ("cold", COLD)):
        for name, sdc in (("clkbuf_16", SDC), ("inv_2", WEAK)):
            o = c.sta(corner, c.spef("max"), 'puts "== [worst_slack -max]"\n' + inside, sdc=sdc)
            r[f"{where}_corner_with_{name}_at_the_clock_pin"] = dict(zip(("setup_ns", "setup_between_registers_ns", "hold_between_registers_ns"), map(float, re.findall(r"== (\S+)", o))))
    return r


# OpenSTA changed the name of the command that reads how much each net moves
ACTIVITY = "if {{[llength [info commands read_vcd]]}} {{read_vcd -scope bench/dut {0}.vcd}} else {{read_power_activities -scope bench/dut -vcd {0}.vcd}}\n"


def power(c):
    """No glitches are counted: the simulation has no delays."""
    v, r = HD / "verilog", {}
    run(["iverilog", "-g2012", "-DFUNCTIONAL", "-DUNIT_DELAY=#0", f"-DTOP={c.top}", *(["-DSTART=8'h81"] if "v54" in c.top else []), "-s", "bench", "-o", "bench.vvp", Path(__file__).with_name("bench.v"),
         c.nl, v / "primitives.v", v / "sky130_fd_sc_hd.v"], c.work)
    for use, arg in (("wait", "+wait"), ("send", "+send")):
        pairs, gap = re.search(r"(\d+) pairs of symbols, the longest gap (\d+) cycles", run(["vvp", "bench.vvp", arg], c.work)).groups()
        assert (int(pairs) > 300 and gap == "13") if use == "send" else pairs == "0", (pairs, gap)
        # The recording starts after the reset, and older versions of OpenSTA divide the changes by the whole time, from zero on: they gave 28 % fewer
        lines = (c.work / f"{use}.vcd").read_text().split("\n")
        start = next(int(l[1:]) for l in lines if l[:1] == "#" and l[1:].isdigit())
        (c.work / f"{use}.vcd").write_text("\n".join(f"#{int(l[1:]) - start}" if l[:1] == "#" and l[1:].isdigit() else l for l in lines))
        o = c.sta(TT, c.spef("nom"), ACTIVITY.format(use) + "report_power")
        r[use + "_mW"] = 1000 * float(re.search(r"^Total\s+\S+\s+\S+\s+\S+\s+(\S+)", o, re.M)[1])
        r["clock_mW"] = 1000 * float(re.search(r"^Clock\s+\S+\s+\S+\s+\S+\s+(\S+)", o, re.M)[1])
    return r


def spice(c, name, deck):
    (c.work / f"{name}.sp").write_text(deck)
    # one thread for each: several of them run at the same time, and some versions of ngspice take all the cores for each one
    return subprocess.run(["ngspice", "-b", f"{name}.sp"], cwd=c.work, capture_output=True, text=True, stdin=subprocess.DEVNULL, env={**os.environ, "OMP_NUM_THREADS": "1"}).stdout


def models(corner, cells=()):
    """The transistors of a corner. cells: only these ones, with the transistors that are in parallel joined in one: the same answer, several times faster."""
    k, temp, v = SPICE.get(corner, corner)
    library = f".include {HD}/spice/sky130_fd_sc_hd.spice\n"
    if cells:
        library, text = "", (HD / "spice/sky130_fd_sc_hd.spice").read_text()
        for cell in sorted(set(cells)):
            pins, body = re.search(rf"^\.subckt {cell} (.*?)\n(.*?)^\.ends", text, re.S | re.M).groups()
            same = Counter((*sorted((d, s)), g, b, kind, " ".join(size)) for _, d, g, s, b, kind, *size in (l.split() for l in body.splitlines() if l.startswith("X")))
            library += f".subckt {cell} {pins}\n" + "".join(f"X{i} {d} {g} {s} {b} {kind} {size} m={m}\n" for i, ((d, s, g, b, kind, size), m) in enumerate(same.items())) + ".ends\n"
    return f"* {corner}\n.lib {PDK}/libs.tech/ngspice/sky130.lib.spice {k}\n{library}.temp {temp}\nVdd vdd 0 {v}\n", v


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
    """The clock pin with its wire as it was routed, and the first gate of each tree. All its neighbours switch together, in `edge` ns, in two situations. With the clock
    quiet, moved by a clkbuf_16: how far does the wire jump, and what is left after the first gates? And against an edge of the clock, at many moments of it: how far does
    the signal go back after the first gate and after another one behind it, and does any edge become two? For the second one the clock comes from the clkbuf_16 that the
    datasheet asks for, from the weak inverter that the flow supposes, or arrives as a ramp of so many ns."""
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
    gates = [i for i in rows["i"] if "diode" not in i[1]]
    idle = [i for i in gates if names.get(i[0].split(":")[0], i[0]).startswith("clkload")]       # they load the wire and drive nothing, see local/antennas.tcl
    first = [i for i in gates if i not in idle]
    near = Counter()
    for a, x in rows["x"]:
        near[a] += x
    cell = "sky130_fd_sc_hd__"
    wire = "".join(f"R{q} {n(a)} {n(b)} {max(x, 1e-3)}\n" for q, (a, b, x) in enumerate(rows["r"]))
    wire += "".join(f"C{q} {n(a)} 0 {x}p\n" for q, (a, x) in enumerate(rows["c"]) if x > 0) + "".join(f"Cx{q} {n(a)} agg {x}p\n" for q, (a, x) in enumerate(near.items()) if x > 0)
    wire += "".join(f"X{q} {n(a)} 0 0 vdd vdd o{q} {b}\nCo{q} o{q} 0 10f\n" for q, (a, b) in enumerate(first)) + "".join(f"Xi{q} {n(a)} 0 0 vdd vdd i{q} {b}\n" for q, (a, b) in enumerate(idle))
    r = {"first_gates": len(first), "length_mm": length(c, "clk") / 1000, "capacitance_fF": 1000 * sum(v for _, v in rows["c"] + rows["x"]), "to_neighbours_fF": 1000 * sum(near.values()),
         "largest_bump_V": 0.0, "largest_bump_after_the_first_gate_V": 0.0}
    for corner in (TT, FF):
        for level in (0, 1):
            head, v = models(corner, [b for _, b in gates] + [cell + "clkbuf_16"])
            at = v * level
            deck = head + f"Va agg 0 PWL(0 {at} 2n {at} {2 + edge}n {v - at})\nVi in 0 {at}\nXd in 0 0 vdd vdd {n('clk')} {cell}clkbuf_16\n" + wire
            deck += ".tran 5p 6n\n.control\nrun\n" + "".join(f"meas tran {k}{q} {'MIN' if level else 'MAX'} v({s}) from=1.9n to=6n\n" for q, (a, _) in enumerate(first)
                                                               for k, s in (("in", n(a)), ("out", f"o{q}"))) + "quit\n.endc\n.end\n"
            got = {k: [abs(float(x) - at) for x in re.findall(rf"^{k}\d+\s*=\s*([-\d.e+]+)", spice(c, "trunk", deck), re.M)] for k in ("in", "out")}
            assert len(got["in"]) == len(got["out"]) == len(first), "ngspice did not answer"
            r["largest_bump_V"] = max(r["largest_bump_V"], *got["in"])
            r["largest_bump_after_the_first_gate_V"] = max(r["largest_bump_after_the_first_gate_V"], *got["out"])

    def against(name, source, corner, rises, edge, moments=17):
        """The clock goes one way and all its neighbours the other. How much of the supply each stage goes back in the middle of its edge, and in how many edges it ends.
        It looks at `moments` moments of the edge, and then at eight more around the worst one: a gate may break an edge in a window of a few hundredths of a nanosecond."""
        head, v = models(corner, [b for _, b in gates] + [cell + x for x in ("clkbuf_16", "clkbuf_4", "inv_2")])
        a, b = (0, v) if rises else (v, 0)
        slope = source if isinstance(source, float) else 0.15
        turns = source == "inv_2"
        deck = head + f"Vi {n('clk') if slope is source else 'in'} 0 PWL(0 {b if turns else a} 0.3n {b if turns else a} {0.3 + slope}n {a if turns else b})\nVa agg 0 PWL(0 {b} 90n {b} 91n {a})\n"
        deck += "" if slope is source else f"Xd in 0 0 vdd vdd {n('clk')} {cell}{source}\n"
        deck += wire + "".join(f"XY{q} o{q} 0 0 vdd vdd p{q} {cell}clkbuf_4\nCp{q} p{q} 0 30f\n" for q in range(len(first)))
        nodes = [f"v({x})" for q, (g, _) in enumerate(first) for x in (n(g), f"o{q}", f"p{q}")]
        end = 0.3 + slope + (4 if turns else 1.5)

        def waves(times):
            orders = "".join((f"alter @va[pwl] = [ 0 {b} {t:.4f}n {b} {t + edge:.4f}n {a} ]\n" if t else "") + f"tran 5p {end}n\nwrdata {name}_{j}.txt {' '.join(nodes)}\ndestroy all\n" for j, t in enumerate(times))
            spice(c, name, deck + f".control\nset wr_singlescale\n{orders}quit\n.endc\n.end\n")
            return [[[float(x) for x in l.split()] for l in (c.work / f"{name}_{j}.txt").read_text().splitlines()] for j in range(len(times))]

        clean = [(row[0] * 1e9, row[1] if rises else v - row[1]) for row in waves([None])[0]]
        when = lambda level: next(t for t, x in clean if x > level * v)
        middle, half = when(0.5), max(0.12, 0.7 * (when(0.8) - when(0.2)))
        back, edges, step = [0.0] * 3, [1] * 3, 2 * half / (moments - 1)
        times = [max(0.05, middle - half + step * i) for i in range(moments)]
        for _ in range(2):
            worst, at = -1, times[0]
            for t, rows_ in zip(times, waves(times)):
                here = [0.0] * 3
                for k in range(3 * len(first)):
                    y = [row[1 + k] for row in rows_]
                    y = y if y[-1] > y[0] else [v - x for x in y]
                    top = 0
                    for x in y:
                        top = max(top, x)
                        here[k % 3] = max(here[k % 3], (top - x) / v)
                    edges[k % 3] = max(edges[k % 3], sum((p - v / 2) * (q - v / 2) < 0 for p, q in zip(y, y[1:])))
                back = [max(x, y) for x, y in zip(back, here)]
                worst, at = max((worst, at), (here[1] + here[2], t))
            times = [max(0.05, at + step * i / 5) for i in (-4, -3, -2, -1, 1, 2, 3, 4)]
        return back, edges

    r["neighbours_against_an_edge"] = {}
    cases = [(source, corner, rises, e) for source in ("clkbuf_16", 0.5, 1.0, 3.0, "inv_2") for corner in ((TT, FF, SS, COLD) if source == "clkbuf_16" else (FF,)) for rises in (True, False) for e in (edge, 3 * edge)]
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        got = list(pool.map(lambda x: against(f"trunk{x[0]}", *x[1]), enumerate(cases)))
    for source in dict.fromkeys(x[0] for x in cases):
        here = [g for g, x in zip(got, cases) if x[0] == source]
        name = f"a ramp of {source} ns" if isinstance(source, float) else source
        r["neighbours_against_an_edge"][name] = {f"{where}_goes_back": max(b[k] for b, _ in here) for k, where in enumerate(("wire", "first_gate", "second_gate"))}
        r["neighbours_against_an_edge"][name]["edges_after_the_second_gate"] = max((e[2] + 1) // 2 for _, e in here)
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


def first_latch(netlist, clk="CLK"):
    """The two sides of the latch that decides when the clock goes up: an inverter from one to the other, and back through a gate that is open while the clock is high."""
    mos = [(w[1:4], "pfet" in w[5]) for w in map(str.split, netlist.splitlines()) if w and w[0].startswith("X")]          # [drain, gate, source], and is it a P?
    pulls = lambda gate, rail, p: {x for (d, g, s), kind in mos if kind == p and g == gate and rail in (d, s) for x in (d, s)} - {rail}
    turn = {g: y for g in {g for (_, g, _), _ in mos} for y in pulls(g, "VGND", False) & pulls(g, "VPWR", True)}
    high = turn[turn[clk]]                                          # the clock, two inverters later
    return next((x, y) for x, y in turn.items() for z in pulls(y, "VGND", False) if any(not p and g == high and {d, s} == {z, x} for (d, g, s), p in mos))


def tau(c, corner, cell):
    """A flip-flop that reads a signal in motion may stay between 0 and 1, and it leaves that point as exp(t / tau). Here it starts there, with the clock high and a push of
    a few microvolts, and tau is the slope of the logarithm of the distance. In seconds. corner: one of SPICE, or (transistors, temperature, voltage)."""
    head, v = models(corner)
    sub, order = with_its_wires(c, cell)
    head = head.replace(f".include {HD}/spice/sky130_fd_sc_hd.spice\n", sub)
    at = {"CLK": "vdd", "D": "0", "Q": "q", "VGND": "0", "VNB": "0", "VPWR": "vdd", "VPB": "vdd"}
    x, y = (f"xq.{n}" for n in first_latch(sub))
    name = re.sub(r"\W+", "_", f"latch {corner} {cell}")
    for ns in (4, 16, 64, 256):
        (c.work / f"{name}.dat").unlink(missing_ok=True)
        spice(c, name, head + f".option method=gear reltol=1e-6 abstol=1e-15 vntol=1e-9 gmin=1e-15\nXq {' '.join(at[p] for p in order)} {cell}\nCq q 0 20f\n"
                          f"Ip 0 {x} PULSE(0 1n 0.2n 1p 1p 20p 1)\n.nodeset v({x})={0.47 * v} v({y})={0.47 * v}\n.tran {ns / 8000}n {ns}n\n"
                          f".control\nset numdgt=14\nrun\nlinearize v({x}) v({y})\nwrdata {name}.dat v({x}) v({y})\nquit\n.endc\n.end\n")
        wave = [[float(n) for n in l.split()] for l in (c.work / f"{name}.dat").read_text().splitlines()]
        away = [(row[0], abs(row[1] - row[3] - wave[0][1] + wave[0][3])) for row in wave]
        if away[-1][1] > v / 2:
            break
    assert 0.3 * v < wave[0][1] < 0.7 * v and away[-1][1] > v / 2, "it did not start between 0 and 1, or it never decided"
    end = next(i for i, (_, d) in enumerate(away) if d > 5e-3)
    line = [(t, math.log(d)) for t, d in away[:end] if t > 0.4e-9 and d > 2e-5]
    mt, md = (statistics.mean(z) for z in zip(*line))
    return sum((t - mt) ** 2 for t, _ in line) / sum((t - mt) * (d - md) for t, d in line)


def chains(c):
    """Which registers may read a signal in motion, and which ones read them in turn. {case: {register: the ones that store it again, or None if in the next cycle it is already in use}}
    In v5.3 there are two cases, and each register has one cycle to decide. In v5.4 there are three, and each one has two: gen/two_cycles.py proves it on the gates."""
    types = {n.strip().lstrip("\\"): t for t, n in re.findall(r"\n\s*(sky130_fd_sc_hd__\w+)\s+(\\\S+ |\w+)\s*\(", c.nl.read_text())}
    ffs = [n for n in types if re.search("__e?df", types[n])]
    samplers, columns = [n for n in ffs if "u_smp_" in n], defaultdict(list)
    for n in ffs:
        if "gen_col[" in n:
            columns[PART.search(n)[0]].append(n)
    ask = "\n".join("puts \"== %s [lmap p [get_fanout -flat -endpoints_only -from [get_pins {%s}]] {get_full_name $p}]\"" % (k, " ".join(quote(n) + "/Q" for n in v))
                    for k, v in [*columns.items(), *((n, [n]) for n in samplers)])
    ends = {k.replace("\\", ""): sorted({p.rpartition("/")[0].replace("\\", "") for p in v.split() if "/" in p}) for k, v in re.findall(r"== (\S+) (.*)", c.sta(TT, c.spef("nom"), ask))}
    readers = {k: [n for n in ends[k] if "u_lane_" in n] for k in columns}
    assert len(readers) == 14 and all(readers.values())
    if "v54" not in c.top:
        return types, {"pins": dict.fromkeys(samplers), **{k: dict.fromkeys(v) for k, v in readers.items()}}
    sys.path[:0] = [str(ROOT / "gen"), str(ROOT / "tools")]
    import lanecheck
    from two_cycles import HISTORY
    nl = lanecheck.Netlist([c.nl], [HD / f"lib/sky130_fd_sc_hd__{TT}.lib"], c.top, r"u_lane_([abc])\b", c.work, parts=[r"u_(smp_[abc])\b", r"gen_(col\[\d+\])"])
    state = lambda i: [n for n, _ in nl.registers(rf"\bst_[abc]\[{i}\]\s*$")]
    pins = {n: ends[n] for n in samplers if all("u_smp_" in m for m in ends[n])}       # the ones that nobody but another register of a sampler reads
    lost = {n: state(j) for i, j in zip(*HISTORY["v54"][:2]) for n in state(i)}
    assert len(pins) == 18 and all(len(v) == 1 for v in pins.values()) and len(lost) == 15 and all(len(v) == 3 for v in lost.values()), (len(pins), len(lost))
    return types, {"pins": pins, "a sampler lost": lost, **{k: dict.fromkeys(v, v) for k, v in readers.items()}}


quote = lambda n: re.sub(r"[][]", lambda m: "\\" + m[0], n)


def flipflop(c, rate=5e6, window=1e-10):
    """How long do the registers that may read a signal in motion have to decide, and how often is that too short? tools/lanecheck.py proves that the others may stay undecided forever.
    There are the first flip-flops of the samplers, that read the pins; the ones of the lanes that read a column of the memory, when that column is lost; and, in v5.4, the ones that read
    the samplers, when one of them is lost and a pin changes right at the edge. The time is the slack of the paths that start in each one, and with two cycles, also the slack to the
    register that stores it again.
    rate: how many times per second a pin changes. The lost column changes in every cycle. window: a generous guess of the time in which a flip-flop is at risk."""
    types, cases = chains(c)
    cycles = 1 if None in cases["pins"].values() else 2
    first = sorted(set().union(*cases.values()))
    after = sorted({m for v in cases.values() for w in v.values() for m in w or ()})
    slack, r = {}, {}
    cells, usual, temperatures = sorted({types[n] for n in first + after}), "sky130_fd_sc_hd__dfxtp_2", (-40, -20, 0, 25, 60, 100)
    slow = (("ss", -40, 1.71), ("ss", -40, 1.8), ("ss", 25, 1.6), ("tt", -40, 1.71))
    for cell in {*cells, usual}:
        with_its_wires(c, cell)
    jobs = list(dict.fromkeys([(corner, cell) for corner in (SS, COLD, COOL, TT) for cell in cells] + [(x, usual) for x in (*slow, *(("ss", t, 1.71) for t in temperatures))]))
    with ThreadPoolExecutor(os.cpu_count()) as pool:
        taus = dict(zip(jobs, pool.map(lambda j: tau(c, *j), jobs)))
    for corner, wires in ((SS, "max"), (COLD, "max"), (COOL, "max"), (TT, "nom")):
        k = {t: taus[corner, t] for t in cells}
        path = lambda i, a, b="": 'puts "== %s [get_property [lindex [find_timing_paths -from [get_cells {%s}]%s -path_delay max] 0] slack]"' % (i, quote(a), b)
        o = c.sta(corner, c.spef(wires), "\n".join([path(f"a{i}", n) for i, n in enumerate(first)] + [path(f"b{i}", n) for i, n in enumerate(after)]
                                                    + [path(f"c{i}", n, " -to [get_pins {%s}]" % " ".join(quote(m) + "/D" for m in v[n])) for v in cases.values() for i, n in enumerate(first) if v.get(n)]))
        got = {i: float(x) * 1e-9 for i, x in re.findall(r"== (\w+) (\S+)", o)}
        used = {n: got[f"a{i}"] for i, n in enumerate(first)} | {n: got[f"b{i}"] for i, n in enumerate(after)}       # until somebody uses it
        left = {name: {n: used[n] if v is None else got[f"c{first.index(n)}"] + min(used[m] for m in v) for n, v in case.items()} for name, case in cases.items()}
        slack[corner] = left
        risk = lambda case: sum(window / 20e-9 * math.exp(-t / max(k[types[m]] for m in [n, *(cases[case][n] or ())])) for n, t in left[case].items())   # one change, at any moment of the cycle
        worst = max((x for x in left if x.startswith("gen_col")), key=risk)
        r[corner] = {"tau_ps": {t: 1e12 * x for t, x in k.items()}}
        for name, case, often in (("pins", "pins", rate), ("a sampler lost", "a sampler lost", rate), ("a column lost", worst, 50e6)):
            if case in left:
                r[corner][name] = {"registers": len(left[case]), "cycles": cycles,
                                   "time_to_decide_ns": 1e9 * min(t for x in ([x for x in left if x.startswith("gen_col")] if name == "a column lost" else [case]) for t in left[x].values()),
                                   "log10_of_the_chance_in_one_change": log10(risk(case)), "log10_of_the_seconds_between_failures": -log10(risk(case) * often)}
    # Where does it get slow? Only with slow transistors, in the cold and with little voltage
    r["tau_ps"] = {f"{k} {t} C {v} V": 1e12 * taus[(k, t, v), usual] for k, t, v in slow}
    # A slower clock gives more time. How fast can it go with a part already lost, slow transistors and the lowest supply of the datasheet, 1.71 V, if one failure in 10 years is
    # what it may have? There is no library for that voltage: the time left is the one of 1.60 V, which is shorter, between its values at -40 and at 100 C.
    r["fastest_clock_MHz_at_1.71_V_with_a_part_lost"] = {}
    for t in temperatures:
        k = taus[("ss", t, 1.71), usual]
        at = lambda case, n: slack[COLD][case][n] + (slack[SS][case][n] - slack[COLD][case][n]) * (t + 40) / 140

        def years(case, per_second, mhz):
            cycle = 1e-6 / mhz
            failures = per_second * sum(window / cycle * math.exp(-(at(case, n) + cycles * (cycle - 20e-9)) / k) for n in slack[COLD][case])
            return 1 / failures / 3.156e7 if failures else math.inf
        fastest = lambda case, per_second: max([m for m in range(1, 51) if years(case, per_second or m * 1e6, m) >= 10], default=0)
        columns, others = [x for x in slack[COLD] if x.startswith("gen_col")], [x for x in slack[COLD] if not x.startswith("gen_col")]
        r["fastest_clock_MHz_at_1.71_V_with_a_part_lost"][f"{t} C"] = {
            "tau_ps": 1e12 * k, "a pin that moves": min(fastest(x, rate) for x in others), "a column that moves in every cycle": min(fastest(x, 0) for x in columns),
            **{f"years_between_failures_at_{m}_MHz": min(*(years(x, rate, m) for x in others), *(years(x, m * 1e6, m) for x in columns)) for m in (25, 50)}}
    return r


log10 = lambda x: math.log10(x) if x > 0 else -math.inf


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
    conf = {v: json.loads((ROOT / f"pnr/local/config_v{v}.json").read_text()) for v in ("53", "54")}
    never = " ".join(f"-dont_use {x}" for x in conf["53"]["EXTRA_EXCLUDED_CELLS"])
    rtl = ROOT / "rtl"
    dog = [*sorted((ROOT / "watchdog/rtl").glob("*.v")), rtl / "tmr_maj_v51.v", rtl / "clk_root_v53.v", rtl / "io_sync_v53.v"]
    chip = {v: [(ROOT / "pnr/local" / f).resolve() for f in conf[v]["VERILOG_FILES"]] for v in conf}
    for name, top, files in (("RadLink-130 v5.4", "radlink_soc_v54_top", chip["54"]), ("RadLink-130 v5.3", "radlink_soc_v53_top", chip["53"]), ("watchdog", "wdt_top", dog)):
        area = []
        for lanes in (1, 0):
            flat = "" if lanes else "setattr -mod -unset keep_hierarchy *\nsetattr -unset keep_hierarchy */*\nflatten\n"
            (c.work / "cost.ys").write_text(f"read_verilog -sv {' '.join(map(str, files))}\nhierarchy -check -top {top} -chparam TMR {lanes}\nproc\n{flat}synth -top {top}\n"
                                            f"techmap -map {ROOT}/pnr/map_v53.v\ndfflibmap {never} -liberty {lib}\nabc {never} -liberty {lib} -D 20000\nopt_clean -purge\nstat -liberty {lib}\n")
            area.append(float(re.findall(r"Chip area for .*: ([\d.]+)", run(["yosys", "cost.ys"], c.work))[-1]))
        r[name] = {"three_lanes_um2": area[0], "one_lane_um2": area[1], "times": area[0] / area[1]}
    return r


def supply(c, pins=3, henries=1.5e-9, ohms=0.4, board=0.3e-9, grid=0.14):
    """Right after each clock edge the chip asks for much more current than on average. The power analysis says how much charge each cell takes in a cycle, and the timing
    analysis when: together they give the current, moment by moment. Each cell is a triangle as wide as its edge. The wires of the package do not let the current change at
    once, so for a moment it comes from the capacitors that fill the empty places of the chip.
    pins: how many of them bring the supply, and how many the ground, in the package that the datasheet proposes. henries and ohms: of each one, with its bond wire and its
    pad. These two, and the 0.3 nH of the board, are typical values and not measured ones. grid: the static analysis of the flow, 0.4 mV with 2.8 mA."""
    power(c)                                                     # leaves send.vcd
    f, v, dt = 50e6, 1.8, 0.01                                   # Hz, V and ns
    text = c.sta(TT, c.spef("nom"), ACTIVITY.format("send") + """report_power -instances [get_cells *] -digits 6
foreach i [get_cells *] { foreach p [get_pins -of_objects $i] { set n [get_property $p full_name]
  if {[get_property $p direction] eq "output" || [string match */CLK $n]} { puts "@ $n"; report_arrival $p; report_slews $p } } }""")
    charge = {}
    for inside, load, name in re.findall(r"^ *(-?[\d.]+e[-+]\d+) +(-?[\d.]+e[-+]\d+) +\S+ +\S+ (\S+)$", text, re.M):
        charge[name.replace("\\", "")] = float(inside) / f / v, float(load) / f / v
    when = defaultdict(dict)
    for block in text.split("\n@ ")[1:]:
        name, pin = block.split("\n", 1)[0].replace("\\", "").rsplit("/", 1)
        at = {(m[1], m[2]): (float(m[3]) + float(m[4])) / 2 for l in block.split("\n") for m in [re.match(r" ?\(clk (.)\) (r) ([\d.]+):([\d.]+)", l) or re.match(r" ?\(clk (.)\).* (f) ([\d.]+):([\d.]+)", l)] if m}
        slew = re.search(r"\^ \S+:(\S+) v \S+:(\S+)", block)
        when[name][pin] = at, [float(x) / 0.6 for x in slew.groups()]
    now = {"clock": [0.0] * round(1e9 / f / dt), "data": [0.0] * round(1e9 / f / dt)}

    def take(what, t, width, q):
        half = max(width, 0.03) / 2
        steps = range(int((t - half) / dt), int((t + half) / dt) + 2)
        weight = [max(0.0, 1 - abs(k * dt - t) / half) for k in steps]
        for k, w in zip(steps, weight):
            now[what][k % len(now[what])] += q * w / sum(weight) / (dt * 1e-9)

    for name, (inside, load) in charge.items():
        pins_ = when.get(name)
        if not pins_ or inside + load <= 0:
            continue
        if "CLK" in pins_:                                       # what a flip-flop takes inside, it takes in the two edges of its clock
            at = pins_["CLK"][0]
            take("clock", at["^", "r"] + 0.1, 0.2, inside / 2)
            take("clock", at["v", "f"] + 0.1, 0.2, inside / 2)
            at, slew = next(x for p, x in pins_.items() if p != "CLK")
            take("data", at["^", "r"], slew[0], load)
            continue
        at, slew = next(iter(pins_.values()))
        up, down = (at.get(("^", e), at.get(("v", e))) for e in "rf")
        if up is None and down is None:
            continue
        what = "data" if ("^", "r") in at and ("^", "f") in at else "clock"
        take(what, up if up is not None else down, slew[0], load + inside / 2)
        take(what, down if down is not None else up, slew[1], inside / 2)
    changes, t, first = Counter(), 0, None
    with open(c.work / "send.vcd") as lines:                     # how busy is the busiest cycle, next to the average one?
        for l in lines:
            if l[0] == "#":
                t = int(l[1:]) // 20000
                first = t if first is None else first
            elif l[0] in "01":
                changes[t] += 1
    clock_changes = min(x for t, x in changes.items() if t != first)
    others = [x - clock_changes for t, x in changes.items() if t != first]
    busy = max(others) / (sum(others) / len(others))
    current = [a + busy * b for a, b in zip(now["clock"], now["data"])]
    capacitors, farads = Counter(re.findall(r"^\s*- \S+ (sky130_\w+__decap_\w+) ", c.df.read_text(), re.M)), 0
    head, _ = models(TT, capacitors)
    for cell, n in capacitors.items():
        o = spice(c, cell, head + f"Va a 0 PWL(0 1.8 1n 1.8 11n 1.6)\nX1 0 0 a a {cell}\n.tran 10p 11n\n.control\nrun\nmeas tran q integ i(va) from=1n to=11n\nquit\n.endc\n.end\n")
        farads += n * abs(float(re.search(r"^q\s*=\s*(\S+)", o, re.M)[1])) / 0.2
    l, r, step = 2 * henries / pins + board, 2 * ohms / pins + grid, dt * 1e-9
    amps, volts, lowest, highest = sum(current) / len(current), v, v, v
    for cycle in range(40):
        for x in current:                                        # L di/dt = v - r i - volts;  C dvolts/dt = i - x
            amps, volts = ((amps + step * (v - volts + step * x / farads) / l) / (1 + r * step / l + step * step / l / farads), volts)
            volts += step * (amps - x) / farads
            if cycle > 30:
                lowest, highest = min(lowest, volts), max(highest, volts)
    return {"average_mA": 1e3 * sum(a + b for a, b in zip(now["clock"], now["data"])) * dt * f * 1e-9, "largest_mA": 1e3 * max(current), "busiest_cycle_over_the_average": busy,
            "capacitors_pF": 1e12 * farads, "supply_pins": pins, "falls_mV": 1e3 * (v - lowest), "rises_mV": 1e3 * (highest - v)}


ALL = {f.__name__: f for f in (tables, coupling, clocks, power, trunk, supply, flipflop, wires, cost)}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--top", default="radlink_soc_v54_top")
    ap.add_argument("--netlist", default=ROOT / "pnr/resultados/v5.4.nl.v.gz")
    ap.add_argument("--def", dest="layout", default=ROOT / "gds/radlink_v54.def.gz")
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
