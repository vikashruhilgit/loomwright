#!/usr/bin/env python3
"""Puts a finished film together and measures it. Works for any story.

  frame tool film cut    EDIT.json OUT.mp4            join the shots, mix the sound, set the loudness, write the film
  frame tool film check  FILM.mp4 [--edit EDIT.json] [--format youtube]     measure a finished film
  frame tool film clip   CLIP.mp4 [--style anime]     look for faults in one generated clip: frozen, flickering, hidden cuts
  frame tool film match  EDIT.json                    which shots are lighter, warmer or more colourful than their scene

EDIT.json:
  {"format": "youtube", "fps": 24, "grain": 0,
   "pictures": [{"shot": "1", "file": "a.mp4", "in": 0.5, "out": 4, "scene": "night", "fit": "pad", "adjust": "eq=contrast=1.05", "sound": -6}],
   "sound": [{"file": "line1.wav", "at": 1.2, "role": "dialogue", "gain": 0, "in": 0, "out": 2.5, "fade": 0.05}],
   "subtitles": "subs.srt"}

file       a clip or a still, from the project's top folder. A still needs "out", its length in seconds
sound      in "pictures": keep the clip's own sound, at this many dB. Leave it out and the clip is silent
role       dialogue, effects, ambience or music. Music drops by itself while somebody speaks
fit        "pad" (default) adds bars, "crop" fills the frame and cuts the edges
adjust     a colour fix for that shot: eq, colorbalance or curves, as ffmpeg writes them

MISS breaks an official rule or your own plan, and exits 1. LOOK needs eyes: it may be fine, such as a held pose. Neither says the film is good.
Formats and where each number comes from: formats.json, beside this file
"""
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
import cv2
import numpy as np

ROOT = os.environ.get("FRAME_PROJECT") or os.getcwd()      # the person's project. Frame's own files sit beside this one
RATE = 48000
STILL = (".png", ".jpg", ".jpeg", ".webp")
ROLES = ("dialogue", "effects", "ambience", "music")
FIX = re.compile(r"(eq|colorbalance|curves)=[\w=:.,/' +-]+$")
OFF = {"light": 12, "colour": 18, "warmth": 14}      # guesses: how far a shot may sit from its scene before it needs a look
BURIED = 28                                          # dB (guess)
FROZEN, FLASH = 0.7, 6.0                             # seconds without movement; brightness jump and back, 0 to 255 (guesses)
misses = 0


def say(kind, text):
    global misses
    misses += kind == "MISS"
    print("%-5s %s" % (kind, text))


def stop(text):
    sys.exit("Stopped: " + text)


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        stop("ffmpeg couldn't do that. " + r.stderr.strip()[-600:])
    return r.stderr


def ffmpeg(*args):
    return run(["ffmpeg", "-hide_banner", "-nostdin", "-y"] + [str(a) for a in args])


def probe(path):
    if not os.path.isfile(path):
        stop("%s isn't there" % path)
    r = subprocess.run(["ffprobe", "-v", "error", "-show_streams", "-show_format", "-of", "json", path], capture_output=True, text=True)
    if r.returncode:
        stop("%s can't be read: %s" % (path, r.stderr.strip()[-200:]))
    d = json.loads(r.stdout)
    pick = lambda k: next((s for s in d["streams"] if s["codec_type"] == k), None)
    return pick("video"), pick("audio"), float(d["format"].get("duration") or 0)


def rate_of(v):
    a, b = (v.get("avg_frame_rate") or "0/1").split("/")
    return float(a) / float(b) if float(b) else 0.0


def formats():
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "formats.json")) as f:
        return json.load(f)


def number(d, k, where, default=None, low=None):
    v = d.get(k, default)
    if v is default:
        return default
    if isinstance(v, bool) or not isinstance(v, (int, float)) or (low is not None and v < low):
        stop("%s: '%s' has to be a number%s" % (where, k, "" if low is None else ", %g or more" % low))
    return v


def load_edit(path):
    """The edit list, checked before anything is made."""
    try:
        with open(path) as f:
            e = json.load(f)
    except (OSError, ValueError) as err:
        stop("can't read the edit list: %s" % err)
    known = formats()["formats"]
    odd = set(e) - {"note", "format", "fps", "grain", "pictures", "sound", "subtitles"}
    if odd:
        stop("the edit list has a word I don't know: %s" % ", ".join(sorted(odd)))
    if e.get("format") not in known:
        stop("format has to be one of: " + ", ".join(known))
    fps = number(e, "fps", "edit list", 24, 1)
    e["fps"], e["grain"] = fps, number(e, "grain", "edit list", 0, 0)
    if not e.get("pictures"):
        stop("the edit list has no pictures")
    t = 0
    for i, p in enumerate(e["pictures"], 1):
        where = "picture %d" % i
        odd = set(p) - {"shot", "file", "in", "out", "scene", "fit", "adjust", "sound", "note"}
        if odd or not p.get("file"):
            stop("%s: %s" % (where, "a word I don't know: " + ", ".join(sorted(odd)) if odd else "no file"))
        p["path"], p["still"] = os.path.join(ROOT, p["file"]), p["file"].lower().endswith(STILL)
        a, b = number(p, "in", where, 0, 0), number(p, "out", where, None, 0)
        if not os.path.isfile(p["path"]):
            stop("%s isn't there: %s" % (where, p["file"]))
        if p["still"]:
            if b is None:
                stop("%s is a still, so it needs 'out', its length in seconds" % where)
            if "sound" in p:
                stop("%s is a still, so it has no sound of its own" % where)
        else:
            v, au, long = probe(p["path"])
            b = long if b is None else b
            if b > long + 0.05:
                stop("%s ends at %.2f s, but the clip is only %.2f s long" % (where, b, long))
            if number(p, "sound", where) is not None and not au:
                stop("%s has no sound to keep" % where)
        if p.get("fit", "pad") not in ("pad", "crop"):
            stop("%s: fit is pad or crop" % where)
        if p.get("adjust") and not FIX.match(p["adjust"]):
            stop("%s: adjust can only use eq, colorbalance or curves" % where)
        p["frames"] = round((b - a) * fps)
        if p["frames"] < 1:
            stop("%s has no length" % where)
        p["a"], p["start"] = a, t / fps
        t += p["frames"]
    e["seconds"] = t / fps
    for i, s in enumerate(e.get("sound", []), 1):
        where = "sound %d" % i
        odd = set(s) - {"file", "at", "role", "gain", "in", "out", "fade", "note"}
        if odd or not s.get("file") or s.get("role") not in ROLES:
            stop("%s: %s" % (where, "a word I don't know: " + ", ".join(sorted(odd)) if odd else "needs a file, and a role: " + ", ".join(ROLES)))
        for k, d, low in (("at", 0, 0), ("in", 0, 0), ("out", None, 0), ("gain", 0, None), ("fade", 0.02, 0)):
            s[k] = number(s, k, where, d, low)
        s["path"] = os.path.join(ROOT, s["file"])
        au, long = probe(s["path"])[1:]
        if not au:
            stop("%s has no sound in it: %s" % (where, s["file"]))
        s["out"] = min(long, s["out"]) if s["out"] is not None else long
        if s["out"] <= s["in"]:
            stop("%s has no length" % where)
        end = s["at"] + s["out"] - s["in"]
        if s["at"] >= e["seconds"]:
            stop("%s starts after the film ends" % where)
        if end > e["seconds"] + 0.05 and s["role"] == "dialogue":
            stop("%s is a line that runs %.1f s past the end of the film" % (where, end - e["seconds"]))
    if e.get("subtitles") and not os.path.isfile(os.path.join(ROOT, e["subtitles"])):
        stop("the subtitles aren't there: %s" % e["subtitles"])
    return e


# ---------------------------------------------------------------- joining and mixing

def picture_part(p, e, f, out):
    W, H = f["size"]
    if p.get("fit") == "crop":
        size = "scale=%d:%d:force_original_aspect_ratio=increase:flags=lanczos,crop=%d:%d" % (W, H, W, H)
    else:
        size = "scale=%d:%d:force_original_aspect_ratio=decrease:flags=lanczos,pad=%d:%d:(ow-iw)/2:(oh-ih)/2" % (W, H, W, H)
    chain = "%s,setsar=1%s%s,scale=out_color_matrix=bt709:out_range=tv,format=yuv420p" % (
        size, "," + p["adjust"] if p.get("adjust") else "", ",noise=alls=%g:allf=t" % e["grain"] if e["grain"] else "")
    if p["still"]:
        src = ["-loop", "1", "-framerate", e["fps"], "-i", p["path"]]
    else:                                                        # the last frame is held if rounding asks for one more than there is
        src, chain = ["-ss", p["a"], "-i", p["path"]], "fps=%g,tpad=stop_mode=clone:stop_duration=1,%s" % (e["fps"], chain)
    ffmpeg(*src, "-an", "-vf", chain, "-frames:v", p["frames"], "-r", e["fps"], "-c:v", "libx264", "-preset", "fast", "-crf", "12",
           "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", out)


def mix(e, out):
    """Every sound at its place, with the music under the talking. Returns False if the film is silent."""
    parts = list(e.get("sound", []))
    for p in e["pictures"]:
        if p.get("sound") is not None:
            parts.append({"path": p["path"], "at": p["start"], "role": "effects", "gain": p["sound"], "in": p["a"], "out": p["a"] + p["frames"] / e["fps"], "fade": 0.02})
    if not parts:
        return False
    args, chain, bus = [], [], {r: [] for r in ROLES}
    for i, s in enumerate(parts):
        args += ["-i", s["path"]]
        long = s["out"] - s["in"]
        fade = min(s["fade"], long / 2)
        chain.append("[%d:a]atrim=%g:%g,asetpts=PTS-STARTPTS,aresample=%d,aformat=channel_layouts=stereo,volume=%gdB,afade=t=in:d=%g,afade=t=out:st=%g:d=%g,adelay=%d:all=1[s%d]" % (
            i, s["in"], s["out"], RATE, s["gain"], fade, long - fade, fade, round(s["at"] * 1000), i))
        bus[s["role"]].append("[s%d]" % i)
    live = []
    for r in ROLES:
        if bus[r]:
            chain.append("%samix=inputs=%d:normalize=0:duration=longest,apad,atrim=0:%g[%s]" % ("".join(bus[r]), len(bus[r]), e["seconds"], r))
            live.append(r)
    if "music" in live and "dialogue" in live:
        chain.append("[dialogue]asplit=2[talk][key];[music][key]sidechaincompress=threshold=0.03:ratio=6:attack=30:release=500[under]")
        live = ["talk" if r == "dialogue" else "under" if r == "music" else r for r in live]
    chain.append("%samix=inputs=%d:normalize=0:duration=longest[mix]" % ("".join("[%s]" % r for r in live), len(live)))
    ffmpeg(*args, "-filter_complex", ";".join(chain), "-map", "[mix]", "-c:a", "pcm_f32le", "-ar", RATE, out)
    return True


def buried(e):
    """Sounds so far under the loudest one that nobody will hear them."""
    rows = []
    for i, s in enumerate(e.get("sound", []), 1):
        got = re.search(r"mean_volume: (-?[\d.]+)", ffmpeg("-ss", s["in"], "-t", s["out"] - s["in"], "-i", s["path"], "-map", "0:a:0", "-af", "volumedetect", "-f", "null", "-"))
        rows.append((i, s["file"], float(got[1]) + s["gain"] if got else -99))
    top = max([r[2] for r in rows], default=0)
    for i, f, v in rows:
        if v < top - BURIED:
            say("LOOK", "sound %d, %s, is %.0f dB under the loudest one, so it may not be heard" % (i, f, top - v))


def loudness(path):
    """Integrated loudness and true peak. None if it's silent."""
    text = ffmpeg("-i", path, "-map", "0:a:0", "-af", "ebur128=peak=true", "-f", "null", "-").split("Summary:")[-1]
    got = [re.search(k, text) for k in (r"I:\s*(-?[\d.]+) LUFS", r"Peak:\s*(-?[\d.]+|-inf) dBFS")]
    if not got[0] or float(got[0][1]) <= -69 or not got[1] or got[1][1] == "-inf":
        return None
    return float(got[0][1]), float(got[1][1])


def level(src, f, out):
    """Loudness set in two passes: measured first, then moved as one, so quiet scenes stay quiet."""
    aim = "loudnorm=I=%g:TP=%g:LRA=20" % (f["loudness"], f["peak"] - 0.5)          # AAC can add a little to the peak
    text = ffmpeg("-i", src, "-af", aim + ":print_format=json", "-f", "null", "-")
    m = json.loads(text[text.rindex("{"):text.rindex("}") + 1])
    if m["input_i"] == "-inf" or float(m["input_i"]) < -70:
        stop("the sound mix is silent. Check the gains")
    ffmpeg("-i", src, "-af", aim + ":linear=true:measured_I=%(input_i)s:measured_TP=%(input_tp)s:measured_LRA=%(input_lra)s:measured_thresh=%(input_thresh)s:offset=%(target_offset)s" % m,
           "-c:a", "pcm_s24le", "-ar", RATE, out)


def cut(edit, out):
    e = load_edit(edit)
    f = formats()["formats"][e["format"]]
    if not out.endswith(".mp4") or os.path.relpath(os.path.realpath(out), os.path.realpath(ROOT)).split(os.sep)[0] in ("assets", "episodes"):
        stop("name a film ending in .mp4, outside assets/ and episodes/")
    if os.path.realpath(out) in {os.path.realpath(p["path"]) for p in e["pictures"]}:
        stop("that would write over one of the shots")
    if e.get("subtitles"):
        subtitles(os.path.join(ROOT, e["subtitles"]), e["seconds"])
        if misses:
            return
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    with tempfile.TemporaryDirectory() as d:
        names = []
        for i, p in enumerate(e["pictures"]):
            names.append("%s/%04d.mp4" % (d, i))
            picture_part(p, e, f, names[-1])
        with open(d + "/list.txt", "w") as h:
            h.writelines("file '%s'\n" % n for n in names)
        args, maps = ["-f", "concat", "-safe", "0", "-i", d + "/list.txt"], ["-map", "0:v"]
        if mix(e, d + "/mix.wav"):
            level(d + "/mix.wav", f, d + "/level.wav")
            args, maps = args + ["-i", d + "/level.wav"], maps + ["-map", "1:a", "-c:a", "aac", "-b:a", "384k"]
        if e.get("subtitles"):
            maps += ["-map", "%d:s" % args.count("-i"), "-c:s", "mov_text", "-metadata:s:s:0", "language=eng"]
            args += ["-i", os.path.join(ROOT, e["subtitles"])]
        gop = max(1, round(e["fps"] / 2))
        ffmpeg(*args, *maps, "-c:v", "libx264", "-preset", "slow", "-profile:v", "high", "-b:v", "%gM" % f["mbps"], "-maxrate", "%gM" % (f["mbps"] * 1.5), "-bufsize", "%gM" % (f["mbps"] * 2),
               "-g", gop, "-bf", 2, "-flags", "+cgop", "-pix_fmt", "yuv420p", "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
               "-t", e["seconds"], "-movflags", "+faststart", d + "/film.mp4")
        with open(d + "/film.mp4", "rb") as a, open(out, "wb") as b:
            b.write(a.read())
    for p in e["pictures"]:
        v = probe(p["path"])[0]
        if v["width"] < f["size"][0] * 0.99 and v["height"] < f["size"][1] * 0.99:
            say("LOOK", "Shot %s is %dx%d, enlarged to fit %dx%d, so it may look soft" % (p.get("shot", "?"), v["width"], v["height"], *f["size"]))
    buried(e)
    say("ok", "%d shots, %.1f s, %.1f MB: %s" % (len(e["pictures"]), e["seconds"], os.path.getsize(out) / 1e6, out))
    check(out, edit, None)


# ---------------------------------------------------------------- measuring

def spans(text, name):
    """Start and end of every stretch a detector reported. An open one runs to the end."""
    a = [float(x) for x in re.findall(name + r"_start: ?(-?[\d.]+)", text)]
    b = [float(x) for x in re.findall(name + r"_end: ?(-?[\d.]+)", text)]
    return [(s, b[i] if i < len(b) else None) for i, s in enumerate(a)]


def times(rows, most=6):
    return ", ".join("%.1f to %s s" % (a, "the end" if b is None else "%.1f" % b) for a, b in rows[:most]) + (" and %d more" % (len(rows) - most) if len(rows) > most else "")


def lead_atoms(path):
    """True if the index comes before the pictures, so a browser can start playing at once."""
    with open(path, "rb") as f:
        while True:
            h = f.read(8)
            if len(h) < 8:
                return False
            n, kind = int.from_bytes(h[:4], "big"), h[4:]
            if kind in (b"moov", b"mdat"):
                return kind == b"moov"
            n = int.from_bytes(f.read(8), "big") - 8 if n == 1 else n
            if n < 8:
                return False
            f.seek(n - 8, 1)


def subtitles(path, seconds):
    rule = formats()["subtitles"]
    with open(path, encoding="utf-8-sig") as f:
        text = f.read().strip()
    clock = lambda t: sum(float(x) * k for x, k in zip(t.replace(",", ".").split(":"), (3600, 60, 1)))
    last = 0
    for block in filter(None, re.split(r"\n\s*\n", text)):
        rows = block.split("\n")
        m = re.match(r"(\d+:\d+:\d+[,.]\d+) --> (\d+:\d+:\d+[,.]\d+)", rows[1] if len(rows) > 2 else "")
        if not m:
            say("MISS", "a subtitle isn't written properly: %s" % block[:60])
            continue
        a, b, words = clock(m[1]), clock(m[2]), rows[2:]
        n = "subtitle %s" % rows[0].strip()
        if a < last or b <= a or b > seconds + 0.05:
            say("MISS", "%s overlaps the one before, has no length, or runs past the film" % n)
        last = b
        if len(words) > rule["lines"] or max(map(len, words)) > rule["line"]:
            say("LOOK", "%s is too big: at most %d lines of %d letters" % (n, rule["lines"], rule["line"]))
        if b > a and sum(map(len, words)) / (b - a) > rule["per_second"]:
            say("LOOK", "%s is too quick to read: %.0f letters a second" % (n, sum(map(len, words)) / (b - a)))
        if b > a and not rule["shortest"] <= b - a <= rule["longest"]:
            say("LOOK", "%s is on screen for %.1f s" % (n, b - a))


def check(film, edit=None, name=None):
    e = load_edit(edit) if edit else None
    name = name or (e["format"] if e else "youtube")
    known = formats()["formats"]
    if name not in known:
        stop("format has to be one of: " + ", ".join(known))
    f = known[name]
    v, a, long = probe(film)
    if not v:
        stop("there is no picture in %s" % film)
    need = lambda k, good, text: say("ok" if good else "MISS" if k in f["official"] else "LOOK", text)
    need("video", v["codec_name"] == f["video"] and v.get("pix_fmt") == "yuv420p", "picture: %s, %s" % (v["codec_name"], v.get("pix_fmt")))
    need("shape", abs(v["width"] / v["height"] - f["size"][0] / f["size"][1]) < 0.01, "shape: %dx%d for %s, which is %dx%d" % (v["width"], v["height"], name, *f["size"]))
    if v["width"] < f["size"][0]:
        say("LOOK", "smaller than %s usually is" % name)
    if film.lower().endswith((".mp4", ".mov")):
        need("faststart", lead_atoms(film), "starts playing before it has all loaded" if lead_atoms(film) else "the file's index is at the end")
    if e:
        ok = abs(long - e["seconds"]) <= 0.1 and abs(rate_of(v) - e["fps"]) < 0.01
        say("ok" if ok else "MISS", "length %.2f s at %g frames a second, planned %.2f at %g" % (long, round(rate_of(v), 3), e["seconds"], e["fps"]))
    if not a:
        say("MISS" if e and (e.get("sound") or any(p.get("sound") is not None for p in e["pictures"])) else "LOOK", "there is no sound")
    else:
        need("audio", a["codec_name"] == f["audio"], "sound: %s" % a["codec_name"])
        need("rate", int(a["sample_rate"]) == f["rate"], "sound: %s samples a second, %d channels" % (a["sample_rate"], a["channels"]))
        got = loudness(film)
        if got is None:
            say("MISS", "the sound is silent all the way through")
        else:
            need("loudness", abs(got[0] - f["loudness"]) <= 1, "loudness %.1f LUFS, aiming for %g" % (got[0], f["loudness"]))
            need("peak", got[1] <= f["peak"] + 0.05, "loudest peak %.1f dBTP, at most %g" % (got[1], f["peak"]))
        quiet = spans(ffmpeg("-i", film, "-map", "0:a:0", "-af", "silencedetect=noise=-60dB:d=1", "-f", "null", "-"), "silence")
        if quiet:
            say("LOOK", "no sound at all from %s. Even quiet rooms have some" % times(quiet))
    text = ffmpeg("-i", film, "-an", "-vf", "blackdetect=d=0.1:pix_th=0.05,freezedetect=n=0.001:d=%g" % FROZEN, "-f", "null", "-")
    dark = [(float(x), float(y)) for x, y in re.findall(r"black_start:([\d.]+) black_end:([\d.]+)", text)]
    held = spans(text, "freeze")
    say("LOOK" if dark else "ok", "black screen from %s" % times(dark) if dark else "no black gaps")
    say("LOOK" if held else "ok", "nothing moves from %s. Right for a held still, wrong for a clip" % times(held) if held else "nothing is frozen")
    if e and e.get("subtitles"):
        subtitles(os.path.join(ROOT, e["subtitles"]), e["seconds"])


def clip(path, style):
    """Faults a script can see in one generated clip."""
    v, a, long = probe(path)
    if not v:
        stop("there is no picture in %s" % path)
    say("ok", "%dx%d, %.2f s, %g frames a second, %s" % (v["width"], v["height"], long, round(rate_of(v), 2), "with sound" if a else "no sound"))
    held = spans(ffmpeg("-i", path, "-an", "-vf", "freezedetect=n=0.001:d=%g" % FROZEN, "-f", "null", "-"), "freeze")
    say("LOOK" if held else "ok", "nothing moves from %s" % times(held) if held else "it keeps moving")
    cap, small = cv2.VideoCapture(path), []
    while True:
        ok, fr = cap.read()
        if not ok:
            break
        small.append(cv2.resize(fr, (160, 90), interpolation=cv2.INTER_AREA).astype(np.float32))
    if len(small) < 3:
        stop("too few frames to measure")
    fps = rate_of(v) or 24
    step = np.array([np.abs(y - x).mean() for x, y in zip(small, small[1:])])
    jump = [i for i in range(len(step)) if step[i] > 18 and step[i] > 5 * (np.median(step[max(0, i - 6):i + 7]) + 0.5)]
    say("LOOK" if jump else "ok", "the picture jumps, as in a cut, at %s" % ", ".join("%.2f s" % ((i + 1) / fps) for i in jump[:6]) if jump else "no hidden cut")
    light = np.array([s.mean() for s in small])
    blink = [i for i in range(1, len(light) - 1) if (light[i] - light[i - 1]) * (light[i] - light[i + 1]) > 0 and min(abs(light[i] - light[i - 1]), abs(light[i] - light[i + 1])) > FLASH]
    say("LOOK" if blink else "ok", "the light flickers at %s" % ", ".join("%.2f s" % (i / fps) for i in blink[:6]) if blink else "the light is steady")
    same = float((step < 0.35).mean())
    if style == "anime":
        say("ok" if same >= 0.3 else "LOOK", "%.0f%% of frames repeat the one before%s" % (same * 100, "" if same >= 0.3 else ". Anime usually holds each drawing for 2 or 3 frames, so this may look too smooth"))
    elif same > 0.3 and not held:
        say("LOOK", "%.0f%% of frames repeat the one before, so it may stutter" % (same * 100))
    print("      It can't see hands, faces, melting shapes or impossible physics. Look at those yourself, enlarged.")


def colours(p, fps):
    if p["still"]:
        img = cv2.imread(p["path"])
    else:
        cap = cv2.VideoCapture(p["path"])
        cap.set(cv2.CAP_PROP_POS_MSEC, (p["a"] + p["frames"] / 2 / fps) * 1000)
        ok, img = cap.read()
        img = img if ok else None
    if img is None:
        stop("can't open a picture from %s" % p["file"])
    lab = cv2.cvtColor(cv2.resize(img, (320, 180), interpolation=cv2.INTER_AREA).astype(np.float32) / 255, cv2.COLOR_BGR2LAB)
    L, A, B = lab.reshape(-1, 3).T
    return {"light": float(L.mean()), "colour": float(np.hypot(A, B).mean()), "warmth": float(B.mean())}


def match(edit):
    e, scenes = load_edit(edit), {}
    for p in e["pictures"]:
        scenes.setdefault(p.get("scene", "all"), []).append((p.get("shot", "?"), colours(p, e["fps"])))
    for name, rows in scenes.items():
        mid = {k: float(np.median([c[k] for _, c in rows])) for k in OFF}
        print("scene %s: light %.0f, colour %.0f, warmth %.0f" % (name, mid["light"], mid["colour"], mid["warmth"]))
        for shot, c in rows:
            far = ["%s %+.0f" % (k, c[k] - mid[k]) for k in OFF if abs(c[k] - mid[k]) > OFF[k]]
            say("LOOK" if far else "ok", "Shot %s%s" % (shot, ": " + ", ".join(far) + " from its scene" if far else ""))
    print("      A close-up of a dark coat is darker than its room for a good reason. Look before you correct.")


def main(argv=None):
    global misses
    misses = 0
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("what", choices=["cut", "check", "clip", "match"])
    p.add_argument("file")
    p.add_argument("out", nargs="?")
    p.add_argument("--edit")
    p.add_argument("--format")
    p.add_argument("--style", default="")
    a = p.parse_args(argv)
    if a.what == "cut":
        cut(a.file, a.out or "")
    elif a.what == "check":
        check(a.file, a.edit, a.format)
    elif a.what == "clip":
        clip(a.file, a.style)
    else:
        match(a.file)
    return misses


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
