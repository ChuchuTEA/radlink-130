# Watchdog

Restarts a computer that stops answering. It is the second chip of the family and uses the architecture of RadLink-130 v5.2: three whole lanes, each with its own votes.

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
python watchdog/run_wdt.py --mutants     # tests, fault injection, proofs and 13 deliberate bugs
python watchdog/pnr/run_wdt.py            # RTL to GDS in LibreLane
```

`results/` holds the layout made with `pnr/local` (1,017 cells, +11.47 ns of setup slack at 50 MHz in the slowest corner): GDS, DEF, netlist and metrics. The notebook makes it again with LibreLane 3.0.19 and gets 1,034 cells and +9.61 ns. `results/before` is the first layout, whose buffers sat inside other lanes.
