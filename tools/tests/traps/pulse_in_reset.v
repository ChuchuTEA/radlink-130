// s remembers that d was high at some moment since the last edge, because its set does not wait for the clock. During the reset, q can only be kept alive by
// a d that goes up and down between every two edges. An analysis with one value of d in each cycle says that q is 0 after the reset, and here each lane
// can come out of it with another value. No circuit that was written for this found it, but one of thousands made at random (../fuzz, number 47196)
module t(input clk, input rst, input d, output o);
  INV u_lane_a_n(.A(d), .Y(na)); DFFS u_lane_a_s(.CK(clk), .D(1'b0), .SN(na), .Q(sa)); AND3 u_lane_a_d(.A(qa), .B(sa), .C(na), .Y(da)); DFF u_lane_a_q(.CK(clk), .D(da), .Q(qa));
  INV u_lane_b_n(.A(d), .Y(nb)); DFFS u_lane_b_s(.CK(clk), .D(1'b0), .SN(nb), .Q(sb)); AND3 u_lane_b_d(.A(qb), .B(sb), .C(nb), .Y(db)); DFF u_lane_b_q(.CK(clk), .D(db), .Q(qb));
  INV u_lane_c_n(.A(d), .Y(nc)); DFFS u_lane_c_s(.CK(clk), .D(1'b0), .SN(nc), .Q(sc)); AND3 u_lane_c_d(.A(qc), .B(sc), .C(nc), .Y(dc)); DFF u_lane_c_q(.CK(clk), .D(dc), .Q(qc));
  MAJ3 vt(.A(qa), .B(qb), .C(qc), .Y(v)); INV nr(.A(rst), .Y(nrst)); AND2 pin(.A(v), .B(nrst), .Y(o));
endmodule
