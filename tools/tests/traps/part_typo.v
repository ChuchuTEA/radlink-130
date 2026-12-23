// col[0] is one bit of memory that nobody votes. With a wrong regular expression, --part finds nothing
module t(input clk, input rst, input d, output o);
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 \gen_col[0].v (.A(qa), .B(qb), .C(qc), .Y(m)); DFF \gen_col[0].r (.CK(clk), .D(m), .Q(o));
endmodule
