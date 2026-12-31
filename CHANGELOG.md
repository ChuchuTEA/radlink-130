# Cambios

## v5.4 — 31 de diciembre de 2026
**Más tiempo para decidirse, y órdenes que se controlan solas.** Los pines y lo que se transmite son los mismos. Cambian los comandos, que llevan un bit de control, y `WHO_AM_I`, que da `0x54`: el programa de la v5.3.1 no sirve para esta. Es la última versión prevista.

| Cambio | Para qué |
|---|---|
| Dos registros seguidos en cada muestreador, y un ciclo más entre la memoria y quien la usa | Un registro que lee algo en movimiento tiene dos ciclos para decidirse. Con transistores lentos, 1,71 V y una parte ya perdida, el reloj puede ser de 50 MHz desde 0 °C (antes, 32) y de 31 a −40 °C (antes, 17). La hoja de datos promete 50 y 25 |
| El bit 7 de cada comando hace par la cantidad de unos | Con un bit cambiado, el chip no hace nada. Antes, una lectura podía volverse una escritura o una autoprueba |
| Un `TX_END_CRC` repetido no hace nada, y los bytes que llegan sin una trama abierta se descartan y se avisan | El programa manda dos veces la orden que cierra la trama, el único byte que no puede controlar |
| Un muestreador que contradice a los otros dos durante dos ciclos, sin que cambie ningún pin, cuenta como un golpe | Antes podía quedar quieto sin que nadie se enterara |
| `tx_busy` sale de un registro | Era el camino más justo del chip |
| El scrubber tarda 64 ciclos por vuelta, y no 48 | Es el precio del ciclo nuevo |

- **Costo:** 24 flip-flops más, 1106 en total, en una caja de 428 × 930 µm. Al transmitir consume 5,35 mW, contra 5,47 de la v5.3.1.
- **Layout:** cierra a 50 MHz con +5,04 ns de setup a 100 °C y +3,02 a −40 °C, con transistores lentos y 1,60 V; en la v5.3.1 eran +2,28 y +0,29. El hold queda en +0,32. DRC en dos programas, LVS y antenas, sin errores. Repetido en otra máquina da el mismo archivo.
- **Sin diodos de antena entre partes:** en la v5.3.1, 68 diodos cuelgan de un cable de una parte y están dentro de otra que lo escucha, 32 de ellos de rama en rama. Una partícula ahí toca dos partes a la vez. En la v5.4 no hay ninguno (`pnr/local/antennas.tcl`), y `lanecheck` los cuenta en cualquier layout. Como el arreglo no es el habitual, `pnr/antennas.py` controla la regla de antenas con otro programa, KLayout, sobre las máscaras. Encontró algo más: el PDK le da al diodo de antena el área de una compuerta que no tiene ([un error conocido](https://github.com/google/skywater-pdk/issues/311)), y por eso OpenROAD da por buenos algunos cables que no lo son. Pasó en cuatro de ocho layouts de prueba. En los publicados no hay ninguno.
- **LibreLane 3.1.1 y el PDK que esa versión fija (open_pdks 1.0.624).** Se instalan desde PyPI con todas sus herramientas. Las versiones anteriores siguen con la 3.0.19. Ese PDK permite 58 celdas chicas más, que las versiones anteriores no usaban. Quedaron afuera: mueven mal los cables largos y juntan más carga por micrón de cable.
- **`gen/two_cycles.py`,** una demostración nueva: si el registro que leyó algo en movimiento no se decide en todo un ciclo, solo el que viene después queda distinto. La v5.3.1, que se usa como control, no la pasa.
- **Código base 2.0:** los comandos con su control, la trama que se cierra dos veces y un SPI de hasta un catorceavo del reloj. Un bit cambiado en el SPI, o un pulso de más o de menos en su reloj, ya no pierde una trama sin aviso en ninguno de los 2176 lugares probados. En la v5.3.1 pasaba en 32.
- **Verificado:** 58 pruebas funcionales, 2212 golpes en los 1106 flip-flops, 400 fallas de reloj, 48 errores a propósito, la misma salida que la v5.3.1 en 23 124 símbolos al azar, y las demostraciones sobre el código y sobre el circuito ruteado.

### Errores nuestros, corregidos antes de publicarla
Los encontró un agente con el encargo de romper la v5.4. Perdiendo una sola parte no logró cambiar ningún símbolo.

- **Contaba golpes que no existieron.** Con la computadora en fase con el reloj del chip, la alarma de los muestreadores sumaba uno por transacción. Ahora pide dos ciclos seguidos sin que cambie ningún pin, y `formal/fv_odd_v54` demuestra que con los muestreadores sanos no salta nunca.
- **Las pruebas no notaban diez errores a propósito.** El peor: una trama cuyo primer byte no entra perdía su palabra de sincronismo. El circuito estaba bien. Hay siete pruebas nuevas, y los diez errores quedaron en la lista.
- **`gen/two_cycles.py` no miraba los pines de salida.** Ahora los mira, y pregunta también por las ramas perdidas.
- **`radlink_flush` podía decir que había salido todo antes de tiempo,** si llegaba cambiado el bit que dice que la memoria está vacía. También en la v5.3.1. Ahora lo pregunta dos veces.
- **Un CRC de 16 bits no es infalible.** Decíamos que el receptor nunca toma una trama equivocada. Eso pasó en todos los casos probados, pero un pulso de más en el reloj del SPI corre todos los bits que siguen, y uno de cada 65 536 de esos errores pasaría.

### Errores nuestros, en las versiones anteriores
- **El consumo al transmitir estaba entre un 6 y un 11 % bajo,** en todas las versiones. La cuenta repartía la actividad de la simulación también en el rato anterior a la grabación. En la v5.3.1 son 5,47 mW, y no 5,12. Los demás están corregidos en `pnr/resultados`.
- **La distancia entre partes no contaba los diodos de antena.** Los 22,1 µm de la v5.3.1 valen para las celdas, y no para esos 68 diodos.

## 25 de diciembre de 2026: los papeles de la v5.3.1, corregidos
Sin cambios en el circuito ni en el layout.

- **Los registros indecisos no son solo un problema del frío.** Con transistores lentos y 1,71 V, una columna de la memoria que se perdió y no se queda quieta tampoco deja tiempo suficiente a 25 °C y 50 MHz. La hoja de datos, el informe y el README dan ahora el reloj máximo para cada temperatura: de 17 MHz a −40 °C a 50 a 100 °C. Lo calcula `pnr/margins/margins.py`.
- **El ritmo de los bits está demostrado sin límite de ciclos** (`formal/fv_framer_v52.sby`, con el divisor de 0 a 3). Era una comprobación de 150 ciclos.
- **De dónde salen las quince celdas que no son de ninguna parte,** y cuáles mueven cada pin: está en el informe.
- **Se agrega a la hoja de datos** que el reset es sincrónico, qué pasa con un pulso en los pines que no llevan la trama, y que no se calculó el ruido de los pads.
- **Para la v5.4** se descarta la caja cuadrada: con los pads, el chip se achicaría un 4 %. Se agrega un bit de control en cada comando del SPI.

## 24 de diciembre de 2026: lo que hace falta para usarlo
Sin cambios en el circuito ni en el layout, que siguen en la v5.3.1.

- **Código base en C** (`firmware/`), con ejemplos para ESP32 y STM32. Está probado contra el circuito simulado, también con cada una de las 20 partes convertida en ruido. Los ejemplos se compilan, pero no se corrieron en una placa.
- **Hoja de datos en PDF** (`docs/Hoja_de_datos_RadLink-130.pdf`), con tiempos medidos sobre el layout y un encapsulado propuesto de 32 patas. Sale del mismo `docs/datasheet.md` que se lee en GitHub.
- **Informe más corto.** Describe la v5.3.1 en la mitad de las páginas. La historia de las versiones pasó entera a un anexo. Los dos se arman con `docs/src/armar.sh`.
- **Dos márgenes nuevos** en `pnr/margins/margins.py`: qué pasa si los vecinos del cable del reloj cambian en contra en pleno flanco, y cuánto baja la tensión en cada flanco.

### Errores nuestros, corregidos
- **El peor caso no era el peor.** El flujo mira nueve esquinas, y las lentas están todas a 100 °C. A 1,60 V, los transistores lentos son más lentos en frío. A −40 °C la v5.3.1 cierra a 50 MHz con 0,29 ns, y no con 2,28; la v5.3 no cierra, por 1,44. El camino más justo es el de `tx_busy`; entre registros quedan 1,48 ns. `pnr/margins/margins.py` mira ahora esa esquina.
- **Los registros indecisos no eran un problema resuelto.** Un registro que lee algo justo cuando cambia tarda en decidirse. Con transistores lentos y 1,60 V, su constante de tiempo es de 0,23 ns a 100 °C y de 4,8 a −40, y ahí un ciclo no alcanza: con una parte ya perdida, una trama puede salir mal. Dábamos una falla cada 5 años como peor caso, y eso vale solo a 100 °C (con la medición de ahora son 3). Con transistores típicos se cumple siempre. Es el punto más flojo de la v5.3.1.
- **Un flanco lento en el pin de reloj sí puede molestar.** Con 3 ns cumple los tiempos, pero el ruido de los vecinos convierte un flanco en dos. La hoja de datos pide 0,5 ns o menos.
- **Faltaba la caída de tensión de cada flanco.** Son unos 68 mV. Los 0,4 mV que informábamos son los de régimen.

### Anotado para la v5.4
- **Lo primero:** más registros en el camino de los pines y entre la memoria y la corrección del código, para que ninguno quede indeciso, tampoco en frío. Cada uno suma unos 18 ns de plazo.
- Un registro a la salida de `tx_busy`, que es el camino más justo.
- Que ignore un TX_END_CRC repetido, para poder mandarlo dos veces. Hoy es el único byte que el programa no puede comprobar.
- Que avise si un muestreador queda quieto: hoy esa parte se puede perder sin que nadie se entere.
- El cable del pin de reloj más ancho, más separado de sus vecinos y en las capas de arriba.
- La esquina de −40 °C y 1,60 V en el flujo, y una caja cuadrada.
- Tres entradas para leer los pines de la trama en los pads, si algún día los lleva. Cambian los pines del bloque.

## v5.3.1 — 24 de diciembre de 2026
**El mismo circuito, con otro layout.** No cambian el Verilog, los pines, los comandos ni `WHO_AM_I` (`0x53`). Las medidas están en `pnr/resultados/README.md`.

La v5.3 cerraba con 1854 pines de transición lenta en el peor caso, y 53 pasaban de los 1,5 ns que la biblioteca recomienda como máximo. El flujo acelera un cable largo con un amplificador a mitad de camino. Aquí, un paso propio lo devuelve a la zona de su parte, y el cable quedaba otra vez entero sin que nada lo volviera a mirar.

| Cambio en el layout | Para qué |
|---|---|
| 655 celdas cambiadas antes del último ruteo (`pnr/local/bigger_v531.txt`; la lista la hace `pnr/margins/bigger.py`): 620 por la misma en un tamaño mayor y 32 de demora por otra más fuerte | Mueven los cables lentos sin agregar celdas |
| Las otras 3: una primera celda más lenta en los árboles de los tres muestreadores | Su reloj llegaba antes que el de las ramas, y ahí estaban los caminos con menos hold |
| Se pidió el cable del pin de reloj en met3 o más arriba | En la v5.3 el reloj llega a unas partes 0,12 ns antes que a otras. Se cumplió a medias: quedó arriba el 45 %, y todavía no sabemos por qué. La diferencia bajó a 0,08 ns |
| El último ruteo reserva el 25 % del espacio, no el 30 | Da menos rodeos: 4 % menos de cable |

Las medidas son de las esquinas que mira el flujo, salvo la segunda fila, que se agregó después.

| |v5.3|v5.3.1|
|---|---|---|
| Setup a 50 MHz, peor caso / nominal (ns) | +1,63 / +8,96 | +2,28 / +9,24 |
| Setup a −40 °C y 1,60 V (ns) | −1,44 | +0,29 |
| Hold, peor caso (ns) | +0,18 | +0,23 |
| Pines con transición lenta, peor caso / nominal | 1854 / 114 | 146 / 0 |
| Pines de más de 1,5 ns | 53 | 0 |
| Redes sobre el límite de capacitancia | 18 | 2 |
| Setup con todos los cables vecinos en contra, peor caso (ns) | −1,84 | +0,14 |
| Consumo al transmitir (mW), corregido en la v5.4 | 5,48 | 5,47 |
| DRC / LVS / antenas | 0 / 0 / 0 | 0 / 0 / 0 |

**El margen de hold de la v5.3 era en parte suerte:** con otro camino para el cable del reloj y las mismas celdas, sus 0,18 ns quedan en 0,12. Las once variantes que se corrieron están en `pnr/resultados/v5.3.1_variantes.json`. En una, ese cable quedó casi todo arriba y la diferencia entre las partes fue de 0,02 ns: queda para el próximo layout.

Sobre las compuertas nuevas se volvió a demostrar que cualquiera de las 20 partes se puede perder con su reloj, también con pines que cada parte lee a su manera, y se repitió la campaña de fallas. Da lo mismo que en la v5.3, como tenía que ser: la lógica es la misma.

### La herramienta
- **De qué partes vale aunque nada se decida.** `lanecheck` suponía que un registro sano que lee algo en movimiento se decide antes del flanco siguiente. Ahora dice dónde no hace falta: la demostración se repite con esos registros en movimiento para siempre, también desde el encendido. En el watchdog vale para las seis partes. En el RadLink, para las ramas, los muestreadores y una columna de la memoria; en las otras trece hace falta.
- **`--may-differ`:** los registros de las partes sanas que pueden cambiar cuando se pierde otra. Si cambia uno más, lo dice. En el RadLink son los que leen la parte perdida, los que cuentan golpes y reparaciones, con sus avisos, y el que contesta por SPI. La cuenta de tramas dañadas, el CRC y los demás avisos no cambian nunca. De la alarma misma (`seu_detected`, y `seu` en el watchdog) no se demuestra nada.
- **Celdas que se pueden desconectar** (salida de tres estados). Con un Yosys viejo, `lanecheck` las tomaba por amplificadores comunes y podía aprobar un circuito malo. Ahora las rechaza siempre. Los dos chips no tienen ninguna.
- **`gen/routed.py`** repite la demostración sobre los dos circuitos ruteados, sin el PDK.
- **`gen/noise_v53.py`:** las 20 partes del RadLink convertidas en ruido, una por vez, en Icarus Verilog y con los modelos de SkyWater. De `lanecheck` usa solo la idea de que el nombre dice de qué parte es cada celda. En 399 000 miradas a los pines por parte, ninguna diferencia, y por SPI salieron mal solo las respuestas que muestran golpes o reparaciones (`0x03`, `0x04` y `0x0B`). Con dos ramas a la vez, los pines de la trama difieren en el 96 % de las miradas; con dos columnas, en el 5 %.
- La fuerza bruta (`tools/tests/fuzz`) comprueba también lo primero, desde el encendido, y encuentra los quince errores puestos a propósito. En 300 000 circuitos nuevos con la versión de ahora, ninguna aprobación equivocada.

### Errores nuestros, corregidos
Un agente de IA leyó el informe con el encargo de encontrarle errores, y después leyó las correcciones. Se comprobaron uno por uno:
- **Consumo.** La simulación cortaba las tramas, y la salida estaba ocupada el 10 % del tiempo. Con tramas enteras y sin huecos son 5,13 mW en la v5.3, y no 4,95. En la v5.4 se corrigió otra vez: son 5,48.
- **Superficie.** El chip de la v5.3 es un 6 % más chico que el de la v5.2 porque la caja se eligió así. No es una ventaja de la arquitectura.
- **Metaestabilidad.** La constante de tiempo del flip-flop en la esquina lenta es de 230 ps, y no de 139: faltaban las capacitancias del cableado de la celda. Y faltaba un caso, el de una columna de la memoria perdida: los registros que la leen tienen 7,2 ns para decidirse (6,4 en la v5.3), y no 13. Para un golpe aislado no cuenta. Una columna rota que cambiara en todos los ciclos daría una falla cada 5 años en esa esquina.
- **Tablas de la biblioteca.** Llegan a 5 ns en la esquina lenta y a 1,5 en las otras. Se revisaron todas y ninguna red se sale.
- **Menores.** Las redes lentas de la v5.3 son 354 y no 343; el cable del pin de reloj mide 2,2 mm y no 3; a las celdas de las versiones 1 a 5.2 les faltaban los últimos diodos; `gen/fault_campaign.py` sin argumentos hacía menos golpes que los publicados.

## v5.3 — 24 de diciembre de 2026
**Con layout cerrado** (medidas en `pnr/resultados/README.md`).

El reloj era el punto débil más grande que quedaba: un solo árbol para todo el chip, con amplificadores que alimentaban a varias ramas a la vez. En la v5.3 el chip se divide en 20 partes que pueden fallar solas, y cada una tiene su propio árbol, desde el pin.

| Cambio | Para qué |
|---|---|
| Un árbol de reloj por parte: 3 ramas, 3 muestreadores y 14 columnas de memoria | Un flanco equivocado en un amplificador del reloj toca una sola parte |
| Los pines los leen tres muestreadores, y los votan las ramas | Corrige la falla de la v5.2 que se explica abajo |
| La palabra que sale de la memoria se guarda como viene y se corrige después, dentro de cada rama | Una columna que se mueve a mitad de ciclo no puede dejar un valor distinto en cada rama |
| Cada rama guarda los avisos antes de contarlos | Ninguna cuenta queda a merced de una señal que se mueve. El contador de golpes cambia dos ciclos más tarde |
| Los pines de la trama no llevan ningún amplificador después del último voto | El chip lee el pin mismo. En la v5.2 leía antes del amplificador y no veía los pulsos de ahí |

**Falla de la v5.2.** Cada rama leía los pines por su cuenta. Si un pin cambiaba justo en el flanco y una rama estaba perdida, las otras dos podían leer distinto y quedar en desacuerdo para siempre. La demostración suponía que todas leen lo mismo. Con las tres ramas sanas no pasa nada: el voto lo resuelve.

**Error nuestro en la v5.2.** Decíamos que el chip avisaba de todos los pulsos que alteran una trama. Avisa de 455 de 1182. La campaña cargaba la trama mientras la transmitía, la salida se cortaba y el aviso quedaba en alto también en el chip sano. Ahora comprueba primero que el chip sano no avise, y se repitió para las tres versiones.

**Para quien lo usa:** mismos pines, mismos comandos y la misma salida, ciclo por ciclo (304 979 comparados). Los errores en la memoria se avisan hasta 48 ciclos más tarde. El pin de reloj necesita una fuente fuerte: alimenta 20 árboles, 0,45 pF. `0x06` responde `0x53`. La hoja de datos corrige siete detalles; el que más importa es que `spi_cs_n` tiene que quedar en alto 3 ciclos, no 2.

**Demostrado sin límite de ciclos, con las autopruebas apagadas:** con una rama o un muestreador reemplazado por basura, distinta para cada lector, y con pines que cambian en cualquier momento, el chip transmite lo mismo que uno sano. Y sobre el circuito ruteado, cualquiera de las 20 partes, con su reloj, desde el encendido.

**Layout** (LibreLane 3.0.19, en una máquina limpia de GitHub):

| |v5.2|v5.3|
|---|---|---|
| Setup a 50 MHz, peor caso | +1,28 ns | +1,63 ns |
| DRC, LVS, antenas | 0 | 0 |
| Área | 421 509 µm² | 398 040 µm² |
| Cable | 910 mm | 900 mm |
| Celdas del árbol de reloj, y cuántas no son de ninguna parte | 138, 61 | 156, ninguna |
| Pines con transición lenta en el peor caso | 806 | 1854 |

**Fallas simuladas sobre el circuito ruteado:** 312 000 flancos de reloj equivocados no alteraron ninguna trama (en la v5.2, 1348 de 328 000). De 1 785 400 pulsos en las compuertas, 245 alteran una, y el chip avisa de los 245. Solo tres compuertas pueden hacerlo: el último voto de cada pin de la trama. En la v5.2 eran 14.

### La herramienta
`lanecheck` tenía tres límites: fallas de un valor por ciclo, el reloj afuera y solo ramas.
- **La parte perdida se mueve:** cualquier valor, en cualquier momento, con su árbol de reloj. Lógica de tres valores (Eichelberger, 1965).
- **Partes** (`--part`): muestreadores, columnas de memoria con código corrector.
- **Encuentra solo** las relaciones entre registros que siempre valen, también las del código corrector.
- **Avisa si las copias se unieron** y solo quedaron los nombres.
- **Dice si vale desde el encendido:** con la parte ya muerta, las demás salen del reset como las de un chip sano. También dice si algún pin puede parpadear mientras un registro se decide.
- Un tercer agente de IA, con el encargo de engañarla, encontró doce maneras, todas alrededor de la demostración. Están corregidas. Las pruebas son ahora 6 circuitos, 54 trampas y 14 sanos.
- **`tools/tests/fuzz`:** la herramienta contra fuerza bruta. Un programa en C++ que no comparte código con ella prueba todos los estados, todas las entradas y todos los valores de la parte perdida. Encontró dos errores verdaderos de la herramienta, ya corregidos: no contaba con entradas que se mueven entre dos flancos, durante el reset, y llegan a un flip-flop con set o reset asíncrono; y con `--assume` podía dar por sano, desde el encendido, un estado que ningún chip sano alcanza. Las demostraciones de los dos chips se repitieron y dieron lo mismo. Después, en 300 000 circuitos nuevos, no aprobó nada por error. Con trece errores puestos a propósito, los encuentra a los trece.
- **Set y reset a la vez:** ese programa mostró que Yosys 0.38 lee al revés los flip-flops en los que gana el set. Ahora la herramienta lo detecta y se niega a trabajar con esa versión.

### Lo demás
- **`examples/published`:** cinco chips triplicados que publicaron otras personas y que perdieron copias en la síntesis, y dos que las conservan, con un programa que lo repite.
- **`examples/voters`:** dos votadores simulados con los transistores de SKY130. Uno, publicado y de uso común, deja pasar a la rama perdida si se mueve justo antes del flanco.
- **Watchdog:** la misma arquitectura, con seis partes y seis árboles. Un programa que no usa la herramienta (`notebook/second_opinion.py`) hizo fallar sus 1031 celdas, también las del reloj, y hacen daño las seis que `lanecheck` había listado. Después convirtió cada parte en ruido desde el encendido, y ningún pin difirió de los de un chip sano.
- **`pnr/parts_flow.py`:** el flujo por partes para LibreLane, con una caja y un árbol por parte. Los dos layouts que se publican salen de ahí, en una máquina limpia de GitHub (acción `layout`). Al repetirlos salen iguales, byte por byte, también en otras máquinas y en Colab. Para eso, el programa que ubica las celdas se compila siempre para el mismo procesador (`-march=x86-64-v3`): antes, el layout cambiaba con el compilador.
- **`fab/`:** proyecto de banco para Tiny Tapeout, con interruptores que rompen una rama o le paran el reloj. Su herramienta pública cierra el layout en el proceso de IHP y pasa sus controles (`.github/workflows/tt.yml`). No se encargó nada.
- Cuaderno del concurso e informe rehechos. El cuaderno usa una copia fija del repositorio, la rama `lanecheck-2.0`.


### Después de una lectura crítica del informe (24 de diciembre)
Gemini leyó el informe y cada observación se comprobó con los datos del chip.
- **`gen/pins_apart.py`:** la demostración sobre las compuertas ya no supone que todas las partes leen igual los pines. Era la suposición que escondía la falla de la v5.2, y en las compuertas seguía en pie. Pasan las 20 partes de la v5.3 y las 6 del watchdog, también desde el encendido; la v5.2 falla en sus tres ramas, como tiene que ser.
- **`pnr/margins`:** lo que el informe de tiempos no dice, medido sobre el layout. Cables vecinos moviéndose en contra, deriva entre los árboles de reloj, consumo con actividad real, ruido en el cable del pin de reloj y metaestabilidad de los pines.
- **`fab/`:** en el layout de IHP, el flujo habitual había puesto un tronco de reloj común a todas las partes. Ahora recibe un reloj por parte (`fab/tt/src/clocks.sdc`) y no comparte ninguna de sus 100 celdas de reloj. Pasa los mismos controles y la prueba sobre las compuertas.
- **Error nuestro corregido:** decíamos que la biblioteca está medida hasta 1,5 ns y que 53 pines quedaban afuera. En la esquina lenta está medida hasta 5; 1,5 es el máximo que recomienda. Ningún retardo sale de una extrapolación.
- **Otro:** "separar los relojes no costó superficie" era engañoso. La lógica creció un 8 % en celdas. Entró en una caja más chica porque el flujo agregó menos amplificadores, y por eso hay más pines lentos.
- **Informe:** el resultado físico pasó a su lugar, cada columna de la tabla de fallas es un solo circuito, los costos son los de la v5.3 y las pruebas hechas por agentes de IA ya no se llaman "revisión independiente". Dice además qué no puede responder la herramienta: chips con memorias que el reset no carga, o con bloques cerrados.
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

La v5.2 se comparó con la v5.1 durante 26 millones de ciclos con estímulo al azar, sin diferencias fuera del ciclo de atraso. (Antes decía 41 millones: el banco leía la semilla y no la usaba, así que repetía la misma secuencia. Está corregido.) Otro agente de IA, con el encargo de romperla, encontró esto, y ya está corregido:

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
- **Campaña de fallas nueva** (`gen/fault_campaign.py`): 512 chips a la vez, en C. En la v5.2, 1 621 600 pulsos sobre las 8108 compuertas: 1204 (0,07 %) alteran una trama y solo 13 compuertas pueden hacerlo. En la v5.1, 0,57 %. (Decía que el chip avisa de todos. No es así: ver la v5.3.) Los datos completos están en `pnr/resultados/faults/`. Reemplaza a la campaña de un pulso por compuerta, y da las mismas cinco compuertas con los mismos momentos.
- **El árbol de reloj, medido por primera vez:** 1816 de 328 000 flancos de más o de menos alteran una trama (0,55 %; en la v5.1, 0,18 %). Es el punto débil más grande que todavía se puede sacar. 12 de los 164 amplificadores alimentan más de una rama y, en la memoria, uno solo puede alimentar varios bits de la misma palabra.
- **`lanecheck`, motor nuevo:** un segundo por rama en el RadLink, antes 70, con el mismo resultado. Acepta los dos flancos de un reloj, distingue “roto” (visto desde el reset) de “no demostrado” y cuenta los amplificadores de reloj que alimentan más de una rama. Otra revisión, hecha por un agente de IA que no la había escrito, encontró nueve formas de que aprobara un circuito malo, entre ellas una rama cuyo amplificador de reloj alimenta a las otras. Están corregidas y quedaron como pruebas. Ninguna cambia los resultados de los dos chips.
- **Layout de la v5.2 en LibreLane, guardado:** +1,28 ns en el peor caso, DRC, LVS y antenas en 0. La pérdida de una rama se demostró también sobre ese circuito, con las ramas a 29,9 µm o más contando los amplificadores.
- **`examples/riscv`**: la herramienta sobre un RISC-V triplicado de otro autor. Encontró una salida que viene de un solo núcleo, sin voto, y que nada trae de vuelta a un núcleo que falla, porque los núcleos no leen las instrucciones del control de recuperación. También mostró un límite de la herramienta: lo que no puede demostrar no siempre está mal.

## Herramientas y familia — 19 dic 2026
- **`tools/lanecheck.py`**: demuestra sobre el circuito de compuertas, ya ruteado, que se puede perder una rama entera. Antes esa demostración solo existía para el código. Otro agente de IA encontró 15 formas de que aprobara un circuito malo; están corregidas y quedaron como pruebas (`tools/tests/traps`).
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

Otro agente de IA encontró cinco defectos más en el primer borrador, corregidos antes del ruteo:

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
