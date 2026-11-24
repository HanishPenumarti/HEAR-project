#!/bin/bash
# First test of Intel MPI 2021.7.1 on two nodes: do our Intel-MPI-2018 binaries run on it, which
# fabric does it use, is its default 16 MiB Allreduce still slower than the chunked one, and does
# background progress (I_MPI_ASYNC_PROGRESS) remove pipelined HEAR's waiting?
ROOT="$1"; source "$ROOT/jobs/common.sh"; source "$ROOT/jobs/osu_lib.sh"; source "$ROOT/jobs/impi21_env.sh"
OUT="$RES/perf"; D="$OUT/logs_impi21_test"; mkdir -p "$D"
exec > "$OUT/impi21_test_$JOBNUM.log" 2>&1
H2=$(hosts_csv 2); TMO=600; B="$BIN/osu_allreduce_int"; M=16777216
echo "== $(stamp) job $PBS_JOBID on ${NODES[*]}"
echo "mpirun: $(which mpirun)"; mpirun --version 2>&1 | head -1
echo "libmpi used by OSU:"; ldd "$B" | grep -E "libmpi|libfabric"
echo "== functional check (16 B and 16 MiB, 2 ranks, provider $FI_PROVIDER), with I_MPI_DEBUG=5"
I_MPI_DEBUG=5 timeout 120 mpirun -n 2 -ppn 1 -hosts "$H2" "$B" -m 16:16 -i 1000 2>&1 | grep -E "libfabric|provider|Library|fabric|^16 " | head -12
if ! timeout 120 mpirun -n 2 -ppn 1 -hosts "$H2" "$B" -m 16:16 -i 1000 >/dev/null 2>&1; then
    echo "mlx failed; falling back to verbs;ofi_rxm"; export FI_PROVIDER="verbs;ofi_rxm"
    I_MPI_DEBUG=5 timeout 120 mpirun -n 2 -ppn 1 -hosts "$H2" "$B" -m 16:16 -i 1000 2>&1 | grep -E "libfabric|provider|^16 " | head -8
fi
run_set() {   # run_set <tag> <ranks per node>: native, chunked 1 MiB, HEAR sync, HEAR pipelined 1 MiB
    local tag=$1 ppn=$2 n=$((2 * $2))
    for t in 1; do
        native;                     osu_run "$D/$tag.baseline.$n.$t.log" $n $ppn "$H2" "$B" -m $M:$M -f -i 200
        HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE 262144)
                                    osu_run "$D/$tag.chunked.$n.$t.log"  $n $ppn "$H2" "$B" -m $M:$M -f -i 200
        hear_sync_big 16777216;     osu_run "$D/$tag.sync.$n.$t.log"     $n $ppn "$H2" "$B" -m $M:$M -f -i 200
        hear_pipe 262144 8388608;   osu_run "$D/$tag.pipe.$n.$t.log"     $n $ppn "$H2" "$B" -m $M:$M -f -i 200
    done
}
echo "== 16 MiB int Allreduce, 40 ranks, Intel MPI 2021 defaults"
run_set default 20
echo "== same, background progress on (one helper thread per rank), 40 ranks"
I_MPI_DEBUG=5 timeout 120 mpirun -n 4 -ppn 2 -hosts "$H2" -genv I_MPI_ASYNC_PROGRESS 1 "$B" -m 16:16 -i 100 2>&1 | grep -iE "async|progress|thread" | head -6
export I_MPI_ASYNC_PROGRESS=1
run_set async 20
echo "== background progress with 2 spare cores per node: 36 ranks (18 per node)"
run_set async 18
unset I_MPI_ASYNC_PROGRESS
echo "== reference without background progress, 36 ranks"
run_set default 18
echo "== $(stamp) impi21_test done"
