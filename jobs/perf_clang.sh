#!/bin/bash
# Job B: checks the prediction that a clang-built libhear lowers the Fig 9 overhead.
# Self-contained: native, GCC 4.8.5, GCC 9.3 and clang 9 runs of each DNN proxy in the same job
# on the same nodes, plus 16 MiB float Allreduces with each build (the proxies use the float path).
# Runs on however many nodes the job gets, 20 ranks per node. Planned for 4 nodes; it ran on one
# (compute00) because another user's jobs held every Hyper-Threading-off node for hours and
# compute07 rejects the job account's SSH logins, so mpirun cannot start ranks there.
ROOT="$1"; source "$ROOT/jobs/common.sh"; source "$ROOT/jobs/osu_lib.sh"
export I_MPI_FABRICS=shm:dapl
# One rank per physical core, also on Hyper-Threading nodes (compute00/05/07)
export I_MPI_PIN_DOMAIN=core
OUT="$RES/perf"; exec > "$OUT/perf_clang_$JOBNUM.log" 2>&1
N=${#NODES[@]}; NP=$((20 * N)); HN=$(hosts_csv "$N")
TMO=2400
echo "== $(stamp) job $PBS_JOBID on ${NODES[*]}: $NP ranks"
# job A's per-slice CSVs (~680 MB, owned by the job account) are summarised in its log: free the space
rm -f "$RES"/checks/sec/*/tests/security/mantissas_overall_*.csv
timeout 60 mpirun -n "$N" -ppn 1 -hosts "$HN" sh -c 'echo "$(hostname): no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo) $(lscpu | grep -E "^Model name|^Thread" | tr -s " " | tr "\n" " ")"'
D="$OUT/logs_dnn_b"; mkdir -p "$D"
hear_dnn() { HENV=(-genv LD_PRELOAD "$ROOT/$1/lib/libhear_release.so" -genv HEAR_ENABLE_AESNI 1 \
                   -genv HEAR_PIPELINING_BLOCK_SIZE 262144 -genv HEAR_MPOOL_SBUF_LEN 8388608); }
# Controls: native MPI chunked exactly like HEAR's pipeline but not encrypted, and synchronous
# (non-pipelined) HEAR, whose send buffer must hold the largest gradient bucket (26.3 MB).
chunk_dnn() { HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE 262144); }
sync_dnn()  { HENV=(-genv LD_PRELOAD "$ROOT/$1/lib/libhear_release_mpool.so" -genv HEAR_ENABLE_AESNI 1 \
                    -genv HEAR_MPOOL_SBUF_LEN 33554432); }
echo "== Fig 9 at $NP ranks: native, chunked native, three libhear builds, synchronous HEAR (ResNet: 5+10 iterations)"
for app in cosmoflow dlrm resnet_short; do
    name=${app%_short}
    native;               osu_run "$D/$name.baseline.$NP.log"   $NP 20 "$HN" "$BIN/$app"
    chunk_dnn;            osu_run "$D/$name.chunked.$NP.log"    $NP 20 "$HN" "$BIN/$app"
    hear_dnn build;       osu_run "$D/$name.hear-gcc48.$NP.log" $NP 20 "$HN" "$BIN/$app"
    hear_dnn build_gcc9;  osu_run "$D/$name.hear-gcc9.$NP.log"  $NP 20 "$HN" "$BIN/$app"
    hear_dnn build_clang; osu_run "$D/$name.hear-clang.$NP.log" $NP 20 "$HN" "$BIN/$app"
    sync_dnn build_gcc9;  osu_run "$D/$name.sync-gcc9.$NP.log"  $NP 20 "$HN" "$BIN/$app"
    sync_dnn build_clang; osu_run "$D/$name.sync-clang.$NP.log" $NP 20 "$HN" "$BIN/$app"
    grep -h "iteration" "$D/$name".*.$NP.log
done
echo "== 16 MiB float Allreduce with each build (sync and 1 MiB pipelined), $NP ranks"
DF="$OUT/logs_float_b"; mkdir -p "$DF"
native; osu_run "$DF/float.baseline.$NP.log" $NP 20 "$HN" "$BIN/osu_allreduce_float" -m 16777216:16777216 -f -i $LARGE_ITERS
HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE 262144)   # native MPI, chunked like the pipeline
osu_run "$DF/float.chunked.$NP.log" $NP 20 "$HN" "$BIN/osu_allreduce_float" -m 16777216:16777216 -f -i $LARGE_ITERS
for b in build build_gcc9 build_clang; do
    HENV=(-genv LD_PRELOAD "$ROOT/$b/lib/libhear_release_mpool.so" -genv HEAR_ENABLE_AESNI 1 -genv HEAR_MPOOL_SBUF_LEN 16777216)
    osu_run "$DF/float.sync-$b.$NP.log" $NP 20 "$HN" "$BIN/osu_allreduce_float" -m 16777216:16777216 -f -i $LARGE_ITERS
    HENV=(-genv LD_PRELOAD "$ROOT/$b/lib/libhear_release.so" -genv HEAR_ENABLE_AESNI 1 -genv HEAR_PIPELINING_BLOCK_SIZE 262144 -genv HEAR_MPOOL_SBUF_LEN 8388608)
    osu_run "$DF/float.pipe-$b.$NP.log" $NP 20 "$HN" "$BIN/osu_allreduce_float" -m 16777216:16777216 -f -i $LARGE_ITERS
done
echo "== Fig 6 on these nodes: 16 MiB int Allreduce, GCC 4.8.5 build, $NP ranks"
DI="$OUT/logs_int_b"; mkdir -p "$DI"
native; osu_run "$DI/int.baseline.$NP.log" $NP 20 "$HN" "$BIN/osu_allreduce_int" -m 16777216:16777216 -f -i $LARGE_ITERS
HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE 262144)
osu_run "$DI/int.chunked.$NP.log" $NP 20 "$HN" "$BIN/osu_allreduce_int" -m 16777216:16777216 -f -i $LARGE_ITERS
hear_sync_big 16777216;   osu_run "$DI/int.sync-build.$NP.log" $NP 20 "$HN" "$BIN/osu_allreduce_int" -m 16777216:16777216 -f -i $LARGE_ITERS
hear_pipe 262144 8388608; osu_run "$DI/int.pipe-build.$NP.log" $NP 20 "$HN" "$BIN/osu_allreduce_int" -m 16777216:16777216 -f -i $LARGE_ITERS
echo "== $(stamp) perf_clang done"
