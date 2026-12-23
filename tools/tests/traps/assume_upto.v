// mode is declared [0:1]. mode[0] = 1 puts lane A on the output, mode[1] does nothing. Leaving out mode[1] is not enough
module t(input clk, input rst, input d, input m0, input m1, output o);
  wire [0:1] mode;
  DFF r0(.CK(clk), .D(m0), .Q(mode[0])); DFF r1(.CK(clk), .D(m1), .Q(mode[1]));
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 vt(.A(qa), .B(qb), .C(qc), .Y(v)); MUX2 mx(.A(v), .B(qa), .S(mode[0]), .Y(o));
endmodule
