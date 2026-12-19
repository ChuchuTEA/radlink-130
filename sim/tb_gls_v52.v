`timescale 1ns/1ps
`default_nettype none
// RadLink-130 v5.2 - Simulacion del netlist ruteado (compuertas de SKY130, sin retardos).
// Solo usa los pines. Primero 40 tramas al azar; despues un golpe en cada flip-flop fisico,
// que dura hasta el flanco de reloj siguiente, mientras el chip recibe y transmite.
module tb_gls_v52;
    reg clk = 0, rst_n = 0, tx_en = 0, spi_cs_n = 1, spi_sck = 0, spi_mosi = 0;
    wire spi_miso, tx_valid, tx_c1, tx_c2, tx_busy, seu_detected, mbu_detected;
    always #10 clk = ~clk;
    radlink_soc_v52_top dut (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en), .spi_cs_n(spi_cs_n), .spi_sck(spi_sck),
        .spi_mosi(spi_mosi), .spi_miso(spi_miso), .tx_valid(tx_valid), .tx_c1(tx_c1),
        .tx_c2(tx_c2), .tx_busy(tx_busy), .seu_detected(seu_detected), .mbu_detected(mbu_detected)
    );
`include "sim/ccsds_ref.vh"
`include "sim/spi_host.vh"
`include "sim/gls_sites_v52.vh"
    integer sym = 0, bad = 0, seed = 5, i, n, f, k, cd = 0, f_out = 0, f_cnt = 0, pulses = 0, lim;
    reg armed = 0, on = 0; reg [7:0] v;
    always @(posedge clk) begin
        if (tx_valid === 1'b1) begin
            if (sym >= exp_n || tx_c1 !== exp_c1[sym] || tx_c2 !== exp_c2[sym]) bad = bad + 1;
            sym = sym + 1;
        end
        if (seu_detected === 1'b1) pulses = pulses + 1;
    end
    always @(negedge clk) if (armed) begin
        if (cd == 0) begin hit(k); on = 1; armed = 0; end else cd = cd - 1;
    end
    always @(posedge clk) if (on) begin #1 unhit(k); on = 0; end
    task drain; begin repeat (4) @(posedge clk); while (tx_busy !== 1'b0 || armed) @(posedge clk); repeat (40) @(posedge clk); #1; end endtask
    task reset_all;
        begin
            rst_n = 0; tx_en = 0; spi_cs_n = 1; spi_sck = 0;
            repeat (12) @(posedge clk); #1 rst_n = 1; repeat (8) @(posedge clk); #1;
            ref_reset; sym = 0; bad = 0;
        end
    endtask
    initial begin
        spi_half = 5; reset_all; tx_en = 1;
        spi_read(8'h06, v); if (v !== 8'h52) begin $display("WHO_AM_I = %h", v); f_out = f_out + 1; end
        spi_write(8'h0F, 8'd9);
        for (f = 0; f < 40; f = f + 1) begin
            n = 1 + $unsigned($random(seed)) % 30;
            for (i = 0; i < n; i = i + 1) fr[i] = $random(seed);
            ref_frame(n); spi_frame(n); spi_cmd(8'h0A); drain;
        end
        spi_read(8'h04, v);
        $display("Netlist: 40 tramas, %0d simbolos, %0d distintos, SEU=%0d", sym, bad, v);
        if (bad != 0 || sym != exp_n || v !== 0) f_out = f_out + 1;
        spi_write(8'h0F, 8'd0);
        if (!$value$plusargs("sitios=%d", lim)) lim = N_SITES;
        for (k = 0; k < lim; k = k + 1) begin
            for (i = 0; i < 5; i = i + 1) fr[i] = $random(seed);
            ref_frame(5); pulses = 0; armed = 1; cd = 5 + $unsigned($random(seed)) % 700;
            spi_frame(5); spi_cmd(8'h0A); drain;
            if (bad != 0 || sym != exp_n) begin f_out = f_out + 1; $display("SALIDA MAL sitio %0d", k); reset_all; tx_en = 1; end
            if (pulses > 1 || (site_kind(k) == 0 && pulses != 1)) begin f_cnt = f_cnt + 1; $display("CUENTA %0d sitio %0d tipo %0d", pulses, k, site_kind(k)); end
            if (exp_n > REF_MAX - 2000) begin reset_all; tx_en = 1; end
        end
        $display("%0d golpes en el netlist: salida mal %0d | cuenta mal %0d -> %0s", lim, f_out, f_cnt, (f_out + f_cnt) ? "FALLA" : "PASS");
        $finish;
    end
endmodule
`default_nettype wire
