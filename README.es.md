# RadLink-130

Chips tolerantes a fallas para satélites pequeños, desde el Verilog hasta el GDS en el proceso abierto SKY130, y una herramienta que demuestra sobre las compuertas finales que cualquiera de sus partes se puede perder, reloj incluido.

[English](README.md) · [Cuaderno del concurso](notebook/lanecheck.ipynb) · [Hoja de datos](docs/datasheet.md) ([PDF](docs/Hoja_de_datos_RadLink-130.pdf)) · [Código base en C](firmware/README.md) · [Informe técnico](docs/Informe_RadLink-130.pdf) · [Historia de las versiones](docs/Anexo_historia_de_las_versiones.pdf) · [Cambios](CHANGELOG.md)

![Layout del RadLink-130 v5.3.1](docs/layouts/v5.3.1.png)

| | Qué es | Estado |
|---|---|---|
| [RadLink-130 v5.3.1](docs/datasheet.md) | Transmisor de telemetría: entra SPI, salen símbolos CCSDS | Con layout, 0 DRC / 0 LVS |
| [Código base](firmware/README.md) | Código en C99 para usar el transmisor desde cualquier microcontrolador, con ejemplos para ESP32 y STM32 | Probado contra el chip simulado |
| [Watchdog](watchdog/README.md) | Reinicia una computadora que dejó de responder | Con layout, 0 DRC / 0 LVS |
| [lanecheck](tools/README.md) | Demuestra sobre el circuito de compuertas que se puede perder una parte entera del chip | Sirve para circuitos de celdas estándar con un solo reloj |

No está fabricado ni ensayado bajo radiación.

## ¿Alcanza con verificar el código?

Un chip triplicado guarda tres copias de su lógica y vota. Sacar lo repetido es justamente el trabajo del sintetizador, así que las copias pueden no llegar al final. Revisamos 13 chips abiertos que sus autores habían triplicado y publicado. En seis, la síntesis había unido copias, y cuatro de esos seis fueron a una corrida de fabricación. Estos cinco [publicaron sus compuertas](examples/published/README.md):

| Chip publicado | Copias que quedan en las compuertas | Un bit mal, en el Verilog | El mismo bit, en las compuertas |
|---|---|---|---|
| ALU con voto y SECDED | 1 de 3 ALU | 0 + 42 = 42, y avisa | 0 + 42 = 43, sin aviso |
| Detector de fallas mecánicas | 127 de 381 flip-flops | nada | se reinicia el chip entero |
| Votador SPI | 8 de 24 flip-flops | se corrige | queda mal hasta que alguien lo reinicie |
| Seguidor solar | 32 de 96 flip-flops | ángulo correcto, y avisa | otro ángulo, con CRC válido |
| Controlador espacial | 1099 de 1101. El que lee el pin serie quedó solo | nada | las tres copias pierden la orden |

Dos de los cinco marcan las copias con `(* keep *)`. En Yosys eso conserva el nombre de un registro, no su flip-flop.

`lanecheck` hace una pregunta sobre las compuertas que salen del ruteo: si una parte entera del chip entrega cualquier cosa, en cualquier momento, desde el encendido y para siempre, ¿pueden los pines diferir de los de un chip sano? Una parte es una rama, o cualquier otra pieza que tenga que poder fallar sola, con su árbol de reloj. La respuesta es una demostración, sin límite de ciclos.

```bash
python tools/lanecheck.py chip.nl.v --liberty celdas.lib --top chip --lane 'u_lane_([abc])' --reset rst_n=0 --attack
```

| Después del ruteo | Celdas | Partes que se pueden perder | Celdas de reloj de ninguna parte | Celdas más cercanas de dos partes |
|---|---:|---|---:|---:|
| Watchdog | 1031 | cualquiera de 6 | 0 de 42 | 22,0 µm |
| RadLink-130 v5.3.1 | 10 165 | cualquiera de 20 | 0 de 156 | 22,1 µm |

Celdas: sin rellenos, tomas, diodos ni las cargas que el flujo le cuelga al reloj (12 y 50).

Lo que queda afuera está listado con nombre: el voto final de cada salida y los amplificadores de los pines. Los pines que avisan de un desacuerdo tienen que cambiar, y por eso quedan fuera de la afirmación. En las partes sanas, los únicos registros que pueden cambiar son los que leen la parte perdida, los que cuentan golpes y reparaciones, y los que muestran esas cuentas. La cuenta de tramas dañadas, el CRC y los demás avisos no cambian nunca.

La respuesta se comprobó sin la herramienta, en Icarus Verilog y con los modelos de las celdas que publica SkyWater. En el watchdog, [un programa](notebook/second_opinion.py) hizo fallar cada una de las 1031 celdas, también las del reloj: hacen daño seis, las mismas seis que `lanecheck` había listado. En los dos chips se convirtió cada parte en ruido desde el encendido, y ningún pin de los afirmados difirió: en el [RadLink-130](gen/noise_v53.py), 399 000 miradas a los pines por cada una de sus 20 partes, mientras recibía y enviaba tramas. Con dos ramas perdidas a la vez difieren casi siempre.

La herramienta también nos encontró un problema a nosotros. En el primer layout que hizo el flujo público de Tiny Tapeout con este mismo watchdog, 8 amplificadores de reloj alimentaban varias partes. Ahora ese flujo recibe un reloj por parte, y no queda ninguno ([fab](fab/README.md)).

## RadLink-130

El host escribe bytes por SPI. El chip arma la trama y entrega pares de símbolos para un modulador externo:

`SPI → FIFO (ECC) → ASM 1ACFFC1D + CRC-16 → aleatorizador → codificador convolucional K=7, tasa 1/2`

Tiene 20 partes, y cada una cuelga del pin de reloj con su propio árbol: tres ramas, cada una un transmisor completo que vota los registros de las tres; tres muestreadores que leen los pines para ellas; y las 14 columnas de la memoria. Cada columna guarda un bit de todas las palabras, así que perderla cuesta un bit por palabra, y el código lo repara.

| Control (v5.3.1) | Resultado |
|---|---|
| Funcional | 45/45; 304 979 ciclos comparados con la v5.2 sin diferencias |
| Fallas en el código | 2164 golpes sobre los 1082 flip-flops y 400 fallas de reloj en las 20 partes: 0 símbolos errados, 0 sin reparar, 0 mal contadas |
| Golpes en el circuito ruteado | 1 082 000 golpes sobre los 1082 flip-flops: ninguna trama alterada |
| Pulsos en el circuito ruteado | 1 785 400 pulsos sobre 8927 compuertas: 245 (0,01 %) alteran una trama, y el chip avisa de todos. Solo 3 compuertas pueden hacerlo: el último voto de cada uno de los tres pines. En la v5.2, hecha en el mismo flujo, eran 12, y avisaba de 274 de 567 |
| Árbol de reloj, circuito ruteado | 312 000 flancos de más o de menos en 156 amplificadores del reloj: ninguna trama alterada. En la v5.2, hecha en el mismo flujo: 0,38 % |
| Formal, sin límite de ciclos | Cualquier rama o muestreador perdido, aunque le diga una cosa distinta a cada lector y los pines cambien en el flanco; cualquier columna de la memoria perdida; reparación en un ciclo; cadena de transmisión. En el circuito ruteado, cualquiera de las 20 partes con su reloj y desde el encendido, [aunque cada parte lea los pines a su manera](gen/pins_apart.py) |
| Calidad de las pruebas | 26 errores a propósito, 26 detectados |
| Setup a 50 MHz | +9,24 ns en condiciones nominales y +2,28 ns en la peor esquina del flujo (transistores lentos, 100 °C, 1,60 V). A −40 °C y 1,60 V, que el flujo no mira, +0,29 ns |
| DRC / LVS / antenas | 0 / 0 / 0 |

Lo que cuesta cada versión y los avisos que quedan están en [pnr/resultados](pnr/resultados/README.md).

Desde un programa, una trama entera es una llamada. El [código base](firmware/README.md) compara el CRC del chip con el suyo antes de cerrar cada trama, y avisa si alguna salió mal:

```c
radlink_init(&radio, &hal, 1000000);             /* 1 Mbit/s de datos */
radlink_send(&radio, trama, sizeof trama);
```

La [hoja de datos](docs/datasheet.md) tiene los pines, los comandos, los tiempos y un encapsulado propuesto de 32 patas.

## Cómo correrlo

Con [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) y Python 3.10 o posterior:

```bash
python tools/tests/test_lanecheck.py        # la herramienta: 6 circuitos, 55 trampas y 18 casos sanos
python tools/tests/fuzz/fuzz.py 0 1000      # la herramienta contra fuerza bruta, en circuitos al azar
python examples/published/published.py      # los cinco chips de la tabla
python watchdog/run_wdt.py --mutants        # el watchdog: pruebas, demostraciones y 14 errores a propósito
python sim/run_v53.py                       # RadLink-130; también con --gates y --mutants
python gen/run_formal.py --only v53
python gen/routed.py radlink                # su circuito ruteado, con cada una de las 20 partes perdida
python gen/pins_apart.py radlink            # lo mismo, con pines que cada parte lee a su manera
python firmware/test/run.py                 # el código base en C contra el chip simulado
```

El cuaderno corre solo en Colab, desde el Verilog hasta el layout del watchdog, en unos 30 minutos, con una copia fija de este repositorio, la rama `lanecheck-2.0`. Los layouts salen de LibreLane 3.0.19: `python pnr/run_v531.py` y `python watchdog/pnr/run_wdt.py`, o la acción `layout` de este repositorio, en una máquina limpia. Al repetirlos sale el mismo layout, byte por byte: el de la v5.3, tres veces; el de la v5.3.1, dos, y el del watchdog, en tres versiones de Ubuntu, con Intel y AMD, y en Colab.

## Carpetas

| Carpeta | Contenido |
|---|---|
| `tools/`, `examples/` | lanecheck y sus pruebas; lanecheck sobre chips de otros autores |
| `watchdog/` | Código, pruebas, demostraciones y layout del watchdog |
| `rtl/`, `sim/`, `formal/`, `gen/` | RadLink-130. `_v53` es el Verilog vigente, con los bloques de `_v52` que no cambiaron. La v5.3.1 es otro layout del mismo |
| `firmware/` | El código base en C, sus ejemplos y sus pruebas |
| `pnr/` | Colocación y ruteo por partes: una caja y un árbol de reloj para cada una, medidas |
| `fab/` | Solo como dato: lo que haría falta para tener el watchdog en una mesa. No está previsto |
| `notebook/`, `docs/` | Cuaderno del concurso; hoja de datos, informe e historia de las versiones, con sus fuentes en `docs/src` |

## Límites

- Todas las partes comparten todavía el pin de reloj y su cable, la alimentación y el voto final de cada pin de salida, con su amplificador en los cuatro pines que no llevan la trama.
- El pin de reloj alimenta de forma directa los 20 árboles, y son 0,44 pF. Necesita una fuente fuerte, como una `clkbuf_16`, y un flanco de 0,5 ns o menos. Con una débil, como una `inv_2`, `tx_busy` sale tarde con transistores lentos y 1,60 V y, si todos los vecinos de ese cable cambiaran en contra a la vez, un flanco podría volverse dos.
- Las autopruebas (comandos SPI `0x0C` y `0x0D`) gastan la protección a propósito, y las demostraciones las dejan afuera. No usarlas en medio de una trama.
- Dos partes golpeadas en el mismo momento pueden vencer a cualquier voto por mayoría.
- Las demostraciones suponen que las partes sanas cumplen sus tiempos. En dos casos suponen también que un registro que lee una señal en movimiento se decide antes del flanco siguiente: un pin que cambia justo en el flanco y una columna de la memoria perdida. Con transistores típicos se cumple siempre. Con transistores lentos, a 1,60 V y 100 °C, lo primero falla una vez cada 10^20 segundos y lo segundo, con una columna que se mueve en todos los ciclos, una vez cada 3 años. **En frío no se cumple:** los transistores lentos a −40 °C, con 1,76 V o menos, tardan demasiado en decidirse, y con una parte ya perdida una trama puede salir mal. Es el punto más flojo de esta versión. Se resuelve con más registros en esos dos caminos, y es lo primero para la próxima ([márgenes](pnr/resultados/README.md#márgenes)).
- Es un bloque sin pads. El chip lee sus propios pines, así que no ve un pulso en un pad de salida. Para verlo necesitaría tres entradas más.
- El layout cumple sus tiempos y pasa DRC y LVS, pero en la peor esquina del flujo quedan 146 pines con transición lenta, ninguno por encima de los 1,5 ns que la biblioteca recomienda como máximo. A −40 °C y 1,60 V lo pasan 20, y el peor tarda 1,62. En esa esquina queda poco margen: con más del 7 % de los vecinos de cada cable en contra a la vez, `tx_busy` llega tarde, y con más del 23 %, también otros caminos.
- No se estudiaron latch-up ni dosis total. El layout no tiene anillos de guarda, solo las tomas de pozo habituales.
- El chip cuenta los golpes de una parte perdida, salvo que sea un muestreador y se quede quieto: entonces nadie se entera.
- El chip no confirma la orden que cierra una trama. Si un bit de esa orden cambia en el SPI, la trama sale sin CRC y el receptor la descarta.
- Triplicar es caro: el watchdog ocupa 5 veces el área de celdas de una sola rama.

## Créditos

Diseño de Tomás Ezequiel Arancibia, Universidad Nacional de San Luis y [Andes Industrias](https://github.com/ChuchuTEA), San Luis, Argentina. Asistentes de IA (Gemini en v1 a v5.0; Claude en la revisión, las v5.1 a v5.3.1, el watchdog y lanecheck) ayudaron a escribir y revisar el código. Licencia Apache-2.0. Los chips de `examples/published` son de sus autores, y cada carpeta tiene su licencia.
