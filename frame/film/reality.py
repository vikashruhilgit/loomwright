#!/usr/bin/env python3
"""Asks one question before anything is made: could this really happen in this place? Works for any story.

  frame tool reality new   NAME FILE       start the sheet for one picture or clip, such as assets/my_story_shot1.png. It goes in episodes/NAME/reality/
  frame tool reality brief SHEET.md        print the whole brief for a fresh reviewer
  frame tool reality check SHEET.md        does the sheet hold together, and did someone fresh agree?

Code checks what code can decide: every part is there, nothing fixed moves, and every reach is long enough.
Whether it can really happen is judged by someone who hasn't seen this work. Give them the brief word for word.
A picture of a planned place also has to pass before_send, which 'check' runs.
In a film, 'frame film' won't keep or approve a picture or clip until the sheet that makes it passes. Nothing here can tell who wrote a review.
"""
import hashlib
import os
import re
import subprocess
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get("FRAME_PROJECT") or os.getcwd()      # the person's project. Frame's own files sit beside this one
MAX_REACH_CM, MIN_WORDS, MIN_DIFFERENT = 300.0, 120, 50
SECTIONS = ["real space", "fixed or free", "support", "cause", "reach", "gravity and materials", "before and after", "what the viewer perceives"]
EMPTY = re.compile(r"\[\[|\b(tbd|todo|to be decided)\b|\A\s*(n/?a|none|same as (above|shot \S+)|\.\.\.)\s*\.?\s*\Z", re.I)
NO_PUSH = set("none nothing code script rig magic unknown tbd keyframe keyframes animation cgi vfx teleport composite compositing".split())
REALLY_MOVES = set("handle door lid light water plug shadow steam drip smoke shutter latch lamp clock dust glow reflection curtain kettle cup pot teapot".split())
LINKS = set("from on of in at by against under over near beside toward towards for to into across behind above below with".split())
BUILT_IN = ("wall tap faucet spigot sink basin washbasin counter countertop window windowsill sill doorframe floor ceiling beam stove hearth cupboard shelf "
            "pole pavement road ground stairs").split()


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


def norm(text):
    for a, b in (("‘", "'"), ("’", "'"), ("“", '"'), ("”", '"'), ("–", "-"), ("—", "-")):
        text = text.replace(a, b)
    return " ".join(re.sub(r"[*_`]", "", text).lower().split())


def split_sheet(text):
    """(header, {part: words}, parts that appear twice)"""
    head, out, twice, name = [], {}, [], None
    for line in text.splitlines():
        m = re.match(r"##(?!#)\s*(?:\d+[.)]\s*)?(.+?)\s*$", line)
        if m:
            name = re.sub(r"\s*\(.*\)$", "", m.group(1)).lower()
            if name in out:
                twice.append(name)
            out.setdefault(name, [])
        elif name is None:
            head.append(line)
        else:
            out[name].append(line)
    return "\n".join(head), {k: "\n".join(v).strip() for k, v in out.items()}, twice


def field(text, name):
    m = re.search(r"^%s:[ \t]*(.*)$" % re.escape(name), text, re.M)
    return m.group(1).strip() if m else None


def files(text, name):
    found = re.findall(r"^%s:[ \t]*(.+?)\s*$" % name, split_sheet(text)[0], re.M)
    return [re.sub(r"^\./", "", v.split()[0]) for v in found if not v.lower().startswith("none")]


def prompts(text):
    body = split_sheet(text)[1].get("prompt", "")
    return [p for p in re.split(r"\n\s*\n", body) if p.strip() and not p.strip().lower().startswith("none")]


def fingerprint(path):
    """The sheet, its pictures and the story's facts. Change any of them and the review no longer counts."""
    text = read(path)
    h = hashlib.sha256("\n".join(l for l in text.splitlines() if not l.startswith("Blind review:")).encode())
    for f in files(text, "Frame") + files(text, "Facts"):
        p = os.path.join(ROOT, f)
        if os.path.isfile(p):
            with open(p, "rb") as b:
                h.update(b.read())
    return h.hexdigest()


def cm(cell):
    c = re.sub(r"^(about|roughly|approx\.?|~)\s*", "", re.sub(r"\(.*?\)", "", cell).strip().lower())
    m = re.match(r"^(\d+(?:\.\d+)?)(?:\s*(?:-|–|to)\s*(\d+(?:\.\d+)?))?\s*(cm|mm|m)?$", c)
    return [float(v) * {"cm": 1, "mm": 0.1, "m": 100, None: 1}[m[3]] for v in m.groups()[:2] if v] if m else None


def contacts(reach):
    rows = [[c.strip() for c in l.strip().strip("|").split("|")] for l in reach.splitlines() if l.strip().startswith("|") and not re.match(r"^\s*\|[\s:|-]+\|\s*$", l)]
    return rows[1:] if rows and rows[0][0].lower() == "moving thing" else rows


def is_fixed(thing, fixed):
    """'Water from the tap' is water and a 'cupboard door' swings, but 'mouth of the tap' is the tap."""
    low = thing.lower()
    if re.search(r"\bof (light|sun)|\b(light|sun) ?beam", low):
        return False
    words = re.findall(r"[a-z]+", low)
    while words and words[0] in LINKS:
        words = words[1:]
    i = next((i for i, w in enumerate(words) if w in LINKS), None)
    if i and words[i] == "of" and words[i - 1] not in REALLY_MOVES:
        words = words[i + 1:]
    own = []
    for w in words:
        if w in LINKS:
            break
        own.append(w.rstrip("s"))
    return bool(own) and own[-1] not in REALLY_MOVES and any(f.rstrip("s") in own for f in fixed if f)


def key_words(text):
    return {w.rstrip("s") for w in re.findall(r"[a-z]{3,}", norm(text))} - {"the", "and", "its", "her", "his"}


def said(space, a, b):
    """Every length that Real space gives in a sentence naming both things."""
    out = []
    for s in re.split(r"(?<=[.!?])\s+|\n+", re.sub(r"\b(approx|est)\.", r"\1", space)):
        if key_words(s) & key_words(a) and key_words(s) & key_words(b):
            out += [max(cm(m[0])) for m in re.finditer(r"\d+(?:\.\d+)?(?:\s*(?:-|–|to)\s*\d+(?:\.\d+)?)?\s*(?:cm|mm|m)\b", s.lower())]
    return out


def sheet_faults(path):
    text = read(path)
    head, part, twice = split_sheet(text)
    out = ["the part '%s' appears twice" % t for t in twice]
    out += ["'%s:' is missing" % n for n in ("Asset", "Facts", "Magic", "Fixed things moved", "Verdict", "Reason", "Starts from") if not field(head, n)]
    out += ["'%s:' isn't filled in" % n for n in ("Reason", "Starts from") if "[[" in (field(head, n) or "")]
    for n in SECTIONS:
        if n not in part:
            out.append("the part '## %s' is missing" % n)
        elif len(set(part[n].lower().split())) < 6 or EMPTY.search(part[n]):
            out.append("the part '%s' has no real reasoning" % n)
    space, free = part.get("real space", ""), part.get("fixed or free", "")
    if space and not re.search(r"\d\s*(cm|mm|m)\b", space):
        out.append("Real space gives no real size in cm or m")
    facts = files(text, "Facts")
    out += ["%s isn't there: %s" % (k, f) for k in ("Facts", "Frame") for f in files(text, k) if not os.path.isfile(os.path.join(ROOT, f))]
    magic = field(head, "Magic") or ""
    if magic and not re.match(r"none\b", magic, re.I):
        q = re.search(r'["“](.+?)["”]', magic)
        story = " ".join(norm(read(os.path.join(ROOT, f))) for f in facts if os.path.isfile(os.path.join(ROOT, f)))
        if not q or len(q[1].split()) < 5 or norm(q[1]) not in story:
            out.append("Magic is 'none', or quotes at least five words from the story's facts")
    f1, f2 = re.search(r"^Fixed:[ \t]*(.+)$", free, re.M), re.search(r"^Free:[ \t]*(.+)$", free, re.M)
    if not f1 or not f2:
        out.append("Fixed or free needs a 'Fixed:' line and a 'Free:' line")
    named = [w.strip().lower().rstrip(".") for w in f1[1].split(",")] if f1 else []
    out += ["'%s' is built in, so it can't be free" % x.strip() for x in (f2[1].split(",") if f2 else []) if is_fixed(x, BUILT_IN)]
    if (field(head, "Fixed things moved") or "none").lower().rstrip(".") not in ("none", "no", "nothing"):
        out.append("a fixed thing is moved: %s" % field(head, "Fixed things moved"))
    reach = part.get("reach", "")
    rows, none = contacts(reach), re.match(r"\s*Contacts:\s*none\b", reach, re.I)
    if bool(rows) == bool(none):
        out.append("Reach needs either a table of contacts or 'Contacts: none'")
    for r in rows:
        if len(r) != 5:
            out.append("a contact needs five cells: %s" % " | ".join(r))
            continue
        mover, target, far, push, can = r
        d, c = cm(far), cm(can)
        if is_fixed(mover, BUILT_IN) or norm(mover) in named:
            out.append("'%s' is fixed, so it can't move to '%s'" % (mover, target))
        if not d or not c:
            out.append("'%s' to '%s' needs a real distance and reach in cm, not '%s' and '%s'" % (mover, target, far, can))
            continue
        if min(c) < max(d):
            out.append("'%s' can reach %g cm, and '%s' is %g cm away" % (mover, min(c), target, max(d)))
        if max(c) > MAX_REACH_CM:
            out.append("a reach of %g cm for '%s' is more than anything in a room" % (max(c), mover))
        if not re.search(r"[A-Za-z]", push) or set(re.findall(r"[a-z]+", push.lower())) & NO_PUSH:
            out.append("nothing real pushes '%s': '%s'" % (mover, push))
        if not any(abs(x - max(d)) < 0.01 for x in said(space, mover, target)):
            out.append("Real space has no sentence that names '%s' and '%s' with %g cm" % (mover, target, max(d)))
    if "prompt" not in part:
        out.append("the part '## Prompt' is missing: the prompts word for word, or 'None' and why")
    makes = files(text, "Makes")
    out += ["Makes has to be one file under assets/, not '%s'" % m for m in makes if ".." in m or not re.match(r"assets/.+\.\w+$", m)]
    if any(re.search(r"\.(mp4|mov|webm|m4v)$", m, re.I) for m in makes) and not files(text, "Frame"):
        out.append("a clip starts from a picture, so name it on a 'Frame:' line")
    verdict = (field(head, "Verdict") or "").upper().rstrip(".")
    if verdict != "POSSIBLE":
        out.append("the sheet's own verdict is '%s'. Change the staging, or take it to the person" % (verdict or "missing"))
    return out


def review_path(path):
    return os.path.join(os.path.dirname(path), "reviews", os.path.basename(path))


def review_faults(path):
    rev = review_path(path)
    if not os.path.isfile(rev):
        return ["nobody fresh has reviewed it. Run: frame tool reality brief %s" % os.path.relpath(path, ROOT)]
    text, out = read(rev), []
    if field(text, "Sheet SHA-256") != fingerprint(path):
        return ["the sheet, a picture or the story's facts changed after the review, so get a new one"]
    if norm(field(text, "Verdict") or "").rstrip(".") != "possible":
        out.append("the reviewer didn't say POSSIBLE. Change the staging, or take it to the person. Don't ask again")
    words = re.findall(r"[a-z']+", text.lower())
    if len(words) < MIN_WORDS or len(set(words)) < MIN_DIFFERENT:
        out.append("the review gives no real reasoning")
    found = field(text, "Contacts found")
    if found is None:
        out.append("the review has no 'Contacts found:' line")
    elif re.search(r"^\s*Contacts:\s*none\b", split_sheet(read(path))[1].get("reach", ""), re.I) and not re.match(r"none\b", found, re.I):
        out.append("the sheet says nothing touches, and the reviewer found: %s" % found[:200])
    return out


def asked_clearly(path):
    """A picture of a planned place also has to pass before_send. The Frame lines are the attached pictures, in order."""
    text = read(path)
    if not prompts(text) or not any(re.search(r"\.(png|jpe?g|webp)$", m, re.I) for m in files(text, "Makes")):
        return []
    room = field(split_sheet(text)[0], "Room") or ""
    if re.match(r"none\b", room, re.I) and len(room.split()) > 4:
        return []
    if not re.match(r"previz/rooms/[\w-]+\.json$", room) or not os.path.isfile(os.path.join(ROOT, room)):
        return ["a picture needs a line 'Room: previz/rooms/NAME.json', or 'Room: none' and why no planned place shows"]
    r = subprocess.run([sys.executable, "-B", os.path.join(HERE, "before_send.py"), "check", path, "--room", os.path.join(ROOT, room), "--attach", *files(text, "Frame")],
                       cwd=ROOT, env=dict(os.environ, FRAME_PROJECT=ROOT), capture_output=True, text=True)
    return ["before_send hasn't passed:\n" + (r.stdout + r.stderr[-400:]).strip()] if r.returncode else []


def brief(path):
    text, rel = read(path), os.path.relpath(path, ROOT).replace(os.sep, "/")
    out = os.path.relpath(review_path(path), ROOT).replace(os.sep, "/")
    old = review_path(path)
    before = norm(field(read(old), "Verdict") or "") if os.path.isfile(old) else ""
    return ("You are checking whether a shot can really happen in a real place. The sheet was written by someone who wants it to pass, so check it against what you can see.\n\n"
            "Read the sheet %s. Look at each picture it uses: %s. Read the story's facts yourself: %s. Read each prompt line by line, and think about the real place, not the picture. "
            "A distance in the picture is not a distance in the room.\n\n"
            "Check for yourself: what touches what, whether each real distance is possible, what pushes each moving thing and how far that can take it, what holds each thing up, "
            "and whether a fixed thing is moved or a cut implies a different place. Be hard to convince. If the prompt asks for anything the place can't do, say NOT POSSIBLE. "
            "A contact the Reach part leaves out, where something has to travel to make it, is a reason to say NOT POSSIBLE. Whether the story needs it, or it's a good idea, isn't a reason either way.\n\n"
            "%sWrite your reasoning, at least %d words of your own, to %s, with these three lines at the top. Change no other file. Copy the first line exactly. "
            "On the third, list what comes into contact because something moves: one thing striking, pushing, landing on, gripping or pouring onto another. A thing that only rests where it is isn't a contact.\n\n"
            "Sheet SHA-256: %s\nVerdict: POSSIBLE or NOT POSSIBLE\nContacts found: each one as 'thing to thing', separated by commas, or none\n"
            % (rel, ", ".join(files(text, "Frame")) or "none", ", ".join(files(text, "Facts")) or "none given",
               "An earlier review of this shot is in that file. It said NOT POSSIBLE. Read it first, check that the problem is really gone, and then replace it.\n\n" if before.startswith("not") else "",
               MIN_WORDS, out, fingerprint(path)))


def new(name, makes):
    """One sheet for one file. A shot's number alone means that shot's picture."""
    if re.match(r"\w+$", makes):
        makes = "assets/%s_shot%s.png" % (name.replace("-", "_"), makes)
    clip = re.search(r"\.(mp4|mov|webm|m4v)$", makes, re.I)
    if not re.match(r"[a-z0-9][a-z0-9-]*$", name) or ".." in makes or not (clip or re.match(r"assets/\S+\.(png|jpe?g|webp)$", makes, re.I)) or not makes.startswith("assets/") or " " in makes:
        sys.exit("Stopped: give the story's name and the file it will make, such as: red-umbrella assets/red_umbrella_shot1.png")
    base = os.path.splitext(makes)[0]
    path = os.path.join(ROOT, "episodes", name, "reality", re.sub(r"[^\w-]", "_", base[len("assets/"):]) + ("_clip" if clip else "") + ".md")
    if os.path.exists(path):
        sys.exit("Stopped: %s is already there" % os.path.relpath(path, ROOT))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    start = "Frame: " + (base + ".png" if os.path.isfile(os.path.join(ROOT, base + ".png")) else "[[the approved picture it starts from]]") if clip else "Frame: none yet"
    text = read(os.path.join(HERE, "reality-sheet.md")).replace("NAME", name).replace("FILE", makes).replace("Frame: none yet", start)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    print("ok    fill in every [[...]] in %s" % os.path.relpath(path, ROOT))
    return 0


def main(argv=None):
    a = sys.argv[1:] if argv is None else argv
    if len(a) == 3 and a[0] == "new":
        return new(a[1], a[2])
    if len(a) != 2 or a[0] not in ("brief", "check"):
        print(__doc__)
        return 2
    path = os.path.join(ROOT, a[1])
    if not os.path.isfile(path):
        sys.exit("Stopped: there's no sheet at %s" % a[1])
    bad = sheet_faults(path)
    if not bad and a[0] == "check":
        bad = review_faults(path) + asked_clearly(path)
    for b in bad:
        print("MISS  " + b)
    if bad:
        return 1
    if a[0] == "brief":
        os.makedirs(os.path.dirname(review_path(path)), exist_ok=True)
        print(brief(path))
    else:
        print("ok    it holds together, and someone fresh agrees it can happen")
    return 0


if __name__ == "__main__":
    sys.exit(main())
