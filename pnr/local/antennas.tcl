# v5.4: the antenna rule without pieces of one part inside another one.
# A long wire that reaches a gate needs somewhere to leave the charge that it takes while the chip is made. The usual way out is a diode next to the gate. But a wire that
# lane A drives and the other two hear would then have a piece of lane A, a junction that collects charge, inside each of them: one particle there reaches two lanes.
#  1. Jumpers: the wire goes up to met5 just before it arrives. The routing before this step stops at met4, so that there is room, and so that nothing needs a met6.
#  2. Where that is not enough and a diode would do harm, more gate: an inverter that drives nothing hangs from the wire. The rule is metal over gate, and a gate collects nothing.
#     The wires of the pins too, the clock first of all: every part hears them.
#  3. Diodes only for the rest: wires that stay inside one part, or that only that part hears.
# It runs twice: after the global routing, and after the detailed one (AFTER_ROUTING), whose wires are not exactly the ones that the first time counted on. There, the wires
# that get a gate go back to the router with their long stretches in met3 or higher: the rule counts, for each metal, only the gates that hang from it through the metals below.
source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
read_current_odb
set block [[[ord::get_db] getChip] getBlock]
source $::env(PARTS_TCL)
set_routing_layers -signal $::env(RT_MIN_LAYER)-met5 -clock $::env(RT_MIN_LAYER)-met5
set diode [lindex [split $::env(DIODE_CELL) "/"] 0]
set gate [[ord::get_db] findMaster sky130_fd_sc_hd__inv_4]
proc part_of {i} { global part; set n [$i getName]; return [expr {[info exists part($n)] ? $part($n) : ""}] }

# {pin of a cell, by how much} of every pin that has an antenna too big and where a diode would take a wire of a part inside another one. all: how many more there are
proc harmful {} {
    global block all
    set report $::env(STEP_DIR)/antennas.rpt
    check_antennas -report_file $report
    set f [open $report]; set bad {}; array set worst {}; set iterm ""; set all 0
    while {[gets $f line] >= 0} {
        if {[regexp {^\s*Pin:\s+(\S+)/(\S+) \(} $line -> cell pin]} { set iterm [[$block findInst $cell] findITerm $pin] }
        if {[regexp {area ratio:\s+([\d.]+)} $line -> ratio]} { set now $ratio }
        if {[regexp {Required ratio:\s+([\d.]+).*VIOLATED} $line -> need]} { set k [$iterm getId]; set x [expr {$now / $need}]; if {![info exists worst($k)] || $worst($k) < $x} { set worst($k) $x; set who($k) $iterm } }
    }
    close $f
    array set done {}
    foreach k [lsort -command {apply {{x y} {upvar worst worst; expr {$worst($x) == $worst($y) ? $x - $y : $worst($x) < $worst($y) ? 1 : -1}}}} [array names worst]] {
        set t $who($k); set net [$t getNet]; set here [part_of [$t getInst]]; set from "a pin"; set hear {}
        foreach u [$net getITerms] { if {[$u isOutputSignal]} { set from [part_of [$u getInst]] } elseif {![string match *diode* [[[$u getInst] getMaster] getName]]} { lappend hear [part_of [$u getInst]] } }
        if {$from eq $here || ([llength [lsort -unique $hear]] == 1 && ![llength [$net getBTerms]])} { incr all; continue }
        # one for each wire in each round, where it is worst: in the wire of the clock it helps all the others
        if {![info exists done([$net getName])]} { set done([$net getName]) 1; lappend bad [list $t "[format %.2f $worst($k)] times the rule"] }
    }
    puts ">>> pins with too much antenna: [array size worst]; wires where a diode would do harm: [llength $bad]"
    return $bad
}

# The LEF of the PDK gives the diode the area of a gate, which it does not have. OpenROAD counts it, and a wire with a diode looks better than it is. KLayout works with the shapes, see
# ../antennas.py. More gate goes next to the pin that is closest to the wire that it marks
proc ask_klayout {} {
    global block
    write_def $::env(STEP_DIR)/now.def
    exec $::env(PYTHON) $::env(ANTENNAS_PY) $::env(STEP_DIR)/now.def --nets $::env(STEP_DIR)/now.txt >@ stdout 2>@ stderr
    set f [open $::env(STEP_DIR)/now.txt]
    while {[gets $f line] >= 0} {
        lassign $line name x0 y0 x1 y1
        foreach t [[$block findNet [string map {\[ \\\[ \] \\\]} $name]] getITerms] {
            if {![$t isInputSignal] || [string match *diode* [[[$t getInst] getMaster] getName]]} continue
            set b [[$t getInst] getBBox]
            set d [expr {max(0, $x0 - [$b xMax], [$b xMin] - $x1) + max(0, $y0 - [$b yMax], [$b yMin] - $y1)}]
            if {![info exists near($name)] || $d < $near($name)} { set near($name) $d; set pin($name) $t }
        }
    }
    close $f
    puts ">>> wires with too much antenna, for KLayout: [array size pin]"
    return [lmap n [lsort [array names pin]] {list $pin($n) "KLayout says so"}]
}

# More gate next to each of those pins, on its wire. The cells that are already there stay where they are. The names start like those of the dummy loads of the clock, which
# are the same thing, so that the flow does not take the free output for a mistake
proc more_gate {bad} {
    global block gate
    if {[info exists ::env(AFTER_ROUTING)]} { set_routing_layers -signal met3-met5 -clock met3-met5 }
    global_route -start_incremental -allow_congestion
    set there {}; foreach i [$block getInsts] { if {[$i getPlacementStatus] eq "PLACED"} { lappend there $i } }
    foreach b $bad {
        lassign $b t why
        for {set n 0} {[$block findInst "clkload_antenna_$n"] ne "NULL"} {incr n} {}
        set to [$t getInst]; set i [odb::dbInst_create $block $gate "clkload_antenna_$n"]
        [$i findITerm A] connect [$t getNet]
        foreach p [$i getITerms] { if {[[$p getMTerm] getSigType] in {POWER GROUND}} { $p connect [[$to findITerm [[$p getMTerm] getName]] getNet] } }
        $i setSourceType TIMING; $i setOrient R0; $i setLocation {*}[$to getLocation]; $i setPlacementStatus PLACED
        puts ">>>   [$i getName] for [[$t getNet] getName], next to [$to getName] ($why)"
    }
    foreach i $there { $i setPlacementStatus FIRM }
    detailed_placement
    foreach i $there { $i setPlacementStatus PLACED }
    global_route -end_incremental -allow_congestion
    set_routing_layers -signal $::env(RT_MIN_LAYER)-met5 -clock $::env(RT_MIN_LAYER)-met5
}

if {[info exists ::env(AFTER_ROUTING)]} {
    source $::env(SCRIPTS_DIR)/openroad/common/drt.tcl
    drt_ndr
    for {set round 0} {$round < $::env(DRT_ANTENNA_REPAIR_ITERS)} {incr round} {
        if {![llength [set bad [harmful]]] && !$all} { set bad [ask_klayout] }
        if {[llength $bad]} { more_gate $bad } elseif {$all} { repair_antennas $diode -iterations 1 -ratio_margin 0 -allow_congestion } else break
        drt_run $round -droute_end_iter $::env(DRT_OPT_ITERS) -or_seed $::env(DRT_SEED) -verbose 1
    }
} else {
    set more [list -ratio_margin $::env(GRT_ANTENNA_REPAIR_MARGIN) -allow_congestion]
    repair_antennas $diode -iterations 5 {*}$more -jumper_only
    for {set round 0} {$round < 12 && [llength [set bad [harmful]]]} {incr round} {
        more_gate $bad
        repair_antennas $diode -iterations 3 {*}$more -jumper_only
    }
    # With a margin, this would hang a diode from wires that comply, and `harmful` did not look at those
    repair_antennas $diode -iterations 5 -ratio_margin 0 -allow_congestion
    source $::env(SCRIPTS_DIR)/openroad/common/set_rc.tcl
    estimate_parasitics -global_routing
}
harmful
puts ">>> gates that only add area: [llength [lsearch -all [lmap i [$block getInsts] {$i getName}] clkload_antenna_*]]; diodes: [llength [lsearch -all [lmap i [$block getInsts] {[$i getMaster] getName}] *diode*]]"
check_placement -verbose
write_views
