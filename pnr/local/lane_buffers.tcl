# Lleva a la zona de su rama los amplificadores que agrego el flujo (repetidores, reloj, hold). Sin esto quedan donde
# al ruteo le conviene, muchas veces adentro de otra rama, y una particula ahi tocaria dos ramas a la vez.
# Sirve para OpenLane 2 y para LibreLane. LANE_COLUMNS: {ax0 ax1 bx0 bx1 cx0 cx1} en fraccion del nucleo; LANE_TOP: altura
source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
if {[info procs read_current_odb] ne ""} { read_current_odb } else { read_db $::env(CURRENT_ODB) }
set block [[[ord::get_db] getChip] getBlock]
set core [$block getCoreArea]
set x0 [$core xMin]; set y0 [$core yMin]; set w [expr {[$core xMax] - $x0}]; set h [expr {[$core yMax] - $y0}]
set dbu [expr {double([$block getDbUnitsPerMicron])}]
lassign $::env(LANE_COLUMNS) L(a) R(a) L(b) R(b) L(c) R(c)

proc lane_by_name {n} { foreach l {a b c} { if {[string match "*u_lane_$l*" $n]} { return $l } }; return "" }
# Cargas de adorno del reloj (clkload): no manejan nada, asi que no deciden de que rama es quien las maneja
proc sin_salida {i} { foreach t [$i getITerms] { if {[$t isOutputSignal] && [$t getNet] ne "NULL" && [llength [[$t getNet] getITerms]] > 1} { return 0 } }; return 1 }
array set lane {}; set loose {}
foreach i [$block getInsts] {
    set n [$i getName]
    if {[set l [lane_by_name $n]] ne ""} { set lane($n) $l } elseif {![regexp {diode|tap|decap|fill} [[$i getMaster] getName]]} { lappend loose $i }     ;# los del reloj vienen fijos, pero tambien van
}
# Una celda suelta es de la rama que la lee, si es una sola; si no, de la que la maneja (igual que tools/lanecheck.py)
set again 1
while {$again} {
    set again 0; set rest {}
    foreach i $loose {
        set src {}; set dst {}
        foreach t [$i getITerms] {
            set net [$t getNet]
            if {$net eq "NULL" || [$net getSigType] in {POWER GROUND}} continue
            if {[$t isOutputSignal]} {
                if {[llength [$net getBTerms]]} { lappend dst "" }
                foreach u [$net getITerms] { if {![$u isOutputSignal] && ![string match *diode* [[[$u getInst] getMaster] getName]] && !([string match *clk* [[[$u getInst] getMaster] getName]] && [sin_salida [$u getInst]])} { set m [[$u getInst] getName]; lappend dst [expr {[info exists lane($m)] ? $lane($m) : ""}] } }
            } else {
                if {[llength [$net getBTerms]]} { lappend src "" }
                foreach u [$net getITerms] { if {[$u isOutputSignal]} { set m [[$u getInst] getName]; lappend src [expr {[info exists lane($m)] ? $lane($m) : ""}] } }
            }
        }
        set got ""
        foreach s [list [lsort -unique $dst] [lsort -unique $src]] { if {[llength $s] == 1 && [lindex $s 0] ne ""} { set got [lindex $s 0]; break } }
        if {$got ne ""} { set lane([$i getName]) $got; set again 1; lappend mine [list $i $got] } else { lappend rest $i }
    }
    set loose $rest
}
# Con LibreLane las ramas son regiones y el colocador saca de ellas a toda celda ajena: cada amplificador entra al grupo de su rama
foreach g [$block getGroups] { foreach l {a b c} { if {[string match "*lane_${l}_grp" [$g getName]]} { set grupo($l) $g } } }
if {[info exists grupo(a)]} { foreach m $mine { $grupo([lindex $m 1]) addInst [lindex $m 0] } }
set moved 0; set far 0.0
set top [expr {int($y0 + $h * $::env(LANE_TOP))}]
foreach m $mine {
    lassign $m i l
    set b [$i getBBox]; set x [$b xMin]; set y [$b yMin]
    set lo [expr {int($x0 + $w * $L($l))}]; set hi [expr {int($x0 + $w * $R($l)) - [[$i getMaster] getWidth]}]
    set nx [expr {min(max($x, $lo), $hi)}]; set ny [expr {min($y, $top - [[$i getMaster] getHeight])}]
    if {$nx != $x || $ny != $y} { incr moved; set far [expr {max($far, (abs($nx - $x) + abs($ny - $y)) / $dbu)}]; $i setPlacementStatus PLACED; $i setLocation $nx $ny }
}
# Lo compartido (arbol de reloj, pines, votador final) tampoco puede quedar pegado a dos ramas, pero no es de ninguna: no se toca
puts ">>> amplificadores de una rama: [llength $mine], movidos a su zona: $moved (el que mas, [format %.0f $far] um); compartidos: [llength $loose]"
if {[info exists ::env(DPL_CELL_PADDING)]} { set_placement_padding -global -right $::env(DPL_CELL_PADDING) -left 0 }
detailed_placement
check_placement -verbose
write_views
