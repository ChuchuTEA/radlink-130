# lanecheck

Can a triplicated chip lose one whole lane? `lanecheck` answers it on the **gate-level netlist**, after synthesis or place-and-route, with a proof that has no cycle limit. One Python file, no dependencies beyond Yosys and an SMT solver.

```bash
python tools/lanecheck.py chip.nl.v --liberty cells.lib --top chip --lane 'u_lane_([abc])' --reset rst_n=0 --attack
```

| Question | How |
|---|---|
| Can an output change if every cell of lane X outputs garbage forever? | Two copies of the netlist with the same inputs. In one, the outputs of the lane are free variables. Induction over one cycle; the invariants are found by dropping the ones the solver refutes |
| Does it hold from reset? | Checks that the lanes agree after 10 cycles of reset, from any power-up state |
| How long until a lane that comes back agrees with the others? | Same two copies, with garbage only in its registers |
| What does the claim leave out? | Cells that belong to no lane are counted by role: clock tree, pin buffers, final vote, shared blocks |
| Is any of those a single point of failure? | `--attack`: one wrong value, one cycle, from any state in which the lanes agree |
| Are the lanes really apart? | `--def placed.def --lef cells.lef`: distance between cells of different lanes, counting the buffers that the tools added |

## Options

| Option | Use |
|---|---|
| `--lane REGEX` | Group 1 is the name of the lane. For copies called `cnt_A`, `cnt_B`, `cnt_C`: `'cnt_([ABC])'` |
| `--must a,b` | Outputs that have to stay the same. Leave out the ones that report faults, which are meant to change |
| `--reset PIN=0` | The level that resets the chip. Without it, the claim is conditional |
| `--assume 'REGEX=0'` | Registers that drive that net or pin hold that value. For a self-test mode that breaks a lane on purpose |
| `--json FILE` | Everything above, machine readable |

## Before trusting it

`python tools/tests/test_lanecheck.py` runs it on four netlists of a counter, one healthy and three that lost the protection, and on 15 traps: circuits that look fine and are not. An independent review found them while trying to make an earlier version approve a bad design.

It refuses what it cannot model: several clocks or edges, clock gating, latches, inout or tri-state pins, floating nets, assumptions that contradict the circuit. Limits: ideal clock edges, no timing. Both copies sample the same input values in the same cycle. It says what the logic does with a fault, not how often faults happen.
