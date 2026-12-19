#!/usr/bin/env python3
"""Corre las pruebas de la v5.2. Uso, desde la raiz del repo:

    python sim/run_v52.py              pruebas funcionales + un golpe en cada flip-flop + receptor en Python
    python sim/run_v52.py --mutantes   mete a proposito 23 fallas, una por vez, y comprueba
                                       que alguna prueba o demostracion las detecte (necesita sby)
Necesita iverilog, vvp y yosys en el PATH (vienen con OSS CAD Suite).
"""
import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "gen"))
from gen_seu_v52 import FILES  # noqa: E402

from gen_seu_v51 import FILES as F51  # noqa: E402

V51 = [f for f in F51 if f not in FILES]      # la v5.1, para la cosimulacion

# (nombre, archivo, texto correcto, texto con la falla, banco o prueba formal que la tiene que detectar)
FUN, SEU, RAMA, CURA = "tb_radlink_soc_v52", "tb_seu_v52", "fv_rama_v52", "fv_cura_v52"
MUTANTES = [
    ("una rama usa su propio registro sin votar", "radlink_lane_v52.v", ".v_st(v_scr)", ".v_st(s_scr)", SEU),
    ("el mismo error, por demostracion formal", "radlink_lane_v52.v", ".v_st(v_scr)", ".v_st(s_scr)", CURA),
    ("una senal entre bloques sale sin votar", "radlink_lane_v52.v", "= v_pipe[1] || v_scr[1]", "= s_pipe[1] || v_scr[1]", CURA),
    ("el voto mira dos veces la misma rama", "radlink_lane_v52.v", ".b(st_b), .c(st_c), .y(v)", ".b(st_a), .c(st_c), .y(v)", RAMA),
    ("la memoria obedece a una sola rama", "ecc_mem_v52.v", ".b({q_b, d_b})", ".b({q_a, d_a})", "fv_rama_v52:columna"),
    ("pines sin filtrar", "io_sync_v52.v", "wire [4:0] f = ", "wire [4:0] f = v_s2; wire [4:0] f_no = ", FUN),
    ("pin sin sincronizar", "io_sync_v52.v", "s2    <= s1;", "s2    <= pins;", "cdc"),
    ("el scrubber repone la palabra sin corregir", "fifo_ctrl_v52.v", "slot_valid ? sc_fix : 14'd0", "slot_valid ? scrub_code : 14'd0", "fv_fifo_v52"),
    ("un error corregido cuenta dos veces", "fifo_ctrl_v52.v", "!(do_mem_pop && (v_rd_ptr == v_s1_addr))", "1'b1", FUN),
    ("BIST de ECC escribe sobre una palabra ya danada", "fifo_ctrl_v52.v", "{10'd0, bist_req, 3'd0}", "{9'd0, bist_req, bist_req, 3'd0}", FUN),
    ("la marca de trama danada no viaja con el byte", "asm_framer_v52.v", "nxt_bad   <= data_bad;", "nxt_bad   <= 1'b0;", FUN),
    ("trama cortada sin marcar", "asm_framer_v52.v", "bad_frame <= v_nxt_bad || cut;", "bad_frame <= v_nxt_bad;", FUN),
    ("una trama danada cuenta dos veces", "radlink_lane_v52.v", "bad_any && (!v_mon[0] || new_pin)", "bad_any", FUN),
    ("la marca de trama danada no se borra", "radlink_lane_v52.v", "(v_mon[0] && !new_pin)", "v_mon[0]", FUN),
    ("el aviso de trama cae en la siguiente", "radlink_lane_v52.v", "new_pin = v_mon[14]", "new_pin = v_mon[11]", FUN),
    ("no se mira tx_valid", "radlink_lane_v52.v", "(v_mon[6] != v_mon[3]) || ", "", FUN),
    ("pulso en un pin de salida sin aviso", "radlink_lane_v52.v", "pin_err = (v_mon[6] != v_mon[3])", "pin_err = 1'b0; wire nada = (v_mon[6] != v_mon[3])", FUN),
    ("MBU cuenta en cada vuelta del scrubber", "radlink_lane_v52.v", ".mbu_in(ev_mbu)", ".mbu_in(ev_seen)", FUN),
    # Los de la v5.1 que siguen teniendo sentido
    ("CRC valido en trama cortada", "spi_slave_v52.v", "crc_valid <= 1'b1;\n                        wr_data", "crc_valid <= tx_accept;\n                        wr_data", FUN),
    ("desborde sin aviso", "spi_slave_v52.v", "ovf_flag <= 1'b1;", "ovf_flag <= v_ovf;", FUN),
    ("ciclo muerto entre bytes", "asm_framer_v52.v", "((v_state == S_IDLE) || ((v_state == S_DATA) && tick && dat_last))", "(v_state == S_IDLE)", FUN),
    ("trama nueva sobre un CRC pendiente", "spi_slave_v52.v", "reject <= crc_busy;", "reject <= 1'b0;", FUN),
    ("tx_busy baja antes de tiempo", "radlink_lane_v52.v", " || bit_valid || conv_valid || v_cnv[2];", ";", FUN),
]


def simulate(rtl: Path, tb: str, work: Path, *plus: str) -> str:
    out = work / f"{tb}.vvp"
    cmd = ["iverilog", "-g2005", "-s", tb, "-o", str(out)] + [str(rtl / f) for f in FILES + (V51 if "cosim" in tb else [])] + [f"sim/{tb}.v"]
    subprocess.run(cmd, cwd=ROOT, check=True, stderr=subprocess.DEVNULL)
    return subprocess.run(["vvp", str(out), *plus], cwd=ROOT, capture_output=True, text=True).stdout


def detect(rtl: Path, tb: str, work: Path) -> bool:
    if tb == "cdc":
        return subprocess.run([sys.executable, str(ROOT / "gen" / "check_cdc_v52.py"), str(rtl)],
                              capture_output=True).returncode != 0
    if tb.startswith("fv_"):
        suite, _, tarea = tb.partition(":")
        shutil.rmtree(work / "formal", ignore_errors=True)
        (work / "formal").mkdir()
        for f in (ROOT / "formal").glob(f"{suite}.*"):
            shutil.copy(f, work / "formal")
        p = subprocess.run(["sby", "-f", f"{suite}.sby", tarea or {"fv_rama_v52": "rama"}.get(suite, "prove")],
                           cwd=work / "formal", capture_output=True, text=True)
        return "Assert failed" in p.stdout or "DONE (FAIL" in p.stdout or "DONE (UNKNOWN" in p.stdout
    return not ok(simulate(rtl, tb, work, "+corta"))


def ok(log: str) -> bool:
    return "-> PASS" in log and "FALLA]" not in log


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--mutantes", action="store_true")
    a = ap.parse_args()
    subprocess.run([sys.executable, str(ROOT / "gen" / "gen_seu_v52.py")], check=True)
    bad = 0
    with tempfile.TemporaryDirectory() as d:
        work = Path(d)
        if not a.mutantes:
            for tb in ("tb_radlink_soc_v52", "tb_seu_v52", "tb_cosim_v52"):
                log = simulate(ROOT / "rtl", tb, work)
                print(log)
                bad += not ok(log)
            bad += subprocess.run([sys.executable, str(ROOT / "gen" / "check_cdc_v52.py")]).returncode != 0
            bad += subprocess.run([sys.executable, str(ROOT / "sim" / "receptor_ccsds.py"), str(ROOT / "sim" / "simbolos_v52.txt")]).returncode != 0
        else:
            for name, f, good, broken, tb in MUTANTES:
                rtl = work / "rtl"
                shutil.rmtree(rtl, ignore_errors=True)
                shutil.copytree(ROOT / "rtl", rtl)
                src = (rtl / f).read_text(encoding="utf-8")
                assert src.count(good) >= 1, f"no encuentro el texto a cambiar: {name}"
                (rtl / f).write_text(src.replace(good, broken), encoding="utf-8")
                hit = detect(rtl, tb, work)
                print(f"[{'detectada' if hit else 'NO DETECTADA'}] {name}  ({tb})", flush=True)
                bad += not hit
    print("RESULTADO:", "FALLA" if bad else "PASS")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
