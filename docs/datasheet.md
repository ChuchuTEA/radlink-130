# RadLink-130 v5.4

**Transmisor de telemetría CCSDS con SPI, que sigue transmitiendo aunque se pierda cualquiera de sus partes**

Hoja de datos preliminar, 31 de diciembre de 2026. **No hay chip fabricado.** El circuito está verificado y tiene su layout cerrado en SKY130. Los valores salen de simular y analizar ese layout; el encapsulado es una propuesta.

- Entran bytes por SPI y salen pares de símbolos para un modulador. El chip agrega la palabra de sincronismo, el CRC-16, el aleatorizador y el código convolucional (K = 7, tasa 1/2).
- De 7,8 kbit/s a 1,7 Mbit/s con el [código base en C](../firmware/README.md), que trae ejemplos para ESP32 y STM32.
- Tres ramas que votan, tres muestreadores y una memoria con código corrector: 20 partes, cada una con su reloj. Está demostrado sobre el circuito ruteado que se puede perder cualquiera sin que cambie lo que se transmite. La condición está en *Qué aguanta y qué no*.
- Cuenta los golpes de radiación que ve, repara los que puede y avisa si una trama salió mal.
- 5,4 mW a 50 MHz. El bloque mide 428 × 930 µm.

![Diagrama de bloques](src/fig/bloques.svg)

| El layout, en números | |
|------------------------------|--------------------------------------------------------|
| Proceso | SKY130, de 130 nm, con la biblioteca `sky130_fd_sc_hd` |
| Tamaño del bloque | 428 × 930 µm, sin pads |
| Celdas, sin rellenos ni diodos | 10 439, con 1106 flip-flops. Son unos 140 000 transistores |
| Margen de setup a 50 MHz | +12,42 ns en condiciones nominales. Con transistores lentos y 1,60 V, +5,04 ns a 100 °C y +3,02 ns a −40 °C |
| Margen de hold | +0,32 ns en la peor esquina |
| Errores de DRC, de LVS y de antenas | 0. Quedan avisos: pines que tardan más de 0,75 ns en cambiar (297 a 100 °C; 2526 a −40 °C, ninguno de ellos más de 1,5), 10 redes con más capacitancia que la pedida y 2 con más destinos |
| Distancia mínima entre dos de las 20 partes | 24,5 µm, y ningún diodo de antena de una queda dentro de otra |

## Pines

| Pin | Tipo | Función |
|------------|-----|----------------------------------------------------------------|
| `clk` | E | Reloj, hasta 50 MHz, o 25 bajo cero (*Valores eléctricos*). Alimenta los 20 árboles a la vez: son 0,46 pF. La fuente tiene que ser fuerte, al menos como una celda `clkbuf_16`, y el flanco puede tardar hasta 0,5 ns |
| `rst_n` | E | Reset sincrónico, activo en bajo: sin reloj no hace nada. Al menos 8 ciclos, y soltarlo con `spi_cs_n` en alto. Un pulso de una sola muestra se ignora |
| `tx_en` | E | Habilita la salida. Al bajarlo salen todavía el byte en curso y el que espera. Conviene hacerlo con `tx_busy` en bajo: en medio de una trama, la corta |
| `spi_cs_n` | E | Selección. Cada transacción empieza al bajarlo |
| `spi_sck` | E | Reloj del SPI, modo 0 |
| `spi_mosi` | E | Datos hacia el chip, primero el bit más significativo |
| `spi_miso` | S | Datos desde el chip. No tiene tercer estado: para compartir el SPI hace falta un buffer |
| `tx_valid` | S | Pulso de un ciclo: hay un par de símbolos nuevo. Hay que leerlo en la subida de `clk` |
| `tx_c1`, `tx_c2` | S | Símbolos G1 y G2 (G2 invertido). Quedan quietos hasta el `tx_valid` siguiente |
| `tx_busy` | S | En alto mientras quede algo por transmitir. Baja un ciclo después del último `tx_valid`, con ese símbolo todavía en los pines. Con `tx_en` en bajo y datos cargados queda en alto. Si la computadora carga los bytes con lo justo puede bajar un momento en medio de una trama: dice que adentro no queda nada, no que la trama terminó |
| `seu_detected` | S | Pulso cuando detecta un golpe. Dos en el mismo ciclo dan un solo pulso. Los de la memoria se ven hasta 64 ciclos después |
| `mbu_detected` | S | Una palabra de la memoria tiene dos bits mal y no se puede reparar. Queda en alto hasta `CLEAR`, y vuelve a subir si la palabra sigue ahí |

Todas las entradas se pueden mover en cualquier momento: el chip las sincroniza y las filtra. Cada una carga unos 0,1 pF.

## Conexión típica

![Conexión con una computadora y un modulador](src/fig/conexion.svg)

## Encapsulado propuesto

![Patas del encapsulado propuesto, y lo que tendría adentro](src/fig/encapsulado.svg)

El layout de hoy es solo el bloque: no tiene los pads que lo unirían a las patas. Para llegar a un chip hay que agregarle ese marco, y esta es la propuesta.

- **QFN de 32 patas:** 13 señales, 13 de alimentación y 6 sin usar. El orden sigue el lugar que tiene cada pin en el bloque, para que los cables no se crucen, y `clk` queda entre dos masas.
- **Dos tensiones:** VDD de 1,8 V para la lógica y VDDIO de 3,3 V para los pads.
- **Un pulso en los pads de salida pasaría sin aviso.** El bloque compara sus pines `tx_valid`, `tx_c1` y `tx_c2` con lo que quiso transmitir, pero los lee antes del pad. Para que vea la pata hacen falta tres entradas más, que hoy no tiene.
- **El reloj entra por un pad y una `clkbuf_16`.** Las exigencias de flanco de esta hoja son para el pin del bloque, no para la pata.
- **Tamaño:** con los pads de SKY130, el chip mediría cerca de 0,93 × 1,43 mm. Es alargado porque las tres ramas van en columnas y la memoria arriba. No es una exigencia: con el bloque cuadrado quedaría de 1,13 × 1,13 mm.

## Valores eléctricos

| Condiciones de uso | Mín. | Típ. | Máx. |
|--------------------------------------------|-------:|-------:|-------:|
| Tensión de la lógica en las patas, VDD | 1,71 V | 1,80 V | 1,89 V |
| Temperatura | −40 °C | 25 °C | 100 °C |
| Frecuencia de `clk`, de 0 a 100 °C | 0 | | 50 MHz |
| Frecuencia de `clk`, de −40 a 0 °C | 0 | | 25 MHz |
| Flanco de `clk` en el pin del bloque | | | 0,5 ns |

Con todas las partes sanas, los tiempos cierran a 50 MHz en todo el rango. El límite de 25 MHz es para que tampoco cambie nada con una parte ya perdida, transistores lentos y 1,71 V. Por qué, en *Qué aguanta y qué no*.

| Consumo a 50 MHz | Mín. | Típ. | Máx. |
|--------------------------------------------|-------:|-------:|-------:|
| Transmitiendo | 4,3 mW | 5,4 mW | 6,7 mW |
| En espera | | 4,8 mW | |
| Con el reloj parado, a 25 °C y a 100 °C | | 0,1 y 17 µW | 140 µW |

El mínimo es con transistores lentos, 1,60 V y 100 °C; el típico, a 1,80 V y 25 °C; el máximo, con transistores rápidos, 1,95 V y 100 °C. El reloj se lleva 2,15 mW del total, y todo baja en proporción con la frecuencia. Las cuentas usan la actividad de una simulación del circuito ruteado a 3,8 Mbit/s, sin pulsos espurios.

| Retardo desde la subida de `clk` (ns) | Mín. | Típ. | Máx. |
|--------------------------------------------|-------:|-------:|-------:|
| `tx_valid`, `tx_c1`, `tx_c2` | 1,3 | 2,5 | 5,7 |
| `spi_miso`, `seu_detected`, `mbu_detected` | 1,3 | 2,8 | 6,6 |
| `tx_busy` | 1,4 | 2,6 | 5,9 |

En los pines del bloque, con 33 fF en cada salida; la entrada de un pad de SKY130 tiene 37. El máximo es con transistores lentos, 1,60 V y −40 °C, que a esa tensión es peor que el calor. Falta sumar el pad y el cable que lo une al bloque.

**Alimentación.** En cada flanco de reloj el chip pide de golpe hasta 111 mA, contra 3,0 en promedio. Con tres patas de VDD, su tensión baja unos 35 mV durante menos de un nanosegundo. El análisis de tiempos cuenta con 1,60 V: con una fuente de 1,80 V ± 5 % quedan 110 mV para esa caída. Es una estimación, con valores típicos del encapsulado, y no cuenta el ruido que los pads meten en la masa cuando cambian.

**Flanco de `clk`.** El cable que va del pin a los 20 árboles es común a todas las partes. Si el flanco es lento y todos sus vecinos cambian en contra a la vez, la señal puede volver atrás en el medio. Con una fuente fuerte y 0,5 ns, de la primera compuerta de cada árbol pasa como mucho un 6 %, de la segunda un 4 %, y sale un solo flanco. Con una fuente débil, como una `inv_2`, sale doble. Un flanco doble golpea a todas las partes juntas. Son simulaciones con los transistores de SKY130.

## SPI

Modo 0, el bit más significativo primero. El primer byte de cada transacción es el comando, y los siguientes son datos. En una lectura, la respuesta viene en el segundo byte.

![Tiempos del SPI](src/fig/spi.svg)

| | | Mínimo, en ciclos de `clk` | A 50 MHz |
|----|------------------------------------------|----------------------|---------:|
| t1 | De `spi_cs_n` en bajo a la primera subida de `spi_sck` | 3 para escribir, 7 para leer | 60 / 140 ns |
| t2 | De la última subida de `spi_sck` a `spi_cs_n` en alto | 3 | 60 ns |
| t3 | `spi_cs_n` en alto entre transacciones | 3 | 60 ns |
| t4 | `spi_sck` en alto | 3 | 60 ns |
| t5 | `spi_sck` en bajo | 3 para escribir, 7 para leer | 60 / 140 ns |
| t6 | `spi_mosi` quieto antes de la subida | 1 | 20 ns |
| t7 | `spi_mosi` quieto después de la subida | 2 | 40 ns |

Son un ciclo o dos más de lo que el circuito necesita, y [la prueba](../firmware/test/run.py) los ejercita en ese límite. Conviene que `spi_sck` sea de hasta un décimo de la frecuencia de `clk` para escribir y un catorceavo para leer.

El primer bit de un comando hace par la cantidad de unos. Con un bit cambiado, el chip lo ignora.

| Código | Nombre | Función |
|--------|------------|------------------------------------------------------------|
| `0x81` | TX_START | Empieza una trama. Siguen los bytes de datos |
| `0x82` | TX_CONT | Más bytes de la trama abierta. Si no hay ninguna, se descartan con aviso |
| `0x03` | READ_STATUS | `{llena, vacía, hubo_SEU, ocupación[4:0]}` |
| `0x84` | READ_SEU | Golpes detectados; satura en 255. No cuenta los que no tienen efecto: memoria sin usar y las dos primeras muestras de los pines |
| `0x05` | CLEAR | Pone en cero contadores y avisos, también los de READ_FLAGS |
| `0x06` | WHO_AM_I | `0x54` |
| `0x87` | READ_MBU | Palabras con error doble que salieron de la memoria; satura en 255. Sube cuando la palabra queda lista para transmitir, aunque `tx_en` esté en bajo |
| `0x88`, `0x09` | READ_CRC | CRC-16 de los bytes que recibió el chip, byte alto y bajo |
| `0x0A` | TX_END_CRC | Agrega los 2 bytes de CRC y cierra la trama. Con la trama ya cerrada no hace nada |
| `0x8B` | READ_SCRUB | Palabras reparadas; satura en 255. El chip recorre la memoria cada 64 ciclos |
| `0x0C` | BIST_ECC | Autoprueba: invierte 1 bit en la memoria. Necesita 2 bytes cargados y 140 ciclos |
| `0x8D` | BIST_TMR | Autoprueba: invierte 1 bit en una rama |
| `0x8E` | READ_FLAGS | `{desborde, corte, abortada, crc_pendiente, perdidos[3:0]}` |
| `0x0F` | WRITE_DIV | Divisor N: un bit de datos cada N + 1 ciclos. Arranca en 0 |
| `0x90` | READ_DIV | Lee el divisor |
| `0x11` | READ_FRAMES | `{dañadas[3:0], enviadas[3:0]}`. Dañadas satura en 15; enviadas da la vuelta en 16 |

Los avisos de `READ_FLAGS`:

- **desborde:** llegó un byte que no se pudo guardar. Los perdidos se cuentan hasta 15. Si la memoria estaba llena, el byte entra igual al CRC y el receptor rechaza la trama. Si no había una trama abierta, no entra ni a la memoria ni al CRC.
- **corte:** la salida se detuvo a mitad de una trama, porque no había datos o porque bajó `tx_en`. El aviso sube cuando la trama se reanuda.
- **abortada:** llegó un TX_START antes de que terminara de escribirse el CRC de la trama anterior. La trama nueva se descarta entera, y la anterior sale bien. Conviene esperar a que `crc_pendiente` sea 0.

`READ_FRAMES` cuenta como dañada, una sola vez, a la trama en la que salió una palabra que no se pudo corregir, a la que se cortó, y a la que tuvo un pulso en `tx_valid`, `tx_c1` o `tx_c2` justo cuando se lee el símbolo. No cuenta los bytes perdidos por desborde ni las tramas cerradas sin TX_END_CRC. Si un error doble cae en la marca de comienzo de una trama, el número de enviadas deja de ser exacto.

## Cómo transmitir

Con el [código base](../firmware/README.md) son dos llamadas, `radlink_init` y `radlink_send`. A mano:

1. Escribir el divisor N con `0x0F` y subir `tx_en`.
2. Mandar TX_START con los datos, sin pasar de 16 bytes en espera. Seguir con TX_CONT a medida que `0x03` diga que hay lugar.
3. Antes de cerrar, comparar READ_CRC con el CRC-16 calculado en la computadora. El chip calcula el CRC de lo que *recibió*: si un byte cambió en el SPI, la trama saldría con un dato mal y un CRC válido.
4. Cerrar con TX_END_CRC, dos veces. El chip no confirma esa orden, y si la primera llegó bien la segunda no hace nada.

![Salida de símbolos](src/fig/simbolos.svg)

Una trama de L bytes tarda 8 · (L + 6) · (N + 1) ciclos, y el primer símbolo sale 14 ciclos después de recibir el primer byte.

| N | Datos a 50 MHz | |
|------|-------------|------------------------------------------------------------------|
| 0 | 50 Mbit/s | Solo tramas de hasta 16 bytes, cargadas antes de subir `tx_en` |
| 10 | 4,55 Mbit/s | Con un SPI de 5 MHz y tramas de hasta 144 bytes en una sola transacción |
| 28 | 1,72 Mbit/s | El máximo del código base, con un SPI de 3,57 MHz |
| 255 | 195 kbit/s | Para menos, bajar `clk`. Con 2 MHz llega a 7,8 kbit/s |

## Qué aguanta y qué no

| Si pasa esto | Qué hace el chip |
|------------------------------------------|------------------------------------------------|
| Un golpe en cualquier flip-flop | Sigue igual y lo repara. Lo cuenta, salvo que no tenga efecto |
| Se pierde para siempre una rama, un muestreador o una columna de la memoria, con su reloj | Sigue transmitiendo igual, con la condición de abajo. La cuenta de golpes se llena y queda en 255. Si es un muestreador que se queda quieto, sube cuando se mueve algún pin |
| Un pulso en el voto final de `tx_valid`, `tx_c1` o `tx_c2` | Puede cambiar un símbolo mientras dura. Lo cuenta en READ_FRAMES si coincide con la subida de `clk`, que es cuando se lee |
| Un pulso en el voto final de los otros cuatro pines, o en su amplificador | Puede cambiar una respuesta del SPI, `tx_busy` o un aviso mientras dura. La trama no cambia, y no se cuenta. El código base no usa `tx_busy` y descubre una respuesta cambiada |
| Un pin que cambia justo en el flanco de `clk` | Lee el valor viejo o el nuevo, y sigue |
| Dos partes golpeadas a la vez | No está cubierto: pueden vencer al voto |
| Un golpe en el pin de `clk` o en su cable, o en la alimentación | No está cubierto: es común a todas las partes |
| Latch-up y dosis total | No se estudiaron. No tiene anillos de guarda, solo las tomas de pozo habituales |

**La condición: que cada registro se decida a tiempo.** Un registro que lee una señal justo cuando cambia puede quedar un rato entre 0 y 1. Pasa si cambia un pin en el flanco, o si se perdió una columna de la memoria y no se queda quieta. En la v5.4 ese registro tiene dos ciclos para decidirse antes de que alguien lo use, y está demostrado sobre las compuertas. Con transistores típicos sobra. Con transistores lentos y 1,71 V tarda más cuanto más frío está, y por eso el límite de 25 MHz bajo cero. En esos dos puntos, entre dos fallas pasan más de 40 000 años.

**Las autopruebas gastan la protección a propósito.** `0x0C` deja una palabra con un bit cambiado durante 64 ciclos, y `0x8D` separa una rama. Si en ese rato hay otra falla, la trama puede salir mal. No usarlas con una trama en curso ni cuando el chip viene dando avisos. El código base las corre con la salida apagada y termina con un reset.

## Límites conocidos

- **Tramas de largo libre.** Un enlace CCSDS real usa largo fijo y tramas de relleno: hoy eso queda a cargo de la computadora.
- **El aleatorizador es el de 255 bits.** CCSDS 131.0-B-5 (2023) suma uno de 131 071 bits para enlaces rápidos, que no está.
- **Después de un reset, el codificador arranca de cero.** Un receptor que no lo sabe puede perder la trama anterior o la siguiente. Conviene mandar primero una trama que no importe. Entre tramas, en cambio, el codificador no vuelve a cero, como pide un enlace continuo.
- **El chip no confirma que recibió TX_END_CRC.** Mandarla dos veces cubre un error en cualquiera de las dos. Si se pierden ambas, la trama sale sin CRC y el receptor la descarta, sin aviso.
- **El control es un CRC de 16 bits.** Nota siempre hasta tres bits cambiados. Un pulso de más o de menos en `spi_sck` corre todos los que siguen, y uno de cada 65 536 de esos errores pasaría con datos equivocados.

## Versiones

La v5.4 responde `0x54` en WHO_AM_I. Respecto de la v5.3.1 cambian los códigos de nueve comandos, que suman el bit de control, y la lectura por SPI pide un ciclo más. Los pines y la trama son los mismos. Lo que cambió en cada versión está en [CHANGELOG.md](../CHANGELOG.md), y cómo se midió, en el [informe](Informe_RadLink-130.pdf).
