`default_nettype none

// RadLink-130 v3 - SPI Esclavo v3 con interruptor TMR (14 votadores)
module spi_slave_v3_tmr #(
    parameter integer TMR     = 1,
    parameter [7:0]   CHIP_ID = 8'h30
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        spi_cs_n,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    input  wire [7:0]  status_in,
    input  wire [7:0]  seu_count_in,
    input  wire [7:0]  mbu_count_in,
    input  wire [15:0] crc_in,
    input  wire        fifo_full,
    output wire        fifo_wr_en,
    output wire        fifo_wr_frame_start,
    output wire [7:0]  fifo_wr_data,
    output wire        crc_init,
    output wire        crc_valid,
    output wire        seu_clear,
    output wire        seu_detected
);
    genvar g;

    generate
        if (TMR == 1) begin : gen_tmr
            wire       miso_a, miso_b, miso_c;
            wire       we_a,   we_b,   we_c;
            wire       wfs_a,  wfs_b,  wfs_c;
            wire [7:0] wd_a,   wd_b,   wd_c;
            wire       ci_a,   ci_b,   ci_c;
            wire       cv_a,   cv_b,   cv_c;
            wire       clr_a,  clr_b,  clr_c;

            (* keep_hierarchy *)
            spi_slave_v3 #(.CHIP_ID(CHIP_ID)) u_lane_a (
                .clk(clk), .rst_n(rst_n),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_a),
                .status_in(status_in), .seu_count_in(seu_count_in), .mbu_count_in(mbu_count_in),
                .crc_in(crc_in), .fifo_full(fifo_full),
                .fifo_wr_en(we_a), .fifo_wr_frame_start(wfs_a), .fifo_wr_data(wd_a),
                .crc_init(ci_a), .crc_valid(cv_a), .seu_clear(clr_a)
            );

            (* keep_hierarchy *)
            spi_slave_v3 #(.CHIP_ID(CHIP_ID)) u_lane_b (
                .clk(clk), .rst_n(rst_n),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_b),
                .status_in(status_in), .seu_count_in(seu_count_in), .mbu_count_in(mbu_count_in),
                .crc_in(crc_in), .fifo_full(fifo_full),
                .fifo_wr_en(we_b), .fifo_wr_frame_start(wfs_b), .fifo_wr_data(wd_b),
                .crc_init(ci_b), .crc_valid(cv_b), .seu_clear(clr_b)
            );

            (* keep_hierarchy *)
            spi_slave_v3 #(.CHIP_ID(CHIP_ID)) u_lane_c (
                .clk(clk), .rst_n(rst_n),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_c),
                .status_in(status_in), .seu_count_in(seu_count_in), .mbu_count_in(mbu_count_in),
                .crc_in(crc_in), .fifo_full(fifo_full),
                .fifo_wr_en(we_c), .fifo_wr_frame_start(wfs_c), .fifo_wr_data(wd_c),
                .crc_init(ci_c), .crc_valid(cv_c), .seu_clear(clr_c)
            );

            wire [13:0] bus_a = {miso_a, we_a, wfs_a, wd_a, ci_a, cv_a, clr_a};
            wire [13:0] bus_b = {miso_b, we_b, wfs_b, wd_b, ci_b, cv_b, clr_b};
            wire [13:0] bus_c = {miso_c, we_c, wfs_c, wd_c, ci_c, cv_c, clr_c};
            wire [13:0] bus_y;
            wire [13:0] bus_seu;

            for (g = 0; g < 14; g = g + 1) begin : gen_vote
                tmr_voter u_vote (
                    .a       (bus_a[g]),
                    .b       (bus_b[g]),
                    .c       (bus_c[g]),
                    .y       (bus_y[g]),
                    .seu_err (bus_seu[g])
                );
            end

            assign {spi_miso, fifo_wr_en, fifo_wr_frame_start, fifo_wr_data,
                    crc_init, crc_valid, seu_clear} = bus_y;
            assign seu_detected = |bus_seu;
        end else begin : gen_single
            spi_slave_v3 #(.CHIP_ID(CHIP_ID)) u_single (
                .clk(clk), .rst_n(rst_n),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(spi_miso),
                .status_in(status_in), .seu_count_in(seu_count_in), .mbu_count_in(mbu_count_in),
                .crc_in(crc_in), .fifo_full(fifo_full),
                .fifo_wr_en(fifo_wr_en), .fifo_wr_frame_start(fifo_wr_frame_start),
                .fifo_wr_data(fifo_wr_data), .crc_init(crc_init), .crc_valid(crc_valid),
                .seu_clear(seu_clear)
            );

            assign seu_detected = 1'b0;
        end
    endgenerate
endmodule

`default_nettype wire