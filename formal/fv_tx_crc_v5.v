`default_nettype none

module fv_tx_crc_v5 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        frame_start,
    input  wire        valid_in,
    input  wire [7:0]  data_in,
    input  wire        crc_init,
    input  wire [15:0] crc_fault_mask,
    input  wire [7:0]  scr_fault_mask,
    input  wire [5:0]  conv_fault_mask
);
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);
    end

    // 1) Equivalencia bit-exacta radlink_top_v5 (TMR=1) vs radlink_top_v5 (TMR=0) vs radlink_top legacy (v1-v4)
    wire rdy_t, tv_t, c1_t, c2_t, seu_tx_t;
    wire rdy_r, tv_r, c1_r, c2_r, seu_tx_r;
    wire rdy_g, tv_g, c1_g, c2_g, seu_tx_g;
    wire [7:0] seu_cnt_g_unused;

    radlink_top_v5 #(.TMR(1)) u_tx_tmr (
        .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
        .valid_in(valid_in), .data_in(data_in),
        .ready_out(rdy_t), .tx_valid(tv_t), .tx_c1(c1_t), .tx_c2(c2_t),
        .seu_detected(seu_tx_t)
    );

    radlink_top_v5 #(.TMR(0)) u_tx_raw (
        .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
        .valid_in(valid_in), .data_in(data_in),
        .ready_out(rdy_r), .tx_valid(tv_r), .tx_c1(c1_r), .tx_c2(c2_r),
        .seu_detected(seu_tx_r)
    );

    radlink_top #(.TMR(0)) u_tx_gold (
        .clk(clk), .rst_n(rst_n), .frame_start(frame_start),
        .valid_in(valid_in), .data_in(data_in), .seu_clear(1'b0),
        .ready_out(rdy_g), .tx_valid(tv_g), .tx_c1(c1_g), .tx_c2(c2_g),
        .seu_detected(seu_tx_g), .seu_count(seu_cnt_g_unused)
    );

    // 2) Equivalencia CRC-16 v5 (TMR=1 vs TMR=0 vs v3 legacy) + SH-TMR con inyeccion de fallos
    wire [15:0] crc_t, crc_r, crc_g;
    wire        crc_seu_t, crc_seu_r;

    crc16_ccitt_v5_tmr #(.TMR(1)) u_crc_tmr (
        .clk(clk), .rst_n(rst_n), .init(crc_init),
        .data_valid(valid_in), .data_in(data_in),
        .crc_out(crc_t), .seu_detected(crc_seu_t)
    );

    crc16_ccitt_v5_tmr #(.TMR(0)) u_crc_raw (
        .clk(clk), .rst_n(rst_n), .init(crc_init),
        .data_valid(valid_in), .data_in(data_in),
        .crc_out(crc_r), .seu_detected(crc_seu_r)
    );

    crc16_ccitt u_crc_gold (
        .clk(clk), .rst_n(rst_n), .init(crc_init),
        .data_valid(valid_in), .data_in(data_in),
        .crc_out(crc_g)
    );

    // Inyeccion SH-TMR en rama B de CRC-16 v5
    wire [15:0] ca, cb_raw, cc;
    wire [15:0] cb = cb_raw ^ crc_fault_mask;
    wire        cls_a, cls_b, cls_c;

    crc16_ccitt_sh_v5 u_ca (.clk(clk), .rst_n(rst_n), .init(crc_init), .data_valid(valid_in), .data_in(data_in), .st_a(ca), .st_b(cb), .st_c(cc), .crc_out(ca),     .local_seu(cls_a));
    crc16_ccitt_sh_v5 u_cb (.clk(clk), .rst_n(rst_n), .init(crc_init), .data_valid(valid_in), .data_in(data_in), .st_a(ca), .st_b(cb), .st_c(cc), .crc_out(cb_raw), .local_seu(cls_b));
    crc16_ccitt_sh_v5 u_cc (.clk(clk), .rst_n(rst_n), .init(crc_init), .data_valid(valid_in), .data_in(data_in), .st_a(ca), .st_b(cb), .st_c(cc), .crc_out(cc),     .local_seu(cls_c));

    // Inyeccion SH-TMR en rama B de Scrambler v5
    wire [7:0] sa, sb_raw, sc, s_ref;
    wire [7:0] sb = sb_raw ^ scr_fault_mask;
    wire       sv_a, sv_b, sv_c, sd_a, sd_b, sd_c, sls_a, sls_b, sls_c, s_ref_v, s_ref_d, s_ref_ls;

    scrambler_sh_v5 u_sref (.clk(clk), .rst_n(rst_n), .frame_start(frame_start), .valid_in(valid_in), .data_in(data_in[0]), .st_a(s_ref), .st_b(s_ref), .st_c(s_ref), .lfsr(s_ref), .valid_out(s_ref_v), .data_out(s_ref_d), .local_seu(s_ref_ls));
    scrambler_sh_v5 u_sa   (.clk(clk), .rst_n(rst_n), .frame_start(frame_start), .valid_in(valid_in), .data_in(data_in[0]), .st_a(sa), .st_b(sb), .st_c(sc), .lfsr(sa),     .valid_out(sv_a), .data_out(sd_a), .local_seu(sls_a));
    scrambler_sh_v5 u_sb   (.clk(clk), .rst_n(rst_n), .frame_start(frame_start), .valid_in(valid_in), .data_in(data_in[0]), .st_a(sa), .st_b(sb), .st_c(sc), .lfsr(sb_raw), .valid_out(sv_b), .data_out(sd_b), .local_seu(sls_b));
    scrambler_sh_v5 u_sc   (.clk(clk), .rst_n(rst_n), .frame_start(frame_start), .valid_in(valid_in), .data_in(data_in[0]), .st_a(sa), .st_b(sb), .st_c(sc), .lfsr(sc),     .valid_out(sv_c), .data_out(sd_c), .local_seu(sls_c));

    // Inyeccion SH-TMR en rama B de Conv Encoder v5
    wire [5:0] ka, kb_raw, kc, k_ref;
    wire [5:0] kb = kb_raw ^ conv_fault_mask;
    wire       kv_a, kv_b, kv_c, k1_a, k1_b, k1_c, k2_a, k2_b, k2_c, kls_a, kls_b, kls_c;
    wire       k_ref_v, k_ref_1, k_ref_2, k_ref_ls;

    conv_encoder_sh_v5 u_kref (.clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in[0]), .st_a(k_ref), .st_b(k_ref), .st_c(k_ref), .shift_reg(k_ref), .valid_out(k_ref_v), .c1_out(k_ref_1), .c2_out(k_ref_2), .local_seu(k_ref_ls));
    conv_encoder_sh_v5 u_ka   (.clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in[0]), .st_a(ka), .st_b(kb), .st_c(kc), .shift_reg(ka),     .valid_out(kv_a), .c1_out(k1_a), .c2_out(k2_a), .local_seu(kls_a));
    conv_encoder_sh_v5 u_kb   (.clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in[0]), .st_a(ka), .st_b(kb), .st_c(kc), .shift_reg(kb_raw), .valid_out(kv_b), .c1_out(k1_b), .c2_out(k2_b), .local_seu(kls_b));
    conv_encoder_sh_v5 u_kc   (.clk(clk), .rst_n(rst_n), .valid_in(valid_in), .data_in(data_in[0]), .st_a(ka), .st_b(kb), .st_c(kc), .shift_reg(kc),     .valid_out(kv_c), .c1_out(k1_c), .c2_out(k2_c), .local_seu(kls_c));

    always @(posedge clk) begin
        if (f_past_valid) begin
            // 1) Equivalencia TX v5 == TX legacy (alineacion CCSDS 100% intacta)
            assert({rdy_t, tv_t, c1_t, c2_t} == {rdy_r, tv_r, c1_r, c2_r});
            assert({rdy_t, tv_t, c1_t, c2_t} == {rdy_g, tv_g, c1_g, c2_g});
            assert(seu_tx_t == 1'b0);

            // 2) Equivalencia CRC-16 v5 == legacy + SH-TMR en 1 ciclo
            assert(crc_t == crc_r);
            assert(crc_t == crc_g);
            assert(crc_seu_t == 1'b0);
            assert(ca == crc_g);
            assert(cb_raw == crc_g);
            assert(cc == crc_g);
            assert(cls_a == (crc_fault_mask != 16'd0));

            // 3) Autocuracion SH-TMR Scrambler v5 en 1 ciclo
            assert(sa == s_ref && sb_raw == s_ref && sc == s_ref);
            assert(sv_a == s_ref_v && sd_a == s_ref_d);
            assert(sls_a == (scr_fault_mask != 8'd0));

            // 4) Autocuracion SH-TMR Conv Encoder v5 en 1 ciclo
            assert(ka == k_ref && kb_raw == k_ref && kc == k_ref);
            assert(kv_a == k_ref_v && k1_a == k_ref_1 && k2_a == k_ref_2);
            assert(kls_a == (conv_fault_mask != 6'd0));

            cover(rst_n && tv_t && (crc_fault_mask != 16'd0) && (scr_fault_mask != 8'd0) && (conv_fault_mask != 6'd0));
        end
    end
endmodule

`default_nettype wire
