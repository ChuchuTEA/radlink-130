`default_nettype none

// RadLink-130 v5.2 - Aleatorizador CCSDS 131.0-B de 255 bits
// Un bloque por rama. Recibe el estado ya votado por la rama y entrega sus registros.
module scrambler_core_v52 (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       frame_start,
    input  wire       valid_in,
    input  wire       data_in,
    input  wire [9:0] v_st,          // estado votado
    output wire [9:0] st_out
);
    reg [7:0] lfsr;
    reg       valid_out;
    reg       data_out;

    assign st_out = {lfsr, valid_out, data_out};


    wire unused_ok = &{1'b0, v_st[1]};
    wire [7:0] lfsr_cur = frame_start ? 8'hFF : v_st[9:2];
    wire       fb       = lfsr_cur[7] ^ lfsr_cur[4] ^ lfsr_cur[2] ^ lfsr_cur[0];

    always @(posedge clk) begin
        if (!rst_n) begin
            lfsr      <= 8'hFF;
            valid_out <= 1'b0;
            data_out  <= 1'b0;
        end else begin
            valid_out <= valid_in;
            lfsr      <= valid_in ? {lfsr_cur[6:0], fb}     : lfsr_cur;
            data_out  <= valid_in ? (data_in ^ lfsr_cur[7]) : v_st[0];
        end
    end
endmodule

`default_nettype wire
