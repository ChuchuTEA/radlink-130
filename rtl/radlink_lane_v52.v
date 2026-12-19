`default_nettype none

// RadLink-130 v5.2 - Una rama completa
//
// Hasta la v5.1 cada bloque estaba triplicado, pero el resultado del voto viajaba al bloque siguiente por un
// solo cable: un pulso ahi enganaba a las tres ramas. Ahora cada rama es el transmisor entero. Recibe los
// registros de las tres, vota todo por su cuenta y calcula su proximo estado solo a partir de ese voto.
// Lo unico comun a las tres: el reloj, los pines (con su voto final), la memoria (con su codigo corrector) y
// dis[2:0], que solo sirve para contar: un pulso ahi suma un SEU de mas, sin tocar los datos.
(* keep_hierarchy *)
module radlink_lane_v52 #(
    parameter [7:0] CHIP_ID = 8'h52
) (
    input  wire         clk,
    input  wire [4:0]   pins,           // {rst_n, tx_en, spi_cs_n, spi_sck, spi_mosi}
    input  wire         bist_here,      // 1 solo en la rama B: ahi pega la autoprueba del voto
    input  wire [4:0]   s2_a,
    input  wire [4:0]   s2_b,
    input  wire [4:0]   s2_c,
    output wire [4:0]   s2_out,
    input  wire [256:0] st_a,
    input  wire [256:0] st_b,
    input  wire [256:0] st_c,
    output wire [256:0] st_out,
    input  wire [2:0]   dis,            // que ramas se desviaron del voto en este ciclo
    output wire         dis_out,
    input  wire [13:0]  rd_code,
    input  wire [13:0]  sc_code,
    output wire [12:0]  mem_q,          // {we, waddr, raddr, saddr}
    output wire [13:0]  mem_d,
    input  wire [2:0]   tx_pins,        // {tx_valid, c1, c2}, leidos de vuelta de los pines
    output wire [6:0]   pad_out         // {miso, tx_valid, c1, c2, busy, seu, mbu}
);
    // ---- Estado de la rama, y el mismo estado votado ----
    wire [37:0] s_tel,  v_tel;
    wire [10:0] s_io,   v_io;
    wire [61:0] s_spi,  v_spi;
    wire [15:0] s_crc,  v_crc;
    wire [51:0] s_fifo, v_fifo;
    wire [41:0] s_frm,  v_frm;
    wire [1:0]  s_pipe, v_pipe;
    wire [9:0]  s_scr,  v_scr;
    wire [8:0]  s_cnv,  v_cnv;
    wire [14:0] s_mon,  v_mon;
    wire [256:0] v;
    wire [4:0]   v_s2;

    assign st_out = {s_tel, s_io, s_spi, s_crc, s_fifo, s_frm, s_pipe, s_scr, s_cnv, s_mon};
    tmr_maj_v51 #(.WIDTH(257)) u_local_vote (.a(st_a), .b(st_b), .c(st_c), .y(v));
    tmr_maj_v51 #(.WIDTH(5))   u_sync_vote  (.a(s2_a), .b(s2_b), .c(s2_c), .y(v_s2));
    assign {v_tel, v_io, v_spi, v_crc, v_fifo, v_frm, v_pipe, v_scr, v_cnv, v_mon} = v;
    assign dis_out = (st_out != v);

    // ---- Pines ----
    wire rst_n = v_io[10];
    wire tx_en, cs_high, sck, mosi;
    io_sync_v52 u_sync (
        .clk(clk), .pins(pins), .v_s2(v_s2), .v_hist(v_io[9:0]), .s2(s2_out), .st_out(s_io),
        .tx_en_s(tx_en), .cs_high(cs_high), .sck_s(sck), .mosi_s(mosi)
    );

    // ---- Senales entre bloques: todas salen del estado votado por esta rama ----
    wire [7:0] bit_div = v_spi[23:16];
    wire       wr_en, wr_fs, crc_init, crc_valid, clear, bist_ecc, bist_tmr, unused_miso;
    wire [7:0] wr_data;
    assign {unused_miso, wr_en, wr_fs, wr_data, crc_init, crc_valid, clear, bist_ecc, bist_tmr} = v_spi[15:0];

    wire [1:0] f_state = v_frm[7:6];
    wire       f_nxt, bit_valid, bit_out, is_asm, payload_start, underrun;
    assign {f_nxt, bit_valid, bit_out, is_asm, payload_start, underrun} = v_frm[5:0];
    wire       new_frame = v_frm[40];
    wire       bad_frame = v_frm[39];

    wire       full, empty, rd_bad, ev_seu, ev_mbu, ev_seen, ev_scrub;
    wire [4:0] count;
    wire [8:0] rd_word;
    wire       tx_pop = tx_en && !empty && !f_nxt;

    wire [7:0] seu_count   = v_tel[29:22];
    wire [7:0] mbu_count   = v_tel[21:14];
    wire [7:0] scrub_count = v_tel[13:6];

    // ---- Bloques ----
    spi_slave_core_v52 #(.CHIP_ID(CHIP_ID)) u_spi (
        .clk(clk), .rst_n(rst_n), .cs_high(cs_high), .sck_s(sck), .mosi_s(mosi),
        .status_in({full, empty, (seu_count != 8'd0), count}),
        .seu_count_in(seu_count), .mbu_count_in(mbu_count), .scrub_count_in(scrub_count),
        .crc_in(v_crc), .fifo_full(full), .underrun_in(underrun), .frame_in(v_tel[37:30]),
        .v_st(v_spi), .st_out(s_spi)
    );

    crc16_ccitt_core_v52 u_crc (
        .clk(clk), .rst_n(rst_n), .init(crc_init), .data_valid(crc_valid), .data_in(wr_data),
        .v_crc(v_crc), .crc(s_crc)
    );

    wire        mem_we;
    wire [3:0]  mem_waddr;
    fifo_ctrl_v52 u_fifo (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .wr_word({wr_fs, wr_data}), .rd_en(tx_pop),
        .bist_inj_ecc(bist_ecc), .bist_inj_lane(bist_tmr && bist_here),
        .rd_code(rd_code), .scrub_code(sc_code), .v_st(v_fifo), .st_out(s_fifo),
        .mem_we(mem_we), .mem_waddr(mem_waddr), .mem_wdata(mem_d),
        .full(full), .empty(empty), .count(count), .rd_word(rd_word), .rd_bad(rd_bad),
        .ev_seu(ev_seu), .ev_mbu(ev_mbu), .ev_seen(ev_seen), .ev_scrub(ev_scrub)
    );
    // Las direcciones de lectura van sin votar: las vota cada columna de la memoria
    assign mem_q = {mem_we, mem_waddr, s_fifo[51:44]};

    asm_framer_core_v52 u_framer (
        .clk(clk), .rst_n(rst_n), .frame_start(rd_word[8]), .valid_in(tx_pop), .data_in(rd_word[7:0]),
        .bit_div(bit_div), .data_bad(rd_bad), .v_st(v_frm), .st_out(s_frm)
    );

    // Los bits del ASM no se aleatorizan: esperan un ciclo para salir alineados con los demas
    reg pipe_valid, pipe_data;
    always @(posedge clk) begin
        pipe_valid <= rst_n && bit_valid && is_asm;
        pipe_data  <= rst_n && bit_out;
    end
    assign s_pipe = {pipe_valid, pipe_data};

    scrambler_core_v52 u_scrambler (
        .clk(clk), .rst_n(rst_n), .frame_start(payload_start), .valid_in(bit_valid && !is_asm),
        .data_in(bit_out), .v_st(v_scr), .st_out(s_scr)
    );

    wire conv_valid = v_pipe[1] || v_scr[1];
    conv_encoder_core_v52 u_conv (
        .clk(clk), .rst_n(rst_n), .valid_in(conv_valid), .data_in(v_pipe[1] ? v_pipe[0] : v_scr[0]),
        .v_st(v_cnv), .st_out(s_cnv)
    );

    // ---- Vigilancia de la salida ----
    // El ultimo voto, el que maneja cada pin, es uno solo. Aca se lee el pin de vuelta y se compara con lo que
    // tenia que salir: un pulso en ese voto no se puede evitar, pero si tapa el flanco de reloj queda avisado.
    // Cubre tx_valid, c1 y c2. Se lee la red, no el pad fisico. c1 y c2 solo importan cuando hay simbolo.
    reg  [2:0] seen, want;
    reg  [3:0] new_d, bad_d;            // demora de la trama hasta su primer simbolo en el pin
    reg        marked;                  // la trama en curso ya se conto como danada
    wire       new_pin = v_mon[14];
    wire       bad_pin = v_mon[10];
    wire       pin_err = (v_mon[6] != v_mon[3]) || (v_mon[3] && (v_mon[5:4] != v_mon[2:1]));
    wire       bad_any = bad_pin || pin_err;
    always @(posedge clk) begin
        if (!rst_n) begin
            seen   <= 3'd0;
            want   <= 3'd0;
            marked <= 1'b0;
            new_d  <= 4'd0;
            bad_d  <= 4'd0;
        end else begin
            seen   <= tx_pins;
            want   <= v_cnv[2:0];
            new_d  <= {v_mon[13:11], new_frame};
            bad_d  <= {v_mon[9:7], bad_frame};
            marked <= bad_any || (v_mon[0] && !new_pin);
        end
    end
    assign s_mon = {new_d, bad_d, seen, want, marked};

    telemetry_core_v52 u_telem (
        .clk(clk), .rst_n(rst_n), .clear(clear),
        .seu_in((|dis) || ev_seu || pin_err), .scrub_in(ev_scrub), .mbu_in(ev_mbu), .mbu_seen(ev_seen),
        .new_frame(new_pin), .bad_frame(bad_any && (!v_mon[0] || new_pin)),
        .v_st(v_tel), .st_out(s_tel)
    );

    // ---- Pines de salida de esta rama; el voto final esta en el tope ----
    wire busy = (count != 5'd0) || (f_state != 2'd0) || f_nxt || bit_valid || conv_valid || v_cnv[2];
    assign pad_out = {s_spi[15], s_cnv[2:0], busy, s_tel[5], s_tel[4]};
endmodule

`default_nettype wire
