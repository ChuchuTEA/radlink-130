`timescale 1ns/1ps
`default_nettype none
// RadLink-130 v5.3 - Cosimulation against v5.2 with random stimulus: every pin, cycle by cycle. The only difference
// allowed is seu_detected, which rises two cycles later. Without 0x0C, which repairs at another moment.
module tb_cosim_v53;
 reg clk=0,rst_n=0,tx_en=0,spi_cs_n=1,spi_sck=0,spi_mosi=0; always #10 clk=~clk;
 wire [6:0] a,b; reg [6:0] ad; reg s1=0,s2=0;
 radlink_soc_v52_top u52(.clk(clk),.rst_n(rst_n),.tx_en(tx_en),.spi_cs_n(spi_cs_n),.spi_sck(spi_sck),.spi_mosi(spi_mosi),
  .spi_miso(a[6]),.tx_valid(a[5]),.tx_c1(a[4]),.tx_c2(a[3]),.tx_busy(a[2]),.seu_detected(a[1]),.mbu_detected(a[0]));
 radlink_soc_v53_top #(.CHIP_ID(8'h52)) u53(.clk(clk),.rst_n(rst_n),.tx_en(tx_en),.spi_cs_n(spi_cs_n),.spi_sck(spi_sck),.spi_mosi(spi_mosi),
  .spi_miso(b[6]),.tx_valid(b[5]),.tx_c1(b[4]),.tx_c2(b[3]),.tx_busy(b[2]),.seu_detected(b[1]),.mbu_detected(b[0]));
 integer dif=0,sym=0,ops=0,cyc=0,sd=1,bist=0,n,i,k,h=5,c,NOPS=500, hist[0:31];
 reg on=0;
 always @(posedge clk) begin cyc=cyc+1; s1<=a[1]; s2<=s1; ad={a[6:2],s2,a[0]}; if(on) begin
   if(b[5]) sym=sym+1;
   if(ad!==b) begin dif=dif+1; if(dif<=10) $display("DIF t=%0t op=%0d cmd=%h v52=%b v53=%b {miso,v,c1,c2,busy,seu,mbu}",$time,ops,c[7:0],ad,b); end end end
 task w(input integer m); begin repeat(m)@(posedge clk); #(1+$unsigned($random(sd))%18); end endtask
 task by(input [7:0] t); integer j; begin for(j=7;j>=0;j=j-1) begin spi_mosi=t[j]; w(h); spi_sck=1; w(h); spi_sck=0; end end endtask
 initial begin
  if(!$value$plusargs("bist=%d",bist)) bist=0; if(!$value$plusargs("seed=%d",sd)) sd=1; if(!$value$plusargs("n=%d",NOPS)) NOPS=500;
  for(i=0;i<32;i=i+1) hist[i]=0;
  repeat(10)@(posedge clk); #3 rst_n=1; repeat(10)@(posedge clk); on=1;
  for(ops=0;ops<NOPS;ops=ops+1) begin
   h=5+$unsigned($random(sd))%4;
   k=$unsigned($random(sd))%100;
   if(k<8) begin tx_en=~tx_en; w(3+$unsigned($random(sd))%60); end
   else if(k<9) begin rst_n=0; w(4+$unsigned($random(sd))%5); rst_n=1; w(8); end
   else if(k<12) begin w($unsigned($random(sd))%3000); end
   else begin
    case($unsigned($random(sd))%20)
     0,1,2,3: c=1; 4,5,6: c=2; 7,8,9: c=8'h0A; 10: c=8'h0D; 11: c=8'h05; 12: c=8'h0F; 13: c=bist?8'h0C:8'h03; 14,15,16,17: c=3+$unsigned($random(sd))%15; default: c=$random(sd);
    endcase
    c=c&255; if(!bist && c==8'h0C) c=8'h04;
    if(c<32) hist[c]=hist[c]+1;
    if(c==1||c==2) n=$unsigned($random(sd))%22; else if(c==8'h0F) n=1; else n=$unsigned($random(sd))%3;
    spi_cs_n=0; w(5); by(c);
    for(i=0;i<n;i=i+1) by((c==15) ?($random(sd)&8'h1F):$random(sd));
    if($unsigned($random(sd))%12==0) begin // cut in the middle of a byte
      for(i=0;i<3;i=i+1) begin spi_mosi=$random(sd); w(h); spi_sck=1; w(h); spi_sck=0; end end
    w(5); spi_cs_n=1; w(6);
   end
  end
  $write("cmds:"); for(i=1;i<18;i=i+1) $write(" %0h=%0d",i,hist[i]);
  $display("\n%0d ops, %0d cycles, %0d symbols v53, different cycles=%0d",ops,cyc,sym,dif); $display("-> %0s", (dif != 0 || sym == 0) ? "FAIL" : "PASS"); $finish; end
endmodule
`default_nettype wire
