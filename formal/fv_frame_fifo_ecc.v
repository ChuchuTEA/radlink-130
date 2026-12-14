// RadLink-130 v2 Formal: Equivalencia + SEU simultaneo (Control + Memoria) + Deteccion MBU (DED)

`ifdef FORMAL_FAULT
module frame_fifo_ecc_inj (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       wr_en,
    input  wire       wr_frame_start,
    input  wire [7:0] wr_data,
    input  wire       rd_en,
    input  wire       mem_seu_hit,
    input  wire [3:0] mem_seu_addr,
    input  wire [13:0] mem_seu_mask,
    input  wire       ctrl_seu_hit,
    input  wire [3:0] ctrl_wr_flip,
    input  wire [3:0] ctrl_rd_flip,
    input  wire [4:0] ctrl_cnt_flip,
    output wire       full,
    output wire       empty,
    output wire [4:0] count,
    output wire       rd_frame_start,
    output wire [7:0] rd_data,
    output wire       seu_detected,
    output wire       mbu_detected,
    output wire [3:0] rd_ptr_out,
    output wire       ctrl_seu_out
);
    // Rama A de control con inyeccion SEU directa sobre flip-flops
    reg [3:0] wra, rda;
    reg [4:0] cnta;
    wire fa_a = (cnta == 5'd16);
    wire ea_a = (cnta == 5'd0);
    wire dwa  = wr_en && !fa_a;
    wire dra  = rd_en && !ea_a;
    reg [4:0] next_cnta;

    always @(*) begin
        case ({dwa, dra})
            2'b10:   next_cnta = cnta + 5'd1;
            2'b01:   next_cnta = cnta - 5'd1;
            default: next_cnta = cnta;
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            wra  <= 4'd0;
            rda  <= 4'd0;
            cnta <= 5'd0;
        end else begin
            wra  <= (dwa ? (wra + 4'd1) : wra) ^ (ctrl_seu_hit ? ctrl_wr_flip  : 4'd0);
            rda  <= (dra ? (rda + 4'd1) : rda) ^ (ctrl_seu_hit ? ctrl_rd_flip  : 4'd0);
            cnta <= next_cnta                  ^ (ctrl_seu_hit ? ctrl_cnt_flip : 5'd0);
        end
    end

    // Ramas B y C de control intactas
    wire [3:0] wrb, wrc, rdb, rdc;
    wire [4:0] cntb, cntc;

    fifo_ctrl_core u_ctrl_b (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
        .wr_ptr(wrb), .rd_ptr(rdb), .cnt(cntb)
    );
    fifo_ctrl_core u_ctrl_c (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .rd_en(rd_en),
        .wr_ptr(wrc), .rd_ptr(rdc), .cnt(cntc)
    );

    wire [12:0] bus_a = {wra, rda, cnta};
    wire [12:0] bus_b = {wrb, rdb, cntb};
    wire [12:0] bus_c = {wrc, rdc, cntc};
    wire [12:0] bus_y, bus_seu;

    genvar g;
    generate
        for (g = 0; g < 13; g = g + 1) begin : gen_v
            tmr_voter u_v (
                .a(bus_a[g]), .b(bus_b[g]), .c(bus_c[g]),
                .y(bus_y[g]), .seu_err(bus_seu[g])
            );
        end
    endgenerate

    wire [3:0] wr_ptr, rd_ptr;
    wire [4:0] cnt;
    assign {wr_ptr, rd_ptr, cnt} = bus_y;
    assign rd_ptr_out   = rd_ptr;
    assign ctrl_seu_out = |bus_seu;

    assign full  = (cnt == 5'd16);
    assign empty = (cnt == 5'd0);
    assign count = cnt;

    wire do_wr = wr_en && !full;

    wire [13:0] wr_code;
    ecc_enc_14_9 u_ecc_enc (
        .data_in  ({wr_frame_start, wr_data}),
        .code_out (wr_code)
    );

    reg [13:0] mem [0:15];
    integer i;
    always @(posedge clk) begin
        if (!rst_n) begin
            for (i = 0; i < 16; i = i + 1)
                mem[i] <= 14'd0;
        end else begin
            if (do_wr)
                mem[wr_ptr] <= wr_code;
            if (mem_seu_hit) begin
                if (do_wr && (wr_ptr == mem_seu_addr))
                    mem[mem_seu_addr] <= wr_code ^ mem_seu_mask;
                else
                    mem[mem_seu_addr] <= mem[mem_seu_addr] ^ mem_seu_mask;
            end
        end
    end

    wire [8:0] rd_word;
    wire       ecc_sec, ecc_ded;
    ecc_dec_14_9 u_ecc_dec (
        .code_in  (mem[rd_ptr]),
        .data_out (rd_word),
        .sec_err  (ecc_sec),
        .ded_err  (ecc_ded)
    );

    assign rd_frame_start = rd_word[8];
    assign rd_data        = rd_word[7:0];
    assign seu_detected   = ctrl_seu_out || (!empty && ecc_sec);
    assign mbu_detected   = !empty && ecc_ded;
endmodule
`endif

module fv_frame_fifo_ecc (
    input wire       clk,
    input wire       rst_n,
    input wire       wr_en,
    input wire       wr_frame_start,
    input wire [7:0] wr_data,
    input wire       rd_en
`ifdef FORMAL_FAULT
    ,input wire       mem_seu_hit
    ,input wire [3:0] mem_seu_addr
    ,input wire [3:0] bit_pos_a
    ,input wire [3:0] bit_pos_b
    ,input wire       is_mbu_mode
    ,input wire       ctrl_seu_hit
    ,input wire [3:0] ctrl_wr_flip
    ,input wire [3:0] ctrl_rd_flip
    ,input wire [4:0] ctrl_cnt_flip
`endif
);
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);
`ifdef FORMAL_COVER
        if (f_past_valid)
            assume(rst_n);
`endif
    end

    // Modelo dorado: FIFO original v1 sin fallos
    wire       full_g, empty_g, rfs_g;
    wire [4:0] cnt_g;
    wire [7:0] rdata_g;

    frame_fifo u_gold (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data), .rd_en(rd_en),
        .full(full_g), .empty(empty_g), .count(cnt_g),
        .rd_frame_start(rfs_g), .rd_data(rdata_g)
    );

`ifndef FORMAL_FAULT
    // Tarea 1: Equivalencia estricta de frame_fifo_ecc (RTL real) contra frame_fifo
    wire       full_d, empty_d, rfs_d, seu_d, mbu_d;
    wire [4:0] cnt_d;
    wire [7:0] rdata_d;

    frame_fifo_ecc #(.TMR(1)) dut (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data), .rd_en(rd_en),
        .full(full_d), .empty(empty_d), .count(cnt_d),
        .rd_frame_start(rfs_d), .rd_data(rdata_d),
        .seu_detected(seu_d), .mbu_detected(mbu_d)
    );

    always @(posedge clk) begin
        if (f_past_valid) begin
            assert(cnt_d <= 5'd16);
            assert(full_d  == (cnt_d == 5'd16));
            assert(empty_d == (cnt_d == 5'd0));
            assert({full_d, empty_d, cnt_d, rfs_d, rdata_d} ==
                   {full_g, empty_g, cnt_g, rfs_g, rdata_g});
            assert(seu_d == 1'b0);
            assert(mbu_d == 1'b0);
        end
    end

`else
    // Tareas 2, 3 y 4: Inyeccion de SEU (1 bit + control) y MBU (2 bits)
    always @(*) begin
        assume(bit_pos_a < 4'd14);
        assume(bit_pos_b < 4'd14);
        assume(bit_pos_a != bit_pos_b);
    end

`ifdef FORMAL_SEC
    wire [13:0] fault_mask = (14'd1 << bit_pos_a);
    wire        ctrl_en    = ctrl_seu_hit;
`elsif FORMAL_DED
    wire [13:0] fault_mask = (14'd1 << bit_pos_a) | (14'd1 << bit_pos_b);
    wire        ctrl_en    = 1'b0;
`else
    wire [13:0] fault_mask = is_mbu_mode ?
        ((14'd1 << bit_pos_a) | (14'd1 << bit_pos_b)) : (14'd1 << bit_pos_a);
    wire        ctrl_en    = ctrl_seu_hit;
`endif

    // Limite de 1 evento de radiacion por palabra en memoria para distinguir SEC de DED
    reg       fault_active;
    reg [3:0] fault_addr;
    wire      do_inj = mem_seu_hit && !fault_active;

    wire       full_d, empty_d, rfs_d, seu_d, mbu_d, ctrl_seu_d;
    wire [4:0] cnt_d;
    wire [7:0] rdata_d;
    wire [3:0] rd_ptr_d;

    frame_fifo_ecc_inj dut_inj (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data), .rd_en(rd_en),
        .mem_seu_hit(do_inj), .mem_seu_addr(mem_seu_addr), .mem_seu_mask(fault_mask),
        .ctrl_seu_hit(ctrl_en), .ctrl_wr_flip(ctrl_wr_flip),
        .ctrl_rd_flip(ctrl_rd_flip), .ctrl_cnt_flip(ctrl_cnt_flip),
        .full(full_d), .empty(empty_d), .count(cnt_d),
        .rd_frame_start(rfs_d), .rd_data(rdata_d),
        .seu_detected(seu_d), .mbu_detected(mbu_d),
        .rd_ptr_out(rd_ptr_d), .ctrl_seu_out(ctrl_seu_d)
    );

    // Rastreo de si la celda impactada sigue vigente (no fue sobreescrita)
    reg [3:0] g_wr_ptr;
    wire g_do_wr = wr_en && !full_g;

    always @(posedge clk) begin
        if (!rst_n) begin
            fault_active <= 1'b0;
            fault_addr   <= 4'd0;
            g_wr_ptr     <= 4'd0;
        end else begin
            if (g_do_wr)
                g_wr_ptr <= g_wr_ptr + 4'd1;

            if (do_inj) begin
                fault_active <= 1'b1;
                fault_addr   <= mem_seu_addr;
            end else if (g_do_wr && fault_active && (g_wr_ptr == fault_addr)) begin
                fault_active <= 1'b0;
            end
        end
    end

    always @(posedge clk) begin
        if (f_past_valid) begin
`ifdef FORMAL_SEC
            // Teorema SEC + TMR: 1 bit roto en memoria + control Rama A corrupto -> salida 100% dorada
            assert({full_d, empty_d, cnt_d, rfs_d, rdata_d} ==
                   {full_g, empty_g, cnt_g, rfs_g, rdata_g});
            assert(mbu_d == 1'b0);
`elsif FORMAL_DED
            // Teorema DED (MBU): control intacto + deteccion 100% garantizada al leer celda con 2 bits rotos
            assert({full_d, empty_d, cnt_d} == {full_g, empty_g, cnt_g});
            if (fault_active && !empty_d && (rd_ptr_d == fault_addr)) begin
                assert(mbu_d == 1'b1);
            end else if (!empty_d) begin
                assert({rfs_d, rdata_d} == {rfs_g, rdata_g});
                assert(mbu_d == 1'b0);
            end
`else
            // Testigos cover en vivo: SEC corregido, MBU detectado y control TMR enmascarado
            cover(seu_d && !mbu_d && !ctrl_seu_d && !empty_d && rd_en);
            cover(mbu_d && !empty_d);
            cover(ctrl_seu_d && !empty_d && rd_en);
`endif
        end
    end
`endif
endmodule