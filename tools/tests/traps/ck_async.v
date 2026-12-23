// kb clocks only W, which always loads 0. After one wrong edge W may hold a 1 for one cycle, and then a pulse of the input x between two edges
// clears R. When x goes back to 0, the pin o shows a 0 where R held a 1
module t(input clk, input rst, input d, input x, output v, output o);
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 vt(.A(qa), .B(qb), .C(qc), .Y(v));
  BUF kb(.A(clk), .Y(k)); DFF w(.CK(k), .D(1'b0), .Q(W));
  NAND2 g1(.A(W), .B(x), .Y(rn)); INV g2(.A(x), .Y(nx)); AND2 g3(.A(v), .B(nx), .Y(dr)); DFFR r(.CK(clk), .D(dr), .RN(rn), .Q(R)); AND2 g4(.A(R), .B(nx), .Y(o));
endmodule
