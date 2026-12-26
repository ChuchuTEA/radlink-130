/* RadLink-130 v5.4: driver for whatever is at the other end of the SPI.
 *
 * C99, without global variables or dynamic memory. It does not know which microcontroller it runs on: the program gives it the functions
 * of radlink_hal_t. One radlink_t for each chip. It is not reentrant: with an operating system, use it from one task or behind a mutex.
 *
 *     static radlink_t radio;
 *     radlink_init(&radio, &hal, 500000);            500 kbit/s of data
 *     radlink_send(&radio, frame, sizeof frame);     the chip adds the sync word, the CRC, the scrambler and the convolutional code
 *
 * SPDX-License-Identifier: Apache-2.0
 */
#ifndef RADLINK_H
#define RADLINK_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define RADLINK_ID   0x54u /* what WHO_AM_I answers in v5.4 */
#define RADLINK_FIFO 16u   /* bytes that can wait inside the chip */

/* Commands. The first byte of each transaction is one of these. Bit 7 is there to make the number of ones even: if one bit changes on its way, the chip ignores the command */
enum {
    RADLINK_TX_START = 0x81,
    RADLINK_TX_CONT = 0x82,
    RADLINK_READ_STATUS = 0x03,
    RADLINK_READ_SEU = 0x84,
    RADLINK_CLEAR = 0x05,
    RADLINK_WHO_AM_I = 0x06,
    RADLINK_READ_MBU = 0x87,
    RADLINK_READ_CRC_HI = 0x88,
    RADLINK_READ_CRC_LO = 0x09,
    RADLINK_TX_END_CRC = 0x0A,
    RADLINK_READ_SCRUB = 0x8B,
    RADLINK_BIST_ECC = 0x0C,
    RADLINK_BIST_TMR = 0x8D,
    RADLINK_READ_FLAGS = 0x8E,
    RADLINK_WRITE_DIV = 0x0F,
    RADLINK_READ_DIV = 0x90,
    RADLINK_READ_FRAMES = 0x11
};

typedef enum {
    RADLINK_OK = 0,
    RADLINK_BUSY,       /* not an error: the frame is still going in, call radlink_poll again */
    RADLINK_E_ARG,      /* a missing function, no data, or a frame before the last one was in */
    RADLINK_E_SCK,      /* the SPI is too fast: at most a fourteenth of the clock of the chip */
    RADLINK_E_RATE,     /* faster than half of the SPI, or slower than the clock of the chip divided by 256 */
    RADLINK_E_NO_CHIP,  /* nobody answers, or it is not a v5.4. Without its clock the chip does not answer either */
    RADLINK_E_RESET,    /* the chip was reset by somebody and lost its settings, and the frames that were inside: radlink_init again */
    RADLINK_E_SPI,      /* the chip did not hear the same that was said. Send that frame again: the receiver dropped it. In a few cases it did arrive, and then it arrives twice */
    RADLINK_E_CUT,      /* the chip ran out of data in the middle of a frame, and the receiver drops it. The host is slow for this rate */
    RADLINK_E_LOST,     /* bytes that did not fit in the chip, or a frame on top of another one. The receiver drops that frame */
    RADLINK_E_DAMAGED,  /* a frame went out wrong, and the chip saw it: two wrong bits in a word of its memory, or a pulse at its output */
    RADLINK_E_TIMEOUT,  /* the chip answers but does not transmit: look at tx_en */
    RADLINK_E_SELF_TEST /* a self-test did not give what it had to. The chip may have lost a part, and with one part lost it still transmits */
} radlink_err_t;

/* What the driver needs from the board */
typedef struct {
    void *ctx; /* the driver gives it back in each call */
    /* One transaction, and it returns when it is over: spi_cs_n low, n bytes in mode 0 with the most significant bit first, spi_cs_n high.
     * tx and rx never overlap. spi_cs_n has to stay high for three cycles of the clock of the chip before the next one: 60 ns with 50 MHz, but 1.5 us with 2 MHz. */
    void (*transfer)(void *ctx, const uint8_t *tx, uint8_t *rx, size_t n);
    void (*delay_us)(void *ctx, uint32_t us); /* waits at least that long */
    void (*tx_enable)(void *ctx, bool on);    /* tx_en. NULL if the board ties it to 1 */
    void (*reset)(void *ctx, bool on);        /* true: rst_n low. NULL if the board does it alone. The self-test needs it */
    uint32_t clk_hz;                          /* clock of the chip */
    uint32_t sck_hz;                          /* clock of the SPI */
} radlink_hal_t;

/* What the chip has counted since radlink_init */
typedef struct {
    uint32_t hits;     /* differences between lanes, words repaired and pulses at the output */
    uint32_t repairs;  /* of those, the words of the memory that were repaired in their place */
    uint32_t words;    /* words with two wrong bits, which cannot be repaired */
    uint32_t frames;   /* frames that have begun to go out */
    uint32_t damaged;  /* of those, the ones that went out wrong and the chip knows it */
    bool     overflow; /* a counter reached its end between two looks, so there were more than these */
} radlink_health_t;

typedef struct {
    radlink_hal_t    hal;
    const uint8_t   *data; /* the frame that is going in */
    size_t           left;
    uint16_t         crc;
    uint8_t          state, divider;
    uint8_t          unseen;  /* frames since the last look at the counters */
    uint8_t          seen[5]; /* what they said then */
    int8_t           owed;    /* frames that went in and that the chip has not counted yet */
    uint8_t          bad;     /* bad news that nobody has been told yet */
    radlink_health_t health;
} radlink_t;

/* Finds the chip, resets it if it can, and sets the rate of the data: 1 bit of data every divider + 1 cycles, never faster than asked.
 * Two symbols go out for each bit. */
radlink_err_t radlink_init(radlink_t *r, const radlink_hal_t *hal, uint32_t bits_per_second);

/* The rate that was set, in bits of data per second */
uint32_t radlink_rate(const radlink_t *r);

/* A whole frame, of any length from 1 byte. It returns when the last byte is inside the chip, which is up to 18 bytes before it is on the air.
 * An error may belong to this frame or to the ones that were still going out. RADLINK_OK: so far, so good. Only radlink_flush knows how it ended. */
radlink_err_t radlink_send(radlink_t *r, const uint8_t *data, size_t len);

/* The same without waiting. After radlink_begin, call radlink_poll until it does not say RADLINK_BUSY. Each call makes ten transactions at most, one of
 * them of 17 bytes, and some ten more if something went wrong. The data has to stay in its place until the end. These functions do not know what time it is: if
 * radlink_poll says RADLINK_BUSY for longer than 64 bytes take to go out, the chip does not transmit, and radlink_init starts again.
 *
 * How long may the program take, so that the chip does not run out of data in the middle of a frame? Between two transactions, less than half a byte takes to
 * go out, and between two calls to radlink_poll, less than two bytes. Twice as long if the SPI is at least four times as fast as the data. */
radlink_err_t radlink_begin(radlink_t *r, const uint8_t *data, size_t len);
radlink_err_t radlink_poll(radlink_t *r);

/* Waits until the last symbol is out, and counts the frames. RADLINK_OK: every frame since the last error or the last flush went out whole. There is one
 * exception, because the chip does not confirm it: the order that closes a frame goes twice, and if both arrived wrong, that frame went out without its CRC. */
radlink_err_t radlink_flush(radlink_t *r);

/* The counts of the chip, added up. If it does not say RADLINK_OK, the counts are good too: the error is the one of some frame, as in radlink_flush.
 * With RADLINK_E_RESET or RADLINK_E_NO_CHIP they are the ones of the last time. */
radlink_err_t radlink_health(radlink_t *r, radlink_health_t *health);

/* Breaks one bit of the memory and one register of a lane, and looks if the chip repairs and counts them. The chip has to be idle. It uses
 * the reset, so nothing is transmitted, and it leaves the chip as radlink_init does. The counts start again. RADLINK_E_SELF_TEST is a warning and
 * no reason to stop: a chip that has lost one of its parts fails here, and it transmits as before. */
radlink_err_t radlink_self_test(radlink_t *r);

/* One command by hand. The first one returns what the chip answers in the second byte. */
uint8_t radlink_read(radlink_t *r, uint8_t command);
void    radlink_command(radlink_t *r, uint8_t command);

/* CRC-16 of CCSDS. Start with 0xFFFF; it can be computed in pieces. */
uint16_t radlink_crc16(uint16_t crc, const uint8_t *data, size_t len);

const char *radlink_text(radlink_err_t e);

#ifdef __cplusplus
}
#endif
#endif
