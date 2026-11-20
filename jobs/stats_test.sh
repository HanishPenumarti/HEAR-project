#!/bin/bash
# Short functional test on one idle node before the 4-node job B: does Intel MPI's built-in
# IPM statistics (time inside MPI calls per rank) work with the HEAR and chunking preloads, and
# does it change the timings? Also checks the OSU command for a 26.3 MB Allreduce (the largest
# ResNet-152 gradient bucket).
ROOT="$1"; source "$ROOT/jobs/common.sh"; source "$ROOT/jobs/osu_lib.sh"
export I_MPI_FABRICS=shm:dapl
export I_MPI_PIN_DOMAIN=core
OUT="$RES/perf"; D="$OUT/stats_test"; mkdir -p "$D"; exec > "$OUT/stats_test_$JOBNUM.log" 2>&1
N=${#NODES[@]}; NP=$((20 * N)); HN=$(hosts_csv "$N"); TMO=600
echo "== $(stamp) job $PBS_JOBID on ${NODES[*]}: $NP ranks"
hear_dnn() { HENV=(-genv LD_PRELOAD "$ROOT/$1/lib/libhear_release.so" -genv HEAR_ENABLE_AESNI 1 \
                   -genv HEAR_PIPELINING_BLOCK_SIZE 262144 -genv HEAR_MPOOL_SBUF_LEN 8388608); }
chunk_dnn() { HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE 262144); }
stats() { HENV+=(-genv I_MPI_STATS ipm -genv I_MPI_STATS_FILE "$1"); }
for rep in 1 2; do
    native;                                       osu_run "$D/dlrm.baseline.$rep.log"      $NP 20 "$HN" "$BIN/dlrm"
    native;  stats "$D/dlrm.baseline.$rep.ipm";   osu_run "$D/dlrm.baseline.st.$rep.log"   $NP 20 "$HN" "$BIN/dlrm"
    hear_dnn build_clang;                         osu_run "$D/dlrm.hear-clang.$rep.log"    $NP 20 "$HN" "$BIN/dlrm"
    hear_dnn build_clang; stats "$D/dlrm.hear-clang.$rep.ipm"; osu_run "$D/dlrm.hear-clang.st.$rep.log" $NP 20 "$HN" "$BIN/dlrm"
    chunk_dnn; stats "$D/dlrm.chunked.$rep.ipm";  osu_run "$D/dlrm.chunked.st.$rep.log"    $NP 20 "$HN" "$BIN/dlrm"
done
grep -H "iteration" "$D"/dlrm.*.log | sed "s|$D/||"
ls -la "$D"
for f in "$D"/dlrm.baseline.1.ipm "$D"/dlrm.hear-clang.1.ipm; do echo "--- $f"; head -c 6000 "$f"; done
native; osu_run "$D/float26.baseline.log" $NP 20 "$HN" "$BIN/osu_allreduce_float" -m 26271744:26271744 -f -i 20
tail -3 "$D/float26.baseline.log"
echo "== $(stamp) stats_test done"
