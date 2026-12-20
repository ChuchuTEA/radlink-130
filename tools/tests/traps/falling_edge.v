// Lane B uses the other clock edge
module t(input clk, rst, d, output o);
 INV u_lane_a_n(.A(rst),.Y(na)); INV u_lane_b_n(.A(rst),.Y(nb)); INV u_lane_c_n(.A(rst),.Y(nc));
 AND2 u_lane_a_d(.A(d),.B(na),.Y(da)); AND2 u_lane_b_d(.A(d),.B(nb),.Y(db)); AND2 u_lane_c_d(.A(d),.B(nc),.Y(dc));
 DFF u_lane_a_r(.CK(clk),.D(da),.Q(qa)); DFFN u_lane_b_r(.CKN(clk),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(dc),.Q(qc));
 MAJ3 u_lane_a_v(.A(qa),.B(qb),.C(qc),.Y(va)); MAJ3 u_lane_b_v(.A(qa),.B(qb),.C(qc),.Y(vb)); MAJ3 u_lane_c_v(.A(qa),.B(qb),.C(qc),.Y(vc));
 DFF u_lane_a_o(.CK(clk),.D(va),.Q(oa)); DFF u_lane_b_o(.CK(clk),.D(vb),.Q(ob)); DFF u_lane_c_o(.CK(clk),.D(vc),.Q(oc));
 MAJ3 vt(.A(oa),.B(ob),.C(oc),.Y(o));
endmodule
