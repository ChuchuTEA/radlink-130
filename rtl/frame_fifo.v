// RadLink-130 - Bloque 4: FIFO de Trama (16 x 9 bits, FWFT)
// Almacena {wr_frame_start, wr_data[7:0]} con lectura/escritura simultanea

module frame_fifo (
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
    output wire [7:0] rd_data
);
    localparam integer DEPTH = 16;

    reg [8:0] mem [0:DEPTH-1];
    reg [3:0] wr_ptr;
    reg [3:0] rd_ptr;
    reg [4:0] cnt;

    wire do_wr = wr_en && !full;
    wire do_rd = rd_en && !empty;

    assign full  = (cnt == 5'd16);
    assign empty = (cnt == 5'd0);
    assign count = cnt;

    // First-Word Fall-Through (FWFT): dato listo en salida antes de consumirlo
    wire [8:0] rd_word = mem[rd_ptr];
    assign rd_frame_start = rd_word[8];
    assign rd_data        = rd_word[7:0];

    integer idx;

    always @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= 4'd0;
            rd_ptr <= 4'd0;
            cnt    <= 5'd0;
            for (idx = 0; idx < DEPTH; idx = idx + 1) begin
                mem[idx] <= 9'd0;
            end
        end else begin
            if (do_wr) begin
                mem[wr_ptr] <= {wr_frame_start, wr_data};
                wr_ptr      <= wr_ptr + 4'd1;
            end

            if (do_rd) begin
                rd_ptr <= rd_ptr + 4'd1;
            end

            case ({do_wr, do_rd})
                2'b10:   cnt <= cnt + 5'd1;
                2'b01:   cnt <= cnt - 5'd1;
                default: cnt <= cnt;
            endcase
        end
    end
endmodule