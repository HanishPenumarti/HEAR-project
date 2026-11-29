# HEAR reproduction

Experiments for [HEAR](https://github.com/spcl/libhear) at commit `88f114f`, plus threaded AES-NI encryption for integer Allreduce.

- `data/authors/` contains the paper's reference data.
- `data/ours_impi21_clang/` contains our Clang 9 reproduction logs and parsed results under Intel MPI 2021.7.1.
- `data/threading/` contains the separate four-node extension run. Its HEAR libraries used Clang 9. The original timing driver came from the earlier OSU build.
- Run `python analysis/impi21_tables.py` with pandas installed to print the scaling, block-size, DNN and threading comparisons. To regenerate the reproduction CSVs, run `python analysis/parse_logs.py data/ours_impi21_clang/raw OUTPUT_DIR ours`.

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
