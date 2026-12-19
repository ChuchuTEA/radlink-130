# RadLink-130 v5.2 - una region por rama, para LibreLane actual.
# Cada rama es un transmisor entero (*u_lane_a/b/c*). Van en tres columnas juntas, con unos 25 um entre cajas, y la
# memoria (u_mem) arriba: es lo que menos cable pide, porque cada registro se vota en las tres ramas.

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

foreach {v f} {ax0 0.02 ax1 0.3017 bx0 0.3591 bx1 0.6409 cx0 0.6983 cx1 0.98} { set $v [expr {int($x0 + $w * $f)}] }
set yb [expr {int($y0 + $h * 0.02)}]
set yt [expr {int($y0 + $h * 0.76)}]

proc make_tmr_region_multi {block name patterns x0 y0 x1 y1} {
    set reg [odb::dbRegion_create $block "${name}_reg"]
    $reg setRegionType "INCLUSIVE"
    odb::dbBox_create $reg $x0 $y0 $x1 $y1
    set grp [odb::dbGroup_create $reg "${name}_grp"]
    set cnt 0
    foreach inst [$block getInsts] {
        set iname [$inst getName]
        set matched 0
        foreach pat $patterns {
            if {[string match $pat $iname]} {
                set matched 1
                break
            }
        }
        if {$matched} {
            $grp addInst $inst
            incr cnt
        }
    }
    puts ">>> Region $name ($x0 $y0 -> $x1 $y1): $cnt instancias asignadas"
    return $cnt
}

set n_a [make_tmr_region_multi $block "tmr_lane_a" [list "*u_lane_a*"] $ax0 $yb $ax1 $yt]
set n_b [make_tmr_region_multi $block "tmr_lane_b" [list "*u_lane_b*"] $bx0 $yb $bx1 $yt]
set n_c [make_tmr_region_multi $block "tmr_lane_c" [list "*u_lane_c*"] $cx0 $yb $cx1 $yt]

# Frena la corrida si una rama quedo vacia o muy distinta de las otras
if {$n_a == 0 || $n_b == 0 || $n_c == 0 || abs($n_a - $n_b) > 0.05 * $n_a || abs($n_a - $n_c) > 0.05 * $n_a} {
    error "Regiones TMR mal asignadas: a=$n_a b=$n_b c=$n_c"
}

write_views
