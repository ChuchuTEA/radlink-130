// Losing any lane changes o, so nothing is proved. The search for clock cells cannot take for harmless what those proofs let differ
module t(input clk, input rst, input d, output o);
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  XOR2 x1(.A(qa), .B(qb), .Y(y1)); XOR2 x2(.A(y1), .B(qc), .Y(y2));
  BUF kb(.A(clk), .Y(k)); DFF w(.CK(k), .D(y2), .Q(c0)); BUF kd(.A(clk), .Y(k2));
  DFF c1(.CK(clk), .D(c0), .Q(q1)); DFF c2(.CK(clk), .D(q1), .Q(q2)); DFF c3(.CK(clk), .D(q2), .Q(q3)); DFF c4(.CK(clk), .D(q3), .Q(q4)); DFF c5(.CK(clk), .D(q4), .Q(q5)); BUF ob(.A(q5), .Y(o));
endmodule
