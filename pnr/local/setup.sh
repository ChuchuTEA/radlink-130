#!/usr/bin/env bash
# Instala en ~/radlink-eda el flujo RTL -> GDS que se uso desde la v5.1. Linux x86-64, sin root ni Nix.
# Descarga unos 2 GB (el PDK ocupa 9 GB descomprimido).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); D=${EDA:-$HOME/radlink-eda}; mkdir -p "$D/bin" "$D/dl"; cd "$D"
export MAMBA_ROOT_PREFIX=$D/mm
command -v micromamba >/dev/null || { echo "Falta micromamba: https://mamba.readthedocs.io"; exit 1; }
mk() { micromamba create -y -q --override-channels --channel-priority flexible -n "$@"; }
mk or  -c litex-hub -c anaconda -c conda-forge openroad=2.0_12381_g01bba3695 python=3.10
mk ys  -c litex-hub -c anaconda -c conda-forge yosys=0.38_93_g84116c9a3
mk eda -c conda-forge python=3.11 magic=8.3.678 netgen-lvs=1.5.337 klayout iverilog verilator yosys
"$D/mm/envs/or/bin/python" -m pip install -q click rich pyyaml
[ -d pdk ] || { curl -L -o dl/pdk.tar.bz2 https://conda.anaconda.org/litex-hub/noarch/open_pdks.sky130a-1.0.471_0_g97d0844-20240223_100318.tar.bz2; mkdir pdk; tar xjf dl/pdk.tar.bz2 -C pdk; }
"$D/mm/envs/eda/bin/python" -m venv ol
ol/bin/pip install -q klayout==0.28.17.post1
ol/bin/pip install -q --no-deps openlane==2.0.0b17
ol/bin/pip install -q "click>=8,<9" "cloup>=1.0.1,<2" "pyyaml<7" "rich>=12,<13" "volare>=0.16" lxml "deprecated<2" "immutabledict<3" "libparse>=0.3.1,<1" psutil "httpx<0.28" "ioplace-parser~=0.1.0"
patch -N -p1 -d "$(ol/bin/python -c 'import openlane,os;print(os.path.dirname(openlane.__file__))')/scripts/yosys" < "$HERE/synthesize.patch" || true
w() { printf '#!/bin/bash\nunset PYTHONPATH PYTHONHOME LD_LIBRARY_PATH\nexport PATH=%s:$PATH\nexec %s/%s "$@"\n' "$D/mm/envs/$2/bin" "$D/mm/envs/$2/bin" "$1" > "bin/$1"; chmod +x "bin/$1"; }
w openroad or; w sta or
for t in yosys yosys-abc; do w $t ys; done
for t in magic netgen klayout iverilog vvp verilator; do w $t eda; done
for p in place_tmr place_parts; do gcc -O3 -march=x86-64-v3 -ffast-math -o bin/$p "$HERE/$p.c" -lm; done
cat > env.sh <<X
export PATH=$D/bin:\$PATH PDK_ROOT=$D/pdk/share/pdk PDK=sky130A
export PLACE_TMR_BIN=$D/bin/place_tmr PLACE_TMR_TCL=$HERE/place_tmr.tcl PLACE_PARTS_BIN=$D/bin/place_parts
X
echo "Listo. Para correr la v5.2:  source $D/env.sh && $D/ol/bin/python $HERE/run_pnr.py v52 $HERE/config_v52.json"
echo "La v5.3 se hace con LibreLane: pnr/run_v53.py"
echo "Si quedan antenas despues del ruteo: diodos_finales.py arma la lista de diodos y diodos_finales.tcl la aplica (la usada: diodos_v52.txt)"
