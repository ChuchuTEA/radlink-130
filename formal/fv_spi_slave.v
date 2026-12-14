// RadLink-130 Formal Nivel 3: Protocolo SPI Esclavo Modo 0 + Equivalencia TMR
module fv_spi_slave (
    input wire       clk,
    input wire       rst_n,
    input wire       spi_cs_n,
    input wire       spi_sck,
    input wire       spi_mosi,
    input wire [7:0] status_in,
    input wire [7:0] seu_count_in
);
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);
    end

    wire       miso_raw, we_raw, wfs_raw, clr_raw, seu_raw;
    wire [7:0] wd_raw;
    wire       miso_tmr, we_tmr, wfs_tmr, clr_tmr, seu_tmr;
    wire [7:0] wd_tmr;

    spi_slave_tmr #(.TMR(0)) dut_raw (
        .clk(clk), .rst_n(rst_n),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_raw),
        .status_in(status_in), .seu_count_in(seu_count_in),
        .fifo_wr_en(we_raw), .fifo_wr_frame_start(wfs_raw), .fifo_wr_data(wd_raw),
        .seu_clear(clr_raw), .seu_detected(seu_raw)
    );

    spi_slave_tmr #(.TMR(1)) dut_tmr (
        .clk(clk), .rst_n(rst_n),
        .spi_cs_n(spi_cs_n), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(miso_tmr),
        .status_in(status_in), .seu_count_in(seu_count_in),
        .fifo_wr_en(we_tmr), .fifo_wr_frame_start(wfs_tmr), .fifo_wr_data(wd_tmr),
        .seu_clear(clr_tmr), .seu_detected(seu_tmr)
    );

    // Monitores auxiliares para aserciones de idle y lectura WHO_AM_I
    reg [2:0] cs_hist;
    reg [2:0] sck_hist;
    reg [7:0] miso_cap;
    wire mon_sck_rise = (sck_hist[2:1] == 2'b01);

    always @(posedge clk) begin
        if (!rst_n) begin
            cs_hist  <= 3'b111;
            sck_hist <= 3'b000;
            miso_cap <= 8'd0;
        end else begin
            cs_hist  <= {cs_hist[1:0], spi_cs_n};
            sck_hist <= {sck_hist[1:0], spi_sck};
            if (cs_hist[1])
                miso_cap <= 8'd0;
            else if (mon_sck_rise)
                miso_cap <= {miso_cap[6:0], miso_tmr};
        end
    end

    always @(posedge clk) begin
        if (f_past_valid) begin
            // 1. Equivalencia exacta TMR=0 vs TMR=1 ante cualquier senal SPI
            assert({miso_tmr, we_tmr, wfs_tmr, wd_tmr, clr_tmr} ==
                   {miso_raw, we_raw, wfs_raw, wd_raw, clr_raw});
            assert(seu_tmr == 1'b0);

            // 2. Pulsos fifo_wr_en y seu_clear son estrictamente de 1 solo ciclo
            if ($past(f_past_valid)) begin
                if ($past(we_tmr))  assert(!we_tmr);
                if ($past(clr_tmr)) assert(!clr_tmr);
            end

            // 3. Nunca hay escritura FIFO ni clear simultaneos en el mismo ciclo
            assert(!(we_tmr && clr_tmr));

            // 4. Con chip-select inactivo (cs_n=1 estable), cero escrituras ni clears espurios
            if (cs_hist[2:1] == 2'b11) begin
                assert(!we_tmr);
                assert(!clr_tmr);
            end

            // Testigos cover: el solver sintetiza solo tramas SPI validas
            cover(we_tmr && wfs_tmr && wd_tmr == 8'hA5);
            cover(clr_tmr);
            cover(miso_cap == 8'h13 && status_in != 8'h13 && seu_count_in != 8'h13);
        end
    end
endmodule