#!/usr/bin/env python3
"""The driver in C against the circuit, end to end. From the root of the repository:

    python firmware/test/run.py [seed]               against the Verilog, less than a minute. --runs 2500 tries more programs at random
    python firmware/test/run.py --gates              against the gates that left the router, with the models of the cells that SkyWater publishes
    python firmware/test/run.py --gates --lost all   the same, with each of the 20 parts of the chip turned into noise since the power comes on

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

TOP = "radlink_soc_v53_top"
OK, BUSY, E_ARG, E_SCK, E_RATE, E_NO_CHIP, E_RESET, E_SPI, E_CUT, E_LOST, E_TIMEOUT, E_SELF_TEST = range(12)
WRITE_DIV, READ_DIV = 0x0F, 0x10
Bytes = c.POINTER(c.c_uint8)
TRANSFER, DELAY = c.CFUNCTYPE(None, c.c_void_p, Bytes, Bytes, c.c_size_t), c.CFUNCTYPE(None, c.c_void_p, c.c_uint32)
SWITCH, ASK = c.CFUNCTYPE(None, c.c_void_p, c.c_bool), c.CFUNCTYPE(c.c_bool, c.c_void_p)


class Hal(c.Structure):
    _fields_ = [("ctx", c.c_void_p), ("transfer", TRANSFER), ("delay_us", DELAY), ("tx_enable", SWITCH), ("reset", SWITCH), ("tx_busy", ASK),
                ("clk_hz", c.c_uint32), ("sck_hz", c.c_uint32)]


class Health(c.Structure):
    _fields_ = [(n, c.c_uint32) for n in ("hits", "repairs", "words", "frames", "damaged")] + [("overflow", c.c_bool)]


def run(*cmd, **kw):
    p = subprocess.run([str(x) for x in cmd], capture_output=True, text=True, **kw)
    if p.returncode:
        raise SystemExit(f"{cmd[0]} failed:\n{(p.stdout + p.stderr)[-2000:]}")
    return p.stdout


def driver(work):
    out = work / "radlink.so"
    run(os.environ.get("CC", "cc"), "-std=c99", *"-Wall -Wextra -Wpedantic -Wconversion -Wshadow -Werror -O1 -shared -fPIC".split(), "-o", out, ROOT / "firmware/src/radlink.c")
    lib = c.CDLL(str(out))
    lib.radlink_rate.restype = c.c_uint32
    lib.radlink_init.argtypes = [c.c_void_p, c.POINTER(Hal), c.c_uint32]
    return lib


class Verilog:
    """The chip as a library in C++."""

    @staticmethod
    def build(work):
        from gen_seu_v53 import FILES
        run("yosys", "-q", "-p", f"read_verilog {' '.join(f'rtl/{f}' for f in FILES)}; hierarchy -top {TOP}; setattr -mod -unset keep_hierarchy *; "
                                 f"setattr -unset keep_hierarchy c:*; proc; flatten; opt -full; clean -purge; write_cxxrtl -O6 -g0 {work}/verilog.cc", cwd=ROOT)
        include = Path(run("yosys-config", "--datdir").strip()) / "include/backends/cxxrtl/runtime"
        run(os.environ.get("CXX", "c++"), "-std=c++14", "-O1", "-w", "-shared", "-fPIC", f"-I{include}", f"-I{work}", "-o", work / "chip.so", ROOT / "firmware/test/chip.cc")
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
        import noise_v53 as nv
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
    """The chip, the driver and the wires between them. gap: nanoseconds between two transactions."""

    def __init__(self, lib, chip, clk=50_000_000, sck=4_000_000, gap=(300, 2000), seed=1, busy=True, reset=True):
        self.lib, self.chip, self.rnd, self.gap, self.clk, self.deaf = lib, chip(), random.Random(seed), gap, clk, None
        self.order = self.chip.order
        self.order("p", 10**12 // clk)
        self.order("h", 5 * 10**11 // sck)
        self.wait(20e9 / clk)
        if not reset:                                    # the board does it alone
            self.order("r", 1)
            self.wait(20e9 / clk)
        self.hal = Hal(None, TRANSFER(self.transfer), DELAY(lambda _, us: self.wait(1000 * us)), SWITCH(lambda _, on: self.order("e", on)),
                       SWITCH(lambda _, on: self.order("r", not on)) if reset else SWITCH(), ASK(lambda _: bool(self.order("b"))) if busy else ASK(), clk, sck)
        self.r = c.create_string_buffer(1024)
        self.keep = []

    def wait(self, ns):
        while ns >= 1:
            self.order("w", min(ns, 10**8))
            ns -= 10**8

    def transfer(self, _, tx, rx, n):
        cycle = 1e9 / self.clk
        self.wait(self.rnd.uniform(*self.gap))
        self.order("s", 0)
        self.wait(self.rnd.uniform(3, 10) * cycle)
        for i in range(n):
            got = self.order("x", tx[i])
            rx[i] = got if self.deaf is None else self.deaf
        self.wait(self.rnd.uniform(3, 10) * cycle)
        self.order("s", 1)

    def init(self, rate):
        return self.lib.radlink_init(self.r, c.byref(self.hal), rate)

    def send(self, data, poll=False):
        buf = (c.c_uint8 * len(data))(*data)
        self.keep.append(buf)
        if not poll:
            return self.lib.radlink_send(self.r, buf, c.c_size_t(len(data)))
        e = self.lib.radlink_begin(self.r, buf, c.c_size_t(len(data)))
        while e == OK and (e := self.lib.radlink_poll(self.r)) == BUSY:
            e = OK
            self.wait(self.rnd.uniform(0, 8e9 / self.lib.radlink_rate(self.r)))    # the program does something else for a while
        return e

    def flush(self):
        return self.lib.radlink_flush(self.r)

    def health(self):
        h = Health()
        e = self.lib.radlink_health(self.r, c.byref(h))
        return e, {n: getattr(h, n) for n, _ in Health._fields_}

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


def data(rnd, n):
    return bytes(rnd.randrange(256) for _ in range(n))


def everyday(desk, sizes, rate=1_000_000, name="", **how):
    """Frames of several sizes one after the other. They have to arrive whole, in order and without pauses, and nobody may complain."""
    b = Board(*desk, **how)
    e = [b.init(rate)]
    sent = [data(b.rnd, n) for n in sizes]
    e += [b.send(f, poll=i % 2 == 1) for i, f in enumerate(sent)]
    e.append(b.flush())
    err, h = b.health()
    real = b.lib.radlink_rate(b.r)
    got, pauses = b.received(largo=max(sizes) + 2)
    return (not any(e) and err == OK and got == sent and not pauses and h["frames"] == len(sent) and h["damaged"] == 0 and real <= rate,
            f"{name}{len(sent)} frames of {min(sizes)} to {max(sizes)} bytes at {real:,} bit/s: {sum(a == s for a, s in zip(got, sent))} arrive, {pauses} pauses; the chip counts "
            f"{h['frames']} frames, {h['damaged']} damaged, {h['hits']} hits{'' if not any(e) else ', errors ' + str(e)}")


def arguments(desk):
    b = Board(*desk)
    wrong = [b.lib.radlink_init(b.r, c.byref(Hal(None, b.hal.transfer, b.hal.delay_us, SWITCH(), SWITCH(), ASK(), clk, sck)), rate)
             for clk, sck, rate in ((50_000_000, 5_000_000, 10**6), (50_000_000, 4_000_000, 2_000_001), (50_000_000, 4_000_000, 190_000), (50_000_000, 4_000_000, 0))]
    b.deaf = 0xFF
    high = b.init(10**6)
    b.deaf = 0
    low = b.init(10**6)
    return wrong == [E_SCK, E_RATE, E_RATE, E_ARG] and [high, low] == [E_NO_CHIP] * 2, "refuses an SPI that is too fast and rates that it cannot keep, and says when nobody answers"


def self_test(desk):
    b = Board(*desk)
    b.init(10**6)
    frame = data(b.rnd, 20)
    e = [b.lib.radlink_self_test(b.r), b.send(frame), b.flush()]
    h = b.health()[1]
    return not any(e) and h["hits"] == 0 and b.received()[0] == [frame], "self-test: the chip repairs the two faults and counts them, nothing goes out, and then it works as before"


def reset_by_others(desk):
    b = Board(*desk)
    b.init(10**6)
    frame = data(b.rnd, 20)
    before = [b.send(frame), b.flush()]
    b.order("r", 0), b.wait(500), b.order("r", 1), b.wait(500)
    lost = b.send(frame)
    after = [b.init(10**6), b.send(frame), b.flush()]
    return not any(before + after) and lost == E_RESET and b.received()[0] == [frame] * 2, "notices that somebody else reset the chip, and starts again"


def wrong_bit(desk, seed):
    """One bit changes on its way to the chip, in each place of the second of three frames. The receiver knows how long the frames are, as in a real link."""
    count, good, places = Counter(), True, 176
    for k in range(places):
        b = Board(*desk, seed=1000 * seed + k)
        b.init(2 * 10**6)
        frames = [data(b.rnd, 12) for _ in range(3)]
        e = [b.send(frames[0])]
        b.order("f", 32 + k)                                        # after FLAGS and DIV: the status, the order to start, the data, the CRC, the order to close, and FLAGS
        e.append(b.send(frames[1]))
        b.order("f", -1)
        e.append(b.send(frames[2]))
        if e[2] == E_RESET:                                         # that bit wrote another divider
            b.init(2 * 10**6)
            e[1], e[2] = e[2], b.send(frames[2])
        e.append(b.flush())
        got = [f for f in b.received(fijo=12)[0] if f]
        good &= frames[0] in got and frames[2] in got and set(got) <= set(frames)
        count["it does no harm" if frames[1] in got and e[1] == OK else "the driver says it" if e[1] != OK else "in the order to close, the frame is lost and nobody knows"] += 1
        good &= frames[1] in got or e[1] != OK or 152 <= k < 160
    return good, f"one wrong bit in the SPI, in each of {places} places: the receiver never takes a wrong frame. " + "; ".join(f"{n}: {t}" for t, n in count.most_common())


def slow_host(desk, seed):
    """Programs that take too long between transactions. If the output stops in the middle of a frame, the driver has to say it, and only then."""
    rnd, count, good = random.Random(seed), Counter(), True
    for _ in range(40):
        rate = rnd.randrange(400_000, 2_000_000)
        gap = rnd.uniform(1, 3) * 8e9 / rate
        b = Board(*desk, gap=(gap / 2, gap), seed=rnd.randrange(1 << 30))
        b.init(rate)
        e = []
        for _ in range(5):
            e += [b.send(data(rnd, rnd.randrange(1, 60))), b.flush()]
        h = b.health()[1]
        pauses = b.received()[1]
        good &= set(e) <= {OK, E_CUT} and (E_CUT in e) == (pauses > 0) == (h["damaged"] > 0)
        count[E_CUT in e] += 1
    return good and count[True] > 0, f"{sum(count.values())} programs too slow for their rate: in {count[True]} the chip cut some frame, and the driver said it in all of those and in no other"


def anything(desk, seed, runs):
    """Any clock, rate and pause inside of what radlink.h asks for."""
    rnd, frames, bad = random.Random(seed), 0, []
    for _ in range(runs):
        clk = rnd.choice([50_000_000, 25_000_000, 10_000_000, 2_000_000])
        sck = int(clk / 12 / rnd.choice([1, 1.02, 1.5, 3]))
        rate = int(rnd.uniform(max(clk / 256 + 1, sck / 16), sck / 2))
        longest = max(rnd.uniform(0.2, 0.98) * 8e9 / rate, 3.3e9 / clk)
        sizes = [rnd.choice([rnd.randrange(1, 8), rnd.randrange(8, 40), rnd.randrange(14, 20), rnd.randrange(40, 200)]) for _ in range(rnd.randrange(2, 14))]
        good, text = everyday(desk, sizes, rate, clk=clk, sck=sck, gap=(3.2e9 / clk, longest), seed=rnd.randrange(1 << 30), busy=rnd.random() < 0.5, reset=rnd.random() < 0.5)
        frames += len(sizes)
        bad += [] if good else [f"clock {clk}, SPI {sck}, rate {rate}, pauses up to {longest:.0f} ns: {text}"]
    return not bad, f"{runs} programs with any clock, rate and pause that the driver allows, {frames:,} frames: {len(bad)} went wrong" + "".join("\n    " + t for t in bad[:5])


def timing(desk, seed):
    """The times of the SPI that docs/datasheet.md asks for, at their limit and at any phase of the clock."""
    rnd, cycle, count = random.Random(seed), 20000, {}
    for what, low in (("write", 3), ("read", 6)):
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
                low, keep = 6, low
            bad += transaction(READ_DIV, 0) != value
            if what == "write":
                low = keep
        chip.close()
        count[what] = bad
    return not any(count.values()), f"the times of the SPI in the datasheet, at their limit and at any phase of the clock, 3000 times each: {count['write']} wrong writes, {count['read']} wrong reads"


def silent(desk):
    b = Board(*desk)
    b.init(10**6)
    b.order("e", 0)
    return b.send(data(b.rnd, 40)) == E_TIMEOUT, "says when the chip does not transmit"


def lost_part(work, lib, netlist, part):
    b = Board(lib, Gates.build(work, netlist, (part,)))
    e = [b.init(2 * 10**6)]
    sent = [data(b.rnd, k) for k in (1, 17)]
    e += [b.send(f) for f in sent] + [b.flush()]
    err, h = b.health()
    got, pauses = b.received()
    return (not any(e) and err == OK and got == sent and not pauses and h["frames"] == 2 and h["damaged"] == 0,
            f"lost: {part:7s} {sum(a == s for a, s in zip(got, sent))} of 2 frames arrive; {h['hits']} hits{', and there were more than it can count' if h['overflow'] else ''}"
            f"{'' if not any(e) else ', errors ' + str(e)}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("seed", type=int, nargs="?", default=1)
    ap.add_argument("--runs", type=int, default=100)
    ap.add_argument("--gates", nargs="?", const=ROOT / "pnr/resultados/v5.3.1.nl.v.gz")
    ap.add_argument("--lost", help="with --gates: a part, as smp_a or col[3], or all")
    a = ap.parse_args()
    with tempfile.TemporaryDirectory() as d, ThreadPoolExecutor(os.cpu_count()) as pool:
        work = Path(d)
        lib = driver(work)
        if a.lost:
            parts = [*"abc", "smp_a", "smp_b", "smp_c", *(f"col[{i}]" for i in range(14))] if a.lost == "all" else [a.lost]
            tests = [(lost_part, work, lib, a.gates, p) for p in parts]
        elif a.gates:
            tests = [(everyday, (lib, Gates.build(work, a.gates)), [1, 14, 15, 17, 40], 2_000_000)]
        else:
            desk = lib, Verilog.build(work)
            tests = [(everyday, desk, [1, 2, 13, 14, 15, 16, 17, 23, 24, 25, 40, 223, 255]),
                     (lambda: everyday(desk, [30, 5, 18], 9600, "with a clock of 2 MHz, ", clk=2_000_000, sck=150_000, gap=(5000, 60000)),),
                     *((f, desk) for f in (arguments, self_test, reset_by_others, silent)),
                     *((f, desk, a.seed) for f in (timing, wrong_bit, slow_host)), (anything, desk, a.seed, a.runs)]
        bad = 0
        for good, text in pool.map(lambda t: t[0](*t[1:]), tests):
            print(f"[{'ok' if good else 'WRONG'}] {text}", flush=True)
            bad += not good
    print("RESULT:", "FAIL" if bad else "PASS")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
