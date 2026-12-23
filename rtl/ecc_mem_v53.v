`default_nettype none

// RadLink-130 v5.3 - Memory of 16 words of 14 bits, built by columns
//
// This is the only part that is not triplicated: an error-correcting code protects it. A column holds one bit of every
// word. It votes the orders of the three lanes on its own and has its own clock, so whatever fails inside a column,
// clock included, spoils one bit per word at most, and the code repairs it.
// New in v5.3: the clock of each column, one write order per column (the scrubber only touches the wrong bit), and a
// reset that clears the memory. All zeros is a valid code word, so from reset on every word is always a valid one.
(* keep_hierarchy *)
module mem_col_v53 #(
    parameter integer TMR = 1
) (
    input  wire        clk,
    input  wire [12:0] q_a,             // {clear, waddr, raddr, saddr}
    input  wire [12:0] q_b,
    input  wire [12:0] q_c,
    input  wire [1:0]  d_a,             // {write this column, bit}
    input  wire [1:0]  d_b,
    input  wire [1:0]  d_c,
    output wire        rd_bit,
    output wire        sc_bit
);
    wire        ck;
    clk_root_v53 u_ck (.a(clk), .y(ck));

    wire [12:0] q;
    wire        we, d;
    generate
        if (TMR == 1) begin : gen_vote
            tmr_maj_v51 #(.WIDTH(15)) u_vote (.a({q_a, d_a}), .b({q_b, d_b}), .c({q_c, d_c}), .y({q, we, d}));
        end else begin : gen_direct
            wire unused_ok = &{1'b0, q_b, q_c, d_b, d_c};
            assign {q, we, d} = {q_a, d_a};
        end
    endgenerate

    reg  [15:0] mem;
    wire [15:0] here = 16'd1 << q[11:8];
    integer     i;
    always @(posedge ck)
        for (i = 0; i < 16; i = i + 1)
            if (q[12] || (we && here[i])) mem[i] <= d && !q[12];

    assign rd_bit = mem[q[7:4]];
    assign sc_bit = mem[q[3:0]];
endmodule

module ecc_mem_v53 #(
    parameter integer TMR = 1
) (
    input  wire        clk,
    input  wire [12:0] q_a,
    input  wire [12:0] q_b,
    input  wire [12:0] q_c,
    input  wire [13:0] we_a,
    input  wire [13:0] we_b,
    input  wire [13:0] we_c,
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
            mem_col_v53 #(.TMR(TMR)) u_col (
                .clk(clk), .q_a(q_a), .q_b(q_b), .q_c(q_c),
                .d_a({we_a[g], d_a[g]}), .d_b({we_b[g], d_b[g]}), .d_c({we_c[g], d_c[g]}),
                .rd_bit(rd_code[g]), .sc_bit(sc_code[g])
            );
        end
    endgenerate
endmodule

`default_nettype wire
