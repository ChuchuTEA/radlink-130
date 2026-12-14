// RadLink-130 v1/v2 - SoC Completo (SPI Esclavo -> FIFO 16x9 -> Transmisor CCSDS 131.0-B)
// Interruptores globales: TMR (0/1) y FIFO_ECC (0 = v1 TMR puro, 1 = v2 Hibrido ECC SECDED + TMR)

module radlink_soc_top #(
    parameter integer TMR      = 1,
    parameter integer FIFO_ECC = 0
) (
    input  wire clk,
    input  wire rst_n,
    input  wire tx_en,
    input  wire spi_cs_n,
    input  wire spi_sck,
    input  wire spi_mosi,
    output wire spi_miso,
    output wire tx_valid,
    output wire tx_c1,
    output wire tx_c2,
    output wire tx_busy,
    output wire seu_detected,
    output wire mbu_detected
);
    wire       fifo_wr_en;
    wire       fifo_wr_fs;
    wire [7:0] fifo_wr_data;
    wire       spi_seu_clear;
    wire       seu_spi;

    wire       fifo_full;
    wire       fifo_empty;
    wire [4:0] fifo_count;
    wire       fifo_rd_fs;
    wire [7:0] fifo_rd_data;
    wire       seu_fifo;
    wire       mbu_fifo;

    wire       tx_ready;
    wire       seu_tx;

    reg  [7:0] soc_seu_count;
    reg        mbu_sticky;

    wire [7:0] status_reg = {fifo_full, fifo_empty, (soc_seu_count != 8'd0), fifo_count};

    // Bloque 5: Interfaz SPI Esclavo
    spi_slave_tmr #(.TMR(TMR)) u_spi (
        .clk                 (clk),
        .rst_n               (rst_n),
        .spi_cs_n            (spi_cs_n),
        .spi_sck             (spi_sck),
        .spi_mosi            (spi_mosi),
        .spi_miso            (spi_miso),
        .status_in           (status_reg),
        .seu_count_in        (soc_seu_count),
        .fifo_wr_en          (fifo_wr_en),
        .fifo_wr_frame_start (fifo_wr_fs),
        .fifo_wr_data        (fifo_wr_data),
        .seu_clear           (spi_seu_clear),
        .seu_detected        (seu_spi)
    );

    // Bloque 4: FIFO de Trama (16 x 9 bits, FWFT) - Seleccionable v1 (TMR) vs v2 (ECC SECDED + TMR)
    wire tx_pop = tx_en & (~fifo_empty) & tx_ready;

    generate
        if (FIFO_ECC == 1) begin : gen_fifo_ecc
            frame_fifo_ecc #(.TMR(TMR)) u_fifo (
                .clk            (clk),
                .rst_n          (rst_n),
                .wr_en          (fifo_wr_en),
                .wr_frame_start (fifo_wr_fs),
                .wr_data        (fifo_wr_data),
                .rd_en          (tx_pop),
                .full           (fifo_full),
                .empty          (fifo_empty),
                .count          (fifo_count),
                .rd_frame_start (fifo_rd_fs),
                .rd_data        (fifo_rd_data),
                .seu_detected   (seu_fifo),
                .mbu_detected   (mbu_fifo)
            );
        end else begin : gen_fifo_tmr
            frame_fifo_tmr #(.TMR(TMR)) u_fifo (
                .clk            (clk),
                .rst_n          (rst_n),
                .wr_en          (fifo_wr_en),
                .wr_frame_start (fifo_wr_fs),
                .wr_data        (fifo_wr_data),
                .rd_en          (tx_pop),
                .full           (fifo_full),
                .empty          (fifo_empty),
                .count          (fifo_count),
                .rd_frame_start (fifo_rd_fs),
                .rd_data        (fifo_rd_data),
                .seu_detected   (seu_fifo)
            );
            assign mbu_fifo = 1'b0;
        end
    endgenerate

    // Bloques 1-3: Transmisor CCSDS completo (ASM -> Scrambler -> Convolucional)
    radlink_top #(.TMR(TMR)) u_tx (
        .clk          (clk),
        .rst_n        (rst_n),
        .frame_start  (tx_pop & fifo_rd_fs),
        .valid_in     (tx_pop),
        .data_in      (fifo_rd_data),
        .seu_clear    (spi_seu_clear),
        .ready_out    (tx_ready),
        .tx_valid     (tx_valid),
        .tx_c1        (tx_c1),
        .tx_c2        (tx_c2),
        .seu_detected (seu_tx),
        .seu_count    ()
    );

    assign tx_busy      = (~fifo_empty) | (~tx_ready);
    assign seu_detected = seu_spi | seu_fifo | seu_tx;
    assign mbu_detected = mbu_fifo | mbu_sticky;

    always @(posedge clk) begin
        if (!rst_n || spi_seu_clear) begin
            soc_seu_count <= 8'd0;
            mbu_sticky    <= 1'b0;
        end else begin
            if (seu_detected && (soc_seu_count != 8'hFF))
                soc_seu_count <= soc_seu_count + 8'd1;
            if (mbu_fifo)
                mbu_sticky <= 1'b1;
        end
    end
endmodule