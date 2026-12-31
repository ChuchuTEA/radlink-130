# RadLink-130

Chips tolerantes a fallas para satélites pequeños, desde el Verilog hasta el GDS en el proceso abierto SKY130, y una herramienta que demuestra sobre las compuertas finales que cualquiera de sus partes se puede perder, reloj incluido.

[English](README.md) · [Cuaderno del concurso](notebook/lanecheck.ipynb) · [Hoja de datos](docs/datasheet.md) ([PDF](docs/Hoja_de_datos_RadLink-130.pdf)) · [Código base en C](firmware/README.md) · [Informe técnico](docs/Informe_RadLink-130.pdf) · [Historia de las versiones](docs/Anexo_historia_de_las_versiones.pdf) · [Cambios](CHANGELOG.md)

![Layout del RadLink-130 v5.4](docs/layouts/v5.4.png)

| | Qué es | Estado |
|---|---|---|
| [RadLink-130 v5.4](docs/datasheet.md) | Transmisor de telemetría: entra SPI, salen símbolos CCSDS | Con layout, 0 DRC / 0 LVS |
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
| RadLink-130 v5.4 | 10 365 | cualquiera de 20 | 0 de 173 | 24,5 µm |

Celdas: sin rellenos, tomas, diodos ni las compuertas que no manejan nada: las cargas que el flujo le cuelga al reloj y las que agregan área contra las antenas (12 y 74).

Lo que queda afuera está listado con nombre: el voto final de cada salida y los amplificadores de los pines. Los pines que avisan de un desacuerdo tienen que cambiar, y por eso quedan fuera de la afirmación. En las partes sanas, los únicos registros que pueden cambiar son los que leen la parte perdida, los que cuentan golpes y reparaciones, y los que muestran esas cuentas. La cuenta de tramas dañadas, el CRC y los demás avisos no cambian nunca.

La respuesta se comprobó sin la herramienta, en Icarus Verilog y con los modelos de las celdas que publica SkyWater. En el watchdog, [un programa](notebook/second_opinion.py) hizo fallar cada una de las 1031 celdas, también las del reloj: hacen daño seis, las mismas seis que `lanecheck` había listado. En los dos chips se convirtió cada parte en ruido desde el encendido, y ningún pin de los afirmados difirió: en el [RadLink-130](gen/noise.py), 399 000 miradas a los pines por cada una de sus 20 partes, mientras recibía y enviaba tramas. Con dos ramas perdidas a la vez difieren casi siempre.

La herramienta también nos encontró un problema a nosotros. En el primer layout que hizo el flujo público de Tiny Tapeout con este mismo watchdog, 8 amplificadores de reloj alimentaban varias partes. Ahora ese flujo recibe un reloj por parte, y no queda ninguno ([fab](fab/README.md)).

## RadLink-130

El host escribe bytes por SPI. El chip arma la trama y entrega pares de símbolos para un modulador externo:

`SPI → FIFO (ECC) → ASM 1ACFFC1D + CRC-16 → aleatorizador → codificador convolucional K=7, tasa 1/2`

Tiene 20 partes, y cada una cuelga del pin de reloj con su propio árbol: tres ramas, cada una un transmisor completo que vota los registros de las tres; tres muestreadores que leen los pines para ellas; y las 14 columnas de la memoria. Cada columna guarda un bit de todas las palabras, así que perderla cuesta un bit por palabra, y el código lo repara.

| Control (v5.4) | Resultado |
|---|---|
| Funcional | 58/58; 23 124 símbolos y 353 respuestas comparados con la v5.3.1 en programas al azar, sin diferencias |
| Fallas en el código | 2212 golpes sobre los 1106 flip-flops y 400 fallas de reloj en las 20 partes: 0 símbolos errados, 0 sin reparar, 0 mal contadas |
| Golpes en el circuito ruteado | 1 106 000 golpes sobre los 1106 flip-flops: ninguna trama alterada |
| Pulsos en el circuito ruteado | 1 817 200 pulsos sobre 9086 compuertas: 240 (0,01 %) alteran una trama, y el chip avisa de todos. Solo 3 compuertas pueden hacerlo: el último voto de cada uno de los tres pines. En la v5.2, hecha en el mismo flujo, eran 12, y avisaba de 274 de 567 |
| Árbol de reloj, circuito ruteado | 346 000 flancos de más o de menos en 173 amplificadores del reloj: ninguna trama alterada. En la v5.2, hecha en el mismo flujo: 0,38 % |
| Formal, sin límite de ciclos | Cualquier rama o muestreador perdido, aunque le diga una cosa distinta a cada lector y los pines cambien en el flanco; cualquier columna de la memoria perdida; reparación en un ciclo; cadena de transmisión. En el circuito ruteado, cualquiera de las 20 partes con su reloj y desde el encendido, [aunque cada parte lea los pines a su manera](gen/pins_apart.py). Un registro que lee una señal en movimiento tiene [dos ciclos para decidirse](gen/two_cycles.py) antes de que alguien lo use |
| Calidad de las pruebas | 48 errores a propósito, 48 detectados |
| Setup a 50 MHz | +12,42 ns en condiciones nominales. Con transistores lentos y 1,60 V, +5,04 ns a 100 °C y +3,02 ns a −40 °C |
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
python sim/run_v54.py                       # RadLink-130; también con --gates y --mutants
python gen/run_formal.py --only v54
python gen/routed.py radlink                # su circuito ruteado, con cada una de las 20 partes perdida
python gen/pins_apart.py radlink            # lo mismo, con pines que cada parte lee a su manera
python firmware/test/run.py                 # el código base en C contra el chip simulado
```

El cuaderno corre solo en Colab, desde el Verilog hasta el layout del watchdog, en unos 30 minutos, con una copia fija de este repositorio, la rama `lanecheck-2.0`. El layout de la v5.4 sale de LibreLane 3.1.1, que `pip install "librelane[tools]==3.1.1"` trae con todas sus herramientas, y los otros, de la 3.0.19: `python pnr/run_v54.py` y `python watchdog/pnr/run_wdt.py`, o la acción `layout` de este repositorio, en una máquina limpia. Al repetirlos sale el mismo layout, byte por byte: el de la v5.3, tres veces; el de la v5.3.1, dos; el de la v5.4, dos, y el del watchdog, en tres versiones de Ubuntu, con Intel y AMD, y en Colab.

## Carpetas

| Carpeta | Contenido |
|---|---|
| `tools/`, `examples/` | lanecheck y sus pruebas; lanecheck sobre chips de otros autores |
| `watchdog/` | Código, pruebas, demostraciones y layout del watchdog |
| `rtl/`, `sim/`, `formal/`, `gen/` | RadLink-130. `_v54` es el Verilog vigente, con los bloques de `_v53` y `_v52` que no cambiaron |
| `firmware/` | El código base en C, sus ejemplos y sus pruebas |
| `pnr/` | Colocación y ruteo por partes: una caja y un árbol de reloj para cada una, medidas |
| `fab/` | Solo como dato: lo que haría falta para tener el watchdog en una mesa (algún día: ahora no hay presupuesto) |
| `notebook/`, `docs/` | Cuaderno del concurso; hoja de datos, informe e historia de las versiones, con sus fuentes en `docs/src` |

## Límites

- Todas las partes comparten todavía el pin de reloj y su cable, la alimentación y el voto final de cada pin de salida, con su amplificador en los cuatro pines que no llevan la trama.
- El pin de reloj alimenta de forma directa los 20 árboles, y son 0,46 pF. Necesita una fuente fuerte, como una `clkbuf_16`, y un flanco de 0,5 ns o menos. Con una débil, como una `inv_2`, si todos los vecinos de ese cable cambiaran en contra a la vez, un flanco podría volverse dos.
- Las autopruebas (comandos SPI `0x0C` y `0x0D`) gastan la protección a propósito, y las demostraciones las dejan afuera. No usarlas en medio de una trama.
- Dos partes golpeadas en el mismo momento pueden vencer a cualquier voto por mayoría.
- Las demostraciones suponen que las partes sanas cumplen sus tiempos. Suponen también que un registro que lee una señal en movimiento se decide en dos ciclos: un pin que cambia justo en el flanco, o una parte que se perdió y no se queda quieta. Es una probabilidad y no una certeza. Con transistores típicos no hay problema. Con transistores lentos y 1,71 V, 50 MHz alcanzan sobre 0 °C, y **más abajo la hoja de datos pide 25 MHz** ([márgenes](pnr/resultados/README.md#márgenes)).
- Es un bloque sin pads. No se calculó el ruido que meterían en una masa compartida. El chip lee sus propios pines, así que no ve un pulso en un pad de salida. Para verlo necesitaría tres entradas más.
- El layout cumple sus tiempos y pasa DRC y LVS, pero quedan pines con transición lenta, de más de 0,75 ns: 297 a 100 °C y 2526 a −40 °C, con transistores lentos y 1,60 V, y ninguno en condiciones nominales. Ninguno pasa de los 1,5 ns que la biblioteca recomienda como máximo. Si se movieran en contra a la vez más del 91 % de los vecinos de cada cable, a −40 °C no alcanzarían los tiempos a 50 MHz; a los 25 MHz que pide ahí la hoja de datos, alcanzan con todos.
- No se estudiaron latch-up ni dosis total. El layout no tiene anillos de guarda, solo las tomas de pozo habituales.
- El chip no confirma la orden que cierra una trama. El programa la manda dos veces, y si las dos llegan mal, la trama sale sin CRC y el receptor la descarta.
- Triplicar es caro: el watchdog ocupa 5 veces el área de celdas de una sola rama.

## Créditos

Diseño de Tomás Ezequiel Arancibia. Asistentes de IA (Gemini en v1 a v5.0; Claude en la revisión, las v5.1 a v5.4, el watchdog y lanecheck) ayudaron a escribir y revisar el código. Licencia Apache-2.0. Los chips de `examples/published` son de sus autores, y cada carpeta tiene su licencia.
