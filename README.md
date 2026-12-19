# RadLink-130

Fault-tolerant CCSDS telemetry transmitter for small satellites, from Verilog to GDS on the open SKY130 process with open-source tools only.

[Español](README.es.md) · [Datasheet](docs/datasheet.md) · [Changelog](CHANGELOG.md) · [Notebook](notebook/RadLink130.ipynb)

![Layout of RadLink-130 v5.1](docs/layouts/v5.1.png)

**Status:** v5.1 is simulated, formally checked and routed clean. v5.2 (below) has finished RTL and proofs; its layout is preliminary. Not fabricated and not tested under radiation.

## What it does

A host writes bytes over SPI. The chip builds the frame and outputs symbol pairs for an external modulator:

`SPI → FIFO (ECC) → ASM 1ACFFC1D + CRC-16 → scrambler → convolutional encoder K=7, rate 1/2`

A particle strike can flip a register. Every control and data register is kept in three copies that vote and repair each other on the next cycle. The FIFO stores each word with a SECDED code, and a background scrubber rewrites damaged words.

## Results (v5.1)

| Check | Result |
|---|---|
| Functional | 28/28 checks; 200 random frames, 57,592 symbols, 0 wrong |
| Fault injection, RTL | 1,766 flips over all 883 flip-flops: 0 wrong symbols, 0 left unrepaired, 0 miscounted |
| Fault injection, routed netlist | 883 flips, one per flip-flop: 0 wrong symbols |
| Transient pulses, routed netlist | 14,688 pulses over 4,896 gates: 71 (0.5%) corrupt the current frame; the next one is always correct |
| Formal, unbounded | Lane repair in one cycle, FIFO integrity, telemetry, equivalence of the TX chain |
| Formal, bounded | Symbol timing, 80 cycles |
| Test quality | 13 reintroduced bugs, 13 caught |
| Worst-case setup at 50 MHz (ss, 100 °C, 1.60 V) | +5.09 ns |
| DRC / LVS / antenna | 0 / 0 / 0 |
| Distance between copies of a register | at least 20.7 µm, edge to edge |

Timing, area and remaining electrical warnings for every version are in [pnr/resultados](pnr/resultados/README.md).

## v5.2: losing a whole lane

In v5.1 each block had three copies, but its voted result reached the next block on a single wire. In v5.2 each lane is a complete transmitter: it reads the registers of all three, takes its own vote, and computes its next state only from that vote.

**Proved, with no limit on the number of cycles:** replace every output of one lane with arbitrary values, on every cycle, and the chip still transmits exactly what a healthy one does ([`formal/fv_rama_v52.v`](formal/fv_rama_v52.v)). The same holds for one whole column of the FIFO memory ([`formal/fv_fifo_v52.v`](formal/fv_fifo_v52.v)).

| Check (v5.2) | Result |
|---|---|
| Functional | 41/41 checks; same pins as v5.1, one cycle later |
| Fault injection, RTL | 2,050 flips over all 1,025 flip-flops: 0 wrong symbols, 0 left unrepaired, 0 miscounted |
| Fault injection, gate-level netlist | 1,025 flips: 0 wrong symbols |
| Transient pulses, gate-level netlist | 7,986 pulses, one per gate: 5 (0.06%) corrupt the current frame, all five at the output pins and all flagged by the chip. v5.1: 0.5%, none flagged |
| Test quality | 23 deliberate bugs, 23 caught |
| Layout | Preliminary. Does not meet every rule yet: see [pnr/resultados](pnr/resultados/README.md) |

## Run it

With [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) and Python 3.10 or later:

```bash
python sim/run_v52.py              # functional tests, a flip in every flip-flop, Python receiver
python sim/run_v52.py --mutantes   # puts 23 bugs in, one at a time, and checks that the tests catch it
python gen/run_formal.py --only v52
```

Physical flow on Linux: `bash pnr/local/setup.sh`.

## Layout of the repository

| Folder | Contents |
|---|---|
| `rtl/` | Verilog-2005. Files ending in `_v52` are the newest version and `_v51` the one with a closed layout; the rest are v1 to v5.0 |
| `sim/`, `formal/`, `gen/` | Testbenches, SymbiYosys proofs, generators |
| `pnr/` | Place-and-route configuration, lane placer, metrics |
| `docs/` | Datasheet, layouts, report |

## Limits

- Single points remain: the clock tree, the final vote of each output pin and the pin buffers in v5.2, plus the block output votes in v5.1. Pulses on the clock tree were not studied.
- Two strikes on different copies of the same register in the same cycle defeat any majority vote.
- Latch-up and total dose were not studied.
- Fixed-length frames and idle frames are left to the host.

## Credits

Designed by Tomás Ezequiel Arancibia, [Andes Industrias](https://github.com/ChuchuTEA), San Luis, Argentina. AI assistants (Gemini for v1 to v5.0, Claude for the review, v5.1 and v5.2) helped write and check the code. Apache-2.0 licence.
