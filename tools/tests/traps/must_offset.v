// The port is declared [5:4]. o[5] is lane A with no vote, o[4] is the vote, and there is no o[0]
module t(input clk, input rst, input d, output [5:4] o);
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  BUF b0(.A(qa), .Y(o[5]));
  MAJ3 v1(.A(qa), .B(qb), .C(qc), .Y(o[4]));
endmodule
