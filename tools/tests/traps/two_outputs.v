// A shared cell with two outputs: only one of them goes wrong
module t(input clk, rst, d, e, output o);
 wire s,c,x;
 HA sh(.A(d),.B(e),.S(s),.CO(c));
 XOR2 sx(.A(s),.B(c),.Y(x));
 INV u_lane_a_n(.A(rst),.Y(na)); INV u_lane_b_n(.A(rst),.Y(nb)); INV u_lane_c_n(.A(rst),.Y(nc));
 AND2 u_lane_a_d(.A(x),.B(na),.Y(da)); AND2 u_lane_b_d(.A(x),.B(nb),.Y(db)); AND2 u_lane_c_d(.A(x),.B(nc),.Y(dc));
 DFF u_lane_a_r(.CK(clk),.D(da),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(dc),.Q(qc));
 MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(o));
endmodule
