"""Does lanecheck say the right thing? Four netlists of the same counter, one healthy and three that lost the protection; two of an
error-correcting code, one of them safe only if nothing glitches; and a folder of traps: circuits that an earlier version approved by mistake.
    python tools/tests/test_lanecheck.py            needs yosys and yices (or bitwuzla / z3)"""

import json, re, subprocess, sys, tempfile
from pathlib import Path

T = Path(__file__).resolve().parent
LIB = T / "mini.lib"
END = f"dfflibmap -liberty {LIB}\nabc -liberty {LIB}\nopt_clean\n"
KEEP = f"read_verilog {T}/counter.v\nhierarchy -top counter\nsynth -top counter\n{END}write_verilog -noattr n.v\n"
SHARE = f"read_verilog {T}/counter.v\nhierarchy -top counter\nproc\nopt_expr\nsimplemap */t:$dff\nrename -wire */t:$_DFF_P_\n%s\nflatten\nsynth -top counter -flatten\n{END}write_verilog -noattr n.v\n"
MAJ = f"{T}/maj_map.v"
ECC = f"read_liberty -lib {LIB}\nread_verilog {T}/ecc.v\nchparam -set FIRST %d ecc\nsynth -top ecc\ntechmap -map {MAJ}\n{END}write_verilog -noattr n.v\n"
CNT, COL = ["--top", "counter", "--lane", "cnt_([ABC])"], ["--top", "ecc", "--part", r"^g\[(\d)\]\.m\b"]
CASES = [
    ("lanes kept apart", KEEP, None, CNT, 0, "with any value at any time"),
    ("one voter reads the same copy twice", KEEP, True, CNT, 1, "BROKEN"),
    ("synthesis merged the copies", SHARE % "", None, CNT, 1, "NOT PROVEN"),
    ("registers kept, logic merged", SHARE % "setattr -set keep 1 */t:$_DFF_P_", None, CNT, 1, "share logic"),
    (
        "code word stored, voted and then corrected",
        ECC % 0,
        None,
        COL,
        0,
        "any single part can be lost, with any value at any time",
    ),
    ("code word corrected and then stored", ECC % 1, None, COL, 1, "GLITCH"),
]
bad = 0
for name, script, mutate, options, code, text in CASES:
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
                *options,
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
    ("test_mode_inverted", "--reset rst=1 --assume ^test_on$=1", "BROKEN"),
    ("one_critical_lane", "--reset rst=1 --only z", "the parts are"),
    ("shared_register", "--reset rst=1 --attack", "share logic"),
    ("two_outputs", "--reset rst=1 --attack", "share logic"),
    ("shared_vote_vector", "--reset rst=1 --attack --must o[0],o[1]", "share logic"),
    ("shared_vote_vector", "--reset rst=1 --must oo", "no output called"),
    ("single_logic", "--reset rst=1 --attack", "share logic"),
    ("unequal_pair", "--reset rst=1 --attack", "share logic"),
    ("late_damage", "--reset rst=1 --attack", "share logic"),
    ("lane_clock2", "--reset rst=1 --attack", "BROKEN"),
    ("assume_qn", "--reset rst=1 --assume ^test_on$=1", "BROKEN"),
    ("limit", "--reset rst=1 --attack --limit 1", "not proven"),
    ("async_pulse", "--reset rst_n=0 --attack", "NOT PROVEN"),
    ("given", "--reset rst=1 --assume ^test_on$=0", "BROKEN"),
    ("short3", "--reset rst=1", "more than one driver"),
    ("cken", "--reset rst=1 --attack", "share logic"),
    ("reset_clock", "--reset rst=1", "that pin is the clock"),
    ("const_clock", "--reset rst=1", "its clock pin"),
    ("mux_voter", "--reset rst=1", "GLITCH"),
    ("shared_clock", "--reset rst=1 --attack", "share the clock: a wrong edge in one buffer"),
    ("ck_vec", "--reset rst=1 --attack", "share the clock"),
    ("ck_out", "--reset rst=1 --attack", "share the clock"),
    ("ck_async", "--reset rst=1 --attack", "share the clock"),
    ("ck_skip", "--reset rst=1 --attack", "It may do harm in 1: kb"),
    ("must_upto", "--reset rst=1 --must o[0]", "BROKEN"),
    ("must_offset", "--reset rst=1 --must o[5]", "BROKEN"),
    ("must_offset", "--reset rst=1 --must o[0]", "no output called"),
    ("assume_upto", "--reset rst=1 --assume ^mode\\[1\\]$=0", "BROKEN"),
    ("assume_pin", "--reset rst=1 --assume u_test=0", "BROKEN"),
    ("assume_dead_end", "--reset rst=1 --assume ^hi$=0", "NOTHING PROVED"),
    ("part_typo", "--reset rst=1 --part gen_(cols\\[\\d+\\])", "no cell has a name"),
    ("part_typo", "--reset rst=1 --part gen_(col\\[\\d+\\])", "BROKEN"),
    ("both_tags", "--reset rst=1 --part gen_(col\\[\\d+\\])", "in more than one part"),
    ("inout_cell", "--reset rst=1", "inout"),
    ("tristate", "--reset rst=1", "cannot be read"),
    ("const_short", "--reset rst=1", "more than one driver"),
    ("at_async", "--reset rst=1 --attack", "share logic"),
    ("flat_merged", "--reset rst=1 --lane st_([abc])", "MERGED"),
    ("set_wins", "--reset rst=1", "BROKEN"),
    ("set_reset_unsaid", "--reset rst=1", "does not say what it holds"),
    ("set_reset_equal", "--reset rst=1", "its two outputs are equal"),
    ("pulse_in_reset", "--reset rst=1", "NOT PROVEN"),
    ("alarm", "--reset rst=1 --must o --may-differ ^fa$", "2 more can differ: u_lane_b_f, u_lane_c_f"),
]
HEALTHY = [
    ("both_edges", "--reset rst=1 --attack", "any single lane"),
    ("test_mode_inverted", "--reset rst=1 --assume ^test_on$=0", "any single lane"),
    ("one_critical_lane", "--reset rst=1 --only b", "The others were not checked"),
    ("assume_qn", "--reset rst=1 --assume ^test_on$=0", "any single lane"),
    ("assume_mate", "--assume ^ta$=0", "any single lane"),
    ("inverted_copy", "--reset rst=1 --attack", "any single lane"),
    ("own_clocks", "--reset rst=1 --attack", "at any time, clock included"),
    ("must_offset", "--reset rst=1 --must o[4]", "any single lane"),
    ("settling", "--reset rst=1 --only a", "1 pins may flicker"),
    ("settling", "--reset rst=1 --only a", "it supposes that those registers settle"),
    ("alarm", "--reset rst=1 --must o", "it holds even if those registers never settle"),
    ("undecided_start", "--reset rst=1 --part u_(smp_[123]) --must o --only a", "it supposes that those registers settle"),
    ("alarm", "--reset rst=1 --must o --may-differ ^f[abc]$", "besides the ones of --may-differ: none"),
    ("dead_at_reset", "--reset rst=1", "once a healthy reset is over"),
    ("ck_other", "--reset rst=1 --must o", "of a, also feeds b"),
    ("flat", "--reset rst=1 --lane st_([abc])", "even if it was dead when the power came on"),
    ("pulse_dead_at_reset", "--reset rst=1", "once a healthy reset is over"),
    ("two_pulses", "--reset rst=1", "recovery: not checked"),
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
    ok = text in r.stdout + r.stderr and (r.returncode == 0) == healthy
    bad += not ok
    print("PASS" if ok else "FAIL", "healthy:" if healthy else "trap:", name, opt, "->", last[:130], flush=True)

# Distance between lanes: cells 17.48 microns apart, one above the other, in three grid rows
sys.path.insert(0, str(T.parent))
import lanecheck


class Two:
    cells, lane_of, inst, diodes = {"x": 0, "y": 0}, {"x": "a", "y": "b"}, {}, {}


d, near, _ = lanecheck.separation(Two, {"x": (0, 17.0, 1, 19.72), "y": (0, 37.2, 1, 39.92)})
ok = abs(d[0] - 17.48) < 1e-6 and near == {"x": "y", "y": "x"}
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
# Antenna diodes next to a vote of lane A. d1 and d2 hang from the wires of B and C, which the output reads too: a particle there reaches two lanes. d3, from a wire that only A
# hears. d4 is next to B, which drives it. d5, on a pin, moves no part
text = """module t(input clk, input d, output o); wire qa, qb, qc, n, m, x; ANT d1(.A(qb)); ANT d2(.A(qc)); ANT d3(.A(x)); ANT d4(.A(qb)); ANT d5(.A(d));
 MAJ3 u_lane_a_v(.A(qa), .B(qb), .C(qc), .Y(n)); AND2 u_lane_a_g(.A(n), .B(x), .Y(m)); DFF u_lane_a_r(.CK(clk), .D(m), .Q(qa)); BUF u_lane_b_x(.A(d), .Y(x));
 DFF u_lane_b_r(.CK(clk), .D(d), .Q(qb)); DFF u_lane_c_r(.CK(clk), .D(d), .Q(qc)); MAJ3 v(.A(qa), .B(qb), .C(qc), .Y(o)); endmodule"""
with tempfile.TemporaryDirectory() as tmp:
    (Path(tmp) / "t.v").write_text(text)
    nl = lanecheck.Netlist([Path(tmp) / "t.v"], [LIB], "t", r"u_lane_([abc])", tmp)
where = {"u_lane_a_v": 0, "u_lane_a_g": 4, "u_lane_a_r": 8, "d1": 3, "d2": 12, "d3": 16, "d5": 17, "u_lane_b_r": 100, "u_lane_b_x": 110, "d4": 101, "u_lane_c_r": 200}
box = {n: (x, 0, x + 1, 2.72) for n, x in where.items()}
_, near, inside = lanecheck.separation(nl, box)
ok = sorted(nl.shared_wires()) == ["qb", "qc"] and not near and set(inside) == {"d1", "d2"}
bad += not ok
print("PASS" if ok else "FAIL", "antenna diodes of a lane inside another one ->", nl.shared_wires(), inside)
print(f"{len(CASES)} netlists, {len(TRAPS)} traps, {len(HEALTHY)} healthy circuits")
sys.exit(bool(bad))
