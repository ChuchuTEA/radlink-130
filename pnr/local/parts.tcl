# To which part of the chip each cell belongs: part(name of the cell). PARTS: as in place_parts.tcl. Cells whose name does not say it, such as the buffers that the flow
# adds, follow the rule of tools/lanecheck.py: they belong to the part that reads them, if only one does; if not, to the one that drives them.
set parts $::env(PARTS)
proc part_by_name {n} { global parts; set n [string map {\\ {}} $n]; foreach {name text x0 y0 x1 y1 u} $parts { if {[string first $text $n] >= 0} { return $name } }; return "" }
# Dummy loads of the clock (clkload) drive nothing, so they do not decide to whom their driver belongs
proc drives_nothing {i} { foreach t [$i getITerms] { if {[$t isOutputSignal] && [$t getNet] ne "NULL" && [llength [[$t getNet] getITerms]] > 1} { return 0 } }; return 1 }
array set part {}; set loose {}; set mine {}
foreach i [$block getInsts] {
    set n [$i getName]
    if {[set l [part_by_name $n]] ne ""} { set part($n) $l; lappend mine [list $i $l] } elseif {![regexp {diode|tap|decap|fill} [[$i getMaster] getName]]} { lappend loose $i }
}
set named [llength $mine]
set again 1
while {$again} {
    set again 0; set rest {}
    foreach i $loose {
        set src {}; set dst {}
        foreach t [$i getITerms] {
            set net [$t getNet]
            if {$net eq "NULL" || [$net getSigType] in {POWER GROUND}} continue
            if {[$t isOutputSignal]} {
                if {[llength [$net getBTerms]]} { lappend dst "" }
                foreach u [$net getITerms] { if {![$u isOutputSignal] && ![string match *diode* [[[$u getInst] getMaster] getName]] && !([string match *clk* [[[$u getInst] getMaster] getName]] && [drives_nothing [$u getInst]])} { set m [[$u getInst] getName]; lappend dst [expr {[info exists part($m)] ? $part($m) : ""}] } }
            } else {
                if {[llength [$net getBTerms]]} { lappend src "" }
                foreach u [$net getITerms] { if {[$u isOutputSignal]} { set m [[$u getInst] getName]; lappend src [expr {[info exists part($m)] ? $part($m) : ""}] } }
            }
        }
        set got ""
        foreach s [list [lsort -unique $dst] [lsort -unique $src]] { if {[llength $s] == 1 && [lindex $s 0] ne ""} { set got [lindex $s 0]; break } }
        if {$got ne ""} { set part([$i getName]) $got; set again 1; lappend mine [list $i $got] } else { lappend rest $i }
    }
    set loose $rest
}
