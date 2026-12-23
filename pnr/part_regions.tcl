# One placement region for each part of the chip, for current LibreLane / OpenROAD.
# PARTS: {name text x0 y0 x1 y1 density  name text ...}. A cell belongs to the part whose text appears in its name. Boxes in microns.
source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
if {[info procs read_current_odb] ne ""} { read_current_odb } else { read_db $::env(CURRENT_ODB) }
set block [[[ord::get_db] getChip] getBlock]
set dbu [$block getDbUnitsPerMicron]
foreach {name text x0 y0 x1 y1 u} $::env(PARTS) {
    set reg [odb::dbRegion_create $block "${name}_reg"]
    $reg setRegionType "INCLUSIVE"
    odb::dbBox_create $reg [expr {int($x0 * $dbu)}] [expr {int($y0 * $dbu)}] [expr {int($x1 * $dbu)}] [expr {int($y1 * $dbu)}]
    set grp [odb::dbGroup_create $reg "${name}_grp"]
    set n 0
    foreach i [$block getInsts] { if {![$i isFixed] && [string first $text [string map {\\ {}} [$i getName]]] >= 0} { $grp addInst $i; incr n } }
    puts ">>> $name: $n cells"
    if {!$n} { error "the part $name has no cells" }
}
write_views
