#!/usr/bin/env python3
"""Measures a finished clip in numbers, so nobody has to judge movement frame by frame. Works for any story.

  frame tool clip_check CLIP [limits]

Limits (each one you give is checked, and a miss exits 1):
  --seconds 6            length, within 0.2 s
  --cuts 0               number of cuts
  --zoom 0:5             camera zoom from start to end, in % (minus is out)
  --pan 3                most the camera may slide, % of picture width
  --still cup=X,Y,W,H    a thing that must stay put (box in the first frame's pixels)
  --moves arm=X,Y,W,H:20 a thing that may move, up to 20% of picture height
  --drift 1              how far a --still thing may stray, % of picture height (default 1)
  --sheet OUT.png        also save six frames as one picture, for one look by eye

It sees flat pictures. It can't tell a zoom from a camera walking forward, or say whether a hand looks right.
In a strong push, near things grow faster than far ones: name them with --moves to read each one's own growth.
Anything it can't follow is reported as UNSURE, which counts as a miss, never as a pass.
"""
import argparse
import sys

import cv2
import numpy as np

WIDTH = 640          # measured at this width; every result is a percentage, so size doesn't matter
LK = dict(winSize=(21, 21), maxLevel=4, criteria=(3, 30, 0.01))


def read(path):
    """Every frame, small. Returns frames, fps and the clip's own size."""
    cap = cv2.VideoCapture(path)
    fps, frames, size = cap.get(cv2.CAP_PROP_FPS), [], None
    while True:
        ok, f = cap.read()
        if not ok:
            break
        size = size or (f.shape[1], f.shape[0])
        frames.append(cv2.resize(f, (WIDTH, round(WIDTH * f.shape[0] / f.shape[1])), interpolation=cv2.INTER_AREA))
    cap.release()
    if len(frames) < 2 or not fps:
        sys.exit("can't read %s as a clip" % path)
    return frames, fps, size


def find_cuts(frames):
    """Frames where the picture changes far more than it does just before and after."""
    small = [cv2.resize(f, (64, 36), interpolation=cv2.INTER_AREA).astype(np.float32) for f in frames]
    d = np.array([np.abs(a - b).mean() for a, b in zip(small, small[1:])])
    cuts = []
    for i, v in enumerate(d):
        near = np.r_[d[max(0, i - 6):i], d[i + 1:i + 7]]
        if v > 8 and v > 5 * (np.median(near) if len(near) else 0) + 2:
            cuts.append(i + 1)
    return cuts


def follow(a, b, pts):
    """Track points a to b, keeping only those that also track back to where they started."""
    if pts is None or len(pts) == 0:
        return np.zeros((0, 1, 2), np.float32), np.zeros(0, bool)
    q, s1, _ = cv2.calcOpticalFlowPyrLK(a, b, pts, None, **LK)
    r, s2, _ = cv2.calcOpticalFlowPyrLK(b, a, q, None, **LK)
    good = (s1.ravel() == 1) & (s2.ravel() == 1) & (np.abs(pts - r).reshape(-1, 2).max(1) < 0.7)
    return q, good


def spread_points(g):
    """Trackable points from every part of the picture, so one busy area can't outvote the rest."""
    h, w = g.shape
    out = []
    for r in range(6):
        for c in range(8):
            y, x = r * h // 6, c * w // 8
            p = cv2.goodFeaturesToTrack(g[y:(r + 1) * h // 6, x:(c + 1) * w // 8], 12, 0.01, 5)
            if p is not None:
                out.append(p + np.float32([x, y]))
    return np.concatenate(out) if out else None


def camera_path(gray):
    """The camera's move from frame 0 to each frame, as 3x3 matrices, and how sure each step is."""
    path, sure = [np.eye(3)], []
    for a, b in zip(gray, gray[1:]):
        p = spread_points(a)
        q, good = follow(a, b, p)
        M, share = None, 0.0
        if good.sum() >= 12:
            M, inl = cv2.estimateAffinePartial2D(p[good], q[good], method=cv2.RANSAC, ransacReprojThreshold=0.6,
                                                 maxIters=4000, confidence=0.999)
            share = float(inl.mean()) if M is not None else 0.0
        path.append((np.vstack([M, [0, 0, 1]]) if M is not None else np.eye(3)) @ path[-1])
        sure.append(share)
    return path, np.array(sure)


def apply(M, pts):
    return cv2.perspectiveTransform(pts.astype(np.float64).reshape(-1, 1, 2), M).reshape(-1, 2)


def item_move(gray, path, box):
    """How far a boxed thing strays from where the camera alone would put it, and how much it grew. None if lost.

    Fresh points are picked on it every frame, because old ones fade as it grows and the few left can lie."""
    x, y, w, h = box
    H, W = gray[0].shape
    mid = np.array([[x + w / 2, y + h / 2]])
    own, most, off = np.eye(3), 0.0, 0.0
    for i in range(1, len(gray)):
        c, s = apply(own, mid)[0], np.hypot(own[0, 0], own[1, 0])
        rx, ry = w * s / 2, h * s / 2
        x0, y0 = max(0, int(c[0] - rx)), max(0, int(c[1] - ry))
        x1, y1 = min(W, int(c[0] + rx) + 1), min(H, int(c[1] + ry) + 1)
        if x1 - x0 < 8 or y1 - y0 < 8:
            return None
        m = np.zeros((y1 - y0, x1 - x0), np.uint8)                # an oval, so the box's corners don't count
        cv2.ellipse(m, (int(c[0]) - x0, int(c[1]) - y0), (max(1, int(rx)), max(1, int(ry))), 0, 0, 360, 255, -1)
        p = cv2.goodFeaturesToTrack(gray[i - 1][y0:y1, x0:x1], 80, 0.01, 3, mask=m)
        if p is None or len(p) < 6:
            return None
        p = p + np.float32([x0, y0])
        q, good = follow(gray[i - 1], gray[i], p)
        if good.sum() < 6:
            return None
        M, inl = cv2.estimateAffinePartial2D(p[good], q[good], method=cv2.RANSAC, ransacReprojThreshold=0.6)
        if M is None or inl.sum() < 5 or inl.mean() < 0.5:
            return None
        own = np.vstack([M, [0, 0, 1]]) @ own
        off = float(np.hypot(*(apply(own, mid) - apply(path[i], mid))[0]))
        most = max(most, off)
    k = 100.0 / H
    return most * k, off * k, (float(np.hypot(own[0, 0], own[1, 0])) - 1) * 100


def busy(gray, path, fps):
    """Movement left after the camera's own is taken out: share of picture moving, and where."""
    h, w = gray[0].shape
    step = max(1, round(fps / 4))
    dis = cv2.DISOpticalFlow_create(cv2.DISOPTICAL_FLOW_PRESET_MEDIUM)
    total, n = np.zeros((h, w), np.float32), 0
    for i in range(0, len(gray) - step, step):
        rel = path[i + step] @ np.linalg.inv(path[i])
        back = cv2.warpAffine(gray[i + step], rel[:2], (w, h), flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP,
                              borderMode=cv2.BORDER_REPLICATE)
        fl = dis.calc(gray[i], back, None)
        total += np.hypot(fl[..., 0], fl[..., 1])
        n += 1
    speed = total / max(n, 1) * (fps / step) * 100 / h          # % of picture height per second
    share = float((speed > 2).mean() * 100)
    cells = [(float(speed[r * h // 3:(r + 1) * h // 3, c * w // 3:(c + 1) * w // 3].mean()), r, c)
             for r in range(3) for c in range(3)]
    v, r, c = max(cells)
    return share, v, "%s %s" % (("top", "middle", "bottom")[r], ("left", "centre", "right")[c])


def measure(path, boxes=()):
    frames, fps, size = read(path)
    cuts = find_cuts(frames)
    out = {"size": size, "fps": fps, "seconds": len(frames) / fps, "cuts": [c / fps for c in cuts], "frames": frames}
    end = cuts[0] if cuts else len(frames)                       # movement is measured up to the first cut
    gray = [cv2.cvtColor(f, cv2.COLOR_BGR2GRAY) for f in frames[:end]]
    out["measured"] = end / fps
    if len(gray) < 2:
        out.update(zoom=0.0, pan=0.0, turn=0.0, sure=0.0, busy=(0.0, 0.0, "-"), items={n: None for n, _ in boxes})
        return out
    cam, sure = camera_path(gray)
    h, w = gray[0].shape
    mid = np.array([[w / 2, h / 2]])
    slide = [float(np.hypot(*(apply(M, mid) - mid)[0])) * 100 / w for M in cam]
    M = cam[-1]
    k = WIDTH / size[0]
    out.update(zoom=(float(np.hypot(M[0, 0], M[1, 0])) - 1) * 100, pan=max(slide),
               turn=float(np.degrees(np.arctan2(M[1, 0], M[0, 0]))), sure=float(np.percentile(sure, 10)),
               busy=busy(gray, cam, fps), items={n: item_move(gray, cam, [v * k for v in b]) for n, b in boxes})
    return out


def sheet(frames, fps, out):
    pick = np.linspace(0, len(frames) - 1, 6).astype(int)
    tiles = []
    for i in pick:
        t = frames[i].copy()
        cv2.putText(t, "%.1f s" % (i / fps), (8, 24), 0, .7, (0, 0, 0), 4)
        cv2.putText(t, "%.1f s" % (i / fps), (8, 24), 0, .7, (255, 255, 255), 1)
        tiles.append(t)
    cv2.imwrite(out, np.vstack([np.hstack(tiles[:3]), np.hstack(tiles[3:])]))


def box(text, limited):
    try:
        name, rest = text.split("=", 1)
        rest, _, lim = rest.partition(":")
        b = [float(v) for v in rest.split(",")]
        assert len(b) == 4 and bool(lim) == limited
        return name, b, float(lim) if limited else None
    except (ValueError, AssertionError):
        sys.exit("can't read %r: use name=X,Y,W,H%s" % (text, ":LIMIT" if limited else ""))


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("clip")
    p.add_argument("--seconds", type=float)
    p.add_argument("--cuts", type=int)
    p.add_argument("--zoom")
    p.add_argument("--pan", type=float)
    p.add_argument("--still", action="append", default=[])
    p.add_argument("--moves", action="append", default=[])
    p.add_argument("--drift", type=float, default=1.0)
    p.add_argument("--sheet")
    a = p.parse_args(argv)
    still = [box(t, False) for t in a.still]
    moves = [box(t, True) for t in a.moves]
    m = measure(a.clip, [(n, b) for n, b, _ in still + moves])
    bad = 0

    def line(text, ok=None):
        nonlocal bad
        ok = None if ok is None else bool(ok)                     # numpy's own False isn't False, and a MISS would go uncounted
        bad += ok is False
        print("%-6s %s" % ({None: "", True: "ok", False: "MISS"}[ok], text))

    line("length %.2f s, %g fps, %dx%d" % (m["seconds"], m["fps"], *m["size"]),
         None if a.seconds is None else abs(m["seconds"] - a.seconds) <= 0.2)
    line("cuts %d%s" % (len(m["cuts"]), " at " + ", ".join("%.1f s" % c for c in m["cuts"]) if m["cuts"] else ""),
         None if a.cuts is None else len(m["cuts"]) == a.cuts)
    if m["cuts"]:
        line("movement below covers only the first %.1f s, up to the first cut" % m["measured"])
    sure = m["sure"] >= 0.4
    note = "" if sure else "  UNSURE: only %d%% of the picture agrees on one camera move" % (m["sure"] * 100)
    zoom_ok = None
    if a.zoom:
        lo, hi = (float(v) for v in a.zoom.split(":"))
        zoom_ok = sure and lo <= m["zoom"] <= hi
    line("camera zoom or push %+.1f%%%s" % (m["zoom"], note), zoom_ok)
    push = abs(m["zoom"]) > 15
    if push:
        line("strong push: near things grow faster than far ones, so that figure is an average")
    line("camera slide at most %.1f%% of width, turn %+.1f deg%s" % (m["pan"], m["turn"], note),
         None if a.pan is None else sure and m["pan"] <= a.pan)
    line("things moving: %.0f%% of the picture, most in the %s (%.0f%% of height per second)" % (
        m["busy"][0], m["busy"][2], m["busy"][1]))
    for name, _, lim in still + moves:
        r = m["items"][name]
        top = a.drift if lim is None else lim
        if r is None:
            line("%s: UNSURE, lost track of it" % name, False)
        else:
            fits = sure and r[0] <= top
            line("%s moved at most %.1f%% of height, ended %.1f%% away (limit %g%%), grew %+.0f%%%s" % (
                name, r[0], r[1], top, r[2], "  UNSURE: the push alone can cause this, look by eye" if push and not fits else ""), fits)
    if a.sheet:
        sheet(m["frames"], m["fps"], a.sheet)
        line("six frames saved to %s" % a.sheet)
    return bad


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
