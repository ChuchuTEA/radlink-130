# lanecheck

Can a chip lose a whole part, clock included, at any time? `lanecheck` answers on the **gate-level netlist**, after synthesis or place-and-route, with a proof that has no limit of cycles. It is one Python file, and it needs Yosys and an SMT solver (yices, bitwuzla or z3).

```bash
python tools/lanecheck.py chip.nl.v --liberty cells.lib --top chip --lane 'u_lane_([abc])' --reset rst_n=0 --attack
```

A *part* is a lane of a triplicated chip (`--lane`) or any other piece that is meant to fail alone (`--part`): a sampler, or one column of a memory with an error-correcting code.

| Question | How |
|---|---|
| Are the copies there? | It counts what synthesis left of each lane, and lists the registers that have no copy |
| Which states can the healthy chip be in? | It finds, from reset, every relation between registers that is linear modulo 2 and that no cycle can break. Nobody writes them by hand |
| Can a pin ever notice that a part is lost? | Two copies of the netlist. In one, every cell of the part is *moving*: any value, at any time, glitches and clock edges included, forever. A healthy gate holds its output only if its healthy inputs are enough. Induction: what the solver refutes is dropped until the rest proves itself |
| And if the part was dead when the power came on? | The same, from any state and through a reset of ten cycles. Then there has to be a healthy chip that leaves the reset with the same values in the other parts |
| If it cannot be proved, is it broken? | It looks for a real failure, in simulation from reset |
| How long until a lane that comes back agrees with the others? | The same two copies, with garbage only in its registers |
| What is left out? | The cells of no part, by role. With `--attack` each of them gets a pulse, or a wrong clock edge, from any healthy state |
| Are the parts really apart? | `--def placed.def --lef cells.lef`: distance between cells of different parts, with the buffers that the tools added. It also counts the antenna diodes that take a wire of one part inside another one. The router hangs them next to the gate that listens, and a particle there moves the whole wire, for everybody who reads it. RadLink-130 v5.3.1 has 68, and v5.4, none |

## What it answers

| Verdict | Meaning |
|---|---|
| `any single part can be lost` | Proved. It says if the clock is included, if it holds from power-on, and which cells are left out. The only one with exit code 0 |
| `GLITCH` | Proved only for values that change right after a clock edge. A change in the middle of the cycle may get through |
| `BROKEN` | A pin changes in a run from reset |
| `NOT PROVEN` | It could not prove it, and no run shows a failure |
| `MERGED` | Of some lane only the names are left. The netlist is not triplicated |
| `But they share logic`, `But they share the clock` | The parts can be lost, and a cell that belongs to no part can do harm on its own |

## Options

| Option | Use |
|---|---|
| `--lane REGEX` | Group 1 is the name of the lane. For copies called `cnt_A`, `cnt_B`, `cnt_C`: `'cnt_([ABC])'`. A cell called `_1234_` takes the name of the net that it drives |
| `--part REGEX` | The same for other pieces, one for each different value of the groups. It can be repeated |
| `--shared REGEX` | Cells with these names belong to no part, even if only one part touches them. For a voter that synthesis filled with inverters of one lane |
| `--must a,b` | Outputs that have to stay the same. Leave out the ones that report faults, which are meant to change |
| `--reset PIN=0` | The level that resets the chip. Without it, the claim is conditional |
| `--tie PIN=0` | A pin that keeps that value all along, such as a test mode that is off |
| `--may-differ REGEX` | The registers of the healthy parts that are meant to differ, such as a count of faults. If another one can, it says which, and the exit code is 1 |
| `--assume 'REGEX=0'` | The registers that drive that net hold that value once the reset is over. For a self-test that breaks a lane on purpose |
| `--only PART` | A single part |
| `--brief`, `--json FILE` | One line for each part; everything above, machine readable |

## Before trusting it

`python tools/tests/test_lanecheck.py` runs it on 6 netlists whose answer we know, on 55 traps, cases that look fine and are not, and on 18 healthy ones. AI agents found most of the traps, in three rounds, while trying to make it approve a bad design. The errors were around the proof, in the names, the reset and the clock.

`python tools/tests/fuzz/fuzz.py 0 1000` compares it with brute force on small random circuits, many of them broken on purpose: every state, every input and every value of the lost part, with a program in C++ that shares no code with it. Every push to this repository checks 600 new circuits, and that is how two real errors came out:

- After some 9,000 circuits, one that it approved and should not. During the reset, an input that goes up and down between two clock edges can move a flip-flop whose set or reset does not wait for the clock, and `lanecheck` had not counted on it.
- In the next 300,000, three with a wrong `even if it was dead when the power came on`, all of them with `--assume`. It compared what the reset leaves with the linear relations of a healthy chip, and those leave room for states that no healthy chip reaches. Now it has to find the healthy chip.

RadLink-130 and the watchdog were proved again with the corrected tool, and their results did not change. The first of those circuits is one of the traps, and now one of every four random circuits has such flip-flops. After that, 300,000 new circuits, and 300,000 more with the version that is here now (from number 6,000,000 on), and it approved nothing by mistake. Of the last ones it refused 40,638, with loops or logic in the clock. 5,678,856 times it said that an output never changes, and the brute force agrees every time. With `--seeded` it puts fifteen errors in `lanecheck`, one by one, and the brute force finds the fifteen.

The model of the 379 SKY130 cells that it uses was compared with their official Verilog.

On the final netlist of the [watchdog](../watchdog) you can check it without trusting it. [`notebook/second_opinion.py`](../notebook/second_opinion.py) has its own reader and uses the Verilog models of the cells that SkyWater publishes. The only idea in common is that the name of a cell says which part it belongs to. It makes each of the 1,031 cells wrong for one cycle, clock buffers too, at eight moments: six do harm, the six that `lanecheck` had listed. Then it turns each part into noise since the power comes on, and no pin differs from those of a healthy chip. [`gen/noise.py`](../gen/noise.py) does the same with the 20 parts of RadLink-130.

- [`examples/published`](../examples/published): five triplicated chips that others published and that lost copies in synthesis, and two that kept them.
- [`examples/voters`](../examples/voters/voters.py): what a `GLITCH` is, with transistors. Two healthy lanes agree, and a published voter still lets the lost one through.
- [`examples/riscv`](../examples/riscv/riscv.py): a public RISC-V with three cores, 27,000 cells and both clock edges.

## Limits

It refuses what it cannot model: several clocks, clock gating, latches, inout or tri-state pins, floating nets, combinational loops, assumptions that contradict the circuit, and closed blocks such as an SRAM, because it cannot look inside. It also refuses old versions of Yosys (0.38, for example) if the chip has a flip-flop whose set wins over its reset, because they read it the other way around.

**Memories without a reset are the limit that you will meet first.** A register that the reset does not load starts with a different value in each lane, and until somebody writes it the lanes disagree. The register file and the memory of most processors are like that. The answer is then `NOT PROVEN`, which is right and does not help. In [`examples/riscv`](../examples/riscv/riscv.py) it happens with 12 of the 16 bytes of the data memory. It would take an assumption about the program, such as that it never reads what it did not write, and that is not done.

Its answer rests on four things:

- The healthy parts of the chip meet their timing, and a healthy register that samples a moving signal settles before the next edge. For each part it says whether this last one is needed: it repeats the proof with those registers moving forever, from power-on too. The lanes and the samplers of both chips do not need it. Thirteen of the 14 memory columns of RadLink-130 do, because the lanes read them without a vote. In v5.4 those registers have two cycles to settle, and not one: [`gen/two_cycles.py`](../gen/two_cycles.py) proves it on the gates, and [`pnr/margins`](../pnr/resultados/README.md#márgenes) has how long that is.
- The input pins have the same value for everybody at each clock edge. For the two chips of this repository [`gen/pins_apart.py`](../gen/pins_apart.py) repeats the proof without this one: each part that reads a pin gets its own copy, with any value in every cycle. RadLink-130 and the watchdog pass, and v5.2 fails, as it should.
- Each cell is built like its function in the Liberty file. A voter written there as three ANDs and an OR holds its output with two equal inputs. Set and reset active together do what that file says.
- One part fails at a time.

Between two clock edges the inputs may move, and a set or a reset that does not wait for the clock sees it. If several of those pulses can do more than one, it still proves the loss of a part, but it says nothing of recovery or of single cells.

It says what the logic does with a fault, not how often faults happen.
