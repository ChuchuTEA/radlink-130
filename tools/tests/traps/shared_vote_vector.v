// One shared vote feeds the three lanes; the output is a vector
module t(input clk, rst, d, e, output [1:0] o);
 INV u_lane_a_n(.A(rst),.Y(na)); INV u_lane_b_n(.A(rst),.Y(nb)); INV u_lane_c_n(.A(rst),.Y(nc));
 DFF u_lane_a_p(.CK(clk),.D(d),.Q(pa)); DFF u_lane_b_p(.CK(clk),.D(d),.Q(pb)); DFF u_lane_c_p(.CK(clk),.D(d),.Q(pc));
 MAJ3 sv(.A(pa),.B(pb),.C(pc),.Y(v));
 AND2 u_lane_a_d(.A(v),.B(na),.Y(da)); AND2 u_lane_b_d(.A(v),.B(nb),.Y(db)); AND2 u_lane_c_d(.A(v),.B(nc),.Y(dc));
 DFF u_lane_a_r(.CK(clk),.D(da),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(dc),.Q(qc));
 MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(o[0])); MAJ3 vt1(.A(qa),.B(qb),.C(qc),.Y(o[1]));
endmodule
