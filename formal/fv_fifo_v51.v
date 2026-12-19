`default_nettype none
// RadLink-130 v5.1 - FIFO: integridad de extremo a extremo, sin limite de ciclos.
// Las propiedades estan en rtl/frame_fifo_ecc_v51.v bajo FV_FIFO. Aca se agrega la salida:
// la palabra en el prefetch no cambia hasta que se lee, y es la que salio de la memoria.
module fv_fifo_v51 (
    input wire       clk, rst_n, wr_en, wr_fs, rd_en,
    input wire [7:0] wr_data
);
    reg past = 1'b0;
    always @(posedge clk) past <= 1'b1;
    always @(*) if (!past) assume (!rst_n);

    wire full, empty, rfs, seu, mbu, seen, fix;
    wire [4:0] cnt;
    wire [7:0] rd;
    frame_fifo_ecc_v51 #(.TMR(0)) dut (
        .clk(clk), .rst_n_a(rst_n), .rst_n_b(rst_n), .rst_n_c(rst_n),
        .wr_en(wr_en), .wr_frame_start(wr_fs), .wr_data(wr_data), .rd_en(rd_en),
        .bist_inj_ecc(1'b0), .bist_inj_tmr(1'b0),
        .full(full), .empty(empty), .count(cnt), .rd_frame_start(rfs), .rd_data(rd),
        .seu_detected(seu), .mbu_detected(mbu), .mbu_seen(seen), .scrub_fixed(fix)
    );
    always @(posedge clk) if (past && rst_n && $past(rst_n)) begin
        if ($past(!empty && !rd_en)) assert (!empty && {rfs, rd} == $past({rfs, rd}));
        assert (cnt == $past(cnt) + {4'd0, $past(wr_en && !full)} - {4'd0, $past(rd_en && !empty)});
    end
endmodule
`default_nettype wire
