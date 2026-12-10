#!/usr/bin/env python3
"""validate-fix-worker-stop.py — refuse a review-heal fix worker's stop while its work is not on the PR.

SubagentStop, `type: command`, matcher `general-purpose` (hooks.json). Scoped by a MARKER, not by the
matcher: the drain driver's `fix worker` spawn (review-heal-next-step.sh `decide`) carries a `marker`
line the lead puts first in the worker's prompt:

    loomwright-fix-worker: pr=<url> head_ref=<branch> checkout=<abs path>   (checkout last: the rest of the line, spaces kept)

Only a subagent whose FIRST user message holds that line is judged; every other general-purpose agent
gets `{}` at once (one transcript line read).

WHY (run automate-2026-12-09-005520, lane L1, PR #1130): the fix worker made its edit, moved its tests to
the background, wrote "the background wait will report when they finish" and stopped. A stopped subagent
is finished: nothing wakes it, so the edit stayed uncommitted and the lead waited for a push that could
never come. This hook turns that stop into the documented block, and the reason becomes the worker's
next instruction.

BLOCKS (`{"decision": "block", "reason": …}` — the command-hook shape; `{"ok": …}` would block nothing,
fixtures/subagentstop-decision-shape-probe.json) when the worker's checkout has:
  - uncommitted work: `git status --porcelain` lists a tracked change or an untracked, non-ignored file;
  - unpushed work: HEAD is not contained in `refs/remotes/origin/<head_ref>`;
  - a background job the worker started that is still open: a Bash call with run_in_background, a Bash
    call moved to the background past its timeout, or a Monitor, whose id no later completion
    notification (`<task-id>ID</task-id>` with a non-running `<status>`) or TaskStop / KillShell closed.
ALLOWS (`{}`) a worker whose last message is a failure answer — `"pushed": false` with `push_failed` /
`refold_refused`, or a `WRITE_SEAT_FAILED:` / `WRITE_SEAT_TAMPERED:` line: the lead handles a reported
failure, and this hook never traps it.

FAIL SAFE: anything it cannot read (payload, transcript, a checkout that is not a repository, a missing
origin/<head_ref>) allows the stop. This hook is the nudge; the fail-CLOSED gate is the lead's — the
driver treats a stopped worker with an unmoved PR head as a failed fix (retry once, then ESCALATED
fix_worker_no_push). Always exit 0. The runtime bounds a block-and-retry loop at 8 continuations.
"""

import json
import os
import re
import subprocess
import sys

MARKER = "loomwright-fix-worker:"
BG_ID_RES = (
    re.compile(r"running in background with ID:\s*([A-Za-z0-9_-]+)"),
    re.compile(r"moved to the background \(ID:\s*([A-Za-z0-9_-]+)\)"),
    re.compile(r"\(ID:\s*([A-Za-z0-9_-]+)\)"),
    re.compile(r"\bID:\s*([A-Za-z0-9_-]+)"),
)
DONE_RE = re.compile(
    r"<task-id>\s*([A-Za-z0-9_-]+)\s*</task-id>.*?<status>\s*([a-z_]+)\s*</status>", re.S
)
FAILURE_RES = (
    re.compile(r'"pushed"\s*:\s*false[^}]*"(push_failed|refold_refused)"\s*:'),
    re.compile(r"^\s*WRITE_SEAT_(FAILED|TAMPERED):", re.M),
)


def emit(block_reason=None):
    out = {} if not block_reason else {"decision": "block", "reason": block_reason}
    try:
        sys.stdout.write(json.dumps(out) + "\n")
        sys.stdout.flush()
    except (OSError, ValueError):
        pass
    sys.exit(0)


def _text_of(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts = []
        for c in content:
            if isinstance(c, dict):
                if isinstance(c.get("text"), str):
                    parts.append(c["text"])
                elif "content" in c:
                    parts.append(_text_of(c.get("content")))
            elif isinstance(c, str):
                parts.append(c)
        return "\n".join(parts)
    return ""


def _records(path):
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                rec = json.loads(line)
            except ValueError:
                continue
            if isinstance(rec, dict):
                yield rec


def _marker_fields(path):
    """The marker's key=value fields from the FIRST user message, or None (not a fix worker)."""
    for rec in _records(path):
        msg = rec.get("message")
        if rec.get("type") != "user" or not isinstance(msg, dict):
            continue
        for line in _text_of(msg.get("content")).splitlines():
            line = line.strip()
            if line.startswith(MARKER):
                rest = line[len(MARKER):]
                # checkout= is the LAST field and takes the rest of the line verbatim: a checkout path
                # may hold spaces (`~/Library/Application Support/...`); pr= and head_ref= never do
                head, sep, co = rest.partition(" checkout=")
                fields = dict(kv.split("=", 1) for kv in head.split() if "=" in kv)
                if sep:
                    fields["checkout"] = co.strip()
                return fields
        return None
    return None


def _open_jobs(path):
    """Background job ids the worker started and nothing closed, in start order."""
    uses = {}      # tool_use id -> tool name
    started = []   # job ids
    closed = set()
    for rec in _records(path):
        msg = rec.get("message")
        content = msg.get("content") if isinstance(msg, dict) else None
        texts = []
        if isinstance(content, list):
            for c in content:
                if not isinstance(c, dict):
                    continue
                kind = c.get("type")
                if kind == "tool_use":
                    name = c.get("name") or ""
                    uses[c.get("id")] = name
                    inp = c.get("input") if isinstance(c.get("input"), dict) else {}
                    if name in ("TaskStop", "KillShell", "KillBash"):
                        for k in ("task_id", "shell_id", "bash_id", "id"):
                            if isinstance(inp.get(k), str):
                                closed.add(inp[k])
                elif kind == "tool_result":
                    name = uses.get(c.get("tool_use_id"), "")
                    body = _text_of(c.get("content"))
                    if name in ("Bash", "Monitor") and not c.get("is_error"):
                        # a Bash result opens a job only on the runtime's own background lines; a
                        # Monitor opens one whenever it started (any `ID:` it reports)
                        for rx in (BG_ID_RES if name == "Monitor" else BG_ID_RES[:2]):
                            m = rx.search(body)
                            if m:
                                started.append(m.group(1))
                                break
                    texts.append(body)
                elif isinstance(c.get("text"), str):
                    texts.append(c["text"])
        else:
            texts.append(_text_of(content))
        att = rec.get("attachment")
        if isinstance(att, dict) and isinstance(att.get("prompt"), str):
            texts.append(att["prompt"])
        if isinstance(rec.get("content"), str):
            texts.append(rec["content"])
        for t in texts:
            for jid, status in DONE_RE.findall(t or ""):
                if status not in ("running", "pending"):
                    closed.add(jid)
    seen = []
    for j in started:
        if j not in closed and j not in seen:
            seen.append(j)
    return seen


def _git(checkout, *args):
    p = subprocess.run(["git", "-C", checkout] + list(args), stdout=subprocess.PIPE,
                       stderr=subprocess.DEVNULL, timeout=20)
    return p.returncode, p.stdout.decode("utf-8", "replace")


def main():
    try:
        payload = json.loads(sys.stdin.read() or "null")
    except ValueError:
        emit()
    if not isinstance(payload, dict):
        emit()
    # the subagent's own transcript first; the hook docs guarantee only transcript_path, so fall back to it
    # (the same ladder as result_block_parser.PAYLOAD_TRANSCRIPT_KEYS) — the marker check still scopes it
    tpath = None
    for key in ("agent_transcript_path", "transcript_path"):
        cand = payload.get(key)
        if isinstance(cand, str) and os.path.isfile(cand):
            tpath = cand
            break
    if tpath is None:
        emit()
    fields = _marker_fields(tpath)
    if fields is None:
        emit()
    last = payload.get("last_assistant_message")
    if isinstance(last, str) and any(rx.search(last) for rx in FAILURE_RES):
        emit()   # a reported failure: the lead handles it

    checkout = fields.get("checkout") or payload.get("cwd") or ""
    head_ref = fields.get("head_ref", "")
    problems = []
    if checkout and os.path.isdir(checkout):
        rc, top = _git(checkout, "rev-parse", "--show-toplevel")
        if rc == 0 and top.strip():
            rc, st = _git(checkout, "status", "--porcelain")
            if rc == 0 and st.strip():
                files = [l[3:] for l in st.splitlines() if len(l) > 3][:5]
                problems.append("uncommitted work in %s (%s)" % (checkout, ", ".join(files)))
            if head_ref:
                rc, _ = _git(checkout, "rev-parse", "--verify", "--quiet",
                             "refs/remotes/origin/%s" % head_ref)
                if rc == 0:
                    rc2, _ = _git(checkout, "merge-base", "--is-ancestor", "HEAD",
                                  "refs/remotes/origin/%s" % head_ref)
                    if rc2 == 1:
                        problems.append("HEAD is not pushed to origin/%s (unpushed commits)" % head_ref)
    jobs = _open_jobs(tpath)
    if jobs:
        problems.append("background job(s) you started are still open: %s" % ", ".join(jobs))
    if not problems:
        emit()
    emit(
        "You are a review-heal fix worker and you are stopping with your fix not on the PR: "
        + "; ".join(problems)
        + ". A stopped worker is finished — no background completion wakes it, and the lead treats a "
        "stop without a push as a failed fix. Run every test you must wait on in the FOREGROUND (no "
        "run_in_background, no Monitor; stop any job you started), commit, run the push lines, then "
        "answer with the pushed report — or, if you cannot finish, answer the failure shape "
        '({"pushed": false, "push_failed": "<reason>"}) and stop.'
    )


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except BaseException as exc:  # fail SAFE: never trap a stop on a crash
        try:
            sys.stderr.write("validate-fix-worker-stop: crashed, allowing: %s: %s\n" % (type(exc).__name__, exc))
        except BaseException:
            pass
        emit()
