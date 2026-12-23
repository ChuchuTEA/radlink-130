// v5.3: the voter and the clock input of each part, on cells of sky130_fd_sc_hd (SYNTH_EXTRA_MAPPING_FILE)
module maj3_v51 (
    input  wire a,
    input  wire b,
    input  wire c,
    output wire y
);
    sky130_fd_sc_hd__maj3_2 _TECHMAP_REPLACE_ (.A(a), .B(b), .C(c), .X(y));
endmodule

module clk_root_v53 (
    input  wire a,
    output wire y
);
    sky130_fd_sc_hd__clkbuf_4 _TECHMAP_REPLACE_ (.A(a), .X(y));
endmodule
