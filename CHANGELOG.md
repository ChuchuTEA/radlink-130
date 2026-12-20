# Cambios

## v5.2 — 20 dic 2026
**Con layout cerrado** (medidas en `pnr/resultados/README.md`).

Hasta la v5.1 cada bloque estaba triplicado, pero su resultado viajaba al bloque siguiente por un solo cable: un pulso ahí engañaba a las tres ramas. En la v5.2 cada rama es el transmisor entero. Vota por su cuenta todos los registros de las tres y calcula su próximo estado solo a partir de ese voto. Mismos pines y mismos comandos.

| Cambio | Para qué |
|---|---|
| Tres ramas completas, sin votadores de salida compartidos | Un pulso en cualquier compuerta de una rama ya no llega a las otras dos |
| Memoria armada por columnas, cada una con su propio voto de órdenes | Un pulso en la memoria toca un bit por palabra, y el código lo corrige |
| Filtro en los pines: vale lo que se repite en 2 de 3 muestras | Un pulso aislado en una entrada no tiene efecto. En la v5.1, uno en `rst_n` reiniciaba el chip |
| Lectura de vuelta de los pines de salida | El voto final de cada pin sigue siendo único; si falla, el chip avisa |
| Comando `0x11`: tramas dañadas y enviadas | El host sabe qué trama repetir |

**Cambia para quien lo usa:** todo sale un ciclo más tarde, y `f_sck` baja a `f_clk`/10 para escribir y `f_clk`/12 para leer (antes `f_clk`/8).

**Demostrado sin límite de ciclos:** con una rama cualquiera reemplazada por basura, el chip transmite lo mismo que uno sano. Lo mismo con una columna de la memoria perdida.

La v5.2 se comparó con la v5.1 durante 26 millones de ciclos con estímulo al azar, sin diferencias fuera del ciclo de atraso. (Antes decía 41 millones: el banco leía la semilla y no la usaba, así que repetía la misma secuencia. Está corregido.) Una revisión independiente encontró esto, y ya está corregido:

| Defecto del borrador | Arreglo |
|---|---|
| Un pulso en los últimos símbolos de una trama se anotaba en la siguiente | La cuenta espera a que la trama llegue al pin |
| Un pulso en `tx_c1` o `tx_c2` entre dos símbolos marcaba una trama sana | Solo importan cuando hay símbolo |
| BIST_ECC con la FIFO vacía quedaba pendiente y contaba un golpe más tarde | Sin datos no hace nada, como en la v5.1 |
| Dos pruebas no distinguían una trama dañada de varias | Casos nuevos, con tres errores a propósito que tienen que detectar |

El layout quedó cerrado: DRC, LVS y antenas en 0, +3,69 ns en el peor caso. Hubo que cambiar cuatro cosas:

| Problema | Arreglo |
|---|---|
| La orden de escritura de la memoria esperaba a saber si la palabra seguía vigente, y cruzaba todo el chip: −0,87 ns en LibreLane | Ya no espera. Si la palabra salió, reescribirla no molesta, porque la próxima la pisa entera. Igual a la v5.1 ciclo a ciclo |
| Los repetidores y amplificadores que agrega el flujo quedaban metidos en la zona de otra rama: 285 a menos de 20 µm | Paso nuevo, `pnr/local/lane_buffers.tcl`: cada uno vuelve a la zona de su rama |
| La separación publicada solo medía las celdas con nombre de rama. **Vale también para la v5.1**: sus 20,7 µm no cuentan los amplificadores. Al contarlos queda en 0, con 526 celdas a menos de 20 µm de otra rama | `tools/lanecheck.py --def` mide todas |
| Cinco antenas después del ruteo; volver a rutear creaba otras | `pnr/local/diodos_finales.py` y `.tcl`: un diodo junto a cada una y un tramo corto de cable, sin mover el resto |

## Fallas en el reloj y un chip ajeno — 20 dic 2026
- **Campaña de fallas nueva** (`gen/fault_campaign.py`): 512 chips a la vez, en C. En la v5.2, 1 621 600 pulsos sobre las 8108 compuertas: 1204 (0,07 %) alteran una trama, el chip avisa de todos y solo 13 compuertas pueden hacerlo. En la v5.1, 0,57 % sin aviso. Los datos completos están en `pnr/resultados/faults/`. Reemplaza a la campaña de un pulso por compuerta, y da las mismas cinco compuertas con los mismos momentos.
- **El árbol de reloj, medido por primera vez:** 1816 de 328 000 flancos de más o de menos alteran una trama (0,55 %; en la v5.1, 0,18 %). Es el punto débil más grande que todavía se puede sacar. 12 de los 164 amplificadores alimentan más de una rama y, en la memoria, uno solo puede alimentar varios bits de la misma palabra.
- **`lanecheck`, motor nuevo:** un segundo por rama en el RadLink, antes 70, con el mismo resultado. Acepta los dos flancos de un reloj, distingue “roto” (visto desde el reset) de “no demostrado” y cuenta los amplificadores de reloj que alimentan más de una rama. Otra revisión, hecha por un agente de IA que no la había escrito, encontró nueve formas de que aprobara un circuito malo, entre ellas una rama cuyo amplificador de reloj alimenta a las otras. Están corregidas y quedaron como pruebas. Ninguna cambia los resultados de los dos chips.
- **Layout de la v5.2 en LibreLane, guardado:** +1,28 ns en el peor caso, DRC, LVS y antenas en 0. La pérdida de una rama se demostró también sobre ese circuito, con las ramas a 29,9 µm o más contando los amplificadores.
- **`examples/riscv`**: la herramienta sobre un RISC-V triplicado de otro autor. Encontró una salida que viene de un solo núcleo, sin voto, y que nada trae de vuelta a un núcleo que falla, porque los núcleos no leen las instrucciones del control de recuperación. También mostró un límite de la herramienta: lo que no puede demostrar no siempre está mal.

## Herramientas y familia — 19 dic 2026
- **`tools/lanecheck.py`**: demuestra sobre el circuito de compuertas, ya ruteado, que se puede perder una rama entera. Antes esa demostración solo existía para el código. Una revisión independiente encontró 15 formas de que aprobara un circuito malo; están corregidas y quedaron como pruebas (`tools/tests/traps`).
- **`watchdog/`**: segundo chip con la misma arquitectura, con pruebas, demostraciones y layout.
- **`notebook/lanecheck.ipynb`**: cuaderno del concurso. El anterior, `RadLink130.ipynb`, queda como recorrido del RadLink.

## v5.1 — 18 dic 2026
Corrige lo que encontró la revisión de la v5.0. Mismos pines; comandos `0x01`–`0x0D` con los mismos códigos. Dos cambian de alcance: `0x05` también limpia los avisos nuevos y `0x07` cuenta palabras, no vueltas del scrubber.

| Falla de la v5.0 | Cómo se veía | Arreglo |
|---|---|---|
| Cada rama sincronizaba el SPI por su cuenta | 20 lecturas sin radiación llevaban el contador de SEU a 255 | Se vota la salida de los sincronizadores y los flancos salen de la señal votada |
| Seis registros quedaban fuera del voto | Un golpe en reposo no se reparaba y el contador llegaba a 255 | Todo registro triplicado pasa por el voto en cada ciclo |
| Los bytes que no entraban en la FIFO se perdían en silencio | Se enviaban 20 bytes y salía una trama de 16 con CRC válido | Aviso en `0x0E`; el byte perdido entra igual al CRC |
| Sin divisor de velocidad | Salida con huecos: ocupada el 14 % en una trama de 40 bytes | Divisor programable y registro de espera entre bytes |
| El contador de MBU sumaba en cada vuelta del scrubber | Un solo error doble lo llevaba a 255 | Cuenta palabras dañadas que salen hacia TX |
| `tx_en` y `rst_n` entraban directo a la lógica | Si `tx_en` cambiaba junto al flanco de reloj, se podía perder el comienzo de la trama | Sincronizadores por rama; el reset también quedó triplicado |

Una revisión independiente del primer borrador encontró cinco defectos más, corregidos antes del ruteo:

| Defecto del borrador | Arreglo |
|---|---|
| Si las ramas salían del reset con un ciclo de diferencia, aparecía un SEU falso | Tercer registro de reset, con voto: las tres salen juntas |
| Un byte podía perderse sin aviso, y la trama salir sin ASM, si llegaba justo al escribirse el CRC anterior | Una trama que empieza con un CRC pendiente se rechaza entera |
| TX_START en una transacción y los datos en otra: salían sin ASM | La marca de comienzo se conserva |
| Un byte descartado con el CRC pendiente alteraba ese CRC | Los bytes de una trama rechazada no tocan el CRC |
| `tx_busy` bajaba 2 ciclos antes del último símbolo | Cubre hasta el último símbolo |

Después del ruteo se sumaron dos cosas:

- Las antenas quedaron en 0, con tres vueltas de retoques (`pnr/local/eco*`).
- Campaña de pulsos en la lógica (`sim/tb_set_v51.v`): 71 de 14 688 alteran la trama en curso y ninguna la siguiente. Vienen de los votadores de salida y de los buffers de los pines. Es el punto a mejorar en la próxima versión.

También: un solo puerto de escritura en la FIFO, votadores con la celda `maj3` de SKY130 y una sola copia del comparador de SEU.

## v5.0 — 14 dic 2026
Realimentación votada en la mayoría de los registros, scrubber en dos etapas, prefetch de salida, autoprueba y comandos `0x0B`–`0x0D`.

## v4.1 y v4.1b — 9 dic 2026
Mismo RTL que la v4, con cada rama en su propia región. No cierran a 50 MHz en el peor caso.

## v4 — 9 dic 2026
Autocuración en la telemetría y el control de la FIFO, y scrubber.

## v3 — 9 dic 2026
CRC-16 (FECF), más comandos SPI y telemetría triplicada.

## v2 y v2.1 — 9 dic 2026
FIFO con ECC SECDED (14,9) en lugar de memoria triplicada. La v2.1-A cierra a 40 MHz.

## v1 — 7 dic 2026
SPI, FIFO y cadena CCSDS con triplicación completa.
