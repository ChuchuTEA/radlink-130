# SPDX-FileCopyrightText: © 2026 Tomás Ezequiel Arancibia
# SPDX-License-Identifier: Apache-2.0
"""What has to be true on the bench, first in simulation: with any lane broken, by noise or by a stopped clock, the triplicated watchdog does
the same as always, to the cycle. The single one does not."""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge

TICK = 32  # cycles of the clock
DEADLINE = [16, 64, 256, 1024]  # ticks


class Bench:
    def __init__(self, dut):
        self.dut, self.kick, self.lane, self.how, self.tsel = dut, 0, 0, 0, 0

    def drive(self):
        self.dut.ui_in.value = self.kick | 1 << 1 | self.tsel << 3 | self.lane << 5 | self.how << 7

    async def start(self, tsel=0):
        d = self.dut
        cocotb.start_soon(Clock(d.clk, 30, unit="us").start())
        d.ena.value, d.uio_in.value, d.rst_n.value = 1, 0, 0
        self.tsel = tsel
        self.drive()
        await ClockCycles(d.clk, 12)
        d.rst_n.value = 1
        await ClockCycles(d.clk, 12)

    async def break_lane(self, lane, how):
        """lane: 0 none, 1 A, 2 B, 3 C. how: 0 noise, 1 its clock stops."""
        self.lane, self.how = lane, how
        await FallingEdge(self.dut.clk)
        self.drive()

    async def do_kick(self):
        self.kick = 1
        self.drive()
        await ClockCycles(self.dut.clk, 6)
        self.kick = 0
        self.drive()
        await ClockCycles(self.dut.clk, 6)

    def out(self, k):  # 0-3: triplicated, 4-6: single. True, False, or None if the simulator does not know
        v = self.dut.uo_out.value[k]
        return None if not v.is_resolvable else bool(v)

    async def watch(self, cycles, kick_every=0):
        """Cycles in which sys_rst_n was low, for the triplicated and for the single one."""
        low = [0, 0]
        for t in range(cycles):
            if kick_every and t % kick_every == 0:
                self.kick = 1
                self.drive()
            if kick_every and t % kick_every == 6:
                self.kick = 0
                self.drive()
            await FallingEdge(self.dut.clk)
            low[0] += self.out(0) is not True
            low[1] += self.out(4) is not True
        return low


@cocotb.test()
async def healthy(dut):
    """Nothing broken: both keep quiet with kicks, and both reset the computer without them."""
    b = Bench(dut)
    await b.start()
    assert await b.watch(4 * TICK * DEADLINE[0], kick_every=TICK * DEADLINE[0] // 2) == [0, 0]
    low = await b.watch(3 * TICK * DEADLINE[0])
    assert low[0] == low[1] and low[0] > 0, low


@cocotb.test()
async def broken_lane_with_kicks(dut):
    """Any lane broken, in the two ways, for a long time: the triplicated one never resets a computer that behaves. The single one does."""
    b = Bench(dut)
    fooled = 0
    await b.start()
    await b.do_kick()
    for how in (0, 1):
        for lane in (1, 2, 3):
            await b.break_lane(lane, how)
            low = await b.watch(12 * TICK * DEADLINE[0], kick_every=TICK * DEADLINE[0] // 2)
            dut._log.info(f"lane {'ABC'[lane - 1]}, {'clock stopped' if how else 'noise'}: sys_rst_n low for {low[0]} cycles (triplicated), {low[1]} (single)")
            assert low[0] == 0
            if lane == 1:
                fooled += low[1]
            await b.break_lane(0, 0)
            await ClockCycles(dut.clk, 8)
            assert int(dut.uio_out.value) & 7 == 0, "the lanes do not agree again"
    assert fooled > 0, "the single watchdog should have failed: this test is not proving anything"


@cocotb.test()
async def broken_lane_without_kicks(dut):
    """The computer hangs while a lane is broken: the reset arrives in the same cycle as with the three lanes good."""
    times = []
    b = Bench(dut)
    await b.start()
    for lane, how in [(0, 0)] + [(l, h) for l in (1, 2, 3) for h in (0, 1)]:
        dut.rst_n.value = 0
        await b.break_lane(0, 0)
        await ClockCycles(dut.clk, 12)
        dut.rst_n.value = 1
        await ClockCycles(dut.clk, 12)
        await b.do_kick()
        await b.break_lane(lane, how)
        n = 0
        while b.out(0):
            await FallingEdge(dut.clk)
            n += 1
            assert n < 2 * TICK * DEADLINE[0], "the triplicated watchdog never resets the computer"
        times.append(n)
        if (lane, how) == (1, 1):  # with its clock stopped, the single one never finds out
            assert (await b.watch(6 * TICK * DEADLINE[0]))[1] == 0
    dut._log.info(f"cycles until the reset: {times}")
    assert len(set(times)) == 1, times


@cocotb.test()
async def broken_at_random(dut):
    """Switches moved at random, kicks at random: the triplicated one never resets a computer that behaves."""
    rnd = random.Random(5)
    b = Bench(dut)
    await b.start()
    await b.do_kick()
    for _ in range(40):
        await b.break_lane(rnd.choice([0, 1, 2, 3]), rnd.randrange(2))
        low = await b.watch(rnd.randrange(100, 400), kick_every=rnd.choice([60, 90, 110]))
        assert low[0] == 0
        await b.break_lane(0, 0)  # one thing at a time: the lane comes back before another one goes
        await ClockCycles(dut.clk, 6)
