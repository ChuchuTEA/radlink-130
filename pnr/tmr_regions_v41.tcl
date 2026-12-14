# RadLink-130 v4.1 - OpenROAD Anti-MBU Horizontal Strip TMR Regions (Reference)
# Extracted from pnr/Radlinkv3.ipynb (Cell 64)
# Geometry: 3 horizontal strips (20% height each) separated by 2 guard bands (20% height each, ~65-70 um).

source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
if {[info procs read_current_odb] ne ""} {
    read_current_odb
} else {
    read_db $::env(CURRENT_ODB)
}

set db [ord::get_db]
set block [[$db getChip] getBlock]
set core [$block getCoreArea]

set x0 [$core xMin]
set y0 [$core yMin]
set x1 [$core xMax]
set y1 [$core yMax]
set h  [expr {$y1 - $y0}]

set ya_max [expr {int($y0 + $h * 0.20)}]
set yb_min [expr {int($y0 + $h * 0.40)}]
set yb_max [expr {int($y0 + $h * 0.60)}]
set yc_min [expr {int($y0 + $h * 0.80)}]

proc make_tmr_region {block name pattern x0 y0 x1 y1} {
    set reg [odb::dbRegion_create $block "${name}_reg"]
    $reg setRegionType "INCLUSIVE"
    odb::dbBox_create $reg $x0 $y0 $x1 $y1
    set grp [odb::dbGroup_create $reg "${name}_grp"]
    set cnt 0
    foreach inst [$block getInsts] {
        set iname [$inst getName]
        if {[string match $pattern $iname]} {
            $grp addInst $inst
            incr cnt
        }
    }
    puts ">>> Region $name ($x0 $y0 -> $x1 $y1): $cnt instancias asignadas"
}

make_tmr_region $block "tmr_lane_a" "*u_lane_a*" $x0 $y0     $x1 $ya_max
make_tmr_region $block "tmr_lane_b" "*u_lane_b*" $x0 $yb_min $x1 $yb_max
make_tmr_region $block "tmr_lane_c" "*u_lane_c*" $x0 $yc_min $x1 $y1

write_views
