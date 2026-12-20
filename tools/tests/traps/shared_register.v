// One synchroniser feeds the three lanes
module t(input clk, rst, d, output o);
 wire s,nr,da,db,dc,qa,qb,qc,x;
 DFF sync(.CK(clk),.D(d),.Q(s));
 INV u_lane_a_n(.A(rst),.Y(na)); INV u_lane_b_n(.A(rst),.Y(nb)); INV u_lane_c_n(.A(rst),.Y(nc));
 AND2 u_lane_a_d(.A(s),.B(na),.Y(da)); AND2 u_lane_b_d(.A(s),.B(nb),.Y(db)); AND2 u_lane_c_d(.A(s),.B(nc),.Y(dc));
 DFF u_lane_a_r(.CK(clk),.D(da),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(dc),.Q(qc));
 MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(o));
endmodule
