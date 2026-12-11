#!/bin/bash
# SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
# Stage SPEC CPU 2026 workloads for profile.sh from the group's XiangShan image inputs, so that Wally runs exactly the
# same single reference command (refN = the N-th command of SPEC's speccmds.cmd) with the same inputs and binary:
#   stage-xs.sh <stage dir> <SPEC benchmark>=<workload>...        e.g. stage-xs.sh /datos/tmp/ckpt/ref/stage 753.ns3_r=ns3_r_ref5
# Each workload directory $WL/<workload>/ holds spec/ (the static rv64gc binary and the inputs) and run.sh
# ("cd /spec && <command>"), made by XiangShan's scripts/cluster/spec-repro/12-gen-image-inputs.sh.  The stage gets
# <stage dir>/<benchmark>/ (hard links to spec/) with cmds = that command, and workload = the workload's name.
# SPEC files: keep the stage outside git and do not publish it.
set -euo pipefail
[ $# -ge 2 ] || { sed -n '2,10p' "$0" | sed 's/^# \?//'; exit 1; }
STAGE=$1; shift
WL=${WL:-/datos/xs-logs/spec-repro/image/wl}
mkdir -p "$STAGE"
for pair in "$@"; do
    b=${pair%%=*} w=${pair#*=}
    [ -f "$WL/$w/run.sh" ] && [ -d "$WL/$w/spec" ] || { echo "no $WL/$w/{run.sh,spec}" >&2; exit 1; }
    cmd=$(grep -E '^cd /spec && ' "$WL/$w/run.sh" | sed 's|^cd /spec && ||')
    [ "$(grep -cE '^cd /spec && ' "$WL/$w/run.sh")" = 1 ] || { echo "$w: expected one command in run.sh" >&2; exit 1; }
    rm -rf "${STAGE:?}/$b"
    cp -al "$WL/$w/spec" "$STAGE/$b" 2>/dev/null || cp -a "$WL/$w/spec" "$STAGE/$b"
    echo "$cmd" > "$STAGE/$b/cmds"
    echo "$w" > "$STAGE/$b/workload"
    echo "$b: $w, $(du -sh "$STAGE/$b" | cut -f1): $cmd"
done
