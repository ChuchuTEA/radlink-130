# v5.3: takes back to the box of their part the buffers that the flow added (repeaters, clock, hold). Without this they stay where the routing
# likes them best, often inside another part, and one particle there would touch two parts at once.
# PARTS: as in place_parts.tcl. The rule is the one of tools/lanecheck.py: a loose cell belongs to the part that reads it, if only one does; if not, to
# the one that drives it.
source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
if {[info procs read_current_odb] ne ""} { read_current_odb } else { read_db $::env(CURRENT_ODB) }
set block [[[ord::get_db] getChip] getBlock]
set dbu [expr {double([$block getDbUnitsPerMicron])}]
set parts $::env(PARTS)
array set box {}
foreach {name text x0 y0 x1 y1 u} $parts { set box($name) [list $x0 $y0 $x1 $y1] }
proc part_by_name {n} { global parts; set n [string map {\\ {}} $n]; foreach {name text x0 y0 x1 y1 u} $parts { if {[string first $text $n] >= 0} { return $name } }; return "" }
# Dummy loads of the clock (clkload) drive nothing, so they do not decide to whom their driver belongs
proc drives_nothing {i} { foreach t [$i getITerms] { if {[$t isOutputSignal] && [$t getNet] ne "NULL" && [llength [[$t getNet] getITerms]] > 1} { return 0 } }; return 1 }
array set part {}; set loose {}; set mine {}
foreach i [$block getInsts] {
    set n [$i getName]
    if {[set l [part_by_name $n]] ne ""} { set part($n) $l; lappend mine [list $i $l] } elseif {![regexp {diode|tap|decap|fill} [[$i getMaster] getName]]} { lappend loose $i }
}
set named [llength $mine]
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
                foreach u [$net getITerms] { if {![$u isOutputSignal] && ![string match *diode* [[[$u getInst] getMaster] getName]] && !([string match *clk* [[[$u getInst] getMaster] getName]] && [drives_nothing [$u getInst]])} { set m [[$u getInst] getName]; lappend dst [expr {[info exists part($m)] ? $part($m) : ""}] } }
            } else {
                if {[llength [$net getBTerms]]} { lappend src "" }
                foreach u [$net getITerms] { if {[$u isOutputSignal]} { set m [[$u getInst] getName]; lappend src [expr {[info exists part($m)] ? $part($m) : ""}] } }
            }
        }
        set got ""
        foreach s [list [lsort -unique $dst] [lsort -unique $src]] { if {[llength $s] == 1 && [lindex $s 0] ne ""} { set got [lindex $s 0]; break } }
        if {$got ne ""} { set part([$i getName]) $got; set again 1; lappend mine [list $i $got] } else { lappend rest $i }
    }
    set loose $rest
}
# PART_MARGIN: how far from the side walls of the box. When many buffers want the same edge, detailed_placement pushes them along the row, and some went out
set margin [expr {[info exists ::env(PART_MARGIN)] ? $::env(PART_MARGIN) : 0}]
set moved 0; set far 0.0
foreach m $mine {
    lassign $m i l
    lassign $box($l) x0 y0 x1 y1
    set b [$i getBBox]; set x [$b xMin]; set y [$b yMin]; set M [$i getMaster]
    if {$x >= $x0*$dbu && $x + [$M getWidth] <= $x1*$dbu && $y >= $y0*$dbu && $y + [$M getHeight] <= $y1*$dbu} continue
    set x0 [expr {$x0 + $margin}]; set x1 [expr {$x1 - $margin}]
    set nx [expr {min(max($x, int($x0*$dbu)), int($x1*$dbu) - [$M getWidth])}]; set ny [expr {min(max($y, int($y0*$dbu)), int($y1*$dbu) - [$M getHeight])}]
    if {$nx != $x || $ny != $y} { incr moved; set far [expr {max($far, (abs($nx - $x) + abs($ny - $y)) / $dbu)}]; $i setPlacementStatus PLACED; $i setLocation $nx $ny }
}
puts ">>> cells of a part: $named by name, [expr {[llength $mine] - $named}] added by the tools; moved to their box: $moved (the farthest, [format %.0f $far] um); of no part: [llength $loose]"
foreach i $loose { puts "    of no part: [$i getName] ([[$i getMaster] getName])" }
if {[info exists ::env(DPL_CELL_PADDING)]} { set_placement_padding -global -right $::env(DPL_CELL_PADDING) -left 0 }
detailed_placement
check_placement -verbose
write_views
