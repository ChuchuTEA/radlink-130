#!/usr/bin/env python3
"""Questions about the routed chip that the usual timing report does not answer.

    tables      is any delay outside of what the library measured?
    coupling    what if the neighbours of every wire switch against it, all of them, at the same time?
    clocks      how far apart can two of the twenty clock trees drift before a path fails?
    power       how much does it take while it waits, and while it sends frames?
    trunk       the wire of the clock pin is common to every part. Can its neighbours fake a clock edge?
    flipflop    a pin may change right at the clock edge. How long does a flip-flop stay undecided?
    wires       how long is the wire between two gates of the same part?

    python pnr/margins/margins.py [--only coupling,clocks,...] [--json FILE]
    python pnr/margins/margins.py --top NAME --netlist chip.nl.v --def chip.def        another layout with the same pins

It needs openroad, sta, iverilog and ngspice in the PATH, and PDK_ROOT with sky130A. `trunk` and `flipflop` use the transistors of the PDK.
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
set_driving_cell -lib_cell sky130_fd_sc_hd__clkbuf_16 -pin X [get_ports clk]
set_load 0.033442 [all_outputs]
set_max_transition 0.75 [current_design]; set_max_capacitance 0.2 [current_design]
set_clock_uncertainty 0.25 [get_clocks clk]; set_clock_transition 0.15 [get_clocks clk]
set_timing_derate -early 0.95; set_timing_derate -late 1.05
set_propagated_clock [get_clocks clk]
"""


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

    def sta(self, corner, spef, body, slow=None):
        """slow: other wires for the paths whose delay is the largest one."""
        (self.work / "sta.tcl").write_text(f"read_liberty {HD}/lib/sky130_fd_sc_hd__{corner}.lib\nread_verilog {self.nl}\nlink_design {self.top}\n{SDC}\n"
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


def tables(c):
    """A delay table has two sides: how slow the input is, and how much the output has to move. Outside of them the program can only guess."""
    lib, names, net_of, r, load, net = library(SS), {}, {}, {"nets": 0, "largest_load_pF": 0.0, "closest_to_its_end": 0.0, "nets_outside": 0}, 0.0, None
    for line in c.spef("max").read_text().split("\n"):
        w = line.split()
        if len(w) == 2 and re.fullmatch(r"\*\d+", w[0]):
            names[w[0]] = w[1]
        elif line.startswith("*D_NET"):
            net, load, end = w[1], float(w[2]), None
        elif net and line.startswith("*I "):
            cell, pin = w[1].split(":")
            net_of[f"{names[cell]}/{pin}".replace("\\", "")] = net
            out, cap, most, _ = lib[w[-1]][pin]
            load, end = load + (0 if out else cap), most if out else end
        elif net and line.startswith("*P "):
            port = names.get(w[1], w[1])
            net_of[port] = net
            end = lib["sky130_fd_sc_hd__clkbuf_16"]["X"][2] if port == "clk" else end
        elif net and line.startswith("*CAP"):
            if end:
                r["nets"] += 1
                r["largest_load_pF"] = max(r["largest_load_pF"], load)
                r["closest_to_its_end"] = max(r["closest_to_its_end"], load / end)
                r["nets_outside"] += load > end
            net = None
    o = c.sta(SS, c.spef("max"), "report_check_types -max_slew -violators")
    slow = {m[0]: float(m[1]) for m in re.findall(r"^(\S+)\s+0\.75\s+([\d.]+)\s+\S+ \(VIOLATED\)", o, re.M)}
    used = set(re.findall(r"^\s*(sky130_fd_sc_hd__\w+) ", c.nl.read_text(), re.M)) & set(lib)
    nets = [{net_of[p.replace("\\", "")] for p, x in slow.items() if x > limit} for limit in (0.75, 1.5)]
    r.update({"slowest_edge_ns": max(slow.values()), "pins_over_0.75_ns": len(slow), "in_nets": len(nets[0]), "pins_over_1.5_ns": sum(x > 1.5 for x in slow.values()), "in_those_nets": len(nets[1]),
              "slowest_edge_in_the_tables_ns": min(p[3] for n in used for p in lib[n].values() if p[3])})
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
    """Every clock path a bit faster if that hurts, and a bit slower if that hurts. Two trees have nothing in common but the pin, so this is two trees that drift apart."""
    loop = """
foreach u {0.25 0.0} { set_clock_uncertainty $u [get_clocks clk]
  for {set x 5} {$x <= 60} {incr x} { set_timing_derate -clock -early [expr 1-$x/100.0]; set_timing_derate -clock -late [expr 1+$x/100.0]
    if {[worst_slack -min] < 0 || [worst_slack -max] < 0} break }
  puts "== $u [expr $x-1]" }"""
    r = {"percent_with_the_reserve_untouched": {}, "percent_using_the_reserve_of_0.25_ns": {}, "hold_ns": {}}
    for corner, wires in CORNERS:
        o, k = c.sta(corner, c.spef(wires), f'puts "hold [worst_slack -min]"\n{loop}'), f"{corner} {wires}"
        for u, x in re.findall(r"== (\S+) (\d+)", o):
            r["percent_with_the_reserve_untouched" if float(u) else "percent_using_the_reserve_of_0.25_ns"][k] = int(x)
        r["hold_ns"][k] = float(re.search(r"hold (\S+)", o)[1])
    return r


def power(c):
    """No glitches are counted: the simulation has no delays."""
    v, r = HD / "verilog", {}
    run(["iverilog", "-g2012", "-DFUNCTIONAL", "-DUNIT_DELAY=#0", f"-DTOP={c.top}", "-s", "bench", "-o", "bench.vvp", Path(__file__).with_name("bench.v"),
         c.nl, v / "primitives.v", v / "sky130_fd_sc_hd.v"], c.work)
    for use, arg in (("wait", "+wait"), ("send", "+send")):
        symbols = int(run(["vvp", "bench.vvp", arg], c.work).split(" symbols")[0].split()[-1])
        assert (symbols > 0) == (use == "send"), symbols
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
    r = {"first_gates": len(first), "capacitance_fF": 1000 * sum(v for _, v in rows["c"] + rows["x"]), "to_neighbours_fF": 1000 * sum(v for _, v in rows["x"]),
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


def flipflop(c, rate=5e6, pins=5, window=1e-10):
    """Bisection of the moment at which D changes, until the flip-flop does not know what to do. The time that it takes to decide grows with the logarithm of how
    close that moment is, and the slope is tau. rate: how many times per second a pin changes; window: a generous guess of the time in which it is at risk."""
    r = {}
    for corner, wires in ((SS, "max"), (TT, "nom")):
        head, v = models(corner)
        lo, hi, points = 5.0e-9, 6.3e-9, []
        while hi - lo > 4e-22 and len(points) < 46:
            t = (lo + hi) / 2
            deck = head + (f".option method=gear reltol=1e-5 abstol=1e-14 vntol=1e-8\nVd din 0 PWL(0 0 {t:.21e} 0 {t + 1e-10:.21e} {v})\n"
                           f"Vk ck 0 PWL(0 0 1n 0 1.1n {v} 3n {v} 3.1n 0 6n 0 6.1n {v} 16n {v})\nXb din 0 0 vdd vdd d sky130_fd_sc_hd__buf_2\n"
                           "Xq ck d 0 0 vdd vdd q sky130_fd_sc_hd__dfxtp_2\nCq q 0 20f\n.tran 2p 14n\n.control\nrun\nlinearize v(q)\nwrdata q.dat v(q)\nquit\n.endc\n.end\n")
            spice(c, "flipflop", deck)
            wave = [tuple(map(float, l.split()[:2])) for l in (c.work / "q.dat").read_text().splitlines()]
            took = [x for (x, y), (_, z) in zip(wave, wave[1:]) if x > 6e-9 and (y - v / 2) * (z - v / 2) <= 0]
            one = wave[-1][1] > v / 2
            points.append((t, took[-1] - 6.05e-9 if one and took else None))
            lo, hi = (t, hi) if one else (lo, t)
        edge = (lo + hi) / 2
        xy = [(math.log(edge - t), d) for t, d in points if d and 1e-17 < edge - t < 3e-12]
        mx, my = (statistics.mean(z) for z in zip(*xy))
        tau = -sum((x - mx) * (y - my) for x, y in xy) / sum((x - mx) ** 2 for x, _ in xy)
        # the time that is left for it to decide: the slack of the paths that start in the first flip-flop of each pin
        o = c.sta(corner, c.spef(wires), 'puts "== [get_property [lindex [find_timing_paths -from [get_cells -hierarchical *u_smp_*] -path_delay max] 0] slack]"')
        left = float(re.search(r"== (\S+)", o)[1]) * 1e-9
        r[corner] = {"tau_ps": tau * 1e12, "time_to_decide_ns": left * 1e9, "log10_of_the_seconds_between_failures": (left / tau) / math.log(10) - math.log10(window * 50e6 * rate * 3 * pins)}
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


ALL = {f.__name__: f for f in (tables, coupling, clocks, power, trunk, flipflop, wires)}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--top", default="radlink_soc_v53_top")
    ap.add_argument("--netlist", default=ROOT / "pnr/resultados/v5.3.nl.v.gz")
    ap.add_argument("--def", dest="layout", default=ROOT / "gds/radlink_v53.def.gz")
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
