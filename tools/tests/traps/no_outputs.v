// Nothing to prove
module t(input clk,d); DFF u_lane_a_g(.CK(clk),.D(d),.Q(x)); DFF u_lane_b_g(.CK(clk),.D(x),.Q(y)); DFF u_lane_c_g(.CK(clk),.D(y),.Q(z)); endmodule
