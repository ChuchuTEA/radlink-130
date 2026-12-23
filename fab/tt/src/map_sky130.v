// Cells of SKY130 for the voter and for the clock input of each part. LibreLane reads it as SYNTH_EXTRA_MAPPING_FILE.
// The clock tool leaves alone the nets that already have buffers of its own list. So each part keeps its own buffer, one for each, and nobody
// adds a trunk shared by all of them, which would be a single point of failure.
module maj3_v51 (input wire a, input wire b, input wire c, output wire y);
    sky130_fd_sc_hd__maj3_2 _TECHMAP_REPLACE_ (.A(a), .B(b), .C(c), .X(y));
endmodule
module clk_root_v53 (input wire a, output wire y);
    sky130_fd_sc_hd__clkbuf_16 _TECHMAP_REPLACE_ (.A(a), .X(y));
endmodule
module clk_stop (input wire a, input wire stop, output wire y);
    sky130_fd_sc_hd__or2_2 _TECHMAP_REPLACE_ (.A(a), .B(stop), .X(y));
endmodule
