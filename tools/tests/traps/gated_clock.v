// The output register is clocked through a gate that lane A drives
module t(input clk, rst, d, output o);
 wire qa,qb,qc,da,db,dc,nr,v,g,gck;
 INV i0(.A(rst),.Y(nr));
 AND2 u_lane_a_d(.A(d),.B(nr),.Y(da)); AND2 u_lane_b_d(.A(d),.B(nr),.Y(db)); AND2 u_lane_c_d(.A(d),.B(nr),.Y(dc));
 DFF u_lane_a_r(.CK(clk),.D(da),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(dc),.Q(qc));
 MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(v));
 OR2 u_lane_a_en(.A(nr),.B(rst),.Y(g));
 AND2 gate(.A(clk),.B(g),.Y(gck));
 DFF out(.CK(gck),.D(v),.Q(o));
endmodule
