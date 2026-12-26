/* RadLink-130 with an STM32H743, with the HAL of ST and without an operating system: a NUCLEO-H743ZI2 board, and SPI1 in its Arduino connector.
 *
 *     PA5 spi_sck (D13)     PA6 spi_miso (D12)     PB5 spi_mosi (D11)     PD14 spi_cs_n (D10)
 *     PD15 tx_en (D9)       PF3 rst_n (D8)
 *
 * The frames go in with radlink_begin and radlink_poll, so the main loop never waits for the chip. The LEDs say how it goes: the green one changes with each frame that
 * went in, the yellow one is on if the chip has counted hits or its self-test failed, and the red one if there was an error.
 * It compiles in each change of the repository. It has not run next to a chip, because there is no chip yet: against the circuit, the driver is tested in test/.
 */
#include <string.h>

#include "radlink.h"
#include "stm32h7xx_hal.h"

#define CLOCK_OF_THE_CHIP 50000000u /* the oscillator at its clk pin */
#define SPI_CLOCK         2000000u  /* 64 MHz / 32: at most a fourteenth of the clock of the chip */
#define RATE              500000u   /* bits of data per second, at most half of the SPI */

static SPI_HandleTypeDef spi;
static radlink_t         radio;

/* ---- What the driver needs from the board ---- */
static void transfer(void *ctx, const uint8_t *tx, uint8_t *rx, size_t n)
{
    (void)ctx;
    HAL_GPIO_WritePin(GPIOD, GPIO_PIN_14, GPIO_PIN_RESET);
    if (HAL_SPI_TransmitReceive(&spi, (uint8_t *)tx, rx, (uint16_t)n, 10) != HAL_OK)
        memset(rx, 0, n); /* the driver notices by itself that the answer is not right */
    HAL_GPIO_WritePin(GPIOD, GPIO_PIN_14, GPIO_PIN_SET);
}

static void delay_us(void *ctx, uint32_t us)
{
    (void)ctx;
    const uint32_t from = DWT->CYCCNT, cycles = us * (SystemCoreClock / 1000000u);
    while (DWT->CYCCNT - from < cycles) {
    }
}

static void tx_enable(void *ctx, bool on)
{
    (void)ctx;
    HAL_GPIO_WritePin(GPIOD, GPIO_PIN_15, on ? GPIO_PIN_SET : GPIO_PIN_RESET);
}

static void reset(void *ctx, bool on)
{
    (void)ctx;
    HAL_GPIO_WritePin(GPIOF, GPIO_PIN_3, on ? GPIO_PIN_RESET : GPIO_PIN_SET);
}

/* ---- The board ---- */
void SysTick_Handler(void)
{
    HAL_IncTick();
}

static void output(GPIO_TypeDef *port, uint32_t pins, GPIO_PinState at_first)
{
    GPIO_InitTypeDef g = {.Pin = pins, .Mode = GPIO_MODE_OUTPUT_PP, .Pull = GPIO_NOPULL, .Speed = GPIO_SPEED_FREQ_MEDIUM};
    HAL_GPIO_WritePin(port, (uint16_t)pins, at_first); /* before it is an output */
    HAL_GPIO_Init(port, &g);
}

static void board_init(void)
{
    HAL_Init(); /* the core stays at the 64 MHz of the internal oscillator */
    __HAL_RCC_GPIOA_CLK_ENABLE();
    __HAL_RCC_GPIOB_CLK_ENABLE();
    __HAL_RCC_GPIOD_CLK_ENABLE();
    __HAL_RCC_GPIOE_CLK_ENABLE();
    __HAL_RCC_GPIOF_CLK_ENABLE();

    output(GPIOD, GPIO_PIN_14, GPIO_PIN_SET);                                         /* spi_cs_n */
    output(GPIOD, GPIO_PIN_15, GPIO_PIN_RESET);                                       /* tx_en */
    output(GPIOF, GPIO_PIN_3, GPIO_PIN_RESET);                                        /* rst_n */
    output(GPIOB, GPIO_PIN_0 | GPIO_PIN_14, GPIO_PIN_RESET);                          /* green and red */
    output(GPIOE, GPIO_PIN_1, GPIO_PIN_RESET);                                        /* yellow */

    /* After the reset, the SPI waits for a PLL that nobody turned on: it takes the internal oscillator instead */
    RCC_PeriphCLKInitTypeDef c = {0};
    c.PeriphClockSelection = RCC_PERIPHCLK_SPI123 | RCC_PERIPHCLK_CKPER;
    c.CkperClockSelection = RCC_CLKPSOURCE_HSI;
    c.Spi123ClockSelection = RCC_SPI123CLKSOURCE_CLKP;
    HAL_RCCEx_PeriphCLKConfig(&c);
    __HAL_RCC_SPI1_CLK_ENABLE();
    GPIO_InitTypeDef g = {.Pin = GPIO_PIN_5 | GPIO_PIN_6, .Mode = GPIO_MODE_AF_PP, .Pull = GPIO_NOPULL, .Speed = GPIO_SPEED_FREQ_MEDIUM, .Alternate = GPIO_AF5_SPI1};
    HAL_GPIO_Init(GPIOA, &g);
    g.Pin = GPIO_PIN_5;
    HAL_GPIO_Init(GPIOB, &g);

    spi.Instance = SPI1;
    spi.Init.Mode = SPI_MODE_MASTER;
    spi.Init.Direction = SPI_DIRECTION_2LINES;
    spi.Init.DataSize = SPI_DATASIZE_8BIT;
    spi.Init.CLKPolarity = SPI_POLARITY_LOW; /* mode 0 */
    spi.Init.CLKPhase = SPI_PHASE_1EDGE;
    spi.Init.NSS = SPI_NSS_SOFT;
    spi.Init.BaudRatePrescaler = SPI_BAUDRATEPRESCALER_32;
    spi.Init.FirstBit = SPI_FIRSTBIT_MSB;
    spi.Init.TIMode = SPI_TIMODE_DISABLE;
    spi.Init.CRCCalculation = SPI_CRCCALCULATION_DISABLE;
    spi.Init.NSSPMode = SPI_NSS_PULSE_DISABLE;
    spi.Init.FifoThreshold = SPI_FIFO_THRESHOLD_01DATA;
    spi.Init.MasterKeepIOState = SPI_MASTER_KEEP_IO_STATE_ENABLE; /* SCK stays low between transactions */
    HAL_SPI_Init(&spi);

    CoreDebug->DEMCR |= CoreDebug_DEMCR_TRCENA_Msk; /* the counter of cycles, for delay_us */
    DWT->LAR = 0xC5ACCE55;
    DWT->CYCCNT = 0;
    DWT->CTRL |= DWT_CTRL_CYCCNTENA_Msk;
}

static radlink_err_t start(void)
{
    const radlink_hal_t hal = {.transfer = transfer, .delay_us = delay_us, .tx_enable = tx_enable, .reset = reset, .clk_hz = CLOCK_OF_THE_CHIP, .sck_hz = SPI_CLOCK};
    const radlink_err_t e = radlink_init(&radio, &hal, RATE);
    return e != RADLINK_OK ? e : radlink_self_test(&radio);
}

int main(void)
{
    static uint8_t frame[64]; /* it has to stay in its place while the frame goes in */
    uint32_t       count = 0, next_frame = 0, next_look = 0, since = 0;
    bool           ready = false, loading = false, limping = false;
    board_init();
    for (;;) {
        const uint32_t now = HAL_GetTick();
        radlink_err_t  e = RADLINK_OK;
        if (!ready) {
            e = start();
            limping = e == RADLINK_E_SELF_TEST; /* it may have lost a part. That is a warning, not a reason to stay silent: it still transmits */
            e = limping ? RADLINK_OK : e;
            ready = e == RADLINK_OK;
            loading = false;
        } else if (loading) {
            e = radlink_poll(&radio); /* less than 200 microseconds */
            loading = e == RADLINK_BUSY;
            if (e == RADLINK_OK)
                HAL_GPIO_TogglePin(GPIOB, GPIO_PIN_0);
            if (loading && now - since > 10u) /* the driver has no clock. This frame should take less than two milliseconds */
                e = RADLINK_E_TIMEOUT;
        } else if ((int32_t)(now - next_frame) >= 0) { /* ten frames per second */
            next_frame = now + 100u;
            memcpy(frame, &count, sizeof count);
            memcpy(frame + sizeof count, &now, sizeof now);
            count++;
            e = radlink_begin(&radio, frame, sizeof frame);
            loading = e == RADLINK_OK;
            since = now;
        } else if ((int32_t)(now - next_look) >= 0) {
            radlink_health_t h;
            next_look = now + 1000u;
            e = radlink_health(&radio, &h);
            HAL_GPIO_WritePin(GPIOE, GPIO_PIN_1, h.hits || limping ? GPIO_PIN_SET : GPIO_PIN_RESET);
        }
        if (e != RADLINK_OK && e != RADLINK_BUSY) {
            HAL_GPIO_WritePin(GPIOB, GPIO_PIN_14, GPIO_PIN_SET);
            if (e == RADLINK_E_RESET || e == RADLINK_E_NO_CHIP || e == RADLINK_E_TIMEOUT)
                ready = false;
        }
        /* The rest of the program goes here, but while a frame goes in it cannot take more than 64 microseconds: what four bytes take to go out at this rate */
    }
}
