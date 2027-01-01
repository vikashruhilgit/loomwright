#!/usr/bin/env python3
"""Tests rough_cut.py on an invented script, with made-up voices of known length and then the Mac's own.

  python3 tests/film/test_rough.py
"""
import contextlib
import io
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "film"))
import cv2
import numpy as np
import rough_cut

fails = 0
SCRIPT = """# Invented

**[Shot 1 — THE LAMP, 3 s]**
* *Action:* A lamp burns.

**[Shot 2 — ADA, 6 s]**
* *Action:* Ada looks up.
**ADA:** One two. (beat) Three.
**BEN** *(off screen)*: Four.

**[Shot 3A — THE DOOR | 2 s clip, 4 s in the edit]**
**BEN** *(quietly)*:
Five six.

---
**NOTE:** not a line
"""


def say(ok, text):
    global fails
    fails += not ok
    print("%s  %s" % ("ok  " if ok else "FAIL", text))


def run(*args):
    buf = io.StringIO()
    try:
        with contextlib.redirect_stdout(buf):
            bad = rough_cut.main(list(args))
    except SystemExit as e:
        return "stop", str(e.code)
    return bad, buf.getvalue()


def sound(path):
    """When sound starts and stops in a film, in seconds."""
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-ac", "1", "-ar", "8000", "-f", "s16le", "-"], capture_output=True).stdout
    a = np.abs(np.frombuffer(raw, np.int16).astype(int))
    loud = np.array([a[i:i + 160].max() > 1000 for i in range(0, len(a) - 160, 160)]).astype(int)
    edge = np.flatnonzero(np.diff(np.r_[0, loud, 0])) * 0.02
    return list(zip(edge[::2], edge[1::2]))


real = rough_cut.speak
tone = lambda words, voice: (9000 * np.sin(np.arange(int(rough_cut.RATE * 0.5 * len(words.split()))) * 0.12)).astype(np.int16)

with tempfile.TemporaryDirectory() as d:
    path, out, pic = (os.path.join(d, n) for n in ("s.md", "o.mp4", "p.png"))

    def write(text):
        with open(path, "w") as f:
            f.write(text)
        return path

    write(SCRIPT)
    cv2.imwrite(pic, np.full((90, 160, 3), (0, 0, 255), np.uint8))
    s = rough_cut.read_script(path)
    say([x["id"] for x in s] == ["1", "2", "3A"], "three shots found")
    say([x["secs"] for x in s] == [3, 6, 4], "lengths read, and the edit's length wins over the clip's")
    say(s[1]["lines"] == [("ADA", ["One two.", 1.5, "Three."]), ("BEN", ["Four."])], "lines and the beat read, stage notes dropped")
    say(s[2]["lines"] == [("BEN", ["Five six."])], "words on the next line read, and notes after the rule ignored")

    rough_cut.speak = tone
    bad, text = run(path, out, "--frame", "1=" + pic, "--target", "12:14")
    say(bad == 0, "a script that fits passes")
    got, want = sound(out), [(4, 5), (6.5, 7), (7.6, 8.1), (10, 11)]
    say(len(got) == 4 and all(abs(a - b) < 0.08 for g, w in zip(got, want) for a, b in zip(g, w)),
        "sound in the film is where it was planned: %s" % ", ".join("%.2f-%.2f" % g for g in got))
    cap = cv2.VideoCapture(out)
    fr = []
    while True:
        ok, f = cap.read()
        if not ok:
            break
        fr.append(f)
    say(abs(len(fr) / rough_cut.FPS - 13) < 0.1, "film is %.2f s for a 13 s script" % (len(fr) / rough_cut.FPS))
    red = [f[300, 640, 2] > 200 and f[300, 640, 0] < 60 for f in fr]
    say(all(red[:36]) and not any(red[36:]), "the picture shows for exactly Shot 1's 3 s")
    say(fr[54][760:800].max() > 200 and fr[20][760:800].max() < 60, "words are on screen while spoken, and not before")

    say(run(path, "--check", "--at", "2=2.6")[0] == 1, "a line that runs past its shot is a miss")
    say("runs 0.7 s past" in run(path, "--check", "--at", "2=2.6")[1], "  and it says by how much")
    say(run(path, "--check", "--target", "20:30")[0] == 1, "a film outside its target is a miss")
    os.remove(out)
    run(path, "--check")
    say(not os.path.exists(out), "--check writes no film")

    rough_cut.speak = lambda words, voice: tone("x", voice)
    s = rough_cut.read_script(path)
    rough_cut.plan(s, {}, {})
    say(abs(s[2]["ends"] - (1 + 2 / 2.2)) < 0.01, "a voice that rushes still gets 2.2 words a second in the plan")
    text = run(path, "--check", "--pace", "4", "--beat", "1")[1]
    say("Shot 2, 2.5 to 3.0 s (film 5.5 to 6.0)  ADA: Three." in text, "--pace and --beat set each line's exact start and end")
    run(path, "--check")
    say(run(path, "--check", "--target", "300:1500")[0] == 1, "an episode's usual length is a target like any other")

    started, honest = [], subprocess.Popen                       # a picture that turns out to be broken, halfway through
    bad_pic = os.path.join(d, "bad.png")
    with open(bad_pic, "w") as f:
        f.write("not a picture")
    rough_cut.subprocess.Popen = lambda *a, **k: started.append(honest(*a, **k)) or started[-1]
    try:
        run(path, out, "--frame", "2=" + bad_pic)
        stopped = False
    except OSError:
        stopped = True
    finally:
        rough_cut.subprocess.Popen = honest
    ours = [p for p in started if p.args[0] == "ffmpeg"]
    say(stopped and len(ours) == 1 and ours[0].stdin.closed and ours[0].returncode is not None, "a frame that fails doesn't leave ffmpeg waiting")
    run(path, "--check")
    say(rough_cut.PACE == 2.2 and rough_cut.BEAT == 1.5, "  and the next run goes back to the defaults")
    say(run(path, "--check", "--pace", "0")[0] == "stop", "a pace of nothing is refused")
    rough_cut.speak = tone

    for name, args, word in (("an unknown shot", ["--at", "9=1"], "isn't in the script"), ("an unknown part", ["--voice", "ADDA=Fred"], "isn't in the script"),
                             ("a missing picture", ["--frame", "1=nope.png"], "isn't there"), ("a word for a number", ["--at", "2=soon"], "NAME=VALUE"),
                             ("a backwards target", ["--target", "80:60"], "two numbers")):
        r = run(path, "--check", *args)
        say(r[0] == "stop" and word in r[1], "%s is refused" % name)
    r = run(path, os.path.join(rough_cut.ROOT, "assets", "x.mp4"))
    say(r[0] == "stop" and "assets" in r[1], "it won't write into assets/")
    r = run(write(SCRIPT.replace("LAMP, 3 s", "LAMP, 3 s + 2 s insert")), "--check")
    say(r[0] == "stop" and "Shot 1" in r[1], "a heading with two lengths is refused, not guessed")
    say(run(path, "--check", "--seconds", "1=5")[0] == 0, "  and --seconds settles it")
    r = run(write(SCRIPT.replace("Five six.", "")), "--check")
    say(r[0] == "stop" and "no words" in r[1], "a line with no words is refused")
    r = run(write(SCRIPT.replace("Shot 3A", "Shot 2")), "--check")
    say(r[0] == "stop" and "twice" in r[1], "a repeated shot number is refused")

    rough_cut.speak = real
    lengths, honest = [2, 1, 2], rough_cut.once
    rough_cut.once = lambda words, voice: np.full(rough_cut.RATE * lengths.pop(), 5000, np.int16)
    n = len(real("one two three four five six", None)) / rough_cut.RATE
    say(not lengths and abs(n - 6 / 2.2) < 0.1, "a reading that lost its end is thrown out, and the whole one is stretched to pace")
    rough_cut.once = honest
    n = len(real("My first day, I ran all the way back to the station.", None)) / rough_cut.RATE
    say(abs(n - 12 / 2.2) < 0.2, "12 real words take %.1f s, which is 2.2 a second" % n)
    keep, rough_cut.count = rough_cut.count, lambda w: 60
    try:
        real("One.", None)
        cut = False
    except SystemExit as e:
        cut = "cut this line short" in str(e.code)
    rough_cut.count = keep
    say(cut, "a reading that stops early is refused")
    write(SCRIPT)
    r = run(path, "--check", "--seconds", "1=0")
    say(r[0] == "stop" and "0 seconds long" in r[1], "a shot of 0 seconds is refused, and the message says so")
    write(SCRIPT)
    r = run(path, "--check", "--voice", "ADA=Nobody Atall")
    say(r[0] == "stop" and "no voice" in r[1], "a voice this Mac doesn't have is refused")

print("\n%d failed" % fails)
sys.exit(1 if fails else 0)
