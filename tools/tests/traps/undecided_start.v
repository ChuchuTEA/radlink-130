// A toggle that the reset does not load, in two stages of each lane, y and x. What keeps lanes b and c together is a vote of x_b, x_c and what three samplers read
// from lane a. With lane a dead since the power came on, both can leave the reset with a register that has not decided yet, and each lane takes from it what it sees.
// If it decides before the next edge, nothing happens. If it never did, b and c could disagree for good: the start counts too, not only what comes after it
module t(input clk, input rst, input en, output o);
  INV u_lane_a_n(.A(rst), .Y(na)); INV u_lane_b_n(.A(rst), .Y(nb)); INV u_lane_c_n(.A(rst), .Y(nc));
  AND2 u_lane_a_e(.A(en), .B(na), .Y(ea)); AND2 u_lane_b_e(.A(en), .B(nb), .Y(eb)); AND2 u_lane_c_e(.A(en), .B(nc), .Y(ec));
  MAJ3 u_lane_a_s(.A(r1), .B(r2), .C(r3), .Y(va)); MAJ3 u_lane_b_s(.A(r1), .B(r2), .C(r3), .Y(vb)); MAJ3 u_lane_c_s(.A(r1), .B(r2), .C(r3), .Y(vc));
  MAJ3 u_lane_a_m(.A(xb), .B(xc), .C(va), .Y(ma)); MAJ3 u_lane_b_m(.A(xb), .B(xc), .C(vb), .Y(mb)); MAJ3 u_lane_c_m(.A(xb), .B(xc), .C(vc), .Y(mc));
  DFF u_lane_a_y(.CK(clk), .D(ma), .Q(ya)); DFF u_lane_b_y(.CK(clk), .D(mb), .Q(yb)); DFF u_lane_c_y(.CK(clk), .D(mc), .Q(yc));
  XOR2 u_lane_a_x(.A(ya), .B(ea), .Y(da)); XOR2 u_lane_b_x(.A(yb), .B(eb), .Y(db)); XOR2 u_lane_c_x(.A(yc), .B(ec), .Y(dc));
  DFF u_lane_a_q(.CK(clk), .D(da), .Q(xa)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(xb)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(xc));
  DFF u_smp_1_r(.CK(clk), .D(da), .Q(r1)); DFF u_smp_2_r(.CK(clk), .D(da), .Q(r2)); DFF u_smp_3_r(.CK(clk), .D(da), .Q(r3));
  MAJ3 v(.A(xa), .B(xb), .C(xc), .Y(o));
endmodule
