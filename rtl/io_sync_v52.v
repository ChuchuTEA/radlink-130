`default_nettype none

// RadLink-130 v5.2 - Sincronizador y filtro de los pines de entrada (un bloque por rama)
//
// Dos etapas de sincronizacion por pin. La segunda se vota entre ramas, asi las tres ven el cambio en el
// mismo ciclo. Despues, cada senal solo cambia si se repite en 2 de las ultimas 3 muestras: un chispazo
// que dure una sola muestra en un pin no cambia el valor: a lo sumo corre un ciclo un flanco que este justo al lado.
// En la v5.1, uno en rst_n reiniciaba el chip. El filtro agrega un ciclo: f_sck pasa de f_clk/8 a f_clk/10 como
// maximo para escribir, y f_clk/12 para leer MISO con margen aun con chispazos en SCK.
module io_sync_v52 (
    input  wire        clk,
    input  wire [4:0]  pins,            // {rst_n, tx_en, spi_cs_n, spi_sck, spi_mosi}
    input  wire [4:0]  v_s2,            // segunda etapa, votada entre ramas
    input  wire [9:0]  v_hist,          // historia, votada
    output reg  [4:0]  s2,
    output wire [10:0] st_out,
    output wire        tx_en_s,
    output wire        cs_high,
    output wire        sck_s,
    output wire        mosi_s
);
    reg [4:0] s1;
    reg [4:0] h1;
    reg [4:0] h2;
    reg       rst_q;

    assign st_out = {rst_q, h2, h1};

    wire [4:0] f = (v_s2 & v_hist[4:0]) | (v_hist[4:0] & v_hist[9:5]) | (v_s2 & v_hist[9:5]);

    // Sin reset: son los que generan el reset
    always @(posedge clk) begin
        s1    <= pins;
        s2    <= s1;
        h1    <= v_s2;
        h2    <= v_hist[4:0];
        rst_q <= f[4];
    end

    assign {tx_en_s, cs_high, sck_s, mosi_s} = f[3:0];
endmodule

`default_nettype wire
