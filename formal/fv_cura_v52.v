`default_nettype none
// RadLink-130 v5.2 - Autocuracion del chip entero, sin limite de ciclos.
//
// Teorema: sin importar en que estado este cada rama (tres estados cualesquiera, aun imposibles), un ciclo
// despues las tres son iguales (los 257 registros con voto; las dos etapas del sincronizador, 10 por rama, pueden
// diferir porque reciben entradas asincronicas). En la v5.1 se demostraba bloque por bloque; aca vale para la rama completa.
// Cada rama ve sus propios pines: cubre el desfase entre sincronizadores. BIST_TMR va apagado porque su
// trabajo es justamente separar una rama.
module fv_cura_v52 (
    input wire        clk,
    input wire [4:0]  pin_a, pin_b, pin_c,
    input wire [13:0] rd, sc,
    input wire [2:0]  tx
);
    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;
    wire [256:0] sa, sb, sc_;
    wire [4:0]   pa, pb, pc;
    wire [2:0]   dis;
    wire [12:0]  qa, qb, qc;
    wire [13:0]  da, db, dc;
    wire [6:0]   oa, ob, oc;
`define RAMA(N, PIN, S2, ST, K, Q, D, O) \
    radlink_lane_v52 N (.clk(clk), .pins(PIN), .bist_here(1'b0), .s2_a(pa), .s2_b(pb), .s2_c(pc), .s2_out(S2), \
        .st_a(sa), .st_b(sb), .st_c(sc_), .st_out(ST), .dis(dis), .dis_out(dis[K]), \
        .rd_code(rd), .sc_code(sc), .mem_q(Q), .mem_d(D), .tx_pins(tx), .pad_out(O));
    `RAMA(ua, pin_a, pa, sa,  0, qa, da, oa)
    `RAMA(ub, pin_b, pb, sb,  1, qb, db, ob)
    `RAMA(uc, pin_c, pc, sc_, 2, qc, dc, oc)
    always @(posedge clk) if (past) begin
        assert (sa == sb && sb == sc_);
        assert (qa == qb && qb == qc && da == db && db == dc && oa == ob && ob == oc);
        assert (dis == 3'b000);
        cover ($past(sa != sb && sb != sc_) && pa != pb);
    end
endmodule
`default_nettype wire
