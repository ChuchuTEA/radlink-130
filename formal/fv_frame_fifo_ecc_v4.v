`default_nettype none

module fv_frame_fifo_ecc_v4 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        wr_en,
    input  wire        wr_frame_start,
    input  wire [7:0]  wr_data,
    input  wire        rd_en,
    input  wire [16:0] ctrl_fault_mask,
    input  wire [8:0]  scrub_test_word,
    input  wire [3:0]  scrub_flip_bit
);
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);
    end

    // 1) Equivalencia FIFO v4: TMR=1 vs TMR=0
    wire       full_t, empty_t, rfs_t, seu_t, mbu_t, scf_t;
    wire [4:0] cnt_t;
    wire [7:0] rdata_t;

    wire       full_r, empty_r, rfs_r, seu_r, mbu_r, scf_r;
    wire [4:0] cnt_r;
    wire [7:0] rdata_r;

    frame_fifo_ecc_v4 #(.TMR(1)) u_tmr (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data),
        .rd_en(rd_en),
        .full(full_t), .empty(empty_t), .count(cnt_t),
        .rd_frame_start(rfs_t), .rd_data(rdata_t),
        .seu_detected(seu_t), .mbu_detected(mbu_t), .scrub_fixed(scf_t)
    );

    frame_fifo_ecc_v4 #(.TMR(0)) u_raw (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data),
        .rd_en(rd_en),
        .full(full_r), .empty(empty_r), .count(cnt_r),
        .rd_frame_start(rfs_r), .rd_data(rdata_r),
        .seu_detected(seu_r), .mbu_detected(mbu_r), .scrub_fixed(scf_r)
    );

    // 2) Inyeccion de fallo real (ctrl_fault_mask) en control Self-Healing TMR (17 bits)
    //    Se inyecta un fallo arbitrario en rama B sobre el lazo realimentado votado.
    wire [3:0] ref_wr, ref_rd, ref_sc;
    wire [4:0] ref_cnt;

    fifo_ctrl_sh_core u_ref_ctrl (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
        .voted_wr_ptr(ref_wr), .voted_rd_ptr(ref_rd),
        .voted_cnt(ref_cnt), .voted_scrub_ptr(ref_sc),
        .wr_ptr(ref_wr), .rd_ptr(ref_rd), .cnt(ref_cnt), .scrub_ptr(ref_sc)
    );

    wire [3:0] f_wra, f_wrb, f_wrc;
    wire [3:0] f_rda, f_rdb, f_rdc;
    wire [4:0] f_cnta, f_cntb, f_cntc;
    wire [3:0] f_sca, f_scb, f_scc;

    wire [16:0] ref_ctrl_bus = {ref_wr, ref_rd, ref_cnt, ref_sc};
    wire [16:0] f_bus_a      = {f_wra, f_rda, f_cnta, f_sca};
    wire [16:0] f_bus_b_raw  = {f_wrb, f_rdb, f_cntb, f_scb};
    wire [16:0] f_bus_b      = f_bus_b_raw ^ ctrl_fault_mask;
    wire [16:0] f_bus_c      = {f_wrc, f_rdc, f_cntc, f_scc};
    wire [16:0] f_bus_y, f_bus_seu;

    genvar g;
    generate
        for (g = 0; g < 17; g = g + 1) begin : gen_fv_ctrl_vote
            tmr_voter u_fv_v (
                .a(f_bus_a[g]), .b(f_bus_b[g]), .c(f_bus_c[g]),
                .y(f_bus_y[g]), .seu_err(f_bus_seu[g])
            );
        end
    endgenerate

    wire [3:0] voted_wr  = f_bus_y[16:13];
    wire [3:0] voted_rd  = f_bus_y[12:9];
    wire [4:0] voted_cnt = f_bus_y[8:4];
    wire [3:0] voted_sc  = f_bus_y[3:0];

    fifo_ctrl_sh_core u_sh_a (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
        .voted_wr_ptr(voted_wr), .voted_rd_ptr(voted_rd),
        .voted_cnt(voted_cnt), .voted_scrub_ptr(voted_sc),
        .wr_ptr(f_wra), .rd_ptr(f_rda), .cnt(f_cnta), .scrub_ptr(f_sca)
    );

    fifo_ctrl_sh_core u_sh_b (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
        .voted_wr_ptr(voted_wr), .voted_rd_ptr(voted_rd),
        .voted_cnt(voted_cnt), .voted_scrub_ptr(voted_sc),
        .wr_ptr(f_wrb), .rd_ptr(f_rdb), .cnt(f_cntb), .scrub_ptr(f_scb)
    );

    fifo_ctrl_sh_core u_sh_c (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
        .voted_wr_ptr(voted_wr), .voted_rd_ptr(voted_rd),
        .voted_cnt(voted_cnt), .voted_scrub_ptr(voted_sc),
        .wr_ptr(f_wrc), .rd_ptr(f_rdc), .cnt(f_cntc), .scrub_ptr(f_scc)
    );

    // 3) Prueba de lazo de scrubbing ECC (14,9) para cualquier 1-bit flip en los 14 bits
    wire [13:0] orig_code, bad_code, fixed_code;
    wire [8:0]  dec_word;
    wire        dec_sec, dec_ded;

    ecc_enc_14_9 u_ref_enc (.data_in(scrub_test_word), .code_out(orig_code));
    assign bad_code = (scrub_flip_bit < 4'd14) ? (orig_code ^ (14'd1 << scrub_flip_bit)) : orig_code;
    ecc_dec_14_9 u_ref_dec (.code_in(bad_code), .data_out(dec_word), .sec_err(dec_sec), .ded_err(dec_ded));
    ecc_enc_14_9 u_ref_reenc (.data_in(dec_word), .code_out(fixed_code));

    always @(posedge clk) begin
        if (f_past_valid) begin
            // Equivalencia de pines
            assert(full_t  == full_r);
            assert(empty_t == empty_r);
            assert(cnt_t   == cnt_r);
            assert(rfs_t   == rfs_r);
            assert(rdata_t == rdata_r);
            assert(seu_t   == 1'b0);
            assert(mbu_t   == 1'b0);
            assert(scf_t   == 1'b0);

            // Invariantes de ocupacion
            assert(cnt_t <= 5'd16);
            assert(full_t  == (cnt_t == 5'd16));
            assert(empty_t == (cnt_t == 5'd0));

            // Inmunidad y autocuracion SH-TMR ante fallo arbitrario en rama B
            assert(f_bus_a     == ref_ctrl_bus);
            assert(f_bus_b_raw == ref_ctrl_bus);
            assert(f_bus_c     == ref_ctrl_bus);
            assert(f_bus_y     == ref_ctrl_bus);
            assert(voted_cnt   == cnt_r);
            assert((|f_bus_seu) == (ctrl_fault_mask != 17'd0));

            // Lazo de scrubbing: reconstruccion exacta del codeword tras cualquier SEU
            if (scrub_flip_bit < 4'd14) begin
                assert(dec_sec == 1'b1);
                assert(dec_ded == 1'b0);
                assert(dec_word == scrub_test_word);
                assert(fixed_code == orig_code);
            end

            cover(rst_n && cnt_t == 5'd4);
            cover(rst_n && cnt_t >= 5'd2 && (ctrl_fault_mask != 17'd0) && (|f_bus_seu));
        end
    end
endmodule

`default_nettype wire
