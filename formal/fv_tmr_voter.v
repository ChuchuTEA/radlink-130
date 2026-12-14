// RadLink-130 Formal Nivel 1: Prueba matematica infinita de tmr_voter
module fv_tmr_voter (
    input wire       clk,
    input wire       gold_bit,
    input wire [2:0] fault_mask
);
    wire a = gold_bit ^ fault_mask[0];
    wire b = gold_bit ^ fault_mask[1];
    wire c = gold_bit ^ fault_mask[2];

    wire y;
    wire seu_err;

    tmr_voter dut (
        .a       (a),
        .b       (b),
        .c       (c),
        .y       (y),
        .seu_err (seu_err)
    );

    wire [1:0] fault_count = {1'b0, fault_mask[0]} + {1'b0, fault_mask[1]} + {1'b0, fault_mask[2]};

    always @(posedge clk) begin
        // Teorema 1: Todo fallo de 0 o 1 rama es 100% enmascarado
        if (fault_count <= 2'd1) begin
            assert(y == gold_bit);
        end

        // Teorema 2: Deteccion exacta sin falsos positivos ni falsos negativos (SEU simple)
        if (fault_count == 2'd0) begin
            assert(seu_err == 1'b0);
        end
        if (fault_count == 2'd1) begin
            assert(seu_err == 1'b1);
        end

        // Testigos formales de frontera (MBU: 2 o 3 ramas impactadas a la vez)
        cover(fault_count == 2'd2 && y != gold_bit && seu_err == 1'b1);
        cover(fault_count == 2'd3 && y != gold_bit && seu_err == 1'b0);
    end
endmodule