// Each lane remembers whether it saw a difference, and that goes only to a pin of its own. When a lane is lost, the others sample something that moves,
// and it does not matter how long they take to settle
module t(input clk, input rst, input d, output o, output alarm);
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  XOR2 u_lane_a_x(.A(qa), .B(qb), .Y(xa)); XOR2 u_lane_b_x(.A(qb), .B(qc), .Y(xb)); XOR2 u_lane_c_x(.A(qc), .B(qa), .Y(xc));
  DFF u_lane_a_f(.CK(clk), .D(xa), .Q(fa)); DFF u_lane_b_f(.CK(clk), .D(xb), .Q(fb)); DFF u_lane_c_f(.CK(clk), .D(xc), .Q(fc));
  MAJ3 v(.A(qa), .B(qb), .C(qc), .Y(o)); MAJ3 w(.A(fa), .B(fb), .C(fc), .Y(alarm));
endmodule
