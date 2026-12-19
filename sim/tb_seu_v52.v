`timescale 1ns/1ps
`default_nettype none
// RadLink-130 v5.2 - Campana de inyeccion: un golpe en cada flip-flop del chip, uno por vez.
// Fase 0: en reposo, con la trama esperando en la FIFO. Fase 1: en un ciclo al azar mientras
// entra por SPI y sale por TX. En cada caso se comprueba que:
//   (1) los simbolos transmitidos sean iguales a la referencia,
//   (2) a los 40 ciclos no quede ninguna diferencia entre ramas (se curo),
//   (3) la cuenta de SEU suba 1 y solo 1 (0 o 1 en sincronizadores, memoria vacia y registro del scrubber).
module tb_seu_v52;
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
`include "sim/seu_sites_v52.vh"

    integer sym = 0, bad = 0, seed = 52, k, i, phase, t_hit, reps, rep;
    integer f_out = 0, f_heal = 0, f_cnt = 0, runs = 0, hist [0:3];
    reg [7:0] c0, c1;
    reg       armed = 0;
    integer   cd = 0;
    wire stuck = |dut.dis;

    always @(posedge clk) if (tx_valid === 1'b1) begin
        if (sym >= exp_n || tx_c1 !== exp_c1[sym] || tx_c2 !== exp_c2[sym]) bad = bad + 1;
        sym = sym + 1;
    end
    // El golpe cae a mitad de ciclo, lejos del flanco
    always @(negedge clk) if (armed) begin
        if (cd == 0) begin flip(k); armed = 0; t_hit = $time; end
        else cd = cd - 1;
    end

    task reset_all;
        begin
            rst_n = 0; tx_en = 0; spi_cs_n = 1; spi_sck = 0;
            repeat (6) @(posedge clk); #1 rst_n = 1; repeat (6) @(posedge clk); #1;
            ref_reset; sym = 0; bad = 0;
        end
    endtask

    initial begin
        if (!$value$plusargs("reps=%d", reps)) reps = 1;
        spi_half = 5;
        for (i = 0; i < 4; i = i + 1) hist[i] = 0;
        reset_all;
        for (rep = 0; rep < reps; rep = rep + 1)
        for (phase = 0; phase < 2; phase = phase + 1)
            for (k = 0; k < N_SITES; k = k + 1) begin
                for (i = 0; i < 5; i = i + 1) fr[i] = $random(seed);
                ref_frame(5);
                c0 = dut.u_lane_a.seu_count;
                if (phase == 0) begin
                    spi_frame(5); spi_cmd(8'h0A);
                    armed = 1; cd = 2; repeat (45) @(posedge clk); #1;
                    if (stuck !== 1'b0) begin f_heal = f_heal + 1; $display("NO SE CURA sitio %0d", k); end
                    tx_en = 1;
                end else begin
                    tx_en = 1; armed = 1; cd = 5 + $unsigned($random(seed)) % 700;
                    spi_frame(5); spi_cmd(8'h0A);
                end
                while (tx_busy || armed) @(posedge clk);
                repeat (45) @(posedge clk); #1;
                tx_en = 0;
                c1 = dut.u_lane_a.seu_count - c0;
                runs = runs + 1;
                if (stuck !== 1'b0) begin f_heal = f_heal + 1; $display("NO SE CURA sitio %0d fase %0d", k, phase); end
                if (bad != 0 || sym != exp_n) begin
                    f_out = f_out + 1; $display("SALIDA MAL sitio %0d fase %0d", k, phase); reset_all;
                end
                if (c1 > 1 || (site_kind(k) == 0 && c1 != 1)) begin
                    f_cnt = f_cnt + 1; $display("CUENTA %0d sitio %0d tipo %0d fase %0d", c1, k, site_kind(k), phase);
                end
                if ((f_out + f_heal + f_cnt) != 0 && $test$plusargs("corta")) begin $display("-> FALLA"); $finish; end
                if (dut.u_lane_a.seu_count > 200) begin spi_cmd(8'h05); repeat (4) @(posedge clk); #1; end
                if (exp_n > REF_MAX - 2000) begin ref_reset; sym = 0; reset_all; end
            end
        $display("%0d golpes en %0d flip-flops: salida mal %0d | sin curar %0d | cuenta mal %0d -> %0s",
                 runs, N_SITES, f_out, f_heal, f_cnt, (f_out + f_heal + f_cnt) ? "FALLA" : "PASS");
        $finish;
    end
endmodule
`default_nettype wire
