#!/usr/bin/env python3
"""lanecheck: can this gate-level netlist lose one whole part, at any time, clock included?

Takes the netlist that synthesis or place-and-route wrote (not the RTL), and the Liberty file of the cells. A part is a
TMR lane (--lane) or any other piece that is meant to fail alone (--part), such as one column of an ECC memory. For each
part X it compares two copies of the circuit. In the second one the outputs of all the cells of X are "moving": any value,
at any time, glitches included, forever. That covers its gates, its registers and its clock tree at once. Then it asks
whether an output, or a register of another part, can ever notice.

  1. copies   are the lanes there? Synthesis removes what is repeated, and what it leaves of a copy may be only its names.
  2. healthy  the states that the healthy chip can be in, as a linear space over GF(2): copies that agree, words of an
              error-correcting code, registers that never move. Found automatically from reset, and proved by induction.
  3. loss     from any of those states, losing X never changes an output. Proved by induction too, so there is no limit of
              cycles: assume that every register outside X keeps its value, and drop the ones the solver refutes until
              what is left proves itself (Houdini). A gate counts as good only if its healthy inputs are enough to
              hold its output still (three-valued logic), so the result holds for any delay.
              What fails is tried again with a weaker fault, one wrong value per cycle: if that passes, only a glitch
              can do harm. And it is looked for in simulation from reset: "broken" if seen, "not proven" if not.
  4. power-on the same with X already failing when the power comes on: is there a healthy chip that leaves the reset with the
              same values in the other parts?
  5. heal     if a lane stops failing with garbage in all its registers, how many cycles until it agrees again
  6. shared   which cells belong to no part, clock tree included. They are outside the claim, and are listed. With --attack
              it also looks for the ones that can do harm on their own, with a pulse or a wrong clock edge.

    python lanecheck.py chip.nl.v --liberty cells.lib --top chip --reset rst_n=0 --lane 'u_lane_([abc])' --attack

Needs yosys and one of yices-smt2 / bitwuzla / z3. It refuses netlists it cannot model: more than one clock, clock
gating, latches, inout or tri-state pins, floating nets. Both edges of the same clock are fine. Limits: the input pins
hold the same value for everybody at each clock edge (between two edges they can move, and an asynchronous set or reset
sees it), the healthy part of the chip meets its timing, a healthy register that samples a moving signal settles to 0
or 1 before the next edge (it says for which parts this one is not needed), and each cell is built like its function in
the Liberty file (a voter written there as three ANDs and an OR holds its output with two equal inputs).
"""

import argparse, gzip, hashlib, heapq, json, random, re, shutil, subprocess, sys, tempfile, time
from collections import Counter, defaultdict
from functools import reduce
from itertools import combinations
from pathlib import Path


def content(file):
    """The bytes of a file, which may be compressed."""
    b = Path(file).read_bytes()
    return gzip.decompress(b) if str(file).endswith(".gz") else b


def bit_name(name, wire, i):
    """name[7], with the number that the Verilog gives to that bit. The declaration can be [7:0], but also [0:7] or [31:2]."""
    w = len(wire["bits"])
    return name if w == 1 else f"{name}[{wire.get('offset', 0) + (w - 1 - i if wire.get('upto') else i)}]"


# Old versions of Yosys read a flip-flop with set and reset as if reset always won. This cell tells which kind of Yosys this is.
PROBE = """library (probe) { cell (lanecheck_probe) { ff (IQ, IQN) { clocked_on : "CK"; next_state : "D"; clear : "R"; preset : "S"; clear_preset_var1 : "H";
 clear_preset_var2 : "L"; } pin (CK) { direction : input; } pin (D) { direction : input; } pin (R) { direction : input; } pin (S) { direction : input; }
 pin (Q) { direction : output; function : "IQ"; } } }"""


class Netlist:
    def __init__(self, files, liberty, top, lane, work, shared=None, parts=(), tie=()):
        self.work, self.top, self.liberty = Path(work), top, [str(Path(l).resolve()) for l in liberty]
        self.lib = "".join(f"read_liberty -overwrite -ignore_miss_func -ignore_miss_dir {l}\n" for l in self.liberty)
        flat = f"hierarchy -top {top}\nsetattr -mod -unset keep_hierarchy *\nsetattr -unset keep_hierarchy */c:*\nflatten\nwrite_json top.json\n"
        (self.work / "probe.lib").write_text(PROBE)
        self.yosys(
            "load",
            self.lib.replace("read_liberty", "read_liberty -lib")
            + "".join(f"read_verilog {Path(f).resolve()}\n" for f in files)
            + flat
            + f"design -reset\n{self.lib}read_liberty probe.lib\nopt_merge -share_all\nwrite_json lib.json\n",
        )
        lib = json.loads((self.work / "lib.json").read_text())["modules"]
        top_m = json.loads((self.work / "top.json").read_text())["modules"][top]
        self.ports = top_m["ports"]
        self.nets = defaultdict(list)  # every name of each net
        for n, v in top_m["netnames"].items():
            for i, b in enumerate(v["bits"]):
                self.nets[b].append(bit_name(n, v, i))
        self.pins = {bit_name(p, d, i): (p, i) for p, d in self.ports.items() for i in range(len(d["bits"]))}
        seq = {
            n for n, m in lib.items() if any(re.search(r"FF|LATCH|dff|latch", c["type"]) for c in m["cells"].values())
        }
        power = {p for l in self.liberty for p in re.findall(r'\bpg_pin\s*\(\s*"?(\w+)', Path(l).read_text())}
        self.cells = {}  # name -> (type, {pin: bit}, {output pins})
        for n, c in top_m["cells"].items():
            if c["type"] not in lib and not any(b for p, b in c["connections"].items() if p not in power):
                continue  # fill and tap cells
            if c["type"] not in lib:
                raise SystemExit(
                    f"cell type {c['type']} ({n}) is not in the Liberty file, or has no function there (clock gates and macros are not modelled)"
                )
            d = {p: lib[c["type"]]["ports"][p]["direction"] for p in c["connections"] if p in lib[c["type"]]["ports"]}
            con = {p: b[0] for p, b in c["connections"].items() if b and p in d}
            if "inout" in {d[p] for p in con}:
                raise SystemExit(f"{n} ({c['type']}) has an inout pin: not modelled")
            if con:
                self.cells[n] = (c["type"], con, {p for p in con if d[p] == "output"})
        no_output = {t for t in {c[0] for c in self.cells.values()} if all(p["direction"] != "output" for p in lib[t]["ports"].values())}
        self.diodes = {n: b for n, (t, con, out) in self.cells.items() if t in no_output for b in con.values()}  # antenna diodes
        self.cells = {n: c for n, c in self.cells.items() if c[2]}  # fill, tap and antenna cells drive nothing
        off, cell = set(), None  # an old Yosys reads a cell that can let go of its output as if it could not
        for l in self.liberty:
            for m in re.finditer(r'\bcell\s*\(\s*"?([^"\s)]+)|\bthree_state\b', Path(l).read_text()):
                cell = m[1] or cell
                off.update([cell] * (not m[1]))
        if bad := [n for n, c in self.cells.items() if c[0] in off]:
            raise SystemExit(f"cell type {self.cells[bad[0]][0]} ({short(bad, 3)}): its output can be switched off, so it cannot be read as a gate")
        self.seq = seq
        self.tag, self.keep_shared = re.compile(lane), re.compile(shared) if shared else None
        self.part_tags = [re.compile(p) for p in parts]
        self.lib_json, self.path = lib, {}
        self.names_from_nets()
        self.prog = {t: self.gates(t) for t in {c[0] for c in self.cells.values()}}
        self.hold(tie)
        self.assign_lanes()
        self.sane()
        self.sort()
        self.quick = [n for n in self.ff if self.prog[self.cells[n][0]]["ff"]["async"]]  # their set or reset does not wait for the clock

    def names_from_nets(self):
        """A flat netlist is full of cells called _1234_, a name that synthesis made up. If the net that such a cell drives does carry the name
        of a part, and of one only, the cell takes the name of the net."""
        self.inst, new = {}, {}  # new name -> instance
        for n, c in self.cells.items():
            if re.fullmatch(r"_\d+_|\$.*", n):
                of = {x: s for p in c[2] for x in self.nets.get(c[1][p], ()) if (s := self.says(x))}
                if len(set.union(set(), *of.values())) == 1:
                    x = next(iter(of))
                    while x in new or x in self.cells:
                        x += "~"
                    self.inst[x], n = n, x
            new[n] = c
        self.cells = new
        self.ff = [n for n, c in new.items() if c[0] in self.seq]
        self.ffs = set(self.ff)

    def says(self, name):
        """The parts that a name speaks of: a lane, another part, or more than one."""
        lane, others = self.tag.search(name), (x.search(name) for x in self.part_tags)
        return ({lane[1]} if lane else set()) | {"".join(g for g in m.groups() if g) or m[0] for m in others if m}

    def pins_of(self, x):
        """[(port, position)] of a port, or of one of its bits."""
        return (
            [(x, i) for i in range(len(self.ports[x]["bits"]))]
            if x in self.ports
            else [self.pins[x]] if x in self.pins else []
        )

    def pin_name(self, o):
        return bit_name(o[0], self.ports[o[0]], o[1])

    def held(self, text):
        """ "rst_n=0" -> (net, 0): an input of one bit, or one bit of an input."""
        x, _, val = text.rpartition("=")
        o = self.pins_of(x)
        if len(o) != 1 or val not in ("0", "1") or self.ports[o[0][0]]["direction"] != "input":
            raise SystemExit(f"{text}: expected INPUT=0, INPUT=1 or INPUT[3]=0")
        return self.ports[o[0][0]]["bits"][o[0][1]], int(val)

    def yosys(self, name, script):
        (self.work / f"{name}.ys").write_text(script)
        r = subprocess.run(["yosys", "-q", f"{name}.ys"], cwd=self.work, capture_output=True, text=True)
        if r.returncode:
            raise SystemExit(r.stdout[-2000:] + r.stderr[-2000:])

    def hold(self, tie):
        """Input pins that keep a value all along, and what follows from it through the gates. An open clock gate becomes a buffer."""
        still, use = {}, defaultdict(list)
        for x in tie:
            b, v = self.held(x)
            still[b] = str(v)
        for n, (t, con, out) in self.cells.items():
            for p, b in con.items():
                if p not in out and n not in self.ffs:
                    use[b].append(n)
        todo = list(still)
        while todo:
            for n in use[todo.pop()]:
                con, g = self.cells[n][1], Aig()
                o = self.cell(g, n, lambda b: int(still.get(b, b)) if still.get(b, b) in ("0", "1") else g.var())[0]
                new = {con[p]: str(x) for p, x in o.items() if x < 2 and con[p] not in still}
                still.update(new)
                todo += new
        self.cells = {
            n: (t, {p: b if p in out else still.get(b, b) for p, b in con.items()}, out)
            for n, (t, con, out) in self.cells.items()
        }

    def through(self, n):
        """(input net, inverted?) if the cell is a buffer or an inverter, or acts as one because its other inputs are constant. Else None."""
        if n not in self.path:
            t, con, out = self.cells[n]
            self.path[n] = None
            if len(out) == 1 and n not in self.ffs:
                g, var = Aig(), {}
                y = self.cell(g, n, lambda b: int(b) if b in ("0", "1") else var.setdefault(b, g.var()))[0]
                net = {x >> 1: b for b, x in var.items()}
                if len(y) == 1 and (y := y.popitem()[1]) >> 1 in net:
                    self.path[n] = net[y >> 1], bool(y & 1)
        return self.path[n]

    def sane(self):
        """What the model takes for granted: one clock pin, no clock gating, no latches, no inout, no floating nets."""
        inp = {b for p in self.ports.values() if p["direction"] == "input" for b in p["bits"]}
        edges = defaultdict(set)
        for p, d in self.ports.items():
            if d["direction"] == "inout" and any(b in self.drv or b in self.use for b in d["bits"]):
                raise SystemExit(f"port {p} is inout: not modelled")
        bad = sorted(
            self.nets.get(b, [str(b)])[0] for b in self.use if isinstance(b, int) and b not in self.drv and b not in inp
        )
        bad += [
            f"{p}[{j}]"
            for p, d in self.ports.items()
            if d["direction"] == "output"
            for j, b in enumerate(d["bits"])
            if b not in self.drv and b not in inp and b not in ("0", "1")
        ]
        if bad:
            raise SystemExit(f"nets without a driver: {short(bad)}")
        self.clocked_by, self.clock_nets = (
            defaultdict(set),
            set(),
        )  # lanes whose cells are in the clock path of each register
        for n in self.ff:
            t, con, out = self.cells[n]
            m = self.lib_json[t]
            for c in m["cells"].values():
                k = re.match(r"\$_(?:S?DFFE?|DFFSRE?|ALDFFE?)_([PN])", c["type"])
                if not k:
                    if re.search("FF|LATCH", c["type"]):
                        raise SystemExit(f"{n} ({t}) is a latch: not modelled")
                    continue
                q, inv = c["connections"]["C"][0], k[1] == "N"
                port = {d["bits"][0]: p for p, d in m["ports"].items() if d["direction"] == "input"}
                while q not in port:  # "!CKN" in the Liberty file is an inverter inside the cell
                    d = next(
                        (d for d in m["cells"].values() if d["type"] == "$_NOT_" and d["connections"]["Y"][0] == q),
                        None,
                    )
                    if not d:
                        raise SystemExit(f"{n} ({t}): the clock is computed inside the cell")
                    q, inv = d["connections"]["A"][0], not inv
                b = con.get(port[q])
                if not isinstance(b, int):
                    raise SystemExit(f"{n} ({t}): its clock pin is not connected or is a constant")
                self.clock_nets.add(b)
                while b in self.drv:
                    w = self.drv[b]
                    h = self.through(w)
                    if self.lane(w):
                        self.clocked_by[n].add(self.lane(w))
                    if h is None:
                        raise SystemExit(
                            f"{n} is clocked by {w} ({self.cells[w][0]}), which is not a buffer: clock gating is not modelled"
                        )
                    b, inv = h[0], inv ^ h[1]
                edges[b, inv].add(n)
        if any(b not in inp for b, i in edges):
            raise SystemExit("the clock does not come from an input pin")
        self.clock_pin = {b for b, i in edges}
        if len({b for b, i in edges}) > 1:
            raise SystemExit(
                "registers use more than one clock: "
                + "; ".join(
                    f"{self.nets[b][0]} {'falling' if i else 'rising'}: {short(sorted(v), 2)}"
                    for (b, i), v in edges.items()
                )
            )
        self.edge_of = (
            {n: int(i) for (b, i), v in edges.items() for n in v} if len(edges) > 1 else {}
        )  # 0 rising, 1 falling
        self.phases = 2 if self.edge_of else 1

    def lane(self, n):
        return self.lane_of.get(n)

    def twins(self):
        """Groups the copies of each register: same name once the lane is blanked. Generate blocks may add a prefix to some
        lanes only (gen_tmr.u_lane_b), so what is left over is matched again by the part of the name after the lane."""

        regs = [n for n in self.ff if self.tag.search(n)]
        found, self.alone = {}, []
        for blank in (lambda n, m: n[: m.start(1)] + "*" + n[m.end(1) :], lambda n, m: "*" + n[m.end(1) :]):
            same = defaultdict(list)
            for n in regs:
                same[blank(n, self.tag.search(n))].append(n)
            for k, v in same.items():
                if len(v) == len({self.lane_of[n] for n in v}) == len(self.lanes):
                    found[k] = {self.lane_of[n]: n for n in v}
            done = {n for v in found.values() for n in v.values()}
            regs = [n for n in regs if n not in done]
        self.alone = regs
        return found

    def assign_lanes(self):
        """By name: lanes first, then the other parts. A cell without a tag (buffers added by the tools) joins a part if only that part
        reads it or, failing that, only that part drives it, unless its name matches --shared. A repeater that takes the value of C to
        the vote of A is part of A: if it fails, only A sees it."""
        self.lane_of, two = {}, []
        for n in self.cells:
            s = self.says(n)
            if len(s) == 1:
                self.lane_of[n] = s.pop()
            elif s:
                two.append(n)
        if two:
            raise SystemExit(f"--lane and --part put these cells in more than one part: {short(two)}")
        for x in (*self.part_tags, *([self.keep_shared] if self.keep_shared else [])):
            if not any(x.search(n) for n in self.cells):
                raise SystemExit(f"no cell has a name that matches {x.pattern}")
        self.lanes = sorted({self.lane_of[n] for n in self.cells if self.tag.search(n)})
        self.parts = self.lanes + sorted(
            set(self.lane_of.values()) - set(self.lanes),
            key=lambda p: [int(x) if x.isdigit() else x for x in re.split(r"(\d+)", p)],
        )
        self.tagged = len(self.lane_of)
        drv, use = {b: "" for p in self.ports.values() if p["direction"] == "input" for b in p["bits"]}, defaultdict(
            list
        )
        many = set()
        for n, (t, con, out) in self.cells.items():
            for p, b in con.items():
                if p in out:
                    many |= {b} & set(drv)
                    drv[b] = n
                else:
                    use[b].append(n)
        many |= {b for b in drv if b in ("0", "1")}
        if many:
            raise SystemExit(
                f"nets with more than one driver: {short(sorted(self.nets.get(b, [f'constant {b}'])[0] for b in many))}"
            )
        self.drv, self.use = {b: n for b, n in drv.items() if n}, use
        ext = self.pin_nets = {b for p in self.ports.values() for b in p["bits"]}
        loose = [n for n in self.cells if n not in self.lane_of]
        if self.keep_shared:
            loose = [n for n in loose if not self.keep_shared.search(n)]
        drivers = lambda con, out: {
            self.lane(drv.get(b, "")) for p, b in con.items() if p not in out and isinstance(b, int)
        }
        readers = lambda con, out: {None if con[p] in ext else self.lane(u) for p in out for u in use[con[p]] or [""]}
        rule = (
            readers  # who reads it decides. Who drives it is asked only when no other cell can be placed by its readers
        )
        while True:
            found = {}
            for n in loose:
                t, con, out = self.cells[n]
                s = rule(con, out)
                if len(s) == 1 and None not in s:
                    found[n] = s.pop()
            self.lane_of.update(found)
            loose = [n for n in loose if n not in found]
            if found:
                rule = readers
            elif rule is readers:
                rule = drivers
            else:
                break

    def listeners(self, b):
        """The parts that read this wire. None: a cell of no part, or an output pin."""
        return {self.lane(u) for u in self.use.get(b, ())} | ({None} if b in self.pin_nets else set())

    def shared_wires(self):
        """The wires that go from one part to another and that more than one part reads, the one that drives it included. A particle on an antenna diode
        moves the whole wire, so one of these is a piece of a part that may end up inside another one."""
        return sorted(self.nets[b][0] for b, n in self.drv.items() if (p := self.lane(n)) and len(l := self.listeners(b)) > 1 and l - {p, None})

    def covered_by(self, n):
        """The parts whose loss covers what a particle on this antenna diode does: it moves the wire, and the one that drives it can do that too. If only one part
        listens, that one too. Empty: the wire of an input pin, or of a cell of no part."""
        b = self.diodes[n]
        d, l = self.lane(self.drv.get(b, "")), self.listeners(b)
        return {d} | (l - {None} if len(l) == 1 else set()) if d else set()

    def merged(self):
        """Lanes where no register and no gate is left, only buffers: synthesis merged that copy into another one, and only its names are there."""
        real = {self.lane_of.get(n) for n in self.cells if n in self.ffs or not self.through(n)}
        return [l for l in self.lanes if l not in real]

    def shared(self):
        """Cells of no part, by role: what they are fed by and what they feed, looking through other cells of no part up to the next register."""
        role = {}
        todo = list(self.clock_nets)
        while todo:
            n = self.drv.get(todo.pop())
            if n and n not in role:
                role[n] = "clock tree"
                todo += [b for p, b in self.cells[n][1].items() if p not in self.cells[n][2]]
        role = {n: k for n, k in role.items() if n not in self.lane_of}
        inp = {b for p in self.ports.values() if p["direction"] == "input" for b in p["bits"]}
        outp = {b for p in self.ports.values() if p["direction"] == "output" for b in p["bits"]}
        free = [n for n in self.order if n not in self.lane_of and n not in role]
        what = lambda m: "part" if m in self.lane_of else "register" if m in self.ffs else None
        src, dst = {}, {}
        for n in free:
            t, con, out = self.cells[n]
            src[n] = set()
            for b in {b for p, b in con.items() if p not in out and isinstance(b, int)}:
                m = self.drv.get(b)
                src[n] |= {"input"} if m is None else {w} if (w := what(m)) else src.get(m, set())
        for n in reversed(free):
            t, con, out = self.cells[n]
            dst[n] = {"output" for p in out if con[p] in outp}
            for m in {m for p in out for m in self.use[con[p]]}:
                dst[n] |= {w} if (w := what(m)) else dst.get(m, set())
        r = defaultdict(list)
        for n, k in role.items():
            r[k].append(n)
        for n in free:
            if n not in self.ffs and src[n] <= {"part"} and "output" in dst[n] and "register" not in dst[n]:
                k = "output vote and buffers"
            elif n not in self.ffs and src[n] == {"input"} and self.through(n):
                k = "input buffers"
            else:
                k = "block " + n.split(".")[0] if "." in n else "other"
            r[k].append(n)
        return dict(r)

    def clock_reach(self):
        """{cell of the clock tree: lanes of the registers that it clocks}. A lost or an extra edge there hits all of them at once."""
        reach = defaultdict(set)
        for n in self.ff:
            t, con, out = self.cells[n]
            for p, b in con.items():
                if p not in out and b in self.clock_nets:
                    while w := self.drv.get(b):
                        reach[w].add(self.lane(n))
                        b = self.through(w)[0]
        return reach

    def registers(self, pattern):
        """Registers that have that name, or that drive, directly or through buffers, a net or a cell pin (cell.PIN) with that name: synthesis
        renames nets, not voters. What matches cell.PIN has to get as far as the pin, or the name of a register would also bring in the one
        before it, through its data pin."""

        def up(b, inv=False):
            while (n := self.drv.get(b)) and n not in self.ffs and (h := self.through(n)):
                b, inv = h[0], inv ^ h[1]
            if n not in self.ffs:
                return None
            t, con, out = self.cells[n]
            p = self.prog[t]
            i = p["out"][next(x for x in out if con[x] == b)]
            while p["code"][i][0] in ("$_NOT_", "$_BUF_"):
                inv ^= p["code"][i][0] == "$_NOT_"
                i = p["code"][i][1]
            return (
                (n, inv) if p["code"][i][0] == "q" else None
            )  # the state of the register, not its pin: the pin can be inverted

        hit = {b for b, names in self.nets.items() if any(re.search(pattern, x) for x in names)} | {
            b
            for n, (t, con, out) in self.cells.items()
            for p, b in con.items()
            if (m := re.search(pattern, f"{n}.{p}")) and m.end() > len(n) + 1
        }
        hit |= {self.q(n) for n in self.ff if re.search(pattern, n)}
        res = {r for b in hit if (r := up(b))}
        return sorted(res)

    # ---- The logic, for the engine ----
    OPS = {
        "$_NOT_": lambda g, a: g.lnot(a),
        "$_BUF_": lambda g, a: a,
        "$_AND_": lambda g, a, b: g.land(a, b),
        "$_NAND_": lambda g, a, b: g.lnot(g.land(a, b)),
        "$_OR_": lambda g, a, b: g.lor(a, b),
        "$_NOR_": lambda g, a, b: g.lnot(g.lor(a, b)),
        "$_XOR_": lambda g, a, b: g.lxor(a, b),
        "$_XNOR_": lambda g, a, b: g.lnot(g.lxor(a, b)),
        "$_ANDNOT_": lambda g, a, b: g.land(a, g.lnot(b)),
        "$_ORNOT_": lambda g, a, b: g.lor(a, g.lnot(b)),
        "$_MUX_": lambda g, a, b, s: g.mux(s, b, a),
    }

    def sort(self):
        """Puts each cell after those that drive it."""
        loose = sorted(
            n
            for n, (t, con, out) in self.cells.items()
            if any(con.get(p, "x") in ("x", "z") for p in {x[1] for x in self.prog[t]["code"] if x[0] == "pin"})
        )
        if loose:
            raise SystemExit(f"cells with an input that is not connected: {short(loose)}")
        dep = {
            n: [self.drv[con[p]] for p in self.prog[t]["needs"] if con.get(p) in self.drv]
            for n, (t, con, out) in self.cells.items()
        }
        self.order, state = [], {}
        for root in self.cells:
            stack = [(root, False)]
            while stack:
                n, done = stack.pop()
                if done:
                    state[n] = 2
                    self.order.append(n)
                    continue
                if state.get(n) == 2:
                    continue
                if state.get(n) == 1:
                    raise SystemExit(f"combinational loop through {n} ({self.cells[n][0]}): not modelled")
                state[n] = 1
                stack.append((n, True))
                stack += [(d, False) for d in dep[n] if state.get(d) != 2]
        self.rank = {n: i for i, n in enumerate(self.order)}

    def pulsed(self, held):
        """The registers whose set or reset sees, between two edges, an input that comes and goes. The held one does not."""
        ins = (b for d in self.ports.values() if d["direction"] == "input" for b in d["bits"])
        move, res = {b for b in ins if isinstance(b, int) and b != held}, []
        for n in self.order if self.quick else ():
            t, con, out = self.cells[n]
            if any(con.get(p) in move for p in self.prog[t]["needs"]):
                move.update(con[p] for p in out)
                res += [n] * (n in self.ffs)
        return res

    def gates(self, t):
        """The function of a cell type, as a short list of gates."""
        m = self.lib_json[t]
        drv = {c["connections"]["Y"][0]: c for c in m["cells"].values() if "Y" in c["connections"]}
        pin = {d["bits"][0]: p for p, d in m["ports"].items() if d["direction"] == "input"}
        ff = next((c for c in m["cells"].values() if "DFF" in c["type"]), None)
        code, slot = [], {}

        def get(b):  # the place of net b in the scratch list of the cell
            if b in slot:
                return slot[b]
            if b in ("0", "1"):
                code.append(("const", b == "1"))
            elif b in pin:
                code.append(("pin", pin[b]))
            elif ff and b == ff["connections"]["Q"][0]:
                code.append(("q",))
            else:
                c = drv.get(b)
                if not c or c["type"] not in self.OPS:
                    raise SystemExit(f"cell type {t}: its function cannot be read from the Liberty file")
                a = [get(c["connections"][p][0]) for p in ("A", "B", "S") if p in c["connections"]]
                code.append((c["type"], *a))
            slot[b] = len(code) - 1
            return slot[b]

        r = {"code": code, "ff": None}
        if ff:  # asynchronous set and reset act at once; the data waits for the clock edge
            c = ff["connections"]
            k = ff["type"][5:].strip("_")
            active = []
            if "SR" in ff["type"]:
                active = [(get(c["R"][0]), k[-1] == "P", 0), (get(c["S"][0]), k[-2] == "P", 1)]
                self.both_at_once(t)
            elif "R" in c:
                active = [(get(c["R"][0]), k[-2] == "P", int(k[-1]))]
            r["ff"] = {"async": active}
        r["out"] = {
            p: get(d["bits"][0])
            for p, d in m["ports"].items()
            if d["direction"] == "output" and d["bits"][0] not in ("x", "z")
        }
        r["needs"] = {x[1] for x in code if x[0] == "pin"}
        r["n"] = len(code)
        if ff:
            r["ff"]["d"] = get(ff["connections"]["D"][0])
        return r

    def both_at_once(self, t):
        """Set and reset active together: does the model of the cell say the same as the Liberty file?"""
        if t == "lanecheck_probe":
            return
        for l in self.liberty:
            text = Path(l).read_text()
            if m := re.search(rf'\bcell\s*\(\s*"?{re.escape(t)}"?\s*\)\s*{{', text):
                end, deep = m.end(), 1
                while deep:
                    end += 1
                    deep += {"{": 1, "}": -1}.get(text[end - 1], 0)
                says = dict(re.findall(r'\bclear_preset_var([12])\s*:\s*"?(\w)', text[m.end() : end]))
        value = lambda x: {"H": 1, "1": 1, "L": 0, "0": 0}.get(x)
        q, qn = value(says.get("1")), value(says.get("2"))
        if q is None:
            raise SystemExit(f"cell type {t}: the Liberty file does not say what it holds with set and reset at once")
        if qn == q and "IQN" in text[m.start() : end].split("ff", 1)[-1].split("}", 1)[-1]:
            raise SystemExit(f"cell type {t}: with set and reset at once its two outputs are equal: not modelled")
        if q:
            g, now = Aig(), {"CK": 0, "D": 0, "R": 1, "S": 1}
            probe = self.gates("lanecheck_probe")
            w = []
            for c in probe["code"]:
                w.append(now[c[1]] if c[0] == "pin" else 0 if c[0] == "q" else int(c[1]) if c[0] == "const" else self.OPS[c[0]](g, *[w[i] for i in c[1:]]))
            if self.set_reset(g, probe, w, 0) != 1:
                raise SystemExit(f"cell type {t}: with set and reset at once it holds a 1, and this version of Yosys reads a 0. Use a newer one")

    def cell(self, g, n, val, q=None, edge=False):
        """({output pin: value}, state that the pin shows, scratch list) of one cell. val(net) gives its inputs; q is the state if it is
        a register. g does the logic: Aig, or Moving. edge: read the data input of a register too."""
        t, con, out = self.cells[n]
        p = self.prog[t]
        w = []

        def run(code):
            for c in code:
                k = c[0]
                w.append(
                    val(con[c[1]])
                    if k == "pin"
                    else vis if k == "q" else g.const(c[1]) if k == "const" else self.OPS[k](g, *[w[i] for i in c[1:]])
                )

        vis = q
        if p["ff"] and p["ff"]["async"]:  # what the pin shows while set or reset are active
            run(p["code"][: max(i for i, _, _ in p["ff"]["async"]) + 1])
            vis = self.set_reset(g, p, w, vis)
            del w[:]
        run(p["code"] if edge else p["code"][: p["n"]])
        return {x: w[p["out"][x]] for x in out if x in p["out"]}, vis, w

    def set_reset(self, g, p, w, d):
        for i, high, v in reversed(p["ff"]["async"]):
            d = g.mux(w[i] if high else g.lnot(w[i]), g.const(v), d)
        return d

    def data(self, g, n, val, q, tick=1):
        """Next state of a register."""
        p = self.prog[self.cells[n][0]]
        _, vis, w = self.cell(g, n, val, q, edge=True)
        return self.set_reset(g, p, w, g.mux(g.lift(tick), w[p["ff"]["d"]], vis))

    def q(self, n):
        t, con, out = self.cells[n]
        return con[next((p for p in ("Q", "QN", "Q_N") if p in out), sorted(out)[0])]


class Aig:
    """And-inverter graph. A literal is 2*node + sign; 0 is false, 1 is true. Equal logic over equal inputs is the same literal."""

    def __init__(self):
        self.a, self.b, self.memo = [0], [0], {}

    const = staticmethod(int)
    lnot = staticmethod(lambda x: x ^ 1)
    lift = staticmethod(lambda x: x)

    def anything(self):
        return self.var()

    def var(self):
        self.a.append(-1)
        self.b.append(-1)
        return 2 * (len(self.a) - 1)

    def land(self, x, y):
        if x > y:
            x, y = y, x
        if x == 0 or x ^ y == 1:
            return 0
        if x == 1 or x == y:
            return y
        for u, v in ((x, y), (y, x)):  # one level down: this is what makes a vote of two equal lanes vanish
            n = u >> 1
            c, d = self.a[n], self.b[n]
            if c < 0:
                continue
            if not u & 1:
                if v == c or v == d:
                    return u
                if v ^ 1 == c or v ^ 1 == d:
                    return 0
            else:
                if v ^ 1 == c or v ^ 1 == d:
                    return v
                if v == c:
                    return self.land(v, d ^ 1)
                if v == d:
                    return self.land(v, c ^ 1)
        k = (x, y)
        r = self.memo.get(k)
        if r is None:
            self.a.append(x)
            self.b.append(y)
            r = self.memo[k] = 2 * (len(self.a) - 1)
        return r

    def lor(self, x, y):
        return self.land(x ^ 1, y ^ 1) ^ 1

    def lxor(self, x, y):
        return self.lor(self.land(x, y ^ 1), self.land(x ^ 1, y))

    def mux(self, s, x, y):
        return x if x == y or s == 1 else y if s == 0 else self.lor(self.land(s, x), self.land(s ^ 1, y))

    def mark(self):
        return len(self.a)

    def undo(self, m):
        for i in range(m, len(self.a)):
            if self.a[i] >= 0:
                del self.memo[self.a[i], self.b[i]]
        del self.a[m:], self.b[m:]

    def cone(self, lits):
        seen, todo = set(), [l >> 1 for l in lits]
        while todo:
            n = todo.pop()
            if n and n not in seen:
                seen.add(n)
                if self.a[n] >= 0:
                    todo += (self.a[n] >> 1, self.b[n] >> 1)
        return sorted(seen)

    def simulate(self, nodes, values, width):
        """Many input patterns at once, one per bit. values: {variable node: integer}."""
        full = (1 << width) - 1
        v = {0: 0}
        for n in nodes:
            if self.a[n] < 0:
                v[n] = values(n) & full
            else:
                x, y = self.a[n], self.b[n]
                v[n] = (v[x >> 1] ^ (full if x & 1 else 0)) & (v[y >> 1] ^ (full if y & 1 else 0))
        return lambda l: v[l >> 1] ^ (full if l & 1 else 0)


class Moving:
    """The same logic for signals that may be moving. A value is a pair (may be 1, may be 0), so (1, 1) is a signal that can do
    anything at any time of the cycle. A gate gives 0 or 1 only if the inputs that are still are enough to hold it. By Eichelberger's
    theorem (1965), what comes out still here is still for any delay of gates and wires: no glitch can get through."""

    def __init__(self, g):
        self.g = g

    const = staticmethod(lambda b: (1, 0) if b else (0, 1))
    lnot = staticmethod(lambda a: (a[1], a[0]))
    lift = staticmethod(lambda x: (x, x ^ 1))
    anything = staticmethod(lambda: (1, 1))

    def land(self, a, b):
        return self.g.land(a[0], b[0]), self.g.lor(a[1], b[1])

    def lor(self, a, b):
        return self.g.lor(a[0], b[0]), self.g.land(a[1], b[1])

    def lxor(self, a, b):
        return self.lor(self.land(a, self.lnot(b)), self.land(self.lnot(a), b))

    def mux(self, s, x, y):
        if s[0] == s[1] ^ 1:  # the selector is still
            return self.g.mux(s[0], x[0], y[0]), self.g.mux(s[0], x[1], y[1])
        return self.lor(self.land(s, x), self.land(self.lnot(s), y))


class Late:
    """The same logic when some signals change once more in the middle of the cycle, and every input of every gate, inside the cells too, has
    a delay of its own. A value is a pair (after the change, before it), and each gate sees one or the other. For simulation: what Moving
    calls still never changes here, and what it calls moving may."""

    def __init__(self, g):
        self.g, self.choose = g, []

    const = staticmethod(lambda b: (int(b), int(b)))
    lnot = staticmethod(lambda a: (a[0] ^ 1, a[1] ^ 1))
    lift = staticmethod(lambda x: (x, x))

    def anything(self):
        return self.g.var(), self.g.var()

    def see(self, a):
        if a[0] == a[1]:
            return a[0]
        s = self.g.var()
        self.choose.append(s >> 1)
        return self.g.mux(s, *a)

    def land(self, a, b):
        return self.g.land(self.see(a), self.see(b)), self.g.land(a[1], b[1])

    def lor(self, a, b):
        return self.g.lor(self.see(a), self.see(b)), self.g.lor(a[1], b[1])

    lxor, mux = Moving.lxor, lambda self, s, x, y: self.lor(self.land(s, x), self.land(self.lnot(s), y))


CMD = {"yices": ["yices-smt2", "--incremental"], "bitwuzla": ["bitwuzla"], "z3": ["z3", "-smt2", "-in"]}


def false_goals(g, pairs, given=(), solver="yices", first=False, seen=None):
    """pairs: {name: (literal, literal)}. Which pairs can differ while every literal in `given` is true? What has the same structure is
    equal and needs no solver. Random patterns find most of the rest, and the solver settles what is left. first: stop at one example.
    seen(values, width, patterns): called with every batch of examples. values(variable node) gives its value in each one.
    """
    left = {k: p for k, p in pairs.items() if p[0] != p[1]}
    bad = set()
    if not left:
        return bad
    if any(l == 0 for l in given):
        return bad
    given = [l for l in given if l != 1]
    rnd = random.Random(1)
    W = 256
    nodes = g.cone([x for p in left.values() for x in p] + given)

    def drop(pick, w):
        kept = {}
        values = lambda n: kept[n] if n in kept else kept.setdefault(n, pick(n))
        f = g.simulate(nodes, values, w)
        ok = (1 << w) - 1
        for l in given:
            ok &= f(l)
        hit = {k: h for k, (x, y) in left.items() if (h := (f(x) ^ f(y)) & ok)}
        for k in hit:
            del left[k]
        bad.update(hit)
        if hit and seen:
            seen(values, w, reduce(int.__or__, hit.values()))
        return hit

    for _ in range(4):
        if left and not (first and bad):
            drop(lambda n: rnd.getrandbits(W), W)
    if not left or (first and bad):
        return bad
    nodes = g.cone([x for p in left.values() for x in p] + given)
    P = subprocess.Popen(
        CMD[solver], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True
    )
    name = lambda l: ("true" if l else "false") if l < 2 else f"(not n{l >> 1})" if l & 1 else f"n{l >> 1}"

    def read():
        P.stdin.flush()
        t, depth = "", 0
        while True:
            l = P.stdout.readline()
            if not l:
                raise SystemExit("the solver stopped: " + t[-300:])
            t += l
            depth += l.count("(") - l.count(")")
            if depth <= 0 and t.strip():
                return t

    variables = [n for n in nodes if g.a[n] < 0]
    P.stdin.write(
        "(set-option :print-success false)\n(set-option :produce-models true)\n(set-logic QF_BV)\n"
        + "\n".join(
            (
                f"(declare-fun n{n} () Bool)"
                if g.a[n] < 0
                else f"(define-fun n{n} () Bool (and {name(g.a[n])} {name(g.b[n])}))"
            )
            for n in nodes
        )
        + "\n"
        + "\n".join(f"(assert {name(l)})" for l in given)
        + "\n"
    )
    while left and not (first and bad):
        some = list(left)[:400]  # a few at a time: each question stays small
        P.stdin.write(
            "(push 1)\n(assert (or "
            + " ".join(f"(xor {name(x)} {name(y)})" for x, y in (left[k] for k in some))
            + " false))\n(check-sat)\n"
        )
        r = read().strip()
        if r == "unsat":
            for k in some:
                del left[k]
        elif r == "sat":
            P.stdin.write("(get-value (" + " ".join(f"n{n}" for n in variables) + "))\n")
            m = {int(n): v == "true" for n, v in re.findall(r"n(\d+)\s+(true|false)", read())}
            # the example, and 255 variations of it
            if not drop(
                lambda n: (-1 if m.get(n) else 0) ^ (rnd.getrandbits(W) & rnd.getrandbits(W) & rnd.getrandbits(W) & ~1),
                W,
            ):
                raise SystemExit("the solver's example does not check")
        else:
            P.kill()
            raise SystemExit("solver answer: " + r[:200])
        P.stdin.write("(pop 1)\n")
    P.stdin.close()
    P.kill()
    return bad


def settle(nl, g, state, inputs):
    """Value of every net of the healthy copy, for one step."""
    v = {"0": 0, "1": 1, **inputs}
    for n in nl.order:
        con = nl.cells[n][1]
        for p, x in nl.cell(g, n, v.__getitem__, state.get(n))[0].items():
            v[con[p]] = x
    return v


def settle_diff(nl, g, state, healthy, changed=(), free=(), flip={}, mask=None):
    """The second copy, for one step: only the nets that differ from the healthy one, found by following the differences.
    changed: registers with another state. free: cells whose outputs can be anything. flip: {cell: {pin: literal}}, outputs inverted while the literal is true.
    mask: a list. If given, what is free is not the value but whether it is wrong, and the variables that say so are added to the list.
    """
    v, heap, queued = {}, [], set()
    val = lambda b: v[b] if b in v else g.lift(healthy[b])

    def push(ns):
        for n in ns:
            if n not in queued:
                queued.add(n)
                heapq.heappush(heap, (nl.rank[n], n))

    push(free)
    push(changed)
    push(flip)
    while heap:
        n = heapq.heappop(heap)[1]
        con = nl.cells[n][1]
        if n in free:
            o = {p: g.anything() for p in sorted(nl.cells[n][2])}
        else:
            o = nl.cell(g, n, val, g.lift(state[n]) if n in nl.ffs else None)[0]
        for p, x in o.items():
            if n in free and mask is not None:
                bits = x if isinstance(x, tuple) else (x,)
                mask += [b >> 1 for b in bits]
                bits = tuple((g if isinstance(g, Aig) else g.g).lxor(healthy[con[p]], b) for b in bits)
                x = bits if isinstance(x, tuple) else bits[0]
            if n in flip:
                x = g.lxor(x, flip[n].get(p, 0))
            if g.lift(healthy[con[p]]) != x:
                v[con[p]] = x
                push(nl.use.get(con[p], ()))
    return v


def step(nl, g, state, nets, tick):
    """Next state of the healthy copy."""
    return {n: nl.data(g, n, nets.__getitem__, state[n], tick[nl.edge_of.get(n, 0)]) for n in nl.ff}


def step_diff(nl, g, state, good_state, good_next, diff, healthy, tick):
    """Next state of the second copy, for the registers where it is not the healthy one. The rest is not computed."""
    val = lambda b: diff[b] if b in diff else g.lift(healthy[b])
    look = {u for b in diff for u in nl.use.get(b, ()) if u in nl.ffs}
    look |= {n for n in nl.ff if state[n] != good_state[n]}
    new = {n: nl.data(g, n, val, g.lift(state[n]), tick[nl.edge_of.get(n, 0)]) for n in sorted(look)}
    return {n: x for n, x in new.items() if x != g.lift(good_next[n])}


class Clock:
    """One step is one clock cycle, or one edge if the chip uses both. order=True: rising and falling edges take turns, and either can
    come first. order=False: in each step any of them may come, or both, or none. That covers every real sequence, so a proof holds.
    """

    def __init__(self, nl, g, order=True):
        self.nl, self.g, self.order, self.ph = nl, g, order, g.var() if nl.phases == 2 else None

    def __call__(self, t):
        if self.nl.phases == 1:  # an asynchronous set or reset can come and go between two edges
            e = 1 if self.order or not self.nl.quick else self.g.var()
            return (e, e)
        return (self.ph ^ (t & 1) ^ 1, self.ph ^ (t & 1)) if self.order else (self.g.var(), self.g.var())


def new_inputs(nl, g, fixed=()):
    v = {b: g.var() for d in nl.ports.values() if d["direction"] == "input" for b in d["bits"] if isinstance(b, int)}
    v.update(dict(fixed))
    return v


class Space:
    """A set of states of the healthy chip: one state, plus any sum modulo 2 of some directions. Whatever is linear over GF(2) fits here and
    needs no name: copies of a register that agree or are inverted, words of a parity or Hamming code, registers that never move.
    Directions are kept reduced: each one has a register of its own (its pivot) that is 0 in all the others, and in the base.
    """

    def __init__(self, regs):
        self.regs, self.base, self.dirs = list(regs), None, {}
        self.at = {n: i for i, n in enumerate(self.regs)}

    def copy(self):
        S = Space(self.regs)
        S.base, S.dirs = self.base, dict(self.dirs)
        return S

    def add(self, x):
        """x: a state, one bit per register."""
        if self.base is None:
            self.base = x
            return
        x ^= self.base
        for p, d in self.dirs.items():
            if x >> p & 1:
                x ^= d
        if x:
            p = x.bit_length() - 1
            for q, d in self.dirs.items():
                if d >> p & 1:
                    self.dirs[q] = d ^ x
            self.dirs[p] = x
            if self.base >> p & 1:
                self.base ^= x

    def add_seen(self, values, patterns):
        """values: {register: one bit per example}. Adds the examples chosen by `patterns`."""
        new = defaultdict(int)
        for n, v in values.items():
            v &= patterns
            while v:
                k = v & -v
                new[k] |= 1 << self.at[n]
                v ^= k
        while patterns:
            k = patterns & -patterns
            self.add(new[k])
            patterns ^= k

    def terms(self):
        """{register: the pivots it is the sum of}. A pivot is only itself."""
        s = defaultdict(list)
        for p, d in self.dirs.items():
            while d:
                k = d & -d
                s[self.regs[k.bit_length() - 1]].append(self.regs[p])
                d ^= k
        return {n: s.get(n, []) for n in self.regs}

    def values(self, pick, xor=int.__xor__, flip=lambda x: ~x):
        """A value for each register: pick() for the pivots, and what follows for the rest."""
        s = self.terms()
        v = {self.regs[p]: pick() for p in sorted(self.dirs)}
        for n in self.regs:
            if n not in v:
                x = reduce(xor, (v[p] for p in s[n]), 0)
                v[n] = flip(x) if self.base >> self.at[n] & 1 else x
        return v

    def literals(self, g):
        return self.values(g.var, g.lxor, g.lnot)

    def goals(self, g, now):
        """What has to hold for the state `now` to be in this space."""
        s = self.terms()
        return {
            n: (now[n], reduce(g.lxor, (now[p] for p in s[n]), self.base >> self.at[n] & 1))
            for n in self.regs
            if self.at[n] not in self.dirs
        }


RESET = 10  # cycles that the reset is held


def shows(st, fixed):
    """Literals that say "the assumptions hold in this state"."""
    return [st[n] ^ v ^ 1 for n, v in fixed]


def healthy_space(nl, fixed=(), reset=None, solver="yices"):
    """The smallest space that holds the states after reset and that no step can leave. Karr's analysis (1976), over GF(2): add states until there is
    nothing to add. The solver has the last word in both parts, so what comes out is proved, not guessed from simulation.
    Without a reset, it starts from every state in which the copies of the lanes agree."""
    S = Space(nl.ff)
    rnd = random.Random(1)
    everything = lambda f, now: {n: f(x) for n, x in now.items()}

    def fill(S, g, now, given):  # adds what the solver finds. True if there was nothing to add
        size, nodes = len(S.dirs), g.cone(now.values())
        seen = lambda values, w, m: S.add_seen(everything(g.simulate(nodes, values, w), now), m)
        false_goals(g, S.goals(g, now), given, solver, seen=seen)
        return len(S.dirs) == size

    def cover(S, g, now, fixed=()):  # adds every value that `now` can have
        given = shows(now, fixed)
        if not possible(g, given, solver):
            raise SystemExit("the assumptions (--reset, --assume) contradict the circuit: nothing would be proved")
        nodes = g.cone([*now.values(), *given])
        for _ in range(8):
            f = g.simulate(nodes, lambda n: rnd.getrandbits(256), 256)
            S.add_seen(everything(f, now), reduce(int.__and__, (f(l) for l in given), (1 << 256) - 1))
        if S.base is None:  # the assumptions hold in few runs: the solver finds one
            seen = lambda values, w, m: S.add_seen(everything(g.simulate(nodes, values, w), now), m & -m)
            false_goals(g, {"x": (g.var(), 0)}, given, solver, seen=seen)
        while not fill(S, g, now, given):
            pass

    if reset:
        held, edges = nl.held(reset), RESET * nl.phases
        if not nl.pulsed(held[0]):
            g = Aig()
            clock = Clock(nl, g)
            st = {n: g.var() for n in nl.ff}
            for t in range(edges):
                st = step(nl, g, st, settle(nl, g, st, new_inputs(nl, g, [held])), clock(t))
            cover(S, g, st, fixed)
        # An input can come and go between two edges, as many times as it wants, and there are sets or resets that see it. The space is followed
        # edge by edge: first, everything that those pulses can do, and then the edge
        for first in range(nl.phases if S.base is None else 0):
            T, t, past = Space(nl.ff), 0, []
            T.base, T.dirs = 0, {i: 1 << i for i in range(len(nl.ff))}  # the power comes on

            def move(T, new, tick, fixed=()):
                g = Aig()
                st = T.literals(g)
                cover(new, g, step(nl, g, st, settle(nl, g, st, new_inputs(nl, g, [held])), tick), fixed)
                return new

            while t < edges:
                past.append((T.base, dict(T.dirs)))
                if len(past) > nl.phases and past[-1] == past[-1 - nl.phases]:  # from here on it repeats
                    t += (edges - 1 - t) // nl.phases * nl.phases
                size = 0
                while size < len(T.dirs) < len(nl.ff):
                    size = len(T.dirs)
                    move(T, T, (0, 0))
                T = move(T, Space(nl.ff), ((t ^ first) & 1 ^ 1, (t ^ first) & 1) if nl.phases == 2 else (1, 1), fixed if t == edges - 1 else ())
                t += 1
            for x in (0, *T.dirs.values()):
                S.add(T.base ^ x)
        S.start = S.copy()  # what holds in the first state after the reset
    else:
        S.base = sum(1 << S.at[n] for n, v in fixed if v)
        group = {n: n for n in nl.ff}
        for v in nl.twins().values():
            for n in v.values():
                group[n] = next(iter(v.values()))
        for n in set(group.values()):
            same = [m for m in nl.ff if group[m] == n]
            stay = {v for m, v in fixed if m in same}
            if len(stay) > 1:
                raise SystemExit("--assume asks for different values in copies of the same register")
            if stay:
                S.base |= sum(1 << S.at[m] for m in same if stay == {1})
            else:
                S.add(S.base ^ sum(1 << S.at[m] for m in same))

    # one step from any state of the space, with every input free
    g = Aig()
    st = {n: g.var() for n in nl.ff}
    inp = new_inputs(nl, g)
    nxt = step(nl, g, st, settle(nl, g, st, inp), Clock(nl, g, order=False)(0))
    nodes = g.cone([*nxt.values(), *shows(nxt, fixed)])
    W = 256
    while True:
        quiet = 0
        while quiet < 12:
            v = {st[n] >> 1: x for n, x in S.values(lambda: rnd.getrandbits(W)).items()}
            f = g.simulate(nodes, lambda n: v[n] if n in v else rnd.getrandbits(W), W)
            now = everything(f, nxt)
            ok = reduce(int.__and__, (f(l) for l in shows(nxt, fixed)), (1 << W) - 1)
            out = 0
            s = S.terms()
            for n in nl.ff:
                if S.at[n] not in S.dirs:
                    x = reduce(int.__xor__, (now[p] for p in s[n]), now[n])
                    out |= x ^ ((1 << W) - 1 if S.base >> S.at[n] & 1 else 0)
            quiet = 0 if out & ok else quiet + 1
            S.add_seen(now, out & ok)
        h = Aig()
        s0 = S.literals(h)
        s1 = step(nl, h, s0, settle(nl, h, s0, new_inputs(nl, h)), Clock(nl, h, order=False)(0))
        if fill(S, h, s1, shows(s1, fixed)):
            return S


def registers_fixed(nl, assume):
    """ "net name regex=0": a mode that the proof leaves out, such as a self-test."""
    if not assume:
        return []
    pat, val = assume.rsplit("=", 1)
    if val not in ("0", "1"):
        raise SystemExit("--assume: the value has to be 0 or 1")
    fixed = [(n, int(val) ^ inv) for n, inv in nl.registers(pat)]
    if not fixed:
        raise SystemExit(f"--assume: no register drives a net or a pin that matches {pat}")
    return fixed


def lose(nl, S, cells, keep, outs, fixed, solver, moving, settles=True):
    """The proof for one part. `cells` fail. Suppose that the registers in `keep` hold the healthy value and the others anything, look for what can
    break, drop it, and repeat. settles: the others hold a 0 or a 1 during each cycle; if False, they move all the time like the lost part.
    Returns (outputs that never change, those that hold even while a register settles, registers that never change, rounds)."""
    g = Aig()
    st = S.literals(g)
    tick = Clock(nl, g, order=False)(0)
    good = settle(nl, g, st, new_inputs(nl, g))
    nxt = step(nl, g, st, good, tick)
    given = shows(nxt, fixed)
    if fixed and not possible(g, given, solver):
        raise SystemExit("the assumptions (--reset, --assume) contradict the circuit: nothing would be proved")
    e = Moving(g) if moving else g

    def both(k, x, y):
        if not moving:
            return {(*k, 1): (x, y)}
        return {(*k, 1): (x, y[0]), **({(*k, 0): (x ^ 1, y[1])} if y[1] != y[0] ^ 1 else {})}

    keep, rounds, start = set(keep), 0, g.mark()
    while True:
        rounds += 1
        st2 = {n: st[n] if n in keep else g.var() for n in nl.ff}
        changed = [n for n in nl.ff if st2[n] != st[n]]
        diff = settle_diff(nl, e, st2, good, changed=changed, free=cells if settles else cells | (set(nl.ff) - keep))
        regs = {}
        for n, x in step_diff(nl, e, st2, st, nxt, diff, good, tick).items():
            if n in keep:
                regs.update(both((n,), nxt[n], x))
        bad = {b[0] for b in false_goals(g, regs, given, solver)}
        if not bad:
            break
        keep -= bad
        g.undo(start)

    # The pins. They show what the inputs do between two edges, when the next state is not decided yet, so nothing is assumed about it.
    def hold(diff):
        pins = {}
        for o in outs:
            if (b := nl.ports[o[0]]["bits"][o[1]]) in diff:
                pins.update(both((o,), good[b], diff[b]))
        return set(outs) - {b[0] for b in false_goals(g, pins, (), solver)}

    fine = hold(diff)
    # A register that may differ sampled something that moves, and may take a while to settle. Do the pins hold in the meantime?
    firm = (
        hold(settle_diff(nl, e, st2, good, changed=changed, free=cells | (set(nl.ff) - keep)))
        if moving and keep < set(nl.ff) - cells
        else fine
    )
    return fine, firm, keep, rounds


def dead_since_power_on(nl, S, cells, keep, reset, fixed, solver, settles=True):
    """The proof starts after a reset. What if the part was already failing when the power came on? From any state, the chip goes through the reset
    with that part moving. If a healthy chip can leave the reset with the same values in the registers of `keep`, the rest of the proof holds.
    Two are tried, with the same inputs: one that powers up with those very values, and one that powers up like this chip. settles: as in `lose`. If
    False, a register that sampled something that moves goes on moving, and those of `keep` have to end the reset still. Returns the registers in
    which neither of the two may end the same."""
    g = Aig()
    e, clock, held = Moving(g), Clock(nl, g), nl.held(reset)
    begin = {n: g.var() for n in nl.ff}
    st = {n: e.lift(x) for n, x in begin.items()}
    inputs = [new_inputs(nl, g, [held]) for _ in range(RESET * nl.phases)]
    pulsed = [n for n in nl.pulsed(held[0]) if n not in cells]
    decided = lambda x: e.lift(x[0] if x[0] == x[1] ^ 1 else g.land(x[0], g.lor(x[1] ^ 1, g.var()))) if settles else x  # one of the values that it may have

    def every_net(st, inputs):
        v = {"0": e.const(0), "1": e.const(1), **inputs}
        for n in nl.order:
            con, out = nl.cells[n][1:]
            o = dict.fromkeys(out, (1, 1)) if n in cells else nl.cell(e, n, v.__getitem__, st.get(n))[0]
            v.update({con[p]: x for p, x in o.items()})
        return v

    for t, now_in in enumerate(inputs):
        new, rounds = {}, 0
        while pulsed:  # between two edges the inputs move, and these registers may end with any of the values that they had
            now = st | new
            v = every_net(now, {b: e.lift(x) if x < 2 else (1, 1) for b, x in new_inputs(nl, g, [held]).items()})
            after = {n: nl.data(e, n, v.__getitem__, now[n], 0) for n in pulsed}
            if new:
                after = {n: (g.lor(x[0], new[n][0]), g.lor(x[1], new[n][1])) for n, x in after.items()}
            if after == new:
                break
            new, rounds = {n: (1, 1) if rounds > 3 and x != new[n] else x for n, x in after.items()}, rounds + 1
        st = st | {n: decided(x) for n, x in new.items()}
        v = every_net(st, {b: e.lift(x) for b, x in now_in.items()})
        tick = clock(t)
        st = {n: (1, 1) if n in cells else decided(nl.data(e, n, v.__getitem__, st[n], tick[nl.edge_of.get(n, 0)])) for n in nl.ff}
    # The first one needs values for the other registers too: what the relations of a healthy chip say, by elimination, and 0 if they say nothing
    S = S.start
    s, row = S.terms(), {}
    xor = lambda xs, first=0: reduce(g.lxor, xs, first)
    for n in S.regs:
        if n in keep:
            left, sign, who = set(s[n]), S.base >> S.at[n] & 1, {n}
            while left and (k := max(left)) in row:
                left, sign, who = left ^ row[k][0], sign ^ row[k][1], who ^ row[k][2]
            if left:
                row[max(left)] = left, sign, who
    pivot = {}
    for k in sorted({k for x in s.values() for k in x}):
        left, sign, who = row.get(k, ({k}, 0, ()))
        pivot[k] = xor((pivot[x] for x in left if x != k), xor((st[m][0] for m in who), sign))
    same = {n: st[n][0] if n in keep else xor((pivot[k] for k in s[n]), S.base >> S.at[n] & 1) for n in nl.ff}
    given = [st[n][1 - v] for n, v in fixed if n in keep]  # each of them can have the value that it is supposed to have
    for start in (same, begin):
        h = start
        for t, now_in in enumerate(inputs):
            h = step(nl, g, h, settle(nl, g, h, now_in), clock(t))
        goals = {(n, 1): (h[n], st[n][0]) for n in keep} | {(n, 0): (h[n] ^ 1, st[n][1]) for n in keep if st[n][1] != st[n][0] ^ 1}
        goals |= {(n, 2): (h[n], v) for n, v in fixed if n not in keep}
        bad = false_goals(g, goals, given, solver)
        if not bad:
            break
        given = given + [reduce(g.lor, (g.lxor(*goals[k]) for k in bad))]  # the second one is only needed where the first one fails
    return sorted({k[0] for k in bad})


def check(nl, S, part, fixed=(), reset=None, solver="yices", must=None, cycles=60, may_differ=None):
    """The whole check for one part. Returns a dictionary with the verdict. may_differ: registers that are meant to differ, such as a count of faults."""
    t0 = time.time()
    name, outs = nl.pin_name, [o for o in nl.pins.values() if nl.ports[o[0]]["direction"] == "output"]
    want = {name(o) for x in must for o in nl.pins_of(x)} if must else {name(o) for o in outs}
    stopped = {n for n in nl.ff if part in nl.clocked_by.get(n, ())}  # without that part these registers have no clock
    cells = {n for n in nl.cells if nl.lane(n) == part} | stopped
    others = {n for n in nl.ff if n not in cells}
    res = {"part": part, "cells": sum(1 for n in nl.cells if nl.lane(n) == part)}
    res["registers"] = sum(1 for n in nl.ff if nl.lane(n) == part)
    res["free_signals"] = sum(len(nl.cells[n][2]) for n in cells)

    fine, firm, keep, res["rounds"] = lose(nl, S, cells, others, outs, fixed, solver, True)
    res["moving"] = {"never_change": [name(o) for o in outs if o in fine]}
    res["fault"] = "any value at any time"
    lost_outs = [o for o in outs if o not in fine]
    if not want <= set(res["moving"]["never_change"]):  # is it the glitches, or is it the values?
        slow, _, slow_keep, more = lose(nl, S, cells, others, outs, fixed, solver, False)
        res["rounds"] += more
        res["once"] = {"never_change": [name(o) for o in outs if o in slow]}
        if want <= set(res["once"]["never_change"]):
            res["fault"], fine, keep = "one value per cycle", slow, slow_keep
    good = want <= set(name(o) for o in fine)
    res["may_flicker"] = [
        name(o) for o in outs if o in fine and o not in firm and res["fault"] == "any value at any time"
    ]
    res["outputs_unchanged"] = [name(o) for o in outs if o in fine]
    res["outputs_that_differ"] = [name(o) for o in outs if o not in fine]
    if reset and lost_outs:
        seen = seen_wrong(nl, cells, reset, lost_outs, fixed, cycles)
        res["outputs_seen_wrong"] = [name(o) for o in lost_outs if o in seen]
        if any(name(o) in want for o in lost_outs) and res["fault"] == "one value per cycle":
            glitch = [o for o in lost_outs if name(o) in want]
            seen = seen_wrong(nl, cells, reset, glitch, fixed, max(cycles, 400), glitches=True)
            res["seen_wrong_with_glitches"] = [name(o) for o in glitch if o in seen]
    res["registers_that_differ"] = sorted(n for n in nl.ff if n not in cells and n not in keep)
    if may_differ is not None:
        res["others_that_differ"] = [n for n in res["registers_that_differ"] if n not in may_differ]
    res["invariants"] = len(keep) + len(nl.ff) - len(S.dirs)
    if part in nl.lanes and one_pulse(nl, solver):
        res.update(heal(nl, S, part, keep, fixed, solver))
    if reset and good:
        res["dead_since_power_on"] = not dead_since_power_on(nl, S, cells, keep, reset, fixed, solver)
    if good and res["fault"] == "any value at any time":  # a register that sampled something in motion may take a while to decide. And if it never did?
        still, _, keep, _ = lose(nl, S, cells, others, outs, fixed, solver, True, False)
        res["even_if_they_never_settle"] = want <= {name(o) for o in still} and not (
            res.get("dead_since_power_on") and dead_since_power_on(nl, S, cells, keep, reset, fixed, solver, False)
        )
    res["proved"] = res["fault"] if good else None
    res["verdict"] = "PASS" if good else "FAIL"
    res["broken"] = bool(want & set(res.get("outputs_seen_wrong", ())))
    res["seconds"] = round(time.time() - t0, 1)
    return res


NOT_LOOKED = "not checked. An input that comes and goes several times between two edges can do, through a set or a reset, what one pulse cannot"


def one_pulse(nl, solver):
    """An input can come and go many times between two edges, and there may be sets and resets that see it. Can they do something to two copies of
    the chip, in any state, that a single pulse does not? Then nothing is said about recovery or about single cells: it would leave cases out.
    The proofs do not need this, because each of their steps can be a pulse."""
    if not hasattr(nl, "simple"):
        g = Aig()
        first, second, a, b = new_inputs(nl, g), new_inputs(nl, g), 0, 0
        pulse = lambda st, inputs: step(nl, g, st, settle(nl, g, st, inputs), (0, 0))
        for _ in range(2 * bool(nl.quick)):
            st = {n: g.var() for n in nl.ff}
            one, two = pulse(st, first), pulse(st, second)
            both = pulse(one, second)
            a, b = (reduce(g.lor, (g.lxor(both[n], x[n]) for n in nl.quick), y) for x, y in ((one, a), (two, b)))
        nl.simple = not possible(g, [a, b], solver)
    return nl.simple


def heal(nl, S, part, keep, fixed, solver):
    """The part comes back with garbage in its registers."""
    mine = [n for n in nl.ff if nl.lane(n) == part]
    g = Aig()
    clock = Clock(nl, g)
    st = S.literals(g)
    left, after, given = list(mine), {}, []
    st2 = {n: st[n] if n in keep else g.var() for n in nl.ff}
    for t in range(3 * nl.phases):
        for tick in [(0, 0)] * bool(nl.quick) + [clock(t)]:  # a pulse in the inputs, for the sets and resets that see it, and the edge
            good = settle(nl, g, st, new_inputs(nl, g))
            nxt = step(nl, g, st, good, tick)
            diff = settle_diff(nl, g, st2, good, changed=[n for n in nl.ff if st2[n] != st[n]])
            st2, st = {**nxt, **step_diff(nl, g, st2, st, nxt, diff, good, tick)}, nxt
            given += shows(st, fixed)
        if (t + 1) % nl.phases:
            continue
        bad = false_goals(g, {n: (st[n], st2[n]) for n in left}, given, solver)
        after[(t + 1) // nl.phases] = len(left) - len(bad)
        left = [n for n in left if n in bad]
        if not left:
            break
    return {"heals_after_cycles": after, "never_heal_alone": sorted(left)}


def seen_wrong(nl, cells, reset, outs, fixed=(), cycles=60, W=384, seed=1, glitches=False):
    """What the induction cannot prove is not necessarily broken: the case it found may start from a state that the chip never reaches.
    This looks for a real example: from power-up with random registers, through reset, and then with `cells` giving many wrong bits
    in some runs and very few in others. With glitches=True they also change in the middle of the cycle, with a random delay in every
    input of every gate after them. Returns the outputs of `outs` that were seen to change or, without outputs, in how many of the W
    runs the assumptions held until the end."""
    g = Aig()
    rnd = random.Random(seed)
    st, st2 = {n: g.var() for n in nl.ff}, {n: g.var() for n in nl.ff}
    inp = new_inputs(nl, g)
    tick = (g.var(), g.var()) if nl.phases == 2 else (1, 1)
    mask, e = [], Late(g) if glitches else g
    good = settle(nl, g, st, inp)
    nxt = step(nl, g, st, good, tick)
    diff = settle_diff(nl, e, st2, good, changed=nl.ff, free=cells, mask=mask)
    new = step_diff(nl, e, st2, st, nxt, diff, good, tick)
    if glitches:
        diff, new = ({k: e.see(x) for k, x in d.items()} for d in (diff, new))
    nxt2 = {**nxt, **new}
    pin = lambda v, o: v.get(b := nl.ports[o[0]]["bits"][o[1]], good[b])
    nodes = g.cone([*nxt.values(), *nxt2.values(), *(f(d, o) for o in outs for f, d in ((pin, good), (pin, diff)))])
    mask, delay = set(mask), set(e.choose if glitches else ())
    rst, val = nl.held(reset)
    full = (1 << W) - 1
    levels = 12
    stop = [
        sum(1 << i for i in range(W) if i % levels <= k) for k in range(levels)
    ]  # run i has one wrong bit in every 2, 4, 8 ... 4096
    few = lambda: reduce(lambda r, k: r & (rnd.getrandbits(W) | stop[k - 1]), range(1, levels), rnd.getrandbits(W))
    now = {n: rnd.getrandbits(W) for n in nl.ff}
    bad = dict(now)
    seen, ok = set(), full
    calm, first = (
        sum(1 << i for i in range(W) if i // levels % 4 == 0),
        {},
    )  # in one of every four runs the inputs do not change
    for t in range((RESET + cycles) * nl.phases):
        hold = t < RESET * nl.phases
        v = {st[n] >> 1: now[n] for n in nl.ff}
        v.update({st2[n] >> 1: bad[n] for n in nl.ff})
        v.update(
            {
                x >> 1: r & ~calm | first.setdefault(x, r) & calm
                for x in inp.values()
                if x > 1
                for r in [rnd.getrandbits(W)]
            }
        )
        v[inp[rst] >> 1] = full if val == hold else 0
        if nl.phases == 2:
            v[tick[0] >> 1], v[tick[1] >> 1] = (0, full) if t & 1 else (full, 0)
        pick = lambda n: (
            v[n] if n in v else 0 if hold else few() if n in mask else rnd.getrandbits(W) if n in delay else 0
        )
        f = g.simulate(nodes, pick, W)
        if not hold:
            seen |= {o for o in outs if (f(pin(good, o)) ^ f(pin(diff, o))) & ok}
        now = {n: f(nxt[n]) for n in nl.ff}
        bad = dict(now) if hold else {n: f(nxt2[n]) for n in nl.ff}
        for n, x in fixed:
            ok &= now[n] ^ (0 if x else full) if t + 1 >= RESET * nl.phases else full
        if outs and len(seen) == len(outs):
            break
    return seen if outs else ok.bit_count()


def possible(g, given, solver):
    return bool(false_goals(g, {"x": (g.var(), 0)}, given, solver)) if any(l != 1 for l in given) else True


def influence(nl, bits):
    """The registers that can ever have a say in these nets."""
    seen, todo = set(), list(bits)
    while todo:
        n = nl.drv.get(todo.pop())
        if n and n not in seen:
            seen.add(n)
            t, con, out = nl.cells[n]
            todo += [b for p, b in con.items() if p not in out and b not in nl.clock_nets]
    return seen & nl.ffs


def attack(nl, S, hits, steps=4, solver="yices", must=None, skip=(), limit=1000):
    """hits: {name: (cells, registers)}. One accident at a time: during one cycle the outputs of those cells move, at any time and with any
    value, and those registers, which lost or gained a clock edge, end the cycle with anything stored. What can it do? It looks at the
    outputs, and at the registers that are still wrong `steps` cycles later and can have a say in an output (`skip`: those that a proof has
    already shown to be harmless, whatever they hold). Returns {name: (outputs, lasts)} for the ones that can do harm. lasts: something is
    wrong after that cycle. What is not reported is harmless for good. The search starts from any state of the healthy space, and some may
    be unreachable, so what is reported *may* do harm."""
    want = {o for x in must for o in nl.pins_of(x)} if must else set(nl.pins.values())
    outs = [
        (o, nl.ports[o[0]]["bits"][o[1]])
        for o in nl.pins.values()
        if nl.ports[o[0]]["direction"] == "output" and o in want
    ]
    watch = influence(nl, [b for o, b in outs]) - set(skip)
    g, found, same, ticks = Aig(), {}, {}, []
    clock = Clock(nl, g)
    pulses = bool(nl.quick)
    for t in range(
        steps * nl.phases + 1
    ):  # an input can also come and go between two edges, and an asynchronous reset sees it
        ticks += [(0, 0)] * pulses + [clock(t)]
    first = (1 + pulses) * nl.phases  # the steps of the cycle of the accident
    healthy, states = [], [S.literals(g)]
    for tick in ticks:
        healthy.append(settle(nl, g, states[-1], new_inputs(nl, g)))
        states.append(step(nl, g, states[-1], healthy[-1], tick))
    base = g.mark()
    for name, (cells, regs) in hits.items():
        if len(found) >= limit:
            break
        key = frozenset(cells), frozenset(regs)
        if key not in same:
            s2, now, after = states[0], {}, {}
            for t, tick in enumerate(ticks):
                e = Moving(g) if t < first else g
                changed = [x for x in nl.ff if s2[x] != states[t][x]] if s2 is not states[t] else ()
                diff = settle_diff(nl, e, s2, healthy[t], changed=changed, free=key[0] | key[1] if t < first else ())
                for o, b in outs:
                    if b in diff:
                        x = diff[b] if t < first else (diff[b], diff[b] ^ 1)
                        (now if t < first else after).update(
                            {("o", o, t, k): (healthy[t][b] ^ 1 ^ k, x[1 - k]) for k in (0, 1)}
                        )
                if t + 1 == len(ticks) or (not diff and s2 is states[t] and t + 1 >= first):
                    break
                new = step_diff(nl, e, s2, states[t], states[t + 1], diff, healthy[t], tick)
                if t < first:
                    new = {n: x[0] if x[0] == x[1] ^ 1 else g.var() for n, x in new.items()}
                    new.update({n: g.var() for n in key[1]})
                s2 = {**states[t + 1], **new} if new else states[t + 1]
            if s2 is not states[t]:
                after.update({("r", x): (states[t][x], s2[x]) for x in watch if s2[x] != states[t][x]})
            bad = [false_goals(g, x, (), solver, first=True) for x in (now, after)]
            same[key] = sorted({nl.pin_name(b[1]) for x in bad for b in x if b[0] == "o"}), bool(bad[1])
            same[key] = same[key] if any(bad) else None
            g.undo(base)
        if same[key]:
            found[name] = same[key]
    return found


def shared_attack(nl, S, shared, parts, limit=1000, **kw):
    """attack() on the cells of no part: a pulse in each gate, and a wrong edge in each cell of the clock tree. Returns (gates found, clock
    cells found, role of each cell). If a lane was proved to be expendable, whatever that proof lets differ is harmless here too.
    """
    role = {n: k for k, v in shared.items() for n in v}
    lanes = [r for r in parts if r["part"] in nl.lanes and r["verdict"] == "PASS"]
    skip = (
        set.intersection(
            *[set(r["registers_that_differ"]) | {n for n in nl.ff if nl.lane(n) == r["part"]} for r in lanes]
        )
        if lanes
        else set()
    )
    behind = defaultdict(set)  # registers behind each cell of the clock tree
    for n in nl.ff:
        t, con, out = nl.cells[n]
        for b in {b for p, b in con.items() if p not in out and b in nl.clock_nets}:
            while w := nl.drv.get(b):
                behind[w].add(n)
                b = nl.through(w)[0]
    gates = {n: ({n}, ()) for n in nl.cells if role.get(n, "clock tree") != "clock tree"}
    edges = {
        n: ({n}, behind[n]) for n in shared.get("clock tree", [])
    }  # its net may also be a pin, or the input of a gate
    return (
        attack(nl, S, gates, skip=skip, limit=limit, **kw),
        attack(nl, S, edges, skip=skip, limit=len(edges) + 1, **kw),
        role,
    )


def placement(def_file, lef_files):
    """{instance: (x0, y0, x1, y1)} in microns, and the die size."""
    size = {
        m[1]: (float(m[2]), float(m[3]))
        for f in lef_files
        for m in re.finditer(r"^MACRO (\S+).*?SIZE\s+([\d.]+)\s+BY\s+([\d.]+)", Path(f).read_text(), re.S | re.M)
    }
    t = content(def_file).decode()
    u = float(re.search(r"UNITS DISTANCE MICRONS (\d+)", t)[1])
    box = {}
    for n, c, x, y in re.findall(
        r"^\s*- (\S+) (\S+) .*?(?:PLACED|FIXED) \( (\d+) (\d+) \)",
        t[t.index("COMPONENTS") : t.index("END COMPONENTS")],
        re.M,
    ):
        w, h = size.get(c, (0.46, 2.72))
        box[n.replace("\\", "")] = (int(x) / u, int(y) / u, int(x) / u + w, int(y) / u + h)
    return box, [int(v) / u for v in re.search(r"DIEAREA \( (\d+) (\d+) \) \( (\d+) (\d+) \)", t).groups()]


def neighbours(things, limit):
    """things: {name: (parts, box)}. Every two that are around `limit` from each other, or closer, and that have no part in common: (one, the other, distance)."""
    grid = defaultdict(list)
    tall = max((b[3] - b[1] for _, b in things.values()), default=0)
    for n, (_, b) in things.items():
        for i in range(int(b[0] // limit), int(b[2] // limit) + 1):
            grid[i, int(b[1] // limit)].append(n)
    for n, (l, (x0, y0, x1, y1)) in things.items():
        for i in range(int(x0 // limit) - 1, int(x1 // limit) + 2):
            for j in range(int((y0 - limit - tall) // limit), int((y1 + limit) // limit) + 1):
                for m in grid.get((i, j), ()):
                    k, (u0, v0, u1, v1) = things[m]
                    if not k & l:
                        yield n, m, (max(0, u0 - x1, x0 - u1) ** 2 + max(0, v0 - y1, y0 - v1) ** 2) ** 0.5


def separation(nl, box, limit=20.0):
    """Distance between the cells of different parts, counting the buffers that the tools added. Returns the closest two, (distance, one, the other), what has
    a cell of another part closer than `limit`, {name: that cell}, and the antenna diodes that take a wire of one part inside another one, {diode: what it has close}.
    A diode close to a cell does no harm if the loss of a single part covers both."""
    here = lambda n: box.get(nl.inst.get(n, n))
    cells = {n: ({nl.lane_of[n]}, b) for n in nl.cells if n in nl.lane_of and (b := here(n))}
    best, near, inside = (limit, None, None), {}, {}
    for n, m, d in neighbours(cells, limit):
        if d < best[0] or not best[1]:
            best = d, n, m
        if d < limit:
            near[n] = m
    diodes = {n: (c, b) for n in nl.diodes if (c := nl.covered_by(n)) and (b := here(n))}
    for n, m, d in neighbours(cells | diodes, limit):
        if d < limit and n in diodes and m not in diodes:
            inside[n] = m
    for n, m, d in neighbours({n: x for n, x in diodes.items() if n not in inside}, limit):  # two diodes of two parts, both where they can be, but close to each other
        if d < limit:
            inside[n] = m
    return best, near, inside


def short(names, k=6):
    return ", ".join(names[:k]) + (f" ... ({len(names)})" if len(names) > k else "")


def parts_table(nl, clock):
    """One line for each group of parts with the same name but for the number or the letter."""
    regs, cells = Counter(nl.lane(n) for n in nl.ff), Counter(nl.lane(n) for n in nl.cells)
    ck = Counter(nl.lane(n) for n in clock)
    group = defaultdict(list)
    for p in nl.parts:
        group["lane" if p in nl.lanes else re.sub(r"\d+|(?<![a-z])[a-z]\b", "*", p)].append(p)
    span = lambda c, ps: "-".join(str(x) for x in sorted({min(c[p] for p in ps), max(c[p] for p in ps)}))
    for g, ps in group.items():
        names = "lanes " + ", ".join(ps) if g == "lane" else f"{len(ps)} x {g}" if len(ps) > 1 else ps[0]
        yield f"{names}: {span(cells, ps)} cells{' each' if len(ps) > 1 else ''}, {span(regs, ps)} registers, {span(ck, ps)} clock cells"


def options(argv):
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("netlist", nargs="+")
    a.add_argument("--liberty", action="append", required=True)
    a.add_argument("--top", required=True)
    a.add_argument(
        "--lane",
        default=r"u_lane_([abc])",
        help="regular expression over the names of the cells; group 1 is the lane. A cell called _1234_ takes the name of the net that it drives",
    )
    a.add_argument(
        "--part",
        action="append",
        default=[],
        help="the same, for other pieces that are meant to fail alone, one for each different value of its groups (columns of an ECC memory, for example)",
    )
    a.add_argument(
        "--shared",
        help="regular expression: cells with these names belong to no part, even if only one part touches them (a voter, for example)",
    )
    a.add_argument(
        "--tie",
        action="append",
        default=[],
        help="PIN=0 or PIN[3]=1: an input pin that keeps that value all along (a test mode that is off)",
    )
    a.add_argument("--only", help="check a single part")
    a.add_argument("--must", help="outputs that have to stay the same (default: all), comma separated")
    a.add_argument("--reset", help="for example rst_n=0")
    a.add_argument(
        "--assume",
        help="NET=0: regular expression over names of registers, nets or cell pins (cell.PIN); the registers that drive them are assumed to hold that value (to leave out a self-test mode)",
    )
    a.add_argument(
        "--may-differ",
        help="regular expression, like the one of --assume: the registers that are meant to differ when another part is lost, such as a count of faults. If another one can, it says which, and the exit code is 1",
    )
    a.add_argument("--attack", action="store_true", help="also look for cells of no part that can do harm on their own")
    a.add_argument("--limit", type=int, default=1000, help="stop that search after this many")
    a.add_argument(
        "--cycles", type=int, default=60, help="how long to simulate when looking for a real example of a failure"
    )
    a.add_argument("--def", dest="def_file", help="placed DEF: also measure the distance between parts")
    a.add_argument("--lef", nargs="*", default=[])
    a.add_argument("--distance", type=float, default=20.0, help="microns that should separate two parts")
    a.add_argument(
        "--solver",
        default=next(
            (s for s, b in (("yices", "yices-smt2"), ("bitwuzla", "bitwuzla"), ("z3", "z3")) if shutil.which(b)),
            "yices",
        ),
    )
    a.add_argument("--json", help="write the result in this file too")
    a.add_argument("--brief", action="store_true", help="one line for each part")
    a = a.parse_args(argv)
    if re.compile(a.lane).groups < 1:
        raise SystemExit("--lane needs a group ( ) around the name of the lane")
    return a


def main(argv=None):
    a = options(argv)
    with tempfile.TemporaryDirectory() as d:
        nl = Netlist(a.netlist, a.liberty, a.top, a.lane, d, a.shared, a.part, a.tie)
        if not any(p["direction"] == "output" for p in nl.ports.values()):
            raise SystemExit("the top module has no outputs: nothing to prove")
        must = a.must.split(",") if a.must else None
        if bad := [x for x in must or () if not any(nl.ports[p]["direction"] == "output" for p, i in nl.pins_of(x))]:
            raise SystemExit(f"--must: no output called {', '.join(sorted(bad))}")
        if a.only and a.only not in nl.parts:
            raise SystemExit(f"--only {a.only}: the parts are {', '.join(nl.parts)}")
        check_reset(nl, a.reset)
        fixed = registers_fixed(nl, a.assume)
        may_differ = {n for n, _ in nl.registers(a.may_differ)} if a.may_differ else None
        if a.may_differ and not may_differ:
            raise SystemExit(f"--may-differ: no register drives a net or a pin that matches {a.may_differ}")
        copies, ck, sh = nl.twins(), nl.clock_reach(), nl.shared()
        out = describe(nl, a, copies, ck, sh, fixed)
        t0 = time.time()
        S = healthy_space(nl, fixed, a.reset, a.solver)
        st = S.literals(Aig())
        pairs = [p for v in copies.values() for p in combinations([v[l] for l in sorted(v)], 2)]
        out.update(
            relations=len(nl.ff) - len(S.dirs),
            pairs_of_copies=len(pairs),
            pairs_that_agree=sum(st[x] == st[y] for x, y in pairs),
        )
        print(
            f"  healthy states: {len(nl.ff)} registers, and {out['relations']} relations between them that always hold; {out['pairs_that_agree']} of {len(pairs)} pairs of copies agree ({time.time() - t0:.1f} s)"
        )
        if fixed and a.reset:
            out["runs_that_meet_the_assumption"] = seen_wrong(nl, set(), a.reset, [], fixed, a.cycles)
        for l in [a.only] if a.only else nl.parts:
            if l in out["lanes_merged"]:
                continue
            r = check(nl, S, l, fixed, a.reset, a.solver, must, a.cycles, may_differ)
            out["parts"].append(r)
            say(r, l in nl.lanes, a.brief)
        spof, bad_clock, role = {}, {}, {}
        if a.attack and not one_pulse(nl, a.solver):
            a.attack = None
            print(f"\ncells in no part: {NOT_LOOKED}")
        if a.attack:
            spof, bad_clock, role = shared_attack(nl, S, sh, out["parts"], solver=a.solver, must=must, limit=a.limit)
            out["single_points"] = {
                n: {"cell": nl.cells[n][0], "role": role[n], "outputs": o, "lasts": last}
                for n, (o, last) in spof.items()
            }
            out["clock_single_points"] = {
                n: {"cell": nl.cells[n][0], "outputs": o, "lasts": last} for n, (o, last) in bad_clock.items()
            }
            say_attack(nl, sh, spof, bad_clock, role, a.limit)
    out["verdict"], text = verdict(a, out, bool(nl.alone))
    if more := sorted({n for p in out["parts"] for n in p.get("others_that_differ", ())}):
        text += f". Besides the registers of --may-differ, {len(more)} more can differ: {short(more)}"
    out["says"] = text
    if a.json:
        Path(a.json).write_text(json.dumps(out, indent=1))
    print("\nVERDICT:", text)
    return 0 if out["verdict"] == "PASS" and not more else 1


def describe(nl, a, copies, ck, sh, fixed):
    """What the netlist looks like before proving anything. Prints it, and returns the start of the JSON."""
    total = len(nl.cells)
    inpart = total - sum(map(len, sh.values()))
    loose = [n for n in ck if nl.lane(n) is None]
    cross = {n: sorted(p for p in ck[n] - {nl.lane(n)} if p) for n in ck if n not in loose and ck[n] != {nl.lane(n)}}
    gone = nl.merged()
    print(f"{a.top}: {total} cells, {len(nl.ff)} registers")
    for line in parts_table(nl, ck):
        print("  " + line)
    if a.tie or fixed:
        held = [f"{n} = {v}" for n, v in sorted(fixed)]
        print(
            f"  assumed all along: {', '.join(a.tie)}{'; ' * bool(a.tie and fixed)}{f'{len(held)} registers: {short(held, 8)}' if held else ''}"
        )
    if nl.edge_of:
        print(
            f"  uses both clock edges: {sum(1 for e in nl.edge_of.values() if not e)} registers on the rising one, {sum(nl.edge_of.values())} on the falling one"
        )
    print(
        f"  covered by the claim: {100 * inpart / total:.1f} % of the cells. In no part: "
        + (", ".join(f"{k} {len(v)}" for k, v in sorted(sh.items())) or "none")
    )
    if ck:
        print(
            f"  clock tree: {len(ck)} cells, "
            + (
                f"{len(loose)} of them in no part, because they feed several. One wrong edge there is outside the claim"
                if loose
                else "each of them inside the only part that it feeds" if not cross else "all of them in some part"
            )
        )
    if cross:
        some = [f"{n}, of {nl.lane(n)}, also feeds {', '.join(p)}" for n, p in sorted(cross.items())]
        print(
            f"  WARNING: {len(cross)} clock cells of one part feed others too, which are lost with it: {short(some, 3)}"
        )
    if gone:
        n = sum(1 for x in nl.lane_of.values() if x in gone)
        print(
            f"  WARNING: there is nothing left of lane {', '.join(gone)} but {n} buffers with its name: synthesis merged the copies"
        )
    if nl.alone:
        print(f"  WARNING: {len(nl.alone)} registers have no copy in every lane: {short(sorted(nl.alone))}")
    if len(nl.lanes) < 3:
        print(f"  WARNING: only {len(nl.lanes)} lane(s) left in the netlist. Were they merged?")
    if not a.reset:
        print("  WARNING: no --reset. The proof assumes that the lanes agree at the start, nobody checked it")
    wires, diodes, apart = nl.shared_wires(), {}, {}
    print(f"  wires from one part to another that several parts hear: {len(wires)}")
    if nl.diodes:
        on = lambda wires: sum(1 for b in nl.diodes.values() if b in wires)
        diodes = {"all": len(nl.diodes), "clock_pin": on(nl.clock_pin), "other_pins": on(nl.pin_nets - nl.clock_pin)}
    if a.def_file:
        best, near, inside = separation(nl, placement(a.def_file, a.lef)[0], a.distance)
        moved = [n for n in near if not nl.says(n)]
        apart = {"um": round(best[0], 1), "closer": near}
        print(
            "  distance between parts: "
            + (
                f"{best[0]:.1f} um at the closest point ({best[1]} - {best[2]}); {len(near)} cells closer than {a.distance:g} um, {len(moved)} of them buffers added by the tools"
                if best[1]
                else f"more than {a.distance:g} um"
            )
        )
        diodes |= {"inside_another_part": inside} if diodes else {}
    if diodes:
        print(f"  antenna diodes: {diodes['all']}, {diodes['clock_pin']} on the wire of the clock pin and {diodes['other_pins']} on those of other pins", end="")
        inside = diodes.get("inside_another_part")
        print(
            "" if inside is None
            else ". None hangs from a wire of one part inside another one" if not inside
            else f". {len(inside)} hang from a wire that one part drives and others hear, and are inside one of these: a particle there reaches two parts"
        )
    return {
        "top": a.top,
        "netlist_sha256": [hashlib.sha256(content(f)).hexdigest() for f in a.netlist],
        "cells": total,
        "registers": len(nl.ff),
        "covered_percent": round(100 * inpart / total, 1),
        "shared": {k: len(v) for k, v in sh.items()},
        "lanes": nl.lanes,
        "lanes_merged": gone,
        "registers_without_copies": sorted(nl.alone),
        "clock_cells": len(ck),
        "clock_cells_in_no_part": len(loose),
        "clock_cells_that_feed_other_parts": cross,
        "wires_heard_by_several_parts": wires,
        "distance_between_parts": apart,
        "antenna_diodes": diodes,
        "parts": [],
    }


def one_of(n, what, more=False):
    return f"one {what}" if n == 1 and not more else f"one of {n}{'+' if more else ''} {what}s"


def verdict(a, out, unmatched):
    """(PASS, GLITCH or FAIL, and the same in words)."""
    parts, spof, clock = out["parts"], out.get("single_points", {}), out.get("clock_single_points", {})
    what = "part" if a.part and a.only not in out["lanes"] else "lane"
    if out["lanes_merged"]:
        return (
            "FAIL",
            f"MERGED: of lane {', '.join(out['lanes_merged'])} only the names are left. This netlist is not triplicated",
        )
    if not all(r["verdict"] == "PASS" for r in parts) or len(out["lanes"]) < 3:
        text = (
            f"BROKEN: losing one {what} changes an output, seen in a run from reset"
            if any(r["broken"] for r in parts)
            else f"NOT PROVEN: losing one {what} may change an output"
        )
        return "FAIL", text + " (or the copies of some registers could not be matched, see the warning)" * bool(
            unmatched and len(out["lanes"]) >= 3
        )

    if out.get("runs_that_meet_the_assumption") == 0:
        return (
            "FAIL",
            f"NOTHING PROVED: the assumption held for {a.cycles} cycles in no simulated run, so there may be no real case behind the proof",
        )

    inner = [n for n, x in spof.items() if x["lasts"] and x["role"] != "input buffers"]
    pins = [n for n, x in spof.items() if x["role"] == "input buffers"]
    only = [n for n in spof if n not in inner and n not in pins]
    cut, still = a.attack and len(spof) >= a.limit, all(r["fault"] == "any value at any time" for r in parts)
    loose, others = out["clock_cells_in_no_part"], sum(out["shared"].values()) - out["shared"].get("clock tree", 0)
    text = f"{what} {a.only} can be lost" if a.only else f"any single {what} can be lost"
    text += (", with any value at any time" + ", clock included" * bool(out["clock_cells"] and not loose)) * still
    if a.reset:
        text += (
            ", even if it was dead when the power came on"
            if all(r["dead_since_power_on"] for r in parts)
            else ", once a healthy reset is over"
        )
    else:
        text += ", IF the lanes agree at the start"
    if not still:
        text += ", but only if its values change right after a clock edge: a GLITCH, a change in the middle of the cycle, may do harm"
    rest = ["The others were not checked"] * bool(a.only)
    if flicker := {
        o for r in parts for o in r["may_flicker"] if not a.must or {o, o.split("[")[0]} & set(a.must.split(","))
    }:
        rest.append(
            f"Right after a clock edge, {len(flicker)} pins may flicker while a register that sampled the lost part settles"
        )
    if inner:
        rest.append(
            f"But they share logic: a pulse in {one_of(len(inner), 'gate', cut)} may do harm that lasts"
        )
    elif cut:
        rest.append(f"The search for shared logic stopped at --limit {a.limit}: not proven")
    elif only:
        roles = short(sorted({spof[n]["role"] for n in only}))
        rest.append(
            f"Outside the parts, a pulse in {one_of(len(only), 'cell')} ({roles}) changes a pin while it lasts"
            + ", and nothing else" * (not pins and not clock)
        )
    if pins:
        rest.append(
            f"A pulse in {one_of(len(pins), 'input buffer')} is like a pulse on the pin: the chip may take it for real"
        )
    if clock:
        rest.append(
            f"But they share the clock: a wrong edge in {one_of(len(clock), 'buffer')} of its tree may do harm"
        )
    if not a.attack:
        rest += [f"{loose} clock cells feed several parts and are not covered"] * bool(loose)
        rest += [f"{others} cells in no part were not checked{' (--attack)' * (a.attack is False)}"] * bool(others)
    good = not inner and not cut and not clock
    return "PASS" if good and still else "GLITCH" if good else "FAIL", ". ".join([text, *rest])


def say_attack(nl, shared, spof, bad_clock, role, limit):
    gates = sum(len(v) for k, v in shared.items() if k != "clock tree")
    loose = shared.get("clock tree", ())
    lasts = sum(last for o, last in spof.values())
    print(
        f"\ncells in no part: a pulse, at any time of one cycle, is harmless in {gates - len(spof) if len(spof) < limit else '?'} of the {gates} gates. "
        + f"In {len(spof) - lasts} it changes a pin while it lasts, and in {lasts}{' or more' if len(spof) >= limit else ''} it may do harm that lasts"
    )
    for k in sorted({role[n] for n in spof}):
        some = [n for n in spof if role[n] == k]
        text = (
            lambda n: f"{n} ({nl.cells[n][0].split('__')[-1]}) -> {', '.join(spof[n][0]) or 'registers'}{', and it lasts' if spof[n][1] else ''}"
        )
        print(f"  {k}: {len(some)}   e.g. " + "; ".join(text(n) for n in some[:3])[:230])
    if loose:
        print(
            f"clock cells in no part: one wrong edge, at any time, is harmless in {len(loose) - len(bad_clock)} of the {len(loose)}"
            + (f". It may do harm in {len(bad_clock)}: {short(sorted(bad_clock))}" if bad_clock else "")
        )


def check_reset(nl, reset):
    if reset and nl.held(reset)[0] in nl.clock_pin:
        raise SystemExit(f"--reset {reset}: that pin is the clock, so no register would load while it is held")


def say(r, lane, brief=False):
    """The result of one part, in words."""
    wrong = r.get("outputs_seen_wrong")
    rest = [o for o in r["outputs_that_differ"] if o not in (wrong or ())]
    how = r["proved"] or "not proved"
    print(
        f"{'' if brief else chr(10)}{'lane' if lane else 'part'} {r['part']} lost: {r['verdict']}, {how}   ({r['free_signals']} signals, {r['rounds']} rounds, {r['seconds']} s)"
    )
    if brief:
        return
    print(f"  never change: {short(r['outputs_unchanged'], 12) or 'none'}")
    if wrong:
        print(f"  change:       {short(wrong, 12)}   (seen in a run from reset)")
    if rest:
        print(
            f"  can change:   {short(rest, 12)}"
            + (
                ""
                if wrong is None
                else "   (not proved, and not seen in any run either: it may need a state that the chip never reaches)"
            )
        )
    if r["may_flicker"]:
        print(
            f"  may flicker right after a clock edge, while a register that sampled the lost part settles: {short(r['may_flicker'], 12)}"
        )
    if r["fault"] == "one value per cycle":
        still = r["moving"]["never_change"]
        glitch = [o for o in r["outputs_unchanged"] if o not in still]
        seen = r.get("seen_wrong_with_glitches")
        print(
            f"  GLITCH: {short(glitch, 12)} may change if the part moves in the middle of a cycle"
            + (
                ""
                if seen is None
                else f"   (seen in a run from reset: {short(seen, 12)})" if seen else "   (not seen in any run)"
            )
        )
    if r["registers_that_differ"]:
        print(f"  registers outside that can differ: {short(r['registers_that_differ'])}")
        if "others_that_differ" in r:
            print(f"    besides the ones of --may-differ: {short(r['others_that_differ']) or 'none'}")
        if "even_if_they_never_settle" in r:
            print("  " + ("it holds even if those registers never settle to 0 or 1" if r["even_if_they_never_settle"] else "it supposes that those registers settle to 0 or 1 before the next edge"))
    if lane and "never_heal_alone" not in r:
        print(f"  recovery: {NOT_LOOKED}")
    elif lane:
        print(
            "  recovery: "
            + ", ".join(f"{n} registers after {c} cycle(s)" for c, n in r["heals_after_cycles"].items() if n)
            + (f"; still different after 3 cycles: {short(r['never_heal_alone'])}" if r["never_heal_alone"] else "")
        )


if __name__ == "__main__":
    sys.exit(main())
