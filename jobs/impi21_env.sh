# Source after common.sh: switch the job from Intel MPI 2018 to Intel MPI 2021.7.1 (runtime
# from Intel's impi-rt package on PyPI, unpacked into deps/impi2021 by build_impi2021.sh).
# Our binaries were built against Intel MPI 2018; both versions use the same ABI (libmpi.so.12),
# and LD_LIBRARY_PATH takes precedence over the binaries' RUNPATH.
IMPI21="$ROOT/deps/impi2021"
export I_MPI_ROOT="$IMPI21"
export PATH="$IMPI21/bin:$IMPI21/bin/libfabric:$(echo "$PATH" | tr ':' '\n' | grep -v compilers_and_libraries | paste -sd:)"
export LD_LIBRARY_PATH="$IMPI21/lib:$IMPI21/lib/libfabric"
export FI_PROVIDER_PATH="$IMPI21/lib/libfabric/prov"
export I_MPI_FABRICS=shm:ofi          # 2021 has no DAPL; InfiniBand goes through libfabric
export FI_PROVIDER="${FI_PROVIDER:-mlx}"
unset I_MPI_DAPL_PROVIDER
# 2021 detects PBS and launches remote proxies through PBS, which fails on this cluster ("unable
# to run bstrap_proxy"); ssh is what Intel MPI 2018 used here and works.
export I_MPI_HYDRA_BOOTSTRAP=ssh
