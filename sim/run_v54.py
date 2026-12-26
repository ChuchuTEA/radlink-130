#!/usr/bin/env python3
"""Runs the tests of v5.4. From the root of the repository:

    python sim/run_v54.py              functional test, one hit in every flip-flop, a fault in the clock of every part, cosimulation
                                       against v5.3, and the receiver in Python
    python sim/run_v54.py --gates      the chip turned into gates, with each of its 20 parts lost, and the registers that need two cycles to settle (needs yices)
    python sim/run_v54.py --mutants    adds 48 faults on purpose, one at a time, and checks that some test or proof catches each one (needs sby)
It needs iverilog, vvp and yosys in the PATH (they come with OSS CAD Suite).
"""
import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "gen"))
from gates_v54 import gates  # noqa: E402
from gen_seu_v53 import FILES as F53  # noqa: E402
from gen_seu_v54 import FILES  # noqa: E402

V53 = [f for f in F53 if f not in FILES]      # v5.3, for the cosimulation
TOP, LANE, FIFO, MEM, IO = "radlink_soc_v54_top.v", "radlink_lane_v54.v", "fifo_ctrl_v54.v", "ecc_mem_v53.v", "io_sync_v54.v"
SPI, FRM = "spi_slave_v54.v", "asm_framer_v52.v"
FUN, SEU = "tb_radlink_soc_v54", "tb_seu_v54"
NEW = FUN + " +nuevo"                         # only what v5.4 adds
# (name, file, right text, text with the fault, who has to catch it)
MUTANTS = [
    ("a lane uses its own register without the vote", LANE, ".v_st(v_scr)", ".v_st(s_scr)", SEU),
    ("the same fault, by formal proof", LANE, ".v_st(v_scr)", ".v_st(s_scr)", "fv_cura_v54"),
    ("a signal between blocks goes without a vote", LANE, "= v_pipe[1] || v_scr[1]", "= s_pipe[1] || v_scr[1]", "fv_cura_v54"),
    ("the vote looks twice at the same lane", LANE, ".b(st_b), .c(st_c), .y(v)", ".b(st_a), .c(st_c), .y(v)", "gates:a"),
    ("a memory column obeys a single lane", MEM, ".b({q_b, d_b})", ".b({q_a, d_a})", "gates:a"),
    ("the three lanes hang from one clock buffer", TOP, ".clk(clk), .bist_here", ".clk(one), .bist_here", "gates:b"),
    ("the memory columns hang from one clock buffer", TOP, ") u_mem (\n        .clk(clk)", ") u_mem (\n        .clk(one)", "gates:col[3]"),
    ("the word is corrected before it is stored, as in v5.2", FIFO, "<= do_mem_pop ? rd_code", "<= do_mem_pop ? early", "gates:col[6]"),
    ("the scrubber repairs with a vote that is not there", FIFO, "wire [13:0] wrong   = (go ?", "wire [13:0] wrong   = {14{slot_ok && 1'b0}} | (s1_valid ?", "fv_cura_v54"),
    ("each lane counts what it heard, without storing it first", LANE, ".seu_in(v_mon[15])", ".seu_in((|dis_q) || ev_seu || pin_err)", "fv_parts_v54"),
    ("the memory is not cleared on reset", FIFO, "assign mem_clear = !rst_n;", "assign mem_clear = 1'b0;", FUN),
    ("the same fault, on the gates", FIFO, "assign mem_clear = !rst_n;", "assign mem_clear = 1'b0;", "gates:col[3]"),
    ("pins without filter", IO, "wire [4:0] f  = (v1 & v2) | (v2 & v3) | (v1 & v3);", "wire [4:0] f  = v1;", FUN),
    ("a pin enters a lane without a sampler", TOP, ".s1_a(s1_a), .s1_b(s1_b)", ".s1_a(pins), .s1_b(s1_b)", "cdc"),
    ("the scrubber writes the whole word", FIFO, "= {14{do_wr}} | v_s1_fix;", "= {14{do_wr || (|v_s1_fix)}};", "fv_fifo_v54"),
    ("a corrected error counts twice", FIFO, "!(do_mem_pop && (v_rd_ptr == v_scrub_ptr))", "1'b1", FUN),
    ("the ECC self-test spoils two bits", FIFO, "{10'd0, inject, 3'd0}", "{9'd0, inject, inject, 3'd0}", FUN),
    ("the mark of a damaged frame does not travel with the byte", FRM, "nxt_bad   <= data_bad;", "nxt_bad   <= 1'b0;", FUN),
    ("a frame is cut and nobody says so", FRM, "bad_frame <= v_nxt_bad || cut;", "bad_frame <= v_nxt_bad;", FUN),
    ("a damaged frame counts twice", LANE, "bad_any && (!v_mon[0] || new_pin)", "bad_any", FUN),
    ("nobody looks at tx_valid", LANE, "(v_mon[6] != v_mon[3]) || ", "", FUN),
    ("MBU counts in every round of the scrubber", LANE, ".mbu_in(ev_mbu)", ".mbu_in(ev_seen)", FUN),
    ("overflow without a warning", SPI, "ovf_flag <= 1'b1;", "ovf_flag <= v_ovf;", FUN),
    ("a dead cycle between bytes", FRM, "((v_state == S_IDLE) || ((v_state == S_DATA) && tick && dat_last))", "(v_state == S_IDLE)", FUN),
    ("a new frame on top of a CRC that is still waiting", SPI, "reject <= crc_busy;", "reject <= 1'b0;", FUN),
    ("tx_busy falls too early", LANE, " || f_nxt || bit_valid || conv_valid;", " || f_nxt;", FUN),
    # New in v5.4
    ("a pin has one register, as in v5.3", IO, "s1    <= s0;", "s1    <= pins;", "cdc"),
    ("a word is used as soon as it leaves the memory", FIFO, "assign ready = v_out_valid && !v_out_new;", "assign ready = v_out_valid;", "two:col[4]"),
    ("its errors are counted as soon as it leaves the memory", FIFO, "= v_out_seen && out_ded;", "= v_out_new && out_ded;", "two:col[4]"),
    ("the scrubber looks without waiting", FIFO, "SETTLE: begin\n                    s1_valid <= go;", "SETTLE: begin\n                    s1_ded   <= look_ded;\n                    s1_valid <= go;", "two:col[4]"),
    ("a repair goes before a new word", FIFO, "assign mem_waddr = do_wr ?", "assign mem_waddr = do_wr && !(|v_s1_fix) ?", "fv_fifo_v54"),
    ("nobody looks at the check bit of a command", SPI, "(^rx_byte) ? 7'd0 : rx_byte[6:0]", "rx_byte[6:0]", NEW),
    ("a closed frame takes more bytes", SPI, "reject   <= 1'b1;       // closed", "", NEW),
    ("after a reset there is a frame open", SPI, "            abort_flag <= 1'b0;\n            reject     <= 1'b1;", "            abort_flag <= 1'b0;\n            reject     <= 1'b0;", NEW),
    ("a sampler that stays quiet is not noticed", LANE, " || pin_err || odd_smp;", " || pin_err;", NEW),
    ("a sampler that reads a pin one cycle late is a false alarm", IO, "assign odd = v_st[16] && now_odd;", "assign odd = now_odd;", NEW),
    ("pins that change one after another are a false alarm", IO, "(|((s1_a ^ v_s1) | (s1_b ^ v_s1) | (s1_c ^ v_s1))) && (v_s1 == v1);", "|(((s1_a ^ v_s1) | (s1_b ^ v_s1) | (s1_c ^ v_s1)) & ~(v_s1 ^ v1));", NEW),
    ("the same fault, by formal proof", IO, "(|((s1_a ^ v_s1) | (s1_b ^ v_s1) | (s1_c ^ v_s1))) && (v_s1 == v1);", "|(((s1_a ^ v_s1) | (s1_b ^ v_s1) | (s1_c ^ v_s1)) & ~(v_s1 ^ v1));", "fv_odd_v54"),
    # These ten were found by an AI agent whose job was to break v5.4: no test noticed them
    ("a repair that a new word cancels is counted", FIFO, "slot_ok && !do_wr && !(do_mem_pop", "slot_ok && !(do_mem_pop", NEW),
    ("the same, if the new word comes while the scrubber looks", FIFO, "go && look_sec;", "look_sec;", NEW),
    ("the count of lost bytes turns around", SPI, "if (v_drop != 4'hF)\n                            drop_cnt <= v_drop + 4'd1;", "drop_cnt <= v_drop + 4'd1;", NEW),
    ("a frame whose first byte does not fit loses its sync word", SPI, "ovf_flag <= 1'b1;", "ovf_flag <= 1'b1; first_data <= 1'b0;", NEW),
    ("nobody says that the low byte of the CRC waits", SPI, "v_abort, crc_busy, v_drop}", "v_abort, v_crc_push[0], v_drop}", NEW),
    ("the ECC self-test waits for the next bytes", FIFO, "(v_mem_cnt != 5'd0) && (bist_inj_ecc", "(count != 5'd0) && (bist_inj_ecc", NEW),
    ("a word that is repaired at the exit is counted when it goes", FIFO, "(v_out_seen && out_sec)", "(do_rd && out_sec)", NEW),
    ("a word that cannot be repaired is counted when it goes", FIFO, "= v_out_seen && out_ded;", "= do_rd && out_ded;", NEW),
    ("a pin shows a word that has not settled", LANE, "busy_q, s_tel[5], s_tel[4]}", "busy_q, s_tel[5], s_tel[4] | (rd_bad && !ready)}", "two:col[4]"),
    ("the flag of a lane has one register, as in v5.3", IO, "dis_q <= dis_0;", "dis_q <= dis;", "two:a"),
]
# What some faults need besides the change
EXTRA = {
    "(one)": (TOP, "    wire [2:0]   dis, dis_q;", "    wire one; clk_root_v53 u_one (.a(clk), .y(one));\n    wire [2:0]   dis, dis_q;"),
    "early": (FIFO, "    // ---- Scrubber ----", "    wire [13:0] early; wire e1, e2; ecc_scrub_14_9_v5 u_early (.code_in(rd_code), .code_fixed(early), .sec_err(e1), .ded_err(e2));\n    // ---- Scrubber ----"),
}


def simulate(rtl: Path, tb: str, work: Path, *plus: str) -> str:
    tb, *more = tb.split()
    plus, out = (*more, *plus), work / f"{tb}.vvp"
    cmd = ["iverilog", "-g2005", "-s", tb, "-o", str(out)] + [str(rtl / f) for f in FILES + (V53 if "cosim" in tb else [])] + [f"sim/{tb}.v"]
    subprocess.run(cmd, cwd=ROOT, check=True, stderr=subprocess.DEVNULL)
    return subprocess.run(["vvp", str(out), *plus], cwd=ROOT, capture_output=True, text=True).stdout


def caught(rtl: Path, tb: str, work: Path) -> bool:
    if tb == "cdc" or tb.startswith("two"):       # it has to say FAIL: a program that stops halfway has caught nothing
        what = ["check_cdc_v54.py", rtl] if tb == "cdc" else ["two_cycles.py", "--rtl", rtl, "--only", tb.partition(":")[2]]
        return "-> FAIL" in subprocess.run([sys.executable, *map(str, [ROOT / "gen" / what[0], *what[1:]])], capture_output=True, text=True).stdout
    if tb.startswith("gates"):
        return not gates(rtl, tb.partition(":")[2], quiet=True)
    if tb.startswith("fv_"):
        shutil.rmtree(work / "formal", ignore_errors=True)
        (work / "formal").mkdir()
        for f in (ROOT / "formal").glob(f"{tb}.*"):
            shutil.copy(f, work / "formal")
        p = subprocess.run(["sby", "-f", f"{tb}.sby", "prove"], cwd=work / "formal", capture_output=True, text=True)
        return "Assert failed" in p.stdout or "DONE (FAIL" in p.stdout or "DONE (UNKNOWN" in p.stdout
    return not ok(simulate(rtl, tb, work, "+corta"))


def ok(log: str) -> bool:
    return "-> PASS" in log and "FALLA]" not in log and "FAIL]" not in log


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--gates", action="store_true")
    ap.add_argument("--mutants", action="store_true")
    a = ap.parse_args()
    subprocess.run([sys.executable, str(ROOT / "gen" / "gen_seu_v54.py"), "--check"], check=True)
    bad = 0
    with tempfile.TemporaryDirectory() as d:
        work = Path(d)
        if a.gates:
            bad += not gates()
            bad += subprocess.run([sys.executable, str(ROOT / "gen" / "two_cycles.py")]).returncode != 0
            for part in ("pins", "a", "col[4]"):                                        # the control: v5.3 has to fail in all three
                r = subprocess.run([sys.executable, str(ROOT / "gen" / "two_cycles.py"), "--top", "radlink_soc_v53_top", "--only", part], capture_output=True, text=True).stdout
                print(r, end="", flush=True)
                bad += "-> FAIL" not in r
        elif a.mutants:
            for name, f, good, broken, tb in MUTANTS:
                rtl = work / "rtl"
                shutil.rmtree(rtl, ignore_errors=True)
                shutil.copytree(ROOT / "rtl", rtl)
                for g, x, y in [(f, good, broken)] + [e for k, e in EXTRA.items() if k in broken]:
                    src = (rtl / g).read_text(encoding="utf-8")
                    assert x in src, f"the text to change is not there: {name}"
                    (rtl / g).write_text(src.replace(x, y), encoding="utf-8")
                hit = caught(rtl, tb, work)
                print(f"[{'caught' if hit else 'NOT CAUGHT'}] {name}  ({tb})", flush=True)
                bad += not hit
        else:
            for tb in (FUN, SEU, "tb_cosim_v54"):
                log = simulate(ROOT / "rtl", tb, work)
                print(log)
                bad += not ok(log)
            bad += subprocess.run([sys.executable, str(ROOT / "gen" / "check_cdc_v54.py")]).returncode != 0
            bad += subprocess.run([sys.executable, str(ROOT / "sim" / "receptor_ccsds.py"), str(ROOT / "sim" / "simbolos_v54.txt")]).returncode != 0
    print("RESULT:", "FAIL" if bad else "PASS")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
