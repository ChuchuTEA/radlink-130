"""Does lanecheck say the right thing? Four netlists of the same counter, one healthy and three that lost the protection, and
a folder of traps: circuits that an earlier version approved by mistake.
    python tools/tests/test_lanecheck.py            needs yosys and yices (or bitwuzla / z3)"""

import json, re, subprocess, sys, tempfile
from pathlib import Path

T = Path(__file__).resolve().parent
LIB = T / "mini.lib"
END = f"dfflibmap -liberty {LIB}\nabc -liberty {LIB}\nopt_clean\n"
KEEP = f"read_verilog {T}/counter.v\nhierarchy -top counter\nsynth -top counter\n{END}write_verilog -noattr n.v\n"
SHARE = f"read_verilog {T}/counter.v\nhierarchy -top counter\nproc\nopt_expr\nsimplemap */t:$dff\nrename -wire */t:$_DFF_P_\n%s\nflatten\nsynth -top counter -flatten\n{END}write_verilog -noattr n.v\n"
CASES = [
    ("lanes kept apart", KEEP, None, 0, "any single lane"),
    ("one voter reads the same copy twice", KEEP, True, 1, "BROKEN"),
    ("synthesis merged the copies", SHARE % "", None, 1, "NOT PROVEN"),
    ("registers kept, logic merged", SHARE % "setattr -set keep 1 */t:$_DFF_P_", None, 1, "share logic"),
]
bad = 0
for name, script, mutate, code, text in CASES:
    with tempfile.TemporaryDirectory() as d:
        if mutate:  # in lane A, the voter takes copy B for copy C
            v = (
                (T / "counter.v")
                .read_text()
                .replace(
                    "counter_lane cnt_A (clk, rst, en, qa, qb, qc, qa, ta)",
                    "counter_lane cnt_A (clk, rst, en, qa, qb, qb, qa, ta)",
                )
            )
            (Path(d) / "c.v").write_text(v)
            script = script.replace(f"{T}/counter.v", "c.v")
        (Path(d) / "s.ys").write_text(script)
        subprocess.run(["yosys", "-q", "s.ys"], cwd=d, check=True)
        r = subprocess.run(
            [
                sys.executable,
                str(T.parent / "lanecheck.py"),
                "n.v",
                "--liberty",
                str(LIB),
                "--top",
                "counter",
                "--lane",
                "cnt_([ABC])",
                "--reset",
                "rst=1",
                "--attack",
            ],
            cwd=d,
            capture_output=True,
            text=True,
        )
    last = r.stdout.strip().splitlines()[-1] if r.stdout.strip() else r.stderr[-300:]
    ok = r.returncode == code and text in last
    bad += not ok
    print("PASS" if ok else "FAIL", name, "->", last, flush=True)
    if not ok:
        print(r.stdout[-1500:], r.stderr[-800:])
# name, options, what the answer has to say
TRAPS = [
    ("gated_clock", "--reset rst=1", "clock gating is not modelled"),
    ("falling_edge", "--reset rst=1", "BROKEN"),
    ("two_clocks", "--reset rst=1", "more than one clock"),
    ("both_edges_shared", "--reset rst=1 --attack", "share logic"),
    ("inout_pin", "--reset rst=1", "inout"),
    ("no_outputs", "", "no outputs"),
    ("no_reset", "--reset rst=1", "BROKEN"),
    ("unreachable", "--reset rst=1", "NOT PROVEN"),
    ("no_reset", "--reset rts=1", "expected INPUT"),
    ("no_reset", "--reset rst=2", "expected INPUT"),
    ("unvoted", "--reset rst=1 --assume ^tg$=1", "contradict"),
    ("unvoted", "--reset rst=1 --assume ^tg$=2", "0 or 1"),
    ("test_mode_inverted", "--reset rst=1 --assume ^test_on$=1", "NOT PROVEN"),
    ("one_critical_lane", "--reset rst=1 --only z", "the lanes are"),
    ("shared_register", "--reset rst=1 --attack", "share logic"),
    ("two_outputs", "--reset rst=1 --attack", "share logic"),
    ("shared_vote_vector", "--reset rst=1 --attack --must o[0],o[1]", "share logic"),
    ("shared_vote_vector", "--reset rst=1 --must oo", "no output called"),
    ("single_logic", "--reset rst=1 --attack", "share logic"),
    ("unequal_pair", "--reset rst=1 --attack", "share logic"),
    ("late_damage", "--reset rst=1 --attack", "share logic"),
    ("lane_clock2", "--reset rst=1 --attack", "BROKEN"),
    ("assume_qn", "--reset rst=1 --assume ^test_on$=1", "NOT PROVEN"),
    ("limit", "--reset rst=1 --attack --limit 1", "not proven"),
    ("async_pulse", "--reset rst_n=0 --attack", "NOT PROVEN"),
    ("given", "--reset rst=1 --assume ^test_on$=0", "NOT PROVEN"),
    ("short3", "--reset rst=1", "more than one driver"),
    ("cken", "--reset rst=1 --attack", "share logic"),
    ("reset_clock", "--reset rst=1", "that pin is the clock"),
    ("const_clock", "--reset rst=1", "its clock pin"),
]
HEALTHY = [
    ("both_edges", "--reset rst=1 --attack", "any single lane"),
    ("test_mode_inverted", "--reset rst=1 --assume ^test_on$=0", "any single lane"),
    ("one_critical_lane", "--reset rst=1 --only b", "the others were not checked"),
    ("assume_qn", "--reset rst=1 --assume ^test_on$=0", "any single lane"),
    ("assume_mate", "--assume ^ta$=0", "any single lane"),
]
for name, opt, text in TRAPS + HEALTHY:
    r = subprocess.run(
        [
            sys.executable,
            str(T.parent / "lanecheck.py"),
            str(T / f"traps/{name}.v"),
            "--liberty",
            str(LIB),
            "--liberty",
            str(T / "more.lib"),
            "--top",
            "t",
            *opt.split(),
        ],
        capture_output=True,
        text=True,
    )
    last = ((r.stdout if r.returncode == 0 or "VERDICT" in r.stdout else r.stderr).strip().splitlines() or ["-"])[-1]
    healthy = (name, opt, text) in HEALTHY
    ok = text in last and (r.returncode == 0) == healthy
    bad += not ok
    print("PASS" if ok else "FAIL", "healthy:" if healthy else "trap:", name, opt, "->", last[:130], flush=True)

# Distance between lanes: cells 17.48 microns apart, one above the other, in three grid rows
sys.path.insert(0, str(T.parent))
import lanecheck


class Two:
    cells, lane_of = {"x": 0, "y": 0}, {"x": "a", "y": "b"}


d, near = lanecheck.separation(Two, {"x": (0, 17.0, 1, 19.72), "y": (0, 37.2, 1, 39.92)})
ok = abs(d[0] - 17.48) < 1e-6 and near == {"x", "y"}
bad += not ok
print("PASS" if ok else "FAIL", "distance between two lanes ->", round(d[0], 2))
# Two repeaters take a register of lane C to the vote of lane A. Both are part of A, whatever the order of the netlist
text = """module t(input clk, input d, output o); wire qa, qb, qc, m1, m2, n;
 BUF r1(.A(qc), .Y(m1)); BUF r2(.A(m1), .Y(m2)); MAJ3 u_lane_a_v(.A(qa), .B(qb), .C(m2), .Y(n)); DFF u_lane_a_r(.CK(clk), .D(n), .Q(qa));
 DFF u_lane_b_r(.CK(clk), .D(d), .Q(qb)); DFF u_lane_c_r(.CK(clk), .D(d), .Q(qc)); MAJ3 v(.A(qa), .B(qb), .C(qc), .Y(o)); endmodule"""
with tempfile.TemporaryDirectory() as tmp:
    (Path(tmp) / "t.v").write_text(text)
    nl = lanecheck.Netlist([Path(tmp) / "t.v"], [LIB], "t", r"u_lane_([abc])", tmp)
ok = nl.lane("r1") == nl.lane("r2") == "a"
bad += not ok
print("PASS" if ok else "FAIL", "repeaters from lane C to lane A ->", nl.lane("r1"), nl.lane("r2"))
print(f"{len(CASES)} netlists, {len(TRAPS)} traps, {len(HEALTHY)} healthy circuits")
sys.exit(bool(bad))
