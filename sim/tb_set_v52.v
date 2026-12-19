`timescale 1ns/1ps
`default_nettype none
// RadLink-130 v5.2 - Pulsos transitorios (SET) en el netlist ruteado, sin retardos.
// Invierte la salida de una compuerta desde medio ciclo antes hasta despues del flanco de reloj, el caso mas
// desfavorable: un pulso real es mas corto y muchas veces no coincide con el flanco. Solo mira los pines.
module tb_set_v52;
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
`include "sim/set_sites_v52.vh"
    integer sym = 0, bad = 0, seed = 5, i, k, r, cd = 0, pulses = 0, lim, veces, espera, k0;
    integer n_mal = 0, n_aviso = 0, n_fijo = 0, n_visto = 0, total = 0;
    reg armed = 0, on = 0, mal, rec = 0; reg [7:0] tramas;
    always @(posedge clk) begin
        if (tx_valid === 1'b1) begin
            // los 6 primeros simbolos de una trama dependen de la anterior (memoria del convolucional)
            if ((sym >= 6 || !rec) && (sym >= exp_n || tx_c1 !== exp_c1[sym] || tx_c2 !== exp_c2[sym])) bad = bad + 1;
            sym = sym + 1;
        end
        if (seu_detected === 1'b1) pulses = pulses + 1;
    end
    always @(negedge clk) if (armed) begin
        if (cd == 0) begin hit(k); on = 1; armed = 0; end else cd = cd - 1;
    end
    always @(posedge clk) if (on) begin #1 unhit(k); on = 0; end
    task drain;
        begin
            espera = 0; repeat (4) @(posedge clk);
            while ((tx_busy !== 1'b0 || armed) && espera < 4000) begin @(posedge clk); espera = espera + 1; end
            repeat (40) @(posedge clk); #1;
        end
    endtask
    task reset_all;
        begin
            rst_n = 0; tx_en = 0; spi_cs_n = 1; spi_sck = 0;
            repeat (12) @(posedge clk); #1 rst_n = 1; repeat (8) @(posedge clk); #1;
            ref_reset; sym = 0; bad = 0; tx_en = 1;
        end
    endtask
    task trama; begin
        for (i = 0; i < 5; i = i + 1) fr[i] = $random(seed);
        ref_frame(5); spi_frame(5); spi_cmd(8'h0A); drain;
    end endtask
    initial begin
        spi_half = 5; reset_all;
        if (!$value$plusargs("sitios=%d", lim)) lim = N_SITES;
        if (!$value$plusargs("veces=%d", veces)) veces = 3;
        if (!$value$plusargs("desde=%d", k0)) k0 = 0;       // para repartir la campana en varios procesos
        for (k = k0; k < lim; k = k + 1) for (r = 0; r < veces; r = r + 1) begin
            pulses = 0; armed = 1; cd = 5 + $unsigned($random(seed)) % 700; total = total + 1;
            trama; mal = (bad != 0 || sym != exp_n);
            if (pulses > 0) n_visto = n_visto + 1;
            if (mal) begin
                n_mal = n_mal + 1;
                spi_read(8'h11, tramas);        // el chip aviso que esa trama salio mal?
                if (tramas[7:4] != 0) n_aviso = n_aviso + 1;
                // Sin reset: la trama siguiente, sale bien?
                rec = 1; ref_reset; sym = 0; bad = 0; trama; rec = 0;
                $display("MAL %0d %0d %0d", k, tramas[7:4] != 0, (bad != 0 || sym != exp_n));
                if (bad != 0 || sym != exp_n) n_fijo = n_fijo + 1;
                reset_all;
            end else if (exp_n > REF_MAX - 2000) reset_all;
        end
        $display("%0d pulsos en %0d compuertas: %0d alteran la trama en curso, %0d tambien la siguiente; %0d avisadas por el chip; %0d pulsos vistos por el contador", total, lim - k0, n_mal, n_fijo, n_aviso, n_visto);
        $finish;
    end
endmodule
`default_nettype wire
