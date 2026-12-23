# v5.3: global placement with one box for each part of the chip (it replaces OpenROAD.GlobalPlacement).
# PARTS: {name text x0 y0 x1 y1 density  name text ...}. A cell belongs to the part whose text appears in its name. Boxes in microns.
source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
read_current_odb
set block [[[ord::get_db] getChip] getBlock]
set dbu [expr {double([$block getDbUnitsPerMicron])}]
set core [$block getCoreArea]
set parts $::env(PARTS)
set cells {}; array set id {}
foreach i [$block getInsts] {
    if {[$i isFixed]} continue
    set n [string map {\\ {}} [$i getName]]; set g -1; set k 0
    foreach {name text x0 y0 x1 y1 u} $parts { if {[string first $text $n] >= 0} { set g $k; incr count($name); break }; incr k }
    if {$g < 0} { incr count(none) }
    set id([$i getName]) [llength $cells]
    lappend cells [list $i [expr {[[$i getMaster] getWidth]/$dbu}] $g]
}
puts ">>> cells of each part: [array get count]"
foreach {name text x0 y0 x1 y1 u} $parts { if {![info exists count($name)]} { error "the part $name has no cells" } }
set nets {}; set np 0
foreach net [$block getNets] {
    if {[$net getSigType] in {POWER GROUND CLOCK} || [$net getName] eq $::env(CLOCK_PORT)} continue
    set pins {}
    foreach it [$net getITerms] {
        set n [[$it getInst] getName]
        if {[info exists id($n)]} { lappend pins "$id($n) 0 0" }
    }
    foreach bt [$net getBTerms] {
        lassign [$bt getFirstPinLocation] ok px py
        if {$ok} { lappend pins "-1 [expr {$px/$dbu}] [expr {$py/$dbu}]" }
    }
    if {[llength $pins] > 1} { lappend nets $pins; incr np [llength $pins] }
}
set in $::env(STEP_DIR)/place.in; set out $::env(STEP_DIR)/place.out
set f [open $in w]
puts $f "[llength $cells] [llength $nets] $np [expr {[llength $parts]/7}] [expr {$::env(PL_TARGET_DENSITY_PCT)/100.0}]"
puts $f "[expr {[$core xMin]/$dbu}] [expr {[$core yMin]/$dbu}] [expr {[$core xMax]/$dbu}] [expr {[$core yMax]/$dbu}]"
foreach {name text x0 y0 x1 y1 u} $parts { puts $f "$x0 $y0 $x1 $y1 $u" }
foreach c $cells { puts $f "[lindex $c 1] [lindex $c 2]" }
foreach n $nets { puts $f "[llength $n] [join $n { }]" }
close $f
puts [exec $::env(PLACE_PARTS_BIN) $in $out 600 2>@1]
set f [open $out]
foreach c $cells {
    lassign [gets $f] x y
    set i [lindex $c 0]
    $i setOrient R0
    $i setLocation [expr {int($x*$dbu)}] [expr {int($y*$dbu)}]
    $i setPlacementStatus PLACED
}
close $f
write_views
report_design_area_metrics
