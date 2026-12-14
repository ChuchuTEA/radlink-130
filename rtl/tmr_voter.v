// RadLink-130 - Votador por mayoria (2 de 3) + detector de SEU
module tmr_voter (
    input  wire a,
    input  wire b,
    input  wire c,
    output wire y,
    output wire seu_err
);
    assign y       = (a & b) | (b & c) | (a & c);
    assign seu_err = (a ^ b) | (b ^ c);
endmodule