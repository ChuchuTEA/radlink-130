`default_nettype none

// RadLink-130 v3 - CRC-16-CCITT con interruptor TMR (0 = normal, 1 = endurecido)
module crc16_ccitt_tmr #(
    parameter integer TMR = 1
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        init,
    input  wire        data_valid,
    input  wire [7:0]  data_in,
    output wire [15:0] crc_out,
    output wire        seu_detected
);
    genvar g;

    generate
        if (TMR == 1) begin : gen_tmr
            wire [15:0] crc_a, crc_b, crc_c;
            wire [15:0] bus_seu;

            (* keep_hierarchy *)
            crc16_ccitt u_lane_a (
                .clk        (clk),
                .rst_n      (rst_n),
                .init       (init),
                .data_valid (data_valid),
                .data_in    (data_in),
                .crc_out    (crc_a)
            );

            (* keep_hierarchy *)
            crc16_ccitt u_lane_b (
                .clk        (clk),
                .rst_n      (rst_n),
                .init       (init),
                .data_valid (data_valid),
                .data_in    (data_in),
                .crc_out    (crc_b)
            );

            (* keep_hierarchy *)
            crc16_ccitt u_lane_c (
                .clk        (clk),
                .rst_n      (rst_n),
                .init       (init),
                .data_valid (data_valid),
                .data_in    (data_in),
                .crc_out    (crc_c)
            );

            for (g = 0; g < 16; g = g + 1) begin : gen_vote
                tmr_voter u_vote (
                    .a       (crc_a[g]),
                    .b       (crc_b[g]),
                    .c       (crc_c[g]),
                    .y       (crc_out[g]),
                    .seu_err (bus_seu[g])
                );
            end

            assign seu_detected = |bus_seu;
        end else begin : gen_single
            crc16_ccitt u_single (
                .clk        (clk),
                .rst_n      (rst_n),
                .init       (init),
                .data_valid (data_valid),
                .data_in    (data_in),
                .crc_out    (crc_out)
            );

            assign seu_detected = 1'b0;
        end
    endgenerate
endmodule

`default_nettype wire