"""Grok's command-line tool. Uses the login that's already there, and never an API key, so nothing can be charged to one."""
import glob
import json
import os
import shutil

from common import need

LABEL = "Grok"
# an empty quality means there is nothing to choose: its picture tools take words, pictures and a shape, and no size (looked up 2027-01-01, version 1.0.122)
CAN = {"picture": {"shapes": ["1:1", "16:9", "9:16", "3:2", "2:3"], "quality": []},
       "change": {"shapes": ["1:1", "16:9", "9:16", "4:3", "3:4", "3:2", "2:3", "2:1", "1:2"], "quality": []},                 # with one picture, it keeps that picture's shape
       "clip": {"shapes": ["1:1", "16:9", "9:16", "4:3", "3:4", "3:2", "2:3"], "last_frame": True, "references": 14, "seconds": [1, 15], "quality": ["480p", "720p"]}}
TRIED = ["picture"]   # which of those have worked through Frame on the real service: six new pictures, 2027-01-01
EMPTY = ("projectInstructions", "skills", "plugins", "hooks", "mcpServers", "lspServers", "marketplaces", "experiments")       # what inspect has to find none of
PLAIN = {"projectInstructions": "instructions", "mcpServers": "connected servers", "lspServers": "language servers"}
OFF = {"GROK_%s_%s_ENABLED" % (who, what): "false" for who in ("CLAUDE", "CURSOR", "CODEX") for what in ("AGENTS", "RULES", "HOOKS", "MCPS", "SKILLS", "SESSIONS")}
OFF.update(GROK_MEMORY="0", GROK_TELEMETRY_ENABLED="false", GROK_TELEMETRY_TRACE_UPLOAD="false", GROK_FEEDBACK_ENABLED="false", DISABLE_TELEMETRY="1",
           DISABLE_ERROR_REPORTING="1", GROK_DISABLE_EXPERIMENTS="1", GROK_DISABLE_AUTOUPDATER="1")


def ready():
    """The program, and where the login is kept. Only its place is used. Frame never opens it."""
    home = os.path.expanduser("~")
    path = os.environ.get("FRAME_GROK") or os.path.join(home, ".grok", "bin", "grok")
    path = path if os.path.isfile(path) else shutil.which("grok")
    need(path, "the Grok tool isn't on this computer")
    login = os.environ.get("GROK_AUTH_PATH") or os.path.join(os.environ.get("GROK_HOME") or os.path.join(home, ".grok"), "auth.json")
    need(os.path.isfile(login), "nobody is signed in to Grok here. The person signs in themselves, with: grok login")
    return path, os.path.realpath(login)


def settings(own, login):
    """Left alone, Grok reads the person's instructions, skills, plugins and settings, and sends parts of them to xAI."""
    return dict(OFF, GROK_HOME=own, GROK_AUTH_PATH=login)


def private(room):
    """Everything Grok's own 'inspect' found that it could pass on. An answer we can't read counts as something found."""
    code, out, err = room.run(["inspect", "--json"], 60)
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
    agents, rules = d.get("agents"), d.get("permissions") or {}
    if not isinstance(agents, list) or any((a.get("source") or {}).get("type") != "builtin" for a in agents):
        found.append("agents that aren't Grok's own")
    if rules.get("sources") != [] or rules.get("managedSettingsExists") is not False:
        found.append("permission settings")
    if (d.get("configSources") or {}).get("layers") != []:
        found.append("settings files")
    if d.get("projectRoot") or os.path.realpath(str(d.get("cwd"))) != room.work:
        found.append("a project folder")
    return found


def make(room, job, want, wait):
    """Sends once. Returns (the files it made, its record of the send, how it passed the prompt on, what it said)."""
    args = {"prompt": want["prompt"], "aspect_ratio": want["shape"]}
    if job == "clip":
        tool = "reference_to_video"
        args.update(first_frame=want["start"], duration=want["seconds"], resolution_name=want["quality"])
        args.update({"last_frame": want["end"]} if want["end"] else {}, **({"images": want["pictures"]} if want["pictures"] else {}))
    else:
        tool = "image_edit" if job == "change" else "image_gen"
        args.update({"image": want["pictures"]} if want["pictures"] else {})
    text = ("Call the %s tool directly, exactly once, with exactly these arguments. Copy the prompt word for word and change nothing:\n\n%s\n\n"
            "Don't make a second one, whatever it looks like. Then reply with only the saved file path, or the exact error." % (tool, json.dumps(args, ensure_ascii=False, indent=1)))
    _, out, err = room.run(["-p", text, "--tools", tool, "--disallowed-tools", "use_tool,search_tool", "--allow", tool, "--no-memory", "--no-subagents", "--disable-web-search", "--output-format", "json"], wait)
    record, calls = "", []
    for f in glob.glob(os.path.join(room.own, "sessions", "*", "*", "*")):
        if os.path.basename(f) in ("system_prompt.txt", "chat_history.jsonl"):
            with open(f, encoding="utf-8", errors="replace") as h:
                lines = h.read()
            record += lines
            for l in lines.split("\n") if f.endswith(".jsonl") else []:
                try:
                    calls += [json.loads(c["arguments"]) for c in json.loads(l).get("tool_calls") or [] if c.get("name") == tool]
                except (ValueError, KeyError, TypeError, AttributeError):
                    continue
    try:
        out = str(json.loads(out).get("text") or out)
    except (ValueError, AttributeError):
        pass
    files = sorted(f for f in glob.glob(os.path.join(room.own, "sessions", "*", "*", "videos" if job == "clip" else "images", "*")) if os.path.isfile(f))
    return files, record, {"word_for_word": len(calls) == 1 and all(calls[0].get(k) == v for k, v in args.items()) if calls else None, "tries": len(calls)}, out.strip() or err.strip()
