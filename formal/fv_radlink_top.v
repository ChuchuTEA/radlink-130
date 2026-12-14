// RadLink-130 Formal Nivel 4A: Transmisor CCSDS completo bajo Tormenta SEU Multi-Etapa
module fv_radlink_top (
    input wire       clk,
    input wire       rst_n,
    input wire       frame_start,
    input wire       valid_in,
    input wire [7:0] data_in,
    input wire       seu_clear
);
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);
`ifdef FORMAL_COVER
        if (f_past_valid)
            assume(rst_n);
`endif
    end

    wire       rdy_raw, vld_raw, c1_raw, c2_raw, seu_raw;
    wire [7:0] cnt_raw;
    wire       rdy_tmr, vld_tmr, c1_tmr, c2_tmr, seu_tmr;
    wire [7:0] cnt_tmr;

    radlink_top #(.TMR(0)) dut_raw (
        .clk(clk), .rst_n(rst_n),
        .frame_start(frame_start), .valid_in(valid_in), .data_in(data_in),
        .seu_clear(seu_clear), .ready_out(rdy_raw),
        .tx_valid(vld_raw), .tx_c1(c1_raw), .tx_c2(c2_raw),
        .seu_detected(seu_raw), .seu_count(cnt_raw)
    );

    radlink_top #(.TMR(1)) dut_tmr (
        .clk(clk), .rst_n(rst_n),
        .frame_start(frame_start), .valid_in(valid_in), .data_in(data_in),
        .seu_clear(seu_clear), .ready_out(rdy_tmr),
        .tx_valid(vld_tmr), .tx_c1(c1_tmr), .tx_c2(c2_tmr),
        .seu_detected(seu_tmr), .seu_count(cnt_tmr)
    );

    always @(posedge clk) begin
        if (f_past_valid) begin
            assert(rdy_tmr == rdy_raw);
            assert(vld_tmr == vld_raw);
            assert(c1_tmr  == c1_raw);
            assert(c2_tmr  == c2_raw);

`ifdef FORMAL_NO_FAULT
            assert(seu_tmr == 1'b0);
            assert(cnt_tmr == 8'd0);
`endif
            cover(vld_tmr && seu_tmr && (cnt_tmr >= 8'd2));
        end
    end
endmodule