// The same for IHP sg13cmos5l. This library has no majority cell: Yosys builds the voter with ordinary gates, and tools/lanecheck.py checks
// on the finished netlist that no glitch can get through it.
module clk_root_v53 (input wire a, output wire y);
    sg13cmos5l_buf_8 _TECHMAP_REPLACE_ (.A(a), .X(y));
endmodule
module clk_stop (input wire a, input wire stop, output wire y);
    sg13cmos5l_or2_2 _TECHMAP_REPLACE_ (.A(a), .B(stop), .X(y));
endmodule
