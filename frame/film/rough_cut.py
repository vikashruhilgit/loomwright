#!/usr/bin/env python3
"""Plays a script as a timed rough cut, before any clip is made. Works for any story. Mac only for the voices.

  frame tool rough_cut SCRIPT.md OUT.mp4 [options]

  --frame 1=LAYOUT.png   the picture for a shot. A shot with none shows a card with its action
  --voice ANNA=Rishi    who reads a part (list them with: say -v '?')
  --at 5=2.5             when a shot's first line starts, seconds into the shot (default 1)
  --seconds 5=14         a shot's length, when the script's heading doesn't give one plain number
  --pace 3               words a second. 3 is ordinary talk, 2.2 (the default) suits a slow narrator
  --beat 1               seconds for a (beat), 1.5 unless you say
  --target 60:80         the whole film's length in seconds, checked
  --check                only do the timing, write no film

Shots, lengths and lines come from the script itself: **[Shot 3 - TITLE, 7 s]** and **NAME:** words. (beat) is a pause.
A line that runs past its shot is a MISS, and any MISS exits 1. The film is still made, so you can hear it.
Each line is given its words at --pace, or the Mac voice's own length if that's longer. A quicker voice is stretched to fit,
which can sound a little drawn out. It can't say whether the pacing is any good: watch it.
"""
import argparse
import contextlib
import os
import re
import subprocess
import sys
import tempfile
import wave

import numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageOps

ROOT = os.environ.get("FRAME_PROJECT") or os.getcwd()      # the person's project. Frame's own files sit beside this one
W, H, BAR, FPS, RATE = 1280, 720, 160, 12, 22050
PACE = 2.2           # words a second, a slow narrator. People talking need --pace 3
BEAT = 1.5           # seconds for a (beat), the short end of the same section
LEAD, GAP = 1.0, 0.6  # guesses: air before a shot's first line, and between two lines
FONT = "/System/Library/Fonts/Helvetica.ttc"
SPOKEN = re.compile(r"^\*\*([A-Z][A-Z .'-]*?)(?: `\[VO\]`)?(:?)\*\*\s*(\*\(.*?\)\*)?\s*(:?)\s*(.*)$")


def length(head):
    """A heading's seconds, or None when it gives more than one number and doesn't say which is the edit."""
    edit = re.findall(r"(\d+(?:\.\d+)?) s in the edit", head)
    every = re.findall(r"(\d+(?:\.\d+)?) s\b", head)
    pick = edit if edit else every
    return float(pick[0]) if len(pick) == 1 else None


def pieces(text):
    """Words to say, with a number of seconds wherever there is a pause."""
    out = []
    for part in re.split(r"(\*?\((?:long )?beat[^)]*\)\*?)", text):
        if re.match(r"\*?\((?:long )?beat", part):
            out.append(BEAT * (2 if "long beat" in part else 1))
        else:
            words = re.sub(r"\*?\([^)]*\)\*?|[*`]", "", part).strip()
            if words:
                out.append(words)
    return out


def read_script(path):
    try:
        with open(path) as f:
            text = f.read()
    except OSError as e:
        sys.exit("Stopped: can't read the script (%s)" % e)
    heads = list(re.finditer(r"^\*\*\[Shot (\w+)\s*(.*?)\]\*\*", text, re.M))
    if not heads:
        sys.exit("Stopped: no shots found. A shot starts with **[Shot 1 - TITLE, 8 s]**")
    shots = []
    for i, m in enumerate(heads):
        body = text[m.end():heads[i + 1].start() if i + 1 < len(heads) else len(text)]
        body = re.split(r"^(?:---|#)", body, maxsplit=1, flags=re.M)[0]
        lines, who, said = [], None, []
        for row in body.split("\n") + [""]:
            s = SPOKEN.match(row)
            if s and (s[2] or s[4]):
                if who:
                    lines.append((who, pieces(" ".join(said))))
                who, said = s[1].strip(), [s[5]]
            elif who and row.strip():
                said.append(row)
            elif who:
                lines.append((who, pieces(" ".join(said))))
                who = None
        for name, p in lines:
            if not any(isinstance(x, str) for x in p):
                sys.exit("Stopped: Shot %s has a line for %s with no words" % (m[1], name))
        act = re.search(r"\*(?:Action|Visual)[^*]*\*\s*(.*)", body)
        shots.append(dict(id=m[1], title=re.sub(r"^\W+|\W+\d+(?:\.\d+)? s$", "", m[2]), secs=length(m[2]), lines=lines,
                          action=re.sub(r"[*`]", "", act[1]) if act else ""))
    ids = [s["id"] for s in shots]
    if len(set(ids)) != len(ids):
        sys.exit("Stopped: the script uses a shot number twice")
    return shots


def count(words):
    return len(re.findall(r"[A-Za-z0-9'’]+", words))   # as the auditor counts them


def voices_here():
    r = subprocess.run(["say", "-v", "?"], capture_output=True, text=True)
    return set(re.findall(r"^(.*?)\s+[a-z]{2,3}_\w+\s", r.stdout, re.M))


def once(words, voice):
    """One reading, with the silence at each end cut off."""
    with tempfile.TemporaryDirectory() as d:
        out = os.path.join(d, "a.wav")
        cmd = ["say", "-r", str(round(PACE * 60)), "-o", out, "--data-format=LEI16@%d" % RATE] + (["-v", voice] if voice else [])
        r = subprocess.run(cmd, input=words, capture_output=True, text=True)
        if r.returncode or not os.path.isfile(out):
            sys.exit("Stopped: the Mac couldn't say a line%s. %s" % (" as " + voice if voice else "", r.stderr.strip()))
        with wave.open(out) as w:
            a = np.frombuffer(w.readframes(w.getnframes()), np.int16)
    loud = np.flatnonzero(np.abs(a.astype(int)) > 200)
    if not len(loud):
        sys.exit("Stopped: the voice gave no sound for: %s" % words)
    a = a[loud[0]:loud[-1] + 1]
    if len(a) / RATE < count(words) / 7:   # say sometimes stops early and still reports success
        sys.exit("Stopped: the voice cut this line short, so run it again: %s" % words)
    return a


def speak(words, voice):
    """A line at PACE. A reading can lose its end, so the longest counts once a second one agrees with it.
    The voices ignore slow speed settings, so a quick reading is stretched to the time its words are given."""
    takes = []
    while len(takes) < 2 or len(takes[-2]) < 0.95 * len(takes[-1]):
        if len(takes) == 6:
            sys.exit("Stopped: the voice reads this differently every time, so it can't be timed: %s" % words)
        takes = sorted(takes + [once(words, voice)], key=len)
    speed = max(0.5, len(takes[-1]) / RATE / (count(words) / PACE))    # ffmpeg can't halve it more than once
    if speed >= 1:
        return takes[-1]
    r = subprocess.run(["ffmpeg", "-v", "error", "-f", "s16le", "-ar", str(RATE), "-ac", "1", "-i", "-", "-af", "atempo=%.4f" % speed, "-f", "s16le", "-"],
                       input=takes[-1].tobytes(), capture_output=True)
    if r.returncode:
        sys.exit("Stopped: ffmpeg couldn't stretch a line")
    return np.frombuffer(r.stdout, np.int16)


def plan(shots, voices, at):
    """Gives every shot its place in the film and every piece of speech its start. Times are in seconds."""
    t = 0.0
    for s in shots:
        s["start"], s["speech"], now = t, [], at.get(s["id"], LEAD)
        for i, (who, parts) in enumerate(s["lines"]):
            now += GAP if i else 0
            for p in parts:
                if isinstance(p, str):
                    a = speak(p, voices.get(who))
                    long = max(len(a) / RATE, count(p) / PACE)
                    s["speech"].append((now, now + long, who, p, a))
                    now += long
                else:
                    now += p
        s["ends"] = s["speech"][-1][1] if s["speech"] else 0.0
        t += s["secs"]
    return t


def report(shots, total, target):
    bad = 0
    print("  shot   film time      length  speech")
    for s in shots:
        over = s["ends"] - s["secs"]
        miss = bool(s["speech"]) and over > 0
        bad += miss
        note = "%.1f to %.1f s" % (s["speech"][0][0], s["ends"]) if s["speech"] else "none"
        if s["speech"]:
            note += ", MISS: runs %.1f s past the cut" % over if miss else ", %.1f s spare" % -over
        print("  %-5s %5.1f - %5.1f  %5.1f s  %s" % (s["id"], s["start"], s["start"] + s["secs"], s["secs"], note))
    print("  whole film %.1f s, %d shots" % (total, len(shots)))
    for s in shots:
        for a, b, who, words, _ in s["speech"]:
            print("  Shot %s, %.1f to %.1f s (film %.1f to %.1f)  %s: %s" % (s["id"], a, b, s["start"] + a, s["start"] + b, who, words))
    if target:
        ok = target[0] <= total <= target[1]
        bad += not ok
        print("  %s  target %g to %g s" % ("ok  " if ok else "MISS", *target))
    return bad


def wrap(d, text, font, wide):
    rows, row = [], ""
    for w in text.split():
        if row and d.textlength(row + " " + w, font=font) > wide:
            rows.append(row)
            row = w
        else:
            row = (row + " " + w).strip()
    return rows + [row] if row else rows


def base(shot, picture):
    """A shot's still picture: its layout, or a card that says what happens."""
    im = Image.new("RGB", (W, H + BAR), (24, 24, 26))
    d = ImageDraw.Draw(im)
    if picture:
        p = Image.open(picture).convert("RGB")
        p = ImageOps.contain(p, (W, H))
        im.paste(p, ((W - p.width) // 2, (H - p.height) // 2))
        tag = os.path.basename(picture)
    else:
        big, y = ImageFont.truetype(FONT, 38), 200
        d.rectangle((60, 60, W - 60, H - 60), outline=(90, 90, 96), width=2)
        for r in wrap(d, shot["title"], big, W - 240):
            d.text((120, y), r, font=big, fill=(235, 235, 235))
            y += 48
        for r in wrap(d, shot["action"], ImageFont.truetype(FONT, 28), W - 240)[:7]:
            d.text((120, y + 24), r, font=ImageFont.truetype(FONT, 28), fill=(170, 170, 176))
            y += 38
        tag = "no layout yet"
    small = ImageFont.truetype(FONT, 18)
    if picture:                                                # a still can't show the action, so say it
        d.text((20, H + 128), (wrap(d, shot["action"], small, W - 40) or [""])[0], font=small, fill=(170, 170, 176))
    d.text((W - 20 - d.textlength(tag, font=small), H + 10), tag, font=small, fill=(130, 130, 136))
    return im


def film(shots, total, pictures, out):
    frames = round(total * FPS)
    sound = np.zeros(int(round(total * RATE)), np.int32)
    for s in shots:
        for a, _, _, _, wav in s["speech"]:
            i = int(round((s["start"] + a) * RATE))
            wav = wav[:max(0, len(sound) - i)]
            sound[i:i + len(wav)] += wav
    big, small = ImageFont.truetype(FONT, 28), ImageFont.truetype(FONT, 18)
    with tempfile.TemporaryDirectory() as d:
        wavs, made = os.path.join(d, "a.wav"), os.path.join(d, "a.mp4")
        with wave.open(wavs, "wb") as w:
            w.setparams((1, 2, RATE, 0, "NONE", ""))
            w.writeframes(np.clip(sound, -32768, 32767).astype("<i2").tobytes())
        p = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", "%dx%d" % (W, H + BAR),
                              "-r", str(FPS), "-i", "-", "-i", wavs, "-c:v", "libx264", "-crf", "28", "-pix_fmt", "yuv420p",
                              "-c:a", "aac", "-b:a", "64k", "-movflags", "+faststart", made], stdin=subprocess.PIPE)
        try:
            for s in shots:
                still = base(s, pictures.get(s["id"]))
                for f in range(round(s["start"] * FPS), round((s["start"] + s["secs"]) * FPS)):
                    now = f / FPS
                    im = still.copy()
                    dr = ImageDraw.Draw(im)
                    dr.text((20, H + 10), "Shot %s   %.1f / %g s   film %.1f / %.1f s" % (s["id"], now - s["start"], s["secs"], now, total), font=small, fill=(130, 130, 136))
                    # A line that runs on is heard over the next shot, so its words stay up there too.
                    heard = [(w, t) for q in shots for a, b, w, t, _ in q["speech"] if q["start"] + a <= now < q["start"] + b]
                    for i, (who, text) in enumerate(heard[:2]):
                        dr.text((20, H + 40 + 40 * i), wrap(dr, "%s: %s" % (who, text), big, W - 40)[0], font=big, fill=(255, 255, 255))
                    p.stdin.write(im.tobytes())
        except BrokenPipeError:                                   # ffmpeg gave up first. It has said why
            pass
        except BaseException:
            p.kill()
            raise
        finally:                                                  # never leave ffmpeg waiting for a frame that won't come
            with contextlib.suppress(BrokenPipeError):
                p.stdin.close()
            bad = p.wait()
        if bad:
            sys.exit("Stopped: ffmpeg couldn't make the film")
        got = float(subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", made],
                                   capture_output=True, text=True).stdout or 0)
        with open(made, "rb") as a, open(out, "wb") as b:
            b.write(a.read())
    ok = abs(got - frames / FPS) <= 0.2
    print("  %s  film is %.1f s, %.1f MB: %s" % ("ok  " if ok else "MISS", got, os.path.getsize(out) / 1e6, out))
    return not ok


def pairs(items, what, turn=str):
    out = {}
    for x in items:
        k, eq, v = x.partition("=")
        try:
            out[k] = turn(v)
        except ValueError:
            eq = ""
        if not eq or not v:
            sys.exit("Stopped: %s needs NAME=VALUE, not %s" % (what, x))
    return out


def seconds(v):
    n = float(v)
    if not 0 <= n < 600:
        raise ValueError
    return n


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("script")
    ap.add_argument("out", nargs="?")
    for k in ("frame", "voice", "at", "seconds"):
        ap.add_argument("--" + k, action="append", default=[])
    ap.add_argument("--pace", type=float, default=2.2)
    ap.add_argument("--beat", type=float, default=1.5)
    ap.add_argument("--target")
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args(argv)
    if not 1 <= a.pace <= 5 or not 0 <= a.beat <= 10:
        sys.exit("Stopped: --pace is 1 to 5 words a second, and --beat 0 to 10 seconds")
    global PACE, BEAT
    PACE, BEAT = a.pace, a.beat
    if not a.check:
        if not a.out or not a.out.endswith(".mp4"):
            sys.exit("Stopped: name the film to write, ending in .mp4, or use --check")
        where = os.path.relpath(os.path.realpath(a.out), os.path.realpath(ROOT)).split(os.sep)[0]
        if where in ("assets", "episodes"):
            sys.exit("Stopped: a rough cut is a working file, so it doesn't go in %s/" % where)
    shots = read_script(a.script)
    ids, parts = {s["id"] for s in shots}, {w for s in shots for w, _ in s["lines"]}
    frame, voice = pairs(a.frame, "--frame"), pairs(a.voice, "--voice")
    at, secs = pairs(a.at, "--at", seconds), pairs(a.seconds, "--seconds", seconds)
    for what, given, known in (("--frame", frame, ids), ("--at", at, ids), ("--seconds", secs, ids), ("--voice", voice, parts)):
        if set(given) - known:
            sys.exit("Stopped: %s names %s, which isn't in the script" % (what, ", ".join(sorted(set(given) - known))))
    unknown = set(voice.values()) - voices_here() if voice else set()
    if unknown:   # say would quietly use another voice
        sys.exit("Stopped: this Mac has no voice called %s" % ", ".join(sorted(unknown)))
    for k, f in frame.items():
        if not os.path.isfile(f):
            sys.exit("Stopped: Shot %s's picture isn't there: %s" % (k, f))
    for s in shots:
        s["secs"] = secs.get(s["id"], s["secs"])
    unclear = [s["id"] for s in shots if s["secs"] is None]
    if unclear:
        sys.exit("Stopped: no single length for Shot %s. Give each one with --seconds" % ", ".join(unclear))
    none = [s["id"] for s in shots if not s["secs"]]
    if none:
        sys.exit("Stopped: Shot %s is 0 seconds long. Give it a length, or take it out of the script" % ", ".join(none))
    target = None
    if a.target:
        try:
            target = [float(x) for x in a.target.split(":")]      # a whole episode can be longer than any one shot may be
            assert len(target) == 2 and 0 <= target[0] <= target[1]
        except (ValueError, AssertionError):
            sys.exit("Stopped: --target needs two numbers, like 60:80")
    total = plan(shots, voice, at)
    bad = report(shots, total, target)
    if not a.check:
        bad += film(shots, total, frame, a.out)
    return bad


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
