#!/bin/bash
# Fetch the Intel MPI 2021.7.1 runtime (the last release that supports CentOS 7) into deps/impi2021.
# It comes from Intel's own impi-rt package on PyPI: a plain zip archive, so no installer runs and
# nothing is written outside the work directory. The SHA-256 is checked against PyPI's metadata
# and against the value recorded here; the download is rate-limited and deleted after unpacking.
# Our binaries (built with Intel MPI 2018) run on it unchanged: same ABI (libmpi.so.12).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
V=2021.7.1
U=https://files.pythonhosted.org/packages/df/28/d8b993ea6c19b8d3d03e331c1e7d4f2a813177c6ebc155c377a419c44dc3/impi_rt-2021.7.1-py2.py3-none-manylinux1_x86_64.whl
WANT=c33f4c7f6c363eb067e4f28fb5115cb5ccf690a73553cfac4eabd0f1eab2ec3c
X="$ROOT/deps/impi${V}_whl"
[ -x "$ROOT/deps/impi2021/bin/mpirun" ] && { echo "already installed: $ROOT/deps/impi2021"; exit 0; }
mkdir -p "$ROOT/src_dl/impi" && cd "$ROOT/src_dl/impi"
curl -s "https://pypi.org/pypi/impi-rt/$V/json" | grep -q "$WANT" || { echo "hash not confirmed by PyPI"; exit 1; }
wget -q -c --limit-rate=10m -O impi_rt.whl "$U"
[ "$(sha256sum impi_rt.whl | cut -d' ' -f1)" = "$WANT" ] || { echo "HASH MISMATCH - deleting"; rm -f impi_rt.whl; exit 1; }
rm -rf "$X"; mkdir -p "$X"
nice -n 19 ionice -c3 unzip -q impi_rt.whl -d "$X"
ln -sfn "impi${V}_whl/impi_rt-$V.data/data" "$ROOT/deps/impi2021"
chmod -R a+rX "$X"
rm -f impi_rt.whl; cd "$ROOT"; rmdir src_dl/impi
"$ROOT/deps/impi2021/bin/mpirun" --version | head -1
