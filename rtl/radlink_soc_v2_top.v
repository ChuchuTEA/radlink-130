// RadLink-130 v2 Top fisico para sintesis y P&R en SKY130 (LibreLane)
module radlink_soc_v2_top (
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
    radlink_soc_top #(
        .TMR      (1),
        .FIFO_ECC (1)
    ) u_soc_v2 (
        .clk          (clk),
        .rst_n        (rst_n),
        .tx_en        (tx_en),
        .spi_cs_n     (spi_cs_n),
        .spi_sck      (spi_sck),
        .spi_mosi     (spi_mosi),
        .spi_miso     (spi_miso),
        .tx_valid     (tx_valid),
        .tx_c1        (tx_c1),
        .tx_c2        (tx_c2),
        .tx_busy      (tx_busy),
        .seu_detected (seu_detected),
        .mbu_detected (mbu_detected)
    );
endmodule