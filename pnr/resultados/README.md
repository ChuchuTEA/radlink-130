# Resultados físicos

Todas las versiones en el mismo flujo (OpenLane 2.0.0b17, OpenROAD de febrero de 2024), a 50 MHz. Los JSON tienen los valores completos.

No son comparables con los de LibreLane que figuran en los informes anteriores: cambian el ruteador, el colocador y las celdas permitidas. La comparación entre los dos flujos está en el informe.

| |v1|v2.1|v3|v4|v4.1|v4.1b|v5.0|v5.1 sin separar|v5.1|
|---|---|---|---|---|---|---|---|---|---|
| Setup, peor caso (ns) |4,22|4,64|6,49|5,77|1,86|5,02|4,41|7,92|5,09|
| Setup, nominal (ns) |10,23|10,25|12,56|12,26|10,87|12,25|10,47|12,03|11,09|
| Hold (ns) |0,11|0,11|0,11|0,11|0,11|0,11|0,14|0,13|0,14|
| Celdas (con las de apoyo) |4868|3943|4892|5362|6068|5507|11022|7671|12560|
| Área (µm²) |98630|78301|98047|108150|169460|122808|268124|162259|236916|
| Cableado (µm) |96816|74209|98597|117660|287073|156904|379853|214965|385286|
| Pines con transición > 0,75 ns |0|0|0|0|380|20|98|5|86|
| Redes con capacitancia > límite |0|0|0|0|2|0|1|1|1|
| Redes con más de 10 destinos |6|1|4|5|25|9|20|4|212|
| Antenas |0|1|0|0|41|2|35|7|0|
| DRC Magic |0|0|0|0|0|0|0|0|0|
| DRC KLayout |0|2|0|1|2|1|4|0|0|
| LVS |0|0|0|0|0|0|0|0|0|
| Separación mínima entre ramas (µm) |0,00|0,00|0,00|0,00|79,92|21,62|29,57|0,00|20,70|

Peor caso: transistores lentos, 100 °C, 1,60 V y cableado máximo.

**Avisos que quedan en la v5.1:** 86 pines con transición lenta en el peor caso (el peor, 0,90 ns; ninguno en el nominal), la raíz del reloj con 0,34 pF contra un límite adoptado de 0,20, y 212 redes con más de 10 destinos contando los diodos de antena.

Los GDS que arman Magic y KLayout coinciden en las 41 capas comparadas (`pnr/local/xor_gds.py`).
