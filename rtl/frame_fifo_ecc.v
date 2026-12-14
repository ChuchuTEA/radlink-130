// RadLink-130 v2: FIFO 16x9 Hibrido (Memoria Hamming 14,9 SECDED + Control TMR)
// Reduce ~45% los flip-flops del FIFO respecto a v1 y agrega deteccion MBU (DED)

(* keep_hierarchy *)
module fifo_ctrl_core (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       wr_en,
    input  wire       rd_en,
    output reg  [3:0] wr_ptr,
    output reg  [3:0] rd_ptr,
    output reg  [4:0] cnt
);
    wire full  = (cnt == 5'd16);
    wire empty = (cnt == 5'd0);
    wire do_wr = wr_en && !full;
    wire do_rd = rd_en && !empty;

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= 4'd0;
            rd_ptr <= 4'd0;
            cnt    <= 5'd0;
        end else begin
            if (do_wr) wr_ptr <= wr_ptr + 4'd1;
            if (do_rd) rd_ptr <= rd_ptr + 4'd1;
            case ({do_wr, do_rd})
                2'b10:   cnt <= cnt + 5'd1;
                2'b01:   cnt <= cnt - 5'd1;
                default: cnt <= cnt;
            endcase
        end
    end
endmodule

module frame_fifo_ecc #(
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
    output wire       mbu_detected
);
    wire [3:0] wr_ptr;
    wire [3:0] rd_ptr;
    wire [4:0] cnt;
    wire       ctrl_seu;

    generate
        if (TMR == 1) begin : gen_ctrl_tmr
            wire [3:0] wra, wrb, wrc;
            wire [3:0] rda, rdb, rdc;
            wire [4:0] cnta, cntb, cntc;

            (* keep_hierarchy *) fifo_ctrl_core u_ctrl_a (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .wr_ptr(wra), .rd_ptr(rda), .cnt(cnta)
            );
            (* keep_hierarchy *) fifo_ctrl_core u_ctrl_b (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .wr_ptr(wrb), .rd_ptr(rdb), .cnt(cntb)
            );
            (* keep_hierarchy *) fifo_ctrl_core u_ctrl_c (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .wr_ptr(wrc), .rd_ptr(rdc), .cnt(cntc)
            );

            wire [12:0] bus_a = {wra, rda, cnta};
            wire [12:0] bus_b = {wrb, rdb, cntb};
            wire [12:0] bus_c = {wrc, rdc, cntc};
            wire [12:0] bus_y, bus_seu;

            genvar g;
            for (g = 0; g < 13; g = g + 1) begin : gen_v
                tmr_voter u_v (
                    .a(bus_a[g]), .b(bus_b[g]), .c(bus_c[g]),
                    .y(bus_y[g]), .seu_err(bus_seu[g])
                );
            end

            assign {wr_ptr, rd_ptr, cnt} = bus_y;
            assign ctrl_seu = |bus_seu;
        end else begin : gen_ctrl_raw
            fifo_ctrl_core u_ctrl_raw (
                .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
                .wr_ptr(wr_ptr), .rd_ptr(rd_ptr), .cnt(cnt)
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

    // Matriz de almacenamiento protegida por ECC (16 x 14 = 224 FFs)
    reg [13:0] mem [0:15];
    integer i;
    always @(posedge clk) begin
        if (!rst_n) begin
            for (i = 0; i < 16; i = i + 1)
                mem[i] <= 14'd0;
        end else if (do_wr) begin
            mem[wr_ptr] <= wr_code;
        end
    end

    // Decodificacion FWFT en lectura con correccion SEC y deteccion DED
    wire [13:0] rd_code = mem[rd_ptr];
    wire [8:0]  rd_word;
    wire        ecc_sec;
    wire        ecc_ded;

    ecc_dec_14_9 u_ecc_dec (
        .code_in  (rd_code),
        .data_out (rd_word),
        .sec_err  (ecc_sec),
        .ded_err  (ecc_ded)
    );

    assign rd_frame_start = rd_word[8];
    assign rd_data        = rd_word[7:0];
    assign seu_detected   = ctrl_seu || (!empty && ecc_sec);
    assign mbu_detected   = !empty && ecc_ded;
endmodule