"""Temporary diagnosis 4: from the filmstrips of the failed CI walks, work out how far the page moved between the
step screenshots, and (from the run's video) where the page was over time. Runs on GitHub; prints numbers only."""
import glob
import sys

import imageio.v3 as iio
import numpy as np


def gray(a):
    a = np.asarray(a, dtype=np.float32)
    g = a[..., :3].mean(axis=2) if a.ndim == 3 else a
    return g[:, : int(g.shape[1] * 0.98)]  # leave the scrollbar out


def shift(a, b, lo, hi):
    """How many px the page moved down from picture a to picture b: the best match of the rows the two share."""
    h = a.shape[0]
    best, err = 0, 1e18
    for s in range(max(lo, -(h - 60)), min(hi, h - 60) + 1):
        d = a[s:] - b[: h - s] if s >= 0 else a[: h + s] - b[-s:]
        e = float(np.abs(d).mean())
        if e < err:
            best, err = s, e
    return best, err


folder = sys.argv[1]
shots = sorted(p for p in glob.glob(f"{folder}/**/*cancel-bible-chat*desktop-webkit-*.png", recursive=True))
print("shots:", len(shots))
for a, b in zip(shots, shots[1:]):
    s, e = shift(gray(iio.imread(a)), gray(iio.imread(b)), -860, 860)
    name = lambda p: p.rsplit("-", 1)[1][:-4]
    print(f"  {name(a)} -> {name(b)}: moved {s} px (match error {e:.1f})")

videos = glob.glob(f"{folder}/**/*cancel-bible-chat*desktop-webkit.webm", recursive=True)
print("videos:", len(videos))
for v in videos:
    pos, prev, last_printed, still = 0, None, None, 0
    for i, frame in enumerate(iio.imiter(v, plugin="pyav")):
        g = gray(frame)[::1, ::4]
        if prev is not None:
            if np.abs(g - prev).mean() < 0.05:
                s = 0
            else:
                s, e = shift(prev, g, -250, 250)
                if e > 12:
                    s = 0  # a different picture, not a scroll
            pos += s
            if s:
                if still >= 8:
                    print(f"    t={i / 25:.2f}s moved again after {still / 25:.2f}s still, from {pos - s}")
                still = 0
                print(f"    t={i / 25:.2f}s pos={pos}")
            else:
                still += 1
        prev = g
