# RadLink-130 v5.3.1 — hoja de datos preliminar

Transmisor de telemetría CCSDS para SKY130. Recibe bytes por SPI, arma la trama (ASM, CRC, aleatorizador y código convolucional) y entrega pares de símbolos a un modulador externo.

**Estado:** diseño digital simulado, verificado y con layout cerrado. No está fabricado ni ensayado bajo radiación.

## Pines

| Pin | Dir. | Función |
|---|---|---|
| `clk` | E | Reloj, 50 MHz. El pin alimenta directamente los 20 árboles: son 0,44 pF. La fuente tiene que ser fuerte, al menos como una celda `clkbuf_16`; el análisis de tiempos la supone así. Con una débil, `tx_busy` sale tarde en la esquina más lenta |
| `rst_n` | E | Reset activo en bajo. Mantenerlo al menos 8 ciclos, con `spi_cs_n` en alto antes de soltarlo: si queda en bajo, los bits que siguen se toman como un comando nuevo. Puede cambiar en cualquier momento. Un pulso de una sola muestra se ignora |
| `tx_en` | E | Habilita la salida. Puede cambiar en cualquier momento; actúa entre bytes |
| `spi_cs_n`, `spi_sck`, `spi_mosi` | E | SPI Modo 0, MSB primero. `f_sck` hasta `f_clk`/10 para escribir y `f_clk`/12 para leer; `spi_cs_n` en alto al menos 3 ciclos de `clk` entre transacciones |
| `spi_miso` | S | Dato de lectura. No tiene tercer estado: no compartir el bus sin un buffer externo |
| `tx_valid` | S | Pulso de un ciclo: hay un par de símbolos nuevo |
| `tx_c1`, `tx_c2` | S | Símbolos G1 y G2 (G2 invertido). Quedan estables hasta el `tx_valid` siguiente |
| `tx_busy` | S | En alto mientras quede algo por transmitir, hasta el último símbolo inclusive. Con `tx_en` en bajo y datos en la FIFO también queda en alto |
| `seu_detected` | S | Pulso cuando se detecta un golpe. Dos golpes en el mismo ciclo dan un solo pulso. Un error en la memoria se detecta cuando el scrubber pasa por esa palabra, hasta 48 ciclos después |
| `mbu_detected` | S | Error doble en la FIFO. Queda en alto hasta `CLEAR`. Si la palabra dañada sigue en la memoria, vuelve a subir; si ya es la próxima en salir, no, y la delata `READ_FRAMES` al transmitirla |

## Comandos SPI

Cada transacción empieza bajando `spi_cs_n`. El primer byte es el comando; los siguientes son datos.

| Código | Nombre | Función |
|---|---|---|
| `0x01` | TX_START | Empieza una trama. Siguen los bytes de datos |
| `0x02` | TX_CONT | Más bytes de la trama abierta. Sin un TX_START previo, los bytes salen sin ASM |
| `0x03` | READ_STATUS | `{llena, vacía, hubo_SEU, ocupación[4:0]}` |
| `0x04` | READ_SEU | Golpes detectados (satura en 255). No cuenta los que no tienen efecto: memoria sin usar y la primera muestra de los pines |
| `0x05` | CLEAR | Pone en cero contadores y avisos (los de `0x0E` también) |
| `0x06` | WHO_AM_I | `0x53` |
| `0x07` | READ_MBU | Palabras con error doble que salieron de la memoria. La cuenta sube cuando la palabra queda lista para transmitir, aunque `tx_en` esté en bajo |
| `0x08`, `0x09` | READ_CRC | CRC-16 calculado, byte alto y bajo |
| `0x0A` | TX_END_CRC | Agrega los 2 bytes de CRC y cierra la trama |
| `0x0B` | READ_SCRUB | Palabras reparadas por el scrubber, que da una vuelta completa cada 48 ciclos |
| `0x0C` | BIST_ECC | Autoprueba: invierte 1 bit en la FIFO. Necesita al menos 2 bytes cargados. READ_SCRUB sube entre 52 y 99 ciclos después: esperar 100 antes de leerlo |
| `0x0D` | BIST_TMR | Autoprueba: invierte 1 bit en una rama |
| `0x0E` | READ_FLAGS | **v5.1.** `{desborde, corte, abortada, crc_pendiente, perdidos[3:0]}` |
| `0x0F` | WRITE_DIV | **v5.1.** Divisor de velocidad N: un bit cada N+1 ciclos. Arranca en 0 |
| `0x10` | READ_DIV | **v5.1.** Lee el divisor |
| `0x11` | READ_FRAMES | **v5.2.** `{dañadas[3:0], enviadas[3:0]}`. Dañadas satura en 15; enviadas da la vuelta en 16 |

Avisos de `READ_FLAGS`:

- **desborde:** llegó un byte que no se pudo guardar. Si la FIFO estaba llena, el byte entra igual al CRC y el receptor rechaza la trama. Si la trama fue rechazada o todavía se escribe el CRC anterior, no entra a nada.
- **corte:** la salida se detuvo a mitad de una trama, porque no había datos o porque bajó `tx_en`. El aviso sube cuando la trama se reanuda.
- **abortada:** llegó TX_START antes de que terminara de escribirse el CRC de la trama anterior. La trama nueva se descarta entera; la anterior sale bien. Conviene leer `0x0E` y esperar `crc_pendiente` = 0.

Qué cuenta `READ_FRAMES` como trama dañada, una sola vez por trama:

- salió una palabra que el código no pudo corregir;
- la trama se cortó, por falta de datos o porque bajó `tx_en`;
- un pulso cambió `tx_valid`, `tx_c1` o `tx_c2` en el flanco de reloj en que se lee el símbolo. En la v5.3 no hay ninguna celda entre lo que el chip lee y el pin.

No cuenta los bytes perdidos por desborde, que se avisan en `0x0E`, ni las tramas cerradas sin TX_END_CRC. Si un error doble cae justo en la marca de comienzo de una trama, el número de enviadas deja de ser exacto: con `READ_MBU` distinto de cero, tomarlo como aproximado.

## Cómo transmitir sin huecos

1. Elegir N de modo que el SPI entregue bytes más rápido de lo que salen: `8·(N+1)` ciclos por byte transmitido, contra `8·f_clk/f_sck` ciclos por byte de SPI. Con `f_sck` = 5 MHz (`f_clk`/10), N ≥ 10 si la trama va en una sola transacción. Con consultas a READ_STATUS en el medio hace falta N ≥ 12, y más si los datos van en transacciones de pocos bytes. El aviso **corte** indica si N quedó corto.
2. Escribir N con `0x0F` y subir `tx_en`.
3. Enviar TX_START con los datos, sin superar 16 bytes en espera, y cerrar con TX_END_CRC.

| N | Tasa de información a 50 MHz |
|---|---|
| 0 | 50 Mbit/s (solo tramas de hasta 16 bytes, ya cargadas) |
| 10 | 4,55 Mbit/s |
| 49 | 1 Mbit/s |
| 255 | 195 kbit/s |

## Consumo y entradas asíncronas

| | Valor calculado |
|---|---|
| Consumo a 50 MHz, 25 °C, 1,80 V | 5,12 mW al transmitir, 4,91 mW en espera; el reloj se lleva 2,1. Sale de simular el circuito ruteado, sin retardos: no cuenta los pulsos espurios |
| Un pin que cambia justo en el flanco | El primer registro tiene 13,2 ns para decidirse en la esquina más lenta, 58 veces su constante de tiempo (230 ps). Con los cinco pines cambiando 5 millones de veces por segundo, una falla cada 10²⁰ s |

Son simulaciones: no hay chip para medir. Cómo se hicieron está en [`pnr/margins`](../pnr/margins/margins.py).

## Diferencias con la v5.2

Con el chip sano y sin errores en la memoria, la salida es la misma ciclo por ciclo; el contador de golpes cambia dos ciclos más tarde. El scrubber tarda 3 ciclos por palabra en vez de 1, así que los avisos de errores en la memoria llegan hasta 48 ciclos más tarde. `0x06` responde `0x53`.

## Límites conocidos

- Las tramas son de largo libre. Un enlace CCSDS real usa largo fijo y tramas de relleno: hoy eso queda a cargo del host.
- El aleatorizador es el de 255 bits. CCSDS 131.0-B-5 (2023) suma uno de 131071 bits para enlaces rápidos, todavía no incluido.
- El codificador convolucional no vuelve a cero entre tramas, como pide un enlace continuo.
- Se puede perder cualquiera de sus 20 partes (una rama, un muestreador de los pines o una columna de la memoria), con su árbol de reloj, sin que cambie lo que se transmite. Está demostrado sin límite de ciclos sobre el circuito ruteado, una parte a la vez y sin usar las autopruebas. En 13 de las 14 columnas, la demostración cuenta con que los registros que las leen se deciden antes del flanco siguiente: en la esquina más lenta tienen 7,2 ns, y una columna rota para siempre que cambiara en todos los ciclos se colaría una vez cada 5 años.
- **Las autopruebas gastan la protección a propósito.** `0x0C` deja una palabra con un bit cambiado durante 48 ciclos, y `0x0D` separa una rama. Si en ese rato hay otra falla, o si ya había una parte dañada, la trama puede salir mal. Usarlas sin una trama en curso, y no usarlas si el chip viene dando avisos.
- **Es un bloque, sin pads.** El chip lee `tx_valid`, `tx_c1` y `tx_c2` en el pin del bloque. En un chip fabricado, el pad tiene su propio amplificador, y un pulso ahí no se ve ni se cuenta en `READ_FRAMES`. Para conservar el aviso, la lectura tiene que volver desde el pad.
- Todas las partes comparten el pin de reloj y su cable, la alimentación y el voto final de cada pin de salida. Un pulso en ese voto puede cambiar un símbolo mientras dura; el chip lo ve y lo cuenta en `READ_FRAMES`.
- Dos partes golpeadas en el mismo momento pueden vencer al voto. No se estudiaron latch-up ni dosis total. El layout no tiene anillos de guarda, solo las tomas de pozo habituales.
