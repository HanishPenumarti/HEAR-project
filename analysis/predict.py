"""Predict-then-check: can the paper-vs-ours differences be computed from hardware parameters?

Usage: python predict.py <data_dir> <checks_log_or_-> <out_json>
  <data_dir>/results.json   from summarize.py (paper and ours)
  <checks_log>              results/checks/checks_*.log (compiler speeds + contention), or "-"
Writes rows {experiment, setting, model, predicted, measured, error_pct, kind} where kind is
"prediction" (written down before the measurement existed) or "model check" (independent
inputs, measurement already existed). The one fitted constant, r = paper core speed / ours,
comes from Fig 5's OpenSSL SHA1 variants (compute-bound, same library code on both machines).
"""
import json
import re
import sys
from pathlib import Path

import numpy as np

DATA, LOG, OUT = Path(sys.argv[1]), sys.argv[2], Path(sys.argv[3])
R = json.loads((DATA / "results.json").read_text(encoding="utf-8"))
MiB16 = 16 * 2**20
rows = []


def add(exp, setting, model, pred, meas, kind, unit="%"):
    err = None if pred is None or meas is None else ((pred - meas) if unit == "%" else ((pred - meas) / abs(meas) * 100 if meas else None))
    rows.append({"experiment": exp, "setting": setting, "model": model, "unit": unit,
                 "predicted": None if pred is None else round(pred, 3),
                 "measured": None if meas is None else round(meas, 3),
                 "error": None if err is None else round(err, 1), "error_unit": "points" if unit == "%" else "%", "kind": kind})


# ---- calibration: r from compute-bound SHA1 variants (Fig 5 means) ------------------------
f5 = {(s, d["dtype"], d["func"], d["mode"]): d["mean"] for s in ("paper", "ours") for d in R["fig5"][s]}
ratios = [f5[("paper", "int", f, m)] / f5[("ours", "int", f, m)]
          for f in ("naive", "sha1sse2", "sha1avx2") for m in ("encryption", "decryption")
          if ("paper", "int", f, m) in f5 and ("ours", "int", f, m) in f5]
r = float(np.mean(ratios))
CAL = {"r_paper_over_ours": round(r, 3), "ratios": [round(x, 3) for x in ratios],
       "implied_paper_clock_GHz": round(2.2 * r, 2)}

# ---- Fig 4: critical-path overhead, paper cycles scaled by r --------------------------------
# paper TSC ticks at 2.1 GHz; ours at 2.2 GHz = our core clock (Turbo off).
f4 = R["fig4"]
for mode, label in (("optimized", "AES-NI PRF"), ("naive", "SHA1 PRF")):
    p, o = f4["paper"][mode], f4["ours"][mode]
    work = sum(p[s] for s in ("malloc", "encrypt", "decrypt", "free"))   # paper TSC cycles
    ours_cycles = work * r * 2.2 / 2.1                                   # same work, our TSC
    add("Fig 4 latency overhead", label, "paper's crypto cycles × r ÷ our comm cycles",
        ours_cycles / o["comm"] * 100, o["overhead_pct"], "model check")

# ---- Fig 8: small-message overhead = HEAR's per-call time / native latency ----------------
# Per-call time taken from the paper's own 2-rank point (it includes the interposition layer's
# bookkeeping, which the critical-path timers of Fig 4 do not), scaled to our cores by r.
p8 = {row["nranks"]: row for row in R["fig7_8"]["paper"]["int"]}
t_call_paper_us = p8[2]["lat16_overhead_pct"] / 100 * p8[2]["lat16_native_us"]
CAL["hear_per_call_us_paper"] = round(t_call_paper_us, 4)
for src, t_call in (("paper", t_call_paper_us), ("ours", t_call_paper_us * r)):
    for row in R["fig7_8"][src]["int"]:
        if row.get("lat16_native_us") and (src == "ours" or row["nranks"] in (4, 8)):
            add("Fig 8 latency overhead", f"{src}, {row['nranks']} ranks",
                "paper's per-call HEAR time (× r for ours) ÷ native 16 B latency",
                t_call / row["lat16_native_us"] * 100, row["lat16_overhead_pct"], "model check")

# ---- Fig 5: clang build should equal paper's clang-13 speed ÷ r (written before measuring) --
comp = {(c["build"], c["dtype"], c["func"]): c for c in R.get("compilers", [])}
for dt, fn in (("int", "aesni_unroll"), ("float", "aesni_unroll"), ("int", "aesni")):
    p = comp.get(("paper", dt, fn))
    if not p:
        continue
    for mode in ("encryption", "decryption"):
        meas = comp.get(("build_clang", dt, fn), {}).get(mode)
        add("Fig 5 single-core speed", f"clang, {dt} {fn}, {mode}, 8 MiB",
            "paper's clang-13 speed ÷ r", p[mode] / r, meas, "prediction", unit="GB/s")

# ---- contention measurements (job A) --------------------------------------------------------
cont = {}
if LOG != "-" and Path(LOG).exists():
    for m in re.finditer(r"contention (\S+) (\S+) (\S+) k=(\d+) enc_per_core=([\d.e+-]+) dec_per_core=([\d.e+-]+)",
                         Path(LOG).read_text(errors="replace")):
        cont[(m.group(1), m.group(2), m.group(3), int(m.group(4)))] = (float(m.group(5)), float(m.group(6)))

# ---- Fig 6/7 synchronous HEAR: T = T_native + 16 MiB/enc(k) + 16 MiB/dec(k) ------------------
# ---- and pipelined HEAR with no overlap: T = T_chunked(block) + 16 MiB/enc(k) + 16 MiB/dec(k)
for row in R["fig7_8"]["ours"]["int"]:
    k = row["ppn"]
    if ("build", "int", "aesni", k) not in cont or not row.get("native_node_tput"):
        continue
    enc, dec = cont[("build", "int", "aesni", k)]
    crypto_s = MiB16 / 1e9 / enc + MiB16 / 1e9 / dec
    t_nat = MiB16 / 1e9 / (row["native_node_tput"] / k)
    if row.get("sync_node_tput"):
        add("Fig 6/7 synchronous HEAR", f"{row['nranks']} ranks ({k}/node)",
            "T_native + 16 MiB ÷ contended enc/dec speed", t_nat / (t_nat + crypto_s) * 100,
            row["pct_sync"], "model check")
    for blk, t_ch in (row.get("chunked_by_block") or {}).items():
        t_chunk = MiB16 / 1e9 / (t_ch / k)
        meas = (row.get("hear_vs_chunked_same_block") or {}).get(blk)
        add("Fig 6/7 pipelined HEAR vs chunked MPI", f"{row['nranks']} ranks, {int(blk) // 1024} KiB blocks",
            "no overlap: T_chunked + 16 MiB ÷ contended enc/dec speed", t_chunk / (t_chunk + crypto_s) * 100,
            meas, "model check")

# ---- Fig 9 with clang: fit overhead = a + b·c on the two GCC builds, predict clang -----------
# c = seconds per GB to encrypt + decrypt floats with 20 cores busy (contended, k=20).
cc = {b: (1 / cont[(b, "float", "aesni_unroll", 20)][0] + 1 / cont[(b, "float", "aesni_unroll", 20)][1])
      for b in ("build", "build_gcc9", "build_clang") if (b, "float", "aesni_unroll", 20) in cont}
dnn = {(d["model"], d["nranks"], d["build"]): d["ratio_pct"] for d in R["fig9"]["ours"]}
FIT = {}
for model in ("resnet", "cosmoflow", "dlrm"):
    y48, y9 = dnn.get((model, 80, "gcc48")), dnn.get((model, 80, "gcc9"))
    if y48 is None or y9 is None or "build" not in cc or "build_gcc9" not in cc or "build_clang" not in cc:
        continue
    b = (y48 - y9) / (cc["build"] - cc["build_gcc9"])
    a = y9 - b * cc["build_gcc9"]
    FIT[model] = {"a": round(a, 2), "b": round(b, 3)}
    add("Fig 9 training overhead", f"{model}, 80 ranks, clang build",
        "line through the GCC 4.8.5 and GCC 9.3 runs vs contended float crypto cost",
        a + b * cc["build_clang"], dnn.get((model, 80, "clang")), "prediction")

OUT.write_text(json.dumps({"calibration": CAL, "dnn_fit": FIT,
                           "crypto_cost_s_per_GB": {k: round(v, 3) for k, v in cc.items()},
                           "rows": rows}, indent=1, ensure_ascii=False), encoding="utf-8")
print(json.dumps(CAL))
for x in rows:
    print(f"{x['kind']:12s} | {x['experiment']:38s} | {x['setting']:42s} | pred {x['predicted']} | meas {x['measured']} | err {x['error']} {x['error_unit']}")
