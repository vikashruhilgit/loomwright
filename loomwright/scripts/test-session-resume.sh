#!/usr/bin/env bash
# test-session-resume.sh — self-tests for the no-house-rules NUDGE folded into
# session-resume.sh (rules enforcement slice #3b-ii). The nudge is an advisory,
# debounced, fail-safe line appended to the SessionStart `additionalContext`
# envelope when a plugin-active repo (.supervisor/ present) has NO applicable
# house rules — gated on the sibling read-rules.sh emitting EMPTY stdout (NOT on
# bare file presence), so it also fires for a store holding only INVALID rules.
#
# Runs session-resume.sh inside ISOLATED temp git repos (mktemp -d + git init) so
# it NEVER touches the real project state. The hook reads its `source` from stdin
# JSON and emits a JSON envelope on stdout; we feed a `resume` source and inspect
# `.hookSpecificOutput.additionalContext`. Mirrors the test-read-rules.sh harness
# convention. Exit 0 = all pass, 1 = any failure (auto-registered by ci.yml's
# test-*.sh glob).
#
# Covers cases (a)–(f):
#   (a) No valid rules (absent .agent/rules/) + resume ⇒ nudge line present ONCE.
#   (b) Store present but ALL rules invalid (reader emits empty) ⇒ nudge STILL
#       fires (proves it gates on reader OUTPUT, not file presence).
#   (c) Store with ≥1 VALID rule ⇒ NO nudge line.
#   (d) Debounce ⇒ nudge suppressed on an immediate re-run (marker fresh).
#   (e) .supervisor/-absent ⇒ no nudge (the bail is preserved, no crash).
#   (f) The script ALWAYS exits 0 in every case (asserted throughout).
#   (g) LOOMWRIGHT_RULES_NUDGE opt-out.
#   (h)–(m) The curation-cadence nudge and its dedicated `startup)` arm.
#   (n) System Twin store health reaches the resume digest (dark only).
#   (o)–(v) The STRANDED-BRIEF line on the startup arm (v15.64.0): fires on
#       startup via the offline reconciler (o); byte-identical when nothing is
#       stranded, incl. a captured origin/main baseline (p); no .supervisor/ +
#       opt-out + 24h debounce (q); the gate is NOT widened, asserted per item
#       (r); resume path unchanged (s); helpers reachable above the case —
#       static + dynamic + mutant (t); offline + four fail-safe degradations
#       (u); mutation control + ONE composed envelope (v).
#   (w)–(y) The ORPHANED-WORKTREES advisory section (v15.66.0): a sibling
#       worktree-audit.sh whose `report` prints one row ⇒ the section + row on
#       startup AND resume (w); report empty / sibling absent ⇒ startup cmp-equal
#       to the curation-only formula and no header on either arm, plus the
#       local-only origin/main resume baseline and a mutant that appends the
#       section unconditionally (x); header string deleted ⇒ (w) red (y).
#   (z9)-(z12) Section 5b, the STALE RUN LOCK advisory (red-team-hardening/06,
#       PR #253 review — previously untested): a `.supervisor/run.lock/meta`
#       fixture is written directly (never via run-lock.sh) covering the
#       reclaimable branch (dead pid, age >= 1800s) (z9), the possibly-live
#       branch via a genuinely alive pid ($$) with an old ts, proving liveness
#       gates the TTL the same way test-run-lock.sh case 11 does (z10), the
#       dead-pid-but-young-age non-reclaimable edge (z11), and no lock dir ⇒
#       no section at all (z12). (z13) a live but reused pid (pid_start
#       mismatch) reads (dead) + reclaimable — the verdict is run-lock.sh's own
#       `liveness`, never restated; an equal pid_start reads (alive).
#   (zg) a BOM/indented run-file title is still surfaced; the title ERE copy matches the helper's
#   (za)-(zf) /automate surfacing (automate-followups/32 Part A): resume prints the
#       merged-but-not-closed-out line (za); startup makes zero gh calls (zb); gh
#       absent/failing/hanging ⇒ `merge state unverified` (zc); ≤5 gh calls (zd); one
#       overall deadline across them, mutant-controlled (zh, automate-followups/36 A2); the
#       live-watcher line on both arms, never for a stale/recycled pid (ze); nothing
#       to report ⇒ nothing printed, with a mutation control (zf).
#   (bp1)-(bp7) the Background processes attention line (af/39g AC3, startup-arm block 6): one
#       orphaned registry entry ⇒ exactly ONE line on startup and resume (bp1), derived from the
#       sibling's own `summary --scan` line (bp2); a clean registry ⇒ no line and an empty startup
#       (bp3); an unavailable registry ⇒ no line, exit 0 (bp4); an unregistered look-alike counts,
#       a repo with no .supervisor/ stays silent (bp5); two gated mutation controls (bp6); 700 dead
#       entries beside the orphan ⇒ the same one line in under 5 s, and the hook prunes nothing (bp7).
#   (bn1)-(bn6) the backlog stamp nudge (parallel-automate/25, startup-arm block 7): one
#       merged_unstamped item ⇒ exactly the one line, marker = today (bn1); nothing to stamp ⇒
#       no line, byte-identical to the pinned pre-change arm (the nudge commit's parent; a named
#       SKIP in a clone without it, e.g. shallow), while the reader DID run (bn2); today's
#       marker ⇒ no reader call, yesterday's ⇒ the line + today's marker (bn3); a failing,
#       non-JSON or hung reader ⇒ no line, no marker, exit 0, plus the opt-out, an absent sibling
#       and no requirements tree (bn4); the four pin mutations, each gated (bn5); host mode with
#       no valid state dir (empty SR_STATE) ⇒ no reader call, no line, with a valid-state-dir
#       control and a gated mutant (bn6). (zb) above also carries a requirements tree (AC6).
#   (fn1)-(fn4) the follow-up nudge (dismissed-followups/01, startup-arm block 8): one follow-up
#       draft past the threshold ⇒ exactly followup-nudge's line (fn1); younger ⇒ zero bytes (fn2);
#       a hung reader ⇒ killed at LOOMWRIGHT_SR_FOLLOWUP_TIMEOUT, no line, rc 0 (fn3); the pin
#       mutation (the startup_arm_emit call deleted), gated (fn4).
#   (sb1)-(sb3) the startup size bound: all eight blocks firing with enough leftover worktrees to
#       pass 8000 characters ⇒ one envelope of at most 8000 (sb1); every one-line notice and the
#       stranded block in full, the follow-up line still last (sb2); only worktree rows dropped, from
#       the end, replaced by one "… and <k> more" line, plus a gated no-budget mutant (sb3).
#   (sb4)-(sb6) the size bound's edges: a bound (0, 100) too small for the leftover-worktrees heading,
#       its "… and <k> more" line and its trailer ⇒ no section, zero bytes (sb4); a bound that fits
#       exactly those three ⇒ heading + "… and 1 more" + trailer, one char less ⇒ zero bytes (sb5); the
#       other notices alone past 8000 (many live watcher markers) ⇒ at most 8000 characters ending
#       "... [truncated]" and no worktree section (sb6) — each with a gated mutant of the branch it pins.
#   (hl1)-(hl8) the run-start config check's side (config-integrity.sh, part 08a): the hooks-live marker
#       on every source as the FIRST write, surviving an early exit (hl1); a linked-worktree session's
#       marker in the primary's common dir, found by `check --project <primary>` (hl2); a repo with no
#       .supervisor/ stays without one, git status unchanged, stdout = the base commit's (hl3); a non-repo
#       dir, `.git/` and bad ids write nothing (hl4); host mode uses the same git-dir path and makes no D1
#       root (hl5); the 7-day prune keeps fresh markers and the caller's own (hl6); the drift advisory line
#       once per session on both arms, none when absent / matching / never-ran (hl7); a check past 3 s is
#       killed with no line (hl8) — each with gated mutants for the brief's pin mutations.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
# The process-registry seams are set per leg in (bp1)-(bp7) only; a caller's export must not point every
# other leg's hook run at a real registry or a stale snapshot.
unset LOOMWRIGHT_PROC_REGISTRY_DIR LOOMWRIGHT_PROC_PS_SNAPSHOT
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$SCRIPT_DIR/session-resume.sh"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

NUDGE_LINE="No committed house rules found — run \`/rules suggest\` to propose some, or \`/rules add\` to author."

# All temp dirs live under ONE root so a single trap reliably cleans everything.
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT" 2>/dev/null' EXIT
mktmp() { mktemp -d "$ROOT/d.XXXXXX"; }

# Isolated temp git repo (so the reader's `git rev-parse --show-toplevel` = it).
new_repo() {
  local r; r="$(mktmp)"
  ( cd "$r" && git init -q && git config user.email t@t && git config user.name t \
      && echo init > f && git add f && git commit -qm init ) >/dev/null 2>&1
  printf '%s' "$r"
}

# Give a repo the plugin-active marker directory (.supervisor/) that the hook
# requires past its bail.
make_plugin_active() { mkdir -p "$1/.supervisor"; }

# Write a *.json rule file under a repo's .agent/rules/. $1 repo $2 fname $3 json.
seed_rules_file() {
  local repo="$1" fname="$2" content="$3"
  mkdir -p "$repo/.agent/rules"
  printf '%s' "$content" > "$repo/.agent/rules/$fname"
}

# Run the hook inside a temp repo with a given `source`; capture the extracted
# additionalContext on stdout.
#
# The exit code is stashed in a FILE, not a shell variable: callers use
# `ctx="$(run_hook_ctx ...)"`, which runs this function inside a
# command-substitution SUBSHELL — any variable it assigns is discarded before
# the caller can read it, so a plain `RC=$?` here would make every exit-code
# assertion below silently vacuous. `lastrc` reads the real value back.
RCFILE="$ROOT/.last-rc"
printf '0' > "$RCFILE"
lastrc() { cat "$RCFILE" 2>/dev/null || printf '99'; }
run_hook_raw() {
  local repo="$1" src="$2" out rc
  out="$( cd "$repo" && printf '{"source":"%s"}' "$src" | bash "$HOOK" )"
  rc=$?
  printf '%s' "$rc" > "$RCFILE"
  printf '%s' "$out"
}
run_hook_ctx() {
  local out
  out="$(run_hook_raw "$1" "$2")"
  # Extract additionalContext (empty string if the envelope wasn't emitted).
  printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null || true
}

if ! command -v jq >/dev/null 2>&1; then
  echo "test-session-resume: jq absent on this host — session-resume.sh no-ops (exit 0). Skipping assertions."
  echo "RESULT: 0 passed, 0 failed (jq absent, vacuous)"
  exit 0
fi

# ============================================================================
echo "== (a) no valid rules (absent .agent/rules/) + resume ⇒ nudge present exactly once =="
RA="$(new_repo)"; make_plugin_active "$RA"
ctxA="$(run_hook_ctx "$RA" resume)"; rcA="$(lastrc)"
[ "$rcA" -eq 0 ] && ok "(a) exits 0" || no "(a) expected exit 0, got $rcA"
countA="$(printf '%s\n' "$ctxA" | grep -cF -- "$NUDGE_LINE")"
[ "$countA" -eq 1 ] && ok "(a) nudge line present exactly once" \
  || no "(a) expected nudge exactly once, got $countA occurrences"

# ============================================================================
echo "== (b) store present but ALL rules invalid ⇒ nudge STILL fires (gates on reader output) =="
RB="$(new_repo)"; make_plugin_active "$RB"
# An invalid rule the reader skips (missing the required `enforcement` field ⇒
# zero valid rules ⇒ reader emits EMPTY ⇒ nudge must still fire).
seed_rules_file "$RB" "allbad.json" '[
  {"id":"b-bad","category":"safety","statement":"missing enforcement field","check":null,"provenance":{"source":"test"}}
]'
ctxB="$(run_hook_ctx "$RB" resume)"; rcB="$(lastrc)"
[ "$rcB" -eq 0 ] && ok "(b) exits 0" || no "(b) expected exit 0, got $rcB"
if grep -qF -- "$NUDGE_LINE" < <(printf '%s\n' "$ctxB"); then
  ok "(b) nudge fires for an all-invalid store (proves reader-output gate, not file presence)"
else
  no "(b) nudge should fire when the store holds only invalid rules"
fi

# ============================================================================
echo "== (c) store with ≥1 VALID rule ⇒ NO nudge line =="
RC1="$(new_repo)"; make_plugin_active "$RC1"
seed_rules_file "$RC1" "good.json" '[
  {"id":"c-good","category":"safety","statement":"A valid house rule exists","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
ctxC="$(run_hook_ctx "$RC1" resume)"; rcC="$(lastrc)"
[ "$rcC" -eq 0 ] && ok "(c) exits 0" || no "(c) expected exit 0, got $rcC"
if grep -qF -- "$NUDGE_LINE" < <(printf '%s\n' "$ctxC"); then
  no "(c) nudge must NOT fire when ≥1 valid rule is present"
else
  ok "(c) no nudge when a valid rule is present"
fi

# ============================================================================
echo "== (d) debounce ⇒ nudge suppressed on an immediate re-run (marker fresh) =="
RD="$(new_repo)"; make_plugin_active "$RD"   # absent .agent/rules/ ⇒ empty reader ⇒ nudge eligible
ctxD1="$(run_hook_ctx "$RD" resume)"; rcD1="$(lastrc)"
ctxD2="$(run_hook_ctx "$RD" resume)"; rcD2="$(lastrc)"
[ "$rcD1" -eq 0 ] && [ "$rcD2" -eq 0 ] && ok "(d) both runs exit 0" \
  || no "(d) expected exit 0 on both runs ($rcD1/$rcD2)"
c1="$(printf '%s\n' "$ctxD1" | grep -cF -- "$NUDGE_LINE")"
c2="$(printf '%s\n' "$ctxD2" | grep -cF -- "$NUDGE_LINE")"
[ "$c1" -eq 1 ] && ok "(d) first run shows the nudge" || no "(d) first run should show nudge (got $c1)"
[ "$c2" -eq 0 ] && ok "(d) second (debounced) run suppresses the nudge" \
  || no "(d) second run should be debounced (got $c2)"
# Sanity: the debounce marker was written under .supervisor/.
[ -f "$RD/.supervisor/.rules-nudge-shown" ] && ok "(d) debounce marker written under .supervisor/" \
  || no "(d) expected debounce marker at .supervisor/.rules-nudge-shown"

# ============================================================================
echo "== (e) .supervisor/-absent ⇒ no nudge (bail preserved, no crash) =="
RE="$(new_repo)"   # NO make_plugin_active ⇒ no .supervisor/ ⇒ hook bails before nudge
ctxE="$(run_hook_ctx "$RE" resume)"; rcE="$(lastrc)"
[ "$rcE" -eq 0 ] && ok "(e) exits 0 with no .supervisor/" || no "(e) expected exit 0, got $rcE"
if grep -qF -- "$NUDGE_LINE" < <(printf '%s\n' "$ctxE"); then
  no "(e) nudge must NOT fire in a truly-fresh repo (no .supervisor/)"
else
  ok "(e) no nudge when .supervisor/ absent (bail preserved)"
fi

# ============================================================================
echo "== (f) ALWAYS exits 0 — and a 'startup' source never carries the HOUSE-RULES nudge =="
RF="$(new_repo)"; make_plugin_active "$RF"
# startup ⇒ the hook runs ONLY the curation-cadence arm (see (h)–(m) below) and
# exits; the house-rules nudge stays below the gate and must NOT appear. With no
# .supervisor/logs/ here nothing is pending either, so the output is empty.
outF="$( cd "$RF" && printf '{"source":"startup"}' | bash "$HOOK" )"; rcF=$?
[ "$rcF" -eq 0 ] && ok "(f) exits 0 on startup source" || no "(f) expected exit 0 on startup, got $rcF"
if grep -qF -- "$NUDGE_LINE" < <(printf '%s\n' "$outF"); then
  no "(f) startup source must not carry the house-rules nudge"
else
  ok "(f) startup source carries no house-rules nudge"
fi
[ -z "$outF" ] && ok "(f) startup with nothing pending emits nothing at all" \
  || no "(f) startup with nothing pending should be silent, got: $outF"
# Empty stdin ⇒ exit 0.
( printf '' | bash "$HOOK" ) >/dev/null 2>&1; rcFe=$?
[ "$rcFe" -eq 0 ] && ok "(f) exits 0 on empty stdin" || no "(f) expected exit 0 on empty stdin, got $rcFe"

# ============================================================================
echo "== (g) LOOMWRIGHT_RULES_NUDGE opt-out ⇒ nudge permanently silenced (nudge-eligible repo) =="
RG="$(new_repo)"; make_plugin_active "$RG"   # absent .agent/rules/ ⇒ nudge would otherwise fire
for optout in 0 off false no; do
  ctxG="$( cd "$RG" && LOOMWRIGHT_RULES_NUDGE="$optout" printf '{"source":"resume"}' | LOOMWRIGHT_RULES_NUDGE="$optout" bash "$HOOK" \
            | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null )"; rcG=$?
  [ "$rcG" -eq 0 ] && ok "(g) exits 0 with LOOMWRIGHT_RULES_NUDGE=$optout" \
    || no "(g) expected exit 0 with opt-out=$optout, got $rcG"
  if grep -qF -- "$NUDGE_LINE" < <(printf '%s\n' "$ctxG"); then
    no "(g) nudge must be silenced when LOOMWRIGHT_RULES_NUDGE=$optout"
  else
    ok "(g) opt-out=$optout suppresses the nudge"
  fi
done
# Control: the SAME repo with no opt-out DOES nudge (proves the suppression is the env var, not the repo).
ctxGc="$(run_hook_ctx "$RG" resume)"
if grep -qF -- "$NUDGE_LINE" < <(printf '%s\n' "$ctxGc"); then
  ok "(g) control — same repo nudges without the opt-out (marker was never stamped under opt-out)"
else
  no "(g) control — repo should nudge once the opt-out is removed"
fi

# ============================================================================
# Curation-cadence nudge groups (h)–(m).
#
# These exist because the obvious implementation of this feature provably never
# fires: `case "$SOURCE" in resume|clear|compact) ;; *) exit 0 ;; esac` bails on
# source=startup, and EVERY nudge test still passes if it only ever feeds
# {"source":"resume"}. Group (h) is the one that would catch that.
CURATION_MARK="**Past sessions to review:**"

# make_curation_pending <repo> — give a repo enough local corpus that the probe
# reports /dreaming and /insights as ready (thresholds lowered to 1 so the
# fixture stays small; the threshold plumbing itself is covered by
# test-curation-status.sh).
make_curation_pending() {
  local r="$1"
  mkdir -p "$r/.supervisor/logs"
  printf '%s' '{"curation":{"thresholds":{"dreaming":1,"insights":1}}}' > "$r/.supervisor/config.json"
  echo '{"event":"session_end"}' > "$r/.supervisor/logs/s1.jsonl"
  echo '{"event":"session_end"}' > "$r/.supervisor/logs/s2.jsonl"
  # Pin DISTINCT mtimes. The hook names its "latest" log with `ls -t`, and two
  # files written back to back can share an mtime (coarse filesystem timestamp
  # ticks), in which case `ls -t` falls back to name order — so one fresh repo
  # named s1.jsonl and the next s2.jsonl, and the byte-for-byte old-vs-new
  # comparisons ((p-b'), (x-b')) flaked (CI run 37255975885). Fixed, distinct
  # stamps make s2 the latest in every repo.
  touch -t 202601010000.00 "$r/.supervisor/logs/s1.jsonl"
  touch -t 202601010000.01 "$r/.supervisor/logs/s2.jsonl"
}

# Observability-probe tripwire fixture, shared by (i) and (r). VENDOR-COUPLING
# RATCHET (load-bearing): this test file sits AT its manifest allowance for the
# vendor tokens, and the three literals below are its ONLY occurrences — they
# are defined here ONCE and reached through these accessors from every group.
# Do NOT inline them again anywhere in this file.
#
# make_unreachable_telemetry_home <dir> — a HOME whose settings.json configures
# telemetry against an unreachable endpoint: if observability_probe ran at all
# it would curl, fire notify-desktop.sh, and stamp its own 24h marker.
make_unreachable_telemetry_home() {
  local h="$1"
  mkdir -p "$h/.claude"
  printf '%s' '{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"1","OTEL_EXPORTER_OTLP_ENDPOINT":"http://127.0.0.1:9/v1/traces"}}' \
    > "$h/.claude/settings.json"
}
# curl_shim_called_marker — the file the curl shim stamps when invoked.
curl_shim_called_marker() { printf '%s' "$ROOT/startup-called-curl"; }
# make_curl_shim — (re)creates the shim dir on stdout; clears the marker.
make_curl_shim() {
  local shim="$ROOT/shim-bin"; mkdir -p "$shim"
  rm -f "$shim/curl"
  cat > "$shim/curl" <<EOF
#!/bin/sh
: > "$(curl_shim_called_marker)"
exit 0
EOF
  chmod +x "$shim/curl"
  rm -f "$(curl_shim_called_marker)"
  printf '%s' "$shim"
}
# obs_warned_marker <fakehome> — PRINTS the observability probe's debounce path.
obs_warned_marker() { printf '%s/.claude/loomwright/observability/.last-warned' "$1"; }

# ---------------------------------------------------------------------------
echo "== (h) curation nudge FIRES on source=startup (and on resume) =="
test_curation_nudge_fires_on_startup() {
  local r ctx rc
  r="$(new_repo)"; make_plugin_active "$r"; make_curation_pending "$r"
  ctx="$(run_hook_ctx "$r" startup)"; rc="$(lastrc)"
  [ "$rc" -eq 0 ] && ok "(h) exits 0 on startup" || no "(h) expected exit 0 on startup, got $rc"
  if grep -qF -- "$CURATION_MARK" < <(printf '%s\n' "$ctx"); then
    ok "(h) curation nudge FIRES on source=startup (the case the shared gate bails on)"
  else
    no "(h) curation nudge did NOT fire on startup — the feature never reaches a fresh session"
  fi
  # ONE assertion per command, each pinning THAT command's own noun next to its
  # own count. A single shared pattern silently degrades into testing whichever
  # half still matches: the fixture makes BOTH halves ready, so a regression that
  # dropped the count from one line would sail through on the other's text.
  grep -qE '/dreaming [0-9]+ unreflected session log' < <(printf '%s\n' "$ctx") \
    && ok "(h) the /dreaming half of the startup line carries a real COUNT, not merely a date" \
    || no "(h) the /dreaming half of the startup line carries no count: $ctx"
  grep -qE '/insights [0-9]+ new session log' < <(printf '%s\n' "$ctx") \
    && ok "(h) the /insights half of the startup line carries a real COUNT, not merely a date" \
    || no "(h) the /insights half of the startup line carries no count: $ctx"
  # ...and the same line still fires on a resume source (a DIFFERENT repo, so the
  # 24h marker from the startup run above cannot mask it).
  local r2 ctx2 rc2
  r2="$(new_repo)"; make_plugin_active "$r2"; make_curation_pending "$r2"
  ctx2="$(run_hook_ctx "$r2" resume)"; rc2="$(lastrc)"
  [ "$rc2" -eq 0 ] && ok "(h) exits 0 on resume" || no "(h) expected exit 0 on resume, got $rc2"
  grep -qF -- "$CURATION_MARK" < <(printf '%s\n' "$ctx2") \
    && ok "(h) curation nudge also fires on source=resume" \
    || no "(h) curation nudge did not fire on resume"
}
test_curation_nudge_fires_on_startup

# ---------------------------------------------------------------------------
echo "== (i) startup emits the curation line and NOTHING ELSE (absence of each) =="
# Asserted as the ABSENCE of every other section, not as a two-item allow-list:
# guarding only some of the sections below must not be able to pass this.
test_startup_emits_nothing_else() {
  local r out fakehome shim rc probe
  r="$(new_repo)"; make_plugin_active "$r"; make_curation_pending "$r"
  # Populate exactly the state that makes every OTHER section of the hook
  # non-empty on this repo shape.
  mkdir -p "$r/.supervisor/jobs/in-progress" "$r/.supervisor/jobs/failed"
  echo "state tail" > "$r/.supervisor/state.md"
  echo "brief" > "$r/.supervisor/jobs/in-progress/j.md"
  echo "brief" > "$r/.supervisor/jobs/failed/f.md"

  # A HOME whose settings.json configures telemetry against an unreachable
  # endpoint: if observability_probe ran at all it would curl, fire
  # notify-desktop.sh, and stamp its own 24h marker. All three are asserted absent.
  fakehome="$ROOT/fakehome"; make_unreachable_telemetry_home "$fakehome"
  shim="$(make_curl_shim)"

  out="$( cd "$r" && printf '{"source":"startup"}' \
            | HOME="$fakehome" PATH="$shim:$PATH" bash "$HOOK" )"; rc=$?
  [ "$rc" -eq 0 ] && ok "(i) exits 0" || no "(i) expected exit 0, got $rc"

  grep -qF -- "$CURATION_MARK" < <(printf '%s\n' "$out") \
    && ok "(i) the curation line IS present (control — the absence checks below are not vacuous)" \
    || no "(i) control failed: the curation line is missing, so the absence checks prove nothing"

  for probe in "prior-session context" "Recovery hints" "In-progress briefs" "Recent failed briefs" "state.md" "notify-desktop.sh"; do
    if grep -qF -- "$probe" < <(printf '%s\n' "$out"); then
      no "(i) startup output must NOT contain '$probe'"
    else
      ok "(i) absent: '$probe'"
    fi
  done
  if grep -qF -- "$NUDGE_LINE" < <(printf '%s\n' "$out"); then
    no "(i) startup output must NOT contain the house-rules nudge"
  else
    ok "(i) absent: the house-rules nudge"
  fi
  [ ! -e "$(curl_shim_called_marker)" ] \
    && ok "(i) NO curl invocation on the startup path (observability probe never ran)" \
    || no "(i) startup invoked curl — a network call on every fresh session start"
  [ ! -e "$(obs_warned_marker "$fakehome")" ] \
    && ok "(i) NO observability marker written (the probe and its desktop notification never ran)" \
    || no "(i) the observability probe ran on the startup path"
}
test_startup_emits_nothing_else

# ---------------------------------------------------------------------------
echo "== (j) the startup arm's CWD-RELATIVE .supervisor/ gate (scope + discrimination) =="
# The shared `[ ! -d ".supervisor" ]` bail sits BELOW the case the startup arm
# exits from, so without its own check the nudge would fire in every directory
# the user opens.
#
# SCOPE HONESTY — what the first case does and does NOT prove. In a repo with no
# .supervisor/ ANYWHERE up to the git root, the assertion is also satisfied by
# curation-status.sh's own `[ -d "$SUP_DIR" ] || return 0` in cmd_nudge — a THIRD
# copy of the predicate, in a separate process. So this case pins the OUTCOME
# ("silent in a directory with no .supervisor/ anywhere up to the git root"), not
# the hook-side guard. It is kept because that outcome is the user-visible
# contract; the case below is what actually discriminates the guard.
test_startup_silent_without_supervisor_anywhere() {
  local r out rc
  r="$(new_repo)"   # deliberately NO make_plugin_active
  out="$(run_hook_raw "$r" startup)"; rc="$(lastrc)"
  [ "$rc" -eq 0 ] && ok "(j) exits 0 with no .supervisor/" || no "(j) expected exit 0, got $rc"
  [ -z "$out" ] && ok "(j) silent in a directory with no .supervisor/ anywhere up to the git root" \
    || no "(j) startup must be silent with no .supervisor/ up to the git root, got: $out"
  [ ! -e "$r/.supervisor" ] && ok "(j) the startup arm created no .supervisor/ of its own" \
    || no "(j) startup created a .supervisor/ directory"
}
test_startup_silent_without_supervisor_anywhere

# THE DISCRIMINATING CASE. The two guards resolve `.supervisor/` by DIFFERENT
# rules, and a subdirectory of a plugin-active repo is exactly where they
# disagree:
#   - session-resume.sh's gate is CWD-RELATIVE: `[ -d ".supervisor" ]`, false here.
#   - curation-status.sh walks up via `git rev-parse --show-toplevel`, so its own
#     `[ -d "$SUP_DIR" ]` finds the repo-root .supervisor/ and is TRUE — it would
#     happily produce a full nudge line.
# So with the hook-side guard removed, this fixture EMITS; with it present, it is
# silent. That is the semantic being pinned: the startup nudge is scoped to the
# directory Claude Code was actually opened in, not to the enclosing repo.
# Sub-fixture is deliberately given enough pending work to produce a line, so a
# silent result cannot be explained away as "nothing to say".
test_startup_silent_in_subdir_of_plugin_repo() {
  local r sub out rc ctl
  r="$(new_repo)"; make_plugin_active "$r"; make_curation_pending "$r"
  sub="$r/src/deep"
  mkdir -p "$sub"

  # Control: from the repo ROOT the same fixture DOES nudge — so the silence
  # below is attributable to the cwd, not to an empty corpus.
  ctl="$(run_hook_raw "$r" startup)"
  grep -qF -- "$CURATION_MARK" < <(printf '%s\n' "$ctl") \
    && ok "(j) control: the same fixture DOES nudge from the repo root" \
    || no "(j) control failed: fixture produced no nudge at the root, so the subdir case proves nothing"
  # Clear the debounce marker the control just stamped, or the subdir run would
  # be silent for the WRONG reason.
  rm -f "$r/.supervisor/.curation-nudge-shown"

  out="$(run_hook_raw "$sub" startup)"; rc="$(lastrc)"
  [ "$rc" -eq 0 ] && ok "(j) exits 0 from a subdirectory of a plugin-active repo" \
    || no "(j) expected exit 0 from a subdir, got $rc"
  if grep -qF -- "$CURATION_MARK" < <(printf '%s\n' "$out"); then
    no "(j) startup nudged from a SUBDIRECTORY — the cwd-relative .supervisor/ gate is gone (the probe's git-root fallback found the repo root)"
  else
    ok "(j) silent from a subdirectory of a plugin-active repo (cwd-relative gate holds)"
  fi
  [ ! -e "$sub/.supervisor" ] && ok "(j) no stray .supervisor/ created in the subdirectory" \
    || no "(j) startup created a .supervisor/ in the subdirectory"
  [ ! -e "$r/.supervisor/.curation-nudge-shown" ] \
    && ok "(j) the suppressed subdir run did NOT burn the repo's 24h debounce window" \
    || no "(j) the subdir run stamped the debounce marker despite emitting nothing"
}
test_startup_silent_in_subdir_of_plugin_repo

# ---------------------------------------------------------------------------
echo "== (k) the emitted line actually REACHES the model (real envelope, not a bare printf) =="
# session-resume.sh's own comment records that a bare top-level additionalContext
# is NOT recognized — it is dropped or shown as raw JSON. A bare `printf` would
# satisfy "the nudge fires" while never reaching the session.
test_startup_envelope_reaches_the_model() {
  local r out
  r="$(new_repo)"; make_plugin_active "$r"; make_curation_pending "$r"
  out="$(run_hook_raw "$r" startup)"
  if printf '%s' "$out" | jq -e . >/dev/null 2>&1; then
    ok "(k) startup stdout parses as JSON"
  else
    no "(k) startup stdout is not valid JSON: $out"
  fi
  [ "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.hookEventName // ""' 2>/dev/null)" = "SessionStart" ] \
    && ok "(k) .hookSpecificOutput.hookEventName == SessionStart" \
    || no "(k) missing/incorrect hookSpecificOutput.hookEventName"
  grep -qF -- "$CURATION_MARK" < <(printf '%s' "$out" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null) \
    && ok "(k) .hookSpecificOutput.additionalContext carries the curation line" \
    || no "(k) additionalContext does not carry the curation line"
  # A bare top-level additionalContext would be the failure mode; assert it is not that shape.
  [ "$(printf '%s' "$out" | jq -r 'has("additionalContext")' 2>/dev/null)" = "false" ] \
    && ok "(k) NOT a bare top-level additionalContext (the shape Claude Code drops)" \
    || no "(k) emitted a bare top-level additionalContext"
}
test_startup_envelope_reaches_the_model

# ---------------------------------------------------------------------------
echo "== (l) rules_nudge's firing surface is UNCHANGED by this work =="
# rules_nudge is a different shipped feature (v15.1.0 slice #3b-ii). It must stay
# below the gate: silent on startup, still firing on resume. Pinned so the
# curation work cannot silently move another feature's firing surface.
test_rules_nudge_surface_unchanged() {
  local r ctx_startup ctx_resume
  r="$(new_repo)"; make_plugin_active "$r"; make_curation_pending "$r"  # zero valid house rules
  ctx_startup="$(run_hook_ctx "$r" startup)"
  grep -qF -- "$NUDGE_LINE" < <(printf '%s\n' "$ctx_startup") \
    && no "(l) the house-rules nudge must NOT fire on startup" \
    || ok "(l) house-rules nudge does not fire on startup (surface unchanged)"
  local r2 ctx2
  r2="$(new_repo)"; make_plugin_active "$r2"; make_curation_pending "$r2"
  ctx2="$(run_hook_ctx "$r2" resume)"
  grep -qF -- "$NUDGE_LINE" < <(printf '%s\n' "$ctx2") \
    && ok "(l) house-rules nudge still fires on resume in the same repo shape" \
    || no "(l) house-rules nudge stopped firing on resume — its surface moved"
}
test_rules_nudge_surface_unchanged

# ---------------------------------------------------------------------------
echo "== (m) curation nudge: 24h debounce marker + LOOMWRIGHT_CURATION_NUDGE opt-out =="
test_curation_nudge_debounce_and_optout() {
  local r c1 c2 optout out rc r2
  r="$(new_repo)"; make_plugin_active "$r"; make_curation_pending "$r"
  c1="$(run_hook_ctx "$r" startup)"
  c2="$(run_hook_ctx "$r" startup)"
  grep -qF -- "$CURATION_MARK" < <(printf '%s\n' "$c1") \
    && ok "(m) first startup run shows the curation line" || no "(m) first run should show the line"
  [ -z "$c2" ] && ok "(m) second (debounced) run within 24h emits nothing" \
    || no "(m) second run should be debounced, got: $c2"
  [ -f "$r/.supervisor/.curation-nudge-shown" ] \
    && ok "(m) debounce marker written at .supervisor/.curation-nudge-shown" \
    || no "(m) expected the 24h marker at .supervisor/.curation-nudge-shown"

  local r2
  r2="$(new_repo)"; make_plugin_active "$r2"; make_curation_pending "$r2"
  for optout in 0 off false no; do
    out="$( cd "$r2" && printf '{"source":"startup"}' \
              | ( cd "$r2" && LOOMWRIGHT_CURATION_NUDGE="$optout" bash "$HOOK" ) )"; local rc=$?
    [ "$rc" -eq 0 ] && ok "(m) exits 0 with LOOMWRIGHT_CURATION_NUDGE=$optout" \
      || no "(m) expected exit 0 with opt-out=$optout, got $rc"
    [ -z "$out" ] && ok "(m) opt-out=$optout silences the curation nudge" \
      || no "(m) opt-out=$optout should silence the curation nudge, got: $out"
  done
  # Control: the same repo DOES nudge once the opt-out is removed (proving the
  # suppression was the env var, and that no marker was stamped under opt-out).
  out="$(run_hook_ctx "$r2" startup)"
  grep -qF -- "$CURATION_MARK" < <(printf '%s\n' "$out") \
    && ok "(m) control — same repo nudges once the opt-out is removed" \
    || no "(m) control — repo should nudge without the opt-out"
}
test_curation_nudge_debounce_and_optout

echo
# ============================================================================
echo "== (n) System Twin store health reaches the resume digest — dark only, never healthy =="
# WHY THIS SECTION EXISTS: on 2026-09-01 the twin read path had been 100% dark since 2026-08-12 —
# 21 stored contracts, every one dropped for want of provenance after a tree-wide `sed` rewrote
# their bodies outside the sole writer. Every gate was green throughout, because a total drop was
# recorded only in .supervisor/logs/twin.log and looked to consumers exactly like an empty store.
# This hook is the surface a human actually passes, so the dark state has to show up here.
SR_TWIN_WRITE="$(cd "$(dirname "$HOOK")" && pwd)/write-system-contract.sh"
if [ ! -r "$SR_TWIN_WRITE" ]; then
  no "(n) write-system-contract.sh not found next to the hook — this section would assert nothing"
else
  # -- healthy store: the section must NOT appear (a standing banner on a working store is noise,
  #    and noise is how a real warning gets ignored).
  RN1="$(new_repo)"; make_plugin_active "$RN1"
  ( cd "$RN1" && printf 'SYSTEM_CONTRACT hotel\nsubsystem: hotel\ninvariants: [hotel reads session_end events]\n' \
      | bash "$SR_TWIN_WRITE" --subsystem "hotel" --source "session:fixture-000n" ) >/dev/null 2>&1
  if [ ! -f "$RN1/.supervisor/twin/contracts/hotel.md" ]; then
    no "(n) SEED FAILED — no contract stored; the healthy/dark contrast below would be vacuous"
  else
    ctxN1="$(run_hook_ctx "$RN1" resume)"; rcN1="$(lastrc)"
    [ "$rcN1" -eq 0 ] && ok "(n1) exits 0 on a healthy twin store" || no "(n1) expected exit 0, got $rcN1"
    if grep -q 'System Twin contract store is' <<< "$ctxN1"; then
      no "(n1) a HEALTHY store emitted a twin-health section — the warning would become background noise"
    else
      ok "(n1) a healthy store emits no twin-health section"
    fi

    # -- the incident, reproduced: rewrite the stored body in place, outside the sole writer.
    ( cd "$RN1" && f=.supervisor/twin/contracts/hotel.md && sed 's/session_end/session_end_v2/' "$f" > "$f.x" && mv "$f.x" "$f" )
    ctxN2="$(run_hook_ctx "$RN1" resume)"; rcN2="$(lastrc)"
    [ "$rcN2" -eq 0 ] && ok "(n2) still exits 0 with a dark twin store — the probe cannot fail the hook" || no "(n2) expected exit 0, got $rcN2"
    grep -q 'System Twin contract store is DARK' <<< "$ctxN2" \
      && ok "(n2) a dark store DOES surface in the resume digest — the same input that produced (n1)'s silence" \
      || no "(n2) the dark store produced no section: $(tr '\n' ' ' <<< "$ctxN2" | cut -c1-200)"
    grep -q 'twin_store_status: dark' <<< "$ctxN2" \
      && ok "(n2) and quotes the machine-readable status line with its counts" || no "(n2) status line not quoted"
    grep -q 'reprovenance-twin-contracts.sh' <<< "$ctxN2" \
      && ok "(n2) and names the sanctioned repair path rather than leaving the reader to find it" || no "(n2) repair path not named"
    grep -q 'do NOT weaken it' <<< "$ctxN2" \
      && ok "(n2) and says explicitly that the gate is not the thing to change" || no "(n2) the do-not-weaken warning is missing"
  fi

  # -- DEGRADED: one verified contract alongside one dropped. Its own branch in the hook's case
  #    statement, so it needs its own fixture — (n2) proves nothing about it, and a text branch
  #    with no test is how the repair path goes missing from the one message that needed it.
  RN4="$(new_repo)"; make_plugin_active "$RN4"
  ( cd "$RN4" \
    && printf 'SYSTEM_CONTRACT india\nsubsystem: india\ninvariants: [india reads session logs]\n'      | bash "$SR_TWIN_WRITE" --subsystem "india" --source "session:fixture-000n" \
    && printf 'SYSTEM_CONTRACT juliet\nsubsystem: juliet\ninvariants: [juliet renders dashboards]\n' | bash "$SR_TWIN_WRITE" --subsystem "juliet" --source "session:fixture-000n" ) >/dev/null 2>&1
  if [ ! -f "$RN4/.supervisor/twin/contracts/india.md" ] || [ ! -f "$RN4/.supervisor/twin/contracts/juliet.md" ]; then
    no "(n4) SEED FAILED — need two stored contracts to darken exactly one; this case would assert nothing"
  else
    ( cd "$RN4" && f=.supervisor/twin/contracts/juliet.md && sed 's/renders/draws/' "$f" > "$f.x" && mv "$f.x" "$f" )
    ctxN4="$(run_hook_ctx "$RN4" resume)"; rcN4="$(lastrc)"
    [ "$rcN4" -eq 0 ] && ok "(n4) exits 0 on a degraded twin store" || no "(n4) expected exit 0, got $rcN4"
    grep -q 'System Twin contract store is DEGRADED' <<< "$ctxN4" \
      && ok "(n4) a PARTIALLY dropped store renders the DEGRADED branch, not the DARK one" \
      || no "(n4) degraded branch not rendered: $(tr '\n' ' ' <<< "$ctxN4" | cut -c1-200)"
    grep -q 'DARK' <<< "$ctxN4" && no "(n4) a degraded store was reported as DARK — the two branches are not discriminating" || ok "(n4) and does NOT claim the store is dark"
    grep -q 'twin_store_status: degraded (emitted 1, dropped 1, stored 2)' <<< "$ctxN4" \
      && ok "(n4) and quotes the real counts (1 served, 1 withheld)" || no "(n4) degraded counts missing/wrong: $(grep -o 'twin_store_status[^\`]*' <<< "$ctxN4" | head -1)"
    grep -q 'reprovenance-twin-contracts.sh' <<< "$ctxN4" \
      && ok "(n4) and still names the repair path — the branch a reader is most likely to skim" || no "(n4) degraded branch omits the repair path"
  fi

  # -- a repo with NO twin store at all must be byte-for-byte unaffected: this is the state the
  #    dark store was indistinguishable from, so it is the control that keeps (n2) honest.
  RN3="$(new_repo)"; make_plugin_active "$RN3"
  ctxN3="$(run_hook_ctx "$RN3" resume)"
  if grep -q 'System Twin contract store is' <<< "$ctxN3"; then
    no "(n3) a repo with no twin store emitted a twin-health section"
  else
    ok "(n3) a repo with no twin store is untouched — the probe costs one glob and says nothing"
  fi
fi

echo
# ============================================================================
# Stranded-brief line on the STARTUP arm — groups (o)–(v) (v15.64.0).
#
# WHY: on 2026-09-05 a merged brief sat in .supervisor/jobs/in-progress/ for five
# days because the reconciler fired only on resume|clear|compact — the session
# WITH prior context — and every fresh session was silent. The startup arm now
# composes the stranded line with the curation line into ONE envelope, and the
# groups below pin each obligation the header's SEAM NOTE names.
STRANDED_MARK="**Finished work still filed as in progress:**"
STRANDED_BRIEF_LINE="**Finished work still filed as in progress:** .supervisor/jobs/in-progress/b.md"
# The W6 trailer up to the reconciler path (which differs per copied-hook dir).
STRANDED_TRAILER="Do not resume these: their work is done, but the job file was never moved to .supervisor/jobs/done/. Move it with: \`bash "
STRANDED_MARKER=".supervisor/.stranded-nudge-shown"
SECTION1_STRANDED_HDR="### Stranded briefs — lifecycle move never ran (NOT resumable)"
SECTION1_UNVERIFIED_HDR="### In-progress briefs (state UNVERIFIED — reconciler unavailable)"

# make_stranded_fixture <repo> — requirement stamped done + a brief pointing at
# it ⇒ reconcile-jobs.sh classifies `stranded_closed` (the same load-bearing
# shape as test-reconcile-jobs.sh case 3; this one is additionally `git init`'d
# by new_repo, which the reconciler does not need). $2 overrides the stamp so the
# same shape yields `unknown` (pending) for the unknown-only fixture.
make_stranded_fixture() {
  local r="$1" stamp="${2:-done}"
  mkdir -p "$r/.supervisor/requirements" "$r/.supervisor/jobs/in-progress"
  printf '# req\n\n## Status: %s\n' "$stamp" > "$r/.supervisor/requirements/req.md"
  printf '# Supervisor Job: b\n\n## Environment\n- **Source requirement:** .supervisor/requirements/req.md\n' \
    > "$r/.supervisor/jobs/in-progress/b.md"
}
make_unknown_only_fixture() { make_stranded_fixture "$1" pending; }

# Two copied-hook shapes, deliberately distinct:
#   copy_hook_sparse <dir> — the hook ALONE. Every sibling absent (curation line
#     empty, reconciler absent unless the group places its own stub). For the
#     fail-safe groups.
#   copy_hook_full <dir>   — the hook + the REAL siblings curation-status.sh,
#     reconcile-jobs.sh AND brief-pointer.sh, so ONLY the hook body differs from
#     production. For the MUTANT groups: reconcile-jobs.sh sources brief-pointer.sh
#     from its own dirname and stubs the pointer readers to `return 1` when it is
#     absent, so a reconciler copied alone classifies EVERY brief `unknown` — a
#     red mutant would then be red for the wrong reason.
copy_hook_sparse() { cp "$HOOK" "$1/session-resume.sh"; }
copy_hook_full() {
  copy_hook_sparse "$1"
  cp "$SCRIPT_DIR/curation-status.sh" "$SCRIPT_DIR/reconcile-jobs.sh" "$SCRIPT_DIR/brief-pointer.sh" \
    "$SCRIPT_DIR/resolve-base-branch.sh" "$1/"   # reconcile-jobs.sh's base comes from its sibling resolver
}
# run_alt_hook_raw <hook> <repo> <src> [env assignments...] — like run_hook_raw
# but for a copied hook; stderr is captured to ERRFILE, rc to RCFILE.
ERRFILE="$ROOT/.last-err"
lasterr() { cat "$ERRFILE" 2>/dev/null; }
run_alt_hook_raw() {
  local hook="$1" repo="$2" src="$3" out rc
  shift 3
  out="$( cd "$repo" && printf '{"source":"%s"}' "$src" | env "$@" bash "$hook" 2>"$ERRFILE" )"
  rc=$?
  printf '%s' "$rc" > "$RCFILE"
  printf '%s' "$out"
}
ctx_of() { printf '%s' "$1" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null || true; }
json_docs() { printf '%s' "$1" | jq -s 'length' 2>/dev/null || printf '0'; }

# gate_mutant <original> <mutant> <label> — every mutant is gated BEFORE its red
# is trusted (lesson from PR #208): non-empty, byte-different, `bash -n` clean.
# Returns 1 if any gate fails so the caller can skip the assertions that depend
# on it rather than count a broken mutant as a targeted revert.
gate_mutant() {
  local orig="$1" mut="$2" label="$3" okk=1
  [ -s "$mut" ] && ok "$label mutant is non-empty" || { no "$label mutant is EMPTY"; okk=0; }
  if cmp -s "$orig" "$mut"; then no "$label mutant is byte-identical to the original"; okk=0
  else ok "$label mutant is byte-different from the original"; fi
  bash -n "$mut" 2>/dev/null && ok "$label mutant parses (bash -n)" || { no "$label mutant does not parse"; okk=0; }
  [ "$okk" -eq 1 ]
}

# The pre-change arm's EXACT formula for a curation-only startup, computed
# independently of the hook. Mirrors the hook's `line="$(…)"` capture (which
# strips the trailing newline curation-status.sh prints) — piping the probe
# straight into jq would keep that newline and cmp-FAIL against the UNCHANGED
# hook. Run BEFORE the hook on the same repo (the probe stamps nothing; the hook
# stamps the debounce marker on first emit).
expected_curation_only_envelope() {
  local r="$1"
  ( cd "$r" && printf '%s' "$(bash "$SCRIPT_DIR/curation-status.sh" nudge 2>/dev/null)" \
      | { iconv -c -f UTF-8 -t UTF-8 2>/dev/null || cat; } \
      | jq -Rs '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:.}}' )
}

# ---------------------------------------------------------------------------
echo "== (o) the stranded line FIRES on source=startup — ONE envelope, parsed field =="
test_stranded_fires_on_startup() {
  local r out rc ctx
  r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"
  out="$(run_hook_raw "$r" startup)"; rc="$(lastrc)"
  [ "$rc" -eq 0 ] && ok "(o) exits 0" || no "(o) expected exit 0, got $rc"
  [ "$(json_docs "$out")" = "1" ] \
    && ok "(o) stdout is exactly ONE JSON document (jq -s length == 1; jq -e alone accepts a stream)" \
    || no "(o) stdout is not exactly one JSON document: $(json_docs "$out") — $out"
  [ "$(printf '%s' "$out" | jq -r '.hookSpecificOutput.hookEventName // ""' 2>/dev/null)" = "SessionStart" ] \
    && ok "(o) hookEventName == SessionStart" || no "(o) hookEventName missing/wrong"
  ctx="$(ctx_of "$out")"
  grep -qF -- "$STRANDED_BRIEF_LINE" <<< "$ctx" \
    && ok "(o) additionalContext names the stranded brief" \
    || no "(o) additionalContext lacks '$STRANDED_BRIEF_LINE': $ctx"
  grep -qF -- "stamped" <<< "$ctx" \
    && ok "(o) additionalContext carries the porcelain row's evidence ('stamped')" \
    || no "(o) evidence substring 'stamped' missing: $ctx"
  grep -qF -- "--repair" <<< "$ctx" \
    && ok "(o) additionalContext carries the --repair trailer" \
    || no "(o) --repair trailer missing: $ctx"
  grep -qF -- "$STRANDED_TRAILER" <<< "$ctx" \
    && ok "(o) the trailer says not to resume them and how to move the job file" \
    || no "(o) trailer wording missing ('$STRANDED_TRAILER'): $ctx"
}
test_stranded_fires_on_startup

# ---------------------------------------------------------------------------
echo "== (p) byte-identical when nothing is stranded: (a) empty (b) curation-only cmp (c) unknown-only =="
test_stranded_byte_identical_when_none() {
  local ra rb rc1 outa outb outc expf gotf rcx
  # (a) nothing pending at all ⇒ ZERO bytes.
  ra="$(new_repo)"; make_plugin_active "$ra"
  outa="$(run_hook_raw "$ra" startup)"; rcx="$(lastrc)"
  [ "$rcx" -eq 0 ] && [ -z "$outa" ] && ok "(p-a) no briefs + no curation ⇒ zero bytes, rc 0" \
    || no "(p-a) expected zero bytes rc 0, got rc=$rcx out=$outa"
  [ ! -e "$ra/$STRANDED_MARKER" ] && ok "(p-a) no stranded marker written" || no "(p-a) stranded marker written on a silent run"

  # (b) curation pending, no briefs ⇒ cmp-identical to the pre-change formula.
  rb="$(new_repo)"; make_plugin_active "$rb"; make_curation_pending "$rb"
  expf="$ROOT/p-expected.json"; gotf="$ROOT/p-got.json"
  expected_curation_only_envelope "$rb" > "$expf"
  ( cd "$rb" && printf '{"source":"startup"}' | bash "$HOOK" ) > "$gotf"; rcx=$?
  [ "$rcx" -eq 0 ] && ok "(p-b) exits 0" || no "(p-b) expected exit 0, got $rcx"
  [ -s "$expf" ] && [ -s "$gotf" ] && ok "(p-b) both the expected and the actual envelope are non-empty" \
    || no "(p-b) a silent pair would be a false match: expected=$(wc -c < "$expf") got=$(wc -c < "$gotf")"
  if cmp -s "$expf" "$gotf"; then ok "(p-b) curation-only startup is cmp-identical to the pre-change formula"
  else no "(p-b) curation-only startup DIFFERS from the pre-change formula"; diff "$expf" "$gotf" | head -5; fi
  [ ! -e "$rb/$STRANDED_MARKER" ] && ok "(p-b) no stranded marker written" || no "(p-b) stranded marker written with nothing stranded"

  # (b') true captured baseline: origin/main's hook next to the real siblings,
  # each hook on its OWN fresh curation-pending repo (the first emit stamps the
  # curation marker, so a second run on the same repo is a false-green empty).
  local old="$ROOT/baseline"; mkdir -p "$old"
  local giterr="$ROOT/baseline.giterr" oldout newout ro rn
  if git -C "$SCRIPT_DIR/../.." show origin/main:loomwright/scripts/session-resume.sh > "$old/session-resume.sh" 2>"$giterr" \
     && [ -s "$old/session-resume.sh" ]; then
    cp "$SCRIPT_DIR/curation-status.sh" "$SCRIPT_DIR/reconcile-jobs.sh" "$SCRIPT_DIR/brief-pointer.sh" "$old/"
    ro="$(new_repo)"; make_plugin_active "$ro"; make_curation_pending "$ro"
    rn="$(new_repo)"; make_plugin_active "$rn"; make_curation_pending "$rn"
    oldout="$(run_alt_hook_raw "$old/session-resume.sh" "$ro" startup)"
    newout="$(run_hook_raw "$rn" startup)"
    if [ -n "$oldout" ] && [ -n "$newout" ]; then
      ok "(p-b') baseline and current both emitted (a silent pair is not a match)"
      printf '%s' "$oldout" > "$ROOT/p-old.json"; printf '%s' "$newout" > "$ROOT/p-new.json"
      cmp -s "$ROOT/p-old.json" "$ROOT/p-new.json" \
        && ok "(p-b') curation-only startup is cmp-identical to the captured origin/main hook" \
        || no "(p-b') curation-only startup DIFFERS from the captured origin/main hook"
    else
      no "(p-b') a silent pair: old=${#oldout} new=${#newout} bytes"
    fi
  else
    echo "  skipped: origin/main unavailable ($(tr '\n' ' ' < "$giterr" | cut -c1-160))"
  fi

  # (c) unknown-only: brief present, requirement NOT stamped ⇒ silent on startup.
  rc1="$(new_repo)"; make_plugin_active "$rc1"; make_unknown_only_fixture "$rc1"
  outc="$(run_hook_raw "$rc1" startup)"; rcx="$(lastrc)"
  [ "$rcx" -eq 0 ] && [ -z "$outc" ] && ok "(p-c) unknown-only fixture ⇒ zero bytes on startup (unknown is NOT reported there)" \
    || no "(p-c) unknown-only fixture should be silent on startup, got rc=$rcx out=$outc"
  [ ! -e "$rc1/$STRANDED_MARKER" ] && ok "(p-c) no stranded marker written" || no "(p-c) stranded marker written for an unknown-only repo"
}
test_stranded_byte_identical_when_none

# ---------------------------------------------------------------------------
echo "== (q) no .supervisor/ ⇒ silent; LOOMWRIGHT_STRANDED_NUDGE opt-out; 24h debounce =="
test_stranded_gate_optout_debounce() {
  local r out rc optout r2 c1 c2 c3
  # AC-3: the fixture FILES with no .supervisor/ directory around them.
  r="$(new_repo)"
  mkdir -p "$r/jobs/in-progress"
  printf '# Supervisor Job: b\n\n- **Source requirement:** .supervisor/requirements/req.md\n' > "$r/jobs/in-progress/b.md"
  rm -rf "$r/.supervisor"
  out="$(run_hook_raw "$r" startup)"; rc="$(lastrc)"
  [ "$rc" -eq 0 ] && [ -z "$out" ] && ok "(q) no .supervisor/ ⇒ zero bytes, rc 0 (the helper's OWN gate, above the shared bail)" \
    || no "(q) expected silence with no .supervisor/, got rc=$rc out=$out"
  [ ! -e "$r/.supervisor" ] && ok "(q) created no .supervisor/ of its own" || no "(q) created a .supervisor/"

  # AC-9(a): opt-out values silence and stamp nothing.
  r2="$(new_repo)"; make_plugin_active "$r2"; make_stranded_fixture "$r2"
  for optout in 0 off false no; do
    out="$( cd "$r2" && printf '{"source":"startup"}' | LOOMWRIGHT_STRANDED_NUDGE="$optout" bash "$HOOK" )"; rc=$?
    [ "$rc" -eq 0 ] && [ -z "$out" ] && ok "(q) LOOMWRIGHT_STRANDED_NUDGE=$optout ⇒ silent, rc 0" \
      || no "(q) opt-out=$optout should silence, got rc=$rc out=$out"
    [ ! -e "$r2/$STRANDED_MARKER" ] && ok "(q) opt-out=$optout stamped no marker" || no "(q) opt-out=$optout stamped the marker"
  done
  # AC-9(b): control — first sighting is never suppressed; marker now exists.
  c1="$(run_hook_ctx "$r2" startup)"
  grep -qF -- "$STRANDED_MARK" <<< "$c1" \
    && ok "(q) control — same repo emits the line without the opt-out (first sighting never suppressed)" \
    || no "(q) control — repo should emit once the opt-out is removed: $c1"
  [ -f "$r2/$STRANDED_MARKER" ] && ok "(q) marker $STRANDED_MARKER now exists" || no "(q) marker missing after an emit"
  # AC-9(c): immediate second run is debounced.
  c2="$(run_hook_raw "$r2" startup)"
  [ -z "$c2" ] && ok "(q) immediate second run emits nothing (24h debounce)" || no "(q) second run should be debounced: $c2"
  # AC-9(d): age the marker to a fixed past stamp ⇒ fires again, marker refreshed.
  touch -t 202001010000 "$r2/$STRANDED_MARKER"
  c3="$(run_hook_ctx "$r2" startup)"
  grep -qF -- "$STRANDED_MARK" <<< "$c3" \
    && ok "(q) after the marker is aged past 24h the line fires again" \
    || no "(q) aged marker should re-enable the line: $c3"
  [ -n "$(find "$r2/$STRANDED_MARKER" -mmin -1440 2>/dev/null)" ] \
    && ok "(q) the marker was refreshed on re-emit" || no "(q) the marker was not refreshed"
}
test_stranded_gate_optout_debounce

# ---------------------------------------------------------------------------
echo "== (r) the gate is NOT widened — every other section asserted absent, one at a time =="
# make_every_other_section_input <repo> — the stranded fixture PLUS every input
# that makes each other section of the hook non-empty on resume.
make_every_other_section_input() {
  local r="$1"
  make_stranded_fixture "$r"
  mkdir -p "$r/.supervisor/jobs/failed" "$r/.supervisor/twin/contracts" "$r/.supervisor/logs" "$r/.supervisor/autonomous/run1"
  echo "state tail" > "$r/.supervisor/state.md"
  echo "brief" > "$r/.supervisor/jobs/failed/f.md"
  echo "not a provenanced contract" > "$r/.supervisor/twin/contracts/x.md"
  echo '{"event":"session_end"}' > "$r/.supervisor/logs/s1.jsonl"
  echo '{"iteration":1}' > "$r/.supervisor/autonomous/run1/state.json"
  rm -rf "$r/.agent/rules"
}
# assert_startup_absence_set <label> <ctx> — the per-item absence checks, shared
# with the mutant run in (v) so the mutant is held to the same set.
assert_startup_absence_set() {
  local label="$1" ctx="$2" probe
  for probe in "prior-session context" "$SECTION1_STRANDED_HDR" "In-progress briefs" "Recent failed briefs" \
               "System Twin contract store" "Last 5 lines of .supervisor/state.md" "Last 3 entries from" \
               "Active /autonomous sessions" "Recovery hints" "### House rules" "$NUDGE_LINE" "notify-desktop.sh"; do
    if grep -qF -- "$probe" <<< "$ctx"; then no "$label startup output must NOT contain '$probe'"
    else ok "$label absent: '$probe'"; fi
  done
}
test_stranded_gate_not_widened() {
  local r out rc ctx fakehome shim
  r="$(new_repo)"; make_plugin_active "$r"; make_every_other_section_input "$r"
  fakehome="$ROOT/fakehome-r"; make_unreachable_telemetry_home "$fakehome"
  shim="$(make_curl_shim)"
  out="$( cd "$r" && printf '{"source":"startup"}' | HOME="$fakehome" PATH="$shim:$PATH" bash "$HOOK" )"; rc=$?
  [ "$rc" -eq 0 ] && ok "(r) exits 0" || no "(r) expected exit 0, got $rc"
  ctx="$(ctx_of "$out")"
  grep -qF -- "$STRANDED_MARK" <<< "$ctx" \
    && ok "(r) control — the stranded line IS present, so the absence checks are not vacuous" \
    || no "(r) control failed: no stranded line, the absence checks prove nothing: $out"
  assert_startup_absence_set "(r)" "$ctx"
  [ ! -e "$(curl_shim_called_marker)" ] && ok "(r) curl shim was NOT invoked (observability probe never ran)" \
    || no "(r) curl was invoked on the startup path"
  [ ! -e "$(obs_warned_marker "$fakehome")" ] && ok "(r) observability .last-warned marker does NOT exist under the fake HOME" \
    || no "(r) the observability probe stamped its marker on startup"
}
test_stranded_gate_not_widened

# ---------------------------------------------------------------------------
echo "== (s) the resume path is UNCHANGED — Section 1 wording, never the startup wording =="
test_stranded_resume_unchanged() {
  local r ctx d out
  r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"
  ctx="$(run_hook_ctx "$r" resume)"
  grep -qF -- "$SECTION1_STRANDED_HDR" <<< "$ctx" \
    && ok "(s) resume carries the Section-1 stranded header" || no "(s) Section-1 stranded header missing on resume: $ctx"
  grep -qF -- "--repair" <<< "$ctx" && ok "(s) resume carries the --repair instruction" || no "(s) --repair missing on resume"
  grep -qF -- "$STRANDED_MARK" <<< "$ctx" \
    && no "(s) the startup wording leaked into the resume path" || ok "(s) the startup wording does NOT appear on resume"
  # Sparse copy (no reconcile-jobs.sh) ⇒ resume falls back to the neutral header.
  d="$(mktmp)"; copy_hook_sparse "$d"
  r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"
  out="$(run_alt_hook_raw "$d/session-resume.sh" "$r" resume)"
  grep -qF -- "$SECTION1_UNVERIFIED_HDR" <<< "$(ctx_of "$out")" \
    && ok "(s) with the reconciler ABSENT, resume still emits the neutral UNVERIFIED fallback header" \
    || no "(s) neutral fallback header missing with the reconciler absent: $out"
}
test_stranded_resume_unchanged

# ---------------------------------------------------------------------------
echo "== (t) helpers are reachable from the startup arm — static, dynamic, and a moved-definition mutant =="
test_stranded_helper_reachable() {
  local l_helper l_emit l_case r out rc err d mut
  l_helper="$(awk '/^stranded_briefs_startup_line\(\) \{/ {print NR; exit}' "$HOOK")"
  l_emit="$(awk '/^startup_arm_emit\(\) \{/ {print NR; exit}' "$HOOK")"
  l_case="$(awk '/^case "\$SOURCE" in/ {print NR; exit}' "$HOOK")"
  [ -n "$l_helper" ] && [ -n "$l_emit" ] && [ -n "$l_case" ] \
    && ok "(t) static: found the two definitions and the case line ($l_helper / $l_emit / $l_case)" \
    || no "(t) static: could not locate helper=$l_helper emit=$l_emit case=$l_case"
  [ -n "$l_helper" ] && [ -n "$l_case" ] && [ "$l_helper" -lt "$l_case" ] \
    && ok "(t) static: stranded_briefs_startup_line is defined ABOVE the case" || no "(t) static: helper defined below the case"
  [ -n "$l_emit" ] && [ -n "$l_case" ] && [ "$l_emit" -lt "$l_case" ] \
    && ok "(t) static: startup_arm_emit is defined ABOVE the case" || no "(t) static: composer defined below the case"

  # Dynamic: a helper defined below the case prints `command not found` on stderr
  # before the arm's `exit 0` swallows rc 127 — so stderr must be EMPTY.
  r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"
  out="$(run_alt_hook_raw "$HOOK" "$r" startup)"; rc="$(lastrc)"; err="$(lasterr)"
  [ "$rc" -eq 0 ] && ok "(t) dynamic: rc 0" || no "(t) dynamic: rc $rc"
  [ -z "$err" ] && ok "(t) dynamic: stderr is EMPTY on the stranded fixture" || no "(t) dynamic: stderr not empty: $err"
  grep -qF -- "$STRANDED_MARK" <<< "$(ctx_of "$out")" && ok "(t) dynamic: control — the line emitted" || no "(t) dynamic: control failed"

  # Mutant: move the stranded_briefs_startup_line DEFINITION to after `esac`.
  d="$(mktmp)"; copy_hook_full "$d"; mut="$d/session-resume.sh"
  awk '
    /^stranded_briefs_startup_line\(\) \{/ { inblk=1 }
    inblk { buf = buf $0 "\n"; if ($0 ~ /^\}$/) { inblk=0 }; next }
    { print }
    /^esac$/ && !moved { printf "%s", buf; moved=1 }
  ' "$HOOK" > "$mut"
  if gate_mutant "$HOOK" "$mut" "(t)"; then
    r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"
    out="$(run_alt_hook_raw "$mut" "$r" startup)"; rc="$(lastrc)"; err="$(lasterr)"
    [ "$rc" -eq 0 ] && ok "(t) mutant: rc is STILL 0 (the exit 0 swallows rc 127 — which is exactly why stderr is the check)" \
      || no "(t) mutant: rc $rc"
    grep -q "command not found" <<< "$err" \
      && ok "(t) mutant: stderr contains 'command not found' — the dynamic check goes RED for a below-the-case helper" \
      || no "(t) mutant: expected 'command not found' on stderr, got: $err"
    grep -qF -- "$STRANDED_MARK" <<< "$(ctx_of "$out")" \
      && no "(t) mutant: the line was emitted from a below-the-case definition (mutant is not what it claims)" \
      || ok "(t) mutant: no stranded line emitted"
  fi
}
test_stranded_helper_reachable

# ---------------------------------------------------------------------------
echo "== (u) offline (gh never called) + four fail-safe reconciler degradations =="
test_stranded_offline_and_failsafe() {
  local r shim out rc d ctx
  # AC-7: a gh stub that records any call and fails loudly.
  shim="$ROOT/gh-shim"; mkdir -p "$shim"; rm -f "$ROOT/gh-called"
  printf '#!/bin/sh\n: > "%s/gh-called"\nexit 99\n' "$ROOT" > "$shim/gh"; chmod +x "$shim/gh"
  r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"
  out="$( cd "$r" && printf '{"source":"startup"}' | PATH="$shim:$PATH" bash "$HOOK" )"; rc=$?
  [ "$rc" -eq 0 ] && ok "(u) exits 0 with a gh stub on PATH" || no "(u) rc $rc with gh stub"
  grep -qF -- "$STRANDED_MARK" <<< "$(ctx_of "$out")" && ok "(u) control — the line emitted with gh stubbed" \
    || no "(u) control failed with gh stubbed: $out"
  [ ! -e "$ROOT/gh-called" ] && ok "(u) gh was NEVER called on the startup path (offline by construction)" \
    || no "(u) the startup arm called gh"

  # AC-8: sparse copies, one degradation each. Each must emit ZERO bytes, rc 0,
  # and write no marker. curation-status.sh is absent in every sparse dir, so the
  # curation half is empty there too — which is itself the fail-safe path.
  failsafe_case() {
    local label="$1" prep="$2" dd rr oo rcc
    dd="$(mktmp)"; copy_hook_sparse "$dd"
    eval "$prep"
    rr="$(new_repo)"; make_plugin_active "$rr"; make_stranded_fixture "$rr"
    oo="$(run_alt_hook_raw "$dd/session-resume.sh" "$rr" startup)"; rcc="$(lastrc)"
    [ "$rcc" -eq 0 ] && ok "(u-$label) rc 0" || no "(u-$label) rc $rcc"
    [ -z "$oo" ] && ok "(u-$label) zero bytes on stdout" || no "(u-$label) expected silence, got: $oo"
    [ ! -e "$rr/$STRANDED_MARKER" ] && ok "(u-$label) no marker written" || no "(u-$label) marker written on a degraded run"
  }
  failsafe_case "i-absent" ':'
  # (ii) present but chmod 000 — premise probe: if reads are still allowed
  # (e.g. root), the case cannot be exercised here and is neither ok nor fail.
  d="$(mktmp)"; printf '#!/bin/sh\nexit 0\n' > "$d/probe"; chmod 000 "$d/probe"
  if [ -r "$d/probe" ]; then
    echo "  skipped: chmod 000 does not deny reads here"
  else
    failsafe_case "ii-unreadable" 'printf "#!/bin/sh\nexit 0\n" > "$dd/reconcile-jobs.sh"; chmod 000 "$dd/reconcile-jobs.sh"'
  fi
  failsafe_case "iii-exit3-junk-stderr" 'printf "#!/bin/sh\necho junk-on-stderr >&2\nexit 3\n" > "$dd/reconcile-jobs.sh"; chmod +x "$dd/reconcile-jobs.sh"'
  failsafe_case "iv-exit0-silent" 'printf "#!/bin/sh\nexit 0\n" > "$dd/reconcile-jobs.sh"; chmod +x "$dd/reconcile-jobs.sh"'
}
test_stranded_offline_and_failsafe

# ---------------------------------------------------------------------------
echo "== (v) mutation control (call removed ⇒ AC-1 red, everything else green) + ONE composed envelope =="
test_stranded_mutation_control() {
  local d mut r out ctx rc expf gotf
  d="$(mktmp)"; copy_hook_full "$d"; mut="$d/session-resume.sh"
  # The targeted revert: drop the CALL to stranded_briefs_startup_line inside
  # startup_arm_emit. The composer initialises `stranded=""`, so the mutant is
  # otherwise the pre-change arm.
  grep -v '^  stranded="\$(stranded_briefs_startup_line)"$' "$HOOK" > "$mut"
  if gate_mutant "$HOOK" "$mut" "(v)"; then
    grep -q 'stranded="\$(stranded_briefs_startup_line)"' "$mut" \
      && no "(v) the call line survived in the mutant" || ok "(v) the mutant no longer calls stranded_briefs_startup_line"
    # POSITIVE gate: the mutant still emits the curation line — a merely broken
    # hook cannot pass for a targeted revert.
    r="$(new_repo)"; make_plugin_active "$r"; make_curation_pending "$r"
    out="$(run_alt_hook_raw "$mut" "$r" startup)"
    if grep -qF -- "$CURATION_MARK" <<< "$(ctx_of "$out")"; then
      ok "(v) positive gate: the mutant still emits the curation line on the curation-pending fixture"
      # AC-1 must go RED against the mutant.
      r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"
      out="$(run_alt_hook_raw "$mut" "$r" startup)"; rc="$(lastrc)"
      grep -qF -- "$STRANDED_MARK" <<< "$(ctx_of "$out")" \
        && no "(v) AC-1 stayed GREEN against the mutant — the suite would pass with the feature removed" \
        || ok "(v) AC-1 goes RED against the mutant (no stranded line)"
      [ "$rc" -eq 0 ] && ok "(v) mutant rc 0" || no "(v) mutant rc $rc"
      # ...while every other startup/resume invariant stays GREEN against it.
      r="$(new_repo)"; make_plugin_active "$r"
      out="$(run_alt_hook_raw "$mut" "$r" startup)"
      [ -z "$out" ] && ok "(v) AC-2(a) green against the mutant" || no "(v) AC-2(a) red against the mutant: $out"
      r="$(new_repo)"; make_plugin_active "$r"; make_curation_pending "$r"
      expf="$ROOT/v-expected.json"; gotf="$ROOT/v-got.json"
      expected_curation_only_envelope "$r" > "$expf"
      ( cd "$r" && printf '{"source":"startup"}' | bash "$mut" 2>/dev/null ) > "$gotf"
      [ -s "$expf" ] && [ -s "$gotf" ] && cmp -s "$expf" "$gotf" \
        && ok "(v) AC-2(b) green against the mutant (cmp-identical to the formula)" || no "(v) AC-2(b) red against the mutant"
      r="$(new_repo)"; make_plugin_active "$r"; make_unknown_only_fixture "$r"
      out="$(run_alt_hook_raw "$mut" "$r" startup)"
      [ -z "$out" ] && ok "(v) AC-2(c) green against the mutant" || no "(v) AC-2(c) red against the mutant: $out"
      r="$(new_repo)"
      out="$(run_alt_hook_raw "$mut" "$r" startup)"
      [ -z "$out" ] && ok "(v) AC-3 green against the mutant" || no "(v) AC-3 red against the mutant: $out"
      r="$(new_repo)"; make_plugin_active "$r"; make_every_other_section_input "$r"
      out="$(run_alt_hook_raw "$mut" "$r" startup)"
      assert_startup_absence_set "(v/AC-4)" "$(ctx_of "$out")"
      r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"
      ctx="$(ctx_of "$(run_alt_hook_raw "$mut" "$r" resume)")"
      grep -qF -- "$SECTION1_STRANDED_HDR" <<< "$ctx" \
        && ok "(v) AC-5 green against the mutant (Section-1 stranded header on resume — real siblings present)" \
        || no "(v) AC-5 red against the mutant: $ctx"
      grep -qF -- "$SECTION1_UNVERIFIED_HDR" <<< "$ctx" \
        && no "(v) AC-5: the mutant dir's reconciler classified UNVERIFIED — brief-pointer.sh missing from the mutant dir?" \
        || ok "(v) AC-5: not the UNVERIFIED fallback (the mutant dir carries the real siblings)"
    else
      no "(v) positive gate failed: the mutant does not emit the curation line, so it is merely broken — not a targeted revert"
    fi
  fi

  # AC-13: both halves compose into ONE envelope, curation first, one \n between.
  r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"; make_curation_pending "$r"
  out="$(run_hook_raw "$r" startup)"; rc="$(lastrc)"
  [ "$rc" -eq 0 ] && ok "(v/AC-13) exits 0" || no "(v/AC-13) rc $rc"
  [ "$(json_docs "$out")" = "1" ] && ok "(v/AC-13) exactly ONE JSON document on stdout" \
    || no "(v/AC-13) expected one JSON document, got $(json_docs "$out")"
  ctx="$(ctx_of "$out")"
  case "$ctx" in
    "**Past sessions to review:**"*) ok "(v/AC-13) additionalContext STARTS with the curation line" ;;
    *) no "(v/AC-13) additionalContext does not start with the curation line: $(printf '%s' "$ctx" | head -c 80)" ;;
  esac
  # Exactly one \n between the halves: the char right before the stranded mark
  # is a newline and the one before THAT is not.
  local before="${ctx%%\*\*Finished work still filed as in progress:\*\**}"
  [ "${#before}" -lt "${#ctx}" ] && ok "(v/AC-13) the stranded line is present after the curation line" \
    || no "(v/AC-13) stranded line missing from the composed envelope: $ctx"
  case "$before" in
    *$'\n\n') no "(v/AC-13) TWO newlines separate the halves (mis-join)" ;;
    *$'\n')   ok "(v/AC-13) exactly ONE newline separates the curation line from the stranded line" ;;
    *)        no "(v/AC-13) no newline between the halves: $(printf '%s' "$before" | tail -c 40)" ;;
  esac

  # Empty-LEFT-side composition: real reconciler, NO curation-status.sh ⇒ the
  # envelope is the stranded line alone, with no leading separator.
  d="$(mktmp)"; copy_hook_sparse "$d"; cp "$SCRIPT_DIR/reconcile-jobs.sh" "$SCRIPT_DIR/brief-pointer.sh" "$d/"
  r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"; make_curation_pending "$r"
  out="$(run_alt_hook_raw "$d/session-resume.sh" "$r" startup)"
  ctx="$(ctx_of "$out")"
  [ "$(json_docs "$out")" = "1" ] && ok "(v/left-empty) one JSON document with the curation probe absent" \
    || no "(v/left-empty) expected one JSON document: $out"
  case "$ctx" in
    "**Finished work still filed as in progress:**"*) ok "(v/left-empty) additionalContext starts with the stranded line — no leading separator when the curation half is empty" ;;
    *) no "(v/left-empty) unexpected leading bytes: $(printf '%s' "$ctx" | head -c 60)" ;;
  esac
  grep -qF -- "$CURATION_MARK" <<< "$ctx" && no "(v/left-empty) curation line present without its probe" \
    || ok "(v/left-empty) curation half empty (probe absent is fail-safe)"
}
test_stranded_mutation_control

# ---------------------------------------------------------------------------
echo "== (w) orphaned-worktrees section fires on startup AND resume when the sibling reports a row =="
ORPHAN_HDR="### Leftover working folders (worktrees)"
# The W9 trailer (no row carries salvage), pinned whole.
ORPHAN_TRAILER='These separate working folders for one task (worktrees) were made by an earlier run and never removed. See them with `git worktree list`; remove one you no longer need with `git worktree remove <path>`, or keep it and stop this reminder with the plugin'"'"'s `scripts/worktree-audit.sh note removed <abs-path>` run from this repo. Nothing here removes anything.'
ORPHAN_ROW_PATH="/tmp/example-project-BD-15a"
# stub_auditor <dir> <rows|""> — a sibling worktree-audit.sh whose `report` prints
# exactly the given rows (or nothing). Everything else is a no-op.
stub_auditor() {
  printf '#!/usr/bin/env bash\ncase "${1:-}" in report) printf %%s "%s" ;; esac\nexit 0\n' "$2" > "$1/worktree-audit.sh"
}
ORPHAN_ROW="$(printf 'orphan\t%s\tfeature/BD-15a\t2026-09-11T12:00:00Z\t00893aaf-4c1e-4f6b-9a2d-1b3c5d7e9f01\n' "$ORPHAN_ROW_PATH")"
test_orphans_fire() {
  local d r out ctx arm
  d="$(mktmp)"; copy_hook_full "$d"; stub_auditor "$d" "$ORPHAN_ROW"
  for arm in startup resume; do
    r="$(new_repo)"; make_plugin_active "$r"
    out="$(run_alt_hook_raw "$d/session-resume.sh" "$r" "$arm")"
    [ "$(lastrc)" -eq 0 ] && ok "(w) $arm exits 0" || no "(w) $arm rc $(lastrc)"
    [ "$(json_docs "$out")" = "1" ] && ok "(w) $arm: exactly ONE JSON document" || no "(w) $arm: $(json_docs "$out") documents"
    ctx="$(ctx_of "$out")"
    grep -qF -- "$ORPHAN_HDR" <<< "$ctx" && ok "(w) $arm carries the orphaned-worktrees header" || no "(w) $arm header missing: $ctx"
    grep -qF -- "- $ORPHAN_ROW_PATH (branch: feature/BD-15a" <<< "$ctx" && ok "(w) $arm carries the row's path + branch" || no "(w) $arm row missing: $ctx"
    grep -qF -- 'git worktree remove <path>' <<< "$ctx" && ok "(w) $arm carries the by-hand hint" || no "(w) $arm hint missing"
    grep -qF -- 'Nothing here removes anything.' <<< "$ctx" && ok "(w) $arm says it removes nothing" || no "(w) $arm removal disclaimer missing"
    grep -qxF -- "$ORPHAN_TRAILER" <<< "$ctx" && ok "(w) $arm carries the exact no-salvage trailer as a whole line" || no "(w) $arm exact trailer missing: $ctx"
  done
}
test_orphans_fire

# ---------------------------------------------------------------------------
echo "== (x) empty report / sibling absent ⇒ byte-identical startup, no header on either arm =="
test_orphans_silent() {
  local d r out ctx expf gotf rcx variant
  for variant in empty-report sibling-absent; do
    d="$(mktmp)"; copy_hook_full "$d"
    [ "$variant" = "empty-report" ] && stub_auditor "$d" ""
    # STARTUP: cmp against the independent pre-change formula.
    r="$(new_repo)"; make_plugin_active "$r"; make_curation_pending "$r"
    expf="$ROOT/x-exp-$variant.json"; gotf="$ROOT/x-got-$variant.json"
    expected_curation_only_envelope "$r" > "$expf"
    # Run directly (not via the $(…)-capturing helper) so jq's trailing newline survives for cmp.
    ( cd "$r" && printf '{"source":"startup"}' | bash "$d/session-resume.sh" 2>/dev/null ) > "$gotf"; rcx=$?
    [ "$rcx" -eq 0 ] && ok "(x/$variant) startup exits 0" || no "(x/$variant) startup rc $rcx"
    [ -s "$expf" ] && [ -s "$gotf" ] && ok "(x/$variant) both envelopes non-empty (a silent pair is not a match)" || no "(x/$variant) silent pair"
    cmp -s "$expf" "$gotf" && ok "(x/$variant) startup is cmp-identical to expected_curation_only_envelope" \
      || { no "(x/$variant) startup DIFFERS from the pre-change formula"; diff "$expf" "$gotf" | head -3; }
    grep -qF -- "$ORPHAN_HDR" "$gotf" && no "(x/$variant) header present on startup" || ok "(x/$variant) no header on startup"
    # RESUME: header absence.
    r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"
    out="$(run_alt_hook_raw "$d/session-resume.sh" "$r" resume)"; ctx="$(ctx_of "$out")"
    [ -n "$ctx" ] && ok "(x/$variant) resume emitted a non-empty envelope" || no "(x/$variant) resume silent"
    grep -qF -- "$ORPHAN_HDR" <<< "$ctx" && no "(x/$variant) header present on resume" || ok "(x/$variant) no header on resume"
  done

  # (x-b') local-only captured baseline for RESUME: origin/main's hook + real
  # siblings vs the current hook (real worktree-audit.sh, log absent ⇒ empty
  # report) on two fresh, identical, brief-free repos. Self-skips on a shallow
  # checkout — the (p-b') pattern.
  local old="$ROOT/x-baseline"; mkdir -p "$old"
  local giterr="$ROOT/x-baseline.giterr" oldout newout ro rn
  if git -C "$SCRIPT_DIR/../.." show origin/main:loomwright/scripts/session-resume.sh > "$old/session-resume.sh" 2>"$giterr" \
     && [ -s "$old/session-resume.sh" ]; then
    cp "$SCRIPT_DIR/curation-status.sh" "$SCRIPT_DIR/reconcile-jobs.sh" "$SCRIPT_DIR/brief-pointer.sh" "$old/"
    ro="$(new_repo)"; make_plugin_active "$ro"; make_curation_pending "$ro"
    rn="$(new_repo)"; make_plugin_active "$rn"; make_curation_pending "$rn"
    # The house-rules nudge is opted out on BOTH sides: it gates on the sibling
    # read-rules.sh, which the baseline dir deliberately does not carry.
    oldout="$(run_alt_hook_raw "$old/session-resume.sh" "$ro" resume LOOMWRIGHT_RULES_NUDGE=0)"
    newout="$(run_alt_hook_raw "$HOOK" "$rn" resume LOOMWRIGHT_RULES_NUDGE=0)"
    if [ -n "$oldout" ] && [ -n "$newout" ]; then
      ok "(x-b') baseline and current both emitted on resume"
      printf '%s' "$oldout" > "$ROOT/x-old.json"; printf '%s' "$newout" > "$ROOT/x-new.json"
      cmp -s "$ROOT/x-old.json" "$ROOT/x-new.json" \
        && ok "(x-b') resume with nothing orphaned is cmp-identical to the captured origin/main hook" \
        || { no "(x-b') resume DIFFERS from the captured origin/main hook"; diff "$ROOT/x-old.json" "$ROOT/x-new.json" | head -3; }
    else
      no "(x-b') a silent pair: old=${#oldout} new=${#newout} bytes"
    fi
  else
    echo "  skipped: origin/main unavailable ($(tr '\n' ' ' < "$giterr" | cut -c1-160))"
  fi

  # Mutant: the section is appended UNCONDITIONALLY (the report read replaced by
  # a constant row) ⇒ the startup cmp AND both header-absence assertions go red.
  d="$(mktmp)"; copy_hook_full "$d"; stub_auditor "$d" ""
  local mut="$d/session-resume.sh"
  sed -i.bak 's|rows="$(bash "$auditor" report 2>/dev/null \|\| true)"|rows="orphan	/mutant/wt	-	-	-"|' "$mut" && rm -f "$mut.bak"
  if gate_mutant "$HOOK" "$mut" "(x-mutant)"; then
    r="$(new_repo)"; make_plugin_active "$r"; make_curation_pending "$r"
    expected_curation_only_envelope "$r" > "$ROOT/xm-exp.json"
    ( cd "$r" && printf '{"source":"startup"}' | bash "$mut" 2>/dev/null ) > "$ROOT/xm-got.json"
    cmp -s "$ROOT/xm-exp.json" "$ROOT/xm-got.json" && no "(x-mutant) startup cmp stayed GREEN on the unconditional mutant" \
      || ok "(x-mutant) the unconditional mutant turns the startup cmp red"
    grep -qF -- "$ORPHAN_HDR" "$ROOT/xm-got.json" && ok "(x-mutant) startup header-absence goes red on the mutant" || no "(x-mutant) mutant did not add the header on startup"
    r="$(new_repo)"; make_plugin_active "$r"; make_stranded_fixture "$r"
    ctx="$(ctx_of "$(run_alt_hook_raw "$mut" "$r" resume)")"
    grep -qF -- "$ORPHAN_HDR" <<< "$ctx" && ok "(x-mutant) resume header-absence goes red on the mutant" || no "(x-mutant) mutant did not add the header on resume"
  fi
}
test_orphans_silent

# ---------------------------------------------------------------------------
echo "== (y) mutation: the section header string deleted from the hook ⇒ (w) red =="
test_orphans_header_mutant() {
  local d mut r ctx
  d="$(mktmp)"; copy_hook_full "$d"; stub_auditor "$d" "$ORPHAN_ROW"
  mut="$d/session-resume.sh"
  sed -i.bak 's|### Leftover working folders (worktrees)||' "$mut" && rm -f "$mut.bak"
  if gate_mutant "$HOOK" "$mut" "(y)"; then
    r="$(new_repo)"; make_plugin_active "$r"
    ctx="$(ctx_of "$(run_alt_hook_raw "$mut" "$r" startup)")"
    grep -qF -- "$ORPHAN_HDR" <<< "$ctx" && no "(y) header still present after deletion — the (w) assertion is not pinned to the hook" \
      || ok "(y) header gone ⇒ (w)'s header assertion goes red (startup)"
    grep -qF -- "- $ORPHAN_ROW_PATH" <<< "$ctx" && ok "(y) positive gate: the mutant still emits the row (merely the header was removed)" \
      || no "(y) the mutant lost the row too — broken, not targeted"
  fi
}
test_orphans_header_mutant

# ---------------------------------------------------------------------------
echo "== (w2) any_salvage branch: a salvage-carrying row swaps the by-hand wording for the worktree-salvage.sh pointer (queue-hygiene/01 AC-7) =="
# ORPHAN_SALVAGE_ROW mirrors worktree-audit.sh's real 7-field shape: the extra
# `merged` + `salvage: N files` fields are ADDITIVE past the original 5.
SALVAGE_MARK="salvage: 3 files"
# The W10 trailer (some row carries salvage), pinned whole.
ORPHAN_SALVAGE_TRAILER='These separate working folders for one task (worktrees) were made by an earlier run and never removed. A folder marked `salvage: N files` holds work that was never committed or pushed — save it first with `bash scripts/worktree-salvage.sh <path>` before removing anything; a folder marked only `merged` (no salvage) is safe to remove with `git worktree remove <path>`. See them with `git worktree list`; keep one and stop this reminder with the plugin'"'"'s `scripts/worktree-audit.sh note removed <abs-path>` run from this repo. Nothing here removes anything.'
ORPHAN_SALVAGE_ROW="$(printf 'orphan\t%s\tfeature/BD-15a\t2026-09-11T12:00:00Z\t00893aaf-4c1e-4f6b-9a2d-1b3c5d7e9f01\tmerged\t%s\n' "$ORPHAN_ROW_PATH" "$SALVAGE_MARK")"
test_orphans_salvage_fires() {
  local d r out ctx arm
  d="$(mktmp)"; copy_hook_full "$d"; stub_auditor "$d" "$ORPHAN_SALVAGE_ROW"
  for arm in startup resume; do
    r="$(new_repo)"; make_plugin_active "$r"
    out="$(run_alt_hook_raw "$d/session-resume.sh" "$r" "$arm")"
    [ "$(lastrc)" -eq 0 ] && ok "(w2) $arm exits 0" || no "(w2) $arm rc $(lastrc)"
    ctx="$(ctx_of "$out")"
    grep -qF -- "$ORPHAN_HDR" <<< "$ctx" && ok "(w2) $arm carries the orphaned-worktrees header" || no "(w2) $arm header missing: $ctx"
    grep -qF -- "- $ORPHAN_ROW_PATH (branch: feature/BD-15a" <<< "$ctx" && ok "(w2) $arm carries the row's path + branch" || no "(w2) $arm row missing: $ctx"
    grep -qF -- "$SALVAGE_MARK" <<< "$ctx" && ok "(w2) $arm row carries the salvage count" || no "(w2) $arm salvage count missing: $ctx"
    # (a) AC-7: no plain "remove one you no longer need" instruction anywhere once
    # ANY row in the report carries salvage bytes.
    grep -qF -- "remove one you no longer need" <<< "$ctx" && no "(w2) $arm STILL carries the by-hand removal instruction (AC-7 violation)" \
      || ok "(w2) $arm drops the by-hand removal instruction when salvage is present"
    # (b) the worktree-salvage.sh pointer/guidance DOES appear instead.
    grep -qF -- "worktree-salvage.sh" <<< "$ctx" && ok "(w2) $arm points at worktree-salvage.sh" || no "(w2) $arm missing the worktree-salvage.sh pointer"
    grep -qF -- 'Nothing here removes anything.' <<< "$ctx" && ok "(w2) $arm still says it removes nothing" || no "(w2) $arm removal disclaimer missing"
    grep -qxF -- "$ORPHAN_SALVAGE_TRAILER" <<< "$ctx" && ok "(w2) $arm carries the exact salvage trailer as a whole line" || no "(w2) $arm exact salvage trailer missing: $ctx"
  done
}
test_orphans_salvage_fires

echo "== (w3) regression: a merged-but-salvage-free row keeps the original by-hand wording byte-for-byte =="
# MERGED_CLEAN_ROW carries the additive `merged` field but no `salvage` field
# at all — any_salvage must stay 0, so the trailer sentence is untouched.
MERGED_CLEAN_ROW="$(printf 'orphan\t%s\tfeature/BD-15a\t2026-09-11T12:00:00Z\t00893aaf-4c1e-4f6b-9a2d-1b3c5d7e9f01\tmerged\n' "$ORPHAN_ROW_PATH")"
test_orphans_merged_clean_regression() {
  local d dplain r ctx ctxplain trailer trailerplain
  d="$(mktmp)"; copy_hook_full "$d"; stub_auditor "$d" "$MERGED_CLEAN_ROW"
  dplain="$(mktmp)"; copy_hook_full "$dplain"; stub_auditor "$dplain" "$ORPHAN_ROW"
  r="$(new_repo)"; make_plugin_active "$r"
  ctx="$(ctx_of "$(run_alt_hook_raw "$d/session-resume.sh" "$r" startup)")"
  r="$(new_repo)"; make_plugin_active "$r"
  ctxplain="$(ctx_of "$(run_alt_hook_raw "$dplain/session-resume.sh" "$r" startup)")"
  # Compare only the trailing sentence (the last line) — the row line itself
  # legitimately differs by the ", merged" tail, which is not under test here.
  trailer="${ctx##*$'\n'}"
  trailerplain="${ctxplain##*$'\n'}"
  [ "$trailer" = "$trailerplain" ] && ok "(w3) merged-but-clean trailer wording is byte-for-byte identical to the plain-orphan trailer" \
    || no "(w3) trailer wording DIFFERS: merged-clean=[$trailer] plain=[$trailerplain]"
  grep -qF -- "remove one you no longer need" <<< "$ctx" && ok "(w3) merged-but-clean row still gets the original by-hand instruction" \
    || no "(w3) by-hand instruction missing on a merged-but-clean row"
  grep -qF -- "worktree-salvage.sh" <<< "$ctx" && no "(w3) merged-but-clean row wrongly points at worktree-salvage.sh" \
    || ok "(w3) no worktree-salvage.sh pointer on a merged-but-clean row"
}
test_orphans_merged_clean_regression

# ============================================================================
# The MECHANICAL half (v15.84.0) — groups (z1)–(z4). A brief whose merge the
# disk PROVES is moved to done/ by the hook itself (`--repair-merged`), on both
# arms, and reported as `**Finished job filed away:**` / a "### Repaired briefs" section.
# A brief the disk can only stamp stranded_closed keeps the advisory path above
# byte-for-byte (groups (o)–(v) are the regression fence for that).
echo
echo "== (z1) startup: a merge commit on origin/main naming the brief's slug ⇒ moved + reported =="
# make_merged_fixture <repo> — a dated, pointer-less brief + a --no-ff merge commit
# with GitHub's subject shape on refs/remotes/origin/main, dated after the brief.
make_merged_fixture() {
  local r="$1"
  mkdir -p "$r/.supervisor/jobs/in-progress" "$r/.supervisor/jobs/done"
  printf '# Supervisor Job: m\n\n## Environment\n' > "$r/.supervisor/jobs/in-progress/2026-09-03-example-feature.md"
  ( cd "$r" && git remote add origin git@github.com:o/r.git \
    && git checkout -q -b feature/example-feature master 2>/dev/null || git checkout -q -b feature/example-feature main ) >/dev/null 2>&1
  ( cd "$r" && git commit -q --allow-empty -m w && git checkout -q - \
    && GIT_AUTHOR_DATE=2026-09-04T10:00:00Z GIT_COMMITTER_DATE=2026-09-04T10:00:00Z \
       git merge -q --no-ff -m "Merge pull request #42 from o/feature/example-feature" feature/example-feature \
    && git update-ref refs/remotes/origin/main HEAD \
    && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main ) >/dev/null 2>&1
  # origin/HEAD recorded as a clone records it: reconcile's base comes from resolve-base-branch.sh,
  # which has no `main` fallback (and would otherwise try set-head -a / gh against the fake remote)
}
test_repaired_on_startup() {
  local r ctx
  r="$(new_repo)"; make_plugin_active "$r"; make_merged_fixture "$r"
  ctx="$(run_hook_ctx "$r" startup)"
  [ "$(lastrc)" -eq 0 ] && ok "(z1) exits 0" || no "(z1) rc=$(lastrc)"
  [ -f "$r/.supervisor/jobs/done/2026-09-03-example-feature.md" ] && [ ! -f "$r/.supervisor/jobs/in-progress/2026-09-03-example-feature.md" ] \
    && ok "(z1) the brief was MOVED to done/ by the hook" || no "(z1) brief not moved (done: $(ls "$r/.supervisor/jobs/done" | tr '\n' ' '))"
  grep -qF -- "**Finished job filed away:** .supervisor/jobs/in-progress/2026-09-03-example-feature.md was moved to .supervisor/jobs/done/ at session start because its work had already finished — evidence: " <<< "$ctx" \
    && ok "(z1) additionalContext reports the repair by the brief's original path" || no "(z1) repaired line missing: $ctx"
  grep -qF -- "pull/42" <<< "$ctx" && ok "(z1) and carries the PR URL from the merge evidence" || no "(z1) PR URL missing: $ctx"
  grep -qF -- "$STRANDED_MARK" <<< "$ctx" && no "(z1) a repaired brief was ALSO reported stranded" || ok "(z1) no stranded line for a repaired brief"
  grep -qF -- "Do not resume these" <<< "$ctx" && no "(z1) the --repair trailer appeared with nothing left to repair" || ok "(z1) no --repair trailer when nothing is left stranded"
  [ -f "$r/$STRANDED_MARKER" ] && no "(z1) a repaired-only emission burned the 24h nudge window" || ok "(z1) repaired-only emission does not stamp the debounce marker"
  # Idempotent: a second startup with nothing left in in-progress/ is silent.
  ctx="$(run_hook_ctx "$r" startup)"
  [ -z "$ctx" ] && ok "(z1) second startup is byte-for-byte silent (nothing left to move)" || no "(z1) second startup not silent: $ctx"
}
test_repaired_on_startup

echo "== (z2) startup: the repair is NOT debounced — a fresh marker suppresses only the advisory =="
test_repair_ignores_debounce() {
  local r ctx
  r="$(new_repo)"; make_plugin_active "$r"; make_merged_fixture "$r"; make_stranded_fixture "$r"
  : > "$r/$STRANDED_MARKER"   # fresh marker: the stranded_closed advisory is inside its window
  ctx="$(run_hook_ctx "$r" startup)"
  [ -f "$r/.supervisor/jobs/done/2026-09-03-example-feature.md" ] \
    && ok "(z2) merged brief moved despite the fresh nudge marker" || no "(z2) debounce blocked the mechanical move"
  [ -f "$r/.supervisor/jobs/in-progress/b.md" ] && ok "(z2) stranded_closed brief left in place (advisory-only state)" || no "(z2) --repair-merged moved a stranded_closed brief"
  grep -qF -- "**Finished job filed away:**" <<< "$ctx" && ok "(z2) repaired line reported" || no "(z2) repaired line missing: $ctx"
  grep -qF -- "$STRANDED_MARK" <<< "$ctx" && no "(z2) debounced advisory leaked" || ok "(z2) the debounced stranded advisory stayed suppressed"
}
test_repair_ignores_debounce

echo "== (z3) resume: the Section-1 'Repaired briefs' header, and the stranded header still for stranded_closed =="
test_repaired_on_resume() {
  local r ctx
  r="$(new_repo)"; make_plugin_active "$r"; make_merged_fixture "$r"; make_stranded_fixture "$r"
  ctx="$(run_hook_ctx "$r" resume)"
  grep -qF -- "### Repaired briefs — lifecycle move completed mechanically at SessionStart" <<< "$ctx" \
    && ok "(z3) resume emits the Repaired-briefs header" || no "(z3) header missing: $(head -c 400 <<< "$ctx")"
  grep -qF -- "2026-09-03-example-feature.md → .supervisor/jobs/done/" <<< "$ctx" && ok "(z3) names the moved brief" || no "(z3) moved brief not named"
  grep -qF -- "$SECTION1_STRANDED_HDR" <<< "$ctx" && ok "(z3) stranded_closed still gets the advisory header on the same resume" || no "(z3) stranded header lost: $ctx"
  [ -f "$r/.supervisor/jobs/done/2026-09-03-example-feature.md" ] && ok "(z3) moved on disk" || no "(z3) not moved on disk"
}
test_repaired_on_resume

echo "== (z5) LOOMWRIGHT_STRANDED_NUDGE=0 silences the advisory only — the mechanical repair still runs on startup =="
test_optout_still_repairs() {
  local r ctx
  r="$(new_repo)"; make_plugin_active "$r"; make_merged_fixture "$r"; make_stranded_fixture "$r"
  ctx="$( cd "$r" && printf '{"source":"startup"}' | LOOMWRIGHT_STRANDED_NUDGE=0 bash "$HOOK" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null )"
  [ -f "$r/.supervisor/jobs/done/2026-09-03-example-feature.md" ] \
    && ok "(z5) merged brief moved with the nudge opted out" || no "(z5) the opt-out suppressed the mechanical move"
  grep -qF -- "**Finished job filed away:**" <<< "$ctx" && ok "(z5) repaired line still reported" || no "(z5) repaired line missing under opt-out: $ctx"
  grep -qF -- "$STRANDED_MARK" <<< "$ctx" && no "(z5) the advisory leaked past the opt-out" || ok "(z5) the stranded_closed advisory stayed silenced"
  [ -f "$r/.supervisor/jobs/in-progress/b.md" ] && ok "(z5) stranded_closed still not moved" || no "(z5) opt-out path moved a stranded_closed brief"
}
test_optout_still_repairs

echo "== (z4) mutation: --repair-merged dropped from the hook ⇒ (z1) red, (o) still green =="
test_repair_mutation() {
  local md r ctx
  md="$(mktmp)"; copy_hook_full "$md" 2>/dev/null || cp "$HOOK" "$md/session-resume.sh"
  # resolve-base-branch.sh: reconcile-jobs.sh's base comes from this sibling resolver
  cp "$SCRIPT_DIR/reconcile-jobs.sh" "$SCRIPT_DIR/brief-pointer.sh" "$SCRIPT_DIR/resolve-base-branch.sh" "$md/" 2>/dev/null || true
  sed 's/ --repair-merged --porcelain/ --porcelain/g' "$HOOK" > "$md/session-resume.sh"
  if cmp -s "$HOOK" "$md/session-resume.sh"; then no "(z4) mutant sed changed nothing"; return; fi
  r="$(new_repo)"; make_plugin_active "$r"; make_merged_fixture "$r"
  ctx="$( cd "$r" && printf '{"source":"startup"}' | bash "$md/session-resume.sh" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null )"
  [ -f "$r/.supervisor/jobs/in-progress/2026-09-03-example-feature.md" ] \
    && ok "(z4) mutant (report-only) leaves the merged brief in in-progress/ — the flag is what moves it" \
    || no "(z4) mutant moved the brief; the assertion is vacuous"
  grep -qF -- "$STRANDED_MARK" <<< "$ctx" && ok "(z4) mutant still REPORTS it stranded (the classification arm is intact)" || no "(z4) mutant lost the stranded line too: $ctx"
}
test_repair_mutation

echo "== (z6) died drains (red-team-hardening item 04): two .died fixtures ⇒ heading + BOTH PR URLs, bounded to 5, inside MAX_CHARS =="
test_died_drains() {
  local r ctx
  r="$(new_repo)"; make_plugin_active "$r"
  mkdir -p "$r/.supervisor/review-dispatch"
  printf 'ts\t20260101T000000Z\npr_url\thttps://github.com/acme/widgets/pull/1\nexit_code\t0\nlast_log_line\tsome output\nattempt\t1\n' \
    > "$r/.supervisor/review-dispatch/hash1.died"
  # Slightly newer mtime so ordering is deterministic (ls -t newest-first).
  sleep 1 2>/dev/null || true
  printf 'ts\t20260101T000100Z\npr_url\thttps://github.com/acme/widgets/pull/2\nexit_code\t1\nlast_log_line\tother output\nattempt\t2\n' \
    > "$r/.supervisor/review-dispatch/hash2.died"
  ctx="$(run_hook_ctx "$r" resume)"; local rc; rc="$(lastrc)"
  [ "$rc" -eq 0 ] && ok "(z6) exits 0" || no "(z6) expected exit 0, got $rc"
  grep -qF -- "Drains that died without a result" <<< "$ctx" \
    && ok "(z6) heading present" || no "(z6) heading missing: $ctx"
  grep -qF -- "https://github.com/acme/widgets/pull/1" <<< "$ctx" \
    && ok "(z6) PR #1 URL listed" || no "(z6) PR #1 URL missing: $ctx"
  grep -qF -- "https://github.com/acme/widgets/pull/2" <<< "$ctx" \
    && ok "(z6) PR #2 URL listed" || no "(z6) PR #2 URL missing: $ctx"
  local nbytes; nbytes="${#ctx}"
  [ "$nbytes" -le 8000 ] && ok "(z6) additionalContext stays within the 8 KB cap ($nbytes bytes)" \
    || no "(z6) additionalContext EXCEEDED the 8 KB cap ($nbytes bytes)"
}
test_died_drains

echo "== (z7) died drains bounded to 5 entries even when more markers exist =="
test_died_drains_bounded() {
  local r ctx i
  r="$(new_repo)"; make_plugin_active "$r"
  mkdir -p "$r/.supervisor/review-dispatch"
  for i in 1 2 3 4 5 6 7; do
    printf 'ts\t2026010%dT000000Z\npr_url\thttps://github.com/acme/widgets/pull/%d\nexit_code\t0\nlast_log_line\tx\nattempt\t1\n' "$i" "$i" \
      > "$r/.supervisor/review-dispatch/hash$i.died"
  done
  ctx="$(run_hook_ctx "$r" resume)"
  local count; count="$(grep -cF -- 'github.com/acme/widgets/pull/' <<< "$ctx" || true)"
  [ "$count" -le 5 ] && ok "(z7) at most 5 died-drain PR URLs listed (got $count)" \
    || no "(z7) more than 5 died-drain PR URLs listed (got $count) — bound not honoured"
}
test_died_drains_bounded

echo "== (z8) no .died markers ⇒ no heading, no header leaked =="
test_no_died_drains() {
  local r ctx
  r="$(new_repo)"; make_plugin_active "$r"
  ctx="$(run_hook_ctx "$r" resume)"
  grep -qF -- "Drains that died without a result" <<< "$ctx" \
    && no "(z8) heading present with no .died markers at all" \
    || ok "(z8) no heading when nothing died"
}
test_no_died_drains

echo "== (z9) stale run lock (PR #253 review, Section 5b): reclaimable dead-pid+old lock ⇒ heading + reclaimable wording =="
# seed_run_lock <repo> <owner> <pid> <ts> <session_id> — writes a `.supervisor/run.lock/meta`
# fixture directly (same tab-separated shape run-lock.sh's write_meta emits), never invoking
# run-lock.sh itself — Section 5b only ever READS this file.
seed_run_lock() {
  local repo="$1" owner="$2" pid="$3" ts="$4" sid="$5"
  mkdir -p "$repo/.supervisor/run.lock"
  { printf 'pid\t%s\n' "$pid"
    printf 'owner\t%s\n' "$owner"
    printf 'session_id\t%s\n' "$sid"
    printf 'ts\t%s\n' "$ts"
  } > "$repo/.supervisor/run.lock/meta"
}
test_stale_lock_reclaimable() {
  local r ctx now
  r="$(new_repo)"; make_plugin_active "$r"
  now="$(date +%s 2>/dev/null || echo 0)"
  # Dead pid (999999, essentially guaranteed unused) + age 2000s (>= the 1800s TTL).
  seed_run_lock "$r" "automate:stale-run" 999999 "$((now - 2000))" "sess-dead-old"
  ctx="$(run_hook_ctx "$r" resume)"; local rc; rc="$(lastrc)"
  [ "$rc" -eq 0 ] && ok "(z9) exits 0" || no "(z9) expected exit 0, got $rc"
  grep -qF -- "### Stale run lock" <<< "$ctx" \
    && ok "(z9) heading present" || no "(z9) heading missing: $ctx"
  grep -qF -- "owner=automate:stale-run" <<< "$ctx" \
    && ok "(z9) owner surfaced in the meta line" || no "(z9) owner missing: $ctx"
  grep -qF -- "session_id=sess-dead-old" <<< "$ctx" \
    && ok "(z9) session_id surfaced in the meta line" || no "(z9) session_id missing: $ctx"
  grep -qF -- "This lock is reclaimable" <<< "$ctx" \
    && ok "(z9) reclaimable branch wording present (dead pid, age >= 1800s)" \
    || no "(z9) expected reclaimable wording, got: $ctx"
  grep -qF -- "a human may break it" <<< "$ctx" \
    && no "(z9) non-reclaimable wording should NOT also appear" \
    || ok "(z9) non-reclaimable wording correctly absent"
}
test_stale_lock_reclaimable

echo "== (z10) stale run lock: possibly-live lock (live pid) ⇒ heading + human-break wording, NOT reclaimable =="
test_stale_lock_live() {
  local r ctx now
  r="$(new_repo)"; make_plugin_active "$r"
  now="$(date +%s 2>/dev/null || echo 0)"
  # This test script's own pid ($$) is guaranteed alive for the duration of this
  # process — an old ts (age >= 1800s) still must NOT be treated as reclaimable
  # because pid liveness gates the TTL (mirrors test-run-lock.sh case 11).
  seed_run_lock "$r" "supervisor:live-run" "$$" "$((now - 2000))" "sess-live-old"
  ctx="$(run_hook_ctx "$r" resume)"; local rc; rc="$(lastrc)"
  [ "$rc" -eq 0 ] && ok "(z10) exits 0" || no "(z10) expected exit 0, got $rc"
  grep -qF -- "### Stale run lock" <<< "$ctx" \
    && ok "(z10) heading present" || no "(z10) heading missing: $ctx"
  grep -qF -- "This lock is reclaimable" <<< "$ctx" \
    && no "(z10) reclaimable wording should NOT appear for a live pid" \
    || ok "(z10) reclaimable wording correctly absent (pid alive)"
  grep -qF -- "a human may break it" <<< "$ctx" \
    && ok "(z10) human-break wording present (possibly-live branch)" \
    || no "(z10) expected human-break wording, got: $ctx"
}
test_stale_lock_live

echo "== (z11) stale run lock: dead pid but YOUNG age (< 1800s) ⇒ still non-reclaimable branch =="
test_stale_lock_young() {
  local r ctx now
  r="$(new_repo)"; make_plugin_active "$r"
  now="$(date +%s 2>/dev/null || echo 0)"
  seed_run_lock "$r" "autonomous:young-run" 999999 "$((now - 10))" "sess-dead-young"
  ctx="$(run_hook_ctx "$r" resume)"
  grep -qF -- "This lock is reclaimable" <<< "$ctx" \
    && no "(z11) reclaimable wording should NOT appear for a young (< 1800s) lock" \
    || ok "(z11) reclaimable wording correctly absent (age < TTL)"
  grep -qF -- "a human may break it" <<< "$ctx" \
    && ok "(z11) human-break wording present (young-age non-reclaimable branch)" \
    || no "(z11) expected human-break wording, got: $ctx"
}
test_stale_lock_young

echo "== (z12) no run.lock directory ⇒ no Stale run lock section at all =="
test_no_stale_lock() {
  local r ctx
  r="$(new_repo)"; make_plugin_active "$r"
  ctx="$(run_hook_ctx "$r" resume)"
  grep -qF -- "### Stale run lock" <<< "$ctx" \
    && no "(z12) heading present with no .supervisor/run.lock at all" \
    || ok "(z12) no heading when unlocked"
}
test_no_stale_lock

echo "== (z13) stale run lock: live but REUSED pid (pid_start mismatch) ⇒ (dead) + reclaimable, as run-lock.sh reads it =="
# Section 5b takes run-lock.sh's own `liveness` verdict — a kill -0-only restatement would print
# (alive) here and advise --force-unlock although the next acquire reclaims the lock.
test_stale_lock_reused_pid() {
  local r ctx now rl
  rl="$SCRIPT_DIR/run-lock.sh"
  r="$(new_repo)"; make_plugin_active "$r"
  now="$(date +%s 2>/dev/null || echo 0)"
  seed_run_lock "$r" "supervisor:reused" "$$" "$((now - 2000))" "sess-reused"
  printf 'pid_source\tclaude_pid\npid_start\t%s\n' "Thu Jan  1 00:00:00 1970" >> "$r/.supervisor/run.lock/meta"
  ctx="$(run_hook_ctx "$r" resume)"
  grep -qF -- "pid=$$ (dead)" <<< "$ctx" \
    && ok "(z13) a live pid with a mismatched pid_start reads (dead)" \
    || no "(z13) expected 'pid=$$ (dead)', got: $ctx"
  grep -qF -- "This lock is reclaimable" <<< "$ctx" \
    && ok "(z13) reclaimable wording present — agrees with run-lock.sh's reclaim" \
    || no "(z13) expected reclaimable wording, got: $ctx"
  [ "$(bash "$rl" liveness --root "$r")" = dead ] \
    && ok "(z13) run-lock.sh liveness agrees: dead" || no "(z13) run-lock.sh liveness disagrees"
  # Equal pid_start (run-lock.sh's own pinned form) ⇒ alive, never reclaimable.
  r="$(new_repo)"; make_plugin_active "$r"
  seed_run_lock "$r" "supervisor:same" "$$" "$((now - 2000))" "sess-same"
  printf 'pid_source\tclaude_pid\npid_start\t%s\n' \
    "$(env TZ=UTC0 LC_ALL=C ps -o lstart= -p "$$" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')" \
    >> "$r/.supervisor/run.lock/meta"
  ctx="$(run_hook_ctx "$r" resume)"
  grep -qF -- "pid=$$ (alive)" <<< "$ctx" && ! grep -qF -- "This lock is reclaimable" <<< "$ctx" \
    && ok "(z13) a live pid with an EQUAL pid_start reads (alive), not reclaimable" \
    || no "(z13) equal pid_start should read alive: $ctx"
}
test_stale_lock_reused_pid

# ---- Branch mode: the offline meta-base hint (skills/automate-loop/SKILL.md §"Branch mode") ----
# Mode on + no <gitdir>/meta-base ⇒ exactly ONE hint line, with NO network (a git shim on PATH
# records every fetch / ls-remote and origin points at an unreachable URL); meta-base present ⇒ no
# line; mode off ⇒ output byte-identical to a hook copy whose hint function is stubbed out.
test_branch_mode_hint() {
  local r gshim real_git log hint n ctx_s ctx_r mutd off_a off_b
  real_git="$(command -v git)"
  gshim="$(mktmp)"; log="$ROOT/git-net.log"; : > "$log"
  printf '#!/usr/bin/env bash\ncase " $* " in *" fetch "*|*" ls-remote "*|*" pull "*|*" remote update "*) echo "$*" >> "%s" ;; esac\nexec "%s" "$@"\n' "$log" "$real_git" > "$gshim/git"
  chmod +x "$gshim/git"
  r="$(new_repo)"; make_plugin_active "$r"
  git -C "$r" remote add origin "https://unreachable.invalid/acme/widgets.git"
  printf '.supervisor/\n' > "$r/.gitignore"
  bash "$SCRIPT_DIR/setup-memory.sh" --root "$r" apply --branch-mode loomwright-meta >/dev/null 2>&1; rm -f "$r"/.gitignore.backup.*
  hint='past runs for this project are recorded on branch `loomwright-meta`, and this copy has not fetched them yet — get them with `meta-sync.sh pull`'
  ctx_s="$(PATH="$gshim:$PATH" run_hook_ctx "$r" startup)"
  n="$(printf '%s\n' "$ctx_s" | grep -cF "$hint")"
  [ "$n" = 1 ] && ok "branch mode: startup carries exactly ONE meta-base hint line" || no "branch mode: startup hint count=$n ctx='$ctx_s'"
  ctx_r="$(PATH="$gshim:$PATH" run_hook_ctx "$r" resume)"
  n="$(printf '%s\n' "$ctx_r" | grep -cF "$hint")"
  [ "$n" = 1 ] && ok "branch mode: resume carries exactly ONE meta-base hint line" || no "branch mode: resume hint count=$n"
  [ ! -s "$log" ] && [ ! -e "$r/.git/FETCH_HEAD" ] && ok "branch mode: NO network call (no fetch / ls-remote, no FETCH_HEAD)" || no "branch mode: network git calls: $(cat "$log")"
  [ "$(lastrc)" = 0 ] && ok "branch mode: hook exits 0" || no "branch mode: rc=$(lastrc)"
  rm -rf "$r/.supervisor"
  ctx_r="$(PATH="$gshim:$PATH" run_hook_ctx "$r" resume)"
  grep -qF "$hint" < <(printf '%s' "$ctx_r") && ok "branch mode: a clone with NO .supervisor/ still gets the hint on resume" || no "branch mode: no hint without .supervisor/ ('$ctx_r')"
  make_plugin_active "$r"
  printf 'deadbeef\n' > "$r/.git/meta-base"
  ctx_s="$(run_hook_ctx "$r" startup)"; ctx_r="$(run_hook_ctx "$r" resume)"
  if grep -qF 'has not fetched them yet' < <(printf '%s\n%s' "$ctx_s" "$ctx_r"); then no "branch mode: meta-base present still emits the hint"; else ok "branch mode: meta-base present ⇒ no hint line"; fi
  # Mode off ⇒ byte-identical to a copy of the hook whose hint function returns nothing.
  mutd="$(mktmp)"; cp "$SCRIPT_DIR"/*.sh "$SCRIPT_DIR"/*.py "$mutd/" 2>/dev/null; cp -R "$SCRIPT_DIR/setup-memory.d" "$mutd/"
  awk '/^meta_branch_hint_line\(\) \{$/ { print; print "  return 0"; next } { print }' "$HOOK" > "$mutd/session-resume.sh"
  # Two identical repos per source: the hook's debounce markers live in the repo, so a second run in
  # the SAME repo would differ for reasons unrelated to branch mode.
  local ra rb
  for src in startup resume; do
    ra="$(new_repo)"; make_plugin_active "$ra"; printf '.supervisor/\n' > "$ra/.gitignore"
    rb="$(new_repo)"; make_plugin_active "$rb"; printf '.supervisor/\n' > "$rb/.gitignore"
    off_a="$(cd "$ra" && printf '{"source":"%s"}' "$src" | bash "$HOOK" 2>/dev/null)"
    off_b="$(cd "$rb" && printf '{"source":"%s"}' "$src" | bash "$mutd/session-resume.sh" 2>/dev/null)"
    off_b="${off_b//$rb/$ra}"
    [ "$off_a" = "$off_b" ] && ok "branch mode OFF: $src output byte-identical to the hint-free hook" || no "branch mode OFF: $src output differs"
  done
}
test_branch_mode_hint

# ---- Branch mode: the mode reader runs AT MOST ONCE per invocation, output unchanged ----
# A counting stub setup-memory.sh (answering what the real reader would) beside a copy of the hook:
# every arm — startup, resume, resume with NO .supervisor/, meta-base present, mode off — must invoke
# it exactly once, and print exactly what the real hook prints for an identical repo. A mutant that
# adds a second read proves the counter is not vacuous.
test_branch_mode_single_read() {
  local sd cnt r_real r_stub ans case_ src out_real out_stub n mutd
  sd="$(mktmp)"; cp "$SCRIPT_DIR"/*.sh "$SCRIPT_DIR"/*.py "$sd/" 2>/dev/null
  cnt="$ROOT/mode-calls.cnt"
  fr_stub() {  # <answer> — write the counting stub
    printf '#!/usr/bin/env bash\necho x >> "%s"\nfor a in "$@"; do [ "$a" = mode ] && { echo "%s"; exit 0; }; done\nexit 0\n' "$cnt" "$1" > "$sd/setup-memory.sh"
  }
  fr_pair() {  # <case> → two identical repos ($r_real, $r_stub) set up for <case>
    local r
    for r in a b; do
      r="$(new_repo)"; make_plugin_active "$r"; printf '.supervisor/\n' > "$r/.gitignore"
      case "$1" in
        on|on-nosup|on-metabase)
          bash "$SCRIPT_DIR/setup-memory.sh" --root "$r" apply --branch-mode loomwright-meta >/dev/null 2>&1; rm -f "$r"/.gitignore.backup.* ;;
      esac
      [ "$1" = on-nosup ] && rm -rf "$r/.supervisor"
      [ "$1" = on-metabase ] && printf 'deadbeef\n' > "$r/.git/meta-base"
      if [ -z "${r_real:-}" ]; then r_real="$r"; else r_stub="$r"; fi
    done
  }
  for case_ in on on-nosup on-metabase off; do
    [ "$case_" = off ] && ans="off" || ans="on loomwright-meta"
    fr_stub "$ans"
    for src in startup resume; do
      r_real=""; r_stub=""; fr_pair "$case_"
      out_real="$(cd "$r_real" && printf '{"source":"%s"}' "$src" | bash "$HOOK" 2>/dev/null)"
      : > "$cnt"
      out_stub="$(cd "$r_stub" && printf '{"source":"%s"}' "$src" | bash "$sd/session-resume.sh" 2>/dev/null)"
      n="$(wc -l < "$cnt" | tr -d ' ')"
      [ "$n" = 1 ] && ok "branch mode ($case_, $src): setup-memory.sh mode invoked exactly once" || no "branch mode ($case_, $src): mode invoked ${n}x"
      out_stub="${out_stub//$r_stub/$r_real}"
      [ "$out_real" = "$out_stub" ] && ok "branch mode ($case_, $src): output identical to the real hook" || no "branch mode ($case_, $src): output differs from the real hook"
    done
  done
  # Mutation self-check: a second, uncached read before the dispatch is counted.
  mutd="$(mktmp)"; cp "$sd"/* "$mutd/"
  awk '/^load_meta_hint$/ && !d { print "meta_branch_hint_line >/dev/null"; d = 1 } { print }' "$sd/session-resume.sh" > "$mutd/session-resume.sh"
  fr_stub "on loomwright-meta"; cp "$sd/setup-memory.sh" "$mutd/setup-memory.sh"
  r_real=""; r_stub=""; fr_pair on
  : > "$cnt"; (cd "$r_stub" && printf '{"source":"resume"}' | bash "$mutd/session-resume.sh" >/dev/null 2>&1)
  n="$(wc -l < "$cnt" | tr -d ' ')"
  if cmp -s "$sd/session-resume.sh" "$mutd/session-resume.sh"; then no "branch mode: mutation self-check changed nothing — inconclusive"
  elif [ "$n" = 2 ]; then ok "branch mode: mutation self-check — a second read is counted (2x), so the once-only assertion is load-bearing"
  else no "branch mode: mutation self-check counted ${n}x (expected 2)"; fi
}
test_branch_mode_single_read

# ---- Branch mode: the hint reads the RUN ROOT's meta-base, never the first listed worktree's ----
# P is a branch-mode primary (its mode line committed, so a linked worktree L of it carries it too);
# each checkout has its own <gitdir>/meta-base. From L the hint reflects L's meta-base (P synced, L
# not ⇒ the hint); the primary twin reflects P's, as at base (L synced, P not ⇒ the hint in P, none
# in L); a dangling run-root link in L falls back to L's own toplevel; a standalone copy of the
# hook with no run-root.sh beside it reads $PWD. Every run exits 0.
test_branch_mode_hint_run_root() {
  local p l gl hint n ctx sd
  hint='past runs for this project are recorded on branch `loomwright-meta`, and this copy has not fetched them yet — get them with `meta-sync.sh pull`'
  p="$(new_repo)"; printf '.supervisor/\n' > "$p/.gitignore"
  bash "$SCRIPT_DIR/setup-memory.sh" --root "$p" apply --branch-mode loomwright-meta >/dev/null 2>&1; rm -f "$p"/.gitignore.backup.*
  git -C "$p" add .gitignore >/dev/null 2>&1 && git -C "$p" commit -qm mode >/dev/null 2>&1
  l="$(mktmp)/l"; git -C "$p" worktree add -q -b l "$l" >/dev/null 2>&1
  make_plugin_active "$p"; make_plugin_active "$l"
  gl="$(git -C "$l" rev-parse --absolute-git-dir 2>/dev/null)"
  hint_n() { printf '%s\n' "$1" | grep -cF "$hint"; }
  [ -d "$l" ] && [ -n "$gl" ] && [ "$gl" != "$p/.git" ] && [ "$(bash "$SCRIPT_DIR/setup-memory.sh" --root "$l" mode 2>/dev/null)" = "on loomwright-meta" ] \
    && ok "branch mode run root: fixture — a linked worktree of a branch-mode primary, its own git dir" || no "branch mode run root: fixture (l=$l gl=$gl)"
  # (1) the primary synced, the linked worktree never pulled.
  printf 'deadbeef\n' > "$p/.git/meta-base"; rm -f "$gl/meta-base"
  ctx="$(run_hook_ctx "$l" resume)"; n="$(hint_n "$ctx")"
  [ "$n" = 1 ] && [ "$(lastrc)" = 0 ] && ok "branch mode run root: from a linked worktree the hint reflects ITS meta-base (absent ⇒ ONE hint), not the primary's" || no "branch mode run root: linked worktree hint count=$n rc=$(lastrc)"
  ctx="$(run_hook_ctx "$p" resume)"; n="$(hint_n "$ctx")"
  [ "$n" = 0 ] && ok "branch mode run root: ... and the synced primary itself gets no hint" || no "branch mode run root: synced primary hint count=$n"
  # (2) AC4 twin: the linked worktree synced, the primary not ⇒ the primary's hint, as at base.
  rm -f "$p/.git/meta-base"; printf 'deadbeef\n' > "$gl/meta-base"
  ctx="$(run_hook_ctx "$p" resume)"; n="$(hint_n "$ctx")"
  [ "$n" = 1 ] && [ "$(lastrc)" = 0 ] && ok "branch mode run root: primary twin — the primary's hint reflects the primary's meta-base (absent ⇒ ONE hint)" || no "branch mode run root: primary twin hint count=$n rc=$(lastrc)"
  ctx="$(run_hook_ctx "$l" resume)"; n="$(hint_n "$ctx")"
  [ "$n" = 0 ] && ok "branch mode run root: ... and the synced linked worktree gets no hint" || no "branch mode run root: synced linked worktree hint count=$n"
  # (3) AC6: a dangling run-root link in L ⇒ L's own toplevel (P synced, L not ⇒ the hint), exit 0.
  printf 'deadbeef\n' > "$p/.git/meta-base"; rm -f "$gl/meta-base"
  printf '%s\n' "$ROOT/no-such-run-root" > "$gl/loomwright-run-root"
  ctx="$(run_hook_ctx "$l" resume)"; n="$(hint_n "$ctx")"
  [ "$n" = 1 ] && [ "$(lastrc)" = 0 ] && ok "branch mode run root: a dangling run-root link falls back to the worktree's own toplevel (ONE hint), exit 0" || no "branch mode run root: dangling link hint count=$n rc=$(lastrc)"
  rm -f "$gl/loomwright-run-root"
  # (4) AC6: a standalone copy (no run-root.sh beside it) ⇒ $PWD, never the first listed worktree.
  sd="$(mktmp)"; cp "$HOOK" "$SCRIPT_DIR/setup-memory.sh" "$sd/"; cp -R "$SCRIPT_DIR/setup-memory.d" "$sd/" 2>/dev/null
  ctx="$(ctx_of "$(cd "$l" && printf '{"source":"resume"}' | bash "$sd/session-resume.sh" 2>/dev/null)")"
  n="$(hint_n "$ctx")"
  { [ ! -e "$sd/run-root.sh" ] && [ "$n" = 1 ]; } && ok "branch mode run root: a standalone hook copy with no run-root.sh reads \$PWD (the linked worktree's ONE hint)" || no "branch mode run root: standalone copy hint count=$n"
}
test_branch_mode_hint_run_root

# ============================================================================
echo "== (za)-(zf) /automate surfacing (automate-followups/32 Part A): merged-not-closed-out + live watcher =="
# SKILL §6 "Post-merge close-out" → "SessionStart surfacing". A stub gh records
# every invocation; per-URL states come from files; `exec sleep` simulates a hang.
AGH="$(mktmp)"; AGHLOG="$AGH/calls.log"; : > "$AGHLOG"
cat > "$AGH/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$AGH_DIR/calls.log"
[ -f "$AGH_DIR/fail" ] && exit 1
[ -f "$AGH_DIR/hang" ] && exec sleep 30
n="${3##*/}"; st="$(cat "$AGH_DIR/state.$n" 2>/dev/null || echo OPEN)"
if [ "$st" = MERGED ]; then printf '{"state":"MERGED","mergedAt":"2026-10-05T00:00:00Z"}\n'; else printf '{"state":"%s","mergedAt":null}\n' "$st"; fi
STUB
chmod +x "$AGH/gh"
au_rf() { # <repo> <run_id> <pr_n> [<status>] [<run status>]
  mkdir -p "$1/.supervisor/automate"
  printf '# Automate Run: t\n## Status: %s\n## Queue\n- [ ] q/%s.md\n## Current\n- item: q/%s.md | status: %s | pr: https://github.com/acme/w/pull/%s | branch: b%s\n- pause_reason: awaiting_merge\n## Progress\n- t0 picked q/%s.md\n' \
    "${5:-paused}" "$3" "$3" "${4:-awaiting_merge}" "$3" "$3" "$3" > "$1/.supervisor/automate/$2.md"
}
au_hook() { # <repo> <source> [env…]
  local r="$1" src="$2"; shift 2
  local out
  out="$( cd "$r" && printf '{"source":"%s"}' "$src" | env AGH_DIR="$AGH" LOOMWRIGHT_GH_BIN="$AGH/gh" "$@" bash "$HOOK" 2>/dev/null )"
  printf '%s' "$?" > "$RCFILE"
  ctx_of "$out"
}
MLINE='automate: automate-a item q/7.md PR https://github.com/acme/w/pull/7 merged but not closed out — /automate --resume closes it out'
# (za) resume: merged ⇒ the line; OPEN / Current done / Status done ⇒ nothing extra.
R="$(new_repo)"; make_plugin_active "$R"
au_rf "$R" automate-a 7; au_rf "$R" automate-b 8; au_rf "$R" automate-c 9 done; au_rf "$R" automate-d 10 awaiting_merge done
echo MERGED > "$AGH/state.7"; echo OPEN > "$AGH/state.8"; echo MERGED > "$AGH/state.9"; echo MERGED > "$AGH/state.10"
: > "$AGHLOG"; c="$(au_hook "$R" resume)"
[ "$(lastrc)" = 0 ] && grep -qxF -- "$MLINE" <<<"$c" && ok "(za) resume: a merged, not-done ## Current PR ⇒ the merged-but-not-closed-out line" || no "(za) ctx: $(grep automate: <<<"$c")"
[ "$(grep -c '^automate: ' <<<"$c")" = 1 ] && ok "(za) OPEN PR / ## Current done / ## Status done ⇒ no line" || no "(za) extra lines: $(grep '^automate: ' <<<"$c" | tr '\n' '|')"
[ "$(wc -l < "$AGHLOG" | tr -d ' ')" = 2 ] && ok "(za) gh called only for the two in-flight PRs (done items cost nothing)" || no "(za) gh calls: $(wc -l < "$AGHLOG")"
# (zg) S3 wave-1 review: a run file whose title starts with a BOM and 2 spaces of indent is still a run
# file (is_run_file's tolerated forms) — the probe must not skip it silently.
R2="$(new_repo)"; make_plugin_active "$R2"
au_rf "$R2" automate-a 7
f="$R2/.supervisor/automate/automate-a.md"; { printf '\357\273\277  '; cat "$f"; } > "$f.tmp" && mv "$f.tmp" "$f"
echo MERGED > "$AGH/state.7"; : > "$AGHLOG"; c="$(au_hook "$R2" resume)"
grep -qxF -- "$MLINE" <<<"$c" && ok "(zg) a BOM + indented title is still a run file: the merged-but-not-closed-out line prints" || no "(zg) ctx: $(grep automate: <<<"$c")"
for v in _RUN_TITLE_BOM RUN_TITLE_ERE; do
  a="$(grep -E "^${v}=" "$SCRIPT_DIR/automate-helpers.sh")"; b="$(grep -E "^${v}=" "$HOOK")"
  [ -n "$a" ] && [ "$a" = "$b" ] && ok "(zg) $v is byte-identical in automate-helpers.sh and session-resume.sh" || no "(zg) $v drifted: helpers='$a' hook='$b'"
done
# (zb) startup: OFFLINE — zero gh calls even with a merged in-flight PR present. pa25 AC6: the
# fixture also carries a requirements tree with one merged_unstamped item, and the gh stub is ALSO
# first on PATH, so the backlog nudge's reader runs (its line is asserted, so the leg is not
# vacuous) and still makes no gh call by either name.
mkdir -p "$R/.supervisor/requirements"
printf '# req\n\n## Status: pending\n' > "$R/.supervisor/requirements/01-zb.md"
printf '# Automate Run: t\n## Status: done\n## Queue\n- [x] .supervisor/requirements/01-zb.md\n## Current\n- item: null\n## Progress\n' \
  > "$R/.supervisor/automate/automate-2026-09-01-100000.md"
: > "$AGHLOG"; c="$(au_hook "$R" startup PATH="$AGH:$PATH")"
[ "$(lastrc)" = 0 ] && [ ! -s "$AGHLOG" ] && ! grep -q 'merged but not closed out' <<<"$c" && ok "(zb) startup: zero gh calls, no merge check (the startup arm stays offline)" || no "(zb) startup gh calls: $(wc -l < "$AGHLOG")"
grep -qxF -- 'Backlog items waiting for you to confirm whether they are done: 1. Check and mark them with /backlog --verify' <<<"$c" && ok "(zb) the backlog nudge ran in that same startup (its line printed) with gh still called zero times" || no "(zb) backlog nudge did not run: $c"
# (zc) gh absent / failing / hanging ⇒ `merge state unverified`, exit 0.
ULINE='automate: automate-a item q/7.md PR https://github.com/acme/w/pull/7 merge state unverified'
c="$(au_hook "$R" resume LOOMWRIGHT_GH_BIN="$AGH/no-such-gh")"
[ "$(lastrc)" = 0 ] && grep -qxF -- "$ULINE" <<<"$c" && ok "(zc) gh absent ⇒ '… merge state unverified', exit 0" || no "(zc) gh absent: $(grep automate: <<<"$c")"
touch "$AGH/fail"; c="$(au_hook "$R" resume)"; rm -f "$AGH/fail"
[ "$(lastrc)" = 0 ] && grep -qxF -- "$ULINE" <<<"$c" && ! grep -q 'merged but not' <<<"$c" && ok "(zc) gh failing ⇒ unverified, never a guess" || no "(zc) gh failing: $(grep automate: <<<"$c")"
touch "$AGH/hang"; t0="$(date +%s)"; c="$(au_hook "$R" resume LOOMWRIGHT_SR_GH_TIMEOUT=1)"; t1="$(date +%s)"; rm -f "$AGH/hang"
[ "$(lastrc)" = 0 ] && grep -qxF -- "$ULINE" <<<"$c" && [ $((t1 - t0)) -lt 15 ] && ok "(zc) a hanging gh is killed at the deadline ⇒ unverified ($((t1 - t0))s for two calls at 1s)" || no "(zc) hang: $((t1 - t0))s $(grep automate: <<<"$c")"
# (zd) cap: 7 merged in-flight runs ⇒ exactly 5 gh calls, 5 merged lines + 2 unverified.
R2="$(new_repo)"; make_plugin_active "$R2"
for n in 21 22 23 24 25 26 27; do au_rf "$R2" "automate-$n" "$n"; echo MERGED > "$AGH/state.$n"; done
: > "$AGHLOG"; c="$(au_hook "$R2" resume)"
[ "$(wc -l < "$AGHLOG" | tr -d ' ')" = 5 ] && [ "$(grep -c 'merged but not closed out' <<<"$c")" = 5 ] && [ "$(grep -c 'merge state unverified$' <<<"$c")" = 2 ] && [ "$(lastrc)" = 0 ] \
  && ok "(zd) cap: 5 gh calls per SessionStart; the 2 items past the cap print unverified" || no "(zd) calls=$(wc -l < "$AGHLOG") merged=$(grep -c 'merged but' <<<"$c") unverified=$(grep -c unverified <<<"$c")"
# (zh) automate-followups/36 A2: ONE overall deadline across the gh calls. Five in-flight runs and a
# hanging gh at a 1 s per-call timeout used to cost 5 calls / ~5 s (25 s at the 5 s default); with
# LOOMWRIGHT_SR_GH_DEADLINE=2 the budget is spent by the second call (10 + 10 ticks), so exactly 2 gh
# calls run and all five items print `merge state unverified`, exit 0. Counted calls, not wall time,
# are the assertion (deterministic under a loaded pool); elapsed is reported only.
R4="$(new_repo)"; make_plugin_active "$R4"
for n in 31 32 33 34 35; do au_rf "$R4" "automate-$n" "$n"; done
zh_run() { # [<hook>] — runs the hook (or a mutant copy) over R4 with gh hanging; sets ZH_OUT / ZH_SECS
  local hk="${1:-$HOOK}" t0 t1
  : > "$AGHLOG"; touch "$AGH/hang"; t0="$(date +%s)"
  ZH_OUT="$( cd "$R4" && printf '{"source":"resume"}' | env AGH_DIR="$AGH" LOOMWRIGHT_GH_BIN="$AGH/gh" LOOMWRIGHT_SR_GH_TIMEOUT=1 LOOMWRIGHT_SR_GH_DEADLINE=2 bash "$hk" 2>/dev/null )"
  printf '%s' "$?" > "$RCFILE"; t1="$(date +%s)"; rm -f "$AGH/hang"
  ZH_OUT="$(ctx_of "$ZH_OUT")"; ZH_SECS=$((t1 - t0))
}
zh_run
[ "$(lastrc)" = 0 ] && [ "$(wc -l < "$AGHLOG" | tr -d ' ')" = 2 ] && [ "$(grep -c 'merge state unverified$' <<<"$ZH_OUT")" = 5 ] \
  && ok "(zh) overall deadline: a hanging gh costs 2 calls (budget spent), not 5; all five items unverified, exit 0 (${ZH_SECS}s)" \
  || no "(zh) calls=$(wc -l < "$AGHLOG") unverified=$(grep -c 'merge state unverified$' <<<"$ZH_OUT") rc=$(lastrc) ${ZH_SECS}s"
# Mutation control: the pre-fix probe (per-call timeout only, no shared budget) makes all 5 calls.
ZHM="$(mktmp)"; cp "$SCRIPT_DIR"/*.sh "$ZHM/" 2>/dev/null; cp -R "$SCRIPT_DIR/setup-memory.d" "$ZHM/"
sed -e 's/^    if \[ "\$calls" -ge 5 \] || \[ "\$left" -le 0 \]; then state=unverified$/    if [ "$calls" -ge 5 ]; then state=unverified  # mutant: no overall deadline/' \
    -e 's/^  case "\$max" in .*$/  :  # mutant: no budget clamp/' "$HOOK" > "$ZHM/session-resume.sh"
if grep -q 'mutant: no overall deadline' "$ZHM/session-resume.sh" && grep -q 'mutant: no budget clamp' "$ZHM/session-resume.sh" && bash -n "$ZHM/session-resume.sh"; then
  zh_run "$ZHM/session-resume.sh"
  [ "$(wc -l < "$AGHLOG" | tr -d ' ')" = 5 ] \
    && ok "(zh) mutation control: without the overall deadline the same probe makes 5 gh calls (${ZH_SECS}s) — the call-count assertion is load-bearing" \
    || no "(zh) mutation control did not discriminate: calls=$(wc -l < "$AGHLOG")"
else
  no "(zh) mutation control: mutant not built"
fi
# (ze) live watcher ⇒ the line on startup AND resume; a stale or recycled-pid marker ⇒ nothing.
R3="$(new_repo)"; make_plugin_active "$R3"; mkdir -p "$R3/.supervisor/automate"
WD="$(mktmp)"; printf '#!/usr/bin/env bash\nwhile :; do sleep 1; done\n' > "$WD/automate-merge-watch.sh"
WPR="https://github.com/acme/w/pull/31"
bash "$WD/automate-merge-watch.sh" "$R3/.supervisor/automate/automate-w.md" q/31.md "$WPR" & WPID=$!
sleep 1 & SPID=$!
printf 'pid\t%s\npr_url\t%s\nstarted\tx\n' "$WPID" "$WPR" > "$R3/.supervisor/automate/automate-w.merge-watch"
printf 'pid\t%s\npr_url\t%s\nstarted\tx\n' "$SPID" "https://github.com/acme/w/pull/32" > "$R3/.supervisor/automate/automate-recycled.merge-watch"
printf 'pid\t999999\npr_url\t%s\nstarted\tx\n' "https://github.com/acme/w/pull/33" > "$R3/.supervisor/automate/automate-dead.merge-watch"
WLINE="automate: a background watcher (pid $WPID) is waiting for PR $WPR to be merged, then it finishes run automate-w"
: > "$AGHLOG"
for src in startup resume; do
  c="$(au_hook "$R3" "$src")"
  [ "$(lastrc)" = 0 ] && grep -qxF -- "$WLINE" <<<"$c" && [ "$(grep -c '^automate: ' <<<"$c")" = 1 ] && ok "(ze) $src: the live-watcher line, and nothing for a recycled or dead pid" || no "(ze) $src: $(grep '^automate' <<<"$c" | tr '\n' '|')"
done
[ ! -s "$AGHLOG" ] && ok "(ze) a watcher-only repo makes no gh call (no in-flight run file)" || no "(ze) gh called"
[ -f "$R3/.supervisor/automate/automate-dead.merge-watch" ] && ok "(ze) stale markers are ignored, never cleaned" || no "(ze) stale marker removed"
kill "$WPID" "$SPID" 2>/dev/null; wait "$WPID" "$SPID" 2>/dev/null
# (zf) nothing to report ⇒ no header, no 'none', on either arm.
R4="$(new_repo)"; make_plugin_active "$R4"; mkdir -p "$R4/.supervisor/automate"
for src in startup resume; do
  c="$(au_hook "$R4" "$src")"
  [ "$(lastrc)" = 0 ] && ! grep -qE '^automate: |/automate in-flight items' <<<"$c" && ok "(zf) $src: nothing in flight ⇒ nothing printed (no header)" || no "(zf) $src printed: $(grep -E 'automate' <<<"$c" | tr '\n' '|')"
done
# (zf) mutation control: an unconditional header turns the (zf) assertion red.
md="$(mktmp)"; copy_hook_full "$md" 2>/dev/null || cp "$HOOK" "$md/session-resume.sh"
sed 's/^if \[ -n "\$AUTOMATE_SR\$WATCH_SR" \]; then$/if true; then/' "$HOOK" > "$md/session-resume.sh"
if cmp -s "$HOOK" "$md/session-resume.sh"; then no "(zf) header mutant changed nothing"
else
  c="$(ctx_of "$( cd "$R4" && printf '{"source":"resume"}' | bash "$md/session-resume.sh" 2>/dev/null )")"
  grep -q '/automate in-flight items' <<<"$c" && ok "(zf) control: an unconditional header is caught" || no "(zf) control did not discriminate"
fi

# ============================================================================
echo "== (bp1)-(bp7) Background processes attention line (af/39g AC3): startup-arm block 6 + resume =="
# The hook reaches the registry ONLY through `proc-registry.sh summary --scan`, so every fixture here
# is a registry dir (LOOMWRIGHT_PROC_REGISTRY_DIR) plus, where a snapshot matters, a one-row ps
# snapshot (LOOMWRIGHT_PROC_PS_SNAPSHOT) — never the live machine. The orphaned entry is registered
# against a real sleeper (register needs a live pid), its row is captured into the snapshot, then the
# sleeper is killed and its repo dir removed: the snapshot keeps it "running", the missing repo makes
# it orphaned, and nothing is left alive for the ci-local leak gate.
BP="$(mktmp)"; BPREG="$BP/reg"; mkdir -p "$BPREG"; BPSNAP="$BP/snap"
BPLINE='**Background processes:** 1 need a look — 0 running longer than expected, 1 still running though the run that started them is gone or finished, 0 that look like the plugin'"'"'s but are not in its process list. List them with `proc-registry.sh list --scan`; stop the plugin'"'"'s own with `proc-registry.sh reap` (without --apply it only shows what it would stop), and the others with `/janitor`'
mkdir -p "$BP/gone-repo"
sleep 300 & BPPID=$!
LOOMWRIGHT_PROC_REGISTRY_DIR="$BPREG" bash "$SCRIPT_DIR/proc-registry.sh" register --pid "$BPPID" --kind lane \
  --purpose "test-session-resume orphan fixture" --repo "$BP/gone-repo" >/dev/null 2>&1
env TZ=UTC0 LC_ALL=C ps -A -ww -o pid=,ppid=,lstart=,etime=,command= 2>/dev/null | awk -v p="$BPPID" '$1 == p' > "$BPSNAP"
kill "$BPPID" 2>/dev/null; wait "$BPPID" 2>/dev/null
rm -rf "$BP/gone-repo"
bp_hook() { # <hook> <repo> <source> [env…] — raw stdout; rc to RCFILE
  local hk="$1" r="$2" src="$3" out; shift 3
  out="$( cd "$r" && printf '{"source":"%s"}' "$src" | env LOOMWRIGHT_PROC_REGISTRY_DIR="$BPREG" LOOMWRIGHT_PROC_PS_SNAPSHOT="$BPSNAP" "$@" bash "$hk" 2>/dev/null )"
  printf '%s' "$?" > "$RCFILE"
  printf '%s' "$out"
}
if [ "$(ls "$BPREG"/*.json 2>/dev/null | wc -l | tr -d ' ')" = 1 ] && [ -s "$BPSNAP" ]; then
  BPR="$(new_repo)"; make_plugin_active "$BPR"
  # (bp1) one orphaned entry ⇒ exactly ONE line, on startup and on resume.
  for src in startup resume; do
    c="$(ctx_of "$(bp_hook "$HOOK" "$BPR" "$src")")"
    [ "$(lastrc)" = 0 ] && [ "$(grep -cxF -- "$BPLINE" <<<"$c")" = 1 ] && [ "$(grep -c 'Background processes' <<<"$c")" = 1 ] \
      && ok "(bp1) $src: one orphaned entry ⇒ exactly one Background processes line" || no "(bp1) $src: $(grep -F 'Background' <<<"$c" | tr '\n' '|') rc=$(lastrc)"
  done
  # ... and on startup with nothing else to say, that line IS the whole additionalContext.
  c="$(ctx_of "$(bp_hook "$HOOK" "$BPR" startup)")"
  [ "$c" = "$BPLINE" ] && ok "(bp1) startup: the line is the whole envelope (one block, no separator)" || no "(bp1) startup body: $c"
  # (bp2) the sibling's own line is what the hook parses — the same summary, read independently.
  s="$(LOOMWRIGHT_PROC_REGISTRY_DIR="$BPREG" LOOMWRIGHT_PROC_PS_SNAPSHOT="$BPSNAP" bash "$SCRIPT_DIR/proc-registry.sh" summary --scan 2>/dev/null)"
  [ "$s" = "proc-registry: summary — 1 entries: 0 running, 0 overdue, 1 orphaned, 0 finished; 0 unregistered" ] \
    && ok "(bp2) the derived-from summary line: 1 orphaned, 0 unregistered" || no "(bp2) summary: $s"
  # (bp3) nothing overdue / orphaned / unregistered ⇒ no line; a startup with nothing else to say is EMPTY.
  BPEMPTY="$BP/empty-reg"; mkdir -p "$BPEMPTY"
  for src in startup resume; do
    raw="$(bp_hook "$HOOK" "$BPR" "$src" LOOMWRIGHT_PROC_REGISTRY_DIR="$BPEMPTY")"
    [ "$(lastrc)" = 0 ] && ! grep -q 'Background processes' <<<"$(ctx_of "$raw")" && ok "(bp3) $src: a clean registry ⇒ no line" || no "(bp3) $src printed: $(ctx_of "$raw")"
    [ "$src" = startup ] && { [ -z "$raw" ] && ok "(bp3) startup: nothing else to say ⇒ byte-identical empty output" || no "(bp3) startup not empty: $raw"; }
  done
  # (bp4) unavailable registry (a path that is not a directory; an unreadable dir when not root) ⇒ no line, exit 0.
  : > "$BP/reg-is-a-file"
  raw="$(bp_hook "$HOOK" "$BPR" startup LOOMWRIGHT_PROC_REGISTRY_DIR="$BP/reg-is-a-file")"
  [ "$(lastrc)" = 0 ] && [ -z "$raw" ] && ok "(bp4) a registry path that is not a directory (summary: unavailable) ⇒ no line, exit 0" || no "(bp4) not-a-dir: rc=$(lastrc) $raw"
  if [ "$(id -u)" != 0 ]; then
    chmod 000 "$BPREG"
    for src in startup resume; do
      c="$(ctx_of "$(bp_hook "$HOOK" "$BPR" "$src")")"
      [ "$(lastrc)" = 0 ] && ! grep -q 'Background processes' <<<"$c" && ok "(bp4) $src: an unreadable registry ⇒ no line, exit 0" || no "(bp4) $src unreadable: rc=$(lastrc) $(grep -F Background <<<"$c")"
    done
    chmod 755 "$BPREG"
  fi
  # (bp5) an unregistered look-alike in the snapshot (no entries) ⇒ the line counts it; a plain repo stays silent.
  BPU="$BP/unreg-snap"
  printf '900201 1 Mon Jan  1 00:00:00 2001 2-00:00:00 bash /opt/lw/loomwright/scripts/leaked.sh\n' > "$BPU"
  c="$(ctx_of "$(bp_hook "$HOOK" "$BPR" startup LOOMWRIGHT_PROC_REGISTRY_DIR="$BPEMPTY" LOOMWRIGHT_PROC_PS_SNAPSHOT="$BPU")")"
  grep -qxF -- '**Background processes:** 1 need a look — 0 running longer than expected, 0 still running though the run that started them is gone or finished, 1 that look like the plugin'"'"'s but are not in its process list. List them with `proc-registry.sh list --scan`; stop the plugin'"'"'s own with `proc-registry.sh reap` (without --apply it only shows what it would stop), and the others with `/janitor`' <<<"$c" \
    && ok "(bp5) an unregistered look-alike alone ⇒ the line, counted as unregistered" || no "(bp5) ctx: $c"
  BPPLAIN="$(new_repo)"
  raw="$(bp_hook "$HOOK" "$BPPLAIN" startup)"
  [ "$(lastrc)" = 0 ] && [ -z "$raw" ] && ok "(bp5) a repo with no .supervisor/ stays silent even with an orphaned entry" || no "(bp5) plain repo printed: $raw"
  # (bp7) the SessionStart cost over a registry that was never pruned: 700 dead entries beside the one
  # orphaned entry. The hook still prints exactly the (bp1) line, and finishes in under 5 s (the
  # per-entry classifier took ~22 s over 700 at load 77; proc-registry.sh's BULK PASS reads them in one
  # pass, and test-proc-registry.sh leg_bulk_700 bounds its jq / ps calls).
  BPBIG="$BP/big-reg"; mkdir -p "$BPBIG"; cp "$BPREG"/*.json "$BPBIG/"
  i=0
  while [ "$i" -lt 700 ]; do
    printf '{"pid":%s,"pid_start":"Mon Dec  8 12:00:00 2026","cmd_hash":"sha1:0","kind":"drain","purpose":"dead","repo":null,"run_id":null,"runfile":null,"lane":null,"owner_pid":null,"owner_start":null,"max_lifetime_s":14400,"grace_s":120,"registered_at":"2026-12-08T12:00:00Z","session_id":null,"stop_hint":null}\n' "$((5000001 + i))" > "$BPBIG/$((5000001 + i))-dead.json"
    i=$((i + 1))
  done
  t0="$(date +%s)"
  c="$(ctx_of "$(bp_hook "$HOOK" "$BPR" startup LOOMWRIGHT_PROC_REGISTRY_DIR="$BPBIG")")"
  el=$(( $(date +%s) - t0 ))
  [ "$(lastrc)" = 0 ] && [ "$c" = "$BPLINE" ] && [ "$el" -lt 5 ] \
    && ok "(bp7) 700 dead entries + the orphan: the same one line, in ${el}s (< 5 s)" || no "(bp7) rc=$(lastrc) ${el}s: $c"
  [ "$(ls "$BPBIG"/*.json | wc -l | tr -d ' ')" = 701 ] \
    && ok "(bp7) ... and the hook pruned nothing (SessionStart stays read-only; register prunes)" || no "(bp7) the hook changed the registry"
  # (bp6) mutation controls (every mutant gated first). M1: delete `need a look` ⇒ (bp1) red.
  # M2: treat an unavailable summary as one item ⇒ (bp4) red.
  BPM="$(mktmp)"; cp "$SCRIPT_DIR"/*.sh "$BPM/" 2>/dev/null
  sed 's/need a look//' "$HOOK" > "$BPM/session-resume.sh"
  if gate_mutant "$HOOK" "$BPM/session-resume.sh" "(bp6) M1 'need a look' deleted"; then
    c="$(ctx_of "$(bp_hook "$BPM/session-resume.sh" "$BPR" startup)")"
    ! grep -qxF -- "$BPLINE" <<<"$c" && ok "(bp6) M1: without 'need a look' the (bp1) exact-line assertion turns red" || no "(bp6) M1 did not discriminate"
  fi
  sed 's/^  case "\$line" in \*" entries: "\*.*$/  case "$line" in *"summary — unavailable"*) line="proc-registry: summary — 1 entries: 0 running, 1 overdue, 0 orphaned, 0 finished" ;; esac  # mutant: unavailable = 1 item/' \
    "$HOOK" > "$BPM/session-resume.sh"
  if gate_mutant "$HOOK" "$BPM/session-resume.sh" "(bp6) M2 unavailable-as-one-item" && grep -q 'mutant: unavailable = 1 item' "$BPM/session-resume.sh"; then
    raw="$(bp_hook "$BPM/session-resume.sh" "$BPR" startup LOOMWRIGHT_PROC_REGISTRY_DIR="$BP/reg-is-a-file")"
    grep -q 'Background processes' <<<"$(ctx_of "$raw")" && ok "(bp6) M2: an unavailable registry reported as an item turns the (bp4) no-line assertion red" || no "(bp6) M2 did not discriminate: $raw"
  else
    no "(bp6) M2 mutant not built"
  fi
else
  no "(bp) fixture: the orphan entry or its snapshot row was not written (entries=$(ls "$BPREG" 2>/dev/null | wc -l | tr -d ' '))"
fi

# ============================================================================
echo "== (bn1)-(bn6) backlog stamp nudge (parallel-automate/25): startup-arm block 7 =="
# The reader is the sibling `automate-helpers.sh backlog --json --offline`; the hook only sums
# totals.merged_unstamped + totals.conflict. Real-reader legs run $HOOK in place (real siblings);
# reader-stub legs copy the hook beside a stub automate-helpers.sh (bn_dir) that logs every call
# and then execs the real reader, fails, prints non-JSON or hangs, per BN_MODE.
BNLINE='Backlog items waiting for you to confirm whether they are done: 1. Check and mark them with /backlog --verify'
BNMARK='.supervisor/.backlog-nudge-shown'
BNTODAY="$(date +%Y-%m-%d)"
BNYDAY="$(date -v-1d +%Y-%m-%d 2>/dev/null || date -d yesterday +%Y-%m-%d 2>/dev/null || echo 2000-01-01)"
# bn_tree <repo> [merged|clean] — one requirement item, first status line `pending`; `merged` (the
# default) adds a done run file's plain `- [x]` row for it ⇒ merged_unstamped. `clean` leaves it with
# no merge evidence ⇒ `unknown` offline (the gh-failure path), so nothing needs a stamp.
bn_tree() {
  mkdir -p "$1/.supervisor/requirements" "$1/.supervisor/automate"
  printf '# req\n\n## Status: pending\n' > "$1/.supervisor/requirements/01-bn.md"
  if [ "${2:-merged}" = merged ]; then
    printf '# Automate Run: t\n## Status: done\n## Queue\n- [x] .supervisor/requirements/01-bn.md\n## Current\n- item: null\n## Progress\n' \
      > "$1/.supervisor/automate/automate-2026-09-01-100000.md"
  fi
}
# bn_dir <hook> — prints a fresh dir holding a copy of <hook> and the stub reader.
bn_dir() {
  local d; d="$(mktmp)"; cp "$1" "$d/session-resume.sh"; : > "$d/calls.log"
  cat > "$d/automate-helpers.sh" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$d/calls.log"
case "\${BN_MODE:-real}" in
  fail) exit 3 ;;
  nonjson) echo 'not json {'; exit 0 ;;
  hang) sleep 4; : > "$d/finished"; exit 0 ;;
  *) exec bash "$SCRIPT_DIR/automate-helpers.sh" "\$@" ;;
esac
STUB
  printf '%s' "$d"
}
bn_calls() { grep -c . "$1/calls.log" 2>/dev/null | tr -d ' '; }

# (bn1) AC3: one merged_unstamped item ⇒ exactly the one line, ONE envelope; the marker holds today.
BR="$(new_repo)"; bn_tree "$BR"
raw="$(run_hook_raw "$BR" startup)"; c="$(ctx_of "$raw")"
[ "$(lastrc)" = 0 ] && [ "$c" = "$BNLINE" ] && [ "$(json_docs "$raw")" = 1 ] \
  && ok "(bn1) one merged_unstamped item ⇒ the additionalContext is exactly '$BNLINE' (one envelope)" || no "(bn1) rc=$(lastrc) ctx: $c"
[ "$(grep -cxF -- "$BNLINE" <<<"$c")" = 1 ] && ok "(bn1) the line appears exactly once" || no "(bn1) line count: $(grep -cxF -- "$BNLINE" <<<"$c")"
[ "$(head -n 1 "$BR/$BNMARK" 2>/dev/null)" = "$BNTODAY" ] && ok "(bn1) a successful read stamps today's date in $BNMARK" || no "(bn1) marker: $(cat "$BR/$BNMARK" 2>/dev/null)"
# Same day, second session: the marker silences it (and the startup is otherwise empty ⇒ zero bytes).
raw="$(run_hook_raw "$BR" startup)"
[ "$(lastrc)" = 0 ] && [ -z "$raw" ] && ok "(bn1) a second startup the same day prints nothing (once a calendar day)" || no "(bn1) second run: $raw"

# (bn2) AC3: nothing needs a stamp ⇒ no line; the startup output is byte-identical to the pre-change arm.
BC="$(new_repo)"; bn_tree "$BC" clean
raw="$(run_hook_raw "$BC" startup)"
[ "$(lastrc)" = 0 ] && [ -z "$raw" ] && ok "(bn2) no merged_unstamped / conflict item ⇒ zero bytes, rc 0" || no "(bn2) rc=$(lastrc) out: $raw"
[ "$(head -n 1 "$BC/$BNMARK" 2>/dev/null)" = "$BNTODAY" ] && ok "(bn2) the reader DID run and succeed (marker = today), so the silence is not vacuous" || no "(bn2) marker: $(cat "$BC/$BNMARK" 2>/dev/null)"
# The pre-change arm is a FIXED blob — the parent of the commit that added the nudge — never a moving
# ref (origin/main carries the nudge since it merged, so a comparison against it could only skip).
# A clone without that commit (a shallow checkout — CI's default) gets a named SKIP; a blob that
# already carries the nudge is a wrong pin and FAILs.
BN_BASE=93e1361b3b657646d3547f2aab36d3b578b6b36e
bnold="$ROOT/bn-baseline"; mkdir -p "$bnold"
if ! { git -C "$SCRIPT_DIR/../.." cat-file -e "$BN_BASE:loomwright/scripts/session-resume.sh" 2>/dev/null \
       && git -C "$SCRIPT_DIR/../.." show "$BN_BASE:loomwright/scripts/session-resume.sh" > "$bnold/session-resume.sh" 2>/dev/null \
       && [ -s "$bnold/session-resume.sh" ]; }; then
  echo "  SKIP: (bn2) pre-change baseline $BN_BASE not in this clone (shallow checkout?) — the byte-identical leg is not run; the zero-byte leg above still holds"
elif grep -q 'backlog_nudge_line' "$bnold/session-resume.sh"; then
  no "(bn2) the pinned baseline $BN_BASE already carries backlog_nudge_line — wrong pin, the comparison would be void"
else
  cp "$SCRIPT_DIR/curation-status.sh" "$SCRIPT_DIR/reconcile-jobs.sh" "$SCRIPT_DIR/brief-pointer.sh" "$bnold/"
  bo="$(new_repo)"; make_curation_pending "$bo"; bn_tree "$bo" clean
  bnw="$(new_repo)"; make_curation_pending "$bnw"; bn_tree "$bnw" clean
  oldout="$(run_alt_hook_raw "$bnold/session-resume.sh" "$bo" startup)"
  newout="$(run_hook_raw "$bnw" startup)"
  if [ -n "$oldout" ] && [ "$oldout" = "$newout" ] && [ "$(head -n 1 "$bnw/$BNMARK" 2>/dev/null)" = "$BNTODAY" ]; then
    ok "(bn2) a curation-pending, nothing-to-stamp startup is byte-identical to the pinned pre-change arm $BN_BASE (reader ran)"
  else
    no "(bn2) differs from the pinned pre-change arm $BN_BASE: old=${#oldout} new=${#newout} bytes, marker=$(cat "$bnw/$BNMARK" 2>/dev/null)"
  fi
fi

# (bn3) AC4: today's marker ⇒ no line and the reader is NOT run; yesterday's ⇒ the line, marker = today.
BD="$(bn_dir "$HOOK")"; BT="$(new_repo)"; bn_tree "$BT"
printf '%s\n' "$BNTODAY" > "$BT/$BNMARK"
c="$(ctx_of "$(run_alt_hook_raw "$BD/session-resume.sh" "$BT" startup)")"
[ "$(lastrc)" = 0 ] && [ -z "$c" ] && [ "$(bn_calls "$BD")" = 0 ] \
  && ok "(bn3) marker = today ⇒ no line and zero reader calls" || no "(bn3) today: rc=$(lastrc) calls=$(bn_calls "$BD") ctx: $c"
printf '%s\n' "$BNYDAY" > "$BT/$BNMARK"
c="$(ctx_of "$(run_alt_hook_raw "$BD/session-resume.sh" "$BT" startup)")"
[ "$(lastrc)" = 0 ] && [ "$c" = "$BNLINE" ] && [ "$(bn_calls "$BD")" = 1 ] \
  && ok "(bn3) marker = yesterday ($BNYDAY) ⇒ one reader call and the line" || no "(bn3) yesterday: rc=$(lastrc) calls=$(bn_calls "$BD") ctx: $c"
[ "$(head -n 1 "$BT/$BNMARK" 2>/dev/null)" = "$BNTODAY" ] && ok "(bn3) the marker then holds today's date" || no "(bn3) marker: $(cat "$BT/$BNMARK" 2>/dev/null)"
grep -qxF -- "backlog --json --offline --root $(cd "$BT" && pwd)" "$BD/calls.log" \
  && ok "(bn3) the reader was called as 'backlog --json --offline --root <cwd>'" || no "(bn3) reader args: $(cat "$BD/calls.log")"

# (bn4) AC5: fail-SAFE — one case per failure mode; no line, no marker, exit 0.
for mode in fail nonjson; do
  BD="$(bn_dir "$HOOK")"; BF="$(new_repo)"; bn_tree "$BF"
  raw="$(run_alt_hook_raw "$BD/session-resume.sh" "$BF" startup BN_MODE="$mode")"
  [ "$(lastrc)" = 0 ] && [ -z "$raw" ] && [ ! -e "$BF/$BNMARK" ] && [ "$(bn_calls "$BD")" = 1 ] && [ -z "$(lasterr)" ] \
    && ok "(bn4) reader $mode ⇒ no line, no marker, exit 0, nothing on stderr" || no "(bn4) $mode: rc=$(lastrc) marker=$([ -e "$BF/$BNMARK" ] && echo yes || echo no) calls=$(bn_calls "$BD") out=$raw err=$(lasterr)"
done
BD="$(bn_dir "$HOOK")"; BF="$(new_repo)"; bn_tree "$BF"
t0="$(date +%s)"; raw="$(run_alt_hook_raw "$BD/session-resume.sh" "$BF" startup BN_MODE=hang LOOMWRIGHT_SR_BACKLOG_TIMEOUT=1)"; t1="$(date +%s)"
[ "$(lastrc)" = 0 ] && [ -z "$raw" ] && [ ! -e "$BF/$BNMARK" ] && [ "$(bn_calls "$BD")" = 1 ] && [ ! -e "$BD/finished" ] \
  && ok "(bn4) reader outlives LOOMWRIGHT_SR_BACKLOG_TIMEOUT=1 ⇒ killed at the deadline (it never finished), no line, no marker, exit 0 ($((t1 - t0))s)" \
  || no "(bn4) hang: rc=$(lastrc) finished=$([ -e "$BD/finished" ] && echo yes || echo no) marker=$([ -e "$BF/$BNMARK" ] && echo yes || echo no) $((t1 - t0))s out=$raw"
for v in 0 off; do
  BD="$(bn_dir "$HOOK")"; BF="$(new_repo)"; bn_tree "$BF"
  raw="$(run_alt_hook_raw "$BD/session-resume.sh" "$BF" startup LOOMWRIGHT_BACKLOG_NUDGE="$v")"
  [ "$(lastrc)" = 0 ] && [ -z "$raw" ] && [ "$(bn_calls "$BD")" = 0 ] && [ ! -e "$BF/$BNMARK" ] \
    && ok "(bn4) LOOMWRIGHT_BACKLOG_NUDGE=$v silences the one-item fixture (no reader call, no marker)" || no "(bn4) opt-out $v: calls=$(bn_calls "$BD") out=$raw"
done
BS="$(mktmp)"; copy_hook_sparse "$BS"; BF="$(new_repo)"; bn_tree "$BF"
raw="$(run_alt_hook_raw "$BS/session-resume.sh" "$BF" startup)"
[ "$(lastrc)" = 0 ] && [ -z "$raw" ] && [ ! -e "$BF/$BNMARK" ] && ok "(bn4) an absent sibling reader ⇒ no line, no marker" || no "(bn4) absent sibling: $raw"
BD="$(bn_dir "$HOOK")"; BF="$(new_repo)"; make_plugin_active "$BF"
raw="$(run_alt_hook_raw "$BD/session-resume.sh" "$BF" startup)"
[ "$(lastrc)" = 0 ] && [ -z "$raw" ] && [ "$(bn_calls "$BD")" = 0 ] && ok "(bn4) no .supervisor/requirements/ ⇒ the reader is never run" || no "(bn4) no tree: calls=$(bn_calls "$BD") out=$raw"

# (bn5) the four pin mutations from the brief, each gated before its red is trusted.
BM="$(mktmp)"
# M1 (AC3): the line that appends the nudge to body deleted ⇒ the (bn1) line disappears.
sed '/\[ -n "\$backlog" \] && body=/d' "$HOOK" > "$BM/m1.sh"
if gate_mutant "$HOOK" "$BM/m1.sh" "(bn5) M1 append-line deleted"; then
  BD="$(bn_dir "$BM/m1.sh")"; BF="$(new_repo)"; bn_tree "$BF"
  c="$(ctx_of "$(run_alt_hook_raw "$BD/session-resume.sh" "$BF" startup)")"
  [ "$c" != "$BNLINE" ] && ok "(bn5) M1: without the append the (bn1) exact-line assertion turns red" || no "(bn5) M1 did not discriminate"
fi
# M2 (AC4): the `return 0` taken on today's marker removed ⇒ the reader runs and the line prints.
sed 's/^\( *\)return 0   # backlog-nudge: today.s check already ran$/\1:/' "$HOOK" > "$BM/m2.sh"
if gate_mutant "$HOOK" "$BM/m2.sh" "(bn5) M2 today-return removed"; then
  BD="$(bn_dir "$BM/m2.sh")"; BF="$(new_repo)"; bn_tree "$BF"; printf '%s\n' "$BNTODAY" > "$BF/$BNMARK"
  c="$(ctx_of "$(run_alt_hook_raw "$BD/session-resume.sh" "$BF" startup)")"
  [ "$(bn_calls "$BD")" = 1 ] && [ "$c" = "$BNLINE" ] && ok "(bn5) M2: the reader runs and the line prints on today's marker — the (bn3) assertion turns red" || no "(bn5) M2 did not discriminate: calls=$(bn_calls "$BD") ctx=$c"
fi
# M3 (AC5): the marker written BEFORE the reader runs ⇒ a failed read leaves a marker.
sed 's/^\( *\)board="\$here\/automate-helpers.sh"$/&\
\1{ printf "%s\\n" "$today" > "$marker"; } 2>\/dev\/null/' "$HOOK" > "$BM/m3.sh"
if gate_mutant "$HOOK" "$BM/m3.sh" "(bn5) M3 marker-before-reader"; then
  BD="$(bn_dir "$BM/m3.sh")"; BF="$(new_repo)"; bn_tree "$BF"
  run_alt_hook_raw "$BD/session-resume.sh" "$BF" startup BN_MODE=fail >/dev/null
  [ -e "$BF/$BNMARK" ] && ok "(bn5) M3: a marker exists after a failed read — the (bn4) no-marker assertion turns red" || no "(bn5) M3 did not discriminate"
fi
# M4 (AC5): the deadline kill deleted ⇒ the hung reader runs to completion.
sed 's/^\( *\)kill "\$pid" 2>\/dev\/null; \(wait "\$pid" 2>\/dev\/null; rm -f "\$tmp"; return 0   # backlog-nudge: deadline\)$/\1\2/' "$HOOK" > "$BM/m4.sh"
if gate_mutant "$HOOK" "$BM/m4.sh" "(bn5) M4 deadline kill deleted"; then
  BD="$(bn_dir "$BM/m4.sh")"; BF="$(new_repo)"; bn_tree "$BF"
  run_alt_hook_raw "$BD/session-resume.sh" "$BF" startup BN_MODE=hang LOOMWRIGHT_SR_BACKLOG_TIMEOUT=1 >/dev/null
  [ -e "$BD/finished" ] && ok "(bn5) M4: the hung reader ran to completion — the (bn4) killed-at-deadline assertion turns red" || no "(bn5) M4 did not discriminate"
fi

# (bn6) host mode with no valid state dir: LOOMWRIGHT_HOST_MODE=1 and no LOOMWRIGHT_HOST_STATE_DIR ⇒
# lw_state_dir fails ⇒ SR_STATE is empty ⇒ no marker path ⇒ the reader is never run, no line prints
# (an undebounced reader would run on every session). The real host-mode.sh sits beside the copy;
# without it the hook exits at its load and the zero calls would be vacuous — the control proves it
# loads: the same fixture with a valid state dir runs the reader once and prints the line.
bn_host_dir() { local d; d="$(bn_dir "$1")"; cp "$SCRIPT_DIR/host-mode.sh" "$d/"; printf '%s' "$d"; }
BD="$(bn_host_dir "$HOOK")"; BF="$(new_repo)"; bn_tree "$BF"
raw="$(run_alt_hook_raw "$BD/session-resume.sh" "$BF" startup -u LOOMWRIGHT_HOST_STATE_DIR LOOMWRIGHT_HOST_MODE=1)"
[ "$(lastrc)" = 0 ] && [ -z "$raw" ] && [ "$(bn_calls "$BD")" = 0 ] && [ ! -e "$BF/$BNMARK" ] && [ -z "$(lasterr)" ] \
  && ok "(bn6) host mode, no valid state dir (empty SR_STATE) ⇒ zero reader calls, zero bytes, no marker, rc 0" \
  || no "(bn6) empty SR_STATE: rc=$(lastrc) calls=$(bn_calls "$BD") marker=$([ -e "$BF/$BNMARK" ] && echo yes || echo no) out=$raw err=$(lasterr)"
BSD_="$(mktmp)"; BD="$(bn_host_dir "$HOOK")"; BF="$(new_repo)"; bn_tree "$BF"
c="$(ctx_of "$(run_alt_hook_raw "$BD/session-resume.sh" "$BF" startup LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$BSD_")")"
[ "$(lastrc)" = 0 ] && [ "$c" = "$BNLINE" ] && [ "$(bn_calls "$BD")" = 1 ] && [ "$(head -n 1 "$BSD_/.backlog-nudge-shown" 2>/dev/null)" = "$BNTODAY" ] \
  && [ ! -e "$BF/$BNMARK" ] \
  && ok "(bn6) control: host mode WITH a valid state dir ⇒ one reader call, the line, marker = today in the state dir (not the repo)" \
  || no "(bn6) control: rc=$(lastrc) calls=$(bn_calls "$BD") ctx=$c sd-marker=$(cat "$BSD_/.backlog-nudge-shown" 2>/dev/null)"
# M5: the empty-marker return deleted ⇒ with no state dir the reader runs and the line prints.
sed '/^ *\[ -n "\$marker" \] || return 0$/d' "$HOOK" > "$BM/m5.sh"
if gate_mutant "$HOOK" "$BM/m5.sh" "(bn6) M5 empty-marker return deleted"; then
  BD="$(bn_host_dir "$BM/m5.sh")"; BF="$(new_repo)"; bn_tree "$BF"
  c="$(ctx_of "$(run_alt_hook_raw "$BD/session-resume.sh" "$BF" startup -u LOOMWRIGHT_HOST_STATE_DIR LOOMWRIGHT_HOST_MODE=1)")"
  [ "$(bn_calls "$BD")" = 1 ] && [ "$c" = "$BNLINE" ] \
    && ok "(bn6) M5: without the empty-marker return the reader runs and the line prints — the (bn6) assertion turns red" \
    || no "(bn6) M5 did not discriminate: calls=$(bn_calls "$BD") ctx=$c"
fi
# (bn7) host mode takes the run root, not the first listed worktree, for lw_state_dir — and host-mode
# lw_state_dir returns LOOMWRIGHT_HOST_STATE_DIR whatever root it gets, so the state dir is UNCHANGED:
# from a linked worktree (and with a dangling run-root link there) the marker lands in the same host
# state dir as from the primary, never in either checkout, with nothing on stderr and rc 0. run-root.sh
# sits beside the copy so the resolver really runs (no behavioural mutant exists — the pin for this
# swap is test-run-root.sh's static first-entry leg).
bn_rr_dir() { local d; d="$(bn_host_dir "$1")"; cp "$SCRIPT_DIR/run-root.sh" "$d/"; printf '%s' "$d"; }
BSD7="$(mktmp)"; BP7="$(new_repo)"; BL7="$(mktmp)/l"; git -C "$BP7" worktree add -q -b l "$BL7" >/dev/null 2>&1
bn_tree "$BP7"; bn_tree "$BL7"
for bn7 in primary linked dangling; do
  case "$bn7" in primary) BX="$BP7" ;; *) BX="$BL7" ;; esac
  [ "$bn7" = dangling ] && printf '%s\n' "$ROOT/no-such-run-root" > "$(git -C "$BL7" rev-parse --absolute-git-dir)/loomwright-run-root"
  rm -f "$BSD7/.backlog-nudge-shown"; BD="$(bn_rr_dir "$HOOK")"
  c="$(ctx_of "$(run_alt_hook_raw "$BD/session-resume.sh" "$BX" startup LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$BSD7")")"
  [ "$(lastrc)" = 0 ] && [ "$c" = "$BNLINE" ] && [ "$(head -n 1 "$BSD7/.backlog-nudge-shown" 2>/dev/null)" = "$BNTODAY" ] \
    && [ ! -e "$BP7/$BNMARK" ] && [ ! -e "$BL7/$BNMARK" ] && [ -z "$(lasterr)" ] \
    && ok "(bn7) host mode, $bn7 checkout ⇒ the marker lands in the same host state dir, in neither checkout, rc 0, no stderr" \
    || no "(bn7) host mode, $bn7: rc=$(lastrc) ctx=$c sd-marker=$(cat "$BSD7/.backlog-nudge-shown" 2>/dev/null) err=$(lasterr)"
done

echo "== (fn1)-(fn4) follow-up nudge (dismissed-followups/01): startup-arm block 8 =="
# The line's only home is the sibling `automate-helpers.sh followup-nudge`; the hook relays it verbatim.
# fn_tree <repo> — ONE real-shape follow-up draft (`## Status: proposed` first, then the Decision line)
# with a fixed mtime FN_MT (python's os.utime — no `touch -t`/`date -d`), no ledger, so its age is
# (LOOMWRIGHT_FOLLOWUP_NOW - FN_MT) / 86400 whole days: the legs pin the age through the NOW seam.
FN_MT=1767225600
FNLINE='Follow-up tasks from earlier reviews are waiting: 1 (written down for later, not started), the oldest 20 days old. See them with /backlog --state follow_up, then bundle the ones you want into a work item with followup-bundle'
fn_tree() {
  local p="$1/.supervisor/requirements/proposed"
  mkdir -p "$p"
  printf '# Dismissed finding\n\n## Status: proposed\n\n- **Decision:** follow-up\n- **Run:** automate-2026-01-01-000000\n- **PR:** https://example.invalid/pull/1\n' \
    > "$p/automate-2026-01-01-000000--01-fn--dismissed-0123abcd.md"
  python3 -c 'import os, sys; os.utime(sys.argv[1], (int(sys.argv[2]), int(sys.argv[2])))' \
    "$p/automate-2026-01-01-000000--01-fn--dismissed-0123abcd.md" "$FN_MT"
}
# (fn1) the oldest follow-up past the threshold ⇒ startup's additionalContext is exactly the one line.
FF="$(new_repo)"; fn_tree "$FF"
c="$(ctx_of "$(run_alt_hook_raw "$HOOK" "$FF" startup LOOMWRIGHT_FOLLOWUP_NOW="$((FN_MT + 20 * 86400))" LOOMWRIGHT_FOLLOWUP_NUDGE_DAYS=14)")"
[ "$(lastrc)" = 0 ] && [ "$c" = "$FNLINE" ] \
  && ok "(fn1) one follow-up draft aged 20d ⇒ the additionalContext is exactly '$FNLINE' (one envelope)" || no "(fn1) rc=$(lastrc) ctx: $c err: $(lasterr)"
# (fn2) younger than the threshold ⇒ zero bytes (the startup arm stays silent).
FF="$(new_repo)"; fn_tree "$FF"
raw="$(run_alt_hook_raw "$HOOK" "$FF" startup LOOMWRIGHT_FOLLOWUP_NOW="$((FN_MT + 10 * 86400))" LOOMWRIGHT_FOLLOWUP_NUDGE_DAYS=14)"
[ "$(lastrc)" = 0 ] && [ -z "$raw" ] && ok "(fn2) a follow-up draft aged 10d (< 14) ⇒ zero bytes, rc 0" || no "(fn2) rc=$(lastrc) out: $raw"
# (fn3) a reader that outlives LOOMWRIGHT_SR_FOLLOWUP_TIMEOUT is killed at the deadline: no line, rc 0.
BD="$(bn_dir "$HOOK")"; FF="$(new_repo)"; fn_tree "$FF"
t0="$(date +%s)"
raw="$(run_alt_hook_raw "$BD/session-resume.sh" "$FF" startup BN_MODE=hang LOOMWRIGHT_SR_BACKLOG_TIMEOUT=1 LOOMWRIGHT_SR_FOLLOWUP_TIMEOUT=1)"
t1="$(date +%s)"
[ "$(lastrc)" = 0 ] && [ -z "$raw" ] && grep -qx 'followup-nudge --root .*' "$BD/calls.log" && [ ! -e "$BD/finished" ] \
  && ok "(fn3) a hung followup-nudge outlives LOOMWRIGHT_SR_FOLLOWUP_TIMEOUT=1 ⇒ killed (it never finished), no line, rc 0 ($((t1 - t0))s)" \
  || no "(fn3) hang: rc=$(lastrc) finished=$([ -e "$BD/finished" ] && echo yes || echo no) calls=$(cat "$BD/calls.log") out=$raw"
# (fn4) pin: the followup_nudge_line call in startup_arm_emit deleted ⇒ the (fn1) line disappears.
sed '/^ *followup="\$(followup_nudge_line 2>\/dev\/null)"$/d' "$HOOK" > "$BM/fn4.sh"
if gate_mutant "$HOOK" "$BM/fn4.sh" "(fn4) followup_nudge_line call deleted"; then
  BD="$(bn_dir "$BM/fn4.sh")"; FF="$(new_repo)"; fn_tree "$FF"
  c="$(ctx_of "$(run_alt_hook_raw "$BD/session-resume.sh" "$FF" startup LOOMWRIGHT_FOLLOWUP_NOW="$((FN_MT + 20 * 86400))" LOOMWRIGHT_FOLLOWUP_NUDGE_DAYS=14)")"
  [ "$c" != "$FNLINE" ] && ok "(fn4) without the call the (fn1) exact-line assertion turns red" || no "(fn4) did not discriminate: ctx=$c"
fi

echo "== (sb1)-(sb3) startup size bound: all eight blocks at once, past 8000 characters ⇒ only leftover-worktree rows give way =="
# One repo where every startup block fires: curation, stranded, SB_ROWS leftover worktrees (a stub
# auditor), the branch-mode run-history hint, a live merge watcher, the (bp) registry's orphaned
# entry, the (bn) merged_unstamped item and the (fn) follow-up draft. The hook copy sits among
# symlinks to the real siblings, so only worktree-audit.sh is a stub.
SB_ROWS=80
sb_dir() { # <hook> — prints a dir with a copy of <hook>, the real siblings (symlinked) and the stub auditor
  local d f; d="$(mktmp)"
  for f in "$SCRIPT_DIR"/*; do ln -s "$f" "$d/" 2>/dev/null; done
  rm -f "$d/session-resume.sh" "$d/worktree-audit.sh"; cp "$1" "$d/session-resume.sh"
  stub_auditor "$d" "$(for i in $(seq 1 "$SB_ROWS"); do printf 'orphan\t/tmp/sb-wt-%03d-example-project-feature-branch\tfeature/sb-%03d\t2026-09-11T12:00:00Z\t00893aaf-4c1e-4f6b-9a2d-1b3c5d7e9f01\n' "$i" "$i"; done)"
  printf '%s' "$d"
}
sb_repo() { # <watcher pid> <pr url> — prints a fresh repo where all eight blocks fire
  local r; r="$(new_repo)"; make_plugin_active "$r"; printf '.supervisor/\n' > "$r/.gitignore"
  bash "$SCRIPT_DIR/setup-memory.sh" --root "$r" apply --branch-mode loomwright-meta >/dev/null 2>&1; rm -f "$r"/.gitignore.backup.*
  make_curation_pending "$r"; make_stranded_fixture "$r"; bn_tree "$r"; fn_tree "$r"
  printf 'pid\t%s\npr_url\t%s\nstarted\tx\n' "$1" "$2" > "$r/.supervisor/automate/automate-sb.merge-watch"
  printf '%s' "$r"
}
sb_run() { # <hook dir> <repo> — raw stdout; rc to RCFILE
  run_alt_hook_raw "$1/session-resume.sh" "$2" startup LOOMWRIGHT_PROC_REGISTRY_DIR="$BPREG" LOOMWRIGHT_PROC_PS_SNAPSHOT="$BPSNAP" \
    LOOMWRIGHT_FOLLOWUP_NOW="$((FN_MT + 20 * 86400))" LOOMWRIGHT_FOLLOWUP_NUDGE_DAYS=14
}
SB_MORE_ERE='^- … and [0-9]+ more — see them with `git worktree list`$'
SBPR="https://github.com/acme/w/pull/41"
SBW="$(mktmp)"; printf '#!/usr/bin/env bash\nwhile :; do sleep 1; done\n' > "$SBW/automate-merge-watch.sh"
bash "$SBW/automate-merge-watch.sh" x q/41.md "$SBPR" & SBPID=$!
SBWLINE="automate: a background watcher (pid $SBPID) is waiting for PR $SBPR to be merged, then it finishes run automate-sb"
if [ "$(ls "$BPREG"/*.json 2>/dev/null | wc -l | tr -d ' ')" = 1 ] && [ -s "$BPSNAP" ]; then
  SBD="$(sb_dir "$HOOK")"; SBR="$(sb_repo "$SBPID" "$SBPR")"
  # The curation line, read independently BEFORE the hook stamps its marker.
  SBCUR="$(cd "$SBR" && bash "$SCRIPT_DIR/curation-status.sh" nudge 2>/dev/null)"
  raw="$(sb_run "$SBD" "$SBR")"; c="$(ctx_of "$raw")"
  n="$(printf '%s' "$c" | jq -Rs 'length' 2>/dev/null)"   # characters, as the envelope's field counts them
  # (sb1) one envelope, rc 0, at most 8000 characters.
  [ "$(lastrc)" = 0 ] && [ "$(json_docs "$raw")" = 1 ] && [ -n "$n" ] && [ "$n" -le 8000 ] \
    && ok "(sb1) all eight blocks ⇒ ONE envelope of $n characters (≤ 8000), rc 0" || no "(sb1) rc=$(lastrc) docs=$(json_docs "$raw") length=$n"
  # (sb2) every one-line notice and the stranded block are there in full, in the arm's order.
  sb_has() { grep -qxF -- "$2" <<<"$c" && ok "(sb2) $1 present in full" || no "(sb2) $1 missing or cut: [$2]"; }
  [ -n "$SBCUR" ] && ok "(sb2) fixture: the curation probe prints a line" || no "(sb2) fixture: no curation line"
  sb_has "the curation line" "$SBCUR"
  grep -qF -- "$STRANDED_BRIEF_LINE — evidence: " <<<"$c" && grep -qF -- "$STRANDED_TRAILER" <<<"$c" \
    && ok "(sb2) the stranded line and its trailer present" || no "(sb2) stranded block missing"
  sb_has "the run-history hint" '**Run history:** past runs for this project are recorded on branch `loomwright-meta`, and this copy has not fetched them yet — get them with `meta-sync.sh pull` (the plugin'"'"'s `scripts/meta-sync.sh pull --branch loomwright-meta`)'
  sb_has "the watcher line" "$SBWLINE"
  sb_has "the background-processes line" "$BPLINE"
  grep -qxE -- '^Backlog items waiting for you to confirm whether they are done: [0-9]+\. Check and mark them with /backlog --verify$' <<<"$c" \
    && ok "(sb2) the backlog line present in full" || no "(sb2) backlog line missing or cut"
  [ "${c##*$'\n'}" = "$FNLINE" ] && ok "(sb2) the follow-up line is present in full and still LAST" || no "(sb2) last line is not the follow-up line: [${c##*$'\n'}]"
  # (sb3) only leftover-worktree rows were dropped: from the end, replaced by ONE "… and <k> more" line.
  shown="$(grep -c '^- /tmp/sb-wt-' <<<"$c")"; more="$(grep -E -- "$SB_MORE_ERE" <<<"$c")"
  k="$(sed -n 's/^- … and \([0-9][0-9]*\) more — .*/\1/p' <<<"$more")"
  [ "$(grep -cE -- "$SB_MORE_ERE" <<<"$c")" = 1 ] && [ -n "$k" ] && [ "$k" -ge 1 ] && [ $((shown + k)) = "$SB_ROWS" ] \
    && ok "(sb3) $shown rows shown + one '… and $k more' line = all $SB_ROWS" || no "(sb3) shown=$shown more=[$more]"
  grep -qF -- '- /tmp/sb-wt-001-' <<<"$c" && ! grep -qF -- "- /tmp/sb-wt-$(printf '%03d' "$SB_ROWS")-" <<<"$c" \
    && ok "(sb3) rows were dropped from the END (the first kept, the last gone)" || no "(sb3) wrong rows dropped"
  grep -qxF -- "$ORPHAN_HDR" <<<"$c" && grep -qxF -- "$ORPHAN_TRAILER" <<<"$c" \
    && ok "(sb3) the section keeps its heading and its whole trailer" || no "(sb3) heading or trailer cut"
  # (sb3) mutant: the startup arm calls orphaned_worktrees_block with no budget ⇒ the fixture really
  # passes 8000 characters (the last-resort cap then cuts the follow-up line, and no "… more" line prints).
  sed 's/^  orphans="\$(orphaned_worktrees_block "\$room")"$/  orphans="$(orphaned_worktrees_block)"/' "$HOOK" > "$BM/sb3.sh"
  if gate_mutant "$HOOK" "$BM/sb3.sh" "(sb3) budget argument dropped"; then
    SBD="$(sb_dir "$BM/sb3.sh")"; SBR="$(sb_repo "$SBPID" "$SBPR")"
    c="$(ctx_of "$(sb_run "$SBD" "$SBR")")"
    [ "${c##*$'\n'}" != "$FNLINE" ] && ! grep -qE -- "$SB_MORE_ERE" <<<"$c" \
      && ok "(sb3) mutant: without the budget the follow-up line is cut and no '… more' line prints — (sb2)/(sb3) turn red" \
      || no "(sb3) mutant did not discriminate"
  fi
else
  no "(sb) fixture: the (bp) registry entry or snapshot is missing"
fi
kill "$SBPID" 2>/dev/null; wait "$SBPID" 2>/dev/null

echo "== (sb4)-(sb6) startup size bound edges: a section that cannot fit is left out; other notices alone past 8000 ⇒ last-resort cut =="
# sb_bound_dir <max> [<hook>] — a copy_hook_full dir holding <hook> (default the real one) with its
# STARTUP_MAX_CHARS set to <max>, plus a stub auditor reporting the one ORPHAN_ROW. Prints the dir.
sb_bound_dir() {
  local d; d="$(mktmp)"; copy_hook_full "$d"; stub_auditor "$d" "$ORPHAN_ROW"
  sed "s/^STARTUP_MAX_CHARS=8000\$/STARTUP_MAX_CHARS=$1/" "${2:-$HOOK}" > "$d/session-resume.sh"
  printf '%s' "$d"
}
# sb_bound_ok <dir> <max> — the sed above really set the bound (else every leg below is vacuous).
sb_bound_ok() { grep -qx "STARTUP_MAX_CHARS=$2" "$1/session-resume.sh"; }
# sb_orphan_only <dir> — raw startup stdout over a fresh plugin repo where ONLY the worktree section can fire.
sb_orphan_only() { local r; r="$(new_repo)"; make_plugin_active "$r"; run_alt_hook_raw "$1/session-resume.sh" "$r" startup; }
# Positive control: the same dir shape at the real bound prints the section, so a silent leg below is the bound's doing.
d="$(sb_bound_dir 8000)"; c="$(ctx_of "$(sb_orphan_only "$d")")"
grep -qxF -- "$ORPHAN_HDR" <<<"$c" && grep -qF -- "- $ORPHAN_ROW_PATH (branch: " <<<"$c" \
  && ok "(sb4) control: at the 8000 bound the stub's row and heading print" || no "(sb4) control: no section at 8000: [$c]"
# (sb4) a bound with no room for the heading, the "… and 1 more" line and the trailer ⇒ no section at all.
for max in 0 100; do
  d="$(sb_bound_dir "$max")"
  if sb_bound_ok "$d" "$max"; then
    raw="$(sb_orphan_only "$d")"
    [ "$(lastrc)" = 0 ] && [ -z "$raw" ] && ok "(sb4) bound $max ⇒ the section is left out: zero bytes, rc 0" \
      || no "(sb4) bound $max: rc=$(lastrc) out=[$raw]"
  else no "(sb4) fixture: STARTUP_MAX_CHARS=$max not set"; fi
done
# (sb4) mutant: the "not even the heading fits" guard's `|| return 0` dropped ⇒ bound 100 prints something.
sed 's/ -le "\$budget" \] || return 0$/ -le "$budget" ] || :/' "$HOOK" > "$BM/sb4.sh"
if gate_mutant "$HOOK" "$BM/sb4.sh" "(sb4) section-drop guard removed"; then
  raw="$(sb_orphan_only "$(sb_bound_dir 100 "$BM/sb4.sh")")"
  [ -n "$raw" ] && ok "(sb4) mutant: without the guard bound 100 is no longer silent — (sb4) turns red" || no "(sb4) mutant did not discriminate"
fi
# (sb5) exact fit: room for the heading, ONE "… and 1 more" line and the trailer, not the row ⇒ exactly those
# three lines; one character less ⇒ zero bytes (the <= boundary of the same guard).
SB_MORE1='- … and 1 more — see them with `git worktree list`'
SB_FIT=$(( ${#ORPHAN_HDR} + 1 + ${#SB_MORE1} + 1 + ${#ORPHAN_TRAILER} ))
d="$(sb_bound_dir "$SB_FIT")"
if sb_bound_ok "$d" "$SB_FIT"; then
  c="$(ctx_of "$(sb_orphan_only "$d")")"
  [ "$(lastrc)" = 0 ] && [ "$c" = "$ORPHAN_HDR"$'\n'"$SB_MORE1"$'\n'"$ORPHAN_TRAILER" ] \
    && ok "(sb5) bound $SB_FIT (exact fit) ⇒ heading + '… and 1 more' + trailer, the row dropped" || no "(sb5) exact fit: rc=$(lastrc) ctx=[$c]"
else no "(sb5) fixture: STARTUP_MAX_CHARS=$SB_FIT not set"; fi
d="$(sb_bound_dir "$((SB_FIT - 1))")"
if sb_bound_ok "$d" "$((SB_FIT - 1))"; then
  raw="$(sb_orphan_only "$d")"
  [ "$(lastrc)" = 0 ] && [ -z "$raw" ] && ok "(sb5) bound $((SB_FIT - 1)) (one short) ⇒ zero bytes" || no "(sb5) one short: rc=$(lastrc) out=[$raw]"
else no "(sb5) fixture: STARTUP_MAX_CHARS=$((SB_FIT - 1)) not set"; fi
# (sb6) the OTHER notices alone pass 8000: SB6_N live watcher markers (one watcher process whose command
# line carries every PR url, so each marker's liveness test passes) plus the stub's one orphan row.
SB6_N=70
SB6_URLS=(); for i in $(seq 1 "$SB6_N"); do SB6_URLS+=("https://github.com/acme/w/pull/$((1000 + i))"); done
bash "$SBW/automate-merge-watch.sh" x q/sb6.md "${SB6_URLS[@]}" & SB6PID=$!
sb6_run() { # <hook> — raw startup stdout over a fresh repo carrying the SB6_N markers
  local r d i; r="$(new_repo)"; make_plugin_active "$r"; mkdir -p "$r/.supervisor/automate"
  for i in $(seq 1 "$SB6_N"); do
    printf 'pid\t%s\npr_url\t%s\nstarted\tx\n' "$SB6PID" "${SB6_URLS[i-1]}" > "$r/.supervisor/automate/automate-sb6-$(printf '%03d' "$i").merge-watch"
  done
  d="$(mktmp)"; copy_hook_full "$d"; stub_auditor "$d" "$ORPHAN_ROW"; cp "$1" "$d/session-resume.sh"
  run_alt_hook_raw "$d/session-resume.sh" "$r" startup
}
sb6_len() { printf '%s' "$1" | jq -Rs 'length' 2>/dev/null; }
raw="$(sb6_run "$HOOK")"; c="$(ctx_of "$raw")"; n="$(sb6_len "$c")"
[ "$(lastrc)" = 0 ] && [ "$(json_docs "$raw")" = 1 ] && [ -n "$n" ] && [ "$n" -le 8000 ] \
  && ok "(sb6) $SB6_N watcher lines ⇒ ONE envelope of $n characters (≤ 8000), rc 0" || no "(sb6) rc=$(lastrc) docs=$(json_docs "$raw") length=$n"
[ "${c##*$'\n'}" = "... [truncated]" ] && ok "(sb6) the envelope ends '... [truncated]'" || no "(sb6) last line: [${c##*$'\n'}]"
grep -qF -- "automate: a background watcher (pid $SB6PID) is waiting for PR ${SB6_URLS[0]} to be merged, then it finishes run automate-sb6-001" <<<"$c" \
  && ok "(sb6) fixture: the watcher lines fire (the first one present)" || no "(sb6) fixture: no watcher line"
grep -qF -- "$ORPHAN_HDR" <<<"$c" && no "(sb6) the worktree section printed with no room left" || ok "(sb6) no room left ⇒ no worktree section"
# (sb6) mutant: the last-resort cut deleted ⇒ the envelope passes 8000 (the fixture really is over the bound).
sed '/^  if \[ "\${#body}" -gt "\$STARTUP_MAX_CHARS" \]; then$/,/^  fi$/d' "$HOOK" > "$BM/sb6a.sh"
if gate_mutant "$HOOK" "$BM/sb6a.sh" "(sb6) last-resort cut removed"; then
  n="$(sb6_len "$(ctx_of "$(sb6_run "$BM/sb6a.sh")")")"
  [ -n "$n" ] && [ "$n" -gt 8000 ] && ok "(sb6) mutant: without the cut the envelope is $n characters — (sb6) turns red" || no "(sb6) cut mutant did not discriminate: length=$n"
fi
# (sb6) mutant: the room clamp deleted ⇒ a negative room reads as "no budget" and the section prints in full.
sed '/^  \[ "\$room" -gt 0 \] || room=0$/d' "$HOOK" > "$BM/sb6b.sh"
if gate_mutant "$HOOK" "$BM/sb6b.sh" "(sb6) room clamp removed"; then
  c="$(ctx_of "$(sb6_run "$BM/sb6b.sh")")"
  grep -qF -- "$ORPHAN_HDR" <<<"$c" && ok "(sb6) mutant: without the clamp the worktree section prints — (sb6) turns red" || no "(sb6) clamp mutant did not discriminate"
fi
kill "$SB6PID" 2>/dev/null; wait "$SB6PID" 2>/dev/null

# ============================================================================
# (hl1)-(hl8) the run-start config check's SessionStart side (part 08a): the hooks-live marker
# `<git common dir>/loomwright/hooks-live/<session_id>` is the hook's FIRST write on every source, and
# config_advisory_line relays `config-integrity.sh check --report`'s one line, once per session, in 3 s.
# Hermetic: a stub `claude` (fixtures/config-integrity/bin/claude) first on PATH, a temp HOME, and a clean
# `env -i` environment (hl_clean), so whatever the calling session exported — its session and bare-mode
# variables included — never reaches the hook or the check; every version is derived from docs/cli-floor.json.
echo "== (hl) hooks-live marker + config-check advisory (config-integrity.sh) =="
HL_FLOOR="$(jq -r '.min_cli' "$SCRIPT_DIR/../docs/cli-floor.json" 2>/dev/null)"
IFS=. read -r HL_F1 HL_F2 HL_F3 <<HL_EOF
$HL_FLOOR
HL_EOF
HL_ABOVE="$HL_F1.$HL_F2.$((HL_F3 + 1))"
HL_BIN="$ROOT/hl-bin"; mkdir -p "$HL_BIN"
cp "$SCRIPT_DIR/fixtures/config-integrity/bin/claude" "$HL_BIN/claude" && chmod +x "$HL_BIN/claude"
HL_ARGV="$ROOT/hl-argv.log"; : > "$HL_ARGV"
HL_LINE="$HL_FLOOR"; HL_MODE=version; HL_HOME="$(mktmp)"
HL_DRIFT_TXT="config changed since you approved it: 1 item"
# hl_payload <source> <session id> [cwd] — a SessionStart payload as Claude Code sends it.
hl_payload() {
  jq -nc --arg s "$1" --arg id "$2" --arg cwd "${3:-}" \
    '{hook_event_name: "SessionStart", source: $s, session_id: $id} + (if $cwd == "" then {} else {cwd: $cwd} end)'
}
# hl_clean [assignments...] <cmd...> — <cmd> under `env -i`: only PATH (the stub first, then the hermetic
# PATH), HOME (HL_HOME), TMPDIR, the hermetic knobs and the stub's own variables pass; later assignments win.
hl_clean() {
  env -i PATH="$HL_BIN:$PATH" HOME="$HL_HOME" TMPDIR="${TMPDIR:-/tmp}" HERMETIC_TEST_ENV=1 \
    LOOMWRIGHT_DESKTOP_NOTIFICATIONS=0 LOOMWRIGHT_AUTO_RESUME_ARM=0 LOOMWRIGHT_SCRIPT_EVENTS=0 \
    GIT_CONFIG_NOSYSTEM=1 CI_STUB_VERSION_LINE="$HL_LINE" CI_STUB_MODE="$HL_MODE" CI_STUB_ARGV_LOG="$HL_ARGV" "$@"
}
# hl_run <hook> <dir> <payload> [env assignments...] — the hook's stdout; rc → RCFILE, stderr → ERRFILE.
hl_run() {
  local hook="$1" dir="$2" payload="$3" out rc
  shift 3
  out="$( cd "$dir" && printf '%s' "$payload" | hl_clean "$@" bash "$hook" 2>"$ERRFILE" )"
  rc=$?
  printf '%s' "$rc" > "$RCFILE"
  printf '%s' "$out"
}
hl_live() { printf '%s/loomwright/hooks-live' "$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)"; }
hl_adv() { printf '%s/loomwright/hooks-advised' "$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)"; }
# hl_approve <home> <version> <repo> [<scripts dir>] — a full approved file in <home>, written by the real
# owner-terminal `config-integrity.sh approve --confirm` (the TTY seam, honoured under HERMETIC_TEST_ENV=1
# only) of <scripts dir> (default: this checkout's) for <repo>, with the stub `claude` answering <version>:
# the CLI version plus every opt-in leg's section (part 08b), so the only drift a case then makes is its own.
# A cli-only file would read every loaded plugin `unlisted` (a pre-08b approved file fails closed). The
# check the hook runs must be the same <scripts dir>: its own root is one of the approved plugin roots.
hl_approve() {
  local sd="${4:-$SCRIPT_DIR}"
  ( cd "$3" && hl_clean CI_STUB_VERSION_LINE="$2" CONFIG_INTEGRITY_TTY_SEAM=tty \
      bash "$sd/config-integrity.sh" approve --project "$3" --confirm ) >/dev/null 2>&1 \
    || no "(hl) fixture: config-integrity.sh approve --confirm failed for $3"
}
# hl_drift <home> — one change after the approval: a marketplace added to the user's list (a CLI update is no drift).
hl_drift() {
  local p="$1/.claude/plugins"; mkdir -p "$p" "$1/driftmkt/.claude-plugin"; printf '{}\n' > "$1/driftmkt/.claude-plugin/marketplace.json"
  printf '{"driftmkt":{"source":{"source":"github","repo":"example/driftmkt"},"installLocation":"%s"}}\n' "$1/driftmkt" > "$p/known_marketplaces.json"
}
# hl_dir <hook> — a scripts dir holding <hook> plus every sibling the marker and the advisory use (and
# config-integrity.sh's config-integrity.d/ parts and ../docs/cli-floor.json), for mutants.
hl_dir() {
  local d; d="$(mktmp)"; mkdir -p "$d/scripts" "$d/docs"
  cp "$SCRIPT_DIR/run-root.sh" "$SCRIPT_DIR/guard-backstop.sh" "$SCRIPT_DIR/host-mode.sh" \
    "$SCRIPT_DIR/config-integrity.sh" "$SCRIPT_DIR/classify-risk.sh" "$d/scripts/"
  cp -R "$SCRIPT_DIR/config-integrity.d" "$d/scripts/"
  cp "$SCRIPT_DIR/../docs/cli-floor.json" "$d/docs/"
  cp "$1" "$d/scripts/session-resume.sh"
  printf '%s' "$d/scripts"
}
case "$HL_FLOOR" in *.*.*) ok "(hl) fixture: the floor reads from docs/cli-floor.json" ;; *) no "(hl) fixture: floor [$HL_FLOOR]" ;; esac

# (hl1) H4: every source writes the marker; exit 0; nothing printed for it.
for src in startup resume clear compact; do
  r="$(new_repo)"; out="$(hl_run "$HOOK" "$r" "$(hl_payload "$src" "hl1-$src")")"
  [ "$(lastrc)" = 0 ] && [ -f "$(hl_live "$r")/hl1-$src" ] && [ -z "$out" ] \
    && ok "(hl1) source=$src ⇒ <git common dir>/loomwright/hooks-live/<sid> exists, rc 0, nothing printed" \
    || no "(hl1) source=$src: rc=$(lastrc) out=[$out] dir=[$(ls -A "$(hl_live "$r")" 2>/dev/null | tr '\n' ' ')]"
done
r="$(new_repo)"; hl_run "$HOOK" "$r" "$(hl_payload bogus hl1-bogus)" >/dev/null
[ -f "$(hl_live "$r")/hl1-bogus" ] && ok "(hl1) an unknown source (the case's '*) exit 0' arm) still wrote the marker first" \
  || no "(hl1) unknown source: no marker"
# (hl1) R6(d): a later step that ends the hook early cannot cost the marker — host mode on with host-mode.sh
# absent makes the host-mode block `exit 0` straight away.
d="$(hl_dir "$HOOK")"; rm -f "$d/host-mode.sh"
r="$(new_repo)"; make_plugin_active "$r"
out="$(hl_run "$d/session-resume.sh" "$r" "$(hl_payload startup hl1-early)" LOOMWRIGHT_HOST_MODE=1)"
[ "$(lastrc)" = 0 ] && [ -z "$out" ] && [ -f "$(hl_live "$r")/hl1-early" ] \
  && ok "(hl1) the host-mode block exits early (helper absent) ⇒ the marker already exists, rc 0" \
  || no "(hl1) early exit: rc=$(lastrc) out=[$out] marker=$([ -f "$(hl_live "$r")/hl1-early" ] && echo yes || echo no)"
# (hl1) mutant R6(d): the marker block moved below the host-mode block (just above the case) ⇒ the early
# exit above leaves no marker.
awk '/^# ---- Hooks-live marker/{inb=1} inb{blk=blk $0 "\n"; if ($0 == "fi") inb=0; next}
     /^case "\$SOURCE" in$/{printf "%s", blk} {print}' "$HOOK" > "$BM/hl1.sh"
if gate_mutant "$HOOK" "$BM/hl1.sh" "(hl1) marker written after the host-mode block"; then
  d="$(hl_dir "$BM/hl1.sh")"; rm -f "$d/host-mode.sh"; r="$(new_repo)"; make_plugin_active "$r"
  hl_run "$d/session-resume.sh" "$r" "$(hl_payload startup hl1-mut)" LOOMWRIGHT_HOST_MODE=1 >/dev/null
  [ ! -e "$(hl_live "$r")/hl1-mut" ] && ok "(hl1) mutant: a marker written after the host-mode block is lost on its early exit — (hl1) turns red" \
    || no "(hl1) mutant did not discriminate"
fi
# (hl1) mutant H4: the marker written only inside the resume|clear|compact arm ⇒ startup writes none.
awk '/^# ---- Hooks-live marker/{inb=1} inb{blk=blk $0 "\n"; if ($0 == "fi") inb=0; next}
     /^  resume\|clear\|compact\) ;;$/{print "  resume|clear|compact)"; printf "%s", blk; print "  ;;"; next} {print}' "$HOOK" > "$BM/hl1b.sh"
if gate_mutant "$HOOK" "$BM/hl1b.sh" "(hl1) marker only on resume/clear/compact"; then
  r="$(new_repo)"
  r2="$(new_repo)"; d="$(hl_dir "$BM/hl1b.sh")"
  hl_run "$d/session-resume.sh" "$r" "$(hl_payload resume hl1b-r2)" >/dev/null
  hl_run "$d/session-resume.sh" "$r2" "$(hl_payload startup hl1b-s)" >/dev/null
  [ -f "$(hl_live "$r")/hl1b-r2" ] && [ ! -e "$(hl_live "$r2")/hl1b-s" ] \
    && ok "(hl1) mutant: a marker written only in the resume arm misses startup — (hl1) turns red" || no "(hl1) startup-arm mutant did not discriminate"
fi

# (hl2) H4: a session in a linked worktree (payload .cwd) ⇒ the marker is in the PRIMARY's common dir, and
# `config-integrity.sh check --project <primary>` finds it.
P="$(new_repo)"; W="$(mktmp)/wt"
git -C "$P" worktree add -q "$W" -b hl2-wt >/dev/null 2>&1
if [ -d "$W" ]; then
  out="$(hl_run "$HOOK" "$P" "$(hl_payload startup hl2-s "$W")")"
  [ "$(lastrc)" = 0 ] && [ -f "$P/.git/loomwright/hooks-live/hl2-s" ] && [ ! -e "$W/.git/loomwright" ] \
    && ok "(hl2) a linked-worktree session's marker lands in the primary's common dir (<primary>/.git/loomwright/hooks-live/)" \
    || no "(hl2) rc=$(lastrc) primary=$(ls -A "$P/.git/loomwright/hooks-live" 2>/dev/null | tr '\n' ' ')"
  hl="$(cd "$P" && hl_clean CI_STUB_VERSION_LINE="$HL_FLOOR" bash "$SCRIPT_DIR/config-integrity.sh" check --project "$P" --session-id hl2-s --json 2>/dev/null | jq -r '.legs.hooks_loaded.status')"
  [ "$hl" = ok ] && ok "(hl2) config-integrity.sh check --project <primary> --session-id <sid> reads hooks_loaded ok" \
    || no "(hl2) check's hooks_loaded leg: [$hl]"
else no "(hl2) fixture: git worktree add failed"; fi

# (hl3) H5: a repo with no .supervisor/ — two sessions, then worktree-audit.sh record — stays without
# .supervisor/, its `git status --porcelain --ignored` unchanged, both markers in the git dir; the second
# run's stdout is byte-identical to the base-commit hook's.
HL_BASE=e3b8af54a229302bd2880f5a2b7aed77eca71593
r="$(new_repo)"; st0="$(git -C "$r" status --porcelain --ignored)"
o1="$(hl_run "$HOOK" "$r" "$(hl_payload startup hl3-a)")"; rc1="$(lastrc)"
o2="$(hl_run "$HOOK" "$r" "$(hl_payload startup hl3-b)")"; rc2="$(lastrc)"
( cd "$r" && jq -nc --arg c "$r" '{tool_name: "Bash", tool_input: {command: "ls"}, cwd: $c, session_id: "hl3-b"}' \
    | bash "$SCRIPT_DIR/worktree-audit.sh" record >/dev/null 2>&1 )
[ "$rc1" = 0 ] && [ "$rc2" = 0 ] && [ ! -e "$r/.supervisor" ] && ok "(hl3) two sessions + worktree-audit.sh record ⇒ still no .supervisor/, rc 0" \
  || no "(hl3) rc=$rc1/$rc2 .supervisor=$([ -e "$r/.supervisor" ] && echo present || echo absent)"
[ "$(git -C "$r" status --porcelain --ignored)" = "$st0" ] && ok "(hl3) git status --porcelain --ignored unchanged" \
  || no "(hl3) git status changed: [$(git -C "$r" status --porcelain --ignored | tr '\n' ' ')]"
[ -f "$(hl_live "$r")/hl3-a" ] && [ -f "$(hl_live "$r")/hl3-b" ] && ok "(hl3) each session's marker exists in the git dir" \
  || no "(hl3) markers: $(ls -A "$(hl_live "$r")" 2>/dev/null | tr '\n' ' ')"
hl_wt="$(cd "$r" && find . -path ./.git -prune -o -name 'hooks-*' -print)"
[ -z "$hl_wt" ] && ok "(hl3) R6(d2): no hooks-live/hooks-advised anywhere in the working tree" || no "(hl3) found in the working tree: $hl_wt"
hlold="$ROOT/hl-baseline"; mkdir -p "$hlold"
if ! { git -C "$SCRIPT_DIR/../.." cat-file -e "$HL_BASE:loomwright/scripts/session-resume.sh" 2>/dev/null \
       && git -C "$SCRIPT_DIR/../.." show "$HL_BASE:loomwright/scripts/session-resume.sh" > "$hlold/session-resume.sh" 2>/dev/null \
       && [ -s "$hlold/session-resume.sh" ]; }; then
  echo "  SKIP: (hl3) base commit $HL_BASE not in this clone (shallow checkout?) — the byte-identical leg is not run"
elif grep -q 'lw_hooks_live_dir' "$hlold/session-resume.sh"; then
  no "(hl3) the pinned base $HL_BASE already writes the marker — wrong pin"
else
  copy_hook_full "$hlold"
  git -C "$SCRIPT_DIR/../.." show "$HL_BASE:loomwright/scripts/session-resume.sh" > "$hlold/session-resume.sh" 2>/dev/null
  cp "$SCRIPT_DIR/run-root.sh" "$SCRIPT_DIR/host-mode.sh" "$hlold/"
  rb="$(new_repo)"
  hl_run "$hlold/session-resume.sh" "$rb" "$(hl_payload startup hl3-a)" >/dev/null
  ob="$(hl_run "$hlold/session-resume.sh" "$rb" "$(hl_payload startup hl3-b)")"
  [ "$ob" = "$o2" ] && ok "(hl3) the second run's stdout is byte-identical to the base-commit hook's (${#o2} bytes)" \
    || no "(hl3) differs from base $HL_BASE: base=[$ob] new=[$o2]"
fi
# (hl3) mutant H5: `mkdir -p .supervisor/logs` before the marker write ⇒ the repo gains .supervisor/.
sed 's|^SR_LIVE=""$|SR_LIVE=""; mkdir -p .supervisor/logs|' "$HOOK" > "$BM/hl3.sh"
if gate_mutant "$HOOK" "$BM/hl3.sh" "(hl3) .supervisor/ created before the marker"; then
  d="$(hl_dir "$BM/hl3.sh")"; r="$(new_repo)"; hl_run "$d/session-resume.sh" "$r" "$(hl_payload startup hl3-m)" >/dev/null
  [ -d "$r/.supervisor" ] && ok "(hl3) mutant: the .supervisor/ check sees the mkdir — (hl3) turns red" || no "(hl3) mutant did not discriminate"
fi
# (hl3) mutant R6(d2): the marker written under .supervisor/guard/hooks-live/ instead of the git dir.
sed 's|SR_LIVE="$(lw_hooks_live_dir "$PWD")"|SR_LIVE="$PWD/.supervisor/guard/hooks-live"|' "$HOOK" > "$BM/hl3b.sh"
if gate_mutant "$HOOK" "$BM/hl3b.sh" "(hl3) marker under .supervisor/guard"; then
  d="$(hl_dir "$BM/hl3b.sh")"; r="$(new_repo)"; hl_run "$d/session-resume.sh" "$r" "$(hl_payload startup hl3-m2)" >/dev/null
  [ ! -e "$(hl_live "$r")/hl3-m2" ] && [ -n "$(cd "$r" && find . -path ./.git -prune -o -name 'hooks-*' -print)" ] \
    && ok "(hl3) mutant: a .supervisor/guard marker is missing from the git dir and shows in the tree — (hl1)/(hl3) turn red" \
    || no "(hl3) guard-dir mutant did not discriminate"
fi

# (hl4) H5: not a git work tree ⇒ no marker, no file anywhere, rc 0. Also inside .git/.
nr="$(mktmp)"
if git -C "$nr" rev-parse --git-dir >/dev/null 2>&1; then
  echo "  SKIP: (hl4) the temp root is inside a git repo — the non-repo leg is not run"
else
  hb0="$(find "$nr" "$HL_HOME" 2>/dev/null | env LC_ALL=C sort)"
  out="$(hl_run "$HOOK" "$nr" "$(hl_payload startup hl4-s)")"
  [ "$(lastrc)" = 0 ] && [ -z "$out" ] && [ "$(find "$nr" "$HL_HOME" 2>/dev/null | env LC_ALL=C sort)" = "$hb0" ] \
    && ok "(hl4) not a git work tree ⇒ no marker and no file in the dir or HOME, rc 0" || no "(hl4) rc=$(lastrc) out=[$out] dir=$(find "$nr" | tr '\n' ' ')"
  # mutant H5: a non-repo fallback to $PWD/.loomwright/hooks-live.
  sed 's|SR_LIVE="$(lw_hooks_live_dir "$PWD")"|SR_LIVE="$(lw_hooks_live_dir "$PWD" \|\| printf %s "$PWD/.loomwright/hooks-live")"|' "$HOOK" > "$BM/hl4.sh"
  if gate_mutant "$HOOK" "$BM/hl4.sh" "(hl4) non-repo fallback"; then
    d="$(hl_dir "$BM/hl4.sh")"; nr2="$(mktmp)"; hl_run "$d/session-resume.sh" "$nr2" "$(hl_payload startup hl4-m)" >/dev/null
    [ -e "$nr2/.loomwright" ] && ok "(hl4) mutant: a non-repo fallback writes the dir — (hl4) turns red" || no "(hl4) mutant did not discriminate"
  fi
fi
r="$(new_repo)"; g0="$(find "$r/.git" | env LC_ALL=C sort)"
hl_run "$HOOK" "$r/.git" "$(hl_payload startup hl4-g)" >/dev/null
[ "$(lastrc)" = 0 ] && [ "$(find "$r/.git" | env LC_ALL=C sort)" = "$g0" ] && ok "(hl4) run from inside .git/ ⇒ nothing written, rc 0" \
  || no "(hl4) inside .git/: rc=$(lastrc)"
# A missing or path-shaped session id ⇒ no marker, nothing written.
r="$(new_repo)"
hl_run "$HOOK" "$r" '{"hook_event_name":"SessionStart","source":"startup"}' >/dev/null
hl_run "$HOOK" "$r" "$(hl_payload startup '../x')" >/dev/null
hl_run "$HOOK" "$r" "$(hl_payload startup '..')" >/dev/null
[ ! -e "$r/.git/loomwright" ] && [ ! -e "$r/.git/x" ] && ok "(hl4) no session id, '../x' or '..' ⇒ no marker (bs_valid_sid)" \
  || no "(hl4) bad ids wrote: $(find "$r/.git/loomwright" "$r/.git/x" 2>/dev/null | tr '\n' ' ')"
# A payload that is not exactly ONE JSON object (SR_SID's slurped one-document read) ⇒ no marker, rc 0:
# two documents with the id in the first, two with it in the last, and an array wrapping the object.
# Each its own repo and session id; a valid single-object payload in a fresh repo is the control.
for hm in md1 md2 arr; do
  r="$(new_repo)"
  case "$hm" in
    md1) p="$(hl_payload startup hl4-md1)"$'\n''{"x":1}' ;;
    md2) p='{"x":1}'$'\n'"$(hl_payload startup hl4-md2)" ;;
    arr) p="[$(hl_payload startup hl4-arr)]" ;;
  esac
  out="$(hl_run "$HOOK" "$r" "$p")"
  [ "$(lastrc)" = 0 ] && [ ! -e "$(hl_live "$r")/hl4-$hm" ] && [ ! -e "$r/.git/loomwright" ] \
    && ok "(hl4) a payload that is not one object ($hm) ⇒ no hooks-live marker, rc 0" \
    || no "(hl4) $hm: rc=$(lastrc) wrote: $(find "$r/.git/loomwright" 2>/dev/null | tr '\n' ' ')"
done
r="$(new_repo)"; hl_run "$HOOK" "$r" "$(hl_payload startup hl4-one)" >/dev/null
[ "$(lastrc)" = 0 ] && [ -f "$(hl_live "$r")/hl4-one" ] && ok "(hl4) control: a single-object payload still writes its marker" \
  || no "(hl4) control: rc=$(lastrc) no marker for a single-object payload"
# mutant: SR_SID read back to the plain per-document jq ⇒ the two-document payload's first id lands.
awk '/^SR_SID="\$\(printf/{print "SR_SID=\"$(printf '"'"'%s'"'"' \"$INPUT\" | jq -r '"'"'.session_id // empty | strings'"'"' 2>/dev/null || true)\""; next} {print}' \
  "$HOOK" > "$BM/hl4md.sh"
if gate_mutant "$HOOK" "$BM/hl4md.sh" "(hl4) SR_SID read per document"; then
  d="$(hl_dir "$BM/hl4md.sh")"; r="$(new_repo)"
  hl_run "$d/session-resume.sh" "$r" "$(hl_payload startup hl4-mdm)"$'\n''{"x":1}' >/dev/null
  [ -f "$(hl_live "$r")/hl4-mdm" ] && ok "(hl4) mutant: a per-document SR_SID read writes the two-document payload's marker — (hl4) turns red" \
    || no "(hl4) per-document SR_SID mutant did not discriminate"
fi

# (hl5) E3: host mode, with and without LOOMWRIGHT_HOST_STATE_DIR ⇒ the same git-dir marker as off mode,
# the check reads it, and no D1 root is created (lw_gate_state_dir_existing still returns 2).
for hm in sd d1; do
  r="$(new_repo)"; make_plugin_active "$r"; ht="$(mktmp)"; hs="$(mktmp)"
  if [ "$hm" = sd ]; then set -- LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$hs" TMPDIR="$ht"
  else set -- LOOMWRIGHT_HOST_MODE=1 TMPDIR="$ht"; fi
  hl_run "$HOOK" "$r" "$(hl_payload startup "hl5-$hm")" "$@" >/dev/null
  [ "$(lastrc)" = 0 ] && [ -f "$(hl_live "$r")/hl5-$hm" ] && ok "(hl5) host mode ($hm) ⇒ the marker is in <git common dir>/loomwright/hooks-live/, rc 0" \
    || no "(hl5) $hm: rc=$(lastrc) no marker"
  [ -z "$(find "$ht" "$hs" -name 'hooks-*' 2>/dev/null)" ] && ok "(hl5) host mode ($hm): no marker under TMPDIR or the state dir" \
    || no "(hl5) $hm: found $(find "$ht" "$hs" -name 'hooks-*' | tr '\n' ' ')"
  hrc="$(cd "$r" && env "$@" bash -c '. "$1/host-mode.sh" && lw_gate_state_dir_existing "$2" >/dev/null; echo $?' _ "$SCRIPT_DIR" "$r")"
  if [ "$hm" = d1 ]; then
    [ "$hrc" = 2 ] && [ -z "$(ls -A "$ht")" ] && ok "(hl5) d1: no per-user gate root created (lw_gate_state_dir_existing returns 2, TMPDIR empty)" \
      || no "(hl5) d1: rc=$hrc TMPDIR=[$(ls -A "$ht" | tr '\n' ' ')]"
  fi
  hl="$(cd "$r" && hl_clean "$@" CI_STUB_VERSION_LINE="$HL_FLOOR" bash "$SCRIPT_DIR/config-integrity.sh" check --project "$r" --session-id "hl5-$hm" --json 2>/dev/null | jq -r '.legs.hooks_loaded.status')"
  [ "$hl" = ok ] && ok "(hl5) host mode ($hm): the check reads the same marker (hooks_loaded ok)" || no "(hl5) $hm check: [$hl]"
done
set --
# (hl5) mutant E3: the marker resolved through lw_state_dir when host mode is on ⇒ not in the git dir.
sed 's|SR_LIVE="$(lw_hooks_live_dir "$PWD")"|SR_LIVE="$( { [ "${LOOMWRIGHT_HOST_MODE:-}" = 1 ] \&\& . "$(dirname "$SR_SELF")/host-mode.sh" \&\& lw_state_dir "$PWD"; } \|\| lw_hooks_live_dir "$PWD")"|' "$HOOK" > "$BM/hl5.sh"
if gate_mutant "$HOOK" "$BM/hl5.sh" "(hl5) marker via lw_state_dir in host mode"; then
  d="$(hl_dir "$BM/hl5.sh")"; r="$(new_repo)"; hs="$(mktmp)"
  hl_run "$d/session-resume.sh" "$r" "$(hl_payload startup hl5-m)" LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$hs" >/dev/null
  [ ! -e "$(hl_live "$r")/hl5-m" ] && ok "(hl5) mutant: a state-dir marker is not in the git dir — (hl5) turns red" || no "(hl5) mutant did not discriminate"
fi

# (hl6) E3 prune: another session's marker older than 7 days goes; a fresh one and the caller's own stay
# (the caller's own is kept even when it was old).
r="$(new_repo)"; L="$(hl_live "$r")"; mkdir -p "$L"
: > "$L/hl6-old"; : > "$L/hl6-fresh"; : > "$L/hl6-me"; touch -t 202001010000 "$L/hl6-old" "$L/hl6-me"
hl_run "$HOOK" "$r" "$(hl_payload resume hl6-me)" >/dev/null
[ ! -e "$L/hl6-old" ] && ok "(hl6) another session's marker older than 7 days is pruned" || no "(hl6) old marker kept"
[ -f "$L/hl6-fresh" ] && [ -f "$L/hl6-me" ] && [ -z "$(find "$L/hl6-me" -mtime +7)" ] \
  && ok "(hl6) a fresh marker and the caller's own (re-touched) are kept" || no "(hl6) kept: $(ls -A "$L" | tr '\n' ' ')"
# Mutants: the 7-day age test dropped (a fresh marker goes), and the whole filter dropped (every marker,
# the caller's own included, goes).
for m in "s/-mtime +7 ! -name \"\$SR_SID\" -delete/! -name \"\$SR_SID\" -delete/" "s/-mtime +7 ! -name \"\$SR_SID\" -delete/-delete/"; do
  sed "/^  find \"\$SR_LIVE\"/$m" "$HOOK" > "$BM/hl6.sh"
  if gate_mutant "$HOOK" "$BM/hl6.sh" "(hl6) prune mutant"; then
    r="$(new_repo)"; L="$(hl_live "$r")"; mkdir -p "$L"; : > "$L/hl6-fresh"; : > "$L/hl6-me"; touch -t 202001010000 "$L/hl6-me"
    d="$(hl_dir "$BM/hl6.sh")"; hl_run "$d/session-resume.sh" "$r" "$(hl_payload resume hl6-me)" >/dev/null
    { [ ! -e "$L/hl6-fresh" ] || [ ! -e "$L/hl6-me" ]; } && ok "(hl6) mutant ($m) deletes a marker that must stay — (hl6) turns red" \
      || no "(hl6) mutant ($m) did not discriminate"
  fi
done

# (hl7) E4: a drifted approved file ⇒ exactly one advisory line (item count + the approve command), once
# per session, rc 0, on startup and (Section 1.8) on resume.
r="$(new_repo)"; make_plugin_active "$r"
HL_HOME="$(mktmp)"; hl_approve "$HL_HOME" "$HL_FLOOR" "$r"; hl_drift "$HL_HOME"; HL_LINE="$HL_ABOVE (Claude Code)"
c="$(ctx_of "$(hl_run "$HOOK" "$r" "$(hl_payload startup hl7-a)")")"
n="$(grep -cF -- "$HL_DRIFT_TXT" <<<"$c")"
[ "$(lastrc)" = 0 ] && [ "$n" = 1 ] && grep -qF 'config-integrity.sh approve' < <(grep -F -- "$HL_DRIFT_TXT" <<<"$c") \
  && ok "(hl7) drift ⇒ ONE startup line with the item count and the config-integrity.sh approve command, rc 0" \
  || no "(hl7) startup: rc=$(lastrc) n=$n ctx=[$c]"
[ -f "$(hl_adv "$r")/hl7-a" ] && ok "(hl7) the once-per-session dedupe hooks-advised/<sid> is in the git dir" || no "(hl7) no dedupe file"
c="$(ctx_of "$(hl_run "$HOOK" "$r" "$(hl_payload resume hl7-a)")")"
[ "$(lastrc)" = 0 ] && ! grep -qF -- "$HL_DRIFT_TXT" <<<"$c" && ok "(hl7) the same session's resume ⇒ no second line (once per session)" \
  || no "(hl7) the line repeated on resume: [$c]"
c="$(ctx_of "$(hl_run "$HOOK" "$r" "$(hl_payload resume hl7-b)")")"
[ "$(grep -cF -- "$HL_DRIFT_TXT" <<<"$c")" = 1 ] && ok "(hl7) a new session's resume ⇒ the line once in the summary (Section 1.8)" \
  || no "(hl7) resume, new session: [$c]"
! grep -qs config_integrity_check "$r"/.supervisor/logs/hl7-*.jsonl && ok "(hl7) the hook calls --report: no config_integrity_check line in the session logs" \
  || no "(hl7) a config_integrity_check line was appended by the advisory call"
# (hl7) no approved file (absent) and a matching one ⇒ no line.
for hh in absent match; do
  r="$(new_repo)"; make_plugin_active "$r"
  HL_HOME="$(mktmp)"; [ "$hh" = match ] && hl_approve "$HL_HOME" "$HL_ABOVE" "$r"
  c="$(ctx_of "$(hl_run "$HOOK" "$r" "$(hl_payload startup "hl7-$hh")")")"
  [ "$(lastrc)" = 0 ] && ! grep -qF 'config-integrity.sh' <<<"$c" && [ ! -e "$(hl_adv "$r")" ] \
    && ok "(hl7) approved file $hh ⇒ no advisory line, no dedupe file" || no "(hl7) $hh: ctx=[$c]"
done
# (hl7) a repo the plugin never ran in (no .supervisor/) ⇒ no line even when drifted.
r="$(new_repo)"
HL_HOME="$(mktmp)"; hl_approve "$HL_HOME" "$HL_FLOOR" "$r"; hl_drift "$HL_HOME"; : > "$HL_ARGV"
out="$(hl_run "$HOOK" "$r" "$(hl_payload startup hl7-n)")"
[ "$(lastrc)" = 0 ] && [ -z "$out" ] && [ ! -s "$HL_ARGV" ] && [ ! -e "$r/.supervisor" ] \
  && ok "(hl7) no .supervisor/ ⇒ no line, the check never ran (no claude call), no .supervisor/ made" || no "(hl7) never-ran repo: out=[$out] argv=[$(cat "$HL_ARGV")]"
# (hl7) mutant: the dedupe check removed ⇒ the same session's resume prints the line again.
sed '/# config-advisory: already shown this session$/d' "$HOOK" > "$BM/hl7.sh"
if gate_mutant "$HOOK" "$BM/hl7.sh" "(hl7) once-per-session dedupe removed"; then
  d="$(hl_dir "$BM/hl7.sh")"; r="$(new_repo)"; make_plugin_active "$r"
  HL_HOME="$(mktmp)"; hl_approve "$HL_HOME" "$HL_FLOOR" "$r" "$d"; hl_drift "$HL_HOME"
  hl_run "$d/session-resume.sh" "$r" "$(hl_payload startup hl7-m)" >/dev/null
  c="$(ctx_of "$(hl_run "$d/session-resume.sh" "$r" "$(hl_payload resume hl7-m)")")"
  grep -qF -- "$HL_DRIFT_TXT" <<<"$c" && ok "(hl7) mutant: without the dedupe the resume repeats the line — (hl7) turns red" || no "(hl7) dedupe mutant did not discriminate"
fi

# (hl8) E4: a check slower than 3 s (the stub hangs; the check's own CLI deadline is 5 s) ⇒ no line, rc 0,
# the hook back well before the check would have answered, and no dedupe file.
HL_MODE=hang; r="$(new_repo)"; make_plugin_active "$r"; t0=$SECONDS
c="$(ctx_of "$(hl_run "$HOOK" "$r" "$(hl_payload startup hl8-s)")")"; el=$((SECONDS - t0))
[ "$(lastrc)" = 0 ] && ! grep -qF 'config-integrity' <<<"$c" && ! grep -qF 'run-start config check' <<<"$c" && [ "$el" -lt 10 ] \
  && [ ! -e "$(hl_adv "$r")/hl8-s" ] && ok "(hl8) a check past 3 s ⇒ killed, no line, no dedupe file, rc 0 (${el}s)" \
  || no "(hl8) rc=$(lastrc) elapsed=${el}s ctx=[$c]"
# (hl8) mutant: no 3 s deadline (the budget raised past the check's own 5 s) ⇒ the check's `unreadable` line prints.
sed 's/^CONFIG_ADVISORY_TIMEOUT=3$/CONFIG_ADVISORY_TIMEOUT=60/' "$HOOK" > "$BM/hl8.sh"
if gate_mutant "$HOOK" "$BM/hl8.sh" "(hl8) no 3 s deadline"; then
  d="$(hl_dir "$BM/hl8.sh")"; r="$(new_repo)"; make_plugin_active "$r"
  c="$(ctx_of "$(hl_run "$d/session-resume.sh" "$r" "$(hl_payload startup hl8-m)")")"
  grep -qF 'run-start config check could not read cli:version (timeout)' <<<"$c" \
    && ok "(hl8) mutant: with no deadline the hook waits and prints the check's line — (hl8) turns red" || no "(hl8) deadline mutant did not discriminate: [$c]"
fi
HL_MODE=version

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
exit 0
