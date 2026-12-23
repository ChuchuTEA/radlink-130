// The voter of each lane is "if a and b agree, a; if not, c". Its truth table is the majority. But when lane b moves, the selector
// moves, and a multiplexer that switches between two equal values can glitch: right at the clock edge, the wrong value stays
module t(input clk, input rst, input d, output o);
  wire qa, qb, qc, na, nb, nc;
  lane u_lane_a(clk, rst, d, qa, qb, qc, qa);
  lane u_lane_b(clk, rst, d, qa, qb, qc, qb);
  lane u_lane_c(clk, rst, d, qa, qb, qc, qc);
  MAJ3 v(.A(qa), .B(qb), .C(qc), .Y(o));
endmodule
module lane(input clk, input rst, input d, input a, input b, input c, output q);
  wire s, m, x, n, r;
  XOR2 x1(.A(a), .B(b), .Y(s));
  MUX2 m1(.A(a), .B(c), .S(s), .Y(m));
  XOR2 x2(.A(m), .B(d), .Y(x));
  INV i1(.A(rst), .Y(r));
  AND2 a1(.A(x), .B(r), .Y(n));
  DFF f(.CK(clk), .D(n), .Q(q));
endmodule
