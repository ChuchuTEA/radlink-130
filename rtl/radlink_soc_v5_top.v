`default_nettype none

// RadLink-130 v5.0 - SoC Completo Endurecido (Full SH-TMR + Votadores Locales + Scrubber Inteligente Pipelined + BIST)
// Mantiene exactamente el mismo pinout externo que v1/v2/v3/v4 y agrega comandos SPI 0x0B-0x0D (CHIP_ID = 8'h50).
module radlink_soc_v5_top #(
    parameter integer TMR     = 1,
    parameter [7:0]   CHIP_ID = 8'h50
) (
    input  wire clk,
    input  wire rst_n,
    input  wire tx_en,
    input  wire spi_cs_n,
    input  wire spi_sck,
    input  wire spi_mosi,
    output wire spi_miso,
    output wire tx_valid,
    output wire tx_c1,
    output wire tx_c2,
    output wire tx_busy,
    output wire seu_detected,
    output wire mbu_detected
);
    wire        fifo_wr_en;
    wire        fifo_wr_fs;
    wire [7:0]  fifo_wr_data;
    wire        crc_init;
    wire        crc_valid;
    wire        spi_seu_clear;
    wire        bist_inj_ecc;
    wire        bist_inj_tmr;
    wire        seu_spi;

    wire [15:0] crc_val;
    wire        seu_crc;

    wire        fifo_full;
    wire        fifo_empty;
    wire [4:0]  fifo_count;
    wire        fifo_rd_fs;
    wire [7:0]  fifo_rd_data;
    wire        seu_fifo;
    wire        mbu_fifo;
    wire        fifo_scrub_fixed;

    wire        tx_ready;
    wire        seu_tx;

    wire [7:0]  soc_seu_count;
    wire [7:0]  soc_mbu_count;
    wire [7:0]  soc_scrub_count;

    wire [7:0]  status_reg = {fifo_full, fifo_empty, (soc_seu_count != 8'd0), fifo_count};

    // Bloque 5 (v5): SPI Esclavo SH-TMR con votadores locales + comandos 0x0B-0x0D
    spi_slave_v5_tmr #(
        .TMR     (TMR),
        .CHIP_ID (CHIP_ID)
    ) u_spi (
        .clk                 (clk),
        .rst_n               (rst_n),
        .spi_cs_n            (spi_cs_n),
        .spi_sck             (spi_sck),
        .spi_mosi            (spi_mosi),
        .spi_miso            (spi_miso),
        .status_in           (status_reg),
        .seu_count_in        (soc_seu_count),
        .mbu_count_in        (soc_mbu_count),
        .scrub_count_in      (soc_scrub_count),
        .crc_in              (crc_val),
        .fifo_full           (fifo_full),
        .fifo_wr_en          (fifo_wr_en),
        .fifo_wr_frame_start (fifo_wr_fs),
        .fifo_wr_data        (fifo_wr_data),
        .crc_init            (crc_init),
        .crc_valid           (crc_valid),
        .seu_clear           (spi_seu_clear),
        .bist_inj_ecc        (bist_inj_ecc),
        .bist_inj_tmr        (bist_inj_tmr),
        .seu_detected        (seu_spi)
    );

    // Bloque 6 (v5): Generador CRC-16-CCITT (CCSDS 132.0-B FECF) en SH-TMR con votadores locales
    crc16_ccitt_v5_tmr #(.TMR(TMR)) u_crc (
        .clk          (clk),
        .rst_n        (rst_n),
        .init         (crc_init),
        .data_valid   (crc_valid),
        .data_in      (fifo_wr_data),
        .crc_out      (crc_val),
        .seu_detected (seu_crc)
    );

    // Bloque 4 (v5): FIFO 16x9 con ECC SECDED directo + Scrubber inteligente S1/S2 + Prefetch SH-TMR + BIST
    wire tx_pop = tx_en & (~fifo_empty) & tx_ready;

    frame_fifo_ecc_v5 #(.TMR(TMR)) u_fifo (
        .clk            (clk),
        .rst_n          (rst_n),
        .wr_en          (fifo_wr_en),
        .wr_frame_start (fifo_wr_fs),
        .wr_data        (fifo_wr_data),
        .rd_en          (tx_pop),
        .bist_inj_ecc   (bist_inj_ecc),
        .bist_inj_tmr   (bist_inj_tmr),
        .full           (fifo_full),
        .empty          (fifo_empty),
        .count          (fifo_count),
        .rd_frame_start (fifo_rd_fs),
        .rd_data        (fifo_rd_data),
        .seu_detected   (seu_fifo),
        .mbu_detected   (mbu_fifo),
        .scrub_fixed    (fifo_scrub_fixed)
    );

    // Bloques 1-3 (v5): Cadena TX CCSDS 131.0-B en Full SH-TMR (sin seu_count huerfano)
    radlink_top_v5 #(.TMR(TMR)) u_tx (
        .clk          (clk),
        .rst_n        (rst_n),
        .frame_start  (tx_pop & fifo_rd_fs),
        .valid_in     (tx_pop),
        .data_in      (fifo_rd_data),
        .ready_out    (tx_ready),
        .tx_valid     (tx_valid),
        .tx_c1        (tx_c1),
        .tx_c2        (tx_c2),
        .seu_detected (seu_tx)
    );

    // Bloque 7 (v5): Telemetria SH-TMR con etapa de entrada pipelineada dentro de u_lane_a/b/c
    wire seu_raw = seu_spi | seu_fifo | seu_crc | seu_tx;

    telemetry_v5_tmr #(.TMR(TMR)) u_telem (
        .clk              (clk),
        .rst_n            (rst_n),
        .seu_clear        (spi_seu_clear),
        .seu_in           (seu_raw),
        .scrub_in         (fifo_scrub_fixed),
        .mbu_in           (mbu_fifo),
        .seu_count        (soc_seu_count),
        .mbu_count        (soc_mbu_count),
        .scrub_count      (soc_scrub_count),
        .seu_detected_reg (seu_detected),
        .mbu_sticky       (mbu_detected)
    );

    assign tx_busy = (fifo_count != 5'd0) | (~tx_ready);
endmodule

`default_nettype wire
