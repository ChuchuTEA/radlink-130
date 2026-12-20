// Healthy while ta is 0. The assumed register has two copies that hold the same value
module t(input clk, rst, d, output o);
 DFF u_lane_a_t(.CK(clk),.D(ta),.Q(ta)); DFF u_lane_b_t(.CK(clk),.D(tb),.Q(tb)); DFF u_lane_c_t(.CK(clk),.D(tc),.Q(tc));
 INV u_lane_a_n(.A(rst),.Y(na)); INV u_lane_b_n(.A(rst),.Y(nb)); INV u_lane_c_n(.A(rst),.Y(nc));
 AND2 u_lane_a_d(.A(d),.B(na),.Y(da)); AND2 u_lane_b_d(.A(d),.B(nb),.Y(db)); AND2 u_lane_c_d(.A(d),.B(nc),.Y(dc));
 DFF u_lane_a_r(.CK(clk),.D(da),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(dc),.Q(qc));
 MAJ3 t2(.A(ta),.B(tb),.C(tc),.Y(tv)); MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(v)); MUX2 mx(.A(v),.B(qa),.S(tv),.Y(o));
endmodule
