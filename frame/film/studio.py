#!/usr/bin/env python3
"""Take a story from idea to finished film. This one command says what to do next, and won't let a step be skipped.

  frame film doctor                          is everything this needs on this computer?
  frame film new NAME --title "..." --kind short --style painted --seconds 60:80
  frame film next NAME [--json]              the one thing to do now, and how
  frame film status NAME                     every step and every shot
  frame film check NAME                      run the checks for the step we're on
  frame film check NAME FILE                 run every check one finished picture or clip needs before the person is asked
  frame film approve NAME THING --words "what the person said" [--even-so] [--sha WHAT_THEY_SAW]      THING is a step's name, or a picture or clip
  frame film plan NAME SHOT --route clip --scene previz/scenes/X.json --layout previz/layouts/X.png --why "..."
                                                    how a shot will be made. Also how to change the plan after two rejections
  frame film take NAME SHOT FILE --result kept|rejected --why "..."  record one generated picture or clip
  frame film quality NAME [480p|720p|none]   the quality all its clips are made in. One clip can still have its own
  frame film cut NAME                        join, mix and export the film from its edit list

Kinds: trailer, short, episode, advert, test. Styles: anime, painted, 3d, realistic. Formats: see formats.json, beside this file.
Everything it knows is in stories/NAME/, so any person or AI can stop and another can carry on.
An approval is tied to the exact file. Change the file and it has to be checked and approved again.
A picture or clip isn't kept or approved until its reality sheet passes, and a picture isn't approved until 'check' has run on that exact file.
--even-so is for a fault a check found: only after the person was told about it, and said yes anyway. It never covers another place.
An AI never approves for the person: --words is what the person really said about that thing. The record can be read by everyone.
"""
import argparse
import contextlib
import datetime
import hashlib
import glob
import importlib.util
import json
import mimetypes
import os
import re
import shlex
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get("FRAME_PROJECT") or os.getcwd()      # the person's project. Frame's own files sit beside this one
sys.path.insert(0, HERE)
sys.path.append(os.path.join(os.path.dirname(HERE), "lib"))
import reality
import record
from answer import FORMAT

KINDS = {"trailer": "90:150", "short": "60:180", "episode": "300:1500", "advert": "15:60", "test": "8:30"}      # usual lengths; only the trailer's is measured
STYLES = ("anime", "painted", "3d", "realistic")
ROUTES = {"clip": "a start picture, then the generator moves it", "still": "a picture that holds, or that the camera moves over",
          "layers": "pictures moved by code or an editor", "real": "filmed footage"}
STEPS = [
    ("brief", "brief.md", "Agree what this is and who it's for"),
    ("story", "story.md", "Fix the facts: people, sizes, places, light"),
    ("script", "script.md", "Write it shot by shot, one action in each"),
    ("roughcut", "rough_cut.mp4", "Watch the whole film as grey drawings with timed voices"),
    ("look", "look.md", "Settle the look, with two or three finished pictures"),
    ("cast", "cast.md", "Draw every person, place and object seen more than once"),
    ("pictures", "shots.json", "Make and approve every shot's picture, before moving any of them"),
    ("clips", "shots.json", "Move the approved pictures, one action each"),
    ("edit", "edit.json", "Join, mix and colour it, then watch it all"),
    ("release", "project.json", "Labels, rights and the last checks"),
]
NAMES = [s[0] for s in STEPS]
BLANK = re.compile(r"\[\[.*?\]\]", re.S)
LONGEST = 15        # seconds in one clip, the longest xAI's documents give (2026-12-30)
NOT_YES = re.compile(r"\b(no|nope|not|never|hate|wait|stop|change|later|maybe|unsure|redo|again|isn'?t|don'?t|doesn'?t|can'?t|won'?t)\b", re.I)
ENDS = {"picture": (".png", ".jpg", ".jpeg", ".webp"), "clip": (".mp4", ".mov", ".webm", ".m4v")}
TRIES = 2           # rejected takes of one thing before the plan has to change


def stop(text):
    sys.exit("Stopped: " + text)


def full(*p):
    return os.path.join(ROOT, *p)


def load(path, default=None):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        if default is not None:
            return default
        stop("%s isn't there" % os.path.relpath(path, ROOT))
    except ValueError as e:
        stop("%s isn't proper JSON: %s" % (os.path.relpath(path, ROOT), e))


def save(path, d):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(d, f, indent=1, ensure_ascii=False)
        f.write("\n")
    os.replace(tmp, path)


def text_of(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except OSError:
        return ""


def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for part in iter(lambda: f.read(1 << 20), b""):
            h.update(part)
    return h.hexdigest()


def tool(*args):
    """Runs one of our scripts. Returns whether it passed and what it said."""
    r = subprocess.run([sys.executable, "-B", os.path.join(HERE, args[0])] + [str(a) for a in args[1:]], cwd=ROOT, env=dict(os.environ, FRAME_PROJECT=ROOT), capture_output=True, text=True)
    return r.returncode == 0, (r.stdout + r.stderr).strip()


def kind_of(f):
    """'picture', 'clip' or None, from how the file's name ends."""
    return next((k for k, ends in ENDS.items() if f.lower().endswith(ends)), None)


def inside(f):
    """The file's own path inside the project, or None."""
    f = os.path.relpath(os.path.realpath(full(f)), os.path.realpath(ROOT)).replace(os.sep, "/")
    return None if f.startswith("..") else f


def length(text):
    """'60:80' as the shortest and longest, in seconds. None if it isn't that."""
    m = re.match(r"(\d+(?:\.\d+)?):(\d+(?:\.\d+)?)$", text) if isinstance(text, str) else None
    low, high = (float(m[1]), float(m[2])) if m else (1, 0)
    return (low, high) if low <= high else None


def settings(path):
    """project.json. It can be edited by hand, so a mistake in it has to be named, not crash something later."""
    d, where = load(path), os.path.relpath(path, ROOT)
    if not isinstance(d, dict):
        stop("%s has to be a list of named settings, in { }" % where)
    gone = [k for k in ("title", "kind", "style", "format") if not isinstance(d.get(k), str)]
    if gone:
        stop("%s needs words for: %s" % (where, ", ".join(gone)))
    if not length(d.get("seconds")):
        stop("%s, seconds: it's the shortest and longest the film may be, like \"60:80\", not %s" % (where, json.dumps(d.get("seconds"))))
    if isinstance(d.get("pace"), bool) or not isinstance(d.get("pace"), (int, float)):
        stop("%s, pace: it's how many words are said in a second, like 3, not %s" % (where, json.dumps(d.get("pace"))))
    if d.get("quality") is not None and not (isinstance(d["quality"], str) and re.fullmatch(r"\w{1,12}", d["quality"])):
        stop("%s, quality: it's one word, like \"720p\", not %s" % (where, json.dumps(d["quality"])))
    return d


class Project:
    def __init__(self, name):
        if not re.match(r"[a-z0-9][a-z0-9-]*$", name):
            stop("a project's name is small letters, numbers and dashes")
        self.name, self.dir = name, full("stories", name)
        if not os.path.isfile(self.at("project.json")):
            stop("there's no project called %s. Start it with: frame film new %s" % (name, name))
        self.d = settings(self.at("project.json"))
        self.ok = load(self.at("approvals.json"), {})
        self.shots = load(self.at("shots.json"), {})
        self.seen = load(self.at("checks.json"), {})               # what the checks said, each tied to the exact file
        self.asked = {}                                           # reality checks already run this time
        self.film = "out/%s/film.mp4" % name
        self.quick, self.late, self.remember = False, [], True    # quick: don't run slow checks, but name them in late

    def slow(self, name, files, *args):
        """Runs a slow check, and keeps its answer with the files it was about. When quick: that answer if it still fits, or None."""
        mark = hashlib.sha256(json.dumps([args, sha(os.path.join(HERE, args[0]))] + [[f, sha(full(f)) if os.path.isfile(full(f)) else None] for f in files]).encode()).hexdigest()
        got = self.seen.get("slow", {}).get(name)
        if self.quick:
            if got and got["mark"] == mark:
                return got["ok"], got["said"]
            self.late.append(name)
            return None
        ok, said = tool(*args)
        if self.remember:
            self.seen.setdefault("slow", {})[name] = {"mark": mark, "ok": ok, "said": said}
            save(self.at("checks.json"), self.seen)
        return ok, said

    def at(self, f):
        return os.path.join(self.dir, f)

    def rel(self, f):
        return "stories/%s/%s" % (self.name, f)

    def files(self, step):
        """The files an approval of this step is about."""
        if step == "roughcut":
            return [self.rel("rough_cut.mp4"), self.rel("script.md")] + self.layouts()     # a new script or drawing needs a new rough cut
        if step == "edit":
            e = load(self.at("edit.json"), {})
            more = [s.get("file") for k in ("pictures", "sound") for s in e.get(k, [])] + [e.get("subtitles")]
            return [self.film, self.rel("edit.json")] + sorted({f for f in more if f})
        if step == "release":
            return [self.film]
        return [self.rel(dict((n, f) for n, f, _ in STEPS)[step])]

    def layouts(self):
        return [s["layout"] for n, s in sorted(self.shots.items()) if s.get("layout") and os.path.isfile(full(s["layout"]))]

    def old_cut(self):
        """The script or a drawing is newer than the rough cut, and the person's yes wasn't about these very files."""
        cut, *rest = self.files("roughcut")
        return any(os.path.getmtime(full(cut)) < os.path.getmtime(full(f)) for f in rest if os.path.isfile(full(f))) and self.approved("roughcut", [cut] + rest) is not True

    def rough_cut(self):
        """Everything rough_cut.py needs to know, from the project."""
        args = ["--pace", str(self.d["pace"]), "--target", self.d["seconds"]]
        for who, voice in self.d.get("voices", {}).items():
            args += ["--voice", "%s=%s" % (who, voice)]
        return args + self.d.get("rough_cut", [])

    def replan(self, shot, kind):
        """How many takes were rejected since the plan last changed."""
        return len([t for t in self.takes(shot, kind) if t["result"] == "rejected"]) - self.shots.get(shot, {}).get("replanned", {}).get(kind, 0)

    def approved(self, key, files=None):
        """True, or why not."""
        a, files = self.ok.get(key), files or [key]
        if not a:
            return "nobody has approved it yet"
        if key == "release" and a.get("facts") != self.d.get("release"):
            return "the release facts have changed since they were approved"
        n = record.rejections(self.shots, key)
        if a.get("rejections", n) != n:
            return "it was rejected after it was approved"
        if a.get("filmed") and not self.filmed(key):
            return "it was approved as filmed footage, and its shot isn't filmed any more"
        for f in files:
            if not os.path.isfile(full(f)):
                return "%s is gone" % f
            if a["files"].get(f) != sha(full(f)):
                return "%s has changed since it was approved" % f
        return True

    def script_shots(self):
        return re.findall(r"^\*\*\[Shot (\w+)\s*(.*?)\]\*\*", text_of(self.at("script.md")), re.M)

    def takes(self, shot, kind):
        return [t for t in self.shots.get(shot, {}).get("takes", []) if t["kind"] == kind]

    # ------------------------------------------------ what a finished picture or clip has to pass before anybody is asked about it

    def filmed(self, f):
        """Real footage did happen, so nobody has to work out whether it could."""
        return any(s.get("route") == "real" and s.get("clip") == f for s in self.shots.values())

    def sheets(self, f):
        """Every reality sheet that says it makes this file."""
        mine = glob.glob(full("episodes", self.name, "reality", "*.md")) + [full(s["sheet"]) for s in self.shots.values() if s.get("sheet")]
        mine = sorted({os.path.relpath(p, ROOT).replace(os.sep, "/") for p in mine if os.path.isfile(p) and not p.endswith(".steps.md")})
        return [p for p in mine if f in reality.files(text_of(full(p)), "Makes")]

    def reality_mark(self, f, sheet):
        reality.ROOT = ROOT
        return {"sheet": sheet, "sheet_mark": reality.fingerprint(full(sheet)), "sha": sha(full(f)) if os.path.isfile(full(f)) else None}

    def unreal(self, f):
        """Why this file's reality sheet doesn't pass, or None if it does."""
        if f in self.asked:
            return self.asked[f]
        found = self.sheets(f)
        if len(found) != 1:
            why = "no reality sheet says it makes %s. Start one with: frame tool reality new %s %s. If there is one, put this name on its 'Makes:' line" % (f, self.name, f)
            why = why if not found else "more than one reality sheet says it makes %s: %s" % (f, ", ".join(found))
        elif self.seen.get("reality", {}).get(f) == self.reality_mark(f, found[0]):
            why = None                                            # it passed for this file. Later pictures of the place can't undo that
        elif self.quick and self.seen.get("planned", {}).get(f) != self.reality_mark(f, found[0]):
            self.late.append("reality " + f)
            why = "its reality sheet hasn't been checked since something changed: %s" % found[0]
        elif self.quick:
            why = None
        else:
            ok, said = tool("reality.py", "check", found[0])
            if ok and self.remember:                              # only so that a quick look knows. It never counts as the file's own pass
                self.seen.setdefault("planned", {})[f] = self.reality_mark(f, found[0])
                save(self.at("checks.json"), self.seen)
            why = None if ok else "its reality sheet doesn't pass, %s:\n%s" % (found[0], said[:900])
        self.asked[f] = why
        return why

    def remember_real(self, f):
        if self.sheets(f):
            self.seen.setdefault("reality", {})[f] = self.reality_mark(f, self.sheets(f)[0])

    def about(self, f):
        """The scene and room a picture is held to, as paths, and every plan file they come from."""
        scene = next((s["scene"] for _, s in sorted(self.shots.items()) if s.get("picture") == f and s.get("scene")), None)
        sheet = (self.sheets(f) or [None])[0]
        said = (reality.field(reality.split_sheet(text_of(full(sheet)))[0], "Room") if sheet else None) or ""
        room = None if said.lower().startswith("none") else said
        if scene:                                                 # the shot's own plan wins over what the sheet says
            room = "previz/rooms/%s.json" % load(full(scene)).get("room")
        return scene, room, {p: sha(full(p)) for p in [scene] + self.views(room) if p and os.path.isfile(full(p))}

    def plans(self, scene):
        """The room a scene is in, and the files that room comes from."""
        return [p for p in self.views("previz/rooms/%s.json" % load(full(scene), {}).get("room")) if p]

    def views(self, room):
        plans, r = [room], room
        for _ in range(3):                                        # a view, the view it copies, and its place
            d = load(full(r), {}) if r else {}
            r = "previz/rooms/%s.json" % d["same_as"] if "same_as" in d else "previz/places/%s.json" % d["place"] if "place" in d else None
            plans.append(r)
        return plans

    def measure(self, f):
        """Runs every check this picture needs, and keeps what they said with the exact file they said it about."""
        mark = sha(full(f))
        scene, room, plans = self.about(f)
        drawn = "out/%s/checks/%s" % (self.name, re.sub(r"[^\w-]", "_", os.path.splitext(f)[0]))
        os.makedirs(os.path.dirname(full(drawn)), exist_ok=True)
        jobs = [("writing", ["picture_check.py", "writing", f]), ("hands", ["picture_check.py", "hands", f, "--sheet", drawn + "_hands.png"])]
        if scene and load(full(scene)).get("people"):
            jobs.append(("people", ["picture_check.py", "people", f, "--scene", scene]))
        if room:
            jobs.append(("room", ["picture_check.py", "room", f, *(["--scene", scene] if scene else ["--room", room]), "--out", drawn + "_room.png"]))
            jobs.append(("same place", ["same_place.py", "check", f, "--room", room]))
        results = []
        for name, args in jobs:
            ok, said = tool(*args)
            starts = {l.split(" ")[0] for l in said.split("\n")}
            if ok:
                end = "ok"
            elif name == "same place" and "MISS" in starts and "not the same place" not in said.lower():
                end = "not done"                                  # there's no review of exactly these pictures
            elif starts & {"MISS", "UNSURE"}:
                end = "MISS" if "MISS" in starts else "UNSURE"
            else:                                                 # it stopped before it could measure anything
                end = "can't" if "Can't build the finder" in said or "checks the whole plate" in said else "not done"
            results.append({"check": name, "end": end, "said": said[-1500:]})
        if room == "":
            results.append({"check": "same place", "end": "not done", "said": "its reality sheet needs a line 'Room: previz/rooms/NAME.json', or 'Room: none' and why no planned place shows"})
        elif not room:
            results.append({"check": "room, same place", "end": "none", "said": "no planned place shows in it, by its reality sheet"})
        if sha(full(f)) != mark:
            stop("%s changed while it was being checked. Run it again" % f)
        self.seen.setdefault("pictures", {})[f] = {"sha": mark, "plans": plans, "date": datetime.date.today().isoformat(), "results": results}
        save(self.at("checks.json"), self.seen)
        return results

    def unchecked(self, f):
        """Why the person can't be asked about this picture yet, or None."""
        got = self.seen.get("pictures", {}).get(f)
        if not got:
            return "its checks haven't been run"
        if got["sha"] != sha(full(f)):
            return "it changed after its checks, so they have to be run again"
        if got["plans"] != self.about(f)[2]:
            return "its plan changed after its checks, so they have to be run again"
        late = [r for r in got["results"] if r["end"] == "not done"]
        if late:
            return "the %s check isn't done: %s" % (late[0]["check"], late[0]["said"][-600:])
        if any(r["check"] == "same place" and r["end"] == "MISS" for r in got["results"]):
            return "it isn't the same place as the earlier pictures. Make it again"
        return None

    def found(self, f, ends):
        """What the checks said that the person has to hear, one line each."""
        out = []
        for r in self.seen.get("pictures", {}).get(f, {}).get("results", []):
            if r["end"] in ends:
                lines = [l for l in r["said"].split("\n") if l.startswith(ends)] if r["end"] in ("MISS", "UNSURE") else []
                out += [re.sub(r"\s+", " ", l).strip() for l in lines] or ["%s: couldn't be measured here, so look yourself. %s" % (r["check"], r["said"][-200:])]
        return out

    def not_ready(self, f):
        """(what has to happen first, why) before the person is asked about this file, or None."""
        kind = kind_of(f)
        if not kind or (kind == "clip" and self.filmed(f)):
            return None
        why = self.unreal(f)
        if why:
            return "reality", why
        why = self.unchecked(f) if kind == "picture" else None
        return ("checks", why) if why else None

    def target(self, shot, kind):
        """Where this shot's picture or clip goes: the name on its sheet, or the usual one."""
        sheet = self.shots.get(shot, {}).get("sheet")
        named = [m for m in reality.files(text_of(full(sheet)), "Makes") if kind_of(m) == kind] if sheet else []
        return named[0] if named else "assets/%s_shot%s%s" % (self.name.replace("-", "_"), shot, ENDS[kind][0])

    # ------------------------------------------------ what is wrong with a step, before anybody is asked to approve it

    def faults(self, step):
        """Each fault is a sentence. Notes start with 'Note'."""
        name, out = dict((n, f) for n, f, _ in STEPS)[step], []
        path = self.at(name)
        if step in ("brief", "story", "script", "look", "cast"):
            text = text_of(path)
            if not text.strip():
                return ["%s isn't written yet" % self.rel(name)]
            blanks = BLANK.findall(text)
            if blanks:
                return ["%s still has %d blank%s to fill, the first is %s" % (self.rel(name), len(blanks), "s" * (len(blanks) != 1), " ".join(blanks[0].split())[:80])]
        if step == "script" and self.approved(step, self.files(step)) is not True:      # slow, so only while it's still open
            ok, said = self.slow("timing", [self.rel("script.md")], "rough_cut.py", self.rel("script.md"), "--check", *self.rough_cut()) or (True, "")
            if not ok:
                out.append("the timing doesn't work:\n" + "\n".join(l for l in said.split("\n") if "MISS" in l or "Stopped" in l or "rror" in l)[:900])
            for n, head in self.script_shots():
                secs = [float(x) for x in re.findall(r"(\d+(?:\.\d+)?) s\b", head)]
                if len(secs) == 1 and secs[0] > LONGEST:
                    out.append("Note: Shot %s is %g s, longer than one generated clip, so plan a cut in it" % (n, secs[0]))
        if step == "roughcut":
            if not os.path.isfile(path):
                return ["there's no rough cut yet"]
            if self.old_cut():
                return ["the script or a drawing is newer than the rough cut, so make it again"]
            bare = [n for n, _ in self.script_shots() if not self.shots.get(n, {}).get("layout")]
            if bare:
                out.append("Note: Shot %s has no drawing, so the film shows a card there. Give it one with: frame film plan" % ", ".join(bare))
        if step in ("look", "cast"):
            paths = re.findall(r"`([^`\s]+\.(?:png|jpe?g|webp))`", text_of(path))
            if not paths:
                out.append("%s doesn't name any pictures" % self.rel(name))
            for p in paths:
                out += self.picture_faults(p)
        if step in ("pictures", "clips"):
            for n, _ in self.script_shots():
                fault = self.shot_fault(n, step)
                if fault:
                    out.append("Shot %s: %s" % (n, fault[1]))
        if step == "edit":
            if not os.path.isfile(path):
                return ["%s isn't written yet" % self.rel(name)]
            used = [str(p.get("shot")) for p in load(path).get("pictures", [])]
            want = [n for n, _ in self.script_shots()]
            order = [n for i, n in enumerate(used) if i == 0 or used[i - 1] != n]
            if [n for n in want if n not in used] or [n for n in used if n not in want]:
                out.append("the edit and the script have different shots: missing %s, extra %s" % (", ".join(n for n in want if n not in used) or "none", ", ".join(sorted({n for n in used if n not in want})) or "none"))
            elif order != want:
                out.append("Note: the edit plays the shots in another order than the script: %s" % ", ".join(order))
            e = load(path)
            seen = {}
            for p in e.get("pictures", []):
                seen.setdefault(p.get("file"), set()).add(str(p.get("shot")))
            out += ["Note: Shots %s all use %s" % (", ".join(sorted(v)), f) for f, v in seen.items() if len(v) > 1]
            if e.get("format") != self.d["format"]:
                out.append("the edit is for %s, and the project is for %s" % (e.get("format"), self.d["format"]))
            talk = re.findall(r"^\*\*[A-Z][A-Z .'-]*?(?: `\[VO\]`)?:?\*\*.*\w", text_of(self.at("script.md")), re.M)
            heard = [s for s in e.get("sound", []) if s.get("role") == "dialogue"] + [p for p in e.get("pictures", []) if "sound" in p]
            if talk and not heard:
                out.append("the script has %d spoken line%s, and the edit has no voice in it" % (len(talk), "s" * (len(talk) != 1)))
            elif len(heard) < len(talk):
                out.append("Note: the script has %d spoken lines, and the edit has %d sounds that could be voices. Listen for each line" % (len(talk), len(heard)))
            if not e.get("sound") and not heard:
                out.append("Note: the film has no sound at all")
            for p in e.get("pictures", []):
                good = self.final(str(p.get("shot")))
                if good and p.get("file") != good:
                    out.append("Shot %s in the edit is %s, but the approved one is %s" % (p.get("shot"), p.get("file"), good))
            if not os.path.isfile(full(self.film)) or os.path.getmtime(full(self.film)) < os.path.getmtime(path):
                out.append("the film hasn't been made from this edit list yet")
            elif any(os.path.isfile(full(f)) and os.path.getmtime(full(f)) > os.path.getmtime(full(self.film)) for f in self.files(step)[2:]) and self.approved(step, self.files(step)) is not True:
                out.append("a picture, sound or subtitle is newer than the film, so make it again")
            elif (not out or all(o.startswith("Note") for o in out)) and self.approved(step, self.files(step)) is not True:
                ok, said = self.slow("film", self.files(step), "film.py", "check", self.film, "--edit", self.rel("edit.json")) or (True, "")
                out += [("" if l.startswith("MISS") else "Note: ") + l[5:].strip() for l in said.split("\n") if l.startswith(("MISS", "LOOK"))]
                if not ok and "MISS" not in said:
                    out.append(said[-400:])
                long = re.search(r"length ([\d.]+) s", said)
                low, high = length(self.d["seconds"])
                if long and not low <= float(long[1]) <= high:
                    out.append("the film is %s s, and the plan is %g to %g. Cut it, or agree a new length with the person and change project.json" % (long[1], low, high))
        if step == "release":
            r = self.d.get("release", {})
            if not isinstance(r.get("realistic"), bool):
                out.append("project.json, release, realistic: could a viewer take any of it for real people, places or events? true or false")
            elif r["realistic"] and r.get("labelled") is not True:
                out.append("it looks real, so it has to be labelled as AI where it's posted. Set release, labelled to true once that's planned")
            for k, why in (("rights", "who read the live terms of every generator and voice used, about selling and crediting the result, and when. If none was used, say so"), ("credits", "voices, music and pictures that need a credit, or 'none'")):
                if not str(r.get(k) or "").strip():
                    out.append("project.json, release, %s: %s" % (k, why))
        return out

    def picture_faults(self, p):
        if not os.path.isfile(full(p)):
            return ["%s isn't there yet" % p]
        why = self.approved(p)
        return [] if why is True else ["%s: %s" % (p, why)]

    def final(self, shot):
        s = self.shots.get(shot, {})
        return s.get("picture") if s.get("route") == "still" else s.get("clip")

    def shot_fault(self, shot, step):
        """What this shot still needs in this step, as (what kind of thing, words), or None."""
        s = self.shots.get(shot, {})
        if s.get("route") not in ROUTES:
            return "route", "choose how it will be made"
        if (step == "pictures" and s["route"] == "real") or (step == "clips" and s["route"] == "still"):
            return None
        kind = "picture" if step == "pictures" else "clip"
        f = s.get(kind)
        why = "not made yet" if not f else "%s isn't there" % f if not os.path.isfile(full(f)) else self.approved(f)
        if why is True:
            return None
        if self.replan(shot, kind) >= TRIES:
            return "replan", "%d %ss were rejected. Change the plan, not the words. Last fault: %s" % (
                self.replan(shot, kind), kind, [t for t in self.takes(shot, kind) if t["result"] == "rejected"][-1]["why"])
        if kind == "picture" and not f and s.get("scene"):           # work out whether it can happen before spending on it
            ok, said = self.slow("staging " + shot, [s["scene"], *self.plans(s["scene"])], "stage.py", "check", s["scene"]) or (True, "")
            if not ok:
                return "staging", "the staging doesn't work yet:\n" + "\n".join(l for l in said.split("\n") if "FAIL" in l or "Stopped" in l or "  - " in l)[:600]
        if f and os.path.isfile(full(f)):
            return self.not_ready(f) or ("approve", why)
        cant = s["route"] != "real" and self.unreal(self.target(shot, kind))      # the sheet comes before anything is spent
        return ("reality", cant) if cant else ("make", why)

    def step(self):
        """The first step that isn't finished, its real faults and its notes."""
        for n in NAMES:
            f = self.faults(n)
            real, notes = [x for x in f if not x.startswith("Note")], [x for x in f if x.startswith("Note")]
            if real:
                return n, real, notes
            if n not in ("pictures", "clips"):                    # those two are finished when every shot is approved
                why = self.approved(n, self.files(n))
                if why is not True:
                    return n, [], notes + ([] if why.startswith("nobody") else [why])
        return None, [], []


# ---------------------------------------------------------------- what to do next

def first_do(p, f, kind, why):
    """What has to happen to one file before the person is asked about it, or asking them."""
    me, run = "frame film", "%s check %s %s" % ("frame film", p.name, f)
    if kind == "reality":
        sheet = p.sheets(f)
        return "%s: %s\nFinish the sheet, and have someone fresh review it. Don't make, show or keep anything for it before that." % (f, why), (
            ["frame tool reality brief %s" % sheet[0], "frame tool reality check %s" % sheet[0]] if len(sheet) == 1 else [] if sheet else ["frame tool reality new %s %s" % (p.name, f)])
    if kind == "checks":
        room = p.about(f)[1]
        return "%s isn't ready to be shown: %s" % (f, why), (["frame tool same_place brief %s --room %s" % (f, room)] if room and "same place check isn't done" in why else []) + [run]
    bad, doubt = p.found(f, ("MISS", "can't")), p.found(f, ("UNSURE",))
    yes = "%s approve %s %s --words \"...\"" % (me, p.name, f)
    if bad:
        return "The checks found something in %s:\n  %s\nMake it again if that's a real fault. If you think the check is wrong, show the person the picture and every line above, and ask if they approve it even so." % (
            f, "\n  ".join(bad + doubt)), [yes + " --even-so"]
    return "Look at %s closely yourself, then show the person and ask if they approve it.%s" % (f, " Tell them what couldn't be checked:\n  " + "\n  ".join(doubt) if doubt else ""), [yes]


def where(p, step, faults):
    """(who acts, a fixed word for what, the shot, the file it's about). The same answer as how(), for a program."""
    if not step:
        return "done", "done", None, p.film
    do, shot, f, first = {"roughcut": "rough_cut", "edit": "edit", "release": "facts"}.get(step, "write"), None, None, faults[0] if faults else ""
    if not faults:
        do, f = "check" if p.late else "approve", p.files(step)[0]
    elif step in ("look", "cast"):
        pic = re.match(r"(\S+\.(?:png|jpe?g|webp))( isn't there yet|:)", first)
        if pic:
            f = pic[1]
            do = (p.not_ready(f) or ("approve",))[0] if pic[2] == ":" else "reality" if p.unreal(f) else "make"
    elif step in ("pictures", "clips"):
        shot, what = re.match(r"Shot (\w+):", first)[1], step[:-1]
        do = p.shot_fault(shot, step)[0]
        f = (p.shots.get(shot, {}).get(what) or p.target(shot, what)) if do in ("reality", "checks", "approve", "make") else None
    return "person" if do in ("approve", "make") else "you", do, shot, f


def how(p, step, faults):
    """The next action in plain words, the commands for it, and what to read."""
    me, first = "frame film", faults[0] if faults else ""
    guide = "references/film/making-it.md, step %d" % (NAMES.index(step) + 1)
    if not faults:
        f = p.files(step)[0]
        extra = {"roughcut": " Ask three things: is the story clear, does anything drag, and is every shot needed?",
                 "edit": " Watch it four times: for story, picture, sound alone, and once on a phone."}.get(step, "")
        return "Show the person %s and ask if they approve it.%s" % (f, extra), ["%s approve %s %s --words \"...\"" % (me, p.name, step)], guide
    if step == "script":
        return "Write or fix %s. Give each shot one action, and make each line fit its shot." % p.rel("script.md"), ["%s check %s" % (me, p.name)], guide
    if step in ("brief", "story"):
        return "Write %s with the person. Ask about anything only they can decide, and don't make up facts for them." % p.rel(step + ".md"), ["%s check %s" % (me, p.name)], guide
    if step == "roughcut":
        frames = ["--frame=%s=%s" % (n, s["layout"]) for n, s in sorted(p.shots.items()) if s.get("layout")]
        return "Draw each shot in grey where a place is planned, and name the drawing with 'frame film plan'. Then play the script as a timed film. Set each person's voice in project.json, under voices.", [
            "frame tool rough_cut " + " ".join(shlex.quote(x) for x in [p.rel("script.md"), p.rel("rough_cut.mp4")] + p.rough_cut() + frames)], guide + ", then references/film/planning-files.md"
    if step in ("look", "cast"):
        pic = re.match(r"(\S+\.(?:png|jpe?g|webp))( isn't there yet|:)", first)
        if pic and pic[2] == ":":
            return first_do(p, pic[1], *(p.not_ready(pic[1]) or ("approve", ""))) + (guide,)
        if pic and p.unreal(pic[1]):
            return first_do(p, pic[1], "reality", p.unreal(pic[1])) + ("references/film/planning-files.md, part 4",)
        if pic:
            return "Make %s. Get two to four versions, reject any with a fault, and let the person choose." % pic[1], [], guide + ", then references/film/asking-for-pictures.md"
        return "Write %s." % p.rel(step + ".md"), ["%s check %s" % (me, p.name)], guide + ", then references/film/styles.md"
    if step in ("pictures", "clips"):
        n = re.match(r"Shot (\w+):", first)[1]
        kind, why = p.shot_fault(n, step)
        what, s = "picture" if step == "pictures" else "clip", p.shots.get(n, {})
        if kind == "route":
            return "Choose how Shot %s will be made, with the person if it's a hard one. Routes: %s." % (n, "; ".join("%s, %s" % r for r in ROUTES.items())), ["%s plan %s %s --route clip" % (me, p.name, n)], guide
        if kind == "replan":
            return "Shot %s: %s. Move the camera, split the action, cut around it, or change its route. Agree it with the person, then write down what's different." % (n, why), ["%s plan %s %s --why \"...\"" % (me, p.name, n)], guide
        if kind == "staging":
            return "Shot %s: %s\nFix the scene. If the tool can't describe a real thing, such as an open umbrella, say so to the person and take the scene off this shot with --scene none." % (n, why), ["frame tool stage check %s" % s["scene"]], "references/film/planning-files.md"
        f = s.get(what) or p.target(n, what)
        if kind in ("reality", "checks", "approve"):
            do, run = first_do(p, f, kind, why)
            if kind == "approve":
                do += " Compare it with the approved pictures. (%s)" % why
                if what == "clip":
                    run = ["frame tool film clip %s --style %s" % (f, p.d["style"]), "frame tool lip_check %s   (only if somebody talks in it. It can't find some drawn faces)" % f] + run
            return "Shot %s: %s" % (n, do), run, "references/film/planning-files.md, part 4" if kind == "reality" else guide
        size = " This film's clips are made in %s." % p.d["quality"] if what == "clip" and p.d.get("quality") else ""
        return "Make Shot %s's %s, and save the one you keep as %s. Record every try, good or bad.%s" % (n, what, p.target(n, what), size), [
            "%s take %s %s FILE --result kept --why \"...\"" % (me, p.name, n)], guide + ", then references/film/asking-for-%s" % ("pictures.md" if what == "picture" else "clips.md")
    if step == "edit":
        return "Write %s, then make the film. Fix what it says: %s" % (p.rel("edit.json"), first), ["frame tool film match %s" % p.rel("edit.json"), "%s cut %s" % (me, p.name)], guide
    return "Fill in the release facts in %s: %s" % (p.rel("project.json"), first), ["%s check %s" % (me, p.name)], guide


def next_(p, as_json):
    step, faults, notes = p.step()
    if not step:
        d = {"project": p.name, "finished": True, "film": p.film}
    else:
        do, run, read = how(p, step, faults)
        d = {"project": p.name, "finished": False, "step": step, "number": NAMES.index(step) + 1, "of": len(STEPS), "goal": dict((n, g) for n, _, g in STEPS)[step],
             "do": do, "run": run, "read": read, "needs_the_person": not faults or "ask if they approve" in do or "show the person" in do, "faults": faults, "notes": notes}
    if as_json:
        print(json.dumps(d, indent=1, ensure_ascii=False))
    elif d["finished"]:
        print("Finished. The film is %s" % p.film)
    else:
        print("%s, step %d of %d: %s\n\nDo:    %s" % (p.d["title"], d["number"], d["of"], d["goal"], d["do"]))
        for r in d["run"]:
            print("Run:   " + r)
        print("Read:  " + d["read"])
        if len(faults) > 1:
            print("\nStill open in this step: %d\n  %s" % (len(faults), "\n  ".join(faults[:12])))
        for x in notes:
            print(x)
    return 0


def status(p):
    now = p.step()[0]
    print("%s: %s, %s, %s seconds, for %s" % (p.d["title"], p.d["kind"], p.d["style"], p.d["seconds"].replace(":", " to "), p.d["format"]))
    for i, (n, _, goal) in enumerate(STEPS):
        mark = "done" if now is None or i < NAMES.index(now) else "NOW " if n == now else "    "
        print("  %s %2d %-9s %s" % (mark, i + 1, n, goal))
    made = kept = 0
    for n, head in p.script_shots():
        s = p.shots.get(n, {})
        made += len(s.get("takes", []))
        kept += len([t for t in s.get("takes", []) if t["result"] == "kept"])
        if s:
            state = lambda k: "-" if not s.get(k) else "approved" if p.approved(s[k]) is True else "waiting"
            print("  Shot %-4s %-7s picture %-9s clip %-9s tries %d" % (n, s.get("route", "?"), state("picture"), state("clip"), len(s.get("takes", []))))
    if made:
        print("  %d tries recorded, %d kept" % (made, kept))
    return 0


def check(p):
    step, faults, notes = p.step()
    if not step:
        print("Every step is done and approved")
        return 0
    print("Step %d, %s" % (NAMES.index(step) + 1, step))
    for x in faults:
        print("MISS  " + x)
    for x in notes:
        print("LOOK  " + re.sub(r"^Note: ", "", x))
    if not faults:
        print("ok    ready for the person to look at")
    return len(faults)


def check_file(p, f):
    """Everything one finished picture or clip needs before the person is asked."""
    f = inside(f)
    if not f or not os.path.isfile(full(f)):
        stop("there's no such file in this project")
    if not kind_of(f):
        stop("%s isn't a picture (%s) or a clip (%s)" % (f, ", ".join(ENDS["picture"]), ", ".join(ENDS["clip"])))
    filmed = kind_of(f) == "clip" and p.filmed(f)
    why = None if filmed else p.unreal(f)
    print("%-7s %s" % ("MISS" if why else "ok", why or ("it's filmed, so it needs no reality sheet" if filmed else "its reality sheet passes")))
    if not why and not filmed:
        p.remember_real(f)
        save(p.at("checks.json"), p.seen)
    if kind_of(f) == "picture":
        for r in p.measure(f):
            print("\n%s: %s\n%s" % (r["check"], {"none": "doesn't apply", "can't": "couldn't be measured here"}.get(r["end"], r["end"]), r["said"]))
    now = p.not_ready(f)
    bad = p.found(f, ("MISS", "can't"))
    print("\n" + ("Not ready: " + now[1].split("\n")[0] if now else "The person can be asked about it" + (", and has to be told about each MISS and UNSURE" if bad or p.found(f, ("UNSURE",)) else "")))
    return bool(now or bad)


def approve(p, thing, words, even_so=False, seen=""):
    if len(words.split()) < 1 or words.strip(". ") == "":
        stop("--words is what the person said. Without it nothing is approved")
    if NOT_YES.search(words):
        stop("that doesn't sound like a plain yes: \"%s\". If they want something changed, change it and show them again. If they did mean yes, ask them to say so plainly" % words)
    if thing in ("pictures", "clips"):
        stop("approve each shot's %s by its file, so nobody passes one they haven't seen" % thing[:-1])
    about = full(p.files(thing)[0] if thing in NAMES else thing)
    if seen and os.path.isfile(about) and sha(about) != seen.lower():
        stop("%s isn't the file the person saw. Show them this one, and ask again" % os.path.relpath(about, ROOT))
    if thing in NAMES:
        now, faults, _ = p.step()
        if now is None or NAMES.index(thing) < NAMES.index(now):
            print("ok    %s was already approved" % thing)
            return 0
        if thing != now:
            stop("we're on %s, so %s can't be approved yet" % (now, thing))
        if faults:
            stop("%s isn't ready: %s" % (thing, faults[0]))
        files = p.files(thing)
    else:
        name, thing = thing, inside(thing)
        if not thing or not os.path.isfile(full(thing)):
            stop("there's no step or file called %s" % name)
        if not kind_of(thing) and (mimetypes.guess_type(thing)[0] or "").startswith(("image/", "video/")):
            stop("save a picture as %s, or a clip as %s, so it can be checked" % (", ".join(ENDS["picture"]), ", ".join(ENDS["clip"])))
        files = [thing]
    marks = {f: sha(full(f)) for f in files}
    if seen and marks[files[0]] != seen.lower():                 # again, because the checks above can take a minute
        stop("%s changed just now, so it isn't the file the person saw" % files[0])
    more = {}
    if thing not in NAMES:
        now = p.not_ready(thing)
        if now:
            stop("%s can't be approved yet: %s" % (thing, now[1]))
        bad = p.found(thing, ("MISS", "can't")) if kind_of(thing) == "picture" else []
        if bad and not even_so:
            stop("the checks found something the person has to hear about first:\n  %s\nIf they were told and said yes anyway, add --even-so" % "\n  ".join(bad))
        more = {"rejections": record.rejections(p.shots, thing), **({"even_so": bad} if bad else {}), **({"filmed": True} if p.filmed(thing) else {})}
    p.ok[thing] = {"words": words, "date": datetime.date.today().isoformat(), "files": marks, **more}
    if thing == "release":
        p.ok[thing]["facts"] = p.d.get("release")
    save(p.at("approvals.json"), p.ok)
    print("ok    approved: %s, because the person said \"%s\"" % (thing, words))
    return 0


def approve_json(a):
    """Approves, and answers in one object. What a person would read goes to the error output."""
    why = None
    with contextlib.redirect_stdout(sys.stderr):
        try:
            approve(Project(a.name), a.thing, a.words, a.even_so, a.sha)
        except SystemExit as e:
            why = str(e)
        except Exception as e:                                    # its files can be edited by hand, so anything can be wrong with them
            why = "its files can't be read: %s: %s" % (type(e).__name__, e)
    if why:
        print(why, file=sys.stderr)
    print(json.dumps({"format": FORMAT, "ok": not why, **({"error": re.sub(r"^Stopped: ", "", why)} if why else {"name": a.name, "thing": a.thing if a.thing in NAMES else inside(a.thing)})}, ensure_ascii=False))
    return int(bool(why))


def take(p, a):
    if a.shot not in [n for n, _ in p.script_shots()]:
        stop("the script has no Shot %s" % a.shot)
    s = p.shots.setdefault(a.shot, {})
    if s.get("route") not in ROUTES:
        stop("choose a route for Shot %s first, in %s" % (a.shot, p.rel("shots.json")))
    if not os.path.isfile(full(a.file)):
        stop("%s isn't there. Save it first, even a rejected one, so nobody repeats it" % a.file)
    f = inside(a.file)
    if not f:
        stop("keep the file inside this project")
    kind = kind_of(f)
    if not kind:
        stop("%s isn't a picture (%s) or a clip (%s)" % (f, ", ".join(ENDS["picture"]), ", ".join(ENDS["clip"])))
    if a.kind and a.kind != kind:
        stop("%s is a %s by its name, not a %s" % (f, kind, a.kind))
    if a.result == "rejected" and len(a.why.split()) < 2:
        stop("--why has to name the fault, because the next try depends on it")
    if p.replan(a.shot, kind) >= TRIES:
        stop("%d were rejected, so change the plan before another try: frame film plan %s %s --why \"what is different now\"" % (p.replan(a.shot, kind), p.name, a.shot))
    if a.result == "kept" and not (kind == "clip" and s["route"] == "real"):
        why = p.unreal(f)
        if why:
            stop("%s can't be kept yet: %s" % (f, why))
        p.remember_real(f)
        save(p.at("checks.json"), p.seen)
    s.setdefault("takes", []).append({"kind": kind, "file": f, "tool": a.tool, "result": a.result, "why": a.why, "date": datetime.date.today().isoformat()})
    if a.result == "kept":
        s[kind] = f
    else:
        if s.get(kind) == f:
            del s[kind]
    save(p.at("shots.json"), p.shots)                             # first, because a rejection counted here already ends the approval
    if a.result == "rejected" and p.ok.pop(f, None):
        save(p.at("approvals.json"), p.ok)
    bad = len([t for t in p.takes(a.shot, kind) if t["result"] == "rejected"])
    print("ok    Shot %s, %s: %d tries, %d rejected" % (a.shot, kind, len(p.takes(a.shot, kind)), bad))
    return 0


def plan(p, a):
    if a.shot not in [n for n, _ in p.script_shots()]:
        stop("the script has no Shot %s" % a.shot)
    s = p.shots.setdefault(a.shot, {})
    if not (a.route or a.scene or a.layout or a.sheet or a.why):
        stop("say what to plan: --route, --scene, --layout, --sheet or --why")
    for k in ("scene", "layout", "sheet"):
        v = getattr(a, k)
        if v == "none":
            s.pop(k, None)
        elif v:
            if not os.path.isfile(full(v)):
                stop("%s isn't there" % v)
            s[k] = v
    if a.route:
        s["route"] = a.route
    due = {k: len([t for t in p.takes(a.shot, k) if t["result"] == "rejected"]) for k in ("picture", "clip") if p.replan(a.shot, k) >= TRIES}
    if due and len(a.why.split()) < 4:
        stop("--why has to say what is different in the plan now, after %d rejections" % max(due.values()))
    if due:
        s.setdefault("replanned", {}).update(due)
    if a.why:
        s.setdefault("plans", []).append({"date": datetime.date.today().isoformat(), "why": a.why})
    save(p.at("shots.json"), p.shots)
    print("ok    Shot %s: %s" % (a.shot, ", ".join("%s %s" % (k, s[k]) for k in ("route", "scene", "layout", "sheet") if s.get(k)) or a.why))
    return 0


def one_quality(word):
    """The word to keep, or None for 'none'."""
    if word is not None and not re.fullmatch(r"\w{1,12}", word):
        stop("a quality is one word, like 720p. What an AI can make: frame makers --json")
    return None if word == "none" else word


def new(a):
    a.quality = one_quality(a.quality)
    if not re.match(r"[a-z0-9][a-z0-9-]*$", a.name):
        stop("a project's name is small letters, numbers and dashes")
    d = full("stories", a.name)
    if os.path.isfile(os.path.join(d, "project.json")):
        stop("%s already exists. Carry on with: frame film next %s" % (a.name, a.name))
    secs = a.seconds or KINDS[a.kind]
    if not length(secs):
        stop("--seconds is the shortest and longest it may be, like 60:80")
    known = load(os.path.join(HERE, "formats.json"))["formats"]
    if a.format not in known:
        stop("--format has to be one of: " + ", ".join(known))
    os.makedirs(d, exist_ok=True)
    kept = []
    for f in sorted(os.listdir(os.path.join(HERE, "template"))):
        if f.endswith(".md"):
            kept += [f] if os.path.exists(os.path.join(d, f)) else []
            if f not in kept:
                shutil.copyfile(os.path.join(HERE, "template", f), os.path.join(d, f))
    save(os.path.join(d, "project.json"), {"title": a.title or a.name.replace("-", " ").title(), "kind": a.kind, "style": a.style, "seconds": secs, "format": a.format, "pace": a.pace, "quality": a.quality,
                                           "voices": {}, "rough_cut": [], "release": {"realistic": None, "labelled": None, "rights": "", "credits": ""}})
    print("ok    stories/%s is ready%s" % (a.name, ". Kept what was already there: " + ", ".join(kept) if kept else ""))
    return next_(Project(a.name), False)


def quality(p, word):
    """Shows or sets the one quality all the film's clips are made in. What is already made stays as it is."""
    if word is not None:
        p.d["quality"] = one_quality(word)
        save(p.at("project.json"), p.d)
    print("ok    %s" % ("clips are made in %s" % p.d["quality"] if p.d.get("quality") else "no quality is chosen, so each clip is made in the best the AI offers"))
    return 0


def doctor():
    bad = 0
    for need, ok, why in (
            [(m, importlib.util.find_spec(k) is not None, "python3 -m pip install " + m) for m, k in (("numpy", "numpy"), ("opencv-python", "cv2"), ("Pillow", "PIL"))] +
            [(c, shutil.which(c) is not None, "install ffmpeg") for c in ("ffmpeg", "ffprobe")]):
        bad += not ok
        print("%-5s %s%s" % ("ok" if ok else "MISS", need, "" if ok else ": " + why))
    mac = sys.platform == "darwin" and shutil.which("say") is not None
    print("%-5s Mac voices and face finder%s" % ("ok" if mac else "LOOK", "" if mac else ". The rough cut, the script timing, the lip check and the people check only work on a Mac"))
    free = shutil.disk_usage(ROOT).free / 1e9
    print("%-5s %.0f GB free" % ("ok" if free > 5 else "LOOK", free))
    return bad


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="what", required=True)
    sub.add_parser("doctor")
    for k in ("next", "status", "check", "cut", "approve", "take", "plan", "new", "quality"):
        s = sub.add_parser(k)
        s.add_argument("name")
        if k == "next":
            s.add_argument("--json", action="store_true")
        if k == "quality":
            s.add_argument("word", nargs="?")
        if k == "check":
            s.add_argument("file", nargs="?")
        if k == "approve":
            s.add_argument("thing")
            s.add_argument("--words", required=True)
            s.add_argument("--even-so", action="store_true")
            s.add_argument("--sha", default="")
            s.add_argument("--json", action="store_true")
        if k == "take":
            s.add_argument("shot")
            s.add_argument("file")
            s.add_argument("--kind", choices=["picture", "clip"])
            s.add_argument("--result", choices=["kept", "rejected"], required=True)
            s.add_argument("--why", default="")
            s.add_argument("--tool", default="")
        if k == "plan":
            s.add_argument("shot")
            s.add_argument("--route", choices=list(ROUTES))
            for o in ("scene", "layout", "sheet"):
                s.add_argument("--" + o)
            s.add_argument("--why", default="")
        if k == "new":
            s.add_argument("--title")
            s.add_argument("--kind", choices=list(KINDS), default="short")
            s.add_argument("--style", choices=STYLES, required=True)
            s.add_argument("--seconds")
            s.add_argument("--format", default="youtube")
            s.add_argument("--pace", type=float, default=3)
            s.add_argument("--quality")
    a = ap.parse_args(argv)
    if a.what == "doctor":
        return doctor()
    if a.what == "new":
        return new(a)
    if a.what == "approve" and a.json:
        return approve_json(a)
    p = Project(a.name)
    if a.what == "cut":
        if NAMES.index(p.step()[0] or "release") < NAMES.index("edit"):
            print("Note: some shots aren't approved yet, so this is only a preview")
        ok, said = tool("film.py", "cut", p.rel("edit.json"), p.film)
        print(said)
        return not ok
    return {"next": lambda: next_(p, a.json), "status": lambda: status(p), "check": lambda: check_file(p, a.file) if a.file else check(p), "approve": lambda: approve(p, a.thing, a.words, a.even_so, a.sha), "take": lambda: take(p, a), "plan": lambda: plan(p, a), "quality": lambda: quality(p, a.word)}[a.what]()


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
