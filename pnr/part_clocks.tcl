# One clock tree for each part of the chip, for current LibreLane / OpenROAD. It is the CTS script of LibreLane with two commands changed on the way.
# In the Verilog, each part starts with a clock buffer of its own (*.u_ck). The stock flow would put one more buffer before them, shared by all.
rename clock_tree_synthesis one_tree
proc clock_tree_synthesis {args} {
    set block [[[ord::get_db] getChip] getBlock]
    set roots {}; set nets {}
    foreach i [$block getInsts] {
        if {![string match "*.u_ck" [$i getName]]} continue
        lappend roots $i
        foreach t [$i getITerms] { if {[$t isOutputSignal]} { lappend nets [[$t getNet] getName] } }
    }
    if {[llength $roots] != [llength $::env(PARTS)] / 7} { error "[llength $roots] clock roots for [expr {[llength $::env(PARTS)] / 7}] parts" }
    # TritonCTS skips a net that already starts at a clock buffer, so for a while the roots dress as ordinary ones
    set was [[lindex $roots 0] getMaster]
    foreach i $roots { $i swapMaster [[ord::get_db] findMaster sky130_fd_sc_hd__buf_4] }
    one_tree -clk_nets [join $nets " "] {*}$args
    foreach i $roots { $i swapMaster $was }
}
# The wire from the clock pin to the roots stays a wire: a buffer there would feed every part
rename repair_clock_nets {}
proc repair_clock_nets {args} {}
source $::env(SCRIPTS_DIR)/openroad/cts.tcl
