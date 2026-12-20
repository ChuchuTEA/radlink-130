# lanecheck

Can a triplicated chip lose one whole lane? `lanecheck` answers it on the **gate-level netlist**, after synthesis or place-and-route, with a proof that has no cycle limit. One Python file, no dependencies beyond Yosys and an SMT solver.

```bash
python tools/lanecheck.py chip.nl.v --liberty cells.lib --top chip --lane 'u_lane_([abc])' --reset rst_n=0 --attack
```

| Question | How |
|---|---|
| Can an output change if every cell of lane X outputs garbage forever? | Two copies of the netlist with the same inputs. In one, the outputs of the lane are free variables. Induction over one cycle; the invariants are found by dropping the ones the solver refutes |
| If it cannot be proved, is it broken? | The counterexample may start from a state that the chip never reaches. So it also simulates the lost lane from reset and looks for a real example. `BROKEN` means that it found one, and `NOT PROVEN` that it did not |
| Does it hold from reset? | Checks that the lanes agree after 10 cycles of reset, from any power-up state |
| How long until a lane that comes back agrees with the others? | Same two copies, with garbage only in its registers |
| What does the claim leave out? | Cells that belong to no lane are counted by role: clock tree, pin buffers, final vote, shared blocks. It also counts the clock buffers that feed more than one lane |
| Is any of those a single point of failure? | `--attack`: one wrong value, one cycle, from any state in which the lanes agree |
| Are the lanes really apart? | `--def placed.def --lef cells.lef`: distance between cells of different lanes, counting the buffers that the tools added |

## Options

| Option | Use |
|---|---|
| `--lane REGEX` | Group 1 is the name of the lane. For copies called `cnt_A`, `cnt_B`, `cnt_C`: `'cnt_([ABC])'` |
| `--shared REGEX` | Cells with these names belong to no lane, even if only one lane touches them. For a voter that synthesis filled with inverters of one lane |
| `--must a,b` | Outputs that have to stay the same. Leave out the ones that report faults, which are meant to change |
| `--reset PIN=0` | The level that resets the chip. Without it, the claim is conditional |
| `--assume 'REGEX=0'` | Registers that drive that net or pin hold that value. For a self-test mode that breaks a lane on purpose |
| `--json FILE` | Everything above, machine readable |

## Before trusting it

`python tools/tests/test_lanecheck.py` runs it on four netlists of a counter, one healthy and three that lost the protection, on 30 traps, circuits that look fine and are not, and on 5 healthy ones. AI agents that had not written the tool found most of the traps, in two rounds, while trying to make it approve a bad design. The second one also compared the two engines on 2,443 random circuits, the verdicts with simulation, and the model of 379 SKY130 cells with their official Verilog.

The engine is an and-inverter graph with structural hashing, random simulation and, for what is left, the SMT solver. It replaced a first version that gave the whole netlist to the solver. Both give the same answer, output by output and register by register, on the watchdog and on RadLink-130. The new one is about 60 times faster: 1 second per lane on the 9,297 cells of RadLink-130.

`python examples/riscv/riscv.py` runs it on a chip that we did not design, a public RISC-V with three cores (about 27,000 cells, both clock edges). It finds an output that comes from one core without a vote, and that nothing brings a failed core back, because the cores never read the instructions of the recovery controller. Both are confirmed in Icarus Verilog. It also shows a limit: the other bits come out as "not proven, not seen either", because most of the memory inside each core has no reset.

It refuses what it cannot model: several clocks, clock gating, latches, inout or tri-state pins, floating nets, combinational loops, assumptions that contradict the circuit. Both edges of one clock are fine. Limits: ideal clock edges, no timing. Both copies sample the same input values in the same cycle. It says what the logic does with a fault, not how often faults happen.
