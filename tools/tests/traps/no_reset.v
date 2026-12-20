// Three toggling registers that nobody makes equal
module t(input clk, rst, output o);
 DFF u_lane_a_r(.CK(clk),.D(da),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(dc),.Q(qc));
 INV u_lane_a_n(.A(qa),.Y(da)); INV u_lane_b_n(.A(qb),.Y(db)); INV u_lane_c_n(.A(qc),.Y(dc));
 MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(o));
endmodule
