// Healthy: lane c keeps its register inverted. The copies never have the same value, but they always say the same
module t(input clk, input rst, input d, output o);
  wire qa, qb, qc, qn, ma, mb, mc, na, nb, nc, nn, r, xa, xb, xc;
  INV i0(.A(rst), .Y(r));
  MAJ3 u_lane_a_v(.A(qa), .B(qb), .C(qc), .Y(ma)); XOR2 u_lane_a_x(.A(ma), .B(d), .Y(xa)); AND2 u_lane_a_n(.A(xa), .B(r), .Y(na)); DFF u_lane_a_f(.CK(clk), .D(na), .Q(qa));
  MAJ3 u_lane_b_v(.A(qa), .B(qb), .C(qc), .Y(mb)); XOR2 u_lane_b_x(.A(mb), .B(d), .Y(xb)); AND2 u_lane_b_n(.A(xb), .B(r), .Y(nb)); DFF u_lane_b_f(.CK(clk), .D(nb), .Q(qb));
  MAJ3 u_lane_c_v(.A(qa), .B(qb), .C(qc), .Y(mc)); XOR2 u_lane_c_x(.A(mc), .B(d), .Y(xc)); NAND2 u_lane_c_n(.A(xc), .B(r), .Y(nn)); DFF u_lane_c_f(.CK(clk), .D(nn), .Q(qn)); INV u_lane_c_i(.A(qn), .Y(qc));
  MAJ3 v(.A(qa), .B(qb), .C(qc), .Y(o));
endmodule
