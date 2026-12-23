// The net of the clock buffer kb is also the pin ck_o: one wrong edge in kb is an edge on that pin
module t(input clk, input rst, input d, output o, output ck_o);
  BUF kb(.A(clk), .Y(k)); DFF dbg(.CK(k), .D(d), .Q(x));
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(k), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 v(.A(qa), .B(qb), .C(qc), .Y(o));
  assign ck_o = k;
endmodule
