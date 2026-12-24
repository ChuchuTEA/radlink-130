// x is garbage that a lane keeps if d goes up and down, and then e does, between every two edges: s remembers d, and r remembers e after it. One pulse
// in each cycle is not enough, so an analysis with one pulse says that x heals. The output does not read x: what is at stake is what is said of recovery
module t(input clk, input rst, input d, input e, output o);
  MAJ3 u_lane_a_v(.A(qa), .B(qb), .C(qc), .Y(va)); XOR2 u_lane_a_t(.A(va), .B(d), .Y(ta)); INV u_lane_a_i(.A(rst), .Y(ia)); AND2 u_lane_a_a(.A(ta), .B(ia), .Y(aa)); DFF u_lane_a_q(.CK(clk), .D(aa), .Q(qa));
  INV u_lane_a_n(.A(d), .Y(na)); INV u_lane_a_m(.A(e), .Y(ma)); DFFS u_lane_a_s(.CK(clk), .D(1'b0), .SN(na), .Q(sa)); AND2 u_lane_a_b(.A(sa), .B(e), .Y(ba)); NAND2 u_lane_a_c(.A(ba), .B(na), .Y(ca));
  DFFS u_lane_a_r(.CK(clk), .D(1'b0), .SN(ca), .Q(ra)); AND2 u_lane_a_f(.A(na), .B(ma), .Y(fa)); AND3 u_lane_a_g(.A(xa), .B(ra), .C(fa), .Y(ga)); DFF u_lane_a_x(.CK(clk), .D(ga), .Q(xa));
  MAJ3 u_lane_b_v(.A(qa), .B(qb), .C(qc), .Y(vb)); XOR2 u_lane_b_t(.A(vb), .B(d), .Y(tb)); INV u_lane_b_i(.A(rst), .Y(ib)); AND2 u_lane_b_a(.A(tb), .B(ib), .Y(ab)); DFF u_lane_b_q(.CK(clk), .D(ab), .Q(qb));
  INV u_lane_b_n(.A(d), .Y(nb)); INV u_lane_b_m(.A(e), .Y(mb)); DFFS u_lane_b_s(.CK(clk), .D(1'b0), .SN(nb), .Q(sb)); AND2 u_lane_b_b(.A(sb), .B(e), .Y(bb)); NAND2 u_lane_b_c(.A(bb), .B(nb), .Y(cb));
  DFFS u_lane_b_r(.CK(clk), .D(1'b0), .SN(cb), .Q(rb)); AND2 u_lane_b_f(.A(nb), .B(mb), .Y(fb)); AND3 u_lane_b_g(.A(xb), .B(rb), .C(fb), .Y(gb)); DFF u_lane_b_x(.CK(clk), .D(gb), .Q(xb));
  MAJ3 u_lane_c_v(.A(qa), .B(qb), .C(qc), .Y(vc)); XOR2 u_lane_c_t(.A(vc), .B(d), .Y(tc)); INV u_lane_c_i(.A(rst), .Y(ic)); AND2 u_lane_c_a(.A(tc), .B(ic), .Y(ac)); DFF u_lane_c_q(.CK(clk), .D(ac), .Q(qc));
  INV u_lane_c_n(.A(d), .Y(nc)); INV u_lane_c_m(.A(e), .Y(mc)); DFFS u_lane_c_s(.CK(clk), .D(1'b0), .SN(nc), .Q(sc)); AND2 u_lane_c_b(.A(sc), .B(e), .Y(bc)); NAND2 u_lane_c_c(.A(bc), .B(nc), .Y(cc));
  DFFS u_lane_c_r(.CK(clk), .D(1'b0), .SN(cc), .Q(rc)); AND2 u_lane_c_f(.A(nc), .B(mc), .Y(fc)); AND3 u_lane_c_g(.A(xc), .B(rc), .C(fc), .Y(gc)); DFF u_lane_c_x(.CK(clk), .D(gc), .Q(xc));
  MAJ3 vt(.A(qa), .B(qb), .C(qc), .Y(o));
endmodule
