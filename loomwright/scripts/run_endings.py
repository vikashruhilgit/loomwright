#!/usr/bin/env python3
"""run_endings.py: how every /automate run ended, as its run file says it, with the session logs' figures added.

READ-ONLY: writes nothing, runs nothing. Used by build-loop-evidence.sh. The run files are read by
run_steps.py's read_runs(), the one reader the run-steps report has too.

  run_endings.py --state-dir <dir> --logs <file>
      <file> holds one JSON line per session_end of a session log, as build-loop-evidence.sh collects them.
      Prints one JSON line {"type": "run_endings", ...} (keys below), then one line per finished run in the
      form of <file>.

ONE RUN is one item worked on in one run file. An item worked on in a parallel lane is that lane's run, never
again its parent's. Early run files put no time on their lines, so there a run is a Queue row.

FINISHED   the item's row is checked off without a mark, or a close-out read its PR as merged. `ending` is
           `merged` when the file says so (a close-out, or `(PR #<n> MERGED` in the row), else `done`.
NOT FINISHED, by the file's own word: `abandoned` or `skipped` (the row's mark, here or in the parent run),
           `paused`, `waiting` (its PR is parked for the owner), `running`, else `not_done` (the run file is
           closed and the row is not checked off).
ONCE       two finished runs that name one PR are one (the later). So is a finished run without a PR when
           another finished run holds its item.
LOGS       a session belongs to the run whose PR it names, else to the run that names its session. It adds
           figures to a finished run; a session of an unfinished run is only counted. A session of no run file
           (a run outside /automate) stays a run of its own, as its log says.
"""
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import run_sessions as sessions  # noqa: E402
import run_steps as steps  # noqa: E402

RUN_IS = "one item worked on in one /automate run file (a parallel lane's item counts in the lane only), " \
         "or one session outside /automate"
WAITING = ("awaiting_merge", "ready_for_release")


def plain(value):
    """Untrusted text as one word: no control character, and none that would break a table row."""
    return re.sub(r"[^\w./:#@+~-]", "_", value)[:300]


def row_of(rows, item):
    """The Queue row of a picked item: a pick may give only the end of the Queue's path, or an older folder."""
    if item in rows:
        return item, rows[item]
    name = os.path.basename(item)
    for found in ([q for q in rows if q.endswith("/" + item) or item.endswith("/" + q)],
                  [q for q in rows if os.path.basename(q) == name]):
        if len(found) == 1:
            return found[0], rows[found[0]]
    return item, None


def own_prs(picked):
    """{(run id, item): its PRs}. A PR is the item's whose build made it. The next item's lines can still name it
    (a close-out comes when the owner merges), and that does not make it the next item's."""
    out, owner = {}, {}
    for r in picked:
        out[r["run_id"], r["item"]] = made = steps.PR_URL.findall(
            "\n".join(l for l in r["lines"] if "Z ran /autonomous" in l))
        for pr in made:
            owner.setdefault((r["run_id"], pr), r["item"])
    for r in picked:
        if not out[r["run_id"], r["item"]]:
            named = steps.named_prs(r["lines"])
            out[r["run_id"], r["item"]] = [p for p in named if owner.setdefault((r["run_id"], p), r["item"]) == r["item"]]
    return out


def closed_out(text):
    """{PR: when} of every PR a close-out in this run file read as merged."""
    out = {}
    for line in text.splitlines():
        m = re.match(r"- (" + sessions.TS + r") closeout (https://\S+/pull/\d+):", line)
        if m and steps.MERGED.search(line):
            out.setdefault(m.group(2), m.group(1))
    return out


def ending(run, row, parent_row, merged):
    """(finished, word) for one picked item. `merged`: a close-out read its PR as merged."""
    said = [r for r in (row, parent_row) if r]
    if merged or any(r["merged"] for r in said):
        return True, "merged"
    marks = [r["mark"] for r in said if r["mark"]]
    if marks:
        return False, marks[0]
    if any(r["checked"] for r in said) or not said and run["closed"]:
        return True, "done"
    if run["closed"]:
        return False, "not_done"
    status = re.search(r"^## Status: *(\w+)", run["text"], re.M)
    parks = re.findall(r"Z parked ([a-z_]+)", "\n".join(run["lines"]))
    if parks:
        return False, "waiting" if parks[-1] in WAITING else "paused"
    return False, "paused" if status and status.group(1) == "paused" else "running"


def last_time(lines):
    """The time of the item's last line that has one."""
    for line in reversed(lines):
        m = re.match(r"- (" + sessions.TS + ")", line)
        if m:
            return m.group(1)
    return None


def number(value):
    return int(value) if re.match(r"^\d{1,6}$", str(value)) else None


def read(folder, head):
    """(finished, unfinished) runs of every run file."""
    counts = dict.fromkeys(("run_files", "unreadable_run_files", "unreadable_result_files"), 0)
    picked, texts = steps.read_runs(folder, counts)
    queues = {run_id: sessions.queue_rows(text) for run_id, text in texts.items()}
    prs_of = own_prs(picked)
    closed = {run_id: closed_out(text) for run_id, text in texts.items()}
    seen, runs = set(), []
    for r in picked:
        queue_item, row = row_of(queues[r["run_id"]], r["item"])
        parent = sessions.lane_of(r["run_id"])[0]
        parent_item, parent_row = row_of(queues.get(parent, {}), r["item"])
        seen.update(((r["run_id"], queue_item), (parent, parent_item)))
        prs = prs_of[r["run_id"], r["item"]]
        merged_at = [closed[r["run_id"]][p] for p in prs if p in closed[r["run_id"]]]
        finished, word = ending(r, row, parent_row, bool(merged_at))
        base = os.path.join(folder, r["run_id"])
        built, healed = (steps.own_result(steps.result_block(base + suffix, name, counts), prs, r["only"])
                         for suffix, name in ((".supervisor-result.md", "SUPERVISOR_RESULT"),
                                              (".review-heal-result.md", "REVIEW_HEAL_RESULT")))
        rubric = built.get("rubric_score")
        runs.append({
            "run_id": r["run_id"], "item": queue_item, "finished": finished, "ending": word,
            "prs": prs, "pr": prs[-1] if prs else built.get("pr_url") or None, "ts": merged_at[0] if merged_at else last_time(r["lines"]),
            "sessions": {s for s, _ in sessions.named_ids("\n".join(r["lines"]), r["item"])},
            "heal_iterations": number(built.get("heal_iterations")), "fix_cycles": number(healed.get("fix_cycles")),
            "rubric_score": plain(rubric) if isinstance(rubric, str) and rubric not in ("null", "") else None})
    # Rows nothing picked: early files' runs, and items that were never started.
    never = dict.fromkeys(("abandoned", "skipped", "queued"), 0)
    for run_id, rows in queues.items():
        for item, row in rows.items():
            if (run_id, item) in seen:
                continue
            if row["mark"] or not row["checked"]:
                never[row["mark"] or "queued"] += 1
                continue
            runs.append({"run_id": run_id, "item": item, "finished": True, "prs": [], "pr": None, "sessions": set(),
                         "ending": "merged" if row["merged"] else "done", "ts": None, "heal_iterations": None,
                         "fix_cycles": None, "rubric_score": None})
    for r in runs:   # a run id holds the day the run began
        r["ts"] = r["ts"] or re.sub(r"^automate-(\d{4}-\d\d-\d\d)-.*", r"\1", r["run_id"])
    head.update(counts, never_picked=never)
    return [r for r in runs if r["finished"]], [r for r in runs if not r["finished"]]


def once(runs):
    """The finished runs without a second one of the same PR, or of an item another run holds with its PR."""
    by_pr, bare = {}, {}
    for r in sorted(runs, key=lambda r: (r["ts"], r["run_id"])):
        if r["pr"]:
            by_pr[r["pr"]] = r
        else:
            bare[r["item"]] = r
    held = {r["item"] for r in by_pr.values()}
    return list(by_pr.values()) + [r for item, r in bare.items() if item not in held]


def session_names(log):
    names = {log.get("session_id"), log.get("cc_session_id")} | {str(log.get("log_file") or "")[:-6]}
    return {n for n in names if isinstance(n, str) and n}


def record(run, logs):
    """One finished run in the form of a session_end line, the log's own value first."""
    log = max(logs, key=lambda l: str(l.get("ts") or ""), default={})
    out = dict(log)
    base = {"task_id": "%s:%s" % (run["run_id"], os.path.basename(run["item"])), "ts": run["ts"],
            "heal_iterations": run["heal_iterations"], "rubric_score": run["rubric_score"]}
    for key, value in base.items():
        if out.get(key) in (None, ""):
            out[key] = plain(value) if isinstance(value, str) else value
    out.update(pr_url=run["pr"] or log.get("pr_url") or "", file_fix_cycles=run["fix_cycles"],
               run_id=run["run_id"], item=plain(run["item"]), ending=run["ending"], ended_at=run["ts"],
               source="run_file+log" if logs else "run_file")
    return out


def main(argv):
    opts = dict(zip(argv[::2], argv[1::2]))
    head = {"type": "run_endings", "run_is": RUN_IS}
    finished, unfinished = read(os.path.join(opts["--state-dir"], "automate"), head)
    kept = once(finished)
    logs = []
    with open(opts["--logs"], encoding="utf-8", errors="replace") as fh:
        for line in fh:
            try:
                row = json.loads(line)
            except ValueError:
                continue
            if isinstance(row, dict):
                logs.append(row)

    by_pr, by_session = {}, {}
    for r in unfinished + finished + kept:   # a later one wins: kept, then finished
        by_pr.update(dict.fromkeys(r["prs"] + [r["pr"]] if r["pr"] else [], r))
        by_session.update(dict.fromkeys(r["sessions"], r))
    mine, own, dropped = {}, [], 0
    counted = {id(r) for r in kept}
    for log in logs:
        pr = log.get("pr_url")
        run = by_pr.get(pr) if isinstance(pr, str) else None
        if run is None:
            run = next((by_session[n] for n in sorted(session_names(log)) if n in by_session), None)
            if run is not None and pr and run["pr"]:
                run = None   # the session made another PR than the run did
        if run is not None and run["finished"] and id(run) not in counted:
            run = next(k for k in kept if (run["pr"] and k["pr"] == run["pr"]) or k["item"] == run["item"])
        if run is None:
            own.append(dict(log, source="log"))
        elif run["finished"]:
            mine.setdefault(id(run), []).append(log)
        else:
            dropped += 1
    words = [r["ending"] for r in unfinished]
    head.update(finished=len(kept), merged=sum(r["ending"] == "merged" for r in kept),
                counted_once=len(finished) - len(kept), sessions_of_unfinished_runs=dropped,
                not_finished={w: words.count(w) for w in
                              ("abandoned", "skipped", "paused", "waiting", "running", "not_done")})
    for row in [head] + [record(r, mine.get(id(r), [])) for r in kept] + own:
        print(json.dumps(row, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
