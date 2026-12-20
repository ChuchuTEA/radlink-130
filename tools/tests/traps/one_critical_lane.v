// Only lane A matters, and there is no vote
module t(input clk, rst, d, output o);
 INV u_lane_a_n(.A(rst),.Y(na)); INV u_lane_b_n(.A(rst),.Y(nb)); INV u_lane_c_n(.A(rst),.Y(nc));
 AND2 u_lane_a_d(.A(d),.B(na),.Y(da)); AND2 u_lane_b_d(.A(d),.B(nb),.Y(db)); AND2 u_lane_c_d(.A(d),.B(nc),.Y(dc));
 DFF u_lane_a_r(.CK(clk),.D(da),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(dc),.Q(qc));
 BUF ob(.A(qa),.Y(o));
endmodule
