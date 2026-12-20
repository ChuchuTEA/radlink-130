"""RadLink-130 v5.2 en LibreLane (Colab o local), SKY130A a 50 MHz: tres ramas en columnas y la memoria arriba.

    python pnr/run_v52.py [carpeta de trabajo]

Segunda opinion del layout publicado, que se hizo con pnr/local.
"""
import json
import subprocess
import sys
from pathlib import Path

from librelane.flows import Flow
from librelane.steps import OpenROADStep

AQUI = Path(__file__).resolve().parent
Classic = Flow.factory.get("Classic")
COLUMNAS = (0.012, 0.280, 0.366, 0.634, 0.720, 0.988)     # una por rama, en fraccion del nucleo; pasillos de unos 40 um


class RegionesV52(OpenROADStep):
    id = "Custom.RegionesV52"
    name = "Una region por rama (v5.2)"

    def get_script_path(self):
        return str(AQUI / "tmr_regions_v52.tcl")


class Amplificadores(OpenROADStep):
    """Los repetidores que agrega el flujo vuelven a la zona de su rama: si no, quedan pegados a otra."""
    id = "Custom.Amplificadores"
    name = "Amplificadores a su rama"

    def get_script_path(self):
        return str(AQUI / "local/lane_buffers.tcl")

    def run(self, state_in, **kw):
        kw, env = self.extract_env(kw)
        env["LANE_COLUMNS"], env["LANE_TOP"] = " ".join(map(str, COLUMNAS)), "0.76"
        return super().run(state_in, env=env, **kw)


def pasos():
    ruteo = next(s for s in Classic.Steps if s.id == "OpenROAD.GlobalRouting")
    for s in Classic.Steps:
        if s.id == "OpenROAD.GlobalPlacement":
            yield RegionesV52
        yield s
        if s.id in ("OpenROAD.RepairDesignPostGPL", "OpenROAD.ResizerTimingPostCTS"):
            yield Amplificadores
        if s.id == "OpenROAD.RepairDesignPostGRT":         # agrega repetidores: se acomodan y se vuelve a planear el ruteo
            yield from (Amplificadores, ruteo)


class FlujoV52(Classic):
    Steps = list(pasos())


def config() -> dict:
    base = json.loads((AQUI / "local/config_v52.json").read_text(encoding="utf-8"))
    cfg = {k: base[k] for k in ("PDK", "CLOCK_PORT", "CLOCK_PERIOD", "SYNTH_PARAMETERS", "DESIGN_NAME", "SYNTH_STRATEGY",
                                "EXTRA_EXCLUDED_CELLS")}
    # El colocador de LibreLane usa mas cable que el de pnr/local: en el chip chico (24,9 %) se congestiona
    cfg.update({"FP_CORE_UTIL": 22, "FP_ASPECT_RATIO": 2.0, "PL_TARGET_DENSITY_PCT": 36})
    cfg["VERILOG_FILES"] = [str((AQUI / "local" / f).resolve()) for f in base["VERILOG_FILES"]]
    cfg["SYNTH_EXTRA_MAPPING_FILE"] = str(AQUI / "maj3_map_v51.v")
    cfg["SYNTH_HIERARCHY_MODE"] = "deferred_flatten"
    cfg["PL_RESIZER_HOLD_SLACK_MARGIN"] = 0.15
    # Los cables del voto cruzan las tres ramas. Sin repartir amplificadores no cierra: la primera corrida dio -1,19 ns
    cfg.update({"DESIGN_REPAIR_MAX_WIRE_LENGTH": 220, "DESIGN_REPAIR_MAX_SLEW_PCT": 60, "DESIGN_REPAIR_MAX_CAP_PCT": 50,
                "RUN_POST_GRT_DESIGN_REPAIR": True, "GRT_DESIGN_REPAIR_MAX_SLEW_PCT": 40, "GRT_DESIGN_REPAIR_MAX_CAP_PCT": 40,})
    return cfg


def correr(trabajo: Path, pdk_root: str | None = None, hasta: str | None = None) -> Path:
    trabajo.mkdir(parents=True, exist_ok=True)
    extra = {"pdk_root": pdk_root} if pdk_root else {}
    FlujoV52(config(), design_dir=str(trabajo), **extra).start(tag="v52", overwrite=True, to=hasta)
    final = trabajo / "runs/v52/final"
    for d in final.glob("def/*.def"):
        print(subprocess.run([sys.executable, str(AQUI / "local/auditar_def.py"), str(d)], capture_output=True, text=True).stdout)
    return final


if __name__ == "__main__":
    correr(Path(sys.argv[1] if len(sys.argv) > 1 else "corrida_v52").resolve())
