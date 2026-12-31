# Resultados físicos

El layout vigente es el de la v5.4. Lo hace LibreLane 3.1.1, que se instala desde los paquetes de Python con todas sus herramientas (`pnr/run_v54.py`, acción `layout`). El de la v5.3.1 lo hace la 3.0.19 en una máquina limpia de GitHub. Los de las versiones anteriores a la 5.3 salieron de un flujo propio, con los pasos de OpenLane 2, y los de la 5.1 y la 5.2 se repitieron en LibreLane; el de la 5.0 en LibreLane es el original, de Google Colab. Los números de una tabla no se comparan con los de la otra: cambian el ruteador y el colocador y, hasta la v5.0, las celdas permitidas.

## En LibreLane, con la 3.0.19 hasta la v5.3.1 y la 3.1.1 en la v5.4

| |v5.0|v5.1|v5.2|v5.3|v5.3.1|v5.4|
|---|---|---|---|---|---|---|
| Setup a 50 MHz, peor caso (ns) |1,45|1,89|1,28|1,63|2,28|5,04|
| Setup, nominal (ns) |–|10,79|9,33|8,96|9,24|12,42|
| Setup a −40 °C y 1,60 V, que el flujo no miraba antes de la v5.4 (ns) |–|–|–|−1,44|0,29|3,02|
| Hold, peor caso (ns) |–|0,18|0,14|0,18|0,23|0,32|
| Celdas, sin rellenos |11 703|9318|16 984|15 818|15 762|15 904|
| Área (µm²) |246 067|242 592|421 509|398 040|398 040|398 040|
| Cableado (µm) |564 084|334 734|909 662|899 690|865 266|932 411|
| Pines con transición > 0,75 ns |3322|1446|806|1854|146|297|
| Transición más lenta (ns) |–|2,25|–|1,99|1,19|1,07|
| Redes con capacitancia > límite |18|10|3|18|2|10|
| Antenas |–|0|0|0|0|0|
| DRC Magic / DRC KLayout / LVS |0 / 0 / 0|0 / 0 / 0|0 / 0 / 0|0 / 0 / 0|0 / 0 / 0|0 / 0 / 0|

Setup y avisos: transistores lentos, 100 °C, 1,60 V y cableado máximo. Hold: la peor de las nueve esquinas, siempre una rápida. La v5.0 y la v5.1 se hicieron con los ajustes de fábrica de LibreLane; desde la v5.2 se pide más margen y dos reparaciones, y por eso los pines lentos de la v5.1 (1446) no se comparan con los de su layout en el flujo propio (86).

**La esquina que faltaba.** Las lentas del flujo están todas a 100 °C, pero a 1,60 V los transistores lentos son más lentos en frío. A −40 °C la v5.3.1 cierra con 0,29 ns de setup y 1,47 de hold. El camino más justo es el de `tx_busy`, que cruza una cadena larga de compuertas antes de salir y al que se le reservan 4 ns afuera; entre registros quedan 1,48 ns, contra 4,52 a 100 °C. Hay 2288 pines de más de 0,75 ns, en 403 redes, y 20 de más de 1,5, con un máximo de 1,62. Con los cables vecinos extraídos aparte, y quietos, el setup da 0,19. La v5.3 no cierra ahí: le faltan 1,44 ns. Todo esto se repite con `margins.py`. Con 1,76 V en lugar de 1,60, a la v5.3.1 le sobran 4,61 ns. En la v5.4 esa esquina está en el análisis final del flujo, y cierra con 3,02 ns. Los pasos que colocan y rutean siguen mirando las otras nueve.

**La v5.4** es otro circuito, con 24 flip-flops más, en la misma caja. Cierra a 50 MHz en las dos esquinas lentas, la de 100 °C y la de −40. Las variantes que se probaron para elegirlo están en `v5.4_variantes.json`.

**La regla de antenas se controla dos veces:** con OpenROAD al rutear y con KLayout sobre el GDS ([`pnr/antennas.py`](../antennas.py)). En un layout intermedio con 31 cables en falta, los dos marcaron los mismos 31. En otros cuatro, KLayout encontró algún cable que OpenROAD daba por bueno. Es por [un error conocido del PDK](https://github.com/google/skywater-pdk/issues/311), que le da al diodo de antena el área de una compuerta que no tiene. En los publicados, ninguno marca nada.

**La v5.3.1** es el circuito de la v5.3, con el mismo Verilog y la misma caja, y otro layout. Tiene 655 celdas de otro tamaño en los cables lentos, una primera celda más lenta en el reloj de los muestreadores y un último ruteo con menos rodeos. En las esquinas del flujo cierra con 2,28 ns, contra 1,63, y ningún pin pasa de los 1,5 ns que recomienda la biblioteca, contra 53. Su reloj son 156 celdas en 20 árboles, y ninguna queda fuera de las partes. Entre dos partes cualesquiera hay 22,1 µm o más, contando los amplificadores que agrega el flujo. El reloj llega a dos registros que se hablan con hasta 0,72 ns de diferencia en la esquina lenta y 0,25 en la rápida, y el análisis lo incluye.

**Lo que costó separar los relojes** se ve entre la v5.2 y la v5.3. La lógica creció un 8 % en celdas (7828 contra 8420) y un 4 % en área. El chip es más chico porque la caja se eligió más chica (428 × 930 µm). Entró porque el flujo agregó menos amplificadores: se le pidió menos margen y se sacó la regla que partía los cables de más de 220 µm. De ahí salieron los 1854 pines lentos de la v5.3.

**Avisos que quedan en la v5.4:** en la esquina de 100 °C, 297 pines con transición de más de 0,75 ns (ninguno de más de 1,5), 10 redes con más capacitancia que la pedida y 2 con más destinos. A −40 °C son 2526 pines, ninguno de más de 1,5, y el peor tarda 1,45. En condiciones nominales, ninguno.

**Avisos que quedan en la v5.3.1:** 146 pines con transición lenta en el peor caso del flujo y ninguno en condiciones nominales, 2 redes con capacitancia sobre el límite y 64 con más destinos que los recomendados.

**El pin de reloj** alimenta los 20 árboles. En la v5.3.1 son 2,2 mm de cable y 0,44 pF en total, y en la v5.4, 2,3 mm y 0,46 pF. Lo que sigue es de la v5.3.1. El análisis supone una fuente como `clkbuf_16`. Con `inv_2`, la que el flujo pone por defecto, el reloj llega a todo el chip más de 2 ns después en la esquina lenta. Entre registros casi no cambia nada (4,29 ns de setup contra 4,52), pero `tx_busy` sale tarde por 0,16 ns, y por 3,1 a −40 °C. Con un flanco de 3 ns en el pin los tiempos también cumplen, pero ese cable es común a todas las partes, y sus vecinos lo pueden hacer volver atrás en pleno flanco. Se simuló con transistores, con todos los vecinos cambiando en contra a la vez. La tabla dice cuánto de la tensión vuelve atrás, en el peor de los momentos y de las esquinas que se simularon:

| Quién mueve el pin | El cable | La primera compuerta de un árbol | La segunda | Flancos que salen |
|---|---|---|---|---|
| Una `clkbuf_16`, como pide la hoja de datos | 41 % | 11 % | 4 % | uno |
| Un flanco de 0,5 ns, el más lento que admite | 29 % | 4 % | 3 % | uno |
| Un flanco de 1 ns | 31 % | 28 % | 3 % | uno |
| Un flanco de 3 ns | 32 % | 100 % | 100 % | dos |
| Una `inv_2`, la que el flujo supone por defecto | 45 % | 100 % | 100 % | dos |

Un flanco doble golpearía a todas las partes juntas, y el voto no lo arregla.

`v5.4.nl.v.gz` es el circuito de compuertas ruteado y `v5.4_partes.json`, la demostración de que se puede perder cada una de sus 20 partes con su reloj (`python gen/routed.py radlink`). Lo mismo está para la v5.3 y la v5.3.1. `v5.3.1_variantes.json` tiene los once layouts que se probaron para elegir el de la v5.3.1. `v5.2_librelane.nl.v.gz` y `v5.2_librelane_rama.json`, para cada rama de la v5.2, con el reloj afuera.

La v5.2 había empezado en −1,19 ns. La cerraron tres cambios: repartir amplificadores en los cables del voto, acortar la orden de escritura de la memoria y devolver cada amplificador a la zona de su rama. Otra corrida con los mismos archivos dio +1,58 ns en lugar de +1,28: el ruteo no se repetía igual. Desde la v5.3 sale siempre el mismo.

## Márgenes

Lo que el informe de tiempos habitual no dice, medido sobre el layout con [`pnr/margins/margins.py`](../margins/margins.py). Los valores completos están en `margins.json`. Lo de los vecinos es una cota, no un análisis de diafonía. Las esquinas son cinco: la lenta del flujo, la nominal, las dos extremas de la rápida y, desde la v5.3.1, la lenta a −40 °C.

| Pregunta |v5.3|v5.3.1|v5.4|
|---|---|---|---|
| ¿Algún retardo sale de una extrapolación? |No, en ninguna de las cuatro esquinas. La red que más se acerca al final de su tabla usa el 77 %|No, en ninguna de las cinco esquinas. La red que más se acerca al final de su tabla usa el 46 %|No, en ninguna de las cinco esquinas. La red que más se acerca al final de su tabla usa el 41 %|
| ¿Cuántas redes tienen un flanco lento, de más de 0,75 ns? |354, y 11 pasan de 1,5 ns|25, y ninguna pasa de 1,5 ns. A −40 °C, 403 y 2|53, y ninguna pasa de 1,5 ns. A −40 °C, 449 y 0|
| ¿Qué parte de los vecinos de cada cable puede moverse a la vez, siempre en el peor sentido, sin que falle nada? |53 % para el hold, 58 % para el setup|57 % para el hold, todos para el setup. A −40 °C el setup aguanta el 7 %, y el 23 % sin contar `tx_busy`|72 % para el hold, todos para el setup. A −40 °C, para el setup, el 91 % a 50 MHz y todos a 25, que es lo que pide la hoja de datos|
| ¿Y si se mueven todos? (con la reserva de 0,25 ns intacta) |−1,84 ns de setup en la esquina lenta, 7,60 en la nominal, −0,20 de hold|0,14 ns de setup en la esquina lenta, 8,12 en la nominal, −0,18 de hold. A −40 °C, −4,18 de setup|2,47 ns de setup en la esquina lenta, 11,05 en la nominal, −0,12 de hold. A −40 °C, −0,28 de setup a 50 MHz y 19,72 a 25|
| ¿Cuánto pueden apartarse dos árboles de reloj, uno más rápido y otro más lento? |19 % sin tocar la reserva, 39 % si se gasta, 24 % si se gasta y además la mitad de los vecinos empuja en contra|21 % sin tocar la reserva, 37 % si se gasta, 24 % si se gasta y además la mitad de los vecinos empuja en contra. A −40 °C, 17 y 28 %, por `tx_busy` (36 y 41 % sin contarlo), y con la mitad de los vecinos en contra no cumple|25 % sin tocar la reserva, 40 % si se gasta, 27 % si se gasta y además la mitad de los vecinos empuja en contra. A −40 °C, 37, 42 y 28 %, igual a 50 que a 25 MHz|
| ¿Cuánto salta el cable del pin de reloj si todos sus vecinos cambian en 50 ps? |0,79 V, y a la salida de la primera compuerta, menos de 2 mV|0,71 V, y a la salida de la primera compuerta, menos de 2 mV|0,43 V, y a la salida de la primera compuerta, menos de 2 mV|
| ¿Cuánto baja la tensión en cada flanco del reloj? |no se midió|68 mV, con un pico de 102 mA contra 3,0 en promedio. Con una fuente de 1,80 V ± 5 % hay 110 mV antes de llegar a los 1,60 de la esquina lenta. Supone el encapsulado de la hoja de datos, con 1,5 nH y 0,4 Ω por pata, que son valores típicos|35 mV, con un pico de 111 mA contra 3,0 en promedio|
| ¿Cuánto tiene para decidirse el primer registro de un pin que cambia justo en el flanco? |13,67 ns en la esquina lenta, con una constante de tiempo de 233 ps: una falla cada 10^21 s|13,22 ns en la esquina lenta, con una constante de tiempo de 233 ps: una falla cada 10^20 s. **A −40 °C no alcanza:** con 1,76 V son 14,86 ns y 838 ps, una falla cada 11 minutos; con 1,60, 12,88 ns y 4753 ps. Con 1,71 V, el reloj puede ser de 50 MHz desde 25 °C, de 44 a 0 °C y de 20 a −40|21,85 ns en la esquina lenta, en dos ciclos: una falla cada 10^37 s. A −40 °C y 1,76 V, 26,46 ns, cada 10^8 s. Con 1,71 V, el reloj puede ser de 50 MHz desde 0 °C, y de 31 a −40|
| ¿Y el que lee una columna de la memoria que se perdió? |6,39 ns en la esquina lenta: una probabilidad de 7,5·10^−15 por cambio, o una falla cada 31 días si la columna cambia en todos los ciclos. En condiciones nominales, 5,0·10^−85|7,22 ns en la esquina lenta: una probabilidad de 2,1·10^−16 por cambio, o una falla cada 3 años si la columna cambia en todos los ciclos. **A −40 °C no alcanza:** con 1,76 V son 9,29 ns, 2,1·10^−7 por cambio; con 1,60, 4,96 ns, casi un 1 %. Con 1,71 V, el reloj puede ser de 50 MHz a 100 °C, de 41 a 25, de 32 a 0 y de 17 a −40. En condiciones nominales, 4,8·10^−86|21,22 ns en la esquina lenta, en dos ciclos: una falla cada 10^35 s. A −40 °C y 1,76 V, 25,19 ns, cada 10^7 s. Con 1,71 V y la columna que cambia en todos los ciclos, el reloj puede ser de 50 MHz a 0 °C, de 44 a −20 y de 31 a −40|
| ¿Cuánto consume, a 25 °C y 1,80 V? |5,48 mW al transmitir y 4,93 en espera|5,47 mW al transmitir y 4,92 en espera|5,35 mW al transmitir y 4,80 en espera|

Con la misma simulación, la v5.1 consume 3,85 mW al transmitir y 3,39 en espera; la v5.2, 5,86 y 4,88 en el flujo propio, y 6,49 y 5,44 en LibreLane. Hasta la v5.3.1 se informaron valores al transmitir entre un 6 y un 11 % más bajos: la actividad de la simulación se repartía también en el rato anterior a la grabación. La trama va sin huecos, con un par de símbolos cada 13 ciclos. El layout de la v5.1 y el de la v5.2 en LibreLane que se usaron para eso no están en el repositorio.

Con las mismas reglas de síntesis, la v5.3 y la v5.4 ocupan 3,24 veces el área de celdas que tendría con una sola rama y sin votos; el watchdog, 5,32. La diferencia es la memoria del RadLink, que tiene un código corrector y no se triplica.

## Fallas simuladas

`faults/` tiene la campaña completa sobre el circuito ruteado (`gen/fault_campaign.py`): una línea por sitio, con las fallas aplicadas, las tramas alteradas y las avisadas por el chip. Se hicieron en máquinas de GitHub: la de la v5.4, el 31 de diciembre de 2026, y las otras, el 23 y el 24 (acción `campaign`), sobre los circuitos de este directorio. Los momentos se eligen al azar en los 688 ciclos que dura el experimento, y en 592 de ellos la trama se carga por SPI con la salida quieta: los porcentajes sirven para comparar versiones. La v5.3.1 da lo mismo que la v5.3 porque es el mismo circuito, y esta simulación no mira retardos. Las anteriores cargaban la trama mientras la transmitían, y la columna de avisos no servía: también el chip sano avisaba.

| |v5.1|v5.2|v5.2 (LibreLane)|v5.3|v5.3.1|v5.4|
|---|---|---|---|---|---|---|
| Pulso en una compuerta |6685 de 979 600 (0,68 %)|1182 de 1 621 600 (0,07 %)|567 de 1 999 600 (0,03 %)|245 de 1 785 400 (0,01 %)|245 de 1 785 400 (0,01 %)|240 de 1 817 200 (0,01 %)|
| De esas, avisadas por el chip (`0x11`) |no tiene el comando|455 de 1182|274 de 567|245 de 245|245 de 245|240 de 240|
| Compuertas que pueden alterar una trama |225 de 4898|14 de 8108|12 de 9998|3 de 8927|3 de 8927|3 de 9086|
| Golpe en un flip-flop |0 de 883 000|0 de 1 025 000|0 de 1 025 000|0 de 1 082 000|0 de 1 082 000|0 de 1 106 000|
| Flanco de reloj de más |133 de 138 000 (0,10 %)|641 de 164 000 (0,39 %)|493 de 138 000 (0,36 %)|0 de 156 000|0 de 156 000|0 de 173 000|
| Flanco de reloj de menos |165 de 138 000 (0,12 %)|707 de 164 000 (0,43 %)|549 de 138 000 (0,40 %)|0 de 156 000|0 de 156 000|0 de 173 000|

En la v5.2, un golpe en el reloj dañaba unas seis veces más que en una compuerta promedio: 12 de sus 164 amplificadores de reloj alimentaban más de una rama y, en la memoria, uno solo podía alimentar varios bits de la misma palabra.

## En el flujo propio (OpenLane 2.0.0b17, OpenROAD de febrero de 2024), a 50 MHz

| |v1|v2.1|v3|v4|v4.1|v4.1b|v5.0|v5.1 sin separar|v5.1|v5.2|
|---|---|---|---|---|---|---|---|---|---|---|
| Setup, peor caso (ns) |4,22|4,64|6,49|5,77|1,86|5,02|4,41|7,92|5,09|3,69|
| Setup, nominal (ns) |10,23|10,25|12,56|12,26|10,87|12,25|10,47|12,03|11,09|9,92|
| Hold (ns) |0,11|0,11|0,11|0,11|0,11|0,11|0,14|0,13|0,14|0,16|
| Celdas, sin rellenos |4872|3944|4898|5375|6439|5576|11 312|7671|12 560|23 741|
| Área (µm²) |98 630|78 301|98 047|108 150|169 460|122 808|268 124|162 259|236 916|379 639|
| Cableado (µm) |96 816|74 209|98 597|117 660|287 073|156 904|379 853|214 965|385 286|809 489|
| Pines con transición > 0,75 ns |0|0|0|0|380|20|98|5|86|244|
| Redes con capacitancia > límite |0|0|0|0|2|0|1|1|1|4|
| Redes con más de 10 destinos |6|1|4|5|25|9|20|4|212|321|
| Antenas |0|1|0|0|41|2|35|7|0|0|
| DRC Magic |0|0|0|0|0|0|0|0|0|0|
| DRC KLayout |0|2|0|1|2|1|4|0|0|0|
| LVS |0|0|0|0|0|0|0|0|0|0|
| Separación mínima entre ramas (µm) |0,00|0,00|0,00|0,00|79,92|21,62|29,57|0,00|20,70|49,22|

**Separación.** La fila mide solo las celdas con nombre de rama. Contando también los amplificadores que agrega el flujo (`tools/lanecheck.py --def`), la v5.2 tiene 29,4 µm y la v5.1 queda en 0, con 526 celdas a menos de 20 µm de otra rama.

**Avisos que quedan:** la v5.2, 244 pines con transición lenta (el peor, 1,33 ns) y 4 redes; la v5.1, 86 pines (el peor, 0,90 ns) y la raíz del reloj con 0,34 pF contra un límite adoptado de 0,20.

En la v5.1 sin separar, las celdas no incluyen los últimos diodos: de esa corrida solo quedó el informe del flujo. `v5.1.nl.v.gz` y `v5.2.nl.v.gz` son los circuitos de compuertas ruteados y `v5.2_rama.json`, la demostración de que se puede perder cada rama de la v5.2. Los JSON tienen los valores completos.
