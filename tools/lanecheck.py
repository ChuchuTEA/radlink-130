#!/usr/bin/env python3
"""lanecheck: can this gate-level netlist lose one whole TMR lane?

Takes the netlist that synthesis or place-and-route wrote (not the RTL), and the Liberty file of the cells. For each
lane X it builds two copies of the circuit. In the second one, every output of every cell of lane X is replaced by a
free variable: any value, any cycle, forever. Then it asks whether an output can ever differ.

  1. reset   the healthy lanes agree once reset has been held for a few cycles
  2. loss    from then on, losing lane X never changes an output. Proved by induction, so there is no cycle limit.
             The invariants are found automatically: assume that every register outside X keeps its value, and drop
             the ones the solver refutes until what is left proves itself (Houdini).
             What cannot be proved is looked for in simulation, from reset: "broken" if seen, "not proven" if not.
  3. heal    if lane X stops failing with garbage in all its registers, how many cycles until it agrees again
  4. shared  which cells belong to no lane. Those are outside the claim, and are listed instead of ignored.

    python lanecheck.py chip.nl.v --liberty cells.lib --top chip --lane 'u_lane_([abc])'

Needs yosys and one of yices-smt2 / bitwuzla / z3. It refuses netlists it cannot model: more than one clock, clock
gating, latches, inout or tri-state pins, floating nets. Both edges of the same clock are fine. Limits: clock edges are
ideal, all lanes sample the same input values, and no timing is modelled.
"""

import argparse, hashlib, heapq, json, random, re, shutil, subprocess, sys, tempfile, time
from collections import Counter, defaultdict
from functools import reduce
from itertools import combinations
from pathlib import Path


class Netlist:
    def __init__(self, files, liberty, top, lane, work, shared=None):
        self.work, self.top, self.liberty = Path(work), top, [str(Path(l).resolve()) for l in liberty]
        self.lib = "".join(f"read_liberty -overwrite -ignore_miss_func -ignore_miss_dir {l}\n" for l in self.liberty)
        flat = f"hierarchy -top {top}\nsetattr -mod -unset keep_hierarchy *\nsetattr -unset keep_hierarchy */c:*\nflatten\nwrite_json top.json\n"
        self.yosys(
            "load",
            self.lib.replace("read_liberty", "read_liberty -lib")
            + "".join(f"read_verilog {Path(f).resolve()}\n" for f in files)
            + flat
            + f"design -reset\n{self.lib}opt_merge -share_all\nwrite_json lib.json\n",
        )
        lib = json.loads((self.work / "lib.json").read_text())["modules"]
        top_m = json.loads((self.work / "top.json").read_text())["modules"][top]
        self.ports = top_m["ports"]
        self.nets = defaultdict(list)  # every name of each net
        for n, v in top_m["netnames"].items():
            for i, b in enumerate(v["bits"]):
                self.nets[b].append(n if len(v["bits"]) == 1 else f"{n}[{i}]")
        seq = {
            n for n, m in lib.items() if any(re.search(r"FF|LATCH|dff|latch", c["type"]) for c in m["cells"].values())
        }
        self.cells = {}  # name -> (type, {pin: bit}, {output pins})
        for n, c in top_m["cells"].items():
            if c["type"] not in lib and not any(c["connections"].values()):
                continue  # fill cells
            if c["type"] not in lib:
                raise SystemExit(
                    f"cell type {c['type']} ({n}) is not in the Liberty file, or has no function there (clock gates and macros are not modelled)"
                )
            d = {p: lib[c["type"]]["ports"][p]["direction"] for p in c["connections"] if p in lib[c["type"]]["ports"]}
            con = {p: b[0] for p, b in c["connections"].items() if b and p in d}
            if con:
                self.cells[n] = (c["type"], con, {p for p in con if d[p] == "output"})
        self.cells = {n: c for n, c in self.cells.items() if c[2]}  # fill, tap and antenna cells drive nothing
        self.ff = [n for n, c in self.cells.items() if c[0] in seq]
        self.ffs = set(self.ff)
        self.tag, self.keep_shared = re.compile(lane), re.compile(shared) if shared else None
        self.assign_lanes()
        self.lib_json = lib
        self.sane()
        self.compile()

    def yosys(self, name, script):
        (self.work / f"{name}.ys").write_text(script)
        r = subprocess.run(["yosys", "-q", f"{name}.ys"], cwd=self.work, capture_output=True, text=True)
        if r.returncode:
            raise SystemExit(r.stdout[-2000:] + r.stderr[-2000:])

    def through(self, n):
        """(input net, inverted?) if the cell is a buffer or an inverter, else None."""
        t, con, out = self.cells[n]
        m = self.lib_json[t]
        i = [p for p in con if p not in out]
        if len(i) != 1 or len(out) != 1 or n in self.ffs:
            return None
        b, inv = m["ports"][next(iter(out))]["bits"][0], False
        while b != m["ports"][i[0]]["bits"][0]:
            c = next((c for c in m["cells"].values() if b in c["connections"].get("Y", [])), None)
            if not c or c["type"] not in ("$_NOT_", "$_BUF_"):
                return None
            inv ^= c["type"] == "$_NOT_"
            b = c["connections"]["A"][0]
        return con[i[0]], inv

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

        def group(names, f):
            g = defaultdict(dict)
            for n in names:
                g[f(n, self.tag.search(n))].setdefault(self.lane_of[n], n)
            return g

        regs = [n for n in self.ff if self.tag.search(n)]
        first = {
            k: v
            for k, v in group(regs, lambda n, m: n[: m.start(1)] + "*" + n[m.end(1) :]).items()
            if len(v) == len(self.lanes)
        }
        done = {n for v in first.values() for n in v.values()}
        rest = group([n for n in regs if n not in done], lambda n, m: "*" + n[m.end(1) :])
        self.alone = [n for v in rest.values() if len(v) < len(self.lanes) for n in v.values()]
        return {**first, **rest}

    def assign_lanes(self):
        """By name. A cell without a tag (buffers added by the tools) joins a lane if only that lane reads it or, failing that,
        only that lane drives it, unless its name matches --shared. A repeater that takes the value of C to the vote of A is part
        of A: if it fails, only A sees it."""
        self.lane_of = {n: m[1] for n in self.cells if (m := self.tag.search(n))}
        self.lanes = sorted(set(self.lane_of.values()))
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
        if many:
            raise SystemExit(
                f"nets with more than one driver: {short(sorted(self.nets.get(b, [str(b)])[0] for b in many))}"
            )
        self.drv, self.use = {b: n for b, n in drv.items() if n}, use
        ext = {b for p in self.ports.values() for b in p["bits"]}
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

    def shared(self):
        """Cells of no lane, by role."""
        role = {}
        todo = list(self.clock_nets)
        while todo:
            n = self.drv.get(todo.pop())
            if n and n not in role:
                role[n] = "clock tree"
                todo += [b for p, b in self.cells[n][1].items() if p not in self.cells[n][2]]
        inp = {b for p in self.ports.values() if p["direction"] == "input" for b in p["bits"]}
        outp = {b for p in self.ports.values() if p["direction"] == "output" for b in p["bits"]}
        free = [n for n in self.cells if n not in self.lane_of]

        def spread():  # a buffer takes the role of the only thing it is attached to
            again = True
            while again:
                again = False
                for n in free:
                    if n in role or n in self.ffs:
                        continue
                    t, con, out = self.cells[n]
                    buf = self.through(n)
                    vote = {self.lane(self.drv.get(b, "")) for p, b in con.items() if p not in out} >= set(self.lanes)
                    src = {
                        "input buffers" if b in inp else role.get(self.drv.get(b))
                        for p, b in con.items()
                        if p not in out and isinstance(b, int)
                    }
                    dst = {role.get(u) for p in out for u in self.use[con[p]]} | (
                        {"output vote and buffers"} if any(con[p] in outp for p in out) else set()
                    )
                    for k in ((src, dst) if buf else (dst,) if vote else ()):
                        if len(k) == 1 and None not in k and k != {"clock tree"}:
                            role[n] = k.pop()
                            again = True
                            break

        spread()
        for n in free:
            if "." in n and n not in role:
                role[n] = "block " + n.split(".")[0]
        spread()
        r = defaultdict(list)
        for n in free:
            r[role.get(n, "other")].append(n)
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
        """Registers that drive, directly or through buffers, a net or a cell pin (cell.PIN) with that name. Synthesis renames nets, not voters."""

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
            b for n, (t, con, out) in self.cells.items() for p, b in con.items() if re.search(pattern, f"{n}.{p}")
        }
        res = {r for b in hit if (r := up(b))}
        return sorted(res)

    # ---- The logic, for the engine ----
    OPS = {
        "$_NOT_": lambda g, a: a ^ 1,
        "$_BUF_": lambda g, a: a,
        "$_AND_": lambda g, a, b: g.land(a, b),
        "$_NAND_": lambda g, a, b: g.land(a, b) ^ 1,
        "$_OR_": lambda g, a, b: g.lor(a, b),
        "$_NOR_": lambda g, a, b: g.lor(a, b) ^ 1,
        "$_XOR_": lambda g, a, b: g.lxor(a, b),
        "$_XNOR_": lambda g, a, b: g.lxor(a, b) ^ 1,
        "$_ANDNOT_": lambda g, a, b: g.land(a, b ^ 1),
        "$_ORNOT_": lambda g, a, b: g.lor(a, b ^ 1),
        "$_MUX_": lambda g, a, b, s: g.mux(s, b, a),
    }

    def compile(self):
        """Sorts the cells so that each one comes after those that drive it, and turns each cell type into a short list of gates."""
        self.prog = {t: self.gates(t) for t in {c[0] for c in self.cells.values()}}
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

    def gates(self, t):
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

    def cell(self, g, n, val, q=None):
        """({output pin: literal}, next state) of one cell. val(net) gives its inputs; q is the state if it is a register."""
        t, con, out = self.cells[n]
        p = self.prog[t]
        w = []

        def run(code):
            for c in code:
                k = c[0]
                if k == "pin":
                    w.append(val(con[c[1]]))
                elif k == "q":
                    w.append(vis)
                elif k == "const":
                    w.append(int(c[1]))
                else:
                    w.append(self.OPS[k](g, *[w[i] for i in c[1:]]))

        vis = q
        if p["ff"]:
            if p["ff"]["async"]:  # what the pin shows while set or reset are active
                last = max(i for i, _, _ in p["ff"]["async"]) + 1
                run(p["code"][:last])
                for i, high, v in reversed(p["ff"]["async"]):
                    vis = g.mux(w[i] if high else w[i] ^ 1, v, vis)
                del w[:]
            run(p["code"][: p["n"]])
        else:
            run(p["code"])
        return {x: w[p["out"][x]] for x in out if x in p["out"]}, vis

    def data(self, g, n, val, q, tick=1):
        """Next state of a register."""
        t, con, out = self.cells[n]
        p = self.prog[t]
        w = []
        _, vis = self.cell(g, n, val, q)
        for c in p["code"]:
            k = c[0]
            w.append(
                val(con[c[1]])
                if k == "pin"
                else vis if k == "q" else int(c[1]) if k == "const" else self.OPS[k](g, *[w[i] for i in c[1:]])
            )
        d = g.mux(tick, w[p["ff"]["d"]], vis)
        for i, high, v in reversed(p["ff"]["async"]):
            d = g.mux(w[i] if high else w[i] ^ 1, v, d)
        return d

    def q(self, n):
        t, con, out = self.cells[n]
        return con[next((p for p in ("Q", "QN", "Q_N") if p in out), sorted(out)[0])]


class Aig:
    """And-inverter graph. A literal is 2*node + sign; 0 is false, 1 is true. Equal logic over equal inputs is the same literal."""

    def __init__(self):
        self.a, self.b, self.memo = [0], [0], {}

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


CMD = {"yices": ["yices-smt2", "--incremental"], "bitwuzla": ["bitwuzla"], "z3": ["z3", "-smt2", "-in"]}


def false_goals(g, pairs, given=(), solver="yices", first=False):
    """pairs: {name: (literal, literal)}. Which pairs can differ while every literal in `given` is true? What has the same structure is
    equal and needs no solver. Random patterns find most of the rest, and the solver settles what is left. first: stop at one example.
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

    def drop(values, w):
        f = g.simulate(nodes, values, w)
        ok = (1 << w) - 1
        for l in given:
            ok &= f(l)
        hit = {k for k, (x, y) in left.items() if (f(x) ^ f(y)) & ok}
        for k in hit:
            del left[k]
        bad.update(hit)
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
    val = lambda b: v[b] if b in v else healthy[b]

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
        o = {p: g.var() for p in sorted(nl.cells[n][2])} if n in free else nl.cell(g, n, val, state.get(n))[0]
        for p, x in o.items():
            if n in free and mask is not None:
                mask.append(x >> 1)
                x = g.lxor(healthy[con[p]], x)
            if n in flip:
                x = g.lxor(x, flip[n].get(p, 0))
            if healthy[con[p]] != x:
                v[con[p]] = x
                push(nl.use.get(con[p], ()))
    return v


def step(nl, g, state, nets, tick):
    """Next state of the healthy copy."""
    return {n: nl.data(g, n, nets.__getitem__, state[n], tick[nl.edge_of.get(n, 0)]) for n in nl.ff}


def step_diff(nl, g, state, good_state, good_next, diff, healthy, tick):
    """Next state of the second copy: only the registers that see something different are computed."""
    val = lambda b: diff[b] if b in diff else healthy[b]
    new = dict(good_next)
    for n in {u for b in diff for u in nl.use.get(b, ()) if u in nl.ffs} | {
        n for n in nl.ff if state[n] != good_state[n]
    }:
        new[n] = nl.data(g, n, val, state[n], tick[nl.edge_of.get(n, 0)])
    return new


class Clock:
    """One step is one clock cycle, or one edge if the chip uses both. order=True: rising and falling edges take turns, and either can
    come first. order=False: in each step any of them may come, or both, or none. That covers every real sequence, so a proof holds.
    """

    def __init__(self, nl, g, order=True):
        self.nl, self.g, self.order, self.ph = nl, g, order, g.var() if nl.phases == 2 else None

    def __call__(self, t):
        if self.nl.phases == 1:  # an asynchronous set or reset can come and go between two edges
            e = (
                1
                if self.order or not any(self.nl.prog[self.nl.cells[n][0]]["ff"]["async"] for n in self.nl.ff)
                else self.g.var()
            )
            return (e, e)
        return (self.ph ^ (t & 1) ^ 1, self.ph ^ (t & 1)) if self.order else (self.g.var(), self.g.var())


def new_inputs(nl, g, fixed=()):
    v = {b: g.var() for d in nl.ports.values() if d["direction"] == "input" for b in d["bits"] if isinstance(b, int)}
    v.update(dict(fixed))
    return v


def same_state(nl, g, pairs, fixed=()):
    """A variable for each register of the healthy copy. Registers that are known to agree get the same one."""
    up = {n: n for n in nl.ff}

    def find(n):
        while up[n] != n:
            up[n] = up[up[n]]
            n = up[n]
        return n

    for a, b in pairs:
        up[find(a)] = find(b)
    var = {find(n): g.var() for n in nl.ff if find(n) == n}
    for n, v in fixed:
        if var[find(n)] == v ^ 1:
            raise SystemExit("--assume asks for different values in copies of the same register")
        var[find(n)] = v
    return {n: var[find(n)] for n in nl.ff}


def check(nl, lost, assume=None, reset=None, solver="yices", must=None, say=print):
    """The whole check for one lane. Returns a dictionary with the verdict."""
    t0 = time.time()
    fixed = []
    if assume:  # "net name regex=0": a mode the proof leaves out, such as a self-test
        pat, val = assume.rsplit("=", 1)
        if val not in ("0", "1"):
            raise SystemExit("--assume: the value has to be 0 or 1")
        fixed = [(n, int(val) ^ inv) for n, inv in nl.registers(pat)]
        if not fixed:
            raise SystemExit(f"--assume: no register drives a net or a pin that matches {pat}")
    # in the healthy copy, the three lanes hold the same value
    same = [p for v in nl.twins().values() for p in combinations([v[l] for l in sorted(v)], 2)]
    outs = [(p, j) for p, d in nl.ports.items() if d["direction"] == "output" for j in range(len(d["bits"]))]
    name = lambda o: o[0] if len(nl.ports[o[0]]["bits"]) == 1 else f"{o[0]}[{o[1]}]"
    res = {"lane": lost, "cells_in_lane": sum(1 for n in nl.cells if nl.lane(n) == lost), "registers": len(nl.ff)}
    shows = lambda st, f: [st[n] ^ v ^ 1 for n, v in f]  # literals that say "the assumption holds in this state"

    # 1. After reset the lanes agree. It does not depend on the lane that is lost, so it is done once
    if reset and not hasattr(nl, "after_reset"):
        pin, _, val = reset.partition("=")
        if (
            pin not in nl.ports
            or nl.ports[pin]["direction"] != "input"
            or len(nl.ports[pin]["bits"]) != 1
            or val not in ("0", "1")
        ):
            raise SystemExit(f"--reset {reset}: expected INPUT=0 or INPUT=1")
        if nl.ports[pin]["bits"][0] in nl.clock_pin:
            raise SystemExit(f"--reset {reset}: that pin is the clock, so no register would load while it is held")
        g = Aig()
        clock = Clock(nl, g)
        st = {n: g.var() for n in nl.ff}
        given = shows(st, fixed)
        for t in range(10 * nl.phases):
            st = step(nl, g, st, settle(nl, g, st, new_inputs(nl, g, [(nl.ports[pin]["bits"][0], int(val))])), clock(t))
            given += shows(st, fixed)
        if not possible(g, given, solver):
            raise SystemExit("the assumptions (--reset, --assume) contradict the circuit: nothing would be proved")
        bad = false_goals(g, {p: (st[p[0]], st[p[1]]) for p in same}, given, solver)
        nl.after_reset = [p for p in same if p not in bad]
    pairs = list(nl.after_reset) if reset else list(same)
    res["agree_after_reset"] = len(pairs) if reset else None

    # 2. Losing the lane. Suppose that everything outside it keeps its value, look for what can break, drop it, and repeat
    keep = {n for n in nl.ff if nl.lane(n) != lost}
    mine = [n for n in nl.ff if nl.lane(n) == lost]
    cells = {n for n in nl.cells if nl.lane(n) == lost}
    rounds = 0
    stopped = {n for n in nl.ff if lost in nl.clocked_by.get(n, ())}
    keep -= stopped
    cells |= stopped  # without that lane these registers have no clock
    res["free_signals"] = sum(len(nl.cells[n][2]) for n in cells)
    fine = set(outs)
    while True:
        rounds += 1
        g = Aig()
        st = same_state(nl, g, pairs, fixed)
        st2 = {n: st[n] if n in keep else g.var() for n in nl.ff}
        tick = Clock(nl, g, order=False)(0)
        good = settle(nl, g, st, new_inputs(nl, g))
        nxt = step(nl, g, st, good, tick)
        given = shows(nxt, fixed)
        diff = settle_diff(nl, g, st2, good, changed=[n for n in nl.ff if st2[n] != st[n]], free=cells)
        nxt2 = step_diff(nl, g, st2, st, nxt, diff, good, tick)
        if rounds == 1 and fixed and not possible(g, given, solver):
            raise SystemExit("the assumptions (--reset, --assume) contradict the circuit: nothing would be proved")
        pin = lambda v, o: v.get(b := nl.ports[o[0]]["bits"][o[1]], good[b])
        goals = {("s", *p): (nxt[p[0]], nxt[p[1]]) for p in pairs}
        goals.update({("r", n): (nxt[n], nxt2[n]) for n in keep})
        goals.update({("o", *o): (pin(good, o), pin(diff, o)) for o in fine})
        bad = false_goals(g, {k: p for k, p in goals.items() if k[0] != "o"}, given, solver) | false_goals(
            g, {k: p for k, p in goals.items() if k[0] == "o"}, (), solver
        )  # the pins show what the inputs do between two edges, when the next state is not decided yet
        pairs = [p for p in pairs if ("s", *p) not in bad]
        keep -= {b[1] for b in bad if b[0] == "r"}
        fine -= {b[1:] for b in bad if b[0] == "o"}
        if not any(b[0] != "o" for b in bad):
            break
    res["outputs_unchanged"] = [name(o) for o in outs if o in fine]
    res["outputs_that_differ"] = [name(o) for o in outs if o not in fine]
    lost_outs = [o for o in outs if o not in fine]
    if reset and lost_outs:
        seen = seen_wrong(nl, cells, reset, lost_outs, fixed)
        res["outputs_seen_wrong"] = [name(o) for o in lost_outs if o in seen]
    res["registers_that_differ"] = sorted(n for n in nl.ff if nl.lane(n) != lost and n not in keep)
    res["pairs"] = pairs
    res["invariants"], res["rounds"] = len(pairs) + len(keep), rounds

    # 3. The lane comes back with garbage in its registers
    g = Aig()
    clock = Clock(nl, g)
    st = same_state(nl, g, pairs, fixed)
    left, heal, given = list(mine), {}, []
    st2 = {n: st[n] if n in keep else g.var() for n in nl.ff}
    for t in range(3 * nl.phases):
        good = settle(nl, g, st, new_inputs(nl, g))
        tick = clock(t)
        nxt = step(nl, g, st, good, tick)
        diff = settle_diff(nl, g, st2, good, changed=[n for n in nl.ff if st2[n] != st[n]])
        st2, st = step_diff(nl, g, st2, st, nxt, diff, good, tick), nxt
        given += shows(st, fixed)
        if (t + 1) % nl.phases:
            continue
        bad = false_goals(g, {n: (st[n], st2[n]) for n in left}, given, solver)
        heal[(t + 1) // nl.phases] = len(left) - len(bad)
        left = [n for n in left if n in bad]
        if not left:
            break
    res["heals_after_cycles"], res["registers_in_lane"], res["never_heal_alone"] = heal, len(mine), sorted(left)
    want = {
        y
        for x in must or [name(o) for o in outs]
        for y in ([name((x, j)) for j in range(len(nl.ports[x]["bits"]))] if x in nl.ports else [x])
    }
    res["verdict"] = "PASS" if want <= set(res["outputs_unchanged"]) else "FAIL"
    res["broken"] = bool(want & set(res.get("outputs_seen_wrong", ())))
    res["seconds"] = round(time.time() - t0, 1)
    return res


def seen_wrong(nl, cells, reset, outs, fixed=(), cycles=60, W=384, seed=1):
    """What the induction cannot prove is not necessarily broken: the case it found may start from a state that the chip never reaches.
    This looks for a real example: from power-up with random registers, through reset, and then with `cells` giving many wrong bits
    in some runs and very few in others. Returns the outputs of `outs` that were seen to change."""
    g = Aig()
    rnd = random.Random(seed)
    st, st2 = {n: g.var() for n in nl.ff}, {n: g.var() for n in nl.ff}
    inp = new_inputs(nl, g)
    tick = (g.var(), g.var()) if nl.phases == 2 else (1, 1)
    mask = []
    good = settle(nl, g, st, inp)
    nxt = step(nl, g, st, good, tick)
    diff = settle_diff(nl, g, st2, good, changed=nl.ff, free=cells, mask=mask)
    nxt2 = step_diff(nl, g, st2, st, nxt, diff, good, tick)
    pin = lambda v, o: v.get(b := nl.ports[o[0]]["bits"][o[1]], good[b])
    nodes = g.cone([*nxt.values(), *nxt2.values(), *(f(d, o) for o in outs for f, d in ((pin, good), (pin, diff)))])
    mask = set(mask)
    name, _, val = reset.partition("=")
    rst = nl.ports[name]["bits"][0]
    full = (1 << W) - 1
    levels = 12
    stop = [
        sum(1 << i for i in range(W) if i % levels <= k) for k in range(levels)
    ]  # run i has one wrong bit in every 2, 4, 8 ... 4096
    few = lambda: reduce(lambda r, k: r & (rnd.getrandbits(W) | stop[k - 1]), range(1, levels), rnd.getrandbits(W))
    now = {n: rnd.getrandbits(W) for n in nl.ff}
    bad = dict(now)
    seen, ok = set(), full
    for t in range((10 + cycles) * nl.phases):
        hold = t < 10 * nl.phases
        v = {st[n] >> 1: now[n] for n in nl.ff}
        v.update({st2[n] >> 1: bad[n] for n in nl.ff})
        v.update({x >> 1: rnd.getrandbits(W) for x in inp.values() if x > 1})
        v[inp[rst] >> 1] = full if (val == "1") == hold else 0
        if nl.phases == 2:
            v[tick[0] >> 1], v[tick[1] >> 1] = (0, full) if t & 1 else (full, 0)
        f = g.simulate(nodes, lambda n: v[n] if n in v else 0 if hold or n not in mask else few(), W)
        if not hold:
            seen |= {o for o in outs if (f(pin(good, o)) ^ f(pin(diff, o))) & ok}
        now = {n: f(nxt[n]) for n in nl.ff}
        bad = dict(now) if hold else {n: f(nxt2[n]) for n in nl.ff}
        for n, x in fixed:
            ok &= now[n] ^ (0 if x else full)
        if len(seen) == len(outs):
            break
    return seen


def possible(g, given, solver):
    return bool(false_goals(g, {"x": (g.var(), 0)}, given, solver)) if any(l != 1 for l in given) else True


def attack(nl, cells, steps=4, solver="yices", must=None, skip=(), limit=1000, pairs=()):
    """Single points of failure: which of these cells can do harm with one wrong value that lasts one cycle?
    Harm is a pin that changes, or a register that is still wrong `steps` cycles later (`skip`: registers that are meant to
    remember the event, such as error counters). If neither happens the chip is back where it was, so a cell that is not
    reported is harmless for good (for a wrong value taken at one clock edge). The search starts from any state in which the lanes agree. Some of those states may be
    unreachable, so a cell that is reported *may* do harm: confirm it by simulation."""
    outs = [
        (p, j)
        for p, d in nl.ports.items()
        if d["direction"] == "output"
        for j in range(len(d["bits"]))
        if not must or p in must or f"{p}[{j}]" in must
    ]
    found = {}
    skip = set(skip)
    ph = nl.phases
    g = Aig()
    clock = Clock(nl, g)
    st = same_state(nl, g, pairs)
    healthy, states, ticks = [], [st], []
    for t in range(steps * ph + 1):
        healthy.append(settle(nl, g, states[-1], new_inputs(nl, g)))
        ticks.append(clock(t))
        if t < steps * ph:
            states.append(step(nl, g, states[-1], healthy[-1], ticks[-1]))
    base = g.mark()
    pin = lambda v, t, o: v.get(b := nl.ports[o[0]]["bits"][o[1]], healthy[t][b])
    for n in [n for n in nl.cells if n in set(cells)]:
        if len(found) >= limit:
            break
        longer = (
            g.var() if ph == 2 else 0
        )  # with both edges in use, the wrong value may be seen by one of them or by both
        pick = {p: g.var() if len(nl.cells[n][2]) > 1 else 1 for p in nl.cells[n][2]}
        s2, goals = states[0], {}
        for t in range(steps * ph + 1):
            wrong = 1 if t == 0 else longer if t < ph else 0
            diff = settle_diff(
                nl,
                g,
                s2,
                healthy[t],
                changed=[x for x in nl.ff if s2[x] != states[t][x]] if s2 is not states[t] else (),
                flip={n: {p: g.land(x, wrong) for p, x in pick.items()}} if wrong else {},
            )
            for o in outs:
                a, b = pin({}, t, o), pin(diff, t, o)
                if a != b:
                    goals["o", o[0], o[1], t] = (a, b)
            if t == steps * ph or (not diff and s2 is states[t] and not (t + 1 < ph)):
                break
            s2 = step_diff(nl, g, s2, states[t], states[t + 1], diff, healthy[t], ticks[t])
            if all(s2[x] == states[t + 1][x] for x in nl.ff):
                s2 = states[t + 1]
        else:
            t = steps * ph
        if s2 is not states[t]:
            goals.update({("r", x): (states[t][x], s2[x]) for x in nl.ff if x not in skip and s2[x] != states[t][x]})
        bad = false_goals(g, goals, (), solver, first=True)
        if bad:
            found[n] = sorted({b[1] for b in bad if b[0] == "o"}) or ["state"]
        g.undo(base)
    return found


def placement(def_file, lef_files):
    """{instance: (x0, y0, x1, y1)} in microns, and the die size."""
    size = {
        m[1]: (float(m[2]), float(m[3]))
        for f in lef_files
        for m in re.finditer(r"^MACRO (\S+).*?SIZE\s+([\d.]+)\s+BY\s+([\d.]+)", Path(f).read_text(), re.S | re.M)
    }
    t = Path(def_file).read_text()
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


def separation(nl, box, limit=20.0):
    """Distance between cells of different lanes, counting the buffers that the tools added. Returns the smallest one and the cells closer than `limit`."""
    grid, best, near = defaultdict(list), (1e9, None, None), set()
    tall = max((y1 - y0 for _, y0, _, y1 in box.values()), default=0)
    mine = [(n, nl.lane_of[n], box[n]) for n in nl.cells if n in nl.lane_of and n in box]
    for c in mine:
        for i in range(int(c[2][0] // limit), int(c[2][2] // limit) + 1):
            grid[i, int(c[2][1] // limit)].append(c)
    for n, l, (x0, y0, x1, y1) in mine:
        for i in range(int(x0 // limit) - 1, int(x1 // limit) + 2):
            for j in range(int((y0 - limit - tall) // limit), int((y1 + limit) // limit) + 1):
                for m, k, (u0, v0, u1, v1) in grid.get((i, j), ()):
                    if k != l:
                        d = (max(0, u0 - x1, x0 - u1) ** 2 + max(0, v0 - y1, y0 - v1) ** 2) ** 0.5
                        if d < best[0]:
                            best = (d, n, m)
                        if d < limit:
                            near.add(n)
    return (best if best[1] else (limit, None, None)), near


def shared_attack(nl, shared, lanes, **kw):
    """attack() on the shared cells, with what the lane proofs left established. Returns (found, role of each cell)."""
    sus = [n for k, v in shared.items() if k != "clock tree" for n in v]
    role = {n: k for k, v in shared.items() for n in v}
    skip = (
        set.intersection(
            *[set(r["registers_that_differ"]) | {n for n in nl.ff if nl.lane(n) == r["lane"]} for r in lanes]
        )
        if lanes
        else set()
    )
    return attack(nl, sus, skip=skip, pairs=sorted({p for r in lanes for p in r["pairs"]}), **kw), role, sus


def short(names, k=6):
    return ", ".join(names[:k]) + (f" ... ({len(names)})" if len(names) > k else "")


def main(argv=None):
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("netlist", nargs="+")
    a.add_argument("--liberty", action="append", required=True)
    a.add_argument("--top", required=True)
    a.add_argument(
        "--lane", default=r"u_lane_([abc])", help="regular expression over instance names; group 1 is the lane"
    )
    a.add_argument(
        "--shared",
        help="regular expression: cells with these names belong to no lane, even if only one lane touches them (a voter, for example)",
    )
    a.add_argument("--only", help="check a single lane")
    a.add_argument("--must", help="outputs that have to stay the same (default: all), comma separated")
    a.add_argument("--reset", help="for example rst_n=0")
    a.add_argument(
        "--assume",
        help="NET=0: regular expression over names of nets or cell pins; the registers that drive them are assumed to hold that value (to leave out a self-test mode)",
    )
    a.add_argument(
        "--attack", action="store_true", help="also look for shared cells that are a single point of failure"
    )
    a.add_argument("--limit", type=int, default=1000, help="stop that search after this many")
    a.add_argument("--def", dest="def_file", help="placed DEF: also measure the distance between lanes")
    a.add_argument("--lef", nargs="*", default=[])
    a.add_argument("--distance", type=float, default=20.0, help="microns that should separate two lanes")
    a.add_argument(
        "--solver",
        default=next(
            (s for s, b in (("yices", "yices-smt2"), ("bitwuzla", "bitwuzla"), ("z3", "z3")) if shutil.which(b)),
            "yices",
        ),
    )
    a.add_argument("--json")
    a = a.parse_args(argv)
    if re.compile(a.lane).groups < 1:
        raise SystemExit("--lane needs a group ( ) around the name of the lane")
    with tempfile.TemporaryDirectory() as d:
        nl = Netlist(a.netlist, a.liberty, a.top, a.lane, d, a.shared)
        sh = nl.shared()
        total = len(nl.cells)
        regs = Counter(nl.lane(n) for n in nl.ff)
        inlane = total - sum(map(len, sh.values()))
        print(
            f"{a.top}: {total} cells, {len(nl.ff)} registers | lanes "
            + ", ".join(
                f"{l}: {sum(1 for n in nl.cells if nl.lane(n) == l)} cells, {regs[l]} registers" for l in nl.lanes
            )
        )
        if a.assume:
            print(f"  assumed all along: {a.assume}")
        if nl.edge_of:
            print(
                f"  uses both clock edges: {sum(1 for e in nl.edge_of.values() if not e)} registers on the rising one, {sum(nl.edge_of.values())} on the falling one"
            )
        print(
            f"  covered by the claim: {100 * inlane / total:.1f} % of the cells. Shared, not covered: "
            + (", ".join(f"{k} {len(v)}" for k, v in sorted(sh.items())) or "none")
        )
        ck = nl.clock_reach()
        wide = [n for n, l in ck.items() if len(l - {None}) > 1]
        if ck:
            print(
                f"  clock tree: {len(ck)} cells, {len(wide)} of them feed registers of more than one lane. One wrong edge there is outside the claim"
            )
        outputs = {
            x
            for p, d in nl.ports.items()
            if d["direction"] == "output"
            for x in [p, *(f"{p}[{j}]" for j in range(len(d["bits"])))]
        }
        if not outputs:
            raise SystemExit("the top module has no outputs: nothing to prove")
        if a.must and (bad := set(a.must.split(",")) - outputs):
            raise SystemExit(f"--must: no output called {', '.join(sorted(bad))}")
        if a.only and a.only not in nl.lanes:
            raise SystemExit(f"--only {a.only}: the lanes are {', '.join(nl.lanes)}")
        if not a.reset:
            print("  WARNING: no --reset. The proof assumes that the lanes agree at the start, nobody checked it")
        nl.twins()
        if nl.alone:
            print(f"  WARNING: {len(nl.alone)} registers have no copy in every lane: {short(sorted(nl.alone))}")
        if len(nl.lanes) < 3:
            print(f"  WARNING: only {len(nl.lanes)} lane(s) left in the netlist. Were they merged?")
        if a.def_file:
            best, near = separation(nl, placement(a.def_file, a.lef)[0], a.distance)
            moved = [n for n in near if not nl.tag.search(n)]
            print(
                f"  distance between lanes: "
                + (
                    f"{best[0]:.1f} um at the closest point ({best[1]} - {best[2]}); {len(near)} cells closer than {a.distance:g} um, {len(moved)} of them buffers added by the tools"
                    if best[1]
                    else f"more than {a.distance:g} um"
                )
            )
        out = {
            "top": a.top,
            "netlist_sha256": [hashlib.sha256(Path(f).read_bytes()).hexdigest() for f in a.netlist],
            "cells": total,
            "registers": len(nl.ff),
            "covered_percent": round(100 * inlane / total, 1),
            "shared": {k: len(v) for k, v in sh.items()},
            "clock_cells": len(ck),
            "clock_cells_feeding_several_lanes": len(wide),
            "lanes": [],
        }
        for l in ([a.only] if a.only else nl.lanes):
            r = check(nl, l, a.assume, a.reset, a.solver, a.must.split(",") if a.must else None)
            out["lanes"].append(r)
            print(
                f"\nlane {l} lost: {r['verdict']}   ({r['free_signals']} signals free, {r['invariants']} invariants, {r['rounds']} rounds, {r['seconds']} s)"
            )
            print(f"  never change: {short(r['outputs_unchanged'], 12) or 'none'}")
            wrong = r.get("outputs_seen_wrong")
            rest = [o for o in r["outputs_that_differ"] if o not in (wrong or ())]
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
            if r["registers_that_differ"]:
                print(f"  registers outside the lane that can differ: {short(r['registers_that_differ'])}")
            print(
                "  recovery: "
                + ", ".join(f"{n} registers after {c} cycle(s)" for c, n in r["heals_after_cycles"].items() if n)
                + (f"; still different after 3 cycles: {short(r['never_heal_alone'])}" if r["never_heal_alone"] else "")
            )
        ok = all(r["verdict"] == "PASS" for r in out["lanes"]) and len(nl.lanes) >= 3
        spof = {}
        if a.attack:
            spof, role, sus = shared_attack(
                nl, sh, out["lanes"], solver=a.solver, must=a.must and a.must.split(","), limit=a.limit
            )
            out["single_points"] = {n: {"cell": nl.cells[n][0], "role": role[n], "outputs": o} for n, o in spof.items()}
            print(
                f"\nsingle points of failure among the {len(sus)} shared cells (one wrong value, one cycle; the {len(sh.get('clock tree', []))} clock cells are not analysed, assume each is one): {f'{len(spof)} or more (search stopped)' if len(spof) == a.limit else len(spof) or 'none found'}"
            )
            for k, v in Counter(role[n] for n in spof).items():
                print(
                    f"  {k}: {v}   e.g. "
                    + "; ".join(
                        f"{n} ({nl.cells[n][0].split('__')[-1]}) -> {', '.join(spof[n])}" for n in spof if role[n] == k
                    )[:200]
                )
        inner = [n for n in spof if role[n] not in ("input buffers", "output vote and buffers")]
        cut = a.attack and len(spof) >= a.limit
    for r in out["lanes"]:
        r.pop("pairs")
    out["verdict"] = "PASS" if ok and not inner and not cut else "FAIL"
    if a.json:
        Path(a.json).write_text(json.dumps(out, indent=1))
    if not ok:
        verdict = (
            "BROKEN: losing one lane changes an output, seen in a run from reset"
            if any(r["broken"] for r in out["lanes"])
            else "NOT PROVEN: losing one lane may change an output"
        ) + (
            " (or the copies of some registers could not be matched, see the warning)"
            if nl.alone and len(nl.lanes) >= 3
            else ""
        )
    elif inner:
        verdict = f"the lanes can be lost, but they share logic: {len(inner)}{'+' if len(spof) == a.limit else ''} single gates may change an output"
    elif cut:
        verdict = f"the lanes can be lost, but the search for shared logic stopped at --limit {a.limit}: not proven"
    else:
        verdict = (
            f"lane {a.only} can be lost (the others were not checked)" if a.only else "any single lane can be lost"
        )
        if not a.reset:
            verdict += ", IF the lanes agree at the start"
        if not a.attack:
            verdict += f". {sum(map(len, sh.values()))} shared cells not checked (--attack)"
    print("\nVERDICT:", verdict)
    return 0 if ok and not inner and not cut else 1


if __name__ == "__main__":
    sys.exit(main())
