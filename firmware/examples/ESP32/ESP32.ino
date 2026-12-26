/* RadLink-130 with an ESP32, in the Arduino environment: one telemetry frame per second, and the health of the chip every ten.
 *
 * It compiles in each change of the repository. It has not run next to a chip, because there is no chip yet: against the circuit, the driver is tested in test/.
 * With the Verilog in an FPGA it is the same: the pins are 3.3 V, and the clock of the chip comes from the board.
 */
#include <SPI.h>
#include <radlink.h>

/* Any free pin will do, but some belong to the memory of the ESP32 itself, and they are not the same in each model */
#if CONFIG_IDF_TARGET_ESP32
const int SCK_PIN = 18, MISO_PIN = 19, MOSI_PIN = 23, CS_PIN = 5, TX_EN_PIN = 21, RST_N_PIN = 22;
#elif CONFIG_IDF_TARGET_ESP32S3
const int SCK_PIN = 12, MISO_PIN = 13, MOSI_PIN = 11, CS_PIN = 10, TX_EN_PIN = 9, RST_N_PIN = 8;
#else
#error "Write here six free pins of this model"
#endif

const uint32_t CLOCK_OF_THE_CHIP = 50000000; /* the oscillator at its clk pin */
const uint32_t SPI_CLOCK = 3500000;          /* at most a fourteenth of it */
const uint32_t RATE = 500000;                /* bits of data per second, at most half of the SPI */

static radlink_t radio;

/* ---- What the driver needs from the board ---- */
static void transfer(void *, const uint8_t *tx, uint8_t *rx, size_t n)
{
    digitalWrite(CS_PIN, LOW);
    SPI.transferBytes(tx, rx, n);
    digitalWrite(CS_PIN, HIGH);
}
static void wait_us(void *, uint32_t us) { delayMicroseconds(us); }
static void tx_enable(void *, bool on) { digitalWrite(TX_EN_PIN, on); }
static void reset(void *, bool on) { digitalWrite(RST_N_PIN, !on); }

static radlink_err_t start()
{
    radlink_hal_t hal = {};
    hal.transfer = transfer;
    hal.delay_us = wait_us;
    hal.tx_enable = tx_enable;
    hal.reset = reset;
    hal.clk_hz = CLOCK_OF_THE_CHIP;
    hal.sck_hz = SPI_CLOCK;
    radlink_err_t e = radlink_init(&radio, &hal, RATE);
    if (e != RADLINK_OK)
        return e;
    e = radlink_self_test(&radio);
    if (e != RADLINK_E_SELF_TEST)
        return e;
    Serial.println("RadLink-130: the self-test failed. It may have lost a part, and it still transmits"); /* a warning, not a reason to stay silent */
    return RADLINK_OK;
}

void setup()
{
    Serial.begin(115200);
    digitalWrite(CS_PIN, HIGH); /* before it is an output, so that the chip does not see a transaction that is not there */
    pinMode(CS_PIN, OUTPUT);
    digitalWrite(CS_PIN, HIGH); /* and after, because some versions of the Arduino core forget the first one */
    pinMode(TX_EN_PIN, OUTPUT);
    pinMode(RST_N_PIN, OUTPUT);
    SPI.begin(SCK_PIN, MISO_PIN, MOSI_PIN);
    SPI.beginTransaction(SPISettings(SPI_CLOCK, MSBFIRST, SPI_MODE0)); /* nothing else hangs from this SPI: spi_miso is never released */
}

void loop()
{
    static bool ready = false;
    static uint32_t count = 0;
    if (!ready) {
        radlink_err_t e = start();
        Serial.printf("RadLink-130: %s\n", radlink_text(e));
        ready = e == RADLINK_OK;
        delay(1000);
        return;
    }

    /* A frame of 32 bytes: a number, the time, and what the mission has to say. The receiver needs a fixed length to know where each frame ends */
    uint8_t frame[32] = {};
    const uint32_t now = millis();
    for (int i = 0; i < 4; i++) {
        frame[i] = count >> (24 - 8 * i);
        frame[4 + i] = now >> (24 - 8 * i);
    }
    count++;

    radlink_err_t e = radlink_send(&radio, frame, sizeof frame);
    if (e == RADLINK_E_SPI) /* the chip did not receive the same bytes: once more */
        e = radlink_send(&radio, frame, sizeof frame);
    if (e == RADLINK_OK)
        e = radlink_flush(&radio);
    if (e) {
        Serial.printf("frame %lu: %s\n", (unsigned long)count, radlink_text(e));
        ready = e != RADLINK_E_RESET && e != RADLINK_E_NO_CHIP && e != RADLINK_E_TIMEOUT;
    }

    if (count % 10 == 0) {
        radlink_health_t h;
        radlink_health(&radio, &h);
        Serial.printf("frames %lu, damaged %lu, hits %lu, words repaired %lu, words lost %lu%s\n", (unsigned long)h.frames, (unsigned long)h.damaged,
                      (unsigned long)h.hits, (unsigned long)h.repairs, (unsigned long)h.words, h.overflow ? ", and more hits than it can count" : "");
    }
    delay(1000);
}
