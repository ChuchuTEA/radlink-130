`default_nettype none
// RadLink-130 v5.2 - Se puede perder una rama entera, y para siempre.
//
// Teorema, sin limite de ciclos: el chip con una rama cualquiera reemplazada por basura (todas sus salidas
// toman valores arbitrarios en cada ciclo) transmite exactamente lo mismo, ciclo a ciclo, que un chip sano
// de una sola rama. Cubre a la vez cualquier golpe en un flip-flop y cualquier pulso en una compuerta o un
// cable de esa rama, sin enumerarlos. Quedan afuera los tres nodos comunes: el voto final de cada pin, la
// memoria (ver fv_fifo_v52) y el arbol de reloj.
// Lo unico que puede diferir es la cuenta de SEU y lo que se lee de ella. BIST_TMR va apagado: con una rama ya
// perdida no hay que usarlo. Se supone que las tres ramas muestrean los pines en el mismo ciclo; el desfase entre
// sincronizadores se cubre en fv_cura_v52 y en simulacion, con las tres ramas sanas.
module fv_rama_v52 (
    input wire       clk,
    input wire [4:0] pins
);
    (* anyconst *) wire [1:0]  rota;            // 0, 1 o 2: que rama; 3: ninguna
    (* anyseq *)   wire [256:0] x_st;
    (* anyseq *)   wire [4:0]   x_s2;
    (* anyseq *)   wire [12:0]  x_q;
    (* anyseq *)   wire [13:0]  x_d;
    (* anyseq *)   wire [6:0]   x_pad;
    (* anyseq *)   wire         x_dis;

    wire [256:0] st [0:2], st_r [0:2];
    wire [4:0]   s2 [0:2], s2_r [0:2];
    wire [12:0]  q  [0:2], q_r  [0:2];
    wire [13:0]  d  [0:2], d_r  [0:2];
    wire [6:0]   pad [0:2], pad_r [0:2];
    wire [2:0]   dis, dis_r;
    wire [13:0]  rd, sc;
    wire [6:0]   y;

    genvar g;
    generate for (g = 0; g < 3; g = g + 1) begin : r
        radlink_lane_v52 u (
            .clk(clk), .pins(pins), .bist_here(1'b0), .s2_a(s2[0]), .s2_b(s2[1]), .s2_c(s2[2]), .s2_out(s2_r[g]),
            .st_a(st[0]), .st_b(st[1]), .st_c(st[2]), .st_out(st_r[g]), .dis(dis), .dis_out(dis_r[g]),
            .rd_code(rd), .sc_code(sc), .mem_q(q_r[g]), .mem_d(d_r[g]), .tx_pins(y[5:3]), .pad_out(pad_r[g])
        );
        assign st[g]  = (rota == g) ? x_st  : st_r[g];
        assign s2[g]  = (rota == g) ? x_s2  : s2_r[g];
        assign q[g]   = (rota == g) ? x_q   : q_r[g];
        assign d[g]   = (rota == g) ? x_d   : d_r[g];
        assign pad[g] = (rota == g) ? x_pad : pad_r[g];
        assign dis[g] = (rota == g) ? x_dis : dis_r[g];
    end endgenerate
    // Una sola memoria: se demuestra abajo que las ordenes votadas son iguales a las del chip sano en cada ciclo,
    // asi que el contenido tambien. Que cada columna vote bien se demuestra en fv_columna_v52.
    wire [26:0] orden;
    tmr_maj_v51 #(.WIDTH(27)) u_ord (.a({q[0], d[0]}), .b({q[1], d[1]}), .c({q[2], d[2]}), .y(orden));
    assign {rd, sc} = {rd0, sc0};
    tmr_maj_v51 #(.WIDTH(7)) u_pad (.a(pad[0]), .b(pad[1]), .c(pad[2]), .y(y));

    // Chip sano de una sola rama
    wire [256:0] st0; wire [4:0] s20; wire [12:0] q0; wire [13:0] d0, rd0, sc0; wire [6:0] p0; wire dis0;
    radlink_lane_v52 u0 (
        .clk(clk), .pins(pins), .bist_here(1'b0), .s2_a(s20), .s2_b(s20), .s2_c(s20), .s2_out(s20),
        .st_a(st0), .st_b(st0), .st_c(st0), .st_out(st0), .dis(3'b000), .dis_out(dis0),
        .rd_code(rd0), .sc_code(sc0), .mem_q(q0), .mem_d(d0), .tx_pins(p0[5:3]), .pad_out(p0)
    );
    ecc_mem_v52 #(.TMR(0)) u_mem0 (.clk(clk), .q_a(q0), .q_b(q0), .q_c(q0), .d_a(d0), .d_b(d0), .d_c(d0), .rd_code(rd0), .sc_code(sc0));

    // Se compara todo menos la cuenta de SEU (con su pulso y su registro previo) y el registro de salida de MISO,
    // que la lee. MBU, reparaciones y cuenta de tramas tambien tienen que coincidir
    localparam [61:0] M_SPI = ~{31'd0, 7'h7F, 8'd0, 1'b1, 15'd0};
    localparam [256:0] M = {8'hFF, 8'd0, 16'hFFFF, 1'b0, 1'b1, 1'b0, 3'b111, 11'h7FF, M_SPI, {16{1'b1}}, {52{1'b1}}, {42{1'b1}}, 2'b11, {10{1'b1}}, {9{1'b1}}, 15'h7FFF};

    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;
    reg past2 = 1'b0;
    always @(posedge clk) past2 <= past;
    // Arrancan iguales (despues de un reset lo estan): registros en el primer ciclo, sincronizador en los dos primeros
    integer i;
    always @(*) for (i = 0; i < 3; i = i + 1) begin
        if (!past)  assume ((st_r[i] & M) == (st0 & M));
        if (!past2) assume (s2_r[i] == s20);
    end
    always @(posedge clk) begin
        for (i = 0; i < 3; i = i + 1) if (rota != i) begin
            assert ((st_r[i] & M) == (st0 & M));
            assert (s2_r[i] == s20);
        end
        assert (y[5:2] == p0[5:2] && y[0] == p0[0]);    // tx_valid, c1, c2, busy, mbu_detected
        assert (orden[26] == q0[12] && orden[21:14] == q0[7:0]);
        if (q0[12]) assert (orden == {q0, d0});
        assert (!dis0);
        cover (past2 && y[5] && rota == 2'd1 && x_st != st0);
    end
endmodule
`default_nettype wire

// Una columna de la memoria con ordenes de tres ramas, una de ellas basura, frente a una columna sin voto
`default_nettype none
module fv_columna_v52 (
    input wire        clk,
    input wire [12:0] q, x_q,
    input wire        d, x_d
);
    (* anyconst *) wire [1:0] rota;
    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;
    reg [15:0] escrito = 16'd0;                 // posiciones ya escritas: solo esas se comparan
    always @(posedge clk) if (q[12]) escrito[q[11:8]] <= 1'b1;
    wire r1, s1, r0, s0;
    mem_col_v52 #(.TMR(1)) u1 (.clk(clk), .q_a(rota == 0 ? x_q : q), .q_b(rota == 1 ? x_q : q), .q_c(rota == 2 ? x_q : q),
        .d_a(rota == 0 ? x_d : d), .d_b(rota == 1 ? x_d : d), .d_c(rota == 2 ? x_d : d), .rd_bit(r1), .sc_bit(s1));
    mem_col_v52 #(.TMR(0)) u0 (.clk(clk), .q_a(q), .q_b(q), .q_c(q), .d_a(d), .d_b(d), .d_c(d), .rd_bit(r0), .sc_bit(s0));
    always @(*) begin
        if (escrito[q[7:4]]) assert (r1 == r0);
        if (escrito[q[3:0]]) assert (s1 == s0);
    end
endmodule
`default_nettype wire
