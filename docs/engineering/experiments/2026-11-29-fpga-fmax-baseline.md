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
