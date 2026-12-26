# From the files to a chip on the bench

**For reference only. There is no budget to make a chip now (the intention is to do it some day, if a sponsored place turns up).** Nothing in this folder has been ordered: no account was opened, no form was sent, nothing was paid. It holds what it would take, and the layout in a second process, which `lanecheck` also checked.

## What would be made first

The watchdog, not RadLink. It has the same three lanes, three samplers and separate clock trees, it is about 9 times smaller (14,900 transistors against 135,000), and what this project claims can be seen on a desk: turn a switch, one lane dies, and the output pin does not move. RadLink needs 12 tiles and a receiver to show the same thing.

[`tt/`](tt) is a complete [Tiny Tapeout](https://tinytapeout.com) project, 1x2 tiles. It puts the triplicated watchdog next to an ordinary one. Three switches break one lane while the chip works, in one of two ways: all its outputs become noise, or its clock stops. The gates that break lane A are inside lane A, so the experiment does not add anything shared.

## What has been checked

| | Result |
|---|---|
| `tt/test`, cocotb, the four tests that would be repeated on the bench | pass. With any lane broken, by noise or by a stopped clock, the triplicated one is never wrong and resets the computer in the same cycle. The ordinary one is low for 3 033 cycles when it should be high |
| Synthesis with the cells of IHP sg13cmos5l | 2 124 cells, 31 049 µm². A 1x2 tile has 62 620 |
| `lanecheck` on that netlist | any one of the parts can be lost, clock included |
| Layout in SKY130, same size of tile, with an unmodified OpenLane 2 | 0 DRC and 0 LVS errors, +3.70 ns of setup at 50 MHz in the slowest corner (the board uses 32 kHz), 4 nets with antenna warnings |
| Layout in IHP sg13cmos5l, with the public action of Tiny Tapeout for the 27a run, unchanged ([`tt.yml`](../.github/workflows/tt.yml)) | It fits: 71 % full. 0 DRC, LVS and antenna errors, no slow or overloaded net, +7.55 ns of setup at 50 MHz in the slowest corner and +0.11 ns of hold in the fastest one. Their precheck passes, and so do the four tests on the final gates |
| `lanecheck` on the two layouts | any one of the parts can be lost, with any value at any time, clock included. In IHP, none of the 100 clock cells is shared |

<img src="ihp/tile.png" width="760">

**The first layout had a problem, and `lanecheck` found it.** The usual flow puts a common trunk before the trees of the parts: 8 of its 108 clock cells, in red, fed several of them. On the bench it would have made no difference, because the switches stop the clock of a lane after that trunk. Under a beam, one wrong edge there could reach every part. Now [`clocks.sdc`](tt/src/clocks.sdc) declares one clock after the first gate of each part, and the same flow, unchanged, builds eight trees. The final timing still uses the usual file, with the clock at the pin.

What it does not have are the boxes of [`watchdog/pnr`](../watchdog/pnr): the lanes are closer to each other than 20 µm. A chip meant for a beam needs them.

[`ihp/`](ihp) has the netlist, the metrics and the output of `lanecheck`. To repeat it on any other layout of the tile:

```
python tools/lanecheck.py <netlist> --liberty sg13cmos5l_stdcell_typ_1p20V_25C.lib --top tt_um_chuchutea_lost_lane \
    --reset rst_n=0 --part 'u_(smp_[abc])\b' --part 'u_(single|smp_single)\b' --tie 'ui_in[5]=0' --tie 'ui_in[6]=0' --tie 'ui_in[7]=0' \
    --must 'uo_out[0],uo_out[1],uo_out[2]' --attack
```

## Where, when and how much

Read on 22 December 2026 in the public pages of each service. Dates after March 2027 are their estimates, and prices change.

| Run | Process | Closes | Chips arrive | Watchdog, 2 tiles | RadLink, 12 tiles |
|---|---|---|---|---|---|
| [Tiny Tapeout IHP 27a](https://app.tinytapeout.com/shuttles/ttihp27a) | sg13cmos5l | 8 March 2027 | August 2027 | 275 € | 1 075 € |
| [Tiny Tapeout GF 27a](https://tinytapeout.com/chips/) | GF180 | April 2027 | October 2027 | 275 € | 1 075 € |
| [Tiny Tapeout SKY 27a](https://tinytapeout.com/chips/) | SKY130 | May 2027 | November 2027 | 275 € | 1 075 € |

Each price is 80 € per tile, 100 € for one board with the chip (price for individuals) and 15 € for shipping. Customs and local taxes are not included. In their past runs, the boards took between 6 and 15 months after the closing date.

Other ways: [IHP's open runs](https://dk.ihp-microelectronics.com/OpenSourceRequest.php) sell bare dies by area (900 to 1 500 €/mm², registration on 1 March, 19 July and 25 October 2027), [wafer.space](https://wafer.space) starts at US$ 3 000 and [ChipFoundry](https://chipfoundry.io) at US$ 14 950. Sponsored places have existed for IEEE members (Solid-State Circuits Society, Division I, UNIC-CASS), and those for 2027 were not announced yet.

None of these chips would arrive before the VLSI Symposium of June 2027.

## If there were a budget

1. The watchdog in IHP 27a would be the cheapest way to have the claim in the hand, and RadLink would learn from it.
2. RadLink would wait for a sponsored place. Its layout is in SKY130, and in IHP it would have to be made again.

Only the author could do these steps:

1. Ask Tiny Tapeout by mail if the IHP chips can be sent to Argentina. The [loan terms of April 2025](https://tinytapeout.com/ihp-loan-terms) limited those of the first runs to the European Union and Switzerland.
2. Create a repository from their [IHP template](https://github.com/TinyTapeout/ttihp-verilog-template), copy `tt/` over it, and wait for the actions to be green, as they are here.
3. Register, accept the terms and pay. The reservations of IHP 27a expire on 1 March 2027.

## On the bench

The board gives the clock (32 768 Hz) and drives the switches from its microcontroller. A logic analyser of 14 channels sees everything.

| Test | How | What has to happen |
|---|---|---|
| Healthy chip | kicks on time, then none | the two watchdogs do the same, to the cycle |
| Noise in A, B, C | `ui[6:5]` = 1, 2, 3 and `ui[7]` = 0, ten minutes each, with kicks | `uo[0]` never moves. With A, `uo[4]` does |
| Clock of A, B, C stopped | the same with `ui[7]` = 1 | the same, and without kicks the reset arrives in the cycle of always |
| Recovery | switches back to 0 | `uio[2:0]` go to 0 in a few cycles and stay there |
| Supply and frequency | repeat from 1.0 to 1.3 V and up to where the ordinary one fails | the triplicated one does not fail before the ordinary one |

This shows that the lanes are independent in the real chip, clock included. It does not show that the chip stands radiation. That needs a beam: heavy ions for upsets (in Argentina, the [EDRA line of the Tandar accelerator](https://www.argentina.gob.ar/cnea), CNEA), or gamma rays for total dose. The switches are also useful there, because they tell a lane that was hit from one that was broken on purpose.
