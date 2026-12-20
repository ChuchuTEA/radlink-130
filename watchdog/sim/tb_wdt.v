`timescale 1ns/1ps
// Watchdog: directed cases with measured deadlines, then random ones against a model written separately
module tb_wdt;
    reg clk = 0, rst_n = 0, en = 0, win = 0, kick = 0; reg [1:0] tsel = 0;
    wire sys_rst_n, pwr_cut, warn, seu;
    always #5 clk = ~clk;
    wdt_top #(.TMR(`ifdef SIMPLE 0 `else 1 `endif)) dut (.clk(clk), .rst_n(rst_n), .en(en), .win(win), .tsel(tsel), .kick(kick),
        .sys_rst_n(sys_rst_n), .pwr_cut(pwr_cut), .warn(warn), .seu(seu));

    // ---- Model: counts whole cycles since the last event, with no prescaler and no voted registers ----
    integer t = 0, modo = 0, fallas = 0, plazo; reg m_rst = 1, m_cut = 0, m_warn = 0; reg [1:0] m_ts = 0;
    reg [5:0] p1 = 0, p2 = 0, p3 = 0, p4 = 0, f; reg kq = 1, rq = 0, flanco; integer k;
    integer errores = 0, reinicios = 0, cortes = 0, avisos = 0, n_seu = 0; reg comparar = 0; reg fin = 0;
    always @(posedge clk) begin
        for (k = 0; k < 6; k = k + 1) f[k] = (p2[k] + p3[k] + p4[k]) >= 2;
        plazo = 32 * ((modo == 0 || m_ts == 3) ? 1024 : m_ts == 2 ? 256 : m_ts == 1 ? 64 : 16);
        if (!rq || (!f[4] && modo < 2)) begin modo = 0; t = 0; fallas = 0; m_rst = 1; m_cut = 0; m_warn = 0; kq = 1; end
        else begin
            flanco = f[0] && !kq; kq = f[0]; t = t + 1; m_warn = 0;
            if (modo >= 2) begin if (t == (modo == 2 ? 8 : 64) * 32) begin modo = 0; t = 0; m_rst = 1; m_cut = 0; end end
            else if (flanco && !(f[3] && modo == 1 && t <= plazo / 4)) begin if (modo == 1) fallas = 0; modo = 1; t = 0; m_ts = f[2:1]; end
            else if (flanco || (t >= plazo && t % 32 == 0)) begin          // the deadline is checked once per tick
                m_rst = 0; t = 0; if (fallas == 3) begin modo = 3; m_cut = 1; fallas = 0; end else begin modo = 2; fallas = fallas + 1; end
            end else m_warn = (modo == 1) && (t - 1 >= plazo - plazo / 4);
        end
        rq = f[5]; p4 = p3; p3 = p2; p2 = p1; p1 = {rst_n, en, win, tsel, kick};
    end
    always @(negedge clk) if (comparar) begin
        if ({sys_rst_n, pwr_cut, warn} !== {m_rst, m_cut, m_warn}) begin
            errores = errores + 1;
            if (errores < 6) $display("t=%0t dut=%b%b%b model=%b%b%b", $time, sys_rst_n, pwr_cut, warn, m_rst, m_cut, m_warn);
        end
        if (seu) n_seu = n_seu + 1;
    end
    reg rs_q = 1, pc_q = 0; always @(negedge clk) begin
        if (comparar && rs_q && !sys_rst_n) reinicios = reinicios + 1; if (comparar && !pc_q && pwr_cut) cortes = cortes + 1; rs_q = sys_rst_n; pc_q = pwr_cut; end
    always @(posedge clk) if (warn) avisos = avisos + 1;

    integer i, j, n, semilla, t0, ok;
    task ciclos(input integer c); repeat (c) @(negedge clk); endtask
    task avisar; begin kick = 1; ciclos(6); kick = 0; end endtask
    task exigir(input cond, input [8*40:1] que); begin if (cond !== 1'b1) begin errores = errores + 1; $display("FAILED %0s", que); end end endtask
    task esperar_baja(output integer c); begin c = 0; while (sys_rst_n && c < 40000) begin @(negedge clk); c = c + 1; end end endtask
    task esperar_alta(output integer c); begin c = 0; while (!sys_rst_n && c < 40000) begin @(negedge clk); c = c + 1; end end endtask
    initial begin
        if (!$value$plusargs("seed=%d", semilla)) semilla = 1; if (!$value$plusargs("n=%d", n)) n = 1500;
        ciclos(12); comparar = 1; rst_n = 1; ciclos(12);
        // Disabled: it never bites
        ciclos(3000); exigir(sys_rst_n && !pwr_cut && reinicios == 0, "bit while disabled");
        // Start without a single kick: 1024 ticks
        en = 1; esperar_baja(j); exigir(j >= 1024 * 32 && j <= 1024 * 32 + 8, "boot deadline");
        esperar_alta(j); exigir(j == 8 * 32, "reset length");
        // The four deadlines
        for (i = 0; i < 4; i = i + 1) begin
            tsel = i; ciclos(8); avisar; ciclos(100); avisar; esperar_baja(j);
            exigir(j + 6 >= (32 * (16 << (2 * i))) && j + 6 <= (32 * (16 << (2 * i))) + 8, "deadline");
            esperar_alta(j);
        end
        // Kicks in time: it does not bite
        tsel = 1; reinicios = 0; repeat (20) begin avisar; ciclos(60 * 32); end exigir(reinicios == 0, "bit with kicks in time");
        // Window: too early bites, inside does not
        win = 1; avisar; ciclos(40 * 32); avisar; ciclos(40 * 32); avisar; exigir(reinicios == 0, "bit inside the window");
        ciclos(5 * 32); avisar; ciclos(6); exigir(reinicios == 1, "did not bite on an early kick"); win = 0;
        // Three resets without success, then it cuts the power for 64 ticks
        tsel = 0; esperar_alta(j); avisar; ciclos(64); avisar; cortes = 0;
        for (i = 0; i < 4; i = i + 1) begin esperar_baja(j); exigir(pwr_cut == (i == 3), "escalation"); esperar_alta(j); end
        exigir(j == 64 * 32 && cortes == 1, "cut length");
        // en going low does not end a cut
        avisar; ciclos(64); avisar; for (i = 0; i < 3; i = i + 1) begin esperar_baja(j); esperar_alta(j); end
        esperar_baja(j); exigir(pwr_cut, "cut"); ciclos(100); en = 0; esperar_alta(j); exigir(j == 64 * 32 - 100, "en released the cut"); en = 1; ciclos(8);
        // A kick pin stuck at 1 is not a kick
        tsel = 0; avisar; ciclos(64); kick = 1; esperar_baja(j); exigir(j < 16 * 32 + 12, "kick stuck at 1"); kick = 0;
        // A glitch of one sample on any pin does nothing (the model demands it cycle by cycle)
        esperar_alta(j); avisar; ciclos(40);
        rst_n = 0; ciclos(1); rst_n = 1; ciclos(9); en = 0; ciclos(1); en = 1; ciclos(9); kick = 1; ciclos(1); kick = 0; ciclos(9);
        exigir(dut.u_lane_a.st == 2'd1, "a glitch took it out of RUN");
        // Random
        for (i = 0; i < n; i = i + 1) begin
            case ($unsigned($random(semilla)) % 40)
                0: rst_n = 0; 1, 2: en = 0; 3, 4: win = ~win; 5, 6, 7: tsel = $random(semilla);
                8: begin ciclos($unsigned($random(semilla)) % 2000); end
                default: avisar;
            endcase
            ciclos(1 + $unsigned($random(semilla)) % ((i % 7 == 0) ? 700 : 5)); rst_n = 1; en = 1;
            ciclos($unsigned($random(semilla)) % (($unsigned($random(semilla)) % 3 == 0) ? 1500 : (400 << (tsel[0] + 1))));
        end
        $display("resets=%0d cuts=%0d warnings=%0d seu=%0d errors=%0d", reinicios, cortes, avisos, n_seu, errores);
        $display("%0s", (errores == 0 && n_seu == 0 && reinicios > 100 && cortes > 5 && avisos > 0) ? "PASS" : "FAIL");
        $finish;
    end
endmodule
