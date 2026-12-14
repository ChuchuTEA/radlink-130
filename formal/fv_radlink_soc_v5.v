`default_nettype none

module fv_radlink_soc_v5 (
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

    wire miso_t, tv_t, c1_t, c2_t, busy_t, seu_t, mbu_t;
    wire miso_r, tv_r, c1_r, c2_r, busy_r, seu_r, mbu_r;

    radlink_soc_v5_top #(.TMR(1)) u_tmr (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(miso_t), .tx_valid(tv_t), .tx_c1(c1_t), .tx_c2(c2_t),
        .tx_busy(busy_t), .seu_detected(seu_t), .mbu_detected(mbu_t)
    );

    radlink_soc_v5_top #(.TMR(0)) u_raw (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(miso_r), .tx_valid(tv_r), .tx_c1(c1_r), .tx_c2(c2_r),
        .tx_busy(busy_r), .seu_detected(seu_r), .mbu_detected(mbu_r)
    );

    always @(posedge clk) begin
        if (f_past_valid) begin
            // Equivalencia completa del SoC v5 (TMR=1 vs TMR=0) en todos los pines funcionales
            assert(miso_t == miso_r);
            assert(tv_t   == tv_r);
            assert(c1_t   == c1_r);
            assert(c2_t   == c2_r);
            assert(busy_t == busy_r);
            assert(mbu_t  == mbu_r);
        end
    end
endmodule

`default_nettype wire
