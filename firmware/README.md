# Driver for the RadLink-130

What a program needs to send telemetry through the chip, in C99: two files in [`src/`](src), without dynamic memory or global variables. It runs on any microcontroller, because the program gives it the functions that move the pins. There are complete examples for the [ESP32](examples/ESP32/ESP32.ino) and the [STM32H743](examples/STM32/main.c).

**There is no chip yet.** The driver is tested against the circuit, and the examples only compile. With the Verilog in an FPGA, everything here is the same.

```c
#include "radlink.h"

static radlink_t link;
const radlink_hal_t hal = {
    .transfer = transfer,       /* spi_cs_n low, n bytes, spi_cs_n high */
    .delay_us = delay_us,
    .tx_enable = tx_enable,     /* tx_en, or NULL */
    .reset = reset,             /* rst_n, or NULL */
    .tx_busy = tx_busy,         /* the pin, or NULL */
    .clk_hz = 50000000,         /* clock of the chip */
    .sck_hz = 4000000,          /* clock of the SPI */
};

radlink_init(&link, &hal, 1000000);                 /* 1 Mbit/s */
radlink_err_t e = radlink_send(&link, frame, 64);   /* the chip adds the sync word, the CRC, the scrambler and the convolutional code */
```

With an operating system, or in a loop that cannot wait, `radlink_begin` and `radlink_poll` do the same in short steps.

## What it does for you

- **Keeps the chip fed.** Only 16 bytes fit inside the chip. The driver cuts the frame in pieces and looks how much room there is before each one.
- **Checks that the bytes got there.** The chip computes the CRC of what it *receives*. If a byte changed on its way through the SPI, the frame would go out with a wrong byte and a good CRC, and nobody on the ground could tell. The driver compares that CRC with its own before it closes the frame, and if they differ it does not close it.
- **Says when a frame went out broken,** when somebody else reset the chip, and when nobody answers.
- **Adds up what the chip counts:** hits, words repaired, words lost, frames sent and damaged. In the chip those counters are 4 or 8 bits long.
- **Runs the self-tests** in the only safe way: with the output off, and with a reset at the end.

## Two rules

1. The SPI, at most a twelfth of the clock of the chip. The data, at most half of the SPI. `radlink_init` does not accept anything else.
2. Between two transactions, less time than a byte takes to go out: 8 µs at 1 Mbit/s. If the program takes longer, the chip may run out of data in the middle of a frame. It stops, it says so, and the driver returns `RADLINK_E_CUT`.

The slowest rate is the clock of the chip divided by 256: 195 kbit/s with 50 MHz. For less, use a slower clock. With 2 MHz it goes down to 7.8 kbit/s.

## What each error means

| | What happened | What to do |
|---|---|---|
| `E_SPI` | The chip received something else. That frame goes out without a CRC, so the receiver drops it | Send it again. If it happens often, look at the wires or slow down the SPI |
| `E_CUT` | The chip ran out of data in the middle of a frame | Lower the rate, or give the driver more priority |
| `E_RESET` | The chip lost its settings: somebody reset it, or its power failed | `radlink_init` |
| `E_LOST` | The chip had to drop bytes or a frame | Send it again |
| `E_NO_CHIP` | Nobody answers, or it is not a v5.3 | Power, clock, `rst_n` and wires |
| `E_TIMEOUT` | It answers but does not transmit | `tx_en` and the clock |
| `E_SELF_TEST` | The chip did not repair, or did not count, a fault made on purpose. It may already have a broken part | Repeat it. The chip can go on working with one part lost, but not with two |
| `E_ARG`, `E_SCK`, `E_RATE` | The program asked for something that cannot be | |

If `radlink_health` gives thousands of hits and `overflow` in every look, it is not radiation passing by: one part of the chip is broken for good.

## What to know

- **The order that closes a frame is the only byte that the driver cannot check.** If a bit changes there, the frame goes out without its CRC, the receiver drops it, and nobody says it. The chip has no way to tell.
- **Use frames of a fixed length.** The chip does not say where a frame ends, and the receiver has to know.
- **After a reset, send a frame that does not matter.** The convolutional encoder starts again from zero, and a receiver that did not know it may lose the frame before or the one after.
- **One radlink_t for each chip, used from one task.** `spi_miso` is never released, so nothing else can share that SPI without a buffer.

## How it is tested

[`test/run.py`](test/run.py) compiles the driver as it is and connects it to the simulated chip. The symbols that come out go to [a receiver in Python](../sim/receptor_ccsds.py) that shares no code with the chip nor with the driver, and the frames have to come back whole and in order.

| Against | Result |
|---|---|
| The Verilog, 2,500 programs at random, with any clock, rate and pause that the rules allow | 18,766 frames, all of them arrive |
| The Verilog, with one wrong bit in the SPI, in each of the 176 places of a frame | The receiver never takes a wrong frame. In 121 places the driver says it, in 47 it does no harm, and the other 8 are the order that closes the frame |
| The Verilog, with programs that are too slow | The output stops in the middle of a frame in some of them. The driver says it in all of those, and in no other |
| The gates that left the router, with the models of the cells that SkyWater publishes | All the frames arrive |
| The same gates, with each of the 20 parts of the chip turned into noise since the power comes on | All the frames arrive, and the driver sees the hits in its counts |
| The compilers of the ESP32, the ESP32-S3 and the STM32H743 | They compile without warnings from the driver |

```bash
python firmware/test/run.py                        # less than a minute. It needs Yosys and a C++ compiler
python firmware/test/run.py --gates --lost all     # some minutes. It needs Icarus Verilog and the PDK
pio run -d firmware/examples/ESP32                 # with PlatformIO
```
