#!/bin/bash
# Fig 7 on 2 nodes, with the chunked-MPI control at every rank count and every block size.
# The original runs (perf2, perf4) had the control only at 256 KiB-4 MiB blocks, while HEAR's best
# block at 2-8 ranks is 64 KiB. Here native MPI, pipelined HEAR (GCC 4.8.5 build, as in the
# original Fig 7 runs) and native MPI chunked into the same blocks run in the same job, so
# "HEAR vs chunked MPI at HEAR's best block" exists for 2, 4, 8, 20 and 40 ranks.
# Block sizes are HEAR_PIPELINING_BLOCK_SIZE elements (x4 bytes): 64 KiB, 256 KiB, 1 MiB, 4 MiB.
ROOT="$1"; source "$ROOT/jobs/common.sh"; source "$ROOT/jobs/osu_lib.sh"
export I_MPI_FABRICS=shm:dapl
OUT="$RES/perf"; D="$OUT/logs_scaling_chunked"; mkdir -p "$D"
exec > "$OUT/scaling_chunked_$JOBNUM.log" 2>&1
H2=$(hosts_csv 2); TMO=1800
B="$BIN/osu_allreduce_int"; M=16777216
echo "== $(stamp) job $PBS_JOBID on ${NODES[*]}"
timeout 60 mpirun -n 2 -ppn 1 -hosts "$H2" sh -c 'echo "$(hostname): no_turbo=$(cat /sys/devices/system/cpu/intel_pstate/no_turbo) load=$(cut -d" " -f1 /proc/loadavg)"'
for ppn in 1 2 4 10 20; do
    n=$((2 * ppn))
    for t in 1 2; do
        native; osu_run "$D/baseline.$n.$t.log" $n $ppn "$H2" "$B" -m $M:$M -f -i $LARGE_ITERS
        for bs in 16384 65536 262144 1048576; do
            hear_pipe "$bs" 8388608
            osu_run "$D/hear.$n.$bs.$t.log" $n $ppn "$H2" "$B" -m $M:$M -f -i $LARGE_ITERS
            HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE "$bs")
            osu_run "$D/chunked.$n.$bs.$t.log" $n $ppn "$H2" "$B" -m $M:$M -f -i $LARGE_ITERS
        done
    done
done
echo "== $(stamp) scaling_chunked done"
