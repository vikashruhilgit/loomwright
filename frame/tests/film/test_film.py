#!/usr/bin/env python3
"""Tests the editing and measuring tool on made-up clips.

  python3 tests/film/test_film.py
"""
import contextlib
import io
import json
import os
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "film"))
import film

fails = 0


def say(ok, text, more=""):
    global fails
    fails += not ok
    print("%s  %s%s" % ("ok  " if ok else "FAIL", text, "\n" + more if not ok and more else ""))


def go(*args):
    """What it printed, and how it ended: 0, 1, or the words it stopped with."""
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        try:
            end = int(bool(film.main(list(args))))
        except SystemExit as e:
            end = str(e.code)
    return out.getvalue(), end


with tempfile.TemporaryDirectory() as d:
    make = lambda *a: film.ffmpeg(*a)
    at = lambda n: os.path.join(d, n)
    make("-f", "lavfi", "-i", "testsrc2=s=1280x720:r=30:d=3", "-f", "lavfi", "-i", "sine=f=300:d=3", "-shortest", at("move.mp4"))
    make("-f", "lavfi", "-i", "color=c=0x806040:s=1280x720:r=24:d=3", at("held.mp4"))
    make("-f", "lavfi", "-i", "color=c=0x806040:s=640x480", "-frames:v", 1, at("still.png"))
    make("-f", "lavfi", "-i", "color=c=0x8090ff:s=1920x1080", "-frames:v", 1, at("cold.png"))
    make("-f", "lavfi", "-i", "anoisesrc=d=1:a=0.3:c=pink", at("line.wav"))
    make("-f", "lavfi", "-i", "sine=f=200:d=9", "-af", "volume=0.6", at("music.wav"))
    make("-i", at("move.mp4"), "-vf", "eq=brightness='if(eq(n,40),0.4,0)':eval=frame", "-an", at("blink.mp4"))
    make("-i", at("move.mp4"), "-i", at("cold.png"), "-filter_complex", "[1]scale=1280:720[c];[0][c]overlay=enable='gte(t,1.5)'", "-an", at("jump.mp4"))
    make("-i", at("move.mp4"), "-vf", "fps=12,fps=24", "-an", at("twos.mp4"))
    good = {"format": "youtube", "fps": 24, "pictures": [
        {"shot": "1", "file": at("move.mp4"), "in": 0.5, "out": 2.5, "sound": -20}, {"shot": "2", "file": at("still.png"), "out": 2, "fit": "crop"}, {"shot": "3", "file": at("move.mp4"), "out": 1}],
        "sound": [{"file": at("line.wav"), "at": 2.5, "role": "dialogue"}, {"file": at("music.wav"), "at": 0, "role": "music", "gain": -6}], "subtitles": at("s.srt")}

    def edit(**k):
        with open(at("e.json"), "w") as f:
            json.dump(dict(good, **k), f)
        return at("e.json")

    def subs(t):
        with open(at("s.srt"), "w") as f:
            f.write(t)

    subs("1\n00:00:02,500 --> 00:00:03,900\nThe train is late.\n")
    text, end = go("cut", edit(), at("film.mp4"))
    say(end == 0 and "5.0 s" in text, "a good edit becomes a film that passes", text + str(end))
    say("loudness -14" in text or "loudness -13" in text, "its loudness lands on the target", text)
    say("Shot 2 is 640x480, enlarged" in text and "nothing moves from" in text, "it points at the enlarged, still shot", text)
    v, a, long = film.probe(at("film.mp4"))
    say((v["width"], v["height"], a["sample_rate"]) == (1920, 1080, "48000") and abs(long - 5) < 0.1, "right size, sound and length")
    # the music alone, before and during the line
    def music(sound):
        film.mix(film.load_edit(edit(sound=sound)), at("mix.wav"))
        make("-i", at("mix.wav"), "-af", "atrim=2.8:3.4,asetpts=PTS-STARTPTS,bandpass=f=200:w=20,volumedetect", at("band.wav"))
        return float(film.re.search(r"mean_volume: (-?[\d.]+)", film.ffmpeg("-i", at("band.wav"), "-af", "volumedetect", "-f", "null", "-"))[1])
    say(music(good["sound"]) < music(good["sound"][1:]) - 4, "the music drops while somebody speaks")
    edit()
    make("-i", at("film.mp4"), "-map", "0:v", "-c", "copy", at("mute.mp4"))
    say(go("check", at("mute.mp4"), "--edit", at("e.json"))[1] == 1, "a film that lost its sound is a MISS")
    make("-i", at("film.mp4"), "-t", 3, "-c", "copy", at("short.mp4"))
    say(go("check", at("short.mp4"), "--edit", at("e.json"))[1] == 1, "a film that lost its end is a MISS")
    say(go("check", at("film.mp4"), "--format", "vertical")[0].count("LOOK") >= 1, "a wide film sent as vertical needs a look")
    say(go("check", at("film.mp4"), "--format", "broadcast_eu")[1] == 1, "online loudness fails the broadcast rule")
    make("-i", at("film.mp4"), "-af", "volume=0", "-c:v", "copy", at("silent.mp4"))
    say("silent all the way" in go("check", at("silent.mp4"))[0], "a silent track is a MISS")

    for what, bad, words in (
            ("a missing file", {"pictures": [{"file": "nothing.mp4"}]}, "isn't there"),
            ("a clip used past its end", {"pictures": [{"file": at("move.mp4"), "out": 9}]}, "only 3.0"),
            ("a still with no length", {"pictures": [{"file": at("still.png")}]}, "needs 'out'"),
            ("an unknown word", {"music": 1}, "don't know"),
            ("an unknown format", {"format": "imax"}, "format has to be"),
            ("a line past the end", {"sound": [{"file": at("line.wav"), "at": 4.8, "role": "dialogue"}]}, "past the end"),
            ("a fix that isn't a colour fix", {"pictures": [{"file": at("move.mp4"), "adjust": "movie=x"}]}, "adjust can only"),
            ("a sound with no role", {"sound": [{"file": at("line.wav")}]}, "a role"),
            ("words for a number", {"fps": "fast"}, "has to be a number")):
        end = go("cut", edit(**bad), at("no.mp4"))[1]
        say(words in str(end) and not os.path.exists(at("no.mp4")), "refused: " + what, str(end))
    subs("1\n00:00:02,000 --> 00:00:09,000\nPast the end.\n")
    say(go("cut", edit(), at("no.mp4"))[1] == 1 and not os.path.exists(at("no.mp4")), "refused: a subtitle past the end")
    subs("1\n00:00:01,000 --> 00:00:02,000\nThis one line is much too long for anybody to read in time.\n")
    film.misses, out = 0, io.StringIO()
    with contextlib.redirect_stdout(out):
        film.subtitles(at("s.srt"), 5)
    say("too big" in out.getvalue() and "too quick" in out.getvalue(), "a long, quick subtitle needs a look")

    look = lambda n, *x: go("clip", at(n), *x)[0]
    say("LOOK" not in look("move.mp4"), "a moving clip has no faults", look("move.mp4"))
    say("nothing moves from" in look("held.mp4"), "a frozen clip is found")
    say("flickers at 1.33" in look("blink.mp4"), "one bright frame is found", look("blink.mp4"))
    say("jumps" in look("jump.mp4") and "1.5" in look("jump.mp4"), "a hidden cut is found", look("jump.mp4"))
    say("too smooth" in look("move.mp4", "--style", "anime") and "too smooth" not in look("twos.mp4", "--style", "anime"), "anime on twos is right, and smooth anime needs a look", look("twos.mp4", "--style", "anime"))
    text = go("match", edit(pictures=[{"shot": n, "file": at(f), "out": 1, "scene": "a"} for n, f in (("1", "still.png"), ("2", "still.png"), ("3", "cold.png"))], sound=[]))[0]
    say("LOOK  Shot 3" in text and "LOOK  Shot 1" not in text, "the shot in the wrong colour is found", text)

print("%d failed" % fails)
sys.exit(bool(fails))
