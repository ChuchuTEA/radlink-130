`default_nettype none

// RadLink-130 v5.4 - SPI slave (mode 0), one block per lane
//
// The same registers and the same answers as in v5.2 and v5.3. Three things are new:
//  - Bit 7 of the command is a check bit: the byte always has an even number of ones. The other seven bits keep the numbers
//    of v5.3, so 0x01 becomes 0x81 and 0x03 stays 0x03. If one bit of a command changes on its way, the chip ignores it.
//    Before, a command that reads could become one that writes, or a self-test, which breaks things on purpose.
//  - TX_END_CRC closes the frame. A second one does nothing, so it can be sent twice: it is the only byte that the program
//    cannot check.
//  - Bytes only enter with a frame open. The others are dropped and reported, like the ones that do not fit.
module spi_slave_core_v54 #(
    parameter [7:0] CHIP_ID = 8'h54
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        cs_high,         // pins already sampled, voted and filtered
    input  wire        sck_s,
    input  wire        mosi_s,
    input  wire [7:0]  status_in,
    input  wire [7:0]  seu_count_in,
    input  wire [7:0]  mbu_count_in,
    input  wire [7:0]  scrub_count_in,
    input  wire [15:0] crc_in,
    input  wire        fifo_full,
    input  wire        underrun_in,
    input  wire [7:0]  frame_in,        // {frames damaged, frames sent}
    input  wire [60:0] v_st,            // state after the vote
    output wire [60:0] st_out
);
    localparam [6:0] CMD_TX_START     = 7'h01;
    localparam [6:0] CMD_TX_CONT      = 7'h02;
    localparam [6:0] CMD_READ_STATUS  = 7'h03;
    localparam [6:0] CMD_READ_SEU     = 7'h04;
    localparam [6:0] CMD_CLEAR_SEU    = 7'h05;
    localparam [6:0] CMD_WHO_AM_I     = 7'h06;
    localparam [6:0] CMD_READ_MBU     = 7'h07;
    localparam [6:0] CMD_READ_CRC_HI  = 7'h08;
    localparam [6:0] CMD_READ_CRC_LO  = 7'h09;
    localparam [6:0] CMD_TX_END_CRC   = 7'h0A;
    localparam [6:0] CMD_READ_SCRUB   = 7'h0B;
    localparam [6:0] CMD_BIST_INJ_ECC = 7'h0C;
    localparam [6:0] CMD_BIST_INJ_TMR = 7'h0D;
    localparam [6:0] CMD_READ_FLAGS   = 7'h0E;
    localparam [6:0] CMD_WRITE_DIV    = 7'h0F;
    localparam [6:0] CMD_READ_DIV     = 7'h10;
    localparam [6:0] CMD_READ_FRAME   = 7'h11;

    localparam [1:0] CRC_IDLE    = 2'd0;
    localparam [1:0] CRC_PUSH_HI = 2'd1;
    localparam [1:0] CRC_PUSH_LO = 2'd2;

    reg [2:0] bit_cnt;
    reg       in_data;
    reg       first_data;
    reg [6:0] cmd_reg;
    reg [6:0] rx_shift;
    reg [1:0] crc_push;
    reg       sck_prev;
    reg       ovf_flag;
    reg       udr_flag;
    reg       abort_flag;
    reg       reject;                   // no frame open: the last one was closed, or could not start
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

    wire [2:0] v_bit_cnt;
    wire       v_in_data, v_first_data, v_sck_prev, v_ovf, v_udr, v_abort, v_reject;
    wire [6:0] v_cmd;
    wire [7:0] v_tx, v_bit_div, v_wr_data;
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
    wire [6:0] cmd       = (^rx_byte) ? 7'd0 : rx_byte[6:0];     // an odd number of ones: not a command
    wire       crc_busy  = (v_crc_push != CRC_IDLE);
    wire [7:0] flags     = {v_ovf, v_udr, v_abort, crc_busy, v_drop};
    wire       byte_done = !cs_high && sck_rise && (v_bit_cnt == 3'd7);
    wire       tx_byte   = byte_done && v_in_data &&
                           ((v_cmd == CMD_TX_START) || (v_cmd == CMD_TX_CONT));
    // fifo_full does not count yet the word that is entering in this cycle: with 15 words, it has to wait for it
    wire       room      = !fifo_full && !(v_wr_en && (status_in[3:0] == 4'd15));
    wire       tx_accept = tx_byte && !v_reject && room;

    always @(posedge clk) begin
        if (!rst_n) begin
            bit_cnt    <= 3'd0;
            in_data    <= 1'b0;
            first_data <= 1'b0;
            cmd_reg    <= 7'd0;
            rx_shift   <= 7'd0;
            crc_push   <= CRC_IDLE;
            sck_prev   <= 1'b0;
            ovf_flag   <= 1'b0;
            udr_flag   <= 1'b0;
            abort_flag <= 1'b0;
            reject     <= 1'b1;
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

            // By default, each register takes the value of the vote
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

            // Pulses of one cycle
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

            // The two bytes of the CRC, the high one first
            if (crc_busy && !fifo_full && !v_wr_en) begin
                wr_en    <= 1'b1;
                wr_fs    <= v_first_data;           // a frame with no data: the CRC carries the mark of the start
                first_data <= 1'b0;
                wr_data  <= (v_crc_push == CRC_PUSH_HI) ? crc_in[15:8] : crc_in[7:0];
                crc_push <= (v_crc_push == CRC_PUSH_HI) ? CRC_PUSH_LO  : CRC_IDLE;
            end

            if (cs_high) begin
                bit_cnt    <= 3'd0;
                in_data    <= 1'b0;
                cmd_reg    <= 7'd0;
                rx_shift   <= 7'd0;
                tx_shift   <= 8'd0;
            end else if (byte_done) begin
                bit_cnt  <= 3'd0;
                tx_shift <= 8'h00;
                if (!v_in_data) begin
                    cmd_reg <= cmd;
                    in_data <= 1'b1;
                    case (cmd)
                        CMD_TX_START: begin
                            reject <= crc_busy;     // a new frame before the last one is over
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
                        CMD_READ_FRAME:   tx_shift  <= frame_in;
                        CMD_CLEAR_SEU:    seu_clear <= 1'b1;
                        CMD_BIST_INJ_ECC: bist_ecc  <= 1'b1;
                        CMD_BIST_INJ_TMR: bist_tmr  <= 1'b1;
                        CMD_TX_END_CRC: if (!v_reject) begin
                            crc_push <= CRC_PUSH_HI;
                            reject   <= 1'b1;       // closed
                        end
                        default: ;
                    endcase
                end else if (tx_byte) begin
                    // The CRC covers every byte of the open frame, whether it fits in the memory or not
                    if (!v_reject) begin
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

`default_nettype wire
