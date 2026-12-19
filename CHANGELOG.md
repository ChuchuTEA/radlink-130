# Cambios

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

Una revisión independiente del primer borrador encontró cinco defectos más, corregidos antes del ruteo:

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
