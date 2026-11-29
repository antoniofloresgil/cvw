# Phase 3 of the fpga-fmax plan: implement the already synthesized design of WallyFPGA.xpr with several Vivado
# implementation strategies and write each one's slack in Wally's clock to <output file> (CSV).
#
#   vivado -mode batch -source strategy-sweep.tcl -tclargs <output csv> <jobs per batch> <strategy> [<strategy> ...]
#
# The synthesis (synth_1) is reused, so only the implementation changes. A run that failed is reset and run again.

if {$argc < 3} { error "usage: -tclargs <output csv> <jobs> <strategy> ..." }
set csv [lindex $argv 0]
set jobs [lindex $argv 1]
set strategies [lrange $argv 2 end]

open_project WallyFPGA.xpr
if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} { error "synth_1 is not complete" }

set fh [open $csv a]
set runs {}
foreach s $strategies {
    set name impl_$s
    if {[llength [get_runs -quiet $name]] == 0} {
        create_run $name -parent_run synth_1 -flow {Vivado Implementation 2024} -strategy $s -constrset constrs_1
    } elseif {[string match "*rror*" [get_property STATUS [get_runs $name]]] || [string match "*ailed*" [get_property STATUS [get_runs $name]]]} {
        reset_run $name
    }
    lappend runs $name
}
# `jobs` runs at a time: each implementation needs several GB
for {set i 0} {$i < [llength $runs]} {incr i $jobs} {
    set batch [lrange $runs $i [expr {$i + $jobs - 1}]]
    launch_runs $batch -jobs $jobs
    # a crashed run (Vivado has segfaulted in route_design) is recorded and does not stop the others
    foreach r $batch { if {[catch {wait_on_run $r} msg]} { puts "run $r: $msg" } }
    foreach r $batch {
        set st [get_property STATUS [get_runs $r]]
        puts $fh "[string range $r 5 end],$st,[get_property STATS.WNS [get_runs $r]],[get_property STATS.TNS [get_runs $r]],[get_property STATS.WHS [get_runs $r]],[get_property STATS.FAILED_NETS [get_runs $r]]"
        flush $fh
        if {[string match "*Complete*" $st]} {
            file copy -force [get_property DIRECTORY [get_runs $r]]/fpgaTop_routed.dcp [file rootname $csv]-$r.dcp
        }
    }
}
close $fh
close_project
