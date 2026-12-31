# Code-a-Chip: qué pide y cómo estamos

Concurso de cuadernos reproducibles de la IEEE Solid-State Circuits Society. Repositorio oficial: <https://github.com/sscs-ose/sscs-ose-code-a-chip.github.io>

**La edición ISSCC 2027 cerró el 31 de octubre de 2026** (59 presentaciones, 4 ganadores). La siguiente sería la de VLSI 2027: el simposio es en Kioto, del 20 al 24 de junio de 2027, en el hotel RIHGA Royal. El concurso todavía no está anunciado. La de VLSI 2026 cerraba el 31 de marzo y se extendió al 15 de abril de 2026, así que conviene tener todo listo a mediados de marzo de 2027.

## Requisitos

| Requisito de la última edición | Estado |
|---|---|
| Cuaderno Jupyter que explique y ejecute el diseño | `notebook/lanecheck.ipynb`, en inglés |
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

## Cómo se presenta

Título: **Is verifying the RTL enough?** Es la pregunta que el jurado le hizo a FlipSide, y el cuaderno la contesta con cinco chips publicados: el Verilog está bien, y en las compuertas faltan copias.

| Criterio del jurado | Con qué se responde |
|---|---|
| Novedad | La falla es perder una parte entera, con su reloj y en cualquier momento. Se demuestra en el circuito ya ruteado y se lista lo que queda afuera. Los trabajos previos están citados |
| Documentación | Una pregunta, un chip chico, resumen de dos minutos arriba, límites al final |
| Marco reutilizable | `lanecheck` sirve para el diseño de otro; hay una celda para probar el propio |

No decir "primero", "rad-hard" ni "sobrevive a una tormenta solar".

## Falta antes de marzo

- [x] Que acepte el Verilog de otra persona
- [x] Una celda para romper una rama a mano y ver qué pasa
- [x] Comparación con trabajos previos
- [x] Correrlo desde cero en Colab: unos 20 minutos (20 dic)
- [x] Revisar lo publicado sobre herramientas comerciales, IEEE Xplore y patentes (20 dic). No se probó ninguna herramienta comercial
- [ ] Que lo lea alguien de afuera: en el chat del concurso, cuando esté terminado
- [x] Probar `lanecheck` con un diseño triplicado de otro autor (`examples/riscv`) y con chips publicados (`examples/published`, 23 dic)
- [x] Un árbol de reloj por parte, y la demostración con el reloj adentro (v5.3)
- [x] Anotar lo que haría falta para fabricar el watchdog (`fab/`). Queda como dato: no hay presupuesto
- [x] Hoja de datos y código base en C, probado contra el circuito (24 dic)
- [x] v5.4: dos ciclos para que se decida cada registro que lee algo en movimiento, y comandos que se controlan solos (31 dic)
- [ ] Pasar el cuaderno a la v5.4, en una rama fija nueva, y volver a correrlo entero en Colab
- [ ] Releer las reglas de la edición 2027 cuando salgan
