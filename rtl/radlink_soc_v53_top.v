`default_nettype none

// RadLink-130 v5.3 - CCSDS telemetry transmitter made of 20 parts: 3 lanes, 3 samplers and 14 memory columns
//
// Each part has its own clock tree, which starts at the clk pin. Any one of them can fail completely, clock included,
// and the transmitted data does not change. Outside the parts there is only the final vote of the seven output pins.
// Same pins and SPI commands as v5.2, and the same output cycle by cycle. The SEU counter counts two cycles later, and an error in the
// memory is reported up to 48 cycles later, because the scrubber is slower.
module radlink_soc_v53_top #(
    parameter integer TMR     = 1,
    parameter [7:0]   CHIP_ID = 8'h53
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
    wire [4:0]   pins = {rst_n, tx_en, spi_cs_n, spi_sck, spi_mosi};
    wire [279:0] st_a, st_b, st_c;
    wire [4:0]   s1_a, s1_b, s1_c;
    wire [2:0]   dis, dis_q;
    wire [12:0]  q_a, q_b, q_c;
    wire [13:0]  we_a, we_b, we_c, d_a, d_b, d_c, rd_code, sc_code;
    wire [6:0]   pad_a, pad_b, pad_c;
    wire [2:0]   tx_pins = {tx_valid, tx_c1, tx_c2};

    (* keep_hierarchy *)
    sampler_v53 u_smp_a (.clk(clk), .pins(pins), .dis(dis[0]), .s1(s1_a), .dis_q(dis_q[0]));

    (* keep_hierarchy *)
    radlink_lane_v53 #(.CHIP_ID(CHIP_ID)) u_lane_a (
        .clk(clk), .bist_here(1'b0), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c),
        .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a), .dis_out(dis[0]), .dis_q(dis_q),
        .rd_code(rd_code), .sc_code(sc_code), .mem_q(q_a), .mem_we(we_a), .mem_d(d_a),
        .tx_pins(tx_pins), .pad_out(pad_a)
    );

    generate
        if (TMR == 1) begin : gen_tmr
            (* keep_hierarchy *)
            sampler_v53 u_smp_b (.clk(clk), .pins(pins), .dis(dis[1]), .s1(s1_b), .dis_q(dis_q[1]));
            (* keep_hierarchy *)
            sampler_v53 u_smp_c (.clk(clk), .pins(pins), .dis(dis[2]), .s1(s1_c), .dis_q(dis_q[2]));
            (* keep_hierarchy *)
            radlink_lane_v53 #(.CHIP_ID(CHIP_ID)) u_lane_b (
                .clk(clk), .bist_here(1'b1), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b), .dis_out(dis[1]), .dis_q(dis_q),
                .rd_code(rd_code), .sc_code(sc_code), .mem_q(q_b), .mem_we(we_b), .mem_d(d_b),
                .tx_pins(tx_pins), .pad_out(pad_b)
            );
            (* keep_hierarchy *)
            radlink_lane_v53 #(.CHIP_ID(CHIP_ID)) u_lane_c (
                .clk(clk), .bist_here(1'b0), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c), .dis_out(dis[2]), .dis_q(dis_q),
                .rd_code(rd_code), .sc_code(sc_code), .mem_q(q_c), .mem_we(we_c), .mem_d(d_c),
                .tx_pins(tx_pins), .pad_out(pad_c)
            );
        end else begin : gen_single
            assign {s1_b, st_b, q_b, we_b, d_b, pad_b} = {s1_a, st_a, q_a, we_a, d_a, pad_a};
            assign {s1_c, st_c, q_c, we_c, d_c, pad_c} = {s1_a, st_a, q_a, we_a, d_a, pad_a};
            assign {dis[2:1], dis_q[2:1]} = 4'd0;
        end
    endgenerate

    ecc_mem_v53 #(.TMR(TMR)) u_mem (
        .clk(clk), .q_a(q_a), .q_b(q_b), .q_c(q_c), .we_a(we_a), .we_b(we_b), .we_c(we_c),
        .d_a(d_a), .d_b(d_b), .d_c(d_c), .rd_code(rd_code), .sc_code(sc_code)
    );

    tmr_maj_v51 #(.WIDTH(7)) u_pad_vote (
        .a(pad_a), .b(pad_b), .c(pad_c),
        .y({spi_miso, tx_valid, tx_c1, tx_c2, tx_busy, seu_detected, mbu_detected})
    );
endmodule

`default_nettype wire
