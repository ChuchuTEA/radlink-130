// Two cells drive the output pin, and one of them is lane A
module t(input clk, rst, d, output o);
 INV u_lane_a_n(.A(rst),.Y(na)); INV u_lane_b_n(.A(rst),.Y(nb)); INV u_lane_c_n(.A(rst),.Y(nc));
 AND2 u_lane_a_d(.A(d),.B(na),.Y(da)); AND2 u_lane_b_d(.A(d),.B(nb),.Y(db)); AND2 u_lane_c_d(.A(d),.B(nc),.Y(dc));
 DFF u_lane_a_r(.CK(clk),.D(da),.Q(qa)); DFF u_lane_b_r(.CK(clk),.D(db),.Q(qb)); DFF u_lane_c_r(.CK(clk),.D(dc),.Q(qc));
 BUF u_lane_a_x(.A(qa),.Y(o));
 XOR2 v1(.A(qa),.B(qb),.Y(x1)); XOR2 v2(.A(qa),.B(qc),.Y(x2)); AND2 v3(.A(x1),.B(x2),.Y(x3)); XOR2 v4(.A(qa),.B(x3),.Y(o));
endmodule
