# RadLink-130 v5.1 - OpenROAD Anti-MBU Triangular TMR Regions
# Captura tanto *u_lane_a/b/c* (incluyendo los votadores locales tmr_maj_v51 instanciados dentro de cada rama)
# como *u_pipe_a/b/c* (los 6 FFs de bit_pipe_v51).
# Geometria: 3 cajas compactas en triangulo con banda de guarda > 25 um (anti-MBU > 20 um).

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

# 3 cajas en triangulo equilibrado con ~8% (~28-35 um) de banda de guarda entre regiones
set ax0  [expr {int($x0 + $w * 0.03)}]
set ax1  [expr {int($x0 + $w * 0.46)}]
set bx0  [expr {int($x0 + $w * 0.54)}]
set bx1  [expr {int($x0 + $w * 0.97)}]
set aby0 [expr {int($y0 + $h * 0.05)}]
set aby1 [expr {int($y0 + $h * 0.45)}]

set cx0  [expr {int($x0 + $w * 0.28)}]
set cx1  [expr {int($x0 + $w * 0.72)}]
set cy0  [expr {int($y0 + $h * 0.53)}]
set cy1  [expr {int($y0 + $h * 0.94)}]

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

set n_a [make_tmr_region_multi $block "tmr_lane_a" [list "*u_lane_a*" "*u_pipe_a*"] $ax0 $aby0 $ax1 $aby1]
set n_b [make_tmr_region_multi $block "tmr_lane_b" [list "*u_lane_b*" "*u_pipe_b*"] $bx0 $aby0 $bx1 $aby1]
set n_c [make_tmr_region_multi $block "tmr_lane_c" [list "*u_lane_c*" "*u_pipe_c*"] $cx0 $cy0  $cx1 $cy1]

# Frena la corrida si una rama quedo vacia o muy distinta de las otras
if {$n_a == 0 || $n_b == 0 || $n_c == 0 || abs($n_a - $n_b) > 0.05 * $n_a || abs($n_a - $n_c) > 0.05 * $n_a} {
    error "Regiones TMR mal asignadas: a=$n_a b=$n_b c=$n_c"
}

write_views
