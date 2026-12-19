`default_nettype none

// RadLink-130 v5.2 - Codificador convolucional CCSDS, K=7, tasa 1/2, G2 invertido
// Un bloque por rama. Recibe el estado ya votado por la rama y entrega sus registros.
module conv_encoder_core_v52 (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       valid_in,
    input  wire       data_in,
    input  wire [8:0] v_st,          // estado votado
    output wire [8:0] st_out
);
    reg [5:0] shift_reg;
    reg       valid_out;
    reg       c1_out;
    reg       c2_out;

    assign st_out = {shift_reg, valid_out, c1_out, c2_out};


    wire [5:0] sr = v_st[8:3];
    wire unused_ok = &{1'b0, v_st[2]};

    always @(posedge clk) begin
        if (!rst_n) begin
            shift_reg <= 6'b000000;
            valid_out <= 1'b0;
            c1_out    <= 1'b0;
            c2_out    <= 1'b0;
        end else begin
            valid_out <= valid_in;
            shift_reg <= valid_in ? {sr[4:0], data_in} : sr;
            c1_out    <= valid_in ?  (data_in ^ sr[0] ^ sr[1] ^ sr[2] ^ sr[5]) : v_st[1];
            c2_out    <= valid_in ? ~(data_in ^ sr[1] ^ sr[2] ^ sr[4] ^ sr[5]) : v_st[0];
        end
    end
endmodule

`default_nettype wire
