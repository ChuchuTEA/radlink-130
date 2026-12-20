// The output is lane A, with no vote; tg toggles all the time
module t(input clk, rst, d, output o);
 INV i0(.A(rst),.Y(nr)); INV i1(.A(tg),.Y(ntg)); AND2 i2(.A(ntg),.B(nr),.Y(dt)); DFF tgl(.CK(clk),.D(dt),.Q(tg));
 INV u_lane_a_n(.A(rst),.Y(na)); INV u_lane_b_n(.A(rst),.Y(nb)); INV u_lane_c_n(.A(rst),.Y(nc));
 AND2 u_lane_a_d(.A(d),.B(na),.Y(da)); AND2 u_lane_b_d(.A(d),.B(nb),.Y(db)); AND2 u_lane_c_d(.A(d),.B(nc),.Y(dc));
 DFF u_lane_a_r(.CK(clk),.D(da),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(dc),.Q(qc));
 BUF ob(.A(qa),.Y(o));
endmodule
