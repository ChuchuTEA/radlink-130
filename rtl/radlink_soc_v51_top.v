`default_nettype none

// RadLink-130 v5.1 - SoC transmisor de telemetria CCSDS con TMR y ECC
// Mismos pines que v1-v5.0. Comandos SPI 0x01-0x0D sin cambios; suma 0x0E, 0x0F y 0x10.
module radlink_soc_v51_top #(
    parameter integer TMR     = 1,
    parameter [7:0]   CHIP_ID = 8'h51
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
    wire        rst_a, rst_b, rst_c, tx_en_s;

    wire        fifo_wr_en, fifo_wr_fs;
    wire [7:0]  fifo_wr_data;
    wire        crc_init, crc_valid, clear, bist_inj_ecc, bist_inj_tmr;
    wire [7:0]  bit_div;
    wire [15:0] crc_val;

    wire        fifo_full, fifo_empty, fifo_rd_fs;
    wire [4:0]  fifo_count;
    wire [7:0]  fifo_rd_data;
    wire        mbu_fifo, mbu_seen, scrub_fixed;

    wire        tx_ready, tx_active, underrun;
    wire        seu_spi, seu_crc, seu_fifo, seu_tx, seu_telem;
    wire [7:0]  seu_count, mbu_count, scrub_count;

    io_sync_v51 #(.TMR(TMR)) u_sync (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en),
        .rst_n_a(rst_a), .rst_n_b(rst_b), .rst_n_c(rst_c), .tx_en_sync(tx_en_s)
    );

    wire [7:0] status_reg = {fifo_full, fifo_empty, (seu_count != 8'd0), fifo_count};

    spi_slave_v51_tmr #(.TMR(TMR), .CHIP_ID(CHIP_ID)) u_spi (
        .clk(clk), .rst_n_a(rst_a), .rst_n_b(rst_b), .rst_n_c(rst_c),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(spi_miso),
        .status_in(status_reg), .seu_count_in(seu_count), .mbu_count_in(mbu_count),
        .scrub_count_in(scrub_count), .crc_in(crc_val), .fifo_full(fifo_full),
        .underrun_in(underrun),
        .fifo_wr_en(fifo_wr_en), .fifo_wr_frame_start(fifo_wr_fs), .fifo_wr_data(fifo_wr_data),
        .crc_init(crc_init), .crc_valid(crc_valid), .seu_clear(clear),
        .bist_inj_ecc(bist_inj_ecc), .bist_inj_tmr(bist_inj_tmr),
        .bit_div(bit_div), .seu_detected(seu_spi)
    );

    crc16_ccitt_v51_tmr #(.TMR(TMR)) u_crc (
        .clk(clk), .rst_n_a(rst_a), .rst_n_b(rst_b), .rst_n_c(rst_c),
        .init(crc_init), .data_valid(crc_valid), .data_in(fifo_wr_data),
        .crc_out(crc_val), .seu_detected(seu_crc)
    );

    wire tx_pop = tx_en_s & ~fifo_empty & tx_ready;

    frame_fifo_ecc_v51 #(.TMR(TMR)) u_fifo (
        .clk(clk), .rst_n_a(rst_a), .rst_n_b(rst_b), .rst_n_c(rst_c),
        .wr_en(fifo_wr_en), .wr_frame_start(fifo_wr_fs), .wr_data(fifo_wr_data),
        .rd_en(tx_pop), .bist_inj_ecc(bist_inj_ecc), .bist_inj_tmr(bist_inj_tmr),
        .full(fifo_full), .empty(fifo_empty), .count(fifo_count),
        .rd_frame_start(fifo_rd_fs), .rd_data(fifo_rd_data),
        .seu_detected(seu_fifo), .mbu_detected(mbu_fifo), .mbu_seen(mbu_seen),
        .scrub_fixed(scrub_fixed)
    );

    radlink_top_v51 #(.TMR(TMR)) u_tx (
        .clk(clk), .rst_n_a(rst_a), .rst_n_b(rst_b), .rst_n_c(rst_c),
        .frame_start(tx_pop & fifo_rd_fs), .valid_in(tx_pop), .data_in(fifo_rd_data),
        .bit_div(bit_div), .ready_out(tx_ready), .busy(tx_active), .underrun(underrun),
        .tx_valid(tx_valid), .tx_c1(tx_c1), .tx_c2(tx_c2), .seu_detected(seu_tx)
    );

    telemetry_v51_tmr #(.TMR(TMR)) u_telem (
        .clk(clk), .rst_n_a(rst_a), .rst_n_b(rst_b), .rst_n_c(rst_c), .clear(clear),
        .seu_in(seu_spi | seu_crc | seu_fifo | seu_tx | seu_telem),
        .scrub_in(scrub_fixed), .mbu_in(mbu_fifo), .mbu_seen(mbu_seen),
        .seu_count(seu_count), .mbu_count(mbu_count), .scrub_count(scrub_count),
        .seu_detected_reg(seu_detected), .mbu_sticky(mbu_detected), .seu_self(seu_telem)
    );

    assign tx_busy = (fifo_count != 5'd0) | tx_active;
endmodule

`default_nettype wire
