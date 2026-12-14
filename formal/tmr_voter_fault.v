// Votador con inyeccion simbolica adversarial (solo para verificacion formal)
module tmr_voter (
    input  wire a,
    input  wire b,
    input  wire c,
    output wire y,
    output wire seu_err
);
`ifdef FORMAL_NO_FAULT
    wire fa = a;
    wire fb = b;
    wire fc = c;
`else
    // El solver puede elegir en cada ciclo y en cada etapa que rama corromper (0=ninguna, 1=A, 2=B, 3=C)
    (* anyseq *) wire [1:0] f_seu_lane;
    wire fa = a ^ (f_seu_lane == 2'b01);
    wire fb = b ^ (f_seu_lane == 2'b10);
    wire fc = c ^ (f_seu_lane == 2'b11);
`endif

    assign y       = (fa & fb) | (fb & fc) | (fa & fc);
    assign seu_err = (fa ^ fb) | (fb ^ fc);
endmodule