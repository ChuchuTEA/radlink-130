// The voted value goes out through a tri-state buffer that lane A enables
module t(input clk, input rst, input d, output o);
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 vt(.A(qa), .B(qb), .C(qc), .Y(v)); EBUF e(.A(v), .TE(qa), .Z(o));
endmodule
