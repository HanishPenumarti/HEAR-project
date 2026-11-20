#!/bin/bash
# Diagnostic (1 core on each of two nodes, 5 min): why mpirun hung when launching on compute07.
ROOT="$1"; source "$ROOT/jobs/common.sh"
export I_MPI_FABRICS=shm:dapl
exec > "$RES/perf/diag_launch_$JOBNUM.log" 2>&1
echo "== $(stamp) $PBS_JOBID on ${NODES[*]}"
for h in "${NODES[@]}"; do echo "-- ssh -o BatchMode=yes $h"; timeout 20 ssh -o BatchMode=yes "$h" hostname; echo "rc=$?"; done
echo "-- mpirun, default bootstrap"
timeout 40 mpirun -n 2 -ppn 1 -hosts "$(hosts_csv 2)" hostname; echo "rc=$?"
echo "-- mpirun -bootstrap pbsdsh (PBS task manager, no ssh)"
timeout 40 mpirun -bootstrap pbsdsh -n 2 -ppn 1 -hosts "$(hosts_csv 2)" hostname; echo "rc=$?"
echo "== $(stamp) done"
