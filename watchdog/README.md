# Watchdog

Restarts a computer that stops answering. It is the second chip of the family and uses the architecture of RadLink-130 v5.3: three whole lanes, each with its own votes, and three samplers that read the pins for them. Any of the six can be lost, with its clock.

| Pin | Direction | Function |
|---|---|---|
| `clk`, `rst_n` | in | Meant for a 32.768 kHz crystal (one tick is 32 cycles, about 1 ms); closes timing at 50 MHz |
| `en` | in | 0: does not watch. A reset or a power cut that has started always finishes |
| `kick` | in | The computer is alive. Rising edge; at least 3 clock cycles high and 3 low (about 0.1 ms each at 32.768 kHz) |
| `win` | in | 1: a kick before a quarter of the deadline is also a fault |
| `tsel[1:0]` | in | Deadline: 16, 64, 256 or 1024 ticks. Read with every accepted kick |
| `sys_rst_n` | out | 0 for 8 ticks: resets the computer |
| `pwr_cut` | out | 1 for 64 ticks, after three resets in a row without recovery: cuts the power |
| `warn` | out | Three quarters of the deadline have passed |
| `seu` | out | A lane disagreed and was corrected |

After a reset or when it is enabled, it waits up to 1024 ticks for the first kick. A `kick` pin stuck at 1 does not count. Every input has a two-out-of-three filter.

**Before using it**

- Tie `rst_n`, `en`, `win` and `tsel` on the board. If the computer drives `en`, it can switch off its own watchdog.
- Prefer `win = 1`. Without it, a program stuck in a loop that keeps kicking is never reset.
- It needs its own clock. If the clock stops, it cannot act.

```bash
python watchdog/run_wdt.py --mutants     # tests, fault injection, proofs and 14 deliberate bugs
python watchdog/pnr/run_wdt.py            # RTL to GDS in LibreLane
```

`results/` holds the layout that LibreLane 3.0.19 makes with that command on a clean machine (the `layout` action of this repository): GDS, DEF, netlist, metrics and what `lanecheck` says of it.

| | |
|---|---|
| Cells, registers | 1,031, 156 |
| Setup slack at 50 MHz in the slowest corner of the flow (100 °C), hold slack in the worst one | +10.07 ns, +0.14 ns |
| Setup slack at −40 °C, with slow transistors and 1.60 V: slower, and the flow does not look at it | +8.58 ns |
| DRC (Magic, KLayout), LVS and antenna errors | 0 |
| Pins with a slow transition in the slowest corner of the flow | 13 |
| Die | 266 × 182 µm |
| Distance between cells of different parts | 22.0 µm or more |
| Cells of the clock trees in no part | 0 of 42 |
| Largest difference in clock arrival between two registers that talk, slowest corner | 0.35 ns |
| Cells that can do harm on their own | 6: the final votes and the output buffers of three pins, while the pulse lasts |

<img src="results/layout.png" width="49%"> <img src="results/parts.png" width="49%">

Left, the GDS. Right, the same layout with each cell in the colour of its part, and the six clock trees.

`results/before` is the previous layout, made with OpenLane 2, with the three samplers inside the lanes and one clock tree for everybody. There, 8 clock buffers fed the three lanes.
