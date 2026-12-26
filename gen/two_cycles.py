#!/usr/bin/env python3
"""A register that reads a signal in motion may stay for a while between 0 and 1. In v5.4 it has a whole cycle to settle before anybody uses it, and this proves it, on the gates.

    python gen/two_cycles.py [NETLIST] [--top TOP]      without a netlist, the Verilog of v5.4 turned into gates (needs yosys and yices)

Four kinds of registers read a signal in motion:
  - the first ones of the samplers, when a pin changes right at the clock edge;
  - the first one that takes the flag of a lane, when that lane is lost;
  - the ones of the lanes that read a column of the memory, when that column is lost;
  - the first ones of the lanes that read the samplers, when one of them is lost and, on top of that, a pin changes at the edge and the other two read it differently. All that is asked of that
    pin is that it was not already changing in the cycle before. The others may do anything.
Suppose that they do not settle at all during the next cycle. Who reads them at the end of it? Only the register that comes after, or the same one, which stores the vote of the three lanes
again. Nobody else sees anything move, and no output pin shows it, in any state that the chip can have, for any delay of the gates (the logic of tools/lanecheck.py for signals in motion).
There is one exception, and it does no harm: the registers that raise the count of hits.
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
ALARM = {"v53": [15, 245], "v54": [15, 243, 247]}
BITS = {"v53": 280, "v54": 282}


class Slow(lc.Moving):
    """The logic of signals in motion, for registers that may be in motion too: their value can be a pair."""
    lift = staticmethod(lambda x: x if isinstance(x, tuple) else (x, x ^ 1))


def readers(nl, S, cells, pins, keep, solver, apart=(), given=lambda *_: [], twin={}):
    """The registers that may sample something in motion, the ones that may do it one cycle later if the first ones do not settle at all in the meantime, and the output pins that
    show something in motion in either cycle. apart: registers that hold any value in the first cycle. given: what is known about that cycle. twin: registers that hold the same."""
    g = lc.Aig()
    e, tick = Slow(g), lc.Clock(nl, g, order=False)(0)
    bits = {b for p in pins for b in nl.ports[p]["bits"]}
    out = {b: p for p, d in nl.ports.items() if d["direction"] == "output" for b in d["bits"]}

    def cycle(healthy, other, source):
        now = lc.settle(nl, g, healthy, lc.new_inputs(nl, g))
        then = lc.step(nl, g, healthy, now, tick)
        moving = {}
        if source and bits:                      # the pins move: what each cell that reads one gives, and what comes after it
            for b in bits:
                moving[b] = (1, 1)
        diff = spread(nl, e, other, now, [n for n in nl.ff if other[n] != healthy[n]], cells, moving)
        new = lc.step_diff(nl, e, other, healthy, then, diff, now, tick)
        both = {(n, None): x for n, x in new.items() if n not in cells} | {(None, out[b]): x for b, x in diff.items() if b in out}
        moves = lc.false_goals(g, {k: (g.land(*x), 0) for k, x in both.items() if x[0] != x[1] ^ 1}, given, solver)   # it may be a 1 and it may be a 0, in the same state
        shown.update(p for n, p in moves if p)
        return then, new, {n for n, p in moves if n}

    def anything():
        v = {n: g.var() for n in nl.ff if n not in twin}
        return v | {n: v[m] for n, m in twin.items()}

    st, free, shown = S.literals(g), anything(), set()
    other = {n: free[n] if n in apart or n not in keep else st[n] for n in nl.ff}
    given = given(g, st, other)
    then, new, first = cycle(st, other, True)
    known = lambda n: new[n][0] if n in new else then[n]            # it differs, and it is still
    free = anything()
    now = {n: new[n] if n in first else known(n) if n in keep or apart else free[n] for n in nl.ff}
    return first, cycle(then, now, False)[2], shown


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
    ap.add_argument("--only", help="a column, such as col[3], a sampler, such as smp_a, a lane, such as a, or pins")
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
        state = lambda i: {nl.lane(n): n for n, _ in nl.registers(rf"\bst_[abc]\[{i}\]\s*$")}      # {lane: register that holds bit i of its state}
        history, alarm = HISTORY[a.top[-7:-4]], {n for i in ALARM[a.top[-7:-4]] for n in state(i).values()}
        for part in [a.only] if a.only else ["pins", *nl.parts]:
            cells = {n for n in nl.cells if nl.lane(n) == part}
            others = {n for n in nl.ff if n not in cells}
            keep = others if part == "pins" else lc.lose(nl, S, cells, others, outs, fixed, "yices", True)[2]
            if part.startswith("smp"):
                last = {n: {u for u in reached(nl, n) if u in nl.ffs} for n in nl.ff if sampler(n) and n not in cells and any(nl.lane(u) in nl.lanes for u in reached(nl, n))}
                good_two = [[n for n in last if state(i)[nl.lanes[0]] in last[n]] for i in history[0]]         # the samples of each pin that the lanes read from the two good samplers

                def calm(g, st, other):
                    """If those two differ, that pin was still in the cycle before."""
                    return [g.lor(g.lxor(other[x], other[y]) ^ 1, g.lxor(st[state(i)[l]], st[state(j)[l]]) ^ 1) for (x, y), i, j in zip(good_two, *history[:2]) for l in nl.lanes]

                first, second, shown = readers(nl, S, cells, [], keep, "yices", last, calm)
                more = {n for n in second if n not in alarm and not sampler(n)}
                ok = len(first - alarm) == 15 and more == {n for i in history[1] for n in state(i).values()}
                say = f"only {len(more)} registers of the lanes, one for each, read them" if ok else f"{len(more)} registers read something in motion"
            else:
                # with a lane lost, the counts of hits are not the ones of a healthy chip, but the other two lanes compute them from the same votes, so they agree
                twin, (x, y) = {}, [l for l in nl.lanes if l != part][:2]
                if part in nl.lanes:
                    twin = {s[y]: s[x] for s in map(state, range(BITS[a.top[-7:-4]]))}
                first, second, shown = readers(nl, S, cells, PINS if part == "pins" else [], keep, "yices", twin=twin)
                if part.startswith("col"):          # the lanes hold the word in the same register
                    more = {n for n in second - first if not sampler(n)}
                    ok, say = len(first) == 6 and not more, "nobody else sees it" if not more else f"{len(more)} other registers read something in motion"
                else:
                    more, n = second - first, 15 if part == "pins" else 1
                    ok = len(first) == len(more) == n and all(map(sampler, first | more))
                    say = "only the next one of its sampler reads it" if ok and n == 1 else f"only {n} of the samplers, one for each, read them" if ok else f"{len(more)} registers read something in motion"
            ok = ok and not shown
            good &= ok
            what = "the pins move right at the edge" if part == "pins" else ("lane " if part in nl.lanes else "") + part + " lost" + (" while a pin changes" if part.startswith("smp") else "")
            print(f"{what}: {(k := len(first - alarm))} register{'s' * (k != 1)} may stay undecided for a whole cycle; at the end of it, {say}{', and it shows in ' + ', '.join(sorted(shown)) if shown else ''} -> "
                  f"{'PASS' if ok else 'FAIL'}", flush=True)
    print("Two cycles to settle ->", "PASS" if good else "FAIL")
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
