#!/usr/bin/env python3
"""validate-code-review-result.py — deterministic validator for CODE_REVIEW_RESULT
v2 / v3.

Replaces the `type: prompt` (haiku, 30s timeout) SubagentStop hook on the
`loomwright:code-reviewer` matcher with a zero-token `type: command` script.

WHY (probed 2026-09-27): current runtimes deliver the reviewer's report — the
CODE_REVIEW_RESULT block included — as the `input.message` of the LAST
`SubagentHandback` tool call in `agent_transcript_path`; the payload's
`last_assistant_message` is only a prose recap that NAMES the block. The prompt
model judges `$ARGUMENTS` (the payload), so it never saw a block it could
check: on one live firing it blocked a valid reviewer ("CODE_REVIEW_RESULT
block missing … YAML … is not valid JSON") and the reviewer re-emitted the
block as JSON to get past it; on two others it let the same shape through
unchecked. Either way no rule below was ever evaluated. This script resolves
the block through `load_block` → `resolve_payload_text` (handback-aware) and
checks every rule in code.

RULE SOURCE: transcribed from the prompt string this script replaced (see
git history of `loomwright/hooks/hooks.json`, SubagentStop matcher
`loomwright:code-reviewer`). Rule letters are the prompt's own; where the
prompt gave a verbatim reason string, it is reused verbatim.

  schema_version ∈ {2, 3}; 1 → 'schema_version 1 is no longer supported;
  upgrade to v3'.
  COMMON: (A) decision ∈ {PASS, FAIL, NEEDS_HUMAN}; (B) summary present.
  v2: (a) issue shape — severity/file/description/category, category ∈
      {new, pre_existing, nit}; (b) FAIL ⇒ ≥1 new BLOCKING/HIGH issue;
      (c) FAIL/NEEDS_HUMAN ⇒ issues non-empty.
  v3: (a) review_mode ∈ {diff_review, consistency_audit}; (b) audit_focus an
      array, non-empty iff consistency_audit, closed element set;
      (c) trigger_paths_detected an array; (d) CROSS-FIELD: non-empty
      trigger_paths_detected ⇒ consistency_audit; (e) files_checked a
      non-empty array of strings; (f) scope_expanded an array;
      (g) consistency_audit ⇒ consistency_checks with all 5 sub-keys ∈
      {pass, fail, not_applicable} + non-empty consistency_summary;
      (h) issue shape + closed key set; (i) drift ⇒ drift_kind in closed set;
      (j) DRIFT SEVERITY CAPS — count/version_secondary ≤ MEDIUM,
      hooks_parity/wording ≤ LOW; (k) FAIL ⇒ ≥1 new/drift BLOCKING/HIGH issue
      (the caps in (j) mean capped drift can never satisfy it);
      (l) FAIL/NEEDS_HUMAN ⇒ issues non-empty; (m) OPTIONAL
      house_rule_verdicts (#431) — absent is valid (an old emitter, or no
      house rule applied); present ⇒ an array of mappings with exactly the
      keys id/verdict/reason, non-empty id and reason, verdict ∈ VERDICTS,
      one entry per id. Shape only: no verdict value is ever read against
      `decision` — the field is advisory and cannot make a block pass or fail
      on what it SAYS, only on whether it is well-formed; (n) OPTIONAL
      cannot_determine (#433) — absent is valid; present ⇒ an array of
      mappings with exactly the keys item/reason, non-empty item, and a
      non-empty reason that is more than a bare runtime label
      (BARE_RUNTIME_REASONS). The reviewer's admission rule says the reason
      names what would have to run to decide the item; this rule can reject
      only the empty and the label-only reason, not judge a real one;
      (o) OPTIONAL per-issue needs_human (heal-escalation/01) — absent is
      valid; present ⇒ a boolean, and `true` only under decision=NEEDS_HUMAN.
      A NEEDS_HUMAN block with NO marked issue stays valid (an older emitter):
      Phase 4.5 reads it as "every issue needs a human", today's behaviour;
      (p) REQUIRED changed-contract record (the reviewer's step 4b; the field's
      contract is docs/result-schemas/code-review-result.md) — the bare scalar
      none, or a non-empty array with one mapping per changed contract carrying
      exactly the five entry keys, an integer consumer count >= 0 and closed
      search / verdict sets. Absent blocks; null, empty and any other scalar
      block with a different reason. CROSS-FIELD: an ok verdict with a zero
      consumer count blocks (zero hits are never ok), and a broken entry with
      an empty issues array blocks (a broken consumer is a finding). No verdict
      is ever read against `decision`. v2 blocks carry no such field;
      (q) CROSS-FIELD environment-blocked review — an issue whose `file` is the
      `environment` sentinel, in any letter case (the review could not run: an
      unreadable diff, a git/bash failure) is allowed only under decision=NEEDS_HUMAN, with or
      without a needs_human key. A review the environment stopped is not a
      review, so it is never a PASS and never a FAIL a fix worker could act on.

(B) is enforced as present AND non-empty — an empty summary carries nothing a
caller can act on, and every sibling validator reads "present" that way.

INVARIANT: ALWAYS exits 0. Decision on stdout only — `{}` to allow,
`{"decision": "block", "reason": …}` to block (result_block_parser.emit),
never the `{"ok": …}` prompt-hook shape — including when the shared module
below cannot be imported (see the guard).

`--main-session` MODE (the `Stop` hook, v15.108.1): the same rules for a
code-reviewer running as the MAIN agent of its own session
(`claude --agent loomwright:code-reviewer`), where no SubagentStop fires. The
`Stop` event fires at EVERY main-thread turn end of EVERY session, so this mode
first decides whose turn is ending from the payload's TOP-LEVEL `agent_type`
alone and allows (`{}`) anything that is not the reviewer. Probed 2026-09-27 on
Claude Code v2.1.283 (fixture: scripts/fixtures/stop-payload-shape-probe.json):
a plain main thread's Stop payload carries NO top-level `agent_type`; an
`--agent loomwright:code-reviewer` session carries
`agent_type: "loomwright:loomwright:code-reviewer"`; and a main thread with a
reviewer running in the background carries that same string only INSIDE
`background_tasks[]`. The retired `type: prompt` Stop hook read the whole
payload and judged that background child, blocking every main-thread turn end
while the reviewer ran. `background_tasks` is never read here.
"""

import io
import json
import os
import re
import sys

sys.dont_write_bytecode = True  # no __pycache__ in the plugin root: config-integrity.sh hashes it
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

try:
    from result_block_parser import (  # noqa: E402
        as_bool,
        as_int,
        as_text,
        emit,
        is_empty_scalar,
        load_block,
        present,
        run_validator,
    )
except BaseException as _import_exc:  # noqa: BLE001 — LAST LINE OF DEFENCE
    # R3, IMPORT-TIME edition. run_validator() cannot guard its own import: an
    # absent or syntactically broken result_block_parser.py exits 1 with a
    # traceback and NOTHING on stdout, which `|| true` then MASKS — a silently
    # dead validator. Fail SAFE, byte-identically to emit(True). Full rationale:
    # validate-worker-result.py's copy of this guard.
    import json as _json

    try:
        sys.stderr.write(
            "validate-code-review-result: result_block_parser unavailable, failing "
            "safe (pass, `{}`): %s: %s\n" % (type(_import_exc).__name__, _import_exc)
        )
    except BaseException:
        pass
    try:
        sys.stdout.write(_json.dumps({}) + "\n")  # pass: no decision
        sys.stdout.flush()
    except BaseException:
        pass
    os._exit(0)

BLOCK = "CODE_REVIEW_RESULT"

VALID_DECISION = ("PASS", "FAIL", "NEEDS_HUMAN")
ISSUES_REQUIRED_DECISIONS = ("FAIL", "NEEDS_HUMAN")
SEVERITIES = ("BLOCKING", "HIGH", "MEDIUM", "LOW")
BLOCKING_SEVERITIES = ("BLOCKING", "HIGH")
V2_CATEGORIES = ("new", "pre_existing", "nit")
V3_CATEGORIES = ("new", "pre_existing", "nit", "drift")
REVIEW_MODES = ("diff_review", "consistency_audit")
AUDIT_FOCUS = ("mirrored_prompt", "metadata", "counts", "docs", "hooks", "plan_prompt")
CONSISTENCY_KEYS = (
    "mirrored_prompts", "version_strings", "counts", "workflow_alignment", "hooks_parity",
)
CONSISTENCY_VALUES = ("pass", "fail", "not_applicable")
ISSUE_KEYS = (
    "severity", "category", "drift_kind", "file", "line", "description", "suggestion",
    "needs_human",
)
ISSUE_REQUIRED = ("severity", "file", "description", "category")
DRIFT_KINDS = (
    "version_authoritative", "version_secondary", "mirrored_prompt", "count",
    "workflow", "hooks_parity", "wording",
)
# (m) — the per-house-rule verdict record (#431/#432). Advisory: shape-checked only.
HOUSE_RULE_VERDICTS = ("followed", "violated", "conflicts_with_requirement", "not_applicable")
HOUSE_RULE_VERDICT_KEYS = ("id", "verdict", "reason")
# (n) — what the reviewer could not decide by reading the code, and why (#433).
CANNOT_DETERMINE_KEYS = ("item", "reason")
# A reason that only restates the label names nothing that would have to run —
# the exact shape #433 observed ("runtime-only", no reason). Compared after
# lowercasing, mapping -/_ to spaces and dropping other punctuation.
BARE_RUNTIME_REASONS = (
    "runtime", "runtime only", "runtime behavior", "runtime behaviour", "needs runtime",
    "requires runtime", "cannot determine", "unknown", "unverified",
)
# (p) — the changed-contract consumers record. REQUIRED on v3: the scalar none,
# or one entry per contract the diff changes.
CONTRACT_IMPACT_KEYS = ("contract", "consumers_found", "search", "verdict", "reason")
CONTRACT_IMPACT_SEARCHES = ("lsp", "grep", "repo_map")
CONTRACT_IMPACT_VERDICTS = ("ok", "broken", "unverified")
# (j) — the highest severity each capped drift_kind may carry.
DRIFT_CAPS = {
    "count": "MEDIUM",
    "version_secondary": "MEDIUM",
    "hooks_parity": "LOW",
    "wording": "LOW",
}

MISSING_BLOCK = (
    "missing CODE_REVIEW_RESULT block — the Code Reviewer must emit one; its "
    "decision gates the review (agents/code-reviewer.md §\"Outputs\", "
    "docs/RESULT_SCHEMAS.md#code_review_result)"
)


def _rank(severity):
    """Lower rank = more severe; unknown severities sort last."""
    return SEVERITIES.index(severity) if severity in SEVERITIES else len(SEVERITIES)


def _array(fields, key, rule):
    """Return fields[key] when it is present and a list; block otherwise."""
    if not present(fields, key):
        emit(False, "CODE_REVIEW_RESULT is missing the %s field; it must be an array (%s)"
             % (key, rule))
    val = fields.get(key)
    if not isinstance(val, list):
        emit(False, "%s must be an array; got %r (%s)" % (key, as_text(val), rule))
    return val


def _issues(fields, rule):
    raw = fields.get("issues")
    if present(fields, "issues") and raw is not None and not isinstance(raw, list):
        emit(False, "issues must be an array; got %r (%s)" % (as_text(raw), rule))
    issues = raw if isinstance(raw, list) else []
    return [i for i in issues if i is not None]


def _check_issue_shape(issues, categories, rule):
    """Every issue: a mapping carrying non-empty severity/file/description/category
    with severity and category in their enums. Returns the (severity, category)
    pairs, stripped."""
    out = []
    for index, issue in enumerate(issues):
        if not isinstance(issue, dict):
            emit(False, "issue[%d] is not a mapping; each issue needs %s (%s)"
                 % (index, "/".join(ISSUE_REQUIRED), rule))
        for key in ISSUE_REQUIRED:
            if key not in issue or is_empty_scalar(issue.get(key)):
                emit(False, "issue[%d] is missing a non-empty %s field (%s)"
                     % (index, key, rule))
        severity = as_text(issue.get("severity")).strip()
        if severity not in SEVERITIES:
            emit(False, "issue[%d] severity must be one of %s; got %r (%s)"
                 % (index, ", ".join(SEVERITIES), severity, rule))
        category = as_text(issue.get("category")).strip()
        if category not in categories:
            emit(False, "issue[%d] category must be one of %s; got %r (%s)"
                 % (index, ", ".join(categories), category, rule))
        out.append((severity, category))
    return out


def _check_v2(fields, decision):
    issues = _issues(fields, "v2 rule a")
    pairs = _check_issue_shape(issues, V2_CATEGORIES, "v2 rule a")
    if decision in ISSUES_REQUIRED_DECISIONS and not issues:
        emit(False, "decision=%s requires a non-empty issues array (v2 rule c)" % decision)
    if decision == "FAIL" and not any(
            cat == "new" and sev in BLOCKING_SEVERITIES for sev, cat in pairs):
        emit(False, "decision=FAIL requires at least one issue with category='new' and "
                    "severity BLOCKING or HIGH (v2 rule b)")


def _check_v3(fields, decision):
    # (a) review_mode
    if not present(fields, "review_mode"):
        emit(False, "CODE_REVIEW_RESULT is missing the review_mode field (v3 rule a)")
    mode = as_text(fields.get("review_mode")).strip()
    if mode not in REVIEW_MODES:
        emit(False, "review_mode must be one of %s; got %r (v3 rule a)"
             % (", ".join(REVIEW_MODES), mode))
    audit = mode == "consistency_audit"

    # (b) audit_focus — array, non-empty iff consistency_audit, closed set
    focus = _array(fields, "audit_focus", "v3 rule b")
    if audit and not focus:
        emit(False, "audit_focus must be non-empty when review_mode=consistency_audit "
                    "(v3 rule b)")
    if not audit and focus:
        emit(False, "audit_focus must be empty when review_mode=%s (v3 rule b)" % mode)
    for index, tag in enumerate(focus):
        if as_text(tag).strip() not in AUDIT_FOCUS:
            emit(False, "audit_focus[%d] must be one of %s; got %r (v3 rule b)"
                 % (index, ", ".join(AUDIT_FOCUS), as_text(tag)))

    # (c) + (d) trigger_paths_detected and the cross-field invariant
    triggers = _array(fields, "trigger_paths_detected", "v3 rule c")
    if triggers and not audit:
        emit(False, "non-empty trigger_paths_detected requires "
                    "review_mode=consistency_audit")

    # (e) files_checked — non-empty array of strings
    files = fields.get("files_checked")
    if (not isinstance(files, list) or not files
            or any(not isinstance(f, str) or not f.strip() for f in files)):
        emit(False, "files_checked must be a non-empty array")

    # (f) scope_expanded
    _array(fields, "scope_expanded", "v3 rule f")

    # (g) consistency_audit ⇒ consistency_checks + consistency_summary
    if audit:
        checks = fields.get("consistency_checks")
        if not isinstance(checks, dict):
            emit(False, "review_mode=consistency_audit requires a consistency_checks "
                        "object (v3 rule g)")
        for key in CONSISTENCY_KEYS:
            if key not in checks:
                emit(False, "consistency_checks is missing the %s sub-key (v3 rule g)" % key)
            val = as_text(checks.get(key)).strip()
            if val not in CONSISTENCY_VALUES:
                emit(False, "consistency_checks.%s must be one of %s; got %r (v3 rule g)"
                     % (key, ", ".join(CONSISTENCY_VALUES), val))
        if (not present(fields, "consistency_summary")
                or is_empty_scalar(fields.get("consistency_summary"))):
            emit(False, "review_mode=consistency_audit requires a non-empty "
                        "consistency_summary (v3 rule g)")

    # (h) issue shape + closed key set
    issues = _issues(fields, "v3 rule h")
    pairs = _check_issue_shape(issues, V3_CATEGORIES, "v3 rule h")
    for index, issue in enumerate(issues):
        for key in issue:
            if key not in ISSUE_KEYS:
                emit(False, "issue[%d] contains disallowed key %s; only schema fields "
                            "are accepted" % (index, key))

    # (i) drift ⇒ drift_kind, and (j) its severity cap
    for index, (issue, (severity, category)) in enumerate(zip(issues, pairs)):
        if category != "drift":
            continue
        kind = as_text(issue.get("drift_kind")).strip()
        if kind not in DRIFT_KINDS:
            emit(False, "issue[%d] has category=drift and needs drift_kind in %s; got %r "
                        "(v3 rule i)" % (index, ", ".join(DRIFT_KINDS), kind))
        cap = DRIFT_CAPS.get(kind)
        if cap and _rank(severity) < _rank(cap):
            emit(False, "issue[%d] drift_kind=%s is capped at severity %s; got %s "
                        "(v3 rule j)" % (index, kind, cap, severity))

    # (l) FAIL / NEEDS_HUMAN ⇒ non-empty issues
    if decision in ISSUES_REQUIRED_DECISIONS and not issues:
        emit(False, "decision=%s requires a non-empty issues array (v3 rule l)" % decision)

    # (k) FAIL ⇒ ≥1 new/drift BLOCKING|HIGH (capped drift was rejected in (j))
    if decision == "FAIL" and not any(
            cat in ("new", "drift") and sev in BLOCKING_SEVERITIES for sev, cat in pairs):
        emit(False, "decision=FAIL requires at least one issue with category new or drift "
                    "and severity BLOCKING or HIGH (v3 rule k)")

    _check_needs_human(issues, decision)
    _check_environment_blocked(issues, decision)
    _check_house_rule_verdicts(fields)
    _check_cannot_determine(fields)
    _check_contract_impact(fields)


def _check_needs_human(issues, decision):
    """(o) OPTIONAL per-issue needs_human. Absent ⇒ allowed. Present ⇒ a boolean;
    `true` only under decision=NEEDS_HUMAN. Never REQUIRED: an unmarked
    NEEDS_HUMAN block is the legacy shape and Phase 4.5 reads it as all-human."""
    for index, issue in enumerate(issues):
        if "needs_human" not in issue:
            continue
        raw = issue.get("needs_human")
        val, bad = as_bool(raw)
        if bad is not None:
            emit(False, "issue[%d] needs_human must be true or false; got %r (v3 rule o)"
                 % (index, as_text(raw)))
        if val and decision != "NEEDS_HUMAN":
            emit(False, "issue[%d] has needs_human: true but decision=%s; only a "
                        "NEEDS_HUMAN review marks the issue a human must rule on "
                        "(v3 rule o)" % (index, decision))


def _check_environment_blocked(issues, decision):
    """(q) An issue with the `file: environment` sentinel means the review could
    not run; only decision=NEEDS_HUMAN may carry it, so a review that could not
    read the diff never reads as a clean PASS."""
    if decision == "NEEDS_HUMAN":
        return
    for index, issue in enumerate(issues):
        if as_text(issue.get("file")).strip().lower() == "environment":
            emit(False, "issue[%d] has file: environment (the environment stopped the "
                        "review, e.g. the diff could not be read) but decision=%s; a "
                        "review that did not run is not reviewed, return NEEDS_HUMAN "
                        "(v3 rule q)" % (index, decision))


def _bare_reason(text):
    words = re.sub(r"[^a-z0-9 ]", "", re.sub(r"[-_]", " ", text.lower())).split()
    return " ".join(words) in BARE_RUNTIME_REASONS


def _check_cannot_determine(fields):
    """(n) OPTIONAL cannot_determine. Absent or [] ⇒ allowed. Present ⇒ each entry
    names the item and WHY a static read cannot settle it. Never compared with
    `decision`: an entry is not a finding."""
    if not present(fields, "cannot_determine"):
        return
    raw = fields.get("cannot_determine")
    if not isinstance(raw, list):
        emit(False, "cannot_determine must be an array when present; got %r (v3 rule n)"
             % as_text(raw))
    for index, entry in enumerate(raw):
        if not isinstance(entry, dict):
            emit(False, "cannot_determine[%d] is not a mapping; each entry needs %s "
                        "(v3 rule n)" % (index, "/".join(CANNOT_DETERMINE_KEYS)))
        for key in entry:
            if key not in CANNOT_DETERMINE_KEYS:
                emit(False, "cannot_determine[%d] contains disallowed key %s; only %s "
                            "are accepted (v3 rule n)"
                     % (index, key, "/".join(CANNOT_DETERMINE_KEYS)))
        for key in CANNOT_DETERMINE_KEYS:
            if key not in entry or is_empty_scalar(entry.get(key)):
                emit(False, "cannot_determine[%d] is missing a non-empty %s field; name "
                            "what would have to run to decide it (v3 rule n)" % (index, key))
        if _bare_reason(as_text(entry.get("reason"))):
            emit(False, "cannot_determine[%d] reason %r only restates the label; name what "
                        "would have to run to decide it (v3 rule n)"
                 % (index, as_text(entry.get("reason")).strip()))


def _check_contract_impact(fields):
    """(p) REQUIRED contract_impact. `none` ⇒ the diff changes no contract. Else a
    non-empty array, one well-formed entry per changed contract. Two cross-field
    rules: an `ok` verdict needs at least one consumer found, and a `broken`
    entry needs a listed issue. Never compared with `decision`."""
    if not present(fields, "contract_impact"):
        emit(False, "CODE_REVIEW_RESULT is missing the contract_impact field; write none "
                    "when the diff changes no contract (v3 rule p)")
    # The parser returns the STRING for a bare none and None for null / empty, so
    # the raw value is compared first: is_empty_scalar is true for both.
    raw = fields.get("contract_impact")
    if raw != "none" and not (isinstance(raw, list) and raw):
        emit(False, "contract_impact must be none or a non-empty array; got %r (v3 rule p)"
             % as_text(raw))
    if raw == "none":
        return
    broken = []
    for index, item in enumerate(raw):
        if not isinstance(item, dict):
            emit(False, "contract_impact[%d] is not a mapping; each entry needs %s "
                        "(v3 rule p)" % (index, "/".join(CONTRACT_IMPACT_KEYS)))
        for key in item:
            if key not in CONTRACT_IMPACT_KEYS:
                emit(False, "contract_impact[%d] contains disallowed key %s; only %s "
                            "are accepted (v3 rule p)"
                     % (index, key, "/".join(CONTRACT_IMPACT_KEYS)))
        for key in CONTRACT_IMPACT_KEYS:
            if key not in item or is_empty_scalar(item.get(key)):
                emit(False, "contract_impact[%d] is missing a non-empty %s field "
                            "(v3 rule p)" % (index, key))
        found, _bad = as_int(item.get("consumers_found"))
        if found is None or found < 0:
            emit(False, "contract_impact[%d] consumers_found must be an integer >= 0; "
                        "got %r (v3 rule p)" % (index, as_text(item.get("consumers_found"))))
        search = as_text(item.get("search")).strip()
        if search not in CONTRACT_IMPACT_SEARCHES:
            emit(False, "contract_impact[%d] search must be one of %s; got %r (v3 rule p)"
                 % (index, ", ".join(CONTRACT_IMPACT_SEARCHES), search))
        verdict = as_text(item.get("verdict")).strip()
        if verdict not in CONTRACT_IMPACT_VERDICTS:
            emit(False, "contract_impact[%d] verdict must be one of %s; got %r (v3 rule p)"
                 % (index, ", ".join(CONTRACT_IMPACT_VERDICTS), verdict))
        if verdict == "ok" and found == 0:
            emit(False, "contract_impact[%d] has verdict ok with consumers_found 0; zero "
                        "hits are not evidence of zero consumers, record it unverified "
                        "with the reason (v3 rule p)" % index)
        if verdict == "broken":
            broken.append(index)
    issues = _issues(fields, "v3 rule p")
    if broken and not issues:
        emit(False, "contract_impact[%d] has verdict broken but the issues array is empty; "
                    "a broken consumer is a finding, list it (v3 rule p)" % broken[0])


def _check_house_rule_verdicts(fields):
    """(m) OPTIONAL house_rule_verdicts. Absent ⇒ allowed (pre-#431 emitters and
    reviews with no applicable house rule). Present ⇒ well-formed. Never compared
    with `decision`: a `violated` verdict on a PASS block is legal by design."""
    if not present(fields, "house_rule_verdicts"):
        return
    raw = fields.get("house_rule_verdicts")
    if not isinstance(raw, list):
        emit(False, "house_rule_verdicts must be an array when present; got %r (v3 rule m)"
             % as_text(raw))
    seen = set()
    for index, entry in enumerate(raw):
        if not isinstance(entry, dict):
            emit(False, "house_rule_verdicts[%d] is not a mapping; each entry needs %s "
                        "(v3 rule m)" % (index, "/".join(HOUSE_RULE_VERDICT_KEYS)))
        for key in entry:
            if key not in HOUSE_RULE_VERDICT_KEYS:
                emit(False, "house_rule_verdicts[%d] contains disallowed key %s; only %s "
                            "are accepted (v3 rule m)"
                     % (index, key, "/".join(HOUSE_RULE_VERDICT_KEYS)))
        for key in HOUSE_RULE_VERDICT_KEYS:
            if key not in entry or is_empty_scalar(entry.get(key)):
                emit(False, "house_rule_verdicts[%d] is missing a non-empty %s field "
                            "(v3 rule m)" % (index, key))
        verdict = as_text(entry.get("verdict")).strip()
        if verdict not in HOUSE_RULE_VERDICTS:
            emit(False, "house_rule_verdicts[%d] verdict must be one of %s; got %r (v3 rule m)"
                 % (index, ", ".join(HOUSE_RULE_VERDICTS), verdict))
        rule_id = as_text(entry.get("id")).strip()
        if rule_id in seen:
            emit(False, "house_rule_verdicts[%d] repeats id %s; give each applicable rule "
                        "exactly one verdict (v3 rule m)" % (index, rule_id))
        seen.add(rule_id)


MAIN_SESSION_FLAG = "--main-session"
# The frontmatter name is `loomwright:code-reviewer`; the runtime reports the
# plugin-doubled `loomwright:loomwright:code-reviewer` (both probed).
REVIEWER_AGENT_TYPE = re.compile(r"^(?:loomwright:){1,2}code-reviewer$")


def _main_session_stream(argv):
    """`--main-session` gate: return a replay stream of stdin when the session
    whose turn is ending IS the code-reviewer, else allow (`{}`) and exit.
    Identity is the payload's top-level `agent_type` ONLY — never
    `background_tasks[]`, never message content."""
    raw = sys.stdin.read()
    try:
        payload = json.loads(raw)
    except ValueError:
        emit(True)
    agent_type = payload.get("agent_type") if isinstance(payload, dict) else None
    if not (isinstance(agent_type, str) and REVIEWER_AGENT_TYPE.match(agent_type)):
        emit(True)
    return io.StringIO(raw), [a for a in argv if a != MAIN_SESSION_FLAG]


def main():
    argv, stream = sys.argv[1:], None
    if MAIN_SESSION_FLAG in argv:
        stream, argv = _main_session_stream(argv)
    _name, fields, _text, _payload = load_block(BLOCK, MISSING_BLOCK, argv=argv, stream=stream)

    # ── schema_version ∈ {2, 3} ──────────────────────────────────────────────
    if not present(fields, "schema_version"):
        emit(False, "CODE_REVIEW_RESULT is missing the schema_version field")
    schema_version, bad_sv = as_int(fields.get("schema_version"))
    if schema_version == 1:
        emit(False, "schema_version 1 is no longer supported; upgrade to v3")
    if schema_version not in (2, 3):
        emit(False, "CODE_REVIEW_RESULT schema_version must be 2 or 3; got %s"
             % (bad_sv if schema_version is None else schema_version))

    # ── (A) decision enum ────────────────────────────────────────────────────
    if not present(fields, "decision"):
        emit(False, "CODE_REVIEW_RESULT is missing the decision field (rule A)")
    decision = as_text(fields.get("decision")).strip()
    if decision not in VALID_DECISION:
        emit(False, "decision must be one of PASS, FAIL, or NEEDS_HUMAN; got %r (rule A)"
             % decision)

    # ── (B) summary present ──────────────────────────────────────────────────
    if not present(fields, "summary"):
        emit(False, "CODE_REVIEW_RESULT is missing the summary field (rule B)")
    if is_empty_scalar(fields.get("summary")):
        emit(False, "CODE_REVIEW_RESULT summary is present but empty or null (rule B)")

    if schema_version == 2:
        _check_v2(fields, decision)
    else:
        _check_v3(fields, decision)

    emit(True)


if __name__ == "__main__":
    run_validator(main)
