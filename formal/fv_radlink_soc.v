// RadLink-130 Formal Nivel 4B: SoC Completo (12 RTL) bajo Tormenta SEU Multi-Etapa
module fv_radlink_soc (
    input wire clk,
    input wire rst_n,
    input wire tx_en,
    input wire spi_cs_n,
    input wire spi_sck,
    input wire spi_mosi
);
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

`ifdef FORMAL_COVER
    reg sck_tog = 1'b0;
    always @(posedge clk) sck_tog <= ~sck_tog;
`endif

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);
`ifdef FORMAL_COVER
        if (f_past_valid)
            assume(rst_n);
        assume(spi_sck == sck_tog);
`endif
    end

    wire miso_tmr, vld_tmr, c1_tmr, c2_tmr, busy_tmr, seu_tmr;

    radlink_soc_top #(.TMR(1)) dut_tmr (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_tmr),
        .tx_valid(vld_tmr), .tx_c1(c1_tmr), .tx_c2(c2_tmr),
        .tx_busy(busy_tmr), .seu_detected(seu_tmr)
    );

`ifndef FORMAL_COVER
    wire miso_raw, vld_raw, c1_raw, c2_raw, busy_raw, seu_raw;

    radlink_soc_top #(.TMR(0)) dut_raw (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_raw),
        .tx_valid(vld_raw), .tx_c1(c1_raw), .tx_c2(c2_raw),
        .tx_busy(busy_raw), .seu_detected(seu_raw)
    );
`endif

    always @(posedge clk) begin
        if (f_past_valid) begin
`ifndef FORMAL_COVER
            assert(vld_tmr  == vld_raw);
            assert(c1_tmr   == c1_raw);
            assert(c2_tmr   == c2_raw);
            assert(busy_tmr == busy_raw);
`ifdef FORMAL_NO_FAULT
            assert(miso_tmr == miso_raw);
            assert(seu_tmr  == 1'b0);
`endif
`else
            // Testigo extremo a extremo: SPI -> FIFO -> CCSDS RF activo en medio de un SEU
            cover(vld_tmr && seu_tmr);
`endif
        end
    end
endmodule