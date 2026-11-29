#!/bin/bash
ROOT="$1"; source "$ROOT/jobs/i21_common.sh"
S="$OUT/security"; mkdir -p "$S/tests/security"; chmod -R 777 "$S" 2>/dev/null
exec > "$S/i21_security_$JOBNUM.log" 2>&1
i21_header
cd "$S"
time timeout 16200 mpirun -n 80 -ppn 20 -hosts "$(hosts_csv 4)" "$BIN/security_80"
rc=$?
echo "== $(stamp) security done, rc=$rc"
ls tests/security | head; du -sh tests/security
exit "$rc"
