`default_nettype none

// Watchdog TMR - Una rama completa
//
// Vigila a una computadora: si deja de avisar (kick) a tiempo la reinicia, y si tres reinicios seguidos no
// alcanzan le corta la alimentacion. Misma arquitectura que la v5.2 del RadLink-130: cada rama es el chip
// entero, vota por su cuenta todos los registros de las tres y calcula su proximo estado solo con ese voto.
//
//   BOOT  espera el primer aviso, siempre con el plazo mas largo (1024 tics)
//   RUN   cada aviso reinicia la cuenta. En modo ventana, uno antes de 1/4 del plazo tambien es falla
//   RESET sys_rst_n en 0 durante 8 tics
//   CUT   sys_rst_n en 0 y pwr_cut en 1 durante 64 tics
//
// Un reinicio o un corte empezado siempre termina, aunque baje en: si en lo maneja la computadora vigilada, al
// cortarle la alimentacion tambien se caeria el corte. El plazo se lee con cada aviso aceptado: cambiar tsel en
// marcha no adelanta ni atrasa el que esta corriendo.
// Un tic son 2**PRE_W ciclos: con el cristal de 32,768 kHz y PRE_W = 5, cerca de 1 ms.
(* keep_hierarchy *)
module wdt_lane #(
    parameter integer PRE_W = 5
) (
    input  wire              clk,
    input  wire [5:0]        pins,      // {rst_n, en, win, tsel[1:0], kick}
    input  wire [5:0]        s2_a,
    input  wire [5:0]        s2_b,
    input  wire [5:0]        s2_c,
    output wire [5:0]        s2_out,
    input  wire [32+PRE_W:0] st_a,
    input  wire [32+PRE_W:0] st_b,
    input  wire [32+PRE_W:0] st_c,
    output wire [32+PRE_W:0] st_out,
    input  wire [2:0]        dis,       // que ramas se desviaron del voto en este ciclo
    output wire              dis_out,
    output wire [3:0]        pad_out    // {sys_rst_n, pwr_cut, warn, seu}
);
    localparam [1:0] BOOT = 2'd0, RUN = 2'd1, RESET = 2'd2, CUT = 2'd3;

    // ---- Estado de la rama, y el mismo estado votado ----
    reg [5:0]       s1, s2, h1, h2;
    reg             rst_q, kick_q;
    reg [PRE_W-1:0] pre;
    reg [9:0]       tmr;
    reg [1:0]       st, fails;
    reg [2:0]       pads;
    reg [1:0]       ts;                 // plazo vigente

    wire [5:0]       v_s2, v_h1, v_h2;
    wire             v_rst, v_kick;
    wire [PRE_W-1:0] v_pre;
    wire [9:0]       v_tmr;
    wire [1:0]       v_st, v_fails;
    wire [2:0]       v_pads;
    wire [1:0]       v_ts;
    wire [32+PRE_W:0] v;

    assign s2_out = s2;
    assign st_out = {h1, h2, rst_q, kick_q, pre, tmr, st, fails, pads, ts};
    tmr_maj_v51 #(.WIDTH(6))        u_sync_vote  (.a(s2_a), .b(s2_b), .c(s2_c), .y(v_s2));
    tmr_maj_v51 #(.WIDTH(33+PRE_W)) u_local_vote (.a(st_a), .b(st_b), .c(st_c), .y(v));
    assign {v_h1, v_h2, v_rst, v_kick, v_pre, v_tmr, v_st, v_fails, v_pads, v_ts} = v;
    assign dis_out = (st_out != v);

    // ---- Pines: dos etapas de sincronizacion y mayoria de las ultimas tres muestras ----
    wire [5:0] f = (v_s2 & v_h1) | (v_h1 & v_h2) | (v_s2 & v_h2);
    wire       en, win, kick;
    wire [1:0] tsel;
    assign {en, win, tsel, kick} = f[4:0];

    always @(posedge clk) begin         // sin reset: son los que generan el reset
        s1    <= pins;
        s2    <= s1;
        h1    <= v_s2;
        h2    <= v_h1;
        rst_q <= f[5];
    end

    // ---- Cuenta ----
    wire       tick  = &v_pre;
    wire       edge_ = kick && !v_kick;
    wire [9:0] limit = (v_st == BOOT || v_ts == 2'd3) ? 10'd1023 : (v_ts == 2'd2) ? 10'd255 : (v_ts == 2'd1) ? 10'd63 : 10'd15;
    wire       late  = tick && (v_tmr >= limit);
    wire       early = win && edge_ && (v_st == RUN) && (v_tmr <= {2'b00, limit[9:2]});
    wire       bite  = (v_st == RESET) ? 1'b0 : (v_st == CUT) ? 1'b0 : (early || (late && !edge_));
    wire       done  = tick && ((v_st == RESET && v_tmr >= 10'd7) || (v_st == CUT && v_tmr >= 10'd63));
    wire       good  = edge_ && !early && (v_st == BOOT || v_st == RUN);
    wire [1:0] nx    = bite ? ((v_fails == 2'd3) ? CUT : RESET) : done ? BOOT : good ? RUN : v_st;
    wire       zero  = bite || done || good;

    always @(posedge clk) begin
        if (!v_rst || (!en && !v_st[1])) begin      // v_st[1]: RESET o CUT
            kick_q <= 1'b1;             // un pin de aviso trabado en 1 no cuenta como aviso
            pre    <= {PRE_W{1'b0}};
            tmr    <= 10'd0;
            st     <= BOOT;
            fails  <= 2'd0;
            pads   <= 3'b100;
            ts     <= 2'd0;
        end else begin
            kick_q <= kick;
            pre    <= zero ? {PRE_W{1'b0}} : v_pre + 1'b1;
            tmr    <= zero ? 10'd0 : v_tmr + {9'd0, tick};
            st     <= nx;
            ts     <= good ? tsel : v_ts;
            fails  <= bite ? v_fails + 2'd1 : good && (v_st == RUN) ? 2'd0 : v_fails;
            pads   <= {nx == BOOT || nx == RUN, nx == CUT, nx == RUN && !zero && (v_tmr >= limit - {2'b00, limit[9:2]})};
        end
    end

    // ---- Salidas ----
    reg seu;
    always @(posedge clk) seu <= |dis && v_rst;
    assign pad_out = {v_pads, seu};
endmodule

`default_nettype wire
