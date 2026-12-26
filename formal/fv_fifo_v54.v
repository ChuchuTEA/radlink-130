`default_nettype none
// RadLink-130 v5.4 - FIFO: every word comes out as it went in, with a whole column of the memory lost.
//
// No limit of cycles: any one place of the memory is followed. Any one column (one bit of every word) gives garbage in every cycle.
// Even so, each word comes out as it went in, and in order, and the scrubber never touches a good column. The memory is modelled
// only in the place that is followed; the others give back anything. The ECC self-test stays off: it adds an error on purpose.
// On top of that, the register that takes the bit of the lost column may stay undecided for a whole cycle, and be seen with one value or the other
// until it is stored again. That second time it has to decide: it is the only thing that is supposed.
module fv_fifo_v54 (
    input wire       clk, rst_n, wr_en, rd_en,
    input wire [8:0] wr_word
);
    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;
    always @(*) if (!past) assume (!rst_n);

    (* anyconst *) wire [3:0]  f_slot;
    (* anyconst *) wire [3:0]  f_col;
    (* anyseq *)   wire        f_bad_r, f_bad_s, f_wait_r, f_wait_s;
    (* anyseq *)   wire [13:0] x_rd, x_sc;

    wire [69:0] st, v;
    wire        clr, full, empty, ready, bad, e1, e2, e3, e4;
    wire [3:0]  wa;
    wire [13:0] we, wd, rd_code, sc_code;
    wire [4:0]  cnt;
    wire [8:0]  rd_word;
    fifo_ctrl_v54 dut (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .wr_word(wr_word), .rd_en(rd_en), .bist_inj_ecc(1'b0), .bist_inj_lane(1'b0),
        .rd_code(rd_code), .scrub_code(sc_code), .v_st(v), .st_out(st), .mem_clear(clr), .mem_waddr(wa), .mem_we(we), .mem_wdata(wd),
        .full(full), .empty(empty), .ready(ready), .count(cnt), .rd_word(rd_word), .rd_bad(bad),
        .ev_seu(e1), .ev_mbu(e2), .ev_seen(e3), .ev_scrub(e4)
    );
    wire [3:0]  rd_ptr, scrub_ptr, wr_ptr;
    wire [4:0]  mem_cnt;
    wire        out_valid, out_new, out_seen, s1_valid, s1_val, s1_sec, s1_ded, s1_inj, bist;
    wire [1:0]  phase;
    wire [13:0] out_code, s1_code, s1_fix;
    assign {rd_ptr, scrub_ptr, wr_ptr, mem_cnt, out_valid, out_new, out_seen, out_code, phase, s1_valid, s1_code, s1_fix, s1_val, s1_sec, s1_ded, s1_inj, bist} = st;

    reg  [13:0] m;                              // the place that is followed
    reg  [8:0]  f_data, f_look, f_exp;          // the last word written there; the one the scrubber read; the one at the exit
    wire [13:0] f_code, f_code_look, f_code_exp;
    wire [13:0] lost = (f_col < 4'd14) ? (14'd1 << f_col) : 14'd0;
    // What the lanes see of the two registers that read the memory, in the first cycle after they did
    assign v = {rd_ptr, scrub_ptr, wr_ptr, mem_cnt, out_valid, out_new, out_seen, out_code ^ (out_new && f_wait_r ? lost : 14'd0), phase, s1_valid,
                s1_code ^ (phase == 2'd1 && f_wait_s ? lost : 14'd0), s1_fix, s1_val, s1_sec, s1_ded, s1_inj, bist};
    ecc_enc_14_9_v5 u_e1 (.data_in(f_data), .code_out(f_code));
    ecc_enc_14_9_v5 u_e2 (.data_in(f_look), .code_out(f_code_look));
    ecc_enc_14_9_v5 u_e3 (.data_in(f_exp), .code_out(f_code_exp));
    integer j;
    always @(posedge clk) for (j = 0; j < 14; j = j + 1) if (clr) m[j] <= 1'b0; else if (we[j] && wa == f_slot) m[j] <= wd[j];
    assign rd_code = (rd_ptr    == f_slot) ? (m ^ (f_bad_r ? lost : 14'd0)) : x_rd;
    assign sc_code = (scrub_ptr == f_slot) ? (m ^ (f_bad_s ? lost : 14'd0)) : x_sc;

    wire        f_wr    = wr_en && !full && (wr_ptr == f_slot);
    wire [3:0]  f_ahead = f_slot - rd_ptr;
    wire        f_valid = ({1'b0, f_ahead} < mem_cnt);
    wire        f_pop   = (mem_cnt != 5'd0) && (!out_valid || (rd_en && ready)) && (rd_ptr == f_slot);
    reg         f_out = 1'b0;                   // the word at the exit is the one that is followed
    always @(posedge clk) begin
        if (!rst_n) f_data <= 9'd0; else if (f_wr) f_data <= wr_word;
        f_look <= (phase == 2'd0) ? f_data : f_look;
        f_out  <= rst_n && (f_pop || (f_out && !(rd_en && ready)));
        if (f_pop) f_exp <= f_data;
        if (past && rst_n && $past(rst_n)) begin
            assert (cnt == $past(cnt) + {4'd0, $past(wr_en && !full)} - {4'd0, $past(rd_en && ready)});
            if ($past(ready && !rd_en)) assert (ready && rd_word == $past(rd_word));
            if ($past(!ready && !empty)) assert (ready);                                   // a word waits for one cycle, no more
        end
        if (rst_n && past) begin
            assert (mem_cnt <= 5'd16 && cnt <= 5'd16 && !bist && !s1_inj && !(out_new && !out_valid));
            assert (wr_ptr == rd_ptr + mem_cnt[3:0]);
            assert (!(wr_en && !full && mem_cnt == 5'd16));                                 // a new word never lands on one still to be read
            assert (((m ^ f_code) & ~lost) == 0);                                           // what is kept is always the right code, but for the lost column
            if ((phase == 2'd1 || phase == 2'd2) && s1_valid && scrub_ptr == f_slot) assert (((s1_code ^ f_code_look) & ~lost) == 0);
            if (scrub_ptr == f_slot) assert ((s1_fix & ~lost) == 0);                        // the scrubber never touches a good column
            if (phase != 2'd3) assert (s1_fix == 0 && !s1_sec);
            if (phase == 2'd0 || phase == 2'd3) assert (s1_code == 0 && !s1_valid);
            if (f_out) assert (out_valid && ((out_code ^ f_code_exp) & ~lost) == 0 && rd_word == f_exp && !bad);
        end
        cover (past && rst_n && f_out && out_code != f_code_exp);
        cover (past && rst_n && e4 && scrub_ptr == f_slot);
        cover (past && rst_n && full);
    end
endmodule
`default_nettype wire
