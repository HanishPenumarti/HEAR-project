"""Independent re-implementation of the §5.3.1 security experiment (numpy, IEEE float32).

The authors' tests/security/security.cpp, for every plaintext mantissa j (2^23) and every
noise mantissa n (2^21), encrypts x = 1.j * 2^(8-127) with HFloat::encrypt and counts how
many noises land on each 21-bit ciphertext mantissa ("key"); the reported likelihood is the
per-key maximum count over all j, divided by 2^23. HFloat::encrypt reduces to:
    noise = float32 with exponent field 127 and mantissa field (n << SHIFT), SHIFT = 2
    key   = (bits(float32(noise * x)) & 0x7FFFFF) >> SHIFT
Usage:
  python security_check.py slice <start> <end> <csv> [out.json]   # compare with the C++ slice output
  python security_check.py sample [shift]               # per-plaintext max counts over a spread of j
"""
import sys

import numpy as np

N = 1 << 21


def keys_for(j, shift=2):
    n = np.arange(N, dtype=np.uint32)
    noise = ((np.uint32(127) << np.uint32(23)) | (n << np.uint32(shift))).view(np.float32)
    x = np.array([(8 << 23) | j], dtype=np.uint32).view(np.float32)[0]
    prod = (noise * x).astype(np.float32)               # IEEE round-to-nearest-even
    return (prod.view(np.uint32) & np.uint32(0x7FFFFF)) >> np.uint32(shift)


def counts_for(j, shift=2):
    k = keys_for(j, shift)
    return np.bincount(k, minlength=(0x7FFFFF >> shift) + 1)


def slice_check(start, end, csv, out=None):
    best = np.zeros(N, dtype=np.int64)
    best_j = np.zeros(N, dtype=np.int64)
    for j in range(start, end):
        c = counts_for(j)[:N]
        better = c > best                                 # strictly greater, like the C++ code
        best[better] = c[better]
        best_j[better] = j
    ref = np.loadtxt(csv, delimiter=",", skiprows=1, dtype=np.int64)   # Index(j), Key, Value(max)
    same_max = np.array_equal(ref[:, 2], best[ref[:, 1]])
    same_j = np.array_equal(ref[:, 0], best_j[ref[:, 1]])
    hist = {int(v): int((best == v).sum()) for v in np.unique(best)}
    print(f"slice [{start},{end}): numpy max-count histogram {hist}; "
          f"identical to C++ max counts: {same_max}; identical argmax j: {same_j}")
    if out:
        import json
        top = max(hist)
        row = {"check": f"Authors' code, plaintexts {start}-{end - 1}", "build": "numpy (independent)",
               "fingerprint": "same as C++" if same_max and same_j else "differs from C++",
               "max_count": top, "keys_at_max": hist[top]}
        open(out, "w", encoding="utf-8").write(json.dumps([row], indent=1))


def sample(shift=2):
    rng = np.random.default_rng(42)
    js = np.unique(np.concatenate([np.arange(0, 8), np.arange((1 << 23) - 8, 1 << 23),
                                   rng.integers(0, 1 << 23, 192)]))
    per_j = []
    best = None
    for j in js:
        c = counts_for(int(j), shift)
        per_j.append(int(c.max()))
        best = c if best is None else np.maximum(best, c)
    vals, cnt = np.unique(per_j, return_counts=True)
    print(f"shift={shift}: {len(js)} plaintexts; per-plaintext max count: "
          f"{dict(zip(vals.tolist(), cnt.tolist()))}; per-key max over these plaintexts: "
          f"min {best.min()}, max {best.max()}, mean {best.mean():.3f} "
          f"-> likelihoods {best.max() / 2**23:.3g} / {best.mean() / 2**23:.3g}")


if __name__ == "__main__":
    if sys.argv[1] == "slice":
        slice_check(int(sys.argv[2]), int(sys.argv[3]), sys.argv[4], sys.argv[5] if len(sys.argv) > 5 else None)
    else:
        sample(int(sys.argv[2]) if len(sys.argv) > 2 else 2)
