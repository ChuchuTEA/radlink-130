`default_nettype none
// RadLink-130 v5.1 - Autocuracion de los registros con voto, sin limite de ciclos.
//
// Teorema, para cada bloque: si en un ciclo dos ramas coinciden, sin importar que tenga la tercera,
// en el ciclo siguiente las tres son iguales. El estado inicial es libre (sin reset), asi que vale
// desde cualquier estado alcanzable o no. Es la propiedad que le faltaba a la v5.0.
// En el SPI cada rama recibe ademas sus propios pines: cubre el desfase entre sincronizadores.
// El registro del ASM (bit_pipe) no realimenta: se recalcula en cada ciclo y las tres ramas coinciden siempre.
// Los sincronizadores pueden diferir (reciben entradas asincronicas), pero el reset que entregan, no.
module fv_heal_v51 (
    input wire        clk,
    input wire        rst_n,
    input wire [60:0] in,        // entradas comunes, libres
    input wire [2:0]  pin_a, pin_b, pin_c
);
    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;

`define HEAL(W, NAME) \
    wire [W-1:0] NAME``_a, NAME``_b, NAME``_c; \
    always @(posedge clk) if (past) begin \
        if ($past(NAME``_a == NAME``_c) || $past(NAME``_a == NAME``_b) || $past(NAME``_b == NAME``_c)) begin \
            assert (NAME``_a == NAME``_b); \
            assert (NAME``_b == NAME``_c); \
        end \
        cover ($past(NAME``_a != NAME``_b) && NAME``_a == NAME``_b); \
    end

    `HEAL(16, crc)
    crc16_ccitt_core_v51 crc_ua (.clk(clk), .rst_n(rst_n), .init(in[0]), .data_valid(in[1]), .data_in(in[9:2]), .st_a(crc_a), .st_b(crc_b), .st_c(crc_c), .crc(crc_a));
    crc16_ccitt_core_v51 crc_ub (.clk(clk), .rst_n(rst_n), .init(in[0]), .data_valid(in[1]), .data_in(in[9:2]), .st_a(crc_a), .st_b(crc_b), .st_c(crc_c), .crc(crc_b));
    crc16_ccitt_core_v51 crc_uc (.clk(clk), .rst_n(rst_n), .init(in[0]), .data_valid(in[1]), .data_in(in[9:2]), .st_a(crc_a), .st_b(crc_b), .st_c(crc_c), .crc(crc_c));

    `HEAL(10, scr)
    scrambler_core_v51 scr_ua (.clk(clk), .rst_n(rst_n), .frame_start(in[0]), .valid_in(in[1]), .data_in(in[2]), .st_a(scr_a), .st_b(scr_b), .st_c(scr_c), .st_out(scr_a));
    scrambler_core_v51 scr_ub (.clk(clk), .rst_n(rst_n), .frame_start(in[0]), .valid_in(in[1]), .data_in(in[2]), .st_a(scr_a), .st_b(scr_b), .st_c(scr_c), .st_out(scr_b));
    scrambler_core_v51 scr_uc (.clk(clk), .rst_n(rst_n), .frame_start(in[0]), .valid_in(in[1]), .data_in(in[2]), .st_a(scr_a), .st_b(scr_b), .st_c(scr_c), .st_out(scr_c));

    `HEAL(9, cnv)
    conv_encoder_core_v51 cnv_ua (.clk(clk), .rst_n(rst_n), .valid_in(in[0]), .data_in(in[1]), .st_a(cnv_a), .st_b(cnv_b), .st_c(cnv_c), .st_out(cnv_a));
    conv_encoder_core_v51 cnv_ub (.clk(clk), .rst_n(rst_n), .valid_in(in[0]), .data_in(in[1]), .st_a(cnv_a), .st_b(cnv_b), .st_c(cnv_c), .st_out(cnv_b));
    conv_encoder_core_v51 cnv_uc (.clk(clk), .rst_n(rst_n), .valid_in(in[0]), .data_in(in[1]), .st_a(cnv_a), .st_b(cnv_b), .st_c(cnv_c), .st_out(cnv_c));

    `HEAL(39, frm)
    asm_framer_core_v51 frm_ua (.clk(clk), .rst_n(rst_n), .frame_start(in[0]), .valid_in(in[1]), .data_in(in[9:2]), .bit_div(in[17:10]), .st_a(frm_a), .st_b(frm_b), .st_c(frm_c), .st_out(frm_a));
    asm_framer_core_v51 frm_ub (.clk(clk), .rst_n(rst_n), .frame_start(in[0]), .valid_in(in[1]), .data_in(in[9:2]), .bit_div(in[17:10]), .st_a(frm_a), .st_b(frm_b), .st_c(frm_c), .st_out(frm_b));
    asm_framer_core_v51 frm_uc (.clk(clk), .rst_n(rst_n), .frame_start(in[0]), .valid_in(in[1]), .data_in(in[9:2]), .bit_div(in[17:10]), .st_a(frm_a), .st_b(frm_b), .st_c(frm_c), .st_out(frm_c));

    `HEAL(30, tel)
    telemetry_core_v51 tel_ua (.clk(clk), .rst_n(rst_n), .clear(in[0]), .seu_in(in[1]), .scrub_in(in[2]), .mbu_in(in[3]), .mbu_seen(in[4]), .st_a(tel_a), .st_b(tel_b), .st_c(tel_c), .st_out(tel_a));
    telemetry_core_v51 tel_ub (.clk(clk), .rst_n(rst_n), .clear(in[0]), .seu_in(in[1]), .scrub_in(in[2]), .mbu_in(in[3]), .mbu_seen(in[4]), .st_a(tel_a), .st_b(tel_b), .st_c(tel_c), .st_out(tel_b));
    telemetry_core_v51 tel_uc (.clk(clk), .rst_n(rst_n), .clear(in[0]), .seu_in(in[1]), .scrub_in(in[2]), .mbu_in(in[3]), .mbu_seen(in[4]), .st_a(tel_a), .st_b(tel_b), .st_c(tel_c), .st_out(tel_c));

    // FIFO: 36 bits de estado, 27 realimentados
    `HEAL(36, ctl)
    wire [26:0] fb_a, fb_b, fb_c;
    fifo_ctrl_core_v51 ctl_ua (.clk(clk), .rst_n(rst_n), .wr_en(in[0]), .rd_en(in[1]), .bist_inj_ecc(in[2]), .bist_inj_lane(1'b0), .rd_ecc_word(in[11:3]), .rd_ecc_sec(in[12]), .rd_ecc_ded(in[13]), .scrub_ecc_sec(in[14]), .scrub_ecc_ded(in[15]), .st_a(fb_a), .st_b(fb_b), .st_c(fb_c), .fb_out(fb_a), .st_out(ctl_a));
    fifo_ctrl_core_v51 ctl_ub (.clk(clk), .rst_n(rst_n), .wr_en(in[0]), .rd_en(in[1]), .bist_inj_ecc(in[2]), .bist_inj_lane(1'b0), .rd_ecc_word(in[11:3]), .rd_ecc_sec(in[12]), .rd_ecc_ded(in[13]), .scrub_ecc_sec(in[14]), .scrub_ecc_ded(in[15]), .st_a(fb_a), .st_b(fb_b), .st_c(fb_c), .fb_out(fb_b), .st_out(ctl_b));
    fifo_ctrl_core_v51 ctl_uc (.clk(clk), .rst_n(rst_n), .wr_en(in[0]), .rd_en(in[1]), .bist_inj_ecc(in[2]), .bist_inj_lane(1'b0), .rd_ecc_word(in[11:3]), .rd_ecc_sec(in[12]), .rd_ecc_ded(in[13]), .scrub_ecc_sec(in[14]), .scrub_ecc_ded(in[15]), .st_a(fb_a), .st_b(fb_b), .st_c(fb_c), .fb_out(fb_c), .st_out(ctl_c));

    // SPI: cada rama con sus propios pines
    `HEAL(62, spi)
    wire [2:0] sy_a, sy_b, sy_c;
`define SPI(L) \
    spi_slave_core_v51 spi_u``L (.clk(clk), .rst_n(rst_n), .spi_cs_n(pin_``L[2]), .spi_sck(pin_``L[1]), .spi_mosi(pin_``L[0]), \
        .status_in(in[7:0]), .seu_count_in(in[15:8]), .mbu_count_in(in[23:16]), .scrub_count_in(in[31:24]), \
        .crc_in(in[47:32]), .fifo_full(in[48]), .underrun_in(in[49]), \
        .sync_a(sy_a), .sync_b(sy_b), .sync_c(sy_c), .sync_out(sy_``L), \
        .st_a(spi_a), .st_b(spi_b), .st_c(spi_c), .st_out(spi_``L));
    `SPI(a)
    `SPI(b)
    `SPI(c)

    // Registro del ASM
    wire [1:0] pa, pb, pc;
    bit_pipe_v51 p_ua (.clk(clk), .rst_n(rst_n), .valid_in(in[0]), .data_in(in[1]), .valid_out(pa[1]), .data_out(pa[0]));
    bit_pipe_v51 p_ub (.clk(clk), .rst_n(rst_n), .valid_in(in[0]), .data_in(in[1]), .valid_out(pb[1]), .data_out(pb[0]));
    bit_pipe_v51 p_uc (.clk(clk), .rst_n(rst_n), .valid_in(in[0]), .data_in(in[1]), .valid_out(pc[1]), .data_out(pc[0]));

    // Resets: cada rama ve soltarse rst_n cuando quiera, pero las tres salen del reset juntas
    wire ra, rb, rc, rsa, rsb, rsc, ea, eb, ec;
    io_sync_lane_v51 r_ua (.clk(clk), .rst_n_in(pin_a[0]), .tx_en_in(pin_a[1]), .rs_a(rsa), .rs_b(rsb), .rs_c(rsc), .rs_out(rsa), .rst_n_out(ra), .tx_en_out(ea));
    io_sync_lane_v51 r_ub (.clk(clk), .rst_n_in(pin_b[0]), .tx_en_in(pin_b[1]), .rs_a(rsa), .rs_b(rsb), .rs_c(rsc), .rs_out(rsb), .rst_n_out(rb), .tx_en_out(eb));
    io_sync_lane_v51 r_uc (.clk(clk), .rst_n_in(pin_c[0]), .tx_en_in(pin_c[1]), .rs_a(rsa), .rs_b(rsb), .rs_c(rsc), .rs_out(rsc), .rst_n_out(rc), .tx_en_out(ec));
    always @(posedge clk) if (past) begin
        assert (pa == pb && pb == pc);
        assert (ra == rb && rb == rc);
    end
endmodule
`default_nettype wire
