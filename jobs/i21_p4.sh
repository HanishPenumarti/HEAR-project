#!/bin/bash
# Intel MPI 2021 campaign, job C (4 nodes): Fig 9 DNN proxies with every variant of job B
# (native, chunked native, pipelined HEAR with GCC 4.8.5 / GCC 9.3 / clang 9, synchronous HEAR with
# GCC 9.3 / clang 9), then the Fig 7/8 node-scaling point with its controls. Both at 80 ranks
# (20 per node, as on Intel MPI 2018) and 72 ranks (18 per node: the paper also left cores idle,
# 32 of 36, and Intel MPI 2021 needs idle cores, job 31646).
ROOT="$1"; source "$ROOT/jobs/i21_common.sh"
exec > "$OUT/i21_p4_$JOBNUM.log" 2>&1
H4=$(hosts_csv 4); TMO=2400
i21_header
D="$OUT/logs_dnn"; mkdir -p "$D"
dnn_set() {   # dnn_set <ranks> <ppn>
    local NP=$1 PPN=$2 app name
    echo "== $(stamp) Fig 9 at $NP ranks ($PPN per node), ResNet-152: 5+10 iterations"
    for app in cosmoflow dlrm resnet_short; do
        name=${app%_short}
        native;               osu_run "$D/$name.baseline.$NP.log"   $NP $PPN "$H4" "$BIN/$app"
        chunk_dnn;            osu_run "$D/$name.chunked.$NP.log"    $NP $PPN "$H4" "$BIN/$app"
        hear_dnn build;       osu_run "$D/$name.hear-gcc48.$NP.log" $NP $PPN "$H4" "$BIN/$app"
        hear_dnn build_gcc9;  osu_run "$D/$name.hear-gcc9.$NP.log"  $NP $PPN "$H4" "$BIN/$app"
        hear_dnn build_clang; osu_run "$D/$name.hear-clang.$NP.log" $NP $PPN "$H4" "$BIN/$app"
        sync_dnn build_gcc9;  osu_run "$D/$name.sync-gcc9.$NP.log"  $NP $PPN "$H4" "$BIN/$app"
        sync_dnn build_clang; osu_run "$D/$name.sync-clang.$NP.log" $NP $PPN "$H4" "$BIN/$app"
        grep -h "iteration" "$D/$name".*.$NP.log
    done
}
scaling4() {  # scaling4 <ranks> <ppn>
    echo "== $(stamp) Fig 7/8 node scaling: $1 ranks ($2 per node), int sum, 2 trials, with controls"
    WITH_SYNC=1 scaling_point int $1 $2 "$H4" 2 16384 65536 262144 1048576
    chunked_point int $1 $2 "$H4" 2 16384 65536 262144 1048576
}
dnn_set 80 20
scaling4 80 20
dnn_set 72 18
scaling4 72 18
echo "== $(stamp) supplementary: float sum at 80 and 72 ranks, 1 trial"
scaling_point float 80 20 "$H4" 1 65536 262144
scaling_point float 72 18 "$H4" 1 65536 262144
echo "== $(stamp) i21_p4 done"
