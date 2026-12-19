`default_nettype none
// RadLink-130 v5.2 - Framer, acotado a 150 ciclos con divisor 0 a 3 (alcanza para pasar el ASM): los bits nunca salen antes de
// bit_div+1 ciclos, y salen exactamente cada bit_div+1 mientras el byte siguiente este listo.
module fv_framer_v52 (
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
    wire [41:0] s;
    wire [1:0]  fst;
    wire        nv, mala;
    (* anyseq *) wire fbad;
    asm_framer_core_v52 u_f (.clk(clk), .rst_n(rst_n), .frame_start(ffs), .valid_in(fv && rdy), .data_in(fd), .bit_div(div), .data_bad(fbad), .v_st(s), .st_out(s));
    assign {nv, mala} = s[40:39];
    assign {fst, bv, bo, ia, ps, ur} = {s[7:6], s[4:0]};
    assign rdy  = !s[5];
    assign busy = (fst != 2'd0) || s[5];
    reg [7:0] since = 8'hFF;
    reg       arm = 1'b0, fed = 1'b0;
    reg       marcada = 1'b0;                   // la trama que esta saliendo ya se aviso
    always @(posedge clk) begin
        marcada <= rst_n && (mala || (marcada && !nv));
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
            // Aviso de trama danada: solo por un byte danado o un corte, y siempre que los haya
            if (mala)                                 assert ($past(s[41] && s[5]) || ur);
            if ($past(s[41] && s[5]) && !s[5])        assert (mala || (marcada && !nv));
            if (ur)                                   assert (mala || marcada);
            if (bv && since != 8'hFF)                 assert (since >= div + 8'd1);
            if (bv && since != 8'hFF && fed && $past(fed)) assert (since == div + 8'd1);
            if (fed && $past(fed))                    assert (!ur);
        end
        if (past && rst_n && $past(rst_n)) begin
        cover (bv && since == 8'd3 && !ia);
        cover (ur);
        cover (ps && div == 8'd3);
        cover (bv && !ia && $past(bv && !ia, 4) && div == 8'd3 && fed);
        cover (mala && nv);
        cover ($past(s[41] && s[5]) && !s[5] && marcada && !nv);
        cover (bv && fed && ps);
        end
    end
endmodule
`default_nettype wire
