/* RadLink-130 v5.4: driver. See radlink.h.
 * SPDX-License-Identifier: Apache-2.0
 */
#include "radlink.h"

#include <string.h>

enum { IDLE, START, LOAD };                    /* radlink_t.state */
enum { SEU, SCRUB, MBU, SENT, DAMAGED };       /* radlink_t.seen */
enum { OVERFLOW = 0x80, CUT = 0x40, ABORTED = 0x20, CRC_WAITS = 0x10 }; /* READ_FLAGS. The first three are also in radlink_t.bad, with these two: */
enum { DAMAGE = 1, MISCOUNT = 2 };
#define FULL     0x80u /* READ_STATUS */
#define EMPTY    0x40u
#define TAIL     3u    /* bytes that may still be on their way out when the memory is empty */
#define EARLY    12u   /* with this many bytes ahead there is time to check the first piece of a long frame. If the chip did not hear the order to start,
                          the rest would be stuck to the end of the frame before */
#define LOOK     8u    /* look at the counters every so many frames: the one of the frames sent turns around at 16 */
#define UNSURE   127   /* radlink_t.owed, when it cannot be known how many frames the chip has begun */

uint8_t radlink_read(radlink_t *r, uint8_t command)
{
    const uint8_t tx[2] = {command, 0};
    uint8_t       rx[2] = {0, 0};
    if (r->hal.transfer)
        r->hal.transfer(r->hal.ctx, tx, rx, 2);
    return rx[1];
}

void radlink_command(radlink_t *r, uint8_t command)
{
    uint8_t rx;
    if (r->hal.transfer)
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

/* Microseconds that n bytes take to go out */
static uint32_t out_us(const radlink_t *r, uint32_t n)
{
    return (uint32_t)((uint64_t)n * 8u * (r->divider + 1u) * 1000000u / r->hal.clk_hz);
}

uint32_t radlink_rate(const radlink_t *r)
{
    return r->hal.clk_hz / (r->divider + 1u);
}

/* Is it still the chip that radlink_init left? A reset sets the divider to 0, and radlink_init never does. It asks twice, because an answer may arrive wrong,
 * and 0xFF is also what a wire that nobody moves may say */
static radlink_err_t alive(radlink_t *r)
{
    for (int i = 0; i < 2; i++)
        if (radlink_read(r, RADLINK_READ_DIV) == r->divider && (r->divider != 0xFFu || radlink_read(r, RADLINK_WHO_AM_I) == RADLINK_ID))
            return RADLINK_OK;
    return radlink_read(r, RADLINK_WHO_AM_I) == RADLINK_ID ? RADLINK_E_RESET : RADLINK_E_NO_CHIP;
}

/* Adds up what the counters say since the last time, and keeps the bad news until judge() tells it. Eight transactions at most.
 * If the memory is empty, no frame is waiting to begin, so all of them have to be in the count. If it is not, CLEAR is only used after bad news: it erases counters
 * and flags together, and with them what happens between the last read and it */
static void look(radlink_t *r)
{
    const bool idle = (radlink_read(r, RADLINK_READ_STATUS) & EMPTY) != 0;
    radlink_health_t *h = &r->health;
    uint32_t *const sum[5] = {&h->hits, &h->repairs, &h->words, &h->frames, &h->damaged};
    uint8_t now[5] = {radlink_read(r, RADLINK_READ_SEU), radlink_read(r, RADLINK_READ_SCRUB), radlink_read(r, RADLINK_READ_MBU), 0, 0};
    uint8_t bad = radlink_read(r, RADLINK_READ_FLAGS) & (OVERFLOW | CUT | ABORTED);
    bool    full = false;
    now[SENT] = radlink_read(r, RADLINK_READ_FRAMES);
    if (idle && r->owed != UNSURE && ((now[SENT] - r->seen[SENT]) & 15) != r->owed) /* a frame is missing, or the answer arrived wrong */
        now[SENT] = radlink_read(r, RADLINK_READ_FRAMES);
    now[DAMAGED] = now[SENT] >> 4;
    now[SENT] &= 15u;
    for (int i = 0; i < 5; i++) {
        const uint8_t end = i < SENT ? 255 : 15;
        const int     more = i == SENT ? (now[i] - r->seen[i]) & 15 : now[i] > r->seen[i] ? now[i] - r->seen[i] : 0;
        *sum[i] += (uint32_t)more;
        if (i == SENT && r->owed != UNSURE)
            r->owed = (int8_t)(r->owed - more);
        if (i == DAMAGED && more)
            bad |= DAMAGE;
        if (i != SENT && now[i] == end && more)
            h->overflow = true;
        full |= i != SENT && now[i] > end / 2;
        r->seen[i] = now[i];
    }
    if (bad || (full && idle)) {
        radlink_command(r, RADLINK_CLEAR);
        memset(r->seen, 0, sizeof r->seen);
        if (!idle)
            r->owed = UNSURE;
    }
    if (idle) {
        if (!bad && r->owed && r->owed != UNSURE)
            bad = MISCOUNT;
        r->owed = 0;
    }
    r->unseen = 0;
    r->bad |= bad;
}

/* What went wrong since the last time that somebody asked. It is told once */
static radlink_err_t judge(radlink_t *r)
{
    const uint8_t bad = r->bad;
    r->bad = 0;
    return bad & (OVERFLOW | ABORTED) ? RADLINK_E_LOST : bad & CUT ? RADLINK_E_CUT : bad & DAMAGE ? RADLINK_E_DAMAGED : bad ? RADLINK_E_SPI : RADLINK_OK;
}

static radlink_err_t settle(radlink_t *r)
{
    const radlink_err_t e = alive(r);
    if (e != RADLINK_OK)
        return e;
    look(r);
    return judge(r);
}

/* The end of a frame that did not go in */
static radlink_err_t drop(radlink_t *r, radlink_err_t e)
{
    r->state = IDLE;
    r->owed = UNSURE;
    return e;
}

/* Leaves the chip as if it had just been turned on, but with its rate set and the output on or off */
static radlink_err_t start(radlink_t *r, bool on)
{
    const uint8_t set[2] = {RADLINK_WRITE_DIV, r->divider};
    uint8_t       rx[2];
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
    r->owed = 0;
    if (r->hal.tx_enable)
        r->hal.tx_enable(r->hal.ctx, on);
    return RADLINK_OK;
}

radlink_err_t radlink_init(radlink_t *r, const radlink_hal_t *hal, uint32_t bits_per_second)
{
    if (r)
        memset(r, 0, sizeof *r); /* if this fails, no other function moves a pin */
    if (!r || !hal || !hal->transfer || !hal->delay_us || !hal->clk_hz || !hal->sck_hz || !bits_per_second)
        return RADLINK_E_ARG;
    if (hal->sck_hz > hal->clk_hz / 14u)
        return RADLINK_E_SCK;
    const uint32_t cycles = hal->clk_hz / bits_per_second + (hal->clk_hz % bits_per_second != 0u);
    if (bits_per_second > hal->sck_hz / 2u || cycles > 256u)
        return RADLINK_E_RATE;
    r->hal = *hal;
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
    if (!r || !r->hal.transfer)
        return RADLINK_E_ARG;
    if (r->state == IDLE)
        return RADLINK_OK;
    if (r->state == START) {
        const radlink_err_t e = alive(r);
        if (e != RADLINK_OK)
            return drop(r, e);
        if (r->unseen >= LOOK) {
            look(r);
            return RADLINK_BUSY;
        }
        /* The chip drops a frame that comes before the CRC of the last one is in its memory */
        if (radlink_read(r, RADLINK_READ_FLAGS) & CRC_WAITS)
            return RADLINK_BUSY;
    }

    const uint8_t status = radlink_read(r, RADLINK_READ_STATUS);
    const size_t  waiting = status & 31u;
    if (status & FULL && status & EMPTY)
        return drop(r, RADLINK_E_NO_CHIP);
    size_t n = status & FULL || waiting > RADLINK_FIFO ? 0u : RADLINK_FIFO - waiting;
    if (n > r->left)
        n = r->left;
    bool check = r->state == START && n && waiting + n >= EARLY;
    if (n) {
        tx[0] = RADLINK_TX_CONT;
        if (r->state == START) {
            tx[0] = RADLINK_TX_START;
            r->unseen++;
            r->owed = (int8_t)(r->owed + (r->owed != UNSURE));
        }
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
        if ((uint16_t)(hi << 8 | radlink_read(r, RADLINK_READ_CRC_LO)) != r->crc)
            return drop(r, RADLINK_E_SPI);
    }
    if (r->left)
        return RADLINK_BUSY;
    r->state = IDLE;
    for (int i = 0; i < 2; i++) /* the chip does not confirm this one. If it heard the first, the second one does nothing */
        radlink_command(r, RADLINK_TX_END_CRC);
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
    e = alive(r);
    return drop(r, e == RADLINK_OK ? RADLINK_E_TIMEOUT : e);
}

radlink_err_t radlink_flush(radlink_t *r)
{
    if (!r || !r->hal.transfer || r->state != IDLE)
        return RADLINK_E_ARG;
    for (uint32_t i = 0; i < 4u * RADLINK_FIFO; i++) {
        if (radlink_read(r, RADLINK_READ_STATUS) & EMPTY) {
            r->hal.delay_us(r->hal.ctx, out_us(r, TAIL)); /* nothing stops these any more, not even tx_en */
            return settle(r);
        }
        r->hal.delay_us(r->hal.ctx, out_us(r, 1));
    }
    const radlink_err_t e = alive(r);
    return e == RADLINK_OK ? RADLINK_E_TIMEOUT : e;
}

radlink_err_t radlink_health(radlink_t *r, radlink_health_t *health)
{
    if (!r || !r->hal.transfer || !health || r->state != IDLE)
        return RADLINK_E_ARG;
    const radlink_err_t e = settle(r);
    *health = r->health;
    return e;
}

radlink_err_t radlink_self_test(radlink_t *r)
{
    static const uint8_t word[5] = {RADLINK_TX_START, 0x55, 0xAA, 0x33, 0xCC};
    uint8_t              rx[sizeof word];
    if (!r || !r->hal.transfer || !r->hal.reset || !r->hal.tx_enable || r->state != IDLE)
        return RADLINK_E_ARG;
    radlink_err_t e = start(r, false);
    if (e != RADLINK_OK)
        return e;
    const uint32_t round = 140000000u / r->hal.clk_hz + 1u; /* 140 cycles: the scrubber goes around twice */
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
        "the SPI is faster than a fourteenth of the clock of the chip",
        "the rate is faster than half of the SPI, or too slow for the divider",
        "no RadLink-130 v5.4 answers",
        "the chip was reset and lost its settings",
        "the chip received something else",
        "the chip ran out of data in the middle of a frame",
        "bytes or frames that the chip had to drop",
        "a frame went out wrong, and the chip saw it",
        "the chip does not transmit",
        "the self-test failed",
    };
    return (unsigned)e < sizeof text / sizeof *text ? text[e] : "unknown";
}
