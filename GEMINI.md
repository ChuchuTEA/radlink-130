# RadLink-130 — Contexto de Ingeniería RTL / ASIC

> **Estado vigente: v5.4 (dic 2026), con layout cerrado. Es la última prevista.** Leé esto antes que el resto, que describe la v5.0 y quedó como historia.
>
> - **Top:** `rtl/radlink_soc_v54_top.v`, `CHIP_ID = 0x54`, mismo pinout. Archivos `*_v54.v`, los `*_v53.v` y `*_v52.v` que no cambiaron, `tmr_maj_v51.v` y `ecc_secded_14_9_v5.v`.
> - **Estructura:** 20 partes que pueden fallar solas, cada una con su árbol de reloj desde el pin. Tres ramas (`radlink_lane_v54.v`): cada una es un transmisor entero, vota los registros de las tres y calcula su próximo estado solo a partir de ese voto. Tres muestreadores (`io_sync_v54.v`), que leen los pines. Catorce columnas de memoria (`ecc_mem_v53.v`), una por bit de la palabra.
> - **Lo que no se puede romper:** los que leen los pines y los que votan son partes distintas. Ninguna señal sale de una parte sin que las otras la voten o la corrijan. No agregar lógica ni amplificadores de reloj que no sean de ninguna parte. Un registro que puede leer algo en movimiento (un pin, un muestreador o una columna perdida) tiene dos ciclos: en el primero solo lo lee el que viene después. Lo controla `python gen/two_cycles.py`.
> - **Comandos SPI:** los números de siempre, con el bit 7 como control para que la cantidad de unos sea par (`0x01` es `0x81`, `0x03` queda igual).
> - **Documentos:** `docs/datasheet.md` (pines, comandos, tiempos y encapsulado propuesto), `CHANGELOG.md` (qué cambió y por qué), `pnr/resultados/README.md` (medidas), `docs/Informe_RadLink-130.pdf` y su anexo con la historia. Las fuentes están en `docs/src`, y los PDF se arman con `bash docs/src/armar.sh`: no editar un PDF ni repetir un dato en dos lugares.
> - **Código base en C:** `firmware/` (C99, sin globales ni memoria dinámica). Todo cambio exige `python firmware/test/run.py`, que lo corre contra el circuito simulado.
> - **Por ahora no se fabrica:** no hay presupuesto (la intención es hacerlo algún día). `fab/` queda como dato.
> - **Autor:** solo Tomás Ezequiel Arancibia, sin empresa ni universidad. La ayuda de IA (Claude y Gemini) se dice en una línea.
> - **Verificar:** `python sim/run_v54.py`, lo mismo con `--gates` y con `--mutants`, y `python gen/run_formal.py --only v54`. Todo cambio de RTL exige las cuatro.
> - **v5.4:** mismas cajas que la v5.3.1, con las ramas 16 µm más cortas. Dos vueltas: la primera mide los cables, `pnr/margins/bigger.py` hace la lista de celdas más grandes (`pnr/local/bigger_v54.txt`, 505 celdas) y la segunda rutea en serio. Las antenas las arregla `pnr/local/antennas.tcl`, sin diodos de una parte adentro de otra. No usar las celdas `_0` ni `_1` que permite el PDK nuevo (`EXTRA_EXCLUDED_CELLS`).
> - **No tocar** v1 a v5.4. Lo nuevo va con versión propia y en una rama nueva; a `main`, solo lo que pasa las pruebas de GitHub. Nada de force-push.
> - **Demostración en compuertas:** `python gen/routed.py radlink` corre `tools/lanecheck.py` sobre el circuito ruteado (opciones en `gen/routed.py`). `python gen/noise.py` lo comprueba sin la herramienta: cada parte, convertida en ruido. Se corre después de todo cambio de P&R; hay que informar también lo que deja afuera. Si se cambia la herramienta: `python tools/tests/test_lanecheck.py` y `python tools/tests/fuzz/fuzz.py 0 1000`.
> - **Pines asíncronos y márgenes:** `python gen/pins_apart.py radlink` repite esa demostración sin suponer que todas las partes leen igual los pines. `pnr/margins/margins.py` mide lo que el informe de tiempos no dice: cables vecinos, deriva entre relojes, consumo, caída de tensión en cada flanco, ruido en el pin de reloj y metaestabilidad.
> - **Watchdog:** `watchdog/`, misma arquitectura. `python watchdog/run_wdt.py --mutants`.
> - **P&R:** LibreLane 3.1.1 (`pip install "librelane[tools]==3.1.1"`), `pnr/run_v54.py` o la acción `layout` de GitHub. Las versiones anteriores, con la 3.0.19. `python pnr/antennas.py` controla la regla de antenas sobre el GDS, con KLayout. `pnr/parts_flow.py` pone una caja y un árbol de reloj por parte, y devuelve a su parte los amplificadores que agrega el flujo. Excluir `clkdlybuf4s25` y `clkdlybuf4s50`.
> - **Cuaderno del concurso:** `notebook/lanecheck.ipynb`. Usa la rama fija `lanecheck-2.0`, que no se mueve.
> - **Corrige lo que dice más abajo:** la v5.0 no eliminaba todos los puntos únicos de falla ni curaba todos los registros, y "19/19 PASS" es verificación acotada en casi todas las suites. El chip está *diseñado para tolerar SEU*; no está calificado como rad-hard, ni fabricado, ni ensayado.
> - **Al informar resultados:** siempre el peor caso de 100 °C (`max_ss_100C_1v60`) y el de −40 °C (`max_ss_n40C_1v60`), que es más lento, junto al nominal, y toda violación que quede. La hoja de datos promete 50 MHz desde 0 °C y 25 hasta −40 °C, y no más, por los registros indecisos (`margins.json`).

## 1. Descripción General
**RadLink-130** es un System-on-Chip (SoC) transmisor de telemetría CCSDS endurecido contra radiación (*rad-hard by design*) en Verilog RTL, apuntando al PDK open-source **SKY130** mediante **LibreLane + OpenROAD + KLayout**.

### Evolución Validada (v1 → v5.0)
- **v1 (`radlink_soc_top.v`):** Arquitectura base con Triple Modular Redundancy (TMR) y cadena TX CCSDS 131.0-B (`ASM 0x1ACFFC1D` → Scrambler → Convolucional K=7, tasa 1/2).
- **v2 / v2.1-A y B (`radlink_soc_v2_top.v`):** Incorporación de FIFO híbrida con ECC Hamming **SECDED (14,9)** (`ecc_secded_14_9.v`, `frame_fifo_ecc.v`) y comparativas de área/síntesis.
- **v3 (`radlink_soc_v3_top.v`):** Cierre de timing a **50 MHz**, generador **CRC-16-CCITT FECF** (CCSDS 132.0-B) en TMR (`crc16_ccitt_tmr.v`), interfaz `spi_slave_v3_tmr.v` con inyección automática de CRC y bloque `telemetry_tmr.v`.
- **v4 (`radlink_soc_v4_top.v`):** **Self-Healing TMR (SH-TMR)** en el control de la FIFO (`frame_fifo_ecc_v4.v`) y telemetría (`telemetry_v4_tmr.v`) + **scrubber activo en segundo plano** sobre la matriz ECC 16×14.
- **v4.1 / v4.1b (baseline física anti-MBU):** Regiones físicas triangulares en OpenROAD (`pnr/tmr_regions_v41b.tcl`), separación **38.30–45.08 µm** entre dominios `A/B/C`, 0/0/0 DRC/LVS/Antenas, pero Setup WS **`-3.8835 ns`** en `max_ss_100C_1v60` (causado por scrubber 1-ciclo `dec→enc`, FWFT sin prefetch, votadores centrales y `SYNTH_STRATEGY="AREA 0"` con 31 `MaxCapViolations` y 1831 `MaxSlewViolations`).
- **v5.0 (`radlink_soc_v5_top.v`, versión activa):**
  - **Full SH-TMR + votadores locales triplicados (`tmr_voter_v5.v`)** instanciados *dentro* de cada `u_lane_a/b/c` en todos los bloques (`spi_slave_v5`, `crc16_ccitt_v5_tmr`, `frame_fifo_ecc_v5`, `asm_framer_v5_tmr`, `scrambler_v5_tmr`, `conv_encoder_v5_tmr`, `telemetry_v5_tmr`), eliminando SPOF en realimentación y acortando el retorno inter-región.
  - **Cierre de timing RTL:** corrector directo ECC (`code_fixed = code_in ^ one_hot_err` en `ecc_scrub_14_9_v5`), **scrubber inteligente pipelined S1/S2** (consciente de slots válidos sin FFs extra y libre de hazards), **prefetch de salida registrado en SH-TMR** en `frame_fifo_ecc_v5.v`, etapa de entrada de telemetría registrada dentro de `u_lane_a/b/c` (0 FFs sueltos en el top) y eliminación del `seu_count` huérfano en `radlink_top_v5.v`.
  - **Observabilidad y BIST en vuelo (`CHIP_ID = 8'h50`):** nuevos comandos SPI `0x0B` (`CMD_READ_SCRUB`), `0x0C` (`CMD_BIST_INJ_ECC`) y `0x0D` (`CMD_BIST_INJ_TMR`).
  - **PnR v5 (`pnr/`):** `tmr_regions_v5.tcl` (captura `*u_lane_a/b/c*` y `*u_pipe_a/b/c*`) + `config_v5.json` (`SYNTH_STRATEGY="DELAY 4"` + optimizaciones de resizer).

### Métricas Verificadas
- **Formal (`sby` / `smtbmc bitwuzla` + `abc bmc3`):** **19/19 suites PASS** (v1–v5, 43/43 tareas PASS) registradas en `gen/formal_audit.json`.
- **Simulación (`iverilog` + `vvp`):** `sim/tb_radlink_soc_v4.v` (10/10 PASS) y `sim/tb_radlink_soc_v5.v` (11/11 PASS, 0 errores).
- **Baseline física v4.1b (SKY130 @ 50 MHz):** Setup WS `-3.8835 ns` (pendiente validar corrida de **v5.0** en Google Colab con `gds/radlink_rtl_v5.zip` y `pnr/run_v5_tri.py`), Hold WS `+0.1082 ns`, die `121556 µm²`, 5648 celdas, **0 DRC / 0 LVS / 0 Antenna**.

---

## 2. Arquitectura Activa (v5.0 — 13 módulos en `gds/radlink_rtl_v5.zip`)
Top-level: `rtl/radlink_soc_v5_top.v` (mismo pinout externo exacto que v1–v4; `TMR = 1`, `CHIP_ID = 8'h50`).

```text
radlink_soc_v5_top (TMR=1, CHIP_ID=8'h50)
├── u_spi   : spi_slave_v5_tmr     -> 3x spi_slave_v5 (u_lane_a/b/c + tmr_voter_v5 30b local; CDC local)
├── u_crc   : crc16_ccitt_v5_tmr   -> 3x crc16_ccitt_sh_v5 (u_lane_a/b/c + tmr_voter_v5 16b local)
├── u_fifo  : frame_fifo_ecc_v5    -> 3x fifo_ctrl_sh_core_v5 (u_lane_a/b/c + tmr_voter_v5 28b local:
│                                        ptrs, mem_cnt, prefetch out_word, scrubber S1 ctrl/addr)
│                                     + mem[0:15] (14b) + s1_code_fixed (14b)
│                                     + ecc_enc_14_9_v5 / ecc_dec_14_9_v5 / ecc_scrub_14_9_v5 + BIST
├── u_tx    : radlink_top_v5       -> u_framer (asm_framer_v5_tmr: u_lane_a/b/c + voter 17b local)
│                                     + 3x bit_pipe_v5 (u_pipe_a/b/c)
│                                     + u_scrambler (scrambler_v5_tmr: u_lane_a/b/c + voter 8b local)
│                                     + u_conv (conv_encoder_v5_tmr: u_lane_a/b/c + voter 6b local)
└── u_telem : telemetry_v5_tmr     -> 3x telemetry_core_sh_v5 (u_lane_a/b/c + pipeline entrada + voter 28b local)
```

### Mapa de Comandos SPI (`spi_slave_v5.v`, Modo 0: CPOL=0, CPHA=0)
| Código | Comando | Función |
| :--- | :--- | :--- |
| `0x01` | `CMD_TX_START` | Inicia trama (`frame_start`, reinicia CRC-16 a `0xFFFF`) y carga payload en FIFO |
| `0x02` | `CMD_TX_CONT` | Continúa cargando bytes de payload en FIFO |
| `0x03` | `CMD_READ_STATUS` | Lee `{fifo_full, fifo_empty, (seu_count != 0), fifo_count[4:0]}` |
| `0x04` | `CMD_READ_SEU` | Lee contador saturante de SEU (8 bits) |
| `0x05` | `CMD_CLEAR_SEU` | Limpia contadores/flags `seu_count`, `mbu_count`, `scrub_count` y `mbu_sticky` |
| `0x06` | `CMD_WHO_AM_I` | Devuelve `CHIP_ID = 8'h50` en v5.0 (`8'h30` en v1–v4) |
| `0x07` | `CMD_READ_MBU` | Lee contador saturante de MBU (8 bits) |
| `0x08` | `CMD_READ_CRC_HI` | Lee byte alto del CRC-16-CCITT calculado |
| `0x09` | `CMD_READ_CRC_LO` | Lee byte bajo del CRC-16-CCITT calculado |
| `0x0A` | `CMD_TX_END_CRC` | Inyecta automáticamente los 2 bytes FECF (MSB → LSB) en la FIFO |
| `0x0B` | `CMD_READ_SCRUB` | **(v5.0)** Lee contador saturante SH-TMR de palabras ECC reparadas físicamente por el scrubber |
| `0x0C` | `CMD_BIST_INJ_ECC` | **(v5.0)** Inyecta 1-bit flip controlado (`d0`) en el último slot válido en `mem[]` (requiere `>= 2` bytes cargados para tener datos en `mem[]` además del prefetch) |
| `0x0D` | `CMD_BIST_INJ_TMR` | **(v5.0)** Inyecta 1-bit flip controlado en `u_lane_b.mem_cnt[0]` de la FIFO (valida detección SEU + autocuración en 1 ciclo sin corromper la salida) |

### Lista exacta de RTL de v5.0 (`gds/radlink_rtl_v5.zip`)
`tmr_voter.v`, `tmr_voter_v5.v`, `ecc_secded_14_9_v5.v`, `frame_fifo_ecc_v5.v`, `crc16_ccitt_v5_tmr.v`, `asm_framer_v5_tmr.v`, `scrambler_v5_tmr.v`, `conv_encoder_v5_tmr.v`, `radlink_top_v5.v`, `spi_slave_v5.v`, `spi_slave_v5_tmr.v`, `telemetry_v5_tmr.v`, `radlink_soc_v5_top.v`.

---

## 3. Reglas Críticas del Flujo (NO ROMPER)
1. **Jerarquía y atributos anti-MBU:**
   - Todo bloque triplicado **debe** conservar `(* keep_hierarchy *)` en cada instancia redundante y en su módulo núcleo.
   - Mantener estrictamente el esquema de nombres **`u_lane_a`**, **`u_lane_b`**, **`u_lane_c`** y **`u_pipe_a`**, **`u_pipe_b`**, **`u_pipe_c`** para no romper `pnr/tmr_regions_v5.tcl`.
   - Instanciar los votadores locales (`tmr_voter_v5`) **dentro** de `u_lane_a/b/c` para que hereden automáticamente la región física de su dominio.
2. **Parámetro `TMR` dual (`TMR=1` / `TMR=0`):**
   - Cada módulo endurecido debe soportar `parameter integer TMR = 1` con rama `generate` para verificación formal de equivalencia (`TMR=1` vs `TMR=0`).
3. **Compatibilidad Verilog-2005 / OSS CAD Suite / Yosys / Verilator Lint:**
   - Usar `` `default_nettype none `` al inicio y `` `default_nettype wire `` al final de cada archivo nuevo/editado.
   - Evitar puertos sin conectar y señales sin uso (`0` Lint warnings).
4. **Versionado de módulos y empaquetado para Colab:**
   - No romper tops/suites de versiones anteriores (`v1`–`v4`). Las 19 suites deben permanecer en `PASS`.
5. **Entorno Windows PowerShell:**
   - OSS CAD Suite instalado en `C:\Users\tomas\Desktop\oss-cad-suite` (activar `environment.bat` antes de correr `sby`, `yosys`, `iverilog`, `vvp`, `python`).

---

## 4. Comandos de Verificación Local

### Verificación Formal (`sby` / SymbiYosys)
```powershell
# Regresion completa (19 suites v1-v5) y actualizacion de gen/formal_audit.json
cmd /c "call C:\Users\tomas\Desktop\oss-cad-suite\environment.bat && python gen\run_formal.py --only all"

# Solo suites de v5.0
cmd /c "call C:\Users\tomas\Desktop\oss-cad-suite\environment.bat && python gen\run_formal.py --only v5"
```

### Simulación v5.0 (`iverilog` + `vvp`)
```powershell
cmd /c "call C:\Users\tomas\Desktop\oss-cad-suite\environment.bat && iverilog -g2005 -Wall -o sim\radlink_soc_v5.vvp rtl\tmr_voter.v rtl\tmr_voter_v5.v rtl\ecc_secded_14_9_v5.v rtl\frame_fifo_ecc_v5.v rtl\crc16_ccitt_v5_tmr.v rtl\asm_framer_v5_tmr.v rtl\scrambler_v5_tmr.v rtl\conv_encoder_v5_tmr.v rtl\radlink_top_v5.v rtl\spi_slave_v5.v rtl\spi_slave_v5_tmr.v rtl\telemetry_v5_tmr.v rtl\radlink_soc_v5_top.v sim\tb_radlink_soc_v5.v && vvp sim\radlink_soc_v5.vvp"
```

### Empaquetado RTL v5.0 para Google Colab (LibreLane / SKY130)
```powershell
$ProgressPreference = 'SilentlyContinue'
Compress-Archive -Force -DestinationPath gds\radlink_rtl_v5.zip -Path @(
  "rtl\tmr_voter.v","rtl\tmr_voter_v5.v","rtl\ecc_secded_14_9_v5.v","rtl\frame_fifo_ecc_v5.v",
  "rtl\crc16_ccitt_v5_tmr.v","rtl\asm_framer_v5_tmr.v","rtl\scrambler_v5_tmr.v",
  "rtl\conv_encoder_v5_tmr.v","rtl\radlink_top_v5.v","rtl\spi_slave_v5.v",
  "rtl\spi_slave_v5_tmr.v","rtl\telemetry_v5_tmr.v","rtl\radlink_soc_v5_top.v"
)
```

---

## 5. Próximos Pasos (Signoff físico v5.0 → v5.1/v6)
- **Validación P&R v5.0 en Google Colab:** subir `gds/radlink_rtl_v5.zip` junto con `pnr/tmr_regions_v5.tcl`, `pnr/config_v5.json` (`SYNTH_STRATEGY="DELAY 4"`) y `pnr/run_v5_tri.py`; confirmar Setup WS positivo a 50 MHz en `max_ss_100C_1v60`, reducción de `MaxCap`/`MaxSlew`, separación anti-MBU > 20 µm (incluyendo `u_pipe_a/b/c`) y 0/0/0 DRC/LVS/Antenna.
- **Etapa posterior (v5.1 / v6):** Reed-Solomon (255,223) y Virtual Channels CCSDS.
