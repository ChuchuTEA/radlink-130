`timescale 1ns/1ps
`default_nettype none
// The gates of the chip on a desk, with a program at the other end of the SPI. The program writes one order per line in the standard input and gets one number back.
// The same orders as chip.cc. Time only moves while an order needs it.
module chip;
    reg clk = 0, rst_n = 0, tx_en = 0, cs_n = 1, sck = 0, mosi = 0;
    wire miso, tx_valid, tx_c1, tx_c2, tx_busy, seu, mbu;
    real half = 125.0;
    always #10 clk = ~clk;

    gates dut (.clk(clk), .rst_n(rst_n), .tx_en(tx_en), .spi_cs_n(cs_n), .spi_sck(sck), .spi_mosi(mosi), .spi_miso(miso),
               .tx_valid(tx_valid), .tx_c1(tx_c1), .tx_c2(tx_c2), .tx_busy(tx_busy), .seu_detected(seu), .mbu_detected(mbu));

    integer symbols, sent = 0, cycle = 0, r, n, i;
    reg [7:0] op, got;
    integer answer;
    reg [8*200-1:0] file;
    always @(posedge clk) begin
        cycle = cycle + 1;
        if (tx_valid === 1'b1) begin $fwrite(symbols, "%0d\n", cycle * 4 + {tx_c1, tx_c2}); sent = sent + 1; end
    end

    initial begin
        r = $value$plusargs("symbols=%s", file);
        symbols = $fopen(file, "w");
        forever begin
            r = $fscanf(32'h8000_0000, " %c %d", op, n);
            if (r != 2) $finish;
            answer = 0;
            case (op)
                "p": ;                                  // 50 MHz
                "h": half = n / 1000.0;
                "s": cs_n = n[0];
                "e": tx_en = n[0];
                "r": begin rst_n = n[0]; if (!n[0]) $fwrite(symbols, "-1\n"); end
                "w": #(n);
                "b": answer = tx_busy;
                "n": answer = sent;
                "c": answer = cycle;
                "x": for (i = 7; i >= 0; i = i - 1) begin
                    mosi = n[i];
                    #(half) got[i] = miso; sck = 1;
                    #(half) sck = 0;
                    answer = got;
                end
                default: $finish;
            endcase
            $display("%0d", answer);
            $fflush;
        end
    end
endmodule
`default_nettype wire
