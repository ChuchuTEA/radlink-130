`default_nettype none

// RadLink-130 v5.1 - Sincronizadores de rst_n y tx_en
// v5.0 usaba las dos entradas asincronicas directo en la logica. Si tx_en cambiaba junto al
// flanco de reloj, la FIFO podia entregar un byte que el framer no tomaba.
// Cada rama tiene su propio reset sincronizado: un golpe en un reset afecta a una sola rama.
(* keep_hierarchy *)
module io_sync_lane_v51 (
    input  wire clk,
    input  wire rst_n_in,
    input  wire tx_en_in,
    output wire rst_n_out,
    output wire tx_en_out
);
    reg [1:0] rst_sync;
    reg [1:0] en_sync;

    always @(posedge clk) begin
        rst_sync <= {rst_sync[0], rst_n_in};
        en_sync  <= {en_sync[0], tx_en_in};
    end

    assign rst_n_out = rst_sync[1];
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

            (* keep_hierarchy *)
            io_sync_lane_v51 u_lane_a (
                .clk(clk), .rst_n_in(rst_n), .tx_en_in(tx_en),
                .rst_n_out(rst_n_a), .tx_en_out(en_a)
            );
            (* keep_hierarchy *)
            io_sync_lane_v51 u_lane_b (
                .clk(clk), .rst_n_in(rst_n), .tx_en_in(tx_en),
                .rst_n_out(rst_n_b), .tx_en_out(en_b)
            );
            (* keep_hierarchy *)
            io_sync_lane_v51 u_lane_c (
                .clk(clk), .rst_n_in(rst_n), .tx_en_in(tx_en),
                .rst_n_out(rst_n_c), .tx_en_out(en_c)
            );

            tmr_maj_v51 #(.WIDTH(1)) u_out_vote (
                .a(en_a), .b(en_b), .c(en_c), .y(tx_en_sync)
            );
        end else begin : gen_single
            io_sync_lane_v51 u_single (
                .clk(clk), .rst_n_in(rst_n), .tx_en_in(tx_en),
                .rst_n_out(rst_n_a), .tx_en_out(tx_en_sync)
            );
            assign rst_n_b = rst_n_a;
            assign rst_n_c = rst_n_a;
        end
    endgenerate
endmodule

`default_nettype wire
