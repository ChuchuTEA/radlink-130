# Retoques sobre el circuito ya colocado, a partir de lo que quedo fuera de limite en la corrida anterior.
#   fuerte <celda> <pin>   la salida es debil: un buffer grande al lado y otro a mitad de camino
#   medio  <celda> <pin>   la red es larga: los destinos lejanos pasan por un buffer a mitad de camino
#   diodo  <celda> <pin>   riesgo de antena: un diodo junto a la entrada
#   hold   <celda> <pin>   el dato llega antes de tiempo: una celda de retardo junto a la entrada
source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
read_current_odb
set db [ord::get_db]; set block [[$db getChip] getBlock]; set k 0
proc centro {t} { set b [[$t getInst] getBBox]; list [expr {([$b xMin]+[$b xMax])/2}] [expr {([$b yMin]+[$b yMax])/2}] }
proc poner {tipo x y} {
    global db block k
    set i [odb::dbInst_create $block [$db findMaster sky130_fd_sc_hd__$tipo] eco${::v}_[incr k]]
    $i setOrigin [expr {int($x)}] [expr {int($y)}]; $i setPlacementStatus PLACED; return $i
}
# Pasa los destinos a un buffer ubicado a la fraccion f del camino hacia el centro de esos destinos
proc intercalar {sal destinos f tipo} {
    global block k
    lassign [centro $sal] x0 y0; set sx 0; set sy 0; set n [llength $destinos]
    foreach t $destinos { lassign [centro $t] x y; set sx [expr {$sx+$x}]; set sy [expr {$sy+$y}] }
    set b [poner $tipo [expr {$x0+$f*($sx/$n-$x0)}] [expr {$y0+$f*($sy/$n-$y0)}]]
    set nueva [odb::dbNet_create $block eco${::v}_net_$k]
    foreach t $destinos { $t disconnect; $t connect $nueva }
    [$b findITerm A] connect [$sal getNet]; [$b findITerm X] connect $nueva
    return [$b findITerm X]
}
proc lejanos {sal} {
    lassign [centro $sal] x0 y0; set l {}
    foreach t [[$sal getNet] getITerms] { if {![$t isOutputSignal]} { lassign [centro $t] x y; lappend l [list [expr {abs($x-$x0)+abs($y-$y0)}] $t] } }
    set l [lsort -integer -decreasing -index 0 $l]; set d {}
    foreach e [lrange $l 0 [expr {([llength $l]-1)/2}]] { lappend d [lindex $e 1] }
    return $d
}
proc todos {sal} { set d {}; foreach t [[$sal getNet] getITerms] { if {![$t isOutputSignal]} { lappend d $t } }; return $d }

# repair_antennas numera los diodos desde 1: los que ya estan se renombran para que no choquen
set v $::env(ECO_VUELTA)
foreach i [$block getInsts] { if {[regexp {^ANTENNA_(\d+)$} [$i getName] - num]} { $i rename ANTENNA_p${v}_$num } }
set f [open $::env(ECO_LISTA)]; array set n {fuerte 0 medio 0 diodo 0 hold 0 omitido 0}
foreach linea [split [string trim [read $f]] "\n"] {
    lassign $linea que celda pin
    set i [$block findInst $celda]
    if {$i eq "NULL"} { set i [$block findInst [string map {\[ \\\[ \] \\\]} $celda]] }
    if {$i eq "NULL"} { puts "no existe: $celda"; incr n(omitido); continue }
    set t [$i findITerm $pin]
    if {[$t getNet] eq "NULL"} { incr n(omitido); continue }
    switch $que {
        fuerte { set s [intercalar $t [todos $t] 0.05 buf_8]; intercalar $s [lejanos $s] 0.5 buf_8 }
        medio  { intercalar $t [lejanos $t] 0.5 buf_8 }
        hold   { foreach s [[$t getNet] getITerms] { if {[$s isOutputSignal]} break }; intercalar $s [list $t] 1.0 dlygate4sd3_1 }
        diodo  { lassign [centro $t] x y; [[poner diode_2 $x $y] findITerm DIODE] connect [$t getNet] }
    }
    incr n($que)
}
close $f; puts ">>> ECO: [array get n]"
source $::env(SCRIPTS_DIR)/openroad/common/dpl.tcl
source $::env(SCRIPTS_DIR)/openroad/common/grt.tcl
repair_antennas "[lindex [split $::env(DIODE_CELL) /] 0]" -iterations $::env(GRT_ANTENNA_ITERS) -ratio_margin $::env(GRT_ANTENNA_MARGIN)
source $::env(SCRIPTS_DIR)/openroad/common/dpl.tcl
source $::env(SCRIPTS_DIR)/openroad/common/grt.tcl
write_views
report_design_area_metrics
