`default_nettype none

// RadLink-130 v5.0 - Nucleo de control FIFO + Prefetch + Scrubber S1 en SH-TMR con votador local
// Todo el estado de control, registro de prefetch (out_valid, out_word) y control S1 (s1_valid, s1_sec, s1_ded, s1_addr)
// reside dentro de u_lane_a/b/c con votador local para garantizar 0 SPOF.
(* keep_hierarchy *)
module fifo_ctrl_sh_core_v5 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        wr_en,
    input  wire        rd_en,
    input  wire        bist_inj_ecc,
    input  wire        bist_inj_lane,
    input  wire [8:0]  rd_ecc_word,
    input  wire        rd_ecc_sec,
    input  wire        rd_ecc_ded,
    input  wire        scrub_ecc_sec,
    input  wire        scrub_ecc_ded,
    input  wire [27:0] st_a,
    input  wire [27:0] st_b,
    input  wire [27:0] st_c,
    output wire [27:0] fb_out,
    output wire [35:0] st_out,
    output wire        local_seu
);
    reg [3:0] wr_ptr;
    reg [3:0] rd_ptr;
    reg [4:0] mem_cnt;
    reg [3:0] scrub_ptr;
    reg       out_valid;
    reg [8:0] out_word;
    reg       out_sec;
    reg       out_ded;
    reg       s1_valid;
    reg       s1_sec;
    reg       s1_ded;
    reg [3:0] s1_addr;

    assign fb_out = {
        wr_ptr, rd_ptr, mem_cnt, scrub_ptr,
        out_valid, out_word, out_ded
    };

    assign st_out = {
        wr_ptr, rd_ptr, mem_cnt, scrub_ptr,
        out_valid, out_word, out_sec, out_ded,
        s1_valid, s1_sec, s1_ded, s1_addr
    };

    wire [27:0] voted_st;
    tmr_voter_v5 #(.WIDTH(28)) u_local_vote (
        .a       (st_a),
        .b       (st_b),
        .c       (st_c),
        .y       (voted_st),
        .seu_err (local_seu)
    );

    wire [3:0] v_wr_ptr    = voted_st[27:24];
    wire [3:0] v_rd_ptr    = voted_st[23:20];
    wire [4:0] v_mem_cnt   = voted_st[19:15];
    wire [3:0] v_scrub_ptr = voted_st[14:11];
    wire       v_out_valid = voted_st[10];
    wire [8:0] v_out_word  = voted_st[9:1];
    wire       v_out_ded   = voted_st[0];

    wire [4:0] v_total_cnt = v_mem_cnt + {4'd0, v_out_valid};
    wire       v_full      = (v_total_cnt == 5'd16);
    wire       do_wr       = wr_en && !v_full;
    wire       do_rd       = rd_en && v_out_valid;
    wire       do_mem_pop  = (v_mem_cnt != 5'd0) && (!v_out_valid || do_rd);

    // Ventana circular de validez en mem[]: 0 FFs extra sin TMR
    wire [3:0] scrub_dist       = v_scrub_ptr - v_rd_ptr;
    wire       scrub_slot_valid = (v_mem_cnt != 5'd0) && ({1'b0, scrub_dist} < v_mem_cnt);
    wire       bist_hit_scrub   = bist_inj_ecc && !do_wr && (v_mem_cnt != 5'd0) &&
                                  ((v_wr_ptr - 4'd1) == v_scrub_ptr);
    wire       s1_hazard        = (do_wr && (v_wr_ptr == v_scrub_ptr)) ||
                                  (do_mem_pop && (v_rd_ptr == v_scrub_ptr)) ||
                                  bist_hit_scrub;

    reg [4:0] next_mem_cnt;
    always @(*) begin
        case ({do_wr, do_mem_pop})
            2'b10:   next_mem_cnt = v_mem_cnt + 5'd1;
            2'b01:   next_mem_cnt = v_mem_cnt - 5'd1;
            default: next_mem_cnt = v_mem_cnt;
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr    <= 4'd0;
            rd_ptr    <= 4'd0;
            mem_cnt   <= 5'd0;
            scrub_ptr <= 4'd0;
            out_valid <= 1'b0;
            out_word  <= 9'd0;
            out_sec   <= 1'b0;
            out_ded   <= 1'b0;
            s1_valid  <= 1'b0;
            s1_sec    <= 1'b0;
            s1_ded    <= 1'b0;
            s1_addr   <= 4'd0;
        end else begin
            wr_ptr    <= do_wr      ? (v_wr_ptr + 4'd1) : v_wr_ptr;
            rd_ptr    <= do_mem_pop ? (v_rd_ptr + 4'd1) : v_rd_ptr;
            mem_cnt   <= next_mem_cnt ^ (bist_inj_lane ? 5'b00001 : 5'b00000);
            scrub_ptr <= v_scrub_ptr + 4'd1;

            // Registro prefetch de salida (FWFT registrado, 0 combinacional hacia u_tx)
            if (do_mem_pop) begin
                out_valid <= 1'b1;
                out_word  <= rd_ecc_word;
                out_sec   <= rd_ecc_sec;
                out_ded   <= rd_ecc_ded;
            end else if (do_rd) begin
                out_valid <= 1'b0;
                out_word  <= 9'd0;
                out_sec   <= 1'b0;
                out_ded   <= 1'b0;
            end else begin
                out_valid <= v_out_valid;
                out_word  <= v_out_word;
                out_sec   <= 1'b0;
                out_ded   <= v_out_ded;
            end

            // Etapa S1 del scrubber inteligente (control y direccion en SH-TMR)
            s1_valid <= scrub_slot_valid && !s1_hazard;
            s1_sec   <= scrub_ecc_sec;
            s1_ded   <= scrub_ecc_ded;
            s1_addr  <= v_scrub_ptr;
        end
    end
endmodule

// RadLink-130 v5.0 - FIFO 16x9 Hibrido Endurecido
// ECC SECDED (14,9) con correccion directa + Scrubber inteligente pipelined (S1/S2)
// + Prefetch registrado en SH-TMR + Votadores locales + BIST ECC/TMR
module frame_fifo_ecc_v5 #(
    parameter integer TMR = 1
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       wr_en,
    input  wire       wr_frame_start,
    input  wire [7:0] wr_data,
    input  wire       rd_en,
    input  wire       bist_inj_ecc,
    input  wire       bist_inj_tmr,
    output wire       full,
    output wire       empty,
    output wire [4:0] count,
    output wire       rd_frame_start,
    output wire [7:0] rd_data,
    output wire       seu_detected,
    output wire       mbu_detected,
    output wire       scrub_fixed
);
    wire [35:0] st_y;
    wire        ctrl_seu;

    wire [3:0] wr_ptr    = st_y[35:32];
    wire [3:0] rd_ptr    = st_y[31:28];
    wire [4:0] mem_cnt   = st_y[27:23];
    wire [3:0] scrub_ptr = st_y[22:19];
    wire       out_valid = st_y[18];
    wire [8:0] out_word  = st_y[17:9];
    wire       out_sec   = st_y[8];
    wire       out_ded   = st_y[7];
    wire       s1_valid  = st_y[6];
    wire       s1_sec    = st_y[5];
    wire       s1_ded    = st_y[4];
    wire [3:0] s1_addr   = st_y[3:0];

    wire [4:0] total_cnt  = mem_cnt + {4'd0, out_valid};
    assign full           = (total_cnt == 5'd16);
    assign empty          = !out_valid;
    assign count          = total_cnt;
    assign rd_frame_start = out_word[8];
    assign rd_data        = out_word[7:0];

    wire do_wr      = wr_en && !full;
    wire do_rd      = rd_en && out_valid;
    wire do_mem_pop = (mem_cnt != 5'd0) && (!out_valid || do_rd);

    // Matriz ECC 16x14 + registro de codeword reparado de S1->S2 (protegido por ECC)
    reg [13:0] mem [0:15];
    reg [13:0] s1_code_fixed;

    // Codificador ECC en escritura
    wire [13:0] wr_code;
    ecc_enc_14_9_v5 u_ecc_enc (
        .data_in  ({wr_frame_start, wr_data}),
        .code_out (wr_code)
    );

    // Decodificador ECC de lectura (alimenta el registro prefetch dentro de u_lane_a/b/c)
    wire [13:0] rd_code = mem[rd_ptr];
    wire [8:0]  rd_ecc_word;
    wire        rd_ecc_sec;
    wire        rd_ecc_ded;

    ecc_dec_14_9_v5 u_ecc_dec (
        .code_in  (rd_code),
        .data_out (rd_ecc_word),
        .sec_err  (rd_ecc_sec),
        .ded_err  (rd_ecc_ded)
    );

    // Corrector directo ECC del scrubber (Etapa S1: code_fixed = code_in ^ one_hot_err sin re-codificar)
    wire [13:0] scrub_code = mem[scrub_ptr];
    wire [13:0] scrub_code_fixed;
    wire        scrub_ecc_sec;
    wire        scrub_ecc_ded;

    ecc_scrub_14_9_v5 u_scrub_dec (
        .code_in    (scrub_code),
        .code_fixed (scrub_code_fixed),
        .sec_err    (scrub_ecc_sec),
        .ded_err    (scrub_ecc_ded)
    );

    // Instanciacion SH-TMR con votadores locales dentro de u_lane_a/b/c
    generate
        if (TMR == 1) begin : gen_ctrl_tmr
            wire [27:0] fb_a, fb_b, fb_c;
            wire [35:0] st_a, st_b, st_c;
            wire        ls_a, ls_b, ls_c;
            wire        out_seu;

            (* keep_hierarchy *)
            fifo_ctrl_sh_core_v5 u_lane_a (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .bist_inj_ecc(bist_inj_ecc), .bist_inj_lane(1'b0),
                .rd_ecc_word(rd_ecc_word), .rd_ecc_sec(rd_ecc_sec), .rd_ecc_ded(rd_ecc_ded),
                .scrub_ecc_sec(scrub_ecc_sec), .scrub_ecc_ded(scrub_ecc_ded),
                .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
                .fb_out(fb_a), .st_out(st_a), .local_seu(ls_a)
            );

            (* keep_hierarchy *)
            fifo_ctrl_sh_core_v5 u_lane_b (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .bist_inj_ecc(bist_inj_ecc), .bist_inj_lane(bist_inj_tmr),
                .rd_ecc_word(rd_ecc_word), .rd_ecc_sec(rd_ecc_sec), .rd_ecc_ded(rd_ecc_ded),
                .scrub_ecc_sec(scrub_ecc_sec), .scrub_ecc_ded(scrub_ecc_ded),
                .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
                .fb_out(fb_b), .st_out(st_b), .local_seu(ls_b)
            );

            (* keep_hierarchy *)
            fifo_ctrl_sh_core_v5 u_lane_c (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .bist_inj_ecc(bist_inj_ecc), .bist_inj_lane(1'b0),
                .rd_ecc_word(rd_ecc_word), .rd_ecc_sec(rd_ecc_sec), .rd_ecc_ded(rd_ecc_ded),
                .scrub_ecc_sec(scrub_ecc_sec), .scrub_ecc_ded(scrub_ecc_ded),
                .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
                .fb_out(fb_c), .st_out(st_c), .local_seu(ls_c)
            );

            tmr_voter_v5 #(.WIDTH(36)) u_out_vote (
                .a(st_a), .b(st_b), .c(st_c),
                .y(st_y), .seu_err(out_seu)
            );

            assign ctrl_seu = ls_a | ls_b | ls_c | out_seu;
        end else begin : gen_ctrl_raw
            wire [27:0] fb_s;
            wire [35:0] st_s;
            wire        ls_unused;

            fifo_ctrl_sh_core_v5 u_ctrl_raw (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .bist_inj_ecc(bist_inj_ecc), .bist_inj_lane(1'b0),
                .rd_ecc_word(rd_ecc_word), .rd_ecc_sec(rd_ecc_sec), .rd_ecc_ded(rd_ecc_ded),
                .scrub_ecc_sec(scrub_ecc_sec), .scrub_ecc_ded(scrub_ecc_ded),
                .st_a(fb_s), .st_b(fb_s), .st_c(fb_s),
                .fb_out(fb_s), .st_out(st_s), .local_seu(ls_unused)
            );

            assign st_y     = st_s;
            assign ctrl_seu = 1'b0;
        end
    endgenerate

    // Etapa S2 del scrubber: proteccion de hazards si s1_addr dejo de ser valido entre t y t+1
    wire [3:0] s2_dist       = s1_addr - rd_ptr;
    wire       s2_slot_valid = (mem_cnt != 5'd0) && ({1'b0, s2_dist} < mem_cnt);
    wire       s2_pop_coll   = do_mem_pop && (rd_ptr == s1_addr);
    wire       do_bist_ecc   = bist_inj_ecc && !do_wr && (mem_cnt != 5'd0);
    wire       do_scrub_s2   = s1_valid && s1_sec && s2_slot_valid &&
                               !do_wr && !do_bist_ecc && !s2_pop_coll;
    wire       scrub_mbu     = s1_valid && s1_ded && s2_slot_valid;

    wire [3:0] bist_target_addr = wr_ptr - 4'd1;

    integer i;
    always @(posedge clk) begin
        if (!rst_n) begin
            for (i = 0; i < 16; i = i + 1)
                mem[i] <= 14'd0;
            s1_code_fixed <= 14'd0;
        end else begin
            s1_code_fixed <= scrub_code_fixed;

            if (do_wr) begin
                mem[wr_ptr] <= wr_code;
            end else if (do_bist_ecc) begin
                // BIST controlado: invierte 1 bit de datos (d0 = bit 3) del ultimo slot valido en mem[]
                mem[bist_target_addr] <= mem[bist_target_addr] ^ 14'h0008;
            end else if (do_scrub_s2) begin
                mem[s1_addr] <= s1_code_fixed;
            end
        end
    end

    assign scrub_fixed  = do_scrub_s2;
    assign seu_detected = ctrl_seu || out_sec || do_scrub_s2;
    assign mbu_detected = (out_valid && out_ded) || scrub_mbu;
endmodule

`default_nettype wire
