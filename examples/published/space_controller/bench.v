// The chip receives a command through its serial port: "?0" and a carriage return, a pulse of 240 cycles on output 0. The register that reads the
// serial pin is flipped, once, when the port takes the first bit of the last character: the one of the first copy in the authors' Verilog, and the
// only one left in the gates
`timescale 1ns/1ps
module tb;
    reg clk = 0, rst = 1, rx = 1;
    wire [37:0] y0, y1;
    integer n = 0, high0 = 0, high1 = 0;
    always #5 clk = ~clk;
    always @(posedge clk) n <= n + 1;
    `define CHIP(NAME, Y) user_proj_example NAME (.user_clock2(1'b0), .wb_clk_i(clk), .wb_rst_i(rst), .wbs_ack_o(), .wbs_cyc_i(1'b0), .wbs_stb_i(1'b0), \
        .wbs_we_i(1'b0), .io_in({28'd0, rx, 9'd0}), .io_oeb(), .io_out(Y), .irq(), .la_data_in(128'd0), .la_data_out(), .la_oenb({128{1'b1}}), .wbs_adr_i(32'd0), \
        .wbs_dat_i(32'd0), .wbs_dat_o(), .wbs_sel_i(4'd0))
    `CHIP(good, y0);
    `CHIP(hit, y1);
    task send(input [7:0] c);
        integer i;
        begin
            rx = 0;
            repeat (864) @(negedge clk);
            for (i = 0; i < 8; i = i + 1) begin
                rx = c[i];
                repeat (864) @(negedge clk);
            end
            rx = 1;
            repeat (864) @(negedge clk);
        end
    endtask
    always @(negedge clk) begin
        high0 = high0 + (y0[10] === 1'b1);
        high1 = high1 + (y1[10] === 1'b1);
`ifdef GATES
        if (n == 18646) hit.`FF.IQ = ~hit.`FF.IQ;
`else
        if (n == 18646) hit.main_module.control_module_inst_1.status_sender_data_inst.uart_inst.uart_rx_inst.rxd_reg = ~hit.main_module.control_module_inst_1.status_sender_data_inst.uart_inst.uart_rx_inst.rxd_reg;
`endif
    end
    initial begin
        repeat (20) @(negedge clk);
        rst = 0;
        repeat (50) @(negedge clk);
        send("?"); send("0"); send(8'h0D);
        repeat (1200) @(negedge clk);
        if (high0 == 0) $display("ERROR: the good chip did nothing");
        $display("%0s: the output is high for %0d cycles, and it should be %0d", high1 == high0 ? "harmless" : "HARM", high1, high0);
        $finish(0);
    end
endmodule
