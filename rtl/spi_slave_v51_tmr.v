`default_nettype none

// RadLink-130 v5.1 - SPI esclavo (Modo 0) triplicado
//
// Cambios respecto de v5.0:
//  - Las tres ramas comparten la salida votada de sus sincronizadores. En v5.0 cada rama detectaba
//    flancos por su cuenta: si una veia el SPI un ciclo mas tarde, contaba un SEU sin radiacion.
//  - Un byte que no entra en la FIFO ya no se pierde en silencio: queda avisado en 0x0E y entra igual
//    al CRC, de modo que el receptor rechaza la trama incompleta.
//  - Una trama que empieza antes de que se escriba el CRC de la anterior se rechaza entera, con aviso.
//  - La marca de comienzo se conserva si TX_START y los datos llegan en transacciones distintas.
//  - Comandos nuevos: 0x0E lee avisos, 0x0F escribe el divisor de velocidad, 0x10 lo lee.
//  - Todo el estado pasa por el voto en cada ciclo.
(* keep_hierarchy *)
module spi_slave_core_v51 #(
    parameter [7:0] CHIP_ID = 8'h51
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        spi_cs_n,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    input  wire [7:0]  status_in,
    input  wire [7:0]  seu_count_in,
    input  wire [7:0]  mbu_count_in,
    input  wire [7:0]  scrub_count_in,
    input  wire [15:0] crc_in,
    input  wire        fifo_full,
    input  wire        underrun_in,
    input  wire [2:0]  sync_a,
    input  wire [2:0]  sync_b,
    input  wire [2:0]  sync_c,
    output wire [2:0]  sync_out,
    input  wire [61:0] st_a,
    input  wire [61:0] st_b,
    input  wire [61:0] st_c,
    output wire [61:0] st_out
);
    localparam [7:0] CMD_TX_START     = 8'h01;
    localparam [7:0] CMD_TX_CONT      = 8'h02;
    localparam [7:0] CMD_READ_STATUS  = 8'h03;
    localparam [7:0] CMD_READ_SEU     = 8'h04;
    localparam [7:0] CMD_CLEAR_SEU    = 8'h05;
    localparam [7:0] CMD_WHO_AM_I     = 8'h06;
    localparam [7:0] CMD_READ_MBU     = 8'h07;
    localparam [7:0] CMD_READ_CRC_HI  = 8'h08;
    localparam [7:0] CMD_READ_CRC_LO  = 8'h09;
    localparam [7:0] CMD_TX_END_CRC   = 8'h0A;
    localparam [7:0] CMD_READ_SCRUB   = 8'h0B;
    localparam [7:0] CMD_BIST_INJ_ECC = 8'h0C;
    localparam [7:0] CMD_BIST_INJ_TMR = 8'h0D;
    localparam [7:0] CMD_READ_FLAGS   = 8'h0E;
    localparam [7:0] CMD_WRITE_DIV    = 8'h0F;
    localparam [7:0] CMD_READ_DIV     = 8'h10;

    localparam [1:0] CRC_IDLE    = 2'd0;
    localparam [1:0] CRC_PUSH_HI = 2'd1;
    localparam [1:0] CRC_PUSH_LO = 2'd2;

    // Sincronizadores: dos etapas por rama. Pueden diferir un ciclo entre ramas (entrada asincronica),
    // por eso no entran en el comparador de SEU. Un golpe en ellos se vota y se va solo en 2 ciclos.
    reg [2:0] sync_1;
    reg [2:0] sync_2;
    assign sync_out = sync_2;

    always @(posedge clk) begin
        sync_1 <= {spi_cs_n, spi_sck, spi_mosi};
        sync_2 <= sync_1;
    end

    wire cs_high, sck_s, mosi_s;
    tmr_maj_v51 #(.WIDTH(3)) u_sync_vote (
        .a(sync_a), .b(sync_b), .c(sync_c), .y({cs_high, sck_s, mosi_s})
    );

    // Estado votado (62 bits)
    reg [2:0] bit_cnt;
    reg       in_data;
    reg       first_data;
    reg [7:0] cmd_reg;
    reg [6:0] rx_shift;
    reg [1:0] crc_push;
    reg       sck_prev;
    reg       ovf_flag;
    reg       udr_flag;
    reg       abort_flag;
    reg       reject;
    reg [3:0] drop_cnt;
    reg [7:0] bit_div;
    reg [7:0] tx_shift;
    reg       wr_en;
    reg       wr_fs;
    reg [7:0] wr_data;
    reg       crc_init;
    reg       crc_valid;
    reg       seu_clear;
    reg       bist_ecc;
    reg       bist_tmr;

    assign st_out = {
        reject, bit_cnt, in_data, first_data, cmd_reg, rx_shift, crc_push, sck_prev,
        ovf_flag, udr_flag, abort_flag, drop_cnt, tx_shift[6:0],
        bit_div, tx_shift[7], wr_en, wr_fs, wr_data,
        crc_init, crc_valid, seu_clear, bist_ecc, bist_tmr
    };

    wire [61:0] v_st;
    tmr_maj_v51 #(.WIDTH(62)) u_local_vote (.a(st_a), .b(st_b), .c(st_c), .y(v_st));

    wire [2:0] v_bit_cnt;
    wire       v_in_data, v_first_data, v_sck_prev, v_ovf, v_udr, v_abort, v_reject;
    wire [7:0] v_cmd, v_tx, v_bit_div, v_wr_data;
    wire [6:0] v_rx;
    wire [1:0] v_crc_push;
    wire [3:0] v_drop;
    wire       v_wr_en, v_wr_fs, v_ci, v_cv, v_clr, v_be, v_bt;
    assign {
        v_reject, v_bit_cnt, v_in_data, v_first_data, v_cmd, v_rx, v_crc_push, v_sck_prev,
        v_ovf, v_udr, v_abort, v_drop, v_tx[6:0],
        v_bit_div, v_tx[7], v_wr_en, v_wr_fs, v_wr_data,
        v_ci, v_cv, v_clr, v_be, v_bt
    } = v_st;
    wire unused_ok = &{1'b0, v_ci, v_cv, v_be, v_bt, v_tx[7]};

    wire       sck_rise  = sck_s && !v_sck_prev;
    wire       sck_fall  = !sck_s && v_sck_prev;
    wire [7:0] rx_byte   = {v_rx, mosi_s};
    wire       crc_busy  = (v_crc_push != CRC_IDLE);
    wire [7:0] flags     = {v_ovf, v_udr, v_abort, crc_busy, v_drop};
    wire       byte_done = !cs_high && sck_rise && (v_bit_cnt == 3'd7);
    wire       tx_byte   = byte_done && v_in_data &&
                           ((v_cmd == CMD_TX_START) || (v_cmd == CMD_TX_CONT));
    // fifo_full todavia no cuenta la escritura que sale en este ciclo: con 15 palabras hay que esperarla
    wire       room      = !fifo_full && !(v_wr_en && (status_in[3:0] == 4'd15));
    wire       tx_accept = tx_byte && !crc_busy && !v_reject && room;

    always @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt    <= 3'd0;
            in_data    <= 1'b0;
            first_data <= 1'b0;
            cmd_reg    <= 8'd0;
            rx_shift   <= 7'd0;
            crc_push   <= CRC_IDLE;
            sck_prev   <= 1'b0;
            ovf_flag   <= 1'b0;
            udr_flag   <= 1'b0;
            abort_flag <= 1'b0;
            reject     <= 1'b0;
            drop_cnt   <= 4'd0;
            bit_div    <= 8'd0;
            tx_shift   <= 8'd0;
            wr_en      <= 1'b0;
            wr_fs      <= 1'b0;
            wr_data    <= 8'd0;
            crc_init   <= 1'b0;
            crc_valid  <= 1'b0;
            seu_clear  <= 1'b0;
            bist_ecc   <= 1'b0;
            bist_tmr   <= 1'b0;
        end else begin
            sck_prev   <= sck_s;

            // Por defecto, cada registro toma el valor votado
            bit_cnt    <= v_bit_cnt;
            in_data    <= v_in_data;
            first_data <= v_first_data;
            cmd_reg    <= v_cmd;
            rx_shift   <= v_rx;
            crc_push   <= v_crc_push;
            ovf_flag   <= v_ovf;
            udr_flag   <= v_udr | underrun_in;
            abort_flag <= v_abort;
            reject     <= v_reject;
            drop_cnt   <= v_drop;
            bit_div    <= v_bit_div;
            tx_shift   <= v_tx;
            wr_fs      <= v_wr_fs;
            wr_data    <= v_wr_data;

            // Pulsos de un ciclo
            wr_en      <= 1'b0;
            crc_init   <= 1'b0;
            crc_valid  <= 1'b0;
            seu_clear  <= 1'b0;
            bist_ecc   <= 1'b0;
            bist_tmr   <= 1'b0;

            if (v_clr) begin
                ovf_flag   <= 1'b0;
                udr_flag   <= 1'b0;
                abort_flag <= 1'b0;
                drop_cnt   <= 4'd0;
            end

            // Escritura automatica de los 2 bytes de FECF (MSB primero)
            if (crc_busy && !fifo_full && !v_wr_en) begin
                wr_en    <= 1'b1;
                wr_fs    <= v_first_data;           // trama sin datos: el CRC lleva la marca de comienzo
                first_data <= 1'b0;
                wr_data  <= (v_crc_push == CRC_PUSH_HI) ? crc_in[15:8] : crc_in[7:0];
                crc_push <= (v_crc_push == CRC_PUSH_HI) ? CRC_PUSH_LO  : CRC_IDLE;
            end

            if (cs_high) begin
                bit_cnt    <= 3'd0;
                in_data    <= 1'b0;
                cmd_reg    <= 8'd0;
                rx_shift   <= 7'd0;
                tx_shift   <= 8'd0;
            end else if (byte_done) begin
                bit_cnt  <= 3'd0;
                tx_shift <= 8'h00;
                if (!v_in_data) begin
                    cmd_reg <= rx_byte;
                    in_data <= 1'b1;
                    case (rx_byte)
                        CMD_TX_START: begin
                            reject <= crc_busy;     // trama nueva antes de terminar la anterior
                            if (crc_busy) begin
                                abort_flag <= 1'b1;
                            end else begin
                                crc_init   <= 1'b1;
                                first_data <= 1'b1;
                            end
                        end
                        CMD_READ_STATUS:  tx_shift  <= status_in;
                        CMD_READ_SEU:     tx_shift  <= seu_count_in;
                        CMD_READ_MBU:     tx_shift  <= mbu_count_in;
                        CMD_READ_CRC_HI:  tx_shift  <= crc_in[15:8];
                        CMD_READ_CRC_LO:  tx_shift  <= crc_in[7:0];
                        CMD_WHO_AM_I:     tx_shift  <= CHIP_ID;
                        CMD_READ_SCRUB:   tx_shift  <= scrub_count_in;
                        CMD_READ_FLAGS:   tx_shift  <= flags;
                        CMD_READ_DIV:     tx_shift  <= v_bit_div;
                        CMD_CLEAR_SEU:    seu_clear <= 1'b1;
                        CMD_BIST_INJ_ECC: bist_ecc  <= 1'b1;
                        CMD_BIST_INJ_TMR: bist_tmr  <= 1'b1;
                        CMD_TX_END_CRC:   if (!crc_busy && !v_reject) crc_push <= CRC_PUSH_HI;
                        default: ;
                    endcase
                end else if (tx_byte) begin
                    // El CRC cubre todos los bytes de la trama abierta, entren o no en la FIFO.
                    // Con un CRC pendiente o una trama rechazada no hay trama abierta: no se toca.
                    if (!crc_busy && !v_reject) begin
                        crc_valid <= 1'b1;
                        wr_data   <= rx_byte;
                    end
                    if (tx_accept) begin
                        wr_en      <= 1'b1;
                        wr_fs      <= v_first_data;
                        first_data <= 1'b0;
                    end else begin
                        ovf_flag <= 1'b1;
                        if (v_drop != 4'hF)
                            drop_cnt <= v_drop + 4'd1;
                    end
                end else if (v_cmd == CMD_WRITE_DIV) begin
                    bit_div <= rx_byte;
                end
            end else if (sck_rise) begin
                rx_shift <= {v_rx[5:0], mosi_s};
                bit_cnt  <= v_bit_cnt + 3'd1;
            end else if (sck_fall && (v_bit_cnt != 3'd0)) begin
                tx_shift <= {v_tx[6:0], 1'b0};
            end
        end
    end
endmodule

module spi_slave_v51_tmr #(
    parameter integer TMR     = 1,
    parameter [7:0]   CHIP_ID = 8'h51
) (
    input  wire        clk,
    input  wire        rst_n_a,
    input  wire        rst_n_b,
    input  wire        rst_n_c,
    input  wire        spi_cs_n,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    input  wire [7:0]  status_in,
    input  wire [7:0]  seu_count_in,
    input  wire [7:0]  mbu_count_in,
    input  wire [7:0]  scrub_count_in,
    input  wire [15:0] crc_in,
    input  wire        fifo_full,
    input  wire        underrun_in,
    output wire        fifo_wr_en,
    output wire        fifo_wr_frame_start,
    output wire [7:0]  fifo_wr_data,
    output wire        crc_init,
    output wire        crc_valid,
    output wire        seu_clear,
    output wire        bist_inj_ecc,
    output wire        bist_inj_tmr,
    output wire [7:0]  bit_div,
    output wire        seu_detected
);
    wire [23:0] y;
    assign {bit_div, spi_miso, fifo_wr_en, fifo_wr_frame_start, fifo_wr_data,
            crc_init, crc_valid, seu_clear, bist_inj_ecc, bist_inj_tmr} = y;

    generate
        if (TMR == 1) begin : gen_tmr
            wire [61:0] st_a, st_b, st_c;
            wire [2:0]  sy_a, sy_b, sy_c;

            (* keep_hierarchy *)
            spi_slave_core_v51 #(.CHIP_ID(CHIP_ID)) u_lane_a (
                .clk(clk), .rst_n(rst_n_a),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
                .status_in(status_in), .seu_count_in(seu_count_in), .mbu_count_in(mbu_count_in),
                .scrub_count_in(scrub_count_in), .crc_in(crc_in), .fifo_full(fifo_full),
                .underrun_in(underrun_in),
                .sync_a(sy_a), .sync_b(sy_b), .sync_c(sy_c), .sync_out(sy_a),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a)
            );
            (* keep_hierarchy *)
            spi_slave_core_v51 #(.CHIP_ID(CHIP_ID)) u_lane_b (
                .clk(clk), .rst_n(rst_n_b),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
                .status_in(status_in), .seu_count_in(seu_count_in), .mbu_count_in(mbu_count_in),
                .scrub_count_in(scrub_count_in), .crc_in(crc_in), .fifo_full(fifo_full),
                .underrun_in(underrun_in),
                .sync_a(sy_a), .sync_b(sy_b), .sync_c(sy_c), .sync_out(sy_b),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b)
            );
            (* keep_hierarchy *)
            spi_slave_core_v51 #(.CHIP_ID(CHIP_ID)) u_lane_c (
                .clk(clk), .rst_n(rst_n_c),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
                .status_in(status_in), .seu_count_in(seu_count_in), .mbu_count_in(mbu_count_in),
                .scrub_count_in(scrub_count_in), .crc_in(crc_in), .fifo_full(fifo_full),
                .underrun_in(underrun_in),
                .sync_a(sy_a), .sync_b(sy_b), .sync_c(sy_c), .sync_out(sy_c),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c)
            );

            tmr_maj_v51 #(.WIDTH(24)) u_out_vote (
                .a(st_a[23:0]), .b(st_b[23:0]), .c(st_c[23:0]), .y(y)
            );
            tmr_cmp_v51 #(.WIDTH(62)) u_cmp (.a(st_a), .b(st_b), .c(st_c), .err(seu_detected));
        end else begin : gen_single
            wire [61:0] st_s;
            wire [2:0]  sy_s;
            wire        unused_rst = rst_n_b & rst_n_c;

            spi_slave_core_v51 #(.CHIP_ID(CHIP_ID)) u_single (
                .clk(clk), .rst_n(rst_n_a),
                .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
                .status_in(status_in), .seu_count_in(seu_count_in), .mbu_count_in(mbu_count_in),
                .scrub_count_in(scrub_count_in), .crc_in(crc_in), .fifo_full(fifo_full),
                .underrun_in(underrun_in),
                .sync_a(sy_s), .sync_b(sy_s), .sync_c(sy_s), .sync_out(sy_s),
                .st_a(st_s), .st_b(st_s), .st_c(st_s), .st_out(st_s)
            );
            assign y            = st_s[23:0];
            assign seu_detected = 1'b0 & unused_rst;
        end
    endgenerate
endmodule

`default_nettype wire
