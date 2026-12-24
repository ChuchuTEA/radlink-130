# Five published chips whose copies are gone

Other people designed these chips, triplicated part of them, and published the Verilog and the final gates. That is why this check was possible, and it takes some courage. In the Verilog of the five the copies are there, and they do their work. Synthesis removes what is repeated, and in the five it removed copies without a warning.

| Chip | Triplicated in the Verilog | In the published gates | One wrong bit in the Verilog | The same bit in the gates |
|---|---|---|---|---|
| [TMR + SECDED ALU](https://github.com/RVCE-ECE/ttsky_tmr_secded_alu), Tiny Tapeout SKY 26e (SKY130) | three ALUs | one, and 20 buffers with the names of the other two | 0 + 42 = 42, "an ALU disagreed" | 0 + 42 = 43, no warning |
| [Mechanical fault detector](https://github.com/Kishor5115/Space-Grade-Mechanical-Fault-Detector), SSCS Chipathon 2026 (GF180MCU) | 381 flip-flops | 127, and 254 buffers with the names of the rest | nothing | the whole chip restarts |
| [TMR SPI voter](https://github.com/jcdr/trmspi1), Tiny Tapeout IHP 26a (SG13G2) | 24 flip-flops, three copies of the last vote | 8 | corrected | wrong until somebody restarts it |
| [Sun tracker](https://github.com/hm-aemy/My-First-Chip-DYC26), Hochschule München (SG13G2) | 96 flip-flops | 32 | right angle, "a copy disagreed" | wrong angle, with a valid CRC and no warning |
| [Space Controller](https://github.com/jaquerinte/space_controller), Open MPW-4 (SKY130) | 1 101 flip-flops | 1 099. The one that reads the serial pin is alone | nothing | the three copies miss the command |

`published.py` repeats the table. For each chip it runs `lanecheck` on the published gates, and then the same fault in the Verilog and in the gates, in Icarus Verilog, with two equal chips side by side (`bench.v`). The faults were chosen: they show that the failure exists, not how often it would happen.

```
python examples/published/published.py                  # about 10 minutes, almost all of them in the last chip
python examples/published/published.py fault_detector
```

## Two that kept them

[Space Brain](https://github.com/llt3055/tt-space-brain) (Tiny Tapeout SKY 26e) and [TinyTMR](https://github.com/jeffadickson/TinyTMR-Tapeout) (SKY 26d) have every copy in their gates. `lanecheck` proves that either of them can lose any of its three lanes, with any value at any time. In Space Brain that is about the two pins that are voted: the others come from one lane, as its authors explain, or report a disagreement. In TinyTMR it is with the commands that inject faults off. What the lanes still share are the voters and other gates outside them (43 and 217 where a pulse may do harm that lasts), and the clock: 15 and 17 buffers of their trees feed more than one lane, because that is how the usual flow builds a clock tree. In [`pnr/parts_flow.py`](../../pnr/parts_flow.py) each lane has its own.

## Why nobody noticed

Counting names is not enough. In two of the five, the ALU and the fault detector, the Verilog marks the copies with `(* keep *)`. In Yosys that keeps the *name* of a register, not its flip-flop: what is left is a buffer called `state_b` that repeats `state_a`. The authors of the fault detector knew the risk and looked for the three copies in the final netlist. The names were all there.

The copies are merged even if each one has its own feedback. Synthesis turns "keep the old value" into an enable, the three data inputs become the same signal, and three flip-flops with the same inputs are one.

What does protect them, in the chips that we saw: `keep_hierarchy` on each copy ([Space Brain](https://github.com/llt3055/tt-space-brain)), flip-flops of the PDK instantiated by hand with `keep` ([GPSDO](https://github.com/kfilipekk/tt-gpsdo)), a finished macro for each copy ([c061618g2tr](https://github.com/circuitli/tt_um_c061618g2tr)), or copies that can also be written on their own ([Space Shuttle](https://github.com/jaquerinte/caravel_radiation_harden)).

## How they were found

We searched the published netlists of Tiny Tapeout, Open MPW, the SSCS Chipathon and some courses for designs that say they are triplicated, and looked at 13. Besides the seven above:

| Chip | Run | Copies in the gates |
|---|---|---|
| [Fault-tolerant ALU](https://github.com/itshahid/Fault-Tolerant_ALU), Uzair Ahmad | Open MPW-4, SKY130 | One ALU out of three. It only published its layout, so we took the gates out of the GDS, and they answer like its Verilog |
| [Simple TMR](https://github.com/pkuligowski/tt04-simple-tmr), Piotr Kuligowski | Tiny Tapeout 4, SKY130 | 3 flip-flops out of 3 |
| [Triple Watchdog](https://github.com/ignaciosim/tt06-triple-watchdog), Ignacio Chechile | Tiny Tapeout 6, SKY130 | 129 out of 129. Each copy has its own pin, and the vote is outside the chip |
| [c061618g2tr](https://github.com/circuitli/tt_um_c061618g2tr), circuitli | Tiny Tapeout IHP 26b, SG13G2 | Three finished macros |
| [GPSDO](https://github.com/kfilipekk/tt-gpsdo), Krystian Filipek | Tiny Tapeout GF 26c, GF180MCU | 57 out of 57 |
| [Space Shuttle](https://github.com/jaquerinte/caravel_radiation_harden), I. Rodriguez-Ferrandez et al. | Open MPW-2, SKY130 | 1 248 out of 1 248 |

So copies were missing in six, and four of those six went to a fabrication run: the two ALUs, the SPI voter and the Space Controller. In the other seven every copy is there. It is not a sample of anything: somebody who triplicates and publishes is already careful.

The designs are the property of their authors. Each folder holds the files as they were published, with their licence, and `published.py` has the address and the commit. `lib/` has the functions of the cells, taken from the Liberty files of the open PDKs. The one of SKY130 also has the cells of the netlists of this repository, so [`gen/pins_apart.py`](../../gen/pins_apart.py) runs without the PDK.
