// u_test is a self-test register, and its data comes straight from `mode`, a register of normal operation that puts lane A on the output. To
// assume that u_test is 0 says nothing about `mode`, although the name of the pin u_test.D also starts with u_test
module t(input clk, input rst, input d, input m, output o, output s);
  DFF u_mode(.CK(clk), .D(m), .Q(mode)); DFF u_test(.CK(clk), .D(mode), .Q(tq)); BUF bs(.A(tq), .Y(s));
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_d(.A(d), .B(na), .Y(da)); AND2 u_lane_b_d(.A(d), .B(nb), .Y(db)); AND2 u_lane_c_d(.A(d), .B(nc), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 vt(.A(qa), .B(qb), .C(qc), .Y(v)); MUX2 mx(.A(v), .B(qa), .S(mode), .Y(o));
endmodule
