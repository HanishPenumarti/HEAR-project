#!/bin/bash
# Rebuild the reproduction binaries in an isolated tree using the installed Clang 9.
ROOT="$(cd "$(dirname "$0")" && pwd)"
. /opt/apps/intel/compilers_and_libraries_2018.2.199/linux/mpi/intel64/bin/mpivars.sh
set -euo pipefail
umask 022
export I_MPI_CXX="$ROOT/deps/llvm9/bin/clang++"
"$I_MPI_CXX" --version
DEST="$ROOT/build_clang_i21"
BIN="$DEST/bin"
LIB="$DEST/lib"
mkdir -p "$BIN" "$LIB" "$DEST/libhear"
# The older mpicc wrapper rejects Clang. Use its include and link flags directly.
read -r -a mpi_cc_flags <<< "$(mpicc -show)"
CLANG_MPI_CC="$DEST/clang-mpicc"
{
    printf '#!/bin/bash\nexec %q "$@"' "$ROOT/deps/llvm9/bin/clang"
    printf ' %q' "${mpi_cc_flags[@]:1}"
    printf '\n'
} > "$CLANG_MPI_CC"
chmod +x "$CLANG_MPI_CC"
(cd "$ROOT/libhear" && git archive 88f114f) | tar xf - -C "$DEST/libhear"
cd "$DEST/libhear"
make clean > /dev/null
mk() {
    local target=$1
    shift
    if ! make "$target" CXX="$I_MPI_CXX" MPICXX=mpicxx "$@" > "$DEST/make_$target.log" 2>&1; then
        tail -40 "$DEST/make_$target.log"
        return 1
    fi
}
FLAGS='-std=c++11 -O3 -ffast-math -march=native -lcrypto -lssl'
# The upstream Makefile supplies the optimization flags; explicitly require C++11.
mk_bin() {
    local target=$1
    shift
    mk "$target" RELEASE_FLAGS="$FLAGS" "$@"
}
for target in encr_perf_test correctness; do mk_bin "$target"; done
sed -i '/-lmpfr/ { /MPFR_FLAGS/! s/ -lmpfr/ $(MPFR_FLAGS) -lmpfr/; }' Makefile
mk_bin accuracy MPFR_FLAGS="-I$ROOT/deps/include -L$ROOT/deps/lib -Wl,-rpath,$ROOT/deps/lib"
mv encr_perf_test integer_correctness hfloat_correctness accuracy_addition accuracy_multiplication "$BIN/"
sed -i 's/int NUM_CORES=95;/int NUM_CORES=80;/' tests/security/security.cpp
grep -q 'NUM_CORES=80;' tests/security/security.cpp
mk_bin security
mv security "$BIN/security_80"

for spec in hear_release_aes:release hear_mpool_only:release_mpool \
    hear_baseline_tsc:critical_path_baseline hear_naive_tsc:critical_path_naive \
    hear_mpool_only_tsc:critical_path_mpool; do
    make clean > /dev/null
    mk_bin "${spec%%:*}"
    mv libhear.so "$LIB/libhear_${spec#*:}.so"
done
cd dnn-proxies
for app in dlrm cosmoflow; do mpicxx "./$app.cpp" -O3 -ffast-math -o "$BIN/$app"; done
mpicxx "$ROOT/control/resnet152_short.cpp" -O3 -ffast-math -o "$BIN/resnet_short"
"$CLANG_MPI_CC" -std=gnu99 -O3 -fPIC -shared -Wall -o "$LIB/libchunk.so" "$ROOT/control/chunk.c"

cd "$DEST"
tar xzf "$ROOT/src_dl/osu-micro-benchmarks-7.0.1.tar.gz"
cd osu-micro-benchmarks-7.0.1
./configure CC="$CLANG_MPI_CC" CXX=mpicxx CFLAGS='-O2 -std=gnu99' > "$DEST/osu_configure.log" 2>&1
cd c/mpi/collective
make osu_allreduce > "$DEST/osu_make_float.log" 2>&1
mv osu_allreduce "$BIN/osu_allreduce_float"
mv osu_allreduce.o osu_allreduce.float.o
cp "$DEST/libhear/osu_patch/osu_allreduce.c" .
make osu_allreduce > "$DEST/osu_make_int.log" 2>&1
mv osu_allreduce "$BIN/osu_allreduce_int"
echo 'Clang build complete'
