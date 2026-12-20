// The reset pin is also the clock, so holding it loads nothing
module t(input rst, d, output o);
 DFF u_lane_a_r(.CK(rst),.D(d),.Q(qa)); DFF u_lane_b_r(.CK(rst),.D(d),.Q(qb)); DFF u_lane_c_r(.CK(rst),.D(d),.Q(qc));
 MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(o));
endmodule
