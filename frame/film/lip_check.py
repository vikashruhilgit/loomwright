#!/usr/bin/env python3
"""Checks that the person on screen is really the one speaking. Works for any story.

  frame tool lip_check CLIP
  frame tool lip_check CLIP --lines on,off     the script's lines in order: spoken on screen or off it
  frame tool lip_check CLIP --say 1.0-1.9      when the lines are, if it can't hear them itself

It finds each spoken line in the sound, then measures the mouth in every frame of that line.
A line spoken over a mouth that stays still is a MISS, whether the mouth is shut or held open.
Anything it can't judge is UNSURE, which counts as a miss, never as a pass.

It can't read lips: a mouth moving to the wrong words still passes. With two people in view it can't tell
whose voice it is, only that somebody's mouth moves. Loud humming sounds or music can look like a line.
Uses the Mac's own face finder, so nothing is downloaded.
"""
import argparse
import json
import os
import subprocess
import sys
import tempfile
import wave

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import picture_check
import voice_bank

# Set from seven clips on 2026-12-26. Talking mouths were never still for over 0.2 s; the faulty one was for 1.6 s.
STILL = 0.5        # a mouth is still if its opening changes by less than this, in % of (distance between the eyes) squared
WINDOW = 0.5       # over this many seconds
LONGEST = 0.5      # the longest a mouth may be still during a line, in seconds
SMALL = 25         # eyes closer than this many pixels are too small to judge
SIDE = 0.8         # a face turned further than this, in radians, hides too much of the mouth


# ---------------------------------------------------------------- sound

def sound(path):
    """The clip's sound as numbers, or None if it has none."""
    with tempfile.TemporaryDirectory() as d:
        out = os.path.join(d, "a.wav")
        r = subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", path, out], capture_output=True)
        if r.returncode or not os.path.exists(out):
            return None, 16000
        try:
            with wave.open(out) as w:
                return np.frombuffer(w.readframes(w.getnframes()), "<i2") / 32768, w.getframerate()
        except wave.Error:                                       # the Mac writes a newer kind of file for some clips, which Python can't read
            r = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-vn", "-ac", "1", "-ar", "16000", "-f", "s16le", "-"], capture_output=True)
            return (None if r.returncode else np.frombuffer(r.stdout, "<i2") / 32768), 16000


def find_lines(x, rate):
    """Start and end of each spoken line: clearly louder than the background, with a voice's hum in it."""
    hop = 0.02
    f = voice_bank.frames(x, int(0.04 * rate), int(hop * rate))
    db = 20 * np.log10(np.sqrt((f ** 2).mean(axis=1)) + 1e-6)
    quiet, top = np.percentile(db, 10), np.percentile(db, 95)
    if top - quiet < 10 or top < -50:
        return []
    out = []
    for i in np.flatnonzero(db > (quiet + top) / 2 - 1):
        if out and (i - out[-1][1]) * hop < 0.4:             # a gap this short is inside one line
            out[-1][1] = i
        else:
            out.append([i, i])
    lines = []
    for a, b in out:
        s, e = a * hop, b * hop + 0.04
        if e - s < 0.16:
            continue
        hum = len(voice_bank.pitch(x[int(s * rate):int(e * rate)], rate)) * voice_bank.STEP / (e - s)
        if hum > 0.25:
            lines.append((s, e))
    return lines


# ---------------------------------------------------------------- mouths

def opening(face):
    """How open the mouth is, measured against the eyes, so distance from the camera doesn't matter."""
    eyes = float(np.hypot(*(np.mean(face["left"], axis=0) - np.mean(face["right"], axis=0))))
    x, y = np.array(face["lips"]).T
    area = abs(np.dot(x, np.roll(y, 1)) - np.dot(y, np.roll(x, 1))) / 2
    return 100 * area / eyes ** 2, eyes


def mouths(path):
    """Every person's mouth through the clip, as rows of time, opening, eye distance and turn. Also the frame times."""
    r = subprocess.run([picture_check.finder(), "mouths", path], capture_output=True, text=True)
    if r.returncode:
        sys.exit("can't read %s as a clip %s" % (path, r.stderr.strip()[-200:]))
    times, people = [], []
    for row in map(json.loads, r.stdout.splitlines()):
        times.append(row["t"])
        free = list(people)
        for f in row["faces"]:
            if not (f["lips"] and f["left"] and f["right"]):
                continue
            at = np.mean(f["left"] + f["right"], axis=0)
            open_, eyes = opening(f)
            near = [p for p in free if np.hypot(*(p["at"] - at)) < 1.5 * eyes]
            if near:
                p = min(near, key=lambda p: np.hypot(*(p["at"] - at)))
                free.remove(p)
            else:
                p = {"rows": []}
                people.append(p)
            p["at"] = at
            p["rows"].append((row["t"], open_, eyes, abs(f["yaw"])))
    return np.array(times), [np.array(p["rows"]) for p in people]


def longest_still(t, opened):
    """The longest stretch, in seconds, in which the mouth hardly changes."""
    k = np.convolve(np.pad(opened, 1, mode="edge"), np.ones(3) / 3, "valid")      # smooths the finder's own jitter
    step, best, start = float(np.median(np.diff(t))), 0.0, None
    for i in range(len(t)):
        near = np.abs(t - t[i]) <= WINDOW / 2
        if np.ptp(k[near]) < STILL:
            start = t[i] if start is None else start
            best = max(best, t[i] - start + step)
        else:
            start = None
    return best


def judge(line, times, people):
    """What the mouths do during one line: 'moves', 'still', 'nobody' or 'unsure', with the reason."""
    s, e = line
    frames = int(((times >= s) & (times <= e)).sum())
    if frames < 4:
        return "unsure", "too few frames in it"
    seen, doubts = [], []
    for rows in people:
        r = rows[(rows[:, 0] >= s) & (rows[:, 0] <= e)]
        if len(r) < 0.2 * frames:
            continue
        if len(r) < 0.8 * frames:
            doubts.append("the face is lost for %d%% of it" % round(100 - 100 * len(r) / frames))
        elif np.median(r[:, 2]) < SMALL:
            doubts.append("the face is too small")
        elif np.median(r[:, 3]) > SIDE:
            doubts.append("the face is turned too far away")
        else:
            seen.append(longest_still(r[:, 0], r[:, 1]))
    if seen and min(seen) <= min(LONGEST, (e - s) / 2):
        return "moves", "mouth moves"
    if doubts:
        return "unsure", doubts[0]
    if seen:
        return "still", "mouth stays still for %.1f of %.1f s" % (min(min(seen), e - s), e - s)
    return "nobody", "no face in view"


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("clip")
    p.add_argument("--lines", help="on or off for each line in order, such as on,off")
    p.add_argument("--say", action="append", default=[], metavar="START-END")
    a = p.parse_args(argv)
    want = a.lines.split(",") if a.lines else None
    if want and set(want) - {"on", "off"}:
        sys.exit("--lines takes on or off for each line, such as on,off")
    try:
        lines = [tuple(float(v) for v in t.split("-")) for t in a.say]
        assert all(len(l) == 2 and l[0] < l[1] for l in lines)
    except (ValueError, AssertionError):
        sys.exit("--say takes start and end in seconds, such as 1.0-1.9")
    times, people = mouths(a.clip)
    if not lines:
        x, rate = sound(a.clip)
        lines = find_lines(x, rate) if x is not None else []
    bad = 0

    def say(ok, text):
        nonlocal bad
        bad += ok is not True
        print("%-7s %s" % ({True: "ok", False: "MISS", None: "UNSURE"}[ok], text))

    if not lines:
        say(None, "no spoken line found. If there is one, give its time with --say")
        return bad
    if want and len(want) != len(lines):
        say(False, "%d lines expected, %d heard: %s" % (len(want), len(lines), ", ".join("%.1f-%.1f s" % l for l in lines)))
        want = None
    for i, l in enumerate(lines):
        got, why = judge(l, times, people)
        off = bool(want) and want[i] == "off"
        ok = None if got == "unsure" else (got != "moves") if off else (got == "moves")
        say(ok, "line %d, %.1f-%.1f s, %s screen: %s" % (i + 1, l[0], l[1], "off" if off else "on", why))
    return bad


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
