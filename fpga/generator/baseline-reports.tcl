# Phase 1 of the fpga-fmax plan (docs/engineering/experiments/2026-11-28-fpga-fmax-plan.md):
# the baseline reports of a routed design.
#
#   vivado -mode batch -source baseline-reports.tcl -tclargs <routed.dcp> <output directory>
#
# Nothing here changes the design: it only reads the post-route checkpoint.

if {$argc != 2} { error "usage: -tclargs <routed.dcp> <output directory>" }
lassign $argv dcp out
file mkdir $out

open_checkpoint $dcp

report_clocks                                                     -file $out/clocks.rpt
check_timing -verbose                                             -file $out/check_timing.rpt
report_timing_summary -delay_type min_max -max_paths 10           -file $out/timing_summary.rpt
report_timing -delay_type max -max_paths 50 -nworst 5 -sort_by slack -file $out/critical_paths.rpt
report_timing -delay_type min -max_paths 20                       -file $out/hold.rpt
report_high_fanout_nets -timing -load_types -max_nets 50          -file $out/fanout.rpt
report_design_analysis -timing -max_paths 50                      -file $out/design_analysis.rpt
report_design_analysis -congestion                                -file $out/congestion.rpt
report_utilization -hierarchical                                  -file $out/utilization.rpt
report_clock_interaction                                          -file $out/clock_interaction.rpt
report_cdc                                                        -file $out/cdc.rpt
report_clock_utilization                                          -file $out/clock_utilization.rpt
report_exceptions                                                 -file $out/exceptions.rpt
report_methodology                                                -file $out/methodology.rpt

# Wally's own clock domain, apart from the DDR3 interface's (its reset and calibration paths can be the global worst
# slack): the MMCM output whose period is SYSTEMCLOCK, clk_out3_mmcm in fpgaTop.
set wclk [get_clocks -quiet clk_out3_mmcm]
if {[llength $wclk] == 0} { error "Wally's clock clk_out3_mmcm not found" }

# The 500 worst setup paths inside Wally's clock domain, one line each (slack, logic levels, logic and route delay,
# largest fanout on the path, start and end point), for the classification of phase 2 (classify-paths.py).
set fh [open $out/paths.csv w]
puts $fh "slack,levels,logic_ns,route_ns,max_fanout,startpoint,endpoint"
foreach p [get_timing_paths -from $wclk -to $wclk -delay_type max -max_paths 500 -nworst 1 -sort_by slack] {
    set fo 0
    foreach n [get_nets -quiet -of_objects $p] { set f [get_property FLAT_PIN_COUNT $n]; if {$f > $fo} { set fo $f } }
    puts $fh [join [list [get_property SLACK $p] [get_property LOGIC_LEVELS $p] \
        [get_property DATAPATH_LOGIC_DELAY $p] [get_property DATAPATH_NET_DELAY $p] $fo \
        [get_property STARTPOINT_PIN $p] [get_property ENDPOINT_PIN $p]] ,]
}
close $fh
report_timing -from $wclk -to $wclk -delay_type max -max_paths 50 -nworst 5 -sort_by slack -file $out/critical_paths_wally.rpt

# Summary: part, Vivado version, Wally's clock and its worst slacks (the global worst is in timing_summary.rpt).
set fh [open $out/summary.txt w]
puts $fh "part: [get_property PART [current_design]]"
puts $fh "vivado: [version -short]"
puts $fh "wally clock [get_property NAME $wclk]: period [get_property PERIOD $wclk] ns"
set s [lindex [get_timing_paths -from $wclk -to $wclk -delay_type max -max_paths 1] 0]
puts $fh "WNS setup (Wally clock): [get_property SLACK $s] ns"
set h [lindex [get_timing_paths -from $wclk -to $wclk -delay_type min -max_paths 1] 0]
puts $fh "WHS hold (Wally clock): [get_property SLACK $h] ns"
close $fh

close_design
