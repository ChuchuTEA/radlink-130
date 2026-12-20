// A clock buffer of lane A clocks the three lanes: without it, nothing moves
module t(input clk, rst, d, output o);
 INV u_lane_a_n(.A(rst),.Y(na)); INV u_lane_b_n(.A(rst),.Y(nb)); INV u_lane_c_n(.A(rst),.Y(nc));
 AND2 u_lane_a_d(.A(d),.B(na),.Y(da)); AND2 u_lane_b_d(.A(d),.B(nb),.Y(db)); AND2 u_lane_c_d(.A(d),.B(nc),.Y(dc));
 BUF u_lane_a_ck(.A(clk),.Y(cka));
 DFF u_lane_a_r(.CK(cka),.D(da),.Q(qa)); DFF u_lane_b_r(.CK(cka),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(cka),.D(dc),.Q(qc));
 MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(o));
endmodule
