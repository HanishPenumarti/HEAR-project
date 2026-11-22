#!/bin/bash
# Fig 5 with the paper's conditions as close as this cluster allows: the clang build of the
# authors' encr_perf_test (clang 9.0.0; the paper used clang 13) on a Turbo Boost node
# (compute00/05/07; the paper's Xeon E5-2695 v4 also runs with Turbo). Same sweep as fig5.sh and
# the authors' scripts/single_core_encr_tput.py: 1000 iterations, 2^1..2^21 items, every PRF the
# binary supports (int: 5, float: naive + aesni_unroll), one core of an otherwise idle node.
# No mpirun, so compute07 (which rejects the job account's SSH logins) is fine for this job.
# Output goes to its own folder; the Turbo-off GCC 4.8.5 logs of Fig 5 are not touched.
ROOT="$1"; source "$ROOT/jobs/common.sh"
OUT="$RES/local"; D="$OUT/logs_single_core_tput_clang_turbo"; mkdir -p "$D"
exec > "$OUT/fig5_clang_$JOBNUM.log" 2>&1
B="$ROOT/build_clang/bin/encr_perf_test"
C=${PCPUS[0]}   # first physical core (Hyper-Threading is on; its sibling stays idle)
echo "== $(stamp) job $PBS_JOBID on $(hostname) no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo) core=$C load=$(cut -d' ' -f1 /proc/loadavg)"
echo "$(lscpu | grep -E '^Model name|^Thread|^CPU max MHz' | tr -s ' ' | tr '\n' ' ')"
for dtype in int float; do
  if [ "$dtype" = float ]; then funcs="aesni_unroll naive"; else funcs="aesni aesni_unroll sha1avx2 sha1sse2 naive"; fi
  for func in $funcs; do
    for j in $(seq 1 21); do
      n=$((2**j))
      taskset -c "$C" "$B" 1000 $n 1 $dtype sum $func > "$D/single_core_encr_tput.$dtype.sum.$func.$n.log" 2>&1
    done
    echo "$(stamp) $dtype/$func (2M items): $(grep -h 'throughput' "$D/single_core_encr_tput.$dtype.sum.$func.2097152.log" | awk '{printf "%s %s GB/s; ", $2, $4}')"
  done
done
echo "== $(stamp) done"
