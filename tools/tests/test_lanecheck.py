"""Does lanecheck say the right thing? Four netlists of the same counter, one healthy and three that lost the protection, and
a folder of traps: circuits that an earlier version approved by mistake.
    python tools/tests/test_lanecheck.py            needs yosys and yices (or bitwuzla / z3)"""
import json, re, subprocess, sys, tempfile
from pathlib import Path
T = Path(__file__).resolve().parent; LIB = T / "mini.lib"
END = f"dfflibmap -liberty {LIB}\nabc -liberty {LIB}\nopt_clean\n"
KEEP = f"read_verilog {T}/counter.v\nhierarchy -top counter\nsynth -top counter\n{END}write_verilog -noattr n.v\n"
SHARE = (f"read_verilog {T}/counter.v\nhierarchy -top counter\nproc\nopt_expr\nsimplemap */t:$dff\nrename -wire */t:$_DFF_P_\n%s\nflatten\nsynth -top counter -flatten\n{END}write_verilog -noattr n.v\n")
CASES = [("lanes kept apart", KEEP, None, 0, "any single lane"),
         ("one voter reads the same copy twice", KEEP, True, 1, "NOT PROVEN"),
         ("synthesis merged the copies", SHARE % "", None, 1, "NOT PROVEN"),
         ("registers kept, logic merged", SHARE % "setattr -set keep 1 */t:$_DFF_P_", None, 1, "share logic")]
bad = 0
for name, script, mutate, code, text in CASES:
    with tempfile.TemporaryDirectory() as d:
        if mutate:                                          # in lane A, the voter takes copy B for copy C
            v = (T / "counter.v").read_text().replace("counter_lane cnt_A (clk, rst, en, qa, qb, qc, qa, ta)", "counter_lane cnt_A (clk, rst, en, qa, qb, qb, qa, ta)")
            (Path(d) / "c.v").write_text(v); script = script.replace(f"{T}/counter.v", "c.v")
        (Path(d) / "s.ys").write_text(script); subprocess.run(["yosys", "-q", "s.ys"], cwd=d, check=True)
        r = subprocess.run([sys.executable, str(T.parent / "lanecheck.py"), "n.v", "--liberty", str(LIB), "--top", "counter", "--lane", "cnt_([ABC])", "--reset", "rst=1", "--attack"], cwd=d, capture_output=True, text=True)
    last = r.stdout.strip().splitlines()[-1] if r.stdout.strip() else r.stderr[-300:]
    ok = r.returncode == code and text in last; bad += not ok
    print("PASS" if ok else "FAIL", name, "->", last, flush=True)
    if not ok: print(r.stdout[-1500:], r.stderr[-800:])
# name, options, what the answer has to say
TRAPS = [("gated_clock", "--reset rst=1", "clock gating is not modelled"), ("falling_edge", "--reset rst=1", "more than one clock or edge"), ("two_clocks", "--reset rst=1", "more than one clock or edge"), ("inout_pin", "--reset rst=1", "inout"),
         ("no_outputs", "", "no outputs"), ("no_reset", "--reset rst=1", "NOT PROVEN"), ("no_reset", "--reset rts=1", "expected INPUT"), ("no_reset", "--reset rst=2", "expected INPUT"), ("unvoted", "--reset rst=1 --assume ^tg$=1", "contradict"),
         ("unvoted", "--reset rst=1 --assume ^tg$=2", "0 or 1"), ("test_mode_inverted", "--reset rst=1 --assume ^test_on$=1", "NOT PROVEN"), ("one_critical_lane", "--reset rst=1 --only z", "the lanes are"), ("one_critical_lane", "--reset rst=1 --only b", "the others were not checked"),
         ("shared_register", "--reset rst=1 --attack", "share logic"), ("two_outputs", "--reset rst=1 --attack", "share logic"), ("shared_vote_vector", "--reset rst=1 --attack --must o[0],o[1]", "share logic"), ("shared_vote_vector", "--reset rst=1 --must oo", "no output called"),
         ("single_logic", "--reset rst=1 --attack", "share logic"), ("unequal_pair", "--reset rst=1 --attack", "share logic"), ("late_damage", "--reset rst=1 --attack", "share logic"),
         ("test_mode_inverted", "--reset rst=1 --assume ^test_on$=0", "any single lane")]              # the last one is healthy
for name, opt, text in TRAPS:
    r = subprocess.run([sys.executable, str(T.parent / "lanecheck.py"), str(T / f"traps/{name}.v"), "--liberty", str(LIB), "--top", "t", *opt.split()], capture_output=True, text=True)
    last = ((r.stdout if r.returncode == 0 or "VERDICT" in r.stdout else r.stderr).strip().splitlines() or ["-"])[-1]; ok = text in last and (r.returncode == 0) == (name == "test_mode_inverted" and "=0" in opt or "--only b" in opt); bad += not ok
    print("PASS" if ok else "FAIL", "trap:", name, opt, "->", last[:130], flush=True)
sys.exit(bool(bad))
