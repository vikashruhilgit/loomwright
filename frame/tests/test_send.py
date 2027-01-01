#!/usr/bin/env python3
"""frame send, tried against a stand-in for Grok. Nothing leaves this computer, and the real Grok is never run."""
import glob
import json
import os
import subprocess
import sys
import tempfile
import time

import cv2
import numpy as np

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
fails = 0
LIBS = os.pathsep.join(p for p in sys.path if p.endswith("-packages"))       # a made-up home would hide the person's own packages
FAKE = '''#!%s
import glob, json, os, shutil, sys, time
how = json.load(open(%r))
log = %r
def note(d):
    open(log, "a").write(json.dumps(d) + "\\n")
a = sys.argv[1:]
if a[:1] == ["inspect"]:
    note({"do": "inspect"})
    d = {"cwd": os.getcwd(), "projectRoot": None, "projectInstructions": [], "skills": [], "plugins": [], "hooks": [], "mcpServers": [], "lspServers": [], "marketplaces": [],
         "experiments": [], "agents": [{"name": "plan", "source": {"type": "builtin"}}], "permissions": {"sources": [], "managedSettingsExists": False}, "configSources": {"layers": []}}
    d.update(how.get("inspect", {}))
    for k in how.get("gone", []):
        del d[k]
    print(how.get("raw") or json.dumps(d))
    sys.exit(how.get("code", 0))
text = a[a.index("-p") + 1]
want = json.JSONDecoder().raw_decode(text[text.index("{"):])[0]
note({"do": "send", "args": a, "want": want, "env": dict(os.environ), "cwd": os.getcwd(), "files": sorted(os.listdir(".")), "inside": [open(f, "rb").read().decode("latin-1") for f in sorted(os.listdir("."))]})
time.sleep(how.get("sleep", 0))
s = os.path.join(os.environ["GROK_HOME"], "sessions", "x", "1")
clip = "first_frame" in want
os.makedirs(os.path.join(s, "videos" if clip else "images"))
got = dict(want, **how.get("changed", {}))
with open(os.path.join(s, "chat_history.jsonl"), "w") as f:
    f.write(json.dumps({"type": "user", "content": text + how.get("leak", "")}) + "\\n")
    f.write(json.dumps({"type": "assistant", "tool_calls": [{"name": a[a.index("--tools") + 1], "arguments": json.dumps(got)}]}) + "\\n")
n = len([1 for l in open(log) if '"send"' in l]) - 1
for i in range(how.get("makes", 1)):
    if how.get("many"):
        how["picture"] = os.path.join(how["many"], "%%d.jpg" %% n)
    shutil.copy(how["clip"] if clip else how["picture"], os.path.join(s, "videos/%%d.mp4" %% i if clip else "images/%%d.jpg" %% i))
print(json.dumps({"text": how.get("says", "images/1.jpg")}))
'''


def say(ok, text, more=""):
    global fails
    fails += not ok
    print("%-5s %s%s" % ("ok" if ok else "FAIL", text, "" if ok else "\n" + str(more)))


with tempfile.TemporaryDirectory() as d:
    d = os.path.realpath(d)
    os.chdir(d)
    person = os.path.join(d, "person-name")
    os.makedirs(os.path.join(person, ".grok"))
    open(os.path.join(person, ".grok", "auth.json"), "w").write("SECRET")
    img = np.zeros((90, 160, 3), np.uint8)
    img[:, :80] = (30, 90, 200)
    cv2.imwrite("made.jpg", img)
    cv2.imwrite("private-name.png", img)
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-loop", "1", "-i", "made.jpg", "-t", "1", "-pix_fmt", "yuv420p", "made.mp4"], check=True)
    words = 'A red mug.\nIt says "hello" on a café table'
    open("p.txt", "w", encoding="utf-8").write(words + "\n")
    fake, how, log = (os.path.join(d, n) for n in ("grok", "how.json", "log"))
    open(fake, "w").write(FAKE % (sys.executable, how, log))
    os.chmod(fake, 0o755)

    def go(*a, env=None, do="send", **h):
        """What came back, and what the stand-in was asked to do."""
        json.dump(dict({"picture": os.path.join(d, "made.jpg"), "clip": os.path.join(d, "made.mp4")}, **h), open(how, "w"))
        open(log, "w").close()
        e = {k: v for k, v in os.environ.items() if not k.startswith(("GROK_", "XAI_"))}
        e.update(dict(HOME=person, FRAME_GROK=fake, XAI_API_KEY="a-key", GROK_SKILLS="mine", PYTHONPATH=LIBS), **(env or {}))
        r = subprocess.run([sys.executable, "-B", os.path.join(HERE, "bin", "frame"), do, *a, *(["--maker", "grok"] if do == "send" else []), "--json"], capture_output=True, text=True, env=e)
        did = [json.loads(l) for l in open(log)]
        try:
            out = json.loads(r.stdout)
        except ValueError:
            out = {"bad": r.stdout}
        return r.returncode, out, [x for x in did if x["do"] == "send"], r.stderr

    before = set(glob.glob("/tmp/frame-*"))
    yes = ("--words", "yes, send it")
    c, o, s, e = go(do="makers")
    g = {m["id"]: m for m in o.get("makers", [])}
    say(c == 0 and o["format"] == 1 and g["grok"]["ready"] and g["hand"]["by_hand"] and g["grok"]["can"]["clip"]["last_frame"] and not s, "the makers are listed, by hand too, and nothing is sent", (o, e))
    c, o, s, e = go(do="makers", inspect={"skills": [1]})
    say(c == 0 and not o["makers"][0]["ready"] and "skills" in o["makers"][0]["why"], "a maker that would share something isn't ready", o)

    # ---- nothing goes out
    for name, h in (("instructions", {"inspect": {"projectInstructions": [{"path": "x"}]}}), ("skills", {"inspect": {"skills": [1]}}), ("plugins", {"inspect": {"plugins": [1]}}),
                    ("hooks", {"inspect": {"hooks": [1]}}), ("connected servers", {"inspect": {"mcpServers": [1]}}), ("agents of their own", {"inspect": {"agents": [{"source": {"type": "user"}}]}}),
                    ("permission settings", {"inspect": {"permissions": {"sources": ["x"], "managedSettingsExists": False}}}), ("managed settings", {"inspect": {"permissions": {"sources": [], "managedSettingsExists": True}}}),
                    ("a settings file", {"inspect": {"configSources": {"layers": [1]}}}), ("a project", {"inspect": {"projectRoot": "/x"}}), ("another folder", {"inspect": {"cwd": "/"}}),
                    ("an answer with a part missing", {"gone": ["skills"]}), ("an answer that isn't JSON", {"raw": "hello"}), ("an answer that is a list", {"raw": "[]"}), ("a failed inspect", {"code": 1})):
        c, o, s, e = go("p.txt", "no.png", *yes, **h)
        say(c == 1 and o.get("sent") is False and o.get("stage") == "private" and o["private"] and not s and not os.path.exists("no.png"), "nothing is sent if Grok finds %s" % name, (o, s, e))
    os.makedirs("full")
    open("full/a.png", "w").write("x")
    open("empty.txt", "w").close()
    for name, a in (("no yes", ("p.txt", "no.png")), ("a question", ("p.txt", "no.png", "--words", "is it private?")), ("a yes with a condition", ("p.txt", "no.png", "--words", "yes but make it blue")),
                    ("a file that's already there", ("p.txt", "full/a.png") + yes), ("an empty prompt", ("empty.txt", "no.png") + yes), ("no prompt", ("none.txt", "no.png") + yes),
                    ("a broken picture", ("p.txt", "no.png", "--with", "full/a.png") + yes), ("a secret that isn't a picture", ("p.txt", "no.png", "--with", "person-name/.grok/auth.json") + yes),
                    ("a clip with no first picture", ("p.txt", "no.mp4") + yes), ("a picture with a length", ("p.txt", "no.png", "--seconds", "5") + yes), ("a kind nobody makes", ("p.txt", "no.gif") + yes),
                    ("a clip of 0 seconds", ("p.txt", "no.mp4", "--start", "made.jpg", "--seconds", "0") + yes), ("a picture of 0 seconds", ("p.txt", "no.png", "--seconds", "0") + yes),
                    ("an empty quality", ("p.txt", "no.mp4", "--start", "made.jpg", "--quality", "") + yes), ("an empty shape", ("p.txt", "no.png", "--shape", "") + yes), ("a shape it can't make", ("p.txt", "no.png", "--shape", "4:5") + yes)):
        c, o, s, e = go(*a)
        say(c == 1 and o.get("sent") is False and o.get("why") and not s, "nothing is sent with %s" % name, (o, s, e))
    c, o, s, e = go("p.txt", "no.png", *yes, env={"HOME": d})
    say(c == 1 and "signed in" in o.get("why", "") and not s, "nothing is sent without a login", (o, e))

    say(set(glob.glob("/tmp/frame-*")) <= before, "a stop leaves no folder behind", set(glob.glob("/tmp/frame-*")) - before)

    r = subprocess.run([sys.executable, "-S", os.path.join(HERE, "bin", "frame"), "send", "p.txt", "no.png", "--json"], capture_output=True, text=True)      # -S: as if numpy and cv2 weren't installed
    o = json.loads(r.stdout or "{}")
    say(r.returncode == 2 and (o.get("format"), o.get("ok"), o.get("sent")) == (1, False, False) and "frame doctor" in o["why"], "a missing package is a clear answer too", (r.stdout, r.stderr[-300:]))

    # ---- one picture
    c, o, s, e = go("p.txt", "out/one.png", *yes)
    say(c == 0 and o["ok"] and o["sent"] and (o["width"], o["height"]) == (160, 90) and o["word_for_word"] and o["tries"] == 1 and o["private"] == [], "one picture comes back, and its size", (o, e))
    say(len(s) == 1 and s[0]["want"] == {"prompt": words, "aspect_ratio": "16:9"}, "the prompt goes word for word, once", s)
    say(np.array_equal(cv2.imread("out/one.png"), cv2.imread("made.jpg")), "the .png has exactly the pixels Grok made")
    env = s[0]["env"]
    say(env["HOME"] != person and person not in " ".join(v for k, v in env.items() if k != "GROK_AUTH_PATH") and env["GROK_AUTH_PATH"] == os.path.join(person, ".grok", "auth.json"), "Grok gets an empty home, and only the place of the login", env)
    say(not {"XAI_API_KEY", "GROK_SKILLS"} & set(env) and env["GROK_CLAUDE_SKILLS_ENABLED"] == "false", "no API key and no setting of theirs is passed on", sorted(env))
    say("person" not in s[0]["cwd"] and not os.path.exists(s[0]["cwd"]), "it works in a plain folder, gone afterwards", s[0]["cwd"])
    say("SECRET" not in json.dumps([o, s]), "the login itself is never in what we print or pass")

    # ---- with pictures to work from
    c, o, s, e = go("p.txt", "two.jpg", "--with", "private-name.png", "made.jpg", *yes)
    say(c == 0 and o["did"] == "change" and s[0]["files"] == ["image_1.png", "image_2.png"] and "private-name" not in json.dumps(s), "attached pictures go in order, under plain names", (o, s, e))

    b = open("made.jpg", "rb").read()
    note = b"Exif\0\0GPS-51.5"
    open("photo.jpg", "wb").write(b[:2] + b"\xff\xe1" + (len(note) + 2).to_bytes(2, "big") + note + b[2:])
    cut = np.dstack([img, np.full((90, 160), 255, np.uint8)])
    cut[:10, :, 3] = 0
    cv2.imwrite("cut.png", cut)
    c, o, s, e = go("p.txt", "three.png", "--with", "photo.jpg", "cut.png", *yes)
    say(c == 0 and not any("GPS-51.5" in x for x in s[0]["inside"]) and cv2.imdecode(np.frombuffer(s[0]["inside"][1].encode("latin-1"), np.uint8), 1)[0, 0].tolist() == [255, 255, 255], "where a photo was taken isn't sent, and see-through parts become white", (o, e))

    # ---- a clip
    c, o, s, e = go("p.txt", "c.mp4", "--start", "made.jpg", "--end", "private-name.png", "--seconds", "4", *yes)
    w = s[0]["want"] if s else {}
    say(c == 0 and o["did"] == "clip" and (w["duration"], w["resolution_name"]) == (4, "720p") and w["first_frame"].endswith("start.png") and w["last_frame"].endswith("end.png") and o["seconds"] > 0.5, "a clip starts and ends on the pictures given", (o, w, e))

    # ---- quality
    c, o, s, e = go(do="makers")
    g = {m["id"]: m["can"] for m in o["makers"]}
    say(g["grok"]["picture"]["quality"] == [] == g["grok"]["change"]["quality"] and g["grok"]["clip"]["quality"] == ["480p", "720p"] and g["hand"]["clip"]["quality"] is None, "each job says what quality there is, or that there is none", g)
    c, o, s, e = go("p.txt", "no.png", "--quality", "720p", *yes)
    say(c == 1 and not s and "no quality to choose for a picture" in o["why"], "a quality Grok doesn't have for pictures is refused, not ignored", o)
    c, o, s, e = go("p.txt", "no.png", "--with", "made.jpg", "--quality", "720p", *yes)
    say(c == 1 and not s and "for a change to a picture" in o["why"], "nor for changing one", o)
    c, o, s, e = go("p.txt", "no.mp4", "--start", "made.jpg", "--quality", "4k", *yes)
    say(c == 1 and not s and "480p, 720p" in o["why"], "nor one it doesn't have for clips", o)
    os.makedirs("stories/kite")
    for had, more, want in (("480p", [], "480p"), ("480p", ["--quality", "720p"], "720p"), (None, [], "720p")):
        json.dump({"quality": had}, open("stories/kite/project.json", "w"))
        c, o, s, e = go("p.txt", "q%s%d.mp4" % (had, len(more)), "--start", "made.jpg", "--film", "kite", *more, *yes)
        say(c == 0 and s[0]["want"]["resolution_name"] == want, "a film with %s, and %s: %s" % (had, more or "nothing else", want), (o, e))
    c, o, s, e = go("p.txt", "q.png", "--film", "kite", *yes)
    say(c == 0, "a film's picture isn't stopped by its clips' quality", o)
    c, o, s, e = go("p.txt", "no.mp4", "--start", "made.jpg", "--film", "nobody", *yes)
    say(c == 1 and not s and "nobody" in o["why"], "a film that isn't there stops it", o)

    # ---- things Grok does wrong, after the send
    c, o, s, e = go("p.txt", "x.png", *yes, changed={"prompt": "A nicer mug"})
    say(c == 0 and o["word_for_word"] is False, "a prompt Grok rewrote is reported", o)
    c, o, s, e = go("p.txt", "y.png", *yes, makes=2)
    say(c == 0 and o["extra"] == ["y_extra1.png"] and os.path.exists("y_extra1.png"), "a second picture is kept and reported", o)
    c, o, s, e = go("p.txt", "z.png", *yes, makes=0, says="You have hit your limit")
    say(c == 1 and o["sent"] is True and o["stage"] == "made" and "hit your limit" in o["why"] and len(s) == 1, "if it makes nothing we say why, say it was sent, and don't try again", o)
    c, o, s, e = go("p.txt", "b.png", *yes, picture=os.path.join(d, "p.txt"))
    say(c == 1 and o["sent"] is True and "damaged" in o["why"] and os.path.exists("b.png"), "a damaged file still counts as sent, and is kept", o)
    c, o, s, e = go("p.txt", "l.png", *yes, leak="\nworkspace: %s/work" % person)
    say(o["private"] and "Don't send again" in e, "if its record shows something private went out, it says so", (o, e))

    # ---- a whole request
    def frame(*x):
        return subprocess.run([sys.executable, "-B", os.path.join(HERE, "bin", "frame"), *x], capture_output=True, text=True)

    def ask(name, kind="photo", **more):
        frame("new", name, kind, "--words", "a red mug")
        f = os.path.join("frame-work", name, "request.json")
        q = json.load(open(f))
        q.update(shape="16:9", use="a card", style="photo", must=["The mug is red", "The table is wooden"], assumed=["Morning light"], **more)
        json.dump(q, open(f, "w"))
        frame("agree", name, "--words", "yes")
        open("frame-work/%s/prompt-still.txt" % name, "w").write("A red mug stands on a wooden table in soft morning light, seen from the front, photo.")
        return os.path.join("frame-work", name, "state.json")

    many = os.path.join(d, "many")
    os.makedirs(many)
    for i in range(3):
        cv2.imwrite(os.path.join(many, "%d.jpg" % i), np.roll(img, 20 * i, 1))
    st = ask("mug")
    c, o, s, e = go("mug", "--maker", "hand", do="make")
    say(c == 0 and not o["sent"] and "red mug" in o["by_hand"]["prompt"] and not s, "by hand gives the words, and sends nothing", (o, e))
    c, o, s, e = go("mug", "--maker", "grok", "--count", "3", do="make")
    say(c == 1 and not o["sent"] and not s, "a request needs a yes too", o)
    c, o, s, e = go("mug", "--maker", "grok", "--quality", "720p", *yes, do="make")
    say(c == 1 and not s and "no quality to choose" in o["why"], "a request's picture can't be given a quality Grok doesn't have either", o)
    c, o, s, e = go("mug", "--maker", "grok", "--count", "3", *yes, do="make", many=many)
    v = json.load(open(st))["versions"]
    say(c == 0 and o["versions"] == ["v1", "v2", "v3"] and len(s) == 3 and all(x["maker"] == "grok" for x in v.values()), "three are made with one yes, and each remembers its maker", (o, e))
    say(len(s) == 3 and s[0]["want"]["prompt"].startswith("A red mug stands") and not glob.glob("frame-work/mug/making-*"), "they come from the request's own prompt, and nothing is left behind", s)
    c, o, s, e = go("mug", "--maker", "grok", "--count", "3", *yes, do="make", makes=0, says="limit reached")
    say(c == 1 and o["sent"] and len(s) == 1 and "limit reached" in o["why"] and o["versions"] == [], "if one fails, the rest aren't sent", o)
    c, o, s, e = go("mug", "--maker", "grok", *yes, do="make")
    say(c == 1 and o["sent"] and o["stage"] == "added" and glob.glob("frame-work/mug/loose/*"), "a result that can't be added is kept, not lost", o)
    c, o, s, e = go("mug", "--maker", "grok", *yes, do="make", picture=os.path.join(d, "p.txt"))
    say(c == 1 and o["sent"] and "damaged" in o["why"] and len(glob.glob("frame-work/mug/loose/*")) == 2, "a damaged result is kept too", o)
    ask("card")
    q = json.load(open("frame-work/card/request.json"))
    json.dump(dict(q, shape="4:5"), open("frame-work/card/request.json", "w"))
    c, o, s, e = go("card", "--maker", "grok", *yes, do="make")
    say(c == 1 and not s and "agreed" in o["why"], "a list changed since their yes isn't sent", o)
    frame("agree", "card", "--words", "yes")
    c, o, s, e = go("card", "--maker", "grok", *yes, do="make")
    say(c == 0 and s[0]["want"]["aspect_ratio"] == "2:3" and "4:5" in o["notes"][0], "a shape it can't make becomes the nearest one, and says so", (o, e))

    # ---- it takes too long
    sys.path.insert(0, os.path.join(HERE, "lib"))
    sys.dont_write_bytecode = True
    import send
    os.environ.update(HOME=person, FRAME_GROK=fake)
    json.dump({"sleep": 60}, open(how, "w"))
    with send.Room(send.maker("grok")) as r:
        t = time.time()
        code, _, why = r.run(["-p", "x {\"prompt\": 1}"], 2)
        say(code is None and "longer than 2" in why and time.time() - t < 20, "a send that hangs is stopped", (code, why))
print("\n%d failed" % fails)
sys.exit(int(fails > 0))
