"""Does lanecheck say the right thing? Four netlists of the same counter, two good answers and two bad ones.
    python tools/tests/test_lanecheck.py            needs yosys, yosys-smtbmc and yices (or bitwuzla / z3)"""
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
sys.exit(bool(bad))
