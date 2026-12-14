`default_nettype none

// Nucleo de telemetria Self-Healing (calcula el siguiente estado desde la mayoria votada)
module telemetry_core_sh (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       seu_clear,
    input  wire       seu_in,
    input  wire       mbu_in,
    input  wire [7:0] voted_seu_count,
    input  wire [7:0] voted_mbu_count,
    input  wire       voted_mbu_sticky,
    output reg  [7:0] seu_count,
    output reg  [7:0] mbu_count,
    output reg        seu_reg,
    output reg        mbu_sticky
);
    always @(posedge clk) begin
        if (!rst_n || seu_clear) begin
            seu_count  <= 8'd0;
            mbu_count  <= 8'd0;
            seu_reg    <= 1'b0;
            mbu_sticky <= 1'b0;
        end else begin
            seu_reg <= seu_in;

            // Realimentacion Self-Healing: corrige cualquier SEU en 1 ciclo de reloj
            if (seu_in && (voted_seu_count != 8'hFF))
                seu_count <= voted_seu_count + 8'd1;
            else
                seu_count <= voted_seu_count;

            if (mbu_in) begin
                mbu_sticky <= 1'b1;
                if (voted_mbu_count != 8'hFF)
                    mbu_count <= voted_mbu_count + 8'd1;
                else
                    mbu_count <= voted_mbu_count;
            end else begin
                mbu_sticky <= voted_mbu_sticky;
                mbu_count  <= voted_mbu_count;
            end
        end
    end
endmodule

// RadLink-130 v4 - Banco de telemetria con Self-Healing TMR
module telemetry_v4_tmr #(
    parameter integer TMR = 1
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       seu_clear,
    input  wire       seu_in,
    input  wire       mbu_in,
    output wire [7:0] seu_count,
    output wire [7:0] mbu_count,
    output wire       seu_detected_reg,
    output wire       mbu_sticky
);
    genvar g;

    generate
        if (TMR == 1) begin : gen_tmr
            wire [7:0] sc_a, sc_b, sc_c;
            wire [7:0] mc_a, mc_b, mc_c;
            wire       sr_a, sr_b, sr_c;
            wire       ms_a, ms_b, ms_c;

            wire [17:0] bus_a = {sc_a, mc_a, sr_a, ms_a};
            wire [17:0] bus_b = {sc_b, mc_b, sr_b, ms_b};
            wire [17:0] bus_c = {sc_c, mc_c, sr_c, ms_c};
            wire [17:0] bus_y;
            wire [17:0] bus_seu;
            wire        sr_voted;

            for (g = 0; g < 18; g = g + 1) begin : gen_vote
                tmr_voter u_vote (
                    .a       (bus_a[g]),
                    .b       (bus_b[g]),
                    .c       (bus_c[g]),
                    .y       (bus_y[g]),
                    .seu_err (bus_seu[g])
                );
            end

            assign {seu_count, mbu_count, sr_voted, mbu_sticky} = bus_y;
            assign seu_detected_reg = sr_voted | (|bus_seu);

            (* keep_hierarchy *)
            telemetry_core_sh u_lane_a (
                .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
                .seu_in(seu_in), .mbu_in(mbu_in),
                .voted_seu_count(seu_count), .voted_mbu_count(mbu_count), .voted_mbu_sticky(mbu_sticky),
                .seu_count(sc_a), .mbu_count(mc_a), .seu_reg(sr_a), .mbu_sticky(ms_a)
            );

            (* keep_hierarchy *)
            telemetry_core_sh u_lane_b (
                .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
                .seu_in(seu_in), .mbu_in(mbu_in),
                .voted_seu_count(seu_count), .voted_mbu_count(mbu_count), .voted_mbu_sticky(mbu_sticky),
                .seu_count(sc_b), .mbu_count(mc_b), .seu_reg(sr_b), .mbu_sticky(ms_b)
            );

            (* keep_hierarchy *)
            telemetry_core_sh u_lane_c (
                .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
                .seu_in(seu_in), .mbu_in(mbu_in),
                .voted_seu_count(seu_count), .voted_mbu_count(mbu_count), .voted_mbu_sticky(mbu_sticky),
                .seu_count(sc_c), .mbu_count(mc_c), .seu_reg(sr_c), .mbu_sticky(ms_c)
            );

`ifdef FORMAL
            always @(posedge clk) begin
                if (!$initstate) begin
                    assert(bus_a == bus_b);
                    assert(bus_b == bus_c);
                end
            end
`endif
        end else begin : gen_single
            telemetry_core_sh u_single (
                .clk(clk), .rst_n(rst_n), .seu_clear(seu_clear),
                .seu_in(seu_in), .mbu_in(mbu_in),
                .voted_seu_count(seu_count), .voted_mbu_count(mbu_count), .voted_mbu_sticky(mbu_sticky),
                .seu_count(seu_count), .mbu_count(mbu_count),
                .seu_reg(seu_detected_reg), .mbu_sticky(mbu_sticky)
            );
        end
    endgenerate
endmodule

`default_nettype wire