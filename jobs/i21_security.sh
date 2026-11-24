#!/bin/bash
# Intel MPI 2021 campaign, job D (4 nodes): §5.3.1 security enumeration, same binary as security.sh.
# Pure computation (MPI only splits the plaintexts across 80 ranks), so the output should be
# byte-identical to the Intel MPI 2018 run; the end of the log compares checksums with it.
ROOT="$1"; source "$ROOT/jobs/i21_common.sh"
S="$OUT/security"; mkdir -p "$S/tests/security"; chmod -R 777 "$S" 2>/dev/null
exec > "$S/i21_security_$JOBNUM.log" 2>&1
i21_header
cd "$S"
time mpirun -n 80 -ppn 20 -hosts "$(hosts_csv 4)" "$BIN/security_80"
echo "== $(stamp) security done, rc=$?"
ls tests/security | head; du -sh tests/security
OLD="$RES/security/tests/security"
if [ -d "$OLD" ]; then
    n=0; same=0
    for f in tests/security/*; do
        o="$OLD/$(basename "$f")"; [ -f "$o" ] || continue
        n=$((n+1)); cmp -s "$f" "$o" && same=$((same+1))
    done
    echo "== compared with the Intel MPI 2018 run: $same of $n files byte-identical"
else
    echo "== Intel MPI 2018 output files not on disk; compare totals in the analysis"
fi
