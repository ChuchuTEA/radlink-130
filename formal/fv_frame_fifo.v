// RadLink-130 Formal Nivel 2: Contrato ZipCPU + Equivalencia TMR + SEU interno en Rama A

`ifdef FORMAL_SEU
module frame_fifo_seu (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       wr_en,
    input  wire       wr_frame_start,
    input  wire [7:0] wr_data,
    input  wire       rd_en,
    input  wire       seu_hit,
    input  wire [3:0] seu_addr,
    input  wire [8:0] seu_mem_flip,
    input  wire [3:0] seu_wr_flip,
    input  wire [3:0] seu_rd_flip,
    input  wire [4:0] seu_cnt_flip,
    output wire       full,
    output wire       empty,
    output wire [4:0] count,
    output wire       rd_frame_start,
    output wire [7:0] rd_data
);
    localparam integer DEPTH = 16;
    reg [8:0] mem [0:DEPTH-1];
    reg [3:0] wr_ptr, rd_ptr;
    reg [4:0] cnt;

    wire do_wr = wr_en && !full;
    wire do_rd = rd_en && !empty;

    assign full  = (cnt == 5'd16);
    assign empty = (cnt == 5'd0);
    assign count = cnt;

    wire [8:0] rd_word = mem[rd_ptr];
    assign rd_frame_start = rd_word[8];
    assign rd_data        = rd_word[7:0];

    integer idx;
    reg [4:0] next_cnt;

    always @(*) begin
        case ({do_wr, do_rd})
            2'b10:   next_cnt = cnt + 5'd1;
            2'b01:   next_cnt = cnt - 5'd1;
            default: next_cnt = cnt;
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= 4'd0;
            rd_ptr <= 4'd0;
            cnt    <= 5'd0;
            for (idx = 0; idx < DEPTH; idx = idx + 1)
                mem[idx] <= 9'd0;
        end else begin
            if (do_wr)
                mem[wr_ptr] <= {wr_frame_start, wr_data};

            if (seu_hit) begin
                if (do_wr && (wr_ptr == seu_addr))
                    mem[seu_addr] <= {wr_frame_start, wr_data} ^ seu_mem_flip;
                else
                    mem[seu_addr] <= mem[seu_addr] ^ seu_mem_flip;
            end

            wr_ptr <= (do_wr ? (wr_ptr + 4'd1) : wr_ptr) ^ (seu_hit ? seu_wr_flip : 4'd0);
            rd_ptr <= (do_rd ? (rd_ptr + 4'd1) : rd_ptr) ^ (seu_hit ? seu_rd_flip : 4'd0);
            cnt    <= next_cnt ^ (seu_hit ? seu_cnt_flip : 5'd0);
        end
    end
endmodule
`endif

module fv_frame_fifo (
    input wire       clk,
    input wire       rst_n,
    input wire       wr_en,
    input wire       wr_frame_start,
    input wire [7:0] wr_data,
    input wire       rd_en
`ifdef FORMAL_CONTRACT
    ,input wire [3:0] f_init_addr
`endif
`ifdef FORMAL_SEU
    ,input wire       seu_hit
    ,input wire [3:0] seu_addr
    ,input wire [8:0] seu_mem_flip
    ,input wire [3:0] seu_wr_flip
    ,input wire [3:0] seu_rd_flip
    ,input wire [4:0] seu_cnt_flip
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

`ifdef FORMAL_CONTRACT
    // 1) Contrato formal ZipCPU compatible con abc bmc3 (f_const_addr fijado en ciclo 0)
    wire       full, empty, rfs;
    wire [4:0] cnt;
    wire [7:0] rdata;

    frame_fifo dut (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data), .rd_en(rd_en),
        .full(full), .empty(empty), .count(cnt),
        .rd_frame_start(rfs), .rd_data(rdata)
    );

    reg [3:0] f_const_addr;
    reg [3:0] g_wr, g_rd;
    reg [4:0] g_cnt;
    reg       f_val_valid;
    reg [8:0] f_val_data;

    wire g_do_wr = wr_en && (g_cnt < 5'd16);
    wire g_do_rd = rd_en && (g_cnt > 5'd0);

    always @(posedge clk) begin
        if (!f_past_valid)
            f_const_addr <= f_init_addr;
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            g_wr        <= 4'd0;
            g_rd        <= 4'd0;
            g_cnt       <= 5'd0;
            f_val_valid <= 1'b0;
            f_val_data  <= 9'd0;
        end else begin
            if (g_do_wr) begin
                if (g_wr == f_const_addr) begin
                    f_val_valid <= 1'b1;
                    f_val_data  <= {wr_frame_start, wr_data};
                end
                g_wr <= g_wr + 4'd1;
            end
            if (g_do_rd) begin
                if (g_rd == f_const_addr)
                    f_val_valid <= 1'b0;
                g_rd <= g_rd + 4'd1;
            end
            case ({g_do_wr, g_do_rd})
                2'b10:   g_cnt <= g_cnt + 5'd1;
                2'b01:   g_cnt <= g_cnt - 5'd1;
                default: g_cnt <= g_cnt;
            endcase
        end
    end

    always @(posedge clk) begin
        if (f_past_valid) begin
            assert(cnt <= 5'd16);
            assert(full  == (cnt == 5'd16));
            assert(empty == (cnt == 5'd0));
            assert(!(full && empty));
            assert(cnt == g_cnt);

            if (!empty && (g_rd == f_const_addr)) begin
                assert(f_val_valid);
                assert({rfs, rdata} == f_val_data);
            end

`ifdef FORMAL_COVER
            cover(full);
            cover(wr_en && rd_en && !full && !empty);
            cover(!empty && rd_en && (g_rd == f_const_addr));
`endif
        end
    end

`elsif FORMAL_EQUIV
    // 2) Equivalencia estricta TMR=0 vs TMR=1 (abc bmc3)
    wire       full_raw, empty_raw, rfs_raw, seu_raw;
    wire [4:0] cnt_raw;
    wire [7:0] rdata_raw;

    wire       full_tmr, empty_tmr, rfs_tmr, seu_tmr;
    wire [4:0] cnt_tmr;
    wire [7:0] rdata_tmr;

    frame_fifo_tmr #(.TMR(0)) dut_raw (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data), .rd_en(rd_en),
        .full(full_raw), .empty(empty_raw), .count(cnt_raw),
        .rd_frame_start(rfs_raw), .rd_data(rdata_raw), .seu_detected(seu_raw)
    );

    frame_fifo_tmr #(.TMR(1)) dut_tmr (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data), .rd_en(rd_en),
        .full(full_tmr), .empty(empty_tmr), .count(cnt_tmr),
        .rd_frame_start(rfs_tmr), .rd_data(rdata_tmr), .seu_detected(seu_tmr)
    );

    always @(posedge clk) begin
        if (f_past_valid) begin
            assert({full_tmr, empty_tmr, cnt_tmr, rfs_tmr, rdata_tmr} ==
                   {full_raw, empty_raw, cnt_raw, rfs_raw, rdata_raw});
            assert(seu_tmr == 1'b0);
        end
    end

`elsif FORMAL_SEU
    // 3) Inyeccion SEU interna en cualquier celda/puntero de Rama A en cada ciclo
    wire       fa, ea, rfsa; wire [4:0] ca; wire [7:0] da;
    wire       fb, eb, rfsb; wire [4:0] cb; wire [7:0] db;
    wire       fc, ec, rfsc; wire [4:0] cc; wire [7:0] dc;

    frame_fifo_seu u_inj_a (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data), .rd_en(rd_en),
        .seu_hit(seu_hit), .seu_addr(seu_addr), .seu_mem_flip(seu_mem_flip),
        .seu_wr_flip(seu_wr_flip), .seu_rd_flip(seu_rd_flip), .seu_cnt_flip(seu_cnt_flip),
        .full(fa), .empty(ea), .count(ca), .rd_frame_start(rfsa), .rd_data(da)
    );

    frame_fifo u_inj_b (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data), .rd_en(rd_en),
        .full(fb), .empty(eb), .count(cb), .rd_frame_start(rfsb), .rd_data(db)
    );

    frame_fifo u_inj_c (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data), .rd_en(rd_en),
        .full(fc), .empty(ec), .count(cc), .rd_frame_start(rfsc), .rd_data(dc)
    );

    wire [15:0] bus_a = {fa, ea, ca, rfsa, da};
    wire [15:0] bus_b = {fb, eb, cb, rfsb, db};
    wire [15:0] bus_c = {fc, ec, cc, rfsc, dc};
    wire [15:0] bus_y, bus_seu;

    genvar g;
    generate
        for (g = 0; g < 16; g = g + 1) begin : gen_v
            tmr_voter u_v (.a(bus_a[g]), .b(bus_b[g]), .c(bus_c[g]), .y(bus_y[g]), .seu_err(bus_seu[g]));
        end
    endgenerate

    wire empty_inj = bus_y[14];
    wire seu_inj   = |bus_seu;

    always @(posedge clk) begin
        if (f_past_valid) begin
            assert(bus_y == bus_b);
            assert(seu_inj == (bus_a != bus_b));

`ifdef FORMAL_COVER
            cover(seu_inj && !empty_inj && rd_en);
`endif
        end
    end
`endif
endmodule