`default_nettype none

// RadLink-130 v5.0 - Votador mayoritario vectorial local por dominio
// Instanciado DENTRO de cada rama u_lane_a/b/c para eliminar SPOF y heredar su region anti-MBU.
module tmr_voter_v5 #(
    parameter integer WIDTH = 1
) (
    input  wire [WIDTH-1:0] a,
    input  wire [WIDTH-1:0] b,
    input  wire [WIDTH-1:0] c,
    output wire [WIDTH-1:0] y,
    output wire             seu_err
);
    wire [WIDTH-1:0] bit_err;
    genvar g;

    generate
        for (g = 0; g < WIDTH; g = g + 1) begin : gen_bit
            tmr_voter u_v (
                .a       (a[g]),
                .b       (b[g]),
                .c       (c[g]),
                .y       (y[g]),
                .seu_err (bit_err[g])
            );
        end
    endgenerate

    assign seu_err = |bit_err;
endmodule

`default_nettype wire
