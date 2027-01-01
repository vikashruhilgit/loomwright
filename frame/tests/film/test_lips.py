#!/usr/bin/env python3
"""Tests lip_check.py on made-up voices and mouths whose answer is known.

  python3 tests/film/test_lips.py
"""
import contextlib
import io
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "film"))
import numpy as np
import lip_check

RATE, FPS = 16000, 24
rng = np.random.default_rng(3)
fails = 0


def say(ok, text):
    global fails
    fails += not ok
    print("%s  %s" % ("ok  " if ok else "FAIL", text))


def voice(*lines, seconds=6, noise=0.004):
    """A buzz at a voice's pitch during each line, over steady noise."""
    t = np.arange(seconds * RATE) / RATE
    x = rng.normal(0, noise, len(t))
    buzz = sum(np.sin(2 * np.pi * 160 * k * t) / k for k in range(1, 8)) * 0.08
    for s, e in lines:
        x += buzz * ((t >= s) & (t < e))
    return x


T = np.arange(6 * FPS) / FPS


def person(*talks, rest=0.2, eyes=60, yaw=0.0, jitter=0.05, seen=(0, 6)):
    """A mouth that opens and shuts five times a second while talking and otherwise rests."""
    o = np.full(len(T), float(rest)) + rng.normal(0, jitter, len(T))
    for s, e in talks:
        m = (T >= s) & (T <= e)
        o[m] += 1.5 * (1 - np.cos(2 * np.pi * 5 * (T[m] - s)))
    rows = np.stack([T, o, np.full(len(T), float(eyes)), np.full(len(T), float(yaw))], 1)
    return rows[(T >= seen[0]) & (T <= seen[1])]


def run(people, x, *args):
    keep = lip_check.mouths, lip_check.sound
    lip_check.mouths, lip_check.sound = (lambda p: (T, people)), (lambda p: (x, RATE))
    buf = io.StringIO()
    try:
        with contextlib.redirect_stdout(buf):
            bad = lip_check.main(["made-up"] + list(args))
    finally:
        lip_check.mouths, lip_check.sound = keep
    return bad, buf.getvalue()


A, B = (1.0, 1.9), (3.2, 5.2)
two = voice(A, B)
got = lip_check.find_lines(two, RATE)
say(len(got) == 2 and all(abs(g - w) < 0.1 for p, q in zip(got, (A, B)) for g, w in zip(p, q)), "two lines found where they are: %s" % got)
say(len(lip_check.find_lines(voice((1, 1.6), (1.8, 2.5)), RATE)) == 1, "a gap of 0.2 s is inside one line")
say(lip_check.find_lines(voice(), RATE) == [], "plain noise is not a line")
hiss = voice()
hiss[RATE:2 * RATE] += rng.normal(0, 0.1, RATE)
say(lip_check.find_lines(hiss, RATE) == [], "a loud hiss, like pouring tea, is not a line")

say(run([person(A, B)], two)[0] == 0, "talking through both lines passes")
bad, text = run([person(A)], two)
say(bad == 1 and "MISS    line 2" in text, "a second line over a shut mouth is a miss, and only that line")
say(run([person(rest=5)], two)[0] == 2, "a mouth held open but still is a miss")
say(run([person(A, (3.2, 4.2))], two)[0] == 1, "a mouth that stops halfway through a line is a miss")
say(run([person(A, B, rest=1, jitter=0.02)], two, "--lines", "on,on")[0] == 0, "--lines on,on passes when both are spoken")
say(run([person(A)], two, "--lines", "on,off")[0] == 0, "an off-screen line may play over a still mouth")
say(run([person(A, B)], two, "--lines", "on,off")[0] == 1, "a mouth moving to an off-screen line is a miss")
say(run([person(A, B)], two, "--lines", "on")[0] == 1, "one line too many is a miss")
say(run([person(), person(A, B)], two)[0] == 0, "with two people, one of them talking is enough")
say(run([], two)[0] == 2, "nobody in view is a miss")
say(run([], two, "--lines", "off,off")[0] == 0, "nobody in view is fine for off-screen lines")
say(run([person(A, (4, 4.5))], voice((4, 4.5)), "--say", "1.0-1.9")[0] == 0, "--say checks the time it is given")
for name, p in (("a tiny face", person(eyes=15)), ("a face turned away", person(yaw=1.2)), ("a face lost halfway", person(seen=(0, 4)))):
    bad, text = run([p], two)
    say(bad == 2 and "UNSURE" in text, "%s is UNSURE, never a pass" % name)
bad, text = run([person(A)], voice())
say(bad == 1 and "UNSURE" in text, "a clip with no line is UNSURE, never a pass")

print("\n%d failed" % fails)
sys.exit(1 if fails else 0)
