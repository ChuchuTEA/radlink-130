// RadLink-130 - Bloque 5: Interfaz SPI Esclavo (Modo 0: CPOL=0, CPHA=0)
// Sobremuestreo sincrono con clk del sistema (requiere f_clk >= 8 * f_sck)

module spi_slave (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       spi_cs_n,
    input  wire       spi_sck,
    input  wire       spi_mosi,
    output wire       spi_miso,
    input  wire [7:0] status_in,
    input  wire [7:0] seu_count_in,
    output reg        fifo_wr_en,
    output reg        fifo_wr_frame_start,
    output reg  [7:0] fifo_wr_data,
    output reg        seu_clear
);
    localparam [7:0] CMD_TX_START    = 8'h01;
    localparam [7:0] CMD_TX_CONT     = 8'h02;
    localparam [7:0] CMD_READ_STATUS = 8'h03;
    localparam [7:0] CMD_READ_SEU    = 8'h04;
    localparam [7:0] CMD_CLEAR_SEU   = 8'h05;
    localparam [7:0] CMD_WHO_AM_I    = 8'h06;
    localparam [7:0] CHIP_ID         = 8'h13;

    // Sincronizadores al reloj del sistema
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
            fifo_wr_en          <= 1'b0;
            fifo_wr_frame_start <= 1'b0;
            fifo_wr_data        <= 8'd0;
            seu_clear           <= 1'b0;
        end else begin
            sck_sync   <= {sck_sync[1:0], spi_sck};
            cs_sync    <= {cs_sync[1:0], spi_cs_n};
            mosi_sync  <= {mosi_sync[0], spi_mosi};
            fifo_wr_en <= 1'b0;
            seu_clear  <= 1'b0;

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
                            CMD_READ_STATUS: tx_shift <= status_in;
                            CMD_READ_SEU:    tx_shift <= seu_count_in;
                            CMD_WHO_AM_I:    tx_shift <= CHIP_ID;
                            CMD_CLEAR_SEU: begin
                                seu_clear <= 1'b1;
                                tx_shift  <= 8'h00;
                            end
                            default:         tx_shift <= 8'h00;
                        endcase
                    end else begin
                        if (cmd_reg == CMD_TX_START || cmd_reg == CMD_TX_CONT) begin
                            fifo_wr_en          <= 1'b1;
                            fifo_wr_frame_start <= first_data_byte;
                            fifo_wr_data        <= rx_byte;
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