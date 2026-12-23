## How it works

A watchdog resets a computer that stops giving signs of life. This one is triplicated, and it is built so that a whole third of it can fail, clock included, without anybody noticing.

It has three lanes and three samplers. Each lane is a complete watchdog. It receives the 44 registers of the three lanes, votes them on its own, and computes its next state only from that vote. The samplers read the pins and hand the same sample to the three lanes. Each one of the six parts has its own clock buffer, straight from the clock pin. Outside the six there is only the final vote of each output.

Next to it there is an ordinary watchdog, with a single lane. Both watch the same `kick` pin.

Three switches break one lane on purpose, for as long as they are on:

| `ui[6:5]` | lane | `ui[7]` | what happens to it |
|---|---|---|---|
| 0 | none | 0 | its 48 outputs become noise, a different one in every cycle |
| 1, 2, 3 | A, B, C | 1 | its clock stops |

Lane A is also the only lane of the ordinary watchdog, so the switches that break lane A break that one too.

## How to test

Clock: 32 768 Hz. One tick is 32 cycles, about 1 ms. The deadline is 16, 64, 256 or 1024 ticks (`ui[4:3]`).

1. `ui[1]` = 1 (enable), the rest at 0. Release the reset and pulse `ui[0]` (kick) faster than the deadline. `uo[0]` and `uo[4]`, the reset lines of the two watchdogs, stay high.
2. Stop the kicks. Both go low for 8 ticks, and after four resets in a row the power cut (`uo[1]`, `uo[5]`) goes high for 64 ticks.
3. Kick again, and set `ui[6:5]` = 1, `ui[7]` = 0: lane A is noise. `uo[4]` starts to reset a computer that behaves. `uo[0]` does not move. `uo[3]` and `uio[0]` say that lane A disagrees.
4. Set `ui[7]` = 1: the clock of lane A stops. Now stop the kicks: the ordinary watchdog never finds out, because it is dead. The triplicated one resets the computer in the same cycle as always.
5. Repeat with lanes B and C.
6. Set `ui[6:5]` back to 0. The lane that was broken copies the vote of the three and agrees again in the next cycle.

`uio[5:3]` show what each lane says before the vote. `test/test.py` does all of this in simulation.

## External hardware

None. A logic analyser on `uio[5:0]` and `uo[7:0]` shows the lanes before and after the vote.
