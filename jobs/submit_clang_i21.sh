#!/bin/bash
# From hear_repro, submit the Clang campaign in sequence (at most four nodes).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
test -x build_clang_i21/bin/osu_allreduce_int
DEST="$ROOT/jobs/clang_i21"
mkdir -p "$DEST" "$ROOT/results/impi21_clang"
chmod 777 "$ROOT/results/impi21_clang"

manifest="$ROOT/results/impi21_clang/jobs.tsv"
if [ -s "$manifest" ]; then
    echo "An existing submission is recorded in $manifest"
    exit 1
fi
previous=
for job in i21_fig5 local i21_p2 i21_p4 i21_security; do
    template="$ROOT/jobs/$job.pbs.in"
    if [ "$job" = local ]; then
        template="$ROOT/jobs/i21_fig5.pbs.in"
    fi
    batch="$DEST/$job.pbs"
    awk -v root="$ROOT" -v previous="$previous" -v job="$job" '
        /^#PBS -W depend=/ { next }
        /^bash / {
            if (previous != "") print "#PBS -W depend=afterany:" previous
            print "bash " root "/jobs/" job ".sh " root
            next
        }
        { print }
    ' "$template" > "$batch"
    previous=$(qsub "$batch" < /dev/null)
    printf '%s\t%s\n' "$job" "$previous" | tee -a "$manifest"
done
