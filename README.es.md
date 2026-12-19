# RadLink-130

Transmisor de telemetría CCSDS tolerante a fallas para satélites pequeños, de Verilog a GDS en el proceso abierto SKY130 y solo con herramientas libres.

[English](README.md) · [Hoja de datos](docs/datasheet.md) · [Cambios](CHANGELOG.md) · [Cuaderno](notebook/RadLink130.ipynb) · [Informe](docs/Informe_RadLink-130.pdf)

![Layout de RadLink-130 v5.1](docs/layouts/v5.1.png)

**Estado:** la v5.1 está simulada, verificada y ruteada sin errores. La v5.2 (más abajo) tiene terminados el código y las demostraciones; su layout es preliminar. No está fabricado ni ensayado bajo radiación.

## Qué hace

Un host escribe bytes por SPI. El chip arma la trama y entrega pares de símbolos a un modulador externo:

`SPI → FIFO (ECC) → ASM 1ACFFC1D + CRC-16 → aleatorizador → convolucional K=7, tasa 1/2`

Una partícula puede invertir un registro. Cada registro de control y de datos tiene tres copias que votan y se reparan en el ciclo siguiente. La FIFO guarda cada palabra con un código que corrige un bit y detecta dos, y un proceso de fondo reescribe las palabras dañadas.

## Resultados (v5.1)

| Control | Resultado |
|---|---|
| Funcional | 28/28; 200 tramas al azar, 57 592 símbolos, 0 errados |
| Golpes en el código | 1766 en los 883 flip-flops: 0 símbolos errados, 0 sin reparar, 0 mal contados |
| Golpes en el circuito ruteado | 883 golpes, uno por flip-flop: 0 símbolos errados |
| Pulsos en la lógica del circuito ruteado | 14 688 pulsos en 4896 compuertas: 71 (0,5 %) alteran la trama en curso; la siguiente siempre sale bien |
| Formal, sin límite de ciclos | Reparación en un ciclo, integridad de la FIFO, telemetría, equivalencia de la cadena de salida |
| Formal, acotada | Ritmo de los símbolos, 80 ciclos |
| Calidad de las pruebas | 13 errores reintroducidos, 13 detectados |
| Setup en el peor caso a 50 MHz (ss, 100 °C, 1,60 V) | +5,09 ns |
| DRC / LVS / antenas | 0 / 0 / 0 |
| Distancia entre copias de un registro | al menos 20,7 µm, de borde a borde |

Los tiempos, áreas y avisos eléctricos de cada versión están en [pnr/resultados](pnr/resultados/README.md).

## v5.2: perder una rama entera

En la v5.1 cada bloque tenía tres copias, pero el resultado de su voto llegaba al bloque siguiente por un solo cable. En la v5.2 cada rama es un transmisor completo: lee los registros de las tres, vota por su cuenta y calcula su próximo estado solo a partir de ese voto.

**Demostrado, sin límite de ciclos:** si se reemplazan todas las salidas de una rama por valores arbitrarios, en todos los ciclos, el chip transmite lo mismo que uno sano ([`formal/fv_rama_v52.v`](formal/fv_rama_v52.v)). Lo mismo vale para una columna entera de la memoria ([`formal/fv_fifo_v52.v`](formal/fv_fifo_v52.v)).

| Control (v5.2) | Resultado |
|---|---|
| Funcional | 41/41; mismos pines que la v5.1, un ciclo más tarde |
| Golpes en el código | 2050 en los 1025 flip-flops: 0 símbolos errados, 0 sin reparar, 0 mal contados |
| Golpes en el circuito de compuertas | 1025 golpes: 0 símbolos errados |
| Pulsos en la lógica | 7986 pulsos, uno por compuerta: 5 (0,06 %) alteran la trama en curso, los cinco en los pines de salida y los cinco avisados por el chip. v5.1: 0,5 %, sin aviso |
| Calidad de las pruebas | 23 errores a propósito, 23 detectados |
| Layout | Preliminar. Todavía no cumple todas las reglas: ver [pnr/resultados](pnr/resultados/README.md) |

## Cómo correrlo

Con [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) y Python 3.10 o posterior:

```bash
python sim/run_v52.py              # pruebas, un golpe en cada flip-flop y receptor en Python
python sim/run_v52.py --mutantes   # mete 23 errores, uno por vez, y comprueba que se detecten
python gen/run_formal.py --only v52
```

Flujo físico en Linux: `bash pnr/local/setup.sh`.

## Límites

- Quedan puntos únicos: el árbol de reloj, el voto final de cada pin de salida y los buffers de los pines en la v5.2, y además los votos de salida de cada bloque en la v5.1. Los pulsos en el reloj no se estudiaron.
- Dos golpes en copias distintas del mismo registro y en el mismo ciclo vencen a cualquier voto por mayoría.
- No se estudiaron el latch-up ni la dosis total.
- Las tramas de largo fijo y de relleno quedan a cargo del host.

## Créditos

Diseño de Tomás Ezequiel Arancibia, [Andes Industrias](https://github.com/ChuchuTEA), San Luis, Argentina. El código se escribió y revisó con ayuda de asistentes de IA (Gemini en las versiones 1 a 5.0; Claude en la revisión, la 5.1 y la 5.2). Licencia Apache-2.0.
