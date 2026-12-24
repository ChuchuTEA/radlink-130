# A clock tree for each part. The usual file declares the clock at the pin, and the flow puts a trunk of buffers there that feeds every part: one wrong
# edge in it would reach them all. Here the clock is declared after the first gate of each part, so the flow builds eight trees and does not touch the wire
# that comes from the pin. The final analysis uses the usual file, with the clock at the pin and the real delay of everything that is before.
set roots {u_smp_a.u_ck/X u_smp_b.u_ck/X u_smp_c.u_ck/X u_smp_single.u_ck/X u_lane_a.u_stop/X u_lane_b.u_stop/X u_lane_c.u_stop/X u_single.u_stop/X}
create_clock [get_pins $roots] -name clk -period $::env(CLOCK_PERIOD)
set inputs {}
foreach p [all_inputs] { if {[get_property $p full_name] ne "clk"} { lappend inputs $p } }
set io [expr {$::env(CLOCK_PERIOD) * $::env(IO_DELAY_CONSTRAINT) / 100.0}]
set_input_delay $io -clock clk $inputs
set_output_delay $io -clock clk [all_outputs]
set_false_path -from [get_ports clk]
set_max_fanout $::env(MAX_FANOUT_CONSTRAINT) [current_design]
if {[info exists ::env(MAX_TRANSITION_CONSTRAINT)]} { set_max_transition $::env(MAX_TRANSITION_CONSTRAINT) [current_design] }
if {[info exists ::env(MAX_CAPACITANCE_CONSTRAINT)]} { set_max_capacitance $::env(MAX_CAPACITANCE_CONSTRAINT) [current_design] }
lassign [split $::env(SYNTH_DRIVING_CELL) /] cell pin
set_driving_cell -lib_cell $cell -pin $pin [all_inputs]
set_load [expr {$::env(OUTPUT_CAP_LOAD) / 1000.0}] [all_outputs]
set_clock_uncertainty $::env(CLOCK_UNCERTAINTY_CONSTRAINT) [get_clocks clk]
set_clock_transition $::env(CLOCK_TRANSITION_CONSTRAINT) [get_clocks clk]
set_timing_derate -early [expr {1 - $::env(TIME_DERATING_CONSTRAINT) / 100.0}]
set_timing_derate -late [expr {1 + $::env(TIME_DERATING_CONSTRAINT) / 100.0}]
if {[info exists ::env(OPENLANE_SDC_IDEAL_CLOCKS)] && $::env(OPENLANE_SDC_IDEAL_CLOCKS)} { unset_propagated_clock [all_clocks] } else { set_propagated_clock [all_clocks] }
