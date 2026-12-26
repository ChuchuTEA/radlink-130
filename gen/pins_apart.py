#!/usr/bin/env python3
"""The proof of tools/lanecheck.py on the final gates, without one of its assumptions: that the input pins look the same to everybody.

    python gen/pins_apart.py radlink          the 20 parts of v5.4, about two minutes
    python gen/pins_apart.py watchdog         its six parts
    python gen/pins_apart.py v5.2             the three lanes of v5.2, which read the pins on their own: it has to fail

A pin that changes right at the clock edge may be read old by one sampler and new by another. Here each part that reads a pin gets a copy of its own,
with any value in every cycle, so the samplers never have to agree. That is easy when a lane or a column is lost: the healthy chip has the same three
samples, and lanecheck does the rest. When a sampler is lost, the vote of two good samples that differ is in the hands of the lost one, which may even
tell a different thing to each lane. The chip then reads the old value or the new one, and both are right. So the claim is that some healthy chip does the
same: one whose third sampler read, in each cycle, what the majority of the lanes stored. The registers that store it need not agree, only their vote.
The ones that only raise the count of hits are left out from the start: a lost sampler is there to be counted.
What is still assumed is that a good register that samples a moving signal settles in time: gen/two_cycles.py says how much time that is.
"""
import argparse
import gzip
import os
import re
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import lanecheck as lc  # noqa: E402

CHIPS = {
    "radlink": dict(netlist="pnr/resultados/v5.4.nl.v.gz", top="radlink_soc_v54_top", reset="rst_n=0", parts=[r"u_(smp_[abc])\b", r"gen_(col\[\d+\])"],
                    assume=r"u_local_vote\.gen_bit\[(80|166|167)\]\.u_maj\.[ABC]=0", must="tx_valid,tx_c1,tx_c2,tx_busy,mbu_detected", alarm=r"\bst_[abc]\[(15|243|244|248)\]\s*$"),
    "v5.3.1": dict(netlist="pnr/resultados/v5.3.1.nl.v.gz", top="radlink_soc_v53_top", reset="rst_n=0", parts=[r"u_(smp_[abc])\b", r"gen_(col\[\d+\])"],
                   assume=r"u_local_vote\.gen_bit\[(79|164|165)\]\.u_maj\.[ABC]=0", must="tx_valid,tx_c1,tx_c2,tx_busy,mbu_detected"),
    "watchdog": dict(netlist="watchdog/results/wdt_top.nl.v.gz", top="wdt_top", reset="rst_n=0", parts=[r"u_(smp_[abc])\b"], assume=None, must="sys_rst_n,pwr_cut,warn"),
    "v5.2": dict(netlist="pnr/resultados/v5.2_librelane.nl.v.gz", top="radlink_soc_v52_top", reset="rst_n=0", parts=[],
                 assume=r"u_local_vote\.gen_bit\[(79|164|165)\]\.u_maj\.[ABC]=0", must="tx_valid,tx_c1,tx_c2"),
}


def split(text, nl, reset, and2="sky130_fd_sc_hd__and2_2"):
    """The same netlist with a copy of each input pin for each part that reads it. During the reset all of them read it at its active level."""
    rst, level = nl.held(reset)
    names, ports, extra = {}, [], []
    for p, d in nl.ports.items():
        for i, b in enumerate(d["bits"]) if d["direction"] == "input" else ():
            if b in nl.clock_pin:
                continue
            readers, todo = {}, [b]
            while todo:  # an input buffer that belongs to no part gives everybody the same signal, so the pin is what comes after it
                net = todo.pop()
                for n in nl.use.get(net, ()):
                    if nl.lane(n) is not None:
                        readers.setdefault(nl.lane(n), []).extend((n, q) for q, w in nl.cells[n][1].items() if w == net and q not in nl.cells[n][2])
                    elif nl.through(n):
                        todo += [nl.cells[n][1][q] for q in nl.cells[n][2]]
                    else:
                        raise SystemExit(f"{n} reads the pin {p} and belongs to no part")
            for part, cells in readers.items():
                own = f"{p}_{i}_as_seen_by_{part}"
                ports.append(own)
                if b == rst:
                    own, free = own + "_or_reset", own
                    extra.append(f"wire \\{own} ;" + (f" {and2} \\seen_{own} (.A(\\{free} ), .B({p}), .X(\\{own} ));" if level == 0 else ""))
                for n, q in cells:
                    names.setdefault(nl.inst.get(n, n), []).append((q, own))
    done = 0

    def change(m):
        nonlocal done
        body = m[0]
        for q, own in names.get(m[1].strip().lstrip("\\"), ()):
            body, k = re.subn(rf"\.{q}\s*\([^()]*\)", lambda _: f".{q}(\\{own} )", body)
            done += k
        return body

    text = re.sub(r"\n\s*sky130_fd_sc_hd__\w+\s+(\\\S+ |\w+)\s*\(.*?\);", change, text, flags=re.S)
    if done != sum(map(len, names.values())):
        raise SystemExit("some pin was not found in the netlist")
    head = re.search(rf"module {nl.top}\s*\(", text)
    text = text[: head.end()] + "".join(f"\\{p} , " for p in ports) + text[head.end():]
    end = text.index(";", head.end()) + 1
    return text[:end] + "\n" + "\n".join([f"input \\{p} ;" for p in ports] + extra) + text[end:], len(ports)


def voted(nl):
    """{register of a lane: its three copies}"""
    return {n: tuple(v[l] for l in sorted(v)) for v in nl.twins().values() for n in v.values() if len(v) == 3}


def lose_a_reader(nl, S, part, fixed, reset, solver, choose=True, alarm=()):
    """The induction of lanecheck.lose, for a part that reads the pins. A register of the lanes may now hold the healthy value in each copy, or only in the
    vote of the three. The healthy chip chooses what its third sampler reads. Returns what lanecheck.check does, with the names of its answers."""
    cells = {n for n in nl.cells if nl.lane(n) == part}
    outs = [o for o in nl.pins.values() if nl.ports[o[0]]["direction"] == "output"]
    copies, mine = voted(nl), [n for n in nl.ff if n in cells]
    tail = lambda n: next(n[m.end():] for t in nl.part_tags if (m := t.search(n)))
    twin = {n: next(m for m in nl.ff if m not in cells and nl.lane(m) and nl.lane(m) not in nl.lanes and tail(m) == tail(n)) for n in mine}
    keep, vote, rounds = {n for n in nl.ff if n not in cells and n not in alarm}, set(), 0
    maj = lambda g, a, b, c: g.lor(g.lor(g.land(a, b), g.land(a, c)), g.land(b, c))

    def follow(g, e, st, st2, inputs, tick, stored):
        """One cycle of the two chips. stored: what the second one keeps in each register that sampled something that moves."""
        good = lc.settle(nl, g, st, inputs)
        nxt = lc.step(nl, g, st, good, tick)
        diff = lc.settle_diff(nl, e, st2, good, changed=[n for n in nl.ff if st2[n] != st[n]], free=cells)
        new = lc.step_diff(nl, e, st2, st, nxt, diff, good, tick)
        value = lambda n: nxt[n] if n not in new else new[n][0] if new[n][0] == new[n][1] ^ 1 else g.land(new[n][0], g.lor(new[n][1] ^ 1, stored(n)))
        return good, nxt, diff, new, value

    def pick(g, st, inputs, tick, stored):
        """What the healthy chip reads in the third sampler, so that its lanes store what the vote of the lanes stored in the other chip. Only if the two
        good samplers differ: then the pin is changing, and any value is right. If they agree, it reads the same as them. stored: that vote."""
        new = dict(st)
        for r in mine if choose else ():
            if st[r] < 2:
                continue
            by = [lc.step(nl, g, s, lc.settle(nl, g, s, inputs), tick) for s in ({**st, r: 0}, {**st, r: 1})]
            seen = [v for v in vote if by[0][v[0]] != by[1][v[0]]]  # who stores what this register read
            if len(seen) == 1:
                zero, one = by[0][seen[0][0]], by[1][seen[0][0]]
                new[r] = g.mux(g.lxor(zero, one), g.lxor(g.lxor(stored(seen[0]), one), 1), st[twin[r]])
        return new

    while True:
        rounds += 1
        g = lc.Aig()
        e, st0, var = lc.Moving(g), S.literals(g), {}
        fresh = lambda k: var.setdefault(k, g.var())
        tick, inputs = lc.Clock(nl, g, order=False)(0), lc.new_inputs(nl, g)
        st2 = {n: st0[n] if n in keep else fresh((n, 0)) for n in nl.ff}
        stored = lambda n: fresh((n, 1))
        *_, value = follow(g, e, st0, st2, inputs, tick, stored)
        st = pick(g, st0, inputs, tick, lambda v: maj(g, *map(value, v)))
        good, nxt, diff, new, value = follow(g, e, st, st2, inputs, tick, stored)
        now = [g.lxor(maj(g, *(st2[n] for n in v)), st[v[0]]) ^ 1 for v in vote]
        goals = {}
        for n, x in new.items():
            if n in keep:
                goals.update({(n, 1): (nxt[n], x[0]), (n, 0): (nxt[n] ^ 1, x[1])})
        goals.update({(v, 2): (nxt[v[0]], maj(g, *map(value, v))) for v in vote})
        bad = {k[0] for k in lc.false_goals(g, goals, now + lc.shows(nxt, fixed), solver)}
        if not bad:
            break
        for b in bad:
            if isinstance(b, tuple):
                vote.discard(b)
            else:
                v = copies.get(b)
                keep.discard(b)
                if v and not set(v) & cells and all(n not in keep or n in v for n in v) and v not in vote and (part, v) not in given_up:
                    keep.difference_update(v)
                    vote.add(v)
                    given_up.add((part, v))

    def hold(diff):
        pins = {}
        for o in outs:
            if (b := nl.ports[o[0]]["bits"][o[1]]) in diff:
                pins.update({(o, 1): (good[b], diff[b][0]), (o, 0): (good[b] ^ 1, diff[b][1])})
        return [nl.pin_name(o) for o in outs if o not in {k[0] for k in lc.false_goals(g, pins, now, solver)}]

    unsure = set(nl.ff) - keep
    res = dict(part=part, never_change=hold(diff), while_they_settle=hold(lc.settle_diff(nl, e, st2, good, changed=[n for n in nl.ff if st2[n] != st[n]], free=cells | unsure)),
               only_in_the_vote=[v[0] for v in sorted(vote)], free=len(unsure) - len(mine) - 3 * len(vote), rounds=rounds)

    # The power comes on with that sampler already lost: is there a healthy chip that leaves the reset like this one?
    g = lc.Aig()
    e, clock, var = lc.Moving(g), lc.Clock(nl, g), {}
    held = nl.held(reset)
    steps = [(lc.new_inputs(nl, g, [held]), clock(t)) for t in range(lc.RESET * nl.phases)]
    begin = {n: g.var() for n in nl.ff}
    F, H = [begin], begin
    for t, (inputs, tick) in enumerate(steps):  # the chip with the lost part, whose registers are compared with those of a healthy one with the same state
        *_, value = follow(g, e, F[-1], F[-1], inputs, tick, lambda n, t=t: var.setdefault((n, t), g.var()))
        F.append({n: value(n) if n not in cells else g.var() for n in nl.ff})
    for t, (inputs, tick) in enumerate(steps):
        H = pick(g, H, inputs, tick, lambda v, t=t: maj(g, *(F[t + 1][n] for n in v)))
        H = lc.step(nl, g, H, lc.settle(nl, g, H, inputs), tick)
    goals = {n: (H[n], F[-1][n]) for n in keep} | {v: (H[v[0]], maj(g, *(F[-1][n] for n in v))) for v in vote} | {n: (H[n], x) for n, x in fixed if n not in keep}
    res["from_power_on"] = not lc.false_goals(g, goals, lc.shows(F[-1], [f for f in fixed if f[0] in keep]), solver)
    return res


given_up = set()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("chip", choices=CHIPS)
    ap.add_argument("--netlist")
    ap.add_argument("--only")
    ap.add_argument("--same-third", action="store_true", help="the healthy chip does not choose: with a lost sampler the proof has to fail")
    a = ap.parse_args()
    c, solver, ok, t0 = CHIPS[a.chip], "yices", True, time.time()
    f = Path(a.netlist or ROOT / c["netlist"])
    text = gzip.decompress(f.read_bytes()).decode() if f.suffix == ".gz" else f.read_text()
    lib = os.environ.get("LIB") or ROOT / "examples/published/lib/sky130.lib"  # the functions of the cells, taken from the PDK
    must = c["must"].split(",")
    with tempfile.TemporaryDirectory() as d:
        Path(d, "one.v").write_text(text)
        load = lambda v: lc.Netlist([v], [lib], c["top"], r"u_lane_([abc])", d, None, c["parts"], ())
        text, pins = split(text, load(f"{d}/one.v"), c["reset"])
        Path(d, "apart.v").write_text(text)
        nl = load(f"{d}/apart.v")
        fixed = lc.registers_fixed(nl, c["assume"])
        S = lc.healthy_space(nl, fixed, c["reset"], solver)
        readers = sorted({p.split("_as_seen_by_")[1] for p in nl.ports if "_as_seen_by_" in p})
        print(f"{c['top']}: {len(nl.cells)} cells, {pins} copies of the input pins, one for each part that reads them: {', '.join(readers)} ({time.time() - t0:.0f} s)", flush=True)
        for part in [a.only] if a.only else nl.parts:
            t1 = time.time()
            if part in readers and part not in nl.lanes:
                r = lose_a_reader(nl, S, part, fixed, c["reset"], solver, not a.same_third, {n for n, _ in nl.registers(c["alarm"])} if "alarm" in c else ())
                good, power = set(must) <= set(r["never_change"]), r["from_power_on"]
                more = f"; {len(r['only_in_the_vote'])} registers of each lane are right only in the vote of the three, {r['free']} more are free"
                more += "" if set(must) <= set(r["while_they_settle"]) else "; a pin may blink while a register settles"
            else:
                r = lc.check(nl, S, part, fixed, c["reset"], solver, must)
                good, power, more = r["verdict"] == "PASS" and r["fault"] == "any value at any time", r.get("dead_since_power_on"), ""
            ok &= good
            print(f"{part} lost, and pins that nobody has to read alike: {'PASS' if good else 'FAIL'}{', even if it was dead when the power came on' if good and power else ''}{more} ({time.time() - t1:.1f} s)", flush=True)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
