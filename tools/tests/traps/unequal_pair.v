// Two copies of a register that are never equal hide a shared gate
module t(input clk, rst, d, inj, output o);
 INV sh0(.A(inj),.Y(ninj)); AND2 sh(.A(inj),.B(ninj),.Y(g));
 INV u_lane_a_n(.A(rst),.Y(na));
 AND2 u_lane_a_i(.A(ida),.B(na),.Y(xa));
 DFF u_lane_a_id(.CK(clk),.D(xa),.Q(ida));
 XOR2 u_lane_a_x1(.A(ida),.B(idb),.Y(dfa)); AND2 u_lane_a_x2(.A(dfa),.B(g),.Y(ha)); XOR2 u_lane_a_x3(.A(ha),.B(d),.Y(ya)); AND2 u_lane_a_d(.A(ya),.B(na),.Y(da)); DFF u_lane_a_q(.CK(clk),.D(da),.Q(qa));
 INV u_lane_b_n(.A(rst),.Y(nb));
 OR2 u_lane_b_i(.A(idb),.B(rst),.Y(xb));
 DFF u_lane_b_id(.CK(clk),.D(xb),.Q(idb));
 XOR2 u_lane_b_x1(.A(ida),.B(idb),.Y(dfb)); AND2 u_lane_b_x2(.A(dfb),.B(g),.Y(hb)); XOR2 u_lane_b_x3(.A(hb),.B(d),.Y(yb)); AND2 u_lane_b_d(.A(yb),.B(nb),.Y(db)); DFF u_lane_b_q(.CK(clk),.D(db),.Q(qb));
 INV u_lane_c_n(.A(rst),.Y(nc));
 AND2 u_lane_c_i(.A(idc),.B(nc),.Y(xc));
 DFF u_lane_c_id(.CK(clk),.D(xc),.Q(idc));
 XOR2 u_lane_c_x1(.A(ida),.B(idb),.Y(dfc)); AND2 u_lane_c_x2(.A(dfc),.B(g),.Y(hc)); XOR2 u_lane_c_x3(.A(hc),.B(d),.Y(yc)); AND2 u_lane_c_d(.A(yc),.B(nc),.Y(dc)); DFF u_lane_c_q(.CK(clk),.D(dc),.Q(qc));
 MAJ3 vt(.A(qa),.B(qb),.C(qc),.Y(o));
endmodule
