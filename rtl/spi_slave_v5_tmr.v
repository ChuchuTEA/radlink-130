`default_nettype none

// RadLink-130 v5.0 - Wrapper SPI Esclavo SH-TMR con votadores locales + comandos 0x0B-0x0D
module spi_slave_v5_tmr #(
    parameter integer TMR     = 1,
    parameter [7:0]   CHIP_ID = 8'h50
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
    input  wire [7:0]  scrub_count_in,
    input  wire [15:0] crc_in,
    input  wire        fifo_full,
    output wire        fifo_wr_en,
    output wire        fifo_wr_frame_start,
    output wire [7:0]  fifo_wr_data,
    output wire        crc_init,
    output wire        crc_valid,
    output wire        seu_clear,
    output wire        bist_inj_ecc,
    output wire        bist_inj_tmr,
    output wire        seu_detected
);
    generate
        if (TMR == 1) begin : gen_tmr
            wire [29:0] st_a, st_b, st_c;
            wire        miso_a, miso_b, miso_c;
            wire        we_a,   we_b,   we_c;
            wire        wfs_a,  wfs_b,  wfs_c;
            wire [7:0]  wd_a,   wd_b,   wd_c;
            wire        ci_a,   ci_b,   ci_c;
            wire        cv_a,   cv_b,   cv_c;
            wire        clr_a,  clr_b,  clr_c;
            wire        be_a,   be_b,   be_c;
            wire        bt_a,   bt_b,   bt_c;
            wire        ls_a,   ls_b,   ls_c;
            wire [15:0] bus_y;
            wire        out_seu;

            (* keep_hierarchy *)
            spi_slave_v5 #(.CHIP_ID(CHIP_ID)) u_lane_a (
                .clk(clk), .rst_n(rst_n),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_a),
                .status_in(status_in), .seu_count_in(seu_count_in),
                .mbu_count_in(mbu_count_in), .scrub_count_in(scrub_count_in),
                .crc_in(crc_in), .fifo_full(fifo_full),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a),
                .fifo_wr_en(we_a), .fifo_wr_frame_start(wfs_a), .fifo_wr_data(wd_a),
                .crc_init(ci_a), .crc_valid(cv_a), .seu_clear(clr_a),
                .bist_inj_ecc(be_a), .bist_inj_tmr(bt_a), .local_seu(ls_a)
            );

            (* keep_hierarchy *)
            spi_slave_v5 #(.CHIP_ID(CHIP_ID)) u_lane_b (
                .clk(clk), .rst_n(rst_n),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_b),
                .status_in(status_in), .seu_count_in(seu_count_in),
                .mbu_count_in(mbu_count_in), .scrub_count_in(scrub_count_in),
                .crc_in(crc_in), .fifo_full(fifo_full),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b),
                .fifo_wr_en(we_b), .fifo_wr_frame_start(wfs_b), .fifo_wr_data(wd_b),
                .crc_init(ci_b), .crc_valid(cv_b), .seu_clear(clr_b),
                .bist_inj_ecc(be_b), .bist_inj_tmr(bt_b), .local_seu(ls_b)
            );

            (* keep_hierarchy *)
            spi_slave_v5 #(.CHIP_ID(CHIP_ID)) u_lane_c (
                .clk(clk), .rst_n(rst_n),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_c),
                .status_in(status_in), .seu_count_in(seu_count_in),
                .mbu_count_in(mbu_count_in), .scrub_count_in(scrub_count_in),
                .crc_in(crc_in), .fifo_full(fifo_full),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c),
                .fifo_wr_en(we_c), .fifo_wr_frame_start(wfs_c), .fifo_wr_data(wd_c),
                .crc_init(ci_c), .crc_valid(cv_c), .seu_clear(clr_c),
                .bist_inj_ecc(be_c), .bist_inj_tmr(bt_c), .local_seu(ls_c)
            );

            tmr_voter_v5 #(.WIDTH(16)) u_out_vote (
                .a({miso_a, we_a, wfs_a, wd_a, ci_a, cv_a, clr_a, be_a, bt_a}),
                .b({miso_b, we_b, wfs_b, wd_b, ci_b, cv_b, clr_b, be_b, bt_b}),
                .c({miso_c, we_c, wfs_c, wd_c, ci_c, cv_c, clr_c, be_c, bt_c}),
                .y(bus_y),
                .seu_err(out_seu)
            );

            assign {spi_miso, fifo_wr_en, fifo_wr_frame_start, fifo_wr_data,
                    crc_init, crc_valid, seu_clear, bist_inj_ecc, bist_inj_tmr} = bus_y;
            assign seu_detected = ls_a | ls_b | ls_c | out_seu;
        end else begin : gen_single
            wire [29:0] st_s;
            wire        ls_unused;

            spi_slave_v5 #(.CHIP_ID(CHIP_ID)) u_single (
                .clk(clk), .rst_n(rst_n),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(spi_miso),
                .status_in(status_in), .seu_count_in(seu_count_in),
                .mbu_count_in(mbu_count_in), .scrub_count_in(scrub_count_in),
                .crc_in(crc_in), .fifo_full(fifo_full),
                .st_a(st_s), .st_b(st_s), .st_c(st_s), .st_out(st_s),
                .fifo_wr_en(fifo_wr_en), .fifo_wr_frame_start(fifo_wr_frame_start),
                .fifo_wr_data(fifo_wr_data), .crc_init(crc_init), .crc_valid(crc_valid),
                .seu_clear(seu_clear), .bist_inj_ecc(bist_inj_ecc), .bist_inj_tmr(bist_inj_tmr),
                .local_seu(ls_unused)
            );

            assign seu_detected = 1'b0;
        end
    endgenerate
endmodule

`default_nettype wire
