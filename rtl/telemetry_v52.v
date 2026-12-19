`default_nettype none

// RadLink-130 v5.2 - Contadores saturantes de SEU, MBU y reparaciones, y cuenta de tramas
// Un bloque por rama. mbu_in cuenta palabras danadas; mbu_seen solo levanta el aviso persistente.
module telemetry_core_v52 (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        clear,
    input  wire        seu_in,
    input  wire        scrub_in,
    input  wire        mbu_in,
    input  wire        mbu_seen,
    input  wire        new_frame,
    input  wire        bad_frame,
    input  wire [37:0] v_st,          // estado votado
    output wire [37:0] st_out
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
    reg [3:0] bad_cnt;       // tramas danadas, satura en 15
    reg [3:0] frame_cnt;     // tramas enviadas, da la vuelta en 16

    assign st_out = {
        bad_cnt, frame_cnt,
        seu_count, mbu_count, scrub_count, seu_reg, mbu_sticky,
        seu_q, scrub_q, mbu_q, seen_q
    };


    wire [7:0] v_seu_count, v_mbu_count, v_scrub_count;
    wire       v_seu_reg, v_mbu_sticky, v_seu_q, v_scrub_q, v_mbu_q, v_seen_q;
    wire [3:0] v_bad_cnt, v_frame_cnt;
    assign {
        v_bad_cnt, v_frame_cnt,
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
            bad_cnt     <= 4'd0;
            frame_cnt   <= 4'd0;
        end else begin
            frame_cnt   <= v_frame_cnt + {3'd0, new_frame};
            bad_cnt     <= v_bad_cnt   + {3'd0, bad_frame && (v_bad_cnt != 4'hF)};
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

`default_nettype wire
