# Resultados físicos

El layout vigente es el de la v5.3.1. Lo hace LibreLane 3.0.19 en una máquina limpia de GitHub (`pnr/run_v531.py`, acción `layout`). Los de las versiones anteriores a la 5.3 salieron de un flujo propio, con los pasos de OpenLane 2, y los de la 5.0, la 5.1 y la 5.2 se repitieron en LibreLane. Los números de una tabla no se comparan con los de la otra: cambian el ruteador y el colocador y, hasta la v5.0, las celdas permitidas.

## En LibreLane 3.0.19

| |v5.0|v5.1|v5.2|v5.3|v5.3.1|
|---|---|---|---|---|---|
| Setup a 50 MHz, peor caso (ns) |1,45|1,89|1,28|1,63|2,28|
| Setup, nominal (ns) |–|10,79|9,33|8,96|9,24|
| Hold, peor caso (ns) |–|0,18|0,14|0,18|0,23|
| Celdas, sin rellenos |11 703|9318|16 984|15 818|15 762|
| Área (µm²) |246 067|242 592|421 509|398 040|398 040|
| Cableado (µm) |564 084|334 734|909 662|899 690|865 266|
| Pines con transición > 0,75 ns |3322|1446|806|1854|146|
| Transición más lenta (ns) |–|2,25|–|1,99|1,19|
| Redes con capacitancia > límite |18|10|3|18|2|
| Antenas |–|0|0|0|0|
| DRC Magic / DRC KLayout / LVS |0 / 0 / 0|0 / 0 / 0|0 / 0 / 0|0 / 0 / 0|0 / 0 / 0|

Setup y avisos: transistores lentos, 100 °C, 1,60 V y cableado máximo. Hold: la peor de las nueve esquinas, siempre una rápida. La v5.0 y la v5.1 se hicieron con los ajustes de fábrica de LibreLane; desde la v5.2 se pide más margen y dos reparaciones, y por eso los pines lentos de la v5.1 (1446) no se comparan con los de su layout en el flujo propio (86).

**La v5.3.1** es el circuito de la v5.3, con el mismo Verilog y la misma caja, y otro layout. Tiene 655 celdas de otro tamaño en los cables lentos, una primera celda más lenta en el reloj de los muestreadores y un último ruteo con menos rodeos. Cierra con 2,28 ns, contra 1,63, y ningún pin pasa de los 1,5 ns que recomienda la biblioteca, contra 53. Su reloj son 156 celdas en 20 árboles, y ninguna queda fuera de las partes. Entre dos partes cualesquiera hay 22,1 µm o más, contando los amplificadores que agrega el flujo. El reloj llega a dos registros que se hablan con hasta 0,72 ns de diferencia en la esquina lenta y 0,25 en la rápida, y el análisis lo incluye.

**Lo que costó separar los relojes** se ve entre la v5.2 y la v5.3. La lógica creció un 8 % en celdas (7828 contra 8420) y un 4 % en área. El chip es más chico porque la caja se eligió más chica (428 × 930 µm). Entró porque el flujo agregó menos amplificadores: se le pidió menos margen y se sacó la regla que partía los cables de más de 220 µm. De ahí salieron los 1854 pines lentos de la v5.3.

**Avisos que quedan en la v5.3.1:** 146 pines con transición lenta en el peor caso y ninguno en condiciones nominales, 2 redes con capacitancia sobre el límite y 64 con más destinos que los recomendados.

**El pin de reloj** alimenta los 20 árboles: 2,2 mm de cable, 0,44 pF en total. El análisis supone una fuente como `clkbuf_16`. Con `inv_2`, la que el flujo pone por defecto, el reloj llega a todo el chip más de 2 ns después en el peor caso. Entre registros casi no cambia nada (4,29 ns de setup contra 4,52), pero `tx_busy` sale tarde por 0,16 ns. Un flanco lento no molesta: con 3 ns de transición en el pin, todo cumple.

`v5.3.1.nl.v.gz` es el circuito de compuertas ruteado y `v5.3.1_partes.json`, la demostración de que se puede perder cada una de sus 20 partes con su reloj (`python gen/routed.py radlink`). Lo mismo está para la v5.3. `v5.3.1_variantes.json` tiene los once layouts que se probaron para elegir el de la v5.3.1. `v5.2_librelane.nl.v.gz` y `v5.2_librelane_rama.json`, para cada rama de la v5.2, con el reloj afuera.

La v5.2 había empezado en −1,19 ns. La cerraron tres cambios: repartir amplificadores en los cables del voto, acortar la orden de escritura de la memoria y devolver cada amplificador a la zona de su rama. Otra corrida con los mismos archivos dio +1,58 ns en lugar de +1,28: el ruteo no se repetía igual. Desde la v5.3 sale siempre el mismo.

## Márgenes

Lo que el informe de tiempos habitual no dice, medido sobre el layout con [`pnr/margins/margins.py`](../margins/margins.py). Los valores completos están en `margins.json`. Lo de los vecinos es una cota, no un análisis de diafonía. Las esquinas son cuatro: la lenta, la nominal y las dos extremas de la rápida.

| Pregunta |v5.3|v5.3.1|
|---|---|---|
| ¿Algún retardo sale de una extrapolación? |No, en ninguna de las cuatro esquinas. La red que más se acerca al final de su tabla usa el 77 %|No, en ninguna de las cuatro esquinas. La red que más se acerca al final de su tabla usa el 46 %|
| ¿Cuántas redes tienen un flanco lento, de más de 0,75 ns? |354, y 11 pasan de 1,5 ns|25, y ninguna pasa de 1,5 ns|
| ¿Qué parte de los vecinos de cada cable puede moverse a la vez, siempre en el peor sentido, sin que falle nada? |53 % para el hold, 58 % para el setup|57 % para el hold, todos para el setup|
| ¿Y si se mueven todos? (con la reserva de 0,25 ns intacta) |−1,84 ns de setup en la esquina lenta, 7,60 en la nominal, −0,20 de hold|0,14 ns de setup en la esquina lenta, 8,12 en la nominal, −0,18 de hold|
| ¿Cuánto pueden apartarse dos árboles de reloj, uno más rápido y otro más lento? |19 % sin tocar la reserva, 39 % si se gasta, 24 % si se gasta y además la mitad de los vecinos empuja en contra|21 % sin tocar la reserva, 37 % si se gasta, 24 % si se gasta y además la mitad de los vecinos empuja en contra|
| ¿Cuánto salta el cable del pin de reloj si todos sus vecinos cambian en 50 ps? |0,79 V, y a la salida de la primera compuerta, menos de 2 mV|0,71 V, y a la salida de la primera compuerta, menos de 2 mV|
| ¿Cuánto tiene para decidirse el primer registro de un pin que cambia justo en el flanco? |13,67 ns en la esquina lenta, con una constante de tiempo de 230 ps: una falla cada 10^21 s|13,22 ns en la esquina lenta, con una constante de tiempo de 230 ps: una falla cada 10^20 s|
| ¿Y el que lee una columna de la memoria que se perdió? |6,39 ns en la esquina lenta: una probabilidad de 5,1·10^−15 por cambio, o una falla cada 46 días si la columna cambia en todos los ciclos. En condiciones nominales, 2,4·10^−88|7,22 ns en la esquina lenta: una probabilidad de 1,3·10^−16 por cambio, o una falla cada 5 años si la columna cambia en todos los ciclos. En condiciones nominales, 2,1·10^−89|
| ¿Cuánto consume, a 25 °C y 1,80 V? |5,13 mW al transmitir y 4,92 en espera|5,12 mW al transmitir y 4,91 en espera|

Con la misma simulación, la v5.1 consume 3,63 mW al transmitir y 3,39 en espera; la v5.2, 5,30 y 4,87 en el flujo propio, y 5,80 y 5,43 en LibreLane. La trama va sin huecos, con un par de símbolos cada 13 ciclos. El layout de la v5.1 y el de la v5.2 en LibreLane que se usaron para eso no están en el repositorio.

Con las mismas reglas de síntesis, la v5.3 ocupa 3,24 veces el área de celdas que tendría con una sola rama y sin votos; el watchdog, 5,32. La diferencia es la memoria del RadLink, que tiene un código corrector y no se triplica.

## Fallas simuladas

`faults/` tiene la campaña completa sobre el circuito ruteado (`gen/fault_campaign.py`): una línea por sitio, con las fallas aplicadas, las tramas alteradas y las avisadas por el chip. Todas se hicieron en máquinas de GitHub el 23 y el 24 de diciembre de 2026 (acción `campaign`), sobre los circuitos de este directorio. Los momentos se eligen al azar en los 688 ciclos que dura el experimento, y en 592 de ellos la trama se carga por SPI con la salida quieta: los porcentajes sirven para comparar versiones. La v5.3.1 da lo mismo que la v5.3 porque es el mismo circuito, y esta simulación no mira retardos. Las anteriores cargaban la trama mientras la transmitían, y la columna de avisos no servía: también el chip sano avisaba.

| |v5.1|v5.2|v5.2 (LibreLane)|v5.3|v5.3.1|
|---|---|---|---|---|---|
| Pulso en una compuerta |6685 de 979 600 (0,68 %)|1182 de 1 621 600 (0,07 %)|567 de 1 999 600 (0,03 %)|245 de 1 785 400 (0,01 %)|245 de 1 785 400 (0,01 %)|
| De esas, avisadas por el chip (`0x11`) |no tiene el comando|455 de 1182|274 de 567|245 de 245|245 de 245|
| Compuertas que pueden alterar una trama |225 de 4898|14 de 8108|12 de 9998|3 de 8927|3 de 8927|
| Golpe en un flip-flop |0 de 883 000|0 de 1 025 000|0 de 1 025 000|0 de 1 082 000|0 de 1 082 000|
| Flanco de reloj de más |133 de 138 000 (0,10 %)|641 de 164 000 (0,39 %)|493 de 138 000 (0,36 %)|0 de 156 000|0 de 156 000|
| Flanco de reloj de menos |165 de 138 000 (0,12 %)|707 de 164 000 (0,43 %)|549 de 138 000 (0,40 %)|0 de 156 000|0 de 156 000|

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
