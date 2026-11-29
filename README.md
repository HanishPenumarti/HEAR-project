# HEAR reproduction

HEAR lets computers add their values together while the values are encrypted. We repeated the [authors' experiments](https://github.com/spcl/libhear) and tested whether using spare CPU cores for encryption made the sum faster.

- [report.pdf](report.pdf) explains what we tested, how our results compared with the paper, and what changed when we used more cores.
- [coding_prompts.md](coding_prompts.md) lists the prompts we used to develop the project code.

## Build and experiment files

| File | What it does |
| --- | --- |
| `build_clang.sh` | Installs Clang 9 and the high-precision math library used to check numerical accuracy. |
| `build_impi2021.sh` | Downloads and verifies the Intel MPI runtime that lets processes communicate across nodes. |
| `build_clang_i21.sh` | Uses Clang to build HEAR, the benchmarks, and the programs we compare it with. |
| `build_mt.sh` | Builds the versions of HEAR that use several CPU threads to encrypt and decrypt one buffer. |
| `control/chunk.c` | Splits an ordinary MPI sum into blocks so we can measure the cost of splitting without encryption. |
| `control/hear_threads.patch` | Changes HEAR so threads process separate parts of an integer array and each value keeps its original encryption mask. |
| `control/resnet152_short.cpp` | Recreates the communication in a ResNet-152 training step so we can time it in a short run. |

## Cluster jobs

| File | What it does |
| --- | --- |
| `jobs/submit_clang_i21.sh` | Submits the reproduction jobs in sequence and records their job IDs. |
| `jobs/common.sh` | Finds the nodes and CPU cores assigned to a job and sets the paths to programs and results. |
| `jobs/impi21_env.sh` | Selects Intel MPI 2021.7.1 and sets up communication between nodes. |
| `jobs/i21_common.sh` | Sets the network provider, output directory, and HEAR options shared by the reproduction jobs. |
| `jobs/osu_lib.sh` | Runs the MPI benchmarks and saves the command and timing output for each run. |
| `jobs/local.sh` | Checks that encrypted sums give the expected answers and measures rounding errors in floating-point arithmetic. |
| `jobs/i21_fig5.sh` | Measures how fast one CPU core can encrypt and decrypt buffers of different sizes. |
| `jobs/i21_fig5.pbs.in` | Reserves one node for the single-core benchmark or the numerical checks. |
| `jobs/i21_p2.sh` | Tests how message size, block size, and process count affect the time to sum values across two nodes. |
| `jobs/i21_p2.pbs.in` | Reserves two nodes for the message and block-size tests. |
| `jobs/i21_p4.sh` | Times sums across four nodes and measures how encryption affects simulated training steps. |
| `jobs/i21_p4.pbs.in` | Reserves four nodes for the larger sums and training tests. |
| `jobs/i21_security.sh` | Counts how many encryption choices can produce the same visible part of an encrypted floating-point value. |
| `jobs/i21_security.pbs.in` | Reserves four nodes to divide the security count among 80 processes. |
| `jobs/mt_enc.sh` | Checks the threaded sums and times encryption, communication, and decryption with one process per node. |
| `jobs/mt_enc.pbs.in` | Reserves four nodes for the threaded encryption tests. |

## Analysis and utilities

| File | What it does |
| --- | --- |
| `analysis/parse_logs.py` | Reads benchmark logs and writes the measurements as CSV files. |
| `analysis/impi21_tables.py` | Prints comparisons for process counts, block sizes, training times, and thread counts. |
| `analysis/security_check.py` | Repeats the floating-point calculation independently to check how often different encryption choices give the same result. |
| `tools/remote.py` | Runs commands and transfers project files between the local computer and the cluster. |
| `tools/sanitize.py` | Removes private cluster login details from logs before they are shared. |

## Result files

`data/authors/` holds the paper's data. `data/ours_impi21_clang/` holds our Clang 9 and Intel MPI 2021.7.1 results. Matching filenames use the same descriptions below.

| File | What it contains |
| --- | --- |
| `allreduce_float_scaling.csv` | Times for summing arrays of floating-point numbers with different numbers of processes. |
| `allreduce_int_scaling.csv` | Times for summing integer arrays with different numbers of processes. |
| `block_size.csv` | Timings for sending the same array in blocks of different sizes. |
| `critical_path.csv` | Time spent allocating memory, encrypting, communicating, decrypting, and freeing memory during a sum. |
| `dnn.csv` | Time per simulated training step for ResNet-152, CosmoFlow, and DLRM. |
| `single_core_tput.csv` | Amount of data one core encrypted or decrypted per second. |
| `async_diag.csv` | Timings used to check whether helping MPI communicate in the background improved the sum. |
| `security/mantissas_total.csv` | Combined counts from the test of how many encryption choices give the same visible digits. |
| `11_float_addition_combined.csv`, `24_float_addition_combined.csv`, `53_float_addition_combined.csv` | Rounding errors for addition at the precision named in each file. |
| `11_float_multiplication_new.csv`, `24_float_multiplication_new.csv`, `53_float_multiplication_new.csv` | Rounding errors for multiplication at the precision named in each file. |
| `data/authors/LICENSE-libhear` | License for the material from the original HEAR project. |

The reproduction's `raw/` directory holds the original benchmark output. Each `.cmd` file records the command for its matching `.log`. In `data/threading/`, `baseline` is plain MPI, `sync` times a whole buffer, `pipe` times block-by-block processing, `tsc` records stage timings, and `dcheck` records correctness checks. The threaded HEAR libraries used Clang 9 with a timing driver from the earlier OSU build.

## Run on the cluster

From the repository root on the login node, clone `spcl/libhear` into `libhear/` and check out `88f114f`. Place the OSU Micro-Benchmarks 7.0.1 tarball in `src_dl/osu-micro-benchmarks-7.0.1.tar.gz`. The builds use the cluster's Intel MPI development wrappers. Jobs load the ABI-compatible 2021.7.1 runtime.

```sh
bash build_clang.sh
bash build_impi2021.sh
bash build_clang_i21.sh
bash build_mt.sh
bash jobs/submit_clang_i21.sh
```

The PBS templates name the original compute nodes. Adjust them for your allocation. To submit the threading experiment separately, run `sed "s|@ROOT@|$PWD|g" jobs/mt_enc.pbs.in | qsub`. New logs go to `results/impi21_clang/`.
