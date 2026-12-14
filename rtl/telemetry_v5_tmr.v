`default_nettype none

// RadLink-130 v5.0 - Nucleo de telemetria SH-TMR con etapa de entrada pipelineada y votador local
// Registra {seu_in, scrub_in, mbu_in} DENTRO de cada u_lane_a/b/c (0 FFs sueltos en el top).
(* keep_hierarchy *)
module telemetry_core_sh_v5 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        seu_clear,
    input  wire        seu_in,
    input  wire        scrub_in,
    input  wire        mbu_in,
    input  wire [27:0] st_a,
    input  wire [27:0] st_b,
    input  wire [27:0] st_c,
    output wire [27:0] fb_out,
    output wire [25:0] out_bus,
    output wire        local_seu
);
    reg [7:0] seu_count;
    reg [7:0] mbu_count;
    reg [7:0] scrub_count;
    reg       seu_reg;
    reg       mbu_sticky;
    reg       seu_in_q;
    reg       scrub_in_q;
    reg       mbu_in_q;

    assign fb_out = {
        seu_count, mbu_count, scrub_count,
        mbu_sticky, seu_in_q, scrub_in_q, mbu_in_q
    };

    assign out_bus = {
        seu_count, mbu_count, scrub_count, seu_reg, mbu_sticky
    };

    wire [27:0] voted_st;
    tmr_voter_v5 #(.WIDTH(28)) u_local_vote (
        .a       (st_a),
        .b       (st_b),
        .c       (st_c),
        .y       (voted_st),
        .seu_err (local_seu)
    );

    wire [7:0] v_seu_count   = voted_st[27:20];
    wire [7:0] v_mbu_count   = voted_st[19:12];
    wire [7:0] v_scrub_count = voted_st[11:4];
    wire       v_mbu_sticky  = voted_st[3];
    wire       v_seu_in_q    = voted_st[2];
    wire       v_scrub_in_q  = voted_st[1];
    wire       v_mbu_in_q    = voted_st[0];

    always @(posedge clk) begin
        if (!rst_n || seu_clear) begin
            seu_count   <= 8'd0;
            mbu_count   <= 8'd0;
            scrub_count <= 8'd0;
            seu_reg     <= 1'b0;
            mbu_sticky  <= 1'b0;
            seu_in_q    <= 1'b0;
            scrub_in_q  <= 1'b0;
            mbu_in_q    <= 1'b0;
        end else begin
            // Etapa 0: pipeline de entrada endurecido dentro de cada rama
            seu_in_q   <= seu_in;
            scrub_in_q <= scrub_in;
            mbu_in_q   <= mbu_in;

            // Etapa 1: contadores saturantes SH-TMR desde la mayoria votada
            seu_reg <= v_seu_in_q;

            if (v_seu_in_q && (v_seu_count != 8'hFF))
                seu_count <= v_seu_count + 8'd1;
            else
                seu_count <= v_seu_count;

            if (v_scrub_in_q && (v_scrub_count != 8'hFF))
                scrub_count <= v_scrub_count + 8'd1;
            else
                scrub_count <= v_scrub_count;

            if (v_mbu_in_q) begin
                mbu_sticky <= 1'b1;
                if (v_mbu_count != 8'hFF)
                    mbu_count <= v_mbu_count + 8'd1;
                else
                    mbu_count <= v_mbu_count;
            end else begin
                mbu_sticky <= v_mbu_sticky;
                mbu_count  <= v_mbu_count;
            end
        end
    end
endmodule

// RadLink-130 v5.0 - Banco de telemetria con SH-TMR local, pipeline endurecido y contador de scrub
module telemetry_v5_tmr #(
    parameter integer TMR = 1
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       seu_clear,
    input  wire       seu_in,
    input  wire       scrub_in,
    input  wire       mbu_in,
    output wire [7:0] seu_count,
    output wire [7:0] mbu_count,
    output wire [7:0] scrub_count,
    output wire       seu_detected_reg,
    output wire       mbu_sticky
);
    generate
        if (TMR == 1) begin : gen_tmr
            wire [27:0] fb_a, fb_b, fb_c;
            wire [25:0] ob_a, ob_b, ob_c;
            wire        ls_a, ls_b, ls_c;
            wire [25:0] out_y;
            wire        out_seu;
            wire        sr_voted;

            (* keep_hierarchy *)
            telemetry_core_sh_v5 u_lane_a (
                .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
                .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in),
                .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
                .fb_out(fb_a), .out_bus(ob_a), .local_seu(ls_a)
            );

            (* keep_hierarchy *)
            telemetry_core_sh_v5 u_lane_b (
                .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
                .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in),
                .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
                .fb_out(fb_b), .out_bus(ob_b), .local_seu(ls_b)
            );

            (* keep_hierarchy *)
            telemetry_core_sh_v5 u_lane_c (
                .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
                .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in),
                .st_a(fb_a), .st_b(fb_b), .st_c(fb_c),
                .fb_out(fb_c), .out_bus(ob_c), .local_seu(ls_c)
            );

            tmr_voter_v5 #(.WIDTH(26)) u_out_vote (
                .a(ob_a), .b(ob_b), .c(ob_c),
                .y(out_y), .seu_err(out_seu)
            );

            assign {seu_count, mbu_count, scrub_count, sr_voted, mbu_sticky} = out_y;
            assign seu_detected_reg = sr_voted | ls_a | ls_b | ls_c | out_seu;

`ifdef FORMAL
            always @(posedge clk) begin
                if (!$initstate) begin
                    assert(fb_a == fb_b);
                    assert(fb_b == fb_c);
                    assert(ob_a == ob_b);
                    assert(ob_b == ob_c);
                end
            end
`endif
        end else begin : gen_single
            wire [27:0] fb_s;
            wire [25:0] ob_s;
            wire        ls_unused;

            telemetry_core_sh_v5 u_single (
                .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
                .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in),
                .st_a(fb_s), .st_b(fb_s), .st_c(fb_s),
                .fb_out(fb_s), .out_bus(ob_s), .local_seu(ls_unused)
            );

            assign {seu_count, mbu_count, scrub_count, seu_detected_reg, mbu_sticky} = ob_s;
        end
    endgenerate
endmodule

`default_nettype wire
