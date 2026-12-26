#!/usr/bin/env python3
"""A register that reads a signal in motion may stay for a while between 0 and 1. In v5.4 it has a whole cycle to settle before anybody uses it, and this proves it, on the gates.

    python gen/two_cycles.py [NETLIST] [--top TOP]      without a netlist, the Verilog of v5.4 turned into gates (needs yosys and yices)

Three kinds of registers read a signal in motion:
  - the first ones of the samplers, when a pin changes right at the clock edge;
  - the ones of the lanes that read a column of the memory, when that column is lost;
  - the first ones of the lanes that read the samplers, when one of them is lost and, on top of that, a pin that had been still changes at the edge and the other two read it differently.
Suppose that they do not settle at all during the next cycle. Who reads them at the end of it? Only the register that comes after, or the same one, which stores the vote of the three lanes
again. Nobody else sees anything move, in any state that the chip can have, for any delay of the gates (the logic of tools/lanecheck.py for signals in motion). There is one exception, and it
does no harm: the registers that raise the count of hits.
So what has to settle in one cycle in v5.3 has two in v5.4. The same question asked to v5.3.1 is the control: there it has to fail.
How long those two cycles are, and how long a register takes, is in pnr/margins/margins.py.
"""
import argparse
import gzip
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
sys.path.insert(0, str(ROOT / "gen"))
import gates_v53  # noqa: E402
import gates_v54  # noqa: E402
import lanecheck as lc  # noqa: E402

PINS = ["rst_n", "tx_en", "spi_cs_n", "spi_sck", "spi_mosi"]
# Bits of the state of a lane: the last three samples of the pins, and the registers that raise the count of hits
HISTORY = {"v53": ([*range(226, 231)], [*range(231, 236)], [*range(236, 241)]), "v54": ([*range(227, 232)], [*range(232, 237)], [*range(237, 242)])}
ALARM = {"v53": [15, 245], "v54": [15, 243, 244, 248]}


class Slow(lc.Moving):
    """The logic of signals in motion, for registers that may be in motion too: their value can be a pair."""
    lift = staticmethod(lambda x: x if isinstance(x, tuple) else (x, x ^ 1))


def readers(nl, S, cells, pins, keep, solver, apart=(), still=()):
    """The registers that may sample something in motion, and the ones that may do it one cycle later, if the first ones do not settle at all in the meantime.
    apart: registers that hold any value in the first cycle. still: sets of registers that hold the same value in it."""
    g = lc.Aig()
    e, tick = Slow(g), lc.Clock(nl, g, order=False)(0)
    bits = {b for p in pins for b in nl.ports[p]["bits"]}

    def cycle(healthy, other, source):
        now = lc.settle(nl, g, healthy, lc.new_inputs(nl, g))
        then = lc.step(nl, g, healthy, now, tick)
        moving = {}
        if source and bits:                      # the pins move: what each cell that reads one gives, and what comes after it
            for b in bits:
                moving[b] = (1, 1)
        diff = spread(nl, e, other, now, [n for n in nl.ff if other[n] != healthy[n]], cells, moving)
        new = lc.step_diff(nl, e, other, healthy, then, diff, now, tick)
        both = {n: (g.land(*x), 0) for n, x in new.items() if n not in cells and x[0] != x[1] ^ 1}  # it may be a 1 and it may be a 0, in the same state: it moves
        return then, new, lc.false_goals(g, both, given, solver)

    st = S.literals(g)
    given = [g.lxor(st[a], st[b]) ^ 1 for a, b in still]
    then, new, first = cycle(st, {n: g.var() if n in apart or n not in keep else st[n] for n in nl.ff}, True)
    known = lambda n: new[n][0] if n in new else then[n]            # it differs, and it is still
    now = {n: new[n] if n in first else known(n) if n in keep or apart else g.var() for n in nl.ff}
    return first, cycle(then, now, False)[2]


def reached(nl, n):
    """The cells that come after a register, up to the next ones."""
    seen, todo = set(), [nl.q(n)]
    while todo:
        for u in nl.use.get(todo.pop(), ()):
            if u not in seen:
                seen.add(u)
                if u not in nl.ffs:
                    todo += [nl.cells[u][1][p] for p in nl.cells[u][2]]
    return seen


def spread(nl, e, state, healthy, changed, free, moving):
    """lanecheck.settle_diff, with input pins in motion too"""
    if not moving:
        return lc.settle_diff(nl, e, state, healthy, changed=changed, free=free)
    v = dict(moving)
    val = lambda b: v[b] if b in v else e.lift(healthy[b])
    for n in nl.order:
        out = nl.cells[n][1]
        o = {p: (1, 1) for p in nl.cells[n][2]} if n in free else nl.cell(e, n, val, e.lift(state[n]) if n in nl.ffs else None)[0]
        v.update({out[p]: x for p, x in o.items() if x != e.lift(healthy[out[p]])})
    return v


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("netlist", nargs="?")
    ap.add_argument("--top", default="radlink_soc_v54_top")
    ap.add_argument("--rtl", default=ROOT / "rtl", help="the folder of the Verilog, if there is no netlist")
    ap.add_argument("--only", help="a column, such as col[3], a sampler, such as smp_a, or pins")
    a = ap.parse_args()
    how, t0, good = gates_v54 if "v54" in a.top else gates_v53, time.time(), True
    parts = [how.PARTS[i] for i in range(1, len(how.PARTS), 2)]
    with tempfile.TemporaryDirectory() as d:
        lib = how.LIB if not a.netlist else os.environ.get("LIB") or ROOT / "examples/published/lib/sky130.lib"
        text = how.synth(a.rtl, d) if not a.netlist else gzip.decompress(Path(a.netlist).read_bytes()).decode() if a.netlist.endswith(".gz") else Path(a.netlist).read_text()
        Path(d, "chip.v").write_text(text)
        nl = lc.Netlist([f"{d}/chip.v"], [str(lib)], a.top, r"u_lane_([abc])", d, None, parts, ())
        fixed = lc.registers_fixed(nl, how.SELF_TEST[1])
        S = lc.healthy_space(nl, fixed, "rst_n=0", "yices")
        outs = [o for o in nl.pins.values() if nl.ports[o[0]]["direction"] == "output"]
        print(f"{a.top}: {len(nl.cells)} cells ({time.time() - t0:.0f} s)", flush=True)
        sampler = lambda n: nl.lane(n) in ("smp_a", "smp_b", "smp_c")
        state = lambda i: {nl.lane(n): n for n, _ in nl.registers(rf"^\\?st_[abc]\[{i}\]\s*$")}      # {lane: register that holds bit i of its state}
        history, alarm = HISTORY[a.top[-7:-4]], {n for i in ALARM[a.top[-7:-4]] for n in state(i).values()}
        for part in [a.only] if a.only else ["pins", *(p for p in nl.parts if p.startswith(("col", "smp")))]:
            cells = {n for n in nl.cells if nl.lane(n) == part}
            others = {n for n in nl.ff if n not in cells}
            keep = others if part == "pins" else lc.lose(nl, S, cells, others, outs, fixed, "yices", True)[2]
            if part.startswith("smp"):
                last = {n for n in nl.ff if sampler(n) and n not in cells and any(nl.lane(u) in nl.lanes for u in reached(nl, n))}
                still = [(one[l], two[l]) for i, j, k in zip(*history) for one, two in ((state(i), state(j)), (state(j), state(k))) for l in one]
                first, second = readers(nl, S, cells, [], keep, "yices", last, still)
            else:
                first, second = readers(nl, S, cells, PINS if part == "pins" else [], keep, "yices")
            if part == "pins":
                more = second - first
                ok = len(first) == len(more) == 15 and all(map(sampler, first | more))
                say = f"{len(more)} registers of the samplers, one for each, read them" if ok else f"{len(more)} registers read something in motion"
            elif part.startswith("smp"):
                next_ones = {n for i in history[1] for n in state(i).values()}
                more = {n for n in second if n not in alarm and not sampler(n)}
                ok = len(first - alarm) == 15 and more == next_ones
                say = f"{len(more)} registers of the lanes, one for each, read them" if ok else f"{len(more)} registers read something in motion"
            else:
                more = {n for n in second - first if not sampler(n)}
                ok = bool(first) and not more
                say = "nobody else sees it" if ok else f"{len(more)} other registers read something in motion"
            good &= ok
            print(f"{'the pins move right at the edge' if part == 'pins' else part + ' lost' + (' while a pin changes' if part.startswith('smp') else '')}: {len(first - alarm)} registers may stay undecided for a whole cycle; at the end of it, {say} -> "
                  f"{'PASS' if ok else 'FAIL'}", flush=True)
    print("Two cycles to settle ->", "PASS" if good else "FAIL")
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
