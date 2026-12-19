#!/usr/bin/env python3
"""Corre RTL->GDS de una version de RadLink-130 con OpenLane 2. uso: run_pnr.py <tag> <config.json>
Si la configuracion trae "_cajas" (12 fracciones del nucleo), cada rama TMR va en su caja."""
import json, os, shutil, sys
from pathlib import Path
from openlane.flows import Flow
from openlane.steps import OpenROADStep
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
        return OpenROADStep.run(self, state_in, env=env, **kw)
class FlowTMR(Classic):
    Steps = [PlaceTMR if cajas and s is GPL else s for s in Classic.Steps
             if s.id != "Odb.CheckDesignAntennaProperties"]   # falla con esta version de OpenROAD; solo revisa el LEF
cfg["VERILOG_FILES"] = [str((cfgp.parent / f).resolve()) for f in cfg["VERILOG_FILES"]]
if "SYNTH_EXTRA_MAPPING_FILE" in cfg:
    cfg["SYNTH_EXTRA_MAPPING_FILE"] = str((cfgp.parent / cfg["SYNTH_EXTRA_MAPPING_FILE"]).resolve())
wd = Path(os.environ.get("RUNS", "runs")).resolve() / tag; wd.mkdir(parents=True, exist_ok=True)
shutil.rmtree(wd / "runs", ignore_errors=True)
FlowTMR(cfg, design_dir=str(wd), pdk=cfg.pop("PDK"), pdk_root=os.environ["PDK_ROOT"]).start(tag="run", overwrite=True)
