"""Watchdog checks: lint, comparison with a model, a flip in every register, and proofs.
    python watchdog/run_wdt.py [--mutants]         needs iverilog; with verilator, sby and yices it also runs lint and the proofs
"""
import re, shutil, subprocess, sys, tempfile
from pathlib import Path
W = Path(__file__).resolve().parent; COMMON = [W.parent / "rtl" / f for f in ("tmr_maj_v51.v", "clk_root_v53.v", "io_sync_v53.v")]   # voter, clock root, sampler
MUT = [("a voter reads the same lane twice", ".b(st_b), .c(st_c), .y(v)", ".b(st_a), .c(st_c), .y(v)", "part"),
       ("a lane uses its own count, not the voted one", "v_tmr + {9'd0, tick}", "tmr + {9'd0, tick}", "heal"),
       ("bites one tick early", "tick && (v_tmr >= limit)", "tick && (v_tmr >= limit - 10'd1)", "func"),
       ("reset of 7 ticks", "v_tmr >= 10'd7", "v_tmr >= 10'd6", "func"),
       ("cuts the power after one failed reset", "v_fails == 2'd3", "v_fails == 2'd1", "func"),
       ("never cuts the power", "v_fails == 2'd3", "1'b0", "func"),
       ("the first kick already clears the reset count", "good && (v_st == RUN) ? 2'd0", "good ? 2'd0", "func"),
       ("the reset count is never cleared", "good && (v_st == RUN) ? 2'd0 : v_fails", "v_fails", "func"),
       ("en releases the power cut", "(!en && !v_st[1])", "!en", "tb_wdt"),
       ("window mode ignores early kicks", "wire       early = win", "wire       early = 1'b0 && win", "tb_wdt"),
       ("a kick stuck at 1 counts", "kick && !v_kick", "kick", "tb_wdt"),
       ("pins without filter", "(v_h1 & v_h2) | (v_h2 & v_h3) | (v_h1 & v_h3)", "v_h1", "tb_wdt"),
       ("the sample is used before the lanes agree on it", "(v_h1 & v_h2) | (v_h2 & v_h3) | (v_h1 & v_h3)", "(v_s1 & v_h1) | (v_h1 & v_h2) | (v_s1 & v_h2)", "part"),
       ("a flip in the count gets through", ".a(st_a), .b(st_b), .c(st_c), .y(v)", ".a(st_a), .b(st_a), .c(st_a), .y(v)", "tb_seu_wdt")]
def sim(tb, rtl, *arg, extra=()):
    with tempfile.TemporaryDirectory() as d:
        subprocess.run(["iverilog", "-g2005", *extra, "-s", tb, "-o", f"{d}/t", *map(str, [*sorted(rtl.glob("*.v")), *COMMON]), str(W / f"sim/{tb}.v")], check=True)
        o = subprocess.run(["vvp", "-n", f"{d}/t", *arg], capture_output=True, text=True).stdout
    return "\nPASS" in o, next((l for l in o.splitlines() if "errors=" in l), "")
def formal(tarea, rtl):
    with tempfile.TemporaryDirectory() as d:
        for a, b in ((rtl, "rtl"), (W / "formal", "formal")): shutil.copytree(a, f"{d}/watchdog/{b}", ignore=shutil.ignore_patterns("fv_wdt_*"))
        (Path(d) / "rtl").mkdir()
        for f in COMMON: shutil.copy(f, f"{d}/rtl")
        r = subprocess.run(["sby", "-f", "fv_wdt.sby", tarea], cwd=f"{d}/watchdog/formal", capture_output=True, text=True)
    return r.returncode == 0, "no cycle limit" if tarea != "func_cover" else "the cases are reached"
malas = 0
def ver(n, r):
    global malas; malas += not r[0]; print(f"{'PASS' if r[0] else 'FAIL'}  {n}  {r[1]}", flush=True)
rtl = W / "rtl"
if shutil.which("verilator"):
    for t in (0, 1):
        r = subprocess.run(["verilator", "--lint-only", "-Wall", "-Wno-DECLFILENAME", f"-GTMR={t}", "--top-module", "wdt_top", *map(str, [*rtl.glob("*.v"), *COMMON])], capture_output=True, text=True)
        ver(f"lint TMR={t}", (r.returncode == 0, ""))
ver("against the model, TMR=1", sim("tb_wdt", rtl)); ver("against the model, TMR=0", sim("tb_wdt", rtl, "+seed=2", extra=("-DSIMPLE",)))
ver("a flip in each of the 156 registers, and faults in each of the 6 clocks", sim("tb_seu_wdt", rtl))
if shutil.which("sby"):
    for t, n in (("func", "what it does"), ("func_cover", "cases can be reached"), ("part", "a lane or a sampler lost"), ("heal", "healing")): ver(f"formal: {n}", formal(t, rtl))
if "--mutants" in sys.argv or "--mutantes" in sys.argv:
    for n, a, b, quien in MUT:
        with tempfile.TemporaryDirectory() as d:
            m = Path(d) / "rtl"; shutil.copytree(rtl, m); f = m / "wdt_lane.v"; s = f.read_text(encoding="utf-8"); assert s.count(a) == 1, (n, s.count(a))
            f.write_text(s.replace(a, b), encoding="utf-8"); r = sim(quien, m, "+n=300") if quien.startswith("tb") else formal(quien, m)
            ok = re.search(r"errors=0\b", r[1]) is not None if quien.startswith("tb") else r[0]
        ver(f"deliberate bug: {n}", (not ok, f"caught by {quien}" if not ok else "ESCAPED"))
print("ALL GOOD" if not malas else f"{malas} failures"); sys.exit(bool(malas))
