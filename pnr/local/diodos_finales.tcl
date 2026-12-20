# Aplica al chip ruteado la lista que arma diodos_finales.py. ODB_IN, LISTA, SALIDA (carpeta), DISENO
read_db $::env(ODB_IN); set db [ord::get_db]; set block [[$db getChip] getBlock]; set tec [$db getTech]
proc cablear {} {                                                  # cada diodo con sus tramos y vias, sumados al cable de su red
    global net tramos vias tec; if {![info exists net]} return
    set e [odb::dbWireEncoder]; $e append [$net getWire]
    foreach t $tramos { lassign $t capa a b c d; $e newPath [$tec findLayer $capa] ROUTED; $e addPoint $a $b; $e addPoint $c $d }
    foreach v $vias { lassign $v n x y; $e newPath [$tec findLayer met1] ROUTED; $e addPoint $x $y; $e addTechVia [$tec findVia $n] }
    $e end
}
set f [open $::env(LISTA)]
while {[gets $f l] >= 0} {
    switch [lindex [split $l] 0] {
        diodo {
            cablear; regexp {^diodo (\S+) (\d+) (\d+) (\S+) (.+)$} $l - nom x y o red
            set i [odb::dbInst_create $block [$db findMaster sky130_fd_sc_hd__diode_2] $nom]
            $i setOrient [dict get {N R0 FS MX S R180 FN MY} $o]; $i setLocation $x $y; $i setPlacementStatus PLACED
            foreach {p n} {VPWR VPWR VPB VPWR VGND VGND VNB VGND} { set t [$i findITerm $p]; $t connect [$block findNet $n]; $t setSpecial }
            set net [$block findNet $red]; [$i findITerm DIODE] connect $net; set tramos {}; set vias {}
        }
        tramo { lappend tramos [lrange [split $l] 1 end] }
        via { lappend vias [lrange [split $l] 1 end] }
    }
}
cablear; close $f
set base $::env(SALIDA)/$::env(DISENO); write_db $base.odb; write_def $base.def; write_verilog $base.nl.v; write_verilog -include_pwr_gnd $base.pnl.v
check_antennas
