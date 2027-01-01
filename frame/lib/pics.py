"""Pictures: the side-by-side sheet, and putting only the wanted change back onto the picture it came from."""
import os

import cv2
import numpy as np

from common import Stop, clip_facts, frames, is_clip, need, picture, say, write_png

FONT = cv2.FONT_HERSHEY_SIMPLEX
OPENS, LONGEST, HEAVIEST = (".png", ".jpg", ".jpeg", ".webp"), 2000, 3_500_000       # what an AI can be counted on to open: kinds, pixels along the longest side, bytes
MOVED = 14          # a place counts as changed when it differs by more than this, of 255, after blurring. Saving as JPEG stays under it
TINT = 6.0          # a colour difference this big along the inside of a repair shows as a patch
SEAM = 7.0          # a colour step this big along the edge of a repair shows


def fit(img, w, h):
    k = min(w / img.shape[1], h / img.shape[0])
    s = cv2.resize(img, (max(1, round(img.shape[1] * k)), max(1, round(img.shape[0] * k))), interpolation=cv2.INTER_AREA if k < 1 else cv2.INTER_CUBIC)
    out = np.full((h, w, 3), 24, np.uint8)
    y, x = (h - s.shape[0]) // 2, (w - s.shape[1]) // 2
    out[y:y + s.shape[0], x:x + s.shape[1]] = s
    return out


def strip(path, n=12):
    """A clip as numbered moments in order, since a viewer can only look at pictures."""
    f, all_ = clip_facts(path), frames(path, 480)
    at = [round(i * (len(all_) - 1) / (n - 1)) for i in range(n)]
    cells = []
    for i in at:
        c = fit(all_[i], 480, 300)
        cv2.rectangle(c, (0, 0), (110, 30), (0, 0, 0), -1)
        cv2.putText(c, "%.2f s" % (i / f["fps"]), (6, 22), FONT, .62, (255, 255, 255), 1, cv2.LINE_AA)
        cells.append(c)
    return np.vstack([np.hstack(cells[i:i + 4]) for i in range(0, n, 4)])


def for_viewer(path, out):
    """A file an AI can open: this one if it can, or else a copy. Nothing is made larger."""
    img = picture(path)
    h, w = img.shape[:2]
    d = {"width": w, "height": h}
    if path.lower().endswith(OPENS) and max(w, h) <= LONGEST and os.path.getsize(path) <= HEAVIEST:
        return dict(d, view=path, view_width=w, view_height=h, scale=1)
    start = min(1, LONGEST / max(w, h))
    for k in (start, start * .8, start * .6, start * .4, start * .2):        # each smaller than the last
        small = img if k == 1 else cv2.resize(img, (max(1, round(w * k)), max(1, round(h * k))), interpolation=cv2.INTER_AREA)
        for end, how in ((".png", []), (".jpg", [cv2.IMWRITE_JPEG_QUALITY, 95]), (".jpg", [cv2.IMWRITE_JPEG_QUALITY, 88])):
            ok, data = cv2.imencode(end, small, how)
            if ok and len(data) <= HEAVIEST:
                data.tofile(out + end)
                return dict(d, view=out + end, view_width=small.shape[1], view_height=small.shape[0], scale=round(k, 4))
    raise Stop("%s can't be made small enough for a viewer" % path)


def smaller(b, k):
    """The same box on a copy k times the size, a little wider rather than narrower."""
    x, y, w, h = [float(n) for n in b.split(",")]
    left, top = int(x * k), int(y * k)
    return "%d,%d,%d,%d" % (left, top, int(np.ceil((x + w) * k)) - left, int(np.ceil((y + h) * k)) - top)


def sheet(rows, out):
    """rows: (label, path, note). One picture to choose from."""
    need(rows, "there is nothing to show yet")
    across = 1 if len(rows) == 1 else 2 if len(rows) <= 4 else 3
    w = 1800 // across
    cells = []
    for label, path, note in rows:
        img = strip(path, 8) if is_clip(path) else picture(path)
        h = round(w * min(1.25, max(0.5, img.shape[0] / img.shape[1])))
        cells.append((label, note, fit(img, w - 12, h)))
    tall = max(c[2].shape[0] for c in cells) + 52
    tiles = []
    for label, note, img in cells:
        t = np.full((tall, w, 3), 24, np.uint8)
        t[46:46 + img.shape[0], 6:6 + img.shape[1]] = img
        cv2.putText(t, label, (10, 34), FONT, 1.0, (255, 255, 255), 2, cv2.LINE_AA)
        cv2.putText(t, note[:70], (90, 32), FONT, .58, (190, 220, 255), 1, cv2.LINE_AA)
        tiles.append(t)
    while len(tiles) % across:
        tiles.append(np.full((tall, w, 3), 24, np.uint8))
    write_png(out, np.vstack([np.hstack(tiles[i:i + across]) for i in range(0, len(tiles), across)]))


def box(text, shape):
    try:
        x, y, w, h = [int(float(v)) for v in text.split(",")]
    except ValueError:
        raise Stop("a box is left,top,width,height in pixels, such as 100,200,300,150")
    need("." not in text, "a box is in whole pixels of the picture, which is %d by %d" % (shape[1], shape[0]))
    need(w >= 8 and h >= 8, "the box %s is too small" % text)
    need(x >= 0 and y >= 0 and x + w <= shape[1] and y + h <= shape[0], "the box %s is outside the picture, which is %d by %d" % (text, shape[1], shape[0]))
    return x, y, w, h


def line_up(old, new, inside):
    """Editors often shift or stretch the whole picture a little. Undo that, judged only by the part that should be the same."""
    k = 640 / max(old.shape[:2])
    a, b = [cv2.cvtColor(cv2.resize(i, None, fx=k, fy=k, interpolation=cv2.INTER_AREA), cv2.COLOR_BGR2GRAY).astype(np.float32) for i in (old, new)]
    same = cv2.resize((~inside).astype(np.uint8), (a.shape[1], a.shape[0]), interpolation=cv2.INTER_NEAREST)
    m = np.eye(2, 3, dtype=np.float32)
    try:
        _, m = cv2.findTransformECC(a, b, m, cv2.MOTION_AFFINE, (cv2.TERM_CRITERIA_COUNT | cv2.TERM_CRITERIA_EPS, 80, 1e-5), same, 5)
    except cv2.error:
        return new, 0.0
    m = m.copy()
    m[:, 2] /= k
    h, w = old.shape[:2]
    corners = np.array([[0, 0], [w, 0], [0, h], [w, h]], np.float32)
    far = float(np.abs(corners @ m[:, :2].T + m[:, 2] - corners).max())
    need(far < 0.06 * max(w, h), "the edit moved the whole picture by %d pixels, so it isn't the same picture any more. Edit again from the same parent" % far)
    if far < 0.35:
        return new, far
    return cv2.warpAffine(new, m, (w, h), flags=cv2.INTER_CUBIC | cv2.WARP_INVERSE_MAP, borderMode=cv2.BORDER_REPLICATE), far


def changed(old, new):
    """Where two pictures differ enough to see, ignoring fine grain."""
    s = max(old.shape[:2]) / 1800
    a, b = [cv2.GaussianBlur(i.astype(np.float32), (0, 0), max(1.0, 2.2 * s)) for i in (old, new)]
    return cv2.morphologyEx((np.abs(a - b).max(2) > MOVED).astype(np.uint8), cv2.MORPH_OPEN, np.ones((3, 3), np.uint8)) > 0


def same_tone(old, new, inside):
    """Takes out an even change of colour or light over the whole picture. Returns the picture and how big the change was."""
    off = np.median((old[::3, ::3].astype(np.float32) - new[::3, ::3])[~inside[::3, ::3]], axis=0)
    return np.clip(new + off, 0, 255).astype(np.uint8), float(np.abs(off).max())


def places(mask, most=5):
    joined = cv2.dilate(mask.astype(np.uint8), np.ones((25, 25), np.uint8))
    n, _, st, _ = cv2.connectedComponentsWithStats(joined)
    rows = sorted((tuple(int(v) for v in st[i][:4]) for i in range(1, n) if st[i][4] > 1200), key=lambda r: -r[2] * r[3])
    return rows[:most]


def same_shape(old, new, what):
    a, b = old.shape[1] / old.shape[0], new.shape[1] / new.shape[0]
    need(abs(a / b - 1) < 0.02, "%s has another shape: %dx%d, not %dx%d" % (what, new.shape[1], new.shape[0], old.shape[1], old.shape[0]))
    if new.shape[:2] != old.shape[:2]:
        new = cv2.resize(new, (old.shape[1], old.shape[0]), interpolation=cv2.INTER_AREA if new.shape[0] > old.shape[0] else cv2.INTER_CUBIC)
    return new


def compare(old_path, new_path, boxes=()):
    """Prints what differs. Returns how many places outside the boxes."""
    old = picture(old_path)
    new = same_shape(old, picture(new_path), "the second picture")
    inside = np.zeros(old.shape[:2], bool)
    for t in boxes:
        x, y, w, h = box(t, old.shape)
        inside[y:y + h, x:x + w] = True
    new, far = line_up(old, new, inside)
    if far >= 1:
        say("LOOK", "the whole picture shifted by up to %.1f pixels" % far)
    new, tone = same_tone(old, new, inside)
    if tone > 3:
        say("LOOK", "the whole picture's colour or light shifted, by %.0f of 255" % tone)
    rows = places(changed(old, new) & ~inside)
    for r in rows:
        say("LOOK", "changed at %d,%d,%d,%d" % r)
    if not rows:
        say("ok", "nothing else changed" if boxes or far >= 1 or tone > 3 else "the two look the same")
    return len(rows) + (far >= 1) + (tone > 3)


def put_back(old_path, new_path, boxes, out):
    """Takes only the boxes from the edited picture. Every pixel outside them stays exactly as it was."""
    old = picture(old_path)
    new = same_shape(old, picture(new_path), "the edit")
    need(boxes, "say where the change is, with --box left,top,width,height")
    rects = [box(t, old.shape) for t in boxes]
    inside = np.zeros(old.shape[:2], bool)
    for x, y, w, h in rects:
        inside[y:y + h, x:x + w] = True
    need(inside.mean() < 0.6, "the boxes cover %d%% of the picture. That's a new picture, not a fix" % (100 * inside.mean()))
    new, far = line_up(old, new, inside)
    new, _ = same_tone(old, new, inside)
    need((changed(old, new) & inside).sum() > 60, "nothing changed inside the box, so the edit didn't do what was asked")
    undone = places(changed(old, new) & ~inside)
    res, notes = old.astype(np.float32), []
    for x, y, w, h in rects:
        edge = int(max(4, min(w, h) * 0.08, 0))
        pad = max(6, edge)
        X, Y, X2, Y2 = max(0, x - pad), max(0, y - pad), min(old.shape[1], x + w + pad), min(old.shape[0], y + h + pad)
        ring = ~inside[Y:Y2, X:X2]
        part = new[y:y + h, x:x + w].astype(np.float32)
        if ring.sum() > 50:                                   # match its colour to what surrounds it
            off = np.median(old[Y:Y2, X:X2][ring].astype(np.float32) - new[Y:Y2, X:X2][ring].astype(np.float32), axis=0)
            part = part + np.clip(off, -12, 12)
        m = np.ones((h + 2, w + 2), np.uint8)
        m[0], m[-1], m[:, 0], m[:, -1] = 0, 0, 0, 0
        if x == 0:
            m[1:-1, 0] = 1
        if y == 0:
            m[0, 1:-1] = 1
        if x + w == old.shape[1]:
            m[1:-1, -1] = 1
        if y + h == old.shape[0]:
            m[-1, 1:-1] = 1
        d = cv2.distanceTransform(m, cv2.DIST_L2, 5)[1:-1, 1:-1]
        a = np.clip(d / edge, 0, 1)[..., None]
        a = a * a * (3 - 2 * a)
        rim = (d < edge * 0.9) & (d > 0)
        step = cv2.GaussianBlur(np.abs(part - old[y:y + h, x:x + w]), (0, 0), 3).max(2)
        cut = float((step[rim] > SEAM * 3).mean()) if rim.any() else 0
        if cut > 0.12:
            notes.append("the change crosses the edge of the box %d,%d,%d,%d, so it may look cut off or doubled there. Use a bigger box" % (x, y, w, h))
        elif rim.any():                                       # an even tint is harder to see here than in the whole picture
            soft = cv2.GaussianBlur(part, (0, 0), max(3, edge / 2)) - cv2.GaussianBlur(old[y:y + h, x:x + w].astype(np.float32), (0, 0), max(3, edge / 2))
            tint = float(np.median(np.abs(soft[rim]).max(1)))
            g = cv2.cvtColor(old[y:y + h, x:x + w], cv2.COLOR_BGR2GRAY).astype(np.float32)
            rough = float(np.median(np.sqrt(np.maximum(cv2.blur(g * g, (9, 9)) - cv2.blur(g, (9, 9)) ** 2, 0))[rim]))
            if tint > (TINT if rough > 1.5 else TINT / 3):         # a plain surface hides nothing
                notes.append("the colour inside the box %d,%d,%d,%d doesn't match what's around it, so a patch may show" % (x, y, w, h))
        res[y:y + h, x:x + w] = res[y:y + h, x:x + w] * (1 - a) + part * a
    res = np.clip(np.rint(res), 0, 255).astype(np.uint8)
    need((res[~inside] == old[~inside]).all(), "the repair leaked outside its box")
    write_png(out, res)
    need((picture(out)[~inside] == old[~inside]).all(), "the saved file isn't exact outside the box")
    return {"undone": undone, "notes": notes, "shift": far}


def facts(path, shape=None, smallest=700):
    """Plain faults in one still."""
    img, out = picture(path), []
    h, w = img.shape[:2]
    if shape:
        a, b = [float(v) for v in shape.split(":")]
        if abs(w / h / (a / b) - 1) > 0.03:
            out.append("its shape is %dx%d, not %s" % (w, h, shape))
    if min(w, h) < smallest:
        out.append("it is small: %dx%d" % (w, h))
    g = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    if g.std() < 6:
        out.append("it is almost blank")
    return out
