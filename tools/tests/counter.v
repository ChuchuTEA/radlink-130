// A 4-bit counter with a terminal-count output, triplicated with the naming style of other tools (copies ending in _A, _B, _C)
module maj (input a, b, c, output y); assign y = (a & b) | (b & c) | (a & c); endmodule
module counter_lane (input clk, rst, en, input [3:0] qa, qb, qc, output reg [3:0] q, output tc);
    wire [3:0] v; maj m [3:0] (.a(qa), .b(qb), .c(qc), .y(v));
    always @(posedge clk) q <= rst ? 4'd0 : v + {3'd0, en};
    assign tc = &v;
endmodule
module counter (input clk, rst, en, output tc);
    wire [3:0] qa, qb, qc; wire ta, tb, tc_;
    counter_lane cnt_A (clk, rst, en, qa, qb, qc, qa, ta);
    counter_lane cnt_B (clk, rst, en, qa, qb, qc, qb, tb);
    counter_lane cnt_C (clk, rst, en, qa, qb, qc, qc, tc_);
    maj out (ta, tb, tc_, tc);
endmodule
