// Lane A drives the set pin of a loose register that is always in reset. In this cell set wins, so lane A reaches the pin o1
module t(input clk, rst, d, output o, output o1);
 INV u_lane_a_n(.A(rst),.Y(na)); INV u_lane_b_n(.A(rst),.Y(nb)); INV u_lane_c_n(.A(rst),.Y(nc));
 AND2 u_lane_a_d(.A(d),.B(na),.Y(da)); AND2 u_lane_b_d(.A(d),.B(nb),.Y(db)); AND2 u_lane_c_d(.A(d),.B(nc),.Y(dc));
 DFF u_lane_a_r(.CK(clk),.D(da),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(dc),.Q(qc));
 MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(o));
 DFFSRH x(.CK(clk),.D(d),.RN(1'b0),.SN(qa),.Q(o1));
endmodule
