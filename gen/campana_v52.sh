#!/usr/bin/env bash
# Golpes y pulsos sobre el circuito de compuertas de la v5.2: un golpe por flip-flop y un pulso por compuerta.
#   bash gen/campana_v52.sh <netlist.v> <carpeta con los modelos Verilog de sky130_fd_sc_hd> <carpeta de salida>
# Tarda alrededor de una hora en dos nucleos.
set -e
N=$(realpath "$1"); V=$(realpath "$2"); S=$(realpath -m "$3"); mkdir -p "$S"; cd "$(dirname "$0")/.."
python3 gen/gen_gls_v52.py "$N"; python3 gen/gen_set_v52.py "$N"
for t in tb_gls_v52 tb_set_v52; do iverilog -g2012 -DFUNCTIONAL -DUNIT_DELAY='#0' -s $t -o "$S/$t.vvp" "$V/primitives.v" "$V/sky130_fd_sc_hd.v" "$N" sim/$t.v; done
n=$(grep -oE "N_SITES = [0-9]+" sim/set_sites_v52.vh | grep -oE "[0-9]+$"); h=$((n / 2)); cp sim/set_sites_v52.csv "$S"
(vvp -n "$S/tb_gls_v52.vvp" > "$S/golpes.log"; vvp -n "$S/tb_set_v52.vvp" +desde=0 +sitios=$h > "$S/pulsos1.log") &
vvp -n "$S/tb_set_v52.vvp" +desde=$h > "$S/pulsos2.log" &
wait; tail -n 3 "$S"/*.log
