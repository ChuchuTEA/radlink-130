// A register that the three lanes refresh with their vote and that no reset clears. With the three lanes alive they agree in one cycle. If lane A
// is dead when the power comes on, B and C start different and never agree, and the output follows lane A
module t(input clk, input rst, input d, input we, output o);
  MAJ3 u_lane_a_v(.A(qa), .B(qb), .C(qc), .Y(va)); MUX2 u_lane_a_m(.A(va), .B(d), .S(we), .Y(da)); DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa));
  MAJ3 u_lane_b_v(.A(qa), .B(qb), .C(qc), .Y(vb)); MUX2 u_lane_b_m(.A(vb), .B(d), .S(we), .Y(db)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb));
  MAJ3 u_lane_c_v(.A(qa), .B(qb), .C(qc), .Y(vc)); MUX2 u_lane_c_m(.A(vc), .B(d), .S(we), .Y(dc)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 vt(.A(qa), .B(qb), .C(qc), .Y(o));
endmodule
