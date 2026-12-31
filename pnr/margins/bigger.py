#!/usr/bin/env python3
"""Which cells have to be bigger so that no wire of the finished layout is slow, without spending the hold margin. It makes the lists of ../local.

    python pnr/margins/bigger.py [--slew 0.65] [--hold 0.21] [--out FILE]                              bigger_v531.txt, from the layout of v5.3
    python pnr/margins/bigger.py --top radlink_soc_v54_top --netlist N --def D --cold 1.3 --out FILE   bigger_v54.txt, from the one that run_v54.py makes with '{"BIGGER": null}' '{}'

It changes cells on paper and measures again with the wires of the layout, corner by corner. Each round takes the next size of every cell that drives a
slow pin. The delay cells that protect the hold are part of the problem: they are weak, and some of them drive long wires. A bigger buffer in their place
would be faster and would spend the hold margin, so they become clkdlybuf4s18_2, which takes about the same time with 0.1 pF and has half the slew.

--slew is the limit with slow transistors, 1.60 V and 100 C. --cold is the one at -40 C, where the same cells are weaker. v5.4 asks for both. There, a small
buffer that takes hold margin away when it grows becomes a delay cell too, and any other change goes back one size at a time, and not all the way.

The tree of a sampler is shorter than the one of a lane, so its clock arrives earlier, and the paths from the samplers to the lanes have the least hold
margin of the chip. The first cell of those three trees becomes clkdlybuf4s50_2, which evens the arrival. In the end, the changes that leave some path with
less hold than --hold are undone. It never uses the cells that the PDK leaves out.

--trunk: v5.3.1 asks for the wire of the clock pin in met3 and up, which have a fifth of the resistance of met1 and met2, so it is measured like that. In the end
only half of it is there, see run_v531.py.
"""
import argparse
import collections
import fnmatch
import re
import sys
import tempfile
from pathlib import Path

from margins import COLD, CORNERS, HD, PDK, ROOT, SS, Chip

OUT = {"X", "Y", "Q", "Q_N", "HI", "LO", "COUT", "SUM"}
DELAY, LONG = "clkdlybuf4s18_2", "clkdlybuf4s50_2"
HOLD = [(x, w) for x, w in CORNERS if x != SS]


def weaker(spef, factor):
    """The same wires, with the resistance of the one of the clock pin multiplied by factor."""
    names, clock, inside, out = {}, False, False, []
    for line in spef.read_text().split("\n"):
        w = line.split()
        if len(w) == 2 and re.fullmatch(r"\*\d+", w[0]):
            names[w[0]] = w[1]
        elif line.startswith("*D_NET"):
            clock, inside = names.get(w[1], w[1]) == "clk", False
        elif line.startswith(("*RES", "*END")):
            inside = line.startswith("*RES")
        elif clock and inside and len(w) == 4:
            line = " ".join(w[:3] + [f"{float(w[3]) * factor:.6g}"])
        out.append(line)
    spef.write_text("\n".join(out))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--top", default="radlink_soc_v53_top")
    ap.add_argument("--slew", type=float, default=0.65)
    ap.add_argument("--cold", type=float)
    ap.add_argument("--hold", type=float, default=0.21)
    ap.add_argument("--trunk", type=float, default=0.2)
    ap.add_argument("--netlist", default=ROOT / "pnr/resultados/v5.3.nl.v.gz")
    ap.add_argument("--def", dest="layout", default=ROOT / "gds/radlink_v53.def.gz")
    ap.add_argument("--out", default=ROOT / "pnr/local/bigger_v531.txt")
    a = ap.parse_args()
    excluded = next(f for name in ("pnr_excluded", "drc_exclude") for f in PDK.glob(f"libs.tech/*lane/sky130_fd_sc_hd/{name}.cells"))        # the PDK changed the name
    never = [l.split("__")[1].strip() for l in excluded.read_text().split("\n") if "__" in l]
    cells = {c for c in re.findall(r'cell \("sky130_fd_sc_hd__([^"]+)"\)', (HD / f"lib/sky130_fd_sc_hd__{SS}.lib").read_text()) if not any(fnmatch.fnmatch(c, n) for n in never)}

    with tempfile.TemporaryDirectory() as work:
        chip = Chip(a.top, a.netlist, a.layout, work)
        for wires in ("min", "nom", "max"):
            weaker(chip.spef(wires), a.trunk)
        kind, driver, net = {}, {}, {}
        for m in re.finditer(r"\n\s*sky130_fd_sc_hd__(\S+)\s+(\\\S+ |\S+)\s*\((.*?)\);", chip.nl.read_text(), re.S):
            name = m[2].strip().lstrip("\\")
            kind[name] = m[1]
            for pin, wire in re.findall(r"\.(\w+)\s*\(\s*(.*?)\s*\)", m[3]):
                net[f"{name}/{pin}"] = wire = wire.lstrip("\\").strip()
                if pin in OUT:
                    driver[wire] = name
        limit = {SS: a.slew, **({COLD: a.cold} if a.cold else {})}
        first = {n for n in kind if re.search(r"u_smp_[abc]\.u_ck$", n)}
        change, fixed, before = {n: LONG for n in first}, set(first), collections.defaultdict(list)
        assert len(first) == 3

        def bigger(name):
            now = change.get(name, kind[name])
            if name.startswith("hold") and now not in (DELAY, "clkbuf_4"):
                return DELAY
            family, _, size = now.rpartition("_")
            return None if "dly" in now else next((f"{family}_{s}" for s in (2, 4, 6, 8, 12) if s > int(size) and f"{family}_{s}" in cells), None)

        def measure(corner, wires, body):
            swap = "".join("replace_cell [get_cells {%s}] sky130_fd_sc_hd__%s\n" % (re.sub(r"[][]", lambda m: "\\" + m[0], n), c) for n, c in change.items())
            return chip.sta(corner, chip.spef(wires), f'{swap}set_max_transition {limit.get(corner, a.slew)} [current_design]\nputs "== [worst_slack -max] [worst_slack -min]"\n{body}')

        def slow():
            """{driver: how many times over the limit its slowest pin is}"""
            worst = collections.defaultdict(float)
            for corner in limit:
                for w in (l.split() for l in measure(corner, "max", "report_check_types -max_slew -violators").split("\n") if "(VIOLATED)" in l):
                    wire = net.get(w[0], w[0])
                    worst[driver.get(wire, wire)] = max(worst[driver.get(wire, wire)], float(w[2]) / limit[corner])
            return worst

        def grow():
            for _ in range(9):
                worst = slow()
                print(f"{len(change)} changes: {len(worst)} slow nets, the worst {max(worst.values(), default=0):.2f} times the limit", flush=True)
                new = {n: c for n in worst if n in kind and n not in fixed and (c := bigger(n))}
                if not new:
                    return
                for n in new:
                    before[n].append(change.get(n))
                change.update(new)

        def keep_hold():
            for _ in range(20):
                guilty = set()
                for corner, wires in HOLD:
                    ask = f"report_checks -path_delay min -format full -slack_max {a.hold} -group_%s 600 -endpoint_%s 600"
                    o = measure(corner, wires, f"if {{[catch {{{ask % ('path_count', 'path_count')}}}]}} {{{ask % ('count', 'count')}}}")        # OpenSTA changed the names
                    for path in o.split("Startpoint:")[1:]:
                        guilty |= {m[1] for m in re.finditer(r"[v^] (\S+)/(\w+) \(", path.split("data arrival time")[0]) if m[2] in OUT and m[1] in change and m[1] not in first and "clk" not in m[1]}
                if not guilty:
                    return
                print(f"  {len(guilty)} changes take hold margin away", flush=True)
                for n in guilty:
                    fixed.add(n)
                    back = before[n].pop() if a.cold else None
                    if change[n] != DELAY and (n.startswith("hold") or a.cold and kind[n] == "clkbuf_1"):
                        change[n] = DELAY
                    elif back:
                        change[n] = back
                    else:
                        del change[n]

        for _ in range(2):
            grow()
            keep_hold()
        for n, x in sorted(slow().items(), key=lambda x: -x[1])[:12]:
            print(f"  still slow: {x:.2f} times the limit, {change.get(n, kind.get(n))} {n}{', not to be changed' if n in fixed else ''}")
        for corner, wires in CORNERS:
            s = re.search(r"== (\S+) (\S+)", measure(corner, wires, ""))
            print(f"{corner} {wires}: setup {float(s[1]):+.3f} hold {float(s[2]):+.3f}")
        Path(a.out).write_text("".join(f"{n} {c}\n" for n, c in sorted(change.items())))
        print(f"{len(change)} changes in {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
