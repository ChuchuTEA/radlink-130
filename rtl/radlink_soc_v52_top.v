`default_nettype none

// RadLink-130 v5.2 - Transmisor de telemetria CCSDS: tres ramas completas, memoria con ECC y voto en los pines
// Mismos pines que v1 a v5.1. Comandos SPI 0x01 a 0x10 sin cambios, un ciclo mas tarde; suma 0x11.
module radlink_soc_v52_top #(
    parameter integer TMR     = 1,
    parameter [7:0]   CHIP_ID = 8'h52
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
    wire [256:0] st_a, st_b, st_c;
    wire [4:0]   s2_a, s2_b, s2_c;
    wire [2:0]   dis;
    wire [12:0]  q_a, q_b, q_c;
    wire [13:0]  d_a, d_b, d_c, rd_code, sc_code;
    wire [6:0]   pad_a, pad_b, pad_c;
    wire [2:0]   tx_pins = {tx_valid, tx_c1, tx_c2};

    (* keep_hierarchy *)
    radlink_lane_v52 #(.CHIP_ID(CHIP_ID)) u_lane_a (
        .clk(clk), .pins(pins), .bist_here(1'b0),
        .s2_a(s2_a), .s2_b(s2_b), .s2_c(s2_c), .s2_out(s2_a),
        .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a), .dis(dis), .dis_out(dis[0]),
        .rd_code(rd_code), .sc_code(sc_code), .mem_q(q_a), .mem_d(d_a), .tx_pins(tx_pins), .pad_out(pad_a)
    );

    generate
        if (TMR == 1) begin : gen_tmr
            (* keep_hierarchy *)
            radlink_lane_v52 #(.CHIP_ID(CHIP_ID)) u_lane_b (
                .clk(clk), .pins(pins), .bist_here(1'b1),
                .s2_a(s2_a), .s2_b(s2_b), .s2_c(s2_c), .s2_out(s2_b),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b), .dis(dis), .dis_out(dis[1]),
                .rd_code(rd_code), .sc_code(sc_code), .mem_q(q_b), .mem_d(d_b), .tx_pins(tx_pins), .pad_out(pad_b)
            );
            (* keep_hierarchy *)
            radlink_lane_v52 #(.CHIP_ID(CHIP_ID)) u_lane_c (
                .clk(clk), .pins(pins), .bist_here(1'b0),
                .s2_a(s2_a), .s2_b(s2_b), .s2_c(s2_c), .s2_out(s2_c),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c), .dis(dis), .dis_out(dis[2]),
                .rd_code(rd_code), .sc_code(sc_code), .mem_q(q_c), .mem_d(d_c), .tx_pins(tx_pins), .pad_out(pad_c)
            );
        end else begin : gen_single
            assign {s2_b, st_b, q_b, d_b, pad_b} = {s2_a, st_a, q_a, d_a, pad_a};
            assign {s2_c, st_c, q_c, d_c, pad_c} = {s2_a, st_a, q_a, d_a, pad_a};
            assign dis[2:1] = 2'b00;
        end
    endgenerate

    ecc_mem_v52 #(.TMR(TMR)) u_mem (
        .clk(clk), .q_a(q_a), .q_b(q_b), .q_c(q_c), .d_a(d_a), .d_b(d_b), .d_c(d_c),
        .rd_code(rd_code), .sc_code(sc_code)
    );

    tmr_maj_v51 #(.WIDTH(7)) u_pad_vote (
        .a(pad_a), .b(pad_b), .c(pad_c),
        .y({spi_miso, tx_valid, tx_c1, tx_c2, tx_busy, seu_detected, mbu_detected})
    );
endmodule

`default_nettype wire
