"""RadLink-130 v5.1 en LibreLane (Colab o local), SKY130A a 50 MHz, con cada rama en su columna.

    python pnr/run_v51.py [carpeta de trabajo]

Segunda opinion del layout publicado, que se hizo con pnr/local. Corrido completo con LibreLane 3.0.19 el 19/12/2026
(31 min en Colab): setup +1,89 ns en el peor caso, DRC, LVS y antenas en 0. Ver pnr/resultados/README.md. Cambios respecto de la v5.0:
  - se excluyen las celdas de retardo clkdlybuf4s25/50, que la herramienta usaba como amplificadores;
  - los votadores usan la celda de mayoria de la biblioteca;
  - las ramas van en columnas y no en triangulo.
"""
import json
import subprocess
import sys
from pathlib import Path

from librelane.flows import Flow
from librelane.steps import OpenROADStep

AQUI = Path(__file__).resolve().parent
Classic = Flow.factory.get("Classic")


class RegionesV51(OpenROADStep):
    id = "Custom.RegionesV51"
    name = "Una region por rama (v5.1)"

    def get_script_path(self):
        return str(AQUI / "tmr_regions_v51.tcl")


class FlujoV51(Classic):
    Steps = [p for s in Classic.Steps for p in ([RegionesV51, s] if s.id == "OpenROAD.GlobalPlacement" else [s])]


def config() -> dict:
    base = json.loads((AQUI / "local/config_v51.json").read_text(encoding="utf-8"))
    cfg = {k: base[k] for k in ("PDK", "CLOCK_PORT", "CLOCK_PERIOD", "SYNTH_PARAMETERS", "DESIGN_NAME", "SYNTH_STRATEGY",
                                "EXTRA_EXCLUDED_CELLS", "FP_CORE_UTIL", "PL_TARGET_DENSITY_PCT")}
    cfg["VERILOG_FILES"] = [str((AQUI / "local" / f).resolve()) for f in base["VERILOG_FILES"]]
    cfg["SYNTH_EXTRA_MAPPING_FILE"] = str(AQUI / "maj3_map_v51.v")
    cfg["SYNTH_HIERARCHY_MODE"] = "deferred_flatten"
    cfg["PL_RESIZER_HOLD_SLACK_MARGIN"] = 0.15
    return cfg


def correr(trabajo: Path, pdk_root: str | None = None, hasta: str | None = None) -> Path:
    trabajo.mkdir(parents=True, exist_ok=True)
    extra = {"pdk_root": pdk_root} if pdk_root else {}
    FlujoV51(config(), design_dir=str(trabajo), **extra).start(tag="v51", overwrite=True, to=hasta)
    final = trabajo / "runs/v51/final"
    for d in final.glob("def/*.def"):
        print(subprocess.run([sys.executable, str(AQUI / "local/auditar_def.py"), str(d)], capture_output=True, text=True).stdout)
    return final


if __name__ == "__main__":
    correr(Path(sys.argv[1] if len(sys.argv) > 1 else "corrida_v51").resolve())
