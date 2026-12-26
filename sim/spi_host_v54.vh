// SPI host for v5.4, mode 0. spi_half: half a period of SCK, in clk cycles; reading takes at least 7. spi_jit = 1 adds a random phase to each edge.
// Bit 7 of each command makes the number of ones even.
localparam [7:0] START = 8'h81, CONT = 8'h82, STATUS = 8'h03, SEUS = 8'h84, CLEAR = 8'h05, WHO = 8'h06, MBUS = 8'h87, CRC_HI = 8'h88, CRC_LO = 8'h09,
                 CLOSE = 8'h0A, SCRUBS = 8'h8B, BIST_ECC = 8'h0C, BIST_TMR = 8'h8D, FLAGS = 8'h8E, SET_DIV = 8'h0F, GET_DIV = 8'h90, FRAMES = 8'h11;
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
    integer h;
    begin h = spi_half; if (h < 7) spi_half = 7; spi_open; spi_byte(c, rx_tmp); spi_byte(8'h00, v); spi_close; spi_half = h; end
endtask
task spi_write(input [7:0] c, input [7:0] d);
    begin spi_open; spi_byte(c, rx_tmp); spi_byte(d, rx_tmp); spi_close; end
endtask
// Sends fr[0..n-1] in a single transaction
task spi_frame(input integer n);
    integer k;
    begin
        spi_open;
        spi_byte(START, rx_tmp);
        for (k = 0; k < n; k = k + 1) spi_byte(fr[k], rx_tmp);
        spi_close;
    end
endtask
