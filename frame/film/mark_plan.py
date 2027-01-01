#!/usr/bin/env python3
"""Draws planned things onto a painted picture, in grey, exactly where the plan puts them. Works for any story.

  frame tool mark_plan ROOM.json BASE.png OUT.png PART [PART ...]

The generator is then asked only to paint the grey shapes, so the plan decides the place and size, not words. The pixels come from the same
drawing as the room's grey layout, and every other pixel stays exactly as painted. The base must be the same size and camera as the room.
"""
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cv2
import numpy as np
import stage


def mark(room, base, parts):
    """The marked picture, and where it was marked."""
    names = list(room["fixed"])
    gone = [p for p in parts if p not in names]
    if gone:
        sys.exit("Stopped: the plan doesn't have %s" % ", ".join(gone))
    if [base.shape[1], base.shape[0]] != room["size"]:
        sys.exit("Stopped: the picture is %dx%d and the room is %dx%d" % (base.shape[1], base.shape[0], *room["size"]))
    what, tone = stage.seen_by(room)
    hidden = [p for p in parts if not (what == names.index(p)).any()]
    if hidden:
        sys.exit("Stopped: this view doesn't show %s" % ", ".join(hidden))
    where = np.isin(what, [names.index(p) for p in parts])
    out = base.copy()
    out[where] = tone[where][:, None]
    return out, where


def main(argv):
    if len(argv) < 4:
        sys.exit(__doc__)
    room, base = stage.load_room(argv[0]), cv2.imread(argv[1])
    if base is None:
        sys.exit("Can't open %s" % argv[1])
    if os.path.realpath(argv[1]) == os.path.realpath(argv[2]):
        sys.exit("Stopped: that would write over the picture itself")
    out, where = mark(room, base, argv[3:])
    os.makedirs(os.path.dirname(os.path.abspath(argv[2])), exist_ok=True)
    cv2.imwrite(argv[2], out)
    saved = cv2.imread(argv[2])
    print("%d pixels marked (%.1f%%), %d other pixels changed" % (where.sum(), where.mean() * 100, (saved != base).any(2)[~where].sum()))
    n, _, box, _ = cv2.connectedComponentsWithStats(where.astype(np.uint8))
    for x, y, w, h, _ in box[1:n]:
        print("  shape: x %d to %d, y %d to %d" % (x, x + w, y, y + h))


if __name__ == "__main__":
    main(sys.argv[1:])
