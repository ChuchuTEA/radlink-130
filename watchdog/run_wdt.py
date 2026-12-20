"""Pruebas del watchdog: lint, contra un modelo, golpes en cada registro y demostraciones.
    python watchdog/run_wdt.py [--mutantes]        necesita iverilog; con verilator, sby y yices hace ademas lint y formal
"""
import re, shutil, subprocess, sys, tempfile
from pathlib import Path
W = Path(__file__).resolve().parent; MAJ = W.parent / "rtl/tmr_maj_v51.v"
MUT = [("el voto mira dos veces la misma rama", ".b(st_b), .c(st_c), .y(v)", ".b(st_a), .c(st_c), .y(v)", "rama"),
       ("una rama usa su cuenta sin votar", "v_tmr + {9'd0, tick}", "tmr + {9'd0, tick}", "cura"),
       ("muerde un tic antes", "tick && (v_tmr >= limit)", "tick && (v_tmr >= limit - 10'd1)", "func"),
       ("reinicio de 7 tics", "v_tmr >= 10'd7", "v_tmr >= 10'd6", "func"),
       ("corta la alimentacion al segundo reinicio", "v_fails == 2'd3", "v_fails == 2'd1", "func"),
       ("no corta nunca", "v_fails == 2'd3", "1'b0", "func"),
       ("el primer aviso ya borra la cuenta de reinicios", "good && (v_st == RUN) ? 2'd0", "good ? 2'd0", "func"),
       ("la cuenta de reinicios no se borra nunca", "good && (v_st == RUN) ? 2'd0 : v_fails", "v_fails", "func"),
       ("bajar en suelta el corte", "(!en && !v_st[1])", "!en", "tb_wdt"),
       ("la ventana no mira los avisos tempranos", "wire       early = win", "wire       early = 1'b0 && win", "tb_wdt"),
       ("un aviso trabado en 1 cuenta como aviso", "kick && !v_kick", "kick", "tb_wdt"),
       ("pines sin filtrar", "(v_s2 & v_h1) | (v_h1 & v_h2) | (v_s2 & v_h2)", "v_s2", "tb_wdt"),
       ("un golpe en la cuenta pasa", ".a(st_a), .b(st_b), .c(st_c), .y(v)", ".a(st_a), .b(st_a), .c(st_a), .y(v)", "tb_seu_wdt")]
def sim(tb, rtl, *arg, extra=()):
    with tempfile.TemporaryDirectory() as d:
        subprocess.run(["iverilog", "-g2005", *extra, "-s", tb, "-o", f"{d}/t", *map(str, sorted(rtl.glob("*.v"))), str(MAJ), str(W / f"sim/{tb}.v")], check=True)
        o = subprocess.run(["vvp", "-n", f"{d}/t", *arg], capture_output=True, text=True).stdout
    return "\nPASS" in o, next((l for l in o.splitlines() if "errores=" in l), "")
def formal(tarea, rtl):
    with tempfile.TemporaryDirectory() as d:
        for a, b in ((rtl, "rtl"), (W / "formal", "formal")): shutil.copytree(a, f"{d}/watchdog/{b}", ignore=shutil.ignore_patterns("fv_wdt_*"))
        (Path(d) / "rtl").mkdir(); shutil.copy(MAJ, f"{d}/rtl")
        r = subprocess.run(["sby", "-f", "fv_wdt.sby", tarea], cwd=f"{d}/watchdog/formal", capture_output=True, text=True)
    return r.returncode == 0, "sin limite de ciclos" if tarea != "func_cover" else "los casos se alcanzan"
malas = 0
def ver(n, r):
    global malas; malas += not r[0]; print(f"{'PASS' if r[0] else 'FAIL'}  {n}  {r[1]}", flush=True)
rtl = W / "rtl"
if shutil.which("verilator"):
    for t in (0, 1):
        r = subprocess.run(["verilator", "--lint-only", "-Wall", "-Wno-DECLFILENAME", f"-GTMR={t}", "--top-module", "wdt_top", *map(str, rtl.glob("*.v")), str(MAJ)], capture_output=True, text=True)
        ver(f"lint TMR={t}", (r.returncode == 0, ""))
ver("contra el modelo, TMR=1", sim("tb_wdt", rtl)); ver("contra el modelo, TMR=0", sim("tb_wdt", rtl, "+seed=2", extra=("-DSIMPLE",)))
ver("golpes en los 153 registros", sim("tb_seu_wdt", rtl))
if shutil.which("sby"):
    for t, n in (("func", "que hace"), ("func_cover", "casos alcanzables"), ("rama", "una rama perdida"), ("cura", "autocuracion")): ver(f"formal: {n}", formal(t, rtl))
if "--mutantes" in sys.argv:
    for n, a, b, quien in MUT:
        with tempfile.TemporaryDirectory() as d:
            m = Path(d) / "rtl"; shutil.copytree(rtl, m); f = m / "wdt_lane.v"; s = f.read_text(encoding="utf-8"); assert s.count(a) == 1, (n, s.count(a))
            f.write_text(s.replace(a, b), encoding="utf-8"); r = sim(quien, m, "+n=300") if quien.startswith("tb") else formal(quien, m)
            ok = re.search(r"errores=0\b", r[1]) is not None if quien.startswith("tb") else r[0]
        ver(f"error a proposito: {n}", (not ok, f"detectado por {quien}" if not ok else "SE ESCAPO"))
print("TODO BIEN" if not malas else f"{malas} fallas"); sys.exit(bool(malas))
