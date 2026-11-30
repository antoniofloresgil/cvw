# Raising Wally's clock on the Nexys Video: baseline and critical paths (phases 1 and 2)

Date: 2026-11-29. Branch `fpga-fmax`, from `main` at `14d8e2070`. Part of the
[plan](2026-11-28-fpga-fmax-plan.md); phases 3 to 6 are not started.

## Method

`fpga/generator/baseline-build.sh <variant> <dir>` builds one Nexys Video variant with the unchanged flow (Vivado
2024.2, `xc7a200tsbg484-1`, strategy `Performance_Explore`, 20 MHz, no ILA), keeps the post-route checkpoint and runs
`baseline-reports.tcl` on it: clocks, `check_timing`, timing summary, 50 worst setup paths, 20 worst hold paths, fanout,
design analysis, congestion, hierarchical utilization, clock interaction, CDC, clock utilization, exceptions and
methodology, plus `paths.csv` (the 500 worst setup paths inside Wally's clock). `classify-paths.py` groups those paths
by start and end module.

The reports are kept outside the repository, in `/datos/cvw-artifacts/fmax-baseline-20261129/<variant>/`, with the
checkpoint, the bitstream and `build-params.txt` (commit, make arguments). Builds were run one after the other under a
16 GB `systemd-run` limit.

Wally's clock is `clk_out3_mmcm` (50 ns). The global worst slack of the design is not Wally's: in the `smp` build it is a
reset path of the DDR3 interface (+0.648 ns), so every number below is for Wally's clock only.

## Variants

| Variant | Configuration | Harts | L1 caches |
|---|---|---|---|
| `single` | `fpganexysvideo` | 1 | core's own, no coherence |
| `smp` | `fpganexysvideosmp`, as in `docs/fpga-multicore.md` | 2 | private 8 KiB MSI caches of the SoC's memory system, the core's caches off |
| `smpl1` | `fpganexysvideosmpl1` | 2 | core's own, coherent (ADR 0026), bursts, cache-to-cache transfer |

## Baseline

| | `single` | `smp` | `smpl1` |
|---|---|---|---|
| Setup WNS, Wally clock | +0.192 ns | +1.801 ns | +0.381 ns |
| Hold WHS, Wally clock | +0.032 ns | +0.037 ns | +0.027 ns |
| Worst path, logic levels | 48 | 41 (mean of 500) | 51 |
| Worst path, logic / routing | 7.8 / 41.5 ns | | 8.6 / 41.2 ns |
| 500 worst paths: routing share | 84 % | 84 % | 80 % |
| Largest fanout on those paths | 459 | 459 | 459 |

Timing is met in all three. The slack is not the maximum frequency: Vivado stops working on a path once it meets
timing, so "period minus WNS" is only an estimate (phase 6 measures it).

## What limits the clock

In the three variants the paths are one long combinational chain, whose routing takes 80 to 84 % of the delay. Its
start is in the load/store unit and its end in the fetch side:

```text
hptw (walker state, PTE) / AddressM
  -> zicclsm_align (misalignment, only in smpl1)
  -> dmmu: TLB CAM  -> PMP checker  -> TLB (hit, fault)
  -> csr (privilege and PMP configuration) / AHB cache FSM
  -> hzu (hazard unit: stalls and flushes), with fdivsqrtfsm in the stall
  -> ifu: pcreg -> bpred (direction and target predictor, PC mux) -> icache LRU / ebu IFUInput
```

The 500 worst paths of each variant:

| Variant | Start (share) | End (share) |
|---|---|---|
| `single` | `lsu/hptw` 100 % | `icache` 93 %, `ahbaxibridge` 4 %, `csr` 2 % |
| `smp` | `lsu/hptw` 100 % | `bpred` 73 %, `pcreg` 12 %, `csr` 6 %, `AlignedInstrRawDFlop` 6 % |
| `smpl1` | `lsu/AddressMReg` 100 % | `icache` 63 %, `dcache` of hart 1 35 %, `bpred` 2 % |

Observations for the next phases:
- The three variants limit on the same logic of the core (the data translation result, through PMP, into the stalls and
  the next PC). It is not the coherence or the interconnect, since `smp` has no coherence and `single` no second hart.
- The chain passes through `hzu`, so the stall and flush of the whole pipeline depend combinationally on the TLB and PMP
  outcome of the memory stage, and the `fdivsqrtfsm` appears in it too.
- Fanout reaches 459 in every variant (a control signal, not yet identified by name): a candidate for replication.
- `smp` has more slack (1.8 ns) because its core's caches are off and it has no `zicclsm_align`.
- The `smpl1` bitstream with ILA (`COH_ILA`, 2026-11-29) had WNS +0.472 ns; without ILA it is +0.381 ns, within the
  noise of one implementation run.

## Next

1. Identify the net with fanout 459 and the cells of `hzu` that mix the TLB/PMP outcome into the stalls (phase 2 detail).
2. Phase 3: compare Vivado strategies and `phys_opt_design` on `smpl1` and `single` at the same 20 MHz, then raise the
   clock in steps (phase 6) to see which one first fails.

## Phase 3: tool options on `smpl1` (2026-11-30)

To see what the tool can still give, `smpl1` was built at 25 MHz (40 ns, a clock that does not close) and the same
synthesis was implemented with other strategies (`strategy-sweep.tcl`). The slack is Wally's clock, after route:

| Implementation strategy | WNS | TNS | Result |
|---|---|---|---|
| `Performance_Explore` (the current one) | **-2.933 ns** | -6941 | reference, about 42.9 ns (23.3 MHz) |
| `Performance_NetDelay_high` | -2.940 ns | -7168 | same |
| `Performance_Retiming` | -3.795 ns | -11071 | worse |
| `Performance_ExplorePostRoutePhysOpt` | -3.020 ns (before the crash) | -6869 | Vivado crashed in the post-route `phys_opt_design`, twice |
| `Performance_ExtraTimingOpt` | | | Vivado crashed in `route_design` |

Findings:
- **No strategy beats the current one.** Under pressure, `Performance_Explore` reaches about 42.9 ns, against 49.6 ns
  when the clock is relaxed to 50 ns (WNS +0.381 ns): the tool already gives about 14 % more than the 20 MHz build shows,
  and the others bring no more. The 20 MHz build is not the limit, but the limit is near 23 MHz.
- **Fanout is not the problem.** On the worst `smpl1` path the nets of fanout 100 or more (`FDivBusyE`, 303;
  `fdivsqrtfsm/state_reg[1]_1`, 458; `StallM`, 108) cost 4.6 ns of 41.2 ns of routing, and in `single` the one such net
  (`FlushW` of the TLB, 268) costs 1.0 ns. Replicating them can give 1 to 3 ns, not more.
- **The cause is in the logic.** About 50 LUT levels in one chain, whose routing is 0.8 ns per level on average.
  `FDivBusyE = (state == BUSY) | IFDivStartE`, and `IFDivStartE` includes `~StallM` (`fdivsqrtfsm.sv`): the stall of the
  memory stage, which depends on the data TLB, PMP and cache hit, reaches the divider and from there the stalls and
  flushes of every stage and the next PC. Breaking this dependence is a phase 4 change, not a tool option.
- Reproducibility: the same `smpl1` build at 20 MHz gave exactly the same slack twice (+0.381 ns).
- `make` generates the MMCM IP once and does not notice a new `SYSTEMCLOCK` (the first 25 MHz build was in fact a second
  20 MHz one); `baseline-build.sh` now removes it before building.

Not tried: the other strategies of the sweep list, synthesis-side options (retiming in synthesis, `-fanout_limit`) and
Pblocks. With these results they are unlikely to bring more than a few percent, so the next step is phase 4.

## Phase 4, option A: `FDivStallE` for the hazard unit (2026-11-30, branch `fmax-divbusy`, inconclusive)

Idea: `FDivBusyE = (state == BUSY) | IFDivStartE` and `IFDivStartE` includes `~StallM`, so the late `StallM` reaches the
stalls and flushes through the divider, 2.8 ns after `StallM` on the worst `smpl1` path. The change gives the hazard unit
its own `FDivStallE = (state == BUSY) | DivWantE`, which does not wait for `StallM`. `FDivBusyE` stays as it was, because
it also enables registers that must change only when the divide really starts (the iteration registers of
`fdivsqrtiter` and `fctrl`'s `FDivStartE`: giving the hazard unit a `FDivBusyE` that is 1 while a divide waits for
`StallM` would clear `FDivStartE` and the divide would never start).

Where the two versions differ: `StallM = 1`, a divide waiting to start in Execute, a misprediction of that divide
(`BPWrongE`) and no trap. The old logic flushes Execute and with it the divide, the new one keeps it.

Checks done: `lint-wally` passes in every standard configuration; `divflushstall` (the existing test of a divide
mispredicted as a jump held by an external stall) and 289 of 290 other tests pass (the 72 coverage tests of rv64gc, ACT
`M`, `D`, `F` and `Zmmul`). The one failure, `uartLSRerr`, fails identically on `main` without the change. Not checked:
whether `divflushstall` reaches the corner above; a directed test would be needed.

Timing: **no result.** The `smpl1` build at 25 MHz took more than 3 h of routing without finishing (the unchanged design
closed it in 1 h, at WNS -2.933 ns), and at 20 MHz the build was past 2.5 h with an intermediate WNS of -0.5 ns (the
unchanged design: 27 min, +0.381 ns). Both were stopped. With one run per version this cannot be attributed to the
change: a small change of netlist moves the whole placement, and Vivado's variation between runs can be larger than the
1.5 to 2 ns expected here. A fair comparison needs several runs per version (placement seeds, or `Performance_Explore`
against other strategies on the same netlist) or a comparison of the paths themselves.
