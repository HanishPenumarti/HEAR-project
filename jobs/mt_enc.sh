#!/bin/bash
# Our experiment, NOT in the paper (the paper's HEAR encrypts single-threaded in every rank):
# 4 nodes x 1 rank, one huge int-sum Allreduce, with that rank's encryption and decryption split
# across 1, 5, 10 and 20 threads (= cores of the node). Non-pipelined HEAR is the main case, since
# it puts the whole encryption on the critical path; the paper's pipelined HEAR is a reference.
# Intel MPI 2021.7.1, compute01, 02, 06 (Turbo off, HT off) + compute00 (Turbo on, HT on): compute03-04
# were kept busy by another user's back-to-back jobs.
ROOT="$1"; source "$ROOT/jobs/i21_common.sh"
D="$OUT/logs_mt"; mkdir -p "$D"; chmod 777 "$D" 2>/dev/null
# runs of job 32551 used a library that skipped the last elements for some sizes: keep them aside
if [ -e "$D/dcheck.T7.log" ]; then mkdir -p "$D/old_32551"; mv "$D"/*.cmd "$D"/dcheck.* "$D"/baseline.* "$D"/sync.* "$D"/mt_enc_3255[01].log "$D/old_32551/" 2>/dev/null; fi
exec > "$D/mt_enc_$JOBNUM.log" 2>&1
H4=$(hosts_csv 4); TMO=1800
i21_header
# build_mt.sh runs on the login node beforehand (compute nodes have no OpenSSL headers)
rm -rf "$ROOT/build_mt"   # left by job 32550 (owned by the job account)
ls "$ROOT/build_threads/lib/"*.so || { echo "run build_mt.sh first"; exit 1; }
ML="$ROOT/build_threads/lib"; B="$BIN/osu_allreduce_int"
export I_MPI_PIN_DOMAIN=node          # the single rank may use every core of its node
COMMON=(-genv HEAR_ENABLE_AESNI 1)
echo "== cores each rank may run on:"
mpirun -n 4 -ppn 1 -hosts "$H4" bash -c 'echo "$(hostname -s): $(grep Cpus_allowed_list /proc/self/status)"'

echo "== correctness: DCHECK build asserts the result equals the plaintext Allreduce"
for T in 1 3 7 20; do
    HENV=(-genv LD_PRELOAD "$ML/libhear_mt_mpool_dcheck.so" "${COMMON[@]}" -genv HEAR_MPOOL_SBUF_LEN 67108864 -genv HEAR_ENCRYPT_THREADS $T)
    osu_run "$D/dcheck.T$T.log" 4 1 "$H4" "$B" -m 1048576:67108864 -f -i 5 -x 1 -M 2147483648
done
if grep -lE "Assertion|BAD TERMINATION" "$D"/dcheck.T*.log; then echo "== correctness check FAILED: stopping"; exit 1; fi
echo "== correctness check passed for every thread count and size"

for msg in 268435456 67108864; do          # 256 MiB and 64 MiB per rank
    echo "== $(stamp) message $msg B: plain MPI, then HEAR with 1/5/10/20 threads, 3 trials, 100 iterations"
    for t in 1 2 3; do
        native; osu_run "$D/baseline.$msg.$t.log" 4 1 "$H4" "$B" -m $msg:$msg -f -i 100 -x 5 -M 2147483648
        # the authors' unpatched library (clang 9 build): should equal 1 thread below
        HENV=(-genv LD_PRELOAD "$ROOT/build_clang/lib/libhear_release_mpool.so" "${COMMON[@]}" -genv HEAR_MPOOL_SBUF_LEN $msg)
        osu_run "$D/sync.stock.$msg.$t.log" 4 1 "$H4" "$B" -m $msg:$msg -f -i 100 -x 5 -M 2147483648
        for T in 1 5 10 20; do
            HENV=(-genv LD_PRELOAD "$ML/libhear_mt_mpool.so" "${COMMON[@]}" -genv HEAR_MPOOL_SBUF_LEN $msg -genv HEAR_ENCRYPT_THREADS $T)
            osu_run "$D/sync.T$T.$msg.$t.log" 4 1 "$H4" "$B" -m $msg:$msg -f -i 100 -x 5 -M 2147483648
        done
    done
    echo "== $(stamp) breakdown (RDTSC cycles per call: encrypt / comm / decrypt), 260 iterations, first 200 dropped"
    for T in 1 5 10 20; do
        HENV=(-genv LD_PRELOAD "$ML/libhear_mt_mpool_tsc.so" "${COMMON[@]}" -genv HEAR_MPOOL_SBUF_LEN $msg -genv HEAR_ENCRYPT_THREADS $T)
        osu_run "$D/tsc.T$T.$msg.log" 4 1 "$H4" "$B" -m $msg:$msg -f -i 250 -x 10 -M 2147483648
        grep -E "^(comm|encrypt|decrypt)=" "$D/tsc.T$T.$msg.log" | tr '\n' ' '; echo
    done
    echo "== $(stamp) reference: the paper's pipelined HEAR (1 MiB blocks), 1/5/10/20 threads, 1 trial"
    for T in 1 5 10 20; do
        HENV=(-genv LD_PRELOAD "$ML/libhear_mt_pipe.so" "${COMMON[@]}" -genv HEAR_PIPELINING_BLOCK_SIZE 262144 -genv HEAR_MPOOL_SBUF_LEN 8388608 -genv HEAR_ENCRYPT_THREADS $T)
        osu_run "$D/pipe.T$T.$msg.log" 4 1 "$H4" "$B" -m $msg:$msg -f -i 100 -x 5 -M 2147483648
    done
done
echo "== $(stamp) mt_enc done"
