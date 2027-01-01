"""One request, from the person's words to the result they approve. Everything is kept in frame-work/NAME/."""
import glob
import hashlib
import json
import os
import re
import shutil

import clips
import pics
from common import STILLS, Stop, clip_facts, is_clip, load, need, run, save, say, sha

KINDS = ("photo", "gif", "clip")
VAGUE = re.compile(r"\b(nice|beautiful|good|great|cool|awesome|professional|perfect|amazing|high.quality|realistic|better|stunning|premium)\b", re.I)
FORBID = re.compile(r"\b(no|not|without|don't|do not|never|avoid|remove)\b", re.I)
HARMLESS = re.compile(r"\b(no problem|no worries|not bad|(don't|dont|do not) (change|touch) (a thing|anything|it)|(don't|dont|do not) mind( [a-z]+){0,4})\b", re.I)
NOT_YES = re.compile(r"\?|\b(no|nope|not|don't|dont|doesn't|never|wait|hate|isn't|isnt|wrong|worse|stop|but|except|unless|if|instead|maybe|perhaps|guess|later)\b", re.I)
A_YES = re.compile(r"\b(yes|yeah|yep|yup|ok|okay|sure|approved?|agreed?|right|correct|perfect|great|good|fine|love|lovely|wonderful|happy|go ahead|go for it|go with|that one|this one|use (it|that|this|v\d+)|haan?|theek|sahi)\b", re.I)
SMALL = set("a an the is are of in on at to and or with from by it its there this that has have be as for one only there exactly just single".split())
TRIES = 2


def words(t):
    return {w for w in re.findall(r"[a-z0-9']+", t.lower()) if w not in SMALL and len(w) > 1}


def stem(w):
    return re.sub(r"(ing|ed|es|s|ly)$", "", w) if len(w) > 4 else w


class Job:
    def __init__(self, name, root="frame-work"):
        need(re.match(r"^[a-z0-9][a-z0-9-]*$", name), "use small letters, numbers and dashes for the name")
        self.name, self.dir = name, os.path.join(root, name)
        self.ask_path, self.state_path = os.path.join(self.dir, "request.json"), os.path.join(self.dir, "state.json")

    def open(self):
        self.ask = load(self.ask_path, "request called %s" % self.name)
        self.state = load(self.state_path, "saved progress")
        return self

    def keep(self):
        save(self.state_path, self.state)

    # ------------------------------------------------------------ the request

    def new(self, kind, said):
        need(kind in KINDS, "the kind is photo, gif or clip")
        need(said.strip(), "write down what the person asked for, in their own words")
        need(not os.path.exists(self.dir), "%s is already there. Use another name" % self.dir)
        os.makedirs(os.path.join(self.dir, "versions"))
        save(self.ask_path, {"kind": kind, "words": said.strip(), "shape": "", "use": "", "style": "", "must": [], "never": [], "moves": [], "assumed": [],
                             **({"seconds": 3 if kind == "gif" else 5, "camera": "still"} if kind != "photo" else {}), **({"limit_mb": 5, "width": 640} if kind == "gif" else {})})
        save(self.state_path, {"agreed": None, "versions": {}, "approved": {}, "rejected": []})

    def stages(self):
        return ["still"] if self.ask["kind"] == "photo" else ["still", "move"]

    def items(self, stage):
        rows = [("m%d" % (i + 1), t) for i, t in enumerate(self.ask["must"])] + [("n%d" % (i + 1), t) for i, t in enumerate(self.ask["never"])]
        return rows + ([("a%d" % (i + 1), t) for i, t in enumerate(self.ask["moves"])] if stage == "move" else [])

    def faults(self):
        a, out = self.ask, []
        if a.get("kind") not in KINDS:
            return ["kind has to be photo, gif or clip"]
        for k in ("must", "never", "moves", "assumed"):
            if not isinstance(a.get(k), list) or not all(isinstance(t, str) and t.strip() for t in a.get(k, [])):
                return ["%s has to be a list of sentences" % k]
        m = re.match(r"^(\d+(?:\.\d+)?):(\d+(?:\.\d+)?)$", str(a.get("shape", "")))
        if not m or not float(m[1]) or not float(m[2]):
            out.append("shape is missing. Use 1:1, 16:9, 9:16, 4:5 or another width:height")
        for k in ("use", "style"):
            if not str(a.get(k, "")).strip():
                out.append("%s is missing. If the person didn't say, choose one and list it under assumed" % k)
        if len(a["must"]) < 2:
            out.append("must needs at least two things that have to be there")
        if len(a["must"]) > 12:
            out.append("must has %d things. Keep the 12 that matter" % len(a["must"]))
        if a["kind"] != "photo":
            if not a["moves"]:
                out.append("moves is empty. Say what moves")
            if len(a["moves"]) > 3:
                out.append("more than 3 things move. Keep the 3 that matter, or make more clips")
            if not isinstance(a.get("seconds"), (int, float)) or not 0.5 <= a["seconds"] <= 30:
                out.append("seconds has to be from 0.5 to 30")
            if a.get("camera") not in ("still", "moves"):
                out.append("camera is still or moves")
        if a["kind"] == "gif" and not (isinstance(a.get("limit_mb"), (int, float)) and a["limit_mb"] > 0 and isinstance(a.get("width"), int) and a["width"] >= 100):
            out.append("a gif needs limit_mb and width")
        for _, t in self.items("move"):
            v = VAGUE.search(t)
            if v:
                out.append("'%s': nobody can check '%s'. Say what it looks like" % (t, v[0]))
            if len(t.split()) > 18:
                out.append("'%s' is too long to check. Split it" % t)
        said = FORBID.search(HARMLESS.sub("", str(a.get("words", ""))))
        if said and not a["never"] and not any(FORBID.search(t) for t in a["assumed"]):
            out.append("they said '%s', but never is empty. Put what they don't want there, or explain it under assumed" % said[0])
        both = [t for t in a["must"] if t in a["never"]]
        out += ["'%s' is both wanted and not wanted" % t for t in both]
        return out

    def mark(self, seen=False):
        """Changes when the request does. With seen, the length and size of the finished file don't count: they don't change what a viewer saw."""
        ask = {k: v for k, v in self.ask.items() if not seen or k not in ("seconds", "width", "limit_mb")}
        return hashlib.sha256(json.dumps(ask, sort_keys=True).encode()).hexdigest()

    def agree(self, said):
        need(not self.faults(), "the list has gaps: " + "; ".join(self.faults()))
        yes(said)
        self.state["agreed"] = {"mark": self.mark(), "words": said}
        self.keep()

    def listing(self):
        a = self.ask
        print('You asked for: "%s"\n' % a["words"])
        print("%s, %s, %s, for %s%s" % (a["kind"].capitalize(), a["shape"], a["style"], a["use"], "" if a["kind"] == "photo" else ", %g seconds" % a["seconds"]))
        for head, rows in (("It must show", a["must"]), ("It must not show", a["never"]), ("What moves", a["moves"] if a["kind"] != "photo" else []), ("I chose these for you", a["assumed"])):
            if rows:
                print("\n%s:" % head + "".join("\n- " + t for t in rows))

    # ------------------------------------------------------------ the prompt

    def prompt_path(self, stage):
        return os.path.join(self.dir, "prompt-%s.txt" % stage)

    def prompt_faults(self, stage):
        """Returns (must be fixed, worth a look)."""
        p = self.prompt_path(stage)
        if not os.path.isfile(p):
            return ["write the prompt in %s" % p], []
        with open(p, encoding="utf-8") as f:
            text = f.read().strip()
        bad, look, have = [], [], {stem(w) for w in words(text)}
        for i, t in self.items(stage):
            if i[0] == "n" or (stage == "move" and i[0] == "m"):
                continue                                          # things not wanted stay out of the prompt, and a start picture already shows the rest
            w = {stem(x) for x in words(t)}
            others = {stem(x) for j, o in self.items(stage) if j != i for x in words(o)}
            w = (w - others) or w                                 # judge it by its own words, not by ones other lines share
            if w and len(w & have) < 0.5 * len(w):
                bad.append("the prompt leaves out '%s', from: %s" % (", ".join(x for x in dict.fromkeys(re.findall(r"[a-z0-9']+", t.lower())) if stem(x) in w - have), t))
        n = len(text.split())
        if n < 12:
            bad.append("the prompt is only %d words" % n)
        if n > (120 if stage == "move" else 180):
            look.append("the prompt is %d words. Long ones get parts ignored, so cut what isn't on the list" % n)
        f = FORBID.findall(text)
        if f:
            look.append("it says %s. Naming a thing invites it, so say what should be there instead" % ", ".join("'%s'" % x.lower() for x in dict.fromkeys(f)))
        return bad, look

    # ------------------------------------------------------------ versions

    def versions(self, stage):
        return {k: v for k, v in self.state["versions"].items() if v["stage"] == stage}

    def path(self, v):
        return os.path.join(self.dir, self.state["versions"][v]["file"])

    def whole(self, v):
        """The file is still the one that was added."""
        return os.path.isfile(self.path(v)) and sha(self.path(v)) == self.state["versions"][v]["sha"]

    def stage(self):
        for s in self.stages():
            a = self.state["approved"].get(s)
            if not a or not self.whole(a["version"]):
                return s
        return None

    def version(self, v):
        need(v in self.state["versions"], "there is no version %s" % v)
        need(self.whole(v), "%s has changed or gone since it was added" % self.path(v))
        return self.state["versions"][v]

    def settled(self):
        need(self.state["agreed"] and self.state["agreed"]["mark"] == self.mark(), "the person hasn't agreed to this list yet")

    def add(self, src, note="", parent=None, stage=None, maker=""):
        stage = stage or self.stage()
        need(stage, "this is already approved")
        self.settled()
        need(os.path.isfile(src), "there is no file at %s" % src)
        need(is_clip(src) if stage == "move" else src.lower().endswith(STILLS), "this step needs a %s" % ("clip" if stage == "move" else "picture"))
        h = sha(src)
        twin = [k for k, v in self.state["versions"].items() if v["sha"] == h]
        need(not twin, "that is the same file as %s" % "".join(twin[:1]))
        if stage == "move":
            clip_facts(src)
            plain = []
        else:
            plain = pics.facts(src, self.ask["shape"])
        v = "v%d" % (len(self.state["versions"]) + 1)
        name = "versions/%s%s" % (v, os.path.splitext(src)[1].lower())
        shutil.copyfile(src, os.path.join(self.dir, name))
        self.state["versions"][v] = {"stage": stage, "file": name, "sha": h, "note": note, "parent": parent, "plain": plain, "seen": None, "maker": maker}
        self.keep()
        say("ok", "added as %s" % v)
        for t in plain:
            say("LOOK", t)
        if stage == "move":
            still = self.path(self.state["approved"]["still"]["version"])
            self.state["versions"][v]["plain"] = clips.steady(self.path(v), still, self.ask["camera"], self.ask["seconds"] if self.ask["kind"] == "clip" else None)
            self.keep()
        return v

    def waiting(self, stage):
        """Versions of this step nobody has looked at, or that were judged on another list."""
        ids = [i for i, _ in self.items(stage)]
        return [k for k, v in self.versions(stage).items() if k not in self.state["rejected"] and self.whole(k) and (not v["seen"] or v["seen"]["ids"] != ids or v["seen"]["mark"] != self.mark(seen=True))]

    def look(self, v):
        """The file a viewer is given for one version: itself, the moments of a clip, or a smaller copy if an AI couldn't open it."""
        src, clip = self.path(v), is_clip(self.path(v))
        if clip:
            src = os.path.join(self.dir, "versions", v + "-moments.png")
            pics.write_png(src, pics.strip(self.path(v)))
        d = pics.for_viewer(src, os.path.join(self.dir, "versions", v + "-view"))
        boxes = [pics.smaller(b, d["scale"]) for b in self.state["versions"][v].get("boxes") or []]
        return {"id": v, "sha": self.state["versions"][v]["sha"], "file": self.path(v), "moments": clip, **d, "boxes": boxes}

    def brief(self):
        """What a fresh viewer gets: the words, and each picture. It names no favourite, so they can't just agree."""
        stage = self.stage() or self.stages()[-1]
        todo = self.waiting(stage)
        need(self.versions(stage), "there are no versions yet")
        need(todo, "every version has been looked at")
        return stage, [self.look(v) for v in todo]

    def brief_text(self, stage, looks, attached=False):
        """attached: the pictures go along with the words, in this order, so no file is named."""
        t = ["You are checking pictures you have never seen. %s and answer from what you can see, not from what was probably meant." % ("Look at each attached picture" if attached else "Open each file below"),
             "Count things. Enlarge hands, faces, writing and places where things touch. If you can't tell, say \"unsure\".\n"]
        for i, d in enumerate(looks):
            t.append("%s: %s%s" % (d["id"], "picture %d of %d" % (i + 1, len(looks)) if attached else os.path.abspath(d["view"]),
                                   "   (moments of one clip, in order. The times written in the corners were added for you, so ignore them as writing)" if d["moments"] else ""))
            if d["scale"] < 1:
                t.append("    This is a smaller copy, %d by %d. The original is %d by %d. Say \"unsure\" about anything too small to see in it." % (d["view_width"], d["view_height"], d["width"], d["height"]))
            if d["boxes"]:
                t.append("    Part of it was replaced, inside left,top,width,height %s. Enlarge that and look for a patch, an edge or a colour that doesn't belong." % " and ".join(d["boxes"]))
        t.append("\nFor each one, is this true?")
        t += ["%s: %s" % (i, x if i[0] != "n" else "This is NOT there: " + x) for i, x in self.items(stage)]
        t.append("\nThen list under \"extra\" anything broken or odd: wrong fingers, melted or doubled parts, things that couldn't stand or hold, unreadable writing.")
        t.append("Reply with only this JSON, with every version and every line. Say what you saw each time, in a few words.")
        t.append(json.dumps({looks[0]["id"]: {**{i: ["yes, no or unsure", "what you saw"] for i, _ in self.items(stage)}, "extra": ["..."]}}))
        return "\n".join(t)

    def judge(self, path):
        got = load(path, "answer from the viewer")
        need(isinstance(got, dict) and got, "the answer has no versions in it")
        ready = {}
        for v, a in got.items():
            stage = self.version(v)["stage"]
            ids, keep = [i for i, _ in self.items(stage)], {}
            need(isinstance(a, dict), "%s has no answers" % v)
            for i in ids:
                r = a.get(i)
                need(isinstance(r, list) and len(r) == 2 and r[0] in ("yes", "no", "unsure") and str(r[1]).strip(), "%s has no full answer for %s" % (v, i))
                keep[i] = [r[0], str(r[1])]
            notes = {r[1].strip().lower() for r in keep.values()}
            need(len(keep) < 2 or len(notes) > 1, "%s has the same note on every line. The viewer has to say what they saw each time" % v)
            need(isinstance(a.get("extra"), list), "%s has no \"extra\" list. An empty list is fine" % v)
            ready[v] = {"ids": ids, "mark": self.mark(seen=True), "answers": keep, "extra": [str(x) for x in a["extra"] if str(x).strip()]}
        for v, r in ready.items():
            self.state["versions"][v]["seen"] = r
        self.keep()
        for v in ready:
            print(self.score(v))
            for t in self.missing(v):
                print("  - " + t)

    def missing(self, v):
        r = self.state["versions"][v]
        text, out = dict(self.items(r["stage"])), []
        for i, (a, why) in (r["seen"] or {"answers": {}})["answers"].items():
            if a != "yes":
                out.append("%s%s (%s)" % ("not sure: " if a == "unsure" else "there, but not wanted: " if i[0] == "n" else "missing: ", text.get(i, i), why))
        return out + ["odd: " + x for x in (r["seen"] or {"extra": []})["extra"]] + ["measured: " + x for x in r["plain"]]

    def score(self, v):
        s = self.state["versions"][v]["seen"]
        if not s:
            return "%s: nobody has looked yet" % v
        return "%s: %d of %d right%s" % (v, sum(a[0] == "yes" for a in s["answers"].values()), len(s["answers"]), ", %d odd" % len(s["extra"]) if s["extra"] else "")

    def best(self, stage):
        wait = self.waiting(stage)
        rows = [(sum(a[0] == "yes" for a in v["seen"]["answers"].values()) - len(v["seen"]["extra"]) * 0.25 - len(v["plain"]) * 0.25, k)
                for k, v in self.versions(stage).items() if v["seen"] and k not in self.state["rejected"] and k not in wait]
        return max(rows, key=lambda r: (r[0], -int(r[1][1:])))[1] if rows else None

    def sheet(self):
        stage = self.stage() or self.stages()[-1]
        rows = [(k, self.path(k), self.score(k).split(": ", 1)[1]) for k in self.versions(stage) if k not in self.state["rejected"] and self.whole(k)]
        out = os.path.join(self.dir, "compare-%s.png" % stage)
        pics.sheet(rows, out)
        return out

    def fix(self, parent, edited, boxes, aim, maker=""):
        v = self.version(parent)
        need(parent not in self.state["rejected"], "%s was rejected. Start from the best version" % parent)
        need(aim.strip(), "say what this puts right, with --for m3 (its line in the list), or a few words")
        need(not re.match(r"^[mn]\d+$", aim) or aim in dict(self.items("still")), "there is no line %s in the list" % aim)
        need(v["stage"] == "still", "only a still can be fixed this way. For a clip, fix its still or make the clip again")
        need(self.stage() == "still", "the still is already approved. Run reopen first")
        out = os.path.join(self.dir, "fix.png")
        r = pics.put_back(self.path(parent), edited, boxes, out)
        for b in r["undone"]:
            say("ok", "the edit had also changed %d,%d,%d,%d. That's undone" % b)
        for t in r["notes"]:
            say("LOOK", t)
        new = self.add(out, "fixed from %s at %s" % (parent, " and ".join(boxes)), parent, maker=maker)
        os.remove(out)
        self.state["versions"][new]["plain"] += r["notes"]
        self.state["versions"][new].update(aim=aim.strip(), boxes=boxes)
        self.keep()
        say("ok", "outside the box, every pixel is the same as %s" % parent)
        return new

    def approve(self, v, said, even_so=False, seen=""):
        yes(said)
        r = self.version(v)
        same(v, seen, r["sha"])
        self.settled()
        need(v not in self.state["rejected"], "%s was rejected" % v)
        need(r["stage"] == self.stage(), "%s isn't from the step that is open" % v)
        need(v not in self.waiting(r["stage"]), "a fresh viewer has to look at %s first" % v)
        left = self.missing(v)
        need(not left or even_so, "%s still has faults. Show them to the person, and add --even-so only if they accept them:\n  - %s" % (v, "\n  - ".join(left)))
        self.state["approved"][r["stage"]] = {"version": v, "words": said, "accepted": left}
        self.keep()

    def reject(self, v, why):
        self.version(v)
        need(why.strip(), "say why")
        need(v not in [a["version"] for a in self.state["approved"].values()], "%s is approved. Run reopen first" % v)
        if v not in self.state["rejected"]:
            self.state["rejected"].append(v)
        self.state["versions"][v]["why"] = why
        self.keep()

    def reopen(self, stage, why):
        need(stage in self.state["approved"], "%s isn't approved" % stage)
        need(why.strip(), "say why")
        for s in self.stages()[self.stages().index(stage):]:
            a = self.state["approved"].pop(s, None)
            if a and s != stage:
                self.state["rejected"] += [k for k in self.versions(s) if k not in self.state["rejected"]]
        self.keep()

    def stuck(self, stage):
        """What has been fixed TRIES times and is still wrong, in the words of the list."""
        b, count, text = self.best(stage), {}, dict(self.items(stage))
        for k, v in self.versions(stage).items():
            t = v.get("aim")
            if not t or not v["seen"]:
                continue
            now = v["seen"]["answers"].get(t)
            if k in self.state["rejected"] or (now[0] != "yes" if now else bool(v["seen"]["extra"])):
                count[t] = count.get(t, 0) + 1
        bad = {i for i, a in self.state["versions"][b]["seen"]["answers"].items() if a[0] != "yes"}
        return [text.get(t, t) for t, n in count.items() if n >= TRIES and (t in bad or t not in text)]

    def result(self):
        return os.path.join(self.dir, "result" + {"photo": ".png", "gif": ".gif", "clip": ".mp4"}[self.ask["kind"]])

    def finish(self, looks=None):
        """True if it came out well. It's saved either way, and what is worth a look is added to looks."""
        need(not self.stage(), "%s isn't approved yet" % self.stage())
        out, last = self.result(), self.stages()[-1]
        src = self.path(self.state["approved"][last]["version"])
        good = True
        if self.ask["kind"] == "photo":
            if src.endswith(".png"):
                shutil.copyfile(src, out)
            else:
                pics.write_png(out, pics.picture(src))
        elif self.ask["kind"] == "gif":
            s = self.ask["seconds"]
            good = clips.loop(src, out, max(0.5, s * 0.6), s * 1.2, "auto", self.ask["width"], self.ask["limit_mb"], looks)
        elif src.endswith(".mp4"):
            shutil.copyfile(src, out)
        else:
            run(["ffmpeg", "-v", "error", "-y", "-i", src, "-c:v", "libx264", "-crf", "16", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", out])
        self.state["done"] = {"from": sha(src), "sha": sha(out), "mark": self.mark()}
        self.keep()
        say("ok", "saved %s" % out)
        return good

    # ------------------------------------------------------------ what now

    def where(self):
        """(who acts, a fixed word for what). Only reads, so it can be asked at any time."""
        g, stage = self.state["agreed"], self.stage()
        if self.faults():
            return "you", "list"
        if not g or g["mark"] != self.mark():
            return "person", "agree"
        if not stage:
            d, last = self.state.get("done"), self.path(self.state["approved"][self.stages()[-1]]["version"])
            made = d and d["from"] == sha(last) and os.path.isfile(self.result()) and sha(self.result()) == d["sha"]
            return ("done", "done") if made else ("you", "finish")
        if not [k for k in self.versions(stage) if k not in self.state["rejected"] and self.whole(k)]:
            return ("you", "prompt") if self.prompt_faults(stage)[0] else ("person", "make")
        return ("you", "view") if self.waiting(stage) else ("person", "choose")

    def next(self):
        """(who acts, what to do)"""
        me = "frame %%s %s" % self.name
        do = self.where()[1]
        if do == "list":
            bad = self.faults()
            return "you", "Turn the person's words into the list in %s:\n- %s" % (self.ask_path, "\n- ".join(bad))
        if do == "agree":
            return "person", "Show the list (%s) and ask if it's right. Then: %s --words \"what they said\"" % (me % "list", me % "agree")
        if do == "finish":
            return "you", "Make the finished file: %s" % (me % "finish")
        if do == "done":
            return "done", "Finished: %s. Show it to the person" % self.result()
        stage = self.stage()
        what = "clip" if stage == "move" else "picture"
        if do == "prompt":
            bad, _ = self.prompt_faults(stage)
            return "you", "Write the prompt for the %s in %s:\n- %s" % (what, self.prompt_path(stage), "\n- ".join(bad))
        if do == "make":
            gone = [k for k in self.versions(stage)]
            extra = "\nAll %d so far were rejected. Change the plan, not just the words: another angle, a simpler scene, a reference picture, or another tool." % len(gone) if gone else ""
            start = " Attach the approved still, %s, as the first frame." % self.path(self.state["approved"]["still"]["version"]) if stage == "move" else ""
            return "person", "Ask before sending, and say how many. Then make %s from %s.%s Add each one: %s FILE%s" % (
                "1 or 2 clips" if stage == "move" else "2 to 4 pictures", self.prompt_path(stage), start, me % "add", extra)
        if do == "view":
            todo = self.waiting(stage)
            return "you", "Give the words from '%s' to a fresh viewer that hasn't seen this work. Save its JSON, then: %s ANSWER.json. Waiting: %s" % (me % "brief", me % "judge", ", ".join(todo))
        b = self.best(stage)
        left, stuck = self.missing(b), self.stuck(stage)
        text = "Show the person %s. Closest: %s" % (self.sheet(), self.score(b))
        if left:
            text += "\n- " + "\n- ".join(left)
        if stuck:
            text += "\nStill wrong after %d fixes: %s. Stop fixing it this way. Use another angle, a reference picture, a new start, or another tool." % (TRIES, "; ".join(stuck))
        elif left and stage == "still":
            text += "\nTo fix one thing: edit %s asking only for that change, then %s %s EDITED --for LINE --box left,top,width,height (in pixels of that picture)" % (self.path(b), me % "fix", b)
        elif left:
            text += "\nTo change it: fix the prompt and make another clip, or go back to the still with '%s still --why \"...\"'" % (me % "reopen")
        text += "\nIf they say yes: %s %s --words \"what they said\"%s" % (me % "approve", b, " --even-so" if left else "")
        return "person", text


def same(what, seen, now):
    """The person said yes to what they saw, so it has to be that exact file."""
    need(not seen or seen.lower() == now, "%s isn't the file the person saw. Show them this one, and ask again" % what)


def yes(said):
    need(said.strip(), "quote what the person said")
    need(A_YES.search(said) or HARMLESS.search(said), "'%s' doesn't read as a yes. Ask again" % said)
    need(not NOT_YES.search(HARMLESS.sub("", said)), "'%s' isn't a plain yes. If they asked something or want a change, deal with that, then ask again" % said)


def all_jobs(root="frame-work"):
    return sorted(os.path.basename(os.path.dirname(p)) for p in glob.glob(os.path.join(root, "*", "state.json")))
