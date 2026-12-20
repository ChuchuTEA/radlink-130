// Healthy in practice, but the induction cannot see it: `junk` has no reset, so the lanes hold different values, and it only reaches
// the output when the count is 3, which never happens. The answer has to be "not proven", without claiming that it is broken.
module t(input clk, input rst, output o);
 wire [2:0] z; wire [1:0] va, vb, vc;
 ln u_lane_a(clk, rst, va, vb, vc, va, z[0]); ln u_lane_b(clk, rst, va, vb, vc, vb, z[1]); ln u_lane_c(clk, rst, va, vb, vc, vc, z[2]);
 wire m; MAJ3 v(.A(z[0]), .B(z[1]), .C(z[2]), .Y(m)); BUF b(.A(m), .Y(o));
endmodule
(* keep_hierarchy *) module ln(input clk, input rst, input [1:0] a, b, c, output [1:0] q, output z);
 wire [1:0] v, n; wire j, hi;
 MAJ3 v0(.A(a[0]), .B(b[0]), .C(c[0]), .Y(v[0])); MAJ3 v1(.A(a[1]), .B(b[1]), .C(c[1]), .Y(v[1]));
 // 0, 1, 2, 0 ...
 wire i0, i1, nr, x0; INV g0(.A(v[0]), .Y(i0)); INV g1(.A(v[1]), .Y(i1)); INV g2(.A(rst), .Y(nr));
 AND2 g3(.A(i0), .B(i1), .Y(x0)); AND2 g4(.A(x0), .B(nr), .Y(n[0]));
 wire x1; AND2 g5(.A(v[0]), .B(i1), .Y(x1)); AND2 g6(.A(x1), .B(nr), .Y(n[1]));
 DFF r0(.CK(clk), .D(n[0]), .Q(q[0])); DFF r1(.CK(clk), .D(n[1]), .Q(q[1])); DFF junk(.CK(clk), .D(j), .Q(j));
 AND2 g7(.A(v[0]), .B(v[1]), .Y(hi)); AND2 g8(.A(hi), .B(j), .Y(z));
endmodule
