`default_nettype none
// RadLink-130 v5.2 - Telemetria: cada evento suma exactamente uno, satura en 255 y no baja salvo con clear.
// Induccion, sin limite de ciclos. mbu_seen levanta el aviso pero nunca suma.
module fv_telemetry_v52 (
    input wire clk, rst_n, clear, seu, scrub, mbu, seen, nueva, mala
);
    reg [1:0] n = 2'd0;
    always @(posedge clk) if (n != 2'd3) n <= n + 2'd1;
    always @(*) if (n == 0) assume (!rst_n);
    wire [7:0] cs, cm, cr; wire sp, st;
    wire [37:0] t;
    telemetry_core_v52 dut (.clk(clk), .rst_n(rst_n), .clear(clear), .seu_in(seu), .scrub_in(scrub), .mbu_in(mbu), .mbu_seen(seen),
        .new_frame(nueva), .bad_frame(mala), .v_st(t), .st_out(t));
    wire [3:0] malas, tramas;
    assign {malas, tramas, cs, cm, cr, sp, st} = t[37:4];
    reg ok1 = 1'b0, ok2 = 1'b0;
    always @(posedge clk) begin ok1 <= rst_n && !clear; ok2 <= ok1; end
    wire live = (n == 3) && ok1 && ok2;
    always @(posedge clk) begin
        if (n != 0 && $past(!rst_n || clear)) assert (t[37:4] == 34'd0);
        if (n == 3 && ok1) begin
            assert (tramas == $past(tramas) + {3'd0, $past(nueva)});
            assert (malas == $past(malas) + (($past(mala) && $past(malas) != 4'hF) ? 4'd1 : 4'd0));
        end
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
