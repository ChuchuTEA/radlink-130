#!/usr/bin/env python3
"""v5.4: checks that each asynchronous pin of the chip reaches only the first register of the three samplers, and that each of these reaches only the second one,
with no logic in between: it has a whole cycle to settle before anybody looks at it.
    python gen/check_cdc_v54.py [rtl_folder]"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "gen"))
from gen_seu_v54 import FILES, TOP  # noqa: E402

PINS = ["rst_n", "tx_en", "spi_cs_n", "spi_sck", "spi_mosi"]


def check(rtl: Path) -> bool:
    with tempfile.TemporaryDirectory() as d:
        out = Path(d) / "n.json"
        subprocess.run(["yosys", "-q", "-p", f"read_verilog {' '.join((rtl / f).as_posix() for f in FILES)}; hierarchy -top {TOP}; proc; memory -nomap; "
                        f"setattr -mod -unset keep_hierarchy *; setattr -unset keep_hierarchy */c:*; flatten; opt_clean; splitnets -ports; write_json {out.as_posix()}"], check=True)
        chip = next(v for k, v in json.loads(out.read_text())["modules"].items() if TOP in k)
    name = {}
    for n, net in chip["netnames"].items():
        for b in net["bits"]:
            name.setdefault(b, set()).add(n.split("[")[0])
    register = lambda b: next((n for n in sorted(name.get(b, ())) if n.split(".")[-1] in ("s0", "s1", "dis_0", "dis_q")), "?")

    def readers(bit):
        """[(name of the register that stores it, its output)], or the kind of cell if it is not a register"""
        for c in chip["cells"].values():
            for port, bits in c["connections"].items():
                if c["port_directions"].get(port) == "input" and bit in bits:
                    q = c["connections"]["Q"][bits.index(bit)] if "dff" in c["type"] and port == "D" else None
                    yield (register(q), q) if q is not None else (c["type"], None)

    good = True
    for pin in PINS:
        first = list(readers(chip["ports"][pin]["bits"][0]))
        second = [list(readers(q)) for _, q in first if q is not None]
        ok = sorted(n for n, _ in first) == [f"{s}.s0" for s in ("gen_tmr.u_smp_b", "gen_tmr.u_smp_c", "u_smp_a")] and all(
            [n for n, _ in s] == [f.replace(".s0", ".s1")] for (f, _), s in zip(first, second))
        good &= ok
        print(f"[{'PASS' if ok else 'FAIL'}] {pin:9s} -> {', '.join(n for n, _ in first)} -> {', '.join(n for s in second for n, _ in s)}")
    return good


if __name__ == "__main__":
    ok = check(Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "rtl")
    print("Asynchronous pins ->", "PASS" if ok else "FAIL")
    raise SystemExit(not ok)
