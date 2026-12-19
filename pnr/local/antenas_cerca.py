#!/usr/bin/env python3
"""antenas_cerca.py <ruteado.def> <reporte>: revisa antenas con los limites de SKY130 al 65 %, para ver que redes pasan justo."""
import os, subprocess, sys, tempfile
from pathlib import Path
T = Path(os.environ["PDK_ROOT"]) / "sky130A/libs.ref/sky130_fd_sc_hd"
viejo, nuevo = ("( 0 400 ) ( 0.0125 400 ) ( 0.0225 2609 ) ( 22.5 11600 )", "( 0 260 ) ( 0.0125 260 ) ( 0.0225 1695 ) ( 22.5 7540 )")
with tempfile.TemporaryDirectory() as w:
    t = (T / "techlef/sky130_fd_sc_hd__nom.tlef").read_text(); assert viejo in t
    Path(w, "t.tlef").write_text(t.replace(viejo, nuevo))
    Path(w, "c.tcl").write_text(f"read_lef {w}/t.tlef\nread_lef {T}/lef/sky130_fd_sc_hd.lef\nread_lef {T}/lef/sky130_ef_sc_hd.lef\n"
                                f"read_def {Path(sys.argv[1]).resolve()}\ncheck_antennas -report_file {Path(sys.argv[2]).resolve()}\n")
    print(subprocess.run(["openroad", "-exit", "-no_splash", f"{w}/c.tcl"], capture_output=True, text=True).stdout.strip().splitlines()[-1])
