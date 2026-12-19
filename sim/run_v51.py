#!/usr/bin/env python3
"""Corre las pruebas de la v5.1. Uso, desde la raiz del repo:

    python sim/run_v51.py              pruebas funcionales + un golpe en cada flip-flop + receptor en Python
    python sim/run_v51.py --mutantes   vuelve a meter a proposito cada falla de la v5.0 y comprueba
                                       que alguna prueba la detecte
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
from gen_seu_v51 import FILES  # noqa: E402

# (nombre, archivo, texto correcto, texto con la falla, banco que la tiene que detectar)
MUTANTES = [
    ("1 SEU falso por SPI", "spi_slave_v51_tmr.v",
     ".a(sync_a), .b(sync_b), .c(sync_c), .y({cs_high, sck_s, mosi_s})",
     ".a(sync_2), .b(sync_2), .c(sync_2), .y({cs_high, sck_s, mosi_s})", "tb_radlink_soc_v51"),
    ("2 data_out sin curar", "scrambler_v51_tmr.v",
     "(data_in ^ lfsr_cur[7]) : v_st[0]", "(data_in ^ lfsr_cur[7]) : data_out", "tb_seu_v51"),
    ("2 c1_out sin curar", "conv_encoder_v51_tmr.v",
     "sr[5]) : v_st[1]", "sr[5]) : c1_out", "tb_seu_v51"),
    ("2 bit_out sin curar", "asm_framer_v51_tmr.v",
     "bit_out       <= v_bit_out;", "bit_out       <= bit_out;", "tb_seu_v51"),
    ("3 desborde sin aviso", "spi_slave_v51_tmr.v",
     "ovf_flag <= 1'b1;", "ovf_flag <= v_ovf;", "tb_radlink_soc_v51"),
    ("3 CRC valido en trama cortada", "spi_slave_v51_tmr.v",
     "crc_valid <= 1'b1;\n                        wr_data", "crc_valid <= tx_accept;\n                        wr_data", "tb_radlink_soc_v51"),
    ("4 ciclo muerto entre bytes", "asm_framer_v51_tmr.v",
     "((v_state == S_IDLE) || ((v_state == S_DATA) && tick && dat_last))", "(v_state == S_IDLE)", "tb_radlink_soc_v51"),
    ("5 MBU cuenta en cada vuelta", "frame_fifo_ecc_v51.v",
     "assign mbu_detected = out_ded;", "assign mbu_detected = mbu_seen;", "tb_radlink_soc_v51"),
    ("6 tx_en sin sincronizar", "io_sync_v51.v",
     ".a(en_a), .b(en_b), .c(en_c), .y(tx_en_sync)", ".a(tx_en), .b(tx_en), .c(tx_en), .y(tx_en_sync)", "cdc"),
    # Encontradas por la revision independiente de la v5.1
    ("7 reset con desfase entre ramas", "io_sync_v51.v",
     "rst_q    <= rst_v;", "rst_q    <= rst_sync[0];", "tb_radlink_soc_v51"),
    ("8 trama nueva sobre un CRC pendiente", "spi_slave_v51_tmr.v",
     "reject <= crc_busy;", "reject <= 1'b0;", "tb_radlink_soc_v51"),
    ("9 se olvida la marca de comienzo", "spi_slave_v51_tmr.v",
     "                in_data    <= 1'b0;\n                cmd_reg    <= 8'd0;",
     "                in_data    <= 1'b0;\n                first_data <= 1'b0;\n                cmd_reg    <= 8'd0;", "tb_radlink_soc_v51"),
    ("10 tx_busy baja antes de tiempo", "radlink_top_v51.v",
     "framer_busy | asm_bit_valid | conv_vin | tx_valid", "framer_busy", "tb_radlink_soc_v51"),
]


def simulate(rtl: Path, tb: str, work: Path) -> str:
    out = work / f"{tb}.vvp"
    cmd = ["iverilog", "-g2005", "-s", tb, "-o", str(out)] + [str(rtl / f) for f in FILES] + [f"sim/{tb}.v"]
    subprocess.run(cmd, cwd=ROOT, check=True, stderr=subprocess.DEVNULL)
    return subprocess.run(["vvp", str(out)], cwd=ROOT, capture_output=True, text=True).stdout


def detect(rtl: Path, tb: str, work: Path) -> bool:
    if tb == "cdc":
        return subprocess.run([sys.executable, str(ROOT / "gen" / "check_cdc_v51.py"), str(rtl)],
                              capture_output=True).returncode != 0
    return not ok(simulate(rtl, tb, work))


def ok(log: str) -> bool:
    return "-> PASS" in log and "FALLA]" not in log


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--mutantes", action="store_true")
    a = ap.parse_args()
    subprocess.run([sys.executable, str(ROOT / "gen" / "gen_seu_v51.py")], check=True)
    bad = 0
    with tempfile.TemporaryDirectory() as d:
        work = Path(d)
        if not a.mutantes:
            for tb in ("tb_radlink_soc_v51", "tb_seu_v51"):
                log = simulate(ROOT / "rtl", tb, work)
                print(log)
                bad += not ok(log)
            bad += subprocess.run([sys.executable, str(ROOT / "gen" / "check_cdc_v51.py")]).returncode != 0
            bad += subprocess.run([sys.executable, str(ROOT / "sim" / "receptor_ccsds.py"), str(ROOT / "sim" / "simbolos_v51.txt")]).returncode != 0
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
