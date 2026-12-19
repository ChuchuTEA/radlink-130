`default_nettype none

// RadLink-130 v5.1 - Contadores saturantes de SEU, MBU y reparaciones del scrubber
// mbu_in cuenta palabras danadas; mbu_seen solo levanta el aviso persistente (mbu_sticky).
(* keep_hierarchy *)
module telemetry_core_v51 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        clear,
    input  wire        seu_in,
    input  wire        scrub_in,
    input  wire        mbu_in,
    input  wire        mbu_seen,
    input  wire [29:0] st_a,
    input  wire [29:0] st_b,
    input  wire [29:0] st_c,
    output wire [29:0] st_out
);
    reg [7:0] seu_count;
    reg [7:0] mbu_count;
    reg [7:0] scrub_count;
    reg       seu_reg;
    reg       mbu_sticky;
    reg       seu_q;
    reg       scrub_q;
    reg       mbu_q;
    reg       seen_q;

    assign st_out = {
        seu_count, mbu_count, scrub_count, seu_reg, mbu_sticky,
        seu_q, scrub_q, mbu_q, seen_q
    };

    wire [29:0] v_st;
    tmr_maj_v51 #(.WIDTH(30)) u_local_vote (.a(st_a), .b(st_b), .c(st_c), .y(v_st));

    wire [7:0] v_seu_count, v_mbu_count, v_scrub_count;
    wire       v_seu_reg, v_mbu_sticky, v_seu_q, v_scrub_q, v_mbu_q, v_seen_q;
    assign {
        v_seu_count, v_mbu_count, v_scrub_count, v_seu_reg, v_mbu_sticky,
        v_seu_q, v_scrub_q, v_mbu_q, v_seen_q
    } = v_st;
    wire unused_ok = &{1'b0, v_seu_reg};

    always @(posedge clk) begin
        if (!rst_n || clear) begin
            seu_count   <= 8'd0;
            mbu_count   <= 8'd0;
            scrub_count <= 8'd0;
            seu_reg     <= 1'b0;
            mbu_sticky  <= 1'b0;
            seu_q       <= 1'b0;
            scrub_q     <= 1'b0;
            mbu_q       <= 1'b0;
            seen_q      <= 1'b0;
        end else begin
            seu_q       <= seu_in;
            scrub_q     <= scrub_in;
            mbu_q       <= mbu_in;
            seen_q      <= mbu_seen;
            seu_reg     <= v_seu_q;
            mbu_sticky  <= v_mbu_sticky | v_mbu_q | v_seen_q;
            seu_count   <= v_seu_count   + {7'd0, v_seu_q   && (v_seu_count   != 8'hFF)};
            mbu_count   <= v_mbu_count   + {7'd0, v_mbu_q   && (v_mbu_count   != 8'hFF)};
            scrub_count <= v_scrub_count + {7'd0, v_scrub_q && (v_scrub_count != 8'hFF)};
        end
    end
endmodule

module telemetry_v51_tmr #(
    parameter integer TMR = 1
) (
    input  wire       clk,
    input  wire       rst_n_a,
    input  wire       rst_n_b,
    input  wire       rst_n_c,
    input  wire       clear,
    input  wire       seu_in,
    input  wire       scrub_in,
    input  wire       mbu_in,
    input  wire       mbu_seen,
    output wire [7:0] seu_count,
    output wire [7:0] mbu_count,
    output wire [7:0] scrub_count,
    output wire       seu_detected_reg,
    output wire       mbu_sticky,
    output wire       seu_self
);
    wire [25:0] y;
    assign {seu_count, mbu_count, scrub_count, seu_detected_reg, mbu_sticky} = y;

    generate
        if (TMR == 1) begin : gen_tmr
            wire [29:0] st_a, st_b, st_c;

            (* keep_hierarchy *)
            telemetry_core_v51 u_lane_a (
                .clk(clk), .rst_n(rst_n_a), .clear(clear),
                .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in), .mbu_seen(mbu_seen),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_a)
            );
            (* keep_hierarchy *)
            telemetry_core_v51 u_lane_b (
                .clk(clk), .rst_n(rst_n_b), .clear(clear),
                .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in), .mbu_seen(mbu_seen),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_b)
            );
            (* keep_hierarchy *)
            telemetry_core_v51 u_lane_c (
                .clk(clk), .rst_n(rst_n_c), .clear(clear),
                .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in), .mbu_seen(mbu_seen),
                .st_a(st_a), .st_b(st_b), .st_c(st_c), .st_out(st_c)
            );

            tmr_maj_v51 #(.WIDTH(26)) u_out_vote (
                .a(st_a[29:4]), .b(st_b[29:4]), .c(st_c[29:4]), .y(y)
            );
            tmr_cmp_v51 #(.WIDTH(30)) u_cmp (.a(st_a), .b(st_b), .c(st_c), .err(seu_self));
        end else begin : gen_single
            wire [29:0] st_s;
            wire        unused_rst = rst_n_b & rst_n_c;

            telemetry_core_v51 u_single (
                .clk(clk), .rst_n(rst_n_a), .clear(clear),
                .seu_in(seu_in), .scrub_in(scrub_in), .mbu_in(mbu_in), .mbu_seen(mbu_seen),
                .st_a(st_s), .st_b(st_s), .st_c(st_s), .st_out(st_s)
            );
            assign y        = st_s[29:4];
            assign seu_self = 1'b0 & unused_rst;
        end
    endgenerate
endmodule

`default_nettype wire
