`default_nettype none

// RadLink-130 v5.2 - Memoria de 16 palabras de 14 bits, armada por columnas
//
// Es lo unico que no esta triplicado: la protege el codigo corrector. Cada columna (un bit de cada palabra)
// vota por su cuenta las ordenes de las tres ramas. Asi, un pulso en cualquier compuerta de la memoria toca
// una sola columna, es decir un bit por palabra, y el codigo lo corrige.
(* keep_hierarchy *)
module mem_col_v52 #(
    parameter integer TMR = 1
) (
    input  wire        clk,
    input  wire [12:0] q_a,             // {we, waddr, raddr, saddr}
    input  wire [12:0] q_b,
    input  wire [12:0] q_c,
    input  wire        d_a,
    input  wire        d_b,
    input  wire        d_c,
    output wire        rd_bit,
    output wire        sc_bit
);
    wire [12:0] q;
    wire        d;
    generate
        if (TMR == 1) begin : gen_vote
            tmr_maj_v51 #(.WIDTH(14)) u_vote (.a({q_a, d_a}), .b({q_b, d_b}), .c({q_c, d_c}), .y({q, d}));
        end else begin : gen_direct
            wire unused_ok = &{1'b0, q_b, q_c, d_b, d_c};
            assign {q, d} = {q_a, d_a};
        end
    endgenerate

    reg [15:0] mem;                     // sin reset: solo se leen posiciones con dato valido
    always @(posedge clk)
        if (q[12]) mem[q[11:8]] <= d;

    assign rd_bit = mem[q[7:4]];
    assign sc_bit = mem[q[3:0]];
endmodule

module ecc_mem_v52 #(
    parameter integer TMR = 1
) (
    input  wire        clk,
    input  wire [12:0] q_a,
    input  wire [12:0] q_b,
    input  wire [12:0] q_c,
    input  wire [13:0] d_a,
    input  wire [13:0] d_b,
    input  wire [13:0] d_c,
    output wire [13:0] rd_code,
    output wire [13:0] sc_code
);
    genvar g;
    generate
        for (g = 0; g < 14; g = g + 1) begin : gen_col
            (* keep_hierarchy *)
            mem_col_v52 #(.TMR(TMR)) u_col (
                .clk(clk), .q_a(q_a), .q_b(q_b), .q_c(q_c), .d_a(d_a[g]), .d_b(d_b[g]), .d_c(d_c[g]),
                .rd_bit(rd_code[g]), .sc_bit(sc_code[g])
            );
        end
    endgenerate
endmodule

`default_nettype wire
