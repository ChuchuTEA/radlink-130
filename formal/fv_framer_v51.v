`default_nettype none
// RadLink-130 v5.1 - Framer, acotado a 80 ciclos con divisor 0 a 3: los bits nunca salen antes de
// bit_div+1 ciclos, y salen exactamente cada bit_div+1 mientras el byte siguiente este listo.
module fv_framer_v51 (
    input wire       clk, rst_n,
    input wire [7:0] fd,
    input wire       fv, ffs
);
    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;
    always @(*) if (!past) assume (!rst_n);
    (* anyconst *) wire [7:0] div;
    always @(*) assume (div <= 8'd3);
    wire rdy, busy, bv, bo, ia, ps, ur;
    asm_framer_v51_tmr u_f (.clk(clk), .rst_n_a(rst_n), .rst_n_b(rst_n), .rst_n_c(rst_n), .frame_start(ffs), .valid_in(fv && rdy), .data_in(fd), .bit_div(div),
        .ready_out(rdy), .busy(busy), .bit_valid(bv), .bit_out(bo), .is_asm(ia), .payload_start(ps), .underrun(ur), .seu_detected(e4));
    reg [7:0] since = 8'hFF;
    reg       arm = 1'b0, fed = 1'b0;
    always @(posedge clk) begin
        if (!rst_n)  begin since <= 8'hFF; end
        else if (bv) since <= 8'd1;
        else if (since != 8'hFF) since <= since + 8'd1;
        // "fed": desde que empezo a salir, cada pedido de byte se atendio en el momento
        if (!rst_n || (rdy && !fv)) begin arm <= 1'b0; fed <= 1'b0; end
        else begin
            if (!busy)     arm <= 1'b1;
            if (arm && bv) fed <= 1'b1;
        end
        if (past && rst_n && $past(rst_n)) begin
            assert (!e4);
            if (bv && since != 8'hFF)                 assert (since >= div + 8'd1);
            if (bv && since != 8'hFF && fed && $past(fed)) assert (since == div + 8'd1);
            if (fed && $past(fed))                    assert (!ur);
        end
        if (past && rst_n && $past(rst_n)) begin
        cover (bv && since == 8'd3 && !ia);
        cover (ur);
        cover (bv && fed && ps);
        end
    end
endmodule
`default_nettype wire
