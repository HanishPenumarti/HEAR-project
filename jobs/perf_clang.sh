#!/bin/bash
# Job B: checks the prediction that a clang-built libhear lowers the Fig 9 overhead.
# Self-contained: native, GCC 4.8.5, GCC 9.3 and clang 9 runs of each DNN proxy in the same job
# on the same nodes, plus 16 MiB float Allreduces with each build (the proxies use the float path).
# Runs on however many nodes the job gets, 20 ranks per node. Planned for 4 nodes; it first ran on
# one (compute00, job 31125) because another user's jobs held every Hyper-Threading-off node for
# hours and compute07 rejects the job account's SSH logins, so mpirun cannot start ranks there.
# The 4-node run (compute01-04, perf_clang4.pbs.in) also records Intel MPI's IPM statistics for
# every run (time inside MPI per rank, so encryption time and waiting can be told apart; the
# statistics changed one-node timings by at most 2%, job 31224) and times a 26.3 MB Allreduce, the
# largest ResNet-152 gradient bucket, to compare the proxies' Allreduce time with the benchmark's.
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
timeout 60 mpirun -n "$N" -ppn 1 -hosts "$HN" sh -c 'echo "$(hostname): no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo) memlock=$(ulimit -l) ib=$(cat /sys/class/infiniband/*/ports/1/rate 2>/dev/null | head -1)/$(cat /sys/class/infiniband/*/ports/1/state 2>/dev/null | head -1) load=$(cut -d" " -f1 /proc/loadavg) $(lscpu | grep -E "^Model name|^Thread" | tr -s " " | tr "\n" " ")"'
D="$OUT/logs_dnn_b"; mkdir -p "$D"
hear_dnn() { HENV=(-genv LD_PRELOAD "$ROOT/$1/lib/libhear_release.so" -genv HEAR_ENABLE_AESNI 1 \
                   -genv HEAR_PIPELINING_BLOCK_SIZE 262144 -genv HEAR_MPOOL_SBUF_LEN 8388608); }
# Controls: native MPI chunked exactly like HEAR's pipeline but not encrypted, and synchronous
# (non-pipelined) HEAR, whose send buffer must hold the largest gradient bucket (26.3 MB).
chunk_dnn() { HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE 262144); }
sync_dnn()  { HENV=(-genv LD_PRELOAD "$ROOT/$1/lib/libhear_release_mpool.so" -genv HEAR_ENABLE_AESNI 1 \
                    -genv HEAR_MPOOL_SBUF_LEN 33554432); }
# run <log> <binary> [args]: all ranks, HENV already set. On more than one node every run also
# writes Intel MPI's IPM statistics next to its log (<log>.ipm).
run() {
    local log=$1; shift
    [ "$N" -gt 1 ] && HENV+=(-genv I_MPI_STATS ipm -genv I_MPI_STATS_FILE "${log%.log}.ipm")
    osu_run "$log" $NP 20 "$HN" "$@"
}
dnn_run() { run "$D/$name.$1.$NP.log" "$BIN/$app"; }   # dnn_run <mode>
echo "== Fig 9 at $NP ranks: native, chunked native, three libhear builds, synchronous HEAR (ResNet: 5+10 iterations)"
for app in cosmoflow dlrm resnet_short; do
    name=${app%_short}
    native;               dnn_run baseline
    chunk_dnn;            dnn_run chunked
    hear_dnn build;       dnn_run hear-gcc48
    hear_dnn build_gcc9;  dnn_run hear-gcc9
    hear_dnn build_clang; dnn_run hear-clang
    sync_dnn build_gcc9;  dnn_run sync-gcc9
    sync_dnn build_clang; dnn_run sync-clang
    grep -h "iteration" "$D/$name".*.$NP.log
done
if [ "$N" -gt 1 ]; then
    echo "== 26.3 MB float Allreduce (largest ResNet-152 bucket), 50 iterations, $NP ranks"
    DF="$OUT/logs_float_b"; mkdir -p "$DF"; M26=26271744
    native; run "$DF/float26.baseline.$NP.log" "$BIN/osu_allreduce_float" -m $M26:$M26 -f -i 50
    HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE 262144)
    run "$DF/float26.chunked.$NP.log" "$BIN/osu_allreduce_float" -m $M26:$M26 -f -i 50
    HENV=(-genv LD_PRELOAD "$ROOT/build_clang/lib/libhear_release_mpool.so" -genv HEAR_ENABLE_AESNI 1 -genv HEAR_MPOOL_SBUF_LEN 33554432)
    run "$DF/float26.sync-build_clang.$NP.log" "$BIN/osu_allreduce_float" -m $M26:$M26 -f -i 50
    hear_dnn build_clang
    run "$DF/float26.pipe-build_clang.$NP.log" "$BIN/osu_allreduce_float" -m $M26:$M26 -f -i 50
fi
echo "== 16 MiB float Allreduce with each build (sync and 1 MiB pipelined), $NP ranks"
DF="$OUT/logs_float_b"; mkdir -p "$DF"
native; run "$DF/float.baseline.$NP.log" "$BIN/osu_allreduce_float" -m 16777216:16777216 -f -i $LARGE_ITERS
HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE 262144)   # native MPI, chunked like the pipeline
run "$DF/float.chunked.$NP.log" "$BIN/osu_allreduce_float" -m 16777216:16777216 -f -i $LARGE_ITERS
for b in build build_gcc9 build_clang; do
    HENV=(-genv LD_PRELOAD "$ROOT/$b/lib/libhear_release_mpool.so" -genv HEAR_ENABLE_AESNI 1 -genv HEAR_MPOOL_SBUF_LEN 16777216)
    run "$DF/float.sync-$b.$NP.log" "$BIN/osu_allreduce_float" -m 16777216:16777216 -f -i $LARGE_ITERS
    HENV=(-genv LD_PRELOAD "$ROOT/$b/lib/libhear_release.so" -genv HEAR_ENABLE_AESNI 1 -genv HEAR_PIPELINING_BLOCK_SIZE 262144 -genv HEAR_MPOOL_SBUF_LEN 8388608)
    run "$DF/float.pipe-$b.$NP.log" "$BIN/osu_allreduce_float" -m 16777216:16777216 -f -i $LARGE_ITERS
done
echo "== Fig 6 on these nodes: 16 MiB int Allreduce, GCC 4.8.5 build, $NP ranks"
DI="$OUT/logs_int_b"; mkdir -p "$DI"
native; run "$DI/int.baseline.$NP.log" "$BIN/osu_allreduce_int" -m 16777216:16777216 -f -i $LARGE_ITERS
HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE 262144)
run "$DI/int.chunked.$NP.log" "$BIN/osu_allreduce_int" -m 16777216:16777216 -f -i $LARGE_ITERS
hear_sync_big 16777216;   run "$DI/int.sync-build.$NP.log" "$BIN/osu_allreduce_int" -m 16777216:16777216 -f -i $LARGE_ITERS
hear_pipe 262144 8388608; run "$DI/int.pipe-build.$NP.log" "$BIN/osu_allreduce_int" -m 16777216:16777216 -f -i $LARGE_ITERS
echo "== $(stamp) perf_clang done"
