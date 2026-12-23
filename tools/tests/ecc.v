// A register protected by a Hamming (7,4) code, one part per bit, read by three lanes. FIRST=1: each lane corrects the word and then stores it.
// FIRST=0: it stores the word as it comes, votes it, and then corrects it. With one value per cycle both are right. If one bit
// moves in the middle of the cycle, the correction flickers: with FIRST=1 a lane can store any bit wrong.
module enc(input [3:0] d, output [6:0] c);
  assign c = {d[3], d[2], d[1], d[1]^d[2]^d[3], d[0], d[0]^d[2]^d[3], d[0]^d[1]^d[3]};
endmodule
module dec(input [6:0] c, output [3:0] d);
  wire [2:0] s = {c[3]^c[4]^c[5]^c[6], c[1]^c[2]^c[5]^c[6], c[0]^c[2]^c[4]^c[6]};
  assign d = {c[6]^(s==3'd7), c[5]^(s==3'd6), c[4]^(s==3'd5), c[2]^(s==3'd3)};
endmodule
(* keep_hierarchy *) module maj(input a, input b, input c, output y); assign y = (a&b)|(b&c)|(a&c); endmodule
(* keep_hierarchy *) module bit7(input clk, input rst, input a, input b, input c, output reg q);
  wire m; maj v(a, b, c, m);
  always @(posedge clk) q <= m & !rst;
endmodule
(* keep_hierarchy *) module lane #(parameter FIRST = 0) (input clk, input rst, input [3:0] d, input [6:0] mem, input [6:0] ra, input [6:0] rb, input [6:0] rc,
  output reg [6:0] r, output [6:0] w, output [3:0] o);
  wire [6:0] v; wire [3:0] x, y;
  enc e(d, w); dec d1(mem, x);
  genvar i; generate for (i = 0; i < 7; i = i + 1) begin : g maj m(ra[i], rb[i], rc[i], v[i]); end endgenerate
  dec d2(v, y);
  assign o = FIRST ? v[3:0] : y;
  always @(posedge clk) r <= rst ? 7'd0 : FIRST ? {3'd0, x} : mem;
endmodule
module ecc #(parameter FIRST = 0) (input clk, input rst, input [3:0] d, output [3:0] o);
  wire [6:0] mem, ra, rb, rc, wa, wb, wc; wire [3:0] oa, ob, oc;
  lane #(FIRST) u_lane_a(clk, rst, d, mem, ra, rb, rc, ra, wa, oa);
  lane #(FIRST) u_lane_b(clk, rst, d, mem, ra, rb, rc, rb, wb, ob);
  lane #(FIRST) u_lane_c(clk, rst, d, mem, ra, rb, rc, rc, wc, oc);
  genvar i; generate
    for (i = 0; i < 7; i = i + 1) begin : g bit7 m(clk, rst, wa[i], wb[i], wc[i], mem[i]); end
    for (i = 0; i < 4; i = i + 1) begin : p maj m(oa[i], ob[i], oc[i], o[i]); end
  endgenerate
endmodule
