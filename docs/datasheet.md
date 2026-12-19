# RadLink-130 v5.1 — hoja de datos preliminar

Transmisor de telemetría CCSDS para SKY130. Recibe bytes por SPI, arma la trama (ASM, CRC, aleatorizador y código convolucional) y entrega pares de símbolos a un modulador externo.

**Estado:** diseño digital simulado, verificado y ruteado. No está fabricado ni ensayado bajo radiación.

## Pines

| Pin | Dir. | Función |
|---|---|---|
| `clk` | E | Reloj, 50 MHz |
| `rst_n` | E | Reset activo en bajo. Mantenerlo al menos 8 ciclos. Puede cambiar en cualquier momento |
| `tx_en` | E | Habilita la salida. Puede cambiar en cualquier momento; actúa entre bytes |
| `spi_cs_n`, `spi_sck`, `spi_mosi` | E | SPI Modo 0, MSB primero. `f_sck` hasta `f_clk`/8 |
| `spi_miso` | S | Dato de lectura. No tiene tercer estado: no compartir el bus sin un buffer externo |
| `tx_valid` | S | Pulso de un ciclo: hay un par de símbolos nuevo |
| `tx_c1`, `tx_c2` | S | Símbolos G1 y G2 (G2 invertido). Quedan estables hasta el `tx_valid` siguiente |
| `tx_busy` | S | Quedan datos por transmitir |
| `seu_detected` | S | Pulso por cada golpe detectado |
| `mbu_detected` | S | En alto desde que se detecta un error doble en la FIFO hasta `CLEAR` |

## Comandos SPI

Cada transacción empieza bajando `spi_cs_n`. El primer byte es el comando; los siguientes son datos.

| Código | Nombre | Función |
|---|---|---|
| `0x01` | TX_START | Empieza una trama. Siguen los bytes de datos |
| `0x02` | TX_CONT | Más bytes de la misma trama |
| `0x03` | READ_STATUS | `{llena, vacía, hubo_SEU, ocupación[4:0]}` |
| `0x04` | READ_SEU | Golpes detectados (satura en 255) |
| `0x05` | CLEAR | Pone en cero contadores y avisos |
| `0x06` | WHO_AM_I | `0x51` |
| `0x07` | READ_MBU | Palabras de la FIFO con error doble que salieron hacia TX |
| `0x08`, `0x09` | READ_CRC | CRC-16 calculado, byte alto y bajo |
| `0x0A` | TX_END_CRC | Agrega los 2 bytes de CRC y cierra la trama |
| `0x0B` | READ_SCRUB | Palabras reparadas por el scrubber |
| `0x0C` | BIST_ECC | Autoprueba: invierte 1 bit en la FIFO |
| `0x0D` | BIST_TMR | Autoprueba: invierte 1 bit en una rama |
| `0x0E` | READ_FLAGS | **v5.1.** `{desborde, corte, abortada, crc_pendiente, perdidos[3:0]}` |
| `0x0F` | WRITE_DIV | **v5.1.** Divisor de velocidad N: un bit cada N+1 ciclos. Arranca en 0 |
| `0x10` | READ_DIV | **v5.1.** Lee el divisor |

Avisos de `READ_FLAGS`:

- **desborde:** llegó un byte con la FIFO llena o con el CRC pendiente. El byte no se transmite, pero entra al CRC, así que el receptor rechaza la trama.
- **corte:** la salida se detuvo a mitad de una trama porque no había datos.
- **abortada:** llegó TX_START antes de que terminara de escribirse el CRC de la trama anterior.

## Cómo transmitir sin huecos

1. Elegir N de modo que el SPI entregue bytes más rápido de lo que salen: `8·(N+1)` ciclos por byte transmitido, contra `8·f_clk/f_sck` ciclos por byte de SPI. Con `f_sck` = 5 MHz, N ≥ 10.
2. Escribir N con `0x0F` y subir `tx_en`.
3. Enviar TX_START con los datos, sin superar 16 bytes en espera, y cerrar con TX_END_CRC.

| N | Tasa de información a 50 MHz |
|---|---|
| 0 | 50 Mbit/s (solo tramas de hasta 16 bytes, ya cargadas) |
| 10 | 4,55 Mbit/s |
| 49 | 1 Mbit/s |
| 255 | 195 kbit/s |

## Límites conocidos

- Las tramas son de largo libre. Un enlace CCSDS real usa largo fijo y tramas de relleno: hoy eso queda a cargo del host.
- El aleatorizador es el de 255 bits. CCSDS 131.0-B-5 (2023) suma uno de 131071 bits para enlaces rápidos, todavía no incluido.
- El codificador convolucional no vuelve a cero entre tramas, como pide un enlace continuo.
- La protección cubre golpes en registros. No cubre pulsos en el árbol de reloj ni en la lógica que comparten las tres ramas, latch-up ni dosis total.
