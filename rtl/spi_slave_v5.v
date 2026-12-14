`default_nettype none

// RadLink-130 v5.0 - Interfaz SPI Esclavo (Modo 0: CPOL=0, CPHA=0) con SH-TMR y votador local
// - Compatible 100% con comandos 0x01-0x0A
// - Agrega 0x0B (CMD_READ_SCRUB), 0x0C (CMD_BIST_INJ_ECC), 0x0D (CMD_BIST_INJ_TMR)
// - CHIP_ID = 8'h50 por defecto para silicio v5.0
// - Sincronizadores CDC locales sin voto inter-dominio; FSM y registros de trama en SH-TMR (30 bits)
(* keep_hierarchy *)
module spi_slave_v5 #(
    parameter [7:0] CHIP_ID = 8'h50
) (
    input  wire        clk,
    input  wire        rst_n,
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
    input  wire [29:0] st_a,
    input  wire [29:0] st_b,
    input  wire [29:0] st_c,
    output wire [29:0] st_out,
    output reg         fifo_wr_en,
    output reg         fifo_wr_frame_start,
    output reg  [7:0]  fifo_wr_data,
    output reg         crc_init,
    output reg         crc_valid,
    output reg         seu_clear,
    output reg         bist_inj_ecc,
    output reg         bist_inj_tmr,
    output wire        local_seu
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

    localparam [1:0] CRC_IDLE    = 2'd0;
    localparam [1:0] CRC_PUSH_HI = 2'd1;
    localparam [1:0] CRC_PUSH_LO = 2'd2;

    // Sincronizadores CDC estrictamente locales (sin cruce de metaestabilidad entre dominios)
    reg [2:0] sck_sync;
    reg [1:0] cs_sync;
    reg [1:0] mosi_sync;

    wire cs_high  = cs_sync[1];
    wire sck_rise = (sck_sync[2:1] == 2'b01);
    wire sck_fall = (sck_sync[2:1] == 2'b10);
    wire mosi_s   = mosi_sync[1];

    // Estado de FSM y registros de trama en SH-TMR (30 bits)
    reg [2:0] bit_cnt;
    reg       in_data_phase;
    reg       first_data_byte;
    reg [7:0] cmd_reg;
    reg [6:0] rx_shift;
    reg [7:0] tx_shift;
    reg [1:0] crc_push_st;

    assign st_out = {
        bit_cnt, in_data_phase, first_data_byte,
        cmd_reg, rx_shift, tx_shift, crc_push_st
    };

    wire [29:0] voted_st;
    tmr_voter_v5 #(.WIDTH(30)) u_local_vote (
        .a       (st_a),
        .b       (st_b),
        .c       (st_c),
        .y       (voted_st),
        .seu_err (local_seu)
    );

    wire [2:0] v_bit_cnt         = voted_st[29:27];
    wire       v_in_data_phase   = voted_st[26];
    wire       v_first_data_byte = voted_st[25];
    wire [7:0] v_cmd_reg         = voted_st[24:17];
    wire [6:0] v_rx_shift        = voted_st[16:10];
    wire [7:0] v_tx_shift        = voted_st[9:2];
    wire [1:0] v_crc_push_st     = voted_st[1:0];

    wire [7:0] rx_byte = {v_rx_shift, mosi_s};

    assign spi_miso = tx_shift[7];

    always @(posedge clk) begin
        if (!rst_n) begin
            sck_sync            <= 3'b000;
            cs_sync             <= 2'b11;
            mosi_sync           <= 2'b00;
            bit_cnt             <= 3'd0;
            in_data_phase       <= 1'b0;
            first_data_byte     <= 1'b0;
            cmd_reg             <= 8'd0;
            rx_shift            <= 7'd0;
            tx_shift            <= 8'd0;
            crc_push_st         <= CRC_IDLE;
            fifo_wr_en          <= 1'b0;
            fifo_wr_frame_start <= 1'b0;
            fifo_wr_data        <= 8'd0;
            crc_init            <= 1'b0;
            crc_valid           <= 1'b0;
            seu_clear           <= 1'b0;
            bist_inj_ecc        <= 1'b0;
            bist_inj_tmr        <= 1'b0;
        end else begin
            sck_sync     <= {sck_sync[1:0], spi_sck};
            cs_sync      <= {cs_sync[0], spi_cs_n};
            mosi_sync    <= {mosi_sync[0], spi_mosi};
            fifo_wr_en   <= 1'b0;
            crc_init     <= 1'b0;
            crc_valid    <= 1'b0;
            seu_clear    <= 1'b0;
            bist_inj_ecc <= 1'b0;
            bist_inj_tmr <= 1'b0;

            // Autocuracion por defecto desde estado votado
            bit_cnt         <= v_bit_cnt;
            in_data_phase   <= v_in_data_phase;
            first_data_byte <= v_first_data_byte;
            cmd_reg         <= v_cmd_reg;
            rx_shift        <= v_rx_shift;
            tx_shift        <= v_tx_shift;
            crc_push_st     <= v_crc_push_st;

            // Inyeccion automatica de los 2 bytes FECF (MSB -> LSB)
            if (v_crc_push_st == CRC_PUSH_HI) begin
                if (!fifo_full && !fifo_wr_en) begin
                    fifo_wr_en          <= 1'b1;
                    fifo_wr_frame_start <= 1'b0;
                    fifo_wr_data        <= crc_in[15:8];
                    crc_push_st         <= CRC_PUSH_LO;
                end
            end else if (v_crc_push_st == CRC_PUSH_LO) begin
                if (!fifo_full && !fifo_wr_en) begin
                    fifo_wr_en          <= 1'b1;
                    fifo_wr_frame_start <= 1'b0;
                    fifo_wr_data        <= crc_in[7:0];
                    crc_push_st         <= CRC_IDLE;
                end
            end

            if (cs_high) begin
                bit_cnt         <= 3'd0;
                in_data_phase   <= 1'b0;
                first_data_byte <= 1'b0;
                cmd_reg         <= 8'd0;
                rx_shift        <= 7'd0;
                tx_shift        <= 8'd0;
            end else if (sck_rise) begin
                if (v_bit_cnt == 3'd7) begin
                    bit_cnt <= 3'd0;
                    if (!v_in_data_phase) begin
                        cmd_reg         <= rx_byte;
                        in_data_phase   <= 1'b1;
                        first_data_byte <= (rx_byte == CMD_TX_START);
                        case (rx_byte)
                            CMD_TX_START: begin
                                crc_init <= 1'b1;
                                tx_shift <= 8'h00;
                            end
                            CMD_READ_STATUS: tx_shift <= status_in;
                            CMD_READ_SEU:    tx_shift <= seu_count_in;
                            CMD_READ_MBU:    tx_shift <= mbu_count_in;
                            CMD_READ_CRC_HI: tx_shift <= crc_in[15:8];
                            CMD_READ_CRC_LO: tx_shift <= crc_in[7:0];
                            CMD_WHO_AM_I:    tx_shift <= CHIP_ID;
                            CMD_READ_SCRUB:  tx_shift <= scrub_count_in;
                            CMD_CLEAR_SEU: begin
                                seu_clear <= 1'b1;
                                tx_shift  <= 8'h00;
                            end
                            CMD_TX_END_CRC: begin
                                if (v_crc_push_st == CRC_IDLE)
                                    crc_push_st <= CRC_PUSH_HI;
                                tx_shift <= 8'h00;
                            end
                            CMD_BIST_INJ_ECC: begin
                                bist_inj_ecc <= 1'b1;
                                tx_shift     <= 8'h00;
                            end
                            CMD_BIST_INJ_TMR: begin
                                bist_inj_tmr <= 1'b1;
                                tx_shift     <= 8'h00;
                            end
                            default: tx_shift <= 8'h00;
                        endcase
                    end else begin
                        if ((v_cmd_reg == CMD_TX_START || v_cmd_reg == CMD_TX_CONT) &&
                            (v_crc_push_st == CRC_IDLE) && !fifo_full) begin
                            fifo_wr_en          <= 1'b1;
                            fifo_wr_frame_start <= v_first_data_byte;
                            fifo_wr_data        <= rx_byte;
                            crc_valid           <= 1'b1;
                            first_data_byte     <= 1'b0;
                        end
                        tx_shift <= 8'h00;
                    end
                end else begin
                    rx_shift <= {v_rx_shift[5:0], mosi_s};
                    bit_cnt  <= v_bit_cnt + 3'd1;
                end
            end else if (sck_fall) begin
                if (v_bit_cnt != 3'd0) begin
                    tx_shift <= {v_tx_shift[6:0], 1'b0};
                end
            end
        end
    end
endmodule

`default_nettype wire
