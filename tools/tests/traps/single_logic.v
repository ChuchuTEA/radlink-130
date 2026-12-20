// Only the first and the last register are triplicated
module t(input clk, rst, d, output o);
 INV i(.A(rst),.Y(nr)); AND2 a(.A(d),.B(nr),.Y(d1)); DFF s1(.CK(clk),.D(d1),.Q(q1)); DFF s2(.CK(clk),.D(q1),.Q(q2)); DFF s3(.CK(clk),.D(q2),.Q(q3));
 DFF u_lane_a_r(.CK(clk),.D(q3),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(q3),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(q3),.Q(qc));
 MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(o));
endmodule
