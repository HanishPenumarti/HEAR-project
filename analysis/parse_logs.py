"""Parse HEAR experiment logs (ours or the authors' logs.sc23) into tidy CSVs.

Usage: python parse_logs.py <log_root> <out_dir> <label>
  <log_root> contains logs_critical_path/, logs_block_size/, logs_allreduce_*_scaling/,
  logs_single_core_tput/, logs_dnn/ (ours) or dnn/ (authors').
Metrics follow the authors' postprocess_synthetic_perf.py:
  throughput per rank [GB/s] = msg_bytes / avg_latency_us * 1e-3
"""
import json
import os
import re
import sys
from pathlib import Path

import pandas as pd


def osu_row(path):
    """Last OSU result line: size avg min max iters -> dict (None if missing)."""
    rows = [l.split() for l in Path(path).read_text(errors="replace").splitlines()
            if re.match(r"^\d+\s+[\d.]+\s+[\d.]+\s+[\d.]+\s+\d+\s*$", l)]
    if not rows:
        return None
    size, avg, mn, mx, it = rows[-1]
    size, avg, mn, mx = int(size), float(avg), float(mn), float(mx)
    return dict(msgsize=size, avg_lat=avg, min_lat=mn, max_lat=mx, iters=int(it),
                avg_tput=size / avg * 1e-3, min_tput=size / mx * 1e-3, max_tput=size / mn * 1e-3)


def critical_path(root):
    out = []
    for p in sorted(Path(root, "logs_critical_path").glob("critical_path.*.log")):
        _, mode, msg, trial, _ = p.name.split(".")
        vals = {}
        for line in p.read_text(errors="replace").splitlines():
            m = re.match(r"^(comm|mmalloc|mfree|encrypt|decrypt)=(\d+)", line.strip())
            if m:
                vals[m.group(1)] = int(m.group(2))
        r = osu_row(p) or {}
        out.append(dict(mode=mode, msgsize=int(msg), trial=int(trial),
                        malloc=vals.get("mmalloc", 0), encrypt=vals.get("encrypt", 0),
                        comm=vals.get("comm", 0), decrypt=vals.get("decrypt", 0),
                        free=vals.get("mfree", 0), osu_avg_lat=r.get("avg_lat")))
    return pd.DataFrame(out)


def block_size(root):
    out = []
    for p in sorted(Path(root, "logs_block_size").glob("block_size.*.log")):
        parts = p.name.split(".")[1:-1]
        if parts[0] in ("baseline", "mpool_only"):
            mode, nranks, msg, trial = parts
            bs = 0
        else:
            nranks, bs, msg, trial = parts
            mode = "optimized"
        r = osu_row(p)
        if r:
            out.append(dict(mode=mode, nranks=int(nranks), block_size=int(bs),
                            trial=int(trial), **r))
    return pd.DataFrame(out)


def scaling(root, dtype):
    out = []
    for p in sorted(Path(root, f"logs_allreduce_{dtype}_scaling").glob("osu_allreduce.*.log")):
        parts = p.name.split(".")[1:-1]
        if len(parts) == 4:
            mode, nranks, msg, trial = parts
            bs = 0
        else:
            mode, nranks, msg, bs, trial = parts
        r = osu_row(p)
        if r:
            out.append(dict(dtype=dtype, mode=mode, nranks=int(nranks), block_size=int(bs),
                            trial=int(trial), **r))
    return pd.DataFrame(out)


def async_diag(root):
    """logs_async/async.<variant>[.<block>].<trial>.log (our background-progress diagnostic)."""
    out = []
    for p in sorted(Path(root, "logs_async").glob("async.*.log")):
        parts = p.name.split(".")[1:-1]
        variant, trial = parts[0], parts[-1]
        bs = int(parts[1]) if len(parts) == 3 else 0
        r = osu_row(p)
        if r:
            out.append(dict(variant=variant, block_size=bs, trial=int(trial), **r))
    return pd.DataFrame(out)


def compilers(root):
    """compilertest_*.log and checks_*.log: '<build> <dtype> <func> items=<n> encryption=<x> decryption=<y>'.
    turbo: from the log header's no_turbo=<0|1>; logs without it ran on the Turbo-off nodes."""
    out = []
    for p in sorted(list(Path(root, "compilers").glob("compilertest_*.log")) + list(Path(root, "checks").glob("checks_*.log"))):
        text = p.read_text(errors="replace")
        nt = re.search(r"no_turbo=(\d)", text)
        turbo = "on" if nt and nt.group(1) == "0" else "off"
        for line in text.splitlines():
            m = re.match(r"^(\S+) (int|float) (\S+) items=(\d+) encryption=([\d.eE+-]+) decryption=([\d.eE+-]+)", line)
            if m:
                out.append(dict(build=m.group(1), dtype=m.group(2), func=m.group(3), items=int(m.group(4)),
                                encryption=float(m.group(5)), decryption=float(m.group(6)), turbo=turbo))
    return pd.DataFrame(out)


def single_core(root):
    out = []
    for p in sorted(Path(root, "logs_single_core_tput").glob("single_core_encr_tput*.log")):
        parts = p.name.split(".")
        dtype, op, func, nitems = parts[-5], parts[-4], parts[-3], parts[-2]
        bufsize = None
        for line in p.read_text(errors="replace").splitlines():
            if line.startswith("Buffer size:"):
                bufsize = int(line.split()[2])
            m = re.match(r"Avg (en|de)cryption throughput: ([\d.eE+-]+)", line)
            if m and bufsize:
                out.append(dict(dtype=dtype, op=op, func=func, bufsize=bufsize,
                                mode="encryption" if m.group(1) == "en" else "decryption",
                                tput=float(m.group(2))))
    return pd.DataFrame(out)


def dnn(root):
    """DNN proxy logs. 'run' says which job produced them: P2/P3 (logs_dnn), job B
    (logs_dnn_b, a self-contained native/GCC 9.3/clang comparison) or the paper (dnn)."""
    out = []
    for d, run in (("logs_dnn", "P2-P3"), ("logs_dnn_b", "B"), ("dnn", "paper")):
        for p in sorted(Path(root, d).glob("*.log")):
            parts = p.name.split(".")
            app, mode = parts[0], parts[1]
            nranks = int(parts[2]) if len(parts) == 4 else None
            text = p.read_text(errors="replace")
            m = re.search(r"(?:per iteration|each iteration) = ([\d.]+) s", text)
            ws = re.search(r"world_size = (\d+)", text)
            if m:
                out.append(dict(model=app, mode=mode, run=run,
                                nranks=nranks or (int(ws.group(1)) if ws else None),
                                time_per_iteration=float(m.group(1))))
    return pd.DataFrame(out)


def float_b(root):
    """Job B 16 MiB runs: logs_float_b/float.<mode>.<n>.log and logs_int_b/int.<mode>.<n>.log,
    mode = baseline | chunked | sync-<build> | pipe-<build>."""
    out = []
    for d, dtype in (("logs_float_b", "float"), ("logs_int_b", "int")):
        for p in sorted(Path(root, d).glob(f"{dtype}.*.log")):
            _, mode, n, _ = p.name.split(".")
            r = osu_row(p)
            if r:
                out.append(dict(dtype=dtype, mode=mode, nranks=int(n), **r))
    return pd.DataFrame(out)


def contention(root):
    """checks_*.log: 'contention <build> <dtype> <func> k=<k> enc_per_core=<x> dec_per_core=<y>'."""
    out = []
    for p in sorted(Path(root, "checks").glob("checks_*.log")):
        for m in re.finditer(r"contention (\S+) (\S+) (\S+) k=(\d+) enc_per_core=([\d.e+-]+) dec_per_core=([\d.e+-]+)",
                             p.read_text(errors="replace")):
            out.append(dict(build=m.group(1), dtype=m.group(2), func=m.group(3), k=int(m.group(4)),
                            encryption=float(m.group(5)), decryption=float(m.group(6))))
    return pd.DataFrame(out)


def security_slices(root):
    """checks_*.log section 3: '<build> <md5> max count <c>: <n> ciphertexts;...' per slice."""
    out, sl = [], None
    for p in sorted(Path(root, "checks").glob("checks_*.log")):
        for line in p.read_text(errors="replace").splitlines():
            m = re.match(r"-- slice \[(\d+),(\d+)\)", line)
            if m:
                sl = (int(m.group(1)), int(m.group(2)))
                continue
            m = re.match(r"^(\S+)\s+([0-9a-f]{12})\s+(.*)$", line)
            if m and sl:
                hist = {int(a): int(b) for a, b in re.findall(r"max count (\d+): (\d+) ciphertexts", m.group(3))}
                out.append(dict(build=m.group(1), start=sl[0], end=sl[1], md5=m.group(2),
                                max_count=max(hist) if hist else None,
                                keys_at_max=hist.get(max(hist)) if hist else None,
                                histogram=json.dumps(hist)))
    df = pd.DataFrame(out)
    # each job prints the comparison for every build present: keep one row per (build, slice)
    return df.drop_duplicates(["build", "start"], keep="last").reset_index(drop=True) if len(df) else df


def main():
    root, outdir, label = sys.argv[1], sys.argv[2], sys.argv[3]
    os.makedirs(outdir, exist_ok=True)
    tables = {"critical_path": critical_path(root), "block_size": block_size(root),
              "allreduce_int_scaling": scaling(root, "int"),
              "allreduce_float_scaling": scaling(root, "float"),
              "single_core_tput": single_core(root), "dnn": dnn(root),
              "async_diag": async_diag(root), "compilers": compilers(root),
              "float_b": float_b(root), "contention": contention(root),
              "security_slices": security_slices(root)}
    for name, df in tables.items():
        if len(df):
            df.insert(0, "source", label)
            df.to_csv(Path(outdir, f"{name}.csv"), index=False)
        print(f"{label:8s} {name:24s} {len(df):5d} rows")


if __name__ == "__main__":
    main()
