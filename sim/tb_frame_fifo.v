`timescale 1ns/1ps

module tb_frame_fifo;
    reg        clk = 0;
    reg        rst_n = 0;
    reg        wr_en = 0;
    reg        wr_frame_start = 0;
    reg  [7:0] wr_data = 8'd0;
    reg        rd_en = 0;

    wire       full_raw, empty_raw, rfs_raw, seu_raw;
    wire [4:0] cnt_raw;
    wire [7:0] rdata_raw;

    wire       full_tmr, empty_tmr, rfs_tmr, seu_tmr;
    wire [4:0] cnt_tmr;
    wire [7:0] rdata_tmr;

    frame_fifo_tmr #(.TMR(0)) dut_raw (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data),
        .rd_en(rd_en),
        .full(full_raw), .empty(empty_raw), .count(cnt_raw),
        .rd_frame_start(rfs_raw), .rd_data(rdata_raw), .seu_detected(seu_raw)
    );

    frame_fifo_tmr #(.TMR(1)) dut_tmr (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data),
        .rd_en(rd_en),
        .full(full_tmr), .empty(empty_tmr), .count(cnt_tmr),
        .rd_frame_start(rfs_tmr), .rd_data(rdata_tmr), .seu_detected(seu_tmr)
    );

    always #5 clk = ~clk;

    integer i;
    reg       exp_fs;
    reg [7:0] exp_d;
    integer   err_f1_ovf = 0;
    integer   err_f2_raw = 0;
    integer   err_f2_tmr = 0;
    integer   seu_hits   = 0;
    integer   err_f3_sim = 0;

    initial begin
        $dumpfile("sim/frame_fifo.vcd");
        $dumpvars(0, tb_frame_fifo);

        rst_n = 0;
        repeat (2) @(posedge clk);
        @(negedge clk);
        rst_n = 1;

        // --- FASE 1: Llenar 16 bytes + intento de overflow ---
        for (i = 0; i < 16; i = i + 1) begin
            @(negedge clk);
            wr_en          = 1'b1;
            wr_frame_start = (i == 0 || i == 8);
            wr_data        = 8'h10 + i;
            @(posedge clk);
        end

        // Byte 17 con FIFO lleno (debe descartarse)
        @(negedge clk);
        wr_en          = 1'b1;
        wr_frame_start = 1'b1;
        wr_data        = 8'hEE;
        @(posedge clk);

        @(negedge clk);
        wr_en          = 1'b0;
        wr_frame_start = 1'b0;
        #1;
        if (!full_tmr || cnt_tmr !== 5'd16) err_f1_ovf = err_f1_ovf + 1;
        $display("[FASE 1 - LLENADO/OVF] count=%0d/16 | full=%b | errores=%0d",
                 cnt_tmr, full_tmr, err_f1_ovf);

        // --- FASE 2: Impacto SEU en mem[2] y vaciado completo ---
        $display(">>> [RADIACION] Impacto SEU invirtiendo los 9 bits de mem[2] <<<");
        dut_raw.gen_single.u_single.mem[2] = dut_raw.gen_single.u_single.mem[2] ^ 9'h1FF;
        dut_tmr.gen_tmr.u_lane_a.mem[2]    = dut_tmr.gen_tmr.u_lane_a.mem[2]    ^ 9'h1FF;

        for (i = 0; i < 16; i = i + 1) begin
            @(negedge clk);
            #1;
            exp_fs = (i == 0 || i == 8);
            exp_d  = 8'h10 + i;

            if (rfs_raw !== exp_fs || rdata_raw !== exp_d) err_f2_raw = err_f2_raw + 1;
            if (rfs_tmr !== exp_fs || rdata_tmr !== exp_d) err_f2_tmr = err_f2_tmr + 1;
            if (seu_tmr)                                   seu_hits   = seu_hits + 1;

            rd_en = 1'b1;
            @(posedge clk);
        end

        @(negedge clk);
        rd_en = 1'b0;
        #1;
        $display("[FASE 2 - SEU EN FIFO] Errores SIN TMR=%0d | CON TMR=%0d | Ciclos SEU=%0d | empty=%b",
                 err_f2_raw, err_f2_tmr, seu_hits, empty_tmr);

        // --- FASE 3: Lectura/escritura simultanea con wrap-around (16 ciclos) ---
        for (i = 0; i < 4; i = i + 1) begin
            @(negedge clk);
            wr_en          = 1'b1;
            rd_en          = 1'b0;
            wr_frame_start = (i == 0);
            wr_data        = 8'hA0 + i;
            @(posedge clk);
        end

        for (i = 0; i < 16; i = i + 1) begin
            @(negedge clk);
            #1;
            exp_fs = (i == 0);
            exp_d  = 8'hA0 + i;
            if (rfs_tmr !== exp_fs || rdata_tmr !== exp_d || cnt_tmr !== 5'd4)
                err_f3_sim = err_f3_sim + 1;

            wr_en          = 1'b1;
            rd_en          = 1'b1;
            wr_frame_start = 1'b0;
            wr_data        = 8'hA4 + i;
            @(posedge clk);
        end

        for (i = 16; i < 20; i = i + 1) begin
            @(negedge clk);
            #1;
            exp_d = 8'hA0 + i;
            if (rfs_tmr !== 1'b0 || rdata_tmr !== exp_d)
                err_f3_sim = err_f3_sim + 1;

            wr_en = 1'b0;
            rd_en = 1'b1;
            @(posedge clk);
        end

        @(negedge clk);
        rd_en = 1'b0;
        #1;
        $display("[FASE 3 - R+W SIMULTANEO] Errores=%0d | empty=%b | count=%0d",
                 err_f3_sim, empty_tmr, cnt_tmr);

        if (err_f1_ovf == 0 && err_f2_raw == 1 && err_f2_tmr == 0 &&
            seu_hits == 1 && empty_tmr && err_f3_sim == 0)
            $display("\n=== PASS: FIFO de trama 16x9 + TMR verificado ===");
        else
            $display("\n=== FAIL: Revisar resultados ===");

        $finish;
    end
endmodule