#!/bin/bash
# Job B (4 nodes): checks the prediction that a clang-built libhear lowers the Fig 9 overhead.
# Self-contained: native, GCC 9.3 and clang 9 runs of each DNN proxy in the same job, plus
# 16 MiB float Allreduces with both builds (the float path is what the proxies use).
ROOT="$1"; source "$ROOT/jobs/common.sh"; source "$ROOT/jobs/osu_lib.sh"
export I_MPI_FABRICS=shm:dapl
OUT="$RES/perf"; exec > "$OUT/perf_clang_$JOBNUM.log" 2>&1
H4=$(hosts_csv 4); H2=$(hosts_csv 2)
TMO=2400
echo "== $(stamp) job $PBS_JOBID on ${NODES[*]}"
D="$OUT/logs_dnn_b"; mkdir -p "$D"
hear_dnn() { HENV=(-genv LD_PRELOAD "$ROOT/$1/lib/libhear_release.so" -genv HEAR_ENABLE_AESNI 1 \
                   -genv HEAR_PIPELINING_BLOCK_SIZE 262144 -genv HEAR_MPOOL_SBUF_LEN 8388608); }
echo "== Fig 9 at 80 ranks: native, GCC 9.3 build, clang 9 build (ResNet: 5+10 iterations)"
for app in cosmoflow dlrm resnet_short; do
    name=${app%_short}
    native;              osu_run "$D/$name.baseline.80.log"   80 20 "$H4" "$BIN/$app"
    hear_dnn build_gcc9;  osu_run "$D/$name.hear-gcc9.80.log"  80 20 "$H4" "$BIN/$app"
    hear_dnn build_clang; osu_run "$D/$name.hear-clang.80.log" 80 20 "$H4" "$BIN/$app"
    grep -h "iteration" "$D/$name".*.80.log
done
echo "== 16 MiB float Allreduce with each build (sync and 1 MiB pipelined), 40 and 80 ranks"
DF="$OUT/logs_float_b"; mkdir -p "$DF"
for np_ in "40 20 $H2" "80 20 $H4"; do
    set -- $np_; n=$1; ppn=$2; hosts=$3
    native; osu_run "$DF/float.baseline.$n.log" $n $ppn "$hosts" "$BIN/osu_allreduce_float" -m 16777216:16777216 -f -i $LARGE_ITERS
    for b in build_gcc9 build_clang; do
        HENV=(-genv LD_PRELOAD "$ROOT/$b/lib/libhear_release_mpool.so" -genv HEAR_ENABLE_AESNI 1 -genv HEAR_MPOOL_SBUF_LEN 16777216)
        osu_run "$DF/float.sync-$b.$n.log" $n $ppn "$hosts" "$BIN/osu_allreduce_float" -m 16777216:16777216 -f -i $LARGE_ITERS
        HENV=(-genv LD_PRELOAD "$ROOT/$b/lib/libhear_release.so" -genv HEAR_ENABLE_AESNI 1 -genv HEAR_PIPELINING_BLOCK_SIZE 262144 -genv HEAR_MPOOL_SBUF_LEN 8388608)
        osu_run "$DF/float.pipe-$b.$n.log" $n $ppn "$hosts" "$BIN/osu_allreduce_float" -m 16777216:16777216 -f -i $LARGE_ITERS
    done
done
echo "== $(stamp) perf_clang done"
