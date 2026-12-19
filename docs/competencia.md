# Code-a-Chip: qué pide y cómo estamos

Concurso de cuadernos reproducibles de la IEEE Solid-State Circuits Society. Repositorio oficial: <https://github.com/sscs-ose/sscs-ose-code-a-chip.github.io>

**La edición ISSCC 2027 cerró el 31 de octubre de 2026** (59 presentaciones, 4 ganadores). La siguiente sería la de VLSI 2027: el simposio es en Kioto, del 20 al 24 de junio de 2027, en el hotel RIHGA Royal. El concurso todavía no está anunciado. La de VLSI 2026 cerraba el 31 de marzo y se extendió al 15 de abril de 2026, así que conviene tener todo listo a mediados de marzo de 2027.

## Requisitos

| Requisito de la última edición | Estado |
|---|---|
| Cuaderno Jupyter que explique y ejecute el diseño | `notebook/RadLink130.ipynb` |
| Licencia abierta | Apache-2.0 |
| Herramientas y PDK abiertos | SKY130, Yosys, OpenROAD, Magic, Netgen |
| Envío por pull request, tocando solo la carpeta propia | Falta, cuando abra la edición |
| Layout (recomendado, no obligatorio) | Sí |
| Si ganan, viajar y presentar un póster | A confirmar |
| Uso de IA | Las reglas no lo mencionan. Está declarado en el README |

**Viaje.** El premio es un reembolso con comprobantes, después del congreso: pasaje, transporte y alojamiento. El tope es de US$ 2500 para estudiantes de grado. La inscripción al congreso no figura entre los gastos cubiertos.

## Qué tienen en común los cuatro ganadores

Lectura propia de los 59 cuadernos, no del jurado.

1. **Entregan un método o una herramienta que otro puede usar**, no solo un chip.
2. **Una sola idea nueva, dicha en una frase.**
3. **Corren enteros en Colab** en unos 15 minutos, con versiones fijas y los resultados ya guardados.
4. **Muestran más de lo que cuentan:** entre 21 y 44 figuras.
5. **Dicen sus límites** y citan el trabajo previo.

Lo que más se repite en los demás: un chip con muchas funciones y sin una pregunta clara, cuadernos guardados sin ejecutar, o textos larguísimos donde la idea se pierde.

## Cómo se presenta RadLink

> Un método abierto para comprobar que un chip triplicado aguanta perder una rama entera, desde el Verilog hasta el layout.

RadLink es el ejemplo. Lo reutilizable es:

- la demostración formal sin límite de ciclos: una rama cualquiera reemplazada por basura y la salida no cambia (`formal/fv_rama_v52.v`);
- el colocador que separa las ramas (`pnr/local/place_tmr.c`);
- la campaña que golpea cada flip-flop y cada compuerta del circuito ruteado (`gen/`, `sim/`).

## Falta antes de marzo

- [ ] Que el cuaderno acepte el Verilog de otra persona
- [ ] Una celda para romper una rama a mano y ver qué pasa
- [ ] Comparación con trabajos previos de triplicación automática
- [ ] Correrlo desde cero en Colab en menos de 20 minutos
- [ ] Releer las reglas de esa edición
