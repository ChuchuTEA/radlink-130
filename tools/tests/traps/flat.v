// Synthesis called the cells _1_, _2_... The names of the lanes are only in the nets
module t(input clk, input rst, input d, output o);
  wire \st_a[0] , \st_b[0] , \st_c[0] ;
  INV _0_(.A(rst), .Y(n)); AND2 _1_(.A(d), .B(n), .Y(x));
  AND2 _2_(.A(d), .B(n), .Y(y)); AND2 _3_(.A(d), .B(n), .Y(z));
  DFF _4_(.CK(clk), .D(x), .Q(\st_a[0] )); DFF _5_(.CK(clk), .D(y), .Q(\st_b[0] )); DFF _6_(.CK(clk), .D(z), .Q(\st_c[0] ));
  MAJ3 _7_(.A(\st_a[0] ), .B(\st_b[0] ), .C(\st_c[0] ), .Y(o));
endmodule
