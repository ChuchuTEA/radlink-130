`default_nettype none
// RadLink-130 v5.2 - FIFO: integridad de extremo a extremo con una columna entera de la memoria perdida.
//
// Sin limite de ciclos: se sigue una posicion cualquiera de la memoria. Una columna cualquiera (un bit de cada
// palabra) devuelve basura en todos los ciclos. Aun asi, cada palabra sale igual a como entro, en orden, y lo
// que reescribe el scrubber es siempre el codigo correcto. La memoria se modela solo en la posicion seguida;
// las demas devuelven cualquier cosa. BIST_ECC va apagado: agrega un error a proposito.
module fv_fifo_v52 (
    input wire       clk, rst_n, wr_en, rd_en,
    input wire [8:0] wr_word
);
    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;
    always @(*) if (!past) assume (!rst_n);

    (* anyconst *) wire [3:0]  f_slot;
    (* anyconst *) wire [3:0]  f_col;
    (* anyseq *)   wire        f_mal_r, f_mal_s;
    (* anyseq *)   wire [13:0] x_rd, x_sc;

    wire [51:0] st;
    wire        we, full, empty, bad, e1, e2, e3, e4;
    wire [3:0]  wa;
    wire [13:0] wd, rd_code, sc_code;
    wire [4:0]  cnt;
    wire [8:0]  rd_word;
    fifo_ctrl_v52 dut (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .wr_word(wr_word), .rd_en(rd_en), .bist_inj_ecc(1'b0), .bist_inj_lane(1'b0),
        .rd_code(rd_code), .scrub_code(sc_code), .v_st(st), .st_out(st), .mem_we(we), .mem_waddr(wa), .mem_wdata(wd),
        .full(full), .empty(empty), .count(cnt), .rd_word(rd_word), .rd_bad(bad),
        .ev_seu(e1), .ev_mbu(e2), .ev_seen(e3), .ev_scrub(e4)
    );
    wire [3:0]  rd_ptr, scrub_ptr, wr_ptr, s1_addr;
    wire [4:0]  mem_cnt;
    wire        out_valid, out_bad, out_sec, out_ded, s1_valid, s1_sec, s1_ded, bist;
    wire [8:0]  out_word;
    wire [13:0] s1_code;
    assign {rd_ptr, scrub_ptr, wr_ptr, mem_cnt, out_valid, out_bad, out_word, out_sec, out_ded,
            s1_valid, s1_sec, s1_ded, s1_addr, s1_code, bist} = st;

    reg  [13:0] m;                              // la posicion seguida
    reg  [8:0]  f_data;                         // lo ultimo que se le escribio
    wire [13:0] f_code;
    wire [13:0] uno = (f_col < 4'd14) ? (14'd1 << f_col) : 14'd0;
    ecc_enc_14_9_v5 u_enc (.data_in(f_data), .code_out(f_code));
    always @(posedge clk) if (we && wa == f_slot) m <= wd;
    assign rd_code = (rd_ptr    == f_slot) ? (m ^ (f_mal_r ? uno : 14'd0)) : x_rd;
    assign sc_code = (scrub_ptr == f_slot) ? (m ^ (f_mal_s ? uno : 14'd0)) : x_sc;

    wire        f_wr    = wr_en && !full && (wr_ptr == f_slot);
    wire [3:0]  f_dist  = f_slot - rd_ptr;
    wire        f_valid = ({1'b0, f_dist} < mem_cnt);
    wire        f_pop   = (mem_cnt != 5'd0) && (!out_valid || rd_en) && (rd_ptr == f_slot);
    reg         f_out = 1'b0;                   // la palabra en la salida es la seguida
    reg  [8:0]  f_exp;
    always @(posedge clk) begin
        if (f_wr) f_data <= wr_word;
        f_out <= rst_n && (f_pop || (f_out && !(rd_en && out_valid)));
        if (f_pop) f_exp <= f_data;
        if (past && rst_n && $past(rst_n)) begin
            assert (cnt == $past(cnt) + {4'd0, $past(wr_en && !full)} - {4'd0, $past(rd_en && !empty)});
            if ($past(!empty && !rd_en)) assert (!empty && rd_word == $past(rd_word));
        end
        if (rst_n && past) begin
            assert (mem_cnt <= 5'd16 && cnt <= 5'd16 && !bist);
            assert (wr_ptr == rd_ptr + mem_cnt[3:0]);
            assert (!(wr_en && !full && mem_cnt == 5'd16));     // nunca pisa un dato sin leer
            if (f_valid) assert (m == f_code);                  // lo guardado es siempre el codigo correcto
            if (f_valid && s1_valid && s1_addr == f_slot) assert (s1_code == f_code && !s1_ded);
            if (f_out) assert (out_valid && out_word == f_exp && !out_bad);
        end
        cover (past && rst_n && f_out && out_sec);
        cover (past && rst_n && e4 && s1_addr == f_slot);
        cover (past && rst_n && full);
    end
endmodule
`default_nettype wire
