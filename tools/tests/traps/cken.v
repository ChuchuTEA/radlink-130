// The enable pin is called CKEN: its logic is shared by the lanes, it is not part of the clock
module t(input clk, rst, d, e, output o);
 AND2 g0(.A(e),.B(d),.Y(x)); OR2 g1(.A(x),.B(rst),.Y(en));
 INV u_lane_a_n(.A(rst),.Y(na)); INV u_lane_b_n(.A(rst),.Y(nb)); INV u_lane_c_n(.A(rst),.Y(nc));
 AND2 u_lane_a_d(.A(d),.B(na),.Y(da)); AND2 u_lane_b_d(.A(d),.B(nb),.Y(db)); AND2 u_lane_c_d(.A(d),.B(nc),.Y(dc));
 DFFCE u_lane_a_r(.CK(clk),.D(da),.CKEN(en),.Q(qa)); DFFCE u_lane_b_r(.CK(clk),.D(db),.CKEN(en),.Q(qb)); DFFCE u_lane_c_r(.CK(clk),.D(dc),.CKEN(en),.Q(qc));
 MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(o));
endmodule
