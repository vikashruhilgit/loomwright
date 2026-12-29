#!/usr/bin/env python3
"""review_reports.py — the engine behind two READ-ONLY reports a host shows as they are.

    review_reports.py misses   build-self-review-misses.sh   docs/result-schemas/self-review-misses-json.md
    review_reports.py rounds   build-review-rounds.sh        docs/result-schemas/review-rounds-json.md

Each prints ONE JSON object and always exits 0. They read a checkout's `.supervisor/` and its local git
history. They write nothing (no bytecode either), call no network and no model, and gate nothing. The JSON
holds counts, ids, dates and fixed words only: never the text of a finding, a summary or a file.

The rule for every figure: "did not run", "switched off", "no data" and "too few" are words in a `state`
(or a count of their own), and the number they would have replaced is null. A 0 always means "looked, and
there were none".

Run identity is build-feature-scorecard.sh's: the first 12 hex of the sha256 of the record's path below the
state dir, so one run has one id in every checkout of a repo and in every report.
"""

import sys

sys.dont_write_bytecode = True  # a report writes nothing, not even __pycache__ beside itself

import argparse  # noqa: E402
import collections  # noqa: E402
import concurrent.futures  # noqa: E402
import datetime  # noqa: E402
import glob  # noqa: E402
import hashlib  # noqa: E402
import json  # noqa: E402
import os  # noqa: E402
import re  # noqa: E402
import signal  # noqa: E402
import subprocess  # noqa: E402
import time  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import result_block_parser as rbp  # noqa: E402

SCHEMA_VERSION = 1
MIN_RUNS = 10          # below this no share, average or most common cause is given
AFTER_MERGE_DAYS = 14  # outcome-label.sh's own window
LABEL_WORKERS = 3
LABEL_CHUNK = 4
LABEL_BUDGET_S = 120   # after this no further PR is looked up; the rest count as not_checked

CAUSES = ("convention_mismatch", "quality_gap", "execution_bug",
          "missing_context", "plan_gap", "scope_too_large")
SELF_REVIEW = ".supervisor-result.md"
PR_REVIEW = ".review-heal-result.md"
PR_URL = re.compile(r"github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/([0-9]{1,9})(?![0-9])")
# automate-wave.sh writes "Merge lane <L> (<item>) PR #<n>"; hand-made groups use the other forms.
GROUPED = re.compile(r"Merge (?:(?:pull request |PR )?#([0-9]{1,9})\b|lane \S+ \(.*?\) PR #([0-9]{1,9})\b)")
MONTH = re.compile(r"20[0-9]{2}-(0[1-9]|1[0-2])")
SAFE_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,159}")


# ------------------------------------------------------------------ small helpers

def safe_id(value):
    """An id fit to print, or None: free text in an id field never reaches the output."""
    return value if isinstance(value, str) and SAFE_ID.fullmatch(value) else None


def item_name(value):
    """A requirement path or a task id, as its bare name."""
    if not isinstance(value, str):
        return None
    name = value.rstrip("/").rsplit("/", 1)[-1]
    return safe_id(name[:-3] if name.endswith(".md") else name)


def pr_of(url):
    """(owner/repo in lower case, number) of a PR link, or None."""
    m = PR_URL.search(url) if isinstance(url, str) else None
    return (m.group(1).lower(), int(m.group(2))) if m and int(m.group(2)) > 0 else None


def count_of(value):
    """A recorded count as an int, or None when it is not a whole number."""
    if isinstance(value, bool):
        return None
    if isinstance(value, int):
        return value if value >= 0 else None
    return int(value) if isinstance(value, str) and re.fullmatch(r"[0-9]{1,9}", value) else None


def month_of(stamp):
    m = MONTH.match(stamp) if isinstance(stamp, str) else None
    return m.group(0) if m else None


def iso(epoch):
    return datetime.datetime.fromtimestamp(epoch, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def percent(part, whole):
    return round(100 * part / whole) if whole else None


def state_for(n):
    return "no_data" if n == 0 else "not_enough_runs" if n < MIN_RUNS else "ok"


def by_month(rows, build):
    """[{month, …build(rows of that month)}], oldest first, a month that is not known last."""
    groups = collections.defaultdict(list)
    for r in rows:
        groups[r["month"]].append(r)
    return [dict({"month": m}, **build(groups[m])) for m in sorted(groups, key=lambda m: (m is None, m or ""))]


# ------------------------------------------------------------------ git (local, read-only)

class Repo:
    """The repository that holds the state dir. Every read degrades to "unknown"; nothing is fetched."""

    def __init__(self, state_dir, base):
        self.root = os.path.dirname(os.path.abspath(state_dir))
        # An inherited GIT_DIR would override -C; optional locks would let a read refresh the index.
        self.env = {k: v for k, v in os.environ.items()
                    if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR")}
        self.env["GIT_OPTIONAL_LOCKS"] = "0"
        self.project = self._project()
        self.ref = self._ref(base)
        self.landed = None        # {pr: epoch of landing}; None = no history to read
        self.grouped = set()      # PRs that landed inside another PR
        self.newest = None
        if self.ref:
            self._read_history()

    def git(self, *args):
        try:
            p = subprocess.run(["git", "-C", self.root, "-c", "log.showSignature=false"] + list(args),
                               env=self.env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, timeout=60)
        except (OSError, subprocess.SubprocessError):
            return None
        return p.stdout.decode("utf-8", "replace") if p.returncode == 0 else None

    def _project(self):
        url = (self.git("config", "--get", "remote.origin.url") or "").strip()
        m = re.search(r"[/:]([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(\.git)?/?$", url)
        return (m.group(1) + "/" + m.group(2)).lower() if m else None

    def _has(self, ref):
        return self.git("rev-parse", "--verify", "-q", ref + "^{commit}") is not None

    def _ref(self, base):
        if base:
            return base if self._has(base) else None
        # resolve-base-branch.sh is the one resolver, but with neither a setting nor origin/HEAD it asks the
        # network and may write origin/HEAD. A report does neither, so it is asked only when it need not.
        configured = False
        try:
            with open(os.path.join(self.root, ".supervisor", "config.json"), encoding="utf-8") as f:
                configured = bool(json.load(f).get("base_branch"))
        except (OSError, ValueError, AttributeError):
            pass
        if configured or self._has("refs/remotes/origin/HEAD"):
            try:
                p = subprocess.run(["bash", os.path.join(HERE, "resolve-base-branch.sh"), "--repo", self.root],
                                   env=self.env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                   stderr=subprocess.DEVNULL, timeout=60)
                name = p.stdout.decode("utf-8", "replace").strip() if p.returncode == 0 else ""
            except (OSError, subprocess.SubprocessError):
                name = ""
            for ref in ("origin/" + name, name):
                if name and self._has(ref):
                    return ref
        return "HEAD" if self._has("HEAD") else None

    def _read_history(self):
        first = self.git("log", "--first-parent", "--format=%ct%x09%s", self.ref)
        inner = self.git("log", "--format=%ct%x09%s", "--grep=^Merge ", self.ref)
        if first is None or inner is None:
            return
        landed = {}
        for line in first.splitlines():          # newest first, so the oldest claim of a number wins
            epoch, _, subject = line.partition("\t")
            m = re.search(r"\(#([0-9]{1,9})\)$", subject) or re.match(r"Merge pull request #([0-9]{1,9})\b", subject)
            if m and epoch.isdigit():
                landed[int(m.group(1))] = int(epoch)
        for line in inner.splitlines():          # merged into a group branch (a wave, a batch) that then landed
            epoch, _, subject = line.partition("\t")
            m = GROUPED.match(subject)
            number = int(m.group(1) or m.group(2)) if m and epoch.isdigit() else None
            if number and number not in landed:
                landed[number] = int(epoch)
                self.grouped.add(number)
        self.landed = landed
        head = self.git("log", "-1", "--format=%ct", self.ref)
        self.newest = int(head) if head and head.strip().isdigit() else None

    def labels(self, prs, now):
        """{pr: (label, reason)} from outcome-label.sh for PRs that landed on their own, inside a time budget.
        A PR missing from the answer was not checked; the newest are looked up first."""
        prs = sorted(prs, reverse=True)
        chunks = [prs[i:i + LABEL_CHUNK] for i in range(0, len(prs), LABEL_CHUNK)]
        end = time.monotonic() + LABEL_BUDGET_S

        def run(chunk):
            left = end - time.monotonic()
            if left <= 0:
                return []
            p = subprocess.Popen(["bash", os.path.join(HERE, "outcome-label.sh"), "--root", self.root,
                                  "--base", self.ref, "--window-days", str(AFTER_MERGE_DAYS), "--now", str(now)]
                                 + [str(n) for n in chunk],
                                 env=self.env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                 stderr=subprocess.DEVNULL, start_new_session=True)
            try:
                out, _ = p.communicate(timeout=left)
            except subprocess.TimeoutExpired:
                os.killpg(p.pid, signal.SIGTERM)   # its own group: outcome-label.sh and the git it runs
                out, _ = p.communicate()
            return out.decode("utf-8", "replace").splitlines()

        found = {}
        with concurrent.futures.ThreadPoolExecutor(LABEL_WORKERS) as pool:
            for lines in pool.map(run, chunks):
                for line in lines:
                    try:
                        row = json.loads(line)
                        found[row["pr"]] = (row["label"], row.get("reason"))
                    except (ValueError, KeyError, TypeError):
                        continue
        return found


# ------------------------------------------------------------------ the review ledger

class Ledger:
    """`postmortem/results.jsonl`, each PR once by its newest row, as read-postmortem.sh selects rows: a row
    named by a curation record is left out, and so is one of another project. (Its 180-day age limit is for
    planning hints and is not applied: these reports show history.)"""

    def __init__(self, state_dir, project):
        self.state = "no_data"
        self.rows = self.unreadable = self.retracted = self.other_project = self.no_pr = 0
        self.higher_before = 0
        self.prs = {}
        self.project = project
        try:
            with open(os.path.join(state_dir, "postmortem", "results.jsonl"), "rb") as f:
                lines = f.read().decode("utf-8", "replace").split("\n")
        except FileNotFoundError:
            return
        except OSError:
            self.state = "unreadable"
            return
        data, curated = [], set()
        for line in lines:
            if not line.strip():
                continue
            try:
                row = json.loads(line)
            except ValueError:
                row = None
            if not isinstance(row, dict):
                self.unreadable += 1
            elif row.get("source") == "curation":
                key = row.get("target_key")
                if isinstance(key, str) and key:
                    curated.add(key)
            else:
                data.append(row)
        self.rows = len(data)
        best = {}
        for index, row in enumerate(data):
            if any(isinstance(row.get(k), str) and row[k] in curated for k in ("automate_key", "pr_url")):
                self.retracted += 1
                continue
            entry = self._entry(row)
            if entry is None:
                self.no_pr += 1
            elif entry["rounds"] is None:
                self.unreadable += 1
            elif self.project and entry["key"][0] != self.project:
                self.other_project += 1
            else:
                best.setdefault(entry["key"], []).append((entry["ts"], index, entry))
        if not self.project and len({k[0] for k in best}) == 1:
            self.project = next(iter(best))[0]     # no remote to ask: the ledger names one project
        for key, entries in best.items():
            newest = max(entries, key=lambda e: e[:2])[2]
            self.higher_before += any(e[2]["rounds"] > newest["rounds"] for e in entries)
            self.prs[key] = newest
        self.state = "ok" if self.prs else "unreadable" if self.unreadable else "no_data"

    @staticmethod
    def _entry(row):
        # A row can carry number 0 beside a good link, so the link is read first.
        key = pr_of(row.get("pr_url"))
        if key is None:
            number, repo = count_of(row.get("number")), row.get("repo")
            if not number or not isinstance(repo, str) or not re.fullmatch(r"[\w.-]+/[\w.-]+", repo):
                return None
            key = (repo.lower(), number)
        cats = [c for c in (row.get("categories") if isinstance(row.get("categories"), list) else [])
                if isinstance(c, dict)]
        automatic = row.get("source") == "automate_drain"
        parts = row["automate_key"].split("\x1f") if isinstance(row.get("automate_key"), str) else []
        return {
            "key": key, "ts": row["ts"] if isinstance(row.get("ts"), str) else "",
            "rounds": count_of(row.get("review_rounds")), "self_rounds": count_of(row.get("self_heal_rounds")),
            "misses": count_of(row.get("self_heal_misses")), "automatic": automatic,
            "causes": [c["class"] for c in cats if c.get("class") in CAUSES],
            # Only an automatic row says how PR review ended, in fixed words learning-emit writes.
            "escalated": any(c.get("class") == "drain_escalation" or
                             (c.get("class") == "drain_churn" and "decision=ESCALATED" in str(c.get("evidence")))
                             for c in cats) if automatic else None,
            "run": safe_id(parts[0]) if len(parts) > 2 else None,
            "item": item_name(parts[1]) if len(parts) > 2 else None,
        }


# ------------------------------------------------------------------ report 1: missed by self-review

def read_results(state_dir, suffix, name):
    """{run id: fields, or None when the file cannot be read as a result}."""
    out = {}
    for path in glob.glob(os.path.join(glob.escape(state_dir), "automate", "*" + suffix)):
        fields = None
        try:
            with open(path, "rb") as f:
                block = rbp.find_last_block(f.read().decode("utf-8", "replace"), name)
            if block is not None:
                fields = rbp.parse_block(block)[0]
        except Exception:  # one unreadable file is skipped and counted, whatever is wrong with it
            fields = None
        out[os.path.basename(path)[:-len(suffix)]] = fields if isinstance(fields, dict) else None
    return out


def self_review_state(f):
    decision, ran = f.get("heal_decision"), rbp.as_bool(f.get("heal_loop_ran"))[0]
    if decision == "PASS":
        return "pass"
    if decision == "ESCALATED":
        return "escalated"
    if decision is not None or ran is None:
        return "unreadable"
    if ran:
        return "not_finished"
    # supervisor-result.md: a completed run without the loop was run with --skip-self-heal
    return "switched_off" if f.get("status") == "completed" else "not_run"


def run_id_of(run):
    return hashlib.sha256(("automate/" + run + SELF_REVIEW).encode()).hexdigest()[:12]


def misses(state_dir, repo, now):
    ours, theirs = read_results(state_dir, SELF_REVIEW, "SUPERVISOR_RESULT"), \
        read_results(state_dir, PR_REVIEW, "REVIEW_HEAL_RESULT")
    ledger = Ledger(state_dir, repo.project)
    project = repo.project or ledger.project
    counts = collections.Counter()
    review = collections.Counter()
    rows, seen_prs = [], set()
    for run in sorted(set(ours) | set(theirs)):
        mine, other = ours.get(run), theirs.get(run)
        for table, value in ((ours, mine), (theirs, other)):
            if run in table and value is None:
                counts["unreadable_files"] += 1
        for value in (mine, other):
            key = pr_of(value.get("pr_url")) if value else None
            if key:
                seen_prs.add(key)
        if run not in ours:
            counts["no_self_review"] += 1
            continue
        if mine is None:
            continue
        state = self_review_state(mine)
        if state == "unreadable":
            counts["unreadable_files"] += 1
            continue
        review[state] += 1
        pr = pr_of(mine.get("pr_url"))
        row = {"id": run_id_of(run), "run": safe_id(run), "item": item_name(mine.get("task_id")),
               "pr": pr[1] if pr else None, "month": month_of(run[len("automate-"):]),
               "self_review": state, "pr_review": "no_data", "confirmed": None, "fixed": None, "after_merge": None}
        rows.append(row)
        if run in theirs and other is None:
            row["pr_review"] = "unreadable"
        elif other is not None:
            found, decision = count_of(other.get("findings_validated")), other.get("decision")
            if pr is None or pr_of(other.get("pr_url")) != pr:
                row["pr_review"] = "unmatched"
                counts["unmatched"] += 1
            elif decision == "budget_deferred":
                row["pr_review"] = "not_run"
            elif decision not in ("READY", "PASS", "ESCALATED"):
                row["pr_review"] = "unreadable"
                counts["unreadable_files"] += 1
            elif found is not None:
                row.update(pr_review="ran", confirmed=found, fixed=count_of(other.get("issues_fixed")))
            counts["both_results"] += row["pr_review"] == "ran"

    judged = [r for r in rows if r["self_review"] in ("pass", "escalated") and r["pr_review"] == "ran"]
    label_after_merge(judged, repo, now)

    def group(state, monthly=False):
        def build(some):
            mine = [r for r in some if r["self_review"] == state]
            ran = [r for r in mine if r["pr_review"] == "ran"]
            later = [r for r in ran if r["confirmed"] > 0]
            n = len(ran)
            fixed = [r["fixed"] for r in ran]
            out = {
                "state": state_for(n), "runs": n,
                "no_data": sum(r["pr_review"] in ("no_data", "unmatched", "unreadable") for r in mine),
                "not_run": sum(r["pr_review"] == "not_run" for r in mine),
                "runs_with_later_problem": len(later) if n else None,
                "share_percent": percent(len(later), n) if n >= MIN_RUNS else None,
                "problems_confirmed": sum(r["confirmed"] for r in ran) if n else None,
                "problems_fixed": sum(fixed) if n and None not in fixed else None,
            }
            if not monthly:
                out["after_merge"] = after_merge(ran)
            return out
        return build

    def ledger_part(automatic):
        prs = [e for e in ledger.prs.values() if e["automatic"] == automatic and e["misses"] is not None]
        return {"state": "ok" if prs else ledger.state if ledger.state != "ok" else "no_data", "prs": len(prs),
                "prs_with_miss": sum(e["misses"] > 0 for e in prs) if prs else None,
                "misses": sum(e["misses"] for e in prs) if prs else None}

    passed = group("pass")(rows)
    auto_prs = {k for k, e in ledger.prs.items() if e["automatic"]}
    return {
        "schema_version": SCHEMA_VERSION,
        "status": "ok" if rows else "unreadable" if counts["unreadable_files"] else "no_data",
        "project": project, "as_of": iso(now),
        "rules": {"min_runs": MIN_RUNS, "after_merge_days": AFTER_MERGE_DAYS},
        "runs": {
            "self_review_results": len(rows), "both_results": counts["both_results"],
            "no_pr_review": sum(r["pr_review"] == "no_data" for r in rows),
            "no_self_review": counts["no_self_review"], "unmatched": counts["unmatched"],
            "unreadable_files": counts["unreadable_files"],
            # A run file keeps one result, so a run of several items keeps only its last. The ledger knows the rest.
            "prs_results_not_kept": len(auto_prs - seen_prs) if ledger.state == "ok" else None,
        },
        "self_review": {k: review[k] for k in ("pass", "escalated", "not_run", "switched_off", "not_finished")},
        "passed": dict({"meaning": "missed_by_self_review"}, **passed),
        "escalated": dict({"meaning": "known_leftovers"}, **group("escalated")(rows)),
        "ledger": {"hand_made": ledger_part(False), "automatic": ledger_part(True)},
        "by_month": by_month(rows, lambda some: {"passed": group("pass", True)(some),
                                                 "escalated": group("escalated", True)(some)}),
        "run_list": rows,
    }


AFTER = {"reverted": "reverted", "follow_up_fix": "followed_by_fix", "stayed": "neither", "pending": "pending"}


def label_after_merge(rows, repo, now):
    alone = {r["pr"] for r in rows if repo.landed is not None and r["pr"] in repo.landed} - repo.grouped
    found = repo.labels(alone, now) if alone else {}
    for r in rows:
        if repo.landed is None:
            r["after_merge"] = "no_history"
        elif r["pr"] in repo.grouped:
            r["after_merge"] = "merged_in_group"
        elif r["pr"] not in repo.landed:
            r["after_merge"] = "not_merged_here"
        elif r["pr"] not in found:
            r["after_merge"] = "not_checked"
        else:
            r["after_merge"] = AFTER.get(found[r["pr"]][0], "unknown")


def after_merge(rows):
    c = collections.Counter(r["after_merge"] for r in rows)
    settled = c["reverted"] + c["followed_by_fix"] + c["neither"]
    known = settled + c["pending"]
    out = {"state": "no_data" if known == 0 else state_for(settled) if settled else "pending", "settled": settled}
    for k in ("reverted", "followed_by_fix", "neither", "pending"):
        out[k] = c[k] if known else None
    out["no_data"] = {k: c[k] for k in ("merged_in_group", "not_merged_here", "not_checked", "unknown", "no_history")}
    out["limit"] = ("A later fix to the same lines is a hint, not proof that this change was wrong. "
                    "A change merged as part of a group cannot be followed.")
    return out


# ------------------------------------------------------------------ report 2: PR review rounds and causes

def spread(values):
    """How many PRs took 0, 1, 2 and 3 or more rounds, the total, and the average once there are enough."""
    n = len(values)
    c = collections.Counter(min(v, 3) for v in values)
    return {"state": state_for(n), "prs": n,
            "zero": c[0] if n else None, "one": c[1] if n else None, "two": c[2] if n else None,
            "three_or_more": c[3] if n else None, "total": sum(values) if n else None,
            "average": round(sum(values) / n, 1) if n >= MIN_RUNS else None}


def causes_of(rows):
    known = collections.Counter(c for r in rows for c in r["causes"])
    n = sum(known.values())
    top = max(known.values()) if n >= MIN_RUNS else None
    dates = sorted(r["ts"][:10] for r in rows if r["causes"] and month_of(r["ts"]))
    return {"state": state_for(n), "rounds_with_cause": n, "prs_with_cause": sum(bool(r["causes"]) for r in rows),
            # Per PR and never below 0: a hand-made row may name more causes than it counts rounds.
            "cause_unknown": sum(max(r["rounds"] - len(r["causes"]), 0) for r in rows) if rows else None,
            "by_cause": {c: known[c] for c in CAUSES} if n else None,
            "most_common": [c for c in CAUSES if known[c] == top] if top else None,
            "oldest": dates[0] if dates else None, "newest": dates[-1] if dates else None}


def rounds(state_dir, repo, now):
    ledger = Ledger(state_dir, repo.project)
    project = repo.project or ledger.project
    landed = repo.landed
    rows = []
    for (name, number), e in sorted(ledger.prs.items()):
        # With no remote and rows of several projects, a number alone cannot say which PR landed here.
        merged = None if landed is None or not project else name == project and number in landed
        rows.append({"pr": number, "month": month_of(iso(landed[number])) if merged else month_of(e["ts"]),
                     "merged": merged, "rounds": e["rounds"], "self_rounds": e["self_rounds"],
                     "escalated": e["escalated"], "automatic": e["automatic"], "causes": e["causes"],
                     "run": e["run"], "item": e["item"], "id": run_id_of(e["run"]) if e["run"] else None,
                     "ts": e["ts"]})
    readable = landed is not None and bool(project)
    have = {r["pr"] for r in rows if r["merged"]}
    bare = [{"month": month_of(iso(landed[n])), "pr": n, "bare": True}
            for n in sorted(landed) if n not in have] if readable else []

    def build(some):
        mine = [r for r in some if "bare" not in r]
        ended = [r["escalated"] for r in mine if r["escalated"] is not None]
        with_record = sum(bool(r["merged"]) for r in mine)
        merged = with_record + len(some) - len(mine)
        own = [r["self_rounds"] for r in mine if r["self_rounds"] is not None]
        return {
            "merged": {"state": "no_data" if not readable or not merged else "ok",
                       "prs": merged if readable else None,
                       "with_record": with_record if readable else None,
                       "no_data": len(some) - len(mine) if readable else None},
            "rounds": spread([r["rounds"] for r in mine]),
            "escalated": {"state": state_for(len(ended)), "prs": len(ended),
                          "escalated": sum(ended) if ended else None, "no_data": len(mine) - len(ended)},
            "self_review_rounds": dict(spread(own), no_data=len(mine) - len(own)),
            "causes": causes_of(mine),
        }

    out = {
        "schema_version": SCHEMA_VERSION,
        "status": "ok" if rows else "unreadable" if ledger.state == "unreadable" else "no_data",
        "project": project, "as_of": iso(now), "rules": {"min_runs": MIN_RUNS},
        "history": {"state": "ok" if landed is not None else "no_data", "ref": repo.ref,
                    "newest_commit": iso(repo.newest) if repo.newest else None},
        "records": {
            "state": ledger.state, "rows": ledger.rows, "prs": len(rows),
            "automatic": sum(r["automatic"] for r in rows), "hand_made": sum(not r["automatic"] for r in rows),
            "not_merged_here": sum(r["merged"] is False for r in rows) if readable else None,
            "retracted_rows": ledger.retracted, "unreadable_rows": ledger.unreadable,
            "other_project_rows": ledger.other_project, "rows_without_pr": ledger.no_pr,
            "prs_with_higher_earlier_count": ledger.higher_before,
        },
    }
    out.update(build(rows + bare))
    out["merged"]["merged_in_group"] = len(repo.grouped) if readable else None
    out["by_month"] = by_month(rows + bare, build)
    out["pr_list"] = [{k: r[k] for k in ("id", "run", "item", "pr", "month", "merged", "rounds", "self_rounds",
                                         "escalated", "automatic")} for r in rows]
    out["merged_without_record"] = [r["pr"] for r in bare] if readable else None
    return out


# ------------------------------------------------------------------ command line

def main(argv):
    global LABEL_BUDGET_S
    report = {"misses": misses, "rounds": rounds}[argv[0]]
    ap = argparse.ArgumentParser(prog="build-self-review-misses.sh" if argv[0] == "misses" else "build-review-rounds.sh",
                                 description=("What PR review confirmed after self-review passed."
                                              if argv[0] == "misses" else
                                              "PR review rounds, their causes, and the merged PRs with no record.")
                                 + " Read-only; prints one JSON object and exits 0.")
    ap.add_argument("--json", action="store_true", help="accepted for hosts; JSON is the only output")
    ap.add_argument("--state-dir", default="./.supervisor", help="the .supervisor directory to read (default: ./.supervisor)")
    ap.add_argument("--base", default="", help="the history PRs landed on (default: the project's base branch, else HEAD)")
    ap.add_argument("--now", type=int, default=0, help="report as of this epoch second (default: now)")
    if argv[0] == "misses":
        ap.add_argument("--after-merge-seconds", type=int, default=LABEL_BUDGET_S,
                        help="stop looking up after-merge results after this long (default: %(default)s)")
    args, extra = ap.parse_known_args(argv[1:])
    for word in extra:
        print(ap.prog + ": unknown argument ignored: " + word, file=sys.stderr)
    LABEL_BUDGET_S = getattr(args, "after_merge_seconds", LABEL_BUDGET_S)
    now = args.now if args.now > 0 else int(time.time())
    print(json.dumps(report(args.state_dir, Repo(args.state_dir, args.base), now), separators=(",", ":")))


if __name__ == "__main__":
    try:
        os.nice(10)       # a report never competes with a run
    except OSError:
        pass
    try:
        main(sys.argv[1:])
    except Exception as e:  # fail-SAFE: the host still gets one object that says so, in fixed words
        print("review_reports: " + type(e).__name__, file=sys.stderr)
        print(json.dumps({"schema_version": SCHEMA_VERSION, "status": "unreadable"}))
    sys.exit(0)
