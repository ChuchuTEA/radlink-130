// RadLink-130 - FIFO de Trama con interruptor TMR (0 = normal, 1 = endurecido)
module frame_fifo_tmr #(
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
    output wire       seu_detected
);
    genvar g;

    generate
        if (TMR == 1) begin : gen_tmr
            wire       full_a, full_b, full_c;
            wire       empty_a, empty_b, empty_c;
            wire [4:0] cnt_a, cnt_b, cnt_c;
            wire       rfs_a, rfs_b, rfs_c;
            wire [7:0] rdata_a, rdata_b, rdata_c;

            (* keep_hierarchy *)
            frame_fifo u_lane_a (
                .clk(clk), .rst_n(rst_n),
                .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data),
                .rd_en(rd_en),
                .full(full_a), .empty(empty_a), .count(cnt_a),
                .rd_frame_start(rfs_a), .rd_data(rdata_a)
            );

            (* keep_hierarchy *)
            frame_fifo u_lane_b (
                .clk(clk), .rst_n(rst_n),
                .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data),
                .rd_en(rd_en),
                .full(full_b), .empty(empty_b), .count(cnt_b),
                .rd_frame_start(rfs_b), .rd_data(rdata_b)
            );

            (* keep_hierarchy *)
            frame_fifo u_lane_c (
                .clk(clk), .rst_n(rst_n),
                .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data),
                .rd_en(rd_en),
                .full(full_c), .empty(empty_c), .count(cnt_c),
                .rd_frame_start(rfs_c), .rd_data(rdata_c)
            );

            wire [15:0] bus_a = {full_a, empty_a, cnt_a, rfs_a, rdata_a};
            wire [15:0] bus_b = {full_b, empty_b, cnt_b, rfs_b, rdata_b};
            wire [15:0] bus_c = {full_c, empty_c, cnt_c, rfs_c, rdata_c};
            wire [15:0] bus_y;
            wire [15:0] bus_seu;

            for (g = 0; g < 16; g = g + 1) begin : gen_vote
                tmr_voter u_vote (
                    .a       (bus_a[g]),
                    .b       (bus_b[g]),
                    .c       (bus_c[g]),
                    .y       (bus_y[g]),
                    .seu_err (bus_seu[g])
                );
            end

            assign {full, empty, count, rd_frame_start, rd_data} = bus_y;
            assign seu_detected = |bus_seu;
        end else begin : gen_single
            frame_fifo u_single (
                .clk(clk), .rst_n(rst_n),
                .wr_en(wr_en), .wr_frame_start(wr_frame_start), .wr_data(wr_data),
                .rd_en(rd_en),
                .full(full), .empty(empty), .count(count),
                .rd_frame_start(rd_frame_start), .rd_data(rd_data)
            );

            assign seu_detected = 1'b0;
        end
    endgenerate
endmodule