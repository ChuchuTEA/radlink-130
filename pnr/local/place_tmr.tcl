# Colocacion global con una caja por rama (reemplaza a OpenROAD.GlobalPlacement en OpenROAD 2024,
# que ignora los grupos con region). Con LibreLane actual se usa tmr_regions_v51.tcl en su lugar.
source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
read_current_odb
set block [[[ord::get_db] getChip] getBlock]
set dbu [expr {double([$block getDbUnitsPerMicron])}]
set core [$block getCoreArea]
set x0 [expr {[$core xMin]/$dbu}]; set y0 [expr {[$core yMin]/$dbu}]
set w  [expr {[$core xMax]/$dbu - $x0}]; set h [expr {[$core yMax]/$dbu - $y0}]
# Tres columnas abajo y la logica compartida arriba. Formato: {ax0 ay0 ax1 ay1 b... c...} en fraccion del nucleo
set cajas {0.02 0.02 0.30 0.55  0.373 0.02 0.653 0.55  0.726 0.02 0.98 0.60}
if {[info exists ::env(TMR_CAJAS)]} { set cajas $::env(TMR_CAJAS) }

set cells {}; array set id {}
foreach i [$block getInsts] {
    if {[$i isFixed]} continue
    set n [$i getName]; set g 3
    foreach {l k} {a 0 b 1 c 2} { if {[string match "*u_lane_$l*" $n] || [string match "*u_pipe_$l*" $n]} { set g $k } }
    set id($n) [llength $cells]
    lappend cells [list $i [expr {[[$i getMaster] getWidth]/$dbu}] $g]
    incr cuenta($g)
}
puts ">>> Celdas por rama: a=$cuenta(0) b=$cuenta(1) c=$cuenta(2) | compartidas=$cuenta(3)"
if {$cuenta(0) != $cuenta(1) || $cuenta(1) != $cuenta(2)} { error "Las ramas no tienen la misma cantidad de celdas" }
set nets {}; set np 0
foreach net [$block getNets] {
    if {[$net getSigType] in {POWER GROUND CLOCK} || [$net getName] eq $::env(CLOCK_PORT)} continue
    set pins {}
    foreach it [$net getITerms] {
        set n [[$it getInst] getName]
        if {[info exists id($n)]} { lappend pins "$id($n) 0 0" }
    }
    foreach bt [$net getBTerms] {
        lassign [$bt getFirstPinLocation] ok px py
        if {$ok} { lappend pins "-1 [expr {$px/$dbu}] [expr {$py/$dbu}]" }
    }
    if {[llength $pins] > 1} { lappend nets $pins; incr np [llength $pins] }
}
set in $::env(STEP_DIR)/colocar.in; set out $::env(STEP_DIR)/colocar.out
set f [open $in w]
puts $f "[llength $cells] [llength $nets] $np [expr {$::env(PL_TARGET_DENSITY_PCT)/100.0}]"
puts $f "$x0 $y0 [expr {$x0+$w}] [expr {$y0+$h}]"
foreach {a b c d} $cajas { puts $f "[expr {$x0+$w*$a}] [expr {$y0+$h*$b}] [expr {$x0+$w*$c}] [expr {$y0+$h*$d}]" }
foreach c $cells {
    set g [lindex $c 2]
    if {$g < 3 && [info exists ::env(TMR_BORDE)] && [string match *__df* [[[lindex $c 0] getMaster] getName]]} { incr g 10 }
    puts $f "[lindex $c 1] $g"
}
foreach n $nets { puts $f "[llength $n] [join $n { }]" }
close $f
puts [exec $::env(PLACE_TMR_BIN) $in $out 600 2>@1]
set f [open $out]
foreach c $cells {
    lassign [gets $f] x y
    set i [lindex $c 0]
    $i setOrient R0
    $i setLocation [expr {int($x*$dbu)}] [expr {int($y*$dbu)}]
    $i setPlacementStatus PLACED
}
close $f
write_views
report_design_area_metrics
