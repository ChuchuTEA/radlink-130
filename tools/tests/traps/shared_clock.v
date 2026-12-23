// The same, but one buffer feeds the clock of lanes a and b. It is no part of the claim, and the answer has to say so
module t(input clk, input rst, input d, output o);
  wire qa, qb, qc, k; BUF kb(.A(clk), .Y(k));
  lane u_lane_a(k, rst, d, qa, qb, qc, qa);
  lane u_lane_b(k, rst, d, qa, qb, qc, qb);
  lane u_lane_c(clk, rst, d, qa, qb, qc, qc);
  MAJ3 v(.A(qa), .B(qb), .C(qc), .Y(o));
endmodule
module lane(input clk, input rst, input d, input a, input b, input c, output q);
  wire k1, k2, m, x, r, n;
  BUF b1(.A(clk), .Y(k1)); INV b2(.A(k1), .Y(k2));
  MAJ3 v(.A(a), .B(b), .C(c), .Y(m)); XOR2 x2(.A(m), .B(d), .Y(x)); INV i1(.A(rst), .Y(r)); AND2 a1(.A(x), .B(r), .Y(n));
  DFFN f(.CKN(k2), .D(n), .Q(q));
endmodule
