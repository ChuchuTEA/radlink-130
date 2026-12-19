// Host SPI Modo 0. spi_half = medio periodo de SCK en ciclos de clk; spi_jit = 1 agrega desfase al azar.
integer spi_half = 5;
integer spi_jit  = 0;
integer jseed    = 7;
reg [7:0] rx_tmp;

task spi_wait(input integer n);
    begin
        repeat (n) @(posedge clk);
        if (spi_jit) #($unsigned($random(jseed)) % 20);
        else #1;
    end
endtask
task spi_byte(input [7:0] t, output [7:0] r);
    integer i;
    begin
        for (i = 7; i >= 0; i = i - 1) begin
            spi_mosi = t[i];
            spi_wait(spi_half);
            spi_sck = 1'b1;
            r[i] = spi_miso;
            spi_wait(spi_half);
            spi_sck = 1'b0;
        end
    end
endtask
task spi_open;  begin spi_cs_n = 1'b0; spi_wait(5); end endtask
task spi_close; begin spi_wait(5); spi_cs_n = 1'b1; spi_wait(6); end endtask
task spi_cmd(input [7:0] c);
    begin spi_open; spi_byte(c, rx_tmp); spi_close; end
endtask
task spi_read(input [7:0] c, output [7:0] v);
    begin spi_open; spi_byte(c, rx_tmp); spi_byte(8'h00, v); spi_close; end
endtask
task spi_write(input [7:0] c, input [7:0] d);
    begin spi_open; spi_byte(c, rx_tmp); spi_byte(d, rx_tmp); spi_close; end
endtask
// Envia fr[0..n-1] en una sola transaccion
task spi_frame(input integer n);
    integer k;
    begin
        spi_open;
        spi_byte(8'h01, rx_tmp);
        for (k = 0; k < n; k = k + 1) spi_byte(fr[k], rx_tmp);
        spi_close;
    end
endtask
