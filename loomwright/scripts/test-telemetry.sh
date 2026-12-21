#!/usr/bin/env bash
# test-telemetry.sh — Fixture-driven verification harness for send-telemetry-core.sh
#
# Subtask #4 of the GitHub Issues Telemetry System.
#
# WHAT THIS DOES
#   For each fixture in telemetry-fixtures/*.json, runs the core script with
#   --dry-run under three consent states (none / always_allow without repo /
#   always_allow with repo) and asserts the WOULD_EXIT line matches the
#   expected value documented in .supervisor/worker-summaries/subtask-2b.md.
#
#   It then layers on:
#     1. Determinism check  — one fixture, two runs, normalised diff = empty.
#     2. Privacy bait check — every fixture whose name starts with
#        'secrets-bait-' MUST yield WOULD_EXIT=2 in every consent state.
#     3. No-gh check         — --dry-run must never invoke `gh issue create`
#                              (asserted by absence of a 'gh issue create'
#                              line in the dry-run output).
#     4. Golden diff (optional) — if a golden file exists for a
#        fixture×state, normalise volatile fields and diff against it.
#     5. Wrapper redaction  — a scratch send-telemetry.sh beside a stub core
#                              must redact every GitHub token kind out of
#                              telemetry.log and still exit 0.
#
# REGENERATING GOLDENS
#   Run:  WRITE_GOLDENS=1 ./test-telemetry.sh
#   This (re)creates .golden.txt files from the current output rather than
#   diffing against them. Inspect the diffs in `git diff` before committing.
#
# ORDER-OF-OPERATIONS PIN (matches docs/TELEMETRY.md §Interest filter)
#   The canonical order is:
#     raw-privacy -> consent -> target-repo -> body-privacy -> interest -> dedup -> gh
#   This was REORDERED in heal iter 1 of v11.2.0 to close a loophole where a
#   healthy run (score>=5 + status=completed/PASS) whose payload contained a
#   secret would short-circuit on the interest filter (exit 5) without the
#   PRIVACY_BLOCKED audit-log entry firing first. Now privacy runs strictly
#   first in stage 1, then bash drives consent -> repo -> interest -> dedup.
#
#   Concretely:
#     supervisor-pass.json [none]            -> 3 (no_consent)        — was 5
#     supervisor-pass.json [allow_no_repo]   -> 4 (no_repo_configured) — was 5
#     supervisor-pass.json [allow_with_repo] -> 5 (filter_skipped)     — unchanged
#
#   The harness pins the new order via the order-of-operations test below
#   (asserts supervisor-pass.json [none] yields WOULD_EXIT=3, and that
#   secrets-bait fixtures still produce WOULD_EXIT=2 in every consent state
#   to prove privacy still runs first).
#
# EXIT
#   0 on full pass, 1 on any failure.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
set -o pipefail

# ---- Locate repo root + scripts dir ------------------------------------------
SCRIPT_PATH="${BASH_SOURCE[0]}"
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
CORE="$SCRIPT_DIR/send-telemetry-core.sh"
RESOLVER="$SCRIPT_DIR/resolve-egress-config.sh"
FIXTURES_DIR="$SCRIPT_DIR/telemetry-fixtures"
GOLDENS_DIR="$FIXTURES_DIR/golden"
WRITE_GOLDENS="${WRITE_GOLDENS:-0}"

# The env override for the target repo/webhook must not leak into the
# consent-matrix assertions (allow_no_repo must resolve exit=4, not
# env-resolved) — same hermeticity guard test-send-telemetry-core.sh and
# test-resolve-egress-config.sh use.
unset LOOMWRIGHT_TELEMETRY_REPO 2>/dev/null || true
unset LOOMWRIGHT_WEBHOOK_URL 2>/dev/null || true

mkdir -p "$GOLDENS_DIR" 2>/dev/null || true

if [ ! -x "$CORE" ]; then
  echo "FATAL  core script not found or not executable: $CORE" >&2
  exit 1
fi

if [ ! -f "$RESOLVER" ]; then
  echo "FATAL  resolve-egress-config.sh not found: $RESOLVER" >&2
  exit 1
fi

if [ ! -d "$FIXTURES_DIR" ]; then
  echo "FATAL  fixtures dir not found: $FIXTURES_DIR" >&2
  exit 1
fi

# ---- User-scope egress isolation (v15.87.0: consent + target-repo now -------
#      resolve EXCLUSIVELY through ~/.claude/loomwright/egress.json, keyed by
#      repo slug — red-team-hardening item 02). A repo-relative
#      .supervisor/telemetry-consent.json can now only ever REQUEST a target
#      repo (informational, never a grant), so this harness's original
#      approach of writing that repo-relative file directly to drive the
#      none/allow_no_repo/allow_with_repo matrix no longer has any effect on
#      consent — every fixture would resolve to "consent uninitialised"
#      (WOULD_EXIT=3) regardless of state, which was the CI regression this
#      fix addresses. Fixture setup below now writes the user-scope file
#      instead, under an isolated $HOME (mirroring test-send-telemetry-core.sh
#      / test-resolve-egress-config.sh's SB_HOME pattern — this harness must
#      never read/write the real operator's egress.json).
SB_HOME="$(mktemp -d 2>/dev/null)" || { echo "FATAL  mktemp failed" >&2; exit 1; }
SB_EGRESS="$SB_HOME/.claude/loomwright/egress.json"
mkdir -p "$SB_HOME/.claude/loomwright"
trap 'rm -rf "$SB_HOME" 2>/dev/null || true' EXIT INT TERM

# REPO_SLUG derivation depends only on `git remote get-url origin` under
# $REPO_ROOT (never on $HOME) — safe to resolve once, up front, with the
# ambient environment. This is a READ only; nothing is written to the real
# operator's egress.json by this call.
SLUG="$( (cd "$REPO_ROOT" && bash "$RESOLVER") | sed -nE 's/^REPO_SLUG=(.*)$/\1/p' )"
if [ -z "$SLUG" ]; then
  echo "FATAL  could not resolve REPO_SLUG for $REPO_ROOT (resolve-egress-config.sh printed none — is it a git repo?)" >&2
  exit 1
fi

# ---- Consent-state setters (user-scope egress.json, keyed by $SLUG) ---------
user_scope_write() { # $1 = JSON fragment for repos.$SLUG
  python3 -c '
import json, sys
frag = json.loads(sys.argv[1])
doc = {"schema_version": 1, "repos": {sys.argv[2]: frag}}
open(sys.argv[3], "w").write(json.dumps(doc))
' "$1" "$SLUG" "$SB_EGRESS"
}

set_state_none() {
  rm -f "$SB_EGRESS"
}

set_state_allow_no_repo() {
  user_scope_write '{"telemetry": "always_allow"}'
}

set_state_allow_with_repo() {
  user_scope_write '{"telemetry": "always_allow", "telemetry_repo": "example/repo"}'
}

# ---- Counters ---------------------------------------------------------------
PASS_COUNT=0
FAIL_COUNT=0
declare -a FAIL_LINES=()

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    echo "PASS  $label"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    local line="FAIL  $label  expected=$expected  actual=$actual"
    echo "$line"
    FAIL_LINES+=("$line")
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

assert_match() {
  # Pass when haystack contains needle.
  local label="$1" needle="$2" haystack="$3"
  if grep -qF -- "$needle" < <(printf '%s' "$haystack"); then
    echo "PASS  $label"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    local line="FAIL  $label  needle='$needle' not found"
    echo "$line"
    FAIL_LINES+=("$line")
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

assert_not_match() {
  local label="$1" needle="$2" haystack="$3"
  if ! grep -qF -- "$needle" < <(printf '%s' "$haystack"); then
    echo "PASS  $label"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    local line="FAIL  $label  unexpected '$needle' present"
    echo "$line"
    FAIL_LINES+=("$line")
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
}

# ---- Helpers -----------------------------------------------------------------
extract_would_exit() {
  printf '%s' "$1" | grep -E '^WOULD_EXIT=' | tail -1 | cut -d= -f2 | tr -d '[:space:]'
}

# Strip volatile lines for golden diff. We keep BODY content stable because
# the core is intentionally deterministic — no timestamps inside dry-run.
# We strip only safety-net patterns in case the core ever grows volatile output.
normalise_for_golden() {
  # Remove lines that contain runtime-varying tokens, and normalise the
  # additive plugin_version stamp (it tracks plugin.json's version, which bumps
  # every release — goldens must not break on a version bump).
  sed -E \
    -e '/^Generated: /d' \
    -e '/^Hash: /d' \
    -e '/^Timestamp: /d' \
    -e 's/"plugin_version": "[^"]*"/"plugin_version": "<NORMALISED>"/'
}

run_core_dry_run() {
  # Stdin = fixture JSON; stdout+stderr captured. Isolated $HOME (SB_HOME) so
  # consent/target-repo resolve from our fixture egress.json, never the real
  # operator's; $PWD pinned to $REPO_ROOT so REPO_SLUG resolution inside the
  # core matches the $SLUG this harness wrote the fixture under.
  local fixture="$1"
  ( cd "$REPO_ROOT" && HOME="$SB_HOME" bash "$CORE" --dry-run < "$fixture" 2>&1 )
}

# Expected-WOULD_EXIT matrix (post heal-iter-1 reorder).
# Authoritative source: docs/TELEMETRY.md §Interest filter — order is
# raw-privacy -> consent -> repo -> body-privacy -> interest -> dedup -> gh.
#
# Fixture                              | none | allow_no_repo | allow_with_repo
# -------------------------------------+------+---------------+----------------
# supervisor-pass.json                 |  3   |       4       |       5         (consent first; filter only fires once repo is resolved)
# supervisor-pass-lastmsg.json         |  3   |       4       |       5         (v14.2.1: result carried in REAL `last_assistant_message` field, not `result_block`)
# supervisor-escalated.json            |  3   |       4       |       0
# supervisor-escalated-yaml.json       |  3   |       4       |       0         (heal-iter-2: real agent YAML mapping form, not bullet form)
# secrets-bait-ghp.json                |  2   |       2       |       2         (privacy fail-closed in stage1, before consent)
# secrets-bait-gho.json                |  2   |       2       |       2         (GitHub OAuth token — same github-token row)
# secrets-bait-ghu.json                |  2   |       2       |       2         (GitHub user-to-server token — same github-token row)
# secrets-bait-ghs.json                |  2   |       2       |       2         (GitHub App installation token — same github-token row)
# secrets-bait-ghr.json                |  2   |       2       |       2         (GitHub refresh token — same github-token row)
# secrets-bait-github-pat.json         |  2   |       2       |       2         (fine-grained GitHub PAT — the github-pat row)
# secrets-bait-email.json              |  2   |       2       |       2         (privacy fail-closed in stage1, before consent)
# secrets-bait-lastmsg-ghp.json        |  2   |       2       |       2         (v14.2.1: secret in `last_assistant_message` still fails closed)
#
# v14.2.1 DISCRIMINATOR: the two *-lastmsg-* fixtures omit `result_block`
# entirely and carry the agent output in `last_assistant_message` (the field
# real Claude Code SubagentStop payloads actually populate). Under the pre-fix
# reader (which read only `.result_block`) `last_assistant_message` would be
# ignored → empty result text → schema `no_known_result_block` → WOULD_EXIT=5
# at EVERY consent state (and bait would short-circuit to 5 BEFORE the privacy
# scan, exposing the secret to a later POST). The expected values below
# (3/4/5 for pass, 2/2/2 for bait) therefore FAIL on the buggy reader and PASS
# only once `last_assistant_message` is honoured.
expected_would_exit() {
  local fixture_name="$1" state="$2"
  case "$fixture_name" in
    secrets-bait-*)
      printf '2\n'
      return
      ;;
  esac
  case "$fixture_name:$state" in
    supervisor-pass.json:none)             printf '3\n' ;;
    supervisor-pass.json:allow_no_repo)    printf '4\n' ;;
    supervisor-pass.json:allow_with_repo)  printf '5\n' ;;
    supervisor-pass-lastmsg.json:none)             printf '3\n' ;;
    supervisor-pass-lastmsg.json:allow_no_repo)    printf '4\n' ;;
    supervisor-pass-lastmsg.json:allow_with_repo)  printf '5\n' ;;
    supervisor-escalated.json:none)      printf '3\n' ;;
    supervisor-escalated.json:allow_no_repo) printf '4\n' ;;
    supervisor-escalated.json:allow_with_repo) printf '0\n' ;;
    supervisor-escalated-yaml.json:none)             printf '3\n' ;;
    supervisor-escalated-yaml.json:allow_no_repo)    printf '4\n' ;;
    supervisor-escalated-yaml.json:allow_with_repo)  printf '0\n' ;;
    code-review-fail.json:none)            printf '3\n' ;;
    code-review-fail.json:allow_no_repo)   printf '4\n' ;;
    code-review-fail.json:allow_with_repo) printf '0\n' ;;
    code-review-shuffled.json:none)            printf '3\n' ;;
    code-review-shuffled.json:allow_no_repo)   printf '4\n' ;;
    code-review-shuffled.json:allow_with_repo) printf '0\n' ;;
    *)
      # Unknown fixture — caller will note skip rather than assert.
      printf 'UNKNOWN\n'
      ;;
  esac
}

# ---- Discover fixtures -------------------------------------------------------
declare -a FIXTURES=()
shopt -s nullglob
for f in "$FIXTURES_DIR"/*.json; do
  FIXTURES+=("$f")
done
shopt -u nullglob

if [ "${#FIXTURES[@]}" -eq 0 ]; then
  echo "FATAL  no fixtures discovered in $FIXTURES_DIR" >&2
  exit 1
fi

echo "==== Fixture × consent-state matrix ===="
echo "Repo root: $REPO_ROOT"
echo "Core:      $CORE"
echo "Fixtures:  ${#FIXTURES[@]} discovered"
echo ""

# ---- Main matrix -------------------------------------------------------------
declare -a OBSERVED_MATRIX=()  # human-readable summary collected for the run

for fixture in "${FIXTURES[@]}"; do
  fname="$(basename "$fixture")"
  for state in none allow_no_repo allow_with_repo; do
    case "$state" in
      none)             set_state_none ;;
      allow_no_repo)    set_state_allow_no_repo ;;
      allow_with_repo)  set_state_allow_with_repo ;;
    esac

    output="$(run_core_dry_run "$fixture")"
    rc=$?
    actual_we="$(extract_would_exit "$output")"

    expected_we="$(expected_would_exit "$fname" "$state")"

    label="$fname [$state]"

    if [ "$expected_we" = "UNKNOWN" ]; then
      echo "SKIP  $label  (no expected WOULD_EXIT entry — observed=$actual_we rc=$rc)"
    else
      assert_eq "would_exit  $label" "$expected_we" "$actual_we"
    fi

    # The dry-run path itself must always exit 0 regardless of WOULD_EXIT,
    # so a non-zero rc here is an additional bug.
    assert_eq "dry_run_rc=0  $label" "0" "$rc"

    # No `gh issue create` invocation should appear in dry-run output.
    assert_not_match "no_gh_call  $label" "gh issue create" "$output"

    OBSERVED_MATRIX+=("$fname [$state] -> WOULD_EXIT=$actual_we (expected=$expected_we)")

    # Golden write/diff (only for state allow_with_repo on non-bait fixtures —
    # those produce stable BODY content; other states produce a 3-line dry-run
    # short form that's not worth diffing.)
    case "$fname" in
      secrets-bait-*) ;;  # bait fixtures never reach the body-print branch
      *)
        if [ "$state" = "allow_with_repo" ]; then
          golden_path="$GOLDENS_DIR/${fname%.json}__${state}.golden.txt"
          normalised="$(printf '%s' "$output" | normalise_for_golden)"
          if [ "$WRITE_GOLDENS" = "1" ]; then
            printf '%s' "$normalised" > "$golden_path"
            echo "WROTE  golden  $(basename "$golden_path")"
            PASS_COUNT=$((PASS_COUNT + 1))
          elif [ -f "$golden_path" ]; then
            golden_content="$(cat "$golden_path")"
            if [ "$normalised" = "$golden_content" ]; then
              echo "PASS  golden_diff  $(basename "$golden_path")"
              PASS_COUNT=$((PASS_COUNT + 1))
            else
              echo "FAIL  golden_diff  $(basename "$golden_path")"
              echo "----- diff (expected vs actual) -----"
              diff <(printf '%s' "$golden_content") <(printf '%s' "$normalised") || true
              echo "-------------------------------------"
              FAIL_LINES+=("FAIL  golden_diff  $(basename "$golden_path")")
              FAIL_COUNT=$((FAIL_COUNT + 1))
            fi
          else
            echo "INFO  no golden file yet for $(basename "$golden_path")  (run with WRITE_GOLDENS=1 to create)"
          fi
        fi
        ;;
    esac
  done
done

# ---- Determinism test --------------------------------------------------------
# Run the same fixture twice in identical state; output must be byte-identical.
echo ""
echo "==== Determinism ===="
DET_FIXTURE="$FIXTURES_DIR/supervisor-escalated.json"
if [ -f "$DET_FIXTURE" ]; then
  set_state_allow_with_repo
  out1="$(run_core_dry_run "$DET_FIXTURE" | normalise_for_golden)"
  out2="$(run_core_dry_run "$DET_FIXTURE" | normalise_for_golden)"
  if [ "$out1" = "$out2" ]; then
    echo "PASS  determinism  supervisor-escalated.json (allow_with_repo) — byte-identical across two runs"
    PASS_COUNT=$((PASS_COUNT + 1))
  else
    echo "FAIL  determinism  outputs differ"
    diff <(printf '%s' "$out1") <(printf '%s' "$out2") || true
    FAIL_LINES+=("FAIL  determinism  supervisor-escalated.json")
    FAIL_COUNT=$((FAIL_COUNT + 1))
  fi
else
  echo "SKIP  determinism  fixture missing: $DET_FIXTURE"
fi

# ---- Privacy bait test (already covered above, but assert at least one ran) --
echo ""
echo "==== Privacy bait coverage ===="
BAIT_COUNT=0
for fixture in "${FIXTURES[@]}"; do
  case "$(basename "$fixture")" in
    secrets-bait-*) BAIT_COUNT=$((BAIT_COUNT + 1)) ;;
  esac
done
if [ "$BAIT_COUNT" -ge 1 ]; then
  echo "PASS  bait_fixtures_present  count=$BAIT_COUNT"
  PASS_COUNT=$((PASS_COUNT + 1))
else
  echo "FAIL  bait_fixtures_present  expected>=1  actual=0"
  FAIL_LINES+=("FAIL  bait_fixtures_present")
  FAIL_COUNT=$((FAIL_COUNT + 1))
fi

# ---- Order-of-operations pin (canonical post-heal-iter-1 order) -------------
# Pins the DOCUMENTED order: raw-privacy -> consent -> repo -> body-privacy
# -> interest -> dedup. supervisor-pass.json with state=none must yield
# WOULD_EXIT=3 (consent missing — interest filter never reached). Privacy
# bait fixtures must still yield WOULD_EXIT=2 in state=none, proving raw
# privacy scan runs before consent so PRIVACY_BLOCKED is always logged on a
# healthy-but-leaky payload.
echo ""
echo "==== Order-of-operations pin (consent-before-interest, privacy-before-consent) ===="
set_state_none
out_pass="$(run_core_dry_run "$FIXTURES_DIR/supervisor-pass.json")"
we_pass="$(extract_would_exit "$out_pass")"
assert_eq "consent_before_interest_filter (supervisor-pass:none)" "3" "$we_pass"
assert_match "consent_uninitialised_marker (supervisor-pass:none)" "consent_uninitialised" "$out_pass"

if [ -f "$FIXTURES_DIR/secrets-bait-ghp.json" ]; then
  set_state_none
  out_bait="$(run_core_dry_run "$FIXTURES_DIR/secrets-bait-ghp.json")"
  we_bait="$(extract_would_exit "$out_bait")"
  assert_eq "raw_privacy_before_consent (secrets-bait-ghp:none)" "2" "$we_bait"
  assert_match "privacy_blocked_marker (secrets-bait-ghp:none)" "PRIVACY_BLOCKED" "$out_bait"
fi

# ---- Consent-denied marker test ---------------------------------------------
# When consent is exactly "no", core must emit `denied — skipped` on stderr
# (distinguishable from `consent_uninitialised` so the wrapper can suppress
# the pending notice for users who have already opted out).
echo ""
echo "==== Consent-denied marker (denied — skipped) ===="
DENIED_TMP="$(mktemp)"
user_scope_write '{"telemetry": "no"}'
out_denied="$(run_core_dry_run "$FIXTURES_DIR/supervisor-escalated.json" 2>"$DENIED_TMP" || true)"
# run_core_dry_run already merges stderr into stdout, so we re-run capturing
# stderr separately for assertions.
out_denied_full="$( ( cd "$REPO_ROOT" && HOME="$SB_HOME" bash "$CORE" --dry-run < "$FIXTURES_DIR/supervisor-escalated.json" 2>&1 || true ) )"
we_denied="$(extract_would_exit "$out_denied_full")"
assert_eq "consent_no_exit (supervisor-escalated:no)" "3" "$we_denied"
assert_match "denied_skipped_marker (supervisor-escalated:no)" "denied — skipped" "$out_denied_full"
assert_not_match "no_uninitialised_when_denied (supervisor-escalated:no)" "consent_uninitialised" "$out_denied_full"
rm -f "$DENIED_TMP"

# ---- Transcript-fallback test (v14.2.1) -------------------------------------
# When the SubagentStop payload carries NO inline result text (no
# last_assistant_message / result_block / output / agent_output), the core must
# fall back to reading the LAST assistant message out of the transcript JSONL —
# preferring the subagent-scoped `agent_transcript_path`, then the shared
# `transcript_path`. We synthesise a real on-disk transcript (absolute path, so
# os.path.exists resolves regardless of CWD) carrying an ESCALATED
# SUPERVISOR_RESULT and assert the core reaches the gh-send path (WOULD_EXIT=0
# at allow_with_repo) rather than short-circuiting on `no_known_result_block`.
echo ""
echo "==== Transcript fallback (no inline result text) ===="
TRANSCRIPT_TMPDIR="$(mktemp -d 2>/dev/null || echo "/tmp/telemetry-transcript-$$")"
mkdir -p "$TRANSCRIPT_TMPDIR" 2>/dev/null || true
set_state_allow_with_repo

# Build a transcript JSONL + two payloads (agent_transcript_path-only and
# transcript_path-only) via python3 to avoid bash JSON-escaping hazards.
python3 - "$TRANSCRIPT_TMPDIR" <<'PY'
import json, os, sys
d = sys.argv[1]
result_text = (
    "## SUPERVISOR_RESULT\n"
    "- schema_version: 1\n"
    "- task_id: fixture-transcript-fallback-task-0021\n"
    "- status: completed_with_escalation\n"
    "- heal_loop_ran: true\n"
    "- heal_decision: ESCALATED\n"
    "- heal_iterations: 3\n"
    "- heal_fixable_issues_fixed: 1\n"
    "- heal_remaining_issues: 2\n"
    "- subtasks_total: 2\n"
    "- subtasks_completed: 2\n"
    "- subtasks_failed: []\n"
    "- pr_url: https://github.com/example/repo/pull/77\n"
    "- summary: Result text recovered from the transcript JSONL fallback, not an inline field.\n"
)
transcript = os.path.join(d, "subagent.jsonl")
with open(transcript, "w", encoding="utf-8") as fh:
    # A couple of non-assistant / noise lines, then the real last assistant msg.
    fh.write(json.dumps({"type": "user", "message": {"role": "user", "content": "go"}}) + "\n")
    fh.write("this line is deliberately not valid json\n")
    fh.write(json.dumps({"type": "assistant", "message": {"role": "assistant", "content": [{"type": "text", "text": "intermediate, ignore me"}]}}) + "\n")
    fh.write(json.dumps({"type": "assistant", "message": {"role": "assistant", "content": [{"type": "text", "text": result_text}]}}) + "\n")

# Payload variant A: only agent_transcript_path (subagent-scoped) is present.
with open(os.path.join(d, "payload-agent-tp.json"), "w", encoding="utf-8") as fh:
    json.dump({
        "session_id": "fixture-sess-transcript-fallback-0021",
        "agent_type": "loomwright:supervisor-runner",
        "agent_transcript_path": transcript,
    }, fh)

# Payload variant B: only the shared transcript_path is present.
with open(os.path.join(d, "payload-shared-tp.json"), "w", encoding="utf-8") as fh:
    json.dump({
        "session_id": "fixture-sess-transcript-fallback-0021",
        "agent_type": "loomwright:supervisor-runner",
        "transcript_path": transcript,
    }, fh)
PY

for variant in payload-agent-tp payload-shared-tp; do
  out_tr="$(run_core_dry_run "$TRANSCRIPT_TMPDIR/$variant.json")"
  we_tr="$(extract_would_exit "$out_tr")"
  assert_eq "transcript_fallback would_exit ($variant)" "0" "$we_tr"
  assert_not_match "transcript_fallback schema_detected ($variant)" "no_known_result_block" "$out_tr"
  # Neither the summary sentence nor the task_id is in the body any more
  # (red-team-hardening item 08 dropped result_block; triage PR-1 "plugin
  # facts only" dropped task_id). Prove the fallback parsed THIS fixture's
  # transcript through the structured facts it alone yields: its status enum
  # and its exact score (completed_with_escalation base 5 - 0.25 x 2
  # remaining = 4.5, a value no other fixture here produces) — and that its
  # project text (task id, PR URL) stays out.
  assert_match "transcript_fallback status_from_transcript ($variant)" '"status": "completed_with_escalation"' "$out_tr"
  assert_match "transcript_fallback score_from_transcript ($variant)" '"score_float": 4.5' "$out_tr"
  assert_not_match "transcript_fallback no_task_id ($variant)" "fixture-transcript-fallback-task-0021" "$out_tr"
  assert_not_match "transcript_fallback no_pr_url ($variant)" "pull/77" "$out_tr"
done

rm -rf "$TRANSCRIPT_TMPDIR" 2>/dev/null || true

# ---- Plugin-version stamping (additive plugin_version in redacted payload) ---
# The core resolves the plugin version from its own manifest
# (scripts/../.claude-plugin/plugin.json) and stamps it into the redacted
# Raw Data JSON. Present case: manifest readable → real version (not
# "unknown"). Absent case: LOOMWRIGHT_PLUGIN_MANIFEST pointed at a
# nonexistent path → must degrade to "unknown" without changing exit
# behaviour. Additive only — schema_version stays 1.
echo ""
echo "==== Plugin-version stamping (raw_data plugin_version) ===="
set_state_allow_with_repo
out_ver="$(run_core_dry_run "$FIXTURES_DIR/supervisor-escalated.json")"
assert_match "plugin_version_key_present (supervisor-escalated:allow_with_repo)" '"plugin_version": "' "$out_ver"
assert_not_match "plugin_version_resolved_not_unknown (manifest readable)" '"plugin_version": "unknown"' "$out_ver"
# Unreadable manifest → "unknown" fallback; rc and WOULD_EXIT unchanged.
out_nover="$( ( cd "$REPO_ROOT" && HOME="$SB_HOME" LOOMWRIGHT_PLUGIN_MANIFEST="/nonexistent/plugin.json" bash "$CORE" --dry-run < "$FIXTURES_DIR/supervisor-escalated.json" 2>&1 ) )"
rc_nover=$?
assert_eq "plugin_version_absent_rc=0" "0" "$rc_nover"
assert_match "plugin_version_falls_back_to_unknown (manifest unreadable)" '"plugin_version": "unknown"' "$out_nover"
assert_eq "plugin_version_absent_would_exit_unchanged" "0" "$(extract_would_exit "$out_nover")"

# ---- Wrapper stderr redaction (send-telemetry.sh's `patterns`) ---------------
# The wrapper redacts the core's stderr before it reaches telemetry.log. A
# scratch copy of send-telemetry.sh runs beside a STUB send-telemetry-core.sh
# (the wrapper resolves the core from its own directory) that echoes one bait
# token per GitHub token kind to stderr. The log line must carry the redaction
# markers and none of the token values, and the wrapper must still exit 0.
# hermetic-test-env.sh (sourced above) unsets LOOMWRIGHT_HOST_MODE, so the copy
# — which has no host-mode.sh beside it — does not take its host-mode early
# exit; the log-line assertions below fail if it ever does.
echo ""
echo "==== Wrapper stderr redaction (GitHub token family) ===="
WRAP_DIR="$(mktemp -d 2>/dev/null)" || { echo "FATAL  mktemp failed" >&2; exit 1; }
WRAP_CWD="$WRAP_DIR/cwd"
mkdir -p "$WRAP_DIR/scripts" "$WRAP_CWD"
cp "$SCRIPT_DIR/send-telemetry.sh" "$WRAP_DIR/scripts/send-telemetry.sh"
WRAP_TOKENS="ghp_WRAPPERBAITCLASSIC0123456789 gho_WRAPPERBAITOAUTH0123456789ab ghu_WRAPPERBAITUSERTOSERVER01234 ghs_WRAPPERBAITINSTALL0123456789 ghr_WRAPPERBAITREFRESH0123456789 github_pat_WRAPPERBAITFINEGRAINED_0123456789"
cat > "$WRAP_DIR/scripts/send-telemetry-core.sh" <<'STUB'
#!/bin/sh
cat >/dev/null
echo "PRIVACY_BLOCKED stub-core echoed $WRAP_TOKENS" >&2
exit 2
STUB
chmod +x "$WRAP_DIR/scripts/send-telemetry-core.sh"
wrap_out="$( ( cd "$WRAP_CWD" && printf '%s' '{"session_id":"wrapper-redaction-test"}' \
  | HOME="$SB_HOME" WRAP_TOKENS="$WRAP_TOKENS" bash "$WRAP_DIR/scripts/send-telemetry.sh" 2>&1 ) )"
wrap_rc=$?
assert_eq "wrapper_redaction_rc=0" "0" "$wrap_rc"
assert_eq "wrapper_redaction_no_output" "" "$wrap_out"
wrap_log="$(cat "$WRAP_CWD/.supervisor/logs/telemetry.log" 2>/dev/null || true)"
assert_match "wrapper_redaction_log_line" "CORE_EXIT=2 SESSION=wrapper-redaction-test" "$wrap_log"
assert_match "wrapper_redaction_marker github-token" "[REDACTED:github-token]" "$wrap_log"
assert_match "wrapper_redaction_marker github-pat" "[REDACTED:github-pat]" "$wrap_log"
for tok in $WRAP_TOKENS; do
  assert_not_match "wrapper_redaction_token_absent ${tok%%WRAPPERBAIT*}" "$tok" "$wrap_log"
done
rm -rf "$WRAP_DIR" 2>/dev/null || true

# ---- Summary ----------------------------------------------------------------
TOTAL=$((PASS_COUNT + FAIL_COUNT))
echo ""
echo "=========================================="
echo "RESULT  total=$TOTAL  passed=$PASS_COUNT  failed=$FAIL_COUNT"
echo "=========================================="
echo ""
echo "==== Observed WOULD_EXIT matrix ===="
printf '  %s\n' "${OBSERVED_MATRIX[@]}"

if [ "$FAIL_COUNT" -gt 0 ]; then
  echo ""
  echo "==== Failures ===="
  printf '  %s\n' "${FAIL_LINES[@]}"
  exit 1
fi

exit 0
