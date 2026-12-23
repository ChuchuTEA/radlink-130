#!/usr/bin/env python3
"""Seven chips that other people designed, triplicated and published, checked on the gates that they published.

    python examples/published/published.py                 all of them: what lanecheck says, and one wrong bit in the Verilog and in the gates
    python examples/published/published.py fault_detector  a single one

In CHIPS, synthesis merged copies that the Verilog has. In INTACT the copies are there. It needs yosys, yices and iverilog. No PDK: the functions of
the cells are in lib/."""
import contextlib
import gzip
import io
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "tools"))
import lanecheck  # noqa: E402

CHIPS = {
    "tmr_secded_alu": dict(
        name="TMR + SECDED ALU", who="M V Amarnath, M S Bhatt, P S Challa, Prajwal B K, Shylashree N (RV College of Engineering)", run="Tiny Tapeout SKY 26e",
        repo="https://github.com/RVCE-ECE/ttsky_tmr_secded_alu", commit="540d0a04",
        netlist="https://github.com/TinyTapeout/tinytapeout-sky-26e/blob/1816fd0156413e1be7092f6015c6816a485aa2a0/projects/tt_um_tmr_secded_alu/tt_um_tmr_secded_alu.v",
        lib="sky130", top="tt_um_tmr_secded_alu", lane=r"alu([012])_", options=["--reset", "rst_n=0"], copies="the ALU"),
    "spi_voter": dict(
        name="TMR SPI voter", who="Jean-Christian de Rivaz", run="Tiny Tapeout IHP 26a", repo="https://github.com/jcdr/trmspi1", commit="3f1194bc",
        netlist="https://github.com/TinyTapeout/tinytapeout-ihp-26a/blob/e487f6be831aa2b1c80ae5f4b192f09f833de0e2/projects/tt_um_tmr_voter/tt_um_tmr_voter.v",
        lib="sg13g2", top="tt_um_tmr_voter", lane=r"spi([012])\.", options=["--reset", "rst_n=0"], hit="spi0.previous_voted_r[3]", copies="the last vote, one for each lane",
        registers=r"spi\d\.previous_voted_r", expected=24),
    "fault_detector": dict(
        name="Mechanical fault detector", who="Kishor R and team B22", run="SSCS Chipathon 2026, GF180MCU",
        repo="https://github.com/Kishor5115/Space-Grade-Mechanical-Fault-Detector", commit="dba0102c",
        netlist="https://github.com/Kishor5115/Space-Grade-Mechanical-Fault-Detector/blob/dba0102cabe037fd5097ad25634e3548359b9bd3/ip/top/top.pnl.v",
        lib="gf180mcu", top="top", lane=r"(?:\.(?:c[012]|th|ps|cnt|state|ms)|^rst_s)_([abc])", options=["--reset", "sys_rst_n=0"], hit="rst_s_a[1]",
        copies="settings, state machines, reset", registers=r"(?:\.(?:c[012]|th|ps|cnt|state|ms)|^rst_s)_[abc]", expected=381),
    "space_controller": dict(
        name="Space Controller", who="I. Rodriguez-Ferrandez, A. Jover-Alvarez, L. Kosmidis (UPC, BSC), D. Steenari (ESA)", run="Open MPW-4, SKY130",
        repo="https://github.com/jaquerinte/space_controller", commit="60631e41",
        netlist="https://github.com/jaquerinte/space_controller/blob/60631e41acc119ee43802be1fd05534b17fd4541/verilog/gl/user_proj_example.v",
        lib="sky130", top="user_proj_example", lane=r"control_module_inst_([123])",
        options=["--must", "io_out,io_oeb,la_data_out,irq", "--tie", "la_oenb[64]=1", "--tie", "la_oenb[65]=1"], copies="the whole core",
        hit="main_module.control_module_inst_1.status_sender_data_inst.uart_inst.uart_rx_inst.rxd_reg", registers=r"control_module_inst_[123]\.", expected=1101),
    "sun_tracker": dict(
        name="Sun tracker", who="B. Hecker, C. Wegener, P. Linke, S. Neumeier (Hochschule München)", run="Design Your Chip 2026, IHP SG13G2",
        repo="https://github.com/hm-aemy/My-First-Chip-DYC26", commit="c657070d",
        netlist="https://github.com/hm-aemy/My-First-Chip-DYC26/blob/c657070d4b0a4bac6eb63d7c5628f8c9ee54f1fa/chips/08-radiation-hardening/design_data_chip/ip/final/nl/top.nl.v",
        lib="sg13g2", top="top", lane=r"u_calc([012])", options=["--reset", "rst_n_PAD=0"], copies="the calculator", registers=r"omega(?:Psi|Theta)\[", expected=96),
}
INTACT = {
    "space_brain": dict(
        name="Space Brain", who="Space Brain contributors", run="Tiny Tapeout SKY 26e", repo="https://github.com/llt3055/tt-space-brain", commit="a7baf27a",
        netlist="https://github.com/TinyTapeout/tinytapeout-sky-26e/blob/1816fd0156413e1be7092f6015c6816a485aa2a0/projects/tt_um_space_brain/tt_um_space_brain.v",
        lib="sky130", top="tt_um_space_brain", lane=r"u_(?:core|capture)_([abc])",
        options=["--reset", "rst_n=0", "--tie", "uio_in[7]=0", "--must", "uo_out[0],uo_out[3]", "--attack"]),
    "tinytmr": dict(
        name="TinyTMR", who="Jeff Dickson", run="Tiny Tapeout SKY 26d", repo="https://github.com/jeffadickson/TinyTMR-Tapeout", commit="69d27501",
        netlist="https://github.com/TinyTapeout/tinytapeout-sky-26d/blob/57973ffa6a7f8994a59ea16d51649592c32da5b1/projects/tt_um_jeffadickson_tinytmr/tt_um_jeffadickson_tinytmr.v",
        lib="sky130", top="tt_um_jeffadickson_tinytmr", lane=r"(?:replica_|u_control_)([abc])",  # its switches that inject faults, off
        options=["--reset", "rst_n=0", "--attack", *(x for i, v in enumerate("11000", 2) for x in ("--tie", f"uio_in[{i}]={v}"))]),
}
POWER = r"\.(?:VPWR|VGND|VPB|VNB|VDD|VSS|VNW|VPW)\s*\([^()]*\)\s*,?\s*"


def published(chip):
    """The netlist as it was published. In the sun tracker, the bidirectional pads are only used in one direction."""
    text = gzip.decompress((HERE / chip / "netlist.v.gz").read_bytes()).decode()
    return re.sub(r"(?m)^ inout ", " input ", text) if chip == "sun_tracker" else text


def registers(chip):
    """(flip-flops that the Verilog triplicates, the ones that are left in the gates)."""
    c = CHIPS[chip]
    if "registers" not in c:
        return None
    q = re.findall(r"\b\w*df\w+\s+(?:\\\S+ |\w+)\s*\([^;]*?\.QN?\s*\(\\?([^\s()]+)", published(chip))
    return c["expected"], len({x for x in q if re.search(c["registers"], x)})


def alone(chip, r):
    """How many of the registers that the Verilog triplicates have no copy, out of what check() returns. A lane may have others that differ on purpose, such as a seed."""
    return sum(bool(re.search(CHIPS[chip]["registers"], n)) for n in r["registers_without_copies"])


def check(chip, quiet=True):
    """What lanecheck says of the published gates. Returns its JSON."""
    c = {**CHIPS, **INTACT}[chip]
    with tempfile.TemporaryDirectory() as d:
        (Path(d) / "n.v").write_text(published(chip))
        with contextlib.redirect_stdout(io.StringIO()) as text:
            lanecheck.main([f"{d}/n.v", "--liberty", str(HERE / f"lib/{c['lib']}.lib"), "--top", c["top"], "--lane", c["lane"], *c["options"], "--json", f"{d}/r.json"])
        if not quiet:
            print("\n".join(l for l in text.getvalue().splitlines() if "WARNING" in l or " lost: " in l or "VERDICT" in l))
        return json.loads((Path(d) / "r.json").read_text())


def one_wrong_bit(chip, gates):
    """The same fault in the authors' Verilog and in the gates, in Icarus Verilog. Returns what the bench says."""
    c = CHIPS[chip]
    with tempfile.TemporaryDirectory() as d:
        d, flags = Path(d), []
        if gates:
            text = re.sub(POWER, "", published(chip)).replace(",)", ")")
            text = re.sub(r",(\s*\))", r"\1", text)
            (d / "n.v").write_text(text)
            subprocess.run(["yosys", "-q", "-p", f"read_liberty -ignore_miss_func -ignore_miss_dir {HERE}/lib/{c['lib']}.lib; write_verilog -noattr {d}/cells.v"], check=True, capture_output=True)
            cells = re.sub(r"\bIQ1\b", "IQ", (d / "cells.v").read_text())  # the state of every flip-flop, with a single name. It wakes up at 0
            cells = cells.replace("  reg IQ;\n", "  reg IQ = 1'b0;\n")
            (d / "cells.v").write_text(cells)
            there = set(re.findall(r"(?m)^module (\w+)", cells))
            used = set(re.findall(r"(?m)^\s*(\w+)\s+(?:\\\S+ |\w+)\s*\(", text)) - there - {"module"}
            (d / "fill.v").write_text("".join(f"module {x}; endmodule\n" for x in used))
            if "hit" in c:
                ff = re.search(r"\w*df\w+\s+(\\\S+ |\w+)\s*\([^;]*?\.QN?\s*\(\\?" + re.escape(c["hit"]) + r"\s*\)", text)[1]
                flags = [f"-DFF={ff}"]
            files, flags = [d / "n.v", d / "cells.v", d / "fill.v"], [*flags, "-DGATES"]
        else:
            files = sorted(f for f in (HERE / chip / "rtl").iterdir() if (chip, f.name) != ("sun_tracker", "top.sv"))  # top.sv is only the pads
            if chip in ("spi_voter", "space_controller"):  # Icarus is stricter about the order of the declarations. Yosys reads them and writes the same thing
                read = f"read_verilog -sv -DMPRJ_IO_PADS=38 {' '.join(map(str, files))}; hierarchy -top {c['top']}; proc; opt_clean; memory; setundef -init -zero"
                subprocess.run(["yosys", "-q", "-p", f"{read}; write_verilog -noattr {d}/rtl.v"], check=True, capture_output=True)
                files = [d / "rtl.v"]
        subprocess.run(["iverilog", "-g2012", "-s", "tb", "-o", str(d / "t"), *flags, str(HERE / chip / "bench.v"), *map(str, files)], check=True, stderr=subprocess.DEVNULL)
        return subprocess.run(["vvp", "-n", str(d / "t")], capture_output=True, text=True).stdout.strip()


def main(names):
    bad = 0
    for chip in names or [*CHIPS, *INTACT]:
        c = {**CHIPS, **INTACT}[chip]
        print(f"\n== {c['name']}. {c['who']}. {c['run']}\n{c['repo']}")
        if chip in INTACT:
            r = check(chip, quiet=False)
            bad += not all(p["verdict"] == "PASS" for p in r["parts"])
            continue
        if n := registers(chip):
            print(f"triplicated registers: {n[0]} in the Verilog, {n[1]} in the gates")
        try:
            check(chip, quiet=False)
        except SystemExit as e:
            print("lanecheck:", e)
        a, b = one_wrong_bit(chip, False), one_wrong_bit(chip, True)
        print(f"one wrong bit, in the Verilog: {a}\none wrong bit, in the gates:   {b}", flush=True)
        bad += not (a.startswith("harmless") and b.startswith("HARM"))
    print("\nAs expected" if not bad else f"\n{bad} chips did not behave as expected")
    return bad


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
