`default_nettype none

// RadLink-130 v5.1 - Majority of 3 bits
// On SKY130, pnr/maj3_map_v51.v replaces it with the maj3 cell of the library: half the area of loose gates, and a
// single node per voter. Simulation uses this description.
(* keep_hierarchy *)
module maj3_v51 (
    input  wire a,
    input  wire b,
    input  wire c,
    output wire y
);
    assign y = (a & b) | (b & c) | (a & c);
endmodule

// RadLink-130 v5.1 - Majority voter for a vector
// It goes INSIDE each u_lane_a/b/c: every lane votes on its own, and the voter is placed with its lane.
module tmr_maj_v51 #(
    parameter integer WIDTH = 1
) (
    input  wire [WIDTH-1:0] a,
    input  wire [WIDTH-1:0] b,
    input  wire [WIDTH-1:0] c,
    output wire [WIDTH-1:0] y
);
    genvar g;
    generate
        for (g = 0; g < WIDTH; g = g + 1) begin : gen_bit
            maj3_v51 u_maj (.a(a[g]), .b(b[g]), .c(c[g]), .y(y[g]));
        end
    endgenerate
endmodule

// RadLink-130 v5.1 - Comparator of the three lanes (diagnostics only)
// v5.0 had one per lane plus a central one. The result only feeds telemetry, so one copy is enough.
module tmr_cmp_v51 #(
    parameter integer WIDTH = 1
) (
    input  wire [WIDTH-1:0] a,
    input  wire [WIDTH-1:0] b,
    input  wire [WIDTH-1:0] c,
    output wire             err
);
    assign err = |((a ^ b) | (b ^ c));
endmodule

`default_nettype wire
