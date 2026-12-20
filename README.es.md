# RadLink-130

Chips tolerantes a fallas para satélites pequeños, desde el Verilog hasta el GDS en el proceso abierto SKY130, y una herramienta que demuestra sobre las compuertas finales que pueden perder un tercio de su lógica.

[English](README.md) · [Cuaderno del concurso](notebook/lanecheck.ipynb) · [Hoja de datos](docs/datasheet.md) · [Cambios](CHANGELOG.md) · [Informe técnico](docs/Informe_RadLink-130.pdf)

![Layout del RadLink-130 v5.2](docs/layouts/v5.2.png)

| Parte | Qué es | Estado |
|---|---|---|
| [RadLink-130 v5.2](docs/datasheet.md) | Transmisor de telemetría: entra SPI, salen símbolos CCSDS | Con layout, 0 DRC / 0 LVS |
| [Watchdog](watchdog/README.md) | Reinicia una computadora que dejó de responder | Con layout, todos los controles en 0 |
| [lanecheck](tools/README.md) | Demuestra sobre el circuito de compuertas que se puede perder una rama triplicada | Sirve para circuitos de celdas estándar con un solo reloj |

No está fabricado ni ensayado bajo radiación.

## ¿Alcanza con verificar el código?

Un chip triplicado guarda tres copias de su lógica y vota. Sacar lo repetido es justamente el trabajo del sintetizador, así que las copias pueden no llegar al final. Este es el mismo watchdog, sintetizado de tres maneras. Las pruebas del código dan bien en los tres casos:

| Qué se le pidió al sintetizador | Registros | Compuertas que solas hicieron daño en la simulación |
|---|---:|---:|
| Sintetizar cada rama por separado | 153 | 0 |
| Conservar solo los registros | 153 | 100 de 572 |
| Nada | 50 | el chip dejó de estar triplicado |

`lanecheck` hace la pregunta sobre las compuertas, después del ruteo: se reemplazan todas las salidas de una rama por valores cualesquiera, en todos los ciclos, para siempre. ¿Puede cambiar algún pin?

| Después del ruteo | Celdas | Ramas que se pueden perder | Dentro de la demostración | Celdas más cercanas de dos ramas |
|---|---:|---|---:|---:|
| Watchdog | 1017 | cualquiera | 97,8 % | 23,9 µm |
| RadLink-130 v5.2 | 9297 | cualquiera | 79,5 % | 29,4 µm |
| RadLink-130 v5.2, segundo layout (LibreLane) | 11161 | cualquiera | 81,5 % | 29,9 µm |

También se corrió sobre [un RISC-V triplicado público](examples/riscv/riscv.py) que no diseñamos (unas 27 000 celdas). Encontró una salida que viene de un solo núcleo, sin voto, y que nada trae de vuelta a un núcleo que falla, porque los núcleos no leen las instrucciones del control de recuperación.

El resto queda listado con nombre: el tronco del árbol de reloj, un amplificador por pin, el voto final de cada salida y, en el RadLink-130, la memoria FIFO, que tiene su propio código corrector.

## RadLink-130

El host escribe bytes por SPI. El chip arma la trama y entrega pares de símbolos para un modulador externo:

`SPI → FIFO (ECC) → ASM 1ACFFC1D + CRC-16 → aleatorizador → codificador convolucional K=7, tasa 1/2`

Cada rama es un transmisor completo. Lee los registros de las tres, vota por su cuenta y calcula su próximo estado solo a partir de ese voto.

| Control (v5.2) | Resultado |
|---|---|
| Funcional | 41/41; 26 millones de ciclos comparados con la v5.1 sin diferencias |
| Golpes en el código | 2050 sobre los 1025 flip-flops: 0 símbolos errados, 0 sin reparar, 0 mal contados |
| Golpes en el circuito ruteado | 1025000 golpes sobre los 1025 flip-flops: 0 tramas alteradas |
| Pulsos en el circuito ruteado | 1621600 pulsos sobre 8108 compuertas: 1204 (0,07 %) alteran una trama, el chip avisa de todos y solo 13 compuertas pueden hacerlo (votos finales y amplificadores de los pines). En la v5.1: 0,57 %, sin aviso |
| Árbol de reloj, circuito ruteado | 328000 flancos de más o de menos en los 164 amplificadores del reloj: 1816 (0,55 %) alteran una trama. El chip avisó de todos menos 4. v5.1: 0,18 % |
| Formal, sin límite de ciclos | Una rama perdida, en el código y en el circuito ruteado; reparación en un ciclo; FIFO; cadena de transmisión |
| Calidad de las pruebas | 23 errores a propósito, 23 detectados |
| Setup a 50 MHz | +3,69 ns en el peor caso (ss, 100 °C, 1,60 V), +9,92 ns en el nominal |
| DRC / LVS / antenas | 0 / 0 / 0 |

Lo que cuesta cada versión y los avisos que quedan están en [pnr/resultados](pnr/resultados/README.md).

## Cómo correrlo

Con [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) y Python 3.10 o posterior:

```bash
python tools/tests/test_lanecheck.py      # la herramienta: 4 circuitos, 30 trampas y 5 sanos
python watchdog/run_wdt.py --mutants      # el watchdog: pruebas, demostraciones y 13 errores a propósito
python sim/run_v52.py --mutantes          # RadLink-130: pruebas y 23 errores a propósito
python gen/run_formal.py --only v52
```

El cuaderno corre solo en Colab, desde el código hasta el layout del watchdog, en 15 a 30 minutos. Flujo físico en Linux: `bash pnr/local/setup.sh`.

## Carpetas

| Carpeta | Contenido |
|---|---|
| `tools/`, `examples/` | lanecheck y sus pruebas; lanecheck sobre un chip de otro autor |
| `watchdog/` | Código, pruebas, demostraciones y layout del watchdog |
| `rtl/`, `sim/`, `formal/`, `gen/` | RadLink-130. Los archivos terminados en `_v52` son la versión vigente |
| `pnr/` | Colocación y ruteo: colocador de ramas, amplificadores a su rama, medidas |
| `notebook/`, `docs/` | Cuaderno del concurso; hoja de datos, layouts, informe |

## Límites

- Quedan puntos únicos: el árbol de reloj, el voto final de cada pin de salida y los amplificadores de los pines. El reloj es el más grande que todavía se puede sacar: 12 de sus amplificadores alimentan más de una rama y, en la memoria, uno solo puede alimentar varios bits de la misma palabra. La próxima versión necesita un árbol por rama.
- Dos golpes en ramas distintas en el mismo ciclo vencen a cualquier voto por mayoría.
- No se estudiaron latch-up ni dosis total.
- Triplicar es caro: el watchdog ocupa 5 veces el área de celdas de una sola rama.

## Créditos

Diseño de Tomás Ezequiel Arancibia, Universidad Nacional de San Luis y [Andes Industrias](https://github.com/ChuchuTEA), San Luis, Argentina. Asistentes de IA (Gemini en v1 a v5.0; Claude en la revisión, la v5.1, la v5.2, el watchdog y lanecheck) ayudaron a escribir y revisar el código. Licencia Apache-2.0.
