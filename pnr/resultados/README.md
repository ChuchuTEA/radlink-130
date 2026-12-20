# Resultados físicos

Todas las versiones en el mismo flujo (OpenLane 2.0.0b17, OpenROAD de febrero de 2024), a 50 MHz. Los JSON tienen los valores completos.

No son comparables con los de LibreLane, que están más abajo: cambian el ruteador, el colocador y las celdas permitidas.

| |v1|v2.1|v3|v4|v4.1|v4.1b|v5.0|v5.1 sin separar|v5.1|v5.2|
|---|---|---|---|---|---|---|---|---|---|---|
| Setup, peor caso (ns) |4,22|4,64|6,49|5,77|1,86|5,02|4,41|7,92|5,09|3,69|
| Setup, nominal (ns) |10,23|10,25|12,56|12,26|10,87|12,25|10,47|12,03|11,09|9,92|
| Hold (ns) |0,11|0,11|0,11|0,11|0,11|0,11|0,14|0,13|0,14|0,16|
| Celdas (con las de apoyo) |4868|3943|4892|5362|6068|5507|11022|7671|12560|23699|
| Área (µm²) |98630|78301|98047|108150|169460|122808|268124|162259|236916|379639|
| Cableado (µm) |96816|74209|98597|117660|287073|156904|379853|214965|385286|809489|
| Pines con transición > 0,75 ns |0|0|0|0|380|20|98|5|86|244|
| Redes con capacitancia > límite |0|0|0|0|2|0|1|1|1|4|
| Redes con más de 10 destinos |6|1|4|5|25|9|20|4|212|321|
| Antenas |0|1|0|0|41|2|35|7|0|0|
| DRC Magic |0|0|0|0|0|0|0|0|0|0|
| DRC KLayout |0|2|0|1|2|1|4|0|0|0|
| LVS |0|0|0|0|0|0|0|0|0|0|
| Separación mínima entre ramas (µm) |0,00|0,00|0,00|0,00|79,92|21,62|29,57|0,00|20,70|49,22|

Peor caso: transistores lentos, 100 °C, 1,60 V y cableado máximo.

**Avisos que quedan en la v5.1:** 86 pines con transición lenta en el peor caso (el peor, 0,90 ns; ninguno en el nominal), la raíz del reloj con 0,34 pF contra un límite adoptado de 0,20, y 212 redes con más de 10 destinos contando los diodos de antena.

Los GDS que arman Magic y KLayout coinciden en las 41 capas comparadas (`pnr/local/xor_gds.py`).

**Avisos que quedan en la v5.2:** 244 pines con transición lenta en el peor caso (el peor, 1,33 ns) y 4 redes con capacitancia sobre el límite.

Cuesta 60 % más de área y 2,10 veces el cable de la v5.1.

**Separación.** La fila mide solo las celdas con nombre de rama, en todas las versiones. Contando también los amplificadores que agrega el flujo (`tools/lanecheck.py --def`), la v5.2 tiene 29,4 µm y la v5.1 queda en 0, con 526 celdas a menos de 20 µm de otra rama.

`v5.2.nl.v.gz` es el circuito de compuertas ruteado y `v5.2_rama.json`, la demostración de que se puede perder cada rama.

## Fallas simuladas

`faults/` tiene la campaña completa sobre el circuito ruteado (`gen/fault_campaign.py`): una línea por sitio, con las fallas aplicadas, las tramas alteradas y las avisadas por el chip.

| |v5.1|v5.2|
|---|---|---|
| Pulso en una compuerta |5608 de 979600 (0,57 %)|1204 de 1621600 (0,07 %)|
| Golpe en un flip-flop |0 de 176600 (0,00 %)|0 de 1025000 (0,00 %)|
| Flanco de reloj de más |48 de 27600 (0,17 %)|862 de 164000 (0,53 %)|
| Flanco de reloj de menos |51 de 27600 (0,18 %)|954 de 164000 (0,58 %)|

Un golpe en el reloj daña unas siete veces más que en una compuerta promedio, y es el punto débil más grande que todavía se puede sacar: el voto final de cada pin tiene que ser uno solo. 12 de los 164 amplificadores del reloj de la v5.2 alimentan más de una rama y, en la memoria, uno solo puede alimentar varios bits de la misma palabra.

## En LibreLane 3.0.19 (Colab)

| |v5.0|v5.1|v5.2|
|---|---|---|---|
| Setup, peor caso (ns) |1,45|1,89|1,28|
| Setup, nominal (ns) |–|10,79|9,33|
| Hold (ns) |–|0,18|0,14|
| Celdas |11703|9318|16984|
| Área (µm²) |246067|242592|421509|
| Cableado (µm) |564084|334734|909662|
| Avisos de transición |3322|1446|806|
| Avisos de capacitancia |18|10|3|
| DRC, LVS y antenas |0|0|0|

La v5.2 había empezado en −1,19 ns. La cerraron tres cambios: repartir amplificadores en los cables del voto, acortar la orden de escritura de la memoria y devolver cada amplificador a la zona de su rama. La corrida que se conserva es la del 20 de diciembre; otra igual dio +1,58 ns, porque el ruteo usa varios hilos y no se repite igual. Su circuito final está en `v5.2_librelane.nl.v.gz`, y la pérdida de una rama también se demostró ahí (`v5.2_librelane_rama.json`): las ramas quedan a 29,9 µm o más, contando los amplificadores. La campaña de fallas, más corta, también coincide (`faults/v5.2_librelane`): 163 de 499900 pulsos alteran una trama (0,03 %), 0 de 51250 golpes y 63 de 13800 flancos de reloj (0,46 %). El chip avisó de todos.
