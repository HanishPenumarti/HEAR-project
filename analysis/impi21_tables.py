"""Print scaling, block-size, proxy and threading results."""
import re
from pathlib import Path

import pandas as pd

MSG = 16777216
TSC_HZ = 2.2e9            # invariant TSC of the Xeon E5-2630 v4 (nominal clock)
RUNS = (("Paper", "authors"), ("Intel MPI 2021", "ours_impi21_clang"))
MODELS = {"resnet": "ResNet-152", "cosmoflow": "CosmoFlow", "dlrm": "DLRM"}


def _csv(data, sub, name):
    p = Path(data) / sub / f"{name}.csv"
    return pd.read_csv(p) if p.exists() else pd.DataFrame()


def _r(x, nd=1):
    return None if x is None or x != x else round(float(x), nd)


def scaling_rows(data):
    """Per rank count: pipelined HEAR (best block) vs plain MPI at 16 MiB, and 16 B latency overhead."""
    out = []
    for run, sub in RUNS:
        s = _csv(data, sub, "allreduce_int_scaling")
        if s.empty:
            continue
        for n, g in s.groupby("nranks"):
            big = g[g.msgsize == MSG]
            base = big[big["mode"] == "baseline"].avg_tput.mean()
            pipe = big[(big["mode"] == "optimized") & (big.block_size > 0)].groupby("block_size").avg_tput.mean()
            small = g[g.msgsize == 16]
            lb = small[small["mode"] == "baseline"].avg_lat.mean()
            lh = small[small["mode"] == "optimized"].avg_lat.mean()
            ppn = n // 2 if (run == "Paper" and n <= 72) or (run != "Paper" and n <= 40) else (36 if run == "Paper" else (20 if n % 20 == 0 else n // 4))
            out.append({"run": run, "nranks": int(n), "ppn": int(ppn),
                        "hear_pct": _r(pipe.max() / base * 100) if len(pipe) and base == base else None,
                        "best_block": f"{int(pipe.idxmax()) * 4 // 1024} KiB" if len(pipe) else None,
                        "lat16_pct": _r((lh / lb - 1) * 100) if lb == lb and lh == lh else None})
    return out


def blocksize_best(data, sub, nranks):
    b = _csv(data, sub, "block_size")
    b = b[(b.msgsize == MSG) & (b.nranks == nranks)]
    if b.empty:
        return None
    base = b[b["mode"] == "baseline"].avg_tput.mean()
    sync = b[b["mode"] == "mpool_only"].avg_tput.mean()
    pipe = b[b["mode"] == "optimized"].groupby("block_size").avg_tput.mean()
    return {"block": f"{int(pipe.idxmax()) * 4 // 1024} KiB", "pct": _r(pipe.max() / base * 100),
            "sync_pct": _r(sync / base * 100)}


def dnn_rows(data):
    out = []
    a = _csv(data, "authors", "dnn")
    for m, g in a.groupby("model"):
        if m not in MODELS:
            continue
        b, h = g[g["mode"] == "baseline"].time_per_iteration.mean(), g[g["mode"] == "hear"].time_per_iteration.mean()
        out.append({"run": "Paper", "model": MODELS[m], "nranks": int(g.nranks.iloc[0]), "variant": "Pipelined HEAR (paper's setup)", "pct": _r(h / b * 100)})
    names = {"hear-clang": "Pipelined HEAR (paper's setup), clang 9", "sync-clang": "Unpipelined HEAR, clang 9 (our variant)",
             "chunked": "Plain MPI split into 1 MiB blocks, no encryption (our control)"}
    run = "Intel MPI 2021"
    d = _csv(data, "ours_impi21_clang", "dnn")
    for (m, n), g in d.groupby(["model", "nranks"]):
        if m not in MODELS or n < 72:
            continue
        b = g[g["mode"] == "baseline"].time_per_iteration.mean()
        for mode, label in names.items():
            h = g[g["mode"] == mode].time_per_iteration.mean()
            if h == h:
                out.append({"run": run, "model": MODELS[m], "nranks": int(n), "variant": label, "pct": _r(h / b * 100)})
    return out


def _osu_last(path):
    rows = [l.split() for l in Path(path).read_text(errors="replace").splitlines()
            if re.match(r"^\d+\s+[\d.]+\s+[\d.]+\s+[\d.]+\s+\d+\s*$", l)]
    return float(rows[-1][1]) if rows else None


def thread_rows(data):
    """Job 32555: 4 nodes x 1 rank, unpipelined HEAR with the rank's encryption split over T threads."""
    d = Path(data) / "threading"
    if not d.exists():
        return []
    out = []
    for msg in (268435456, 67108864):
        def mean_ms(prefix):   # median of the trials (one 1-thread trial at 256 MiB was an outlier)
            v = sorted(x for x in (_osu_last(p) for p in sorted(d.glob(f"{prefix}.{msg}.[0-9].log"))) if x is not None)
            if not v:
                return (None, None, None, 0)
            med = v[len(v) // 2] if len(v) % 2 else (v[len(v) // 2 - 1] + v[len(v) // 2]) / 2
            return (med / 1e3, v[0] / 1e3, v[-1] / 1e3, len(v))
        plain = mean_ms("baseline")[0]
        variants = [("Plain MPI, no encryption", "baseline", None), ("HEAR, authors' library", "sync.stock", None)] + \
                   [(f"HEAR, {t} thread{'s' if t > 1 else ''}", f"sync.T{t}", t) for t in (1, 5, 10, 20)]
        for label, prefix, t in variants:
            m, lo, hi, n = mean_ms(prefix)
            row = {"message": f"{msg // 1048576} MiB", "variant": label, "threads": t,
                   "time_ms": _r(m), "min_trial_ms": _r(lo), "max_trial_ms": _r(hi), "trials": n,
                   "pct_of_plain": _r(m / plain * 100) if m and plain else None,
                   "encrypt_ms": None, "comm_ms": None, "decrypt_ms": None}
            tsc = d / f"tsc.T{t}.{msg}.log"
            if t and tsc.exists():
                kv = dict(re.findall(r"^(comm|encrypt|decrypt)=(\d+)", tsc.read_text(errors="replace"), re.M))
                for k in ("encrypt", "comm", "decrypt"):
                    if k in kv:
                        row[f"{k}_ms"] = _r(int(kv[k]) / TSC_HZ * 1e3)
            out.append(row)
        for t in (1, 5, 10, 20):
            p = d / f"pipe.T{t}.{msg}.log"
            if p.exists():
                v = _osu_last(p)
                out.append({"message": f"{msg // 1048576} MiB", "variant": f"Pipelined HEAR (1 MiB blocks), {t} thread{'s' if t > 1 else ''}",
                            "threads": t, "time_ms": _r(v / 1e3), "min_trial_ms": None, "max_trial_ms": None, "trials": 1,
                            "pct_of_plain": _r(v / 1e3 / plain * 100) if plain else None,
                            "encrypt_ms": None, "comm_ms": None, "decrypt_ms": None})
    return out


if __name__ == "__main__":
    data = Path(__file__).resolve().parents[1] / "data"
    for table in (scaling_rows, dnn_rows, thread_rows):
        print(pd.DataFrame(table(data)).to_string(index=False))
    for source, ranks in (("authors", 72), ("ours_impi21_clang", 36)):
        print(source, blocksize_best(data, source, ranks))
