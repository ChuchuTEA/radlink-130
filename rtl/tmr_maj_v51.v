`default_nettype none

// RadLink-130 v5.1 - Mayoria de 3 bits
// En SKY130, pnr/maj3_map_v51.v lo reemplaza por la celda maj3 de la libreria: ocupa la mitad que
// las compuertas sueltas y deja un solo nodo por votador. En simulacion se usa esta descripcion.
(* keep_hierarchy *)
module maj3_v51 (
    input  wire a,
    input  wire b,
    input  wire c,
    output wire y
);
    assign y = (a & b) | (b & c) | (a & c);
endmodule

// RadLink-130 v5.1 - Votador mayoritario vectorial
// Va DENTRO de cada u_lane_a/b/c: cada rama vota por su cuenta y hereda su region fisica.
module tmr_maj_v51 #(
    parameter integer WIDTH = 1
) (
    input  wire [WIDTH-1:0] a,
    input  wire [WIDTH-1:0] b,
    input  wire [WIDTH-1:0] c,
    output wire [WIDTH-1:0] y
);
    genvar g;
    generate
        for (g = 0; g < WIDTH; g = g + 1) begin : gen_bit
            maj3_v51 u_maj (.a(a[g]), .b(b[g]), .c(c[g]), .y(y[g]));
        end
    endgenerate
endmodule

// RadLink-130 v5.1 - Comparador de las tres ramas (solo diagnostico)
// En v5.0 habia uno por rama mas uno central: cuatro copias de la misma comparacion.
// El resultado solo alimenta telemetria, asi que alcanza con una.
module tmr_cmp_v51 #(
    parameter integer WIDTH = 1
) (
    input  wire [WIDTH-1:0] a,
    input  wire [WIDTH-1:0] b,
    input  wire [WIDTH-1:0] c,
    output wire             err
);
    assign err = |((a ^ b) | (b ^ c));
endmodule

`default_nettype wire
