# Resultados físicos

Todas las versiones en el mismo flujo (OpenLane 2.0.0b17, OpenROAD de febrero de 2024), a 50 MHz. Los JSON tienen los valores completos.

No son comparables con los de LibreLane, que están más abajo: cambian el ruteador, el colocador y las celdas permitidas.

| |v1|v2.1|v3|v4|v4.1|v4.1b|v5.0|v5.1 sin separar|v5.1|v5.2 preliminar|
|---|---|---|---|---|---|---|---|---|---|---|
| Setup, peor caso (ns) |4,22|4,64|6,49|5,77|1,86|5,02|4,41|7,92|5,09|4,92|
| Setup, nominal (ns) |10,23|10,25|12,56|12,26|10,87|12,25|10,47|12,03|11,09|10,47|
| Hold (ns) |0,11|0,11|0,11|0,11|0,11|0,11|0,14|0,13|0,14|0,01|
| Celdas (con las de apoyo) |4868|3943|4892|5362|6068|5507|11022|7671|12560|17275|
| Área (µm²) |98630|78301|98047|108150|169460|122808|268124|162259|236916|401330|
| Cableado (µm) |96816|74209|98597|117660|287073|156904|379853|214965|385286|769527|
| Pines con transición > 0,75 ns |0|0|0|0|380|20|98|5|86|236|
| Redes con capacitancia > límite |0|0|0|0|2|0|1|1|1|15|
| Redes con más de 10 destinos |6|1|4|5|25|9|20|4|212|60|
| Antenas |0|1|0|0|41|2|35|7|0|28|
| DRC Magic |0|0|0|0|0|0|0|0|0|0|
| DRC KLayout |0|2|0|1|2|1|4|0|0|0|
| LVS |0|0|0|0|0|0|0|0|0|0|
| Separación mínima entre ramas (µm) |0,00|0,00|0,00|0,00|79,92|21,62|29,57|0,00|20,70|10,12|

Peor caso: transistores lentos, 100 °C, 1,60 V y cableado máximo.

**Avisos que quedan en la v5.1:** 86 pines con transición lenta en el peor caso (el peor, 0,90 ns; ninguno en el nominal), la raíz del reloj con 0,34 pF contra un límite adoptado de 0,20, y 212 redes con más de 10 destinos contando los diodos de antena.

Los GDS que arman Magic y KLayout coinciden en las 41 capas comparadas (`pnr/local/xor_gds.py`).

**La v5.2 todavía no tiene layout cerrado.** En esta corrida quedan 28 antenas, 10,12 µm entre ramas (se piden 20) y 236 pines con transición lenta, el peor de 1,68 ns. Cuesta 69 % más de área y 2,00 veces el cable de la v5.1. Un segundo intento ya coloca las ramas a 33 µm y ocupa un 11 % menos, pero el ruteo no se completó.

## En LibreLane 3.0.19 (Colab)

| |v5.0|v5.1|v5.2|
|---|---|---|---|
| Setup, peor caso (ns) |1,45|1,89|-0,87|
| Setup, nominal (ns) |–|10,79|8,33|
| Hold (ns) |–|0,18|0,20|
| Celdas |11703|9318|16088|
| Área (µm²) |246067|242592|422400|
| Cableado (µm) |564084|334734|765864|
| Avisos de transición |3322|1446|1375|
| Avisos de capacitancia |18|10|0|
| DRC, LVS y antenas |0|0|0|

**La v5.2 no cierra a 50 MHz en LibreLane en el peor caso:** le faltan 0,87 ns. El camino lento es la orden de escritura, que cruza el chip desde las ramas hasta la memoria. El arreglo propuesto es guardarla en un registro antes de cruzar.
