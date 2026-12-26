`default_nettype none

// RadLink-130 v5.4 - One whole lane
//
// Each lane is the entire transmitter. It receives the registers of the three, votes all of them on its own, and
// computes its next state only from that vote. Its clock tree is its own, it does not sample the pins, and whatever comes
// from a part that is not triplicated is stored first and voted before being used.
// New in v5.4: what comes from the memory has one more cycle to settle, tx_busy comes out of a register, and a sampler
// that stays quiet counts as a hit.
(* keep_hierarchy *)
module radlink_lane_v54 #(
    parameter [7:0] CHIP_ID = 8'h54
) (
    input  wire         clk,            // straight from the pin: the tree of this lane starts here
    input  wire         bist_here,      // 1 only in lane B: the self-test of the vote strikes there
    input  wire [4:0]   s1_a,           // the pins {rst_n, tx_en, spi_cs_n, spi_sck, spi_mosi}, as each sampler saw them
    input  wire [4:0]   s1_b,
    input  wire [4:0]   s1_c,
    input  wire [282:0] st_a,
    input  wire [282:0] st_b,
    input  wire [282:0] st_c,
    output wire [282:0] st_out,
    output wire         dis_out,        // this lane differs from the vote
    input  wire [2:0]   dis_q,          // the flags of the three lanes, two cycles later, from the samplers
    input  wire [13:0]  rd_code,
    input  wire [13:0]  sc_code,
    output wire [12:0]  mem_q,          // {clear, waddr, raddr, saddr}
    output wire [13:0]  mem_we,
    output wire [13:0]  mem_d,
    input  wire [2:0]   tx_pins,        // {tx_valid, c1, c2}, read back from the pins
    output wire [6:0]   pad_out         // {miso, tx_valid, c1, c2, busy, seu, mbu}
);
    wire ck;
    clk_root_v53 u_ck (.a(clk), .y(ck));

    // ---- State of the lane, and the same state after the vote ----
    wire [37:0] s_tel,  v_tel;
    wire [17:0] s_io,   v_io;
    wire [60:0] s_spi,  v_spi;
    wire [15:0] s_crc,  v_crc;
    wire [69:0] s_fifo, v_fifo;
    wire [41:0] s_frm,  v_frm;
    wire [1:0]  s_pipe, v_pipe;
    wire [9:0]  s_scr,  v_scr;
    wire [8:0]  s_cnv,  v_cnv;
    wire [16:0] s_mon,  v_mon;
    wire [282:0] v;

    assign st_out = {s_tel, s_io, s_spi, s_crc, s_fifo, s_frm, s_pipe, s_scr, s_cnv, s_mon};
    tmr_maj_v51 #(.WIDTH(283)) u_local_vote (.a(st_a), .b(st_b), .c(st_c), .y(v));
    assign {v_tel, v_io, v_spi, v_crc, v_fifo, v_frm, v_pipe, v_scr, v_cnv, v_mon} = v;
    assign dis_out = (st_out != v);

    // ---- Pins ----
    wire rst_n, tx_en, cs_high, sck, mosi, odd_smp;
    io_filter_v54 u_filter (
        .clk(ck), .s1_a(s1_a), .s1_b(s1_b), .s1_c(s1_c), .v_st(v_io), .st_out(s_io),
        .rst_n(rst_n), .tx_en_s(tx_en), .cs_high(cs_high), .sck_s(sck), .mosi_s(mosi), .odd(odd_smp)
    );

    // ---- Signals between blocks: all of them come from the state voted by this lane ----
    wire [7:0] bit_div = v_spi[23:16];
    wire       wr_en, wr_fs, crc_init, crc_valid, clear, bist_ecc, bist_tmr, unused_miso;
    wire [7:0] wr_data;
    assign {unused_miso, wr_en, wr_fs, wr_data, crc_init, crc_valid, clear, bist_ecc, bist_tmr} = v_spi[15:0];

    wire [1:0] f_state = v_frm[7:6];
    wire       f_nxt, bit_valid, bit_out, is_asm, payload_start, underrun;
    assign {f_nxt, bit_valid, bit_out, is_asm, payload_start, underrun} = v_frm[5:0];
    wire       new_frame = v_frm[40];
    wire       bad_frame = v_frm[39];

    wire       full, empty, ready, rd_bad, ev_seu, ev_mbu, ev_seen, ev_scrub;
    wire [4:0] count;
    wire [8:0] rd_word;
    wire       tx_pop = tx_en && ready && !f_nxt;

    wire [7:0] seu_count   = v_tel[29:22];
    wire [7:0] mbu_count   = v_tel[21:14];
    wire [7:0] scrub_count = v_tel[13:6];

    // ---- Blocks ----
    spi_slave_core_v54 #(.CHIP_ID(CHIP_ID)) u_spi (
        .clk(ck), .rst_n(rst_n), .cs_high(cs_high), .sck_s(sck), .mosi_s(mosi),
        .status_in({full, empty, (seu_count != 8'd0), count}),
        .seu_count_in(seu_count), .mbu_count_in(mbu_count), .scrub_count_in(scrub_count),
        .crc_in(v_crc), .fifo_full(full), .underrun_in(underrun), .frame_in(v_tel[37:30]),
        .v_st(v_spi), .st_out(s_spi)
    );

    crc16_ccitt_core_v52 u_crc (
        .clk(ck), .rst_n(rst_n), .init(crc_init), .data_valid(crc_valid), .data_in(wr_data),
        .v_crc(v_crc), .crc(s_crc)
    );

    wire        mem_clear;
    wire [3:0]  mem_waddr;
    fifo_ctrl_v54 u_fifo (
        .clk(ck), .rst_n(rst_n), .wr_en(wr_en), .wr_word({wr_fs, wr_data}), .rd_en(tx_pop),
        .bist_inj_ecc(bist_ecc), .bist_inj_lane(bist_tmr && bist_here),
        .rd_code(rd_code), .scrub_code(sc_code), .v_st(v_fifo), .st_out(s_fifo),
        .mem_clear(mem_clear), .mem_waddr(mem_waddr), .mem_we(mem_we), .mem_wdata(mem_d),
        .full(full), .empty(empty), .ready(ready), .count(count), .rd_word(rd_word), .rd_bad(rd_bad),
        .ev_seu(ev_seu), .ev_mbu(ev_mbu), .ev_seen(ev_seen), .ev_scrub(ev_scrub)
    );
    // The read addresses go without a vote: each column of the memory votes them
    assign mem_q = {mem_clear, mem_waddr, s_fifo[69:62]};

    asm_framer_core_v52 u_framer (
        .clk(ck), .rst_n(rst_n), .frame_start(rd_word[8]), .valid_in(tx_pop), .data_in(rd_word[7:0]),
        .bit_div(bit_div), .data_bad(rd_bad), .v_st(v_frm), .st_out(s_frm)
    );

    // The bits of the ASM are not scrambled: they wait one cycle to come out in line with the rest
    reg pipe_valid, pipe_data;
    always @(posedge ck) begin
        pipe_valid <= rst_n && bit_valid && is_asm;
        pipe_data  <= rst_n && bit_out;
    end
    assign s_pipe = {pipe_valid, pipe_data};

    scrambler_core_v52 u_scrambler (
        .clk(ck), .rst_n(rst_n), .frame_start(payload_start), .valid_in(bit_valid && !is_asm),
        .data_in(bit_out), .v_st(v_scr), .st_out(s_scr)
    );

    wire conv_valid = v_pipe[1] || v_scr[1];
    conv_encoder_core_v52 u_conv (
        .clk(ck), .rst_n(rst_n), .valid_in(conv_valid), .data_in(v_pipe[1] ? v_pipe[0] : v_scr[0]),
        .v_st(v_cnv), .st_out(s_cnv)
    );

    // ---- Watching the output ----
    // The last vote, the one that drives each pin, is a single one: it is the only logic of the chip that belongs to no
    // part. The pin is read back here and compared with what had to come out: a pulse in that vote cannot be avoided, but
    // if it covers the clock edge it is reported.
    // It covers tx_valid, c1 and c2. The layout must not put a buffer after that vote (RSZ_DONT_TOUCH_RX in
    // pnr/local/config_v54.json): the chip would read what comes before it. c1 and c2 matter only with a symbol.
    reg  [2:0] seen, want;
    reg  [3:0] new_d, bad_d;            // delay of the frame until its first symbol at the pin
    reg        marked;                  // the frame in progress has already been counted as damaged
    reg        seu_q;                   // something was corrected: stored before counting, so that the lanes count alike
    reg        busy_q;                  // tx_busy: all that is still to come out, but for the symbol that is at the pins
    wire       new_pin = v_mon[14];
    wire       bad_pin = v_mon[10];
    wire       pin_err = (v_mon[6] != v_mon[3]) || (v_mon[3] && (v_mon[5:4] != v_mon[2:1]));
    wire       bad_any = bad_pin || pin_err;
    always @(posedge ck) begin
        if (!rst_n) begin
            seen   <= 3'd0;
            want   <= 3'd0;
            marked <= 1'b0;
            new_d  <= 4'd0;
            bad_d  <= 4'd0;
            seu_q  <= 1'b0;
            busy_q <= 1'b0;
        end else begin
            seen   <= tx_pins;
            want   <= v_cnv[2:0];
            new_d  <= {v_mon[13:11], new_frame};
            bad_d  <= {v_mon[9:7], bad_frame};
            marked <= bad_any || (v_mon[0] && !new_pin);
            seu_q  <= (|dis_q) || ev_seu || pin_err || odd_smp;
            busy_q <= (count != 5'd0) || (f_state != 2'd0) || f_nxt || bit_valid || conv_valid;
        end
    end
    assign s_mon = {busy_q, seu_q, new_d, bad_d, seen, want, marked};

    telemetry_core_v52 u_telem (
        .clk(ck), .rst_n(rst_n), .clear(clear),
        .seu_in(v_mon[15]), .scrub_in(ev_scrub), .mbu_in(ev_mbu), .mbu_seen(ev_seen),
        .new_frame(new_pin), .bad_frame(bad_any && (!v_mon[0] || new_pin)),
        .v_st(v_tel), .st_out(s_tel)
    );

    // ---- Output pins of this lane; the final vote is in the top ----
    assign pad_out = {s_spi[15], s_cnv[2:0], busy_q, s_tel[5], s_tel[4]};
endmodule

`default_nettype wire
