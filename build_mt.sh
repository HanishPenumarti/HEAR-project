#!/bin/bash
# Our experiment, NOT in the paper: libhear whose MPI_INT+MPI_SUM encryption/decryption is split
# across HEAR_ENCRYPT_THREADS threads of the one rank (control/hear_threads.patch). Built with
# clang 9 like build_clang.sh, into build_threads/ (the authors' libhear/ is left untouched).
# Run on the login node (compute nodes have no OpenSSL headers), as build_clang.sh was.
ROOT="$(cd "$(dirname "$0")" && pwd)"
. /opt/apps/intel/compilers_and_libraries_2018.2.199/linux/mpi/intel64/bin/mpivars.sh
set -euo pipefail
umask 022
CLANG="$ROOT/deps/llvm9/bin/clang++"
SRC="$ROOT/build_threads/libhear"; LIB="$ROOT/build_threads/lib"
rm -rf "$ROOT/build_threads"; mkdir -p "$LIB"
cp -r "$ROOT/libhear" "$SRC"
cd "$SRC"; patch -p1 < "$ROOT/control/hear_threads.patch"
MV=("CXX=$CLANG" "MPICXX=mpicxx -cxx=$CLANG -pthread")
REL="-std=c++11 -O3 -ffast-math -march=native -lcrypto -lssl -D HEAR_THREADS=1"
mk() { local t=$1 out=$2; shift 2
       make clean >/dev/null
       make "$t" "${MV[@]}" "$@" > "$LIB/make_$out.log" 2>&1 || { echo "make $t FAILED"; tail -30 "$LIB/make_$out.log"; exit 1; }
       mv libhear.so "$LIB/$out.so"; }
mk hear_mpool_only     libhear_mt_mpool        RELEASE_FLAGS="$REL"
mk hear_mpool_only_tsc libhear_mt_mpool_tsc    RELEASE_FLAGS="$REL"
mk hear_mpool_only     libhear_mt_mpool_dcheck RELEASE_FLAGS="$REL -D DCHECK=1"
mk hear_release_aes    libhear_mt_pipe         RELEASE_FLAGS="$REL"
make clean >/dev/null
echo "compiler: $("$CLANG" --version | head -1)"; ls -la "$LIB"
