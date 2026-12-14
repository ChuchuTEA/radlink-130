// RadLink-130 v2 Formal: SoC Completo Hibrido (ECC SECDED + TMR) bajo Tormenta SEU Multi-Etapa
module fv_radlink_soc_v2 (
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

    wire miso_v2, vld_v2, c1_v2, c2_v2, busy_v2, seu_v2, mbu_v2;

    radlink_soc_top #(.TMR(1), .FIFO_ECC(1)) dut_v2 (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_v2),
        .tx_valid(vld_v2), .tx_c1(c1_v2), .tx_c2(c2_v2),
        .tx_busy(busy_v2), .seu_detected(seu_v2), .mbu_detected(mbu_v2)
    );

`ifndef FORMAL_COVER
    wire miso_raw, vld_raw, c1_raw, c2_raw, busy_raw, seu_raw, mbu_raw;

    radlink_soc_top #(.TMR(0), .FIFO_ECC(0)) dut_raw (
        .clk(clk), .rst_n(rst_n), .tx_en(tx_en),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_raw),
        .tx_valid(vld_raw), .tx_c1(c1_raw), .tx_c2(c2_raw),
        .tx_busy(busy_raw), .seu_detected(seu_raw), .mbu_detected(mbu_raw)
    );
`endif

    always @(posedge clk) begin
        if (f_past_valid) begin
`ifndef FORMAL_COVER
            assert(vld_v2  == vld_raw);
            assert(c1_v2   == c1_raw);
            assert(c2_v2   == c2_raw);
            assert(busy_v2 == busy_raw);
            assert(mbu_v2  == 1'b0);
`ifdef FORMAL_NO_FAULT
            assert(miso_v2 == miso_raw);
            assert(seu_v2  == 1'b0);
`endif
`else
            // Testigo extremo a extremo v2: SPI -> FIFO ECC -> CCSDS RF activo en medio de un SEU
            cover(vld_v2 && seu_v2);
`endif
        end
    end
endmodule