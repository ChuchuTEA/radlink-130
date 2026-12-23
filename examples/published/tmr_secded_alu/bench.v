// The chip adds 0 and 42. During the cycle in which it stores the result, bit 0 of one ALU is wrong: the second of the three in the authors'
// Verilog, and the only one left in the gates. good and hit are two equal chips with the same inputs
`timescale 1ns/1ps
module tb;
    reg clk = 0, rst_n = 0;
    reg [7:0] ui = 0;
    wire [7:0] y0, y1, f0, f1;
    always #5 clk = ~clk;
    tt_um_tmr_secded_alu good (.ui_in(ui), .uo_out(y0), .uio_in(8'd0), .uio_out(f0), .uio_oe(), .ena(1'b1), .clk(clk), .rst_n(rst_n));
    tt_um_tmr_secded_alu hit  (.ui_in(ui), .uo_out(y1), .uio_in(8'd0), .uio_out(f1), .uio_oe(), .ena(1'b1), .clk(clk), .rst_n(rst_n));

    task strobe(input [1:0] mode, input [3:0] data, input fault);
        begin
            @(negedge clk) ui = {1'b0, 1'b1, mode, data};
            repeat (2) @(negedge clk);
`ifdef GATES
            if (fault) force hit.\alu0_result_raw[0] = ~good.\alu0_result_raw[0] ;
            @(negedge clk);
            if (fault) release hit.\alu0_result_raw[0] ;
`else
            if (fault) force hit.u_alu_lane1.result[0] = ~good.u_alu_lane1.result[0];
            @(negedge clk);
            if (fault) release hit.u_alu_lane1.result[0];
`endif
            ui[6] = 0;
            repeat (4) @(negedge clk);
        end
    endtask

    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1;
        strobe(0, 4'h8, 0); strobe(0, 4'h0, 0); strobe(0, 4'h2, 0); strobe(0, 4'hA, 0);     // R0 <= R0 + 42
        strobe(1, 4'h0, 1);                                                               // run it, with the fault
        if (y0 !== 8'd42) $display("ERROR: the good chip says %0d", y0);
        $display("%0s: 0 + 42 = %0d, and the chip says that %0s", y1 === y0 ? "harmless" : "HARM", y1, f1[0] ? "an ALU disagreed" : "all is well");
        $finish(0);
    end
endmodule
