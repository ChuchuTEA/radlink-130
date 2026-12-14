`default_nettype none

module fv_radlink_soc_v3 (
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
    end

    wire miso_tmr, tv_tmr, c1_tmr, c2_tmr, busy_tmr, seu_tmr, mbu_tmr;
    wire miso_raw, tv_raw, c1_raw, c2_raw, busy_raw, seu_raw, mbu_raw;

    radlink_soc_v3_top #(.TMR(1)) u_tmr (
        .clk          (clk),
        .rst_n        (rst_n),
        .tx_en        (tx_en),
        .spi_cs_n     (spi_cs_n),
        .spi_sck      (spi_sck),
        .spi_mosi     (spi_mosi),
        .spi_miso     (miso_tmr),
        .tx_valid     (tv_tmr),
        .tx_c1        (c1_tmr),
        .tx_c2        (c2_tmr),
        .tx_busy      (busy_tmr),
        .seu_detected (seu_tmr),
        .mbu_detected (mbu_tmr)
    );

    radlink_soc_v3_top #(.TMR(0)) u_raw (
        .clk          (clk),
        .rst_n        (rst_n),
        .tx_en        (tx_en),
        .spi_cs_n     (spi_cs_n),
        .spi_sck      (spi_sck),
        .spi_mosi     (spi_mosi),
        .spi_miso     (miso_raw),
        .tx_valid     (tv_raw),
        .tx_c1        (c1_raw),
        .tx_c2        (c2_raw),
        .tx_busy      (busy_raw),
        .seu_detected (seu_raw),
        .mbu_detected (mbu_raw)
    );

    always @(posedge clk) begin
        if (f_past_valid) begin
            // 1) Equivalencia exacta de todos los pines del SoC v3 (TMR=1 vs TMR=0)
            assert(miso_tmr == miso_raw);
            assert(tv_tmr   == tv_raw);
            assert(c1_tmr   == c1_raw);
            assert(c2_tmr   == c2_raw);
            assert(busy_tmr == busy_raw);

            // 2) Cero falsas alarmas de radiacion en operacion nominal
            assert(seu_tmr  == 1'b0);
            assert(mbu_tmr  == 1'b0);
            assert(seu_raw  == 1'b0);
            assert(mbu_raw  == 1'b0);
        end
    end
endmodule

`default_nettype wire