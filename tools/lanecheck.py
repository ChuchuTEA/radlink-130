#!/usr/bin/env python3
"""lanecheck: can this gate-level netlist lose one whole TMR lane?

Takes the netlist that synthesis or place-and-route wrote (not the RTL), and the Liberty file of the cells. For each
lane X it builds two copies of the circuit. In the second one, every output of every cell of lane X is replaced by a
free variable: any value, any cycle, forever. Then it asks an SMT solver whether an output can ever differ.

  1. reset   the healthy lanes agree once reset has been held for a few cycles
  2. loss    from then on, losing lane X never changes an output. Proved by induction, so there is no cycle limit.
             The invariants are found automatically: assume that every register outside X keeps its value, and drop
             the ones the solver refutes until what is left proves itself (Houdini).
  3. heal    if lane X stops failing with garbage in all its registers, how many cycles until it agrees again
  4. shared  which cells belong to no lane. Those are outside the claim, and are listed instead of ignored.

    python lanecheck.py chip.nl.v --liberty cells.lib --top chip --lane 'u_lane_([abc])'

Needs yosys and one of yices-smt2 / bitwuzla / z3. It refuses netlists it cannot model: more than one clock or edge,
clock gating, latches, inout or tri-state pins, floating nets. Limits: clock edges are ideal, all lanes sample the same
input values, and no timing is modelled.
"""
import argparse, hashlib, json, re, shutil, subprocess, sys, tempfile, time
from collections import Counter, defaultdict
from itertools import combinations
from pathlib import Path


class Netlist:
    def __init__(self, files, liberty, top, lane, work):
        self.work, self.top, self.liberty = Path(work), top, [str(Path(l).resolve()) for l in liberty]
        self.lib = "".join(f"read_liberty -overwrite -ignore_miss_func -ignore_miss_dir {l}\n" for l in self.liberty)
        flat = f"hierarchy -top {top}\nsetattr -mod -unset keep_hierarchy *\nsetattr -unset keep_hierarchy */c:*\nflatten\nwrite_json top.json\n"
        self.yosys("load", self.lib.replace("read_liberty", "read_liberty -lib") + "".join(f"read_verilog {Path(f).resolve()}\n" for f in files) + flat +
                   f"design -reset\n{self.lib}write_json lib.json\n")
        lib = json.loads((self.work / "lib.json").read_text())["modules"]
        top_m = json.loads((self.work / "top.json").read_text())["modules"][top]
        self.ports = top_m["ports"]; self.nets = defaultdict(list)         # every name of each net
        for n, v in top_m["netnames"].items():
            for i, b in enumerate(v["bits"]): self.nets[b].append(n if len(v["bits"]) == 1 else f"{n}[{i}]")
        seq = {n for n, m in lib.items() if any(re.search(r"FF|LATCH|dff|latch", c["type"]) for c in m["cells"].values())}
        self.cells = {}                                     # name -> (type, {pin: bit}, {output pins})
        for n, c in top_m["cells"].items():
            if c["type"] not in lib and not any(c["connections"].values()): continue                 # fill cells
            if c["type"] not in lib: raise SystemExit(f"cell type {c['type']} ({n}) is not in the Liberty file, or has no function there (clock gates and macros are not modelled)")
            d = {p: lib[c["type"]]["ports"][p]["direction"] for p in c["connections"] if p in lib[c["type"]]["ports"]}
            con = {p: b[0] for p, b in c["connections"].items() if b and p in d}
            if con: self.cells[n] = (c["type"], con, {p for p in con if d[p] == "output"})
        self.cells = {n: c for n, c in self.cells.items() if c[2]}              # fill, tap and antenna cells drive nothing
        self.ff = [n for n, c in self.cells.items() if c[0] in seq]; self.ffs = set(self.ff)
        self.tag = re.compile(lane)
        self.assign_lanes(); self.lib_json = lib; self.sane()

    def yosys(self, name, script):
        (self.work / f"{name}.ys").write_text(script)
        r = subprocess.run(["yosys", "-q", f"{name}.ys"], cwd=self.work, capture_output=True, text=True)
        if r.returncode: raise SystemExit(r.stdout[-2000:] + r.stderr[-2000:])

    def through(self, n):
        """(input net, inverted?) if the cell is a buffer or an inverter, else None."""
        t, con, out = self.cells[n]; m = self.lib_json[t]; i = [p for p in con if p not in out]
        if len(i) != 1 or len(out) != 1 or n in self.ffs: return None
        b, inv = m["ports"][next(iter(out))]["bits"][0], False
        while b != m["ports"][i[0]]["bits"][0]:
            c = next((c for c in m["cells"].values() if b in c["connections"].get("Y", [])), None)
            if not c or c["type"] not in ("$_NOT_", "$_BUF_"): return None
            inv ^= c["type"] == "$_NOT_"; b = c["connections"]["A"][0]
        return con[i[0]], inv

    def sane(self):
        """What the model takes for granted: one clock pin, one edge, no clock gating, no latches, no inout, no floating nets."""
        inp = {b for p in self.ports.values() if p["direction"] == "input" for b in p["bits"]}; edges = defaultdict(set)
        for p, d in self.ports.items():
            if d["direction"] == "inout" and any(b in self.drv or b in self.use for b in d["bits"]): raise SystemExit(f"port {p} is inout: not modelled")
        bad = sorted(self.nets.get(b, [str(b)])[0] for b in self.use if isinstance(b, int) and b not in self.drv and b not in inp)
        if bad: raise SystemExit(f"nets without a driver: {short(bad)}")
        for n in self.ff:
            t, con, out = self.cells[n]; m = self.lib_json[t]
            for c in m["cells"].values():
                k = re.match(r"\$_(?:S?DFFE?|DFFSRE?|ALDFFE?)_([PN])", c["type"])
                if not k:
                    if re.search("FF|LATCH", c["type"]): raise SystemExit(f"{n} ({t}) is a latch: not modelled")
                    continue
                q, inv = c["connections"]["C"][0], k[1] == "N"; port = {d["bits"][0]: p for p, d in m["ports"].items() if d["direction"] == "input"}
                while q not in port:                        # "!CKN" in the Liberty file is an inverter inside the cell
                    d = next((d for d in m["cells"].values() if d["type"] == "$_NOT_" and d["connections"]["Y"][0] == q), None)
                    if not d: raise SystemExit(f"{n} ({t}): the clock is computed inside the cell")
                    q, inv = d["connections"]["A"][0], not inv
                b = con[port[q]]
                while b in self.drv:
                    w = self.drv[b]; h = self.through(w)
                    if h is None: raise SystemExit(f"{n} is clocked by {w} ({self.cells[w][0]}), which is not a buffer: clock gating is not modelled")
                    b, inv = h[0], inv ^ h[1]
                edges[b, inv].add(n)
        if len(edges) > 1: raise SystemExit("registers use more than one clock or edge: " + "; ".join(f"{self.nets[b][0]} {'falling' if i else 'rising'}: {short(sorted(v), 2)}" for (b, i), v in edges.items()))

    def lane(self, n): return self.lane_of.get(n)

    def twins(self):
        """Groups the copies of each register: same name once the lane is blanked. Generate blocks may add a prefix to some
        lanes only (gen_tmr.u_lane_b), so what is left over is matched again by the part of the name after the lane."""
        def group(names, f):
            g = defaultdict(dict)
            for n in names: g[f(n, self.tag.search(n))].setdefault(self.lane_of[n], n)
            return g
        regs = [n for n in self.ff if self.tag.search(n)]
        first = {k: v for k, v in group(regs, lambda n, m: n[:m.start(1)] + "*" + n[m.end(1):]).items() if len(v) == len(self.lanes)}
        done = {n for v in first.values() for n in v.values()}
        rest = group([n for n in regs if n not in done], lambda n, m: "*" + n[m.end(1):])
        self.alone = [n for v in rest.values() if len(v) < len(self.lanes) for n in v.values()]
        return {**first, **rest}

    def assign_lanes(self):
        """By name. A cell without a tag (buffers added by the tools) joins a lane if only that lane drives it or only that lane reads it."""
        self.lane_of = {n: m[1] for n in self.cells if (m := self.tag.search(n))}
        self.lanes = sorted(set(self.lane_of.values())); self.tagged = len(self.lane_of)
        drv, use = {}, defaultdict(list)
        for n, (t, con, out) in self.cells.items():
            for p, b in con.items():
                if p in out: drv[b] = n
                else: use[b].append(n)
        self.drv, self.use = drv, use
        ext = {b for p in self.ports.values() for b in p["bits"]}
        changed = True
        while changed:
            changed = False
            for n, (t, con, out) in self.cells.items():
                if n in self.lane_of: continue
                src = {self.lane(drv.get(b, "")) for p, b in con.items() if p not in out and isinstance(b, int)}
                dst = {self.lane(u) for p in out for u in use[con[p]]} | ({None} if any(con[p] in ext for p in out) else set())
                for s in (dst, src):
                    if len(s) == 1 and None not in s: self.lane_of[n] = s.pop(); changed = True; break

    def shared(self):
        """Cells of no lane, by role."""
        clk = {con[p] for n in self.ff for t, con, out in [self.cells[n]] for p in con if re.fullmatch(r"CLK\w*|CK\w*|GATE\w*|CLOCK", p)}
        role = {}
        todo = list(clk)
        while todo:
            n = self.drv.get(todo.pop())
            if n and n not in role: role[n] = "clock tree"; todo += [b for p, b in self.cells[n][1].items() if p not in self.cells[n][2]]
        inp = {b for p in self.ports.values() if p["direction"] == "input" for b in p["bits"]}
        outp = {b for p in self.ports.values() if p["direction"] == "output" for b in p["bits"]}
        free = [n for n in self.cells if n not in self.lane_of]
        def spread():                                       # a buffer takes the role of the only thing it is attached to
            again = True
            while again:
                again = False
                for n in free:
                    if n in role or n in self.ffs: continue
                    t, con, out = self.cells[n]; buf = self.through(n)
                    vote = {self.lane(self.drv.get(b, "")) for p, b in con.items() if p not in out} >= set(self.lanes)
                    src = {"input buffers" if b in inp else role.get(self.drv.get(b)) for p, b in con.items() if p not in out and isinstance(b, int)}
                    dst = {role.get(u) for p in out for u in self.use[con[p]]} | ({"output vote and buffers"} if any(con[p] in outp for p in out) else set())
                    for k in ((src, dst) if buf else (dst,) if vote else ()):
                        if len(k) == 1 and None not in k and k != {"clock tree"}: role[n] = k.pop(); again = True; break
        spread()
        for n in free:
            if "." in n and n not in role: role[n] = "block " + n.split(".")[0]
        spread()
        r = defaultdict(list)
        for n in free: r[role.get(n, "other")].append(n)
        return dict(r)

    def registers(self, pattern):
        """Registers that drive, directly or through buffers, a net or a cell pin (cell.PIN) with that name. Synthesis renames nets, not voters."""
        def up(b, inv=False):
            while (n := self.drv.get(b)) and n not in self.ffs and (h := self.through(n)): b, inv = h[0], inv ^ h[1]
            return (n, inv) if n in self.ffs else None
        hit = {b for b, names in self.nets.items() if any(re.search(pattern, x) for x in names)} | {b for n, (t, con, out) in self.cells.items() for p, b in con.items() if re.search(pattern, f"{n}.{p}")}
        res = {r for b in hit if (r := up(b))}
        return sorted(res)

    # ---- The two copies ----
    def module(self, name, lost=None, flip=()):
        """lost: the outputs of that lane become free inputs lc_x. flip: lc_x[k] inverts the k-th output of those cells."""
        nets = [b for _, con, _ in self.cells.values() for b in con.values() if isinstance(b, int)] + [b for p in self.ports.values() for b in p["bits"] if isinstance(b, int)]
        net = lambda b: f"lc_n[{b}]" if isinstance(b, int) else f"1'b{b}"
        o, k, raw = [], 0, {}
        for i, (n, (t, con, out)) in enumerate(self.cells.items()):
            if lost and self.lane(n) == lost:
                for p in sorted(out): o.append(f" assign {net(con[p])} = lc_x[{k}];"); k += 1
            elif n in flip:
                o.append(f" wire [{len(con)}:0] lc_y{i}; \\{t} lc_u{i} ({', '.join(f'.{p}(' + (f'lc_y{i}[{j}]' if p in out else net(b)) + ')' for j, (p, b) in enumerate(con.items()))});")
                for j, p in enumerate(con):
                    if p in out: o.append(f" assign {net(con[p])} = lc_y{i}[{j}] ^ lc_x[{k}];"); raw[con[p]] = f"lc_y{i}[{j}]"; k += 1
            else: o.append(f" \\{t} lc_u{i} ({', '.join(f'.{p}({net(b)})' for p, b in con.items())});")
        for p, d in self.ports.items():
            for j, b in enumerate(d["bits"]): o.append(f" assign {net(b)} = \\{p} [{j}];" if d["direction"] == "input" else f" assign \\{p} [{j}] = {net(b)};")
        q = [self.q(n) for n in self.ff]
        io = ", ".join(f"{d['direction']} [{len(d['bits']) - 1}:0] \\{p} " for p, d in self.ports.items())
        return (f"module {name}({io}, input [{max(k, 1) - 1}:0] lc_x, output [{max(len(q), 1) - 1}:0] lc_q);\n wire [{max(nets)}:0] lc_n;\n" + "\n".join(o) +
                f"\n assign lc_q = {{{', '.join(raw.get(b, net(b)) for b in reversed(q)) or chr(49) + chr(39) + 'b0'}}};\nendmodule\n"), k

    def q(self, n):
        t, con, out = self.cells[n]
        return con[next((p for p in ("Q", "QN", "Q_N") if p in out), sorted(out)[0])]

    def harness(self, body, k=0, copies="gt"):
        """Top module: the same inputs feed the healthy copy (g) and, if asked, the test copy (t)."""
        i = [p for p, d in self.ports.items() if d["direction"] == "input"]; o = [p for p, d in self.ports.items() if d["direction"] == "output"]
        w = lambda p: len(self.ports[p]["bits"]) - 1
        s = [f"module t({', '.join([f'input [{w(p)}:0] i_{p}' for p in i] + ([f'input [{k - 1}:0] x'] if k else []))}, input ck);", f" wire [{max(len(self.ff), 1) - 1}:0] qg, qt;"]
        for u in copies:
            s += [f" wire [{w(p)}:0] {u}_{p};" for p in o]
            s += [f" {'good' if u == 'g' else 'test'} u_{u}(" + ", ".join([f".\\{p} (i_{p})" for p in i] + [f".\\{p} ({u}_{p})" for p in o] + [f".lc_x({'x' if u == 't' else chr(49) + chr(39) + 'b0'})", f".lc_q(q{u})"]) + ");"]
        return "\n".join(s) + "\n" + "\n".join(body) + "\nendmodule\n"


class Session:
    """The circuit unrolled over a few cycles inside an SMT solver that stays open, so each new question is cheap."""
    CMD = {"yices": ["yices-smt2", "--incremental"], "bitwuzla": ["bitwuzla"], "z3": ["z3", "-smt2", "-in"]}

    def __init__(self, nl, text, steps, solver):
        (nl.work / "t.sv").write_text(text)
        # anyinit: a register with an unknown start value must not be merged with another one, even if both load the same data
        nl.yosys("t", nl.lib + "read_verilog -formal t.sv\nhierarchy -top t\nproc\nflatten\nasync2sync\ndffunmap\nsetundef -anyseq\nformalff -setundef -clk2ff -ff2anyinit\nopt -full\nopt_clean\nwrite_smt2 -wires t.smt2\n")
        self.p = subprocess.Popen(self.CMD[solver], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.send("(set-option :print-success false)\n(set-option :produce-models true)\n(set-logic QF_UFBV)\n" + (nl.work / "t.smt2").read_text())
        for i in range(steps): self.send(f"(declare-fun s{i} () |t_s|)\n(assert (and (|t_h| s{i}) (|t_u| s{i})))" + (f"\n(assert (|t_t| s{i - 1} s{i}))" if i else ""))

    def send(self, t): self.p.stdin.write(t + "\n")

    def read(self):
        """One s-expression."""
        self.p.stdin.flush(); t, depth = "", 0
        while True:
            l = self.p.stdout.readline()
            if not l: raise SystemExit("the solver stopped: " + t[-500:])
            t += l; depth += l.count("(") - l.count(")")
            if depth <= 0 and t.strip(): break
        if "error" in t[:20]: raise SystemExit("solver error: " + t[:500])
        return t.strip()

    def refute(self, given, goals, values=()):
        """Can a goal be false, if everything in `given` holds? None if not. If so, the goals that fail in the example found."""
        if not goals: return None
        self.send("(push 1)\n" + "\n".join(f"(assert {g})" for g in given) + "\n(assert (or " + " ".join(f"(not {g})" for g in goals.values()) + "))\n(check-sat)")
        r = self.read(); bad = None
        if r == "sat":
            ask = [*goals.values(), *values]; self.send("(get-value (" + " ".join(ask) + "))"); t = self.read()
            got = re.findall(r"(true|false|#b[01]+)\s*\)", t); assert len(got) == len(ask), (len(got), len(ask))
            bad = {k for k, v in zip(goals, got) if v == "false"}; self.values = [int(v[2:], 2) if v[0] == "#" else int(v == "true") for v in got[len(goals):]]
        elif r != "unsat": raise SystemExit("solver answer: " + r)
        self.send("(pop 1)"); return bad

    def possible(self):
        self.send("(check-sat)")
        if self.read() != "sat": raise SystemExit("the assumptions (--reset, --assume) contradict the circuit: nothing would be proved")

    def close(self): self.p.stdin.close(); self.p.kill()


at = lambda name, step: f"(|t_n {name}| s{step})"


def houdini(ses, cand, step, given=(), assume=True):
    """Drops the candidates the solver refutes until the rest holds. Outputs (o_) are checked at cycle 0, registers at `step`."""
    cand, rounds = list(cand), 0
    while True:
        regs = [c for c in cand if c[0] != "o"]
        bad = ses.refute([*given, *([at(c, 0) for c in regs] if assume else [])], {c: at(c, 0 if c[0] == "o" else step) for c in cand}); rounds += 1
        if bad is None: return cand, rounds
        cand = [c for c in cand if c not in bad]
        if not cand: return cand, rounds


def check(nl, lost, assume=None, reset=None, solver="yices", must=None, say=print):
    """The whole check for one lane. Returns a dictionary with the verdict."""
    t0 = time.time(); good, _ = nl.module("good"); pos = {n: i for i, n in enumerate(nl.ff)}
    same, fixed = {}, []
    if assume:                                              # "net name regex=0": a mode the proof leaves out, such as a self-test
        pat, val = assume.rsplit("=", 1)
        if val not in ("0", "1"): raise SystemExit("--assume: the value has to be 0 or 1")
        fixed = [(pos[n], int(val) ^ inv) for n, inv in nl.registers(pat)]
        if not fixed: raise SystemExit(f"--assume: no register drives a net or a pin that matches {pat}")
    for key, g in nl.twins().items():                       # in the healthy copy, the three lanes hold the same value
        g = {l: pos[n] for l, n in g.items()}
        for a, b in combinations(sorted(g), 2): same[f"s_{len(same)}"] = (g[a], g[b])
    keep = {f"r_{i}": i for n, i in pos.items() if nl.lane(n) != lost}; mine = {f"h_{i}": i for n, i in pos.items() if nl.lane(n) == lost}
    outs = [(p, j) for p, d in nl.ports.items() if d["direction"] == "output" for j in range(len(d["bits"]))]; out = {f"o_{i}": o for i, o in enumerate(outs)}
    always = [f" always @(*) begin {' '.join(f'assume (qg[{a}] == {v});' for a, v in fixed)} end"] if fixed else []
    w_same = [f" (* keep *) wire {k} = qg[{a}] == qg[{b}];" for k, (a, b) in same.items()]
    w_both = [f" (* keep *) wire {k} = qt[{i}] == qg[{i}];" for k, i in {**keep, **mine}.items()] + [f" (* keep *) wire {k} = t_{p}[{j}] == g_{p}[{j}];" for k, (p, j) in out.items()]
    res = {"lane": lost, "cells_in_lane": sum(1 for n in nl.cells if nl.lane(n) == lost), "registers": len(nl.ff)}

    # 1. After reset the lanes agree. It does not depend on the lane that is lost, so it is done once
    if reset and not hasattr(nl, "after_reset"):
        pin, _, val = reset.partition("="); n = 10
        if pin not in nl.ports or nl.ports[pin]["direction"] != "input" or len(nl.ports[pin]["bits"]) != 1 or val not in ("0", "1"): raise SystemExit(f"--reset {reset}: expected INPUT=0 or INPUT=1")
        ses = Session(nl, good + nl.harness(always + w_same + [f" always @(*) assume (i_{pin} == {val});"], copies="g"), n, solver); ses.possible()
        nl.after_reset = houdini(ses, same, n - 1, assume=False)[0]; ses.close()
    ok = nl.after_reset if reset else list(same); res["agree_after_reset"] = len(ok) if reset else None

    # 2. Losing the lane
    test, k = nl.module("test", lost); res["free_signals"] = k
    ses = Session(nl, good + test + nl.harness(always + w_same + w_both, k), 2, solver); ses.possible(); inv, rounds = houdini(ses, [*ok, *keep, *out], 1); ses.close()
    name = lambda o: o[0] if len(nl.ports[o[0]]["bits"]) == 1 else f"{o[0]}[{o[1]}]"
    res["outputs_unchanged"] = [name(o) for a, o in out.items() if a in inv]; res["outputs_that_differ"] = [name(o) for a, o in out.items() if a not in inv]
    res["registers_that_differ"] = sorted(nl.ff[i] for a, i in keep.items() if a not in inv)
    res["pairs"] = [(nl.ff[same[a][0]], nl.ff[same[a][1]]) for a in inv if a[0] == "s"]
    res["invariants"], res["rounds"] = sum(a[0] != "o" for a in inv), rounds

    # 3. The lane comes back with garbage in its registers
    ses = Session(nl, good + good.replace("module good", "module test", 1) + nl.harness(always + w_same + w_both).replace(".lc_x(x)", ".lc_x(1'b0)"), 4, solver)
    left, heal = list(mine), {}
    for c in (1, 2, 3):
        fine = houdini(ses, left, c, given=[at(a, 0) for a in inv if a[0] != "o"], assume=False)[0]; heal[c] = len(fine); left = [a for a in left if a not in fine]
        if not left: break
    ses.close(); res["heals_after_cycles"], res["registers_in_lane"], res["never_heal_alone"] = heal, len(mine), sorted(nl.ff[mine[a]] for a in left)
    want = must or [name(o) for o in outs]
    res["verdict"] = "PASS" if all(x in res["outputs_unchanged"] or (x in nl.ports and all(name((x, j)) in res["outputs_unchanged"] for j in range(len(nl.ports[x]["bits"])))) for x in want) else "FAIL"; res["seconds"] = round(time.time() - t0, 1)
    return res


def attack(nl, cells, steps=4, solver="yices", must=None, skip=(), limit=1000, pairs=()):
    """Single points of failure: which of these cells can do harm with one wrong value that lasts one cycle?
    Harm is a pin that changes, or a register that is still wrong `steps` cycles later (`skip`: registers that are meant to
    remember the event, such as error counters). If neither happens the chip is back where it was, so a cell that is not
    reported is harmless for good (for a wrong value taken at one clock edge). The search starts from any state in which the lanes agree. Some of those states may be
    unreachable, so a cell that is reported *may* do harm: confirm it by simulation."""
    good, _ = nl.module("good"); found, left = {}, [n for n in nl.cells if n in set(cells)]
    if not left: return found
    outs = [(p, j) for p, d in nl.ports.items() if d["direction"] == "output" for j in range(len(d["bits"])) if not must or p in must or f"{p}[{j}]" in must]
    test, k = nl.module("test", flip=left); own = [i for i, n in enumerate(left) for _ in nl.cells[n][2]]; nc = len(left); w = max(1, (nc - 1).bit_length()); pos = {n: i for i, n in enumerate(nl.ff)}
    body = [f" (* anyconst, keep *) wire [{w - 1}:0] sel; reg [4:0] step = 0; always @(posedge ck) step <= step + 1; always @(*) assume (sel < {nc});", f" (* anyconst, keep *) wire [{k - 1}:0] pick;", f" wire [{k - 1}:0] x = {{{', '.join(f'pick[{j}] && step == 0 && sel == {own[j]}' for j in reversed(range(k)))}}}; (* keep *) wire first = (step == 0) && (qt == qg);",
            " always @(*) if (step == 0) begin " + " ".join(f"assume (qg[{pos[a]}] == qg[{pos[b]}]);" for a, b in pairs) + " end"]
    body += [f" (* keep *) wire o_{i} = g_{p}[{j}] == t_{p}[{j}];" for i, (p, j) in enumerate(outs)] + [f" (* keep *) wire r_{i} = qt[{i}] == qg[{i}];" for n, i in pos.items() if n not in skip]
    ses = Session(nl, good + test + nl.harness(body), steps + 1, solver); ses.possible(); ses.send(f"(assert {at('first', 0)})")
    goals = {f"o_{i}@{t}": at(f"o_{i}", t) for i in range(len(outs)) for t in range(steps + 1)}; goals.update({f"r_{i}": at(f"r_{i}", steps) for n, i in pos.items() if n not in skip})
    while len(found) < min(limit, nc):
        bad = ses.refute([], goals, [at("sel", 0)])
        if bad is None: break
        c = ses.values[0]; found[left[c]] = sorted({outs[int(b[2:].split("@")[0])][0] for b in bad if b[0] == "o"}) or ["state"]
        ses.send(f"(assert (not (= {at('sel', 0)} (_ bv{c} {w}))))" if w > 1 else f"(assert (= {at('sel', 0)} {'false' if c else 'true'}))")
    ses.close(); return found


def placement(def_file, lef_files):
    """{instance: (x0, y0, x1, y1)} in microns, and the die size."""
    size = {m[1]: (float(m[2]), float(m[3])) for f in lef_files for m in re.finditer(r"^MACRO (\S+).*?SIZE\s+([\d.]+)\s+BY\s+([\d.]+)", Path(f).read_text(), re.S | re.M)}
    t = Path(def_file).read_text(); u = float(re.search(r"UNITS DISTANCE MICRONS (\d+)", t)[1]); box = {}
    for n, c, x, y in re.findall(r"^\s*- (\S+) (\S+) .*?(?:PLACED|FIXED) \( (\d+) (\d+) \)", t[t.index("COMPONENTS"):t.index("END COMPONENTS")], re.M):
        w, h = size.get(c, (0.46, 2.72)); box[n.replace("\\", "")] = (int(x) / u, int(y) / u, int(x) / u + w, int(y) / u + h)
    return box, [int(v) / u for v in re.search(r"DIEAREA \( (\d+) (\d+) \) \( (\d+) (\d+) \)", t).groups()]


def separation(nl, box, limit=20.0):
    """Distance between cells of different lanes, counting the buffers that the tools added. Returns the smallest one and the cells closer than `limit`."""
    grid, best, near = defaultdict(list), (1e9, None, None), set()
    mine = [(n, nl.lane_of[n], box[n]) for n in nl.cells if n in nl.lane_of and n in box]
    for c in mine:
        for i in range(int(c[2][0] // limit), int(c[2][2] // limit) + 1): grid[i, int(c[2][1] // limit)].append(c)
    for n, l, (x0, y0, x1, y1) in mine:
        for i in range(int(x0 // limit) - 1, int(x1 // limit) + 2):
            for j in range(int(y0 // limit) - 1, int(y0 // limit) + 2):
                for m, k, (u0, v0, u1, v1) in grid.get((i, j), ()):
                    if k != l:
                        d = (max(0, u0 - x1, x0 - u1) ** 2 + max(0, v0 - y1, y0 - v1) ** 2) ** 0.5
                        if d < best[0]: best = (d, n, m)
                        if d < limit: near.add(n)
    return (best if best[1] else (limit, None, None)), near


def shared_attack(nl, shared, lanes, **kw):
    """attack() on the shared cells, with what the lane proofs left established. Returns (found, role of each cell)."""
    sus = [n for k, v in shared.items() if k != "clock tree" for n in v]; role = {n: k for k, v in shared.items() for n in v}
    skip = set.intersection(*[set(r["registers_that_differ"]) | {n for n in nl.ff if nl.lane(n) == r["lane"]} for r in lanes]) if lanes else set()
    return attack(nl, sus, skip=skip, pairs=sorted({p for r in lanes for p in r["pairs"]}), **kw), role, sus


def short(names, k=6): return ", ".join(names[:k]) + (f" ... ({len(names)})" if len(names) > k else "")


def main(argv=None):
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("netlist", nargs="+"); a.add_argument("--liberty", action="append", required=True); a.add_argument("--top", required=True)
    a.add_argument("--lane", default=r"u_lane_([abc])", help="regular expression over instance names; group 1 is the lane")
    a.add_argument("--only", help="check a single lane"); a.add_argument("--must", help="outputs that have to stay the same (default: all), comma separated")
    a.add_argument("--reset", help="for example rst_n=0"); a.add_argument("--assume", help="NET=0: regular expression over names of nets or cell pins; the registers that drive them are assumed to hold that value (to leave out a self-test mode)")
    a.add_argument("--attack", action="store_true", help="also look for shared cells that are a single point of failure"); a.add_argument("--limit", type=int, default=1000, help="stop that search after this many")
    a.add_argument("--def", dest="def_file", help="placed DEF: also measure the distance between lanes"); a.add_argument("--lef", nargs="*", default=[]); a.add_argument("--distance", type=float, default=20.0, help="microns that should separate two lanes")
    a.add_argument("--solver", default=next((s for s, b in (("yices", "yices-smt2"), ("bitwuzla", "bitwuzla"), ("z3", "z3")) if shutil.which(b)), "yices")); a.add_argument("--json")
    a = a.parse_args(argv)
    if re.compile(a.lane).groups < 1: raise SystemExit("--lane needs a group ( ) around the name of the lane")
    with tempfile.TemporaryDirectory() as d:
        nl = Netlist(a.netlist, a.liberty, a.top, a.lane, d); sh = nl.shared(); total = len(nl.cells)
        regs = Counter(nl.lane(n) for n in nl.ff); inlane = total - sum(map(len, sh.values()))
        print(f"{a.top}: {total} cells, {len(nl.ff)} registers | lanes " + ", ".join(f"{l}: {sum(1 for n in nl.cells if nl.lane(n) == l)} cells, {regs[l]} registers" for l in nl.lanes))
        if a.assume: print(f"  assumed all along: {a.assume}")
        print(f"  covered by the claim: {100 * inlane / total:.1f} % of the cells. Shared, not covered: " + (", ".join(f"{k} {len(v)}" for k, v in sorted(sh.items())) or "none"))
        outputs = {x for p, d in nl.ports.items() if d["direction"] == "output" for x in [p, *(f"{p}[{j}]" for j in range(len(d["bits"])))]}
        if not outputs: raise SystemExit("the top module has no outputs: nothing to prove")
        if a.must and (bad := set(a.must.split(",")) - outputs): raise SystemExit(f"--must: no output called {', '.join(sorted(bad))}")
        if a.only and a.only not in nl.lanes: raise SystemExit(f"--only {a.only}: the lanes are {', '.join(nl.lanes)}")
        if not a.reset: print("  WARNING: no --reset. The proof assumes that the lanes agree at the start, nobody checked it")
        nl.twins()
        if nl.alone: print(f"  WARNING: {len(nl.alone)} registers have no copy in every lane: {short(sorted(nl.alone))}")
        if len(nl.lanes) < 3: print(f"  WARNING: only {len(nl.lanes)} lane(s) left in the netlist. Were they merged?")
        if a.def_file:
            best, near = separation(nl, placement(a.def_file, a.lef)[0], a.distance); moved = [n for n in near if not nl.tag.search(n)]
            print(f"  distance between lanes: " + (f"{best[0]:.1f} um at the closest point ({best[1]} - {best[2]}); {len(near)} cells closer than {a.distance:g} um, {len(moved)} of them buffers added by the tools" if best[1] else f"more than {a.distance:g} um"))
        out = {"top": a.top, "netlist_sha256": [hashlib.sha256(Path(f).read_bytes()).hexdigest() for f in a.netlist], "cells": total, "registers": len(nl.ff), "covered_percent": round(100 * inlane / total, 1), "shared": {k: len(v) for k, v in sh.items()}, "lanes": []}
        for l in ([a.only] if a.only else nl.lanes):
            r = check(nl, l, a.assume, a.reset, a.solver, a.must.split(",") if a.must else None); out["lanes"].append(r)
            print(f"\nlane {l} lost: {r['verdict']}   ({r['free_signals']} signals free, {r['invariants']} invariants, {r['rounds']} rounds, {r['seconds']} s)")
            print(f"  never change: {short(r['outputs_unchanged'], 12) or 'none'}")
            if r["outputs_that_differ"]: print(f"  can change:   {short(r['outputs_that_differ'], 12)}")
            if r["registers_that_differ"]: print(f"  registers outside the lane that can differ: {short(r['registers_that_differ'])}")
            print("  recovery: " + ", ".join(f"{n} registers after {c} cycle(s)" for c, n in r["heals_after_cycles"].items() if n) + (f"; on their own, never: {short(r['never_heal_alone'])}" if r["never_heal_alone"] else ""))
        ok = all(r["verdict"] == "PASS" for r in out["lanes"]) and len(nl.lanes) >= 3; spof = {}
        if a.attack:
            spof, role, sus = shared_attack(nl, sh, out["lanes"], solver=a.solver, must=a.must and a.must.split(","), limit=a.limit)
            out["single_points"] = {n: {"cell": nl.cells[n][0], "role": role[n], "outputs": o} for n, o in spof.items()}
            print(f"\nsingle points of failure among the {len(sus)} shared cells (one wrong value, one cycle; the {len(sh.get('clock tree', []))} clock cells are not analysed, assume each is one): {f'{len(spof)} or more (search stopped)' if len(spof) == a.limit else len(spof) or 'none found'}")
            for k, v in Counter(role[n] for n in spof).items(): print(f"  {k}: {v}   e.g. " + "; ".join(f"{n} ({nl.cells[n][0].split('__')[-1]}) -> {', '.join(spof[n])}" for n in spof if role[n] == k)[:200])
        inner = [n for n in spof if role[n] not in ("input buffers", "output vote and buffers")]
    for r in out["lanes"]: r.pop("pairs")
    out["verdict"] = "PASS" if ok and not inner else "FAIL"
    if a.json: Path(a.json).write_text(json.dumps(out, indent=1))
    if not ok: verdict = "NOT PROVEN: losing one lane can change an output" + (" (or the copies of some registers could not be matched, see the warning)" if nl.alone and len(nl.lanes) >= 3 else "")
    elif inner: verdict = f"the lanes can be lost, but they share logic: {len(inner)}{'+' if len(spof) == a.limit else ''} single gates can change an output"
    else:
        verdict = f"lane {a.only} can be lost (the others were not checked)" if a.only else "any single lane can be lost"
        if not a.reset: verdict += ", IF the lanes agree at the start"
        if not a.attack: verdict += f". {sum(map(len, sh.values()))} shared cells not checked (--attack)"
    print("\nVERDICT:", verdict)
    return 0 if ok and not inner else 1


if __name__ == "__main__": sys.exit(main())
