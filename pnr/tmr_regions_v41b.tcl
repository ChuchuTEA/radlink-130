# RadLink-130 v4.1b - OpenROAD Anti-MBU Triangular TMR Regions
# Extracted from pnr/Radlinkv3.ipynb (Cell 65)
# Geometry: 3 compact boxes (~15% core each) in an equidistant triangle with ~10% (~33-45 um) guard bands.
# Leaves ~53% of the core (including the central cross) free for voters and the ECC FIFO array.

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
set w  [expr {$x1 - $x0}]
set h  [expr {$y1 - $y0}]

# 3 cajas compactas (~15% del core c/u) en triangulo con ~10% (~33 um) de banda de guarda
# Queda ~53% del core libre (incluyendo la cruz central) para votadores y FIFO ECC
set ax0 [expr {int($x0 + $w * 0.04)}]
set ax1 [expr {int($x0 + $w * 0.45)}]
set bx0 [expr {int($x0 + $w * 0.55)}]
set bx1 [expr {int($x0 + $w * 0.96)}]
set aby0 [expr {int($y0 + $h * 0.06)}]
set aby1 [expr {int($y0 + $h * 0.44)}]

set cx0 [expr {int($x0 + $w * 0.29)}]
set cx1 [expr {int($x0 + $w * 0.71)}]
set cy0 [expr {int($y0 + $h * 0.54)}]
set cy1 [expr {int($y0 + $h * 0.92)}]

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

make_tmr_region $block "tmr_lane_a" "*u_lane_a*" $ax0 $aby0 $ax1 $aby1
make_tmr_region $block "tmr_lane_b" "*u_lane_b*" $bx0 $aby0 $bx1 $aby1
make_tmr_region $block "tmr_lane_c" "*u_lane_c*" $cx0 $cy0  $cx1 $cy1

write_views
