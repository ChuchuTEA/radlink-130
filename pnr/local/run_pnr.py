#!/usr/bin/env python3
"""Corre RTL->GDS de una version de RadLink-130 con OpenLane 2. uso: run_pnr.py <tag> <config.json> [paso inicial o -] [paso final]
Si la configuracion trae "_cajas" (12 fracciones del nucleo), cada rama TMR va en su caja.
v5.3: si trae "_parts", el chip esta hecho de partes: cada una va en su caja (place_parts.tcl), tiene su propio arbol de reloj
(cts_parts.tcl) y recupera los amplificadores que le agrega el flujo (part_buffers.tcl)."""
import json, os, shutil, sys
from pathlib import Path
from openlane.flows import Flow
from openlane.steps import OpenROADStep
os.environ["PATH"] = os.path.dirname(sys.executable) + os.pathsep + os.environ["PATH"]   # los pasos de KLayout llaman a python3
tag, cfgp = sys.argv[1], Path(sys.argv[2]).resolve()
raw = json.loads(cfgp.read_text()); cajas = raw.get("_cajas")
cfg = {k: v for k, v in raw.items() if not k.startswith("_")}
Classic = Flow.factory.get("Classic")
GPL = next(s for s in Classic.Steps if s.id == "OpenROAD.GlobalPlacement")
class PlaceTMR(GPL):
    id = "Custom.PlaceTMR"; name = "Colocacion con una caja por rama TMR"
    def get_script_path(self): return os.environ["PLACE_TMR_TCL"]
    def run(self, state_in, **kw):
        kw, env = self.extract_env(kw); env["TMR_CAJAS"] = " ".join(map(str, cajas)); env["PLACE_TMR_BIN"] = os.environ["PLACE_TMR_BIN"]
        if "_borde" in raw: env["TMR_BORDE"] = str(raw["_borde"])
        return OpenROADStep.run(self, state_in, env=env, **kw)
GRT = next(s for s in Classic.Steps if s.id == "OpenROAD.GlobalRouting")
DRT = next(s for s in Classic.Steps if s.id == "OpenROAD.DetailedRouting")
RDP = next(s for s in Classic.Steps if s.id == "OpenROAD.RepairDesignPostGRT")
def eco(vuelta, lista):                                          # un paso por lista de retoques, en orden
    class ECO(RDP):
        id = f"Custom.ECO{vuelta}"; name = f"Retoques, vuelta {vuelta}"
        def get_script_path(self): return str(Path(__file__).resolve().parent / "eco.tcl")
        def run(self, state_in, **kw):
            kw, env = self.extract_env(kw); env["ECO_LISTA"] = str((cfgp.parent / lista).resolve()); env["ECO_VUELTA"] = str(vuelta)
            return OpenROADStep.run(self, state_in, env=env, **kw)
    return ECO
class LaneBuffers(RDP):                                        # cada amplificador agregado vuelve a la zona de su rama
    id = "Custom.LaneBuffers"; name = "Amplificadores a su rama"
    def get_script_path(self): return str(Path(__file__).resolve().parent / "lane_buffers.tcl")
    def run(self, state_in, **kw):
        kw, env = self.extract_env(kw); c = cajas
        env["LANE_COLUMNS"] = " ".join(map(str, (c[0], c[2], c[4], c[6], c[8], c[10]))); env["LANE_TOP"] = str(min(c[3], c[7], c[11]))
        return OpenROADStep.run(self, state_in, env=env, **kw)
def con_partes(base, ident, nombre, tcl):                        # un paso que recibe la lista de partes
    class Paso(base):
        id = ident; name = nombre
        def get_script_path(self): return str(Path(__file__).resolve().parent / tcl)
        def run(self, state_in, **kw):
            kw, env = self.extract_env(kw); env["PARTS"] = " ".join(str(x) for p in raw["_parts"] for x in p)
            env["PLACE_PARTS_BIN"] = os.environ.get("PLACE_PARTS_BIN", "place_parts"); env["CTS_CHAIN"] = str(raw.get("_cts_chain", "")); env["PARTS_TCL"] = str(Path(__file__).resolve().parent / "parts.tcl")
            return OpenROADStep.run(self, state_in, env=env, **kw)
    return Paso
CTS = next(s for s in Classic.Steps if s.id == "OpenROAD.CTS")
if raw.get("_parts"):
    PlaceTMR = con_partes(GPL, "Custom.PlaceParts", "Colocacion con una caja por parte", "place_parts.tcl"); cajas = True
    LaneBuffers = con_partes(RDP, "Custom.PartBuffers", "Amplificadores a su parte", "part_buffers.tcl")
    CTSParts = con_partes(CTS, "Custom.CTSParts", "Un arbol de reloj por parte", "cts_parts.tcl")
pasos = []
for s in Classic.Steps:
    if s.id == "Odb.CheckDesignAntennaProperties": continue   # falla con esta version de OpenROAD; solo revisa el LEF
    # El control de antenas sobre las guias de ruteo a veces aborta (ODB-0390). El que vale es el de despues del ruteo.
    if s.id == "OpenROAD.RepairAntennas" and raw.get("_sin_control_grt"): s = type("SinControl", (s,), {"Steps": s.Steps[:1]})
    if s is DRT: pasos += [p for n, l in enumerate(raw.get("_eco", []), 1) for p in ([eco(n, l), LaneBuffers, GRT] if raw.get("_amplificadores") and not raw.get("_parts") else [eco(n, l)])]
    pasos.append(PlaceTMR if cajas and s is GPL else CTSParts if raw.get("_parts") and s is CTS else s)
    if raw.get("_amplificadores") and s.id == "OpenROAD.ResizerTimingPostCTS": pasos.append(LaneBuffers)
    if raw.get("_amplificadores") and s is RDP and raw.get("RUN_POST_GRT_DESIGN_REPAIR"): pasos += [LaneBuffers, GRT]
class FlowTMR(Classic):
    Steps = pasos
    gating_config_vars = {k: v for k, v in Classic.gating_config_vars.items() if any(s.id == k for s in pasos)}
cfg["VERILOG_FILES"] = [str((cfgp.parent / f).resolve()) for f in cfg["VERILOG_FILES"]]
if "SYNTH_EXTRA_MAPPING_FILE" in cfg:
    cfg["SYNTH_EXTRA_MAPPING_FILE"] = str((cfgp.parent / cfg["SYNTH_EXTRA_MAPPING_FILE"]).resolve())
wd = Path(os.environ.get("RUNS", "runs")).resolve() / tag; wd.mkdir(parents=True, exist_ok=True)
desde = sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] != "-" else None       # retoma una corrida interrumpida
hasta = sys.argv[4] if len(sys.argv) > 4 else None       # y donde parar
if not desde: shutil.rmtree(wd / "runs", ignore_errors=True)
FlowTMR(cfg, design_dir=str(wd), pdk=cfg.pop("PDK"), pdk_root=os.environ["PDK_ROOT"]).start(tag="run", overwrite=not desde, frm=desde, to=hasta)
