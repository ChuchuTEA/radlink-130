# v5.3: one clock tree for each part of the chip (it replaces OpenROAD.CTS). The clk pin stays as one wire to the 20 roots, with no cell in
# between: a buffer there would feed them all, and one wrong edge in it would reach the three lanes at once.
source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
source $::env(SCRIPTS_DIR)/openroad/common/resizer.tcl
if {[info procs load_rsz_corners] ne ""} { load_rsz_corners }
read_current_odb
source $::env(SCRIPTS_DIR)/openroad/common/set_rc.tcl
estimate_parasitics -placement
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
configure_cts_characterization -max_cap [expr {$::env(CTS_MAX_CAP) * 1e-12}]
clock_tree_synthesis -clk_nets [join $nets " "] -buf_list $::env(CTS_CLK_BUFFERS) -root_buf $::env(CTS_ROOT_BUFFER) \
    -sink_clustering_enable -sink_clustering_size $::env(CTS_SINK_CLUSTERING_SIZE) \
    -sink_clustering_max_diameter $::env(CTS_SINK_CLUSTERING_MAX_DIAMETER) -balance_levels
foreach i $roots { $i swapMaster $was }
set_propagated_clock [all_clocks]
source $::env(SCRIPTS_DIR)/openroad/common/dpl.tcl
estimate_parasitics -placement
puts "%OL_CREATE_REPORT cts.rpt"
report_cts
puts "%OL_END_REPORT"
report_clock_skew
write_views
