#!/bin/bash
# Intel MPI 2021 campaign, job A (2 nodes): Fig 4 critical path, Fig 7/8 two-node scaling with the
# synchronous-HEAR and chunked-MPI controls, Fig 6 block sweep, the float supplement and the
# background-progress diagnostic. Same commands as perf2.sh, perf4.sh, perf4_tail.sh and
# scaling_chunked.sh did on Intel MPI 2018. Added: 18 ranks per node (36 ranks), because
# Intel MPI 2021 ran ~4x faster with two cores per node left idle (job 31646).
ROOT="$1"; source "$ROOT/jobs/i21_common.sh"
exec > "$OUT/i21_p2_$JOBNUM.log" 2>&1
H2=$(hosts_csv 2); TMO=1800
i21_header

echo "== Fig 4: critical path, 2 ranks (1/node), 8 and 16 B int sum, 5 trials x 100k iters"
D="$OUT/logs_critical_path"
for msg in 8 16; do for t in 1 2 3 4 5; do
    HENV=(-genv LD_PRELOAD "$LIB/libhear_critical_path_baseline.so")
    osu_run "$D/critical_path.baseline.$msg.$t.log" 2 1 "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i 100000
    HENV=(-genv LD_PRELOAD "$LIB/libhear_critical_path_naive.so")
    osu_run "$D/critical_path.naive.$msg.$t.log" 2 1 "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i 100000
    HENV=(-genv LD_PRELOAD "$LIB/libhear_critical_path_mpool.so" -genv HEAR_ENABLE_AESNI 1)
    osu_run "$D/critical_path.optimized.$msg.$t.log" 2 1 "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i 100000
done; done

echo "== Fig 7/8: PPN scaling on 2 nodes, int sum, 2 trials, with synchronous HEAR and chunked MPI"
for ppn in 1 2 4 10 18 20; do
    n=$((2 * ppn))
    scaling_point int $n $ppn "$H2" 2 16384 65536 262144 1048576
    sync_point    int $n $ppn "$H2" 2
    chunked_point int $n $ppn "$H2" 2 16384 65536 262144 1048576
done

echo "== Fig 6: block size sweep, 16 MiB int sum: 40 ranks (20/node) 2 trials, 36 ranks (18/node) 1 trial"
D="$OUT/logs_block_size"; msg=16777216; LARGE_ITERS=100   # 100 iterations: 4 KiB blocks are slow
for spec in 40:20:2 36:18:1; do
    IFS=: read -r N PPN TR <<< "$spec"
    for t in $(seq "$TR"); do
        native;              osu_run "$D/block_size.baseline.$N.$msg.$t.log"   $N $PPN "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i $LARGE_ITERS
        hear_sync_big $msg;  osu_run "$D/block_size.mpool_only.$N.$msg.$t.log" $N $PPN "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i $LARGE_ITERS
        for bs in 1024 2048 4096 8192 16384 32768 65536 131072 262144 524288 1048576; do
            hear_pipe $bs $msg; osu_run "$D/block_size.$N.$bs.$msg.$t.log" $N $PPN "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i $LARGE_ITERS
        done
    done
done

LARGE_ITERS=300
echo "== diagnostic: background progress, 2 nodes x 10 ranks on cores 0-9, helper threads on cores 10-19"
DA="$OUT/logs_async"; N=20; PPN=10; msg=16777216
PIN=(-genv I_MPI_PIN_PROCESSOR_LIST 0-9)
ASYNC=(-genv I_MPI_ASYNC_PROGRESS 1 -genv I_MPI_ASYNC_PROGRESS_PIN 10,11,12,13,14,15,16,17,18,19)
t=1
native;             HENV+=("${PIN[@]}"); osu_run "$DA/async.baseline.$t.log" $N $PPN "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i $LARGE_ITERS
native;             HENV+=("${PIN[@]}" "${ASYNC[@]}"); osu_run "$DA/async.baseline_async.$t.log" $N $PPN "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i $LARGE_ITERS
hear_sync_big $msg; HENV+=("${PIN[@]}"); osu_run "$DA/async.sync.$t.log" $N $PPN "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i $LARGE_ITERS
for bs in 65536 262144 1048576; do
    hear_pipe $bs 8388608; HENV+=("${PIN[@]}"); osu_run "$DA/async.pipe.$bs.$t.log" $N $PPN "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i $LARGE_ITERS
    hear_pipe $bs 8388608; HENV+=("${PIN[@]}" "${ASYNC[@]}"); osu_run "$DA/async.pipe_async.$bs.$t.log" $N $PPN "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i $LARGE_ITERS
    HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE $bs "${PIN[@]}"); osu_run "$DA/async.chunked.$bs.$t.log" $N $PPN "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i $LARGE_ITERS
    HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE $bs "${PIN[@]}" "${ASYNC[@]}"); osu_run "$DA/async.chunked_async.$bs.$t.log" $N $PPN "$H2" "$BIN/osu_allreduce_int" -m $msg:$msg -f -i $LARGE_ITERS
done

echo "== supplementary: PPN scaling, float sum, 1 trial"
for ppn in 1 2 4 10 18 20; do scaling_point float $((2*ppn)) $ppn "$H2" 1 65536 262144; done
echo "== $(stamp) i21_p2 done"
