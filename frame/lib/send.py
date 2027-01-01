#!/usr/bin/env python3
"""Asks the Grok tool on this computer for one picture or clip, and shares nothing else with it.

  frame send --check [--json]                                          is it ready, and would it share anything private? Sends nothing
  frame send PROMPT.txt OUT.png --words "their yes" [--json]           one picture. One yes is for one send
       [--with PICTURE ...]      pictures to work from, in order. They are uploaded
       [--shape 16:9]            such as 1:1, 16:9, 9:16, 3:2, 2:3
  frame send PROMPT.txt OUT.mp4 --start PICTURE --words "their yes"    one clip that starts from a picture. Not tried for real yet
       [--end PICTURE] [--seconds 6] [--quality 480p|720p]

Left alone, Grok reads the person's own instructions, skills, plugins and settings, and sends parts of them to xAI. So it's run with an empty
home folder that is thrown away afterwards, and with nothing of ours in its settings. Before every send its own 'inspect' has to agree that it
found nothing. Attached pictures are copied under plain names first, without the
place and date a photo can carry. It uses the login that's already there, which Frame never opens, and no
API key, so nothing can be charged to one. With --json it prints one object: ok, sent (did anything leave this computer?), and file or why.
"""
import argparse
import glob
import json
import os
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
from common import Stop, clip_facts, need, picture, write_png
from job import yes

EMPTY = ("projectInstructions", "skills", "plugins", "hooks", "mcpServers", "lspServers", "marketplaces", "experiments")       # what inspect has to find none of
PLAIN = {"projectInstructions": "instructions", "mcpServers": "connected servers", "lspServers": "language servers"}
OFF = {"GROK_%s_%s_ENABLED" % (who, what): "false" for who in ("CLAUDE", "CURSOR", "CODEX") for what in ("AGENTS", "RULES", "HOOKS", "MCPS", "SKILLS", "SESSIONS")}
OFF.update(GROK_MEMORY="0", GROK_TELEMETRY_ENABLED="false", GROK_TELEMETRY_TRACE_UPLOAD="false", GROK_FEEDBACK_ENABLED="false", DISABLE_TELEMETRY="1",
           DISABLE_ERROR_REPORTING="1", GROK_DISABLE_EXPERIMENTS="1", GROK_DISABLE_AUTOUPDATER="1")
PICTURES, LONGEST_WAIT = (".png", ".jpg", ".jpeg", ".webp"), 600
MAKES = (".png", ".jpg", ".jpeg")


def home():
    return os.path.expanduser("~")


def program():
    path = os.environ.get("FRAME_GROK") or os.path.join(home(), ".grok", "bin", "grok")
    path = path if os.path.isfile(path) else shutil.which("grok")
    need(path, "the Grok tool isn't on this computer. Use the prompt in any other tool, and bring the file back")
    return path


def login():
    """Where the login is kept. Only its place is used. Frame never opens it."""
    path = os.environ.get("GROK_AUTH_PATH") or os.path.join(os.environ.get("GROK_HOME") or os.path.join(home(), ".grok"), "auth.json")
    need(os.path.isfile(path), "nobody is signed in to Grok here. The person signs in themselves, with: grok login")
    return os.path.realpath(path)


class Room:
    """An empty home for Grok, gone when we're done. Its path has nobody's name in it."""

    def __enter__(self):
        where, self.grok = login(), program()                     # these can stop, so before there is a folder to leave behind
        self.dir = os.path.realpath(tempfile.mkdtemp(prefix="frame-", dir="/tmp" if os.path.isdir("/tmp") else None))
        for n in ("home", "grok", "work"):
            os.mkdir(os.path.join(self.dir, n))
        self.work = os.path.join(self.dir, "work")
        self.env = dict(OFF, PATH="/usr/bin:/bin:/usr/sbin:/sbin", HOME=os.path.join(self.dir, "home"), GROK_HOME=os.path.join(self.dir, "grok"), TMPDIR=self.dir, LANG="en_US.UTF-8", GROK_AUTH_PATH=where)
        return self

    def __exit__(self, *_):
        shutil.rmtree(self.dir, ignore_errors=True)

    def run(self, args, wait):
        """In a group of its own, so that nothing it started is left running."""
        p = subprocess.Popen([self.grok] + args, cwd=self.work, env=self.env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True)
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

    def private(self):
        """Everything Grok found that it could pass on. An answer we can't read counts as something found."""
        code, out, err = self.run(["inspect", "--json"], 60)
        try:
            d = json.loads(out) if code == 0 else None
        except ValueError:
            d = None
        if not isinstance(d, dict):
            return ["'grok inspect' gave no answer that Frame can read: %s" % (err or out).strip()[-200:]]
        found = []
        for k in EMPTY:
            if not isinstance(d.get(k), list):
                found.append("'grok inspect' no longer says anything about %s" % PLAIN.get(k, k))
            elif d[k]:
                found.append("%d %s" % (len(d[k]), PLAIN.get(k, k)))
        agents = d.get("agents")
        if not isinstance(agents, list) or any((a.get("source") or {}).get("type") != "builtin" for a in agents):
            found.append("agents that aren't Grok's own")
        rules = d.get("permissions") or {}
        if rules.get("sources") != [] or rules.get("managedSettingsExists") is not False:
            found.append("permission settings")
        if (d.get("configSources") or {}).get("layers") != []:
            found.append("settings files")
        if d.get("projectRoot") or os.path.realpath(str(d.get("cwd"))) != self.work:
            found.append("a project folder")
        return found


def asked(a):
    """Which of Grok's tools to use, and exactly what to hand it. Pictures go in under plain names."""
    clip = a.out.lower().endswith(".mp4")
    need(clip or a.out.lower().endswith(MAKES), "the file to make ends in .png, .jpg or .mp4")
    need(not os.path.exists(a.out), "%s is already there, and a send never writes over anything" % a.out)
    need(os.path.isfile(a.prompt), "there is no prompt at %s" % a.prompt)
    with open(a.prompt, encoding="utf-8") as f:
        words = f.read().strip()
    need(words, "the prompt is empty")
    need(clip or not (a.start or a.end or a.seconds), "--start, --end and --seconds are for a clip, and %s is a picture" % a.out)
    need(not clip or a.start, "a clip starts from an approved picture. Name it with --start")
    need(a.seconds is None or 1 <= a.seconds <= 15, "--seconds is 1 to 15")
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    for p in a.pictures + [x for x in (a.start, a.end) if x]:
        need(p.lower().endswith(PICTURES), "%s isn't a picture" % p)
        picture(p)
    return clip, words


def send(a):
    clip, words = asked(a)
    yes(a.words)
    with Room() as r:
        found = r.private()
        if found:
            return {"ok": False, "sent": False, "stage": "private", "why": "Grok would share more than this request, so nothing was sent. It found: " + "; ".join(found), "private": found}

        def put(path, name):
            to = os.path.join(r.work, name + ".png")
            write_png(to, bare(path))
            return to
        plain = [put(p, "image_%d" % (i + 1)) for i, p in enumerate(a.pictures)]
        want = {"prompt": words, "aspect_ratio": a.shape}
        if clip:
            tool = "reference_to_video"
            want.update(first_frame=put(a.start, "start"), duration=a.seconds or 6, resolution_name=a.quality)
            want.update({"last_frame": put(a.end, "end")} if a.end else {}, **({"images": plain} if plain else {}))
        else:
            tool = "image_edit" if plain else "image_gen"
            want.update({"image": plain} if plain else {})
        text = ("Call the %s tool directly, exactly once, with exactly these arguments. Copy the prompt word for word and change nothing:\n\n%s\n\n"
                "Don't make a second one, whatever it looks like. Then reply with only the saved file path, or the exact error." % (tool, json.dumps(want, ensure_ascii=False, indent=1)))
        t = time.time()
        code, out, err = r.run(["-p", text, "--tools", tool, "--disallowed-tools", "use_tool,search_tool", "--allow", tool, "--no-memory", "--no-subagents", "--disable-web-search", "--output-format", "json"], LONGEST_WAIT)
        d = {"ok": False, "sent": True, "tool": tool, "took": round(time.time() - t, 1)}
        d.update(after(r, tool, want))
        made = sorted(f for f in glob.glob(os.path.join(r.env["GROK_HOME"], "sessions", "*", "*", "videos" if clip else "images", "*")) if os.path.isfile(f))
        if not made:
            try:
                out = str(json.loads(out).get("text") or out)
            except (ValueError, AttributeError):
                pass
            return dict(d, stage="made", why="Grok made nothing. It said: %s" % ((out.strip() or err.strip())[-400:] or "nothing"))
        base, end = os.path.splitext(a.out)
        names = [a.out] + ["%s_extra%d%s" % (base, i, end) for i in range(1, len(made))]
        for f, to in zip(made, names):                            # every one is kept: it was paid for with a send
            keep(f, to)
        d.update(file=a.out, **({"extra": names[1:]} if names[1:] else {}))
        try:
            if clip:
                c = clip_facts(a.out)
                d.update(width=c["w"], height=c["h"], seconds=round(c["seconds"], 2))
            else:
                d.update(height=picture(a.out).shape[0], width=picture(a.out).shape[1])
        except Stop as e:
            return dict(d, stage="made", why="Grok's file is damaged: %s" % e)
        return dict(d, ok=True)


def bare(path):
    """Only the picture itself. A photo's file can also hold where and when it was taken. See-through parts become white."""
    img = cv2.imdecode(np.fromfile(path, np.uint8), cv2.IMREAD_UNCHANGED)
    if img is None or img.ndim < 3 or img.shape[2] < 4 or img.dtype != np.uint8:
        return picture(path)
    a = img[:, :, 3:] / 255.0
    return np.round(img[:, :, :3] * a + 255 * (1 - a)).astype(np.uint8)


def keep(src, out):
    """Grok saves JPEGs. A .png is the same pixels in a file that loses nothing more. Never stops: the send is already spent."""
    if out.lower().endswith(".png") and not src.lower().endswith(".png"):
        try:
            return write_png(out, picture(src))
        except Stop:
            pass
    shutil.copyfile(src, out)


def after(r, tool, want):
    """Reads Grok's own record of what it sent: was the prompt passed on word for word, and did anything private go with it?"""
    text, calls, d = "", [], {}
    for f in glob.glob(os.path.join(r.env["GROK_HOME"], "sessions", "*", "*", "*")):
        if os.path.basename(f) in ("system_prompt.txt", "chat_history.jsonl"):
            with open(f, encoding="utf-8", errors="replace") as h:
                lines = h.read()
            text += lines
            for l in lines.split("\n") if f.endswith(".jsonl") else []:
                try:
                    calls += [json.loads(c["arguments"]) for c in json.loads(l).get("tool_calls") or [] if c.get("name") == tool]
                except (ValueError, KeyError, TypeError, AttributeError):
                    continue
    d["word_for_word"] = len(calls) == 1 and all(calls[0].get(k) == v for k, v in want.items()) if calls else None
    d["tries"] = len(calls)
    rest = text.replace(json.dumps(want["prompt"])[1:-1], "")
    d["private"] = [what for what, sign in (("the path of the person's home folder", home()), ("the name on their account", os.path.basename(home()))) if len(sign) > 3 and sign in rest]
    return d


def main(argv=None):
    p = argparse.ArgumentParser(prog="frame send", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("prompt", nargs="?")
    p.add_argument("out", nargs="?")
    p.add_argument("--check", action="store_true")
    p.add_argument("--json", action="store_true")
    p.add_argument("--words", default="")
    p.add_argument("--with", dest="pictures", nargs="+", default=[])
    p.add_argument("--shape", default="16:9", choices="1:1 16:9 9:16 4:3 3:4 3:2 2:3 2:1 1:2".split())
    p.add_argument("--start")
    p.add_argument("--end")
    p.add_argument("--seconds", type=int)
    p.add_argument("--quality", default="720p", choices=["480p", "720p"])
    a = p.parse_args(argv)
    try:
        if a.check:
            with Room() as r:
                found = r.private()
            d = {"ok": not found, "sent": False, "private": found, **({"stage": "private", "why": "Grok would share: " + "; ".join(found)} if found else {})}
        else:
            need(a.prompt and a.out, "name the prompt's file and the file to make. See: frame send --help")
            d = send(a)
    except Stop as e:
        d = {"ok": False, "sent": False, "stage": "setup", "why": str(e)}
    if a.json:
        print(json.dumps(d, ensure_ascii=False, indent=1))
    elif not d["ok"]:
        print("Stopped: %s%s" % (d["why"], "" if not d["sent"] else "\nThe request was sent, so it may count against the plan."), file=sys.stderr)
    elif a.check:
        print("ok      Grok is here with a login, and would share nothing but the request")
    else:
        print("ok      %s, %dx%d, in %g s" % (d["file"], d["width"], d["height"], d["took"]))
        if not d["word_for_word"]:
            print("LOOK    Grok didn't pass the prompt on word for word, so judge the result with that in mind")
        for f in d.get("extra", []):
            print("LOOK    it made one more than asked: %s" % f)
    if d["sent"] and d.get("private"):
        print("LOOK    Grok's record shows it sent %s too. Don't send again until that's understood" % " and ".join(d["private"]), file=sys.stderr)
    return int(not d["ok"])


if __name__ == "__main__":
    sys.exit(main())
