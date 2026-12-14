# RadLink-130 — Contexto de Ingeniería RTL / ASIC

## 1. Descripción General
**RadLink-130** es un System-on-Chip (SoC) transmisor de telemetría CCSDS endurecido contra radiación (*rad-hard by design*) en Verilog RTL, apuntando al PDK open-source **SKY130** mediante **LibreLane + OpenROAD + KLayout**.

### Evolución Validada (v1 → v4.1b)
- **v1 (`radlink_soc_top.v`):** Arquitectura base con Triple Modular Redundancy (TMR) y cadena TX CCSDS 131.0-B (`ASM 0x1ACFFC1D` → Scrambler → Convolucional K=7, tasa 1/2).
- **v2 / v2.1-A y B (`radlink_soc_v2_top.v`):** Incorporación de FIFO híbrida con ECC Hamming **SECDED (14,9)** (`ecc_secded_14_9.v`, `frame_fifo_ecc.v`) y comparativas de área/síntesis.
- **v3 (`radlink_soc_v3_top.v`):** Cierre de timing a **50 MHz**, generador **CRC-16-CCITT FECF** (CCSDS 132.0-B) en TMR (`crc16_ccitt_tmr.v`), interfaz `spi_slave_v3_tmr.v` con inyección automática de CRC y bloque `telemetry_tmr.v`.
- **v4 (`radlink_soc_v4_top.v`):** **Self-Healing TMR (SH-TMR)** en el control de la FIFO (`frame_fifo_ecc_v4.v`) y telemetría (`telemetry_v4_tmr.v`) con realimentación desde la mayoría votada + **scrubber activo en segundo plano** sobre la matriz ECC 16×14.
- **v4.1 / v4.1b (baseline física actual):** Regiones físicas **anti-MBU** en OpenROAD mediante scripts Tcl custom inyectados en LibreLane, logrando colocación triangular con separación **> 20 µm** entre dominios redundantes (`A`, `B`, `C`).

### Métricas Baseline (SKY130 @ 50 MHz / período 20 ns)
- **Formal (`sby` / `smtbmc bitwuzla`):** 15/15 suites en `PASS` (incluyendo `fv_telemetry_v4_tmr` y `ctrl_fault_mask` en `fv_frame_fifo_ecc_v4`).
- **Timing v4 libre (sin regiones anti-MBU):** Setup WS **`+0.5251 ns`** (cierra 50 MHz).
- **Timing y físico v4.1b (triángulo anti-MBU > 20 µm):** Setup WS **`-3.8835 ns`** en el peor corner (prioridad #1 a corregir en v5), Hold WS **`+0.1082 ns`**, área de die **`121556 µm²`**, **5648 celdas**.
- **Signoff físico (SKY130 / LibreLane + OpenROAD + KLayout):** **0 DRC / 0 LVS / 0 Antenna**.

---

## 2. Arquitectura Actual (v4 — 16 módulos activos)
Top-level: `rtl/radlink_soc_v4_top.v` (mismo pinout externo que v1/v2/v3; parámetro `TMR = 1` por defecto).

```text
radlink_soc_v4_top (TMR=1)
├── u_spi   : spi_slave_v3_tmr     -> 3x spi_slave_v3 (u_lane_a/b/c) + 14x tmr_voter
├── u_crc   : crc16_ccitt_tmr      -> 3x crc16_ccitt  (u_lane_a/b/c) + 16x tmr_voter
├── u_fifo  : frame_fifo_ecc_v4    -> 3x fifo_ctrl_sh_core (u_lane_a/b/c) + 17x tmr_voter
│                                     + mem[0:15] (14b) + ecc_enc/dec_14_9 + scrubber activo
├── u_tx    : radlink_top          -> u_framer (asm_framer_tmr: u_lane_a/b/c)
│                                     + 3x bit_pipe (u_pipe_a/b/c)
│                                     + u_scrambler (scrambler_tmr: u_lane_a/b/c)
│                                     + u_conv (conv_encoder_tmr: u_lane_a/b/c)
└── u_telem : telemetry_v4_tmr     -> 3x telemetry_core_sh (u_lane_a/b/c) + 18x tmr_voter
```

### Mapa de Comandos SPI (`spi_slave_v3.v`, Modo 0: CPOL=0, CPHA=0)
| Código | Comando | Función |
| :--- | :--- | :--- |
| `0x01` | `CMD_TX_START` | Inicia trama (marca `frame_start`, reinicia CRC-16 a `0xFFFF`) y carga payload en FIFO |
| `0x02` | `CMD_TX_CONT` | Continúa cargando bytes de payload en FIFO |
| `0x03` | `CMD_READ_STATUS` | Lee `{fifo_full, fifo_empty, (seu_count != 0), fifo_count[4:0]}` |
| `0x04` | `CMD_READ_SEU` | Lee contador saturante de SEU (8 bits) |
| `0x05` | `CMD_CLEAR_SEU` | Limpia contadores/flags de telemetría SEU/MBU |
| `0x06` | `CMD_WHO_AM_I` | Devuelve `CHIP_ID = 8'h30` |
| `0x07` | `CMD_READ_MBU` | Lee contador saturante de MBU (8 bits) |
| `0x08` | `CMD_READ_CRC_HI` | Lee byte alto del CRC-16-CCITT calculado |
| `0x09` | `CMD_READ_CRC_LO` | Lee byte bajo del CRC-16-CCITT calculado |
| `0x0A` | `CMD_TX_END_CRC` | Inyecta automáticamente los 2 bytes FECF (MSB → LSB) en la FIFO |

### Lista exacta de RTL de v4 (`gds/radlink_rtl_v4.zip`)
`tmr_voter.v`, `asm_framer.v`, `asm_framer_tmr.v`, `scrambler.v`, `scrambler_tmr.v`, `conv_encoder.v`, `conv_encoder_tmr.v`, `radlink_top.v`, `ecc_secded_14_9.v`, `frame_fifo_ecc_v4.v`, `crc16_ccitt.v`, `crc16_ccitt_tmr.v`, `telemetry_v4_tmr.v`, `spi_slave_v3.v`, `spi_slave_v3_tmr.v`, `radlink_soc_v4_top.v`.

---

## 3. Reglas Críticas del Flujo (NO ROMPER)
1. **Jerarquía y atributos anti-MBU:**
   - Todo bloque triplicado **debe** conservar `(* keep_hierarchy *)` en cada instancia redundante.
   - Mantener estrictamente el esquema de nombres de instancias **`u_lane_a`**, **`u_lane_b`**, **`u_lane_c`** (y `u_pipe_a` / `u_pipe_b` / `u_pipe_c` en `radlink_top.v`) para no romper los filtros/regiones de los scripts Tcl de OpenROAD inyectados en LibreLane.
   - No aplanar jerarquías TMR en RTL ni fusionar dominios redundantes.
2. **Parámetro `TMR` dual (`TMR=1` / `TMR=0`):**
   - Cada módulo endurecido debe soportar `parameter integer TMR = 1` con rama `generate` para verificación formal de equivalencia (`TMR=1` vs `TMR=0`).
3. **Compatibilidad Verilog-2005 / OSS CAD Suite / Yosys:**
   - Usar `` `default_nettype none `` al inicio y `` `default_nettype wire `` al final de cada archivo nuevo/editado.
   - Escribir Verilog sintetizable limpio compatible con `iverilog`, `yosys`, `sby` (`smtbmc bitwuzla`) y LibreLane.
4. **Versionado de módulos y empaquetado para Colab:**
   - No sobrescribir ni romper tops/suites de versiones anteriores (`v1`–`v4`) sin acuerdo explícito; versionar los nuevos bloques (`*_v5*.v`) y generar el paquete RTL (`gds/radlink_rtl_v5.zip`) listo para subir a Google Colab.
5. **Entorno Windows PowerShell:**
   - Los comandos locales corren en Windows (PowerShell 5.1) con **OSS CAD Suite** en `PATH` (`sby`, `yosys`, `iverilog`, `vvp`).

---

## 4. Comandos de Verificación Local

### Verificación Formal (`sby` / SymbiYosys + Bitwuzla)
Ejecutar desde la raíz `C:\radlink-130` (con entorno OSS CAD Suite activo):

```powershell
# Correr una suite puntual (ejemplo v4)
sby -f formal\fv_frame_fifo_ecc_v4.sby
sby -f formal\fv_radlink_soc_v4.sby

# Correr todas las suites .sby
Get-ChildItem formal\*.sby | ForEach-Object { sby -f $_.FullName }

# Runner Python (nota: actualmente clasifica v1/v2; actualizar al sumar v3/v4/v5)
python gen\run_formal.py --only all
```

### Simulación (`iverilog` + `vvp`)
```powershell
# Ejemplo compilación y simulación SoC v3 (adaptar lista de fuentes para v4/v5)
iverilog -g2005 -o sim\radlink_soc_v3.vvp `
  rtl\tmr_voter.v rtl\asm_framer.v rtl\asm_framer_tmr.v `
  rtl\scrambler.v rtl\scrambler_tmr.v rtl\conv_encoder.v rtl\conv_encoder_tmr.v `
  rtl\radlink_top.v rtl\ecc_secded_14_9.v rtl\frame_fifo_ecc.v `
  rtl\crc16_ccitt.v rtl\crc16_ccitt_tmr.v rtl\telemetry_tmr.v `
  rtl\spi_slave_v3.v rtl\spi_slave_v3_tmr.v rtl\radlink_soc_v3_top.v `
  sim\tb_radlink_soc_v3.v
vvp sim\radlink_soc_v3.vvp
```

### Empaquetado RTL para Google Colab (LibreLane / SKY130)
```powershell
# Reempaquetar los 16 módulos de v4 (usar lista equivalente para v5)
Compress-Archive -Force -DestinationPath gds\radlink_rtl_v4.zip -Path @(
  "rtl\tmr_voter.v","rtl\asm_framer.v","rtl\asm_framer_tmr.v",
  "rtl\scrambler.v","rtl\scrambler_tmr.v","rtl\conv_encoder.v","rtl\conv_encoder_tmr.v",
  "rtl\radlink_top.v","rtl\ecc_secded_14_9.v","rtl\frame_fifo_ecc_v4.v",
  "rtl\crc16_ccitt.v","rtl\crc16_ccitt_tmr.v","rtl\telemetry_v4_tmr.v",
  "rtl\spi_slave_v3.v","rtl\spi_slave_v3_tmr.v","rtl\radlink_soc_v4_top.v"
)
```

---

## 5. Estado Pendiente / Prioridades hacia v5
- **Prioridad #1 — Cierre de Setup en colocación anti-MBU (50 MHz):** `v4` libre cierra con Setup WS `+0.5251 ns`, pero al separar dominios `A/B/C` > 20 µm en `v4.1b` el Setup WS cae a `-3.8835 ns` en el peor corner (por rutas largas hacia/desde votadores y realimentación combinacional SH-TMR / ECC). En `v5` debemos atacar ese camino crítico (p. ej. pipelining/registro de votadores, particionamiento de realimentación o ajuste de constraints/regiones) manteniendo Hold positivo y 0/0/0 DRC/LVS/Antenna.
- **Respaldo físico local (`pnr/`):** Notebook de Colab guardado en `pnr/Radlinkv3.ipynb`; mantener extraídos en `pnr/` la configuración de LibreLane y el script `.tcl` anti-MBU de OpenROAD.
- **Detalle RTL detectado en `radlink_top.v`:** conserva un registro interno `seu_count` (8 bits, sin TMR) cuya salida queda desconectada en `radlink_soc_v4_top.v` (`.seu_count()`), candidato limpio a optimizar/limpiar en v5 para reducir FFs no redundados.
