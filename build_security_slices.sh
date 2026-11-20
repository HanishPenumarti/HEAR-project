#!/bin/bash
# Build control/security_slice.cpp (the authors' security code, unchanged, on a j-slice) with
# several compilers and flag sets, to test whether the §5.3.1 counts depend on the toolchain.
ROOT="$(cd "$(dirname "$0")" && pwd)"
. /opt/apps/intel/compilers_and_libraries_2018.2.199/linux/mpi/intel64/bin/mpivars.sh
set -euo pipefail
OUT="$ROOT/build_seccheck"; mkdir -p "$OUT"
ONLY="${1:-}"   # optional: build only variants whose name contains this
SRC=("$ROOT/control/security_slice.cpp" "$ROOT/libhear/src/hfloat.cpp")
INC="-I$ROOT/libhear/include"
build() {   # build <name> <wrapper command...> -- <flags...>
    local name=$1; shift
    [ -n "$ONLY" ] && [[ "$name" != *"$ONLY"* ]] && return 0
    "$@" -std=c++11 $INC "${SRC[@]}" -o "$OUT/$name" && echo "built $name"
}
build gcc48_fastmath   mpicxx -O3 -ffast-math -march=native
build gcc48_nofastmath mpicxx -O3 -march=native
build gcc48_O0         mpicxx -O0
( source /opt/rh/devtoolset-9/enable; build gcc9_fastmath mpicxx -O3 -ffast-math -march=native )
( set +u; . /opt/apps/intel/compilers_and_libraries_2018.2.199/linux/bin/compilervars.sh intel64; set -u
  build icc_fastmath mpiicpc -O3 -xHost -fp-model fast=2 )
CL="$ROOT/deps/llvm9/bin/clang++"
if [ -x "$CL" ]; then
    build clang9_fastmath   mpicxx -cxx="$CL" -O3 -ffast-math -march=native
    build clang9_nofastmath mpicxx -cxx="$CL" -O3 -march=native
fi
ls "$OUT"
