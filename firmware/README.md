# Driver for the RadLink-130

What a program needs to send telemetry through the chip, in C99: two files in [`src/`](src), without dynamic memory or global variables. It runs on any microcontroller, because the program gives it the functions that move the pins. There are complete examples for the [ESP32](examples/ESP32/ESP32.ino) and the [STM32H743](examples/STM32/main.c).

**There is no chip.** The driver is tested against the simulated circuit, and the examples only compile. With the Verilog in an FPGA, everything here is the same.

```c
#include "radlink.h"

static radlink_t radio;
const radlink_hal_t hal = {
    .transfer = transfer,       /* spi_cs_n low, n bytes, spi_cs_n high */
    .delay_us = delay_us,
    .tx_enable = tx_enable,     /* tx_en, or NULL */
    .reset = reset,             /* rst_n, or NULL */
    .clk_hz = 50000000,         /* clock of the chip */
    .sck_hz = 3500000,          /* clock of the SPI */
};

void send_one(const uint8_t *frame)
{
    radlink_init(&radio, &hal, 500000);                  /* once: 500 kbit/s */
    radlink_err_t e = radlink_send(&radio, frame, 64);   /* the chip adds the sync word, the CRC, the scrambler and the convolutional code */
    if (e == RADLINK_OK)
        e = radlink_flush(&radio);                       /* waits until it is out, and says how it ended */
}
```

With an operating system, or in a loop that cannot wait, `radlink_begin` and `radlink_poll` do the same in short steps.

## What it does for you

- **Keeps the chip fed.** Only 16 bytes fit inside the chip. The driver cuts the frame in pieces and looks how much room there is before each one.
- **Checks that the bytes got there.** The chip computes the CRC of what it *receives*. If a byte changed on its way through the SPI, the frame would go out with a wrong byte and a good CRC, and nobody on the ground could tell. The driver compares that CRC with its own before it closes the frame, and if they differ it does not close it.
- **Closes each frame twice.** The chip does not confirm that order. In v5.4 the second one does nothing if the first one arrived, so one wrong bit in either of them is not enough to lose the frame.
- **Says when a frame went out broken,** when somebody else reset the chip, and when nobody answers. `radlink_flush` counts the frames that went out, to notice a missing one.
- **Adds up what the chip counts:** hits, words repaired, words lost, frames sent and damaged. In the chip those counters are 4 or 8 bits long.
- **Runs the self-tests** in the only safe way: with the output off, and with a reset at the end.

## Four rules

1. The SPI, at most a fourteenth of the clock of the chip. The data, at most half of the SPI, and at least the clock of the chip divided by 256. `radlink_init` does not accept anything else.
2. Between two transactions, less than half of what a byte takes to go out. If the SPI is at least four times as fast as the data, twice as long: 16 µs at 500 kbit/s. If the program takes longer, the chip may run out of data in the middle of a frame. It stops, it says so, and the driver returns `RADLINK_E_CUT`.
3. Between two calls to `radlink_poll`, less than what two bytes take to go out. Four, if the SPI is at least four times as fast as the data: 64 µs at 500 kbit/s.
4. `spi_cs_n` stays high for three cycles of the clock of the chip between transactions. With 50 MHz they are 60 ns, and any program takes longer. With 2 MHz they are 1.5 µs, and `transfer` may have to wait.

With 50 MHz the slowest rate is 195.3 kbit/s. For less, use a slower clock: with 2 MHz it goes down to 7.8 kbit/s.

## What each error means

| | What happened | What to do |
|---|---|---|
| `E_SPI` | The chip received something else, and the receiver drops that frame. In a few cases it did arrive | Send it again. If it happens often, look at the wires or slow down the SPI |
| `E_CUT` | The chip ran out of data in the middle of a frame | Lower the rate, or give the driver more priority |
| `E_RESET` | The chip lost its settings: somebody reset it, or its power failed | `radlink_init` |
| `E_LOST` | The chip had to drop bytes or a frame | Send it again |
| `E_DAMAGED` | A frame went out wrong, and the chip saw it: a word of its memory with two wrong bits, or a pulse at its output | Send it again |
| `E_NO_CHIP` | Nobody answers, or it is not a v5.4 | Power, clock, `rst_n` and wires |
| `E_TIMEOUT` | It answers but does not transmit | `tx_en` |
| `E_SELF_TEST` | The chip did not repair, or did not count, a fault made on purpose. It may already have a broken part | Go on: with one part lost it transmits as before. With two, it may not |
| `E_ARG`, `E_SCK`, `E_RATE` | The program asked for something that cannot be | |

An error may belong to the frame that was going in or to the ones that were still going out. To know which one, call `radlink_flush` after each frame.

If the `hits` of `radlink_health` keep growing by hundreds from one call to the next, it is not radiation passing by: one part of the chip is broken for good.

## What to know

- **The chip does not confirm the order that closes a frame.** It goes twice. If both of them arrive wrong, the frame goes out without its CRC, the receiver drops it, and nobody says so. It is the only case that we know.
- **The check is a CRC of 16 bits.** It always notices up to three wrong bits. A pulse of the SPI clock too many, or one missing, shifts all the bits that follow, and one in 65,536 of those frames would pass the check with wrong data.
- **`radlink_poll` does not know what time it is.** If it says `RADLINK_BUSY` for longer than 64 bytes take to go out, the chip does not transmit. The example for the STM32 shows what to do.
- **Use frames of a fixed length.** The chip does not say where a frame ends, and the receiver has to know.
- **After a reset, send a frame that does not matter.** The convolutional encoder starts again from zero, and a receiver that did not know it may lose the frame before or the one after.
- **One radlink_t for each chip, used from one task.** `spi_miso` is never released, so nothing else can share that SPI without a buffer.

## How it is tested

[`test/run.py`](test/run.py) compiles the driver as it is and connects it to the simulated chip. The symbols that come out go to [a receiver in Python](../sim/receptor_ccsds.py) that shares no code with the chip nor with the driver, and the frames have to come back whole and in order.

| Against | Result |
|---|---|
| The Verilog, 2,500 programs at random, with any clock, rate and pause up to the limits of the rules | 39,704 frames, all of them arrive |
| The Verilog, with one wrong bit in the SPI, in each place of a frame and of what follows: 2,176 on the way to the chip and as many on the way back | The receiver never takes a wrong frame, and none is lost without an error. In v5.3.1 there were 32: the bits of the order that closes it |
| The Verilog, with one pulse of the SPI clock less, or one more, in those same places | The same: 4,352 places, and no frame is lost without an error |
| The Verilog, with somebody else who resets the chip, a chip that loses its power, words that cannot be repaired, and programs that are too slow | Each frame that is lost has its error, and there is no error without a reason |
| The driver with a mistake on purpose, 48 of them, one at a time | The tests notice all of them |
| The gates that left the router, with the models of the cells that SkyWater publishes | Five frames of 1 to 40 bytes, all of them arrive |
| The same gates, with each of the 20 parts of the chip turned into noise from power-on | All the frames arrive, two for each part, and the driver counts the hits |
| The compilers of the ESP32, the ESP32-S3 and the STM32H743 | They compile without warnings from the driver |

```bash
python firmware/test/run.py                        # a couple of minutes. It needs Yosys and a C++ compiler
python firmware/test/run.py 5 --runs 2500          # the numbers of the table
python firmware/test/run.py --mutants              # the same tests, on a driver with a mistake
python firmware/test/run.py --gates --lost all     # some minutes. It needs Icarus Verilog and the PDK
pio run -d firmware/examples/ESP32                 # with PlatformIO
```
