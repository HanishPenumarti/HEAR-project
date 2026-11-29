# Sourced by every job body.  Sets up Intel MPI and helpers.
# Expects ROOT (absolute hear_repro path) to be set by the caller.
umask 022
BIN="$ROOT/build_clang_i21/bin"
LIB="$ROOT/build_clang_i21/lib"
RES="$ROOT/results"
JOBNUM="${PBS_JOBID%%.*}"
# Unique hosts of this allocation, in PBS order
NODES=($(awk '!seen[$0]++' "$PBS_NODEFILE"))
hosts_csv() { local n=$1; local IFS=,; echo "${NODES[*]:0:$n}"; }
stamp() { date '+%F %T'; }
# One logical CPU per physical core (the lowest-numbered sibling), so taskset pins to distinct
# physical cores on Hyper-Threading nodes (compute00/05/07) as well as on HT-off nodes.
PCPUS=($(cat /sys/devices/system/cpu/cpu[0-9]*/topology/thread_siblings_list 2>/dev/null | sed 's/[,-].*//' | sort -n -u))
# Fabric: chosen from the probe job (see results/probe); override with I_MPI_FABRICS env.
export I_MPI_FABRICS="${I_MPI_FABRICS:-shm:ofa}"
# Pin one rank per physical core, compact within a node (Intel MPI default domain=core)
export I_MPI_PIN=1
