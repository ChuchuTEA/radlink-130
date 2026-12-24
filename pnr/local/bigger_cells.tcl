# v5.3.1: the same circuit with some cells in a bigger size. BIGGER_CELLS is a list, "cell size" in each line: the drivers of the wires that came out
# slow in the layout before this one. It goes right before the last routing, when everything is already in its place, so the wires come out almost the
# same as in that layout, and what was measured on it is still true.
source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
if {[info procs read_current_odb] ne ""} { read_current_odb } else { read_db $::env(CURRENT_ODB) }
set db [ord::get_db]; set block [[$db getChip] getBlock]
set done 0; set missing {}
set f [open $::env(BIGGER_CELLS)]
foreach line [split [string trim [read $f]] "\n"] {
    lassign $line name size
    set i [$block findInst $name]
    if {$i eq "NULL"} { set i [$block findInst [string map {\[ \\\[ \] \\\]} $name]] }
    set M [$db findMaster sky130_fd_sc_hd__$size]
    if {$i eq "NULL" || $M eq "NULL"} { lappend missing $name; continue }
    if {![$i swapMaster $M]} { lappend missing $name } else { incr done }
}
close $f
puts ">>> bigger cells: $done; not found: [llength $missing] $missing"
if {10 * [llength $missing] > $done} { exit 1 }
if {[info exists ::env(DPL_CELL_PADDING)]} { set_placement_padding -global -right $::env(DPL_CELL_PADDING) -left 0 }
detailed_placement
check_placement -verbose
write_views
