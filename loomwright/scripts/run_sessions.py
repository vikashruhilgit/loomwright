#!/usr/bin/env python3
"""run_sessions.py: the ONE lookup from an /automate run file to its sessions, transcripts and logs.

READ-ONLY and fail-SAFE: it writes nothing, and a file it cannot read is left out, never an error.
Used by read-token-ledger.sh --per-item (command line below) and by any report that needs to know
which sessions did an item (import it). It says WHERE the records are; it judges nothing.

HOW AN ITEM RESOLVES
  named ids    every `session_id <sid> (<item>)` Progress line naming the item, with its `phase=`
               (launch-pad | supervisor | drain | driver) when the line has one.
  session ids  phase-timing.sh's `.session_id` and `.cc_session_id` when its record is given, the
               `run created (session <uuid>)` line, and for each named id: the id itself (a lane or a
               fresh phase records the Claude Code id directly), its `<logs>/<sid>.owner`
               `cc_session_id=` value, and every `cc_session_id` in `<logs>/<sid>.jsonl`.
  transcripts  `<projects>/*/<id>.jsonl` (main thread) and `<projects>/*/<id>/subagents/agent-*.jsonl`
               (agent type from the sibling `.meta.json` `agentType`, its last `:` segment).
  logs         the folder holding the item's plugin session logs. A run writes them next to its run
               file, and logs are never copied with run history, so for a run that worked in another
               checkout (a linked worktree, or a parallel lane's own clone) they are not under this
               root. In order: `checkout` (this root), `run_checkout` (the folder a transcript says
               the session worked in), `host_state` (a lane started under host mode: the folder named
               by the record automate-lanes.d/common.sh keeps in the coordinator's checkout,
               `.supervisor/automate/<parent run>.L<n>.host-state`), `lane_copy` (what lane-remove kept
               of a lane: `<lanes root>/<parent run>/salvage/L<n>-removed-<stamp>-<pid>/supervisor/logs`),
               else `none`. The folder holding the build (phase=supervisor) session's log wins, then
               the one holding the most of the item's ids; a tie keeps this order.

COMMAND LINE (one TSV line per fact; exit 0)
  run_sessions.py lookup --run <run file> --item <item> --logs-dir <dir> [--projects-dir <dir>]
      The phase-timing.sh record is read on stdin (empty is fine). Prints
        id<TAB><session id>                              in resolution order
        transcript<TAB>main|sub<TAB><instance><TAB><agent type><TAB><path>
  run_sessions.py logs-dir --run <run file> --item <item> --root <checkout> [--projects-dir <dir>]
      Prints `<checkout|run_checkout|host_state|lane_copy|none><TAB><dir>`.
  --projects-dir defaults to $LOOMWRIGHT_CC_PROJECTS_DIR, else the Claude Code projects folder.
"""
import json
import os
import re
import stat
import sys

TS = r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ"
_PICKED = re.compile(r"^- " + TS + r" picked (\S+)", re.M)
_NAMED = re.compile(r"session_id (\S+) \((.*)$", re.M)
_CREATED = re.compile(r"run created \(session ([A-Za-z0-9_-]+)[,)]")
_LANE = re.compile(r"^(.+)-(L\d+)$")
_REMOVED = re.compile(r"^(L\d+)-removed-(\d{8}T\d{6}Z)-\d+$")


def clean(value):
    return re.sub(r"[^A-Za-z0-9_-]", "", value)


def item_path(value):
    return value[2:] if value.startswith("./") else value


def read_text(path):
    """The file's text, or None when it cannot be read."""
    try:
        if not stat.S_ISREG(os.stat(path).st_mode):   # opening a pipe would wait for its writer
            return None
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except (OSError, ValueError):
        return None


def default_projects_dir():
    return os.environ.get("LOOMWRIGHT_CC_PROJECTS_DIR") or os.path.join(
        os.path.expanduser("~"), ".claude", "projects")


def lane_of(run_id):
    """(parent run id, "L<n>") for a lane's run id, else (None, None)."""
    m = _LANE.match(run_id)
    return (m.group(1), m.group(2)) if m else (None, None)


def items(text):
    """Every Queue item, then every picked item the Queue lacks, in order of appearance."""
    out, queue = [], False
    for line in text.splitlines():
        if line.startswith("## "):
            queue = line.startswith("## Queue")
        elif queue and re.match(r"^- \[.\] ", line):
            out += line[6:].split()[:1]
    out += _PICKED.findall(text)
    return list(dict.fromkeys(item_path(i) for i in out))


def queue_rows(text):
    """{item: {checked, mark, merged}} from the Queue. `mark` is the row's own `# abandoned:` or `# skipped:`
    word, else None; `merged` is whether the row says `(PR #<n> MERGED`."""
    out, queue = {}, False
    for line in text.splitlines():
        if line.startswith("## "):
            queue = line.startswith("## Queue")
            continue
        m = re.match(r"- \[(.)\] (\S+)(.*)", line) if queue else None
        if m:
            mark = re.match(r"\s+# (abandoned|skipped):", m.group(3))
            out[item_path(m.group(2))] = {
                "checked": m.group(1) in "xX", "mark": mark.group(1) if mark else None,
                "merged": bool(re.match(r"\s+\(PR #\d+ MERGED\b", m.group(3)))}
    return out


def picked_items(text):
    return list(dict.fromkeys(item_path(i) for i in _PICKED.findall(text)))


def named_ids(text, item):
    """[(session id, phase or None)] from every session_id line naming this item."""
    out = []
    for m in _NAMED.finditer(text):
        tail = item_path(m.group(2))
        if tail.startswith(item + ")"):
            phase = re.search(r" phase=(\S+)\s*$", tail[len(item):])
            out.append((m.group(1), phase.group(1) if phase else None))
    return out


def session_ids(text, item, logs, timing=None):
    """The item's Claude Code session ids (and its plugin ids, which may be the same), de-duplicated."""
    timing = timing if isinstance(timing, dict) else {}

    def field(key):
        return [timing[key]] if isinstance(timing.get(key), str) else []

    out = field("cc_session_id") + _CREATED.findall(text)
    for sid in field("session_id") + [s for s, _ in named_ids(text, item)]:
        out.append(sid)
        if "/" in sid:
            continue
        owner = read_text(os.path.join(logs, sid + ".owner"))
        out += re.findall(r"^cc_session_id=(.*)$", owner or "", re.M)
        log = read_text(os.path.join(logs, sid + ".jsonl"))
        for line in (log or "").splitlines():
            if '"cc_session_id"' not in line:
                continue
            try:
                row = json.loads(line)
            except ValueError:
                continue
            if isinstance(row, dict) and isinstance(row.get("cc_session_id"), str):
                out.append(row["cc_session_id"])
    return [i for i in dict.fromkeys(clean(i) for i in out) if i]


class Projects:
    """The transcripts folder, listed once however many sessions are looked up."""

    def __init__(self, path=None):
        self.path = path or default_projects_dir()
        self._main = None

    def main_files(self, sid):
        if self._main is None:
            self._main = {}
            for folder in self._list(self.path):
                if folder.startswith("."):
                    continue
                for name in self._list(os.path.join(self.path, folder)):
                    if name.endswith(".jsonl"):
                        self._main.setdefault(name[:-6], []).append(
                            os.path.join(self.path, folder, name))
                    else:
                        self._main.setdefault("/" + name, []).append(
                            os.path.join(self.path, folder, name))
        return self._main.get(sid, [])

    @staticmethod
    def _list(path):
        try:
            return sorted(os.listdir(path))
        except OSError:
            return []

    def transcripts(self, sid):
        """[{kind: main|sub, instance, agent_type, path}] of one session."""
        out = [{"kind": "main", "instance": sid, "agent_type": "", "path": p}
               for p in self.main_files(sid) if self._readable(p)]
        for folder in self._main.get("/" + sid, []):
            sub = os.path.join(folder, "subagents")
            for name in self._list(sub):
                path = os.path.join(sub, name)
                if not (name.startswith("agent-") and name.endswith(".jsonl") and self._readable(path)):
                    continue
                try:
                    meta = json.loads(read_text(path[:-6] + ".meta.json") or "null")
                except ValueError:
                    meta = None
                kind = meta.get("agentType") if isinstance(meta, dict) else None
                kind = kind.split(":")[-1] if isinstance(kind, str) else ""
                out.append({"kind": "sub", "instance": name[:-6], "path": path,
                            "agent_type": kind or "(unknown)"})
        return out

    @staticmethod
    def _readable(path):
        return os.path.isfile(path) and os.access(path, os.R_OK)

    def cwd(self, sid):
        """The folder the session's own transcript says it worked in, or None."""
        for path in self.main_files(sid):
            try:
                with open(path, encoding="utf-8", errors="replace") as fh:
                    for _, line in zip(range(50), fh):
                        if '"cwd"' not in line:
                            continue
                        try:
                            row = json.loads(line)
                        except ValueError:
                            continue
                        if isinstance(row, dict) and isinstance(row.get("cwd"), str):
                            return row["cwd"]
            except OSError:
                continue
        return None


def _lane_copies(run_dir, lane):
    """The logs folders lane-remove kept of one lane, newest first."""
    salvage = os.path.join(run_dir, "salvage")
    found = [(m.group(2), n) for n, m in ((n, _REMOVED.match(n)) for n in Projects._list(salvage))
             if m and m.group(1) == lane]
    return [os.path.join(salvage, n, "supervisor", "logs") for _, n in sorted(found, reverse=True)]


def _host_state(primary, parent, lane):
    """The logs folder a lane's host-state record names, or None. A record is one absolute path."""
    record = read_text(os.path.join(primary, ".supervisor", "automate", "%s.%s.host-state" % (parent, lane)))
    lines = (record or "").splitlines()
    if len(lines) != 1 or not os.path.isabs(lines[0]) \
            or os.path.basename(lines[0]) != "lane-%s-%s" % (parent, lane):
        return None
    return os.path.join(lines[0], "logs")


def logs_dir(root, run_file, text, item, projects):
    """(source, folder) of the item's plugin session logs. See `logs` in the header."""
    root = root.rstrip("/") or "/"
    home = os.path.join(root, ".supervisor", "logs")
    named = [(s, p) for s, p in named_ids(text, item) if "/" not in s]
    sids = list(dict.fromkeys(s for s, _ in named))
    builds = set(s for s, p in named if p == "supervisor")

    def held(folder):
        have = [s for s in sids if os.path.isfile(os.path.join(folder, s + ".jsonl"))]
        return (any(s in builds for s in have), len(have))

    best = (held(home), "checkout", home)
    if best[0][1] == len(sids):
        return ("checkout" if sids else "none", home)

    def offer(source, folder):
        nonlocal best
        rank = held(folder)
        if rank > best[0]:
            best = (rank, source, folder)

    parent, lane = lane_of(os.path.splitext(os.path.basename(run_file))[0])
    run_dirs = [os.path.join(root + "-lanes", parent)] if lane else []
    seen = set()
    for sid in sids:
        folder = projects.cwd(sid)
        for _ in range(6):   # a session may have been started in a sub-folder of its checkout
            if not folder or folder == "/" or folder in seen:
                break
            seen.add(folder)
            offer("run_checkout", os.path.join(folder, ".supervisor", "logs"))
            if lane and os.path.basename(folder) == lane \
                    and os.path.basename(os.path.dirname(folder)) == parent:
                run_dirs.append(os.path.dirname(folder))
                break
            folder = os.path.dirname(folder)
    run_dirs = list(dict.fromkeys(run_dirs))
    for run_dir in run_dirs:   # <primary>-lanes/<parent run>: the coordinator's checkout is <primary>
        lanes_root = os.path.dirname(run_dir)
        state = _host_state(lanes_root[:-6], parent, lane) if lanes_root.endswith("-lanes") else None
        if state:
            offer("host_state", state)
    for run_dir in run_dirs:
        for folder in _lane_copies(run_dir, lane):
            offer("lane_copy", folder)
    return best[1:] if best[0][1] else ("none", home)


def main(argv):
    opts, mode = {}, argv[0] if argv else ""
    rest = argv[1:]
    while len(rest) >= 2 and rest[0].startswith("--"):
        opts[rest[0][2:]] = rest[1]
        rest = rest[2:]
    need = {"lookup": ("run", "item", "logs-dir"), "logs-dir": ("run", "item", "root")}.get(mode)
    if need is None or rest or any(k not in opts for k in need):
        sys.stderr.write("usage: run_sessions.py lookup --run F --item I --logs-dir D | "
                         "logs-dir --run F --item I --root R  [--projects-dir D]\n")
        return 1
    projects = Projects(opts.get("projects-dir"))
    text = read_text(opts["run"]) or ""
    item = item_path(opts["item"])
    if mode == "logs-dir":
        print("\t".join(logs_dir(opts["root"], opts["run"], text, item, projects)))
        return 0
    try:
        timing = json.loads(sys.stdin.read() or "null")
    except ValueError:
        timing = None
    ids = session_ids(text, item, opts["logs-dir"], timing)
    for sid in ids:
        print("id\t" + sid)
    for sid in ids:
        for t in projects.transcripts(sid):
            print("\t".join(("transcript", t["kind"], t["instance"], t["agent_type"], t["path"])))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
