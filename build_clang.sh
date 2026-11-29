#!/bin/bash
# Install Clang and MPFR locally.
ROOT="$(cd "$(dirname "$0")" && pwd)"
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
mkdir -p "$ROOT/build" "$ROOT/src_dl"
DEPS="$ROOT/deps"
if [ ! -f "$DEPS/lib/libmpfr.so" ]; then
    cd "$ROOT/src_dl"
    [ -f mpfr-4.1.0.tar.gz ] || wget -q https://www.mpfr.org/mpfr-4.1.0/mpfr-4.1.0.tar.gz
    rm -rf mpfr-4.1.0 && tar xzf mpfr-4.1.0.tar.gz && cd mpfr-4.1.0
    ./configure --prefix="$DEPS" --with-gmp=/usr > "$ROOT/build/mpfr_configure.log" 2>&1
    make -j8 > "$ROOT/build/mpfr_make.log" 2>&1 && make install > "$ROOT/build/mpfr_install.log" 2>&1
fi
