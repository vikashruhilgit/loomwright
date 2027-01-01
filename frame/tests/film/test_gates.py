#!/usr/bin/env python3
"""Tests what stands between a finished picture or clip and the person's yes: its reality sheet, and the checks on that exact file.

The reality check and the same-place check are the real ones. What the Mac's finder would say is made up, so this runs on any computer.

  python3 tests/film/test_gates.py
"""
import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(HERE, "film"))
import cv2
import numpy as np
import record
import agree
import sheets
import studio

fails = 0
SAYS = {"writing": (True, "ok      no stray writing it can read"), "hands": (False, "UNSURE  no hands found"),
        "people": (True, "ok      1 people found, 1 planned"), "room": (True, "ok      wall: 2 of 2 edges in place")}
ran = []
real_tool = studio.tool


def fake_tool(*args):
    if args[0] != "picture_check.py":
        return real_tool(*args)
    ran.append(args[1:])
    return SAYS[args[1]]


def say(ok, text, more=""):
    global fails
    fails += not ok
    print("%s  %s%s" % ("ok  " if ok else "FAIL", text, "\n" + str(more) if not ok else ""))


def go(*args):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        try:
            end = studio.main(list(args))
        except SystemExit as e:
            end = str(e.code)
    return out.getvalue(), end


def now():
    n = json.loads(go("next", "kite", "--json")[0])
    agree.same(studio, n)
    return n


def read(name):
    with open(name) as f:
        return json.load(f)


with tempfile.TemporaryDirectory() as d:
    d = os.path.realpath(d)
    studio.ROOT, studio.tool = d, fake_tool
    S = d + "/stories/kite/"
    put = lambda name, text: sheets.put(d, name, text if isinstance(text, str) else json.dumps(text))
    yes = lambda f, *more: go("approve", "kite", f, "--words", "Yes, that one.", *more)
    take = lambda shot, f, result="kept", *more: go("take", "kite", shot, f, "--result", result, "--why", "its left hand is far too big", *more)
    plan = lambda shot, *more: go("plan", "kite", shot, "--why", "a new way to stage it, from further off", *more)

    def paint(name, seed=0):
        os.makedirs(os.path.dirname(os.path.join(d, name)), exist_ok=True)
        cv2.imwrite(os.path.join(d, name), np.random.default_rng(seed).integers(0, 255, (90, 160, 3), np.uint8))

    # a project whose first six steps are done, written straight down so that no voices are needed
    go("new", "kite", "--style", "painted", "--kind", "test", "--seconds", "5:9")
    put("stories/kite/brief.md", "A girl wants her kite back.")
    put("stories/kite/story.md", "The kite is 60 cm wide.")
    put("stories/kite/script.md", "**[Shot 1 — THE HILL, 3 s]**\n* *Action:* A kite falls.\n\n**[Shot 2 — THE GIRL, 3 s]**\n* *Action:* She looks up.\n")
    put("stories/kite/rough_cut.mp4", "x")
    paint("assets/look.png")
    for n in ("look", "cast"):
        put("stories/kite/%s.md" % n, "- `assets/look.png`\n")
    files = {n: studio.Project("kite").files(n) for n in studio.NAMES[:6]}
    ok = {n: {"words": "Yes.", "files": {f: studio.sha(os.path.join(d, f)) for f in fs}} for n, fs in files.items()}
    ok["assets/look.png"] = {"words": "Yes.", "files": {"assets/look.png": studio.sha(d + "/assets/look.png")}}
    put("stories/kite/approvals.json", ok)
    go("plan", "kite", "1", "--route", "still"), go("plan", "kite", "2", "--route", "clip")
    say(now()["step"] == "pictures", "an approval given before these checks existed still counts", now())

    # the reality sheet
    A = "assets/kite_shot1.png"
    say("reality new kite " + A in now()["run"][0] and not now()["needs_the_person"], "the sheet comes before the picture is made", now())
    paint(A)
    say("no reality sheet" in str(take("1", A)[1]), "a picture with no sheet can't be kept")
    say("no reality sheet" in str(yes(A)[1]), "or approved")
    say("1 rejected" in take("1", A, "rejected")[0], "but a rejected one is still written down")
    sheet = sheets.passing(d, "kite", A)
    sheets.review(d, sheet, verdict="NOT POSSIBLE")
    say("didn't say POSSIBLE" in str(take("1", A)[1]), "a sheet the reviewer refused stops it", take("1", A))
    say("didn't say POSSIBLE" in now()["do"] and "reality check" in now()["run"][1], "and next says so", now())
    sheets.review(d, sheet)
    say("Make Shot 1's picture" in now()["do"] and A in now()["do"], "a passing sheet lets it be made", now())
    say(take("1", A)[1] == 0, "and kept", take("1", A))
    sheets.put(d, "episodes/kite/reality/again.md", open(os.path.join(d, sheet)).read())
    say("more than one" in str(yes(A)[1]), "two sheets for one file are refused, so the weaker one can't be picked")
    os.remove(d + "/episodes/kite/reality/again.md")

    # the checks on that exact file
    say("checks haven't been run" in now()["do"] and now()["run"] == ["frame film check kite " + A] and not now()["needs_the_person"], "next won't ask the person before the checks", now())
    say("checks haven't been run" in str(yes(A)[1]) and "checks haven't been run" in str(yes(A, "--even-so")[1]), "approve refuses too, --even-so or not")
    text, end = go("check", "kite", A)
    say(end == 0 and {r[0] for r in ran} == {"writing", "hands"} and "no planned place" in text, "check runs what applies, and says what doesn't", text)
    say(now()["needs_the_person"] and "no hands found" in now()["do"], "then the person is asked, and told what couldn't be checked", now())
    paint(A, 1)
    say("changed after its checks" in now()["do"] and "changed after its checks" in str(yes(A)[1]), "a changed file voids them", now())
    SAYS["writing"] = (False, 'MISS    writing in the picture: "EXIT"')
    text, end = go("check", "kite", A)
    say(end and "told about each MISS" in text, "a fault is reported", text)
    say("EXIT" in now()["do"] and "--even-so" in now()["run"][0], "next passes the fault on", now())
    say("EXIT" in str(yes(A)[1]), "a yes that doesn't cover the fault is refused")
    say(not yes(A, "--even-so")[1] and "EXIT" in str(read(S + "approvals.json")[A]["even_so"]), "a yes given knowing it is recorded with it")
    SAYS["writing"] = (True, "ok      no stray writing it can read")
    SAYS["hands"] = (False, "Can't build the finder: it needs a Mac")
    paint(A, 2), go("check", "kite", A)
    say("couldn't be measured here" in str(yes(A)[1]), "a check this computer can't run is never a silent pass")
    SAYS["hands"] = (False, "Traceback (most recent call last):\n  KeyError")
    go("check", "kite", A)
    say("hands check isn't done" in str(yes(A, "--even-so")[1]), "a check that crashed didn't run, and nothing covers that")
    SAYS["hands"] = (True, "ok      hand 1")
    go("check", "kite", A)
    say(not yes(A)[1], "once it runs clean, a plain yes is enough")

    # a rejection, and a crash in the middle of writing it down
    honest, studio.save = studio.save, lambda path, v: (_ for _ in ()).throw(KeyboardInterrupt()) if path.endswith("approvals.json") else honest(path, v)
    try:
        take("1", A, "rejected")
    except KeyboardInterrupt:
        pass
    studio.save = honest
    say(A in read(S + "approvals.json") and studio.Project("kite").approved(A) == "it was rejected after it was approved", "stopped halfway through a rejection, the old approval no longer counts")
    say(record.state(d, A) == "rejected", "  and the other tools agree", record.state(d, A))
    plan("1"), take("1", A)
    say(studio.Project("kite").approved(A) is not True, "  and keeping the file again doesn't bring it back")
    go("check", "kite", A), yes(A)
    say(studio.Project("kite").approved(A) is True and record.state(d, A) == "approved", "  but a new yes does")

    # the same place, with the real check
    put("previz/rooms/hill.json", {"plate": "previz/layouts/hill_blockout.png"})
    B, C = "assets/kite_shot2.png", "assets/hill.png"
    for f, seed in ((B, 3), (C, 4)):
        paint(f, seed)
        sheets.passing(d, "kite", f, start="previz/layouts/hill_blockout.png", room="previz/rooms/hill.json")
    paint("previz/layouts/hill_blockout.png")
    for f in (B, C):                                              # its picture was just drawn, and its review has to have seen that
        where = "episodes/kite/reality/%s.md" % os.path.basename(f).replace(".", "_")
        text = open(os.path.join(d, where)).read()
        sheets.put(d, where, text.split("## Prompt")[0] + "## Prompt\nNone, because this picture was painted by hand.\n")
        sheets.review(d, where)
    plan("2")
    say(take("2", B)[1] == 0, "a picture of a planned place is kept", take("2", B))
    del ran[:]
    text = go("check", "kite", B)[0]
    say(["room", B, "--room", "previz/rooms/hill.json"] == list(ran[-1][:4]), "its room is checked", ran)
    say("nobody has compared" in text and "same_place brief " + B in now()["run"][0], "nobody compared it with the other picture of the place, so next asks for that", now())
    say("same place check isn't done" in str(yes(B, "--even-so")[1]), "and it can't be approved, whatever the person says")
    import same_place
    same_place.ROOT = same_place.stage.ROOT = d

    def compared(verdict):
        put(same_place.report_path("hill", B), "Pictures SHA-256: %s\nVerdict: %s\n\n%s" % (same_place.mark([B, C]), verdict, "the slope and the tree stand alike " * 30))
        return go("check", "kite", B)
    compared("NOT THE SAME PLACE")
    say("isn't the same place" in str(yes(B, "--even-so")[1]), "another place is never approved", yes(B, "--even-so"))
    compared("SAME PLACE, WITH DIFFERENCES")
    say("WITH DIFFERENCES" in now()["do"] and now()["needs_the_person"], "small differences go to the person", now())
    compared("SAME PLACE")
    put("previz/rooms/hill.json", {"plate": "previz/layouts/hill_blockout.png", "note": "moved"})
    say("plan changed after its checks" in str(yes(B)[1]), "changing the room's plan voids the checks")
    go("check", "kite", B)
    say(not yes(B)[1], "the same place, checked and approved", yes(B))

    # clips
    V = "assets/kite_shot2.mp4"
    put(V, "x")
    say("no reality sheet" in str(take("2", V)[1]) and "reality new kite " + V in now()["run"][0], "a clip needs a sheet of its own", now())
    plan("2", "--route", "real")
    say(take("2", V)[1] == 0 and not yes(V)[1] and studio.Project("kite").approved(V) is True, "filmed footage really happened, so it needs none")
    plan("2", "--route", "clip")
    say("filmed footage" in str(studio.Project("kite").approved(V)), "but calling it filmed doesn't last once the shot isn't")
    sheets.passing(d, "kite", V, start=B)
    import tell
    kept, row = read(S + "shots.json"), lambda: {r["name"]: r for r in tell.status()["projects"]}["kite"]
    take("2", V)
    say(row()["do"] == "approve" and (row()["clip"], row()["clip_sha"]) == (V, studio.sha(os.path.join(d, V))), "another program is given the clip that waits for the person", row())
    take("2", V, "rejected")
    say(row()["do"] == "make" and os.path.isfile(os.path.join(d, V)) and row()["clip"] is None, "but not one that was rejected, though its file is still there", row())
    put("stories/kite/shots.json", kept)
    say(take("2", V)[1] == 0 and not yes(V)[1] and now()["step"] == "edit", "with a passing sheet the clip is kept and approved", now())

    # one quality for all its clips
    go("quality", "kite", "480p")
    say(read(S + "project.json")["quality"] == "480p" and "480p" in go("quality", "kite")[0], "a film keeps one quality")
    say("one word" in str(go("quality", "kite", "very good")[1]) and read(S + "project.json")["quality"] == "480p", "nonsense isn't kept")
    say("one word" in str(go("new", "bad", "--style", "anime", "--quality", "very good")[1]) and not os.path.exists(os.path.join(d, "stories", "bad")), "a film isn't started with one either, and leaves nothing behind")
    go("new", "plain", "--style", "anime", "--quality", "none")
    say(read(os.path.join(d, "stories", "plain", "project.json"))["quality"] is None, "none means none from the start too")
    shutil.rmtree(os.path.join(d, "stories", "plain"))
    good_clip = read(S + "shots.json")
    put("stories/kite/shots.json", dict(good_clip, **{"2": {k: v for k, v in good_clip["2"].items() if k not in ("clip", "takes")}}))
    say("made in 480p" in now()["do"], "and next says it when a clip is made", now())
    put("stories/kite/shots.json", good_clip)
    go("quality", "kite", "none")
    say(read(S + "project.json")["quality"] is None, "and it can be taken off")

    # for other programs
    import tell
    before = agree.files(d)
    d2 = tell.show("kite")
    say(agree.files(d) == before, "show runs the slow checks and changes nothing")
    shot = d2["shots"][1]
    say(d2["ok"] and d2["format"] == 1 and d2["film"]["format"] == "youtube" and len(d2["steps"]) == 10 and d2["steps"][8]["state"] == "open" and d2["do"] == "edit" and d2["missing"], "show gives the ten steps and what is missing", d2)
    say(shot["picture"]["approved"] and shot["clip"]["sha"] == studio.sha(os.path.join(d, V)) and shot["tries"] and d2["picture"] == A, "and each shot's files, with their fingerprints", shot)
    say([a["current"] for a in d2["approvals"] if a["thing"] == "brief"] == [True] and [a["accepted"] for a in d2["approvals"] if a["thing"] == A] == [[]], "and the approvals, in the person's words", d2["approvals"])
    paint(B, 9)
    gone = tell.show("kite")["shots"][1]["picture"]
    say(tell.show("kite", quick=True)["clip"] is None, "a step about a picture names no clip")
    say(not gone["approved"] and gone["why_not"], "a changed picture isn't shown as approved", gone)
    say("isn't the file the person saw" in str(yes(B, "--sha", shot["picture"]["sha"])[1]), "a yes to what it was before is refused")
    say("isn't the file the person saw" in str(go("approve", "kite", "brief", "--words", "Yes.", "--sha", "0" * 64)[1]), "for a step too")
    paint(B, 3)
    say(not yes(B, "--sha", shot["picture"]["sha"].upper())[1], "the same file passes")
    c, end = go("approve", "kite", B, "--words", "Yes, that one.", "--sha", "0" * 64, "--json")
    c = json.loads(c)
    say(end == 1 and c["format"] == 1 and not c["ok"] and "isn't the file the person saw" in c["error"] and "Stopped" not in c["error"], "with --json, a refusal says why in one object", c)
    c, end = go("approve", "nobody", "brief", "--words", "Yes.", "--json")
    say(end == 1 and "no project called nobody" in json.loads(c)["error"], "so does a project that isn't there", c)
    c, end = go("approve", "kite", B, "--words", "Yes, that one.", "--json")
    say(not end and json.loads(c) == {"format": 1, "ok": True, "name": "kite", "thing": B} and studio.Project("kite").approved(B) is True, "and a yes says that it worked", c)
    c, end = go("approve", "kite", "./assets/../" + B, "--words", "Yes, that one.", "--json")
    say(not end and json.loads(c)["thing"] == B, "it names the file as the approval does, however it was typed", c)
    fine = read(S + "shots.json")
    put("stories/kite/shots.json", "[1]")
    c, end = go("approve", "kite", B, "--words", "Yes, that one.", "--json")
    say(end == 1 and not json.loads(c)["ok"] and "its files can't be read" in json.loads(c)["error"], "files that can't be read are an error a program can read", c)
    put("stories/kite/shots.json", fine)
    cut, script = S + "rough_cut.mp4", S + "script.md"
    was, when = open(script).read(), os.path.getmtime(script)
    r = lambda: tell.show("kite", quick=True)["rough_cut"]
    say(r() == {"file": "stories/kite/rough_cut.mp4", "sha": studio.sha(cut), "current": True}, "the rough cut is named with its fingerprint at any step", r())
    put("stories/kite/script.md", was + "\nOne more line.\n")
    os.utime(script, (os.path.getmtime(cut) + 9,) * 2)
    say(r()["current"] is False and r()["sha"] == studio.sha(cut), "and after a new script it still is, as out of date", r())
    put("stories/kite/script.md", was)
    os.utime(script, (when, when))
    os.rename(cut, cut + ".away")
    say(r() is None, "without one there is nothing to name", r())
    os.rename(cut + ".away", cut)
    put("stories/broken/project.json", "{")
    shutil.copytree(S, os.path.join(d, "stories", "odd"))
    put("stories/odd/shots.json", "[1]")
    rows = {r["name"]: r for r in tell.status()["projects"]}
    say(rows["kite"]["who"] == "working" and "isn't proper JSON" in rows["broken"]["error"] and rows["odd"]["who"] == "broken", "a broken film is an entry with an error, and the rest still show", rows)
    say(not tell.show("broken")["ok"], "and show says it isn't ok")
    for n in ("broken", "odd"):
        shutil.rmtree(os.path.join(d, "stories", n))

    # names and settings that can't be right
    say("is a clip by its name, not a picture" in str(take("2", V, "kept", "--kind", "picture")[1]), "--kind has to fit the file's name")
    put("assets/x.txt", "x")
    say("isn't a picture" in str(take("2", "assets/x.txt")[1]) and "isn't a picture" in str(go("check", "kite", "assets/x.txt")[1]), "a file that is neither is refused")
    put("assets/x.gif", "x")
    say("so it can be checked" in str(yes("assets/x.gif")[1]), "a picture in a format nothing can check isn't approved")
    good = read(S + "project.json")
    for name, change, want in (("seconds with one number", {"seconds": "60"}, 'like "60:80"'), ("seconds as a number", {"seconds": 60}, 'like "60:80"'), ("seconds the wrong way round", {"seconds": "80:60"}, 'like "60:80"'),
                               ("no seconds", {"seconds": None}, 'like "60:80"'), ("a pace in words", {"pace": "slow"}, "pace"), ("no title", {"title": None}, "title"), ("a quality that is a number", {"quality": 720}, "quality")):
        put("stories/kite/project.json", dict(good, **change))
        said = [str(go(c, "kite")[1]) for c in ("next", "check", "status")]
        say(all(s.startswith("Stopped: stories/kite/project.json") and want in s for s in said), "%s is named, not a crash" % name, said)
    put("stories/kite/project.json", dict(good, seconds="5.5:9"))
    say(not go("next", "kite")[1], "half a second is fine")

os.environ.pop("FRAME_PROJECT", None)                       # its folder is gone now
r = subprocess.run([sys.executable, "-B", os.path.join(HERE, "bin", "frame"), "tool", "stagee"], capture_output=True, text=True)
say(r.returncode == 1 and "no tool called stagee" in r.stderr and "stage " in r.stdout, "a tool that doesn't exist is named, with the ones that do", r)
r = subprocess.run([sys.executable, "-B", os.path.join(HERE, "bin", "frame"), "tool"], capture_output=True, text=True)
say(r.returncode == 0 and not r.stderr, "no name just lists them")
say(not agree.wrong and all(x.startswith("reality ") for x in agree.late) and len(set(agree.asked)) > 4, "the quick status agreed every one of %d times, and ran and changed nothing" % len(agree.asked), (agree.wrong[:2], agree.late, set(agree.asked)))
print("%d failed" % fails)
sys.exit(bool(fails))
