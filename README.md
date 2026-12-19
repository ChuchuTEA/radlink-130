# RadLink-130

Fault-tolerant CCSDS telemetry transmitter for small satellites, from Verilog to GDS on the open SKY130 process with open-source tools only.

[Español](README.es.md) · [Datasheet](docs/datasheet.md) · [Changelog](CHANGELOG.md) · [Notebook](notebook/RadLink130.ipynb)

![Layout of RadLink-130 v5.1](docs/layouts/v5.1.png)

**Status:** simulated, formally checked and routed. Not fabricated and not tested under radiation.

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

## Run it

With [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) and Python 3.10 or later:

```bash
python sim/run_v51.py              # functional tests, a flip in every flip-flop, Python receiver
python sim/run_v51.py --mutantes   # puts each known bug back and checks that the tests catch it
python gen/run_formal.py --only v51
```

Physical flow on Linux: `bash pnr/local/setup.sh`.

## Layout of the repository

| Folder | Contents |
|---|---|
| `rtl/` | Verilog-2005. Files ending in `_v51` are the current version; the rest are v1 to v5.0 |
| `sim/`, `formal/`, `gen/` | Testbenches, SymbiYosys proofs, generators |
| `pnr/` | Place-and-route configuration, lane placer, metrics |
| `docs/` | Datasheet, layouts, report |

## Limits

- A strike on the clock tree, or on logic shared by the three lanes, can still cause an error.
- Two strikes on different copies of the same register in the same cycle defeat any majority vote.
- Latch-up and total dose were not studied.
- Fixed-length frames and idle frames are left to the host.

## Credits

Designed by Tomás Ezequiel Arancibia, [Andes Industrias](https://github.com/ChuchuTEA), San Luis, Argentina. AI assistants (Gemini for v1 to v5.0, Claude for the review and v5.1) helped write and check the code. Apache-2.0 licence.
