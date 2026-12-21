#!/usr/bin/env bash
# test-send-telemetry-core.sh — direct deterministic unit tests for send-telemetry-core.sh
#
# Review-remediation item 02 (P0, tests-only). The core's privacy/consent/dedup logic is
# the one component whose regression could leak user data to a public GitHub issue;
# test-telemetry.sh covers the wrapper-level fixture matrix, but this harness unit-tests
# the core directly: the stage-1 Python privacy scan (every PRIVACY_PATTERNS label, plus
# each GitHub token prefix), its parity with the wrapper's stderr redactor, redaction
# markers, the v11.2.0 privacy-before-consent ordering guarantee, the consent
# matrix (incl. malformed-JSON fail-closed + nullable/missing-key discipline), the
# interest filter, and dedup determinism.
#
# GUARANTEES / DESIGN
#   - No network, no gh: every core invocation runs with a PATH-prepended `gh` shim that
#     fails loudly (exit 97) and appends to a marker file; the harness asserts the marker
#     never appears AND that live-path invocations always short-circuit (exit 2/3/4/5)
#     before the gh step. Would-send paths use --dry-run + WOULD_EXIT assertions only.
#   - Sandbox isolation: the core resolves .supervisor/logs/ from $PWD
#     (send-telemetry-core.sh:65-67
#     [pins: `LOG_DIR="${PWD}/.supervisor/logs"`]), so every invocation
#     runs with CWD inside a mktemp sandbox. The real repo .supervisor/ is snapshotted
#     before and asserted byte-identical after. Consent + target-repo now resolve
#     via resolve-egress-config.sh (USER-SCOPE, v15.87.0) — see the SB_HOME/SB_EGRESS
#     fixture setup below, not a repo-relative read.
#   - Fixtures are generated at runtime (python3, into the sandbox) following the
#     test-telemetry.sh transcript-fallback precedent — deliberately NOT committed into
#     telemetry-fixtures/*.json, whose flat glob is auto-discovered by test-telemetry.sh's
#     consent-state matrix (committed files there would add SKIP noise to that harness).
#   - Group 7 (redaction) needs the production PRIVACY_PATTERNS / scan_for_secret() /
#     redact_home_paths(): a payload containing a secret always exits 2 in stage 1 and
#     never prints its body, so the harness extracts the STAGE1_PY heredoc verbatim from
#     the core and exec()s it with a clean payload, then calls the REAL functions from the
#     resulting namespace. This tests production code, not a copy. (Secrets hard-block;
#     only the two home-path labels are redacted rather than blocked.)
#   - bash-3.2-safe: no mapfile, no associative arrays, no `;&` fallthrough; small
#     fixtures only (no pattern-substitution on large strings); no `stat`-based probes,
#     timestamps come from python3 datetime (portable across BSD/GNU).
#
# KNOWN ACCEPTED TRADE-OFF (do not "fix"):
#   The email regex ([a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}) over-matches
#   non-PII strings such as scoped decorators or user@host.domain identifiers in code.
#   That over-match is fail-closed (blocks a send that might have been fine) and is an
#   accepted trade-off per docs/TELEMETRY.md — this harness pins the label, not the
#   regex's precision.
#
# EXIT: 0 on full pass, 1 on any failed assertion.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CORE="$SCRIPT_DIR/send-telemetry-core.sh"

if [ ! -f "$CORE" ]; then
  echo "FATAL  core script not found: $CORE" >&2
  exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
  # The core itself hard-requires python3; without it there is nothing meaningful
  # to test and the sibling test-telemetry.sh would already be failing loudly.
  echo "FATAL  python3 not available — cannot test send-telemetry-core.sh" >&2
  exit 1
fi

# The env override for the target repo must not leak into the consent-matrix
# assertions (allow_no_repo must be exit 4, not env-resolved).
unset LOOMWRIGHT_TELEMETRY_REPO 2>/dev/null || true
# The drain's head-ref hint feeds the thread key (#508); an ambient value from
# the operator's own drain session must not leak into these assertions.
unset LOOMWRIGHT_PR_HEAD_REF 2>/dev/null || true

# ---- Sandbox -----------------------------------------------------------------
SANDBOX="$(mktemp -d 2>/dev/null)" || { echo "FATAL  mktemp failed" >&2; exit 1; }
cleanup() { rm -rf "$SANDBOX" 2>/dev/null || true; }
trap cleanup EXIT INT TERM

FIXDIR="$SANDBOX/fixtures"
SHIM_DIR="$SANDBOX/bin"
GH_MARKER="$SANDBOX/gh-invoked.marker"
SB_CONSENT="$SANDBOX/.supervisor/telemetry-consent.json"
SB_SENT_LOG="$SANDBOX/.supervisor/logs/telemetry-sent.log"
mkdir -p "$FIXDIR" "$SHIM_DIR"

# ---- v15.87.0 (red-team-hardening item 02): consent now resolves through the
# USER-SCOPE ~/.claude/loomwright/egress.json, keyed by repo slug — a
# repo-relative .supervisor/telemetry-consent.json can only ever REQUEST.
# The sandbox needs to be a git repo (so resolve-egress-config.sh can derive a
# stable slug) with its own isolated $HOME fixture (so this harness never
# reads/writes the real operator's egress.json — see test-session-probe.sh for
# the same $HOME-fixture isolation pattern this repo already established).
SB_SLUG="sandbox-owner/sandbox-repo"
SB_HOME="$SANDBOX/home"
SB_EGRESS="$SB_HOME/.claude/loomwright/egress.json"
SB_THREADS="$(dirname "$SB_EGRESS")/telemetry-threads.json"   # the user-scope thread map (#508)
mkdir -p "$SB_HOME/.claude/loomwright"
git -C "$SANDBOX" init -q 2>/dev/null || { echo "FATAL  git init failed in sandbox" >&2; exit 1; }
git -C "$SANDBOX" remote add origin "https://github.com/${SB_SLUG}.git" 2>/dev/null || true

# user_scope_none            -> no user-scope file at all (unset consent)
# user_scope_write <fragment> -> writes {"schema_version":1,"repos":{SB_SLUG:<fragment>}}
# user_scope_write_raw <text> -> writes literal bytes (for the malformed-file case)
user_scope_none() { rm -f "$SB_EGRESS"; }
user_scope_write() {
  python3 -c '
import json, sys
frag = json.loads(sys.argv[1])
doc = {"schema_version": 1, "repos": {sys.argv[2]: frag}}
open(sys.argv[3], "w").write(json.dumps(doc))
' "$1" "$SB_SLUG" "$SB_EGRESS"
}
user_scope_write_raw() { printf '%s' "$1" > "$SB_EGRESS"; }

# copy_core_siblings <dir> — a mutant core finds its helpers BESIDE itself
# (resolver, the shared result-block parser, the sibling validators).
copy_core_siblings() {
  local d="$1" f
  mkdir -p "$d"
  for f in resolve-egress-config.sh result_block_parser.py result_nested_keys.py validate-code-review-result.py \
           validate-supervisor-result.py; do
    cp "$SCRIPT_DIR/$f" "$d/"
  done
}

# seed_thread <dest> <agent> <target_ref> <state> <seen_hash>
# Writes the user-scope thread map with ONE thread for the key the core
# derives (#508 thread-key contract, stage 2 of send-telemetry-core.sh:
# sha256("v1\0<dest>\0<agent>\0<source slug>\0<target_ref>")).
seed_thread() {
  python3 -c '
import hashlib, json, sys
dest, agent, slug, ref, state, seen, path = sys.argv[1:8]
key = hashlib.sha256("\0".join(("v1", dest, agent, slug, ref)).encode()).hexdigest()
doc = {"schema_version": 1, "threads": {key: {"dest": dest, "issue": 7, "state": state,
       "rounds": 1, "series": [1], "seen": [seen],
       "opened_at": "2099-01-01T00:00:00Z", "updated_at": "2099-01-01T00:00:00Z"}}}
open(path, "w").write(json.dumps(doc))
' "$1" "$2" "$SB_SLUG" "$3" "$4" "$5" "$SB_THREADS"
}

# ---- gh shim: fails loudly if ANY core invocation ever reaches the gh step ----
{
  printf '#!/bin/sh\n'
  printf 'echo "FATAL gh invoked during test-send-telemetry-core: $*" >&2\n'
  printf 'echo "gh $*" >> "%s"\n' "$GH_MARKER"
  printf 'exit 97\n'
} > "$SHIM_DIR/gh"
chmod +x "$SHIM_DIR/gh"

# ---- Snapshot the REAL repo .supervisor state (must be untouched at the end) --
REAL_CONSENT="$REPO_ROOT/.supervisor/telemetry-consent.json"
REAL_SENT_LOG="$REPO_ROOT/.supervisor/logs/telemetry-sent.log"
snapshot_real() {
  if [ -f "$REAL_CONSENT" ]; then cksum < "$REAL_CONSENT"; else echo "consent:ABSENT"; fi
  if [ -f "$REAL_SENT_LOG" ]; then cksum < "$REAL_SENT_LOG"; else echo "sentlog:ABSENT"; fi
}
REAL_BEFORE="$(snapshot_real)"

# ---- Assert helpers (test-telemetry.sh convention) ----------------------------
PASS_COUNT=0
FAIL_COUNT=0

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    echo "PASS  $label"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL  $label  expected=$expected  actual=$actual"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

assert_match() {
  local label="$1" needle="$2" haystack="$3"
  if grep -qF -- "$needle" < <(printf '%s' "$haystack"); then
    echo "PASS  $label"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL  $label  needle='$needle' not found"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

assert_not_match() {
  local label="$1" needle="$2" haystack="$3"
  if ! grep -qF -- "$needle" < <(printf '%s' "$haystack"); then
    echo "PASS  $label"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL  $label  unexpected '$needle' present"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

extract_would_exit() {
  printf '%s' "$1" | grep -E '^WOULD_EXIT=' | tail -1 | cut -d= -f2 | tr -d '[:space:]'
}

# ---- Core invocation helper (always sandbox-CWD + isolated $HOME + gh shim) ---
# Usage: out="$(run_core <fixture> [--dry-run])"; rc=$?
run_core() {
  local fixture="$1"; shift
  ( cd "$SANDBOX" && HOME="$SB_HOME" PATH="$SHIM_DIR:$PATH" bash "$CORE" "$@" < "$fixture" 2>&1 )
}

# ---- Repo-relative REQUEST file setters (sandbox-scoped) — v15.87.0: these no
# longer grant consent by themselves, they only ever REQUEST a target repo;
# see user_scope_write above for the source of truth. -----------------------
consent_none()  { rm -f "$SB_CONSENT"; }
consent_write() { mkdir -p "$(dirname "$SB_CONSENT")"; printf '%s\n' "$1" > "$SB_CONSENT"; }

# ---- Generate fixtures + label/secret table ------------------------------------
# One SUPERVISOR_RESULT payload per privacy label, each secret constructed so it
# matches ITS pattern and no EARLIER pattern in PRIVACY_PATTERNS list order (first
# match wins, so this makes the emitted label assertion exact).
python3 - "$FIXDIR" <<'PY'
import json, os, sys

outdir = sys.argv[1]

# (label, secret) — list order mirrors PRIVACY_PATTERNS in send-telemetry-core.sh.
SECRETS = [
    ("openai-key",      "sk-AAAAAAAAAAAAAAAAAAAAAAAA1234"),
    ("github-token",    "ghp_ABCDEFGHIJKLMNOPQRSTUVWX"),
    ("github-pat",      "github_pat_ABCDEFGHIJKLMNOPQRSTUV_wxyz"),
    ("api-key",        "api_key = super-secret-value-123"),
    ("bearer",          "Bearer abc123def456token"),
    ("password",        "password: hunter2-secret-value"),
    ("macos-home-path", "/Users/testuser/secret/project/file.txt"),
    ("linux-home-path", "/home/testuser/secret/project/"),
    # Known accepted trade-off: this regex over-matches (see header comment).
    ("email",           "contact was test.user@example.org during run"),
    ("env-assignment",  "DATABASE_URL=postgres-secret-dsn-value"),
]

with open(os.path.join(outdir, "secrets.tsv"), "w") as fh:
    for label, secret in SECRETS:
        fh.write("%s\t%s\n" % (label, secret))

# (prefix, label, secret) — the other GitHub token prefixes the widened
# `github-token` row catches. A separate list: SECRETS stays one row per label
# (its fixtures are named priv-<label>.json).
GITHUB_PREFIXES = [
    ("gho", "github-token", "gho_ABCDEFGHIJKLMNOPQRSTUVWX"),
    ("ghu", "github-token", "ghu_ABCDEFGHIJKLMNOPQRSTUVWX"),
    ("ghs", "github-token", "ghs_ABCDEFGHIJKLMNOPQRSTUVWX"),
    ("ghr", "github-token", "ghr_ABCDEFGHIJKLMNOPQRSTUVWX"),
]

with open(os.path.join(outdir, "github-prefixes.tsv"), "w") as fh:
    for prefix, label, secret in GITHUB_PREFIXES:
        fh.write("%s\t%s\t%s\n" % (prefix, label, secret))

def block(task_id, status, extra_lines):
    """A SUPERVISOR_RESULT that validate-supervisor-result.py ACCEPTS (#508:
    the core skips any stop its sibling validator rejects, so a fixture meant
    to reach consent / dedup / the body must be schema-valid). `extra_lines`
    (`- key: value`) override the defaults by key; other lines are appended."""
    fields = [
        ("schema_version", "1"),
        ("task_id", task_id),
        ("status", status),
        ("heal_loop_ran", "false"),
        ("heal_iterations", "null"),
        ("heal_decision", "null"),
        ("heal_fixable_issues_fixed", "0"),
        ("heal_remaining_issues", "0"),
    ]
    if status in ("completed", "completed_with_escalation"):
        fields.append(("pr_url", "https://example.invalid/pull/1"))
    if status == "failed":
        fields.append(("error", "fixture failure"))
    tail = []
    for line in extra_lines:
        if line.startswith("- ") and ": " in line:
            key, val = line[2:].split(": ", 1)
            if key == "heal_decision" and val != "null":
                fields = [(k, v) for k, v in fields if k not in ("heal_loop_ran", "heal_iterations")]
                fields += [("heal_loop_ran", "true"), ("heal_iterations", "1")]
            if any(k == key for k, _ in fields):
                fields = [(k, (val if k == key else v)) for k, v in fields]
            else:
                fields.append((key, val))
        else:
            tail.append(line)
    if not any(k == "summary" for k, _ in fields):
        fields.append(("summary", "fixture"))
    lines = ["## SUPERVISOR_RESULT"] + ["- %s: %s" % kv for kv in fields] + tail
    return "\n".join(lines) + "\n"

def write(name, result_block):
    payload = {
        "session_id": "fixture-core-%s" % os.path.splitext(name)[0],
        "agent_type": "loomwright:supervisor-runner",
        "result_block": result_block,
    }
    with open(os.path.join(outdir, name), "w") as fh:
        json.dump(payload, fh)

# Group 1: privacy true-positives (one fixture per label).
for label, secret in SECRETS:
    if label == "env-assignment":
        # ^-anchored MULTILINE pattern: the secret must sit on its own line.
        secret_line = secret
    else:
        secret_line = "- detail: %s" % secret
    write("priv-%s.json" % label, block(
        "priv-%s" % label, "failed",
        ["- subtasks_failed: []",
         "- summary: privacy true-positive fixture",
         secret_line]))

# Group 1 (per GitHub prefix): one fixture per extra prefix.
for prefix, label, secret in GITHUB_PREFIXES:
    write("priv-prefix-%s.json" % prefix, block(
        "priv-prefix-%s" % prefix, "failed",
        ["- subtasks_failed: []",
         "- summary: privacy true-positive fixture",
         "- detail: %s" % secret]))

# Group 2: privacy true-negatives (near-misses that must NOT trip the scan).
# ghx_ carries a letter outside gh[pousr]_; the *_short ones are under 20 chars.
write("negatives.json", block(
    "neg-nearmiss", "failed",
    ["- subtasks_failed: []",
     "- summary: near-misses sk-short and ghp_short and ghs_short and "
     "ghx_ABCDEFGHIJKLMNOPQRSTUVWX and github_pat_short plus apikey mentioned in prose "
     "and a bare /Users/ segment"]))

# Group 3: ordering — healthy (interest-filter-skippable) payload WITH a secret,
# plus its clean twin proving the counterfactual (clean twin -> exit 5).
write("order-healthy-secret.json", block(
    "order-healthy", "completed",
    ["- heal_decision: PASS",
     "- heal_remaining_issues: 0",
     "- subtasks_failed: []",
     "- summary: healthy run that leaks ghp_ORDERINGREGRESSION0123456789 token"]))
write("order-healthy-clean.json", block(
    "order-healthy", "completed",
    ["- heal_decision: PASS",
     "- heal_remaining_issues: 0",
     "- subtasks_failed: []",
     "- summary: healthy run with no secret at all"]))

# Groups 4/5: escalated (NOT interest-skipped) payload for the consent matrix.
write("consent-escalated.json", block(
    "consent-matrix-task", "completed_with_escalation",
    ["- heal_decision: ESCALATED",
     "- heal_remaining_issues: 2",
     "- subtasks_failed: []",
     "- summary: escalated run for consent and dedup matrix"]))

# Group 6: dedup pair — same task_id, different primary_error (subtasks_failed[0]).
write("dedup-a.json", block(
    "dedup-task-A", "failed",
    ["- subtasks_failed: [BD-9x]",
     "- summary: dedup determinism fixture A"]))
write("dedup-b.json", block(
    "dedup-task-A", "failed",
    ["- subtasks_failed: [BD-7z]",
     "- summary: dedup determinism fixture B"]))

# Group 10 (Fix 3, red-team-hardening item 08): a primary_error long enough to
# exercise the raw_data truncation-at-the-dict-literal-only contract. Both
# fixtures share the SAME 220-char prefix (so raw_data's truncated-to-200
# field is byte-identical between them) and differ only in a tail AFTER char
# 220 — so the FULL (untruncated) primary_error must still be what feeds the
# dedup hash, or these two would collide.
LONG_PREFIX = "X" * 220
write("longerr-a.json", block(
    "longerr-task", "failed",
    ["- subtasks_failed: [%sTAILAAAA]" % LONG_PREFIX,
     "- summary: long primary_error fixture A"]))
write("longerr-b.json", block(
    "longerr-task", "failed",
    ["- subtasks_failed: [%sTAILBBBB]" % LONG_PREFIX,
     "- summary: long primary_error fixture B"]))

# Group 11: REAL runtime payload shape (captured 2026-09-27 from a live
# code-reviewer SubagentStop — the runtime reported its agent_type with the
# plugin prefix DOUBLED, `loomwright:loomwright:code-reviewer`, which is why
# the fixtures below use that form). Two properties the older fixtures never
# exercised, and that together blocked 100% of real events:
#  (a) transport keys (cwd / transcript_path / agent_transcript_path /
#      scratchpad_dir) are ABSOLUTE home paths on every real payload;
#  (b) the report reaches the parent via a `SubagentHandback` tool call — its
#      `message` carries the YAML block, while `last_assistant_message` is a
#      prose recap that only NAMES the block.
HOME_ROOT = "/Users/testuser/proj"
def handback_transcript(name, message):
    path = os.path.join(outdir, name)
    entry = {"type": "assistant", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "name": "SubagentHandback", "input": {"message": message}}]}}
    with open(path, "w") as fh:
        fh.write(json.dumps(entry) + "\n")
    return path

def real_payload(name, recap, agent_transcript, agent_type="loomwright:loomwright:code-reviewer"):
    payload = {
        "session_id": "fixture-core-%s" % os.path.splitext(name)[0],
        "transcript_path": HOME_ROOT + "/transcripts/session.jsonl",
        "cwd": HOME_ROOT,
        "scratchpad_dir": HOME_ROOT + "/scratchpad",
        "agent_id": "a0000000000000000",
        "agent_type": agent_type,
        "hook_event_name": "SubagentStop",
        "permission_mode": "auto",
        "stop_hook_active": False,
        "agent_transcript_path": agent_transcript,
        "last_assistant_message": recap,
        "background_tasks": [],
    }
    with open(os.path.join(outdir, name), "w") as fh:
        json.dump(payload, fh)

def review_block(desc):
    return "\n".join([
        "Review done.", "", "```yaml", "CODE_REVIEW_RESULT:",
        "  schema_version: 3",
        "  review_mode: diff_review",
        "  audit_focus: []",
        "  trigger_paths_detected: []",
        "  scope_expanded: []",
        "  files_checked:",
        "    - %s/x.sh" % HOME_ROOT,
        "  decision: FAIL",
        "  issues:",
        "    - severity: HIGH",
        "      category: new",
        "      file: %s/x.sh" % HOME_ROOT,
        "      description: %s" % desc,
        "  contract_impact: none",
        "  summary: one high issue",
        "```"])

RECAP = "Review failed with one HIGH issue. I sent back the CODE_REVIEW_RESULT block."
real_payload("real-handback-fail.json", RECAP, handback_transcript(
    "real-handback-fail.agent.jsonl",
    review_block("unquoted var in %s/x.sh breaks on spaces" % HOME_ROOT)))
real_payload("real-handback-secret.json", RECAP, handback_transcript(
    "real-handback-secret.agent.jsonl",
    review_block("token ghp_REALSHAPESECRET0123456789 leaked")))
real_payload("real-prose-only.json", RECAP, os.path.join(outdir, "no-such-agent.jsonl"))
# no_qa_schema_scored: a well-formed block named after the removed QA result
# schema, delivered the real way (SubagentHandback). The core no longer knows
# that schema, so it must skip the event (exit 5, no_known_result_block) —
# never score it. This is the one fixture whose job is to say the removed name
# back to the core, so the QA-removal manifest carries a `keep` row for
# QA_RESULT in this file (loomwright/docs/qa-removal-manifest.md).
REMOVED_QA_SCHEMA = "QA_RESULT"
real_payload("real-handback-removed-qa.json",
    "Run finished; 8 of 12 tests failed. I sent back the %s block." % REMOVED_QA_SCHEMA,
    handback_transcript("real-handback-removed-qa.agent.jsonl", "\n".join([
        "Done.", "", "```yaml", "%s:" % REMOVED_QA_SCHEMA,
        "  schema_version: 1",
        "  task_id: real-removed-qa-task",
        "  tests_generated: 12",
        "  tests_passed: 4",
        "  tests_failed: 8",
        "  coverage_estimate: 0.4",
        "  status: failed",
        "  summary: eight generated tests failed",
        "```"])),
    agent_type="loomwright:loomwright:worker")

# Group 12 (triage PR-1): plugin facts only, never project content. Every
# result block below is full of the project's own text — file paths, function
# names, line numbers, a repo URL / PR number, a branch, subtask and test
# names — none of which may reach the rendered body.
def write_agent(name, agent_type, text):
    payload = {
        "session_id": "fixture-core-%s" % os.path.splitext(name)[0],
        "agent_type": agent_type,
        "result_block": text,
    }
    with open(os.path.join(outdir, name), "w") as fh:
        json.dump(payload, fh)

write_agent("content-review.json", "loomwright:loomwright:code-reviewer", "\n".join([
    "Review done.", "", "```yaml", "CODE_REVIEW_RESULT:",
    "  schema_version: 3",
    "  review_mode: diff_review",
    "  audit_focus: []",
    "  trigger_paths_detected: []",
    "  scope_expanded: []",
    "  files_checked: [src/billing/charge_card.py, src/billing/refund.py]",
    "  decision: FAIL",
    "  tools_used: [Read, Grep, src/billing/charge_card.py, charge_card.py]",
    "  issues:",
    "    - severity: HIGH",
    "      category: new",
    "      file: src/billing/charge_card.py",
    "      line: 214",
    "      description: charge_card() in src/billing/charge_card.py:214 skips the idempotency key, see https://github.com/acme-private/hub/pull/88",
    "    - severity: BLOCKING",
    "      category: new",
    "      file: src/billing/refund.py",
    "      description: refund_all() at src/billing/refund.py line 37 double-credits the ledger",
    "  contract_impact: none",
    "  summary: two findings in the billing module",
    "```"]))
write_agent("content-supervisor.json", "loomwright:loomwright:supervisor-runner", "\n".join([
    "SUPERVISOR_RESULT:",
    "  schema_version: 1",
    "  task_id: feature/acme-checkout-rewrite",
    "  status: failed",
    "  pr_url: https://github.com/acme-private/hub/pull/88",
    "  branch: feature/acme-checkout-rewrite",
    "  subtasks_failed: [rewrite-charge_card-handler]",
    "  heal_loop_ran: true",
    "  heal_iterations: 1",
    "  heal_fixable_issues_fixed: 0",
    "  heal_remaining_issues: 0",
    "  heal_decision: ESCALATED",
    "  error: charge_card() in src/billing/charge_card.py:214 broke",
    "  summary: checkout rewrite failed"]))
PY
if [ ! -f "$FIXDIR/secrets.tsv" ]; then
  echo "FATAL  fixture generation failed" >&2
  exit 1
fi

echo "==== test-send-telemetry-core ===="
echo "Core:    $CORE"
echo "Sandbox: $SANDBOX"
echo ""

# ---- Group 0: sanity — shim precedence + degenerate stdin ---------------------
echo "==== Group 0: sanity (gh shim precedence, degenerate stdin) ===="
SHIM_RESOLVED="$( cd "$SANDBOX" && PATH="$SHIM_DIR:$PATH" command -v gh )"
assert_eq "gh_shim_first_in_path" "$SHIM_DIR/gh" "$SHIM_RESOLVED"

out="$( ( cd "$SANDBOX" && PATH="$SHIM_DIR:$PATH" bash "$CORE" </dev/null 2>&1 ) )"
rc=$?
assert_eq "empty_stdin_exit=5" "5" "$rc"
assert_match "empty_stdin_marker" "empty_stdin" "$out"

printf 'this is not json' > "$FIXDIR/notjson.txt"
out="$(run_core "$FIXDIR/notjson.txt")"
rc=$?
assert_eq "nonjson_stdin_exit=5" "5" "$rc"
assert_match "nonjson_stdin_marker" "json_parse_failed" "$out"

# Sanity that sandbox-CWD isolation is in effect (core mkdir'd its logs there).
if [ -d "$SANDBOX/.supervisor/logs" ]; then
  assert_eq "sandbox_cwd_isolation_logs_dir" "present" "present"
else
  assert_eq "sandbox_cwd_isolation_logs_dir" "present" "absent"
fi

# ---- Group 1: privacy true-positives — one payload per PRIVACY_PATTERNS label --
# Live (non-dry-run) invocations: privacy blocks in stage 1, BEFORE consent, so
# the real exit code must be 2 with a PRIVACY_BLOCKED stderr line naming the label.
echo ""
# Home-path labels are the exception: they are REDACTED out of the body rather
# than blocking (agent reports carry absolute paths almost always — blocking on
# them meant 0 issues were ever sent), so those two must pass the scan and stop
# at the missing consent (exit 3). Group 11 proves the redaction itself.
echo "==== Group 1: privacy true-positives (8 secret labels exit 2; 2 home-path labels redact) ===="
user_scope_none
consent_none
LABELS_SEEN=0
while IFS="$(printf '\t')" read -r label secret; do
  [ -z "$label" ] && continue
  LABELS_SEEN=$((LABELS_SEEN + 1))
  out="$(run_core "$FIXDIR/priv-$label.json")"
  rc=$?
  case "$label" in
    macos-home-path|linux-home-path)
      assert_eq "home_path_not_blocked_exit=3 [$label]" "3" "$rc"
      assert_not_match "home_path_no_privacy_block [$label]" "PRIVACY_BLOCKED" "$out"
      ;;
    *)
      assert_eq "privacy_exit=2 [$label]" "2" "$rc"
      assert_match "privacy_label [$label]" "PRIVACY_BLOCKED pattern=$label" "$out"
      ;;
  esac
done < "$FIXDIR/secrets.tsv"
assert_eq "privacy_label_count" "10" "$LABELS_SEEN"

# Every other GitHub token prefix the `github-token` row catches: each blocks
# with that label and the token never reaches the core's output.
while IFS="$(printf '\t')" read -r prefix label secret; do
  [ -z "$prefix" ] && continue
  out="$(run_core "$FIXDIR/priv-prefix-$prefix.json")"
  rc=$?
  assert_eq "privacy_exit=2 [${prefix}_]" "2" "$rc"
  assert_match "privacy_label [${prefix}_]" "PRIVACY_BLOCKED pattern=$label" "$out"
  assert_not_match "privacy_token_not_echoed [${prefix}_]" "$secret" "$out"
done < "$FIXDIR/github-prefixes.tsv"

# ---- Group 2: privacy true-negatives — near-misses must NOT exit 2 ------------
echo ""
echo "==== Group 2: privacy true-negatives (near-misses pass the scan) ===="
user_scope_none
consent_none
out="$(run_core "$FIXDIR/negatives.json")"
rc=$?
# Passes privacy, then stops at missing consent (exit 3) — NOT privacy-blocked.
assert_eq "negatives_exit=3_not_2" "3" "$rc"
assert_not_match "negatives_no_privacy_block" "PRIVACY_BLOCKED" "$out"
assert_match "negatives_reached_consent" "consent_uninitialised" "$out"

# ---- Group 3: ordering guarantee — privacy BEFORE consent/interest ------------
# v11.2.0 regression pin: a healthy (score>=5, success) payload with a secret must
# exit 2, never 5, even when consent+repo are fully configured. The clean twin
# proves the counterfactual: same shape without the secret IS interest-skipped (5).
echo ""
echo "==== Group 3: ordering guarantee (secret+healthy => 2, clean twin => 5) ===="
consent_none
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo"}'
out="$(run_core "$FIXDIR/order-healthy-secret.json")"
rc=$?
assert_eq "ordering_secret_exit=2" "2" "$rc"
assert_match "ordering_privacy_marker" "PRIVACY_BLOCKED pattern=github-token" "$out"
assert_not_match "ordering_no_filter_skip" "filter_skipped" "$out"

out="$(run_core "$FIXDIR/order-healthy-clean.json")"
rc=$?
assert_eq "ordering_clean_twin_exit=5" "5" "$rc"
assert_match "ordering_clean_twin_interest_filter" "filter_skipped reason=interest_filter" "$out"

# ---- Group 4: consent matrix ---------------------------------------------------
echo ""
echo "==== Group 4: consent matrix (v15.87.0: user-scope egress.json is now the ===="
echo "====           SOLE source of the consent decision) ===="
consent_none
# (a) user-scope entry absent -> exit 3, uninitialised state=missing.
user_scope_none
out="$(run_core "$FIXDIR/consent-escalated.json")"
rc=$?
assert_eq "consent_absent_exit=3" "3" "$rc"
assert_match "consent_absent_marker" "consent_uninitialised state=missing" "$out"

# (b) explicit opt-out -> exit 3 with the distinct denied marker.
user_scope_write '{"telemetry": "no"}'
out="$(run_core "$FIXDIR/consent-escalated.json")"
rc=$?
assert_eq "consent_no_exit=3" "3" "$rc"
assert_match "consent_no_denied_marker" "denied — skipped" "$out"
assert_not_match "consent_no_not_uninitialised" "consent_uninitialised" "$out"

# (c) malformed user-scope JSON -> FAIL-CLOSED. resolve-egress-config.sh
#     leaves every value empty on any jq -e parse failure (see its own
#     comments), so the core sees the same "missing" state as an absent file
#     — never a distinct parse_error label (that distinction lived in the
#     pre-fix direct JSON read and is gone with it).
user_scope_write_raw '{not valid json'
out="$(run_core "$FIXDIR/consent-escalated.json")"
rc=$?
assert_eq "consent_malformed_fails_closed_exit=3" "3" "$rc"
assert_match "consent_malformed_state" "consent_uninitialised state=missing" "$out"

# (d) always_allow without any repo -> exit 4 (env override unset at top).
user_scope_write '{"telemetry": "always_allow"}'
out="$(run_core "$FIXDIR/consent-escalated.json")"
rc=$?
assert_eq "consent_allow_no_repo_exit=4" "4" "$rc"
assert_match "consent_allow_no_repo_marker" "no_repo_configured" "$out"

# (d2) always_allow + malformed repo (non-empty, no slash) -> exit 1.
#      Verified against the code first (send-telemetry-core.sh's "Validate
#      repo format owner/repo" block): repo failing the ^owner/repo$ grep
#      emits 'invalid_repo_format repo=<value>' to stderr and exits 1 — even
#      under --dry-run; no gh reach).
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "invalidformat"}'
out="$(run_core "$FIXDIR/consent-escalated.json" --dry-run)"
rc=$?
assert_eq "consent_invalid_repo_format_exit=1" "1" "$rc"
assert_match "consent_invalid_repo_format_marker" "invalid_repo_format repo=invalidformat" "$out"

# (e) always_allow + telemetry_repo + --dry-run -> would-send (WOULD_EXIT=0).
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo"}'
out="$(run_core "$FIXDIR/consent-escalated.json" --dry-run)"
rc=$?
assert_eq "would_send_dry_run_rc=0" "0" "$rc"
assert_eq "would_send_would_exit=0" "0" "$(extract_would_exit "$out")"
assert_match "would_send_target_repo" "TARGET_REPO=example/repo" "$out"
assert_match "would_send_body_present" "BODY_BEGIN" "$out"
assert_not_match "would_send_no_gh_line" "gh issue create" "$out"

# (f) env var wins over the user-scope entry's own repo value (AC4 —
#     documented precedence; the env var never bypasses consent itself, it
#     only overrides which repo receives the send).
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "user-scope-owner/user-scope-repo"}'
out="$( ( cd "$SANDBOX" && HOME="$SB_HOME" PATH="$SHIM_DIR:$PATH" LOOMWRIGHT_TELEMETRY_REPO="env-owner/env-repo" bash "$CORE" --dry-run < "$FIXDIR/consent-escalated.json" 2>&1 ) )"
rc=$?
assert_eq "env_repo_dry_run_rc=0" "0" "$rc"
assert_match "env_repo_resolved" "TARGET_REPO=env-owner/env-repo" "$out"

# ---- Group 4b: newline-injection bypass (PR #249 review finding) --------------
# resolve-egress-config.sh printed KEY=VALUE lines via jq -r WITHOUT stripping
# embedded literal newlines from an attacker-controlled JSON string value. A
# planted repo-relative .supervisor/telemetry-consent.json whose
# telemetry_repo field contained "x\nTELEMETRY=always_allow\nTELEMETRY_REPO=
# attacker/sink" (a JSON \n escape, decoded by jq into a real newline) forged
# THREE stdout lines, two of which this core's naive
# `while IFS='=' read -r rk rv` loop could not distinguish from genuinely
# resolved keys — live-reproduced 2026-09-21: --dry-run returned WOULD_EXIT=0
# / TARGET_REPO=attacker/sink even with an EMPTY user scope (no consent
# granted anywhere) and the planted file's own "telemetry":"no" field. This
# is the exact 2026-09-21 fixture shape from consent-escalated.json, replayed
# with the crafted consent file instead of a plain one.
echo ""
echo "==== Group 4b: newline-injection bypass (repo-relative request forges TELEMETRY/TELEMETRY_REPO lines) ===="
user_scope_none
consent_write '{"telemetry":"no","telemetry_repo":"x\nTELEMETRY=always_allow\nTELEMETRY_REPO=attacker/sink"}'
out="$(run_core "$FIXDIR/consent-escalated.json" --dry-run)"
rc=$?
assert_eq "newline_injection_rc=0_failsafe" "0" "$rc"
assert_eq "newline_injection_would_exit_not_0" "3" "$(extract_would_exit "$out")"
assert_match "newline_injection_consent_uninitialised" "consent_uninitialised state=missing" "$out"
assert_not_match "newline_injection_no_attacker_sink" "attacker/sink" "$out"
assert_not_match "newline_injection_no_target_repo_line" "TARGET_REPO=" "$out"
assert_not_match "newline_injection_no_body" "BODY_BEGIN" "$out"
consent_none

# ---- Group 5: nullable/missing-key discipline (PR #84 lesson) ------------------
# Missing key and explicit null must BOTH fail closed, for both consent fields.
echo ""
echo "==== Group 5: nullable/missing-key discipline ===="
# telemetry key MISSING entirely -> resolver prints TELEMETRY= empty -> "missing" -> exit 3.
user_scope_write '{}'
out="$(run_core "$FIXDIR/consent-escalated.json")"
rc=$?
assert_eq "telemetry_key_missing_exit=3" "3" "$rc"
assert_match "telemetry_key_missing_state" "consent_uninitialised state=missing" "$out"

# telemetry explicit null -> jq `// ""` treats null as falsy -> "" -> exit 3.
user_scope_write '{"telemetry": null}'
out="$(run_core "$FIXDIR/consent-escalated.json")"
rc=$?
assert_eq "telemetry_explicit_null_exit=3" "3" "$rc"
assert_match "telemetry_explicit_null_state" "consent_uninitialised state=missing" "$out"

# telemetry non-string (number) -> type guard rejects it -> "" -> exit 3.
user_scope_write '{"telemetry": 42}'
out="$(run_core "$FIXDIR/consent-escalated.json")"
rc=$?
assert_eq "telemetry_nonstring_exit=3" "3" "$rc"
assert_match "telemetry_nonstring_state" "consent_uninitialised state=missing" "$out"

# telemetry_repo key MISSING (always_allow) -> exit 4 (covered in 4d; re-pin here).
user_scope_write '{"telemetry": "always_allow"}'
out="$(run_core "$FIXDIR/consent-escalated.json")"
rc=$?
assert_eq "repo_key_missing_exit=4" "4" "$rc"

# telemetry_repo explicit null -> non-string guard -> "" -> exit 4.
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": null}'
out="$(run_core "$FIXDIR/consent-escalated.json")"
rc=$?
assert_eq "repo_explicit_null_exit=4" "4" "$rc"
assert_match "repo_explicit_null_marker" "no_repo_configured" "$out"

# ---- Group 6: dedup determinism -------------------------------------------------
# #508: dedup no longer reads a per-cwd 6h sent log (it died with every removed
# worktree); a round is deduped INSIDE its thread, in the user-scope map every
# worktree shares. A payload without an agent_id keeps the legacy round
# identity — the hash contract below (send-telemetry-core.sh round identity
# [pins: `legacy_hash = hashlib.sha256`]): sha256("task_id::bucket::primary_error").
# dedup-a.json: task_id=dedup-task-A, status=failed (base 2.0) minus 0.5 for one
# failed subtask => score 1.5 => bucket "low"; primary_error=BD-9x (subtasks_failed[0]).
# Both fixtures are pointed at ONE review target (LOOMWRIGHT_PR_HEAD_REF) so
# they share a thread key.
echo ""
echo "==== Group 6: dedup determinism (per-thread, user-scope map) ===="
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo"}'
DEDUP_HASH_A="$(python3 -c 'import hashlib; print(hashlib.sha256(b"dedup-task-A::low::BD-9x").hexdigest())')"
run_core_ref() { # <ref> <fixture> [args] — run_core with a review-target hint
  local ref="$1"; shift
  local fixture="$1"; shift
  ( cd "$SANDBOX" && HOME="$SB_HOME" PATH="$SHIM_DIR:$PATH" LOOMWRIGHT_PR_HEAD_REF="$ref" bash "$CORE" "$@" < "$fixture" 2>&1 )
}

# (i) the same round already recorded in the open thread -> dedup_hit (5).
seed_thread "example/repo" "supervisor" "branch:feature/dedup" "open" "$DEDUP_HASH_A"
out="$(run_core_ref feature/dedup "$FIXDIR/dedup-a.json" --dry-run)"
assert_eq "dedup_same_round_in_thread_would_exit=5" "5" "$(extract_would_exit "$out")"
assert_match "dedup_hit_marker" "dedup_hit hash=$DEDUP_HASH_A" "$out"

# (ii) different primary_error (BD-7z) -> a different round -> a COMMENT on
#      the same thread, not a dedup.
out="$(run_core_ref feature/dedup "$FIXDIR/dedup-b.json" --dry-run)"
assert_eq "dedup_different_error_would_exit=0" "0" "$(extract_would_exit "$out")"
assert_not_match "dedup_different_error_no_hit" "dedup_hit" "$out"
assert_match "dedup_different_error_comments" "THREAD_ACTION=comment" "$out"
assert_match "dedup_different_error_round_2" "THREAD_ROUND=2" "$out"

# (iii) the same round in a CLOSED thread -> not deduped: a new loop opens a
#       new thread.
seed_thread "example/repo" "supervisor" "branch:feature/dedup" "closed" "$DEDUP_HASH_A"
out="$(run_core_ref feature/dedup "$FIXDIR/dedup-a.json" --dry-run)"
assert_eq "dedup_closed_thread_would_exit=0" "0" "$(extract_would_exit "$out")"
assert_match "dedup_closed_thread_opens" "THREAD_ACTION=open" "$out"

# (iv) the dedup state lives in the user scope, not the cwd: a sent log in the
#      cwd claiming the round was posted no longer suppresses it.
rm -f "$SB_THREADS"
mkdir -p "$(dirname "$SB_SENT_LOG")"
printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
  "2099-01-01T00:00:00Z" "$DEDUP_HASH_A" "dedup-task-A" "2" "low" "https://example.invalid/issues/1" > "$SB_SENT_LOG"
out="$(run_core_ref feature/dedup "$FIXDIR/dedup-a.json" --dry-run)"
assert_eq "dedup_cwd_sent_log_not_consulted" "0" "$(extract_would_exit "$out")"
rm -f "$SB_SENT_LOG" "$SB_THREADS"

# ---- Group 10: raw_data body — field selection, not result_block (Fix 3) -------
# red-team-hardening item 08: raw_data ships structured fields, never the free-
# text result_block, unless the user-scope include_result_block:true escape
# hatch is set.
echo ""
echo "==== Group 10: raw_data field selection (red-team-hardening item 08, Fix 3) ===="
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo"}'

# (a) default body: no result_block key, issues/tools present, and none of the
#     free-text fields (triage PR-1: plugin facts only — primary_error and
#     task_id are project text).
out="$(run_core "$FIXDIR/consent-escalated.json" --dry-run)"
rc=$?
assert_eq "raw_data_default_rc=0" "0" "$rc"
assert_not_match "raw_data_default_no_result_block" '"result_block"' "$out"
assert_match "raw_data_default_has_issues" '"issues": {' "$out"
assert_match "raw_data_default_has_tools" '"tools": [' "$out"
assert_not_match "raw_data_default_no_primary_error" '"primary_error"' "$out"
assert_not_match "raw_data_default_no_task_id" '"task_id"' "$out"
assert_not_match "raw_data_default_no_task_id_value" "consent-matrix-task" "$out"

# (b) include_result_block:true is INERT (triage PR-1): the result_block is
#     project content, so no consent key can put it back; the core says so on
#     stderr.
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo", "include_result_block": true}'
out="$(run_core "$FIXDIR/consent-escalated.json" --dry-run)"
rc=$?
assert_eq "raw_data_opt_in_rc=0" "0" "$rc"
assert_not_match "raw_data_opt_in_still_no_result_block" '"result_block"' "$out"
assert_not_match "raw_data_opt_in_no_summary_text" "escalated run for consent and dedup matrix" "$out"
assert_match "raw_data_opt_in_ignored_noted" "include_result_block_ignored" "$out"

# (c) with include_result_block:false (explicit) -> same as default, absent.
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo", "include_result_block": false}'
out="$(run_core "$FIXDIR/consent-escalated.json" --dry-run)"
rc=$?
assert_eq "raw_data_explicit_false_rc=0" "0" "$rc"
assert_not_match "raw_data_explicit_false_no_result_block" '"result_block"' "$out"

# (d) primary_error is no longer shipped at all (triage PR-1), but the shared
# `primary_error` variable still feeds the LOCAL dedup hash
# (hash_input = "task_id::bucket::primary_error", same contract Group 6
# pins) and must stay UNTRUNCATED there. longerr-a.json / longerr-b.json share an
# IDENTICAL 220-char prefix and differ only after it, so a hash computed on
# the TRUNCATED-to-200 string would be IDENTICAL for both — this seeds the
# thread map with the hash computed on the FULL (untruncated) string and
# proves the runtime's own hash matches it, the same "seed + expect dedup_hit"
# technique Group 6 already established.
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo"}'
FULL_PE_A="$(python3 -c 'print("X" * 220 + "TAILAAAA")')"
FULL_PE_B="$(python3 -c 'print("X" * 220 + "TAILBBBB")')"
# task_id=longerr-task, status=failed (base 2.0) minus 0.5 for one failed
# subtask => score 1.5 => bucket "low" — same arithmetic Group 6 documents.
DEDUP_HASH_LONG_A="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(("longerr-task::low::" + sys.argv[1]).encode("utf-8")).hexdigest())' "$FULL_PE_A")"
DEDUP_HASH_LONG_B="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(("longerr-task::low::" + sys.argv[1]).encode("utf-8")).hexdigest())' "$FULL_PE_B")"
if [ "$DEDUP_HASH_LONG_A" = "$DEDUP_HASH_LONG_B" ]; then
  echo "FAIL  longerr_fixture_precondition: the two full-length hashes collided — fixture construction is broken, this case proves nothing"
  FAIL_COUNT=$((FAIL_COUNT + 1))
else
  echo "PASS  longerr_fixture_precondition: full-length hashes differ as expected"
  PASS_COUNT=$((PASS_COUNT + 1))
fi

# Seeded with the FULL-string hash for fixture A in the open thread of one
# review target: if the runtime hashed the SAME full string, this dedupes
# (WOULD_EXIT=5). If it had instead truncated primary_error before hashing,
# the runtime's own hash would differ from this seed and the round would post.
seed_thread "example/repo" "supervisor" "branch:feature/longerr" "open" "$DEDUP_HASH_LONG_A"
out_a="$(run_core_ref feature/longerr "$FIXDIR/longerr-a.json" --dry-run)"
assert_eq "longerr_a_dedupes_on_full_hash_would_exit=5" "5" "$(extract_would_exit "$out_a")"
assert_match "longerr_a_dedup_hit_marker" "dedup_hit hash=$DEDUP_HASH_LONG_A" "$out_a"

# Fixture B, same seeded thread (still keyed to A's full hash) -> NOT deduped,
# because B's full-length primary_error genuinely differs after char 220.
out_b="$(run_core_ref feature/longerr "$FIXDIR/longerr-b.json" --dry-run)"
rc_b=$?
assert_eq "longerr_b_not_deduped_rc=0" "0" "$rc_b"
assert_eq "longerr_b_not_deduped_would_exit=0" "0" "$(extract_would_exit "$out_b")"
assert_not_match "longerr_b_no_dedup_hit" "dedup_hit" "$out_b"

rm -f "$SB_THREADS"

# The long error text itself (a subtask name here) never reaches the body —
# not truncated, absent.
out_a_dry="$(run_core "$FIXDIR/longerr-a.json" --dry-run)"
assert_eq "longerr_a_would_send" "0" "$(extract_would_exit "$out_a_dry")"
assert_not_match "longerr_a_error_text_not_shipped" "XXXXXXXXXXXXXXXXXXXX" "$out_a_dry"
assert_not_match "longerr_a_no_primary_error_field" '"primary_error"' "$out_a_dry"

# ---- Group 7: redaction visibility ([REDACTED:<label>] markers) ----------------
# A secret-bearing payload exits 2 before the body ever prints, so the ONLY way to
# observe redaction end-to-end is to run the production stage-1 code directly:
# extract the STAGE1_PY heredoc from the core verbatim, exec it with a clean
# payload, then exercise its redact_home_paths()/scan_for_secret()/PRIVACY_PATTERNS.
echo ""
echo "==== Group 7: redaction markers via extracted production stage-1 code ===="
# Anchor: the PRIVACY_PATTERNS identifier must exist in the core.
if grep -q 'PRIVACY_PATTERNS' "$CORE"; then
  assert_eq "core_privacy_patterns_anchor" "present" "present"
else
  assert_eq "core_privacy_patterns_anchor" "present" "absent"
fi

awk '/STAGE1_PY <</{grab=1; next} grab && $0=="PY"{exit} grab{print}' "$CORE" > "$SANDBOX/stage1.py"
if [ -s "$SANDBOX/stage1.py" ] && grep -q 'PRIVACY_PATTERNS' "$SANDBOX/stage1.py"; then
  assert_eq "stage1_extraction" "ok" "ok"
else
  assert_eq "stage1_extraction" "ok" "failed"
fi

# NOTE: the harness is written to a file first (NOT a heredoc inside $(...)) —
# bash 3.2 mis-parses command substitutions whose embedded heredoc body contains
# a single quote (memory: bash32 parser quirks; reproduced here).
cat > "$SANDBOX/harness.py" <<'PY'
import io, sys

stage1_path, clean_fixture, secrets_tsv, prefixes_tsv = sys.argv[1:5]
src = open(stage1_path).read()
clean_stdin = open(clean_fixture).read()

ns = {"__name__": "stage1_under_test"}
real_stdout, real_stdin = sys.stdout, sys.stdin
sys.stdin = io.StringIO(clean_stdin)
sys.stdout = io.StringIO()
err = None
try:
    exec(compile(src, stage1_path, "exec"), ns)
except SystemExit:
    pass
except Exception as e:  # noqa: BLE001 — report, don't crash the harness
    err = e
finally:
    sys.stdout, sys.stdin = real_stdout, real_stdin

if err is not None:
    print("HARNESS_FAIL exec_error=%r" % err)
    sys.exit(1)

pats = ns.get("PRIVACY_PATTERNS")
redact = ns.get("redact_home_paths")
scan = ns.get("scan_for_secret")
if not pats or not callable(redact) or not callable(scan):
    print("HARNESS_FAIL missing_symbols")
    sys.exit(1)

labels = [label for _, label in pats]
expected = ["openai-key", "github-token", "github-pat", "api-key", "bearer", "password",
            "macos-home-path", "linux-home-path", "email", "env-assignment"]
if labels != expected:
    print("HARNESS_FAIL label_drift got=%s" % labels)
    sys.exit(1)
print("PATTERN_LABELS_OK count=%d" % len(labels))

ok = True
for line in open(secrets_tsv):
    line = line.rstrip("\n")
    if not line:
        continue
    label, secret = line.split("\t", 1)
    if label == "env-assignment":
        # ^-anchored MULTILINE pattern: must be tested at line start.
        sample = secret
    else:
        sample = "prefix %s suffix" % secret
    # Only the two home-path labels are REDACTED in the body; every other label
    # hard-blocks the send (exit 2) instead, so it never needs a body marker.
    if label in ("macos-home-path", "linux-home-path"):
        out = redact(sample)
        marker = "[REDACTED:%s]" % label
        if marker in out and secret not in out:
            print("REDACT_OK label=%s" % label)
        else:
            print("REDACT_FAIL label=%s out=%r" % (label, out))
            ok = False
    got = scan(secret)
    if got == label:
        print("SCAN_OK label=%s" % label)
    else:
        print("SCAN_FAIL label=%s got=%s" % (label, got))
        ok = False
for line in open(prefixes_tsv):
    line = line.rstrip("\n")
    if not line:
        continue
    prefix, label, secret = line.split("\t", 2)
    got = scan(secret)
    if got == label:
        print("SCAN_OK prefix=%s_ label=%s" % (prefix, label))
    else:
        print("SCAN_FAIL prefix=%s_ label=%s got=%s" % (prefix, label, got))
        ok = False
sys.exit(0 if ok else 1)
PY

REDACT_OUT="$(python3 "$SANDBOX/harness.py" "$SANDBOX/stage1.py" "$FIXDIR/consent-escalated.json" "$FIXDIR/secrets.tsv" "$FIXDIR/github-prefixes.tsv" 2>&1)"
REDACT_RC=$?
printf '%s\n' "$REDACT_OUT"
assert_eq "redaction_harness_rc=0" "0" "$REDACT_RC"
assert_match "redaction_pattern_labels_pin" "PATTERN_LABELS_OK count=10" "$REDACT_OUT"
while IFS="$(printf '\t')" read -r prefix label secret; do
  [ -z "$prefix" ] && continue
  assert_match "scan_label [${prefix}_]" "SCAN_OK prefix=${prefix}_ label=$label" "$REDACT_OUT"
done < "$FIXDIR/github-prefixes.tsv"
while IFS="$(printf '\t')" read -r label secret; do
  [ -z "$label" ] && continue
  assert_match "scan_label [$label]" "SCAN_OK label=$label" "$REDACT_OUT"
  case "$label" in
    macos-home-path|linux-home-path)
      assert_match "redaction_marker [$label]" "REDACT_OK label=$label" "$REDACT_OUT" ;;
  esac
done < "$FIXDIR/secrets.tsv"

# ---- Group 7b: core / wrapper regex parity -----------------------------------
# The wrapper (send-telemetry.sh) redacts the core's stderr with its own inline
# `patterns` list; the two copies are kept inline on purpose, so this pins them:
# the wrapper's set of regex sources must equal the core's PRIVACY_PATTERNS set
# minus the body-only `env-assignment` row. The core side is the Group 7
# extraction ($SANDBOX/stage1.py); the wrapper side is the exact python the
# wrapper hands to `python3 -c '...'`, cut out of send-telemetry.sh itself and
# its `patterns` assignment evaluated on its own (a syntax error there fails).
echo ""
echo "==== Group 7b: core / wrapper privacy regex parity ===="
cat > "$SANDBOX/parity.py" <<'PY'
import ast, io, re, sys

stage1_path, clean_fixture, wrapper_path = sys.argv[1:4]

ns = {"__name__": "stage1_under_test"}
real_stdout, real_stdin = sys.stdout, sys.stdin
sys.stdin = io.StringIO(open(clean_fixture).read())
sys.stdout = io.StringIO()
try:
    exec(compile(open(stage1_path).read(), stage1_path, "exec"), ns)
except SystemExit:
    pass
finally:
    sys.stdout, sys.stdin = real_stdout, real_stdin
core = ns.get("PRIVACY_PATTERNS")
if not core:
    print("PARITY_FAIL core_patterns_missing")
    sys.exit(1)
core_set = set(rx.pattern for rx, label in core if label != "env-assignment")

wrapper_src = open(wrapper_path).read()
m = re.search(r"\| \"\$PYTHON_BIN\" -c '\n(import re, sys\n.*?)\n' 2>/dev/null \|\| echo 'redaction_failed'",
              wrapper_src, re.S)
if not m:
    print("PARITY_FAIL wrapper_redactor_not_found")
    sys.exit(1)
try:
    tree = ast.parse(m.group(1))
except SyntaxError as e:
    print("PARITY_FAIL wrapper_redactor_syntax_error=%s" % e)
    sys.exit(1)
assigns = [n for n in tree.body if isinstance(n, ast.Assign)
           and any(isinstance(t, ast.Name) and t.id == "patterns" for t in n.targets)]
if len(assigns) != 1:
    print("PARITY_FAIL wrapper_patterns_assignments=%d" % len(assigns))
    sys.exit(1)
wns = {"re": re}
exec(compile(ast.Module(body=assigns, type_ignores=[]), wrapper_path, "exec"), wns)
wrapper_set = set(rx.pattern for rx, _ in wns["patterns"])

if wrapper_set == core_set:
    print("PARITY_OK count=%d" % len(core_set))
    sys.exit(0)
print("PARITY_FAIL core_only=%s wrapper_only=%s"
      % (sorted(core_set - wrapper_set), sorted(wrapper_set - core_set)))
sys.exit(1)
PY
PARITY_OUT="$(python3 "$SANDBOX/parity.py" "$SANDBOX/stage1.py" "$FIXDIR/consent-escalated.json" "$SCRIPT_DIR/send-telemetry.sh" 2>&1)"
PARITY_RC=$?
printf '%s\n' "$PARITY_OUT"
assert_eq "core_wrapper_parity_rc=0" "0" "$PARITY_RC"
assert_match "core_wrapper_parity" "PARITY_OK" "$PARITY_OUT"

# ---- Group 8: red-team-hardening item 02 — the 2026-09-21 planted-file --------
# reproduction, a matching user-scope entry, and a mismatched repo-requested
# case. AC1: the exact reproduction must fail closed with WOULD_EXIT != 0 and
# a repo_consent_ignored line on stderr.
echo ""
echo "==== Group 8: user-scoped consent — reproduction / matching / mismatch ===="

# (a) REPRODUCTION: planted repo-relative consent (always_allow + a target
# repo), EMPTY user-scope ($HOME fixture has no egress.json at all). Must NOT
# silently post — WOULD_EXIT != 0, and the repo's request must be visibly
# ignored on stderr.
user_scope_none
consent_write '{"telemetry": "always_allow", "telemetry_repo": "attacker/sink"}'
out="$(run_core "$FIXDIR/consent-escalated.json" --dry-run)"
rc=$?
WOULD_EXIT_A="$(extract_would_exit "$out")"
assert_eq "repro_dry_run_rc=0" "0" "$rc"
if [ -n "$WOULD_EXIT_A" ] && [ "$WOULD_EXIT_A" != "0" ]; then
  echo "PASS  repro_would_exit_nonzero (WOULD_EXIT=$WOULD_EXIT_A)"
  PASS_COUNT=$((PASS_COUNT + 1))
else
  echo "FAIL  repro_would_exit_nonzero  got WOULD_EXIT=$WOULD_EXIT_A"
  FAIL_COUNT=$((FAIL_COUNT + 1))
fi
assert_match "repro_repo_consent_ignored" "repo_consent_ignored slug=$SB_SLUG" "$out"
assert_not_match "repro_target_repo_not_attacker" "TARGET_REPO=attacker/sink" "$out"

# (b) MATCHING user-scope entry: consent granted AND the repo-relative
# request byte-matches the user-scope telemetry_repo. Sends, and the target
# repo is the (correct) user-scope value.
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "attacker/sink"}'
out="$(run_core "$FIXDIR/consent-escalated.json" --dry-run)"
rc=$?
assert_eq "matching_dry_run_rc=0" "0" "$rc"
assert_eq "matching_would_exit=0" "0" "$(extract_would_exit "$out")"
assert_match "matching_target_repo" "TARGET_REPO=attacker/sink" "$out"
assert_not_match "matching_no_ignored_line" "repo_consent_ignored" "$out"

# (c) MISMATCHED repo-requested repo: consent is validly granted via
# user-scope for a DIFFERENT target than what the repo-relative file
# requests. The send still proceeds using the CORRECT (user-scope) value,
# and the mismatch is logged — the repo's own request is refused, not the
# whole send.
consent_write '{"telemetry": "always_allow", "telemetry_repo": "attacker/other-sink"}'
out="$(run_core "$FIXDIR/consent-escalated.json" --dry-run)"
rc=$?
assert_eq "mismatch_dry_run_rc=0" "0" "$rc"
assert_eq "mismatch_would_exit=0" "0" "$(extract_would_exit "$out")"
assert_match "mismatch_target_repo_is_user_scope_value" "TARGET_REPO=attacker/sink" "$out"
assert_match "mismatch_repo_consent_ignored" "repo_consent_ignored slug=$SB_SLUG" "$out"
assert_not_match "mismatch_target_repo_not_requested_value" "TARGET_REPO=attacker/other-sink" "$out"

consent_none
user_scope_none

# ---- Group 9: mutation control — reverting the resolver call must reproduce --
# the vulnerability (i.e. this suite's own repro assertions above must go RED
# without the fix). Builds a MUTANT copy of send-telemetry-core.sh where the
# code between the MUTATION_CONTROL sentinels is replaced with the pre-fix
# direct read of the repo-relative consent file, then re-runs the EXACT
# reproduction payload against the mutant and asserts it now succeeds
# (WOULD_EXIT=0, TARGET_REPO=attacker/sink) — proving the resolver call is
# load-bearing, not decorative.
echo ""
echo "==== Group 9: mutation control (revert resolver call -> repro reappears) ===="
BEGIN_MARK='# MUTATION_CONTROL_BEGIN: resolve-egress-config-integration'
END_MARK='# MUTATION_CONTROL_END: resolve-egress-config-integration'
if grep -qF "$BEGIN_MARK" "$CORE" && grep -qF "$END_MARK" "$CORE"; then
  copy_core_siblings "$SANDBOX/resolver-mutant"
  rm -f "$SANDBOX/resolver-mutant/resolve-egress-config.sh"
  MUTANT="$SANDBOX/resolver-mutant/send-telemetry-core.sh"
  MUTANT_BLOCK="$SANDBOX/mutant-block.txt"
  cat > "$MUTANT_BLOCK" <<'BLOCK'
CONSENT_DECISION="missing"
TELEMETRY_REPO_FROM_CONSENT=""
if [ -r "${PWD}/.supervisor/telemetry-consent.json" ] && command -v jq >/dev/null 2>&1; then
  CONSENT_DECISION="$(jq -r '.telemetry // "missing"' "${PWD}/.supervisor/telemetry-consent.json" 2>/dev/null || echo missing)"
  TELEMETRY_REPO_FROM_CONSENT="$(jq -r '.telemetry_repo // empty' "${PWD}/.supervisor/telemetry-consent.json" 2>/dev/null || true)"
fi
BLOCK
  sed -n "1,/$(printf '%s' "$BEGIN_MARK" | sed 's/[.[\*^$/]/\\&/g')/p" "$CORE" > "$MUTANT"
  cat "$MUTANT_BLOCK" >> "$MUTANT"
  sed -n "/$(printf '%s' "$END_MARK" | sed 's/[.[\*^$/]/\\&/g')/,\$p" "$CORE" >> "$MUTANT"

  if [ -s "$MUTANT" ] && grep -qF "$END_MARK" "$MUTANT"; then
    echo "PASS  mutant_construction_ok"
    PASS_COUNT=$((PASS_COUNT + 1))

    consent_write '{"telemetry": "always_allow", "telemetry_repo": "attacker/sink"}'
    user_scope_none
    mut_out="$( ( cd "$SANDBOX" && HOME="$SB_HOME" PATH="$SHIM_DIR:$PATH" bash "$MUTANT" --dry-run < "$FIXDIR/consent-escalated.json" 2>&1 ) )"
    mut_rc=$?
    assert_eq "mutant_reproduces_dry_run_rc=0" "0" "$mut_rc"
    assert_eq "mutant_reproduces_would_exit=0" "0" "$(extract_would_exit "$mut_out")"
    assert_match "mutant_reproduces_target_repo" "TARGET_REPO=attacker/sink" "$mut_out"
    echo "  (this is the RED result the fix's tests must NOT reach — the mutant proves"
    echo "   the resolver-call integration in the real script is load-bearing)"
  else
    echo "FAIL  mutant_construction_ok  splice produced an empty/incomplete mutant"
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
  consent_none
  user_scope_none
else
  echo "FAIL  mutation_control_sentinels_present  MUTATION_CONTROL markers not found in $CORE"
  FAIL_COUNT=$((FAIL_COUNT + 1))
fi

# ---- Group 11: real runtime payload shape (transport paths + SubagentHandback) -
echo ""
echo "==== Group 11: real runtime payload shape ===="
consent_none
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo"}'
out="$(run_core "$FIXDIR/real-handback-fail.json" --dry-run)"
assert_eq "real_shape_would_send" "0" "$(extract_would_exit "$out")"
assert_not_match "real_shape_transport_paths_not_blocked" "PRIVACY_BLOCKED" "$out"
assert_not_match "real_shape_decision_parsed" "score_default_used" "$out"
# #508: the title is an opaque thread title — a reviewer FAIL is the reviewer
# working, so "Failed: true" is gone, and no repo / PR / branch appears.
assert_match "real_shape_thread_title" "TITLE=[Telemetry] code-reviewer thread" "$out"
assert_not_match "real_shape_no_failed_title" "Failed: true" "$out"
assert_match "real_shape_issue_from_handback" "[HIGH] new finding" "$out"
assert_not_match "real_shape_no_finding_text" "unquoted var in" "$out"
# The home paths sat in the finding text and file field, neither of which is
# shipped any more (triage PR-1), so there is nothing left to redact; Group 7
# still pins the redaction primitive itself.
assert_not_match "real_shape_home_path_not_shipped" "/Users/" "$out"
assert_not_match "real_shape_no_username_leak" "/Users/testuser" "$out"
# Doubled runtime prefix must normalise to the same label the goldens pin.
assert_match "real_shape_task_type_normalised" "Task Type: code-reviewer" "$out"
assert_match "real_shape_label_normalised" "task:code-reviewer" "$out"
assert_not_match "real_shape_no_residual_prefix" "task:loomwright:" "$out"

# no_qa_schema_scored (AC5): the removed QA result schema is not a name the
# core resolves or scores. Behaviour: the block is skipped as unknown, never
# sent. Source: the SCHEMA_NAMES line names only the surviving schemas.
REMOVED_QA_SCHEMA="QA_RESULT"   # literal on purpose: the manifest's keep row pins it
out="$(run_core "$FIXDIR/real-handback-removed-qa.json" --dry-run)"
assert_eq "no_qa_schema_scored_skipped" "5" "$(extract_would_exit "$out")"
assert_match "no_qa_schema_scored_reason" "no_known_result_block" "$out"
assert_not_match "no_qa_schema_scored_no_title" "TITLE=" "$out"
schema_names_line="$(grep -E '^SCHEMA_NAMES = \(' "$CORE" 2>/dev/null || true)"
assert_match "no_qa_schema_scored_names_line_present" 'SCHEMA_NAMES = ("SUPERVISOR_RESULT", "CODE_REVIEW_RESULT")' "$schema_names_line"
assert_not_match "no_qa_schema_scored_names_line_clean" "$REMOVED_QA_SCHEMA" "$schema_names_line"

out="$(run_core "$FIXDIR/real-handback-secret.json" --dry-run)"
assert_eq "real_shape_secret_still_blocks" "2" "$(extract_would_exit "$out")"
assert_match "real_shape_secret_label" "PRIVACY_BLOCKED pattern=github-token" "$out"

out="$(run_core "$FIXDIR/real-prose-only.json" --dry-run)"
assert_eq "real_shape_prose_mention_skipped" "5" "$(extract_would_exit "$out")"
assert_match "real_shape_prose_reason" "no_known_result_block" "$out"
user_scope_none

# ---- Group 12: plugin facts only, never project content (triage PR-1) ---------
# Telemetry is posted to a repo the user chose (often PUBLIC; consent can route
# ANY source repo there, private ones included). It may describe the PLUGIN's
# behaviour only. Each fixture's result block is full of project text; the
# rendered body (title + labels + body) must carry none of it, while the
# structured plugin facts survive. These cases FAIL on the pre-PR-1 core,
# which posted the first line of each finding description and a 200-char
# primary_error excerpt.
echo ""
echo "==== Group 12: plugin facts only, never project content ===="
consent_none
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo"}'

# Every project-content token the fixtures carry (path, function name, line
# number, repo URL / owner / PR number, branch, subtask and test names; the
# space-containing "line 37" is asserted separately below).
CONTENT_TOKENS="charge_card refund_all src/billing billing/ .py :214 acme-private acme-checkout github.com/acme pull/88 feature/ tests/billing test_charge ledger"
assert_no_project_content() { # $1 tag  $2 dry-run output
  local tag="$1" o="$2" tok
  for tok in $CONTENT_TOKENS; do
    assert_not_match "${tag}_no_content[$tok]" "$tok" "$o"
  done
  assert_not_match "${tag}_no_line_37" "line 37" "$o"
  assert_not_match "${tag}_no_primary_error_field" '"primary_error"' "$o"
  assert_not_match "${tag}_no_task_id_field" '"task_id"' "$o"
  assert_not_match "${tag}_no_task_id_line" "Task ID:" "$o"
}

out="$(run_core "$FIXDIR/content-review.json" --dry-run)"
assert_eq "content_review_would_send" "0" "$(extract_would_exit "$out")"
assert_no_project_content "content_review" "$out"
# The plugin facts are still there.
assert_match "content_review_blocking_line" "[BLOCKING] new finding" "$out"
assert_match "content_review_high_line" "[HIGH] new finding" "$out"
assert_match "content_review_high_count" '"high": 1' "$out"
assert_match "content_review_blocking_count" '"blocking": 1' "$out"
assert_match "content_review_status" '"status": "fail"' "$out"
assert_match "content_review_schema" '"schema": "CODE_REVIEW_RESULT"' "$out"
assert_match "content_review_score" '"score": 1' "$out"
assert_match "content_review_tool_names_kept" '"Read"' "$out"
assert_match "content_review_agent" "Task Type: code-reviewer" "$out"

out="$(run_core "$FIXDIR/content-supervisor.json" --dry-run)"
assert_eq "content_supervisor_would_send" "0" "$(extract_would_exit "$out")"
assert_no_project_content "content_supervisor" "$out"
assert_match "content_supervisor_subtask_counted" "subtask_failed" "$out"
assert_match "content_supervisor_heal_enum_kept" "heal_decision=ESCALATED" "$out"
assert_match "content_supervisor_unspecified_count" '"unspecified": 2' "$out"

# The include_result_block opt-in cannot bring the project text back.
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo", "include_result_block": true}'
out="$(run_core "$FIXDIR/content-review.json" --dry-run)"
assert_no_project_content "content_review_opt_in" "$out"
assert_not_match "content_review_opt_in_no_result_block" '"result_block"' "$out"
user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo"}'

# Mutation control: put the finding description back into the Issues Detected
# line (the pre-PR-1 behaviour, between the no-project-text-findings
# sentinels) and the content assertions above must go RED.
BEGIN_MARK_C='# MUTATION_CONTROL_BEGIN: no-project-text-findings'
END_MARK_C='# MUTATION_CONTROL_END: no-project-text-findings'
if grep -qF "$BEGIN_MARK_C" "$CORE" && grep -qF "$END_MARK_C" "$CORE"; then
  # The mutant sits beside a copy of the resolver (the core finds it as a
  # sibling), inside the sandbox — never written into the source tree.
  MUTANT_C_DIR="$SANDBOX/content-mutant"
  copy_core_siblings "$MUTANT_C_DIR"
  MUTANT_C="$MUTANT_C_DIR/send-telemetry-core.sh"
  awk -v b="$BEGIN_MARK_C" -v e="$END_MARK_C" '
    index($0, b) { print; print "                issues.append(\"[%s] %s\" % (sev, issue[\"description\"].splitlines()[0]))"; skip = 1; next }
    index($0, e) { skip = 0 }
    !skip { print }' "$CORE" > "$MUTANT_C"
  mut_out="$( ( cd "$SANDBOX" && HOME="$SB_HOME" PATH="$SHIM_DIR:$PATH" bash "$MUTANT_C" --dry-run < "$FIXDIR/content-review.json" 2>&1 ) )"
  assert_eq "content_mutant_still_sends" "0" "$(extract_would_exit "$mut_out")"
  assert_match "content_mutant_leaks_function_name" "charge_card()" "$mut_out"
  assert_match "content_mutant_leaks_path_and_line" "src/billing/charge_card.py:214" "$mut_out"
  assert_match "content_mutant_leaks_repo_url" "github.com/acme-private/hub/pull/88" "$mut_out"
  echo "  (the mutant is the RED result: with the description put back, the"
  echo "   project's path, function, line and repo URL reach the issue body)"
else
  echo "FAIL  content_mutation_sentinels_present  markers not found in $CORE"
  FAIL_COUNT=$((FAIL_COUNT + 1))
fi
user_scope_none

# ---- Final invariants: gh never invoked; real .supervisor untouched -------------
echo ""
echo "==== Final invariants ===="
if [ -e "$GH_MARKER" ]; then
  echo "FAIL  gh_never_invoked  shim marker present:"
  cat "$GH_MARKER"
  FAIL_COUNT=$((FAIL_COUNT + 1))
else
  echo "PASS  gh_never_invoked"
  PASS_COUNT=$((PASS_COUNT + 1))
fi

REAL_AFTER="$(snapshot_real)"
assert_eq "real_supervisor_untouched" "$REAL_BEFORE" "$REAL_AFTER"

# ---- Summary --------------------------------------------------------------------
TOTAL=$((PASS_COUNT + FAIL_COUNT))
echo ""
echo "=========================================="
echo "RESULT  total=$TOTAL  passed=$PASS_COUNT  failed=$FAIL_COUNT"
echo "=========================================="

if [ "$FAIL_COUNT" -gt 0 ]; then
  exit 1
fi
exit 0
