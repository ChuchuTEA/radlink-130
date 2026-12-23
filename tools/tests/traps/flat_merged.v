// What synthesis leaves of three registers marked with `keep`: one register and two buffers that hold the names of the other two. Whoever counts
// names finds the three
module t(input clk, input rst, input d, output o);
  wire \st_a[0] , \st_b[0] , \st_c[0] ;
  INV _0_(.A(rst), .Y(n)); AND2 _1_(.A(d), .B(n), .Y(x));
  DFF _4_(.CK(clk), .D(x), .Q(\st_a[0] )); BUF _5_(.A(\st_a[0] ), .Y(\st_b[0] )); BUF _6_(.A(\st_a[0] ), .Y(\st_c[0] ));
  BUF _7_(.A(\st_a[0] ), .Y(o));
endmodule
