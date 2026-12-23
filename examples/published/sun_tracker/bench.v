// The chip gets a measurement (six bytes and their CRC) and answers with two angles, their CRC and two flags. From then on, bit 3 of the first angle
// stays wrong in one of the three calculators
`timescale 1ns/1ps
module tb;
    reg clk = 0, rst_n = 0, valid = 0, ready = 0, fault = 0;
    reg [7:0] data = 0;
    reg [1:0] q = 0;
    wire in_ready0, in_ready1, v0, v1;
    wire [7:0] y0, y1;
    always #5 clk = ~clk;
    always @(negedge clk) begin
        q = q + 1;
        ready = (q == 0);
    end
`ifdef GATES
    `define CHIP(NAME, R, V, Y) top NAME (.clk_PAD(clk), .rst_n_PAD(rst_n), .in_valid_PAD(valid), .in_ready_PAD(R), .in_data_PADs(data), .out_valid_PAD(V), .out_ready_PAD(ready), .out_data_PADs(Y))
    always @(negedge clk) if (fault) begin
        if (good.\u_chip.omegaPsi[3] ) force hit.\u_chip.omegaPsi[3] = 1'b0; else force hit.\u_chip.omegaPsi[3] = 1'b1;
    end
`else
    `define CHIP(NAME, R, V, Y) chip NAME (.clk(clk), .rst_n(rst_n), .in_valid(valid), .in_ready(R), .in_data(data), .out_valid(V), .out_ready(ready), .out_data(Y))
    always @(negedge clk) if (fault) begin
        if (good.u_tmr.u_calc1.omegaPsi[3]) force hit.u_tmr.u_calc1.omegaPsi[3] = 1'b0; else force hit.u_tmr.u_calc1.omegaPsi[3] = 1'b1;
    end
`endif
    `CHIP(good, in_ready0, v0, y0);
    `CHIP(hit, in_ready1, v1, y1);

    function [7:0] crc8(input [7:0] c, input [7:0] b);
        integer i;
        begin
            crc8 = c ^ b;
            for (i = 0; i < 8; i = i + 1) crc8 = crc8[7] ? (crc8 << 1) ^ 8'h07 : crc8 << 1;
        end
    endfunction
    reg [7:0] a0 [0:7];
    reg [7:0] a1 [0:7];
    reg [47:0] m = {8'd10, 8'd2, 8'd40, 8'd5, 8'd20, 8'd3};
    reg [7:0] c = 0, k = 0;
    integer n0 = 0, n1 = 0, i;
    always @(posedge clk) if (rst_n) begin
        if (v0 && ready && n0 < 8) begin a0[n0] = y0; n0 = n0 + 1; end
        if (v1 && ready && n1 < 8) begin a1[n1] = y1; n1 = n1 + 1; end
    end
    task send(input [7:0] b);
        begin
            @(negedge clk);
            while (in_ready0 !== 1) @(negedge clk);
            valid = 1;
            data = b;
            @(negedge clk) valid = 0;
        end
    endtask
    initial begin
        repeat (5) @(negedge clk);
        rst_n = 1;
        for (i = 5; i >= 0; i = i - 1) begin
            send(m[8*i +: 8]);
            c = crc8(c, m[8*i +: 8]);
        end
        fault = 1;
        send(c);
        repeat (80) @(negedge clk);
        for (i = 0; i < 4; i = i + 1) k = crc8(k, a1[i]);
        if (n0 < 6 || n1 < 6) $display("ERROR: the chips did not answer");
        $display("%0s: the angle is %h and it should be %h, its CRC is %0s, and the chip says that %0s", {a1[0], a1[1]} === {a0[0], a0[1]} ? "harmless" : "HARM",
                 {a1[0], a1[1]}, {a0[0], a0[1]}, k === a1[4] ? "right" : "wrong", a1[5][2] ? "a copy disagreed" : "all is well");
        $finish(0);
    end
endmodule
