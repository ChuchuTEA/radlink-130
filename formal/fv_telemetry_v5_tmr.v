`default_nettype none

module fv_telemetry_v5_tmr (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        seu_clear,
    input  wire        seu_in,
    input  wire        scrub_in,
    input  wire        mbu_in,
    input  wire [27:0] fault_mask
);
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);
    end

    wire [7:0] sc_tmr, mc_tmr, sk_tmr, sc_raw, mc_raw, sk_raw;
    wire       sr_tmr, ms_tmr, sr_raw, ms_raw;

    telemetry_v5_tmr #(.TMR(1)) u_tmr (
        .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
        .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in),
        .seu_count(sc_tmr), .mbu_count(mc_tmr), .scrub_count(sk_tmr),
        .seu_detected_reg(sr_tmr), .mbu_sticky(ms_tmr)
    );

    telemetry_v5_tmr #(.TMR(0)) u_raw (
        .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
        .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in),
        .seu_count(sc_raw), .mbu_count(mc_raw), .scrub_count(sk_raw),
        .seu_detected_reg(sr_raw), .mbu_sticky(ms_raw)
    );

    // Modelo de referencia del nucleo unico + inyeccion de fallos en rama B sobre bus SH-TMR local (28 bits)
    wire [27:0] ref_fb;
    wire [25:0] ref_ob;
    wire        ref_ls;

    telemetry_core_sh_v5 u_ref (
        .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
        .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in),
        .st_a(ref_fb), .st_b(ref_fb), .st_c(ref_fb),
        .fb_out(ref_fb), .out_bus(ref_ob), .local_seu(ref_ls)
    );

    wire [27:0] fb_a, fb_b_raw, fb_c;
    wire [27:0] fb_b = fb_b_raw ^ fault_mask;
    wire [25:0] ob_a, ob_b_raw, ob_c;
    wire        ls_a, ls_b, ls_c;

    telemetry_core_sh_v5 u_a (
        .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
        .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in),
        .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
        .fb_out(fb_a), .out_bus(ob_a), .local_seu(ls_a)
    );

    telemetry_core_sh_v5 u_b (
        .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
        .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in),
        .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
        .fb_out(fb_b_raw), .out_bus(ob_b_raw), .local_seu(ls_b)
    );

    telemetry_core_sh_v5 u_c (
        .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
        .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in),
        .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
        .fb_out(fb_c), .out_bus(ob_c), .local_seu(ls_c)
    );

    wire [25:0] ob_y;
    wire        ob_seu;
    tmr_voter_v5 #(.WIDTH(26)) u_out_v (
        .a(ob_a), .b(ob_b_raw), .c(ob_c),
        .y(ob_y), .seu_err(ob_seu)
    );

    always @(posedge clk) begin
        if (f_past_valid) begin
            // 1) Equivalencia TMR=1 vs TMR=0
            assert(sc_tmr == sc_raw);
            assert(mc_tmr == mc_raw);
            assert(sk_tmr == sk_raw);
            assert(sr_tmr == sr_raw);
            assert(ms_tmr == ms_raw);

            // 2) Lockstep inductivo + autocuracion SH-TMR en 1 ciclo con votadores locales
            assert(fb_a     == ref_fb);
            assert(fb_b_raw == ref_fb);
            assert(fb_c     == ref_fb);
            assert(ob_y     == ref_ob);

            // 3) Deteccion exacta en las 3 ramas locales ante fallo en rama B
            assert(ls_a == (fault_mask != 28'd0));
            assert(ls_b == (fault_mask != 28'd0));
            assert(ls_c == (fault_mask != 28'd0));

            // 4) Contrato de reset / clear
            if ($past(!rst_n || seu_clear)) begin
                assert(sc_tmr == 8'd0);
                assert(mc_tmr == 8'd0);
                assert(sk_tmr == 8'd0);
                assert(sr_tmr == 1'b0);
                assert(ms_tmr == 1'b0);
            end else begin
                // 5) Retencion sticky de MBU
                if ($past(ms_tmr))
                    assert(ms_tmr == 1'b1);

                // 6) Saturacion sin overflow en 0xFF
                if ($past(sc_tmr == 8'hFF))
                    assert(sc_tmr == 8'hFF);
                if ($past(mc_tmr == 8'hFF))
                    assert(mc_tmr == 8'hFF);
                if ($past(sk_tmr == 8'hFF))
                    assert(sk_tmr == 8'hFF);
            end

            cover(rst_n && sc_tmr >= 8'd3 && sk_tmr >= 8'd2 && mc_tmr >= 8'd2 && ms_tmr && (fault_mask != 28'd0));
        end
    end
endmodule

`default_nettype wire
