"""Random small circuits with some protection: triplicated logic, a memory with an error-correcting code, or plain gates with random owners. Many of them are
broken on purpose. They come out as flat structural Verilog, with the cells of ../mini.lib and ../more.lib."""
import random

TWO = ["AND2", "OR2", "NAND2", "NOR2", "XOR2"]
OUT = {"HA": ["S", "CO"], "BB": ["Y0", "Y1"], "DFF2": ["Q", "QN"], "DFFQN": ["QN"], "DFFRQN": ["QN"], "DFFQI": ["QN"]}
PINS = {
    "INV": ["A"], "BUF": ["A"], "BB": ["A"], "AND2": ["A", "B"], "OR2": ["A", "B"], "NAND2": ["A", "B"], "NOR2": ["A", "B"], "XOR2": ["A", "B"], "HA": ["A", "B"],
    "AND3": ["A", "B", "C"], "MAJ3": ["A", "B", "C"], "MUX2": ["A", "B", "S"],
    "DFF": ["CK", "D"], "DFFN": ["CKN", "D"], "DFFR": ["CK", "D", "RN"], "DFFE": ["CK", "D", "E"], "DFFQN": ["CK", "D"], "DFF2": ["CK", "D"], "DFFS": ["CK", "D", "SN"],
    "DFFRQN": ["CK", "D", "RN"], "DFFSR": ["CK", "D", "RN", "SN"], "DFFSRH": ["CK", "D", "RN", "SN"], "DFFCE": ["CK", "D", "CKEN"], "DFFCP": ["CP", "D"], "DFFQI": ["CK", "D"],
}
SEQ = {t for t in PINS if t.startswith("DFF")}
CKPIN = lambda t: "CKN" if t == "DFFN" else "CP" if t == "DFFCP" else "CK"


class G:
    def __init__(self, seed, shared):
        self.r = random.Random(seed)
        self.shared = shared  # how often the lanes hang from the same clock buffer
        self.cells, self.n = [], 0  # [type, name, {pin: net}, {pin: net}]
        self.inputs = ["clk", "rst", "d", "e"][: self.r.choice([3, 3, 3, 4, 4])]
        self.outs = []
        self.alias = []

    def net(self):
        self.n += 1
        return f"n{self.n}"

    def cell(self, t, part, *ins, name=None, **kw):
        """part: 'a','b','c' lane; int column; None loose"""
        pins = dict(zip(PINS[t], ins))
        outs = {p: self.net() for p in OUT.get(t, ["Q" if t in SEQ else "Y"])}
        outs.update(kw)
        self.cells.append([t, self.name(part), pins, outs])
        v = list(outs.values())
        return v[0] if len(v) == 1 else v

    def name(self, part):
        k = len(self.cells)
        if part is None:
            return f"x{k}"
        if isinstance(part, int):
            return f"gen_col[{part}].c{k}"
        return self.r.choice([f"u_lane_{part}_{k}", f"u_lane_{part}.r[{k}]", f"g.u_lane_{part}.m{k}"])

    # ---- pieces
    def expr(self, part, vars_, depth=2):
        r = self.r
        if depth == 0 or r.random() < 0.25:
            return r.choice(vars_)
        t = r.choice(TWO + ["INV", "MUX2", "XOR2", "MAJ3", "AND3", "HA"])
        a = [self.expr(part, vars_, depth - 1) for _ in PINS[t]]
        x = self.cell(t, part, *a)
        return r.choice(x) if isinstance(x, list) else x

    def shape(self, depth=2, nv=3):
        """An expression that does not depend on the lane: a nested tuple"""
        r = self.r
        if depth == 0 or r.random() < 0.2:
            return r.randrange(nv)
        t = r.choice(TWO + ["INV", "MUX2", "XOR2", "XOR2"])
        return (t, *[self.shape(depth - 1, nv) for _ in PINS[t]])

    def build(self, part, s, vars_):
        if isinstance(s, int):
            return vars_[s % len(vars_)]
        return self.cell(s[0], part, *[self.build(part, x, vars_) for x in s[1:]])

    def vote(self, part, a, b, c, kind=None):
        r = self.r
        kind = kind or r.choices(["maj", "gates", "nand", "mux", "ha", "mux2", "xorfix", "bad2", "own", "other", "or", "and", "xor3"], [40, 8, 5, 6, 3, 3, 3, 4, 3, 2, 1, 1, 1])[0]
        w = [a, b, c]
        r.shuffle(w)
        a, b, c = w
        C = lambda t, *x: self.cell(t, part, *x)
        if kind == "maj":
            return C("MAJ3", a, b, c)
        if kind == "gates":
            return C("OR2", C("OR2", C("AND2", a, b), C("AND2", b, c)), C("AND2", a, c)) if r.random() < 0.5 else C("OR2", C("AND2", a, b), C("AND2", c, C("OR2", a, b)))
        if kind == "nand":
            n = C("AND3", C("NAND2", a, b), C("NAND2", b, c), C("NAND2", a, c))
            return C("INV", n)
        if kind == "mux":
            return C("MUX2", a, c, C("XOR2", a, b))
        if kind == "mux2":  # shannon: a ? b|c : b&c
            return C("MUX2", C("AND2", b, c), C("OR2", b, c), a)
        if kind == "ha":
            s, co = C("HA", a, b)
            return C("OR2", co, C("AND2", s, c))
        if kind == "xorfix":  # a ^ ((a^b)&(a^c))
            return C("XOR2", a, C("AND2", C("XOR2", a, b), C("XOR2", a, c)))
        if kind == "bad2":
            return C("MAJ3", a, b, b)
        if kind == "own":
            return a
        if kind == "other":
            return C("BUF", b)
        if kind == "or":
            return C("OR2", a, C("OR2", b, c))
        if kind == "and":
            return C("AND3", a, b, c)
        if kind == "xor3":
            return C("XOR2", a, C("XOR2", b, c))

    def reg(self, part, d, ck, rstn, kind, q=None, en=None, inv=False, both=None):
        """A register with state d (or its inverse). Returns the net with the true value. both: what drives its reset and its set, if it has the two"""
        r = self.r
        if inv:
            d = self.cell("INV", part, d)
        t = kind
        if t == "DFFE" or t == "DFFCE":
            o = self.cell(t, part, ck, d, en or r.choice(self.inputs[1:]))
        elif t in ("DFFR", "DFFS", "DFFRQN"):
            o = self.cell(t, part, ck, d, rstn)
        elif t in ("DFFSR", "DFFSRH"):
            o = self.cell(t, part, ck, d, *(both or r.choice([(rstn, "1'b1"), ("1'b1", rstn)])))
        else:
            o = self.cell(t, part, ck, d)
        if isinstance(o, list):
            o = r.choice(o)
            neg = self.cells[-1][3]["QN"] == o
        else:
            neg = "QN" in self.cells[-1][3]
        if neg ^ inv:
            o = self.cell("INV", part, o)
        return o


def fwd(g):
    """Placeholders for registers that are read before they are built."""
    n = g.net()
    return n


def tie(g, ph, real):
    g.alias.append((ph, real))
    resolve(g)


def resolve(g):
    m = dict(g.alias)
    f = lambda x: f(m[x]) if x in m and m[x] != x else x
    for c in g.cells:
        for p, x in c[2].items():
            c[2][p] = f(x)
    g.outs = [f(x) for x in g.outs]


def clock_tree(g, part, style, shared):
    """(clock net, True if the net is inverted)"""
    r = g.r
    if style == 0:
        return "clk", False
    src = shared or "clk"
    if style == 1:
        return g.cell("BUF", part, src), False
    if style == 2:
        return g.cell("INV", part, g.cell("BUF", part, src)), True
    if style == 3:
        return g.cell("INV", part, src), True
    return src, False


ASYNC = ["DFFR", "DFFS", "DFFRQN", "DFFSR", "DFFSRH"]


def survivors(g, parts, i, old="1'b0", then=None, vote=False):
    """One register in each part that no edge can keep alive, unless the input i comes and goes between every two of them, and after it the input `then`,
    if there is one. Returns their nets."""
    keep = {p: fwd(g) for p in parts}
    for p in parts:
        still = off = g.cell("INV", p, i)
        caught = g.cell("DFFS", p, "clk", old, off)  # it remembers that i was high at some moment
        if then:
            caught = g.cell("DFFS", p, "clk", old, g.cell("NAND2", p, g.cell("AND2", p, caught, then), off))
            still = g.cell("AND2", p, off, g.cell("INV", p, then))
        x = g.cell("MAJ3", p, *keep.values()) if vote else keep[p]
        q = g.cell("DFF", p, "clk", g.cell("AND3", p, x, caught, still))
        tie(g, keep[p], q)
        keep[p] = q
    return [*keep.values()]


def tmr(seed, shared, nb=None, wild=False):
    """wild: there are sets and resets that do not wait for the clock and that see the inputs, or what other registers hold"""
    g = G(seed, shared)
    r = g.r
    nb = nb or r.choice([1, 1, 2, 2, 2, 3])
    ncol = r.choice([0, 0, 0, 1, 2]) if nb < 3 else 0
    lanes = "abc"
    ph = {(l, i): fwd(g) for l in lanes for i in range(nb)}
    cp = [fwd(g) for _ in range(ncol)]
    same_vote = r.random() < 0.7
    kinds = [None if not same_vote else r.choices(["maj", "gates", "nand", "mux", "ha", "mux2", "xorfix"], [60, 8, 5, 6, 3, 3, 3])[0] for _ in range(nb)]
    shapes = [g.shape(r.choice([1, 2, 2, 3]), 6) for _ in range(nb)]
    style = r.choice([0, 0, 0, 1, 2, 3])
    shared_ck = g.cell("BUF", None, "clk") if r.random() < g.shared else None
    regkind = r.choice(["DFF"] * 6 + ["DFFE", "DFFR", "DFFS", "DFFQN", "DFF2", "DFFRQN", "DFFSR", "DFFSRH", "DFFCE", "DFFCP", "DFFQI"])
    inv_lane = r.choice("abc----")
    sync = r.random() < 0.9
    enshape = g.shape(1, 6)
    both = r.random() < 0.12
    col_read = r.random() < 0.6
    loose_rate = r.choice([0, 0, 0, 0.1, 0.3])
    nrst = {l: g.cell("INV", l if r.random() < 0.9 else None, "rst") for l in lanes}
    if wild:
        nb_wild = {i for i in range(nb) if r.random() < 0.8} or {0}
        wkind = {i: r.choice(ASYNC) for i in range(nb)}
        wshape = {(i, k): (r.choice(["AND2", "AND2", "AND2", "OR2", None]), g.shape(r.choice([0, 1, 1, 2]), 4)) for i in range(nb) for k in "RS"}
    votes = {}
    for l in lanes:
        src = shared_ck if shared_ck and (l != "c" or r.random() < 0.5) else None
        ck, inv = clock_tree(g, l, style if style or not src else 4, src)
        v = [g.vote(l, *[ph[m, i] for m in lanes], kind=kinds[i]) for i in range(nb)]
        votes[l] = v
        env = v + ["d", "e" if "e" in g.inputs else "d"] + (cp if col_read else [])
        env = (env * 6)[:6] if len(env) < 6 else env[:6]
        for i in range(nb):
            x = g.build(l, shapes[i], env)
            k = regkind
            if inv:
                k = "DFFN"
            elif both and i == nb - 1:
                k = "DFFN"
            if sync and k not in ("DFFR", "DFFS", "DFFRQN", "DFFSR", "DFFSRH"):
                x = g.cell("AND2", l, x, nrst[l]) if r.random() < 0.8 else g.cell("NOR2", l, x, "rst")
            en = g.build(l, enshape, env)
            if k in ("DFFE", "DFFCE") and sync:
                en = g.cell("OR2", l, en, "rst")
            rn = both_pins = None
            if wild and i in nb_wild:
                k, sees = wkind[i], (["d", "e" if "e" in g.inputs else "d"] + v[:i] + [ph[l, m] for m in range(i)] + ["d"] * 4)[:4]
                pin = {}
                for w in "RS" if k in ("DFFSR", "DFFSRH") else "R":
                    gate, shape = wshape[i, w]
                    pin[w] = g.build(l, shape, sees)
                    pin[w] = g.cell(gate, l, pin[w], nrst[l]) if gate else pin[w]
                rn, both_pins = pin["R"], (pin["R"], pin["S"]) if "S" in pin else None
            q = g.reg(l, x, ck, rn or nrst[l], k, en=en, inv=(inv_lane == l), both=both_pins)
            tie(g, ph[l, i], q)
            ph[l, i] = q
    if wild and nb < 3 and r.random() < 0.4:
        twice = nb == 1 and ncol < 2 and "e" in g.inputs and r.random() < 0.8
        s = survivors(g, lanes, "d" if twice else r.choice(g.inputs[2:]), then="e" if twice else None, vote=r.random() < (0.3 if twice else 0.6))
        g.outs.append(g.vote(None, *s, kind="maj"))
    for j in range(ncol):  # a register that is a part of its own, written with the vote of the lanes
        i = r.randrange(nb)
        d = g.vote(j, *[r.choice([votes[l][i], ph[l, i]]) for l in lanes], kind=r.choice(["maj", "maj", "maj", None]))
        if r.random() < 0.3:
            d = g.cell("AND2", j, d, g.cell("INV", j, "rst"))
        q = g.reg(j, d, "clk" if r.random() < 0.6 else g.cell("BUF", j, "clk"), nrst["a"], r.choice(["DFF", "DFF", "DFFE"]), en=r.choice(g.inputs[1:]))
        tie(g, cp[j], q)
        cp[j] = q
    for i in range(nb):
        part = None if r.random() < 0.8 else r.choice([0, 1, "a"])
        g.outs.append(g.vote(part, *[ph[l, i] for l in lanes], kind=r.choice(["maj"] * 5 + [None])))
    if ncol == 0 and nb == 1 and r.random() < 0.3:
        g.outs.append(ph["a", 0])
    if loose_rate:
        for c in g.cells:
            if r.random() < loose_rate:
                c[1] = "x_" + c[1].replace("lane", "l").replace("col", "k")
    return g


CODES = {  # data bits -> code words, distance 3
    "rep3": (1, [[1], [1], [1]]),
    "523": (2, [[1, 0], [0, 1], [1, 0], [1, 1], [0, 1]]),
    "633": (3, [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 0], [1, 0, 1], [0, 1, 1]]),
    "par": (2, [[1, 0], [0, 1], [1, 1]]),
}


def code(seed, shared):
    """Columns of an error-correcting memory, written and read by three lanes."""
    g = G(seed, shared)
    r = g.r
    kname = r.choices(["rep3", "523", "633", "par"], [1, 5, 3, 1])[0]
    kd, H = CODES[kname]
    nc = len(H)
    lanes = "abc"
    mem = [fwd(g) for _ in range(nc)]
    ra = {l: fwd(g) for l in lanes}
    nrst = {l: g.cell("INV", l, "rst") for l in lanes}
    X = lambda part, xs: xs[0] if len(xs) == 1 else g.cell("XOR2", part, xs[0], X(part, xs[1:]))

    def decode(part, word, bit):
        """The data bit `bit`, corrected: its column flips if the syndrome is that column"""
        syn = []
        for j in range(kd, nc):
            syn.append((X(part, [word[j]] + [word[i] for i in range(kd) if H[j][i]]), [H[j][i] for i in range(kd)]))
        t = None
        for s, row in syn:
            s = s if row[bit] else g.cell("INV", part, s)
            t = s if t is None else g.cell("AND2", part, t, s)
        return g.cell("XOR2", part, word[bit], t)

    bit = r.randrange(kd)
    held = {}
    for l in lanes:
        # new data: inputs, or what was read (scrub)
        v = g.vote(l, *[ra[m] for m in lanes], kind=r.choice(["maj"] * 8 + [None]))
        new = [r.choice(["d", "e" if "e" in g.inputs else "d", v]) if i else r.choice(["d", v, g.cell("XOR2", l, v, "d")]) for i in range(kd)]
        held[l] = [X(l, [new[i] for i in range(kd) if H[j][i]]) for j in range(nc)]
        x = decode(l, mem, bit) if r.random() < 0.8 else r.choice(mem)
        x = g.cell("AND2", l, x, nrst[l])
        q = g.reg(l, x, "clk", nrst[l], r.choice(["DFF", "DFF", "DFFE"]), en=r.choice(["d", "rst"]))
        tie(g, ra[l], q)
        ra[l] = q
    same_nd = r.random()
    for j in range(nc):
        d = g.vote(j, *[held[l][j] for l in lanes], kind=r.choice(["maj"] * 12 + [None]))
        if r.random() < 0.95:
            d = g.cell("AND2", j, d, g.cell("INV", j, "rst"))
        ck = "clk" if r.random() < 0.7 else g.cell("BUF", j, "clk")
        if same_nd < 0.3:
            q = g.reg(j, d, ck, None, "DFFE", en=g.cell("OR2", j, "e" if "e" in g.inputs else "d", "rst"))
        else:
            q = g.reg(j, d, ck, None, "DFF")
        tie(g, mem[j], q)
        mem[j] = q
    g.outs.append(g.vote(None, *[ra[l] for l in lanes], kind="maj"))
    if r.random() < 0.7:
        g.outs.append(decode(None, mem, r.randrange(kd)))
    return g


def rings(seed, shared):
    """Lanes that toggle and that no reset loads: only the votes keep them together. Sometimes each one sees the first lane through three columns that sample it.
    If that lane is dead since the power came on, the columns can end the reset with a value that is not decided yet."""
    g = G(seed, shared)
    r = g.r
    lanes = "abc"
    stages, toggle = r.choice([1, 2, 2]), r.choice(g.inputs[2:])
    seen = {(l, i): fwd(g) for l in lanes for i in range(stages)}
    cols = [fwd(g) for _ in range(r.choice([0, 3, 3, 3]))]
    kind, sampled, straight = r.choice(["maj", "maj", "gates", "mux"]), r.choice([0, 0, 1]), r.random() < 0.3
    nrst = {l: g.cell("INV", l, "rst") for l in lanes}
    next_a = None
    for l in lanes:
        go = g.cell("AND2", l, toggle, nrst[l]) if r.random() < 0.9 else toggle
        first = cols and not (straight and l == "a") and g.vote(l, *cols, kind="maj") or seen["a", 0]
        x = g.vote(l, first, seen["b", 0], seen["c", 0], kind=kind)
        for i in reversed(range(stages)):
            if i == 0:
                x = g.cell("XOR2", l, x, go)
                next_a = next_a or x
            q = g.cell("DFF", l, "clk", x)
            tie(g, seen[l, i], q)
            seen[l, i] = x = q
    for j in range(len(cols)):
        q = g.cell("DFF", j, "clk", next_a if sampled == 0 else seen["a", 0])
        tie(g, cols[j], q)
        cols[j] = q
    g.outs.append(g.vote(None, *[seen[l, 0] for l in lanes], kind="maj"))
    if len(g.cells) < 34 and r.random() < 0.3:  # what a lane remembers of a difference goes only to a pin of its own
        g.outs.append(g.cell("DFF", "b", "clk", g.cell("XOR2", "b", seen["a", 0], seen["b", 0])))
    return g


def soup(seed, shared, wild=False):
    """Random gates and registers, with random owners."""
    g = G(seed, shared)
    r = g.r
    nr = r.randint(2, 7)
    parts = ["a", "b", "c", 0, 1, None]
    qs = [fwd(g) for _ in range(nr)]
    nets = g.inputs[1:] + qs
    w = [r.choice([1, 1, 4]) for _ in parts]
    if wild and r.random() < 0.4:
        nets += survivors(g, r.choices(parts, w), r.choice(g.inputs[1:]), r.choice(["1'b0", "1'b0", r.choice(nets)]), r.choice([None, None, "d"]))
    for _ in range(r.randint(3, 16)):
        t = r.choice(TWO + ["INV", "MUX2", "MAJ3", "AND3", "HA", "BUF", "BB", "AND2", "OR2"])
        x = g.cell(t, r.choices(parts, w)[0], *[r.choice(nets) for _ in PINS[t]])
        nets += x if isinstance(x, list) else [x]
    for q in qs:
        t = r.choice(sorted(SEQ - {"DFFN"}) + ["DFF"] * 8 + ["DFFN"] * r.choice([0, 0, 2]) + ASYNC * 4 * wild)
        part = r.choices(parts, w)[0]
        ck = "clk" if r.random() < 0.8 else g.cell("BUF", r.choice(parts), "clk")
        pins = [ck, r.choice(nets)] + [r.choice(["rst"] + nets) for _ in PINS[t][2:]]
        if r.random() < 0.6:
            pins[1] = g.cell("AND2", part, pins[1], g.cell("INV", part, "rst"))
        if len(pins) > 2 and t not in ("DFFE", "DFFCE") and r.random() < 0.7:
            pins[2] = g.cell("INV", part, "rst")
        o = g.cell(t, part, *pins)
        o = r.choice(o) if isinstance(o, list) else o
        tie(g, q, o)
    g.outs += [r.choice([x for c in g.cells for x in c[3].values()]) for _ in range(2)]
    return g


def acyclic(g):
    drv = {o: c for c in g.cells for o in c[3].values()}
    state = {}

    def go(c):
        k = id(c)
        if state.get(k) == 2:
            return True
        if state.get(k) == 1:
            return False
        state[k] = 1
        for p, n in c[2].items():
            if c[0] in SEQ and p not in ("RN", "SN"):
                continue
            if n in drv and not go(drv[n]):
                return False
        state[k] = 2
        return True

    return all(go(c) for c in g.cells)


def mutate(g, times):
    r = g.r
    done = 0
    for _ in range(times * 6):
        if done >= times:
            return
        c = r.choice(g.cells)
        old = (c[0], c[1], dict(c[2]), dict(c[3]))
        k = r.random()
        nets = [x for y in g.cells for x in y[3].values()] + g.inputs[1:]
        ck = CKPIN(c[0]) if c[0] in SEQ else None
        if k < 0.45:  # another net at one pin
            p = r.choice([p for p in c[2] if p != ck] or ["-"])
            if p == "-":
                continue
            c[2][p] = r.choice(nets) if r.random() < 0.93 else r.choice(["1'b0", "1'b1"])
        elif k < 0.6 and c[0] in TWO:
            c[0] = r.choice(TWO)
        elif k < 0.7:  # another owner
            d = r.choice(g.cells)
            c[1], d[1] = d[1], c[1]
        elif k < 0.8:
            c[1] = g.name(r.choice(["a", "b", "c", 0, 1, None])) + f"_{r.randrange(10**6)}"
        elif k < 0.9:  # swap two pins of different cells
            d = r.choice(g.cells)
            p, q = r.choice(list(c[2])), r.choice(list(d[2]))
            if p == ck or (d[0] in SEQ and q == CKPIN(d[0])):
                continue
            c[2][p], d[2][q] = d[2][q], c[2][p]
            if not acyclic(g):
                c[2][p], d[2][q] = d[2][q], c[2][p]
                continue
            done += 1
            continue
        elif c[0] == "DFF":
            c[0] = "DFFE"
            c[2]["E"] = r.choice(nets)
        else:
            continue
        if not acyclic(g):
            c[0], c[1], c[2], c[3] = old
            continue
        done += 1


def verilog(g, clock_out=0.0, extra=True):
    r = g.r
    names = set()
    for c in g.cells:
        while c[1] in names:
            c[1] += "_"
        names.add(c[1])
    drv = {o for c in g.cells for o in c[3].values()}
    outs = [o for o in dict.fromkeys(g.outs)]
    if extra:  # more nets to look at
        more = [o for c in g.cells if ("lane" in c[1] or "col[" in c[1] or r.random() < 0.1) for o in c[3].values()]
        r.shuffle(more)
        outs += [o for o in more[: r.choice([0, 4, 10, 20])] if o not in outs]
    if clock_out == 0:  # no pin shows the clock
        ck = {c[2][CKPIN(c[0])] for c in g.cells if c[0] in SEQ}
        for _ in range(6):
            ck |= {x for c in g.cells if set(c[3].values()) & ck for x in c[2].values()}
        outs = [o for o in outs if o not in ck] or outs[:1]
    vec = r.random() < 0.6 and len(outs) > 1
    esc = lambda n: ("\\" + n + " ") if not n.replace("_", "a").isalnum() else n
    L = [f"module t({', '.join('input ' + i for i in g.inputs)}, {f'output [{len(outs) - 1}:0] o' if vec else ', '.join(f'output o{j}' for j in range(len(outs)))});"]
    L.append(" wire " + ", ".join(sorted(drv)) + ";")
    for t, n, i, o in g.cells:
        L.append(f" {t} {esc(n)} (" + ", ".join(f".{p}({x})" for p, x in {**i, **o}.items()) + ");")
    L += [f" assign o{f'[{j}]' if vec else j} = {o};" for j, o in enumerate(outs)]
    return "\n".join(L + ["endmodule"]) + "\n"


def clocks(g, clock_out):
    """Loose buffers in front of some of the registers"""
    r = g.r
    seq = [c for c in g.cells if c[0] in SEQ and c[2][CKPIN(c[0])] == "clk"]
    for _ in range(r.choice([1, 1, 2, 3])):
        if not seq:
            return
        some = r.sample(seq, r.randint(1, max(1, len(seq) // 2)))
        if r.random() < 0.6:  # the registers of a single part, plus one that nobody reads: the buffer stays loose
            one = r.choice(seq)[1]
            tag = lambda n: n.split("_lane_")[1][0] if "_lane_" in n else n.split("]")[0]
            some = [c for c in seq if tag(c[1]) == tag(one)]
        k = g.cell("BUF", None, r.choice(["clk", "clk", *[c[3]["Y"] for c in g.cells if c[0] == "BUF" and c[1].startswith("x") and c[2]["A"] == "clk"]]))
        for c in some:
            if r.random() < 0.8:
                c[2][CKPIN(c[0])] = k
        if r.random() < 0.7:
            g.cell("DFF", None, k, r.choice(g.inputs[1:]))
        if r.random() < clock_out:
            g.outs.append(k)


def make(seed, loose_clocks=False, clock_out=0.0, wild=False):
    """(circuit, kind, how many random changes it got)"""
    r = random.Random(seed * 7 + 1)
    f = r.choices([tmr, code, soup], [6, 0 if wild else 3, 3 if wild else 1.5])[0] if wild or seed % 8 != 6 else rings
    g = f(seed, 0.3 if loose_clocks else 0.1, **({"wild": True} if wild else {}))
    resolve(g)
    if loose_clocks:
        clocks(g, clock_out)
    m = r.choices([0, 1, 2, 3, 5], [3, 4, 3, 1, 1])[0]
    mutate(g, m)
    if sum(c[0] in SEQ for c in g.cells) > 13:  # too big for the brute force
        return make(seed + 10**9, loose_clocks, clock_out, wild)
    return g, f.__name__, m
