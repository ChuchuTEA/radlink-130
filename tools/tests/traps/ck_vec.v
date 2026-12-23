// kb clocks lanes a and b. o[0] is their vote: one wrong edge in kb changes it. o[1] only has lane a behind kb, and it is right. A search that
// remembers one answer for each port, and not for each bit, would only see o[1]
module t(input clk, input rst, input d, output [1:0] o);
  BUF kb(.A(clk), .Y(k));
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(k), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(k), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 v0(.A(qa), .B(qb), .C(qc), .Y(o[0]));
  DFF u_lane_b_r(.CK(clk), .D(db), .Q(rb));
  XOR2 u_lane_a_x(.A(qa), .B(d), .Y(xa)); XOR2 u_lane_b_x(.A(rb), .B(d), .Y(xb));
  NAND2 u_lane_c_1(.A(qc), .B(d), .Y(y1)); OR2 u_lane_c_2(.A(qc), .B(d), .Y(y2)); AND2 u_lane_c_3(.A(y1), .B(y2), .Y(xc));
  MAJ3 v1(.A(xa), .B(xb), .C(xc), .Y(o[1]));
endmodule
