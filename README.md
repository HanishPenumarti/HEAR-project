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
| DL training overhead (Fig 9) | 111–131% | 80 ranks: GCC builds 141–187%, clang 9 82–149% (ResNet lowest); clang 9, one node: 108–146% | Not reproduced (at 80 ranks with clang, 1 of 3 models within 15 points) |

This table is the Intel MPI 2018 campaign. Every performance result was rerun on Intel MPI 2021.7.1
([below](#rerun-on-intel-mpi-2021)).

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
- **Multi-node training on Intel MPI 2018.** At 80 ranks, the clang build gives ResNet-152 82%,
  CosmoFlow 126% and DLRM 149%: ResNet is lowest, the opposite of the paper, because plain MPI
  split into 1 MiB blocks is itself 1.9x faster than Intel MPI 2018's default for ResNet's
  gradients. The rerun on Intel MPI 2021 removes that artifact.
- **Security.** The published `security.cpp` cannot produce a count of 3: one IEEE float multiply
  puts at most two noise values in a 4-unit ciphertext bucket. Seven builds and a numpy
  reimplementation agree byte for byte. The file was committed in June 2023, after the paper's
  numbers.

Predict-then-check: `analysis/predict.py` derives our numbers from the paper's and from our own
hardware measurements. Predictions written before their measurement existed are in
`data/predictions_pre.json` (Fig 5 with clang), `data/predictions_pre_jobB.json` (job B on one node)
and `data/predictions_pre_jobB80.json` (job B on four nodes); the git history shows they predate the runs.

`datasets/hear_results.json` has every number; `dashboard/index.html` renders them.

## Rerun on Intel MPI 2021

Intel MPI 2018 handles one large Allreduce slowly, so splitting it into blocks made pipelined HEAR
look faster than plain MPI. Every performance experiment was rerun (jobs 31662–31665) on Intel MPI
2021.7.1, the last release for the cluster's CentOS 7, with the same binaries. HEAR runs as the
paper ran it: pipelined, compared with plain unsplit MPI. Precision and correctness were not
rerun (no MPI involved).

| Result | Paper | Ours, Intel MPI 2018 | Ours, Intel MPI 2021 |
|---|---|---|---|
| Security, MAP adversary (§5.3.1) | max 3.58e-7 | max 2.38e-7 | max 2.38e-7, byte-identical to the 2018 run |
| Encryption speed per core (Fig 5) | 10.5 GB/s | 7.5 GB/s | 7.0 GB/s |
| 16 B latency overhead (Fig 4) | +7.1% | +11.1% | +8.5% |
| Latency scaling (Fig 8) | −21% to +13% | −9% to +16% | +3% to +19% up to 72 ranks; −23% at 80 |
| Pipelining block size (Fig 6) | best 128 KiB: 86%; unpipelined 67% (72 ranks) | best 1 MiB: 136%; unpipelined 83% (40 ranks) | best 256 KiB: 69%; unpipelined 62% (36 ranks) |
| Throughput, pipelined HEAR vs plain MPI (Fig 7) | 58–87%, average 79% | 74–124%, average 100% | 35–91%, average 66%; 69% at 36, 57% at 72 ranks |
| Training overhead, ResNet / CosmoFlow / DLRM (Fig 9) | 131.2 / 111.3 / 117.3% (256 ranks) | 82.3 / 125.5 / 148.7% (80 ranks) | 169.5 / 119.7 / 130.8% (72 ranks) |

- **Plain MPI is several times faster** on 2021 (a 16 MiB Allreduce over 2 nodes × 18 ranks:
  25 ms), and pipelined HEAR's encryption now overlaps with communication: it costs about the same
  as plain MPI split into the same blocks. But splitting itself now costs more than it saves, so
  pipelined HEAR is below the paper (Fig 7) and ResNet-152's training overhead is above it: plain
  MPI split into 1 MiB blocks, with no encryption, already takes 131% of ResNet's plain time.
- **Fig 6 now has the paper's shape** (best block 256 KiB vs their 128 KiB; unpipelined 62% vs 67%).
- **Fig 9's ranking matches the paper** (ResNet highest). Unpipelined HEAR, our variant, lands
  within 4 points of the paper on all three models (129.5 / 108.5 / 114.3%), but the paper ran the
  pipelined version.
- **Use 18 ranks per node.** With all 20 cores busy, Intel MPI 2021's plain Allreduce slows down
  5–8x (ResNet-152: 0.71 s per iteration at 72 ranks, 5.8 s at 80), which inflates the 40- and
  80-rank percentages. The paper also left cores idle in its training runs (32 of 36).
- Its background-progress thread (`I_MPI_ASYNC_PROGRESS`) made every variant 2–12x slower and is
  not needed: the overlap already works without it.

Results: `data/ours_impi21/` (raw logs and CSVs) and `data/results_impi21.json`;
`HEAR_OURS_DIR=ours_impi21 python analysis/summarize.py data <authors accuracy dir> <out>` rebuilds it.

## Our addition: encryption split across cores

The paper's HEAR encrypts single-threaded in every rank. `control/hear_threads.patch` (built by
`build_mt.sh` into `build_threads/`) splits one rank's integer-sum encryption and decryption across
`HEAR_ENCRYPT_THREADS` threads. Each thread runs the authors' unchanged AES-NI routine on its slice,
with the key offset by the slice's start, so the ciphertext is bit-identical; a checking build
confirmed results equal plain MPI at 1, 3, 7 and 20 threads. Job 32555: 4 nodes × 1 rank,
unpipelined HEAR, Intel MPI 2021, median of 3 trials.

| 256 MiB per rank | Time | vs plain MPI | Encrypt | Communicate | Decrypt |
|---|---|---|---|---|---|
| Plain MPI | 171.5 ms | — | | | |
| HEAR, authors' library | 285.3 ms | +66% | | | |
| HEAR, 1 thread | 286.3 ms | +67% | 67.8 ms | 178.5 ms | 44.8 ms |
| HEAR, 5 threads | 205.3 ms | +20% | 18.3 ms | 174.5 ms | 14.4 ms |
| HEAR, 10 threads | 199.8 ms | +17% | 14.6 ms | 170.9 ms | 13.6 ms |
| HEAR, 20 threads | 201.9 ms | +18% | 14.8 ms | 174.1 ms | 12.6 ms |

Only encryption and decryption shrink, and they stop improving after 5–10 threads, most likely
because 256 MiB far exceeds the cache and memory bandwidth becomes the limit. 64 MiB behaves the
same (+65% to +14%). With the paper's pipelined HEAR, threads help less (best +50% at 256 MiB):
the threads restart for every 1 MiB block. Threads only help when cores are idle; in the paper's
full-node runs every core is already a rank encrypting its own data. compute00 (Turbo Boost and
Hyper-Threading on) replaced compute03–04, which another user was holding.

## Layout

| Path | What it is |
|---|---|
| `build.sh` | Builds everything on the login node: MPFR 4.1.0, OSU 7.0.1 (+ authors' int patch), DNN proxies, all libhear variants, tests, and our control library. Only toolchain changes to the authors' Makefile (GCC 4.8.5 + `-std=c++11`, `mpicxx`). |
| `build_security80.sh` | Builds the §5.3.1 security test for 80 ranks (`NUM_CORES=80`; nothing else changed). |
| `build_gcc9.sh`, `build_icc.sh` | Rebuild libhear's encryption-heavy pieces with GCC 9.3 (devtoolset-9) and Intel icpc 18. |
| `build_clang.sh` | Installs LLVM's signed clang 9.0.0 binaries into `deps/` (inside the work directory, signature verified, rate-limited download, archive deleted) and rebuilds the same pieces into `build_clang/`. |
| `build_security_slices.sh` | Builds the authors' `security.cpp`, unchanged, seven ways (GCC 4.8.5 with/without `-ffast-math` and at `-O0`, GCC 9.3, icpc 18, clang 9 with/without `-ffast-math`) through `control/security_slice.cpp`, which runs it on a slice of plaintexts. |
| `build_impi2021.sh` | Fetches Intel MPI 2021.7.1's runtime from PyPI (`impi-rt` wheel, hash checked), rate-limited, unpacked into `deps/` inside the work directory. `jobs/impi21_env.sh` selects it. |
| `build_mt.sh`, `control/hear_threads.patch` | **Our addition.** libhear with one rank's encryption split across threads, built with clang 9 on the login node into `build_threads/`. |
| `control/chunk.c` | **Our addition.** Splits `MPI_Allreduce` into blocks with the same `Iallreduce`+`Wait` calls as libhear's pipeline, without encryption. |
| `control/resnet152_short.cpp` | The authors' ResNet-152 proxy with 5+10 iterations instead of 100+100 (the full run exceeded 40 min per run at 80 ranks). |
| `jobs/*.pbs.in`, `jobs/*.sh` | PBS jobs. `submit.sh` fills in absolute paths. `probe` = environment check; `perf2` = Figs 4, 6, 7/8 at 2 nodes + memcmp correctness; `local` = Fig 3 precision + unit tests; `fig5`/`fig5b` = Fig 5; `compilertest` = AES-NI speed per compiler; `perf4` (+ `perf4_tail.sh`, `tail_builds.txt`) = 4-node scaling, synchronous HEAR, chunked control, Fig 9, progress-thread diagnostic; `perf_dnn2` = ResNet-152 and GCC 4.8.5 DNN runs; `security` = §5.3.1; `checks` = job A (speed per compiler, clang memcmp check, security slices, encryption speed with k cores busy); `perf_clang` = job B (DNN proxies and 16 MiB Allreduce per build, with chunked-MPI and synchronous-HEAR controls; `perf_clang4` runs it on four nodes and adds Intel MPI's timing statistics and a 26.3 MB Allreduce); `stats_test` = one-node check that those statistics work with the HEAR preload; `diag_launch` = why mpirun hangs with compute07; `impi21_test` = first Intel MPI 2021 test; `i21_p2`, `i21_fig5`, `i21_p4`, `i21_security` = the full rerun on Intel MPI 2021 (2-node experiments, Fig 5, 4-node experiments and Fig 9, security); `mt_enc` = threaded encryption. |
| `analysis/parse_logs.py` | Logs → tidy CSVs (works on our logs and on the authors' `logs.sc23`). |
| `analysis/summarize.py` | CSVs → `data/results.json`, using the formulas of the authors' plotting scripts. |
| `analysis/predict.py` | Predict-then-check models: clock ratio, Turbo factor, encryption speed under contention. |
| `analysis/security_check.py` | Independent numpy version of the §5.3.1 enumeration, compared with the C++ output. |
| `analysis/export_datasets.py` | `results.json` → dashboard tables, including the scorecard and its verdict rules. |
| `analysis/impi21_tables.py` | The Intel MPI 2021 and threaded-encryption tables, called by `export_datasets.py`. |
| `dashboard/index.html` | The results page (built for a claude.ai Data artifact; reads `hear_results.json`). |
| `data/authors/` | The paper's numbers, parsed from the authors' raw logs, plus their precision CSVs (`accuracy/`, BSD-3, see `LICENSE-libhear`). |
| `data/ours/` | Our raw logs and CSVs (Intel MPI 2018). The cluster username in log paths is replaced by `<user>`. |
| `data/ours_impi21/` | The same for the Intel MPI 2021 rerun, plus the threaded-encryption logs (`raw/logs_mt`). |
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
  Rerun on Intel MPI 2021.7.1 with the `verbs;ofi_rxm` provider and ssh bootstrap (the cluster's UCX is too old for `mlx`).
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
  security code across compilers, encryption speed with k cores busy, 18-ranks-per-node points on
  Intel MPI 2021, and encryption split across threads.
