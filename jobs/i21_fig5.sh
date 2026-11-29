#!/bin/bash
# Intel MPI 2021 campaign, job B (1 node): Fig 5 single-core encryption speed, same sweep as fig5.sh
# (authors' scripts/single_core_encr_tput.py). The benchmark does no communication, so the MPI
# library should not change these numbers; it is rerun with Intel MPI 2021 loaded for completeness.
ROOT="$1"; source "$ROOT/jobs/i21_common.sh"
D="$OUT/logs_single_core_tput"; mkdir -p "$D"
exec > "$OUT/i21_fig5_$JOBNUM.log" 2>&1
i21_header; echo "no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo)"
for dtype in int float; do
  if [ "$dtype" = float ]; then funcs="aesni_unroll naive"; else funcs="aesni aesni_unroll sha1avx2 sha1sse2 naive"; fi
  for func in $funcs; do
    for j in $(seq 1 21); do
      n=$((2**j))
      # The SHA-1/AVX2 kernel requires at least eight integers.
      if [ "$func" = sha1avx2 ] && [ "$n" -lt 8 ]; then continue; fi
      taskset -c 0 "$BIN/encr_perf_test" 1000 $n 1 $dtype sum $func \
          > "$D/single_core_encr_tput.$dtype.sum.$func.$n.log" 2>&1
    done
    echo "$(stamp) $dtype/$func (2M items): $(grep -h 'throughput' "$D/single_core_encr_tput.$dtype.sum.$func.2097152.log" | awk '{printf "%s %s GB/s; ", $2, $4}')"
  done
done
echo "== $(stamp) i21_fig5 done"
