# Raising Wally's clock on the Nexys Video (plan)

Date: 2026-11-28. Branch `fpga-fmax`, from `main` at `5e0817e58`.

Status: **plan only, nothing run.** This branch holds an experimental plan for a later optimization pass. No Vivado
run, benchmark or RTL change has been made for it yet. It comes from a technical note that the user supplied
(November 2026). The note took its inspiration from the Lumiere GPU's claimed 400 MHz timing closure on a Kintex
UltraScale+.

## Starting point

Measured clocks of the current builds:

| Flow | Configuration | Wally clock | Notes |
|---|---|---|---|
| Vivado | `fpganexysvideo` and its derivatives (Linux, single hart) | 20 MHz | `SYSTEMCLOCK` in `fpga/generator/Makefile`. |
| Vivado | `fpganexysvideosmpl1`, 2 harts, coherent L1, bursts | 20 MHz | WNS +0.557 ns, so very little slack is left. 97.8k LUT. |
| Open (Yosys, nextpnr-xilinx) | `fpganexysvideo` (RV64GC Linux) | 12.5 MHz | nextpnr estimates 13–15 MHz. |
| Open (Yosys, nextpnr-xilinx) | `fpgaopensource` (RV32IMC) | 40 MHz | |

The [open flow optimization study](2026-10-31-open-flow-optimization-study.md) already found the following:
- **Open flow:** the critical path is routing-bound (5.3 ns of logic against 69.9 ns of routing).
- **Vivado:** the worst path is about 49 ns, with about 50 logic levels.
- **Caches:** the cache arrays become LUTRAM in the open flow.
- **HPM counters:** they cost about 1.7 MHz there.

The plan below first targets Vivado, the flow with the higher clock, and then checks what carries over to the open flow.

**Goal:** 100 MHz is an experimental target, not a promise. 50 MHz and 75 MHz are intermediate milestones.

**Hypothesis:** there is room to raise the clock in four ways, roughly in order of effort:
- correct constraints;
- physical optimization;
- adapting the RTL to FPGA resources;
- only where the evidence requires it, pipeline changes.

## What the Lumiere case suggests

The Lumiere project ([awemorris/lumiere-gpu](https://github.com/awemorris/lumiere-gpu), tag `fpga-400mhz`) reports
timing closure at 400 MHz on an XCKU5P (Kintex UltraScale+, 16 nm). It also reports that the FPGA optimization hurt
its ASIC variant, which is being revised with targets of 13 FO4 of logic depth, a maximum fanout of 16, and two-cycle
SRAM. None of this has been independently verified.

Why the case does not transfer directly to Wally:
- **Devices:** the Nexys Video's XC7A200T is an Artix-7 (28 nm) with 134,600 LUTs, 365 BRAM36, 740 DSPs and no
  UltraRAM. The XCKU5P has 216,960 LUTs, 480 BRAM36, 64 UltraRAM and 1,824 DSPs. Technology, interconnect, speed
  grade and occupancy all change Fmax.
- **GPU versus CPU:** a GPU hides latency with deep pipelines and parallelism. An in-order CPU such as Wally must
  resolve dependencies, branches, exceptions and memory accesses with short latency. Extra stages can raise Fmax and
  lower IPC, so the measure is performance (frequency × IPC), not MHz.
- **FO4 and fanout targets:** these are ASIC rules. They do not map directly to LUT levels. Do not impose them on
  Wally without measuring their effect on Artix-7.

## Candidate critical paths

| Block | What to look for |
|---|---|
| ALU and forwarding | Adders, comparators and muxes in cascade |
| L1, TLB, LSU | Tag compare, way select, RAM read, translation |
| Control | Stall, flush, reset, exceptions, high-fanout nets |
| Coherence and bus | `ahbmulticore` arbitration, `ahbcoherence` responses, combinational loops through `HREADY` |
| Multicore | Congestion, distance between the harts, region crossings |

## Phase 1: baseline

Record these items for every build:
- commit;
- configuration;
- number of harts;
- caches and coherence settings;
- Vivado version;
- part and speed grade;
- XDC;
- MMCM frequency;
- implementation strategy.

Keep the post-route checkpoint and the functional test results. Do not confuse the configured frequency with the
highest frequency that meets timing.

```tcl
open_run impl_1
report_clocks -file clocks.rpt
check_timing -verbose
report_timing_summary -file timing_summary.rpt
report_timing -delay_type max -max_paths 50 -nworst 5 -file critical_paths.rpt
report_timing -delay_type min -max_paths 20 -file hold.rpt
report_high_fanout_nets -file fanout.rpt
report_design_analysis -timing -file design_analysis.rpt
report_utilization -hierarchical -file utilization.rpt
report_clock_interaction -file clock_interaction.rpt
report_cdc -file cdc.rpt
```

Check the following:
- generated clocks;
- I/O constraints;
- asynchronous domains;
- unconstrained paths;
- setup (WNS/TNS) and hold (WHS/THS).

Do not use false paths or multicycle paths to hide failures. Use them only where the architecture justifies the
exception.

Build three variants with the same parameters to separate the core's cost from the interconnect's:
- single hart;
- multicore without coherence, if it is functionally viable;
- coherent multicore (`fpganexysvideosmpl1`).

## Phase 2: locate the bottleneck

Classify the 50 worst paths by:
- module;
- clock;
- source and destination;
- logic levels;
- logic delay against routing delay;
- fanout;
- resource type.

Group repeated paths so that the work does not go into one isolated case. If routing dominates, study congestion and
placement. If logic dominates, look at the RTL and at pipelining.

A local estimate of the minimum period is the period minus WNS: with 25 ns and WNS +5 ns it is 20 ns (50 MHz). It is
not a measurement, because Vivado implements the design differently under other constraints. Confirm each estimate
with a full run.

## Phase 3: optimize without changing the architecture

1. **Tool options:** try performance-oriented synthesis and implementation strategies, retiming where it applies, and
   post-place and post-route `phys_opt_design`. Compare with the same configuration and constraints. Check which
   options the installed Vivado (2024.2) offers: `help phys_opt_design`, `help place_design`, `help route_design`.
2. **Control fanout:** reduce the fanout of control signals with local register replication or hierarchical
   distribution. Avoid needless `DONT_TOUCH`. Check that replication keeps the reset and stall semantics.
3. **Resource inference:** check BRAM and DSP inference, carry chains, mux sizes and FSM encoding. Asynchronous reads
   prevent BRAM inference (see the open flow study's read-first finding). Memory changes can require a change of
   latency and protocol.
4. **Floorplanning:** use it only if the reports show distance or congestion problems. Pblocks need enough slack, and
   the result must be compared with automatic placement, because a rigid floorplan can make timing worse.

## Phase 4: microarchitecture changes

Add registers only on critical paths that phase 2 has shown to matter. Possible candidates:
- splitting the cache access into read and select;
- pipelined bus arbitration;
- registered coherence responses;
- a restructured ALU or forwarding network.

Pipeline changes must keep forwarding, stalls, flushes, precise exceptions and memory order.

For coherence changes, check that:
- invalidations still reach every copy;
- races between requests are handled;
- every request makes progress, with no deadlock;
- data stays consistent.

The existing multicore stress sweep and the SWMR checker cover these checks. For ready/valid interfaces, avoid
combinational loops and use elastic buffers where they fit.

Keep FPGA and ASIC variants behind parameters or separate modules with common tests. The ASIC flow
(`asic/librelane`) closes at 40 ns on IHP SG13G2 and must not regress.

## Phase 5: study the Lumiere history

```sh
git clone https://github.com/awemorris/lumiere-gpu.git
cd lumiere-gpu
git fetch --tags
git show --stat fpga-400mhz
git log --oneline --decorate fpga-400mhz
git log -p --all -- "*.v" "*.sv" "*.xdc" "*.tcl"
# once a suitable base commit is identified:
git diff --stat BASE fpga-400mhz
git diff BASE fpga-400mhz -- "*.v" "*.sv" "*.xdc" "*.tcl"
```

Look for changes in:
- the pipeline;
- RAMs;
- fanout;
- multiplexers;
- constraints;
- Vivado strategies.

Where reports exist, check:
- the part and the frequency;
- WNS;
- occupancy;
- whether the closure covers the whole GPU or a reduced configuration.

Reproduce each change on its own in Wally and measure its effect.

## Phase 6: frequency sweep

Start from the baseline's real frequency and try 40, 50, 60, 75, 90 and 100 MHz. For each frequency:
- set the physical clock and the constraints consistently;
- run the full implementation;
- keep the reports.

Do not change only the XDC when the MMCM generates another frequency. Every clock-derived constant must follow:
- `SYSTEMCLOCK`;
- the UART divisor;
- the timebase;
- the device tree, which the ZSBL rewrites.

The DDR3 interface (MIG or LiteDRAM) and its clock domain crossing are part of the budget. Refine between the last
pass and the first failure.

| MHz | Period (ns) | WNS / TNS | Hold | Result |
|---|---|---|---|---|
| 40 | 25.00 | | | pending |
| 50 | 20.00 | | | pending |
| 60 | 16.67 | | | pending |
| 75 | 13.33 | | | pending |
| 90 | 11.11 | | | pending |
| 100 | 10.00 | | | pending |

## Validation

Accept an implementation only if all of the following hold:
- setup and hold are met in every relevant domain;
- no critical path is unconstrained;
- the functional tests pass;
- alternative implementation strategies also meet timing, as a robustness check;
- on the board: Linux SMP boots, and memory, coherence and sustained-load tests pass (`membench2`, `pingpong`, SD).

Measure:
- cycles;
- retired instructions;
- IPC;
- cache and TLB misses;
- stalls;
- benchmarks (the SPEC test inputs on the board, using the PMU);
- LUT, FF, BRAM and DSP use;
- estimated power.

Use the same binaries and conditions for every configuration. Performance is approximately frequency × IPC: going from
40 MHz at IPC 0.8 to 100 MHz at IPC 0.6 raises throughput from 32 to 60 million instructions per second (1.875×).

| Configuration | Fmax | IPC | Resources / power |
|---|---|---|---|
| Original single hart | | | |
| Optimized single hart | | | |
| Coherent multicore, base | | | |
| Coherent multicore, optimized | | | |

## Indicative schedule

1. **Week 1:** confirm frequency and configuration; produce the reports; classify the critical paths.
2. **Week 2:** compare physical strategies, fanout and resource inference.
3. **Week 3:** study Lumiere and apply isolated RTL changes where justified.
4. **Week 4:** frequency sweep, functional regression and benchmarks.

**First deliverable:** the post-route checkpoint plus these reports for the current Wally:
- `timing_summary.rpt`;
- `critical_paths.rpt`;
- `fanout.rpt`;
- `utilization.rpt`.

They decide whether 100 MHz needs physical changes, microarchitecture changes, or both.

## Practical constraints on this PC

These come from earlier runs:
- Run a Vivado build alone, never next to a regression or a large build, inside a `systemd-run` scope with a memory
  limit.
- `derivgen` rewrites `config/deriv`. Do not run it in the same tree as another build.

## References

- [AMD Vivado documentation](https://docs.amd.com/): UG906 (design analysis and closure), UG903 (constraints), UG904
  (implementation), UG949 (methodology)
- [Nexys Video reference](https://digilent.com/reference/programmable-logic/nexys-video/start)
- [Open flow optimization study](2026-10-31-open-flow-optimization-study.md)
- [ADR 0026: coherent L1 data caches](../decisions/0026-coherent-l1-data-caches.md)
