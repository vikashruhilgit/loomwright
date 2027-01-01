#!/usr/bin/env python3
"""Asks an AI on this computer for pictures or clips, and shares nothing else with it.

  frame makers [--json]                                  every AI Frame knows, what it can do, and is it ready? Sends nothing
  frame make NAME --maker grok --count 3 --words "their yes" [--json]
                                                         makes the open step of a request, from its own prompt. Each one is added as a version
  frame make NAME --maker hand [--json]                  the words and pictures to take to any other AI by hand. Sends nothing
  frame send PROMPT.txt OUT.png --maker grok --words "their yes" [--json]           one loose picture. One yes is for one send
       [--with PICTURE ...]      pictures to work from, in order. They are uploaded
       [--shape 16:9]            such as 1:1, 16:9, 9:16, 3:2, 2:3
  frame send PROMPT.txt OUT.mp4 --maker grok --start PICTURE --words "their yes"    one clip that starts from a picture
       [--end PICTURE] [--seconds 6] [--quality 480p|720p]
       [--film NAME]             use the quality that film keeps, unless --quality says another

Each maker is one file in lib/makers. What keeps private things in is here, so every maker gets it: an empty home folder that is thrown away
afterwards, none of the person's settings or keys, and plain copies of the pictures without the place and date a photo can carry. A maker has to
show that it sees nothing private, or nothing is sent. With --json it prints one object: ok, sent (did anything leave this computer?), and why not.
"""
import argparse
import contextlib
import glob
import importlib
import json
import math
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

import cv2
import numpy as np

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from answer import FORMAT
from common import Stop, clip_facts, load, need, picture, write_png
from job import Job, yes

PICTURES, LONGEST_WAIT, MOST = (".png", ".jpg", ".jpeg", ".webp"), 600, 6
MAKES = (".png", ".jpg", ".jpeg")
HAND = {"id": "hand", "label": "By hand", "by_hand": True, "ready": True, "private": [], "can": {k: {"quality": None} for k in ("picture", "change", "clip")}, "tried": ["picture", "change", "clip"]}


def known():
    return sorted(os.path.basename(f)[:-3] for f in glob.glob(os.path.join(os.path.dirname(os.path.abspath(__file__)), "makers", "[a-z]*.py")))


def maker(name):
    need(name, "say which AI, with --maker. See: frame makers")
    need(name in known(), "there is no maker called %s. There is: %s" % (name, ", ".join(known() + ["hand"])))
    return importlib.import_module("makers." + name)


class Room:
    """An empty home for a maker, gone when we're done. Its path has nobody's name in it."""

    def __init__(self, m):
        self.m = m

    def __enter__(self):
        self.program, login = self.m.ready()                      # this can stop, so it comes before there is a folder to leave behind
        self.dir = os.path.realpath(tempfile.mkdtemp(prefix="frame-", dir="/tmp" if os.path.isdir("/tmp") else None))
        home, self.own, self.work = (os.path.join(self.dir, n) for n in ("home", "own", "work"))
        for n in (home, self.own, self.work):
            os.mkdir(n)
        self.env = dict(self.m.settings(self.own, login), PATH="/usr/bin:/bin:/usr/sbin:/sbin", HOME=home, TMPDIR=self.dir, LANG="en_US.UTF-8")
        return self

    def __exit__(self, *_):
        shutil.rmtree(self.dir, ignore_errors=True)

    def run(self, args, wait):
        """In a group of its own, so that nothing it started is left running."""
        p = subprocess.Popen([self.program] + args, cwd=self.work, env=self.env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True)
        try:
            out, err = p.communicate(timeout=wait)
            return p.returncode, out, err
        except subprocess.TimeoutExpired:
            return None, "", "it took longer than %d seconds" % wait
        finally:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
            p.wait()


# ---------------------------------------------------------------- one send

def check(m, want, out):
    """Everything that can be wrong before a send. Returns what kind of job it is."""
    clip = out.lower().endswith(".mp4")
    need(clip or out.lower().endswith(MAKES), "the file to make ends in .png, .jpg or .mp4")
    need(want["prompt"].strip(), "the prompt is empty")
    need(clip or not (want["start"] or want["end"] or want["seconds"] is not None), "a first picture, a last picture and seconds are for a clip, and %s is a picture" % out)
    need(not clip or want["start"], "a clip starts from an approved picture. Name it with --start")
    job = "clip" if clip else "change" if want["pictures"] else "picture"
    can = m.CAN.get(job)
    need(can, "%s can't do this: %s" % (m.LABEL, job))
    need(want["shape"] in can["shapes"], "%s can't make %s here. It can make: %s" % (m.LABEL, want["shape"], ", ".join(can["shapes"])))
    need(want["quality"] is None or can["quality"], "%s has no quality to choose for %s. It decides the size itself" % (m.LABEL, {"picture": "a picture", "change": "a change to a picture"}.get(job, "a clip")))
    need(want["quality"] is None or want["quality"] in can["quality"], "%s can't make %s here. It can make: %s" % (m.LABEL, want["quality"], ", ".join(can["quality"])))
    if clip:
        low, high = can["seconds"]
        want["seconds"] = min(6, high) if want["seconds"] is None else want["seconds"]      # 0 is a wrong length, not a missing one
        want["quality"] = (can["quality"] or [None])[-1] if want["quality"] is None else want["quality"]
        need(low <= want["seconds"] <= high, "%s makes clips of %g to %g seconds" % (m.LABEL, low, high))
        need(not want["end"] or can["last_frame"], "%s can't end a clip on a picture" % m.LABEL)
        need(len(want["pictures"]) <= can["references"], "%s takes %d pictures at most" % (m.LABEL, can["references"]))
    for p in want["pictures"] + [x for x in (want["start"], want["end"]) if x]:
        need(p.lower().endswith(PICTURES), "%s isn't a picture" % p)
        picture(p)
    return job


def once(m, want, out):
    """One send, by someone who has the person's yes."""
    need(not os.path.exists(out), "%s is already there, and a send never writes over anything" % out)
    job = check(m, want, out)
    os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
    with Room(m) as r:
        found = m.private(r)
        if found:
            return {"ok": False, "sent": False, "stage": "private", "why": "%s would share more than this request, so nothing was sent. It found: %s" % (m.LABEL, "; ".join(found)), "private": found}

        def put(path, name):
            to = os.path.join(r.work, name + ".png")
            write_png(to, bare(path))
            return to
        plain = dict(want, pictures=[put(p, "image_%d" % (i + 1)) for i, p in enumerate(want["pictures"])], start=want["start"] and put(want["start"], "start"), end=want["end"] and put(want["end"], "end"))
        t = time.time()
        made, record, passed, said = m.make(r, job, plain, LONGEST_WAIT)
        d = dict({"ok": False, "sent": True, "did": job, "took": round(time.time() - t, 1), "private": leaks(record, want["prompt"])}, **passed)
        if not made:
            return dict(d, stage="made", why="%s made nothing. It said: %s" % (m.LABEL, said[-400:] or "nothing"))
        base, end = os.path.splitext(out)
        names = [out] + ["%s_extra%d%s" % (base, i, end) for i in range(1, len(made))]
        for f, to in zip(made, names):                            # every one is kept: it was paid for with a send
            keep(f, to)
        d.update(file=out, **({"extra": names[1:]} if names[1:] else {}))
        try:
            if job == "clip":
                c = clip_facts(out)
                d.update(width=c["w"], height=c["h"], seconds=round(c["seconds"], 2))
            else:
                d.update(height=picture(out).shape[0], width=picture(out).shape[1])
        except Stop as e:
            return dict(d, stage="made", why="the file it made is damaged: %s" % e)
        return dict(d, ok=True)


def bare(path):
    """Only the picture itself. A photo's file can also hold where and when it was taken. See-through parts become white."""
    img = cv2.imdecode(np.fromfile(path, np.uint8), cv2.IMREAD_UNCHANGED)
    if img is None or img.ndim < 3 or img.shape[2] < 4 or img.dtype != np.uint8:
        return picture(path)
    a = img[:, :, 3:] / 255.0
    return np.round(img[:, :, :3] * a + 255 * (1 - a)).astype(np.uint8)


def keep(src, out):
    """A .png is the same pixels in a file that loses nothing more. Never stops: the send is already spent."""
    if out.lower().endswith(".png") and not src.lower().endswith(".png"):
        try:
            return write_png(out, picture(src))
        except Stop:
            pass
    shutil.copyfile(src, out)


def leaks(record, prompt):
    """Reads the maker's own record of what it sent, for anything that says who the person is."""
    home = os.path.expanduser("~")
    rest = record.replace(json.dumps(prompt)[1:-1], "")
    return [what for what, sign in (("the path of the person's home folder", home), ("the name on their account", os.path.basename(home))) if len(sign) > 3 and sign in rest]


# ---------------------------------------------------------------- the commands

def makers():
    rows = []
    for name in known():
        m = maker(name)
        try:
            with Room(m) as r:
                found = m.private(r)
            why = "it would share: " + "; ".join(found) if found else None
        except Stop as e:
            found, why = [], str(e)
        rows.append({"id": name, "label": m.LABEL, "by_hand": False, "ready": not why, **({"why": why} if why else {}), "private": found, "can": m.CAN, "tried": m.TRIED})
    return {"format": FORMAT, "ok": True, "sent": False, "makers": rows + [HAND]}


def send(a):
    need(len(a.rest) == 2, "name the prompt's file and the file to make. See: frame send --help")
    need(a.maker != "hand", "by hand there is nothing to send. Take the prompt and the pictures to the other AI")
    m = maker(a.maker)
    if a.film and a.rest[1].lower().endswith(".mp4"):             # a clip's own --quality wins. Pictures have none of a film's
        need(re.match(r"[a-z0-9][a-z0-9-]*$", a.film), "a film's name is small letters, numbers and dashes")
        kept = load(os.path.join("stories", a.film, "project.json"), "film called %s" % a.film).get("quality")
        a.quality = kept if a.quality is None else a.quality
    need(os.path.isfile(a.rest[0]), "there is no prompt at %s" % a.rest[0])
    with open(a.rest[0], encoding="utf-8") as f:
        want = {"prompt": f.read().strip(), "shape": "16:9" if a.shape is None else a.shape, "pictures": a.pictures, "start": a.start, "end": a.end, "seconds": a.seconds, "quality": a.quality}
    check(m, dict(want), a.rest[1])
    yes(a.words)
    return once(m, want, a.rest[1])


def near(shape, shapes):
    """The closest shape a maker can do."""
    size = lambda s: math.log(float(s.split(":")[0]) / float(s.split(":")[1]))
    return min(shapes, key=lambda s: abs(size(s) - size(shape)))


def make(a):
    """The open step of a request, from its own prompt. The request is read again for every one, because the person can change it meanwhile."""
    need(len(a.rest) == 1, "name one request. See: frame make --help")
    need(not (a.pictures or a.start or a.end or a.seconds is not None or a.shape is not None or a.film), "the request already says what to make. Those are for frame send")
    need(1 <= a.count <= MOST, "--count is 1 to %d" % MOST)
    j = Job(a.rest[0]).open()
    stage = j.stage()
    need(stage, "every step is already approved")
    j.settled()
    bad, _ = j.prompt_faults(stage)
    need(not bad, "the prompt isn't ready: " + "; ".join(bad))
    with open(j.prompt_path(stage), encoding="utf-8") as f:
        prompt = f.read().strip()
    start = j.path(j.state["approved"]["still"]["version"]) if stage == "move" else None
    base = {"format": FORMAT, "request": j.name, "step": stage, "maker": a.maker}
    if a.maker == "hand":
        return dict(base, ok=True, sent=False, by_hand={"prompt": prompt, "prompt_file": j.prompt_path(stage), "attach": [start] if start else [], "shape": j.ask["shape"],
                                                         **({"seconds": j.ask["seconds"]} if start else {}), **({"quality": a.quality} if a.quality else {}), "then": "frame add %s FILE --maker NAME" % j.name})
    m = maker(a.maker)
    can = m.CAN.get("clip" if start else "picture")
    need(can, "%s can't do this step" % m.LABEL)
    want = {"prompt": prompt, "shape": near(j.ask["shape"], can["shapes"]), "pictures": [], "start": start, "end": None, "seconds": None, "quality": a.quality}
    notes = ["%s can't make %s, so these are %s" % (m.LABEL, j.ask["shape"], want["shape"])] if want["shape"] != j.ask["shape"] else []
    if start:
        want["seconds"] = min(max(math.ceil(j.ask["seconds"]), can["seconds"][0]), can["seconds"][1])
        notes += ["%s makes at most %g seconds" % (m.LABEL, want["seconds"])] if want["seconds"] < j.ask["seconds"] else []
    check(m, dict(want), "x.mp4" if start else "x.png")
    yes(a.words)
    mark, sends, added = j.mark(), [], []
    with tempfile.TemporaryDirectory(dir=j.dir, prefix="making-") as d:
        for i in range(a.count):
            r = once(m, dict(want), os.path.join(d, "%d%s" % (i + 1, ".mp4" if start else ".png")))
            files = [f for f in [r.pop("file", None)] + r.pop("extra", []) if f]
            for f in files:
                try:
                    need(r["ok"], r.get("why", ""))
                    now = Job(j.name).open()
                    need(now.stage() == stage and now.mark() == mark, "the request changed while this was being made")
                    added.append(now.add(f, maker=a.maker))
                except Stop as e:
                    os.makedirs(os.path.join(j.dir, "loose"), exist_ok=True)
                    n = len(os.listdir(os.path.join(j.dir, "loose"))) + 1
                    while glob.glob(os.path.join(glob.escape(j.dir), "loose", "%d.*" % n)):      # never over another one
                        n += 1
                    to = os.path.join(j.dir, "loose", "%d%s" % (n, os.path.splitext(f)[1]))
                    shutil.copyfile(f, to)
                    r.update(ok=False, stage=r.get("stage", "added"), why="%s. The file is kept in %s" % (e, to))
            sends.append(r)
            if not r["ok"] or r["private"]:                       # the next would most likely fail or leak the same way
                break
    good = len(sends) == a.count and all(r["ok"] for r in sends)
    last = sends[-1]
    why = last.get("why") or (None if good else "stopped after %d, because something private was in the record" % len(sends))
    return dict(base, ok=good, sent=any(r["sent"] for r in sends), asked=a.count, versions=added, notes=notes, private=sorted({x for r in sends for x in r["private"]}), sends=sends,
                **({} if good else {"stage": last.get("stage", "private"), "why": why}))


def tell(do, d):
    """The same in words."""
    if do == "makers":
        for m in d["makers"]:
            print("%-8s %-10s %s" % ("ready" if m["ready"] else "not yet", m["id"], ", ".join(m["can"]) if m["ready"] else m["why"]))
        return
    if d.get("by_hand"):
        h = d["by_hand"]
        print("Take this to the other AI, in %s%s%s:\n\n%s\n\nAttach: %s\nThen: %s" % (h["shape"], ", %g seconds" % h["seconds"] if "seconds" in h else "", ", " + h["quality"] if "quality" in h else "", h["prompt"], ", ".join(h["attach"]) or "nothing", h["then"]))
        return
    if d.get("versions"):
        print("ok      added %s" % ", ".join(d["versions"]))
    if d["ok"] and "file" in d:
        print("ok      %s, %dx%d, in %g s" % (d["file"], d["width"], d["height"], d["took"]))
    for r in d.get("sends", [d] if d["ok"] else []):
        if r["ok"] and not r["word_for_word"]:
            print("LOOK    the prompt wasn't passed on word for word, so judge the result with that in mind")
    for t in d.get("notes", []) + ["it made one more than asked: %s" % f for f in d.get("extra", [])]:
        print("LOOK    " + t)
    if not d["ok"]:
        print("Stopped: %s%s" % (d["why"], "\nSomething was sent, so it may count against their plan." if d["sent"] else ""), file=sys.stderr)


def main(do, argv):
    p = argparse.ArgumentParser(prog="frame " + do, description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("rest", nargs="*")
    p.add_argument("--json", action="store_true")
    p.add_argument("--maker", default="")
    p.add_argument("--words", default="")
    p.add_argument("--count", type=int, default=1)
    p.add_argument("--with", dest="pictures", action="extend", nargs="+", default=[])
    p.add_argument("--shape")
    p.add_argument("--start")
    p.add_argument("--end")
    p.add_argument("--seconds", type=int)
    p.add_argument("--quality")
    p.add_argument("--film")
    a = p.parse_args(argv)
    try:
        with contextlib.redirect_stdout(sys.stderr if a.json else sys.stdout):      # with --json, only the object goes out
            d = {"makers": lambda a: makers(), "make": make, "send": send}[do](a)
    except Stop as e:
        d = {"ok": False, "sent": False, "stage": "setup", "why": str(e), "private": []}
    d = {"format": FORMAT, **d}
    if a.json:
        print(json.dumps(d, ensure_ascii=False, indent=1))
    else:
        tell(do, d)
    if d["sent"] and d["private"]:
        print("LOOK    the maker's record shows it sent %s too. Don't send again until that's understood" % " and ".join(d["private"]), file=sys.stderr)
    return int(not d["ok"])
