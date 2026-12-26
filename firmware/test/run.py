#!/usr/bin/env python3
"""The driver in C against the circuit, end to end. From the root of the repository:

    python firmware/test/run.py [seed]               against the Verilog, a couple of minutes. --runs 2500 tries more programs at random
    python firmware/test/run.py --mutants            are these tests any good? They run again with a mistake in the driver, one at a time, and have to notice each one
    python firmware/test/run.py --gates              against the gates that left the router, with the models of the cells that SkyWater publishes
    python firmware/test/run.py --gates --lost all   the same, with each of the 20 parts of the chip turned into noise from power-on

firmware/src is compiled as it is for this computer. The functions of its radlink_hal_t move the pins of the simulated chip, with the edges of the SPI at any moment and
a random pause between transactions, as a program would do. The symbols that come out go through the receiver of sim/receptor_ccsds.py, which shares no code with the
chip nor with the driver, and the frames have to come back whole and in order.
It needs a C and C++ compiler and Yosys, which translates the Verilog to C++. --gates needs Icarus Verilog instead, and PDK_ROOT, or PDK_VERILOG with the folder of the
PDK that has the models.
"""
import argparse
import ctypes as c
import os
import random
import subprocess
import sys
import tempfile
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / d) for d in ("sim", "gen", "notebook")]
from receptor_ccsds import tramas  # noqa: E402

TOP = "radlink_soc_v54_top"
SOURCE = ROOT / "firmware/src/radlink.c"
OK, BUSY, E_ARG, E_SCK, E_RATE, E_NO_CHIP, E_RESET, E_SPI, E_CUT, E_LOST, E_DAMAGED, E_TIMEOUT, E_SELF_TEST = range(13)
TX_START, TX_CONT, READ_STATUS, TX_END_CRC, BIST_ECC, BIST_TMR, WRITE_DIV, READ_DIV, READ_FRAMES = 0x81, 0x82, 0x03, 0x0A, 0x0C, 0x8D, 0x0F, 0x90, 0x11
RULES = {2: (0.5, 2), 4: (1, 4)}      # what radlink.h asks for. With an SPI so many times as fast as the data, the longest pause between two transactions and between two
                                      # calls to radlink_poll, in bytes that go out
Bytes = c.POINTER(c.c_uint8)
TRANSFER, DELAY = c.CFUNCTYPE(None, c.c_void_p, Bytes, Bytes, c.c_size_t), c.CFUNCTYPE(None, c.c_void_p, c.c_uint32)
SWITCH = c.CFUNCTYPE(None, c.c_void_p, c.c_bool)


class Hal(c.Structure):
    _fields_ = [("ctx", c.c_void_p), ("transfer", TRANSFER), ("delay_us", DELAY), ("tx_enable", SWITCH), ("reset", SWITCH),
                ("clk_hz", c.c_uint32), ("sck_hz", c.c_uint32)]


class Health(c.Structure):
    _fields_ = [(n, c.c_uint32) for n in ("hits", "repairs", "words", "frames", "damaged")] + [("overflow", c.c_bool)]


def run(*cmd, **kw):
    p = subprocess.run([str(x) for x in cmd], capture_output=True, text=True, **kw)
    if p.returncode:
        raise SystemExit(f"{cmd[0]} failed:\n{(p.stdout + p.stderr)[-2000:]}")
    return p.stdout


def driver(work, text=None, name="radlink"):
    """The driver as a library. text: another version of it, with a mistake."""
    out, source, warnings = work / f"{name}.so", SOURCE, "-Wall -Wextra -Wpedantic -Wconversion -Wshadow -Werror".split()
    if text:
        source, warnings = work / f"{name}.c", ["-w"]
        source.write_text(text)
    run(os.environ.get("CC", "cc"), "-std=c99", *warnings, "-O1", "-shared", "-fPIC", f"-I{SOURCE.parent}", "-o", out, source)
    lib = c.CDLL(str(out))
    lib.radlink_rate.restype = c.c_uint32
    lib.radlink_init.argtypes = [c.c_void_p, c.POINTER(Hal), c.c_uint32]
    return lib


class Verilog:
    """The chip as a library in C++."""

    @staticmethod
    def build(work):
        from gen_seu_v54 import FILES
        run("yosys", "-q", "-p", f"read_verilog {' '.join(f'rtl/{f}' for f in FILES)}; hierarchy -top {TOP}; setattr -mod -unset keep_hierarchy *; "
                                 f"setattr -unset keep_hierarchy c:*; proc; flatten; opt -full; clean -purge; write_cxxrtl -O6 -g0 {work}/verilog.cc", cwd=ROOT)
        include = Path(run("yosys-config", "--datdir").strip()) / "include/backends/cxxrtl/runtime"
        run(os.environ.get("CXX", "c++"), "-std=c++14", "-O1", "-w", "-shared", "-fPIC", f"-I{include}", f"-I{work}", "-o", work / "chip.so", ROOT / "firmware/test/chip.cc")
        return Verilog.again(work)

    @staticmethod
    def again(work):
        lib = c.CDLL(str(work / "chip.so"))
        lib.chip_new.restype = lib.chip_order.restype = lib.chip_symbols.restype = c.c_ssize_t
        lib.chip_delete.argtypes, lib.chip_order.argtypes = [c.c_void_p], [c.c_void_p, c.c_char, c.c_long]
        lib.chip_symbols.argtypes = [c.c_void_p, c.POINTER(c.POINTER(c.c_longlong))]
        return lambda: Verilog(lib)

    def __init__(self, lib):
        self.lib, self.chip = lib, lib.chip_new()

    def order(self, op, n=0):
        return self.lib.chip_order(self.chip, op.encode(), int(n))

    def close(self):
        where = c.POINTER(c.c_longlong)()
        out = where[:n] if (n := self.lib.chip_symbols(self.chip, c.byref(where))) else []
        self.lib.chip_delete(self.chip)
        return out


class Gates:
    """The netlist in Icarus Verilog. lost: the parts of it that are noise, which changes some five times per cycle."""

    @staticmethod
    def build(work, netlist, lost=()):
        import noise as nv
        import second_opinion as so
        text, cells = so.read(netlist)
        who = so.parts(cells, nv.NAMES, {*nv.INPUTS, *nv.LOOK, *nv.REPORT})
        gone = set().union(*(who[n] for n in lost)) if lost else set()
        name = "_".join(["gates", *lost]).replace("[", "").replace("]", "")
        (work / f"{name}.v").write_text("`timescale 1ns/1ps\n" + so.module(text, cells, "gates", gone, "v[{k}]", so.noise(len(gone)).replace("0.05", "0.2") if gone else "", TOP))
        models = Path(os.environ.get("PDK_VERILOG") or Path(os.environ["PDK_ROOT"]) / "sky130A/libs.ref/sky130_fd_sc_hd/verilog")
        run("iverilog", "-g2012", "-DFUNCTIONAL", "-DUNIT_DELAY=#1", "-s", "chip", "-o", work / name, work / f"{name}.v", models / "primitives.v", models / "sky130_fd_sc_hd.v",
            ROOT / "firmware/test/chip.v")
        return lambda: Gates(work / name)

    def __init__(self, program):
        self.file = program.with_name(f"{program.name}_{id(self)}.txt")
        self.sim = subprocess.Popen(["vvp", str(program), f"+symbols={self.file}"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)

    def order(self, op, n=0):
        self.sim.stdin.write(f"{op} {int(n)}\n")
        while not (line := self.sim.stdout.readline()).strip().isdigit():       # what the simulator says on its own
            if not line:
                raise SystemExit("the simulation ended")
        return int(line)

    def close(self):
        self.sim.stdin.close()
        self.sim.wait()
        return [int(x) for x in self.file.read_text().split()]


class Board:
    """The chip, the driver and the wires between them. gap: nanoseconds between two transactions. at: what somebody else does right before a transaction, by its number."""

    def __init__(self, lib, chip, clk=50_000_000, sck=3_500_000, gap=(300, 2000), seed=1, reset=True):
        self.lib, self.chip, self.rnd, self.gap, self.clk, self.deaf = lib, chip(), random.Random(seed), gap, clk, None
        self.order, self.at, self.orders, self.sizes, self.when, self.idle = self.chip.order, {}, [], [], [], 0
        self.order("p", 10**12 // clk)
        self.order("h", 5 * 10**11 // sck)
        self.wait(20e9 / clk)
        if not reset:                                    # the board does it alone
            self.order("r", 1)
            self.wait(20e9 / clk)
        self.hal = Hal(None, TRANSFER(self.transfer), DELAY(self.delay), SWITCH(lambda _, on: self.order("e", on)),
                       SWITCH(lambda _, on: self.order("r", not on)) if reset else SWITCH(), clk, sck)
        self.r = c.create_string_buffer(1024)
        self.keep = []

    def wait(self, ns):
        while ns >= 1:
            self.order("w", min(ns, 10**8))
            ns -= 10**8

    def delay(self, _, us):
        self.idle += us
        self.wait(1000 * us)

    def byte(self):
        """Nanoseconds that a byte of data takes to go out."""
        return 8e9 / self.lib.radlink_rate(self.r)

    def transfer(self, _, tx, rx, n):
        cycle = 1e9 / self.clk
        self.at.pop(len(self.orders), lambda: None)()
        self.orders.append(tx[0]), self.sizes.append(n)
        self.wait(self.rnd.uniform(*self.gap))
        began = self.order("c")
        self.order("s", 0)
        self.wait(self.rnd.uniform(3, 10) * cycle)
        for i in range(n):
            got = self.order("x", tx[i])
            rx[i] = got if self.deaf is None else self.deaf
        self.wait(self.rnd.uniform(3, 10) * cycle)
        self.order("s", 1)
        self.when.append((began, self.order("c")))                  # in cycles of clk

    def by_hand(self, *tx):
        """A transaction that the driver knows nothing about."""
        rx = (c.c_uint8 * len(tx))()
        self.transfer(None, (c.c_uint8 * len(tx))(*tx), rx, len(tx))
        return rx[-1]

    def reset(self, ns=500):
        self.order("r", 0), self.wait(ns), self.order("r", 1), self.wait(ns)

    def init(self, rate):
        return self.lib.radlink_init(self.r, c.byref(self.hal), rate)

    def begin(self, data):
        self.keep.append(buf := (c.c_uint8 * max(len(data), 1))(*data))
        return self.lib.radlink_begin(self.r, buf, c.c_size_t(len(data)))

    def send(self, data, poll=False):
        if not poll:
            self.keep.append(buf := (c.c_uint8 * len(data))(*data))
            return self.lib.radlink_send(self.r, buf, c.c_size_t(len(data)))
        e = self.begin(data)
        while e == OK and (e := self.lib.radlink_poll(self.r)) == BUSY:
            e = OK
            most = rules(self.hal.sck_hz, self.lib.radlink_rate(self.r))[1]
            self.wait(self.rnd.choice([0, self.rnd.random(), 1]) * most * self.byte())         # the program does something else for a while
        return e

    def flush(self):
        return self.lib.radlink_flush(self.r)

    def health(self):
        h = Health()
        e = self.lib.radlink_health(self.r, c.byref(h))
        return e, {n: getattr(h, n) for n, _ in Health._fields_}

    def quiet(self):
        """True if nothing else goes out."""
        before = self.order("n")
        self.wait(30 * self.byte())
        return self.order("n") == before

    def received(self, **how):
        """Turns the chip off and decodes everything that it transmitted. Returns the frames, None for each one that the receiver drops, and how many times the output
        stopped in the middle of a frame: this receiver has no clock and does not mind those pauses, but a real one loses the frame.
        After a reset the encoder starts again from zero, and a decoder that did not know it may lose the frame before or the one after. Here it knows."""
        step = round(self.clk / (self.lib.radlink_rate(self.r) or 1))
        self.wait(24e9 * step / self.clk)
        pieces = [[]]
        for x in self.chip.close():
            pieces.append([]) if x < 0 else pieces[-1].append(x)
        frames, pauses = [], 0
        for p in filter(None, pieces):
            now = tramas([(x >> 1 & 1, x & 1) for x in p], **how)[0]
            frames += now
            starts, at = set(), 0
            for f in now:
                starts.add(at)
                at += 8 * (4 + len(f or b"") + 2)
            pauses += sum((y >> 2) - (x >> 2) > step and i not in starts for i, (x, y) in enumerate(zip(p, p[1:]), 1)) if None not in now else 0
        return frames, pauses


class Late(random.Random):
    """Every pause, as long as it can be."""
    def uniform(self, _, most):
        return most

    def choice(self, _):
        return 1


def rules(sck, rate):
    return max((ratio, most) for ratio, most in RULES.items() if sck >= ratio * rate)[1]


def data(rnd, n):
    return bytes(rnd.randrange(256) for _ in range(n))


def crc16(frame, crc=0xFFFF):
    for byte in frame:
        crc ^= byte << 8
        for _ in range(8):
            crc = (crc << 1 ^ 0x1021) & 0xFFFF if crc & 0x8000 else crc << 1
    return crc


# ---- All goes well ----
def everyday(desk, sizes, rate=1_000_000, name="", **how):
    """Frames of several sizes one after the other. They have to arrive whole, in order and without pauses, and nobody may complain."""
    b = Board(*desk, **how)
    e = [b.init(rate)]
    sent = [data(b.rnd, n) for n in sizes]
    e += [b.send(f, poll=i % 2 == 1) for i, f in enumerate(sent)]
    e.append(b.flush())
    quiet = b.quiet()
    err, h = b.health()
    real = b.lib.radlink_rate(b.r)
    got, pauses = b.received(largo=max(sizes) + 2)
    return (not any(e) and err == OK and got == sent and not pauses and quiet and h == dict(hits=0, repairs=0, words=0, frames=len(sent), damaged=0, overflow=False)
            and real <= rate, f"{name}{len(sent)} frames of {min(sizes)} to {max(sizes)} bytes at {real:,} bit/s: {sum(a == s for a, s in zip(got, sent))} arrive, {pauses} pauses; "
            f"the chip counts {h['frames']} frames, {h['damaged']} damaged, {h['hits']} hits{'' if quiet else ', and something went out after radlink_flush'}"
            f"{'' if not any(e) else ', errors ' + str(e)}")


def slow_clock(desk):
    return everyday(desk, [30, 5, 18], 9600, "with a clock of 2 MHz, ", clk=2_000_000, sck=140_000, gap=(5000, 60000))


def anything(desk, seed, runs):
    """Any clock, rate and pause inside of what radlink.h asks for, up to its limits."""
    rnd, frames, bad = random.Random(seed), 0, []
    for _ in range(runs):
        clk = rnd.choice([50_000_000, 25_000_000, 10_000_000, 2_000_000])
        sck = int(clk / 14 / rnd.choice([1, 1.02, 1.5, 3]))
        rate = int(rnd.choice([sck / 2, max(clk / 256 + 1, sck / 4), rnd.uniform(max(clk / 256 + 1, sck / 16), sck / 2)]))
        longest = max(rnd.choice([1, rnd.uniform(0.2, 1)]) * rules(sck, rate)[0] * 8e9 / rate, 3.3e9 / clk)
        sizes = [rnd.choice([rnd.randrange(1, 8), rnd.randrange(8, 40), rnd.randrange(14, 20), rnd.randrange(40, 200)]) for _ in range(rnd.choice([rnd.randrange(2, 14), 24]))]
        good, text = everyday(desk, sizes, rate, clk=clk, sck=sck, gap=(rnd.choice([3.2e9 / clk, longest]), longest), seed=rnd.randrange(1 << 30), reset=rnd.random() < 0.5)
        frames += len(sizes)
        bad += [] if good else [f"clock {clk}, SPI {sck}, rate {rate}, pauses up to {longest:.0f} ns: {text}"]
    return not bad, f"{runs} programs with any clock, rate and pause that the driver allows, {frames:,} frames: {len(bad)} went wrong" + "".join("\n    " + t for t in bad[:5])


def always_late(desk):
    """The longest pauses that radlink.h accepts, every time. Frames of every size, each one with the chip at rest, and then one after the other."""
    good, frames, stops = True, 0, 0
    for ratio, (pause, _) in RULES.items():
        for poll in (True, False):
            b = Board(*desk)
            b.gap = (pause * 8e9 * ratio / b.hal.sck_hz,) * 2
            sent = [data(b.rnd, n) for n in range(1, 61)]
            b.rnd = Late(1)
            e = [b.init(b.hal.sck_hz // ratio)]
            for f in sent:
                e += [b.send(f, poll), b.flush()]
            e += [b.send(f, poll) for f in sent] + [b.flush()]
            got, pauses = b.received(largo=62)
            good &= not any(e) and got == sent * 2
            frames, stops = frames + len(got), stops + pauses
    return good and not stops, f"programs that always take as long as they may, {frames} frames of 1 to 60 bytes: {stops} pauses in the middle of one"


def right_behind(desk):
    """A frame right after another one, whose CRC still waits for room in a full memory. When a word leaves there is room for two cycles, until the CRC takes it, and a
    driver that looks right then would begin too soon: the chip drops that frame. It looks at each cycle around that moment."""
    good, frames = True, [bytes(range(20)), bytes(range(5))]

    def after(k):
        b = Board(*desk, gap=(60, 60))
        b.rnd = Late(1)
        ok = b.init(200_000) == b.send(frames[0]) == OK
        b.order("t", 20_000 * k)
        return b, ok, b.order("c"), len(b.orders)

    b, _, start, first = after(0)
    b.send(frames[1])
    look = b.when[b.orders.index(READ_STATUS, first)][0] - start + 124              # its first byte is in: 8 bits of 14.3 cycles, and the pauses
    b, _, start, _ = after(0)
    leaves, word = 0, b.order("d")
    while leaves < look:                                                            # the next word that leaves after that
        while b.order("d") == word:
            b.order("t", 20_000)
        leaves, word = b.order("c") - start, b.order("d")
    for k in range(max(0, leaves - look - 20), leaves - look + 20):
        b, ok, *_ = after(k)
        good &= ok and b.send(frames[1]) == b.flush() == OK and b.received()[0] == frames
    return good, "one frame right after another: the second one waits until the CRC of the first one is in the memory"


def counts(desk):
    """What radlink_health adds up, against what was done to the chip. Its counters have 4 and 8 bits, and here they would turn around or fill up several times."""
    b = Board(*desk, reset=False)
    e, sent = [b.init(250_000)], []                                 # slow, so that no word goes out before the chip repairs it in its place

    def hits(n):
        for _ in range(n):
            b.by_hand(BIST_TMR), b.wait(100)

    for i in range(30):
        hits(1)
        if i % 3 == 0:                                              # and a wrong bit in the memory, while the frame goes in
            b.at[len(b.orders) + 6] = lambda: b.by_hand(BIST_ECC)
        sent.append(data(b.rnd, 40))
        e.append(b.send(sent[-1]))
        if i == 14:
            hits(120), e.append(b.flush()), hits(120), e.append(b.health()[0])
    e.append(b.flush())
    err, h = b.health()
    good = not any(e) and err == OK and h == dict(hits=280, repairs=10, words=0, frames=30, damaged=0, overflow=False)
    hits(300)
    full = b.health()[1]
    good &= full["overflow"] and full["hits"] == 280 + 255
    hits(3)
    good &= [b.init(250_000), b.health()] == [OK, (OK, dict(hits=0, repairs=0, words=0, frames=0, damaged=0, overflow=False))]
    return good and b.received()[0] == sent, (f"adds up what the chip counts: {h['hits']} hits of 280, {h['repairs']} words repaired of 10, {h['frames']} frames of 30. "
                                              "It says when a counter filled up, and radlink_init starts from 0")


def arguments(desk):
    """The limits of radlink_init, at each side. After it refuses something, no function moves a pin."""
    good = True
    for clk, sck, rate, want in ((50_000_000, 3_571_428, 10**6, OK), (50_000_000, 3_571_429, 10**6, E_SCK), (50_000_000, 3_500_000, 1_750_000, OK), (50_000_000, 3_500_000, 1_750_001, E_RATE),
                                 (50_000_000, 3_500_000, 195_313, OK), (50_000_000, 3_500_000, 195_312, E_RATE), (50_000_000, 3_500_000, 0, E_ARG), (0, 3_500_000, 10**6, E_ARG)):
        b = Board(*desk)
        b.hal.clk_hz, b.hal.sck_hz = clk, sck
        good &= b.init(rate) == want
        if want == OK:
            n = round(clk / b.lib.radlink_rate(b.r))
            good &= clk / n <= rate < clk / (n - 1) and b.begin(b"") == E_ARG and b.begin(b"abc") == OK and b.begin(b"abc") == b.flush() == b.health()[0] == E_ARG
        else:
            good &= b.begin(b"abc") == b.lib.radlink_poll(b.r) == b.flush() == b.health()[0] == b.lib.radlink_self_test(b.r) == E_ARG
            b.lib.radlink_command(b.r, TX_END_CRC)
            good &= b.lib.radlink_read(b.r, READ_DIV) == 0 and not b.orders
    for missing in ("transfer", "delay_us", "tx_enable", "reset"):  # the driver can work without the last two, but not its self-test
        b = Board(*desk)
        setattr(b.hal, missing, type(getattr(b.hal, missing))())
        good &= b.init(10**6) == (E_ARG if missing in ("transfer", "delay_us") else E_NO_CHIP if missing == "reset" else OK)
        if missing == "reset":                                      # the board does it alone
            b.reset()
            good &= b.init(10**6) == OK
        good &= b.lib.radlink_self_test(b.r) == E_ARG
    return good, "accepts an SPI, a rate and a frame up to their limits and refuses the rest, or a board without what it needs, and then it does not move a pin"


def self_test(desk):
    frame, good, said = bytes(range(20)), True, []
    b = Board(*desk, gap=(60, 300))
    b.init(10**6)
    first = len(b.orders)
    good &= b.lib.radlink_self_test(b.r) == b.send(frame) == b.flush() == OK
    orders = b.orders[first:]
    good &= b.health()[1]["hits"] == 0 and b.received()[0] == [frame] and {BIST_ECC, BIST_TMR} <= set(orders)
    if BIST_ECC in orders:                                          # the datasheet asks for 140 cycles before the next one, which reads the repairs
        k = first + orders.index(BIST_ECC)
        good &= b.when[k + 1][0] - b.when[k][1] >= 140
    for what in (BIST_ECC, BIST_TMR):                               # the chip does not hear one of the two orders: nothing breaks, so nothing is counted
        b = Board(*desk)
        b.init(10**6)
        k = first + orders.index(what) if what in orders else first
        b.at[k], b.at[k + 1] = (lambda b=b: b.order("f", 0)), (lambda b=b: b.order("f", -1))
        said.append(b.lib.radlink_self_test(b.r))
        good &= b.send(frame) == b.flush() == OK and b.received()[0] == [frame]
    return good and said == [E_SELF_TEST] * 2, ("self-test: the chip repairs the two faults and counts them, and nothing goes out. If it does not, the driver says it, "
                                                "and the chip goes on as before")


# ---- Something goes wrong ----
def nobody(desk):
    """The chip loses its power, at rest or in the middle of a frame, and its answer stays at 0 or at 1."""
    good, n = True, 0
    for rate in (195_313, 10**6):
        for level in (0, 0xFF):
            b = Board(*desk)
            b.deaf = level
            good &= b.init(rate) == E_NO_CHIP
            for poll in (False, True):
                for k in range(0, 14, 1 if rate > 200_000 else 5):
                    b = Board(*desk)
                    b.init(rate), b.send(bytes(14))
                    b.at[len(b.orders) + k] = lambda b=b: setattr(b, "deaf", level)
                    first = b.send(bytes(range(40)), poll)
                    b.deaf = level
                    after = b.flush(), b.health()[0], b.send(b"abc", poll)
                    good &= first != BUSY and after == (E_NO_CHIP,) * 3
                    n += 1
    b = Board(*desk)
    good &= b.init(10**6) == b.send(b"abc") == b.flush() == b.health()[0] == OK
    b.deaf = 0
    good &= b.health() == (E_NO_CHIP, dict(hits=0, repairs=0, words=0, frames=1, damaged=0, overflow=False))      # the counts of the last time
    return good, f"says when nobody answers. {n} times the chip lost its power, at rest or in the middle of a frame"


def reset_by_others(desk):
    """Somebody else resets the chip, at each moment of a frame. A frame that is lost never goes without an error, and after radlink_init all is well."""
    good, lost = True, 0
    for k in range(24):
        b = Board(*desk, seed=k)
        b.init(10**6)
        frames = [data(b.rnd, 20) for _ in range(3)]
        good &= b.send(frames[0]) == b.flush() == OK
        b.at[len(b.orders) + k] = b.reset
        e = [b.send(frames[1]), b.flush()]
        late = bool(b.at)                                           # it comes after the last transaction
        if late:
            b.at.clear(), b.reset()
        good &= b.health()[0] == E_RESET and b.init(10**6) == b.send(frames[2]) == b.flush() == OK
        got = b.received(fijo=20)[0]
        good &= got.count(frames[0]) == got.count(frames[2]) == 1 and (frames[1] in got or any(e)) and (any(e) or late)
        lost += frames[1] not in got
    return good and lost > 9, f"notices that somebody else reset the chip, in 24 moments of a frame, and starts again. {lost} frames were lost, and it said so each time"


WRONG = {"f": "one wrong bit that goes to the chip", "g": "one wrong bit that comes back from the chip", "j": "one pulse of the SPI clock less", "y": "one pulse of the SPI clock more"}


def one_wrong_bit(desk, seed, what):
    """One bit changes on its way to the chip, or on its way back, or the clock of the SPI has one pulse less, or one more, in each place of the second of three frames and of
    radlink_flush. The receiver knows how long the frames are, as in a real link. No frame may be lost without an error."""
    rnd, count, good, alone = random.Random(seed), Counter(), True, 0
    ends_in_0 = next(f for f in iter(lambda: data(rnd, 12), None) if crc16(f) & 0xFF == 0)
    for frames in ([data(rnd, 12) for _ in range(3)], [data(rnd, 4)] * 3, [data(rnd, 12), ends_in_0, data(rnd, 12)], [data(rnd, n) for n in (12, 60, 12)]):
        places = [None]                                             # a transaction and one of its bits. The first time, none is wrong
        for place in places:
            b = Board(*desk, seed=seed)
            b.init(1_750_000)
            e, first = [b.send(frames[0]), b.flush()], len(b.orders)
            if place:
                b.at[place[0]], b.at[place[0] + 1] = (lambda: b.order(what, place[1])), (lambda: b.order(what, -1))
            e += [b.send(frames[1]), b.flush()]
            if e[-1] == OK:                                         # then nothing else goes out, although the answer that said so was the wrong one
                before = b.order("n")
                b.wait(3 * b.byte())
                good &= b.order("n") == before
            if not place:
                places += [(t, k) for t in range(first, len(b.orders)) for k in range(8 * b.sizes[t])]
            b.order(what, -1)
            last = b.send(frames[2])
            if last in (E_RESET, E_NO_CHIP):                        # that bit wrote another divider
                e.append(last)
                b.init(1_750_000)
                last = b.send(frames[2])
            e += [last, b.flush()]
            out, got = b.chip.close(), []
            for piece in "".join("|" if x < 0 else "0123"[x & 3] for x in out).split("|"):
                for n in {len(f) for f in frames}:
                    got += [f for f in tramas([(int(x) >> 1, int(x) & 1) for x in piece], fijo=n)[0] if f] if piece else []
            told, whole = any(e), all(got.count(f) == frames.count(f) for f in frames)
            good &= set(got) <= set(frames) and frames[0] in got and frames[2] in got and (told or whole)
            good &= e.count(E_SPI) < 2 and not (what == "g" and {E_RESET, E_NO_CHIP} & set(e))     # it is told once, and the chip is there and nobody reset it
            if place:
                count["no harm" if whole and not told else "a false alarm" if whole else "lost, and the driver says it" if told else "lost, and nobody knows"] += 1
                order = b.orders[place[0]]
                alone += order == TX_START and place[1] < 8 and sum(x >= 0 for x in out) == 8 * 2 * (12 + 6) and len(frames[1]) == 60
    # If the chip did not hear the order that starts a long frame, nothing of it goes out
    good &= what != "f" or alone == 8
    return good, (f"{WRONG[what]}, in each of {sum(count.values()):,} places: the receiver never takes a wrong "
                  "frame. " + "; ".join(f"{t}: {n:,}" for t, n in count.most_common()))


def slow_host(desk, seed):
    """Programs that take too long between transactions. If the output stops in the middle of a frame, the driver has to say it, and only then."""
    rnd, count, good = random.Random(seed), Counter(), True
    for i in range(100):
        rate = rnd.randrange(400_000, 1_750_000)
        gap = rnd.uniform(1, 3) * 8e9 / rate
        b = Board(*desk, gap=(gap / 2, gap), seed=rnd.randrange(1 << 30))
        b.init(rate)
        e = []
        for _ in range(5):
            e += [b.send(data(rnd, rnd.randrange(1, 60))), b.flush() if i % 2 else OK]
        count["soon"] += i % 2 == 0 and E_CUT in e
        e.append(b.flush())
        h = b.health()[1]
        pauses = b.received()[1]
        good &= set(e) <= {OK, E_CUT} and (E_CUT in e) == (pauses > 0) == (h["damaged"] > 0)
        count["cut"] += E_CUT in e
    return good and count["cut"] > 9 and count["soon"] > 4, f"100 programs too slow for their rate: in {count['cut']} the chip cut some frame, and the driver said it in all of those and in no other"


def damaged(desk, seed):
    """Two wrong bits in a word of the memory while a frame goes out: the code cannot repair it."""
    good, seen, rnd = True, Counter(), random.Random(seed)
    for k in range(30):
        b = Board(*desk, seed=k)
        b.init(10**6)
        frames = [data(rnd, 40) for _ in range(3)]
        e = [b.send(frames[0])]
        b.at[len(b.orders) + 5 + k % 7] = lambda: b.order("u", 2 + k % 5)
        e += [b.send(frames[1]), b.flush(), b.send(frames[2]), b.flush()]
        h = b.health()[1]
        got = b.received(fijo=40)[0]
        whole = sum(f in got for f in frames)
        good &= (e.count(E_DAMAGED) == 1) == (whole < 3) == (h["damaged"] == 1) and set(e) <= {OK, E_DAMAGED} and h["words"] == h["damaged"] and h["frames"] == 3
        seen[whole] += 1
    return good and seen[2] > 9, f"two wrong bits in a word that waits: {seen[2]} frames of {seen[2] + seen[3]} spoiled, and the driver said it in all of those and in no other"


def by_others(desk):
    """More bytes than the chip has room for, and a frame on top of the CRC of another one."""
    said = []
    for more in (range(16), range(1)):
        b = Board(*desk)
        b.init(10**6)
        b.order("e", 0)
        b.by_hand(TX_START, *range(16)), b.by_hand(TX_CONT, *more), b.by_hand(TX_END_CRC), b.by_hand(TX_START, 1, 2)
        b.order("e", 1)
        frame = data(b.rnd, 20)
        said += [b.flush(), b.send(frame), b.flush(), frame in b.received(fijo=20)[0]]
    return said == [E_LOST, OK, OK, True] * 2, "says when the chip had to drop bytes or a frame"


def between_two_reads(desk):
    """A frame begins after its count was read and before CLEAR erases it, so nobody can know how many have gone out. That is no reason to complain."""
    b = Board(*desk)
    b.init(10**6)
    b.order("e", 0)
    frames = [data(b.rnd, 5) for _ in range(3)]
    e = [b.send(f) for f in frames[:2]]                             # both fit inside of the chip
    for on, n in ((1, 6), (0, 6), (1, 1), (0, 6)):                  # the first one is cut, and that is the reason for a CLEAR
        b.order("e", on), b.wait(n * b.byte())
    b.at[len(b.orders) + 7] = lambda: (b.order("e", 1), b.wait(9 * b.byte()))
    e += [b.health()[0], b.flush(), b.send(frames[2]), b.flush()]
    good = b.orders[-1] and b.received(fijo=5)[0][-2:] == frames[1:]
    return good and e == [OK, OK, E_CUT, OK, OK, OK], "does not complain if a frame begins while its counters are being erased"


def silent(desk):
    """tx_en at 0, for a while and for good."""
    frame, good = bytes(range(60)), True
    b = Board(*desk)

    def delay(_, us):                                               # somebody turns it on after the time of 40 bytes
        b.delay(_, us)
        if b.idle > 40 * 8:
            b.order("e", 1)

    b.hal.delay_us = DELAY(delay)
    b.init(10**6), b.order("e", 0)
    b.idle = 0
    good &= b.send(frame) == b.flush() == OK and b.received()[0] == [frame]
    b = Board(*desk)
    b.init(10**6), b.order("e", 0)
    b.idle = 0
    good &= b.send(frame) == E_TIMEOUT and 60 * 8 < b.idle < 80 * 8
    b.order("e", 1), b.wait(20 * b.byte())                          # the bytes that went in are lost, and the next frame starts as any other
    good &= b.send(frame[:20]) in (OK, E_CUT) and b.flush() in (OK, E_CUT) and b.send(frame[20:40]) == b.flush() == OK and b.received(fijo=20)[0][-2:] == [frame[:20], frame[20:40]]
    b = Board(*desk)
    b.init(10**6), b.order("e", 0)
    good &= b.send(frame[:10]) == OK                                # it fits inside of the chip, so only radlink_flush can notice
    b.idle = 0
    good &= b.flush() == E_TIMEOUT and 60 * 8 < b.idle < 80 * 8
    b.order("e", 1)
    good &= b.flush() == OK and b.received()[0] == [frame[:10]]
    return good, "says when the chip does not transmit, and not too soon"


def to_the_end(desk):
    """radlink_flush, called at sixteen moments, at the slowest rate. And again, with its first answer wrong: the one that says if the memory is empty."""
    good = True
    for k in range(32):
        b = Board(*desk, gap=(60, 60))
        frame = data(b.rnd, 3 + k % 4)
        good &= b.init(195_313) == b.send(frame) == OK
        b.wait(k % 16 / 8 * b.byte())
        if k > 15:
            n = len(b.orders)
            b.at[n], b.at[n + 1] = (lambda: b.order("g", 9)), (lambda: b.order("g", -1))
        good &= b.flush() == OK
        asked = max(began for order, (began, _) in zip(b.orders, b.when) if order == READ_FRAMES)
        b.wait(30 * b.byte())
        out = [x for x in b.chip.close() if x >= 0]
        good &= out[-1] >> 2 < asked and tramas([(x >> 1 & 1, x & 1) for x in out])[0] == [frame]
    return good, "radlink_flush asks how the frames went after the last symbol is out, and not before. Not even if the answer that says that all is out arrives wrong"


def bad_start(desk):
    """One wrong bit in what radlink_init says, in each place: either it complains, or the chip works as it should."""
    good, said, frame = True, Counter(), bytes(range(30))
    for k in range(7 * 8):
        b = Board(*desk, seed=k)
        b.order("f", k)
        e = b.init(10**6)
        b.order("f", -1)
        said[e] += 1
        good &= e != OK or b.send(frame) == b.flush() == OK and b.received()[0] == [frame]
    return good and said[OK] < 56, f"one wrong bit while the driver starts the chip, in each place: it complains in {56 - said[OK]}, and in the other {said[OK]} the chip works"


def timing(desk, seed):
    """The times of the SPI that docs/datasheet.md asks for, at their limit and at any phase of the clock."""
    rnd, cycle, count = random.Random(seed), 20000, {}
    for what, low in (("write", 3), ("read", 7)):
        chip = desk[1]()
        wait = lambda cycles: chip.order("t", cycles * cycle)

        def byte(value):
            got = 0
            for i in range(7, -1, -1):
                chip.order("m", rnd.randrange(2)), wait(low - 1), chip.order("m", value >> i & 1), wait(1)
                got = got << 1 | chip.order("i")
                chip.order("k", 1), wait(2), chip.order("m", rnd.randrange(2)), wait(1), chip.order("k", 0)
            return got

        def transaction(command, value):
            chip.order("t", rnd.randrange(cycle)), chip.order("s", 0)
            byte(command)
            got = byte(value)
            chip.order("s", 1), wait(3)
            return got

        wait(20), chip.order("r", 1), wait(20)
        bad = 0
        for _ in range(3000):
            value = rnd.randrange(256)
            transaction(WRITE_DIV, value)
            if what == "write":
                low, keep = 7, low
            bad += transaction(READ_DIV, 0) != value
            if what == "write":
                low = keep
        chip.close()
        count[what] = bad
    return not any(count.values()), f"the times of the SPI in the datasheet, at their limit and at any phase of the clock, 3000 times each: {count['write']} wrong writes, {count['read']} wrong reads"


def lost_part(work, lib, netlist, part):
    b = Board(lib, Gates.build(work, netlist, (part,)))
    e = [b.init(1_750_000)]
    sent = [data(b.rnd, k) for k in (1, 17)]
    e += [b.send(f) for f in sent] + [b.flush()]
    err, h = b.health()
    got, pauses = b.received()
    return (not any(e) and err == OK and got == sent and not pauses and h["frames"] == 2 and h["damaged"] == 0 and h["hits"] > 0,
            f"lost: {part:7s} {sum(a == s for a, s in zip(got, sent))} of 2 frames arrive; {h['hits']} hits{', and there were more than it can count' if h['overflow'] else ''}"
            f"{'' if not any(e) else ', errors ' + str(e)}")


def against_the_verilog(desk, seed, runs):
    return [(arguments, desk), (self_test, desk), (silent, desk), (to_the_end, desk), (by_others, desk), (between_two_reads, desk), (bad_start, desk), (counts, desk), (reset_by_others, desk),
            (everyday, desk, [1, 2, 13, 14, 15, 16, 17, 23, 24, 25, 40, 223, 255]), (slow_clock, desk), (right_behind, desk), (always_late, desk), (damaged, desk, seed), (slow_host, desk, seed),
            (nobody, desk), *[(one_wrong_bit, desk, seed, what) for what in WRONG], (anything, desk, seed, runs), (timing, desk, seed)]


MUTANTS = [
    ("it fills half of the room that there is", ": RADLINK_FIFO - waiting;", ": (RADLINK_FIFO - waiting + 1u) / 2u;"),
    ("radlink_flush does not wait for the last bytes", "#define TAIL     3u", "#define TAIL     0u"),
    ("the counters are not looked at in time", "#define LOOK     8u", "#define LOOK     60u"),
    ("a new frame does not wait for the CRC of the last one", "if (radlink_read(r, RADLINK_READ_FLAGS) & CRC_WAITS)", "if (0)"),
    ("a frame starts without asking who is there", "        if (e != RADLINK_OK)\n            return drop(r, e);\n        if (r->unseen", "        (void)e;\n        if (r->unseen"),
    ("a wrong answer is taken for a reset", "for (int i = 0; i < 2; i++)\n        if (radlink_read", "for (int i = 0; i < 1; i++)\n        if (radlink_read"),
    ("a wire at 1 is taken for a chip with that divider", "(r->divider != 0xFFu || radlink_read(r, RADLINK_WHO_AM_I) == RADLINK_ID)", "1"),
    ("nobody answers, and it says that there was a reset", "== RADLINK_ID ? RADLINK_E_RESET : RADLINK_E_NO_CHIP", "== RADLINK_ID ? RADLINK_E_RESET : RADLINK_E_RESET"),
    ("the order that closes a frame goes only once", "for (int i = 0; i < 2; i++) /* the chip does not", "for (int i = 0; i < 1; i++) /* the chip does not"),
    ("the CRC of the chip is not compared", "!= r->crc)", "!= r->crc && 0)"),
    ("lost bytes are not told", "bad & (OVERFLOW | ABORTED) ? RADLINK_E_LOST : ", ""),
    ("a cut is not told", "bad & CUT ? RADLINK_E_CUT : ", ""),
    ("a damaged frame is not told", "bad |= DAMAGE;", "bad |= 0;"),
    ("the frames are not counted at the end", "bad = MISCOUNT;", "bad = 0;"),
    ("a frame that did not go in is owed", "    r->owed = UNSURE;\n    return e;", "    return e;"),
    ("after CLEAR, the count of frames is trusted", "        if (!idle)\n            r->owed = UNSURE;\n", ""),
    ("hits are not added up", "*sum[i] += (uint32_t)more;", "*sum[i] += i == SEU ? 0u : (uint32_t)more;"),
    ("repairs and lost words change places", "{&h->hits, &h->repairs, &h->words,", "{&h->hits, &h->words, &h->repairs,"),
    ("a full counter is not told", "h->overflow = true;", "(void)end;"),
    ("no CLEAR when a counter is half full", "full |= i != SENT && now[i] > end / 2;", "(void)0;"),
    ("after CLEAR it remembers the old counts", "        memset(r->seen, 0, sizeof r->seen);\n        if (!idle)", "        if (!idle)"),
    ("CLEAR is never sent", "        radlink_command(r, RADLINK_CLEAR);\n        memset(r->seen, 0, sizeof r->seen);\n        if (!idle)", "        memset(r->seen, 0, sizeof r->seen);\n        if (!idle)"),
    ("the self-test always passes", "good ? RADLINK_OK : RADLINK_E_SELF_TEST", "RADLINK_OK"),
    ("the self-test does not break the lane", "radlink_command(r, RADLINK_BIST_TMR);", "(void)0;"),
    ("the self-test does not wait for the repair", "r->hal.delay_us(r->hal.ctx, round);\n    bool good", "bool good"),
    ("the SPI may be faster", "hal->clk_hz / 14u", "hal->clk_hz / 13u"),
    ("the data may be faster", "hal->sck_hz / 2u", "hal->sck_hz"),
    ("the rate is one step slower than it could be", "(uint8_t)(cycles - 1u)", "(uint8_t)(cycles < 256u ? cycles : 255u)"),
    ("the divider is not read back", "        return RADLINK_E_SPI;\n    radlink_command(r, RADLINK_CLEAR);", "        {}\n    radlink_command(r, RADLINK_CLEAR);"),
    ("the chip starts with old counts", "    radlink_command(r, RADLINK_CLEAR);\n    memset(r->seen, 0, sizeof r->seen);\n    memset(&r->health", "    memset(r->seen, 0, sizeof r->seen);\n    memset(&r->health"),
    ("radlink_send gives up too soon", "for (uint32_t idle = 0; idle < 4u * RADLINK_FIFO;)", "for (uint32_t idle = 0; idle < 2u * RADLINK_FIFO;)"),
    ("radlink_send waits too long", "for (uint32_t idle = 0; idle < 4u * RADLINK_FIFO;)", "for (uint32_t idle = 0; idle < 8u * RADLINK_FIFO;)"),
    ("radlink_flush always says that all went well", "return settle(r);", "return RADLINK_OK;"),
    ("radlink_flush says that all went well when it gives up", "return e == RADLINK_OK ? RADLINK_E_TIMEOUT : e;", "return e;"),
    ("radlink_flush gives up too soon", "for (uint32_t i = 0; i < 4u * RADLINK_FIFO; i++)", "for (uint32_t i = 0; i < 2u * RADLINK_FIFO; i++)"),
    ("after a timeout the frame stays open", "return drop(r, e == RADLINK_OK ? RADLINK_E_TIMEOUT : e);", "return e == RADLINK_OK ? RADLINK_E_TIMEOUT : e;"),
    ("the counts are not given if there is an error", "    *health = r->health;", "    if (e == RADLINK_OK)\n        *health = r->health;"),
    ("a board without its functions is accepted", "|| !hal->transfer || !hal->delay_us ||", "||"),
    ("the self-test does not ask for the reset nor tx_en", "|| !r->hal.reset || !r->hal.tx_enable || r->state", "|| r->state"),
    ("more bytes waiting than there is room for", "waiting > RADLINK_FIFO ? 0u", "0 ? 0u"),
    ("a memory that is full and empty is taken for good", "    if (status & FULL && status & EMPTY)\n        return drop", "    if (0)\n        return drop"),
    ("it is not asked again", "        status = radlink_read(r, RADLINK_READ_STATUS);\n    if", "        (void)0;\n    if"),
    ("radlink_flush believes the first answer", "            if (radlink_read(r, RADLINK_READ_STATUS) & EMPTY) /*", "            if (1) /*"),
    ("a frame may begin on top of another one", "|| !len || r->state != IDLE ||", "|| !len ||"),
    ("a frame may be empty", "!data || !len ||", "!data ||"),
    ("a frame that ended in an error stays open", "    r->state = IDLE;\n    r->owed = UNSURE;", "    r->owed = UNSURE;"),
    ("the flags are not read at the end of a frame", "if (radlink_read(r, RADLINK_READ_FLAGS) & (OVERFLOW | CUT | ABORTED))", "if (0)"),
    ("after radlink_init refuses, the driver goes on", "        memset(r, 0, sizeof *r); /*", "        memset(r, 0, sizeof *r), r->hal = hal ? *hal : r->hal; /*"),
]


def mutants(work, seed, pool):
    text, escaped = SOURCE.read_text(), 0

    def noticed(k):
        name, old, new = MUTANTS[k]
        assert text.count(old) == 1, f"{name}: that line is not in the driver any more"
        (work / f"mutant{k}.txt").write_text(text.replace(old, new))
        code = (f"import sys\nfrom pathlib import Path\nsys.path.insert(0, {str(Path(__file__).parent)!r})\nimport run\nwork = Path({str(work)!r})\n"
                f"desk = run.driver(work, (work / 'mutant{k}.txt').read_text(), 'mutant{k}'), run.Verilog.again(work)\n"
                f"for f, *how in run.against_the_verilog(desk, {seed}, 60)[:-1]:\n    if not f(*how)[0]:\n        sys.exit('noticed by ' + f.__name__)\n")
        try:                                                        # in another process: some of them never end, or write where they should not
            p = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, timeout=900)
            return p.returncode and (p.stderr.strip().split("\n")[-1] or "noticed: it crashed")
        except subprocess.TimeoutExpired:
            return "noticed: it never ends"

    for (name, *_), how in zip(MUTANTS, pool.map(noticed, range(len(MUTANTS)))):
        print(f"[{'ok' if how else 'NOT NOTICED'}] {name}{': ' + how[:60] if how else ''}", flush=True)
        escaped += not how
    print(f"RESULT: {len(MUTANTS) - escaped} of {len(MUTANTS)} mistakes noticed -> {'FAIL' if escaped else 'PASS'}")
    return 1 if escaped else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("seed", type=int, nargs="?", default=1)
    ap.add_argument("--runs", type=int, default=100)
    ap.add_argument("--gates", nargs="?", const=ROOT / "pnr/resultados/v5.4.nl.v.gz")
    ap.add_argument("--lost", help="with --gates: a part, as smp_a or col[3], or all")
    ap.add_argument("--mutants", action="store_true")
    a = ap.parse_args()
    with tempfile.TemporaryDirectory() as d, ThreadPoolExecutor(os.cpu_count()) as pool:
        work = Path(d)
        lib = driver(work)
        if a.lost:
            parts = [*"abc", "smp_a", "smp_b", "smp_c", *(f"col[{i}]" for i in range(14))] if a.lost == "all" else [a.lost]
            tests = [(lost_part, work, lib, a.gates, p) for p in parts]
        elif a.gates:
            tests = [(everyday, (lib, Gates.build(work, a.gates)), [1, 14, 15, 17, 40], 1_750_000)]
        else:
            chip = Verilog.build(work)
            if a.mutants:
                return mutants(work, a.seed, pool)
            tests = against_the_verilog((lib, chip), a.seed, a.runs)
        bad = 0
        for good, text in pool.map(lambda t: t[0](*t[1:]), tests):
            print(f"[{'ok' if good else 'WRONG'}] {text}", flush=True)
            bad += not good
    print("RESULT:", "FAIL" if bad else "PASS")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
