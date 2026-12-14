`default_nettype none

module fv_frame_fifo_ecc_v5 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        wr_en,
    input  wire        wr_frame_start,
    input  wire [7:0]  wr_data,
    input  wire        rd_en,
    input  wire        bist_inj_ecc,
    input  wire        bist_inj_tmr,
    input  wire [27:0] ctrl_fault_mask,
    input  wire [8:0]  ecc_test_word,
    input  wire [3:0]  ecc_flip_a,
    input  wire [3:0]  ecc_flip_b
);
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);
    end

    // 1) Equivalencia FIFO v5: TMR=1 (incluso con bist_inj_tmr activo!) vs TMR=0
    wire       full_t, empty_t, rfs_t, seu_t, mbu_t, scf_t;
    wire [4:0] cnt_t;
    wire [7:0] rdata_t;

    wire       full_r, empty_r, rfs_r, seu_r, mbu_r, scf_r;
    wire [4:0] cnt_r;
    wire [7:0] rdata_r;

    frame_fifo_ecc_v5 #(.TMR(1)) u_tmr (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data),
        .rd_en(rd_en),
        .bist_inj_ecc(bist_inj_ecc), .bist_inj_tmr(bist_inj_tmr),
        .full(full_t), .empty(empty_t), .count(cnt_t),
        .rd_frame_start(rfs_t), .rd_data(rdata_t),
        .seu_detected(seu_t), .mbu_detected(mbu_t), .scrub_fixed(scf_t)
    );

    frame_fifo_ecc_v5 #(.TMR(0)) u_raw (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data),
        .rd_en(rd_en),
        .bist_inj_ecc(bist_inj_ecc), .bist_inj_tmr(1'b0),
        .full(full_r), .empty(empty_r), .count(cnt_r),
        .rd_frame_start(rfs_r), .rd_data(rdata_r),
        .seu_detected(seu_r), .mbu_detected(mbu_r), .scrub_fixed(scf_r)
    );

    // 2) Inyeccion de fallo real (ctrl_fault_mask, 28b) en control SH-TMR con votadores locales
    wire [27:0] ref_fb;
    wire [35:0] ref_st;
    wire        ref_ls;

    fifo_ctrl_sh_core_v5 u_ref_ctrl (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
        .bist_inj_ecc(bist_inj_ecc), .bist_inj_lane(1'b0),
        .rd_ecc_word({wr_frame_start, wr_data}), .rd_ecc_sec(1'b0), .rd_ecc_ded(1'b0),
        .scrub_ecc_sec(1'b0), .scrub_ecc_ded(1'b0),
        .st_a(ref_fb), .st_b(ref_fb), .st_c(ref_fb),
        .fb_out(ref_fb), .st_out(ref_st), .local_seu(ref_ls)
    );

    wire [27:0] fb_a, fb_b_raw, fb_c;
    wire [27:0] fb_b = fb_b_raw ^ ctrl_fault_mask;
    wire [35:0] st_a, st_b, st_c;
    wire        ls_a, ls_b, ls_c;

    fifo_ctrl_sh_core_v5 u_sh_a (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
        .bist_inj_ecc(bist_inj_ecc), .bist_inj_lane(1'b0),
        .rd_ecc_word({wr_frame_start, wr_data}), .rd_ecc_sec(1'b0), .rd_ecc_ded(1'b0),
        .scrub_ecc_sec(1'b0), .scrub_ecc_ded(1'b0),
        .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
        .fb_out(fb_a), .st_out(st_a), .local_seu(ls_a)
    );

    fifo_ctrl_sh_core_v5 u_sh_b (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
        .bist_inj_ecc(bist_inj_ecc), .bist_inj_lane(1'b0),
        .rd_ecc_word({wr_frame_start, wr_data}), .rd_ecc_sec(1'b0), .rd_ecc_ded(1'b0),
        .scrub_ecc_sec(1'b0), .scrub_ecc_ded(1'b0),
        .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
        .fb_out(fb_b_raw), .st_out(st_b), .local_seu(ls_b)
    );

    fifo_ctrl_sh_core_v5 u_sh_c (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
        .bist_inj_ecc(bist_inj_ecc), .bist_inj_lane(1'b0),
        .rd_ecc_word({wr_frame_start, wr_data}), .rd_ecc_sec(1'b0), .rd_ecc_ded(1'b0),
        .scrub_ecc_sec(1'b0), .scrub_ecc_ded(1'b0),
        .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
        .fb_out(fb_c), .st_out(st_c), .local_seu(ls_c)
    );

    // 3) Prueba directa del corrector ECC v5 (code_fixed = code_in ^ one_hot_err) para SEC (1b) y DED (2b)
    wire [13:0] orig_code, sec_code, ded_code, fixed_code;
    wire [8:0]  dec_word;
    wire        sc_sec, sc_ded, rd_sec, rd_ded, mbu_sec, mbu_ded;
    wire [13:0] mbu_fixed_unused;

    ecc_enc_14_9_v5   u_ref_enc (.data_in(ecc_test_word), .code_out(orig_code));
    assign sec_code = (ecc_flip_a < 4'd14) ? (orig_code ^ (14'd1 << ecc_flip_a)) : orig_code;
    assign ded_code = (ecc_flip_a < 4'd14 && ecc_flip_b < 4'd14 && ecc_flip_a != ecc_flip_b) ?
                      (orig_code ^ (14'd1 << ecc_flip_a) ^ (14'd1 << ecc_flip_b)) : orig_code;

    ecc_scrub_14_9_v5 u_ref_sc  (.code_in(sec_code), .code_fixed(fixed_code), .sec_err(sc_sec), .ded_err(sc_ded));
    ecc_dec_14_9_v5   u_ref_dec (.code_in(sec_code), .data_out(dec_word), .sec_err(rd_sec), .ded_err(rd_ded));
    ecc_scrub_14_9_v5 u_ref_mbu (.code_in(ded_code), .code_fixed(mbu_fixed_unused), .sec_err(mbu_sec), .ded_err(mbu_ded));

    always @(posedge clk) begin
        if (f_past_valid) begin
            // Equivalencia total de pines funcionales (incluso bajo BIST TMR en u_lane_b)
            assert(full_t  == full_r);
            assert(empty_t == empty_r);
            assert(cnt_t   == cnt_r);
            assert(rfs_t   == rfs_r);
            assert(rdata_t == rdata_r);
            assert(mbu_t   == mbu_r);
            assert(scf_t   == scf_r);

            // Invariantes de ocupacion
            assert(cnt_t <= 5'd16);
            assert(full_t == (cnt_t == 5'd16));
            if (cnt_t == 5'd0)
                assert(empty_t == 1'b1);

            // BIST TMR en u_lane_b dispara seu_detected al ciclo siguiente sin corromper nada
            if ($past(rst_n && bist_inj_tmr))
                assert(seu_t == 1'b1);

            // Autocuracion SH-TMR en 1 ciclo y deteccion exacta con votadores locales
            assert(fb_a     == ref_fb);
            assert(fb_b_raw == ref_fb);
            assert(fb_c     == ref_fb);
            assert(st_a     == ref_st);
            assert(st_b     == ref_st);
            assert(st_c     == ref_st);
            assert(ls_a     == (ctrl_fault_mask != 28'd0));
            assert(ls_b     == (ctrl_fault_mask != 28'd0));
            assert(ls_c     == (ctrl_fault_mask != 28'd0));

            // Correccion directa ECC (SEC 1-bit)
            if (ecc_flip_a < 4'd14) begin
                assert(sc_sec == 1'b1);
                assert(sc_ded == 1'b0);
                assert(fixed_code == orig_code);
                assert(rd_sec == 1'b1);
                assert(rd_ded == 1'b0);
                assert(dec_word == ecc_test_word);
            end

            // Deteccion MBU (DED 2-bit)
            if (ecc_flip_a < 4'd14 && ecc_flip_b < 4'd14 && ecc_flip_a != ecc_flip_b) begin
                assert(mbu_sec == 1'b0);
                assert(mbu_ded == 1'b1);
            end

            cover(rst_n && cnt_t >= 5'd3 && !empty_t);
            cover(rst_n && scf_t);
            cover(rst_n && $past(bist_inj_tmr) && seu_t);
            cover(rst_n && (ctrl_fault_mask != 28'd0) && ls_a);
        end
    end
endmodule

`default_nettype wire
