`default_nettype none

module fv_telemetry_v4_tmr (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        seu_clear,
    input  wire        seu_in,
    input  wire        mbu_in,
    input  wire [17:0] fault_mask
);
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);
    end

    wire [7:0] sc_tmr, mc_tmr, sc_raw, mc_raw;
    wire       sr_tmr, ms_tmr, sr_raw, ms_raw;

    telemetry_v4_tmr #(.TMR(1)) u_tmr (
        .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
        .seu_in(seu_in), .mbu_in(mbu_in),
        .seu_count(sc_tmr), .mbu_count(mc_tmr),
        .seu_detected_reg(sr_tmr), .mbu_sticky(ms_tmr)
    );

    telemetry_v4_tmr #(.TMR(0)) u_raw (
        .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
        .seu_in(seu_in), .mbu_in(mbu_in),
        .seu_count(sc_raw), .mbu_count(mc_raw),
        .seu_detected_reg(sr_raw), .mbu_sticky(ms_raw)
    );

    // Inyeccion de fallo en rama B sobre el bus realimentado SH-TMR de 18 bits
    wire [7:0] sc_a, sc_b, sc_c, mc_a, mc_b, mc_c;
    wire       sr_a, sr_b, sr_c, ms_a, ms_b, ms_c;

    wire [17:0] ref_bus  = {sc_raw, mc_raw, sr_raw, ms_raw};
    wire [17:0] ba       = {sc_a, mc_a, sr_a, ms_a};
    wire [17:0] bb_clean = {sc_b, mc_b, sr_b, ms_b};
    wire [17:0] bb       = bb_clean ^ fault_mask;
    wire [17:0] bc       = {sc_c, mc_c, sr_c, ms_c};
    wire [17:0] by, bseu;

    genvar g;
    generate
        for (g = 0; g < 18; g = g + 1) begin : gen_v
            tmr_voter u_v (
                .a(ba[g]), .b(bb[g]), .c(bc[g]),
                .y(by[g]), .seu_err(bseu[g])
            );
        end
    endgenerate

    wire [7:0] voted_sc = by[17:10];
    wire [7:0] voted_mc = by[9:2];
    wire       voted_sr = by[1];
    wire       voted_ms = by[0];
    wire       seu_det_inj = voted_sr | (|bseu);

    telemetry_core_sh u_a (
        .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
        .seu_in(seu_in), .mbu_in(mbu_in),
        .voted_seu_count(voted_sc), .voted_mbu_count(voted_mc), .voted_mbu_sticky(voted_ms),
        .seu_count(sc_a), .mbu_count(mc_a), .seu_reg(sr_a), .mbu_sticky(ms_a)
    );

    telemetry_core_sh u_b (
        .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
        .seu_in(seu_in), .mbu_in(mbu_in),
        .voted_seu_count(voted_sc), .voted_mbu_count(voted_mc), .voted_mbu_sticky(voted_ms),
        .seu_count(sc_b), .mbu_count(mc_b), .seu_reg(sr_b), .mbu_sticky(ms_b)
    );

    telemetry_core_sh u_c (
        .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
        .seu_in(seu_in), .mbu_in(mbu_in),
        .voted_seu_count(voted_sc), .voted_mbu_count(voted_mc), .voted_mbu_sticky(voted_ms),
        .seu_count(sc_c), .mbu_count(mc_c), .seu_reg(sr_c), .mbu_sticky(ms_c)
    );

    always @(posedge clk) begin
        if (f_past_valid) begin
            // 1) Equivalencia TMR=1 vs TMR=0
            assert(sc_tmr == sc_raw);
            assert(mc_tmr == mc_raw);
            assert(sr_tmr == sr_raw);
            assert(ms_tmr == ms_raw);

            // 2) Invariante inductivo de lockstep + autocuracion SH-TMR en 1 ciclo
            assert(ba       == ref_bus);
            assert(bb_clean == ref_bus);
            assert(bc       == ref_bus);

            // 3) Inmunidad y deteccion exacta ante fallo arbitrario en rama B
            assert(by == ref_bus);
            assert((|bseu) == (fault_mask != 18'd0));
            assert(seu_det_inj == (sr_raw || (fault_mask != 18'd0)));

            // 4) Contrato de reset / clear
            if ($past(!rst_n || seu_clear)) begin
                assert(sc_tmr == 8'd0);
                assert(mc_tmr == 8'd0);
                assert(sr_tmr == 1'b0);
                assert(ms_tmr == 1'b0);
            end else begin
                // 5) Salida registrada coincide con entrada del ciclo previo
                assert(sr_tmr == $past(seu_in));

                // 6) Retencion sticky de MBU
                if ($past(ms_tmr || mbu_in))
                    assert(ms_tmr == 1'b1);

                // 7) Saturacion sin overflow en 0xFF
                if ($past(sc_tmr == 8'hFF))
                    assert(sc_tmr == 8'hFF);
                if ($past(mc_tmr == 8'hFF))
                    assert(mc_tmr == 8'hFF);
            end

            cover(rst_n && sc_tmr >= 8'd3 && mc_tmr >= 8'd2 && ms_tmr && (fault_mask != 18'd0));
        end
    end
endmodule

`default_nettype wire
