`default_nettype none

// RadLink-130 v5.2 - Control de la FIFO, lectura anticipada y scrubber (un bloque por rama)
//
// Cada rama corrige la palabra leida, codifica la que se escribe y arma su propia orden de escritura.
// La memoria vota esas ordenes columna por columna (ver ecc_mem_v52).
// BIST de ECC: deja pendiente un error de 1 bit y lo escribe en la proxima palabra valida que visite el
// scrubber. Sin datos en la memoria no hace nada, como en la v5.1. Usa el mismo puerto de escritura; antes necesitaba uno aparte.
module fifo_ctrl_v52 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        wr_en,
    input  wire [8:0]  wr_word,
    input  wire        rd_en,
    input  wire        bist_inj_ecc,
    input  wire        bist_inj_lane,
    input  wire [13:0] rd_code,
    input  wire [13:0] scrub_code,
    input  wire [51:0] v_st,
    output wire [51:0] st_out,
    output wire        mem_we,
    output wire [3:0]  mem_waddr,
    output wire [13:0] mem_wdata,
    output wire        full,
    output wire        empty,
    output wire [4:0]  count,
    output wire [8:0]  rd_word,
    output wire        rd_bad,
    output wire        ev_seu,
    output wire        ev_mbu,
    output wire        ev_seen,
    output wire        ev_scrub
);
    reg [3:0]  wr_ptr, rd_ptr, scrub_ptr, s1_addr;
    reg [4:0]  mem_cnt;
    reg        out_valid, out_bad, out_sec, out_ded;
    reg [8:0]  out_word;
    reg        s1_valid, s1_sec, s1_ded, bist_pend;
    reg [13:0] s1_code;

    assign st_out = {
        rd_ptr, scrub_ptr, wr_ptr, mem_cnt, out_valid, out_bad, out_word, out_sec, out_ded,
        s1_valid, s1_sec, s1_ded, s1_addr, s1_code, bist_pend
    };

    wire [3:0]  v_wr_ptr, v_rd_ptr, v_scrub_ptr, v_s1_addr;
    wire [4:0]  v_mem_cnt;
    wire        v_out_valid, v_out_bad, v_out_sec, v_out_ded, v_s1_valid, v_s1_sec, v_s1_ded, v_bist;
    wire [8:0]  v_out_word;
    wire [13:0] v_s1_code;
    assign {
        v_rd_ptr, v_scrub_ptr, v_wr_ptr, v_mem_cnt, v_out_valid, v_out_bad, v_out_word, v_out_sec, v_out_ded,
        v_s1_valid, v_s1_sec, v_s1_ded, v_s1_addr, v_s1_code, v_bist
    } = v_st;

    assign count   = v_mem_cnt + {4'd0, v_out_valid};
    assign full    = v_mem_cnt[4] || (v_out_valid && (&v_mem_cnt[3:0]));    // count == 16
    assign empty   = !v_out_valid;
    assign rd_word = v_out_word;
    assign rd_bad  = v_out_bad;

    wire do_wr      = wr_en && !full;
    wire do_rd      = rd_en && v_out_valid;
    wire do_mem_pop = (v_mem_cnt != 5'd0) && (!v_out_valid || do_rd);

    wire [8:0]  rd_fix;
    wire        rd_sec, rd_ded, sc_sec, sc_ded;
    wire [13:0] sc_fix, wr_code;
    ecc_dec_14_9_v5   u_dec   (.code_in(rd_code),    .data_out(rd_fix),   .sec_err(rd_sec), .ded_err(rd_ded));
    ecc_scrub_14_9_v5 u_scrub (.code_in(scrub_code), .code_fixed(sc_fix), .sec_err(sc_sec), .ded_err(sc_ded));
    ecc_enc_14_9_v5   u_enc   (.data_in(wr_word),    .code_out(wr_code));

    // Scrubber, etapa 1: lee y corrige la posicion scrub_ptr si tiene un dato que sigue vigente
    wire [3:0] scrub_dist = v_scrub_ptr - v_rd_ptr;
    wire       slot_valid = (v_mem_cnt != 5'd0) && ({1'b0, scrub_dist} < v_mem_cnt);

    // Etapa 2: reescribe, salvo que haya un dato nuevo por escribir. No hace falta esperar a saber si la palabra
    // sigue vigente: si ya salio, reescribirla no molesta, porque lo proximo que entre pisa la palabra entera.
    // Asi la orden de escritura, que cruza todo el chip, queda corta.
    wire       fix_req  = v_s1_valid && v_s1_sec;
    wire       bist_req = v_s1_valid && v_bist && !v_s1_sec && !v_s1_ded;
    assign mem_we    = do_wr || fix_req || bist_req;
    assign mem_waddr = do_wr ? v_wr_ptr : v_s1_addr;
    assign mem_wdata = do_wr ? wr_code  : (v_s1_code ^ {10'd0, bist_req, 3'd0});

    // La cuenta si mira la vigencia. Si la palabra esta saliendo ahora, la correccion la cuenta la salida
    wire [3:0] s2_dist  = v_s1_addr - v_rd_ptr;
    wire       s2_ok    = !do_wr && (v_mem_cnt != 5'd0) && ({1'b0, s2_dist} < v_mem_cnt) &&
                          !(do_mem_pop && (v_rd_ptr == v_s1_addr));
    wire       do_bist  = s2_ok && bist_req;
    wire       do_fix   = s2_ok && fix_req;

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr    <= 4'd0;
            rd_ptr    <= 4'd0;
            mem_cnt   <= 5'd0;
            scrub_ptr <= 4'd0;
            out_valid <= 1'b0;
            out_bad   <= 1'b0;
            out_word  <= 9'd0;
            out_sec   <= 1'b0;
            out_ded   <= 1'b0;
            s1_valid  <= 1'b0;
            s1_sec    <= 1'b0;
            s1_ded    <= 1'b0;
            s1_addr   <= 4'd0;
            s1_code   <= 14'd0;
            bist_pend <= 1'b0;
        end else begin
            wr_ptr    <= v_wr_ptr + {3'd0, do_wr};
            rd_ptr    <= v_rd_ptr + {3'd0, do_mem_pop};
            mem_cnt   <= (v_mem_cnt + {4'd0, do_wr} - {4'd0, do_mem_pop}) ^ {4'd0, bist_inj_lane};
            scrub_ptr <= v_scrub_ptr + 4'd1;
            bist_pend <= (v_mem_cnt != 5'd0) && (bist_inj_ecc || (v_bist && !do_bist));

            out_sec   <= do_mem_pop && rd_sec;      // pulsos: un evento, una cuenta
            out_ded   <= do_mem_pop && rd_ded;
            if (do_mem_pop) begin
                out_valid <= 1'b1;
                out_word  <= rd_fix;
                out_bad   <= rd_ded;
            end else begin
                out_valid <= v_out_valid && !do_rd;
                out_word  <= do_rd ? 9'd0 : v_out_word;
                out_bad   <= v_out_bad && !do_rd;
            end

            s1_valid  <= slot_valid;
            s1_sec    <= slot_valid && sc_sec;
            s1_ded    <= slot_valid && sc_ded;
            s1_addr   <= v_scrub_ptr;
            s1_code   <= slot_valid ? sc_fix : 14'd0;
        end
    end

    assign ev_scrub = do_fix;
    assign ev_seu   = v_out_sec || do_fix;
    assign ev_mbu   = v_out_ded;
    assign ev_seen  = v_out_ded || (v_s1_valid && v_s1_ded);
endmodule

`default_nettype wire
