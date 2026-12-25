# RadLink-130

Fault-tolerant chips for small satellites, from Verilog to GDS on the open SKY130 process, and a tool that proves on the final gates that any part of them can be lost, clock included.

[Español](README.es.md) · [Contest notebook](notebook/lanecheck.ipynb) · [Datasheet](docs/datasheet.md) · [C driver](firmware/README.md) · [Report](docs/Informe_RadLink-130.pdf), in Spanish · [Changelog](CHANGELOG.md)

![Layout of RadLink-130 v5.3.1](docs/layouts/v5.3.1.png)

| | What it is | Status |
|---|---|---|
| [RadLink-130 v5.3.1](docs/datasheet.md) | Telemetry transmitter: SPI in, CCSDS symbols out | Laid out, 0 DRC / 0 LVS |
| [Driver](firmware/README.md) | C99 code to use the transmitter from any microcontroller, with examples for the ESP32 and the STM32 | Tested against the simulated chip |
| [Watchdog](watchdog/README.md) | Restarts a computer that stops answering | Laid out, 0 DRC / 0 LVS |
| [lanecheck](tools/README.md) | Proves on a netlist that a whole part of a chip can be lost | Works on standard-cell netlists with one clock |

Not fabricated and not tested under radiation.

## Is verifying the RTL enough?

A triplicated chip keeps three copies of its logic and votes. Removing what is repeated is what synthesis does, so the copies may not survive. We looked at 13 open chips that their authors had triplicated and published. In six of them synthesis had merged copies, and four of those six went to a fabrication run. These five [published their gates](examples/published/README.md):

| Published chip | Copies left in the gates | One wrong bit, in the Verilog | The same bit, in the gates |
|---|---|---|---|
| TMR + SECDED ALU | 1 of 3 ALUs | 0 + 42 = 42, and it warns | 0 + 42 = 43, no warning |
| Mechanical fault detector | 127 of 381 flip-flops | nothing | the whole chip restarts |
| TMR SPI voter | 8 of 24 flip-flops | corrected | wrong until somebody restarts it |
| Sun tracker | 32 of 96 flip-flops | right angle, and it warns | wrong angle, valid CRC |
| Space Controller | 1,099 of 1,101. The one that reads the serial pin is alone | nothing | the three copies miss the command |

Two of the five mark the copies with `(* keep *)`. In Yosys that keeps the name of a register, not its flip-flop.

`lanecheck` asks one question on the gates that come out of place-and-route: if a whole part of the chip puts out anything, at any time, from power-on and forever, can the pins ever differ from those of a healthy chip? A part is a lane, or any other piece that is meant to fail alone, with its branch of the clock tree. The answer is a proof, with no limit of cycles.

```bash
python tools/lanecheck.py chip.nl.v --liberty cells.lib --top chip --lane 'u_lane_([abc])' --reset rst_n=0 --attack
```

| After place-and-route | Cells | Parts that can be lost | Clock cells in no part | Closest cells of two parts |
|---|---:|---|---:|---:|
| Watchdog | 1,031 | any of 6 | 0 of 42 | 22.0 µm |
| RadLink-130 v5.3.1 | 10,165 | any of 20 | 0 of 156 | 22.1 µm |

Cells: without fillers, taps, diodes and the dummy loads that the flow hangs from the clock (12 and 50).

What is left outside is listed by name: the final vote of each output and the buffers of the pins. The pins that report a disagreement are meant to change, so they are out of the claim. In the healthy parts, the only registers that can differ are the ones that read the lost part, the counts of hits and repairs, and the ones that show them. The count of damaged frames, the CRC and the other flags never do.

We checked the answer without the tool, in Icarus Verilog and with the models of the cells that SkyWater publishes. On the watchdog, [one program](notebook/second_opinion.py) made each of the 1,031 cells wrong, clock buffers too: six do harm, the six that `lanecheck` had listed. On both chips, each part was turned into noise from power-on, and no pin of the claim ever differed: on [RadLink-130](gen/noise_v53.py), 399,000 looks at the pins for each of its 20 parts, while it received and sent frames. With two lanes lost at once they differ almost all the time.

The tool has also caught us. In the first layout that the public flow of Tiny Tapeout made of this same watchdog, 8 clock buffers fed several parts. Now that flow gets a clock for each part, and there are none ([fab](fab/README.md)).

## RadLink-130

A host writes bytes over SPI. The chip builds the frame and outputs symbol pairs for an external modulator:

`SPI → FIFO (ECC) → ASM 1ACFFC1D + CRC-16 → scrambler → convolutional encoder K=7, rate 1/2`

It has 20 parts, and each one hangs from the clock pin by its own tree: three lanes, each a complete transmitter that votes the registers of all three; three samplers that read the pins for them; and the 14 columns of the memory. Each column holds one bit of every word, so a lost column costs one bit per word, and the code repairs it.

| Check (v5.3.1) | Result |
|---|---|
| Functional | 45/45 checks; 304,979 cycles compared with v5.2 without a difference |
| Faults in the RTL | 2,164 flips over all 1,082 flip-flops and 400 clock faults in the 20 parts: 0 wrong symbols, 0 left unrepaired, 0 miscounted |
| Register flips, routed netlist | 1,082,000 flips over all 1,082 flip-flops: no frame corrupted |
| Transient pulses, routed netlist | 1,785,400 pulses over 8,927 gates: 245 (0.01%) corrupt a frame, all flagged by the chip. Only 3 gates can do it: the last vote of each of the three pins. In v5.2, made with the same flow: 12, and 274 of 567 flagged |
| Clock tree, routed netlist | 312,000 extra or missing edges over 156 clock buffers: no frame corrupted. In v5.2, made with the same flow: 0.38% |
| Formal, unbounded | Any lane or sampler lost, even if it tells each reader a different thing and the pins change at the clock edge; any memory column lost; repair in one cycle; TX chain. On the routed netlist, any of the 20 parts, clock included and from power-on, [even if each part reads the pins its own way](gen/pins_apart.py) |
| Test quality | 26 deliberate bugs, 26 caught |
| Setup at 50 MHz | +9.24 ns nominal and +2.28 ns in the worst corner of the flow (slow transistors, 100 °C, 1.60 V). At −40 °C and 1.60 V, which the flow does not look at, +0.29 ns |
| DRC / LVS / antenna | 0 / 0 / 0 |

What each version costs and the warnings that remain are in [pnr/resultados](pnr/resultados/README.md).

From a program, a whole frame is one call. The [driver](firmware/README.md) compares the CRC of the chip with its own before it closes each frame, and says when one went out broken:

```c
radlink_init(&radio, &hal, 1000000);             /* 1 Mbit/s of data */
radlink_send(&radio, frame, sizeof frame);
```

The [datasheet](docs/datasheet.md) (in Spanish) has the pins, the commands, the timing and a proposed 32-pin package.

## Run it

With [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) and Python 3.10 or later:

```bash
python tools/tests/test_lanecheck.py        # the tool: 6 netlists, 55 traps, 18 healthy cases
python tools/tests/fuzz/fuzz.py 0 1000      # the tool against brute force, on random circuits
python examples/published/published.py      # the five chips of the table
python watchdog/run_wdt.py --mutants        # the watchdog: tests, proofs and 14 deliberate bugs
python sim/run_v53.py                       # RadLink-130; also with --gates and --mutants
python gen/run_formal.py --only v53
python gen/routed.py radlink                # its routed netlist, with each of the 20 parts lost
python gen/pins_apart.py radlink            # the same, with pins that each part reads its own way
python firmware/test/run.py                 # the C driver against the simulated chip
```

The notebook runs on its own in Colab, from the Verilog to the layout of the watchdog, in about 30 minutes, on a fixed copy of this repository, the branch `lanecheck-2.0`. The layouts come out of LibreLane 3.0.19: `python pnr/run_v531.py` and `python watchdog/pnr/run_wdt.py`, or the `layout` action of this repository, on a clean machine. Repeating them gives the same layout, byte by byte: three times for v5.3, twice for v5.3.1 and, for the watchdog, on three versions of Ubuntu, on Intel and AMD, and in Colab.

## Layout of the repository

| Folder | Contents |
|---|---|
| `tools/`, `examples/` | lanecheck and its tests; lanecheck on chips that others designed |
| `watchdog/` | RTL, tests, proofs and layout of the watchdog |
| `rtl/`, `sim/`, `formal/`, `gen/` | RadLink-130. `_v53` is the current Verilog, with the blocks of `_v52` that did not change. v5.3.1 is another layout of it |
| `firmware/` | The C driver, its examples and its tests |
| `pnr/` | Place-and-route by parts: a box and a clock tree for each one, metrics |
| `fab/` | For reference only: what it would take to have the watchdog on a bench. It is not planned |
| `notebook/`, `docs/` | Contest notebook; datasheet, report and history of the versions, in Spanish, with their sources in `docs/src` |

## Limits

- Every part still shares the clock pin and its wire, the power supply and the final vote of each output pin, with its buffer in the four pins that do not carry the frame.
- The clock pin feeds the 20 trees directly, and it is 0.44 pF. It needs a strong source, like a `clkbuf_16`, and an edge of 0.5 ns or less. With a weak one, like an `inv_2`, `tx_busy` comes out late with slow transistors at 1.60 V, and if all the neighbours of that wire switched against it at once, one clock edge could become two.
- The self-tests (SPI commands `0x0C` and `0x0D`) spend the protection on purpose, and the proofs leave them out. Not to be used in the middle of a frame.
- Two parts hit at the same moment can defeat any majority vote.
- The proofs assume that the healthy parts meet their timing. In two cases they also assume that a register that samples a moving signal settles before the next edge: a pin that changes right at the clock edge, and a memory column that is lost. With typical transistors it always does. With slow ones at 1.60 V and 100 °C, the first case fails once every 10^20 seconds and the second, with a column that moves in every cycle, once every 3 years. **In the cold it does not hold:** slow transistors at −40 °C, with 1.76 V or less, take too long to settle, and with a part already lost a frame may go out wrong. It is the weakest point of this version. More registers on those two paths solve it, and that is the first thing for the next one ([margins](pnr/resultados/README.md#márgenes)).
- It is a block without pads. The chip reads back its own pins, so a pulse in an output pad is out of its sight. To see it, it would need three more inputs.
- The layout meets its timing and passes DRC and LVS, but in the worst corner of the flow 146 pins still have a slow transition, none of them above the 1.5 ns that the library recommends as a maximum. At −40 °C and 1.60 V, 20 are above it, and the worst one takes 1.62. There is little margin left in that corner: with more than 7 % of the neighbours of every wire moving against it at once, `tx_busy` is late, and with more than 23 %, other paths too.
- Latch-up and total dose were not studied. The layout has no guard rings, only the usual well taps.
- The chip counts the hits of a part that is lost, except if it is a sampler and it stays quiet: then nobody notices.
- The chip does not confirm the order that closes a frame. If a bit of it changes on the SPI, the frame goes out without its CRC and the receiver drops it.
- Triplication is expensive: the watchdog takes 5 times the cell area of a single lane.

## Credits

Designed by Tomás Ezequiel Arancibia, Universidad Nacional de San Luis and [Andes Industrias](https://github.com/ChuchuTEA), San Luis, Argentina. AI assistants (Gemini for v1 to v5.0, Claude for the review, v5.1 to v5.3.1, the watchdog and lanecheck) helped write and check the code. Apache-2.0 licence. The chips in `examples/published` belong to their authors, and each folder has its licence.
