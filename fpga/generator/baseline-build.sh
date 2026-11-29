#!/bin/bash
# Phase 1 of the fpga-fmax plan: build one Nexys Video variant, keep its post-route checkpoint and write the
# baseline reports (baseline-reports.tcl) into <output directory>.
#
#   baseline-build.sh <variant> <output directory> [SYSTEMCLOCK in Hz]
#
# A third argument sets Wally's clock (default: the Makefile's 20 MHz); the MMCM and the ZSBL follow it.
#
# Variants (every one without ILA, so the three are comparable):
#   single   fpganexysvideo, one hart
#   smp      fpganexysvideosmp, two harts with private caches, no coherence
#   smpl1    fpganexysvideosmpl1, two harts with coherent L1 data caches (bursts, cache-to-cache transfer)
#
# Run it alone (never next to a regression or a large build), from fpga/generator with setup.sh sourced and
# Vivado's settings64.sh sourced; wrap it in `systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0`.
set -u
variant=$1
out=$2
clock=${3:-}
here=$(cd "$(dirname "$0")" && pwd)
cd "$here"
case $variant in
    single) args=(VIVADOCONFIG=fpganexysvideo NHARTS=1 NO_ILA=1) ;;
    smp)    args=(VIVADOCONFIG=fpganexysvideosmp NHARTS=2 NO_ILA=1
                  "SOCGENERICS=NCORES=2 PRIVATE_DCACHE=1'b1 PRIVATE_ICACHE=1'b1 LOCAL_DCACHE_READS=1'b1 LOCAL_DCACHE_WRITES=1'b1 CACHE_TO_CACHE=1'b1 CACHE_BURSTS=1'b1 COHERENCE_BANKS=2 PRIVATE_DCACHE_WORDS=1024 PRIVATE_ICACHE_WORDS=1024 PRIVATE_DCACHE_LINE_WORDS=4 PRIVATE_ICACHE_LINE_WORDS=4") ;;
    smpl1)  args=(VIVADOCONFIG=fpganexysvideosmpl1 NHARTS=2 NO_ILA=1
                  "SOCGENERICS=NCORES=2 COHERENT_L1=1'b1 CACHE_TO_CACHE=1'b1") ;;
    *) echo "unknown variant $variant" >&2; exit 2 ;;
esac
[ -n "$clock" ] && args+=("SYSTEMCLOCK=$clock")
# make generates the MMCM IP once (IP/mmcm-nexysvideo.log is its stamp) and does not notice a new SYSTEMCLOCK
rm -rf IP/mmcm.cache IP/mmcm.gen IP/mmcm.hw IP/mmcm.ip_user_files IP/mmcm.runs IP/mmcm.srcs IP/mmcm.xpr IP/mmcm.log IP/mmcm-nexysvideo.log
mkdir -p "$out"
stamp=$(mktemp)
make nexysvideo "${args[@]}" > "$out/build.log" 2>&1
rc=$?
echo "make rc=$rc"
dcp=$(find WallyFPGA.runs/impl_1 -name fpgaTop_routed.dcp -newer "$stamp" 2>/dev/null | head -1)
rm -f "$stamp"
[ $rc -eq 0 ] && [ -f "$dcp" ] || { echo "no routed checkpoint (make rc=$rc)" >&2; exit 1; }
cp "$dcp" "$out/fpgaTop_routed.dcp"
cp WallyFPGA.runs/impl_1/fpgaTop.bit "$out/" 2>/dev/null
{
    echo "variant: $variant"
    echo "make args: ${args[*]}"
    echo "commit: $(git rev-parse HEAD) ($(git rev-parse --abbrev-ref HEAD))"
    echo "built: $(date -Is)"
    echo "SYSTEMCLOCK: ${clock:-20000000}"
    grep -m1 "strategy" "$here/wally.tcl" >/dev/null && echo "strategy: Performance_Explore (wally.tcl; ExplorePostRoutePhysOpt when DEBUG_SUPPORTED)"
} > "$out/build-params.txt"
vivado -mode batch -nojournal -log "$out/reports.log" -source baseline-reports.tcl -tclargs "$out/fpgaTop_routed.dcp" "$out/reports"
cat "$out/reports/summary.txt"
