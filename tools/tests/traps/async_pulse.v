// A reset pulse that comes and goes between two clock edges clears two lanes and not the third
module t(input clk, rst_n, d, output o);
 AND2 u_lane_b_d(.A(d),.B(rst_n),.Y(db));
 DFFR u_lane_a_r(.CK(clk),.D(d),.RN(rst_n),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(db),.Q(qb)); DFFR u_lane_c_r(.CK(clk),.D(d),.RN(rst_n),.Q(qc));
 MAJ3 u_lane_a_v(.A(qa),.B(qb),.C(qc),.Y(va)); MAJ3 u_lane_b_v(.A(qa),.B(qb),.C(qc),.Y(vb)); MAJ3 u_lane_c_v(.A(qa),.B(qb),.C(qc),.Y(vc));
 DFFR u_lane_a_o(.CK(clk),.D(va),.RN(rst_n),.Q(oa)); DFFR u_lane_b_o(.CK(clk),.D(vb),.RN(rst_n),.Q(ob)); DFFR u_lane_c_o(.CK(clk),.D(vc),.RN(rst_n),.Q(oc));
 MAJ3 vt(.A(oa),.B(ob),.C(oc),.Y(o));
endmodule
