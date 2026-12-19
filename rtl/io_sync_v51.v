`default_nettype none

// RadLink-130 v5.1 - Sincronizadores de rst_n y tx_en
// v5.0 usaba las dos entradas asincronicas directo en la logica. Si tx_en cambiaba junto al
// flanco de reloj, la FIFO podia entregar un byte que el framer no tomaba.
// El reset sale de un tercer registro por rama, que toma el voto de las segundas etapas: las tres ramas
// lo sueltan en el mismo ciclo, y un golpe en ese registro afecta a una sola.
(* keep_hierarchy *)
module io_sync_lane_v51 (
    input  wire clk,
    input  wire rst_n_in,
    input  wire tx_en_in,
    input  wire rs_a,
    input  wire rs_b,
    input  wire rs_c,
    output wire rs_out,
    output wire rst_n_out,
    output wire tx_en_out
);
    reg [1:0] rst_sync;
    reg [1:0] en_sync;
    reg       rst_q;
    wire      rst_v;

    tmr_maj_v51 #(.WIDTH(1)) u_rst_vote (.a(rs_a), .b(rs_b), .c(rs_c), .y(rst_v));

    always @(posedge clk) begin
        rst_sync <= {rst_sync[0], rst_n_in};
        en_sync  <= {en_sync[0], tx_en_in};
        rst_q    <= rst_v;
    end

    assign rs_out    = rst_sync[1];
    assign rst_n_out = rst_q;
    assign tx_en_out = en_sync[1];
endmodule

module io_sync_v51 #(
    parameter integer TMR = 1
) (
    input  wire clk,
    input  wire rst_n,
    input  wire tx_en,
    output wire rst_n_a,
    output wire rst_n_b,
    output wire rst_n_c,
    output wire tx_en_sync
);
    generate
        if (TMR == 1) begin : gen_tmr
            wire en_a, en_b, en_c;
            wire rs_a, rs_b, rs_c;

            (* keep_hierarchy *)
            io_sync_lane_v51 u_lane_a (
                .clk(clk), .rst_n_in(rst_n), .tx_en_in(tx_en),
                .rs_a(rs_a), .rs_b(rs_b), .rs_c(rs_c), .rs_out(rs_a),
                .rst_n_out(rst_n_a), .tx_en_out(en_a)
            );
            (* keep_hierarchy *)
            io_sync_lane_v51 u_lane_b (
                .clk(clk), .rst_n_in(rst_n), .tx_en_in(tx_en),
                .rs_a(rs_a), .rs_b(rs_b), .rs_c(rs_c), .rs_out(rs_b),
                .rst_n_out(rst_n_b), .tx_en_out(en_b)
            );
            (* keep_hierarchy *)
            io_sync_lane_v51 u_lane_c (
                .clk(clk), .rst_n_in(rst_n), .tx_en_in(tx_en),
                .rs_a(rs_a), .rs_b(rs_b), .rs_c(rs_c), .rs_out(rs_c),
                .rst_n_out(rst_n_c), .tx_en_out(en_c)
            );

            tmr_maj_v51 #(.WIDTH(1)) u_out_vote (
                .a(en_a), .b(en_b), .c(en_c), .y(tx_en_sync)
            );
        end else begin : gen_single
            wire rs_s;
            io_sync_lane_v51 u_single (
                .clk(clk), .rst_n_in(rst_n), .tx_en_in(tx_en),
                .rs_a(rs_s), .rs_b(rs_s), .rs_c(rs_s), .rs_out(rs_s),
                .rst_n_out(rst_n_a), .tx_en_out(tx_en_sync)
            );
            assign rst_n_b = rst_n_a;
            assign rst_n_c = rst_n_a;
        end
    endgenerate
endmodule

`default_nettype wire
