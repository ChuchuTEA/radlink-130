`default_nettype none
// RadLink-130 v5.2 - CRC, aleatorizador y convolucional sin el voto adentro: iguales ciclo a ciclo a los
// modulos sin TMR de la v1 y la v3. Prueba sin limite de ciclos (abc pdr).
module fv_tx_equiv_v52 (
    input wire       clk, rst_n,
    input wire       fs, v, d, ci, cv,
    input wire [7:0] cd
);
    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;
    always @(*) if (!past) assume (!rst_n);

`ifdef FV_CRC
    wire [15:0] c0, c1;
    crc16_ccitt        u_c0 (.clk(clk), .rst_n(rst_n), .init(ci), .data_valid(cv), .data_in(cd), .crc_out(c0));
    crc16_ccitt_core_v52 u_c1 (.clk(clk), .rst_n(rst_n), .init(ci), .data_valid(cv), .data_in(cd), .v_crc(c1), .crc(c1));
    always @(posedge clk) if (past) begin
        assert (c0 == c1);
    end
`else
    wire sv0, sd0, sv1, sd1;
    scrambler          u_s0 (.clk(clk), .rst_n(rst_n), .frame_start(fs), .valid_in(v), .data_in(d), .valid_out(sv0), .data_out(sd0));
    wire [9:0] s1; assign {sv1, sd1} = s1[1:0];
    scrambler_core_v52 u_s1 (.clk(clk), .rst_n(rst_n), .frame_start(fs), .valid_in(v), .data_in(d), .v_st(s1), .st_out(s1));
    wire ev0, x0, y0, ev1, x1, y1;
    conv_encoder         u_e0 (.clk(clk), .rst_n(rst_n), .valid_in(v), .data_in(d), .valid_out(ev0), .c1_out(x0), .c2_out(y0));
    wire [8:0] k1; assign {ev1, x1, y1} = k1[2:0];
    conv_encoder_core_v52 u_e1 (.clk(clk), .rst_n(rst_n), .valid_in(v), .data_in(d), .v_st(k1), .st_out(k1));

    always @(posedge clk) if (past) begin
        assert ({sv0, sd0} == {sv1, sd1});
        assert ({ev0, x0, y0} == {ev1, x1, y1});
    end
`endif
endmodule
`default_nettype wire
