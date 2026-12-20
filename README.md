# RadLink-130

Fault-tolerant chips for small satellites, from Verilog to GDS on the open SKY130 process, and a tool that proves on the final gates that they can lose one third of their logic.

[Español](README.es.md) · [Contest notebook](notebook/lanecheck.ipynb) · [Datasheet](docs/datasheet.md) · [Changelog](CHANGELOG.md)

![Layout of RadLink-130 v5.2](docs/layouts/v5.2.png)

| Part | What it is | Status |
|---|---|---|
| [RadLink-130 v5.2](docs/datasheet.md) | Telemetry transmitter: SPI in, CCSDS symbols out | Laid out, 0 DRC / 0 LVS |
| [Watchdog](watchdog/README.md) | Restarts a computer that stops answering | Laid out, every check at 0 |
| [lanecheck](tools/README.md) | Proves on a netlist that one triplicated lane can be lost | Works on standard-cell netlists with one clock |

Not fabricated and not tested under radiation.

## Is verifying the RTL enough?

A triplicated chip keeps three copies of its logic and votes. Removing redundancy is what synthesis does, so the copies may not survive. This is the same watchdog, synthesised three ways. Every RTL proof passes in the three cases:

| What synthesis was told | Registers | Gates that did harm on their own in simulation |
|---|---:|---:|
| Synthesise each lane on its own | 153 | 0 |
| Keep only the registers | 153 | 105 of 550 |
| Nothing | 50 | the chip is no longer triplicated |

`lanecheck` asks the question on the gates, after place-and-route: replace every output of one lane with arbitrary values, on every cycle, forever. Can a pin ever change?

```bash
python tools/lanecheck.py chip.nl.v --liberty cells.lib --top chip --lane 'u_lane_([abc])' --reset rst_n=0 --attack
```

| After place-and-route | Cells | Lanes that can be lost | Inside the claim | Closest cells of two lanes |
|---|---:|---|---:|---:|
| Watchdog | 1,017 | any | 97.8% | 23.9 µm |
| RadLink-130 v5.2 | 9,297 | any | 79.5% | 29.4 µm |

The rest is listed by name: the trunk of the clock tree, one buffer per pin, the final vote of each output and, in RadLink-130, the FIFO memory, which has its own error-correcting code.

## RadLink-130

A host writes bytes over SPI. The chip builds the frame and outputs symbol pairs for an external modulator:

`SPI → FIFO (ECC) → ASM 1ACFFC1D + CRC-16 → scrambler → convolutional encoder K=7, rate 1/2`

Each lane is a complete transmitter. It reads the registers of all three, takes its own vote, and computes its next state only from that vote.

| Check (v5.2) | Result |
|---|---|
| Functional | 41/41 checks; 11 million cycles compared with v5.1 without a difference |
| Fault injection, RTL | 2,050 flips over all 1,025 flip-flops: 0 wrong symbols, 0 left unrepaired, 0 miscounted |
| Fault injection, routed netlist | 1,025 flips, one per flip-flop: 0 wrong outputs, 0 miscounted |
| Transient pulses, routed netlist | 8,105 pulses, one per gate: 5 (0.06%) corrupt the current frame, all five in the final vote of `tx_valid` and its buffers, and all flagged by the chip. In v5.1: 0.5%, none flagged |
| Formal, unbounded | One lane lost, at RTL and on the routed netlist; repair in one cycle; FIFO; TX chain |
| Test quality | 23 deliberate bugs, 23 caught |
| Setup at 50 MHz | +3.69 ns in the worst corner (ss, 100 °C, 1.60 V), +9.92 ns nominal |
| DRC / LVS / antenna | 0 / 0 / 0 |

What each version costs and the warnings that remain are in [pnr/resultados](pnr/resultados/README.md).

## Run it

With [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) and Python 3.10 or later:

```bash
python tools/tests/test_lanecheck.py      # the tool: 4 netlists and 15 traps
python watchdog/run_wdt.py --mutants      # the watchdog: tests, proofs and 13 deliberate bugs
python sim/run_v52.py --mutantes          # RadLink-130: tests and 23 deliberate bugs
python gen/run_formal.py --only v52
```

The notebook runs on its own in Colab, from the RTL to the layout of the watchdog, in about 15 minutes. Physical flow on Linux: `bash pnr/local/setup.sh`.

## Layout of the repository

| Folder | Contents |
|---|---|
| `tools/` | lanecheck and its tests |
| `watchdog/` | RTL, tests, proofs and layout of the watchdog |
| `rtl/`, `sim/`, `formal/`, `gen/` | RadLink-130. Files ending in `_v52` are the current version |
| `pnr/` | Place-and-route: lane placer, buffers back to their lane, metrics |
| `notebook/`, `docs/` | Contest notebook; datasheet, layouts, report |

## Limits

- Single points remain: the clock trunk, the final vote of each output pin and the pin buffers. Pulses on the clock tree were not studied.
- Two strikes on different lanes in the same cycle defeat any majority vote.
- Latch-up and total dose were not studied.
- Triplication is expensive: the watchdog takes 5 times the cell area of a single lane.

## Credits

Designed by Tomás Ezequiel Arancibia, Universidad Nacional de San Luis and [Andes Industrias](https://github.com/ChuchuTEA), San Luis, Argentina. AI assistants (Gemini for v1 to v5.0, Claude for the review, v5.1, v5.2, the watchdog and lanecheck) helped write and check the code. Apache-2.0 licence.
