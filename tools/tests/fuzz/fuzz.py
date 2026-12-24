#!/usr/bin/env python3
"""Does lanecheck approve something that it should not? It gets random small circuits, many of them broken on purpose, and what it says of each one is compared
with a brute force in C++ that shares no code with it: every state, every input, and every value that the lost part can put out.

    python tools/tests/fuzz/fuzz.py 0 1000              circuits 0 to 999, a few minutes. It needs yosys, yices and g++
    python tools/tests/fuzz/fuzz.py 0 1000 --pulses     only circuits with sets and resets that see an input move between two clock edges
    python tools/tests/fuzz/fuzz.py 0 180 --seeded      is the brute force able to see an error? One by one, it puts fifteen of them in lanecheck

A line that starts with UNSOUND is a false approval, FALSE_SEEN is a failure that lanecheck says it saw and does not exist, and both make it return 1.
`cautious` counts the answers "not proven" for an output that cannot change: the tool is allowed to say that it does not know."""
import argparse
import collections
import contextlib
import io
import json
import random
import re
import shutil
import subprocess
import sys
import tempfile
import time
import types
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import circuits  # noqa: E402

LIBS = [HERE.parent / "mini.lib", HERE.parent / "more.lib"]
SEEDED = {  # errors that somebody could make in lanecheck: (what the line says, what it would say)
    "a lost part that still gives clean values": ("anything = staticmethod(lambda: (1, 1))", "anything = lambda self: (lambda v: (v, v ^ 1))(self.g.var())"),
    "the clock of the lost part keeps going": ("stopped = {n for n in nl.ff if part in nl.clocked_by.get(n, ())}", "stopped = set()"),
    "a signal that may move counts as right if it can have the right value": ("**({(*k, 0): (x ^ 1, y[1])} if y[1] != y[0] ^ 1 else {})", ""),
    "the induction stops after one round": ("        if not bad:\n            break\n        keep -= bad", "        if not bad or rounds > 1:\n            break\n        keep -= bad"),
    "a register that never settles counts as settled": ("free=cells if settles else cells | (set(nl.ff) - keep)", "free=cells"),
    "or it is asked only after the reset": ("dead_since_power_on(nl, S, cells, keep, reset, fixed, solver, False)", "[]"),
    "only the states right after the reset": ("    # one step from any state of the space, with every input free", "    return S"),
    "an asynchronous reset does nothing": ("return self.set_reset(g, p, w, g.mux(g.lift(tick), w[p[\"ff\"][\"d\"]], vis))", "return g.mux(g.lift(tick), w[p[\"ff\"][\"d\"]], vis)"),
    "a part that is dead when the power comes on is always harmless": ("    return sorted({k[0] for k in bad})\n", "    return []\n"),
    "an input does not move between two edges of the reset": ("        if not nl.pulsed(held[0]):", "        if True:"),
    "nor if a part was dead when the power came on": ("        while pulsed:", "        while False:"),
    "nor while a part recovers": ("in [(0, 0)] * bool(nl.quick) + [clock(t)]:", "in [clock(t)]:"),
    "or it moves only once": ("nl.simple = not possible(g, [a, b], solver)", "nl.simple = True"),
    "a loose clock buffer is always harmless": ("        spof, bad_clock, role = shared_attack(", "        spof, bad_clock, role = no_clock("),
    "a loose gate is always harmless": ("        spof, bad_clock, role = shared_attack(", "        spof, bad_clock, role = no_gate("),
}
PULSES = [k for k in SEEDED if k.startswith(("an input does not", "nor ", "or it moves"))]
last, ready = {}, {}  # what lanecheck built inside, and the netlists that Yosys has already read


def load(change=None):
    """lanecheck, with one of its lines changed or as it is."""
    global lc
    text = (HERE.parents[1] / "lanecheck.py").read_text()
    if change:
        assert text.count(change[0]) == 1, change[0]
        text = text.replace(*change)
    lc = types.ModuleType("lanecheck")
    exec(compile(text, "lanecheck.py", "exec"), lc.__dict__)
    lc.no_clock = lambda *a, **k: (lambda gates, clock, role: (gates, {}, role))(*lc.shared_attack(*a, **k))
    lc.no_gate = lambda *a, **k: (lambda gates, clock, role: ({}, clock, role))(*lc.shared_attack(*a, **k))
    healthy_space, call_yosys = lc.healthy_space, lc.Netlist.yosys

    def keep_space(nl, fixed=(), reset=None, solver="yices"):
        last.update(nl=nl, fixed=fixed, space=healthy_space(nl, fixed, reset, solver))
        return last["space"]

    def keep_yosys(self, name, script):
        done = (m := re.search(r"read_verilog (\S+)", script)) and ready.get(m[1])
        if not done:
            return call_yosys(self, name, script)
        shutil.copy(done, self.work / "top.json")
        shutil.copy(ready["lib"], self.work / "lib.json")

    lc.healthy_space, lc.Netlist.yosys = keep_space, keep_yosys


def read_all(files, out):
    """One run of Yosys for many netlists, with the same commands that lanecheck gives it."""
    lib = "".join(f"read_liberty -overwrite -ignore_miss_func -ignore_miss_dir {f}\n" for f in LIBS)
    (out / "probe.lib").write_text(lc.PROBE)
    s = f"{lib}read_liberty {out}/probe.lib\nopt_merge -share_all\nwrite_json {out}/lib.json\n"
    for f in files:
        s += "design -reset\n" + lib.replace("read_liberty", "read_liberty -lib") + f"read_verilog {f}\nhierarchy -top t\n"
        s += f"setattr -mod -unset keep_hierarchy *\nsetattr -unset keep_hierarchy */c:*\nflatten\nwrite_json {f}.json\n"
        ready[str(f)] = f"{f}.json"
    ready["lib"] = f"{out}/lib.json"
    (out / "all.ys").write_text(s)
    subprocess.run(["yosys", "-q", str(out / "all.ys")], check=True)


def ask(f, options):
    """(what lanecheck writes in its JSON, or None, and why it refused)"""
    j = Path(f"{f}.out")
    j.unlink(missing_ok=True)
    try:
        with contextlib.redirect_stdout(io.StringIO()):
            lc.main([str(f), *sum((["--liberty", str(l)] for l in LIBS), []), "--top", "t", "--reset", "rst=1", *options, "--json", str(j)])
    except SystemExit as e:
        return None, str(e)
    return json.loads(j.read_text()), ""


def claims(seed, f, out, must):
    """Everything that lanecheck said, in the format that brute.cpp reads."""
    nl, S = last["nl"], last["space"]
    L = [f"case {seed}", f"file {f}", "top t", "reset rst 1", *(f"assume {n} {v}" for n, v in last["fixed"])]
    terms = S.terms()
    L += [f"rel {S.base >> S.at[n] & 1} {n} " + " ".join(terms[n]) for n in S.regs if S.at[n] not in S.dirs]
    for r in out["parts"]:
        p, say = r["part"], lambda k, v: L.append(f"{k} {r['part']} " + " ".join(v))
        say("part", (n for n in nl.cells if nl.lane(n) == p))
        say("claimM", r["moving"]["never_change"])
        say("claim1", r.get("once", {}).get("never_change", ()))
        say("seen1", r.get("outputs_seen_wrong", ()))
        say("seenM", r.get("seen_wrong_with_glitches", ()))
        if r.get("dead_since_power_on") and r["proved"] == "any value at any time":
            say("claimOn", (o for o in r["outputs_unchanged"] if o in must) if must else r["outputs_unchanged"])
        if r.get("even_if_they_never_settle"):
            say("claimNever", must or r["outputs_unchanged"])
            if r.get("dead_since_power_on"):
                say("claimNeverOn", must or r["outputs_unchanged"])
        if "never_heal_alone" in r:
            say("healed1" if r["fault"] == "one value per cycle" else "healed", (n for n in nl.ff if nl.lane(n) == p and n not in r["never_heal_alone"]))
    if "single_points" in out:
        ck = nl.clock_reach()
        loose = [n for n in nl.cells if nl.lane(n) is None]
        L.append("clockharmless " + " ".join(n for n in loose if n in ck and n not in out.get("clock_single_points", {})))
        L.append("cellharmless " + " ".join(n for n in loose if n not in ck and n not in out["single_points"]))
        L.append("must " + " ".join(must))
    return "\n".join([*L, "end"]) + "\n"


def one(seed, f, g):
    """Asks once about every output, and again about the ones that no part can change, with the search for shared cells too."""
    options = ["--part", r"col\[(\d+)\]"] if any("col[" in c[1] for c in g.cells) else []
    if seed % 6 == 5:  # a register that is supposed to hold its value
        r = random.Random(seed)
        n, p = r.choice([(c[1], p) for c in g.cells if c[0] in circuits.SEQ for p in c[3]])
        options += ["--assume", f"^{re.escape(n)}[.]{p}$={r.choice([0, 0, 1])}"]
    out, why = ask(f, options)
    if not out or not out["parts"]:
        return None, why or "no part left"
    sure = lambda p: {*p["moving"]["never_change"], *(p.get("once", {}).get("never_change", ()) if seed % 2 else ())}
    must = sorted(set.intersection(*map(sure, out["parts"])))
    if must:
        out, why = ask(f, [*options, "--must", ",".join(must), "--attack"])
    return claims(seed, f, out, must), out["verdict"]


def run(first, end, tmp, show=True, pulses=False):
    """Counts of everything, and the wrong answers. pulses: only circuits with sets and resets that see the inputs move, and not one of every four."""
    tot, wrong = collections.Counter(), []
    for start in range(first, end, 60):
        d = tmp / str(start)
        d.mkdir()
        made = {}
        for seed in range(start, min(end, start + 60)):
            g, *_ = circuits.make(seed, loose_clocks=seed % 3 == 2, clock_out=0.08, wild=pulses or seed % 4 == 1)
            (d / f"{seed}.v").write_text(circuits.verilog(g, 0.08 if seed % 3 == 2 else 0))
            made[d / f"{seed}.v"] = seed, g
        read_all(made, d)
        text = ""
        for f, (seed, g) in made.items():
            c, word = one(seed, f, g)
            tot["circuits"] += 1
            tot["verdict " + word if c else "refused"] += 1
            text += c or ""
        said = subprocess.run([str(tmp / "brute"), *map(str, LIBS)], input=text, capture_output=True, text=True, check=True).stdout
        for l in said.splitlines():
            w = l.split()
            tot[w[1] if w[0] == "count" else w[0]] += 1
            if w[0].startswith(("UNSOUND", "FALSE", "BAD", "ERROR", "PULSE")):
                wrong.append(l)
                if show:
                    print(l, flush=True)
        shutil.rmtree(d)
        ready.clear()
    return tot, wrong


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("first", type=int)
    a.add_argument("end", type=int)
    a.add_argument("--seeded", action="store_true", help="put known errors in lanecheck, to see if the brute force finds them")
    a.add_argument("--pulses", action="store_true", help="only circuits with sets and resets that see the inputs move between two edges")
    a, t0 = a.parse_args(), time.time()
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        subprocess.run(["g++", "-O2", "-std=c++17", "-w", "-o", str(tmp / "brute"), str(HERE / "brute.cpp")], check=True)
        if a.seeded:
            missed = 0
            for name, change in SEEDED.items():
                load(change)
                _, wrong = run(a.first, a.end, tmp, False, name in PULSES)
                missed += not wrong
                print(f"{'FOUND ' if wrong else 'MISSED'} {name}: wrong answers in {len({l.split()[2 if l.startswith("BAD") else 1] for l in wrong})} circuits", flush=True)
            return bool(missed)
        load()
        n, wrong = run(a.first, a.end, tmp, pulses=a.pulses)
    print(f"{n['circuits']} circuits in {time.time() - t0:.0f} s, {n['refused']} refused, {n['part']} parts lost. " + ", ".join(f"{k}: {v}" for k, v in sorted(n.items()) if k.startswith("verdict")))
    print(f"outputs that never change, for lanecheck: {n['cMgood'] + n['cMbad']}, and brute force finds {n['cMbad']} that do")
    print(f"parts that can be lost since the power came on, for lanecheck: {n['onok'] + n['UNSOUND_ON']}, and {n['UNSOUND_ON']} cannot ({n['onbig']} more were too big for the brute force)")
    print(f"parts whose neighbours may never settle, for lanecheck: {n['neverok'] + n['UNSOUND_NEVER']}, and {n['UNSOUND_NEVER']} have to ({n['neverbig']} more were too big for the brute force)")
    print(f"nor since the power came on: {n['neveronok'] + n['UNSOUND_NEVERON']}, and {n['UNSOUND_NEVERON']} have to ({n['neveronbig']} more were too big)")
    print(f"outputs that may change: {n['nMbad'] + n['nMgood']}, and {n['nMbad']} do (cautious in {n['nMgood']})")
    print(f"cells of no part that are harmless, for lanecheck: {n['cellok'] + n['cellBAD']}, and {n['cellBAD']} are not. Clock buffers: {n['clockok'] + n['clockBAD']}, and {n['clockBAD']}")
    print("no false approval" if not wrong else f"{len(wrong)} WRONG ANSWERS")
    return bool(wrong)


if __name__ == "__main__":
    sys.exit(main())
