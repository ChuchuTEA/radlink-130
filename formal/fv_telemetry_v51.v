`default_nettype none
// RadLink-130 v5.1 - Telemetria: cada evento suma exactamente uno, satura en 255 y no baja salvo con clear.
// Induccion, sin limite de ciclos. mbu_seen levanta el aviso pero nunca suma.
module fv_telemetry_v51 (
    input wire clk, rst_n, clear, seu, scrub, mbu, seen
);
    reg [1:0] n = 2'd0;
    always @(posedge clk) if (n != 2'd3) n <= n + 2'd1;
    always @(*) if (n == 0) assume (!rst_n);
    wire [7:0] cs, cm, cr; wire sp, st, se;
    telemetry_v51_tmr #(.TMR(1)) dut (.clk(clk), .rst_n_a(rst_n), .rst_n_b(rst_n), .rst_n_c(rst_n), .clear(clear),
        .seu_in(seu), .scrub_in(scrub), .mbu_in(mbu), .mbu_seen(seen),
        .seu_count(cs), .mbu_count(cm), .scrub_count(cr), .seu_detected_reg(sp), .mbu_sticky(st), .seu_self(se));
    reg ok1 = 1'b0, ok2 = 1'b0;
    always @(posedge clk) begin ok1 <= rst_n && !clear; ok2 <= ok1; end
    wire live = (n == 3) && ok1 && ok2;
    always @(posedge clk) begin
        if (n != 0) assert (!se);
        if (n != 0 && $past(!rst_n || clear)) assert ({cs, cm, cr, sp, st} == 26'd0);
        if (live) begin
            assert (cs == $past(cs) + (($past(seu, 2)   && $past(cs) != 8'hFF) ? 8'd1 : 8'd0));
            assert (cm == $past(cm) + (($past(mbu, 2)   && $past(cm) != 8'hFF) ? 8'd1 : 8'd0));
            assert (cr == $past(cr) + (($past(scrub, 2) && $past(cr) != 8'hFF) ? 8'd1 : 8'd0));
            assert (st == ($past(st) || $past(mbu, 2) || $past(seen, 2)));
        end
        cover (live && cm == 8'd3 && $past(cm) == 8'd2);
    end
endmodule
`default_nettype wire
