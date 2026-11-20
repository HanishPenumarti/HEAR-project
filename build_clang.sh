#!/bin/bash
# Rebuild the encryption-heavy pieces of libhear with clang 9.0.0 (the paper used clang 13).
# libhear's "compiler-vectorized" AES-NI routines rely on clang's SLP vectorizer; GCC 4.8.5,
# GCC 9.3 and icpc 18 all leave them 6-16x slower than the paper measured.
#
# Shared-cluster precautions: everything stays in <workdir>/hear_repro (nothing system-wide, no
# PATH/module changes, clang is only ever called by absolute path); the download is rate-limited
# and its LLVM release signature is verified with a throwaway keyring before anything runs;
# extraction runs at the lowest CPU/IO priority, takes only the compiler and its headers, and
# the archive is deleted afterwards. LLVM's SLES 11.3 binaries run on CentOS 7 (glibc 2.17).
ROOT="$(cd "$(dirname "$0")" && pwd)"
. /opt/apps/intel/compilers_and_libraries_2018.2.199/linux/mpi/intel64/bin/mpivars.sh
set -euo pipefail
umask 022
V=9.0.0
LLVM="$ROOT/deps/llvm9"
if ! "$LLVM/bin/clang++" --version >/dev/null 2>&1; then
    free_gb=$(df --output=avail -B1G "$ROOT" | tail -1)
    [ "$free_gb" -gt 20 ] || { echo "only ${free_gb} GB free on this filesystem: not downloading"; exit 1; }
    mkdir -p "$LLVM" "$ROOT/src_dl"
    cd "$ROOT/src_dl"
    U="https://releases.llvm.org/$V/clang+llvm-$V-x86_64-linux-sles11.3.tar.xz"
    wget -q -c --limit-rate=10m -O llvm.tar.xz "$U"     # -c resumes a partial download
    wget -q -O llvm.tar.xz.sig "$U.sig"
    wget -q -O release-keys.asc https://releases.llvm.org/release-keys.asc
    export GNUPGHOME="$ROOT/src_dl/gnupg_tmp"; rm -rf "$GNUPGHOME"; mkdir -m 700 "$GNUPGHOME"
    # CentOS 7's gpg 2.0 cannot read some newer keys in the file (exit 2); the RSA release keys
    # import fine, and the signature check below is what decides.
    gpg --batch --quiet --import release-keys.asc 2>/dev/null || true
    if ! gpg --batch --verify llvm.tar.xz.sig llvm.tar.xz 2>&1 | tee gpg_verify.log | grep -q "Good signature"; then
        echo "SIGNATURE CHECK FAILED - deleting the download"; cat gpg_verify.log
        rm -rf "$GNUPGHOME" llvm.tar.xz llvm.tar.xz.sig release-keys.asc; exit 1
    fi
    grep -E "Good signature|using" gpg_verify.log
    rm -rf "$GNUPGHOME"
    # clang-9 itself links LLVM's libc++/libc++abi (found via its RUNPATH $ORIGIN/../lib)
    nice -n 19 ionice -c3 tar xJf llvm.tar.xz -C "$LLVM" --strip-components=1 --wildcards \
        '*/bin/clang' '*/bin/clang++' '*/bin/clang-9' "*/lib/clang/$V/include/*" \
        '*/lib/libc++.so*' '*/lib/libc++abi.so*'
    if ! "$LLVM/bin/clang++" --version >/dev/null 2>&1; then
        echo "clang does not start; keeping the archive for inspection"; "$LLVM/bin/clang++" --version; exit 1
    fi
    rm -f llvm.tar.xz llvm.tar.xz.sig release-keys.asc
fi
CLANG="$LLVM/bin/clang++"
echo "compiler: $($CLANG --version | head -1)"
BIN="$ROOT/build_clang/bin"; LIB="$ROOT/build_clang/lib"
mkdir -p "$BIN" "$LIB"
MV=("CXX=$CLANG" "MPICXX=mpicxx -cxx=$CLANG")
cd "$ROOT/libhear"
mk() { local t=$1; shift; make "$t" "$@" > "$ROOT/build_clang/make_$t.log" 2>&1 || { echo "make $t FAILED"; tail -30 "$ROOT/build_clang/make_$t.log"; exit 1; }; }
make clean >/dev/null
mk encr_perf_test "${MV[@]}";   mv encr_perf_test "$BIN/";                     make clean >/dev/null
mk hear_release_aes "${MV[@]}"; mv libhear.so "$LIB/libhear_release.so";       make clean >/dev/null
mk hear_mpool_only "${MV[@]}";  mv libhear.so "$LIB/libhear_release_mpool.so"; make clean >/dev/null
mk hear_release_aes "${MV[@]}" RELEASE_FLAGS="-std=c++11 -O3 -ffast-math -march=native -lcrypto -lssl -D DCHECK=1"
mv libhear.so "$LIB/libhear_dcheck_pipelined.so";                             make clean >/dev/null
du -sh "$LLVM"; ls -la "$BIN" "$LIB"
