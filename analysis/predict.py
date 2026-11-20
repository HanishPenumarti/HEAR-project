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

# ---- Turbo: job A ran on compute00, whose Turbo Boost is on (our other nodes: off) ----------
# Same binaries on both kinds of node give our own Turbo-on ÷ Turbo-off speed ratio, from the
# compute-bound routines (the compiler-vectorized ones; the hand-tuned one also waits on memory).
comp = {(c["build"], c["dtype"], c["func"], c.get("turbo", "off")): c for c in R.get("compilers", [])}
tf = [comp[(b, dt, "aesni_unroll", "on")][m] / comp[(b, dt, "aesni_unroll", "off")][m]
      for b in ("build", "build_gcc9", "build_icc") for dt in ("int", "float") for m in ("encryption", "decryption")
      if (b, dt, "aesni_unroll", "on") in comp and (b, dt, "aesni_unroll", "off") in comp]
TF = float(np.mean(tf)) if tf else None
if TF:
    CAL["turbo_factor"] = round(TF, 3)
    CAL["turbo_ratios"] = [round(x, 3) for x in tf]
    add("Calibration", "r (paper ÷ ours, SHA1) vs our Turbo-on ÷ Turbo-off speed",
        "r is the clock difference: Turbo Boost (3.1 GHz) against our fixed 2.2 GHz",
        r, TF, "model check", unit="×")

# ---- Fig 5: clang build should equal paper's clang-13 speed ÷ r (written before measuring) --
# Written for our Turbo-off nodes. The clang build ran on the Turbo node, so the prediction is
# multiplied by the Turbo factor measured there on the other builds (≈ r, so ≈ the paper's speed).
for dt, fn in (("int", "aesni_unroll"), ("float", "aesni_unroll"), ("int", "aesni")):
    p = comp.get(("paper", dt, fn, "paper")) or comp.get(("paper", dt, fn, "off"))
    if not p:
        continue
    for mode in ("encryption", "decryption"):
        on = comp.get(("build_clang", dt, fn, "on"), {}).get(mode)
        off = comp.get(("build_clang", dt, fn, "off"), {}).get(mode)
        if off is not None or on is None or not TF:
            add("Fig 5 single-core speed", f"clang 9, {dt} {fn}, {mode}, 8 MiB",
                "paper's clang-13 speed ÷ r", p[mode] / r, off, "prediction", unit="GB/s")
        else:
            add("Fig 5 single-core speed", f"clang 9, {dt} {fn}, {mode}, 8 MiB, Turbo node",
                "paper's clang-13 speed ÷ r × Turbo factor", p[mode] / r * TF, on, "prediction", unit="GB/s")

# ---- contention measurements (job A) --------------------------------------------------------
cont = {}
if LOG != "-" and Path(LOG).exists():
    for m in re.finditer(r"contention (\S+) (\S+) (\S+) k=(\d+) enc_per_core=([\d.e+-]+) dec_per_core=([\d.e+-]+)",
                         Path(LOG).read_text(errors="replace")):
        cont[(m.group(1), m.group(2), m.group(3), int(m.group(4)))] = (float(m.group(5)), float(m.group(6)))

# ---- Fig 6/7 synchronous HEAR: T = T_native + 16 MiB/enc(k) + 16 MiB/dec(k) ------------------
# ---- and pipelined HEAR with no overlap: T = T_chunked(block) + 16 MiB/enc(k) + 16 MiB/dec(k)
# The contention run was on the Turbo node; the scaling runs on Turbo-off nodes. Only full nodes
# (k = 20) are used: there the integer routine is limited by memory bandwidth (per-core speed
# falls 4-6x from k = 1 to k = 20), which the core clock does not change.
for row in R["fig7_8"]["ours"]["int"]:
    k = row["ppn"]
    if k != 20 or ("build", "int", "aesni", k) not in cont or not row.get("native_node_tput"):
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
# Runs: "P2-P3" (the original Fig 9 jobs) and "B" (job B: native + all builds in one job).
dnn = {(d["model"], d["nranks"], d["build"], d.get("run")): d for d in R["fig9"]["ours"]}
ratio = lambda m, n, b, run: (dnn.get((m, n, b, run)) or {}).get("ratio_pct")
base = lambda m, n, run: next((d["baseline_s"] for k, d in dnn.items() if k[0] == m and k[1] == n and k[3] == run), None)
LBL9 = {"gcc48": "GCC 4.8.5", "gcc9": "GCC 9.3", "clang": "clang 9"}
# Rank counts job B ran at (20 = one node, job 31125; 80 = four nodes, job 31227). The 80-rank
# clang predictions below were written before the 4-node job B ran; the 40-rank ones only count
# if job B ever runs at 40 ranks.
NBS = sorted({d["nranks"] for d in R["fig9"]["ours"] if d.get("run") == "B"})
FIT = {}
for model in ("resnet", "cosmoflow", "dlrm"):
    y48, y9 = ratio(model, 80, "gcc48", "P2-P3"), ratio(model, 80, "gcc9", "P2-P3")
    if y48 is None or y9 is None or "build" not in cc or "build_gcc9" not in cc or "build_clang" not in cc:
        continue
    b = (y48 - y9) / (cc["build"] - cc["build_gcc9"])
    a = y9 - b * cc["build_gcc9"]
    # HEAR adds G·c seconds per iteration, G = GB encrypted per rank per iteration (the gradient
    # size, the same at any rank count) and c = contended crypto cost. So b = 100·G / T_native.
    G = b / 100 * base(model, 80, "P2-P3")
    FIT[model] = {"a": round(a, 2), "b": round(b, 3), "G_GB_per_iteration": round(G, 4),
                  "clang_80_ranks_pct": round(a + b * cc["build_clang"], 1)}
    if True:   # pending until the 4-node job B has run
        add("Fig 9 training overhead", f"{model}, 80 ranks, clang 9 build",
            "line through the GCC 4.8.5 and GCC 9.3 runs vs contended float crypto cost",
            a + b * cc["build_clang"], ratio(model, 80, "clang", "B"), "prediction")
    # 40 ranks: same G, 40-rank native time and GCC 9.3 overhead from P2-P3
    y9_40, t40 = ratio(model, 40, "gcc9", "P2-P3"), base(model, 40, "P2-P3")
    if y9_40 is None or t40 is None or 40 not in NBS:
        continue
    for bname, key in (("clang", "build_clang"), ("gcc48", "build")):
        add("Fig 9 training overhead", f"{model}, 40 ranks, {'clang 9' if bname == 'clang' else 'GCC 4.8.5'} build",
            "GCC 9.3 at 40 ranks + G·(c_build − c_gcc9) ÷ T_native(40), G from the 80-rank fit",
            y9_40 + 100 * G * (cc[key] - cc["build_gcc9"]) / t40, ratio(model, 40, bname, "B"), "prediction")

# A-priori alternative: HEAR adds only encryption time. G = floats each rank passes to
# MPI_Allreduce per iteration, read off the proxy sources (HEAR intercepts only Allreduce).
G_SRC = {"resnet": 60192808 * 4 / 1e9,                    # 10 aggregated gradient buckets
         "cosmoflow": (1050740 + 3539456 + 884992 + 221312 + 55360 + 3488) * 4 / 1e9,
         "dlrm": (728068 + 49536) * 4 / 1e9}               # top + bottom MLP
CAL["gradient_GB_per_iteration"] = {m: round(g, 5) for m, g in G_SRC.items()}
for model, G0 in G_SRC.items():
    if model in FIT:
        FIT[model]["G_over_gradient"] = round(FIT[model]["G_GB_per_iteration"] / G0, 1)
    for n, run in ((80, "P2-P3"), (40, "P2-P3")):
        t = base(model, n, run)
        for bname, key in (("gcc48", "build"), ("gcc9", "build_gcc9")):
            if t and key in cc and ratio(model, n, bname, run) is not None:
                add("Fig 9 training overhead", f"{model}, {n} ranks, {LBL9[bname]} build (encryption only)",
                    "100% + gradient bytes × contended float crypto cost ÷ T_native",
                    100 + 100 * G0 * cc[key] / t, ratio(model, n, bname, run), "model check")
    # job B: every build against job B's own native time (rule fixed before job B ran)
    for nB in NBS:
        t = base(model, nB, "B")
        for bname, key in (("gcc48", "build"), ("gcc9", "build_gcc9"), ("clang", "build_clang")):
            if t and key in cc:
                add("Fig 9 training overhead", f"{model}, {nB} ranks, {LBL9[bname]} build (encryption only)",
                    "100% + gradient bytes × contended float crypto cost ÷ T_native (same job)",
                    100 + 100 * G0 * cc[key] / t, ratio(model, nB, bname, "B"), "prediction")

# Same rule inside job B (same nodes, same Turbo state as job A's crypto costs): the line through
# job B's own GCC 4.8.5 and GCC 9.3 runs predicts its clang run. Rule fixed before job B ran.
for nB in NBS:
    for model in ("resnet", "cosmoflow", "dlrm"):
        y48, y9 = ratio(model, nB, "gcc48", "B"), ratio(model, nB, "gcc9", "B")
        if y48 is None or y9 is None or len(cc) < 3:
            continue
        b = (y48 - y9) / (cc["build"] - cc["build_gcc9"])
        add("Fig 9 training overhead", f"{model}, {nB} ranks, clang 9 build (same-job fit)",
            "line through job B's GCC 4.8.5 and GCC 9.3 runs vs contended float crypto cost",
            y9 + b * (cc["build_clang"] - cc["build_gcc9"]), ratio(model, nB, "clang", "B"), "prediction")

# Proportional amplification, written before the 4-node job B ran (2026-11-20). At 80 ranks HEAR's
# extra time per iteration with the GCC builds was k times the encryption-only estimate (k = 6-19),
# and on one node k = 1.2-1.5. If the extra time stays proportional to encryption time, clang's
# overhead is 100% + k × its encryption-only overhead, with k the mean over the two GCC builds:
#   (a) k from the earlier 80-rank runs (P2-P3): a number fixed now;
#   (b) k from job B's own GCC runs at the same rank count: a rule fixed now.
AMP = {}
for model, G0 in G_SRC.items():
    if "build_clang" not in cc:
        continue
    for nb, run, tag in [(80, "P2-P3", "k from the earlier 80-rank runs")] + [(n, "B", "k from the same job") for n in NBS]:
        t = base(model, nb, run)
        ks = [(ratio(model, nb, bname, run) - 100) / (100 * G0 * cc[key] / t)
              for bname, key in (("gcc48", "build"), ("gcc9", "build_gcc9"))
              if t and key in cc and ratio(model, nb, bname, run) is not None]
        if len(ks) < 2:
            continue
        k = float(np.mean(ks))
        AMP[f"{model}/{nb}/{run}"] = [round(x, 2) for x in ks]
        # (a) uses the earlier runs' native time, so its number is fixed before job B runs
        add("Fig 9 training overhead", f"{model}, {nb} ranks, clang 9 build (proportional, {tag})",
            "100% + k × clang's encryption-only overhead, k = GCC builds' extra time ÷ their encryption-only estimate",
            100 + k * 100 * G0 * cc["build_clang"] / t, ratio(model, nb, "clang", "B"),
            "prediction" if nb == 80 else "model check")   # the 20-rank run predates this model
CAL["amplification_k"] = AMP

# ---- job B (same nodes as job A's contention run): Fig 6 synchronous and pipelined HEAR ------
# T_sync = T_native + 16 MiB ÷ enc(k=20) + 16 MiB ÷ dec(k=20); T_pipe = T_chunked + the same.
# The crypto term is fixed by job A before job B runs; native and chunked times come from job B.
FUNC = {"float": "aesni_unroll", "int": "aesni"}
LABEL = {"build": "GCC 4.8.5", "build_gcc9": "GCC 9.3", "build_clang": "clang 9"}
CRYPTO16 = {f"{b}/{dt}": round(MiB16 / 1e9 / cont[(b, dt, FUNC[dt], 20)][0] + MiB16 / 1e9 / cont[(b, dt, FUNC[dt], 20)][1], 5)
            for b in LABEL for dt in FUNC if (b, dt, FUNC[dt], 20) in cont}
fb = R.get("float_b", [])
for row in fb:
    key = f"{row['build']}/{row['dtype']}"
    if row["variant"] not in ("sync", "pipe") or key not in CRYPTO16:
        continue
    t_nat = row["native_lat_us"] * 1e-6
    if row["variant"] == "sync":
        t_pred, model = t_nat + CRYPTO16[key], "T_native + 16 MiB ÷ contended enc/dec speed (job A)"
    else:
        ch = next((r for r in fb if r["dtype"] == row["dtype"] and r["nranks"] == row["nranks"] and r["variant"] == "chunked"), None)
        if not ch:
            continue
        t_pred, model = ch["avg_lat_us"] * 1e-6 + CRYPTO16[key], "no overlap: T_chunked + 16 MiB ÷ contended enc/dec speed (job A)"
    add(f"Fig 6 {'synchronous' if row['variant'] == 'sync' else 'pipelined (1 MiB)'} HEAR, job B nodes",
        f"{row['dtype']}, {LABEL[row['build']]}, {row['nranks']} ranks", model,
        t_nat / t_pred * 100, row["pct_of_native"], "prediction")

OUT.write_text(json.dumps({"calibration": CAL, "dnn_fit": FIT,
                           "crypto_cost_s_per_GB": {k: round(v, 3) for k, v in cc.items()},
                           "crypto_s_per_16MiB_k20": CRYPTO16,
                           "rows": rows}, indent=1, ensure_ascii=False), encoding="utf-8")
print(json.dumps(CAL))
for x in rows:
    print(f"{x['kind']:12s} | {x['experiment']:38s} | {x['setting']:42s} | pred {x['predicted']} | meas {x['measured']} | err {x['error']} {x['error_unit']}")
