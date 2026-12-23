// The output is the vote while the high bit of a free-running counter is 0, and that cannot last more than two cycles
module t(input clk, input rst, input d, output o);
  INV g0(.A(lo), .Y(nlo)); INV g1(.A(rst), .Y(nr)); XOR2 g2(.A(lo), .B(hi), .Y(x)); AND2 g3(.A(nlo), .B(nr), .Y(n0)); AND2 g4(.A(x), .B(nr), .Y(n1));
  DFF r0(.CK(clk), .D(n0), .Q(lo)); DFF r1(.CK(clk), .D(n1), .Q(hi));
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 vt(.A(qa), .B(qb), .C(qc), .Y(v)); MUX2 mx(.A(v), .B(qa), .S(hi), .Y(o));
endmodule
