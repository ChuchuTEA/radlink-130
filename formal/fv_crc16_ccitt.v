`default_nettype none

module fv_crc16_ccitt (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        init,
    input  wire        data_valid,
    input  wire [7:0]  data_in,
    input  wire [15:0] fault_mask
);
    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    always @(*) begin
        if (!f_past_valid)
            assume(!rst_n);
    end

    // 1) Equivalencia TMR=1 vs TMR=0 sin fallos
    wire [15:0] crc_tmr, crc_raw;
    wire        seu_tmr, seu_raw;

    crc16_ccitt_tmr #(.TMR(1)) u_tmr (
        .clk(clk), .rst_n(rst_n), .init(init),
        .data_valid(data_valid), .data_in(data_in),
        .crc_out(crc_tmr), .seu_detected(seu_tmr)
    );

    crc16_ccitt_tmr #(.TMR(0)) u_raw (
        .clk(clk), .rst_n(rst_n), .init(init),
        .data_valid(data_valid), .data_in(data_in),
        .crc_out(crc_raw), .seu_detected(seu_raw)
    );

    // 2) Inyeccion de fallo SEU arbitrario en rama A votada contra B y C
    wire [15:0] la, lb, lc, voted_crc, voted_seu;
    crc16_ccitt u_la (.clk(clk), .rst_n(rst_n), .init(init), .data_valid(data_valid), .data_in(data_in), .crc_out(la));
    crc16_ccitt u_lb (.clk(clk), .rst_n(rst_n), .init(init), .data_valid(data_valid), .data_in(data_in), .crc_out(lb));
    crc16_ccitt u_lc (.clk(clk), .rst_n(rst_n), .init(init), .data_valid(data_valid), .data_in(data_in), .crc_out(lc));

    genvar g;
    generate
        for (g = 0; g < 16; g = g + 1) begin : gen_v
            tmr_voter u_v (
                .a       (la[g] ^ fault_mask[g]),
                .b       (lb[g]),
                .c       (lc[g]),
                .y       (voted_crc[g]),
                .seu_err (voted_seu[g])
            );
        end
    endgenerate

    // 3) Vector de prueba oficial CCSDS / CCITT-FALSE: ASCII "123456789" -> 0x29B1
    reg  [3:0] vec_step;
    reg  [7:0] vec_byte;
    wire       vec_valid = (vec_step < 4'd9);
    wire [15:0] vec_crc;

    always @(*) begin
        case (vec_step)
            4'd0: vec_byte = 8'h31; // '1'
            4'd1: vec_byte = 8'h32; // '2'
            4'd2: vec_byte = 8'h33; // '3'
            4'd3: vec_byte = 8'h34; // '4'
            4'd4: vec_byte = 8'h35; // '5'
            4'd5: vec_byte = 8'h36; // '6'
            4'd6: vec_byte = 8'h37; // '7'
            4'd7: vec_byte = 8'h38; // '8'
            4'd8: vec_byte = 8'h39; // '9'
            default: vec_byte = 8'h00;
        endcase
    end

    always @(posedge clk) begin
        if (!rst_n)
            vec_step <= 4'd0;
        else if (vec_step < 4'd9)
            vec_step <= vec_step + 4'd1;
    end

    crc16_ccitt u_vec (
        .clk        (clk),
        .rst_n      (rst_n),
        .init       (1'b0),
        .data_valid (vec_valid),
        .data_in    (vec_byte),
        .crc_out    (vec_crc)
    );

    always @(posedge clk) begin
        if (f_past_valid) begin
            assert(crc_tmr == crc_raw);
            assert(seu_tmr == 1'b0);
            assert(voted_crc == crc_raw);
            assert((|voted_seu) == (fault_mask != 16'd0));

            if (rst_n && vec_step == 4'd9) begin
                assert(vec_crc == 16'h29B1);
                cover(vec_crc == 16'h29B1);
            end
        end
    end
endmodule

`default_nettype wire