// A register stores "a and b differ", and the output shows c if they do and b if not: two equal values. If lane A is lost the register samples
// something that moves, and while it settles the multiplexer can glitch
module t(input clk, input rst, input d, output o);
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  XOR2 u_lane_c_x(.A(da), .B(db), .Y(x)); DFF u_lane_c_flag(.CK(clk), .D(x), .Q(f)); DFF u_lane_b_2(.CK(clk), .D(db), .Q(qb2));
  MUX2 sel(.A(qb), .B(qb2), .S(f), .Y(o));
endmodule
