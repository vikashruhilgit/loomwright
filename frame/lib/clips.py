"""Clips: faults a script can see, smooth loops, and GIFs."""
import base64
import json
import os
import re
import subprocess
import sys
import tempfile

import cv2
import numpy as np

from common import Stop, clip_facts, frames, is_clip, need, picture, run, say, sha, write_png

HERE = os.path.dirname(os.path.abspath(__file__))
SAME_FACE = 0.55     # one face through a clip stayed within 0.52; different people started at 0.55. Measured 2027-01-01, 4 clips and 12 stills
COLOURS = 0.015      # share of the picture that suddenly takes on another colour. It also has to be 4 times the clip's busier moments: 9 real clips reached 3.1, a made-up fault 4.9
GIF_RATES = (25, 20, 12.5, 10)        # a GIF counts in hundredths of a second, so only these play at the right speed


def faces(paths):
    """Each picture's faces, or None where this computer can't look."""
    if sys.platform != "darwin":
        return None
    src = os.path.join(HERE, "mac_faces.swift")
    exe = os.path.join(tempfile.gettempdir(), "frame_faces_" + sha(src)[:12])
    if not os.path.exists(exe):
        part = "%s.%d" % (exe, os.getpid())
        try:
            r = subprocess.run(["xcrun", "swiftc", "-O", src, "-o", part], capture_output=True, text=True)
        except OSError:
            return None
        if r.returncode:
            return None
        os.replace(part, exe)
    r = subprocess.run([exe, *paths], capture_output=True, text=True)
    if r.returncode:
        return None
    return [[{"box": f["box"], "like": np.frombuffer(base64.b64decode(f["like"]), np.float32)} for f in json.loads(l)] for l in r.stdout.splitlines()]


def face_drift(all_, fps):
    """Compares every face with the same person's first clear view. Returns (kind, text) or None."""
    at = sorted({round(i) for i in np.linspace(0, len(all_) - 1, 9)})
    with tempfile.TemporaryDirectory() as d:
        ps = []
        for i in at:
            ps.append(os.path.join(d, "%05d.png" % i))
            write_png(ps[-1], all_[i])
        got = faces(ps)
    if got is None:
        return "note", "this computer can't compare faces. If someone is in it, look at the first and last face side by side"
    first = [f for f in got[0] if f["box"][2] >= 48]
    if not first:
        return ("UNSURE", "the faces are too small to compare") if any(got) else None
    worst, when, lost = 0, 0, 0
    for a in first:
        x = a["box"]
        for i, fs in zip(at[1:], got[1:]):
            near = [f for f in fs if abs(f["box"][0] + f["box"][2] / 2 - x[0] - x[2] / 2) < x[2] and abs(f["box"][1] + f["box"][3] / 2 - x[1] - x[3] / 2) < x[3]]
            if not near:
                lost += 1
                continue
            b = min(near, key=lambda f: float(np.linalg.norm(f["like"] - a["like"])))
            x, d = b["box"], float(np.linalg.norm(b["like"] - a["like"]))
            if d > worst:
                worst, when = d, i / fps
    if worst >= SAME_FACE:
        return "LOOK", "a face at %.1f s is unlike its start (%.2f). It may have turned into somebody else, or only turned away" % (when, worst)
    if lost:
        return "UNSURE", "a face couldn't be followed for %d of %d looks" % (lost, len(first) * (len(at) - 1))
    return "ok", "the faces stay the same (%.2f at most)" % worst


def wander(all_):
    """How far the whole picture travels from the first frame, in % of its width."""
    g = [cv2.cvtColor(f, cv2.COLOR_BGR2GRAY) for f in all_]
    w, worst = g[0].shape[1], 0.0
    p0 = cv2.goodFeaturesToTrack(g[0], 300, 0.01, 7)
    if p0 is None or len(p0) < 20:
        return None
    for i in np.linspace(1, len(g) - 1, 8).astype(int):
        p, ok, _ = cv2.calcOpticalFlowPyrLK(g[0], g[i], p0, None, winSize=(31, 31), maxLevel=4)
        good = ok.ravel() == 1
        if good.sum() < 15:
            return None
        move = np.linalg.norm((p - p0).reshape(-1, 2)[good], axis=1)
        worst = max(worst, float(np.percentile(move, 35)))          # most of the picture is background
    return 100 * worst / w


def steady(path, still=None, camera="still", most=None):
    """Prints what it finds and returns the list of things to look at."""
    f, all_, found = clip_facts(path), frames(path, 640), []

    def tell(kind, text):
        say(kind, text)
        if kind not in ("ok", "note"):                           # a note is about this computer, not a fault in the clip
            found.append(text)
    say("ok", "%dx%d, %.2f s, %.4g frames a second, %s" % (f["w"], f["h"], f["seconds"], f["fps"], "with sound" if f["sound"] else "no sound"))
    if most and abs(f["seconds"] - most) > max(0.6, 0.25 * most):
        tell("LOOK", "it lasts %.1f s, not %.1f s" % (f["seconds"], most))
    small = np.array([cv2.resize(x, (160, 90), interpolation=cv2.INTER_AREA).astype(np.float32) for x in all_])
    step = np.abs(np.diff(small, axis=0)).mean((1, 2, 3))
    if still:
        s = picture(still)
        want, h, w = f["w"] / f["h"], *s.shape[:2]
        off = abs(w / h / want - 1)
        if off > 0.12:
            tell("LOOK", "its shape isn't the approved still's")
        else:
            if off > 0.01:                                        # some tools trim the edges to a shape they prefer
                say("ok", "the tool trimmed %.0f%% off the still's edges" % (100 * off))
                cw, ch = min(w, round(h * want)), min(h, round(w / want))
                s = s[(h - ch) // 2:(h + ch) // 2, (w - cw) // 2:(w + cw) // 2]
            d = float(np.abs(cv2.GaussianBlur(cv2.resize(s, (160, 90), interpolation=cv2.INTER_AREA).astype(np.float32), (0, 0), 1) - cv2.GaussianBlur(small[0], (0, 0), 1)).mean())
            tell("ok" if d < 9 else "LOOK", "it starts from the approved still" if d < 9 else "its first frame isn't the approved still (%.0f apart)" % d)
    full = np.array([cv2.cvtColor(x, cv2.COLOR_BGR2GRAY) for x in all_[::max(1, len(all_) // 60)]]).astype(np.float32)
    peak = np.abs(full - full[0]).reshape(len(full), -1)
    tell("ok" if np.percentile(peak.max(0), 99) > 10 else "LOOK", "something moves" if np.percentile(peak.max(0), 99) > 10 else "nothing in it moves")
    run_, held = 0, 0
    for v in step:
        run_ = run_ + 1 if v < 0.02 else 0
        held = max(held, run_)
    if held / f["fps"] > 0.5:
        tell("LOOK", "it stands still for %.1f s" % (held / f["fps"]))
    jump = [i for i in range(len(step)) if step[i] > 12 and step[i] > 5 * (np.median(step[max(0, i - 6):i + 7]) + 0.5)]
    tell("LOOK" if jump else "ok", "the picture jumps at " + ", ".join("%.2f s" % ((i + 1) / f["fps"]) for i in jump[:5]) if jump else "no hidden cut")
    light = small.mean((1, 2, 3))
    blink = [i for i in range(1, len(light) - 1) if (light[i] - light[i - 1]) * (light[i] - light[i + 1]) > 0 and min(abs(light[i] - light[i - 1]), abs(light[i] - light[i + 1])) > 3]
    tell("LOOK" if blink else "ok", "the light flickers at " + ", ".join("%.2f s" % (i / f["fps"]) for i in blink[:5]) if blink else "the light is steady")
    far = recolour(all_)
    odd = np.flatnonzero(far > max(COLOURS, 4 * float(np.percentile(far, 85))))
    if len(odd) and not jump:
        tell("LOOK", "a colour changes suddenly at %.2f s. Something may have turned another colour" % ((odd[0] + 2) / f["fps"]))
    if camera == "still" and not jump:
        far = wander(all_)
        if far is None:
            tell("UNSURE", "can't tell if the camera moves")
        else:
            tell("ok" if far < 1.2 else "LOOK", "the camera keeps still" if far < 1.2 else "the camera moves, by %.1f%% of the width" % far)
    face = None if jump else face_drift(frames(path, 1280), f["fps"])
    if face:
        tell(*face)
    print("      It can't see melting hands, things passing through each other, or odd movement. Look at those yourself.")
    return found


def recolour(all_):
    """How much the mix of colours changes across every 2 frames. Movement alone hardly changes the mix."""
    mix = []
    for f in all_:
        lab = cv2.cvtColor(cv2.resize(f, (160, 90), interpolation=cv2.INTER_AREA), cv2.COLOR_BGR2LAB)
        h = cv2.GaussianBlur(cv2.calcHist([lab], [1, 2], None, [32, 32], [0, 256, 0, 256]), (0, 0), 1)
        mix.append((h / h.sum()).ravel())
    mix = np.array(mix)
    return np.abs(mix[2:] - mix[:-2]).sum(1) / 2


def seam(small):
    """How big the step from the last frame to the first is, against an ordinary step inside the clip. About 1 is invisible."""
    step = np.abs(np.diff(small, axis=0)).mean((1, 2, 3))
    usual = max(float(np.percentile(step, 75)), 0.25)
    return float(np.abs(small[-1] - small[0]).mean()) / usual


def hold_still(all_, fps):
    """Freezes the parts that don't move, so their faint shimmer can't show at the join. Returns None when little is still."""
    small = np.array([cv2.GaussianBlur(cv2.resize(x, (160, 90), interpolation=cv2.INTER_AREA), (0, 0), 1.2).astype(np.float32) for x in all_])
    gap = max(1, round(0.25 * fps))
    if len(small) <= 2 * gap:
        return None
    moved = np.percentile(np.abs(small[gap:] - small[:-gap]).max(3), 90, axis=0)
    busy = cv2.morphologyEx((moved > 2.5).astype(np.uint8), cv2.MORPH_OPEN, np.ones((2, 2), np.uint8))
    busy = cv2.dilate(busy, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (15, 15)))
    if not 0 < busy.mean() <= 0.6:
        return None
    h, w = all_[0].shape[:2]
    soft = cv2.resize(cv2.GaussianBlur(busy.astype(np.float32), (0, 0), 2.5), (w, h), interpolation=cv2.INTER_LINEAR)[..., None]
    plate = np.median(np.array(all_[::max(1, len(all_) // 15)]), axis=0).astype(np.float32)
    return [np.clip(x * soft + plate * (1 - soft) + 0.5, 0, 255).astype(np.uint8) for x in all_]


def loop_frames(all_, fps, least, most, way):
    """Chooses the frames so that the end runs into the start. Returns the frames and how it was done."""
    small = np.array([cv2.resize(x, (96, 54), interpolation=cv2.INTER_AREA).astype(np.float32) for x in all_])
    n, lo = len(all_), max(4, round(least * fps))
    hi = min(n, round(most * fps))
    need(n >= lo, "the clip lasts %.1f s, and %.1f s is needed" % (n / fps, least))
    if way in ("auto", "cut"):
        flat = small.reshape(n, -1)
        go = np.vstack([flat[1:] - flat[:-1], flat[-1:] - flat[-2:-1]])
        found = []
        for a in range(0, n - lo + 1):
            for b in range(a + lo, min(n, a + hi) + 1):           # frames a to b-1; the next one would be b
                end = flat[b] if b < n else flat[b - 1] + go[b - 2]
                cost = np.abs(end - flat[a]).mean() + 0.5 * np.abs(go[min(b, n - 1) - 1] - go[a]).mean()
                found.append((cost, a, b))
        found = sorted(found)[:12]                                # the cost is a guess, so the real join decides between the best few
        _, a, b = next((x for x in found if seam(small[x[1]:x[2]]) <= 1.8), None) or min(found, key=lambda x: seam(small[x[1]:x[2]]))
        if way == "cut" or seam(small[a:b]) <= 1.8:
            return all_[a:b], "cut from %.2f to %.2f s, where the end meets the start" % (a / fps, b / fps)
        held = hold_still(all_, fps)
        if held:
            seq, how = loop_frames(held, fps, least, most, "cut")
            if seam(np.array([cv2.resize(x, (96, 54), interpolation=cv2.INTER_AREA).astype(np.float32) for x in seq])) <= 1.8:
                return seq, how + ", with the still parts held still"
    if way in ("auto", "blend"):
        k = min(round(0.5 * fps), (n - 1) // 3)
        m = min(n, hi + k)
        a = 0
        need(k >= 2 and m - k >= lo, "the clip is too short to blend its ends")
        out = []
        for i in range(k):                                        # the opening fades in over the ending
            t = (i + 1) / (k + 1)
            out.append(cv2.addWeighted(all_[a + i], t, all_[a + m - k + i], 1 - t, 0))
        return out + all_[a + k:a + m - k], "blended over %.1f s. Look for ghosts there" % (k / fps)
    m = min(n, max(3, hi // 2 + 1))
    return all_[:m] + all_[m - 2:0:-1], "played forward, then backward. Good for swaying, wrong for walking, pouring or smoke"


def save_mp4(seq, fps, out):
    h, w = [v - v % 2 for v in seq[0].shape[:2]]
    p = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "bgr24", "-s", "%dx%d" % (w, h), "-r", "%g" % fps, "-i", "-",
                          "-vf", "scale=out_color_matrix=bt709:out_range=tv", "-c:v", "libx264", "-crf", "16", "-pix_fmt", "yuv420p",
                          "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-movflags", "+faststart", out], stdin=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        for f in seq:
            p.stdin.write(f[:h, :w].tobytes())
    except BrokenPipeError:
        pass
    _, err = p.communicate()
    need(p.returncode == 0, "ffmpeg failed: " + err.decode()[-300:])


def save_gif(src, out, width, limit):
    """Tries smaller and slower versions until it fits. The source is a finished loop."""
    f = clip_facts(src)
    start = min(width, f["w"])
    tried = None
    for w in [start] + [x for x in (640, 560, 480, 400, 320, 240) if x < start]:
        for rate in [r for r in GIF_RATES if r <= f["fps"] + 0.6][:3] or [10]:
            run(["ffmpeg", "-v", "error", "-y", "-i", src, "-vf",
                 "fps=%g,scale=%d:-2:flags=lanczos,split[a][b];[a]palettegen=stats_mode=full[p];[b][p]paletteuse=dither=sierra2_4a:diff_mode=rectangle" % (rate, w),
                 "-loop", "0", out])
            size = os.path.getsize(out) / 1e6
            tried = (w, rate, size)
            if size <= limit:
                return tried
            if size > 2.2 * limit:                                # far too big: a slower rate won't save it
                break
    os.remove(out)
    raise Stop("the smallest version is %.1f MB, over your %.1f MB. Make it shorter or simpler" % (tried[2], limit))


def loop(path, out, least=1.0, most=6.0, way="auto", width=640, limit=5.0, looks=None):
    """True if it runs smoothly. It's saved either way. What is worth a look is added to looks."""
    def worth(ok, text):
        say("ok" if ok else "LOOK", text)
        if not ok and looks is not None:
            looks.append(text)
    need(out.lower().endswith((".gif", ".mp4")), "the result has to end in .gif or .mp4")
    need(0 < least <= most, "the shortest length can't be over the longest")
    f = clip_facts(path)
    seq, how = loop_frames(frames(path, 1280), f["fps"], least, most, way)
    s = seam(np.array([cv2.resize(x, (96, 54), interpolation=cv2.INTER_AREA).astype(np.float32) for x in seq]))
    worth(not how.startswith("blended"), how)
    dead = float(np.percentile(np.ptp(np.array([cv2.resize(x, (160, 90), interpolation=cv2.INTER_AREA) for x in seq]).astype(np.float32), axis=0), 99)) < 8
    if dead:
        worth(False, "nothing in it moves")
    worth(s <= 1.8, "the join is %.1f times an ordinary step%s" % (s, "" if s <= 1.8 else ", so a jump may show"))
    s = 9 if dead else s
    if out.lower().endswith(".mp4"):
        save_mp4(seq, f["fps"], out)
        say("ok", "%s, %.2f s, %.1f MB" % (out, len(seq) / f["fps"], os.path.getsize(out) / 1e6))
    else:
        with tempfile.TemporaryDirectory() as d:
            mid = os.path.join(d, "loop.mp4")
            save_mp4(seq, f["fps"], mid)
            w, rate, size = save_gif(mid, out, width, limit)
        say("ok", "%s, %.2f s, %d wide, %g frames a second, %.1f MB" % (out, len(seq) / f["fps"], w, rate, size))
    return s <= 1.8
