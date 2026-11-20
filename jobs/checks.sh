#!/bin/bash
# Job A (1 node): clang build checks, security slices across compilers, and the
# encryption-under-contention measurement used by the prediction model.
ROOT="$1"; ONLY="${2:-}"   # optional: only builds whose name contains ONLY (e.g. clang)
source "$ROOT/jobs/common.sh"
[ -f "$ROOT/jobs/cancel_$JOBNUM" ] && { echo "job $JOBNUM cancelled by marker"; exit 0; }
. /opt/apps/intel/compilers_and_libraries_2018.2.199/linux/bin/compilervars.sh intel64 >/dev/null 2>&1  # icpc runtime
OUT="$RES/checks"; mkdir -p "$OUT"; chmod 777 "$OUT" 2>/dev/null
exec > "$OUT/checks_$JOBNUM${ONLY:+_$ONLY}.log" 2>&1
echo "== $(stamp) job $PBS_JOBID on $(hostname) no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo)"
lscpu | grep -E "^Model name|^Thread|^Socket|^CPU MHz|^NUMA node[0-9]"
NC=${#PCPUS[@]}; echo "physical cores used for pinning ($NC): ${PCPUS[*]}"

echo "== 1. single-core AES-NI speed per compiler (core 0)"
for build in build build_gcc9 build_icc build_clang; do
  [ -x "$ROOT/$build/bin/encr_perf_test" ] || continue
  [ -n "$ONLY" ] && [[ "$build" != *"$ONLY"* ]] && continue
  for spec in "int aesni" "int aesni_unroll" "float aesni_unroll"; do
    set -- $spec
    for n in 65536 2097152; do
      r=$(taskset -c ${PCPUS[0]} "$ROOT/$build/bin/encr_perf_test" 1000 $n 1 $1 sum $2 | awk '/throughput/{printf "%s=%s ", $2, $4}')
      echo "$build $1 $2 items=$n $r"
    done
  done
done

if [ -f "$ROOT/build_clang/lib/libhear_dcheck_pipelined.so" ]; then
echo "== 2. DCHECK (memcmp vs plain MPI) with the clang libhear, pipelined, int sum, 20 ranks"
mpirun -n 20 -ppn 20 -hosts "$(hosts_csv 1)" -genv LD_PRELOAD "$ROOT/build_clang/lib/libhear_dcheck_pipelined.so" \
    -genv HEAR_ENABLE_AESNI 1 -genv HEAR_PIPELINING_BLOCK_SIZE 65536 -genv HEAR_MPOOL_SBUF_LEN 2097152 \
    "$BIN/osu_allreduce_int" -m 4:16777216 -i 10 -x 2 > "$OUT/dcheck_clang.log" 2>&1
echo "dcheck_clang rc=$? sizes=$(grep -cE '^[0-9]+ ' "$OUT/dcheck_clang.log")"
fi

echo "== 3. security slices: authors' code, 3 slices x every build, one process per core"
SLICES="0:512 4194304:4194816 8388096:8388608"
core=0
for b in "$ROOT"/build_seccheck/*; do
  name=$(basename "$b"); [ -n "$ONLY" ] && [[ "$name" != *"$ONLY"* ]] && continue
  d="$OUT/sec/$name"; mkdir -p "$d/tests/security"
  for s in $SLICES; do
    ( cd "$d" && taskset -c ${PCPUS[core % NC]} "$b" ${s%:*} ${s#*:} > "slice_${s%:*}.log" 2>&1 ) &
    core=$((core + 1))
    if [ $((core % NC)) -eq 0 ]; then wait; fi
  done
done
wait
for s in $SLICES; do
  a=${s%:*}; b=${s#*:}
  echo "-- slice [$a,$b): md5 of the per-ciphertext max counts, per build"
  for d in "$OUT"/sec/*; do
    f="$d/tests/security/mantissas_overall_$a-$b.csv"
    printf '%-20s %s  %s\n' "$(basename "$d")" "$(md5sum < "$f" | cut -c1-12)" "$(grep 'max count' "$d/slice_$a.log" | tr '\n' ';')"
  done
done

echo "== 4. encryption speed with k cores encrypting 16 MiB at once (spread evenly over the node)"
for spec in "build int aesni" "build float aesni_unroll" "build_gcc9 float aesni_unroll" "build_clang float aesni_unroll" "build_clang int aesni"; do
  set -- $spec
  [ -x "$ROOT/$1/bin/encr_perf_test" ] || continue
  [ -n "$ONLY" ] && [[ "$1" != *"$ONLY"* ]] && continue
  for k in 1 2 4 10 20; do
    step=$((NC / k)); tmp="$OUT/contend_$$"; mkdir -p "$tmp"
    for i in $(seq 0 $((k - 1))); do
      taskset -c ${PCPUS[i * step]} "$ROOT/$1/bin/encr_perf_test" 100 4194304 1 $2 sum $3 > "$tmp/$i.log" 2>&1 &
    done
    wait
    awk -v b="$1" -v d="$2" -v f="$3" -v k="$k" '/encryption throughput/{e+=$4; n++} /decryption throughput/{dd+=$4}
         END{printf "contention %s %s %s k=%d enc_per_core=%.4g dec_per_core=%.4g\n", b, d, f, k, e/n, dd/n}' "$tmp"/*.log
    rm -rf "$tmp"
  done
done
echo "== $(stamp) done"
