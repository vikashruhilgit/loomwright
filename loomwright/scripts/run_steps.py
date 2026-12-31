#!/usr/bin/env python3
"""run_steps.py: the eight steps of every /automate run, and whether each did as expected.

Run through build-run-steps.sh (usage there). READ-ONLY: writes nothing, calls no model, touches no run.
The document it prints: docs/result-schemas/run-steps-json.md. The rules: docs/run-steps.json.

ONE RUN here is one item picked in one run file. A parallel lane has its own run file, so an item
picked in a lane counts there and never again in the parent run.

WHERE EACH STEP'S OUTCOME COMES FROM (<run> = .supervisor/automate/<run id>)
  requirement  the item was picked; whether planning followed; LP-CLARIFY questions in the launch-pad
               session's transcript.
  planning     `launch-pad saved` / `phase=launch-pad` / `ran /autonomous — no PR: <reason>` Progress lines,
               <run>.launch-pad-result.md `status`.
  plan_review  the `plan-reviewer` subagents of the launch-pad sessions: the last one's last `decision:`.
  build        <run>.supervisor-result.md `status` and `subtasks_failed`, else a `no PR: <reason>` line.
  checks       the same block's `ground_truth.status`.
  self_review  the same block's `heal_loop_ran`, `heal_decision`, `heal_iterations`.
  pr_review    phase-timing.sh's `owned_drains`, else <run>.review-heal-result.md `decision`.
  merge        `closeout <pr>: closeout: …` lines (closeout does nothing before it has read the PR as merged),
               else the item's last `parked` line. A close-out is the item's whose PR it names, also when it was
               written after the next item was picked.
  A result file holds the run's LAST item, so it is used only for the item whose PR it names (or when the
  run picked one item).
  time, tokens read-token-ledger.sh --per-item --json, for the newest runs only; plan review's time is its
               transcripts' own first to last timestamp.

OUTCOMES  finished, failed (a build that only left a `checkpoint` left no result), skipped (the step was there and said it was skipped), switched_off, waiting (the PR
is parked for the owner), in_progress, not_run (the run ended before the step), no_data (it must have
happened, or may have, and no record of how is left). Never a 0 in place of a word.
"""
import hashlib
import json
import os
import re
import statistics
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import result_block_parser as blocks  # noqa: E402
import run_sessions as sessions  # noqa: E402

STEPS = ("requirement", "planning", "plan_review", "build", "checks", "self_review", "pr_review", "merge")
RECORDED = ("finished", "failed", "skipped", "switched_off", "waiting")
OUTCOMES = RECORDED + ("in_progress", "not_run", "no_data")
RUN_FILE = re.compile(r"^automate-\d{4}-\d\d-\d\d-\d{6}(-L\d+)?\.md$")
PR_URL = re.compile(r"https://[^\s/]+/[^\s/]+/[^\s/]+/pull/\d+")
ASK_TOOL = "AskUserQuestion"   # the transcript row that holds a question to the owner
CODE = re.compile(r"^[A-Z]{2,4}(-[A-Z]+)+$")
VERDICT = re.compile(r"\bdecision:[\s*`\"\\]*(PASS|FAIL|NEEDS_HUMAN)\b")
CLOSEOUT = re.compile(r"Z closeout (https://\S+/pull/\d+):")
MERGED = re.compile(r" closeout: (synced|removed|stamped|checked|reconciled)\b")
# What a step's time also holds, because no record separates it.
INCLUDES = {"planning": ["requirement", "plan_review", "owner_waits"], "build": ["owner_waits"],
            "self_review": ["owner_waits"], "pr_review": ["owner_waits"]}
WORKERS = 5            # subprocesses at once
MEASURE_SECONDS = 15   # start no further token read after this long, and give one 10 s; coverage counts those read


def note(message):
    sys.stderr.write("run-steps: %s\n" % message)


# ---- records of one item ------------------------------------------------------

def segments(text):
    """{item: its Progress lines}: from each `picked <item>` to the next pick of another item. One pass."""
    out, mine = {}, None
    for line in text.partition("## Progress")[2].splitlines():
        if line.startswith("## "):
            break
        m = re.match(r"- " + sessions.TS + r" picked (\S+)", line)
        if m:
            mine = out.setdefault(sessions.item_path(m.group(1).rstrip(";")), [])
        if mine is not None:
            mine.append(line)
    return out


def result_block(path, name, counts):
    """The result file's block as a dict; {} when there is none."""
    if not os.path.exists(path):
        return {}
    text = sessions.read_text(path)
    found = blocks.find_last_block(text, name) if text is not None else None
    fields = blocks.parse_block(found)[0] if found else None
    if not isinstance(fields, dict):
        counts["unreadable_result_files"] += 1
        return {}
    return fields


def named_prs(lines):
    """The PRs an item's Progress lines name: those of its builds, else those of its review, park and close-out."""
    return PR_URL.findall("\n".join(re.findall(r"Z ran /autonomous.*", "\n".join(lines)))) or PR_URL.findall(
        "\n".join(l for l in lines if "drain" in l or " parked " in l or " closeout https" in l))


def own_prs(picked):
    """{(run id, item): its PRs}. A PR is the item's whose build made it. The next item's lines can still name it
    (a close-out comes when the owner merges), and that does not make it the next item's.
    Also read by run_endings.py."""
    out, owner = {}, {}
    for r in picked:
        out[r["run_id"], r["item"]] = made = PR_URL.findall(
            "\n".join(l for l in r["lines"] if "Z ran /autonomous" in l))
        for pr in made:
            owner.setdefault((r["run_id"], pr), r["item"])
    for r in picked:
        if not out[r["run_id"], r["item"]]:
            named = named_prs(r["lines"])
            out[r["run_id"], r["item"]] = [p for p in named if owner.setdefault((r["run_id"], p), r["item"]) == r["item"]]
    return out


def give_closeouts(runs):
    """Each run's PRs (`prs`), and every close-out line moved to the item whose PR it names. One that names a PR of
    no item stays where it was written."""
    prs_of, owner = own_prs(runs), {}
    for r in runs:
        r["prs"] = prs_of[r["run_id"], r["item"]]
        for pr in r["prs"]:
            owner.setdefault((r["run_id"], pr), r)
    for r in runs:
        r["kept"] = []
    for r in runs:
        for line in r["lines"]:
            m = CLOSEOUT.search(line)
            (owner.get((r["run_id"], m.group(1)), r) if m else r)["kept"].append(line)
    for r in runs:
        r["lines"] = r.pop("kept")


def own_result(fields, prs, only_item):
    url = fields.get("pr_url")
    return fields if fields and (url in prs or (only_item and not (url and prs))) else {}


def record_id(name):
    """The id build-feature-scorecard.sh gives a record: the same record has the same id in every checkout."""
    return hashlib.sha256(("automate/" + name).encode()).hexdigest()[:12]


def stamp(value):
    m = re.match(r"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)", value) if isinstance(value, str) else None
    return time.mktime(time.strptime(m.group(1), "%Y-%m-%dT%H:%M:%S")) if m else None


class Transcripts:
    def __init__(self, projects, counts):
        self.projects, self.counts = projects, counts

    def _lines(self, path, needle):
        try:
            with open(path, "rb") as fh:
                data = fh.read()
        except OSError:
            self.counts["unreadable_transcripts"] += 1
            return
        if needle and needle not in data:
            return
        for line in data.split(b"\n"):
            if needle and needle not in line:
                continue
            yield line

    def questions(self, sid):
        """Headers of the questions the session asked the owner, or None without a transcript."""
        paths = self.projects.main_files(sid)
        if not paths:
            return None
        asked = {}
        for path in paths:
            before = self.counts["unreadable_transcripts"]
            for line in self._lines(path, b'"%s"' % ASK_TOOL.encode()):
                try:
                    content = json.loads(line)["message"]["content"]
                    for c in content:
                        if c.get("type") == "tool_use" and c.get("name") == ASK_TOOL:
                            asked[c["id"]] = [str(q.get("header")) for q in c["input"]["questions"]]
                except (ValueError, KeyError, TypeError, AttributeError):
                    continue
            if self.counts["unreadable_transcripts"] > before and len(paths) == 1:
                return None
        return [h for headers in asked.values() for h in headers]

    def plan_reviews(self, sid):
        """[(end, verdict or None, seconds or None)] of the session's plan reviewers, or None."""
        found = self.projects.transcripts(sid)
        if not found:
            return None
        out = []
        for t in found:
            if t["agent_type"] != "plan-reviewer":
                continue
            verdict, times = None, []
            for line in self._lines(t["path"], None):
                m = re.search(rb'"timestamp":"([^"]+)"', line)
                if m:
                    times.append(m.group(1).decode("ascii", "replace"))
                if b'"type":"assistant"' in line:
                    said = VERDICT.findall(line.decode("utf-8", "replace"))
                    verdict = said[-1] if said else verdict
            ends = [stamp(min(times)), stamp(max(times))] if times else [None, None]
            out.append((max(times) if times else "", verdict,
                        int(ends[1] - ends[0]) if None not in ends else None))
        return sorted(out, key=lambda r: r[0])


def owned_drains(run_file, item):
    """phase-timing.sh's record of the item's PR reviews. No logs are needed for these."""
    record = run_json([os.path.join(HERE, "phase-timing.sh"), "--run", run_file, "--item", item,
                       "--logs-dir", os.path.join(HERE, "no-logs")])
    found = (record.get("item") or {}).get("owned_drains")
    return [d.get("result") for d in found if isinstance(d, dict)] if isinstance(found, list) else []


def run_json(argv, timeout=10):
    try:
        done = subprocess.run(["bash"] + argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, timeout=timeout)
        value = json.loads(done.stdout.decode("utf-8", "replace") or "null")
    except (OSError, ValueError, subprocess.SubprocessError):
        return {}
    return value if isinstance(value, dict) else {}


# ---- the outcome of each step -------------------------------------------------

def outcomes(run, lines, plan, built, reviewed, drains, reviews):
    """{step: (outcome, repeats or None)} for one run."""
    text = "\n".join(lines)
    out = {}
    lp = [s for s, p in run["named"] if p == "launch-pad"]
    saved = "Z launch-pad saved" in text or plan.get("status") == "saved"
    started_build = "running the supervisor phase" in text or any(p == "supervisor" for _, p in run["named"])
    ran = "Z ran /autonomous" in text
    parks = re.findall(r"Z parked ([a-z_]+)", text)
    # `ran /autonomous — no PR: <reason>`: that try ended with nothing, unless a new one has started since.
    tries = [n for n, line in enumerate(lines) if "Z ran /autonomous" in line]
    gave_up = bool(tries) and " no PR: " in lines[tries[-1]] \
        and not any("running the supervisor phase" in line for line in lines[tries[-1]:])
    stopped = bool(parks) or gave_up
    ended = stopped or run["closed"]
    # A run file closed with no park line for this item does not say where the item stopped.
    after = "not_run" if stopped else "no_data" if ended else None

    if saved:
        out["planning"] = ("finished", max(0, len(lp) - 1))
    elif plan.get("status") == "aborted":
        out["planning"] = ("failed", max(0, len(lp) - 1))

    if reviews is not None:
        verdicts = [v for _, v, _ in reviews if v]
        if verdicts:
            out["plan_review"] = ("finished" if verdicts[-1] == "PASS" else "failed", len(reviews) - 1)
        elif not reviews:
            out["plan_review"] = ("not_run", None)

    status = built.get("status")
    if status in ("completed", "completed_with_escalation", "failed", "aborted"):
        lost = built.get("subtasks_failed")
        good = status.startswith("completed") and (lost is None or blocks.as_int(lost)[0] == 0)
        again = sum(1 for _, p in run["named"] if p == "supervisor") - 1
        out["build"] = ("finished" if good else "failed", max(0, again))
        truth = built.get("ground_truth")
        truth = truth.get("status") if isinstance(truth, dict) else None
        word = {"pass": "finished", "advisory_failures": "failed", "skipped": "skipped",
                "unverified": "skipped"}.get(truth)
        out["checks"] = (word or ("no_data" if good else "not_run"), None)
        decision, loops = built.get("heal_decision"), built.get("heal_iterations")
        if decision in ("PASS", "ESCALATED"):
            out["self_review"] = ("finished" if decision == "PASS" else "failed",
                                  int(loops) if re.match(r"^\d{1,3}$", str(loops)) else None)
        elif blocks.as_bool(built.get("heal_loop_ran"))[0] is False:
            out["self_review"] = ("switched_off" if good else "not_run", None)
        else:
            out["self_review"] = ("no_data", None)

    ends = [d for d in drains if d in ("READY", "ESCALATED")]
    if not ends and reviewed.get("decision") in ("READY", "ESCALATED"):
        ends = [reviewed["decision"]]
    if ends:
        out["pr_review"] = ("finished" if ends[-1] == "READY" else "failed", max(len(drains), 1) - 1)
    elif "superseded_by_merge" in drains:
        out["pr_review"] = ("skipped", None)

    if any(MERGED.search(line) for line in lines if " closeout https://" in line):
        out["merge"] = ("finished", None)
    elif parks and parks[-1] in ("awaiting_merge", "ready_for_release"):
        out["merge"] = ("waiting", None)

    if "planning" not in out and ended and not (started_build or built) and (gave_up or lp and not ran):
        out["planning"] = ("failed", max(0, len(lp) - 1))
    if "build" not in out and ended and not {"pr_review", "merge"} & set(out) and out.get(
            "planning", ("",))[0] != "failed" and (gave_up or started_build and not ran):
        out["build"] = ("failed", None)

    # What is left has no record of its own. A later step's record means it happened unrecorded.
    reached = max([STEPS.index(s) for s, (o, _) in out.items() if o in RECORDED] or [0])
    if (ran or started_build) and out.get("planning", ("",))[0] != "failed":
        reached = max(reached, STEPS.index("build"))
    if lp:
        reached = max(reached, STEPS.index("planning"))
    first = True
    for i, step in enumerate(STEPS[1:], 1):
        if step in out:
            continue
        if i <= reached:
            unfinished = i == reached and not ended
            out[step] = ("in_progress" if unfinished else "no_data", None)
            first = first and not unfinished
        else:
            out[step] = (after or ("in_progress" if first else "not_run"), None)
            first = False

    if lp or saved or plan:
        out["requirement"] = ("finished", None)
    elif reached or run["pr"]:
        out["requirement"] = ("no_data", None)
    else:
        out["requirement"] = ({"not_run": "failed", "no_data": "no_data", None: "in_progress"}[after], None)
    return out


# ---- questions, time and tokens ----------------------------------------------

def step_of_question(header, rules):
    """The step a question code belongs to: an exact code first, then the longest `*` match."""
    best = None
    for step in rules:
        for code in step["questions"]:
            if code == header:
                return step["id"]
            if code.endswith("*") and header.startswith(code[:-1]) and (best is None or len(code) > best[0]):
                best = (len(code), step["id"])
    return best[1] if best else None


def measured(item):
    """{step: (seconds or None, (context, output) or None)} from one item of PER_ITEM_TOKENS_JSON."""
    got = {}

    def add(step, seconds, tokens):
        was = got.get(step, (None, None))
        got[step] = (seconds if was[0] is None else was[0] + (seconds or 0),
                     tokens if was[1] is None else tuple(a + b for a, b in zip(was[1], tokens or (0, 0))))

    for phase in item.get("phases") or []:
        step = {"launch_pad": "planning", "build": "build", "phase_4_5": "self_review",
                "drain": "pr_review"}.get(phase.get("step"))
        if not step or phase.get("status") == "not_recorded":
            continue
        used = phase.get("tokens")
        tokens = (used["context"], used["output"]) if used else None
        if step == "planning" and used:   # plan reviewers run inside planning: give them their own step
            mine = [a for a in used["by_agent_type"] if a["agent_type"] == "plan-reviewer"]
            if mine:
                review = (sum(a["context"] for a in mine), sum(a["output"] for a in mine))
                add("plan_review", None, review)
                tokens = (tokens[0] - review[0], tokens[1] - review[1])
        add(step, phase.get("wall_seconds"), tokens)
    return got


def summary(values):
    values = [v for v in values if v is not None]
    if not values:
        return {"status": "unknown", "runs": 0, "median": None, "total": None}
    return {"status": "recorded", "runs": len(values), "median": int(statistics.median(values)),
            "total": sum(values)}


# ---- rules --------------------------------------------------------------------

def read_rules(path):
    """(document, steps) with every step present; an unusable rule becomes None."""
    try:
        doc = json.loads(sessions.read_text(path) or "")
        given = {s["id"]: s for s in doc["steps"] if isinstance(s, dict) and "id" in s}
    except (ValueError, KeyError, TypeError):
        note("rules unreadable")
        doc, given = {}, {}
    steps = []
    for sid in STEPS:
        s = given.get(sid, {})
        rule = s.get("rule")
        if rule is not None and not good_rule(rule):
            note("rule for %s is not usable" % sid)
            rule = None
        codes = s.get("questions")
        steps.append({"id": sid, "name": s.get("name"), "what_for": s.get("what_for"), "rule": rule,
                      "questions": [c for c in codes if isinstance(c, str)] if isinstance(codes, list) else []})
    least = doc.get("min_runs")
    return {"status": "ok" if given else "unreadable", "version": doc.get("version"),
            "limits_are": doc.get("limits_are"),
            "min_runs": least if type(least) is int and least > 0 else 10}, steps


def good_rule(rule):
    def words(value):
        return isinstance(value, list) and all(v in OUTCOMES for v in value)
    if not isinstance(rule, dict) or not words(rule.get("met")) or not words(rule.get("not_met")):
        return False
    share, only = rule.get("at_least"), rule.get("only_if", {})
    return type(share) in (int, float) and 0 <= share <= 1 and isinstance(only, dict) \
        and all(k in STEPS and words(v) for k, v in only.items())


def judge(step, run):
    """True (met), False (not met) or None (not judged) for one run."""
    rule = step["rule"]
    if rule is None:
        return None
    for other, wanted in rule.get("only_if", {}).items():
        if run["steps"][other]["outcome"] not in wanted:
            return None
    mine = run["steps"][step["id"]]
    if mine["outcome"] in rule["not_met"]:
        return False
    if mine["outcome"] not in rule["met"]:
        return None
    if rule.get("without_question"):
        if mine["asked_owner"]:
            return False
        if mine["asked_owner"] is None or run["unnamed_questions"]:
            return None   # what was asked is not known
    return True


# ---- report -------------------------------------------------------------------

def read_runs(folder, counts):
    """(runs, texts): every picked item of every run file, oldest first, and {run id: text}. An item picked in a
    parallel lane is that lane's run, never again its parent's. Also read by run_endings.py."""
    runs, texts, picked_in, empty = [], {}, {}, set()
    for name in sessions.Projects._list(folder):
        if not RUN_FILE.match(name):
            continue
        counts["run_files"] += 1
        path = os.path.join(folder, name)
        text = sessions.read_text(path)
        if text is None:
            counts["unreadable_run_files"] += 1
            continue
        run_id = name[:-3]
        texts[run_id] = text
        parent, lane = sessions.lane_of(run_id)
        items = list(dict.fromkeys(i.rstrip(";") for i in sessions.picked_items(text)))
        if lane:
            picked_in.setdefault(parent, [])   # the parent run picks nothing itself
        elif not items:
            empty.add(run_id)
        lines = segments(text)
        for item in items:
            if lane:
                picked_in.setdefault((parent, item), []).append(run_id)
            runs.append({"run_id": run_id, "item": item, "lane": lane, "path": path, "text": text,
                         "lines": lines.get(item, []), "only": len(items) == 1,
                         "closed": "\n## Status: done" in text or item != items[-1]})
    counts["run_files_without_dated_pick"] = sum(run_id not in picked_in for run_id in empty)
    runs = [r for r in runs if r["lane"] or (r["run_id"], r["item"]) not in picked_in]
    for r in runs:
        r["picked_at"] = r["lines"][0][2:22] if r["lines"] else None
    runs.sort(key=lambda r: (r["picked_at"] or "", r["run_id"]))
    return runs, texts


def collect(state, projects_dir, rules, measure, counts):
    folder = os.path.join(state, "automate")
    scripts = Transcripts(sessions.Projects(projects_dir), counts)
    runs, _ = read_runs(folder, counts)
    give_closeouts(runs)
    for r in runs:
        r["named"] = sessions.named_ids(r["text"], r["item"])
    counts["runs"] = len(runs)

    started = time.time()
    pool = ThreadPoolExecutor(WORKERS)
    for r in runs:
        has = any("drain" in line for line in r["lines"])
        r["drains"] = pool.submit(owned_drains, r["path"], r["item"]) if has else None

    def ledger(run_id):
        if time.time() - started > MEASURE_SECONDS:
            return None
        argv = [os.path.join(HERE, "read-token-ledger.sh"), "--per-item", os.path.join(folder, run_id + ".md"),
                "--root", os.path.dirname(state), "--json"]
        doc = run_json(argv + (["--projects-dir", projects_dir] if projects_dir else []))
        return {i.get("item"): measured(i) for i in doc.get("items") or [] if i.get("status") == "recorded"} \
            if doc.get("status") == "ok" else None

    newest = list(dict.fromkeys(r["run_id"] for r in reversed(runs)))[:measure]
    tokens = {rid: pool.submit(ledger, rid) for rid in newest} \
        if os.path.basename(state) == ".supervisor" else {}

    for r in runs:
        one_run(r, scripts, rules, folder, counts)
    counts["measured_run_files"] = sum(t.result() is not None for t in tokens.values())
    for r in runs:
        done = tokens[r["run_id"]].result() if r["run_id"] in tokens else None
        for step, (seconds, used) in ((done or {}).get(r["item"]) or {}).items():
            row = r["steps"][step]
            if seconds is not None:
                row["seconds"] = seconds
            row["tokens"] = {"context": used[0], "output": used[1]} if used else None
    pool.shutdown()
    return runs


def one_run(r, scripts, rules, folder, counts):
    base = os.path.join(folder, r["run_id"])
    text = "\n".join(r["lines"])
    prs = r["prs"]
    built = own_result(result_block(base + ".supervisor-result.md", "SUPERVISOR_RESULT", counts), prs, r["only"])
    reviewed = own_result(result_block(base + ".review-heal-result.md", "REVIEW_HEAL_RESULT", counts),
                          prs, r["only"])
    plan = result_block(base + ".launch-pad-result.md", "LAUNCH_PAD_RESULT", counts) if r["only"] else {}
    r["record_id"] = record_id(r["run_id"] + ".supervisor-result.md") if built else None
    r["pr"] = prs[-1] if prs else built.get("pr_url") or None

    asked, reviews = {}, None
    unnamed = 0
    for phase, sid in dict.fromkeys((p, s) for s, p in r["named"] if p in ("launch-pad", "supervisor")):
        counts["sessions"] += 1
        headers = scripts.questions(sid)
        if headers is None:
            counts["sessions_without_transcript"] += 1
            continue
        for step in rules:   # a session that can ask for this step and did not is a known 0
            codes = step["questions"]
            if any(c.startswith("LP-" if phase == "launch-pad" else "SUP-") for c in codes):
                asked.setdefault(step["id"], 0)
        for header in headers:
            step = step_of_question(header, rules) if CODE.match(header) else None
            if step is None:
                unnamed += phase == "launch-pad"
                step = "planning" if phase == "launch-pad" else "build"
            asked[step] = asked.get(step, 0) + 1
        if phase == "launch-pad":
            reviews = (reviews or []) + (scripts.plan_reviews(sid) or [])
    reviews = sorted(reviews, key=lambda v: v[0]) if reviews is not None else None
    drains = r["drains"].result() if r["drains"] else []
    found = outcomes(r, r["lines"], plan, built, reviewed, drains, reviews)
    took = [s for _, _, s in reviews or [] if s is not None]
    r["unnamed_questions"] = unnamed
    r["steps"] = {s: {"outcome": found[s][0], "repeats": found[s][1], "asked_owner": asked.get(s),
                      "seconds": sum(took) if s == "plan_review" and took else None, "tokens": None}
                  for s in STEPS}


def report(step, runs, rules):
    sid = step["id"]
    rows = [r["steps"][sid] for r in runs]
    verdicts = [judge(step, r) for r in runs]
    recorded = sum(row["outcome"] in RECORDED for row in rows)
    counts = {o: sum(row["outcome"] == o for row in rows) for o in OUTCOMES}
    if not recorded:   # no run left a record: a count of what they did is unknown, not 0
        counts.update({o: None for o in RECORDED})
    judged, met = sum(v is not None for v in verdicts), sum(v is True for v in verdicts)
    rule = step["rule"]
    if not recorded:
        answer = "no_data"
    elif rule is None:
        answer = "no_rule"
    elif judged < rules["min_runs"]:
        answer = "not_enough_runs"
    else:
        answer = "as_expected" if met >= rule["at_least"] * judged - 1e-9 else "not_as_expected"
    again = [row["repeats"] for row in rows if row["repeats"] is not None]
    asked = [row["asked_owner"] for row in rows if row["asked_owner"] is not None]
    used = [row["tokens"] for row in rows if row["tokens"]]
    listed = [{"run": i, "outcome": row["outcome"],
               "rule": {True: "met", False: "not_met", None: "not_judged"}[verdicts[i]],
               "repeats": row["repeats"], "asked_owner": row["asked_owner"], "seconds": row["seconds"],
               "tokens": row["tokens"]}
              for i, row in enumerate(rows) if row["outcome"] in RECORDED or verdicts[i] is not None]
    return {
        "id": sid, "name": step["name"], "what_for": step["what_for"], "answer": answer,
        "rule": {"expected": rule.get("expected"), "at_least": rule["at_least"], "min_runs": rules["min_runs"]}
        if rule else None,
        "judged": judged, "met": met if judged else None, "share": round(met / judged, 4) if judged else None,
        "recorded": recorded, "outcomes": counts,
        "repeats": {"status": "recorded" if again else "no_data", "runs_with_record": len(again),
                    "runs_repeated": sum(n > 0 for n in again) if again else None,
                    "total": sum(again) if again else None},
        "asked_owner": {"status": "recorded" if asked else "no_data", "runs_with_record": len(asked),
                        "runs_that_asked": sum(n > 0 for n in asked) if asked else None,
                        "total": sum(asked) if asked else None},
        "seconds": dict(summary([row["seconds"] for row in rows]), includes=INCLUDES.get(sid, [])),
        "tokens": {"context": summary([t["context"] for t in used]), "output": summary([t["output"] for t in used])},
        "runs": listed}


def main(argv):
    opts = {"state-dir": "./.supervisor", "projects-dir": None, "measure-runs": "40",
            "rules": os.path.join(HERE, "..", "docs", "run-steps.json")}
    rest = list(argv)
    while rest:
        flag = rest.pop(0)
        if flag[:2] == "--" and flag[2:] in opts and rest and not rest[0].startswith("--"):
            opts[flag[2:]] = rest.pop(0)
        elif flag != "--json":
            note("ignored argument %s" % flag)
    measure = int(opts["measure-runs"]) if re.match(r"^\d{1,6}$", opts["measure-runs"]) else 40
    counts = dict.fromkeys(("run_files", "run_files_without_dated_pick", "unreadable_run_files", "unreadable_result_files", "runs", "sessions",
                            "sessions_without_transcript", "unreadable_transcripts", "measured_run_files"), 0)
    rules, steps = read_rules(opts["rules"])
    runs = collect(os.path.abspath(opts["state-dir"]), opts["projects-dir"], steps, measure, counts)
    picked = [r["picked_at"] for r in runs if r["picked_at"]]
    counts.update(first_picked=picked[0] if picked else None, last_picked=picked[-1] if picked else None)
    print(json.dumps({
        "schema_version": 1, "status": "ok", "error": None, "rules": rules, "coverage": counts,
        "runs": [{k: r[k] for k in ("run_id", "item", "lane", "pr", "picked_at", "record_id")} for r in runs],
        "steps": [report(s, runs, rules) for s in steps]}, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
