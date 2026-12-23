// The clock buffer of lane a also clocks a register of lane b: whoever loses a loses that register too
module t(input clk, input rst, input d, output o, output dbg);
  BUF u_lane_a_ck(.A(clk), .Y(ka));
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(ka), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  DFF u_lane_b_dbg(.CK(ka), .D(db), .Q(dbg));
  MAJ3 v(.A(qa), .B(qb), .C(qc), .Y(o));
endmodule
