# RadLink-130

Transmisor de telemetría CCSDS tolerante a fallas para satélites pequeños, de Verilog a GDS en el proceso abierto SKY130 y solo con herramientas libres.

[English](README.md) · [Hoja de datos](docs/datasheet.md) · [Cambios](CHANGELOG.md) · [Cuaderno](notebook/RadLink130.ipynb) · [Informe](docs/Informe_RadLink-130.pdf)

![Layout de RadLink-130 v5.1](docs/layouts/v5.1.png)

**Estado:** simulado, verificado y ruteado. No está fabricado ni ensayado bajo radiación.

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

## Cómo correrlo

Con [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) y Python 3.10 o posterior:

```bash
python sim/run_v51.py              # pruebas, un golpe en cada flip-flop y receptor en Python
python sim/run_v51.py --mutantes   # reintroduce cada falla conocida y comprueba que se detecte
python gen/run_formal.py --only v51
```

Flujo físico en Linux: `bash pnr/local/setup.sh`.

## Límites

- Un golpe en el árbol de reloj, o en la lógica que comparten las tres ramas, todavía puede causar un error.
- Dos golpes en copias distintas del mismo registro y en el mismo ciclo vencen a cualquier voto por mayoría.
- No se estudiaron el latch-up ni la dosis total.
- Las tramas de largo fijo y de relleno quedan a cargo del host.

## Créditos

Diseño de Tomás Ezequiel Arancibia, [Andes Industrias](https://github.com/ChuchuTEA), San Luis, Argentina. El código se escribió y revisó con ayuda de asistentes de IA (Gemini en las versiones 1 a 5.0; Claude en la revisión y la 5.1). Licencia Apache-2.0.
