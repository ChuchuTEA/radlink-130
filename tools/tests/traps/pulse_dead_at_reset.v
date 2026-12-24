// The same, with a vote: the three lanes agree in one cycle. If lane A is dead when the power comes on, those pulses of d keep B and C apart all through
// the reset, and the output follows lane A
module t(input clk, input rst, input d, output o);
  INV u_lane_a_n(.A(d), .Y(na)); DFFS u_lane_a_s(.CK(clk), .D(1'b0), .SN(na), .Q(sa)); MAJ3 u_lane_a_v(.A(qa), .B(qb), .C(qc), .Y(va)); AND3 u_lane_a_d(.A(va), .B(sa), .C(na), .Y(da)); DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa));
  INV u_lane_b_n(.A(d), .Y(nb)); DFFS u_lane_b_s(.CK(clk), .D(1'b0), .SN(nb), .Q(sb)); MAJ3 u_lane_b_v(.A(qa), .B(qb), .C(qc), .Y(vb)); AND3 u_lane_b_d(.A(vb), .B(sb), .C(nb), .Y(db)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb));
  INV u_lane_c_n(.A(d), .Y(nc)); DFFS u_lane_c_s(.CK(clk), .D(1'b0), .SN(nc), .Q(sc)); MAJ3 u_lane_c_v(.A(qa), .B(qb), .C(qc), .Y(vc)); AND3 u_lane_c_d(.A(vc), .B(sc), .C(nc), .Y(dc)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 vt(.A(qa), .B(qb), .C(qc), .Y(o));
endmodule
