`default_nettype none

// RadLink-130 v4 - SoC Completo Endurecido con Autocuracion Activa
// (SPI v3 TMR + CRC-16 FECF TMR + FIFO ECC SECDED con Scrubber Activo y Control SH-TMR + TX CCSDS TMR + Telemetria SH-TMR)
// Mantiene el mismo pinout externo que v1/v2/v3.
module radlink_soc_v4_top #(
    parameter integer TMR = 1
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

    wire [7:0]  status_reg = {fifo_full, fifo_empty, (soc_seu_count != 8'd0), fifo_count};

    // Bloque 5 (v3): Interfaz SPI Esclavo TMR con soporte MBU + FECF CRC-16
    spi_slave_v3_tmr #(.TMR(TMR)) u_spi (
        .clk                 (clk),
        .rst_n               (rst_n),
        .spi_cs_n            (spi_cs_n),
        .spi_sck             (spi_sck),
        .spi_mosi            (spi_mosi),
        .spi_miso            (spi_miso),
        .status_in           (status_reg),
        .seu_count_in        (soc_seu_count),
        .mbu_count_in        (soc_mbu_count),
        .crc_in              (crc_val),
        .fifo_full           (fifo_full),
        .fifo_wr_en          (fifo_wr_en),
        .fifo_wr_frame_start (fifo_wr_fs),
        .fifo_wr_data        (fifo_wr_data),
        .crc_init            (crc_init),
        .crc_valid           (crc_valid),
        .seu_clear           (spi_seu_clear),
        .seu_detected        (seu_spi)
    );

    // Bloque 6 (v3): Generador CRC-16-CCITT (CCSDS 132.0-B FECF) con TMR
    crc16_ccitt_tmr #(.TMR(TMR)) u_crc (
        .clk          (clk),
        .rst_n        (rst_n),
        .init         (crc_init),
        .data_valid   (crc_valid),
        .data_in      (fifo_wr_data),
        .crc_out      (crc_val),
        .seu_detected (seu_crc)
    );

    // Bloque 4 (v4): FIFO 16x9 FWFT con ECC SECDED (14,9) + Scrubber Activo + Control Self-Healing TMR
    wire tx_pop = tx_en & (~fifo_empty) & tx_ready;

    frame_fifo_ecc_v4 #(.TMR(TMR)) u_fifo (
        .clk            (clk),
        .rst_n          (rst_n),
        .wr_en          (fifo_wr_en),
        .wr_frame_start (fifo_wr_fs),
        .wr_data        (fifo_wr_data),
        .rd_en          (tx_pop),
        .full           (fifo_full),
        .empty          (fifo_empty),
        .count          (fifo_count),
        .rd_frame_start (fifo_rd_fs),
        .rd_data        (fifo_rd_data),
        .seu_detected   (seu_fifo),
        .mbu_detected   (mbu_fifo),
        .scrub_fixed    (fifo_scrub_fixed)
    );

    // Bloques 1-3: Transmisor CCSDS 131.0-B (ASM -> Scrambler -> Convolucional)
    radlink_top #(.TMR(TMR)) u_tx (
        .clk          (clk),
        .rst_n        (rst_n),
        .frame_start  (tx_pop & fifo_rd_fs),
        .valid_in     (tx_pop),
        .data_in      (fifo_rd_data),
        .seu_clear    (spi_seu_clear),
        .ready_out    (tx_ready),
        .tx_valid     (tx_valid),
        .tx_c1        (tx_c1),
        .tx_c2        (tx_c2),
        .seu_detected (seu_tx),
        .seu_count    ()
    );

    // Bloque 7 (v4): Telemetria de radiacion con Self-Healing TMR
    wire seu_raw = seu_spi | seu_fifo | fifo_scrub_fixed | seu_crc | seu_tx;

    telemetry_v4_tmr #(.TMR(TMR)) u_telem (
        .clk              (clk),
        .rst_n            (rst_n),
        .seu_clear        (spi_seu_clear),
        .seu_in           (seu_raw),
        .mbu_in           (mbu_fifo),
        .seu_count        (soc_seu_count),
        .mbu_count        (soc_mbu_count),
        .seu_detected_reg (seu_detected),
        .mbu_sticky       (mbu_detected)
    );

    assign tx_busy = (~fifo_empty) | (~tx_ready);
endmodule

`default_nettype wire