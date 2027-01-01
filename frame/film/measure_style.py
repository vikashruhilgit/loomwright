#!/usr/bin/env python3
"""Measure the look of the approved plates, or compare one image with a group.

  frame tool measure_style                      print the table for style-numbers.md
  frame tool measure_style IMAGE --group NAME   compare IMAGE with that group's range

It only reads images. A number in range does not mean the picture is right.
"""
import argparse
import json
import os
import sys

import cv2
import numpy as np

ROOT = os.environ.get("FRAME_PROJECT") or os.getcwd()      # the person's project. Frame's own files sit beside this one
GROUPS_FILE = os.path.join(ROOT, "previz", "style-groups.json")   # each story's own plates, by look
# Allowed drift around a group's own min and max. Working guesses, not tested limits.
SLACK = {"light": 5, "shadow": 4, "highlight": 8, "contrast": 8, "sat": 6, "warmth": 10, "brush": 1.5}
NAMES = list(SLACK)


def groups():
    try:
        with open(GROUPS_FILE) as f:
            g = json.load(f)
    except (OSError, ValueError) as e:
        sys.exit("Stopped: can't read %s (%s). It lists each look's approved plates: {\"night\": [\"loc_x.png\"]}" % (GROUPS_FILE, e))
    bad = [k for k, v in g.items() if not isinstance(v, list) or not v]
    gone = [f for v in g.values() if isinstance(v, list) for f in v if not os.path.isfile(os.path.join(ROOT, "assets", f))]
    if not g or bad or gone:
        sys.exit("Stopped: style-groups.json has %s" % ("no groups" if not g else "empty groups: " + ", ".join(bad) if bad else "plates that aren't in assets/: " + ", ".join(gone)))
    return g


GROUPS = {}


def measure(path):
    img = cv2.imread(path)
    if img is None:
        sys.exit("Can't read %s" % path)
    # One size for all, so brush texture is comparable between images.
    img = cv2.resize(img, (1280, round(img.shape[0] * 1280 / img.shape[1])), interpolation=cv2.INTER_AREA)
    b, g, r = [c.astype(np.float32) for c in cv2.split(img)]
    luma = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 2.55
    lo, hi = np.percentile(luma, [5, 95])
    sat = cv2.cvtColor(img, cv2.COLOR_BGR2HSV)[..., 1] / 2.55
    fine = luma - cv2.GaussianBlur(luma, (0, 0), 3)
    return {"light": float(luma.mean()), "shadow": float(lo), "highlight": float(hi), "contrast": float(hi - lo),
            "sat": float(sat.mean()), "warmth": float((r - b).mean()), "brush": float(fine.std())}


def palette(paths, k=5):
    px = np.concatenate([cv2.resize(cv2.imread(p), (160, 90), interpolation=cv2.INTER_AREA).reshape(-1, 3) for p in paths])
    lab = cv2.cvtColor(px[None], cv2.COLOR_BGR2LAB)[0].astype(np.float32)
    cv2.setRNGSeed(1)
    _, lbl, mid = cv2.kmeans(lab, k, None, (3, 60, 0.2), 4, cv2.KMEANS_PP_CENTERS)
    n = np.bincount(lbl.ravel(), minlength=k) / len(lbl)
    bgr = cv2.cvtColor(np.clip(mid, 0, 255).astype(np.uint8)[None], cv2.COLOR_LAB2BGR)[0]
    return " ".join("#%02x%02x%02x %d%%" % (*bgr[i][::-1], round(n[i] * 100)) for i in np.argsort(-n))


def files(group):
    return [os.path.join(ROOT, "assets", f) for f in GROUPS[group]]


def main():
    GROUPS.update(groups())
    ap = argparse.ArgumentParser()
    ap.add_argument("image", nargs="?")
    ap.add_argument("--group", choices=GROUPS)
    a = ap.parse_args()
    if a.image:
        if not a.group:
            ap.error("--group is needed with an image")
        ref, got, off = [measure(p) for p in files(a.group)], measure(a.image), 0
        for n in NAMES:
            lo, hi = min(m[n] for m in ref) - SLACK[n], max(m[n] for m in ref) + SLACK[n]
            ok = lo <= got[n] <= hi
            off += not ok
            print("%-9s %6.1f  range %6.1f to %6.1f  %s" % (n, got[n], lo, hi, "ok" if ok else "OUT"))
        return 1 if off else 0
    print("| Group | Plate | " + " | ".join(NAMES) + " |\n|---|---|" + "---|" * len(NAMES))
    for g in GROUPS:
        for p in files(g):
            m = measure(p)
            print("| %s | `%s` | " % (g, os.path.basename(p)) + " | ".join("%.1f" % m[n] for n in NAMES) + " |")
    print("\n| Group | Main colours, share of picture |\n|---|---|")
    for g in GROUPS:
        print("| %s | %s |" % (g, palette(files(g))))
    return 0


if __name__ == "__main__":
    sys.exit(main())
