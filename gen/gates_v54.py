#!/usr/bin/env python3
"""v5.4 turned into gates, and each of its 20 parts lost one at a time. It needs Yosys and yices, and no PDK: the cells are the
ones of tools/tests/mini.lib. The same check on the finished layout, with SKY130 cells, is in pnr/resultados.

    python gen/gates_v54.py                 the 20 parts, about two minutes
    python gen/gates_v54.py --only col[3]   a single one
"""
import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "gen"))
from gen_seu_v54 import FILES, TOP  # noqa: E402

LIB = ROOT / "tools" / "tests" / "mini.lib"
MAP = """module maj3_v51 (input a, input b, input c, output y); MAJ3 _TECHMAP_REPLACE_ (.A(a), .B(b), .C(c), .Y(y)); endmodule
module clk_root_v53 (input a, output y); BUF _TECHMAP_REPLACE_ (.A(a), .Y(y)); endmodule
"""
# The options of lanecheck for this chip. The self-test commands, 0x0C and 0x0D, are left out: they inject faults on purpose
PARTS = ["--part", r"u_(smp_[abc])\b", "--part", r"gen_(col\[\d+\])"]
SELF_TEST = ["--assume", r"u_local_vote\.gen_bit\[(80|166|167)\]\.u_maj\.[ABC]=0"]
# When a part is lost, which registers of the others can differ? Those that sample a column of the memory, the counts of hits and of words repaired, with their flags, the one
# that watches the samplers, and the byte that answers by SPI, which may be showing them. The numbers are bits of the state of a lane (rtl/radlink_lane_v54.v). Nothing else can:
# neither the count of damaged frames, nor the CRC, nor the other flags
BITS = [*range(85, 113), *range(116, 130), *range(190, 197), 243, *range(250, 258), *range(266, 274)]
MAY_DIFFER = ["--may-differ", rf"st_[abc]\[({'|'.join(map(str, BITS))})\]$|\bpad_(out|[abc])\[6\]$|\bdis_[q0]\b|\bseu_(q|reg)$|\bscrub_q$|\bs1_(val|sec)$|\bodd_q$"]
OPTIONS = ["--top", TOP, "--reset", "rst_n=0", *PARTS, *SELF_TEST, *MAY_DIFFER, "--must", "tx_valid,tx_c1,tx_c2,tx_busy,mbu_detected"]


def synth(rtl, work):
    """The Verilog turned into gates of mini.lib."""
    d = Path(work)
    (d / "map.v").write_text(MAP)
    (d / "s.ys").write_text(
        f"read_liberty -lib {LIB}\nread_verilog {' '.join(str(Path(rtl) / f) for f in FILES)}\nsynth -top {TOP}\ntechmap -map map.v\n"
        f"dfflibmap -liberty {LIB}\nabc -liberty {LIB}\nopt_clean\nwrite_verilog -noattr gates.v\n")
    subprocess.run(["yosys", "-q", "s.ys"], cwd=d, check=True, stderr=subprocess.DEVNULL)
    return (d / "gates.v").read_text()


def gates(rtl=ROOT / "rtl", only=None, quiet=False):
    """True if every part can be lost, with any value at any time and since the power comes on, no output pin flickers meanwhile, and every clock cell feeds its own part only."""
    with tempfile.TemporaryDirectory() as d:
        d = Path(d)
        (d / "n.v").write_text(synth(rtl, d))
        r = subprocess.run([sys.executable, str(ROOT / "tools" / "lanecheck.py"), "n.v", "--liberty", str(LIB), *OPTIONS, "--json", "r.json",
                            *(["--only", only] if only else [])], cwd=d, capture_output=True, text=True)
        if not quiet:
            print("\n".join(l for l in r.stdout.splitlines() if " lost: " in l or not l.startswith(("  never", "  change", "  can ", "  registers", "  recovery"))))
            print(r.stderr, end="")
        if not (d / "r.json").exists():
            return False
        j = json.loads((d / "r.json").read_text())
    clock = j["clock_cells_in_no_part"] == 0 and not j["clock_cells_that_feed_other_parts"]
    return j["verdict"] == "PASS" and clock and len(j["parts"]) == (1 if only else 20) and all(
        p["dead_since_power_on"] and not p["others_that_differ"] and not p["may_flicker"] for p in j["parts"])


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only")
    ok = gates(only=ap.parse_args().only)
    print("Gates ->", "PASS" if ok else "FAIL")
    raise SystemExit(not ok)
