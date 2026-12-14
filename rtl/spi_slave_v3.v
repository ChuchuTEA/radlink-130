`default_nettype none

// RadLink-130 v3 - Interfaz SPI Esclavo (Modo 0: CPOL=0, CPHA=0)
// Compatible hacia atras con v1/v2 + lectura MBU/CRC e inyeccion automatica FECF (CRC-16)
module spi_slave_v3 #(
    parameter [7:0] CHIP_ID = 8'h30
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
    input  wire [15:0] crc_in,
    input  wire        fifo_full,
    output reg         fifo_wr_en,
    output reg         fifo_wr_frame_start,
    output reg  [7:0]  fifo_wr_data,
    output reg         crc_init,
    output reg         crc_valid,
    output reg         seu_clear
);
    localparam [7:0] CMD_TX_START    = 8'h01;
    localparam [7:0] CMD_TX_CONT     = 8'h02;
    localparam [7:0] CMD_READ_STATUS = 8'h03;
    localparam [7:0] CMD_READ_SEU    = 8'h04;
    localparam [7:0] CMD_CLEAR_SEU   = 8'h05;
    localparam [7:0] CMD_WHO_AM_I    = 8'h06;
    localparam [7:0] CMD_READ_MBU    = 8'h07;
    localparam [7:0] CMD_READ_CRC_HI = 8'h08;
    localparam [7:0] CMD_READ_CRC_LO = 8'h09;
    localparam [7:0] CMD_TX_END_CRC  = 8'h0A;

    localparam [1:0] CRC_IDLE    = 2'd0;
    localparam [1:0] CRC_PUSH_HI = 2'd1;
    localparam [1:0] CRC_PUSH_LO = 2'd2;

    reg [2:0] sck_sync;
    reg [2:0] cs_sync;
    reg [1:0] mosi_sync;

    wire cs_high  = cs_sync[1];
    wire sck_rise = (sck_sync[2:1] == 2'b01);
    wire sck_fall = (sck_sync[2:1] == 2'b10);
    wire mosi_s   = mosi_sync[1];

    reg [2:0] bit_cnt;
    reg       in_data_phase;
    reg       first_data_byte;
    reg [7:0] cmd_reg;
    reg [6:0] rx_shift;
    reg [7:0] tx_shift;
    reg [1:0] crc_push_st;

    wire [7:0] rx_byte = {rx_shift, mosi_s};

    assign spi_miso = tx_shift[7];

    always @(posedge clk) begin
        if (!rst_n) begin
            sck_sync            <= 3'b000;
            cs_sync             <= 3'b111;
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
        end else begin
            sck_sync   <= {sck_sync[1:0], spi_sck};
            cs_sync    <= {cs_sync[1:0], spi_cs_n};
            mosi_sync  <= {mosi_sync[0], spi_mosi};
            fifo_wr_en <= 1'b0;
            crc_init   <= 1'b0;
            crc_valid  <= 1'b0;
            seu_clear  <= 1'b0;

            // Inyeccion automatica de los 2 bytes FECF (MSB -> LSB) sin depender de CS_N
            if (crc_push_st == CRC_PUSH_HI) begin
                if (!fifo_full && !fifo_wr_en) begin
                    fifo_wr_en          <= 1'b1;
                    fifo_wr_frame_start <= 1'b0;
                    fifo_wr_data        <= crc_in[15:8];
                    crc_push_st         <= CRC_PUSH_LO;
                end
            end else if (crc_push_st == CRC_PUSH_LO) begin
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
                if (bit_cnt == 3'd7) begin
                    bit_cnt <= 3'd0;
                    if (!in_data_phase) begin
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
                            CMD_CLEAR_SEU: begin
                                seu_clear <= 1'b1;
                                tx_shift  <= 8'h00;
                            end
                            CMD_TX_END_CRC: begin
                                if (crc_push_st == CRC_IDLE)
                                    crc_push_st <= CRC_PUSH_HI;
                                tx_shift <= 8'h00;
                            end
                            default:         tx_shift <= 8'h00;
                        endcase
                    end else begin
                        if ((cmd_reg == CMD_TX_START || cmd_reg == CMD_TX_CONT) &&
                            (crc_push_st == CRC_IDLE) && !fifo_full) begin
                            fifo_wr_en          <= 1'b1;
                            fifo_wr_frame_start <= first_data_byte;
                            fifo_wr_data        <= rx_byte;
                            crc_valid           <= 1'b1;
                            first_data_byte     <= 1'b0;
                        end
                        tx_shift <= 8'h00;
                    end
                end else begin
                    rx_shift <= {rx_shift[5:0], mosi_s};
                    bit_cnt  <= bit_cnt + 3'd1;
                end
            end else if (sck_fall) begin
                if (bit_cnt != 3'd0) begin
                    tx_shift <= {tx_shift[6:0], 1'b0};
                end
            end
        end
    end
endmodule

`default_nettype wire