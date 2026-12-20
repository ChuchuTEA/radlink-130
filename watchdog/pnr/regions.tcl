# One placement region per lane (*u_lane_a/b/c*): three columns, shared cells on top. For current LibreLane / OpenROAD.
source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
if {[info procs read_current_odb] ne ""} { read_current_odb } else { read_db $::env(CURRENT_ODB) }
set block [[[ord::get_db] getChip] getBlock]
set core [$block getCoreArea]
set x0 [$core xMin]; set y0 [$core yMin]; set w [expr {[$core xMax] - $x0}]; set h [expr {[$core yMax] - $y0}]
set total {}
foreach lane {a b c} {fx0 fx1} $::env(LANE_COLUMNS) {
    set reg [odb::dbRegion_create $block "lane_${lane}_reg"]
    $reg setRegionType "INCLUSIVE"
    odb::dbBox_create $reg [expr {int($x0 + $w * $fx0)}] $y0 [expr {int($x0 + $w * $fx1)}] [expr {int($y0 + $h * $::env(LANE_TOP))}]
    set grp [odb::dbGroup_create $reg "lane_${lane}_grp"]
    set n 0
    foreach inst [$block getInsts] { if {[string match "*u_lane_$lane*" [$inst getName]]} { $grp addInst $inst; incr n } }
    puts ">>> lane $lane: $n cells"
    lappend total $n
}
if {[llength [lsort -unique $total]] != 1 || [lindex $total 0] == 0} { error "the lanes do not have the same number of cells: $total" }
write_views
