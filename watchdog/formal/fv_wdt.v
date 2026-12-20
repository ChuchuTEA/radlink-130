`default_nettype none
// Watchdog TMR - Demostraciones sin limite de ciclos (induccion), a nivel RTL

// ---- 1. Que hace el watchdog, medido desde afuera con contadores propios ----
module fv_wdt_func (input wire clk, input wire rst_n, en, win, kick, input wire [1:0] tsel);
    localparam W = 38;
    reg ini = 1'b1; reg [2:0] n = 3'd0;
    always @(posedge clk) begin ini <= 1'b0; if (n != 3'd7) n <= n + 3'd1; end
    wire [5:0] s2; wire [W-1:0] st; wire d; wire [3:0] pad;
    wdt_lane u (.clk(clk), .pins({rst_n, en, win, tsel, kick}), .s2_a(s2), .s2_b(s2), .s2_c(s2), .s2_out(s2),
        .st_a(st), .st_b(st), .st_c(st), .st_out(st), .dis({3{d}}), .dis_out(d), .pad_out(pad));
    wire [5:0] h1, h2; wire rq, kq; wire [4:0] pre; wire [9:0] tmr; wire [1:0] e, fa; wire [2:0] pads; wire [1:0] ts;
    assign {h1, h2, rq, kq, pre, tmr, e, fa, pads, ts} = st;
    always @(*) if (ini) assume (!rq);                         // arranca con reset
    wire [5:0] f = (s2 & h1) | (h1 & h2) | (s2 & h2);
    wire sys = pads[2], cut = pads[1], aviso = f[0] && !kq, viva = rq && (f[4] || !sys);    // un reinicio empezado no mira en
    always @(*) if (n != 3'd7) assume (!rq);

    reg [15:0] g = 0;                                          // ciclos con el sistema andando y sin aviso aceptado
    reg [11:0] r = 0;                                          // ciclos con el sistema en reset
    reg [1:0]  malos = 0;                                      // reinicios seguidos sin dos avisos buenos
    reg        sysq = 1, cutq = 0, vq = 0;
    reg [1:0]  gt = 0;                                         // plazo leido con el ultimo aviso aceptado
    wire [15:0] plazo = (gt == 3) ? 16'd32768 : (gt == 2) ? 16'd8192 : (gt == 1) ? 16'd2048 : 16'd512;
    wire run = (e == 2'd1);
    wire temprano = run && f[3] && aviso && (g < plazo / 4);
    wire muerde = sys && (temprano || (g == (run ? plazo : 16'd32768) - 16'd1 && !aviso));   // visto desde afuera
    always @(posedge clk) begin
        if (viva && sys && aviso && !temprano) gt <= f[2:1];
        sysq <= sys; cutq <= cut; vq <= viva;
        g <= (!viva || !sys || aviso) ? 16'd0 : g + 16'd1;
        r <= (!viva || sys) ? 12'd0 : r + 12'd1;
        malos <= !viva ? 2'd0 : muerde ? malos + 2'd1 : (aviso && run) ? 2'd0 : malos;   // 3 + 1 = 0: despues del corte empieza de nuevo
    end
    always @(*) if (!ini) begin
        // Invariantes que atan los contadores de afuera con los de adentro
        if (sys) assert (g == {1'b0, tmr, pre}); else assert (r == {tmr[6:0], pre});
        assert (sys == (e == 2'd0 || e == 2'd1)); assert (cut == (e == 2'd3)); if (!sys) assert (tmr < 64);
        if (e == 2'd2) assert (tmr < 8);
        // A. Una computadora colgada siempre se reinicia: nunca pasa mas de un plazo andando sin aviso
        if (sys) assert (g < 16'd32768); if (run) assert (g < plazo);
        assert (fa == malos); if (run) assert (ts == gt);
        // Aviso previo: solo en marcha, y exactamente en el ultimo cuarto del plazo (lo que muestra el registro de salida)
        if (pads[0]) assert (run && g >= plazo - plazo / 4);
        // B. El corte siempre incluye el reset
        if (cut) assert (!sys);
    end
    always @(posedge clk) if (!ini && vq && $past(!ini)) begin
        // C. El reinicio dura 256 ciclos (8 tics) y el corte 2048 (64 tics), ni uno mas ni uno menos
        if (!sysq && sys) assert ($past(r) == (cutq ? 12'd2047 : 12'd255));
        // D. No hay reinicio injustificado: paso un plazo entero sin aviso, o hubo un aviso antes de tiempo en modo ventana
        if (sysq && !sys) assert (($past(g) == ($past(run) ? plazo - 16'd1 : 16'd32767) && !$past(aviso)) ||
                                  ($past(run && f[3] && aviso) && $past(g) < plazo / 4));
        // E. Solo se corta la alimentacion despues de tres reinicios fallidos
        if (sysq && !sys) assert (cut == ($past(malos) == 2'd3));
    end
    always @(posedge clk) begin cover (n == 7 && run && g == 3); cover (n == 7 && e == 2'd2 && r == 1); end
endmodule

// ---- 2. Una rama entera en cualquier cosa, para siempre, frente a un watchdog de una sola rama ----
module fv_wdt_rama (input wire clk, input wire [5:0] pins, input wire [5:0] x2, input wire [37:0] x, input wire [3:0] xp, input wire xd);
    (* anyconst *) wire [1:0] rota;
    reg ini = 1'b1, ini1 = 1'b1;                               // dos ciclos: la primera etapa del sincronizador no sale
    always @(posedge clk) begin ini1 <= 1'b0; ini <= ini1; end
    wire [5:0] p[0:3], q[0:2]; wire [37:0] s[0:3], t[0:2]; wire [3:0] o[0:3], w[0:2]; wire [2:0] d; wire dd, d0;
    genvar k;
    generate for (k = 0; k < 3; k = k + 1) begin : g
        wire ok = (rota != k);
        wire dk;
        assign q[k] = ok ? p[k] : x2; assign t[k] = ok ? s[k] : x; assign w[k] = ok ? o[k] : xp; assign d[k] = ok ? dk : xd;
        wdt_lane u (.clk(clk), .pins(pins), .s2_a(q[0]), .s2_b(q[1]), .s2_c(q[2]), .s2_out(p[k]),
            .st_a(t[0]), .st_b(t[1]), .st_c(t[2]), .st_out(s[k]), .dis(d), .dis_out(dk), .pad_out(o[k]));
        always @(*) if (ok) begin
            if (ini) assume (p[k] == p[3] && s[k] == s[3]); else assert (p[k] == p[3] && s[k] == s[3]);
        end
    end endgenerate
    wdt_lane u0 (.clk(clk), .pins(pins), .s2_a(p[3]), .s2_b(p[3]), .s2_c(p[3]), .s2_out(p[3]),
        .st_a(s[3]), .st_b(s[3]), .st_c(s[3]), .st_out(s[3]), .dis({3{d0}}), .dis_out(d0), .pad_out(o[3]));
    wire [3:0] y; tmr_maj_v51 #(.WIDTH(4)) v (.a(w[0]), .b(w[1]), .c(w[2]), .y(y));
    always @(*) if (!ini) assert (y[3:1] == o[3][3:1]);        // seu avisa la falla: no tiene que coincidir
endmodule

// ---- 3. Desde tres estados cualesquiera, un ciclo despues las tres ramas son iguales ----
module fv_wdt_cura (input wire clk, input wire [5:0] pin_a, pin_b, pin_c);
    reg past = 1'b0; always @(posedge clk) past <= 1'b1;
    wire [5:0] pa, pb, pc; wire [37:0] sa, sb, sc; wire [2:0] d; wire [3:0] oa, ob, oc;
`define R(N, PIN, S2, ST, K, O) wdt_lane N (.clk(clk), .pins(PIN), .s2_a(pa), .s2_b(pb), .s2_c(pc), .s2_out(S2), \
        .st_a(sa), .st_b(sb), .st_c(sc), .st_out(ST), .dis(d), .dis_out(d[K]), .pad_out(O));
    `R(ua, pin_a, pa, sa, 0, oa)
    `R(ub, pin_b, pb, sb, 1, ob)
    `R(uc, pin_c, pc, sc, 2, oc)
    always @(posedge clk) if (past) begin
        assert (sa == sb && sb == sc && oa == ob && ob == oc && d == 3'b000);
        cover ($past(sa != sb && sb != sc));
    end
endmodule
`default_nettype wire
