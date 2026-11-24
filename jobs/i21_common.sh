# Sourced by the Intel MPI 2021 campaign jobs (jobs/i21_*.sh). Same experiments and commands as
# the Intel MPI 2018 runs, but on Intel MPI 2021.7.1 (deps/impi2021) and writing to results/impi21
# so the 2018 results are untouched. Expects ROOT.
source "$ROOT/jobs/common.sh"; source "$ROOT/jobs/osu_lib.sh"; source "$ROOT/jobs/impi21_env.sh"
# The mlx provider needs a newer UCX than the cluster's 1.5 (job 31646); use plain verbs.
export FI_PROVIDER="verbs;ofi_rxm"
OUT="$RES/impi21"; mkdir -p "$OUT"; chmod 777 "$OUT" 2>/dev/null
i21_header() {
    echo "== $(stamp) job $PBS_JOBID on ${NODES[*]}"
    echo "== $(mpirun --version 2>&1 | head -1); FI_PROVIDER=$FI_PROVIDER; bootstrap=$I_MPI_HYDRA_BOOTSTRAP"
}
# libhear environments used by the Fig 9 runs (as in perf_clang.sh)
hear_dnn()  { HENV=(-genv LD_PRELOAD "$ROOT/$1/lib/libhear_release.so" -genv HEAR_ENABLE_AESNI 1 \
                    -genv HEAR_PIPELINING_BLOCK_SIZE 262144 -genv HEAR_MPOOL_SBUF_LEN 8388608); }
chunk_dnn() { HENV=(-genv LD_PRELOAD "$LIB/libchunk.so" -genv CHUNK_BLOCK_SIZE 262144); }
sync_dnn()  { HENV=(-genv LD_PRELOAD "$ROOT/$1/lib/libhear_release_mpool.so" -genv HEAR_ENABLE_AESNI 1 \
                    -genv HEAR_MPOOL_SBUF_LEN 33554432); }
