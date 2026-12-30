# v5.3: takes back to the box of their part the buffers that the flow added (repeaters, clock, hold). Without this they stay where the routing
# likes them best, often inside another part, and one particle there would touch two parts at once.
# parts.tcl says which part each one belongs to.
source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
if {[info procs read_current_odb] ne ""} { read_current_odb } else { read_db $::env(CURRENT_ODB) }
set block [[[ord::get_db] getChip] getBlock]
set dbu [expr {double([$block getDbUnitsPerMicron])}]
source $::env(PARTS_TCL)
array set box {}
foreach {name text x0 y0 x1 y1 u} $parts { set box($name) [list $x0 $y0 $x1 $y1] }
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
