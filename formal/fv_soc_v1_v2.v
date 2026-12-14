// RadLink-130 v1 vs v2: Equivalencia exacta ciclo a ciclo del SoC completo + testigo RF v2
module fv_soc_v1_v2 (
    input wire clk,
    input wire rst_n,
    input wire tx_en,
    input wire spi_cs_n,
    input wire spi_sck,
    input wire spi_mosi
);
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);
`ifdef FORMAL_COVER
        if (f_past_valid)
            assume(rst_n);
`endif
    end

    wire spi_miso_v2, tx_valid_v2, tx_c1_v2, tx_c2_v2, tx_busy_v2, seu_v2, mbu_v2;

    radlink_soc_top #(.TMR(1), .FIFO_ECC(1)) u_v2 (
        .clk          (clk),
        .rst_n        (rst_n),
        .tx_en        (tx_en),
        .spi_cs_n     (spi_cs_n),
        .spi_sck      (spi_sck),
        .spi_mosi     (spi_mosi),
        .spi_miso     (spi_miso_v2),
        .tx_valid     (tx_valid_v2),
        .tx_c1        (tx_c1_v2),
        .tx_c2        (tx_c2_v2),
        .tx_busy      (tx_busy_v2),
        .seu_detected (seu_v2),
        .mbu_detected (mbu_v2)
    );

`ifdef FORMAL_COVER
    always @(posedge clk) begin
        if (f_past_valid) begin
            cover(tx_valid_v2);
        end
    end
`else
    wire spi_miso_v1, tx_valid_v1, tx_c1_v1, tx_c2_v1, tx_busy_v1, seu_v1, mbu_v1;

    radlink_soc_top #(.TMR(1), .FIFO_ECC(0)) u_v1 (
        .clk          (clk),
        .rst_n        (rst_n),
        .tx_en        (tx_en),
        .spi_cs_n     (spi_cs_n),
        .spi_sck      (spi_sck),
        .spi_mosi     (spi_mosi),
        .spi_miso     (spi_miso_v1),
        .tx_valid     (tx_valid_v1),
        .tx_c1        (tx_c1_v1),
        .tx_c2        (tx_c2_v1),
        .tx_busy      (tx_busy_v1),
        .seu_detected (seu_v1),
        .mbu_detected (mbu_v1)
    );

    always @(posedge clk) begin
        if (f_past_valid) begin
            assert(spi_miso_v2 == spi_miso_v1);
            assert(tx_valid_v2 == tx_valid_v1);
            assert(tx_c1_v2    == tx_c1_v1);
            assert(tx_c2_v2    == tx_c2_v1);
            assert(tx_busy_v2  == tx_busy_v1);
            assert(seu_v2      == 1'b0);
            assert(mbu_v2      == 1'b0);
        end
    end
`endif
endmodule