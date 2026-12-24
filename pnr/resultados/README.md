# Resultados físicos

El layout vigente es el de la v5.3. Lo hace LibreLane 3.0.19 en una máquina limpia de GitHub (`pnr/run_v53.py`, acción `layout`). Los de las versiones anteriores salieron de un flujo propio, con los pasos de OpenLane 2, y se repitieron en LibreLane. Los números de una tabla no se comparan con los de la otra: cambian el ruteador, el colocador y las celdas permitidas.

## En LibreLane 3.0.19

| |v5.0|v5.1|v5.2|v5.3|
|---|---|---|---|---|
| Setup a 50 MHz, peor caso (ns) |1,45|1,89|1,28|1,63|
| Setup, nominal (ns) |–|10,79|9,33|8,96|
| Hold (ns) |–|0,18|0,14|0,18|
| Celdas (con las de apoyo) |11 703|9318|16 984|15 818|
| Área (µm²) |246 067|242 592|421 509|398 040|
| Cableado (µm) |564 084|334 734|909 662|899 690|
| Pines con transición > 0,75 ns |3322|1446|806|1854|
| Redes con capacitancia > límite |18|10|3|18|
| Antenas |–|0|0|0|
| DRC Magic / DRC KLayout / LVS |0 / 0 / 0|0 / 0 / 0|0 / 0 / 0|0 / 0 / 0|

Peor caso: transistores lentos, 100 °C, 1,60 V y cableado máximo.

**La v5.3.** Cierra con 1,63 ns, y ocupa un 6 % menos que la v5.2 con casi el mismo cable. Su reloj son 156 celdas en 20 árboles, y ninguna queda fuera de las partes. Entre dos partes cualesquiera hay 22,1 µm o más, contando los amplificadores que agrega el flujo. El reloj llega a dos registros que se hablan con hasta 0,77 ns de diferencia en el peor caso (0,28 con transistores rápidos), y el análisis lo incluye.

**Avisos que quedan en la v5.3:** 1854 pines con transición lenta en el peor caso (el peor, 1,99 ns; 53 pasan de los 1,5 ns hasta los que está medida la biblioteca), 18 redes con capacitancia sobre el límite y 66 con más destinos que los recomendados. Hay que resolverlos antes de fabricar. Con más margen pedido al flujo son 863 pines, y el peor caso baja a +1,06 ns.

**El pin de reloj** alimenta los 20 árboles: 3 mm de cable, 0,45 pF. El análisis supone una fuente como `clkbuf_16`. Con `inv_2`, la que el flujo pone por defecto, el camino de la FIFO a `tx_busy` pierde 2,3 ns en el peor caso y no llega.

`v5.3.nl.v.gz` es el circuito de compuertas ruteado y `v5.3_partes.json`, la demostración de que se puede perder cada una de sus 20 partes con su reloj. `v5.2_librelane.nl.v.gz` y `v5.2_librelane_rama.json`, lo mismo para cada rama de la v5.2, con el reloj afuera.

La v5.2 había empezado en −1,19 ns. La cerraron tres cambios: repartir amplificadores en los cables del voto, acortar la orden de escritura de la memoria y devolver cada amplificador a la zona de su rama.

## Fallas simuladas

`faults/` tiene la campaña completa sobre el circuito ruteado (`gen/fault_campaign.py`): una línea por sitio, con las fallas aplicadas, las tramas alteradas y las avisadas por el chip. Las tres se hicieron en máquinas de GitHub el 23 de diciembre de 2026 (acción `campaign`), sobre los circuitos de este directorio. Las anteriores cargaban la trama mientras la transmitían, y la columna de avisos no servía: también el chip sano avisaba.

| |v5.1|v5.2|v5.3|
|---|---|---|---|
| Pulso en una compuerta |6685 de 979 600 (0,68 %)|1182 de 1 621 600 (0,07 %)|245 de 1 785 400 (0,01 %)|
| De esas, avisadas por el chip (`0x11`) |no tiene el comando|455 de 1182|245 de 245|
| Compuertas que pueden alterar una trama |225 de 4898|14 de 8108|3 de 8927|
| Golpe en un flip-flop |0 de 883 000|0 de 1 025 000|0 de 1 082 000|
| Flanco de reloj de más |133 de 138 000 (0,10 %)|641 de 164 000 (0,39 %)|0 de 156 000|
| Flanco de reloj de menos |165 de 138 000 (0,12 %)|707 de 164 000 (0,43 %)|0 de 156 000|

En la v5.2, un golpe en el reloj dañaba unas seis veces más que en una compuerta promedio: 12 de sus 164 amplificadores de reloj alimentaban más de una rama y, en la memoria, uno solo podía alimentar varios bits de la misma palabra.

## En el flujo propio (OpenLane 2.0.0b17, OpenROAD de febrero de 2024), a 50 MHz

| |v1|v2.1|v3|v4|v4.1|v4.1b|v5.0|v5.1 sin separar|v5.1|v5.2|
|---|---|---|---|---|---|---|---|---|---|---|
| Setup, peor caso (ns) |4,22|4,64|6,49|5,77|1,86|5,02|4,41|7,92|5,09|3,69|
| Setup, nominal (ns) |10,23|10,25|12,56|12,26|10,87|12,25|10,47|12,03|11,09|9,92|
| Hold (ns) |0,11|0,11|0,11|0,11|0,11|0,11|0,14|0,13|0,14|0,16|
| Celdas (con las de apoyo) |4868|3943|4892|5362|6068|5507|11 022|7671|12 560|23 699|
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

`v5.1.nl.v.gz` y `v5.2.nl.v.gz` son los circuitos de compuertas ruteados y `v5.2_rama.json`, la demostración de que se puede perder cada rama de la v5.2. Los JSON tienen los valores completos.
