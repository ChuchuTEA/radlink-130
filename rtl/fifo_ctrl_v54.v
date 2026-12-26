`default_nettype none

// RadLink-130 v5.4 - FIFO control, read-ahead and scrubber (one block per lane)
//
// Same words, in the same order, as in v5.3. What changes is that a word waits one cycle after it leaves the memory.
// If one column is lost and never stays still, the register that takes its bit may stay a while between 0 and 1. In v5.3
// that register was corrected in the very next cycle, and with slow transistors, in the cold, there was not enough time.
// Now, in that cycle, the word only goes from the register to the vote of the lanes and back to the register. It is a whole
// cycle to settle, on top of what was left before. It takes no new registers for the word: only one flag.
//
// Scrubber, four cycles per word: read it, let it settle, find the wrong bit, write that bit and no other.
// A new word that enters in the meantime cancels the repair: it may be using the same place.
// The bit to repair is kept as 14 bits with a single one, not as a number. It costs a few registers more, and each of them
// can be trusted on its own: if column 5 is lost, only the order for column 5 can be wrong.
// ECC self-test: leaves an error of 1 bit pending and writes it in the next valid word that the scrubber visits.
module fifo_ctrl_v54 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        wr_en,
    input  wire [8:0]  wr_word,
    input  wire        rd_en,           // only with `ready`
    input  wire        bist_inj_ecc,
    input  wire        bist_inj_lane,
    input  wire [13:0] rd_code,
    input  wire [13:0] scrub_code,
    input  wire [69:0] v_st,
    output wire [69:0] st_out,
    output wire        mem_clear,
    output wire [3:0]  mem_waddr,
    output wire [13:0] mem_we,          // one order per column
    output wire [13:0] mem_wdata,
    output wire        full,
    output wire        empty,
    output wire        ready,           // there is a word at the exit, and it has already settled
    output wire [4:0]  count,
    output wire [8:0]  rd_word,
    output wire        rd_bad,
    output wire        ev_seu,
    output wire        ev_mbu,
    output wire        ev_seen,
    output wire        ev_scrub
);
    localparam [1:0] READ = 2'd0, SETTLE = 2'd1, LOOK = 2'd2, WRITE = 2'd3;

    reg [3:0]  wr_ptr, rd_ptr, scrub_ptr;
    reg [4:0]  mem_cnt;
    reg        out_valid, out_new;      // there is a word at the exit; it has just left the memory
    reg        out_seen;                // its first cycle on offer: its errors are counted now, and only now
    reg [13:0] out_code;                // the word that waits to go out, as it came from the memory
    reg [1:0]  phase;
    reg        s1_valid, s1_val, s1_sec, s1_ded, s1_inj, bist_pend;
    reg [13:0] s1_code;                 // the word as it came, during SETTLE and LOOK
    reg [13:0] s1_fix;                  // a one in the bit to repair, during WRITE

    assign st_out = {
        rd_ptr, scrub_ptr, wr_ptr, mem_cnt, out_valid, out_new, out_seen, out_code,
        phase, s1_valid, s1_code, s1_fix, s1_val, s1_sec, s1_ded, s1_inj, bist_pend
    };

    wire [3:0]  v_wr_ptr, v_rd_ptr, v_scrub_ptr;
    wire [4:0]  v_mem_cnt;
    wire        v_out_valid, v_out_new, v_out_seen, v_s1_valid, v_s1_val, v_s1_sec, v_s1_ded, v_s1_inj, v_bist;
    wire [13:0] v_out_code, v_s1_code, v_s1_fix;
    wire [1:0]  v_phase;
    assign {
        v_rd_ptr, v_scrub_ptr, v_wr_ptr, v_mem_cnt, v_out_valid, v_out_new, v_out_seen, v_out_code,
        v_phase, v_s1_valid, v_s1_code, v_s1_fix, v_s1_val, v_s1_sec, v_s1_ded, v_s1_inj, v_bist
    } = v_st;

    assign count = v_mem_cnt + {4'd0, v_out_valid};
    assign full  = v_mem_cnt[4] || (v_out_valid && (&v_mem_cnt[3:0]));      // count == 16
    assign empty = !v_out_valid;
    assign ready = v_out_valid && !v_out_new;

    wire do_wr      = wr_en && !full;
    wire do_rd      = rd_en && ready;
    wire do_mem_pop = (v_mem_cnt != 5'd0) && (!v_out_valid || do_rd);

    // ---- The word that goes out ----
    wire out_sec, out_ded;
    ecc_dec_14_9_v5 u_dec (.code_in(v_out_code), .data_out(rd_word), .sec_err(out_sec), .ded_err(out_ded));
    assign rd_bad = out_ded;

    // ---- Scrubber ----
    wire [3:0]  ahead   = v_scrub_ptr - v_rd_ptr;
    wire        slot_ok = {1'b0, ahead} < v_mem_cnt;                         // that place holds a word still to be read
    wire        look_sec, look_ded;
    wire [13:0] look_fixed;
    ecc_scrub_14_9_v5 u_look (.code_in(v_s1_code), .code_fixed(look_fixed), .sec_err(look_sec), .ded_err(look_ded));
    wire        go      = v_s1_valid && !do_wr;
    wire        inject  = go && v_bist && !look_sec && !look_ded;
    wire [13:0] wrong   = (go ? (v_s1_code ^ look_fixed) : 14'd0) | {10'd0, inject, 3'd0};
    wire        counts  = slot_ok && !do_wr && !(do_mem_pop && (v_rd_ptr == v_scrub_ptr));   // if it is going out now, the exit counts it
    wire        do_fix  = v_s1_sec && counts;
    wire        do_bist = v_s1_inj && counts;

    // ---- Orders for the memory ----
    wire [13:0] wr_code;
    ecc_enc_14_9_v5 u_enc (.data_in(wr_word), .code_out(wr_code));
    assign mem_clear = !rst_n;
    assign mem_waddr = do_wr ? v_wr_ptr : v_scrub_ptr;
    assign mem_we    = {14{do_wr}} | v_s1_fix;
    assign mem_wdata = do_wr ? wr_code : {14{v_s1_val}};

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr    <= 4'd0;
            rd_ptr    <= 4'd0;
            mem_cnt   <= 5'd0;
            scrub_ptr <= 4'd0;
            out_valid <= 1'b0;
            out_new   <= 1'b0;
            out_seen  <= 1'b0;
            out_code  <= 14'd0;
            phase     <= READ;
            s1_valid  <= 1'b0;
            s1_code   <= 14'd0;
            s1_fix    <= 14'd0;
            s1_val    <= 1'b0;
            s1_sec    <= 1'b0;
            s1_ded    <= 1'b0;
            s1_inj    <= 1'b0;
            bist_pend <= 1'b0;
        end else begin
            wr_ptr    <= v_wr_ptr + {3'd0, do_wr};
            rd_ptr    <= v_rd_ptr + {3'd0, do_mem_pop};
            mem_cnt   <= (v_mem_cnt + {4'd0, do_wr} - {4'd0, do_mem_pop}) ^ {4'd0, bist_inj_lane};
            bist_pend <= (v_mem_cnt != 5'd0) && (bist_inj_ecc || (v_bist && !do_bist));

            out_valid <= do_mem_pop || (v_out_valid && !do_rd);
            out_new   <= do_mem_pop;
            out_seen  <= v_out_new && !do_mem_pop;                          // one event, one count. The second half says that it has settled, whatever the state
            out_code  <= do_mem_pop ? rd_code : do_rd ? 14'd0 : v_out_code;

            s1_valid  <= 1'b0;
            s1_code   <= 14'd0;
            s1_fix    <= 14'd0;
            s1_val    <= 1'b0;
            s1_sec    <= 1'b0;
            s1_ded    <= 1'b0;
            s1_inj    <= 1'b0;
            scrub_ptr <= v_scrub_ptr;
            phase     <= v_phase + 2'd1;
            case (v_phase)
                READ: begin
                    s1_valid <= slot_ok;
                    s1_code  <= slot_ok ? scrub_code : 14'd0;
                end
                SETTLE: begin
                    s1_valid <= go;
                    s1_code  <= v_s1_code;
                end
                LOOK: begin
                    s1_fix   <= wrong;
                    s1_val   <= ~|(wrong & v_s1_code);                      // the opposite of what that bit holds
                    s1_sec   <= go && look_sec;
                    s1_ded   <= go && look_ded;
                    s1_inj   <= inject;
                end
                WRITE: scrub_ptr <= v_scrub_ptr + 4'd1;
            endcase
        end
    end

    assign ev_scrub = do_fix;
    assign ev_seu   = (v_out_seen && out_sec) || do_fix;
    assign ev_mbu   = v_out_seen && out_ded;
    assign ev_seen  = ev_mbu || v_s1_ded;
endmodule

`default_nettype wire
