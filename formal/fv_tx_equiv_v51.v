`default_nettype none
// RadLink-130 v5.1 - CRC, aleatorizador y convolucional triplicados: iguales ciclo a ciclo a los
// modulos sin TMR de la v1 y la v3. Prueba sin limite de ciclos (abc pdr).
module fv_tx_equiv_v51 (
    input wire       clk, rst_n,
    input wire       fs, v, d, ci, cv,
    input wire [7:0] cd
);
    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;
    always @(*) if (!past) assume (!rst_n);

`ifdef FV_CRC
    wire [15:0] c0, c1; wire e1;
    crc16_ccitt        u_c0 (.clk(clk), .rst_n(rst_n), .init(ci), .data_valid(cv), .data_in(cd), .crc_out(c0));
    crc16_ccitt_v51_tmr u_c1 (.clk(clk), .rst_n_a(rst_n), .rst_n_b(rst_n), .rst_n_c(rst_n), .init(ci), .data_valid(cv), .data_in(cd), .crc_out(c1), .seu_detected(e1));
    always @(posedge clk) if (past) begin
        assert (c0 == c1);
        assert (!e1);
    end
`else
    wire e2, e3;
    wire sv0, sd0, sv1, sd1;
    scrambler          u_s0 (.clk(clk), .rst_n(rst_n), .frame_start(fs), .valid_in(v), .data_in(d), .valid_out(sv0), .data_out(sd0));
    scrambler_v51_tmr  u_s1 (.clk(clk), .rst_n_a(rst_n), .rst_n_b(rst_n), .rst_n_c(rst_n), .frame_start(fs), .valid_in(v), .data_in(d), .valid_out(sv1), .data_out(sd1), .seu_detected(e2));
    wire ev0, x0, y0, ev1, x1, y1;
    conv_encoder         u_e0 (.clk(clk), .rst_n(rst_n), .valid_in(v), .data_in(d), .valid_out(ev0), .c1_out(x0), .c2_out(y0));
    conv_encoder_v51_tmr u_e1 (.clk(clk), .rst_n_a(rst_n), .rst_n_b(rst_n), .rst_n_c(rst_n), .valid_in(v), .data_in(d), .valid_out(ev1), .c1_out(x1), .c2_out(y1), .seu_detected(e3));

    always @(posedge clk) if (past) begin
        assert ({sv0, sd0} == {sv1, sd1});
        assert ({ev0, x0, y0} == {ev1, x1, y1});
        assert (!e2 && !e3);
    end
`endif
endmodule
`default_nettype wire
