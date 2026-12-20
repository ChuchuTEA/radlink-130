# Watchdog

Restarts a computer that stops answering. It is the second chip of the family and uses the architecture of RadLink-130 v5.2: three whole lanes, each with its own votes.

| Pin | Direction | Function |
|---|---|---|
| `clk`, `rst_n` | in | Meant for a 32.768 kHz crystal (one tick is 32 cycles, about 1 ms); closes timing at 50 MHz |
| `en` | in | 0: never acts |
| `kick` | in | The computer is alive. Rising edge |
| `win` | in | 1: a kick before a quarter of the deadline is also a fault |
| `tsel[1:0]` | in | Deadline: 16, 64, 256 or 1024 ticks |
| `sys_rst_n` | out | 0 for 8 ticks: resets the computer |
| `pwr_cut` | out | 1 for 64 ticks, after three resets in a row without recovery: cuts the power |
| `warn` | out | Three quarters of the deadline have passed |
| `seu` | out | A lane disagreed and was corrected |

After a reset or when it is enabled, it waits up to 1024 ticks for the first kick. A `kick` pin stuck at 1 does not count. Every input has a two-out-of-three filter.

```bash
python watchdog/run_wdt.py --mutantes     # tests, fault injection, proofs and nine deliberate bugs
python watchdog/pnr/run_wdt.py            # RTL to GDS in LibreLane
```

`results/` holds the layout: GDS, DEF, netlist and metrics.
