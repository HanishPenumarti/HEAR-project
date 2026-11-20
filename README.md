# HEAR reproduction on a 4-node InfiniBand cluster

Reproduces the results of *HEAR: Homomorphically Encrypted Allreduce* (Chrapek, Khalilov,
Hoefler, SC '23, [doi:10.1145/3581784.3607099](https://doi.org/10.1145/3581784.3607099)) with the
authors' code ([spcl/libhear](https://github.com/spcl/libhear), commit 88f114f) on a PBS cluster,
using at most 4 nodes. The paper PDF is not included; see the DOI. GPT-3 (48 nodes) is out of scope.

## Results

| Result | Paper | Ours | Verdict |
|---|---|---|---|
| Float precision (Fig 3) | 6 result files | all 6 bit-identical | Exact match |
| Correctness (§6) | lossless ints, float error 1.3e-7 | 6/6 checks pass, float error 1.3e-7; memcmp check passes with every build | Exact match |
| Encryption speed per core (Fig 5) | AES-NI 10.5 GB/s | 7.5 GB/s with Turbo Boost off, same ranking; the 1.41x gap is the clock (1.40x on our Turbo node) | Holds |
| 16 B latency overhead (Fig 4) | +7.1% AES-NI, +77% SHA1 | +11.1% (predicted 9.6%), +96.5% | Holds |
| Latency scaling (Fig 8) | −21% to +13% | −9% to +16% (2–80 ranks), predicted within 2 points | Holds |
| Pipelining block size (Fig 6) | best 128 KiB | best 1 MiB, but the gain is chunking, not overlap; synchronous HEAR predicted 61.6%, measured 61.5% | Partly |
| Throughput scaling (Fig 7) | 74–86% of native | 69–76% of equally chunked native MPI | Partly |
| Security, MAP adversary (§5.3.1) | max 3.58e-7 (count 3) | max 2.38e-7 (count 2), byte-identical with 7 builds and an independent numpy version | Not reproducible from the published code |
| DL training overhead (Fig 9) | 111–131% | GCC builds: 141–187% at 80 ranks; clang 9, one node: 108–146% | Not reproduced (with clang, 2 of 3 models within 15 points, same ranking) |

What explains the differences:

- **Turbo Boost.** Compute-bound code runs 1.41x faster per core in the paper. On the one node
  of ours with Turbo Boost on, the same binaries run 1.40x faster than on our Turbo-off nodes:
  the gap is the clock, not the code.
- **Chunking artifact.** On Intel MPI 2018, splitting a 16 MiB Allreduce into 1 MiB pieces is
  ~1.6x faster than the default Allreduce, so pipelined HEAR "beats" native MPI. `control/chunk.c`
  chunks native MPI the same way without encryption; HEAR against that control gives 69–76%.
- **Compiler.** libhear's float encryption relies on the compiler's vectorizer: 4.3 GB/s per core
  with clang 9 (the paper's clang 13: 4.6), at most 0.6 GB/s with GCC 4.8.5, GCC 9.3 or icpc 18.
  On one node this sets the training overhead. Rebuilt with clang 9, ResNet-152 drops from 285% to
  146%, DLRM from 267% to 136% and CosmoFlow from 138% to 108%, and "native time plus encryption
  time" predicted the clang numbers within 0.1–16 points before they were run.
- **Multi-node training is still open.** At 40–80 ranks our GCC overheads are 6–14x what
  encryption time alone explains. clang could not be run at that scale: another user's jobs held
  the Turbo-off nodes for hours, and compute07 cannot start MPI ranks.
- **Security.** The published `security.cpp` cannot produce a count of 3: one IEEE float multiply
  puts at most two noise values in a 4-unit ciphertext bucket. Seven builds and a numpy
  reimplementation agree byte for byte. The file was committed in June 2023, after the paper's
  numbers.

Predict-then-check: `analysis/predict.py` derives our numbers from the paper's and from our own
hardware measurements. Predictions written before their measurement existed are in
`data/predictions_pre.json` (Fig 5 with clang), `data/predictions_pre_jobB.json` (job B on one node)
and `data/predictions_pre_jobB80.json` (job B on four nodes); the git history shows they predate the runs.

`datasets/hear_results.json` has every number; `dashboard/index.html` renders them.

## Layout

| Path | What it is |
|---|---|
| `build.sh` | Builds everything on the login node: MPFR 4.1.0, OSU 7.0.1 (+ authors' int patch), DNN proxies, all libhear variants, tests, and our control library. Only toolchain changes to the authors' Makefile (GCC 4.8.5 + `-std=c++11`, `mpicxx`). |
| `build_security80.sh` | Builds the §5.3.1 security test for 80 ranks (`NUM_CORES=80`; nothing else changed). |
| `build_gcc9.sh`, `build_icc.sh` | Rebuild libhear's encryption-heavy pieces with GCC 9.3 (devtoolset-9) and Intel icpc 18. |
| `build_clang.sh` | Installs LLVM's signed clang 9.0.0 binaries into `deps/` (inside the work directory, signature verified, rate-limited download, archive deleted) and rebuilds the same pieces into `build_clang/`. |
| `build_security_slices.sh` | Builds the authors' `security.cpp`, unchanged, seven ways (GCC 4.8.5 with/without `-ffast-math` and at `-O0`, GCC 9.3, icpc 18, clang 9 with/without `-ffast-math`) through `control/security_slice.cpp`, which runs it on a slice of plaintexts. |
| `control/chunk.c` | **Our addition.** Splits `MPI_Allreduce` into blocks with the same `Iallreduce`+`Wait` calls as libhear's pipeline, without encryption. |
| `control/resnet152_short.cpp` | The authors' ResNet-152 proxy with 5+10 iterations instead of 100+100 (the full run exceeded 40 min per run at 80 ranks). |
| `jobs/*.pbs.in`, `jobs/*.sh` | PBS jobs. `submit.sh` fills in absolute paths. `probe` = environment check; `perf2` = Figs 4, 6, 7/8 at 2 nodes + memcmp correctness; `local` = Fig 3 precision + unit tests; `fig5`/`fig5b` = Fig 5; `compilertest` = AES-NI speed per compiler; `perf4` (+ `perf4_tail.sh`, `tail_builds.txt`) = 4-node scaling, synchronous HEAR, chunked control, Fig 9, progress-thread diagnostic; `perf_dnn2` = ResNet-152 and GCC 4.8.5 DNN runs; `security` = §5.3.1; `checks` = job A (speed per compiler, clang memcmp check, security slices, encryption speed with k cores busy); `perf_clang` = job B (DNN proxies and 16 MiB Allreduce per build, with chunked-MPI and synchronous-HEAR controls; `perf_clang4` runs it on four nodes and adds Intel MPI's timing statistics and a 26.3 MB Allreduce); `stats_test` = one-node check that those statistics work with the HEAR preload; `diag_launch` = why mpirun hangs with compute07. |
| `analysis/parse_logs.py` | Logs → tidy CSVs (works on our logs and on the authors' `logs.sc23`). |
| `analysis/summarize.py` | CSVs → `data/results.json`, using the formulas of the authors' plotting scripts. |
| `analysis/predict.py` | Predict-then-check models: clock ratio, Turbo factor, encryption speed under contention. |
| `analysis/security_check.py` | Independent numpy version of the §5.3.1 enumeration, compared with the C++ output. |
| `analysis/export_datasets.py` | `results.json` → dashboard tables, including the scorecard and its verdict rules. |
| `dashboard/index.html` | The results page (built for a claude.ai Data artifact; reads `hear_results.json`). |
| `data/authors/` | The paper's numbers, parsed from the authors' raw logs, plus their precision CSVs (`accuracy/`, BSD-3, see `LICENSE-libhear`). |
| `data/ours/` | Our raw logs and CSVs. The cluster username in log paths is replaced by `<user>`. |
| `datasets/` | Dashboard tables, one JSON per table plus the combined `hear_results.json`. |
| `tools/` | `remote.py` (SSH helper), `sanitize.py` (replaces the cluster username/IP in fetched logs), `sync_up.sh`, `fetch_results.sh`. |

## Not in this repository

- **The paper PDF** — see the DOI above.
- **The cluster description and credentials** (`cluster.txt`, `credentials.txt`), which stay
  private. The hardware and software actually used are in the `setup` table of
  `datasets/hear_results.json`.

## Re-running

Requirements on your machine: Python 3 with `paramiko`, `pandas`, `numpy` (set `PYTHON` if the
interpreter isn't `python`), and bash with `tar` (Git Bash works on Windows).

1. Create `credentials.txt` **outside the repo**, in the folder that contains it (or point
   `HEAR_CREDENTIALS` at it):
   ```
   IP address: <login node IP>
   username: <your user>
   password: <your password>
   Directory to work in: <directory under your cluster home>
   ```
   `tools/remote.py` reads it, logs in with paramiko, runs everything inside that directory, and
   redacts IP, username and password from all output.
2. `bash tools/sync_up.sh` uploads the scripts. On the cluster, in `<workdir>/hear_repro`, clone
   libhear (`git clone https://github.com/spcl/libhear.git`, commit 88f114f), fetch OSU 7.0.1 into
   `src_dl/`, then run `bash build.sh` and `bash build_security80.sh` (and optionally
   `build_gcc9.sh`, `build_icc.sh`, `build_clang.sh`, `build_security_slices.sh`).
3. Submit: `bash jobs/submit.sh jobs/<name>.pbs.in`. Keep at most 4 nodes busy at once.
   Host names and the Intel MPI path in `jobs/common.sh` are specific to our cluster.
4. `bash tools/fetch_results.sh` downloads the logs, removes the cluster username/IP from them, and
   regenerates `data/` and `datasets/`.

## Deviations from the paper

- Compiler/MPI: GCC 4.8.5 (GCC 9.3 for Fig 9) and Intel MPI 2018u2 instead of clang 13 and Cray MPICH; DAPL fabric.
  clang 9.0.0 for the compiler checks: LLVM publishes 9.0.0 binaries that run on the cluster's CentOS 7.
- 20 cores/node instead of 36; node scaling stops at 4 nodes; DNN proxies at 40–80 ranks instead of 256.
- Jobs A and B (the clang checks) ran on compute00, which has Hyper-Threading and Turbo Boost on,
  because every other usable node was busy; ranks were pinned one per physical core, and every
  comparison in those jobs uses baselines from the same job. Job B ran on one node (20 ranks).
- 16 MiB runs: 300 iterations instead of 1000 (each op is ~3.4x slower on 40 Gb/s QDR).
- ResNet-152 proxy: 10 timed iterations instead of 100.
- Fig 5's Python driver ported to bash (no python3 on compute nodes); same commands.
- Extra measurements not in the paper: synchronous HEAR at every scaling point, the chunked-MPI
  control, a progress-thread diagnostic (`I_MPI_ASYNC_PROGRESS`), the compiler comparison, the
  security code across compilers, and encryption speed with k cores busy.
