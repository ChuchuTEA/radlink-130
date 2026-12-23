`default_nettype none

// RadLink-130 v5.3 - Clock input of one part of the chip
//
// Up to v5.2 there was a single clock tree. Twelve of its buffers fed registers of more than one lane, so one wrong
// edge there could change the three copies at once: three copies do not help if they share the clock.
// v5.3 is made of 20 parts: 3 lanes, 3 samplers and 14 memory columns. The clk pin goes by wire, with no cell in
// between, to one of these in each part, and each one starts the tree of its own part. Whatever happens inside a tree
// (an extra edge, a missing one, a stuck buffer) stays in that part.
// On SKY130, pnr/map_v53.v replaces it with a clock buffer of the library.
(* keep_hierarchy *)
module clk_root_v53 (
    input  wire a,
    output wire y
);
    assign y = a;
endmodule

`default_nettype wire
