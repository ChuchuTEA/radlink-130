/* RadLink-130 v5.3: driver. See radlink.h.
 * SPDX-License-Identifier: Apache-2.0
 */
#include "radlink.h"

#include <string.h>

enum { IDLE, START, LOAD };                    /* radlink_t.state */
enum { SEU, SCRUB, MBU, SENT, DAMAGED };       /* radlink_t.seen */
enum { OVERFLOW = 0x80, CUT = 0x40, ABORTED = 0x20, CRC_WAITS = 0x10 }; /* READ_FLAGS */
#define FULL     0x80u /* READ_STATUS */
#define EMPTY    0x40u
#define LAST     8u    /* the last piece of a long frame is never smaller: its bytes cover the time of checking the CRC and closing the frame */
#define TAIL     3u    /* bytes that may still be on their way out when the memory is empty */
#define EARLY    12u   /* with this many bytes ahead there is time to check the first piece of a long frame. If the chip did not hear the order to start,
                          the rest would be stuck to the end of the frame before */
#define LOOK     8u    /* look at the counters every so many frames: the one of the frames sent turns around at 16 */

uint8_t radlink_read(radlink_t *r, uint8_t command)
{
    const uint8_t tx[2] = {command, 0};
    uint8_t       rx[2] = {0, 0};
    r->hal.transfer(r->hal.ctx, tx, rx, 2);
    return rx[1];
}

void radlink_command(radlink_t *r, uint8_t command)
{
    uint8_t rx;
    r->hal.transfer(r->hal.ctx, &command, &rx, 1);
}

uint16_t radlink_crc16(uint16_t crc, const uint8_t *data, size_t len)
{
    while (len--) {
        crc = (uint16_t)(crc ^ (uint16_t)((uint16_t)*data++ << 8));
        for (int i = 0; i < 8; i++)
            crc = (uint16_t)(crc & 0x8000u ? (uint16_t)(crc << 1) ^ 0x1021u : (uint16_t)(crc << 1));
    }
    return crc;
}

/* Microseconds that n bytes take to go out, rounded up */
static uint32_t out_us(const radlink_t *r, uint32_t n)
{
    return (uint32_t)(((uint64_t)n * 8u * (r->divider + 1u) * 1000000u + r->hal.clk_hz - 1u) / r->hal.clk_hz);
}

uint32_t radlink_rate(const radlink_t *r)
{
    return r->hal.clk_hz / (r->divider + 1u);
}

/* Adds up what the counters say since the last time, and keeps the bad news until judge() tells it. CLEAR erases counters and flags together, so
 * everything is read before. Six transactions at most */
static void look(radlink_t *r)
{
    radlink_health_t *h = &r->health;
    const uint8_t frames = radlink_read(r, RADLINK_READ_FRAMES);
    const uint8_t now[5] = {radlink_read(r, RADLINK_READ_SEU), radlink_read(r, RADLINK_READ_SCRUB), radlink_read(r, RADLINK_READ_MBU),
                            frames & 15u, frames >> 4};
    const uint8_t flags = radlink_read(r, RADLINK_READ_FLAGS);
    uint32_t *const sum[5] = {&h->hits, &h->repairs, &h->words, &h->frames, &h->damaged};
    const uint8_t bad = flags & (OVERFLOW | CUT | ABORTED);
    bool clear = bad != 0;
    for (int i = 0; i < 5; i++) {
        const uint8_t end = i < SENT ? 255 : 15;
        *sum[i] += i == SENT ? (uint32_t)((now[i] - r->seen[i]) & 15) : now[i] > r->seen[i] ? (uint32_t)(now[i] - r->seen[i]) : 0u;
        if (i != SENT && now[i] == end && r->seen[i] != end)
            h->overflow = true;
        clear |= i != SENT && now[i] > end / 2;
        r->seen[i] = now[i];
    }
    r->unseen = 0;
    r->bad |= bad;
    if (clear) {
        radlink_command(r, RADLINK_CLEAR);
        memset(r->seen, 0, sizeof r->seen);
    }
}

/* What went wrong since the last time that somebody asked. It is told once */
static radlink_err_t judge(radlink_t *r)
{
    const uint8_t bad = r->bad;
    r->bad = 0;
    return bad & (OVERFLOW | ABORTED) ? RADLINK_E_LOST : bad & CUT ? RADLINK_E_CUT : RADLINK_OK;
}

/* Leaves the chip as if it had just been turned on, but with its rate set and the output on or off */
static radlink_err_t start(radlink_t *r, bool on)
{
    const uint8_t set[2] = {RADLINK_WRITE_DIV, r->divider};
    uint8_t       rx[2];
    if (r->hal.tx_enable)
        r->hal.tx_enable(r->hal.ctx, false);
    if (r->hal.reset) {
        r->hal.reset(r->hal.ctx, true);
        r->hal.delay_us(r->hal.ctx, 8000000u / r->hal.clk_hz + 2u); /* 8 cycles, and some more */
        r->hal.reset(r->hal.ctx, false);
        r->hal.delay_us(r->hal.ctx, 8000000u / r->hal.clk_hz + 2u);
    }
    if (radlink_read(r, RADLINK_WHO_AM_I) != RADLINK_ID)
        return RADLINK_E_NO_CHIP;
    r->hal.transfer(r->hal.ctx, set, rx, 2);
    if (radlink_read(r, RADLINK_READ_DIV) != r->divider)
        return RADLINK_E_SPI;
    radlink_command(r, RADLINK_CLEAR);
    memset(r->seen, 0, sizeof r->seen);
    memset(&r->health, 0, sizeof r->health);
    r->state = IDLE;
    r->unseen = r->bad = 0;
    if (r->hal.tx_enable)
        r->hal.tx_enable(r->hal.ctx, on);
    return RADLINK_OK;
}

radlink_err_t radlink_init(radlink_t *r, const radlink_hal_t *hal, uint32_t bits_per_second)
{
    if (!r || !hal || !hal->transfer || !hal->delay_us || !hal->clk_hz || !hal->sck_hz || !bits_per_second)
        return RADLINK_E_ARG;
    if (hal->sck_hz > hal->clk_hz / 12u)
        return RADLINK_E_SCK;
    memset(r, 0, sizeof *r);
    r->hal = *hal;
    const uint32_t cycles = hal->clk_hz / bits_per_second + (hal->clk_hz % bits_per_second != 0u);
    if (bits_per_second > hal->sck_hz / 2u || cycles > 256u)
        return RADLINK_E_RATE;
    r->divider = (uint8_t)(cycles - 1u);
    return start(r, true);
}

radlink_err_t radlink_begin(radlink_t *r, const uint8_t *data, size_t len)
{
    if (!r || !data || !len || r->state != IDLE || !r->hal.transfer)
        return RADLINK_E_ARG;
    r->data = data;
    r->left = len;
    r->crc = 0xFFFFu;
    r->state = START;
    return RADLINK_OK;
}

radlink_err_t radlink_poll(radlink_t *r)
{
    uint8_t tx[1 + RADLINK_FIFO], rx[sizeof tx];
    if (r->state == IDLE)
        return RADLINK_OK;
    if (r->state == START) {
        if (r->unseen >= LOOK) {
            look(r);
            return RADLINK_BUSY;
        }
        /* The chip drops a frame that comes before the CRC of the last one is in its memory */
        if (radlink_read(r, RADLINK_READ_FLAGS) & CRC_WAITS)
            return RADLINK_BUSY;
        if (radlink_read(r, RADLINK_READ_DIV) != r->divider) {
            r->state = IDLE;
            return radlink_read(r, RADLINK_WHO_AM_I) == RADLINK_ID ? RADLINK_E_RESET : RADLINK_E_NO_CHIP;
        }
    }

    const uint8_t status = radlink_read(r, RADLINK_READ_STATUS);
    const size_t  waiting = status & 31u;
    size_t        n = status & FULL || waiting > RADLINK_FIFO ? 0u : RADLINK_FIFO - waiting;
    if (n >= r->left)
        n = r->left;
    else if (r->left - n < LAST)
        n = r->left > LAST ? r->left - LAST : 0u;
    bool check = r->state == START && n && waiting + n >= EARLY;
    if (n) {
        tx[0] = r->state == START ? RADLINK_TX_START : RADLINK_TX_CONT;
        memcpy(tx + 1, r->data, n);
        r->hal.transfer(r->hal.ctx, tx, rx, n + 1u);
        r->crc = radlink_crc16(r->crc, r->data, n);
        r->data += n;
        r->left -= n;
        r->state = LOAD;
    }
    check |= !r->left;
    if (check) {
        /* The CRC that goes out is the one of what the chip received. If a byte changed on the way, it would hide the error */
        const uint16_t hi = radlink_read(r, RADLINK_READ_CRC_HI);
        if ((uint16_t)(hi << 8 | radlink_read(r, RADLINK_READ_CRC_LO)) != r->crc) {
            r->state = IDLE;
            return RADLINK_E_SPI;
        }
    }
    if (r->left)
        return RADLINK_BUSY;
    r->state = IDLE;
    radlink_command(r, RADLINK_TX_END_CRC);
    r->unseen++;
    if (radlink_read(r, RADLINK_READ_FLAGS) & (OVERFLOW | CUT | ABORTED))
        look(r);
    return judge(r);
}

radlink_err_t radlink_send(radlink_t *r, const uint8_t *data, size_t len)
{
    radlink_err_t e = radlink_begin(r, data, len);
    if (e != RADLINK_OK)
        return e;
    const uint32_t pause = out_us(r, 1);
    for (uint32_t idle = 0; idle < 4u * RADLINK_FIFO;) { /* four times what a full memory takes to empty */
        const size_t before = r->left;
        const uint8_t state = r->state;
        e = radlink_poll(r);
        if (e != RADLINK_BUSY)
            return e;
        if (r->left != before || r->state != state) {
            idle = 0;
        } else {
            r->hal.delay_us(r->hal.ctx, pause);
            idle++;
        }
    }
    r->state = IDLE;
    return RADLINK_E_TIMEOUT;
}

radlink_err_t radlink_flush(radlink_t *r)
{
    if (r->state != IDLE)
        return RADLINK_E_ARG;
    const uint32_t pause = out_us(r, 1);
    for (uint32_t i = 0; i < 4u * RADLINK_FIFO; i++) {
        const bool empty = (radlink_read(r, RADLINK_READ_STATUS) & EMPTY) != 0;
        if (empty)
            r->hal.delay_us(r->hal.ctx, out_us(r, TAIL));
        if (empty && !(r->hal.tx_busy && r->hal.tx_busy(r->hal.ctx))) {
            look(r);
            return judge(r);
        }
        r->hal.delay_us(r->hal.ctx, pause);
    }
    return RADLINK_E_TIMEOUT;
}

radlink_err_t radlink_health(radlink_t *r, radlink_health_t *health)
{
    if (!r || !health || r->state != IDLE)
        return RADLINK_E_ARG;
    look(r);
    *health = r->health;
    return judge(r);
}

radlink_err_t radlink_self_test(radlink_t *r)
{
    static const uint8_t word[5] = {RADLINK_TX_START, 0x55, 0xAA, 0x33, 0xCC};
    uint8_t              rx[sizeof word];
    if (!r || !r->hal.reset || !r->hal.tx_enable || r->state != IDLE)
        return RADLINK_E_ARG;
    radlink_err_t e = start(r, false);
    if (e != RADLINK_OK)
        return e;
    const uint32_t round = 100000000u / r->hal.clk_hz + 1u; /* 100 cycles: the scrubber goes around twice */
    r->hal.transfer(r->hal.ctx, word, rx, sizeof word);
    radlink_command(r, RADLINK_BIST_ECC); /* one bit of the memory */
    r->hal.delay_us(r->hal.ctx, round);
    bool good = radlink_read(r, RADLINK_READ_SCRUB) == 1u && radlink_read(r, RADLINK_READ_SEU) == 1u;
    radlink_command(r, RADLINK_CLEAR);
    radlink_command(r, RADLINK_BIST_TMR); /* one register of lane B */
    r->hal.delay_us(r->hal.ctx, round);
    good &= radlink_read(r, RADLINK_READ_SEU) == 1u && radlink_read(r, RADLINK_READ_SCRUB) == 0u && radlink_read(r, RADLINK_READ_MBU) == 0u;
    good &= (radlink_read(r, RADLINK_READ_STATUS) & 31u) == sizeof word - 1u;
    e = start(r, true);
    return e != RADLINK_OK ? e : good ? RADLINK_OK : RADLINK_E_SELF_TEST;
}

const char *radlink_text(radlink_err_t e)
{
    static const char *const text[] = {
        "ok",
        "busy",
        "wrong argument",
        "the SPI is faster than a twelfth of the clock of the chip",
        "the rate is faster than half of the SPI, or too slow for the divider",
        "no RadLink-130 v5.3 answers",
        "the chip was reset and lost its settings",
        "the chip received something else: send the frame again",
        "the chip ran out of data in the middle of a frame",
        "bytes or frames that the chip had to drop",
        "the chip does not transmit",
        "the self-test failed",
    };
    return (unsigned)e < sizeof text / sizeof *text ? text[e] : "unknown";
}
