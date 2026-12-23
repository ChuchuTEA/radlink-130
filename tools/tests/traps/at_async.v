// sh always gives 0. If it gives a 1 for one cycle, a pulse of x between two edges clears R, and the pin o changes when x goes back to 0
module t(input clk, input rst, input d, input x, output v, output o);
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 vt(.A(qa), .B(qb), .C(qc), .Y(v));
  AND2 sh(.A(x), .B(nx), .Y(W));
  NAND2 g1(.A(W), .B(x), .Y(rn)); INV g2(.A(x), .Y(nx)); AND2 g3(.A(v), .B(nx), .Y(dr)); DFFR r(.CK(clk), .D(dr), .RN(rn), .Q(R)); AND2 g4(.A(R), .B(nx), .Y(o));
endmodule
