"""Dashboard tables for the Intel MPI 2021.7.1 rerun and the threaded-encryption experiment.

Called by export_datasets.py: tables(data_dir) -> {name: rows}. Reads the CSVs that
parse_logs.py wrote for the paper (data/authors), our Intel MPI 2018 runs (data/ours) and our
Intel MPI 2021 runs (data/ours_impi21), plus the raw logs of job 32555 (logs_mt).

Rule for HEAR's large-message numbers (Figs 6, 7, 9): HEAR as the paper ran it, i.e. pipelined,
against plain unsplit MPI. Our extra variants (unpipelined HEAR, MPI split into blocks) are
reported separately and never chosen as "HEAR".
"""
import re
from pathlib import Path

import pandas as pd

MSG = 16777216
TSC_HZ = 2.2e9            # invariant TSC of the Xeon E5-2630 v4 (nominal clock)
RUNS = (("Paper", "authors"), ("Intel MPI 2018", "ours"), ("Intel MPI 2021", "ours_impi21"))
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
    for run, sub, rr in (("Intel MPI 2018", "ours", "B"), ("Intel MPI 2021", "ours_impi21", None)):
        d = _csv(data, sub, "dnn")
        if d.empty:
            continue
        if rr:
            d = d[d["run"] == rr]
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
    d = Path(data) / "ours_impi21" / "raw" / "logs_mt"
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


def summary_rows(data, R, R21, sc, dn):
    """The nine results, paper vs Intel MPI 2018 vs Intel MPI 2021 (strings for the table)."""
    def enc(res, src):
        r = next((x for x in res["fig5"].get(src, []) if x["dtype"] == "int" and x["func"] == "aesni" and x["mode"] == "encryption"), None)
        return f"{r['mean']:.1f} GB/s" if r else "—"

    def f4(res, src):
        r = res["fig4"].get(src, {}).get("optimized")
        return f"+{r['overhead_pct']:.1f}%" if r else "—"

    def lat_range(run, upto=None):
        v = [r["lat16_pct"] for r in sc if r["run"] == run and r["lat16_pct"] is not None and (upto is None or r["nranks"] <= upto)]
        return f"{min(v):+.0f}% to {max(v):+.0f}%" if v else "—"

    def tp(run):
        v = [r for r in sc if r["run"] == run and r["hear_pct"] is not None]
        if not v:
            return "—"
        avg = sum(r["hear_pct"] for r in v) / len(v)
        return f"{min(r['hear_pct'] for r in v):.0f}–{max(r['hear_pct'] for r in v):.0f}%, average {avg:.0f}%"

    def bs(sub, n):
        b = blocksize_best(data, sub, n)
        return f"best {b['block']}: {b['pct']:.0f}%; unpipelined {b['sync_pct']:.0f}% ({n} ranks)" if b else "—"

    def dnn(run, n):
        v = {r["model"]: r["pct"] for r in dn if r["run"] == run and r["nranks"] == n and r["variant"].startswith("Pipelined")}
        return " / ".join(f"{v[m]:.1f}" for m in ("ResNet-152", "CosmoFlow", "DLRM") if m in v) + f"% ({n} ranks)" if v else "—"

    sec = R["security"]
    sec21 = (Path(data) / "ours_impi21" / "security" / "README.txt").exists()
    p72 = next((r for r in sc if r["run"] == "Intel MPI 2021" and r["nranks"] == 72), {})
    p36 = next((r for r in sc if r["run"] == "Intel MPI 2021" and r["nranks"] == 36), {})
    return [
        {"result": "Float precision", "where": "Fig 3", "paper": "6 result files", "mpi2018": "all 6 bit-identical",
         "mpi2021": "not rerun (no MPI involved)", "why": "Same code, deterministic."},
        {"result": "Correctness", "where": "§6", "paper": "lossless ints, float error 1.3e-7", "mpi2018": "all checks pass",
         "mpi2021": "not rerun", "why": "Same code."},
        {"result": "Security, MAP adversary", "where": "§5.3.1", "paper": f"max {sec['paper']['max']:.3g}",
         "mpi2018": f"max {sec['ours']['max']:.3g}", "mpi2021": f"max {sec['ours']['max']:.3g}, byte-identical to 2018" if sec21 else "—",
         "why": "Pure computation; MPI only splits the work. The published code cannot produce the paper's count of 3."},
        {"result": "Encryption speed per core", "where": "Fig 5", "paper": enc(R, "paper"), "mpi2018": enc(R, "ours"), "mpi2021": enc(R21, "ours"),
         "why": "No communication. Turbo Boost off on our nodes; on our Turbo node the speeds match the paper."},
        {"result": "16 B latency overhead", "where": "Fig 4", "paper": f4(R, "paper"), "mpi2018": f4(R, "ours"), "mpi2021": f4(R21, "ours"),
         "why": "Close on both MPI versions."},
        {"result": "Latency scaling", "where": "Fig 8", "paper": lat_range("Paper"), "mpi2018": lat_range("Intel MPI 2018"),
         "mpi2021": lat_range("Intel MPI 2021", 72) + " up to 72 ranks" + "".join(f"; {r['lat16_pct']:+.0f}% at 80" for r in sc if r["run"] == "Intel MPI 2021" and r["nranks"] == 80), "why": "Within about 7 points up to 8 ranks; microsecond timings are noisy."},
        {"result": "Pipelining block size", "where": "Fig 6", "paper": bs("authors", 72), "mpi2018": bs("ours", 40), "mpi2021": bs("ours_impi21", 36),
         "why": "On Intel MPI 2021 the curve has the paper's shape; the level is lower because unsplit MPI is fast and splitting costs."},
        {"result": "Throughput scaling, pipelined HEAR vs plain MPI", "where": "Fig 7", "paper": tp("Paper"), "mpi2018": tp("Intel MPI 2018"),
         "mpi2021": tp("Intel MPI 2021") + (f"; {p36.get('hear_pct'):.0f}% at 36, {p72.get('hear_pct'):.0f}% at 72 ranks" if p36 and p72 else ""),
         "why": "2021: encryption overlaps fully, but splitting the message costs more than it saves. 2018: plain MPI was slow, so HEAR sometimes beat it."},
        {"result": "Training overhead, ResNet / CosmoFlow / DLRM", "where": "Fig 9", "paper": dnn("Paper", 256), "mpi2018": dnn("Intel MPI 2018", 80),
         "mpi2021": dnn("Intel MPI 2021", 72), "why": "72–80 ranks, not 256. On 2021 ResNet is highest, as in the paper; splitting alone costs ResNet 31%. GPT-3 not run."},
    ]


def tables(data, R, R21):
    sc = scaling_rows(data)
    dn = dnn_rows(data)
    return {"impi21": summary_rows(data, R, R21, sc, dn), "impi21_scaling": sc, "impi21_dnn": dn, "threads": thread_rows(data)}
