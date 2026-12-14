`default_nettype none

// RadLink-130 v4: Control FIFO Self-Healing (calcula el proximo estado desde la mayoria votada)
(* keep_hierarchy *)
module fifo_ctrl_sh_core (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       wr_en,
    input  wire       rd_en,
    input  wire [3:0] voted_wr_ptr,
    input  wire [3:0] voted_rd_ptr,
    input  wire [4:0] voted_cnt,
    input  wire [3:0] voted_scrub_ptr,
    output reg  [3:0] wr_ptr,
    output reg  [3:0] rd_ptr,
    output reg  [4:0] cnt,
    output reg  [3:0] scrub_ptr
);
    wire full  = (voted_cnt == 5'd16);
    wire empty = (voted_cnt == 5'd0);
    wire do_wr = wr_en && !full;
    wire do_rd = rd_en && !empty;

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr    <= 4'd0;
            rd_ptr    <= 4'd0;
            cnt       <= 5'd0;
            scrub_ptr <= 4'd0;
        end else begin
            wr_ptr    <= do_wr ? (voted_wr_ptr + 4'd1) : voted_wr_ptr;
            rd_ptr    <= do_rd ? (voted_rd_ptr + 4'd1) : voted_rd_ptr;
            scrub_ptr <= voted_scrub_ptr + 4'd1;

            case ({do_wr, do_rd})
                2'b10:   cnt <= voted_cnt + 5'd1;
                2'b01:   cnt <= voted_cnt - 5'd1;
                default: cnt <= voted_cnt;
            endcase
        end
    end
endmodule

// RadLink-130 v4: FIFO 16x9 Hibrido (ECC Hamming 14,9 SECDED + Scrubber Activo + Control Self-Healing TMR)
module frame_fifo_ecc_v4 #(
    parameter integer TMR = 1
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       wr_en,
    input  wire       wr_frame_start,
    input  wire [7:0] wr_data,
    input  wire       rd_en,
    output wire       full,
    output wire       empty,
    output wire [4:0] count,
    output wire       rd_frame_start,
    output wire [7:0] rd_data,
    output wire       seu_detected,
    output wire       mbu_detected,
    output wire       scrub_fixed
);
    wire [3:0] wr_ptr;
    wire [3:0] rd_ptr;
    wire [4:0] cnt;
    wire [3:0] scrub_ptr;
    wire       ctrl_seu;

    generate
        if (TMR == 1) begin : gen_ctrl_tmr
            wire [3:0] wra, wrb, wrc;
            wire [3:0] rda, rdb, rdc;
            wire [4:0] cnta, cntb, cntc;
            wire [3:0] sca, scb, scc;

            wire [16:0] bus_a = {wra, rda, cnta, sca};
            wire [16:0] bus_b = {wrb, rdb, cntb, scb};
            wire [16:0] bus_c = {wrc, rdc, cntc, scc};
            wire [16:0] bus_y, bus_seu;

            genvar g;
            for (g = 0; g < 17; g = g + 1) begin : gen_v
                tmr_voter u_v (
                    .a(bus_a[g]), .b(bus_b[g]), .c(bus_c[g]),
                    .y(bus_y[g]), .seu_err(bus_seu[g])
                );
            end

            assign {wr_ptr, rd_ptr, cnt, scrub_ptr} = bus_y;
            assign ctrl_seu = |bus_seu;

            (* keep_hierarchy *)
            fifo_ctrl_sh_core u_lane_a (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .voted_wr_ptr(wr_ptr), .voted_rd_ptr(rd_ptr),
                .voted_cnt(cnt), .voted_scrub_ptr(scrub_ptr),
                .wr_ptr(wra), .rd_ptr(rda), .cnt(cnta), .scrub_ptr(sca)
            );

            (* keep_hierarchy *)
            fifo_ctrl_sh_core u_lane_b (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .voted_wr_ptr(wr_ptr), .voted_rd_ptr(rd_ptr),
                .voted_cnt(cnt), .voted_scrub_ptr(scrub_ptr),
                .wr_ptr(wrb), .rd_ptr(rdb), .cnt(cntb), .scrub_ptr(scb)
            );

            (* keep_hierarchy *)
            fifo_ctrl_sh_core u_lane_c (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .voted_wr_ptr(wr_ptr), .voted_rd_ptr(rd_ptr),
                .voted_cnt(cnt), .voted_scrub_ptr(scrub_ptr),
                .wr_ptr(wrc), .rd_ptr(rdc), .cnt(cntc), .scrub_ptr(scc)
            );

`ifdef FORMAL
            always @(posedge clk) begin
                if (!$initstate) begin
                    assert(bus_a == bus_b);
                    assert(bus_b == bus_c);
                end
            end
`endif
        end else begin : gen_ctrl_raw
            fifo_ctrl_sh_core u_ctrl_raw (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .voted_wr_ptr(wr_ptr), .voted_rd_ptr(rd_ptr),
                .voted_cnt(cnt), .voted_scrub_ptr(scrub_ptr),
                .wr_ptr(wr_ptr), .rd_ptr(rd_ptr), .cnt(cnt), .scrub_ptr(scrub_ptr)
            );
            assign ctrl_seu = 1'b0;
        end
    endgenerate

    assign full  = (cnt == 5'd16);
    assign empty = (cnt == 5'd0);
    assign count = cnt;

    wire do_wr = wr_en && !full;

    // Codificacion Hamming (14,9) SECDED en escritura
    wire [13:0] wr_code;
    ecc_enc_14_9 u_ecc_enc (
        .data_in  ({wr_frame_start, wr_data}),
        .code_out (wr_code)
    );

    // Canal de Scrubber en segundo plano (barrido continuo 0..15)
    reg  [13:0] mem [0:15];
    wire [13:0] scrub_code = mem[scrub_ptr];
    wire [8:0]  scrub_word;
    wire        scrub_sec;
    wire        scrub_ded;
    wire [13:0] scrub_reenc;

    ecc_dec_14_9 u_scrub_dec (
        .code_in  (scrub_code),
        .data_out (scrub_word),
        .sec_err  (scrub_sec),
        .ded_err  (scrub_ded)
    );

    ecc_enc_14_9 u_scrub_enc (
        .data_in  (scrub_word),
        .code_out (scrub_reenc)
    );

    wire do_scrub = (!do_wr) && scrub_sec;

    // Matriz de almacenamiento protegida por ECC + reescritura de scrubber
    integer i;
    always @(posedge clk) begin
        if (!rst_n) begin
            for (i = 0; i < 16; i = i + 1)
                mem[i] <= 14'd0;
        end else if (do_wr) begin
            mem[wr_ptr] <= wr_code;
        end else if (do_scrub) begin
            mem[scrub_ptr] <= scrub_reenc;
        end
    end

    // Decodificacion FWFT en lectura (sin latencia adicional)
    wire [13:0] rd_code = mem[rd_ptr];
    wire [8:0]  rd_word;
    wire        ecc_sec;
    wire        ecc_ded;

    ecc_dec_14_9 u_ecc_dec (.code_in  (rd_code),
        .data_out (rd_word),
        .sec_err  (ecc_sec),
        .ded_err  (ecc_ded)
    );

    assign rd_frame_start = rd_word[8];
    assign rd_data        = rd_word[7:0];
    assign scrub_fixed    = do_scrub;
    assign seu_detected   = ctrl_seu || (!empty && ecc_sec) || scrub_sec;
    assign mbu_detected   = !empty && ecc_ded;
endmodule

`default_nettype wire