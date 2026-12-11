#!/usr/bin/env bash
# test-review-heal-next-step.sh — self-test for review-heal-next-step.sh, the `/review-pr --until-mergeable`
# drain loop's driver (automate-speed/12). One tally (`PASS: <n> FAIL: <m>`, exit 1 on any failure).
# Hermetic: every case runs in its own `mktemp -d` sandbox (HOME sandboxed, a stub `gh` first on PATH —
# no network); the scoped wait, the CI probe, the rules gate and the escalation classifier are sequential
# stubs fed from the case's `<name>.lines`, and the notify / postmortem seams are recorders, all through
# the driver's RH_*_CMD command lines. The real drain-rounds.sh, classify-bot-review.sh,
# wrap-external-text.sh, fix-floor.sh and drain-subfloor-decision.sh run.
#
# LEGS
#   G   GOLDEN PARITY (AC1). Every case under fixtures/review-heal-golden/ (MAP.tsv names each and the
#       branch it pins; REQUIRED_BRANCHES below must all be mapped, every case dir must have one row) is
#       driven through the driver by its `drive` file; the transcript (each call's instruction + exit
#       code), the REVIEW_HEAL_RESULT block, the drain-rounds ledger, the PR comments and the side-effect
#       recorder must equal the case's expected.* files byte for byte after normalisation (sandbox root →
#       <ROOT>, the driver's directory → <SCRIPTS>). Every emitted block passes
#       `automate-helpers.sh sidecar-check`, and equals the `done` instruction's review_heal_result.
#   I   IDEMPOTENCY (AC3). After every call that printed an instruction, two calls with no --result print
#       it byte for byte and change nothing (every file under the sandbox .supervisor/, the PR-comment,
#       side-effect and stub-call logs); `--start drain` while a spawn is pending re-prints it too.
#   A   EARNED FALLBACK (AC2). Exactly ONE `fallback review` spawn in the three no-lens cases and in the
#       once-per-run case (none in any other case, none in the unknown-channel case); `--start fallback`
#       while that spawn is pending and after the run's `done` exits 2 with
#       `review-heal-next-step: fallback_already_spawned — …` on stderr, prints nothing, writes nothing;
#       before the run spawned it, it exits 2 `fallback_not_earned`, nothing written.
#   S   NO MERGE / NO FORCE (AC4). No printed instruction in any leg contains `gh pr merge` or `--force`;
#       the driver text holds neither; the fix-worker push is `git push origin HEAD:<head_ref>`; this
#       change's files add no line to the CLAUDE.md invariant grep (its negation filter included).
#   E   CLOSED ENUMS. Every printed instruction's `do` is spawn|done (the driver's subset of item 06's
#       closed spawn|ask|park|done), every `what` is in WHAT_ENUM, every `step` is a driver `case` arm.
#   D   DOC MIRROR. The schema doc's `what` table equals WHAT_ENUM and its step table equals the driver's
#       `case` arms; the driver header's `STEPS` names equal the `case` arms too, in order (mutation
#       control: a scratch copy with one extra `STEPS` row); RESULT_SCHEMAS.md points at the schema doc.
#   R   REPORT VALIDATION. Malformed reports (an unknown / missing id, a bad verdict, `clean` in a fallback
#       review report, a multi-line finding,
#       confirmed without auto_fixable, a fix report without a self_review line ⇒ `self_review_missing`,
#       a non-hex pushed_sha, a --result with nothing pending) exit 2, print nothing and write nothing; a
#       report re-sent after it was taken re-prints the pending instruction and writes nothing. A validate
#       report's `clean` with no finding line is taken (#617: READY, findings_clean 1). A dismissal whose
#       `evidence` is absent, empty, multi-line or in none of the three checkable forms (path:line, commit
#       sha, quoted span — each accept/reject example pinned) exits 2 naming the evidence, in validate and
#       fallback mode; both spawns' then: text carries the evidence and out-of-repo ⇒ confirmed rule.
#   W   RESUMABLE WAIT. A CONTINUE line ⇒ exit 3, nothing printed; the next no-result call re-calls the
#       wait with `--continue` and reaches the validate spawn. A head that moves mid-wait (`pending=sha_mismatch`
#       and a different head re-read) ⇒ exit 3, the round re-opens with a fresh wait on the new sha and reaches
#       its READY on one ledger round; an unchanged re-read stays a plain CONTINUE; after 3 re-opens a 4th move
#       ⇒ ESCALATED head_unstable; the same move read off an ELAPSED line (#646's terminal line) re-opens too; in `confirm` a head moved past the pushed sha ⇒ ESCALATED
#       pushed_sha_superseded at once, while the round's pre-push head (a lagging read) keeps waiting.
#   B   BRANCHES the goldens do not reach: confirmed-not-auto-fixable ⇒ ESCALATED findings; a rules gate
#       `unresolved` ⇒ ESCALATED other with termination_reason unset; a fork PR ⇒ no fix spawn, ESCALATED;
#       a GraphQL thread error / an annotation-fetch or check-run output-read error on a scoped check ⇒
#       UNKNOWN ⇒ ESCALATED; check-run output text counts as a posted lens; an allow-listed check's
#       file-less `.github` annotation finding stays a candidate but alone never a posted lens (the
#       fallback still runs), the runner's exit-code / runner-images lines are dropped, a file-anchored
#       annotation is a posted lens; an aux-only (`.github`) sub-floor round never stops at `confirm`
#       while the fallback is owed — it churns and round 2 runs the fallback, or at --max-rounds ends
#       ESCALATED bound_hit (AC12, reinstated);
#       unreadable required-check metadata and a SETTLED `required=unknown` line ⇒ ESCALATED unless
#       `--required-checks all-non-neutral`; a human-authored unresolved thread and a resolved bot thread are
#       never candidates (and never block READY); a countable rule failing then reading `unstamped` ⇒
#       ESCALATED `rules_fail_then_unstamped`. The no-list outcome with no flag and no config key (plain 404,
#       paid-plan 403, classic 404 + rulesets paid-plan 403) is byte-identical to base 40b3f49 (cksum pins);
#       the named required set (`--required-checks name:` / config `required_checks`): its precedence
#       (protected > flag > config > paid-plan), the wait and the confirming pass handed the set, a reviews-only
#       404 ignoring it, `required_check_absent`, a malformed key, usage refusals, --root's config, and no
#       `--required-checks` in any drain invocation automate-next-step.sh builds.
#   N   EVERY CHECK AT THE HEAD (ready-means-every-check-green). A running non-required check is waited on
#       (`--all-checks --ignore-checks <json>` before `--call-max 540`) and listed in checks_waited; a red one is
#       never READY — the fix worker gets it (`required: false`), or, probed untrusted_infra, ESCALATED
#       non_required_check_failed naming it and ignore_checks (check-driven cause); the sub-floor confirm (REAL
#       wait) with a red non-required check ⇒ confirming_pass_failed, green ⇒ sub_floor_converged; ignore_checks
#       honoured (checks_ignored, `ignored: <name>` in the ESCALATED comment), a required check never ignored, a
#       malformed key ignores nothing (advisory on stderr and in the comment); named-required-ready with no
#       ignore entry ⇒ not READY.
#   T   TRANSIENT READS AND RESTARTS. One failed PR read is retried and the run goes on (no pr_unreadable,
#       no comment); a read that keeps failing still ends ESCALATED pr_unreadable and the comment names
#       gh's error. A new run over a finished one carries fix_cycles / issues_fixed / findings_validated and
#       the rounds run into its block with prior_runs, on a fresh ledger; a first run has no prior_runs.
#   C   COST PROFILE (--cheap). Without it no printed instruction carries a `model` key (the goldens above
#       stay byte-identical); `--start drain --cheap` puts the Sonnet `model` on the `fix worker` and the
#       `fallback review` spawn and changes nothing else in either; the flag rides the sidecar (`flag_cheap`),
#       so the no-flag `--result` call that prints the fix spawn keeps it, and a no-result call re-prints it
#       byte for byte; `--cheaper` exits 2 `unknown option`, nothing written; the executor prose that passes
#       the key on (review-heal default loop, §U4, fallback seat routing, the flag table, Cost Profiles) is
#       pinned, with one mutation control on the default loop's reviewer line.
#   P   PROSE PINS (AC6). The rule text of every review-heal inventory row that stays prose and names this
#       test, held literally in this file (not read from the inventory); the inventory cross-check (a prose
#       row naming this test with no pin is red); one mutation control per pin family (never-merge,
#       heal-only default, never --force, fork-aware push) on a scratch copy of the skill.
#   U   USAGE BUDGET B (AC4, AC7, AC1) against a stub budget CLI built from `usage-budget.sh seams`: a two-round
#       drain makes exactly two `drain-round` records (--repo, --session, --files from the read's changedFiles,
#       each round's own --started/--ended, --ok true), a round ending the run ESCALATED records --ok false;
#       none under LOOMWRIGHT_RUN_ID, none with no budget source; exit 2 ⇒ the ERROR line, exit 7 ⇒ the failed
#       line, no runnable CLI ⇒ the skipped line, an agent-* session refused — and every instruction and the
#       result block equal the budget-off run; `--diff-round start|end --ok` (the default loop's record), its
#       LOOMWRIGHT_RUN_ID no-op and its usage refusals; the run lock held by a live /automate run (its inline
#       drain / fix-now re-drain, no run id, the caller's session the lock's) ⇒ no record and no gh read,
#       another owner's lock, another session or no session id ⇒ recorded;
#       --diff-round end with no source or the switch ⇒ no gh changedFiles read. Every other leg runs with the
#       kill switch on.
#   N   ENUM MIRROR. `budget_deferred` is named on every REVIEW_HEAL_RESULT.decision surface (both schema
#       versions in the schema doc, RESULT_SCHEMAS.md, the skill's block, the command's, the runner's).
#   M   MUTATION CONTROLS — each mutant gated non-empty + differs from the driver + `bash -n` (its anchor
#       occurring exactly once); each must turn its leg red:
#         MF  the line that emits the `fallback review` spawn deleted   ⇒ G fallback-no-review-lens (AC8)
#         MA  the fallback_already_spawned refusal branch removed       ⇒ A
#         MI  the no-result re-print replaced by a re-run of the step  ⇒ I
#         MP  `--force` added to the fix worker's push line             ⇒ S
#         MB  the bound-hit termination_reason flipped to converged     ⇒ G bound-hit-escalated
#         MR  the review-lens read gated on check state (red ⇒ posted)  ⇒ G fallback-red-review-check
#         MW  the webhook leg of the notification removed               ⇒ G converged-ready
#         ME  the dismissal evidence check removed                     ⇒ R (an `intentional` dismissal taken)
#         MT  the PR-read retry dropped                                ⇒ T (one failed read ends the drain)
#         MC  the restart carry dropped                                ⇒ T (a pushed fix reports as zero)
#         MK1 the `model` merge on the fix worker spawn dropped           ⇒ C
#         MK2 the `model` merge on the fallback review spawn dropped      ⇒ C
#         MK3 `flag_cheap` dropped from the sidecar flag object           ⇒ C
#         MU  the drain-round record call in rh_close_round deleted       ⇒ U1
#         MU2 rh_budget_record's LOOMWRIGHT_RUN_ID guard deleted, the driver beside a call-logging stub
#             automate-budget.sh (so the policy module's own running-step rule cannot shadow it) ⇒ U3's
#             no-call pin (control: the unmutated driver beside the same stub never calls it)
#         MS  one unguarded merge-command line appended (built here at run time from pieces, so this file
#             never holds the positive literal on one line)            ⇒ S
#
# ENV: RH_CASES="<a> <b>" runs only those golden cases (G/I only); RH_SKIP_MUTANTS=1 skips M;
# RH_GOLDEN_ACTUAL=<dir> copies each case's actual outputs there (for inspecting a diff — never into
# the fixtures). Bash 3.2 / BSD-userland safe; everything lives under one work dir removed in a trap.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
# MARKER-FREE ENV: a run started inside an /automate session inherits LOOMWRIGHT_RUN_ID / LOOMWRIGHT_UNATTENDED,
# and every leg here expects neither unless it sets one itself. No file blanks a marker (AN37), so this file
# re-runs itself once under env -i with a whitelist: the base env, hermetic-test-env.sh's exports, the pool's
# settings (ci-local.sh's leak-gate marker, run-self-tests.sh's knobs) and the suites' own knobs.
if [ -n "${LOOMWRIGHT_RUN_ID+x}${LOOMWRIGHT_UNATTENDED+x}" ]; then
  _mf_env=()
  for _mf_v in HOME PATH TMPDIR USER LOGNAME SHELL LANG LC_ALL LC_CTYPE TZ TERM CI \
      HERMETIC_SHIM_DIR HERMETIC_EGRESS_LOG HERMETIC_TEST_ENV LOOMWRIGHT_DESKTOP_NOTIFICATIONS LOOMWRIGHT_SCRIPT_EVENTS \
      LOOMWRIGHT_CI_LOCAL_RUN SELF_TEST_TIMEOUT SELF_TEST_OUT SELF_TEST_JOBS \
      RH_CASES RH_SKIP_MUTANTS RH_GOLDEN_ACTUAL NS_CASES NS_SKIP_MUTANTS; do
    [ -z "${!_mf_v+x}" ] || _mf_env+=("$_mf_v=${!_mf_v}")
  done
  exec env -i "${_mf_env[@]}" "${BASH:-bash}" "${BASH_SOURCE[0]}" "$@"
fi
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
FIX="$HERE/fixtures/review-heal-golden"
DRIVER="$HERE/review-heal-next-step.sh"
SCHEMA_DOC="$REPO/loomwright/docs/result-schemas/review-heal-next-step.md"
PR="https://github.com/acme/widgets/pull/7"
WHAT_ENUM="validate findings
fallback review
fix worker"
REQUIRED_BRANCHES="converged bound_hit sub_floor_converged ci_untrusted fix_round no_review_lens_posted
no_review_lens_posted_ambiguous no_review_lens_posted_red_check channel_unknown fix_floor_invalid fallback_review_ran
clean_verdict named_required claimed claim_unreadable claim_lost claim_holder_not_in_session"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass + 1)); }
no() { echo "FAIL: $1"; fail=$((fail + 1)); }

# THE BUDGET: every round close records through automate-budget.sh. Every leg but U runs with the kill switch on,
# so no leg reaches a real budget source on the machine running this test. The setting NAMES and the stub CLI's
# relative path come from `adapters/usage-budget.sh seams`, so this file names no vendor string.
SEAMS="$(bash "$HERE/adapters/usage-budget.sh" seams)"
seam() { printf '%s\n' "$SEAMS" | sed -n "s/^$1=//p"; }
SW_VAR="$(seam env_switch)"; CK_VAR="$(seam env_checkout)"; WD_VAR="$(seam env_watchdog)"; BUDGET_REL="$(seam budget_rel)"
[ -n "$SW_VAR" ] && [ -n "$CK_VAR" ] && [ -n "$WD_VAR" ] && [ -n "$BUDGET_REL" ] \
  || { echo "FAIL: adapters/usage-budget.sh seams is incomplete — cannot keep the budget off"; exit 1; }
export "$SW_VAR=off"
SID_VAR=CLAUDE_CODE_SESSION_ID   # the host's session-id setting the driver reads for --session (named once here)

WORK="$(mktemp -d)" || { echo "FAIL: mktemp -d"; exit 1; }
WORK_P="$(cd "$WORK" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT
EMITTED="$WORK/emitted.jsonl"; : > "$EMITTED"   # every instruction any leg saw (S / E legs)

# --------------------------------------------------------------------------------------
# stubs
# --------------------------------------------------------------------------------------
GH_STUB_BODY='#!/usr/bin/env bash
all="$*"
printf "%s\n" "$all" | head -n 1 >> "$RH_CALLS"
if [ -n "${RH_GH_ENV_LOG:-}" ]; then printf "%s\t%s\n" "${LOOMWRIGHT_CLAIM_HOLDER:-unset}" "$(printf "%s" "$all" | head -n 1)" >> "$RH_GH_ENV_LOG"; fi
if [ "${1:-} ${2:-}" = "pr comment" ]; then printf "%s\n----\n" "${5:-}" >> "$RH_COMMENTS"; fi
n=0
while IFS="	" read -r rc times pat out || [ -n "$rc" ]; do
  n=$((n + 1))
  case "$rc" in ""|"#"*) continue ;; esac
  # shellcheck disable=SC2254
  case "$all" in $pat) ;; *) continue ;; esac
  if [ "$times" != "*" ]; then
    used="$(cat "$RH_GH_STATE/$n" 2>/dev/null || echo 0)"
    [ "$used" -lt "$times" ] || continue
    echo $((used + 1)) > "$RH_GH_STATE/$n"
  fi
  case "$out" in @*) cat "$RH_CASE/${out#@}" ;; "") ;; *) printf "%s\n" "$out" ;; esac
  errf="${RH_GH_TABLE%/*}/gh.stderr.$n"; [ -f "$errf" ] || errf="${RH_GH_TABLE%/*}/gh.stderr"
  if [ "$rc" != 0 ] && [ -f "$errf" ]; then cat "$errf" >&2; fi
  exit "$rc"
done < "$RH_GH_TABLE"
echo "gh-stub: unmatched: $all" >&2
exit 1
'
SEQ_STUB_BODY='#!/usr/bin/env bash
name="$1"; shift
printf "%s %s\n" "$name" "$*" >> "$RH_CALLS"
f="$RH_SEQ_DIR/$name.lines"
[ -f "$f" ] || exit 0
k="$(cat "$RH_SEQ_STATE/$name" 2>/dev/null || echo 0)"; k=$((k + 1)); echo "$k" > "$RH_SEQ_STATE/$name"
total="$(grep -c "" "$f")"; [ "$k" -le "$total" ] || k="$total"
sed -n "${k}p" "$f"
'
REC_STUB_BODY='#!/usr/bin/env bash
printf "%s\n" "$*" >> "$RH_SIDE_LOG"
exit 0
'
# the pr-claim.sh stand-in (RH_CLAIM_CMD): logs "<holder env>\t<argv>" to RH_CLAIM_LOG; the k-th call of a
# subcommand answers the k-th `<sub>\t<rc>\t<line>` row of RH_CLAIM_TABLE for it (the last row repeats); a
# subcommand with no row answers as a free in-scope PR whose session carries the holder would.
CLAIM_STUB_BODY='#!/usr/bin/env bash
sub="$1"
printf "%s\t%s\n" "${LOOMWRIGHT_CLAIM_HOLDER:-unset}" "$*" >> "$RH_CLAIM_LOG"
k="$(cat "$RH_CLAIM_STATE/$sub" 2>/dev/null || echo 0)"; k=$((k + 1)); echo "$k" > "$RH_CLAIM_STATE/$sub"
rows="$(awk -F"\t" -v s="$sub" "\$1 == s" "$RH_CLAIM_TABLE" 2>/dev/null)"
if [ -n "$rows" ]; then
  total="$(printf "%s\n" "$rows" | grep -c "")"; [ "$k" -le "$total" ] || k="$total"
  row="$(printf "%s\n" "$rows" | sed -n "${k}p")"
  printf "%s\n" "$(printf "%s" "$row" | cut -f3-)"
  exit "$(printf "%s" "$row" | cut -f2)"
fi
h="${LOOMWRIGHT_CLAIM_HOLDER:-loomwright@test/golden}"
case "$sub" in
  scope) echo in_scope ;;
  holder) if [ "${2:-}" = --holder ]; then echo "$3"; else echo "$h"; fi ;;
  session-check) ;;
  take|renew) echo "taken holder=$h lease_until=2026-11-29T13:00:00Z comment=101" ;;
  renew-if-due) echo "not_due holder=$h lease_until=2026-11-29T13:00:00Z" ;;
  assert) echo "asserted holder=$h lease_until=2026-11-29T13:00:00Z" ;;
  release) echo "released holder=$h" ;;
esac
exit 0
'

# setup_case <fixture case dir> — a fresh sandbox; sets C C_ROOT C_ROOT_P C_BIN C_HOME C_CASE
setup_case() {
  local cd_="$1" nm
  C="$(mktemp -d "$WORK/case.XXXXXX")" || return 1
  C_CASE="$cd_"; C_ROOT="$C/root"; C_BIN="$C/bin"; C_HOME="$C/home"
  mkdir -p "$C_ROOT" "$C_BIN" "$C_HOME" "$C/seq" "$C/seqstate" "$C/ghstate"
  C_ROOT_P="$(cd "$C_ROOT" && pwd -P)"
  printf '%s' "$GH_STUB_BODY" > "$C_BIN/gh"; printf '%s' "$SEQ_STUB_BODY" > "$C_BIN/seq"
  printf '%s' "$REC_STUB_BODY" > "$C_BIN/rec"; printf '%s' "$CLAIM_STUB_BODY" > "$C_BIN/claim"
  chmod +x "$C_BIN/gh" "$C_BIN/seq" "$C_BIN/rec" "$C_BIN/claim"
  : > "$C/side.log"; : > "$C/comments.log"; : > "$C/calls.log"; : > "$C/claim.log"; mkdir -p "$C/claimstate"
  if [ -f "$cd_/claim.tsv" ]; then cp "$cd_/claim.tsv" "$C/claim.tsv"; else rm -f "$C/claim.tsv"; fi
  for nm in wait probe rules escalation; do
    if [ -f "$cd_/$nm.lines" ]; then cp "$cd_/$nm.lines" "$C/seq/"
    elif [ -f "$FIX/_common/$nm.lines" ]; then cp "$FIX/_common/$nm.lines" "$C/seq/"; fi
  done
  if [ -f "$cd_/gh.table" ]; then cp "$cd_/gh.table" "$C/gh.table"; else : > "$C/gh.table"; fi
  if [ -f "$cd_/config.json" ]; then mkdir -p "$C_ROOT/.supervisor" && cp "$cd_/config.json" "$C_ROOT/.supervisor/config.json"; fi
}

# drv <driver> <args…> — one driver call in the sandbox; sets OUT ERR RCV (files: $C/last.out / last.err)
drv() {
  local d="$1"; shift
  (
    cd "${DRV_CWD:-$C_ROOT}" || exit 98
    unset LOOMWRIGHT_GH_BIN RH_FROM RH_UNTIL GH
    export HOME="$C_HOME" PATH="$C_BIN:$PATH" RH_GH_TABLE="$C/gh.table" RH_CASE="$C_CASE" RH_GH_STATE="$C/ghstate"
    export RH_SEQ_DIR="$C/seq" RH_SEQ_STATE="$C/seqstate" RH_SIDE_LOG="$C/side.log" RH_COMMENTS="$C/comments.log"
    export RH_CALLS="$C/calls.log"
    export RH_WAIT_CMD="${DRV_WAIT_CMD-$C_BIN/seq wait}" RH_PROBE_CMD="$C_BIN/seq probe" RH_RULES_CMD="$C_BIN/seq rules"
    export RH_ESCALATION_CMD="$C_BIN/seq escalation" RH_NOTIFY_CMD="$C_BIN/rec notify" RH_POSTMORTEM_CMD="$C_BIN/rec postmortem"
    export RH_WEBHOOK_CMD="$C_BIN/rec webhook" RH_READ_RETRY_DELAYS="0 0"
    # the PR claim: out of scope (acme is not a claim owner) unless a leg sets DRV_CLAIM_*; a case with a
    # claim.tsv (or a leg's DRV_CLAIM_CMD) answers through the stand-in above
    unset LOOMWRIGHT_CLAIM_OWNERS LOOMWRIGHT_CLAIM_HOLDER RH_CLAIM_CMD
    # the launcher's review-only signal: never inherited from the suite's own env; a leg sets DRV_PR_IS_FORK
    unset LOOMWRIGHT_PR_IS_FORK
    [ -n "${DRV_PR_IS_FORK:-}" ] && export LOOMWRIGHT_PR_IS_FORK="$DRV_PR_IS_FORK"
    [ -n "${DRV_CLAIM_OWNERS:-}" ] && export LOOMWRIGHT_CLAIM_OWNERS="$DRV_CLAIM_OWNERS"
    # the U legs' run id (the owned drain inside /automate): set for this driver call only, never left behind
    [ -z "${U_RUN_ID:-}" ] || export LOOMWRIGHT_RUN_ID="$U_RUN_ID"
    [ -n "${DRV_CLAIM_HOLDER:-}" ] && export LOOMWRIGHT_CLAIM_HOLDER="$DRV_CLAIM_HOLDER"
    if [ -n "${DRV_CLAIM_CMD:-}" ]; then export RH_CLAIM_CMD="$DRV_CLAIM_CMD"
    elif [ -f "$C/claim.tsv" ]; then export RH_CLAIM_CMD="$C_BIN/claim"; fi
    export RH_CLAIM_TABLE="$C/claim.tsv" RH_CLAIM_LOG="$C/claim.log" RH_CLAIM_STATE="$C/claimstate"
    bash "$d" "$PR" "$@"
  ) > "$C/last.out" 2> "$C/last.err"
  RCV=$?
  OUT="$(cat "$C/last.out")"; ERR="$(cat "$C/last.err")"
  [ -n "$OUT" ] && printf '%s\n' "$OUT" >> "$EMITTED"
  return 0
}
# snapshot — every file the driver can write, plus the stub logs
snapshot() {
  {
    find "$C_ROOT/.supervisor" -type f 2>/dev/null | env LC_ALL=C sort | while IFS= read -r f; do
      printf '%s ' "${f#"$C_ROOT"/}"; cksum < "$f"
    done
    for f in side.log comments.log calls.log claim.log; do printf '%s ' "$f"; cksum < "$C/$f"; done
  }
}
norm_text() { # <driver dir> — stdin → stdout
  local t
  t="$(cat; printf x)"; t="${t%x}"
  t="${t//"$C_ROOT_P"/<ROOT>}"; t="${t//"$C_ROOT"/<ROOT>}"
  t="${t//"$1"/<SCRIPTS>}"
  printf '%s' "$t"
}

# run_golden <case> <driver> <idem 0|1> — sets LEG_MSG / IDEM_MSG; the actuals are left in $C/actual.*
run_golden() {
  local case_="$1" d="$2" idem="$3" cd_ ddir line args first second s1 s2 rf
  cd_="$FIX/$case_"; ddir="$(cd "$(dirname "$d")" && pwd)"
  LEG_MSG=""; IDEM_MSG=""
  setup_case "$cd_" || { LEG_MSG="sandbox setup failed"; return 1; }
  : > "$C/actual.out"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "call: "*) ;; *) continue ;; esac
    args="${line#call: }"
    # shellcheck disable=SC2034  # CASE is read by the eval'd call line ("$CASE/report-1.json")
    CASE="$cd_"
    eval "drv \"\$d\" $args"
    { printf '$ %s\n' "$line"; [ -n "$OUT" ] && printf '%s\n' "$OUT" | norm_text "$ddir"; printf '= %s\n' "$RCV"; } >> "$C/actual.out"
    if [ "$idem" = 1 ] && [ "$RCV" = 0 ] && [ -n "$OUT" ]; then
      first="$OUT"; s1="$(snapshot)"
      drv "$d"; second="$OUT"
      [ "$RCV" = 0 ] && [ "$second" = "$first" ] || IDEM_MSG="${IDEM_MSG:+$IDEM_MSG; }no-result call 1 after '$line' did not re-print (rc $RCV)"
      drv "$d"
      [ "$RCV" = 0 ] && [ "$OUT" = "$first" ] || IDEM_MSG="${IDEM_MSG:+$IDEM_MSG; }no-result call 2 after '$line' did not re-print (rc $RCV)"
      if [ "$(printf '%s' "$first" | jq -r '.do')" = spawn ]; then
        drv "$d" --start drain
        [ "$RCV" = 0 ] && [ "$OUT" = "$first" ] || IDEM_MSG="${IDEM_MSG:+$IDEM_MSG; }--start drain while a spawn is pending did not re-print (rc $RCV)"
      fi
      s2="$(snapshot)"
      [ "$s1" = "$s2" ] || IDEM_MSG="${IDEM_MSG:+$IDEM_MSG; }files changed on a no-result call after '$line'"
    fi
  done < "$cd_/drive"
  rf="$(ls "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null | head -n 1)"
  if [ -n "$rf" ]; then cp "$rf" "$C/actual.result.md"; else rm -f "$C/actual.result.md"; fi
  ( cd "$C_ROOT" && bash "$HERE/drain-rounds.sh" read "$PR" ) > "$C/actual.ledger.json" 2>/dev/null
  cp "$C/comments.log" "$C/actual.comments"
  norm_text "$ddir" < "$C/side.log" > "$C/actual.side"
  norm_text "$ddir" < "$C/claim.log" > "$C/actual.claim"
  if [ -n "${RH_GOLDEN_ACTUAL:-}" ] && [ "$d" = "$DRIVER" ]; then
    mkdir -p "$RH_GOLDEN_ACTUAL/$case_" && cp "$C"/actual.* "$RH_GOLDEN_ACTUAL/$case_/"
  fi
  local f
  for f in out ledger.json comments side claim; do
    if [ -f "$cd_/expected.$f" ]; then
      cmp -s "$cd_/expected.$f" "$C/actual.$f" || { LEG_MSG="${LEG_MSG:+$LEG_MSG; }expected.$f differs"; }
    elif [ -s "$C/actual.$f" ]; then LEG_MSG="${LEG_MSG:+$LEG_MSG; }no expected.$f but the run produced one"; fi
  done
  if [ -f "$cd_/expected.result.md" ]; then
    { [ -f "$C/actual.result.md" ] && cmp -s "$cd_/expected.result.md" "$C/actual.result.md"; } \
      || LEG_MSG="${LEG_MSG:+$LEG_MSG; }expected.result.md differs"
  elif [ -f "$C/actual.result.md" ]; then LEG_MSG="${LEG_MSG:+$LEG_MSG; }no expected.result.md but a result file was written"; fi
  [ -z "$LEG_MSG" ]
}

# --------------------------------------------------------------------------------------
# G — golden parity (+ I idempotency on the same runs)
# --------------------------------------------------------------------------------------
echo "G/I: golden parity + idempotency"
[ -f "$FIX/MAP.tsv" ] || no "G: fixtures/review-heal-golden/MAP.tsv missing"
MAP_CASES="$(awk -F'\t' '!/^#/ && NF >= 2 {print $1}' "$FIX/MAP.tsv" 2>/dev/null)"
for b in $REQUIRED_BRANCHES; do
  if awk -F'\t' -v b="$b" '!/^#/ && $2 == b {f=1} END {exit !f}' "$FIX/MAP.tsv"; then ok "G: branch $b mapped"
  else no "G: branch $b has no MAP.tsv row"; fi
done
for dir in "$FIX"/*/; do
  n="$(basename "$dir")"; [ "$n" = _common ] && continue
  c="$(awk -F'\t' -v n="$n" '!/^#/ && $1 == n' "$FIX/MAP.tsv" | grep -c .)"
  [ "$c" = 1 ] && ok "G: case $n has one MAP row" || no "G: case $n has $c MAP rows"
done
for n in $MAP_CASES; do [ -d "$FIX/$n" ] || no "G: MAP row $n has no case directory"; done
for n in ${RH_CASES:-$MAP_CASES}; do
  if run_golden "$n" "$DRIVER" 1; then ok "G: $n byte-identical"; else no "G: $n — $LEG_MSG"; fi
  if [ -z "$IDEM_MSG" ]; then ok "I: $n no-result re-prints, nothing written"; else no "I: $n — $IDEM_MSG"; fi
  cp "$C/actual.out" "$WORK/transcript.$n"
  if [ -f "$C/actual.result.md" ]; then
    sc="$(bash "$HERE/automate-helpers.sh" sidecar-check "$C/actual.result.md" 2>/dev/null)"
    case "$sc" in ok*) ok "G: $n result block passes sidecar-check" ;; *) no "G: $n sidecar-check: $sc" ;; esac
    last="$(grep -v '^\$ \|^= ' "$C/actual.out" | tail -n 1)"
    if [ "$(printf '%s' "$last" | jq -r '.review_heal_result')" = "$(cat "$C/actual.result.md")" ]; then
      ok "G: $n done carries the block verbatim"
    else no "G: $n done's review_heal_result differs from the result file"; fi
  fi
done

# --------------------------------------------------------------------------------------
# A — the earned fallback: once per run, refusals by name
# --------------------------------------------------------------------------------------
echo "A: earned fallback"
count_fallback() { grep -c '"what":"fallback review"' "$WORK/transcript.$1" 2>/dev/null || true; }
if [ -z "${RH_CASES:-}" ]; then
  for n in fallback-no-review-lens fallback-ambiguous-output fallback-red-review-check fallback-once-per-run; do
    [ "$(count_fallback "$n")" = 1 ] && ok "A: $n spawns exactly one fallback review" || no "A: $n spawned $(count_fallback "$n") fallback reviews"
  done
  for n in converged-ready bound-hit-escalated sub-floor-converged-ready ci-untrusted-escalated fix-round-pushed \
           unknown-channel-escalated fix-floor-invalid-escalated clean-review-not-dismissed; do
    [ "$(count_fallback "$n")" = 0 ] && ok "A: $n spawns no fallback review" || no "A: $n spawned a fallback review"
  done
  # #617: a clean review is no dismissal — the result has findings_clean and no dismissed key, and
  # the only PR comment is the clean marker (never the dismissed one the postmortem counts)
  CR="$FIX/clean-review-not-dismissed"
  if grep -qx '  findings_clean: 1' "$CR/expected.result.md" && grep -qx '  findings_dismissed: 0' "$CR/expected.result.md" \
     && ! grep -q '^  dismissed:' "$CR/expected.result.md" && grep -q '"decision":"READY","termination_reason":"converged"' "$WORK/transcript.clean-review-not-dismissed" \
     && grep -qx '<!-- loomwright:clean round=1 -->' "$CR/expected.comments" && ! grep -q 'loomwright:dismissed' "$CR/expected.comments"; then
    ok "A: a clean review ⇒ READY converged, findings_clean 1, no dismissed key, its own clean marker"
  else no "A: the clean-review case is not READY converged with findings_clean 1 and no dismissal"; fi
  if grep -q '"decision":"ESCALATED"' "$WORK/transcript.unknown-channel-escalated" \
     && ! grep -q '"what":"fallback review"' "$WORK/transcript.unknown-channel-escalated"; then
    ok "A: unknown channel ⇒ ESCALATED, the fallback trigger never evaluated"
  else no "A: the unknown-channel case did not escalate ahead of the fallback"; fi
fi
# a_refusal <driver> <expected name> <label>
a_refusal() {
  local d="$1" want="$2" lbl="$3" s1 s2
  s1="$(snapshot)"; drv "$d" --start fallback; s2="$(snapshot)"
  if [ "$RCV" = 2 ] && [ -z "$OUT" ] && grep -q "^review-heal-next-step: $want — " <<<"$ERR" && [ "$s1" = "$s2" ]; then
    ok "A: $lbl ⇒ exit 2 $want, nothing printed or written"; return 0
  fi
  no "A: $lbl ⇒ rc $RCV, stdout '${OUT:0:60}', stderr '${ERR:0:120}', files $( [ "$s1" = "$s2" ] && echo same || echo changed)"; return 1
}
leg_a() { # <driver> — 0 when every refusal holds
  local d="$1" r=0
  setup_case "$FIX/fallback-no-review-lens"
  drv "$d" --start drain
  [ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "fallback review" ] || { no "A: the no-lens case did not print the fallback spawn first"; return 1; }
  a_refusal "$d" fallback_already_spawned "a second request while the spawn is pending" || r=1
  drv "$d" --result-file "$FIX/fallback-no-review-lens/report-1.json"
  a_refusal "$d" fallback_already_spawned "a second request after the run's done" || r=1
  setup_case "$FIX/converged-ready"
  drv "$d" --start drain
  a_refusal "$d" fallback_not_earned "a request before the run spawned it" || r=1
  return "$r"
}
leg_a "$DRIVER" || true

# --------------------------------------------------------------------------------------
# S — no merge, no force
# --------------------------------------------------------------------------------------
echo "S: no merge / no force"
MP_A="gh pr"; MP_B="merge"; MP_C="--squash"
leg_s() { # <driver> <instructions file> — 0 when clean
  local d="$1" f="$2" pos
  if grep -F -- "$MP_A $MP_B" "$f" >/dev/null 2>&1 || grep -F -- "--force" "$f" >/dev/null 2>&1; then
    LEG_MSG="an instruction carries a merge command or --force"; return 1; fi
  if grep -nF -- "$MP_A $MP_B" "$d" >/dev/null 2>&1; then LEG_MSG="the driver text holds a merge command"; return 1; fi
  if grep -nF -- "--force" "$d" >/dev/null 2>&1; then LEG_MSG="the driver text holds --force"; return 1; fi
  pos="$(grep -n -- "$MP_A $MP_B $MP_C" "$d" "$HERE/test-review-heal-next-step.sh" "$SCHEMA_DOC" 2>/dev/null | grep -viE "no |never |not ")"
  [ -z "$pos" ] || { LEG_MSG="a positive invariant-grep line: $pos"; return 1; }
  return 0
}
if leg_s "$DRIVER" "$EMITTED"; then ok "S: no instruction / driver line carries a merge command or --force; no new invariant surface"
else no "S: $LEG_MSG"; fi
if grep -qx 'git push origin HEAD:feature/widget-config' < <(grep -h '"what":"fix worker"' "$EMITTED" | jq -r '.push[-1]'); then
  ok "S: the fix worker's push is the regular explicit-refspec push"
else no "S: the fix worker's push line is not git push origin HEAD:<head_ref>"; fi

# --------------------------------------------------------------------------------------
# E — closed enums;  D — doc mirror
# --------------------------------------------------------------------------------------
echo "E/D: closed enums and the schema doc"
ARMS="$(sed -n '/^rh_dispatch() {/,/^}/p' "$DRIVER" | sed -n 's/^    \([a-z-]*\)) rh_.*/\1/p')"
bad="$(jq -r '.do' "$EMITTED" | grep -vxE 'spawn|done' | sort -u)"
[ -z "$bad" ] && ok "E: every do is spawn|done" || no "E: unlisted do value(s): $bad"
bad="$(jq -r 'select(.do == "spawn") | .what' "$EMITTED" | sort -u | while IFS= read -r w; do grep -qxF "$w" <<<"$WHAT_ENUM" || echo "$w"; done)"
[ -z "$bad" ] && ok "E: every spawn.what is in the closed what enum" || no "E: unlisted what value(s): $bad"
bad="$(jq -r '.step' "$EMITTED" | sort -u | while IFS= read -r s; do grep -qxF "$s" <<<"$ARMS" || echo "$s"; done)"
[ -z "$bad" ] && ok "E: every step is a driver case arm" || no "E: step(s) not a case arm: $bad"
if [ -f "$SCHEMA_DOC" ]; then
  doc_what="$(sed -n '/<!-- what-enum:begin -->/,/<!-- what-enum:end -->/p' "$SCHEMA_DOC" | sed -n 's/^| `"\([^"]*\)"` |.*/\1/p')"
  [ "$(printf '%s\n' "$doc_what" | sort)" = "$(printf '%s\n' "$WHAT_ENUM" | sort)" ] && ok "D: the doc's what table equals the closed enum" \
    || no "D: the doc's what table ($(printf '%s' "$doc_what" | tr '\n' ',')) differs from the enum"
  doc_steps="$(sed -n '/<!-- steps:begin -->/,/<!-- steps:end -->/p' "$SCHEMA_DOC" | sed -n 's/^| `\([a-z-]*\)` |.*/\1/p')"
  [ "$doc_steps" = "$ARMS" ] && ok "D: the doc's step table equals the driver's case arms, in order" \
    || no "D: the doc's step table differs from the case arms"
  grep -qF 'test-review-heal-next-step.sh' "$SCHEMA_DOC" && grep -qF '`STEPS` index' "$SCHEMA_DOC" \
    && ok "D: the doc names the driver header's STEPS index and the suite that holds it equal" \
    || no "D: the doc does not name the header's STEPS index and its pinning suite"
  grep -qF -- 'fallback_already_spawned' "$SCHEMA_DOC" && ok "D: the doc names fallback_already_spawned" || no "D: the doc does not name fallback_already_spawned"
else no "D: $SCHEMA_DOC missing"; fi
# header_steps <driver> — the step names of the header's STEPS block: the `#   <name>  …` rows from
# `# STEPS — …` to the comment block's next blank `#` line (continuation rows are indented further).
header_steps() {
  awk '/^# STEPS — / { on = 1; next } on && /^#$/ { exit } on' "$1" | sed -n 's/^#   \([a-z][a-z-]*\)  .*/\1/p'
}
hdr_steps="$(header_steps "$DRIVER")"
if [ -n "$hdr_steps" ] && [ "$hdr_steps" = "$ARMS" ]; then
  ok "D: the driver header's STEPS names equal the driver's case arms, in order"
else
  no "D: the driver header's STEPS names ($(printf '%s' "$hdr_steps" | tr '\n' ',')) differ from the case arms ($(printf '%s' "$ARMS" | tr '\n' ','))"
fi
# MUTATION CONTROL: a scratch driver copy with one extra STEPS row must turn the leg RED — and the
# extractor must read exactly that row as one more name (else the control would pass on any noise).
HDR_MUT="$(mktemp -d "$WORK/hdr-steps.XXXXXX")/review-heal-next-step.sh"
awk '{ print } /^#   finish  / { print "#   bogus       x" }' "$DRIVER" > "$HDR_MUT"
hdr_mut_steps="$(header_steps "$HDR_MUT")"
if [ "$(grep -c '^#   bogus  ' "$HDR_MUT")" = 1 ] && [ "$hdr_mut_steps" != "$ARMS" ] \
   && [ "$hdr_mut_steps" = "$(printf '%s\nbogus' "$ARMS")" ]; then
  ok "MUTATION CONTROL: an extra '#   bogus' STEPS row turns the header-STEPS leg RED"
else
  no "MUTATION CONTROL: the extra-STEPS-row mutant was not built or the leg stayed green"
fi
rm -rf "${HDR_MUT%/*}"
grep -qF 'See [result-schemas/review-heal-next-step.md](result-schemas/review-heal-next-step.md).' "$REPO/loomwright/docs/RESULT_SCHEMAS.md" \
  && ok "D: RESULT_SCHEMAS.md points at the schema doc" || no "D: RESULT_SCHEMAS.md has no pointer to the schema doc"

# --------------------------------------------------------------------------------------
# R — report validation (exit 2, nothing written) and replay
# --------------------------------------------------------------------------------------
echo "R: report validation"
r_refuse() { # <label> <json> [stderr pattern]
  local s1 s2
  s1="$(snapshot)"; drv "$DRIVER" --result "$2"; s2="$(snapshot)"
  if [ "$RCV" = 2 ] && [ -z "$OUT" ] && [ "$s1" = "$s2" ] && { [ -z "${3:-}" ] || grep -q -- "$3" <<<"$ERR"; }; then
    ok "R: $1 ⇒ exit 2, nothing printed or written"
  else no "R: $1 ⇒ rc $RCV stdout '${OUT:0:60}' stderr '${ERR:0:100}' files $( [ "$s1" = "$s2" ] && echo same || echo changed)"; fi
}
setup_case "$FIX/converged-ready"
drv "$DRIVER" --result '{"findings":[]}'
[ "$RCV" = 2 ] && [ -z "$OUT" ] && [ ! -e "$C_ROOT/.supervisor" ] && ok "R: --result with nothing pending ⇒ exit 2, nothing written" \
  || no "R: --result with nothing pending ⇒ rc $RCV"
drv "$DRIVER" --start drain; PEND="$OUT"
r_refuse "an unknown id" '{"findings":[{"id":"r9-9","verdict":"dismissed","finding":"x","reason":"stale"}]}' 'every candidate id'
r_refuse "a missing id" '{"findings":[]}' 'every candidate id'
r_refuse "a bad verdict" '{"findings":[{"id":"r1-1","verdict":"maybe","finding":"x","reason":"stale"}]}' 'malformed'
r_refuse "an unknown verdict next to clean" '{"findings":[{"id":"r1-1","verdict":"cleaned"}]}' 'malformed'
r_refuse "a clean verdict with a multi-line finding" '{"findings":[{"id":"r1-1","verdict":"clean","finding":"a\nb"}]}' 'malformed'
r_refuse "a multi-line finding" '{"findings":[{"id":"r1-1","verdict":"dismissed","finding":"a\nb","reason":"stale"}]}' 'malformed'
r_refuse "confirmed without auto_fixable" '{"findings":[{"id":"r1-1","verdict":"confirmed","finding":"x"}]}' 'malformed'
r_refuse "an unknown severity" '{"findings":[{"id":"r1-1","verdict":"confirmed","finding":"x","auto_fixable":true,"severity":"CRITICAL"}]}' 'malformed'
r_refuse "a non-object --result" '[1]' 'not a JSON object'
# a dismissal carries checkable evidence (path:line, commit sha, or a quoted span) — refused by its own
# message, after the malformed and id checks; the pending spawn re-prints and the validator answers again
EV_MSG='--result: a dismissed finding needs evidence'
r_dis() { printf '{"findings":[{"id":"r1-1","verdict":"dismissed","finding":"x","reason":"stale"%s}]}' "$1"; }
r_refuse "a dismissal with no evidence" "$(r_dis '')" "$EV_MSG"
r_refuse "a dismissal with empty evidence" "$(r_dis ',"evidence":""')" "$EV_MSG"
r_refuse "a dismissal with multi-line evidence" "$(r_dis ',"evidence":"src/widget.sh:42\nmore"')" "$EV_MSG"
r_refuse "evidence in none of the three forms (intentional)" "$(r_dis ',"evidence":"intentional"')" "$EV_MSG"
r_refuse "evidence that is a too-short quote (\"ok\")" "$(r_dis ',"evidence":"\"ok\""')" "$EV_MSG"
r_refuse "a one-word quote (\"intentional\")" "$(r_dis ',"evidence":"\"intentional\""')" "$EV_MSG"
r_refuse "host:port is no path:line (host:8080)" "$(r_dis ',"evidence":"host:8080"')" "$EV_MSG"
r_refuse "a time is no path:line (12:15)" "$(r_dis ',"evidence":"12:15"')" "$EV_MSG"
r_refuse "an all-digit run is no sha (1234567)" "$(r_dis ',"evidence":"1234567"')" "$EV_MSG"
r_refuse "a digit-free hex word is no sha (deadbee)" "$(r_dis ',"evidence":"deadbee"')" "$EV_MSG"
drv "$DRIVER"
[ "$RCV" = 0 ] && [ "$OUT" = "$PEND" ] && ok "R: after an evidence refusal the no-result call re-prints the same validate spawn" \
  || no "R: after an evidence refusal ⇒ rc $RCV, the pending spawn $( [ "$OUT" = "$PEND" ] && echo re-printed || echo changed)"
# AC6: the validate spawn names dismissed evidence and the out-of-repo ⇒ confirmed, auto_fixable false rule
PEND_THEN="$(printf '%s' "$PEND" | jq -r '.then')"
grep -qF 'dismissed: one line citing a repo path:line, a commit sha, or a double-quoted span' <<<"$PEND_THEN" \
  && grep -qF 'When the proof lives outside the repo (an owner decision, a convention), report the finding confirmed with auto_fixable: false' <<<"$PEND_THEN" \
  && ok "R: the validate spawn asks for dismissal evidence and routes out-of-repo proof to confirmed + auto_fixable false" \
  || no "R: the validate spawn's then: text lacks the evidence / out-of-repo rule"
# every AC1 accept example is taken by the driver (each its own sandbox: an accepted report advances the run)
# (the bare-filename example is joined at run time: the repo has a root README, so a literal here
# would read as a code citation to test-citation-drift.sh)
EV_ROOT_DOC="README.md"
for ev in 'src/widget.sh:42' "$EV_ROOT_DOC:7" 'see loomwright/x.sh:10-12' 'fixed in 3f9a2b1' '"load_config checks jq'"'"'s exit status"'; do
  setup_case "$FIX/converged-ready"; drv "$DRIVER" --start drain
  drv "$DRIVER" --result "$(r_dis ",\"evidence\":$(printf '%s' "$ev" | jq -Rs .)")"
  [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] \
    && grep -qF ", evidence: $(printf '%s' "$ev" | jq -Rs .)}" < <(printf '%s' "$OUT" | jq -r '.review_heal_result') \
    && ok "R: evidence '$ev' is taken and carried into the result block" \
    || no "R: evidence '$ev' ⇒ rc $RCV stderr '${ERR:0:100}'"
done
setup_case "$FIX/converged-ready"; drv "$DRIVER" --start drain
GOOD='{"findings":[{"id":"r1-1","verdict":"confirmed","finding":"load_config ignores the exit status of jq","auto_fixable":true}]}'
drv "$DRIVER" --result "$GOOD"; FIXSPAWN="$OUT"
[ "$(printf '%s' "$FIXSPAWN" | jq -r '.what')" = "fix worker" ] && ok "R: a well-formed report is taken (fix worker spawn)" || no "R: the good report did not reach the fix worker"
s1="$(snapshot)"; drv "$DRIVER" --result "$GOOD"; s2="$(snapshot)"
[ "$RCV" = 0 ] && [ "$OUT" = "$FIXSPAWN" ] && [ "$s1" = "$s2" ] && ok "R: the taken report re-sent ⇒ the pending spawn re-prints, nothing written" \
  || no "R: replay ⇒ rc $RCV"
r_refuse "a fix report without self_review" '{"pushed":true,"pushed_sha":"b2c3d4e5f60718293a4b5c6d7e8f901234567890"}' 'self_review_missing'
r_refuse "a non-hex pushed_sha" '{"pushed":true,"pushed_sha":"not-a-sha","self_review":"self_review: clean"}' 'hex'
r_refuse "a validate report at the fix spawn" '{"findings":[]}' 'pushed true|false'
# #617: clean is a validate-mode verdict only — accepted there with no finding line, refused by the
# fallback review (whose contract stays {"findings": []} for a clean review)
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain
drv "$DRIVER" --result '{"findings":[{"id":"r1-1","verdict":"clean"}]}'
if [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] \
   && grep -qx '  findings_clean: 1' <<<"$(printf '%s' "$OUT" | jq -r '.review_heal_result')"; then
  ok "R: clean without a finding line is accepted (READY, findings_clean 1)"
else no "R: clean without a finding ⇒ rc $RCV, decision $(printf '%s' "$OUT" | jq -r '.decision' 2>/dev/null)"; fi
setup_case "$FIX/fallback-no-review-lens"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "fallback review" ] || no "R: the no-lens case did not reach the fallback spawn"
r_refuse "clean in a fallback review report" '{"findings":[{"verdict":"clean","finding":"no new findings","severity":"LOW"}]}' 'malformed'
r_refuse "a fallback dismissal with no evidence" '{"findings":[{"verdict":"dismissed","finding":"x","reason":"stale","severity":"LOW"}]}' "$EV_MSG"
r_refuse "a fallback dismissal citing no checkable form" '{"findings":[{"verdict":"dismissed","finding":"x","reason":"stale","severity":"LOW","evidence":"by convention"}]}' "$EV_MSG"
drv "$DRIVER"; FB_THEN="$(printf '%s' "$OUT" | jq -r '.then' 2>/dev/null)"
grep -qF '"evidence": "<dismissed only: one line citing a repo path:line, a commit sha, or a double-quoted span' <<<"$FB_THEN" \
  && grep -qF 'When its proof is outside the repo (an owner decision, a convention), report it confirmed with auto_fixable: false' <<<"$FB_THEN" \
  && ok "R: the fallback spawn carries the same evidence and out-of-repo rule" \
  || no "R: the fallback spawn's then: text lacks the out-of-repo rule"

# --------------------------------------------------------------------------------------
# W — resumable wait
# --------------------------------------------------------------------------------------
echo "W: resumable wait"
setup_case "$FIX/converged-ready"
{ echo "CONTINUE sha=a1b2c3d4e5f60718293a4b5c6d7e8f9012345678 remaining=600 pending=ci"; cat "$FIX/converged-ready/wait.lines"; } > "$C/seq/wait.lines"
drv "$DRIVER" --start drain
[ "$RCV" = 3 ] && [ -z "$OUT" ] && grep -q CONTINUE <<<"$ERR" && ok "W: CONTINUE ⇒ exit 3, nothing printed" || no "W: CONTINUE ⇒ rc $RCV stdout '${OUT:0:60}'"
drv "$DRIVER"
if [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && grep -q '^wait .* --continue$' "$C/calls.log"; then
  ok "W: the next no-result call resumes the wait with --continue"
else no "W: resume ⇒ rc $RCV, what $(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)"; fi
# the PR head moves mid-wait (#646: 5f6925e → ec3c490 after `round` pinned head_sha): the pinned sha can
# never settle, so the round re-opens on the new head — exit 3, then a FRESH wait (no --continue) on the
# new sha reaches that head's verdict, and the ledger counts one round, not two
W_A=a1b2c3d4e5f60718293a4b5c6d7e8f9012345678; W_B=b2c3d4e5f60718293a4b5c6d7e8f901234567890
w_block() { printf '%s' "$OUT" | jq -r '.review_heal_result' 2>/dev/null; }
w_heads() { # <head file>… — the headRefOid reads in order (the last one repeats)
  local f t n=0 last=$# rows=""
  for f in "$@"; do n=$((n + 1)); [ "$n" = "$last" ] && t='*' || t=1
    rows="${rows}0	$t	pr view * --json headRefOid	@../_common/$f
"; done
  W_ROWS="$rows" awk -F'\t' '$3 == "pr view * --json headRefOid" { if (!d) printf "%s", ENVIRON["W_ROWS"]; d = 1; next } { print }' "$C/gh.table" > "$C/gh.t" \
    && mv "$C/gh.t" "$C/gh.table"
}
setup_case "$FIX/converged-ready"
w_heads head-a.json head-b.json
printf '%s\n' "CONTINUE sha=$W_A remaining=660 pending=sha_mismatch" "SETTLED sha=$W_B required=green review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain
[ "$RCV" = 3 ] && [ -z "$OUT" ] && grep -q "PR head moved during the scoped wait ($W_A → $W_B)" <<<"$ERR" \
  && ok "W: head moved mid-wait ⇒ exit 3, nothing printed, the move named on stderr" \
  || no "W: head moved ⇒ rc $RCV stdout '${OUT:0:60}' stderr '${ERR:0:120}'"
drv "$DRIVER"
if [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] \
   && grep -q "^wait $PR --sha $W_B .*--call-max 540$" "$C/calls.log" && ! grep -q '^wait .* --continue$' "$C/calls.log"; then
  ok "W: the re-opened round waits fresh on the new head (no --continue) and reaches its validate spawn"
else no "W: re-open ⇒ rc $RCV, what $(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null), waits: $(grep -c '^wait ' "$C/calls.log")"; fi
drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  rounds: 1' < <(w_block) \
   && [ "$(jq -r '.rounds' "$C_ROOT"/.supervisor/drain-rounds/*.json)" = 1 ]; then
  ok "W: the moved head's verdict is READY on one round (the re-open bumped nothing)"
else no "W: moved head ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
# #646's terminal line: the bound ran out while the head sat on a new sha, so the wait prints ELAPSED (not
# CONTINUE) with pending=sha_mismatch — that re-opens the round too, never check_wait_elapsed
setup_case "$FIX/converged-ready"
w_heads head-a.json head-b.json
printf '%s\n' "ELAPSED sha=$W_A required=pending review_producing=settled pending=sha_mismatch" "SETTLED sha=$W_B required=green review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain; w_rcs="$RCV"; drv "$DRIVER"
if [ "$w_rcs" = 3 ] && [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] \
   && grep -q "^wait $PR --sha $W_B .*--call-max 540$" "$C/calls.log" && ! grep -q '^escalation ' "$C/calls.log"; then
  ok "W: ELAPSED with a moved head ⇒ the round re-opens on the new head (not check_wait_elapsed)"
else no "W: ELAPSED moved head ⇒ rcs $w_rcs/$RCV, $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"; fi
# a sha_mismatch line whose head re-read is unchanged (an unreadable live head reads sha_mismatch too) is a
# plain CONTINUE: the next call resumes the SAME sha with --continue
setup_case "$FIX/converged-ready"
printf '%s\n' "CONTINUE sha=$W_A remaining=660 pending=sha_mismatch" "SETTLED sha=$W_A required=green review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain
drv "$DRIVER"
[ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && grep -q "^wait $PR --sha $W_A .* --continue$" "$C/calls.log" \
  && ok "W: sha_mismatch with an unchanged head re-read ⇒ the same sha resumes with --continue" \
  || no "W: unchanged head ⇒ rc $RCV, calls: $(grep '^wait' "$C/calls.log" | tr '\n' '|')"
# a head that keeps moving is bounded: after 3 re-opens in one round, the 4th move ends ESCALATED head_unstable
setup_case "$FIX/converged-ready"
w_heads head-a.json head-b.json head-b.json head-a.json head-a.json head-b.json head-b.json head-a.json
printf '%s\n' "CONTINUE sha=$W_A remaining=660 pending=sha_mismatch" "CONTINUE sha=$W_B remaining=660 pending=sha_mismatch" \
  "CONTINUE sha=$W_A remaining=660 pending=sha_mismatch" "CONTINUE sha=$W_B remaining=660 pending=sha_mismatch" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain; w_rcs="$RCV"; drv "$DRIVER"; w_rcs="$w_rcs$RCV"; drv "$DRIVER"; w_rcs="$w_rcs$RCV"; drv "$DRIVER"
if [ "$w_rcs" = 333 ] && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = head_unstable ] \
   && grep -qx '  escalation_cause: other' < <(w_block) && grep -qx '  rounds: 1' < <(w_block); then
  ok "W: a head that keeps moving ⇒ three re-opens, then ESCALATED head_unstable (one round)"
else no "W: moving head ⇒ rcs $w_rcs, $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
# the confirming pass stays bound to pushed_sha: a head moved PAST it ends ESCALATED at once (no second
# confirm wait, never READY); the round's pre-push head (a read lagging the push) keeps waiting
setup_case "$FIX/sub-floor-converged-ready"
gh_c='{"headRefOid":"c3d4e5f60718293a4b5c6d7e8f9012345678901a"}'
awk -F'\t' -v OFS='\t' -v c="$gh_c" '$3 == "pr view * --json headRefOid" && $2 == "*" { $4 = c } { print }' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
{ head -n 1 "$FIX/sub-floor-converged-ready/wait.lines"; echo "CONTINUE sha=$W_B remaining=660 pending=sha_mismatch pending_names=sha_mismatch red_names=none"; } > "$C/seq/wait.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
if [ "$RCV" = 0 ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = pushed_sha_superseded ] && grep -qx '  escalation_cause: other' < <(w_block) \
   && ! grep -q sub_floor_fixed < <(w_block) && [ "$(grep -c -- ' --names' "$C/calls.log")" = 1 ]; then
  ok "W: a head moved past the pushed sha ⇒ ESCALATED pushed_sha_superseded at once, never READY"
else no "W: superseded pushed sha ⇒ rc $RCV, $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
setup_case "$FIX/sub-floor-converged-ready"
awk -F'\t' -v OFS='\t' -v c="$gh_c" '$3 == "pr view * --json headRefOid" && $2 == "*" { $4 = c } { print }' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
{ head -n 1 "$FIX/sub-floor-converged-ready/wait.lines"; echo "ELAPSED sha=$W_B required=pending review_producing=settled pending=sha_mismatch pending_names=sha_mismatch red_names=none"; } > "$C/seq/wait.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = pushed_sha_superseded ] && grep -qx '  escalation_cause: other' < <(w_block) \
  && ok "W: an ELAPSED confirm line with the head moved past the pushed sha ⇒ pushed_sha_superseded (not confirming_pass_failed)" \
  || no "W: ELAPSED superseded ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"
setup_case "$FIX/sub-floor-converged-ready"
{ head -n 1 "$FIX/sub-floor-converged-ready/wait.lines"; echo "CONTINUE sha=$W_B remaining=660 pending=sha_mismatch pending_names=sha_mismatch red_names=none"
  tail -n 1 "$FIX/sub-floor-converged-ready/wait.lines"; } > "$C/seq/wait.lines"
w_heads head-a.json
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"; w_rcs="$RCV"
drv "$DRIVER"
[ "$w_rcs" = 3 ] && [ "$(printf '%s' "$OUT" | jq -r '.termination_reason')" = sub_floor_converged ] \
  && grep -q "^wait $PR --sha $W_B .*--all-checks --ignore-checks \[\] --names.* --continue$" "$C/calls.log" \
  && ok "W: a confirm read still showing the pre-push head keeps waiting (--continue) on the pushed sha" \
  || no "W: lagging head in confirm ⇒ rcs $w_rcs/$RCV, $(printf '%s' "$OUT" | jq -c '{do, decision, termination_reason}' 2>/dev/null)"

# --------------------------------------------------------------------------------------
# B — branches the goldens do not reach
# --------------------------------------------------------------------------------------
echo "B: other terminal branches"
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain
drv "$DRIVER" --result '{"findings":[{"id":"r1-1","verdict":"confirmed","finding":"load_config ignores the exit status of jq","auto_fixable":false}]}'
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && grep -qx '  escalation_cause: findings' < <(printf '%s' "$OUT" | jq -r '.review_heal_result') \
   && grep -qx '  remaining_issues: 1' < <(printf '%s' "$OUT" | jq -r '.review_heal_result'); then
  ok "B: confirmed-not-auto-fixable ⇒ ESCALATED findings, remaining 1"
else no "B: needs-human ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision}' 2>/dev/null)"; fi
setup_case "$FIX/fallback-no-review-lens"
printf '%s\n' '{"verdict":"unresolved","selected":["R1"],"countable":["R1"],"advisory":[],"passed":[],"failing":[],"unresolved":["R1"],"checks_passed":null}' > "$C/seq/rules.lines"
drv "$DRIVER" --start drain
blk="$(printf '%s' "$OUT" | jq -r '.review_heal_result' 2>/dev/null)"
if [ "$(printf '%s' "$OUT" | jq -r '.do')" = done ] && grep -qx '  rules_gate: unresolved' <<<"$blk" \
   && ! grep -q 'termination_reason' <<<"$blk" && grep -qx '  escalation_cause: other' <<<"$blk"; then
  ok "B: rules gate unresolved ⇒ ESCALATED other, termination_reason unset, no fallback"
else no "B: rules unresolved ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision}' 2>/dev/null)"; fi
setup_case "$FIX/converged-ready"
sed 's#@../_common/meta.json#{"baseRefName":"main","headRefName":"feature/widget-config","isCrossRepository":true}#' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
drv "$DRIVER" --start drain
drv "$DRIVER" --result "$GOOD"
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = fork_no_push ] \
   && ! grep -q '"what":"fix worker"' "$C/last.out"; then
  ok "B: a fork PR ⇒ no fix spawn, ESCALATED fork_no_push"
else no "B: fork ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message}' 2>/dev/null)"; fi
# the launcher's review-only signal (dispatch-pr-review.sh, permissive regime ⇒ LOOMWRIGHT_PR_IS_FORK=1) on a
# SAME-repo PR takes the fork branch: no fix worker, ESCALATED fork_no_push; `0` and unset are the controls
b_review_only() { # <LOOMWRIGHT_PR_IS_FORK value or empty> — one same-repo drain to the decide step
  setup_case "$FIX/converged-ready"
  DRV_PR_IS_FORK="$1" drv "$DRIVER" --start drain
  DRV_PR_IS_FORK="$1" drv "$DRIVER" --result "$GOOD"
}
b_review_only 1
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = fork_no_push ] \
   && ! grep -q '"what":"fix worker"' "$C/last.out" \
   && [ "$(jq -r '.fork_source // empty' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)" = launcher ] \
   && grep -q 'launched review-only' "$C/comments.log"; then
  ok "B: LOOMWRIGHT_PR_IS_FORK=1 on a same-repo PR ⇒ no fix spawn, ESCALATED fork_no_push (review-only launch)"
else no "B: review-only launch ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message}' 2>/dev/null) fork_source=$(jq -r '.fork_source // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)"; fi
# a REAL fork dispatched normally also carries LOOMWRIGHT_PR_IS_FORK=1 (dispatch-pr-review.sh sets it for both causes):
# GitHub's flag names the cause — the comment says the head is not on origin, and no `fork_source: launcher`
setup_case "$FIX/converged-ready"
sed 's#@../_common/meta.json#{"baseRefName":"main","headRefName":"feature/widget-config","isCrossRepository":true}#' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
DRV_PR_IS_FORK=1 drv "$DRIVER" --start drain
DRV_PR_IS_FORK=1 drv "$DRIVER" --result "$GOOD"
if [ "$(printf '%s' "$OUT" | jq -r '.message')" = fork_no_push ] && ! grep -q '"what":"fix worker"' "$C/last.out" \
   && [ "$(jq -r '.fork_source // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)" = absent ] \
   && grep -q 'head is not on origin' "$C/comments.log" && ! grep -q 'launched review-only' "$C/comments.log"; then
  ok "B: a real fork with LOOMWRIGHT_PR_IS_FORK=1 ⇒ fork_no_push labelled by GitHub's flag, not the launcher"
else no "B: real fork + env ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null) fork_source=$(jq -r '.fork_source // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)"; fi
for b_v in 0 ''; do
  b_review_only "$b_v"
  if [ "$(printf '%s' "$OUT" | jq -r '.do')" = spawn ] && [ "$(printf '%s' "$OUT" | jq -r '.what')" = "fix worker" ]; then
    ok "B: control LOOMWRIGHT_PR_IS_FORK='${b_v:-unset}' on a same-repo PR ⇒ the fix worker spawn"
  else no "B: control '${b_v:-unset}' ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message}' 2>/dev/null)"; fi
done
SHA_A=a1b2c3d4e5f60718293a4b5c6d7e8f9012345678; SHA_B=b2c3d4e5f60718293a4b5c6d7e8f901234567890
b_block() { printf '%s' "$OUT" | jq -r '.review_heal_result' 2>/dev/null; }
# the scoped wait elapsed ⇒ ESCALATED, the classifier's line copied field by field
setup_case "$FIX/converged-ready"
echo "ELAPSED sha=$SHA_A required=green review_producing=elapsed pending=claude-review" > "$C/seq/wait.lines"
echo "escalation_cause: check_pending check=claude-review run_id=1002 attempt=1 sha=$SHA_A" > "$C/seq/escalation.lines"
drv "$DRIVER" --start drain
if [ "$(printf '%s' "$OUT" | jq -r '.message')" = check_wait_elapsed ] && grep -qx '  escalation_cause: check_pending' < <(b_block) \
   && grep -qx '  escalation_check: "claude-review"' < <(b_block) && grep -qx '  escalation_run_id: "1002"' < <(b_block) \
   && grep -qx '  escalation_attempt: 1' < <(b_block) && ! grep -q termination_reason < <(b_block) \
   && grep -qx "escalation escalation-cause $PR --sha $SHA_A" "$C/calls.log"; then
  ok "B: the scoped wait ELAPSED ⇒ ESCALATED with the classifier's cause, check, run id and attempt"
else no "B: wait elapsed ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
# a truncated thread read is UNKNOWN
setup_case "$FIX/converged-ready"
sed 's#@../_common/threads-empty.json#{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":true},"nodes":[]}}}}}#' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = channel_unknown ] && grep -qx '  escalation_cause: other' < <(b_block) \
  && ok "B: reviewThreads hasNextPage ⇒ UNKNOWN ⇒ ESCALATED" || no "B: truncated threads ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# the release re-fold refused ⇒ no push ⇒ ESCALATED other
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
drv "$DRIVER" --result '{"pushed":false,"refold_refused":"CHANGELOG.md was hand-edited"}'
[ "$(printf '%s' "$OUT" | jq -r '.message')" = release_refold_refused ] && grep -qx '  escalation_cause: other' < <(b_block) \
  && grep -qx '  fix_cycles: 0' < <(b_block) && grep -q 'CHANGELOG.md was hand-edited' "$C/comments.log" \
  && ok "B: refold_refused ⇒ ESCALATED other, its reason posted, no fix cycle counted" || no "B: refold refused ⇒ $(printf '%s' "$OUT" | jq -c '{do, message}' 2>/dev/null)"
# the sub-floor confirming pass red on the pushed sha ⇒ ESCALATED, the ledger still bumped
setup_case "$FIX/sub-floor-converged-ready"
{ head -n 1 "$FIX/sub-floor-converged-ready/wait.lines"; echo "SETTLED sha=$SHA_B required=red review_producing=settled pending_names=none red_names=ci@1003"; } > "$C/seq/wait.lines"
echo "escalation_cause: check_red check=ci run_id=1003 attempt=1 sha=$SHA_B" > "$C/seq/escalation.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
if [ "$(printf '%s' "$OUT" | jq -r '.message')" = confirming_pass_failed ] && grep -qx '  escalation_cause: check_red' < <(b_block) \
   && grep -qx '  rounds: 1' < <(b_block) && ! grep -q 'termination_reason' < <(b_block) && ! grep -q sub_floor_fixed < <(b_block) \
   && grep -q "^wait $PR --sha $SHA_B .*--all-checks --ignore-checks \[\] --names" "$C/calls.log"; then
  ok "B: a red confirming pass ⇒ ESCALATED check_red, never READY, the ledger bumped"
else no "B: red confirming pass ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
# a rules gate `fail` ⇒ a rules_replay finding goes to the fix worker (and the fallback is not earned)
setup_case "$FIX/fallback-no-review-lens"
printf '%s\n' '{"verdict":"fail","selected":["R7"],"countable":["R7"],"advisory":[],"passed":[],"failing":["R7"],"unresolved":[],"checks_passed":"0/1"}' > "$C/seq/rules.lines"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "fix worker" ] && [ "$(printf '%s' "$OUT" | jq -r '.findings[0].source')" = rules_replay ] \
  && [ "$(printf '%s' "$OUT" | jq -r '.findings[0].severity')" = BLOCKING ] \
  && ok "B: rules gate fail ⇒ one BLOCKING rules_replay finding to the fix worker, no fallback" \
  || no "B: rules fail ⇒ $(printf '%s' "$OUT" | jq -c '{do, what}' 2>/dev/null)"

# gh_row <glob> <rc> [output] — rewrite the case's stub row whose argv glob is <glob> (rc and output)
gh_row() {
  awk -F'\t' -v OFS='\t' -v p="$1" -v rc="$2" -v o="${3-}" '$3 == p { $1 = rc; $4 = o } { print }' "$C/gh.table" > "$C/gh.t" \
    && mv "$C/gh.t" "$C/gh.table"
}
# b_unknown <label> — the last call ended ESCALATED channel_unknown (cause other) with no spawn printed
b_unknown() {
  [ "$(printf '%s' "$OUT" | jq -r '.do')" = done ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = channel_unknown ] \
    && grep -qx '  escalation_cause: other' < <(b_block) && ok "B: $1 ⇒ UNKNOWN ⇒ ESCALATED before any finding" \
    || no "B: $1 ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
}
# an errored GraphQL thread read, and an errored annotation fetch on a scoped (claude-review / required) check
setup_case "$FIX/converged-ready"; gh_row 'api graphql *' 1; drv "$DRIVER" --start drain; b_unknown "a GraphQL thread read that errors"
setup_case "$FIX/converged-ready"; gh_row 'api --method GET repos/acme/widgets/check-runs/*/annotations' 1
drv "$DRIVER" --start drain; b_unknown "an errored annotation fetch on a scoped check"
setup_case "$FIX/converged-ready"; gh_row 'api --method GET repos/acme/widgets/check-runs/[0-9]*[0-9]' 1
drv "$DRIVER" --start drain; b_unknown "an errored check-run output read on a scoped check"
# a check run's output.{title,summary,text} is read: a review-producing check whose output carries text is a
# posted lens (no fallback), the same PR with that output empty earns it
setup_case "$FIX/fallback-no-review-lens"
gh_row 'api --method GET repos/acme/widgets/check-runs/[0-9]*[0-9]' 0 '{"id":2002,"output":{"title":"Review","summary":"MEDIUM: widget.sh line 9 quotes nothing","text":null}}'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && ! grep -q '"what":"fallback review"' "$C/last.out" \
  && ok "B: a review check with output text (check-run output) is a posted lens ⇒ no fallback" \
  || no "B: check-run output ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision}' 2>/dev/null)"
# file-less annotations (path `.github`): GitHub files a step's `::error::msg` there beside the runner's own
# lines, so an allow-listed check's `.github` finding stays a candidate — but, being ambiguous (it may be the
# review job's own failure line), never a posted lens: dismissed, the fallback still runs. The runner's
# exit-code line and runner-images notice are dropped and read as no lens; a file-anchored annotation is firm.
B_ALLOW_REL=".claude/loomwright/drain-allowlist.json"   # the driver's user-scope review_producing_checks[] list, under the sandbox HOME
b_allow() { mkdir -p "$(dirname "$C_HOME/$B_ALLOW_REL")" && printf '%s\n' '{"review_producing_checks":["claude-review"]}' > "$C_HOME/$B_ALLOW_REL"; }
B_DISMISS='{"findings":[{"id":"r1-1","verdict":"dismissed","finding":"widget.sh line 9 quotes nothing","reason":"invalid","evidence":"src/widget.sh:9 quotes $cfg"}]}'
setup_case "$FIX/fallback-no-review-lens"; b_allow
gh_row 'api --method GET repos/acme/widgets/check-runs/*/annotations' 0 '[{"path":".github","start_line":12,"end_line":12,"annotation_level":"failure","title":"","message":"MEDIUM: widget.sh line 9 quotes nothing"}]'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && [ "$(printf '%s' "$OUT" | jq -r '[.findings[] | .source] | join(",")')" = check_outputs ] \
  && printf '%s' "$OUT" | jq -e '.findings[0].text | contains("widget.sh line 9 quotes nothing")' >/dev/null \
  && ok "B: an allow-listed check's file-less (.github) annotation finding stays a check_outputs candidate" \
  || no "B: .github finding ⇒ $(printf '%s' "$OUT" | jq -c '{what, sources: [.findings[]?.source]}' 2>/dev/null)"
drv "$DRIVER" --result "$B_DISMISS"
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "fallback review" ] \
  && ok "B: that .github-only candidate dismissed ⇒ never a posted lens ⇒ the fallback still spawns" \
  || no "B: .github-only dismissed ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision}' 2>/dev/null)"
setup_case "$FIX/fallback-no-review-lens"; b_allow
gh_row 'api --method GET repos/acme/widgets/check-runs/*/annotations' 0 '[{"path":".github","start_line":42,"end_line":42,"annotation_level":"failure","title":"","message":"Process completed with exit code 1."},{"path":".github","start_line":1,"end_line":1,"annotation_level":"notice","title":"","message":"The ubuntu-latest label will migrate to Ubuntu 26. For more information, see https://github.com/actions/runner-images/issues/14748"}]'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "fallback review" ] \
  && ok "B: the runner's exit-code line and runner-images notice (allow-listed check) are no candidate, no lens ⇒ fallback" \
  || no "B: runner plumbing ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, sources: [.findings[]?.source]}' 2>/dev/null)"
setup_case "$FIX/fallback-no-review-lens"; b_allow
gh_row 'api --method GET repos/acme/widgets/check-runs/*/annotations' 0 '[{"path":"src/widget.sh","start_line":9,"end_line":9,"annotation_level":"warning","title":"","message":"MEDIUM: widget.sh line 9 quotes nothing"}]'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '[.findings[]? | .source] | join(",")')" = check_outputs ] || no "B: file-anchored annotation not a candidate"
drv "$DRIVER" --result "$B_DISMISS"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && ! grep -q '"what":"fallback review"' "$C/last.out" \
  && ok "B: a file-anchored annotation is a firm posted lens ⇒ dismissed, no fallback, READY" \
  || no "B: file-anchored ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision}' 2>/dev/null)"
# the earned-fallback gate on the sub-floor path (SKILL.md AC12, reinstated): every READY exit evaluates the
# fallback while no_review_lens_posted is true and it has not run. The converged READY is preceded by the
# `fallback` step in the same round (pinned by the fallback-* goldens); the sub-floor READY is pinned here —
# an aux-only round (its one candidate a file-less `.github` annotation, confirmed MEDIUM below the HIGH
# floor, fixed) never reaches `confirm`: it churns, round 2 re-reads, and its READY evaluation runs the fallback.
b_aux_subfloor() { # <extra --start drain flags…> — through the round-1 fix report
  setup_case "$FIX/sub-floor-converged-ready"; b_allow
  gh_row 'api --method GET repos/acme/widgets/issues/7/comments*' 0 '[]'
  gh_row 'api --method GET repos/acme/widgets/check-runs/*/annotations' 0 '[{"path":".github","start_line":42,"end_line":42,"annotation_level":"warning","title":"","message":"MEDIUM: load_config ignores the exit status of jq"}]'
  drv "$DRIVER" --start drain "$@"
  [ "$(printf '%s' "$OUT" | jq -r '[.findings[]? | .source] | join(",")')" = check_outputs ] || no "B: aux-only sub-floor — round 1 candidate not check_outputs"
  drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
  [ "$(printf '%s' "$OUT" | jq -r '.what')" = "fix worker" ] || no "B: aux-only sub-floor — no fix worker"
  drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
}
b_aux_subfloor
if [ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && [ "$(printf '%s' "$OUT" | jq -r '.round')" = 2 ] \
   && ! grep -q -- ' --names' "$C/calls.log"; then
  ok "B: aux-only sub-floor round ⇒ no sub-floor stop (confirm never runs), round 2 re-reads"
else no "B: aux-only sub-floor ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, round, decision, termination_reason}' 2>/dev/null)"; fi
drv "$DRIVER" --result '{"findings":[{"id":"r2-1","verdict":"dismissed","finding":"load_config ignores the exit status of jq","reason":"already-addressed","evidence":"src/widget.sh:42 checks it"}]}'
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "fallback review" ] \
  && ok "B: aux-only sub-floor ⇒ round 2's READY evaluation spawns the earned fallback" \
  || no "B: aux-only sub-floor round 2 ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision}' 2>/dev/null)"
drv "$DRIVER" --result '{"findings":[]}'
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  termination_reason: converged' < <(b_block) \
  && grep -qx '  rounds: 2' < <(b_block) \
  && ok "B: aux-only sub-floor ⇒ READY converged only after the fallback, the ledger bumped once per round (2)" \
  || no "B: aux-only sub-floor end ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, termination_reason}' 2>/dev/null)"
drv "$DRIVER" --start fallback
[ "$RCV" = 2 ] && [ -z "$OUT" ] && grep -q fallback_already_spawned <<<"$ERR" \
  && ok "B: aux-only sub-floor ⇒ the fallback stays once per run (fallback_already_spawned)" \
  || no "B: aux-only sub-floor second fallback ⇒ rc $RCV"
# the bound: on the final allowed round the withheld sub-floor stop churns into BOUND_HIT ⇒ ESCALATED, its
# comment naming the unrun fallback — the drain stays bounded and never ends READY without a review
b_aux_subfloor --max-rounds 1
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && grep -qx '  termination_reason: bound_hit' < <(b_block) \
   && grep -qx '  rounds: 1' < <(b_block) && grep -q 'earned fallback review never ran' "$C/comments.log" \
   && ! grep -q -- ' --names' "$C/calls.log"; then
  ok "B: aux-only sub-floor at --max-rounds 1 ⇒ ESCALATED bound_hit naming the unrun fallback, never READY"
else no "B: aux-only sub-floor bound ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"; fi
# required-check metadata unavailable: ESCALATED (cause other) by default; --required-checks all-non-neutral proceeds
setup_case "$FIX/converged-ready"; gh_row 'api --method GET repos/acme/widgets/branches/main/protection/required_status_checks' 1
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -qx '  escalation_cause: other' < <(b_block) \
  && ! grep -q '^wait ' "$C/calls.log" && ok "B: unreadable required-check metadata ⇒ ESCALATED other before the wait (fail closed)" \
  || no "B: required metadata unavailable ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
setup_case "$FIX/converged-ready"; gh_row 'api --method GET repos/acme/widgets/branches/main/protection/required_status_checks' 1
drv "$DRIVER" --start drain --required-checks all-non-neutral
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] \
  && ok "B: --required-checks all-non-neutral proceeds without the metadata" || no "B: all-non-neutral ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# a ruleset-protected base (issue #874): classic protection 404s, the rules endpoint names the required check ⇒
# required_mode protected and the drain goes on; a 404 with no ruleset check still escalates, unchanged
RS_ROW='api --method GET repos/acme/widgets/rules/branches/main*'
setup_case "$FIX/converged-ready"
gh_row 'api --method GET repos/acme/widgets/branches/main/protection/required_status_checks' 1 '{"message":"Branch not protected","status":"404"}'
printf 'gh: Branch not protected (HTTP 404)\n' > "$C/gh.stderr"
gh_row "$RS_ROW" 0 '[{"type":"required_status_checks","parameters":{"required_status_checks":[{"context":"ci"}]}}]'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && grep -q '^wait ' "$C/calls.log" \
  && ok "B: classic 404 + ruleset requiring ci ⇒ required list read from the ruleset, the drain waits and reads (no escalation)" \
  || no "B: ruleset-only protection ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
setup_case "$FIX/converged-ready"
gh_row 'api --method GET repos/acme/widgets/branches/main/protection/required_status_checks' 1 '{"message":"Branch not protected","status":"404"}'
printf 'gh: Branch not protected (HTTP 404)\n' > "$C/gh.stderr"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && ! grep -q '^wait ' "$C/calls.log" \
  && ok "B: classic 404 + no ruleset check ⇒ required_checks_unavailable, unchanged (never 'every check required')" \
  || no "B: classic 404 + empty rulesets ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
setup_case "$FIX/converged-ready"; gh_row "$RS_ROW" 1
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && ! grep -q '^wait ' "$C/calls.log" \
  && ok "B: classic readable + unreadable ruleset read ⇒ required_checks_unavailable before the wait (fail closed)" \
  || no "B: unreadable rulesets ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# a SETTLED wait line carrying required=unknown still escalates (unless all-non-neutral)
setup_case "$FIX/converged-ready"
echo "SETTLED sha=$SHA_A required=unknown review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -qx '  escalation_cause: other' < <(b_block) \
  && ok "B: SETTLED with required=unknown ⇒ ESCALATED, never READY" || no "B: required=unknown ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
setup_case "$FIX/converged-ready"
echo "SETTLED sha=$SHA_A required=unknown review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain --required-checks all-non-neutral
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] \
  && ok "B: required=unknown under all-non-neutral proceeds to the read" || no "B: required=unknown + all-non-neutral ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# GitHub's paid-plan refusal on a private Free repo: no flag needed, and every non-neutral check blocks READY.
# These legs run the REAL wait-for-checks.sh (DRV_WAIT_CMD empty) against the same gh stub, so they cover the
# path from the 403 to the drain's result, which is what the merge gate's condition 1 reads.
REQ_ROW='api --method GET repos/acme/widgets/branches/main/protection/required_status_checks'
PAID_REQ_OUT='{"message":"Upgrade to GitHub Pro or make this repository public to enable this feature.","documentation_url":"https://docs.github.com/rest/branches/branch-protection#get-status-checks-protection","status":"403"}'
PAID_ERR_LINE='gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)'
# paid_case <core fixture> [<the wait's protection output>] — a converged-ready sandbox whose required read refuses
# with the paid-plan 403 and whose wait reads the rollup of <core>. The stub's stderr file is shared by every failing
# row, so a case that gives the wait a different refusal drops it (stdout alone still names the paid-plan 403).
paid_case() {
  local core="$FIX/_common/$1" wait_prot="${2:-$PAID_REQ_OUT}"
  setup_case "$FIX/converged-ready"
  gh_row "$REQ_ROW" 1 "$PAID_REQ_OUT"
  gh_row 'pr view * --json statusCheckRollup*' 0 "@../_common/$1"
  if [ "$#" -lt 2 ]; then printf '%s\n' "$PAID_ERR_LINE" > "$C/gh.stderr"; fi
  {
    printf '0\t*\tpr view * --json baseRefName\t{"baseRefName":"main"}\n'
    printf '0\t*\tpr view * --json headRefOid,statusCheckRollup\t%s\n' \
      "$(jq -c --arg h "$SHA_A" '{headRefOid: $h, statusCheckRollup}' "$core")"
    printf '1\t*\tapi repos/acme/widgets/branches/main/protection\t%s\n' "$wait_prot"
  } >> "$C/gh.table"
  rm -f "$C/seq/wait.lines"
}
paid_case core-green.json
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] \
  && ok "B: paid-plan 403 is not required_checks_unavailable: the real wait settles and the drain reads the channels" \
  || no "B: paid-plan 403 ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null) $(cat "$C/last.err" | head -n 3)"
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  termination_reason: converged' < <(b_block) \
  && ok "B: paid-plan 403 with green CI ⇒ READY converged, the result the merge gate reads" \
  || no "B: paid-plan 403 green ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message}' 2>/dev/null)"
paid_case core-ci-red.json
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision // "none"')" != READY ] && [ "$(printf '%s' "$OUT" | jq -r '.required_failing // [] | join(",")')" = ci ] \
  && ok "B: paid-plan 403 with red CI ⇒ never READY: the check nothing lists as required goes to the fix round" \
  || no "B: paid-plan 403 red ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message, required_failing}' 2>/dev/null)"
# every other refusal still escalates, at the required step and before any wait
for bad in 'gh: Resource not accessible by integration (HTTP 403)|{"message":"Resource not accessible by integration","status":"403"}|token-scope 403' \
           'gh: Server Error (HTTP 500)|{"message":"Server Error","status":"500"}|5xx' \
           'gh: Upgrade to GitHub Pro (HTTP 500)|{"message":"Upgrade to GitHub Pro","status":"500"}|5xx quoting the upgrade text'; do
  bad_err="${bad%%|*}"; bad_rest="${bad#*|}"; bad_out="${bad_rest%%|*}"; bad_label="${bad_rest#*|}"
  setup_case "$FIX/converged-ready"; gh_row "$REQ_ROW" 1 "$bad_out"; printf '%s\n' "$bad_err" > "$C/gh.stderr"
  drv "$DRIVER" --start drain
  [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -qx '  escalation_cause: other' < <(b_block) \
    && ! grep -q '^wait ' "$C/calls.log" && ok "B: $bad_label on the required read ⇒ ESCALATED before the wait" \
    || no "B: $bad_label ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
done
# the wait makes its own protection read: a different refusal there still escalates, past a paid-plan required read
paid_case core-green.json '{"message":"API rate limit exceeded","status":"403"}'
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -qx '  escalation_cause: other' < <(b_block) \
  && ok "B: a rate-limit 403 on the wait's own read ⇒ required=unknown ⇒ ESCALATED, past a paid-plan required read" \
  || no "B: wait's rate-limit 403 ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# AC 9 — no readable protection, no --required-checks, no config key: the observable outcome is byte-identical to
# the driver before the named required set existed (base 40b3f49), for each of the three no-list reads. The
# bundle is every printed instruction with its exit code, the result block, the PR comments, the notify /
# postmortem recorder and the stub call log (so a wait handed an extra argument shows), normalised; the cksums
# were taken on base. On a mismatch the bundle is printed for the diff. The out-of-scope claim line
# (`claim: skipped_out_of_scope`, in the block and in the `done` instruction's copy of it) is the one line the PR
# claim adds to an out-of-scope run (B6); it is removed before the cksum, so every other byte still pins base. So is
# the read's `,changedFiles` field (usage budget B: it only sizes the round's drain-round record, leg U), and the
# wait's `--all-checks --ignore-checks []` (READY means every check at the head is green: the N leg pins it).
ac9_drv() { drv "$@"; { printf '%s\n' "$OUT"; printf '= %s\n' "$RCV"; } >> "$C/ac9.out"; }
ac9_bundle() {
  local rf
  rf="$(ls "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null | head -n 1)"
  { cat "$C/ac9.out"; echo '-- result'; [ -n "$rf" ] && cat "$rf"; echo '-- comments'; cat "$C/comments.log"
    echo '-- side'; cat "$C/side.log"; echo '-- calls'; cat "$C/calls.log"; } | norm_text "$HERE" \
    | sed -e 's/\\n  claim: skipped_out_of_scope//' -e '/^  claim: skipped_out_of_scope$/d' -e 's/,mergeStateStatus,changedFiles$/,mergeStateStatus/' \
          -e 's/ --all-checks --ignore-checks \[\]//'
}
ac9_check() { # <label> <expected cksum>
  local b got
  b="$(ac9_bundle)"
  got="$(printf '%s\n' "$b" | cksum | tr -d ' \t')"
  [ "$got" = "$2" ] && ok "B: AC 9 $1 — outcome byte-identical to base" \
    || no "B: AC 9 $1 — outcome changed (cksum $got, base $2):
$b"
}
ac9_rules_stderr() { # <stderr line> — the rules row's own stderr (the stub's per-row gh.stderr.<row>)
  local n; n="$(awk -F'\t' -v p="$RS_ROW" '$3 == p {print NR; exit}' "$C/gh.table")"
  printf '%s\n' "$1" > "$C/gh.stderr.$n"
}
setup_case "$FIX/converged-ready"; : > "$C/ac9.out"
gh_row "$REQ_ROW" 1 '{"message":"Branch not protected","status":"404"}'; printf 'gh: Branch not protected (HTTP 404)\n' > "$C/gh.stderr"
ac9_drv "$DRIVER" --start drain
ac9_check "plain 404, no ruleset" 10769817513098
paid_case core-green.json; : > "$C/ac9.out"
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 ac9_drv "$DRIVER" --start drain
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 ac9_drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
ac9_check "paid-plan 403" 27510862826159
# the mode is sidecar-only (an unset required_names reads as null, so the bundle alone cannot tell): base's mode
[ "$(jq -r '.required_mode // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)" = no_required_list ] \
  && ok "B: AC 9 paid-plan 403 — required_mode no_required_list, as on base" \
  || no "B: AC 9 paid-plan 403 — required_mode $(jq -r '.required_mode // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)"
setup_case "$FIX/converged-ready"; : > "$C/ac9.out"
gh_row "$REQ_ROW" 1 '{"message":"Branch not protected","status":"404"}'; printf 'gh: Branch not protected (HTTP 404)\n' > "$C/gh.stderr"
gh_row "$RS_ROW" 1 "$PAID_REQ_OUT"; ac9_rules_stderr "$PAID_ERR_LINE"
ac9_drv "$DRIVER" --start drain
ac9_check "classic 404 + rulesets paid-plan 403" 10769817513098
# drain-named-required-checks — a named required set (`--required-checks name:<a>,<b>` or the ROOT config's
# `required_checks`) stands in ONLY when the base's protection read leaves no list; a readable list always wins.
# Precedence: protected > the flag (all-non-neutral | name:) > the config key > the paid-plan refusal > ESCALATED.
# the red deployment status outside the named set is exempt by the owner (READY means every check at the head is
# green, so without the exception it blocks — the AC 1 control below and the N leg's named control)
NR_UT_CFG='{"auto_review": true, "required_checks": ["Unit Tests"], "ignore_checks": ["Vercel – widgets"]}'
NR_CORE="../named-required-ready/core.json"   # Unit Tests green, claude-review green, a red deployment status
nr_cfg() { mkdir -p "$C_ROOT/.supervisor" && printf '%s\n' "$1" > "$C_ROOT/.supervisor/config.json"; }
nr_side() { jq -c --arg k "$1" '.[$k] // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null; }
nr_what() { printf '%s' "$OUT" | jq -c '{do, what, decision, message, required_failing}' 2>/dev/null; }
# AC 1 — config set + paid-plan 403, through the REAL wait: only Unit Tests is required, the red deployment status
# is ignored, READY converged; the same sandbox with no config key never reaches READY (the deployment blocks)
paid_case "$NR_CORE"; nr_cfg "$NR_UT_CFG"
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && [ "$(nr_side required_mode)" = '"named"' ] \
  && [ "$(nr_side required_names)" = '["Unit Tests"]' ] \
  && ok "B: AC 1 config required_checks + paid-plan 403 ⇒ required_mode named, required_names [Unit Tests], the real wait settles" \
  || no "B: AC 1 named start ⇒ $(nr_what) mode $(nr_side required_mode) names $(nr_side required_names)"
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  termination_reason: converged' < <(b_block) \
  && ok "B: AC 1 the red deployment status outside the named set never blocks ⇒ READY converged" \
  || no "B: AC 1 named READY ⇒ $(nr_what)"
paid_case "$NR_CORE"
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain
DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision // "none"')" != READY ] && [ "$(nr_side required_mode)" = '"no_required_list"' ] \
  && ok "B: AC 1 control — no config key: no_required_list, the red deployment status blocks READY (unchanged)" \
  || no "B: AC 1 control ⇒ $(nr_what) mode $(nr_side required_mode)"
# AC6 with NO discovered list (paid-plan 403 ⇒ no_required_list, and --required-checks all-non-neutral), through the
# REAL wait: the rollup-derived required set never shields a check from ignore_checks, so the ignored red deployment
# status is skipped and reported (checks_ignored) — the same judgement the merge gate gives that config
for n_flag in "" all-non-neutral; do
  paid_case "$NR_CORE"; nr_cfg '{"auto_review": true, "ignore_checks": ["Vercel – widgets"]}'
  DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --start drain ${n_flag:+--required-checks "$n_flag"}
  DRV_WAIT_CMD="" WFC_NO_LIST_GRACE=0 drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
  if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  termination_reason: converged' < <(b_block) \
     && grep -qx '  checks_ignored: \["Vercel – widgets"\]' < <(b_block) \
     && [ "$(nr_side required_mode)" = "\"${n_flag:-no_required_list}\"" ]; then
    ok "B: AC6 ${n_flag:-no_required_list} + ignore_checks [Vercel – widgets] ⇒ the red status is ignored (checks_ignored), READY converged"
  else no "B: AC6 ${n_flag:-no_required_list} ignore ⇒ $(nr_what) mode $(nr_side required_mode) $(b_block | grep checks_)"; fi
done
# AC 1 — the scoped wait is handed the named set (and only under named)
setup_case "$FIX/named-required-ready"; drv "$DRIVER" --start drain
grep -q '^wait .* --call-max 540 --named-required \["Unit Tests"\]$' "$C/calls.log" \
  && ok "B: AC 1 under named the scoped wait gets --named-required [\"Unit Tests\"]" \
  || no "B: AC 1 wait args ⇒ $(grep '^wait ' "$C/calls.log")"
# AC 2 — the flag's set wins over the config's; Lint is required (absent from the rollup ⇒ failing, never READY)
setup_case "$FIX/named-required-ready"; drv "$DRIVER" --start drain --required-checks "name:Unit Tests,Lint"
[ "$(nr_side required_names)" = '["Unit Tests","Lint"]' ] && [ "$(nr_side required_mode)" = '"named"' ] \
  && [ "$(nr_side flag_required_checks)" = '"name:Unit Tests,Lint"' ] \
  && grep -q '^wait .*--named-required \["Unit Tests","Lint"\]$' "$C/calls.log" \
  && ok "B: AC 2 --required-checks name:Unit Tests,Lint wins over the config ⇒ required_names [Unit Tests, Lint]" \
  || no "B: AC 2 flag over config ⇒ names $(nr_side required_names) flag $(nr_side flag_required_checks)"
drv "$DRIVER" --result-file "$FIX/named-required-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision // "none"')" != READY ] && [ "$(nr_side required_failing | jq -r 'map(.name) | join(",")')" = Lint ] \
  && ok "B: AC 2 Lint is required: absent from the rollup it is failing, never READY" \
  || no "B: AC 2 Lint ⇒ $(nr_what) failing $(nr_side required_failing)"
# AC 3 — the confirming pass under named takes the set; under protected it never does
setup_case "$FIX/sub-floor-converged-ready"; nr_cfg '{"required_checks": ["ci"]}'; gh_row "$REQ_ROW" 1 "$PAID_REQ_OUT"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
grep -q "^wait $PR --sha $SHA_B .*--all-checks --ignore-checks \[\] --names --call-max 540 --named-required \[\"ci\"\]$" "$C/calls.log" \
  && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] \
  && ok "B: AC 3 under named the SHA-bound confirming pass confirms only the named set (--named-required)" \
  || no "B: AC 3 confirm args ⇒ $(grep "^wait $PR --sha $SHA_B" "$C/calls.log") $(nr_what)"
setup_case "$FIX/sub-floor-converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
grep -q "^wait $PR --sha $SHA_B .*--all-checks --ignore-checks \[\] --names" "$C/calls.log" && ! grep -q -- '--named-required' "$C/calls.log" \
  && ok "B: AC 3 control — under protected neither wait carries --named-required" \
  || no "B: AC 3 control ⇒ $(grep '^wait ' "$C/calls.log")"
# AC 4 — readable protection requiring ci wins: the config set is neither added nor substituted
setup_case "$FIX/converged-ready"; nr_cfg "$NR_UT_CFG"; drv "$DRIVER" --start drain
[ "$(nr_side required_mode)" = '"protected"' ] && [ "$(nr_side required_names)" = '["ci"]' ] && ! grep -q -- '--named-required' "$C/calls.log" \
  && ok "B: AC 4 readable protection [ci] + config [Unit Tests] ⇒ protected, exactly [ci], the wait gets no named set" \
  || no "B: AC 4 protected wins ⇒ mode $(nr_side required_mode) names $(nr_side required_names)"
# AC 5 — a reviews-only protected base (404 "Required status checks not enabled" on the required read — the drain's
# read; the wait's own /protection read answers 200, pinned in test-wait-for-checks.sh 56): the config set is
# ignored, the outcome byte-identical to the same base with no config key; a `name:` flag is ignored there too
NR_404_ON='{"message":"Required status checks not enabled","documentation_url":"https://docs.github.com/rest/branches/branch-protection#get-status-checks-protection","status":"404"}'
nr_reviews_only() { setup_case "$FIX/converged-ready"; : > "$C/ac9.out"; gh_row "$REQ_ROW" 1 "$NR_404_ON"
  printf 'gh: Required status checks not enabled (HTTP 404)\n' > "$C/gh.stderr"; }
nr_reviews_only; ac9_drv "$DRIVER" --start drain; NR_B0="$(ac9_bundle)"
nr_reviews_only; nr_cfg "$NR_UT_CFG"; ac9_drv "$DRIVER" --start drain; NR_B1="$(ac9_bundle)"
[ "$NR_B0" = "$NR_B1" ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] \
  && ok "B: AC 5 reviews-only protection (404 not enabled) + config ⇒ the config ignored, outcome byte-identical to no key" \
  || no "B: AC 5 reviews-only ⇒ $(nr_what); differs: $(diff <(printf '%s\n' "$NR_B0") <(printf '%s\n' "$NR_B1") | head -n 5)"
nr_reviews_only; drv "$DRIVER" --start drain --required-checks "name:Unit Tests"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && ! grep -q '^wait ' "$C/calls.log" \
  && ok "B: AC 5 reviews-only protection + --required-checks name: ⇒ not named (protection exists), required_checks_unavailable" \
  || no "B: AC 5 reviews-only + name: ⇒ $(nr_what)"
# a 404 that cannot see the protection ("Not Found" — a token without admin read) is an unreadable read ⇒ named
setup_case "$FIX/converged-ready"; nr_cfg "$NR_UT_CFG"
gh_row "$REQ_ROW" 1 '{"message":"Not Found","documentation_url":"https://docs.github.com/rest/branches/branch-protection#get-status-checks-protection","status":"404"}'
printf 'gh: Not Found (HTTP 404)\n' > "$C/gh.stderr"; drv "$DRIVER" --start drain
[ "$(nr_side required_mode)" = '"named"' ] && ok "B: a 404 Not Found (no admin read) + config ⇒ named (an unreadable read)" \
  || no "B: 404 Not Found + config ⇒ $(nr_what) mode $(nr_side required_mode)"
# classic protection READABLE ([ci]) with only the ruleset read failing (a 502) is a protection, not "no list": the
# config set and a `name:` flag are both ignored, the outcome byte-identical to the same read with no key —
# ESCALATED required_checks_unavailable before the wait, as with no named set
nr_classic_rs_fail() { setup_case "$FIX/converged-ready"; : > "$C/ac9.out"; gh_row "$RS_ROW" 1 '{"message":"Server Error","status":"502"}'
  ac9_rules_stderr 'gh: Server Error (HTTP 502)'; }
nr_classic_rs_fail; ac9_drv "$DRIVER" --start drain; NR_B0="$(ac9_bundle)"
nr_classic_rs_fail; nr_cfg "$NR_UT_CFG"; ac9_drv "$DRIVER" --start drain; NR_B1="$(ac9_bundle)"
[ "$NR_B0" = "$NR_B1" ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] \
  && [ "$(nr_side required_mode)" != '"named"' ] && ! grep -q '^wait ' "$C/calls.log" \
  && ok "B: classic readable [ci] + rulesets 502 + config ⇒ never named, ESCALATED required_checks_unavailable, byte-identical to no key" \
  || no "B: classic readable + rulesets 502 + config ⇒ $(nr_what) mode $(nr_side required_mode); differs: $(diff <(printf '%s\n' "$NR_B0") <(printf '%s\n' "$NR_B1") | head -n 5)"
nr_classic_rs_fail; drv "$DRIVER" --start drain --required-checks "name:Unit Tests"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && [ "$(nr_side required_mode)" != '"named"' ] \
  && ok "B: classic readable [ci] + rulesets 502 + --required-checks name: ⇒ never named, required_checks_unavailable" \
  || no "B: classic readable + rulesets 502 + name: ⇒ $(nr_what) mode $(nr_side required_mode)"
# classic 404 "Branch not protected" + rulesets 502: no list was read at all ⇒ the config set stands in
setup_case "$FIX/converged-ready"; nr_cfg "$NR_UT_CFG"
gh_row "$REQ_ROW" 1 '{"message":"Branch not protected","status":"404"}'; printf 'gh: Branch not protected (HTTP 404)\n' > "$C/gh.stderr"
gh_row "$RS_ROW" 1 '{"message":"Server Error","status":"502"}'; ac9_rules_stderr 'gh: Server Error (HTTP 502)'
drv "$DRIVER" --start drain
[ "$(nr_side required_mode)" = '"named"' ] && ok "B: classic 404 + rulesets 502 + config ⇒ named (no list was read)" \
  || no "B: classic 404 + rulesets 502 + config ⇒ $(nr_what) mode $(nr_side required_mode)"
# reviews-only protection (classic 404 "Required status checks not enabled") + rulesets 500: the 404's body still
# says a protection exists (drain-gh-read carries it as `(classic: …)`; the wait's /protection read answers 200 and
# ignores --named-required) ⇒ never named, ESCALATED required_checks_unavailable, byte-identical to no key
nr_reviews_only_rs_fail() { nr_reviews_only; gh_row "$RS_ROW" 1 '{"message":"Server Error","status":"500"}'
  ac9_rules_stderr 'gh: Server Error (HTTP 500)'; }
nr_reviews_only_rs_fail; ac9_drv "$DRIVER" --start drain; NR_B0="$(ac9_bundle)"
nr_reviews_only_rs_fail; nr_cfg "$NR_UT_CFG"; ac9_drv "$DRIVER" --start drain; NR_B1="$(ac9_bundle)"
[ "$NR_B0" = "$NR_B1" ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] \
  && [ "$(nr_side required_mode)" != '"named"' ] && ! grep -q '^wait ' "$C/calls.log" \
  && ok "B: reviews-only 404 + rulesets 500 + config ⇒ never named, required_checks_unavailable, byte-identical to no key" \
  || no "B: reviews-only 404 + rulesets 500 + config ⇒ $(nr_what) mode $(nr_side required_mode); differs: $(diff <(printf '%s\n' "$NR_B0") <(printf '%s\n' "$NR_B1") | head -n 5)"
nr_reviews_only_rs_fail; drv "$DRIVER" --start drain --required-checks "name:Unit Tests"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && [ "$(nr_side required_mode)" != '"named"' ] \
  && ok "B: reviews-only 404 + rulesets 500 + --required-checks name: ⇒ never named, required_checks_unavailable" \
  || no "B: reviews-only 404 + rulesets 500 + name: ⇒ $(nr_what) mode $(nr_side required_mode)"
# a 404 that cannot see the protection ("Not Found") + rulesets 500: no list was read at all ⇒ named
setup_case "$FIX/converged-ready"; nr_cfg "$NR_UT_CFG"
gh_row "$REQ_ROW" 1 '{"message":"Not Found","status":"404"}'; printf 'gh: Not Found (HTTP 404)\n' > "$C/gh.stderr"
gh_row "$RS_ROW" 1 '{"message":"Server Error","status":"500"}'; ac9_rules_stderr 'gh: Server Error (HTTP 500)'
drv "$DRIVER" --start drain
[ "$(nr_side required_mode)" = '"named"' ] && ok "B: classic 404 Not Found + rulesets 500 + config ⇒ named (no list was read)" \
  || no "B: classic 404 Not Found + rulesets 500 + config ⇒ $(nr_what) mode $(nr_side required_mode)"
# a blank name is not a check name (required-checks-named.sh): config ["  "] is malformed
setup_case "$FIX/named-required-ready"; nr_cfg '{"required_checks": ["  "]}'; drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -q "config.json's required_checks is malformed" "$C/comments.log" \
  && ok "B: config [\"  \"] ⇒ malformed (a blank name), ESCALATED required_checks_unavailable" \
  || no "B: config [\"  \"] ⇒ $(nr_what)"
# AC 6 — --required-checks all-non-neutral wins over the config key
setup_case "$FIX/converged-ready"; nr_cfg "$NR_UT_CFG"
gh_row "$REQ_ROW" 1 '{"message":"Resource not accessible by integration","status":"403"}'
printf 'gh: Resource not accessible by integration (HTTP 403)\n' > "$C/gh.stderr"
drv "$DRIVER" --start drain --required-checks all-non-neutral
[ "$(nr_side required_mode)" = '"all-non-neutral"' ] && [ "$(nr_side required_names)" = '"absent"' ] && ! grep -q -- '--named-required' "$C/calls.log" \
  && ok "B: AC 6 unreadable + config + --required-checks all-non-neutral ⇒ the flag wins (all-non-neutral)" \
  || no "B: AC 6 ⇒ mode $(nr_side required_mode) names $(nr_side required_names)"
# AC 7 — a named check that never shows in the rollup: ELAPSED ⇒ ESCALATED required_check_absent naming it (a
# check-driven escalation through the classifier), never READY; a named check present but in flight stays check_wait_elapsed
setup_case "$FIX/named-required-ready"; gh_row 'pr view * --json statusCheckRollup*' 0 '@../_common/core-green.json'
echo "ELAPSED sha=$SHA_A required=pending review_producing=settled pending=none" > "$C/seq/wait.lines"
echo "escalation_cause: check_pending check=Unit Tests run_id=- attempt=1 sha=$SHA_A" > "$C/seq/escalation.lines"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_check_absent ] \
  && grep -q '^required_check_absent Unit Tests — ' "$C/comments.log" \
  && grep -qx "escalation escalation-cause $PR --sha $SHA_A" "$C/calls.log" && grep -qx '  escalation_cause: check_pending' < <(b_block) \
  && ok "B: AC 7 a named check never in the rollup ⇒ ESCALATED required_check_absent naming Unit Tests (check-driven cause)" \
  || no "B: AC 7 absent ⇒ $(nr_what) comment: $(grep -m1 required_check "$C/comments.log")"
setup_case "$FIX/named-required-ready"
echo "ELAPSED sha=$SHA_A required=pending review_producing=settled pending=none" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = check_wait_elapsed ] \
  && ok "B: AC 7 control — the named check present in the rollup ⇒ check_wait_elapsed (not absent)" \
  || no "B: AC 7 control ⇒ $(nr_what)"
# AC 8 — a malformed config key with protection unreadable ⇒ ESCALATED required_checks_unavailable naming the key
for nr_bad in '{"required_checks": []}' '{"required_checks": "Unit Tests"}' '{"required_checks": [1]}'; do
  setup_case "$FIX/named-required-ready"; nr_cfg "$nr_bad"; drv "$DRIVER" --start drain
  [ "$(printf '%s' "$OUT" | jq -r '.message')" = required_checks_unavailable ] && grep -q "config.json's required_checks is malformed" "$C/comments.log" \
    && ! grep -q '^wait ' "$C/calls.log" \
    && ok "B: AC 8 config $nr_bad ⇒ ESCALATED required_checks_unavailable naming required_checks, before the wait" \
    || no "B: AC 8 $nr_bad ⇒ $(nr_what)"
done
# AC 10 — an empty name list or an empty name ⇒ exit 2, nothing printed, nothing written
for nr_arg in 'name:' 'name:,a' 'name:a,' 'everything'; do
  setup_case "$FIX/named-required-ready"; rm -rf "$C_ROOT/.supervisor"
  drv "$DRIVER" --start drain --required-checks "$nr_arg"
  [ "$RCV" = 2 ] && [ -z "$OUT" ] && [ ! -e "$C_ROOT/.supervisor" ] && [ ! -s "$C/calls.log" ] && grep -q -- '--required-checks' <<<"$ERR" \
    && ok "B: AC 10 --required-checks '$nr_arg' ⇒ exit 2 usage error, nothing printed, nothing written" \
    || no "B: AC 10 '$nr_arg' ⇒ rc $RCV out '$OUT' err '$ERR'"
done
# AC 11 — the driver reads --root's .supervisor/config.json, never the cwd's
setup_case "$FIX/named-required-ready"; mkdir -p "$C/elsewhere/.supervisor"
printf '%s\n' '{"required_checks": ["Other Check"]}' > "$C/elsewhere/.supervisor/config.json"
DRV_CWD="$C/elsewhere" drv "$DRIVER" --start drain --root "$C_ROOT"
[ "$(nr_side required_names)" = '["Unit Tests"]' ] && [ ! -d "$C/elsewhere/.supervisor/review-heal" ] \
  && ok "B: AC 11 the named set comes from --root's .supervisor/config.json, not the cwd's" \
  || no "B: AC 11 --root config ⇒ names $(nr_side required_names)"
# AC 12 — every drain invocation automate-next-step.sh builds (inline, fresh-phase, fix-now) passes no
# --required-checks, so the config key applies; a later passthrough would shadow it silently
NR_INV="$(grep -E '(inv|dinv)="/review-pr \$PR --until-mergeable' "$HERE/automate-next-step.sh")"
[ "$(printf '%s\n' "$NR_INV" | grep -c .)" -ge 3 ] && ! grep -q -- '--required-checks' "$HERE/automate-next-step.sh" \
  && ok "B: AC 12 automate-next-step.sh builds $(printf '%s\n' "$NR_INV" | grep -c .) drain invocations, none with --required-checks" \
  || no "B: AC 12 drain invocations ⇒ $(grep -n -- '--required-checks\|until-mergeable --no-auto' "$HERE/automate-next-step.sh" | head -n 5)"
# thread classification: a human-authored unresolved thread and a RESOLVED bot thread are no candidates
setup_case "$FIX/converged-ready"
gh_row 'api graphql *' 0 '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[{"isResolved":false,"comments":{"nodes":[{"author":{"login":"alice","__typename":"User"},"body":"Reviewed: one finding, please rename load_config"}]}},{"isResolved":true,"comments":{"nodes":[{"author":{"login":"claude[bot]","__typename":"Bot"},"body":"Reviewed a1b2c3d. One finding: widget.sh line 9 quotes nothing"}]}}]}}}}}'
drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what')" = "validate findings" ] && [ "$(printf '%s' "$OUT" | jq -r '[.findings[] | .source] | join(",")')" = issue_comments ] \
  && ok "B: a human-authored unresolved thread and a resolved bot thread are never candidates (only the issue comment is)" \
  || no "B: thread classification ⇒ $(printf '%s' "$OUT" | jq -c '{what, sources: [.findings[]?.source]}' 2>/dev/null)"
drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && ok "B: an unresolved human thread never blocks READY" \
  || no "B: human thread ⇒ $(printf '%s' "$OUT" | jq -c '{do, decision, message}' 2>/dev/null)"
grep -q '^webhook .*surfaced, never awaited: 1 unresolved human/unknown-author thread(s), reviewDecision REVIEW_REQUIRED$' "$C/side.log" \
  && grep -q '^notify READY .*surfaced, never awaited: 1 unresolved human/unknown-author thread(s)' "$C/side.log" \
  && ok "B: the human thread and REVIEW_REQUIRED are surfaced in the notification (desktop + webhook), never awaited" \
  || no "B: human signals not surfaced: $(cat "$C/side.log")"
# a countable rule FAILS in round 1, then reads `unstamped` in round 2 ⇒ ESCALATED rules_fail_then_unstamped
setup_case "$FIX/fallback-no-review-lens"
{ printf '%s\n' '{"verdict":"fail","selected":["R7"],"countable":["R7"],"advisory":[],"passed":[],"failing":["R7"],"unresolved":[],"checks_passed":"0/1"}'
  printf '%s\n' '{"verdict":"unstamped","selected":["R7"],"countable":["R7"],"advisory":[],"passed":[],"failing":[],"unresolved":[],"checks_passed":null}'; } > "$C/seq/rules.lines"
drv "$DRIVER" --start drain
drv "$DRIVER" --result "{\"pushed\":true,\"pushed_sha\":\"$SHA_B\",\"self_review\":\"self_review: ordering, run-once guards — clean\"}"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = rules_fail_then_unstamped ] && grep -qx '  rules_gate: unstamped' < <(b_block) \
  && ! grep -q termination_reason < <(b_block) && grep -q 'rules_fail_then_unstamped: R7 failed earlier, now unstamped' "$C/comments.log" \
  && ok "B: a remembered countable fail turning unstamped ⇒ ESCALATED rules_fail_then_unstamped, termination_reason unset" \
  || no "B: fail-then-unstamped ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message}' 2>/dev/null)"
# two countable rules FAIL in round 1, then the gate reads `unresolved` naming one rule ⇒ the unresolved
# branch counts its own unresolved rules (1), never the remembered failures (2)
setup_case "$FIX/fallback-no-review-lens"
{ printf '%s\n' '{"verdict":"fail","selected":["R7","R8"],"countable":["R7","R8"],"advisory":[],"passed":[],"failing":["R7","R8"],"unresolved":[],"checks_passed":"0/2"}'
  printf '%s\n' '{"verdict":"unresolved","selected":["R1"],"countable":["R1"],"advisory":[],"passed":[],"failing":[],"unresolved":["R1"],"checks_passed":null}'; } > "$C/seq/rules.lines"
drv "$DRIVER" --start drain
drv "$DRIVER" --result "{\"pushed\":true,\"pushed_sha\":\"$SHA_B\",\"self_review\":\"self_review: ordering, run-once guards — clean\"}"
[ "$(printf '%s' "$OUT" | jq -r '.do')" = done ] && grep -qx '  rules_gate: unresolved' < <(b_block) && grep -qx '  remaining_issues: 1' < <(b_block) \
  && ok "B: rules gate unresolved after two remembered failures ⇒ remaining_issues counts the unresolved rule only" \
  || no "B: unresolved remaining_issues ⇒ $(printf '%s' "$OUT" | jq -c '{do, message}' 2>/dev/null) $(b_block | grep remaining_issues)"
# the confirming pass reads an off-list verdict ⇒ stored and reported as `unreadable`, never the raw string
setup_case "$FIX/sub-floor-converged-ready"
{ cat "$FIX/_common/rules.lines"; printf '%s\n' '{"verdict":"totally-fine","selected":[],"countable":[],"advisory":[],"passed":[],"failing":[],"unresolved":[],"checks_passed":null}'; } > "$C/seq/rules.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
# (the verdict is not passable either way, so the round churns on; the raw string must never be stored)
[ -d "$C_ROOT/.supervisor" ] && ! grep -q 'totally-fine' "$C/last.out" && ! grep -rq 'totally-fine' "$C_ROOT/.supervisor" \
  && grep -rq '"rules_gate": *"unreadable"' "$C_ROOT/.supervisor" \
  && ok "B: an off-list rules verdict at the confirming pass reads unreadable (the shared allow-list)" \
  || no "B: confirm off-list verdict ⇒ $(grep -rho '"rules_gate": *"[^"]*"' "$C_ROOT/.supervisor" | tr '\n' ' ')"
# a bot-authored unresolved thread with no review marker is not a human thread
setup_case "$FIX/converged-ready"
gh_row 'api graphql *' 0 '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[{"isResolved":false,"comments":{"nodes":[{"author":{"login":"claude[bot]","__typename":"Bot"},"body":"Thanks, that looks right now"}]}}]}}}}}'
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && ! grep -q 'unresolved human' "$C/side.log" \
  && ok "B: a marker-less bot thread is never counted as an unresolved human thread" \
  || no "B: marker-less bot thread ⇒ $(grep -o 'surfaced[^,]*' "$C/side.log" | head -n 1)"
# a non-Actions detailsUrl carrying /job/<digits> is never read as a check-run id
setup_case "$FIX/converged-ready"
gh_row 'pr view * --json statusCheckRollup*' 0 "$(sed 's#https://github.com/acme/widgets/actions/runs/1002/job/2002#https://ci.example.invalid/acme/job/2002#' "$FIX/_common/core-green.json")"
drv "$DRIVER" --start drain
! grep -q 'check-runs/2002' "$C/calls.log" && grep -q 'check-runs/2001' "$C/calls.log" \
  && ok "B: a /job/<digits> URL outside the Actions shape is not read as a check-run id (an Actions one is)" \
  || no "B: non-Actions job URL ⇒ $(grep -o 'check-runs/[0-9]*' "$C/calls.log" | sort -u | tr '\n' ' ')"

# --------------------------------------------------------------------------------------
# N — READY means every check at the head is green (ready-means-every-check-green): a non-required check (the
# `e2e` below — neither required nor review-producing) is waited on, blocks READY when red (a fix round, or ESCALATED
# non_required_check_failed when the probe says it never ran), and only the owner's `ignore_checks` exempts it
# --------------------------------------------------------------------------------------
echo "N: non-required checks and ignore_checks"
N_E2E_OK='{"__typename":"CheckRun","name":"e2e","status":"COMPLETED","conclusion":"SUCCESS","detailsUrl":"https://github.com/acme/widgets/actions/runs/3003/job/4003"}'
N_E2E_RED='{"__typename":"CheckRun","name":"e2e","status":"COMPLETED","conclusion":"FAILURE","detailsUrl":"https://github.com/acme/widgets/actions/runs/3003/job/4003"}'
n_core() { # <e2e entry json> — core-green.json with the e2e check appended
  jq -c --argjson e "$1" '.statusCheckRollup += [$e]' "$FIX/_common/core-green.json"
}
n_case() { # <e2e entry json> [config json] — a converged-ready sandbox whose rollup carries e2e
  setup_case "$FIX/converged-ready"
  gh_row 'pr view * --json statusCheckRollup*' 0 "$(n_core "$1")"
  [ "$#" -lt 2 ] || nr_cfg "$2"
}
n_side() { jq -c --arg k "$1" '.[$k] // "absent"' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null; }
N_HUMAN='{"findings":[{"id":"r1-1","verdict":"confirmed","finding":"load_config ignores the exit status of jq","auto_fixable":false}]}'
# AC1 — a non-required check still running is WAITED on (the wait gets --all-checks, before --call-max) and is listed
# in checks_waited once it settles
n_case "$N_E2E_OK"
printf '%s\n' "CONTINUE sha=$SHA_A remaining=600 pending=e2e" "SETTLED sha=$SHA_A required=green review_producing=settled" > "$C/seq/wait.lines"
drv "$DRIVER" --start drain; n_rc="$RCV"; drv "$DRIVER"
drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$n_rc" = 3 ] && grep -q "^wait $PR --sha $SHA_A .*--review-check-pattern \*review\*,claude\* --all-checks --ignore-checks \[\] --call-max 540$" "$C/calls.log" \
   && grep -q "^wait $PR --sha $SHA_A .*--all-checks --ignore-checks \[\] --call-max 540 --continue$" "$C/calls.log" \
   && [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  checks_waited: \[ci, claude-review, e2e\]' < <(b_block); then
  ok "N: AC1 a running non-required check is waited on (--all-checks, resumed) and listed in checks_waited"
else no "N: AC1 waited ⇒ rc $n_rc, $(nr_what), waits: $(grep '^wait ' "$C/calls.log" | tr '\n' '|') $(b_block | grep checks_waited)"; fi
# AC2 (converged path) — a red non-required check never lets the round reach READY: it joins required_failing
# (required: false) and goes to the fix worker like a red required check; its output is never read (not scoped)
n_case "$N_E2E_RED"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$(printf '%s' "$OUT" | jq -r '.what')" = "fix worker" ] && [ "$(printf '%s' "$OUT" | jq -c '.required_failing')" = '["e2e"]' ] \
   && [ "$(n_side required_failing | jq -c 'map(select(.name == "e2e") | .required)')" = '[false]' ] \
   && ! grep -q 'check-runs/4003' "$C/calls.log"; then
  ok "N: AC2 a red non-required check ⇒ not READY: the fix worker gets it (required: false), its output never read"
else no "N: AC2 red non-required ⇒ $(nr_what) failing $(n_side required_failing)"; fi
# AC2 / AC10 — the probe says it never ran (a startup failure, untrusted_infra) ⇒ ESCALATED non_required_check_failed
# naming it and the owner's lever (check-driven cause, termination_reason unset), never a fix worker; the required
# twin (ci-untrusted-escalated golden) still ends ci_untrusted
n_case "$N_E2E_RED"
echo '{"check":"e2e","verdict":"untrusted_infra","reason":"startup_failure","steps_count":0,"runner_assigned":false,"annotation_match":null,"run_id":"3003"}' > "$C/seq/probe.lines"
echo "escalation_cause: check_red check=e2e run_id=3003 attempt=1 sha=$SHA_A" > "$C/seq/escalation.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = non_required_check_failed ] \
   && grep -q '^non_required_check_failed e2e — ' "$C/comments.log" && grep -q 'ignore_checks' "$C/comments.log" \
   && grep -q 'gh run rerun 3003 --failed' "$C/comments.log" && grep -qx '  escalation_cause: check_red' < <(b_block) \
   && grep -qx '  escalation_check: "e2e"' < <(b_block) && ! grep -q termination_reason < <(b_block) \
   && grep -q '{check: "e2e", reason: startup_failure, run_id: "3003"}' < <(b_block) \
   && grep -qx "escalation escalation-cause $PR --sha $SHA_A" "$C/calls.log" && ! grep -q '"what":"fix worker"' "$C/last.out"; then
  ok "N: AC10 a non-required check probed untrusted_infra ⇒ ESCALATED non_required_check_failed e2e (check-driven, names ignore_checks)"
else no "N: AC10 untrusted non-required ⇒ $(nr_what) comment: $(head -n 1 "$C/comments.log")"; fi
# AC2 (sub-floor confirm path, the REAL wait) — the confirming pass judges the whole rollup at the pushed sha: a red
# non-required check there ⇒ ESCALATED confirming_pass_failed, never READY sub_floor_converged; green ⇒ READY (control)
n_subfloor() { # <e2e entry json at the pushed sha>
  setup_case "$FIX/sub-floor-converged-ready"; rm -f "$C/seq/wait.lines"
  {
    printf '0\t*\tpr view * --json baseRefName\t{"baseRefName":"main"}\n'
    printf '0\t*\tapi repos/acme/widgets/branches/main/protection\t{"required_status_checks":{"contexts":["ci"]}}\n'
    printf '0\t1\tpr view * --json headRefOid,statusCheckRollup\t%s\n' "$(jq -c --arg h "$SHA_A" '{headRefOid: $h, statusCheckRollup}' "$FIX/_common/core-green.json")"
    printf '0\t*\tpr view * --json headRefOid,statusCheckRollup\t%s\n' "$(n_core "$1" | jq -c --arg h "$SHA_B" '{headRefOid: $h, statusCheckRollup}')"
  } >> "$C/gh.table"
  DRV_WAIT_CMD="" drv "$DRIVER" --start drain; DRV_WAIT_CMD="" drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-1.json"
  DRV_WAIT_CMD="" drv "$DRIVER" --result-file "$FIX/sub-floor-converged-ready/report-2.json"
}
n_subfloor "$N_E2E_RED"
if [ "$(printf '%s' "$OUT" | jq -r '.message')" = confirming_pass_failed ] && ! grep -q sub_floor_fixed < <(b_block) \
   && grep -qx '  escalation_cause: check_red' < <(b_block); then
  ok "N: AC2 sub-floor confirm with a red non-required check (real wait, --all-checks) ⇒ ESCALATED confirming_pass_failed, never READY"
else no "N: AC2 sub-floor red non-required ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message, termination_reason}' 2>/dev/null) $(head -c 300 "$C/last.err")"; fi
n_subfloor "$N_E2E_OK"
[ "$(printf '%s' "$OUT" | jq -r '.termination_reason')" = sub_floor_converged ] \
  && ok "N: AC2 control — the same confirm with e2e green ⇒ READY sub_floor_converged" \
  || no "N: AC2 sub-floor control ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, decision, message, termination_reason}' 2>/dev/null)"
# AC6 — ignore_checks honoured: the wait is handed the names, the ignored red check neither blocks nor is waited on,
# and the block reports it (checks_ignored); an ESCALATED comment carries one `ignored: <name>` line
n_case "$N_E2E_RED" '{"ignore_checks": ["e2e"]}'
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] && grep -qx '  checks_ignored: \[e2e\]' < <(b_block) \
   && grep -qx '  checks_waited: \[ci, claude-review\]' < <(b_block) \
   && grep -q "^wait $PR --sha $SHA_A .*--all-checks --ignore-checks \[\"e2e\"\] --call-max 540$" "$C/calls.log"; then
  ok "N: AC6 ignore_checks [e2e] ⇒ the red e2e is not judged, READY converged, checks_ignored: [e2e]"
else no "N: AC6 ignored ⇒ $(nr_what) $(b_block | grep 'checks_')"; fi
n_case "$N_E2E_RED" '{"ignore_checks": ["e2e"]}'
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$N_HUMAN"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = findings ] && grep -qx 'ignored: e2e' "$C/comments.log" \
  && ok "N: AC6 an ESCALATED run's PR comment carries ignored: e2e (never silently dropped)" \
  || no "N: AC6 comment ⇒ $(nr_what) comment: $(tr '\n' '|' < "$C/comments.log")"
# a required check is never ignored: ignore_checks naming the red required ci still fails the round
n_case "$N_E2E_OK" '{"ignore_checks": ["ci"]}'; gh_row 'pr view * --json statusCheckRollup*' 0 "$(jq -c '.statusCheckRollup[0].conclusion = "FAILURE"' "$FIX/_common/core-green.json")"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -c '.required_failing')" = '["ci"]' ] && [ "$(n_side checks_ignored)" = '[]' ] \
  && ok "N: AC8 ignore_checks naming the REQUIRED ci never narrows the required set: ci still fails the round" \
  || no "N: AC8 required ignored ⇒ $(nr_what) ignored $(n_side checks_ignored)"
# AC7 — a malformed ignore_checks ignores nothing (fail toward judging): the wait gets [], the red e2e still fails the
# round, the advisory line is on stderr and in the ESCALATED comment, and no checks_ignored is reported
for n_bad in '"e2e"' '[""]' '[1]' 'null'; do
  n_case "$N_E2E_RED" "{\"ignore_checks\": $n_bad}"
  drv "$DRIVER" --start drain; n_err="$ERR"; drv "$DRIVER" --result "$N_HUMAN"
  if [ "$(printf '%s' "$OUT" | jq -r '.message')" = findings ] && grep -q '^review-heal-next-step: ignore_checks_malformed — ' <<<"$n_err" \
     && grep -q '^ignore_checks_malformed — .supervisor/config.json ignore_checks must be an array' "$C/comments.log" \
     && grep -q "^wait .*--all-checks --ignore-checks \[\] --call-max 540$" "$C/calls.log" \
     && [ "$(n_side required_failing | jq -c 'map(.name)')" = '["e2e"]' ] && ! grep -q checks_ignored < <(b_block); then
    ok "N: AC7 ignore_checks $n_bad ⇒ nothing ignored (e2e still failing), the advisory on stderr and in the comment"
  else no "N: AC7 malformed $n_bad ⇒ $(nr_what) err '${n_err:0:120}' failing $(n_side required_failing)"; fi
done
# a required AND a non-required check both probed untrusted_infra ⇒ ci_untrusted as before (non_required_check_failed
# only when EVERY untrusted blocker is non-required)
setup_case "$FIX/converged-ready"
gh_row 'pr view * --json statusCheckRollup*' 0 "$(jq -c --argjson e "$N_E2E_RED" '.statusCheckRollup += [$e]' "$FIX/_common/core-ci-red.json")"
printf '%s\n' '{"check":"ci","verdict":"untrusted_infra","reason":"zero_steps","run_id":"1001"}' \
  '{"check":"e2e","verdict":"untrusted_infra","reason":"startup_failure","run_id":"3003"}' > "$C/seq/probe.lines"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.message')" = ci_untrusted ] && grep -qx '  termination_reason: ci_untrusted' < <(b_block) \
  && ok "N: a required + a non-required untrusted blocker ⇒ ci_untrusted (unchanged), not non_required_check_failed" \
  || no "N: mixed untrusted ⇒ $(nr_what)"
# the library missing beside the driver ⇒ the whole-rollup judgement is unreadable ⇒ ESCALATED channel_unknown (fail CLOSED)
N_NOLIB="$WORK/nolib"; rm -rf "$N_NOLIB"; mkdir -p "$N_NOLIB" && cp -R "$HERE/." "$N_NOLIB/" && rm -f "$N_NOLIB/checks-rollup.sh"
setup_case "$FIX/converged-ready"; drv "$N_NOLIB/review-heal-next-step.sh" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.message')" = channel_unknown ] && grep -q 'checks-rollup.sh' "$C/comments.log" \
  && ok "N: checks-rollup.sh missing ⇒ ESCALATED channel_unknown, never READY" || no "N: no library ⇒ $(nr_what)"
rm -rf "$N_NOLIB"
# AC3 — the named-required-ready golden with NO ignore entry: the red deployment status blocks READY (the golden itself,
# with ignore_checks, stays READY converged and prints checks_ignored)
setup_case "$FIX/named-required-ready"; nr_cfg '{"auto_review": true, "required_checks": ["Unit Tests"]}'
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/named-required-ready/report-1.json"
[ "$(printf '%s' "$OUT" | jq -r '.decision // "none"')" != READY ] && [ "$(printf '%s' "$OUT" | jq -c '.required_failing')" = '["Vercel – widgets"]' ] \
  && grep -q 'checks_ignored: \["Vercel – widgets"\]' "$FIX/named-required-ready/expected.result.md" \
  && ok "N: AC3 named-required-ready with no ignore entry ⇒ not READY (the red Vercel – widgets goes to the fix round)" \
  || no "N: AC3 named control ⇒ $(nr_what)"

# --------------------------------------------------------------------------------------
# P — prose pins (automate-speed/12 AC6): every review-heal inventory row that stays in prose and names this
# test in its test cell has its rule text pinned here, literally (a q: row's anchor; an h: row's heading
# plus the first body line under it), so deleting the rule's text from its file turns this leg red. The
# table is this test's own copy — it does not read the inventory to decide what to check. A second
# check reads the inventory the other way: a prose/global row naming this test with no pin here is red
# (the inventory cannot claim a pin that does not exist). Rows homed on a driver step are pinned by the
# legs above (G/A/S/R/W/B), not here.
# --------------------------------------------------------------------------------------
echo "T: transient reads and restarts"
HEAD_GLOB='pr view * --json headRefOid'
# t_insert_fail <times> — one failing head-read row, placed after the row that answers round 1's read
t_insert_fail() {
  awk -F'\t' -v OFS='\t' -v g="$HEAD_GLOB" -v t="$1" '
    { print } $3 == g && $2 == "1" && !d { print 1, t, g, ""; d = 1 }' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
}
t_r1() { drv "$1" --start drain; drv "$1" --result-file "$FIX/fix-round-pushed/report-1.json"; drv "$1" --result-file "$FIX/fix-round-pushed/report-2.json"; }
leg_t_retry() { # <driver> — a head read that fails once right after the push does not end the drain
  setup_case "$FIX/fix-round-pushed"; t_insert_fail 1
  t_r1 "$1"
  [ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "validate findings" ] && [ ! -s "$C/comments.log" ]
}
if leg_t_retry "$DRIVER"; then ok "T: one failed head read is retried; the drain reaches round 2 with no comment"
else no "T: one failed head read ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null), comments: $(head -n 1 "$C/comments.log")"; fi
# the same failure at the very first read, and on the base / head read at start
setup_case "$FIX/fix-round-pushed"; gh_fail_once() { { sed -n 1p "$C/gh.table"; printf '1\t1\t%s\t\n' "$1"; sed '1d' "$C/gh.table"; } > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"; }
gh_fail_once 'pr view * --json baseRefName,headRefName,isCrossRepository'; drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "validate findings" ] && ok "T: one failed base / head read at start is retried" \
  || no "T: start read ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
setup_case "$FIX/fix-round-pushed"; gh_fail_once 'api graphql *'; drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "validate findings" ] && ok "T: one failed channel read through drain-gh-read.sh is retried" \
  || no "T: channel read ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# a read that keeps failing still fails CLOSED, and the comment says why
setup_case "$FIX/fix-round-pushed"; t_insert_fail '*'
printf 'HTTP 502: Bad Gateway (https://api.github.com/graphql)\nsecond line\n' > "$C/gh.stderr"
t_r1 "$DRIVER"
T_READS="$(grep -c -- '--json headRefOid' "$C/calls.log")"
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = pr_unreadable ] \
   && [ "$T_READS" = 4 ] && grep -qF 'could not read the PR head (last error: HTTP 502: Bad Gateway (https://api.github.com/graphql))' "$C/comments.log" \
   && ! grep -qF 'second line' "$C/comments.log"; then ok "T: a head read that keeps failing ends ESCALATED pr_unreadable after 3 tries, the comment naming gh's error"
else no "T: persistent failure ⇒ $(printf '%s' "$OUT" | jq -c '{decision, message}' 2>/dev/null), reads $T_READS, comment $(head -n 3 "$C/comments.log")"; fi
# #830: a run that pushed a fix then escalated, restarted over its own done: the block still reports the fix
# (the restarted run's round ordinal starts over, so its candidate id is r1-1)
T_BLOCK=""; T_DISMISS="$(sed 's/"r2-1"/"r1-1"/' "$FIX/fix-round-pushed/report-3.json")"
leg_t_restart() { # <driver> — 0 when the second run's block carries the first run's work
  setup_case "$FIX/fix-round-pushed"; t_insert_fail '*'
  t_r1 "$1"
  [ "$(printf '%s' "$OUT" | jq -r '.message')" = pr_unreadable ] || return 1
  grep -qx '  fix_cycles: 1' < <(b_block) && ! grep -q 'prior_runs' < <(b_block) || return 1
  awk -F'\t' -v g="$HEAD_GLOB" '!($1 == "1" && $3 == g)' "$C/gh.table" > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"
  drv "$1" --start drain
  [ "$(cat "$C_ROOT/.supervisor/drain-rounds/"*.json | jq -r .rounds)" = 0 ] || return 1
  drv "$1" --result "$T_DISMISS"
  [ "$(printf '%s' "$OUT" | jq -r '.decision')" = READY ] || return 1
  T_BLOCK="$(b_block)"
  grep -qx '  issues_fixed: 1' <<<"$T_BLOCK" && grep -qx '  fix_cycles: 1' <<<"$T_BLOCK" && grep -qx '  rounds: 2' <<<"$T_BLOCK" \
    && grep -qx '  iterations: 2' <<<"$T_BLOCK" && grep -qx '  findings_validated: 1' <<<"$T_BLOCK" && grep -qx '  prior_runs: 1' <<<"$T_BLOCK" \
    && [ "$(cat "$C_ROOT/.supervisor/drain-rounds/"*.json | jq -r .rounds)" = 1 ]
}
if leg_t_restart "$DRIVER"; then ok "T: a restart over a finished run carries its fix into the block, on a fresh ledger"
else no "T: restart block: $(printf '%s' "${T_BLOCK:-$OUT}" | grep -E 'decision|issues_fixed|fix_cycles|rounds:|prior_runs' | tr -s ' ' | tr '\n' ';')"; fi
printf '%s\n' "$T_BLOCK" > "$C/t.result.md"
T_SC="$(bash "$HERE/automate-helpers.sh" sidecar-check "$C/t.result.md" 2>/dev/null)"; case "$T_SC" in ok*) ok "T: a block with prior_runs passes sidecar-check" ;; *) no "T: a block with prior_runs: $T_SC" ;; esac
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$T_DISMISS"
T_BLOCK="$(b_block)"
grep -qx '  prior_runs: 2' <<<"$T_BLOCK" && grep -qx '  fix_cycles: 1' <<<"$T_BLOCK" && grep -qx '  rounds: 3' <<<"$T_BLOCK" \
  && ok "T: a third run keeps adding up" || no "T: third run: $(printf '%s' "$T_BLOCK" | grep -E 'fix_cycles|rounds:|prior_runs' | tr -s ' ' | tr '\n' ';')"

# --------------------------------------------------------------------------------------
# C — the cost profile (--cheap)
# --------------------------------------------------------------------------------------
echo "C: cost profile (--cheap)"
# B4: every instruction the no-flag legs above printed carries no model key
bad="$(jq -c 'select(has("model")) | {step, what}' "$EMITTED" 2>/dev/null | sort -u)"
[ -z "$bad" ] && ok "C: without --cheap no printed instruction carries a model key" || no "C: a no-flag instruction carries model: $bad"
leg_c() { # <driver> — 0 when the fix worker and fallback spawns carry model sonnet under --cheap and only then
  local d="$1" r=0 plain cheap side
  setup_case "$FIX/converged-ready"; drv "$d" --start drain; drv "$d" --result "$GOOD"; plain="$OUT"
  setup_case "$FIX/converged-ready"; drv "$d" --start drain --cheap; drv "$d" --result "$GOOD"; cheap="$OUT"
  if [ "$(printf '%s' "$cheap" | jq -r '.what' 2>/dev/null)" = "fix worker" ] && [ "$(printf '%s' "$cheap" | jq -r '.model // empty')" = sonnet ] \
     && [ "$(printf '%s' "$plain" | jq -r 'has("model")')" = false ] && [ "$(printf '%s' "$cheap" | jq -c 'del(.model, .marker)')" = "$(printf '%s' "$plain" | jq -c 'del(.marker)')" ]; then
    ok "C: --cheap ⇒ the fix worker spawn (printed by a no-flag --result call) carries model sonnet, nothing else differs"
  else no "C: --cheap fix worker ⇒ $(printf '%s' "$cheap" | jq -c '{what, model}' 2>/dev/null) vs plain $(printf '%s' "$plain" | jq -c '{what, model}' 2>/dev/null)"; r=1; fi
  side="$(cat "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null | jq -r '.flag_cheap // empty' 2>/dev/null)"
  [ "$side" = 1 ] && ok "C: the sidecar carries flag_cheap 1 for the run" || { no "C: sidecar flag_cheap is '$side'"; r=1; }
  drv "$d"
  [ "$RCV" = 0 ] && [ "$OUT" = "$cheap" ] && ok "C: a no-result call re-prints the --cheap fix spawn byte for byte" || { no "C: re-print ⇒ rc $RCV"; r=1; }
  setup_case "$FIX/fallback-no-review-lens"; drv "$d" --start drain; plain="$OUT"
  setup_case "$FIX/fallback-no-review-lens"; drv "$d" --start drain --cheap; cheap="$OUT"
  if [ "$(printf '%s' "$cheap" | jq -r '.what' 2>/dev/null)" = "fallback review" ] && [ "$(printf '%s' "$cheap" | jq -r '.model // empty')" = sonnet ] \
     && [ "$(printf '%s' "$plain" | jq -r 'has("model")')" = false ] && [ "$(printf '%s' "$cheap" | jq -c 'del(.model)')" = "$plain" ]; then
    ok "C: --cheap ⇒ the fallback review spawn carries model sonnet, nothing else differs"
  else no "C: --cheap fallback ⇒ $(printf '%s' "$cheap" | jq -c '{what, model}' 2>/dev/null)"; r=1; fi
  return "$r"
}
leg_c "$DRIVER" || true
# B7: an unknown cost flag is refused by the existing unknown-option error; --cheap is a --start drain flag only
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain --cheaper
[ "$RCV" = 2 ] && [ -z "$OUT" ] && grep -qxF "review-heal-next-step: unknown option '--cheaper'" <<<"$ERR" && [ ! -e "$C_ROOT/.supervisor" ] \
  && ok "C: --cheaper ⇒ exit 2 unknown option, nothing printed or written" || no "C: --cheaper ⇒ rc $RCV stderr '${ERR:0:100}'"
drv "$DRIVER" --cheap
[ "$RCV" = 2 ] && [ -z "$OUT" ] && grep -qF 'drain flags are taken by --start drain only' <<<"$ERR" && [ ! -e "$C_ROOT/.supervisor" ] \
  && ok "C: --cheap without --start drain ⇒ exit 2, nothing written" || no "C: --cheap alone ⇒ rc $RCV stderr '${ERR:0:100}'"
# the executor prose that passes the key on — one literal per surface (path relative to the plugin root)
CHEAP_PINS="$(cat <<'CHEAP_PINS_EOF'
skills/review-heal/SKILL.md	    model: @ALIAS@,                 # only under /review-pr --cheap (the reviewer); omit the key otherwise
skills/review-heal/SKILL.md	    model: @ALIAS@,                 # only under /review-pr --cheap (the fix worker); omit the key otherwise
skills/review-heal/SKILL.md	`--cheap` is N/A on the `lens-run.sh` path (a Bash shell-out, not a Task spawn).
skills/review-heal/SKILL.md	`--no-auto-postmortem`, `--postmortem-churn-threshold`, `--cheap`), then one awaited Bash call
skills/review-heal/SKILL.md	**Cost profile.** When the `fix worker` instruction carries `model` (`/review-pr --cheap`), pass it as the Task call's `model`
skills/review-heal/fallback-review.md	passing the instruction's `model` to every Task call this seat makes when the instruction carries one (`/review-pr --cheap`); the `lens-run.sh` path ignores it
commands/review-pr.md	| `--cheap` | No | off | Cost profile for BOTH loops
docs/result-schemas/review-heal-next-step.md	[--postmortem-churn-threshold N] [--cheap]
docs/ARCHITECTURE_CONTRACTS.md	A second entry point, `/review-pr --cheap`, covers the three `review-pr-*` rows
docs/ARCHITECTURE_CONTRACTS.md	| review-pr-reviewer (code-reviewer, default `/review-pr` loop) | inherit | **sonnet** under `/review-pr --cheap`
docs/ARCHITECTURE_CONTRACTS.md	| review-pr-fix-worker (general-purpose, default loop and `--until-mergeable` drain) | inherit | **sonnet** under `/review-pr --cheap`
docs/ARCHITECTURE_CONTRACTS.md	| review-pr-fallback-review (code-reviewer, the drain's Earned Fallback Review) | inherit | **sonnet** under `/review-pr --cheap`
CHEAP_PINS_EOF
)"
CHEAP_ALIAS='"sonnet"'   # the one model-alias literal of the pins (@ALIAS@ above)
cheap_pins_missing() { # <plugin root>
  local f lit
  while IFS='	' read -r f lit; do
    [ -n "$f" ] || continue
    lit="${lit//@ALIAS@/$CHEAP_ALIAS}"
    grep -qF -- "$lit" "$1/$f" 2>/dev/null || printf '%s: %s\n' "$f" "$lit"
  done <<<"$CHEAP_PINS"
}
miss="$(cheap_pins_missing "$REPO/loomwright")"
[ -z "$miss" ] && ok "C: all $(printf '%s\n' "$CHEAP_PINS" | grep -c .) --cheap prose pins present" || no "C: --cheap prose missing — $(printf '%s' "$miss" | head -n 3 | tr '\n' '|')"
# mutation control: the default loop's reviewer model line deleted from a scratch copy turns the pin red
d="$WORK/cheap-mut"; rm -rf "$d"; mkdir -p "$d"; cp -R "$REPO/loomwright/skills" "$REPO/loomwright/commands" "$REPO/loomwright/docs" "$d/"
grep -vF -- '# only under /review-pr --cheap (the reviewer)' "$REPO/loomwright/skills/review-heal/SKILL.md" > "$d/skills/review-heal/SKILL.md"
if [ ! -s "$d/skills/review-heal/SKILL.md" ] || cmp -s "$REPO/loomwright/skills/review-heal/SKILL.md" "$d/skills/review-heal/SKILL.md"; then
  no "C mutation: the reviewer-line mutant is empty or unchanged"
elif [ -n "$(cheap_pins_missing "$d")" ]; then ok "C mutation: deleting the default loop's reviewer model line turns the pin red"
else no "C mutation: deleting the default loop's reviewer model line left the pin green"; fi

echo "K: the PR claim (pr-claim.sh take / renew / assert / release)"
# drive_case <case> [claim.tsv row…] — the case's drive, in scope through the pr-claim.sh stand-in (no row ⇒ a
# free PR whose session carries the holder); K_EXTRA is appended to the `--start drain` call
drive_case() {
  local cd_="$FIX/$1" line args r; shift
  setup_case "$cd_" || return 1
  : > "$C/claim.tsv"; for r in "$@"; do printf '%s\n' "$r" >> "$C/claim.tsv"; done
  # shellcheck disable=SC2034  # CASE is read by the eval'd call line
  CASE="$cd_"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "call: "*) ;; *) continue ;; esac
    args="${line#call: }"
    case "$args" in "--start drain"*) args="$args ${K_EXTRA:-}" ;; esac
    eval "drv \"\$DRIVER\" $args"
  done < "$cd_/drive"
}
claim_n() { grep -cE "	$1( |\$)" "$C/claim.log"; }   # calls of one pr-claim.sh subcommand in this case
k_field() { jq -r --arg k "$1" '.[$k] // empty' <<<"$OUT" 2>/dev/null; }
k_block() { cat "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null; }
# release on EVERY terminal path the run took the claim on (READY, the ESCALATED sites), exactly once
for kc in converged-ready fix-round-pushed bound-hit-escalated ci-untrusted-escalated fix-floor-invalid-escalated sub-floor-converged-ready; do
  drive_case "$kc"
  if [ "$(claim_n take)" = 1 ] && [ "$(claim_n release)" = 1 ] && [ "$(k_field do)" = done ] && grep -qx '  claim: held' <<<"$(k_block)"; then
    ok "K: $kc in scope ⇒ take once, $(k_field decision) $(k_field termination_reason), release exactly once, claim: held"
  else no "K: $kc ⇒ take $(claim_n take) release $(claim_n release) do $(k_field do) block claim '$(k_block | grep '^  claim:')'"; fi
done
# --claim-outer: the caller holds the claim — take (renews ours) but never release, claim: outer
for kc in converged-ready bound-hit-escalated; do
  K_EXTRA="--claim-outer --claim-holder loomwright@test/golden" drive_case "$kc"
  if [ "$(claim_n take)" = 1 ] && [ "$(claim_n release)" = 0 ] && grep -qx '  claim: outer' <<<"$(k_block)" \
     && [ "$(jq -r '.flag_claim_outer' "$C_ROOT"/.supervisor/review-heal/*.next-step.json)" = 1 ]; then
    ok "K: $kc --claim-outer ⇒ no release, claim: outer, the flag persisted in the sidecar"
  else no "K: $kc --claim-outer ⇒ take $(claim_n take) release $(claim_n release) claim '$(k_block | grep '^  claim:')'"; fi
done
# the run holds nothing on the claimed / claim_unreadable / claim_holder_not_in_session exits: no release
for kc in claimed-escalated claim-unreadable-escalated claim-holder-not-in-session; do
  if [ -f "$FIX/$kc/expected.claim" ] && ! grep -q '	release ' "$FIX/$kc/expected.claim"; then ok "K: $kc releases nothing (the run holds nothing)"
  else no "K: $kc's claim log carries a release"; fi
done
# renew: a full renew right before the fix spawn (one per spawn), renew-if-due on every advancing call only
drive_case fix-round-pushed
if [ "$(claim_n renew)" = 1 ] && [ "$(claim_n renew-if-due)" = 3 ]; then
  ok "K: fix-round-pushed ⇒ one full renew (its one fix spawn) and renew-if-due on each of the 3 --result calls"
else no "K: fix-round-pushed ⇒ renew $(claim_n renew) renew-if-due $(claim_n renew-if-due)"; fi
before="$(cksum < "$C/claim.log")"; drv "$DRIVER"; drv "$DRIVER"
[ "$(cksum < "$C/claim.log")" = "$before" ] && ok "K: a no-result re-print makes no claim call" || no "K: a re-print called pr-claim.sh"
# the fix worker's push list: refold, the pre-push assert, the plain push — no LOOMWRIGHT_CLAIM_HOLDER= prefix
setup_case "$FIX/converged-ready"; : > "$C/claim.tsv"
DRV_CLAIM_HOLDER=loomwright@test/k drv "$DRIVER" --start drain; DRV_CLAIM_HOLDER=loomwright@test/k drv "$DRIVER" --result "$GOOD"
KPUSH="$(jq -c '.push' <<<"$OUT" 2>/dev/null)"
if [ "$(jq -r '.what' <<<"$OUT")" = "fix worker" ] \
   && [ "$KPUSH" = "$(jq -cn --arg r "bash $HERE/release-refold.sh" --arg a "bash $HERE/adapters/pr-claim.sh assert $PR" '[$r, $a, "git push origin HEAD:feature/widget-config"]')" ] \
   && grep -qF 'claim_lost — <the assert line>' <<<"$(k_field then)"; then
  ok "K: in scope the fix worker's push list is refold, pr-claim.sh assert, the plain push (and then: names claim_lost)"
else no "K: in-scope push list $KPUSH"; fi
# the worker's assert refused ⇒ ESCALATED claim_lost, no ESCALATED PR comment, released once
DRV_CLAIM_HOLDER=loomwright@test/k drv "$DRIVER" --result '{"pushed": false, "push_failed": "claim_lost — held holder=other-bot@studio/pr-dev kind=other lease_until=2026-11-29T13:00:00Z"}'
if [ "$(k_field termination_reason)" = claim_lost ] && grep -qx '  claim: lost' <<<"$(k_block)" && [ "$(claim_n release)" = 1 ] \
   && ! grep -q 'review-heal drain ESCALATED' "$C/comments.log" && grep -q '^claim_lost — held holder=other-bot' <<<"$(k_field message)"; then
  ok "K: a push_failed claim_lost report ⇒ ESCALATED claim_lost, no ESCALATED comment, released once"
else no "K: push_failed claim_lost ⇒ $(jq -c '{termination_reason, message}' <<<"$OUT" 2>/dev/null) release $(claim_n release)"; fi
# the no-prefix / admit-rule leg: the guard's admit rule (session env == live holder), ONE test-local copy
guard_admits() { [ -n "$1" ] && [ "$1" = "$2" ]; }   # <session env holder> <live holder>
live="$(awk -F'\t' '$2 ~ /^take / {print $1; exit}' "$C/claim.log")"
kbad=""
K_PREFIX_RE='LOOMWRIGHT_CLAIM_HOLDER=[^[:space:]`"]*[[:space:]]+(git|gh|bash|claude|env|sh)[[:space:]]'
grep -hE "$K_PREFIX_RE" "$C/last.out" "$EMITTED" >/dev/null 2>&1 && kbad="$kbad emitted-prefix"
while IFS= read -r cmd; do
  [ -n "$cmd" ] || continue
  case "$cmd" in *LOOMWRIGHT_CLAIM_HOLDER=*) kbad="$kbad prefixed:$cmd" ;; esac
  guard_admits loomwright@test/k "$live" || kbad="$kbad refused:$cmd"
  guard_admits loomwright@other/k "$live" && kbad="$kbad other-admitted:$cmd"
done < <(jq -r '.push[]' <<<"$(grep -h '"what":"fix worker"' "$EMITTED" | tail -n 1)")
for kc in converged-ready; do
  setup_case "$FIX/$kc"; : > "$C/claim.tsv"; : > "$C/ghenv.log"
  DRV_CLAIM_HOLDER=loomwright@test/k RH_GH_ENV_LOG="$C/ghenv.log" drv "$DRIVER" --start drain
  DRV_CLAIM_HOLDER=loomwright@test/k RH_GH_ENV_LOG="$C/ghenv.log" drv "$DRIVER" --result-file "$FIX/$kc/report-1.json"
  live="$(awk -F'\t' '$2 ~ /^take / {print $1; exit}' "$C/claim.log")"
  grep -q '	pr comment ' "$C/ghenv.log" || kbad="$kbad no-comment-write-seen"
  while IFS='	' read -r env_ call_; do
    guard_admits "$env_" "$live" || kbad="$kbad refused-child:$call_"
    guard_admits loomwright@other/k "$live" && kbad="$kbad other-admitted-child"
  done < <(grep '	pr comment ' "$C/ghenv.log")
  [ "$live" = loomwright@test/k ] || kbad="$kbad live-holder:$live"
  grep -q . < <(awk -F'\t' '$1 != "loomwright@test/k" && $2 !~ /^(scope|holder|session-check) /' "$C/claim.log") && kbad="$kbad claim-child-env"
done
[ -z "$kbad" ] && ok "K: no emitted command carries a LOOMWRIGHT_CLAIM_HOLDER= prefix; the admit rule admits every write from the holder's session and refuses another holder's" \
  || no "K: no-prefix / admit rule:$kbad"
# a plain push failure (a publish-guard deny, a rejected push) ⇒ ESCALATED with escalation_cause push_failed — the
# precise cause /automate's resume keys its push retry on; a write-seat failure (no push was ever attempted) stays
# `other`, and so does a refold refusal
for kp in "push_failed|finalize_publish_guard: denied — children_unsettled" "other|write_seat_failed:provider_unavailable — no seat" \
          "other|write_seat_tampered — HEAD moved"; do
  setup_case "$FIX/converged-ready"
  drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
  drv "$DRIVER" --result "$(jq -cn --arg p "${kp#*|}" '{pushed: false, push_failed: $p}')"
  if grep -qx "  escalation_cause: ${kp%%|*}" <<<"$(k_block)" && grep -qx '  decision: ESCALATED' <<<"$(k_block)"; then
    ok "PF: push_failed '${kp#*|}' ⇒ ESCALATED, escalation_cause ${kp%%|*}"
  else no "PF: push_failed '${kp#*|}' ⇒ $(grep -E '^  (decision|escalation_cause):' <<<"$(k_block)" | tr '\n' ' ') (want ${kp%%|*})"; fi
done
# F — a fix worker that STOPPED without pushing (run automate-2026-12-09-005520 L1, PR #1130: the worker left
# its edit uncommitted and stopped; the lead then waited for its push with no bound). The report
# `{"pushed": false, "worker_stopped": …}` with the PR head unmoved is a failed fix: the driver re-prints the
# same fix-worker spawn ONCE (attempt 2), and a second stop ends the drain ESCALATED fix_worker_no_push
# (cause other, the worker's last line in the comment). A failure the worker REPORTED is never retried.
FW_STOP='{"pushed": false, "worker_stopped": "Three tests are still running, and the background wait will report when they finish."}'
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
fw_first="$OUT"
if [ "$(k_field what)" = "fix worker" ] && jq -e '.marker | startswith("loomwright-fix-worker: ")' <<<"$OUT" >/dev/null 2>&1 \
   && grep -q 'worker_stopped' < <(jq -r .then <<<"$OUT") && grep -qi 'foreground' < <(jq -r .then <<<"$OUT"); then
  ok "F: the fix-worker spawn carries the hook's marker line and its then: names the foreground run and the worker_stopped report"
else no "F: fix spawn marker / then ⇒ $(jq -c '{what, marker, then}' <<<"$OUT" 2>/dev/null)"; fi
drv "$DRIVER" --result "$(jq -c '. + {attempt: 1}' <<<"$FW_STOP")"
if [ "$RCV" = 0 ] && [ "$(k_field what)" = "fix worker" ] && [ "$(k_field attempt)" = 2 ] \
   && [ "$(jq -c 'del(.attempt, .then)' <<<"$OUT")" = "$(jq -c 'del(.attempt, .then)' <<<"$fw_first")" ]; then
  ok "F: a first worker_stopped with the head unmoved ⇒ the SAME fix-worker spawn again, attempt 2"
else no "F: first worker_stopped ⇒ rc $RCV $(jq -c '{do, what, attempt}' <<<"$OUT" 2>/dev/null) $ERR"; fi
drv "$DRIVER" --result "$(jq -c '. + {attempt: 1, worker_stopped: "a different last line"}' <<<"$FW_STOP")"
[ "$RCV" = 2 ] && [ -z "$OUT" ] && grep -q 'attempt' <<<"$ERR" && ok "F: a report for attempt 1 while attempt 2 is pending is refused (exit 2, nothing written)" \
  || no "F: stale-attempt report ⇒ rc $RCV $ERR"
drv "$DRIVER" --result "$(jq -c '. + {attempt: 2}' <<<"$FW_STOP")"
if [ "$(k_field do)" = done ] && [ "$(k_field decision)" = ESCALATED ] && [ "$(k_field message)" = fix_worker_no_push ] \
   && grep -qx '  escalation_cause: other' <<<"$(k_block)" && grep -q 'fix_worker_no_push' "$C/comments.log" \
   && grep -q 'background wait will report' "$C/comments.log"; then
  ok "F: a second stop without a push ⇒ ESCALATED fix_worker_no_push, cause other, the worker's last line in the comment — no third spawn"
else no "F: second worker_stopped ⇒ $(jq -c '{do, decision, message}' <<<"$OUT" 2>/dev/null) cause '$(grep '^  escalation_cause:' <<<"$(k_block)")'"; fi
# the retry is per spawn: a stop, a retry that pushes, then the next round's fix worker stops — it gets its own
# one retry (attempt 2 again), never an ESCALATED carried over from the earlier spawn
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
drv "$DRIVER" --result "$FW_STOP"
drv "$DRIVER" --result '{"pushed": true, "pushed_sha": "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", "self_review": "self_review: ordering — clean"}'
fw_r2="$(k_field what)/$(k_field round)"
[ "$(k_field what)" = "validate findings" ] && drv "$DRIVER" --result "${GOOD//r1-1/r2-1}"
if [ "$fw_r2" = "validate findings/2" ] && [ "$(k_field what)" = "fix worker" ] && [ -z "$(k_field attempt)" ]; then
  drv "$DRIVER" --result "$FW_STOP"
  [ "$(k_field what)" = "fix worker" ] && [ "$(k_field attempt)" = 2 ] \
    && ok "F: a retried worker that pushes resets the count — the next round's stopped worker gets its own retry" \
    || no "F: next-round stop ⇒ $(jq -c '{do, what, attempt, message}' <<<"$OUT" 2>/dev/null) $ERR"
else no "F: pushed retry ⇒ round-2 '$fw_r2' then $(jq -c '{do, what, attempt}' <<<"$OUT" 2>/dev/null) $ERR"; fi
# the head MOVED although the worker reports it stopped without pushing: never guessed — ESCALATED at once
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
printf '0\t*\tpr view * --json headRefOid\t@../_common/head-b.json\n' | cat - "$C/gh.table" > "$C/gh.table.new" && mv "$C/gh.table.new" "$C/gh.table"
drv "$DRIVER" --result "$FW_STOP"
[ "$(k_field decision)" = ESCALATED ] && [ "$(k_field message)" = fix_worker_unreported_push ] \
  && ok "F: worker_stopped but the PR head moved ⇒ ESCALATED fix_worker_unreported_push, no retry" \
  || no "F: moved head ⇒ $(jq -c '{do, what, decision, message}' <<<"$OUT" 2>/dev/null) $ERR"
# the PR head UNREADABLE while a worker_stopped report is taken: fail CLOSED, ESCALATED pr_unreadable (the read is
# retried first, as every PR read is), never a retry spawn
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
printf '1\t*\tpr view * --json headRefOid\t\n' | cat - "$C/gh.table" > "$C/gh.table.new" && mv "$C/gh.table.new" "$C/gh.table"
drv "$DRIVER" --result "$FW_STOP"
[ "$(k_field decision)" = ESCALATED ] && [ "$(k_field message)" = pr_unreadable ] \
  && grep -q 'stopped without a push report and gh pr view could not read the PR head' "$C/comments.log" \
  && ok "F: worker_stopped with the PR head unreadable ⇒ ESCALATED pr_unreadable, no retry spawn" \
  || no "F: unreadable head ⇒ $(jq -c '{do, what, decision, message}' <<<"$OUT" 2>/dev/null) $ERR"
# a REPORTED failure is terminal: push_failed ⇒ ESCALATED with no second fix spawn, and re-sending it changes nothing
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
drv "$DRIVER" --result '{"pushed": false, "push_failed": "remote rejected"}'
fw_n="$(grep -c '"what":"fix worker"' "$C/last.out")"
drv "$DRIVER" --result '{"pushed": false, "push_failed": "remote rejected"}'
if grep -qx '  decision: ESCALATED' <<<"$(k_block)" && [ "$fw_n" = 0 ] && ! grep -q '"what":"fix worker"' "$C/last.out"; then
  ok "F: a worker that REPORTS failure (push_failed) is not retried — ESCALATED, no further fix spawn"
else no "F: push_failed ⇒ block '$(grep '^  decision:' <<<"$(k_block)")' later spawn: $(cat "$C/last.out")"; fi
# report validation: worker_stopped must be one non-empty line
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
s1="$(snapshot)"
drv "$DRIVER" --result '{"pushed": false, "worker_stopped": ""}'
[ "$RCV" = 2 ] && [ -z "$OUT" ] && [ "$(snapshot)" = "$s1" ] && ok "F: an empty worker_stopped is refused, nothing written" \
  || no "F: empty worker_stopped ⇒ rc $RCV $ERR"
# renew answering expired (11): retaken ⇒ the spawn prints; retake refused ⇒ claim_lost before the spawn
setup_case "$FIX/converged-ready"; printf 'renew\t11\texpired holder=loomwright@test/golden\n' > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
[ "$(k_field what)" = "fix worker" ] && [ "$(claim_n take)" = 2 ] && ok "K: renew expired, retake taken ⇒ the fix spawn prints" \
  || no "K: renew expired + retake ⇒ $(jq -c '{do, what, termination_reason}' <<<"$OUT" 2>/dev/null)"
setup_case "$FIX/converged-ready"
printf 'renew\t11\tnot_held holder=loomwright@test/golden\ntake\t0\ttaken holder=loomwright@test/golden\ntake\t10\theld holder=other-bot@studio/pr-dev kind=other\n' > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
[ "$(k_field termination_reason)" = claim_lost ] && ! grep -q '"what":"fix worker"' "$C/last.out" && [ "$(claim_n release)" = 1 ] \
  && ok "K: renew not_held, retake held ⇒ ESCALATED claim_lost before the spawn, released once" \
  || no "K: renew not_held + refused retake ⇒ $(jq -c '{do, what, termination_reason}' <<<"$OUT" 2>/dev/null)"
# renew-if-due held by another on an advancing call ⇒ claim_lost
setup_case "$FIX/converged-ready"; printf 'renew-if-due\t10\theld holder=other-bot@studio/pr-dev kind=other\n' > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(k_field termination_reason)" = claim_lost ] && ok "K: renew-if-due answering held ⇒ ESCALATED claim_lost" \
  || no "K: renew-if-due held ⇒ $(jq -c '{do, termination_reason}' <<<"$OUT" 2>/dev/null)"
# claim_holder_not_in_session with the REAL pr-claim.sh, acme in scope: env unset, env mismatch, an invalid holder —
# ESCALATED before any claim read or write: no gh call at all (no marker POST, no PR comment)
for kv in "unset||" "mismatch|loomwright@b/y|--claim-holder loomwright@a/x" "invalid||--claim-holder other-bot@x/y"; do
  kl="${kv%%|*}"; kr="${kv#*|}"; kh="${kr%%|*}"; kf="${kr#*|}"
  setup_case "$FIX/converged-ready"
  # shellcheck disable=SC2086
  DRV_CLAIM_OWNERS=acme DRV_CLAIM_HOLDER="$kh" drv "$DRIVER" --start drain $kf
  if [ "$(k_field termination_reason)" = claim_holder_not_in_session ] && [ ! -s "$C/calls.log" ] && [ ! -s "$C/comments.log" ] \
     && grep -qx '  claim: holder_not_in_session' <<<"$(k_block)" && grep -qF 'LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/<label>' <<<"$(k_field message)" \
     && grep -qF 'dispatch-pr-review.sh' <<<"$(k_field message)"; then
    ok "K: real pr-claim.sh, holder $kl ⇒ ESCALATED claim_holder_not_in_session, no gh call, the message names the fix"
  else no "K: holder $kl ⇒ $(jq -c '{termination_reason, message}' <<<"$OUT" 2>/dev/null) gh calls $(grep -c . "$C/calls.log")"; fi
done
[ "$(jq -r '.flag_claim_holder' "$C_ROOT"/.supervisor/review-heal/*.next-step.json)" = other-bot@x/y ] \
  && ok "K: --claim-holder persists in the sidecar (flag_claim_holder)" || no "K: flag_claim_holder not persisted"
# fail CLOSED on the claim prelude: a scope / holder / session-check / take answer with an exit code the
# contract does not name, or no line where one is owed, ends the run ESCALATED claim_unreadable — never an
# unclaimed drain. <label>|<claim.tsv row>|<expected take calls>|<expected release calls>
for kv in "scope-empty|scope	0	|0|0" "scope-rc126|scope	126	permission denied|0|0" \
          "holder-empty|holder	0	|0|0" "holder-rc127|holder	127	|0|0" \
          "session-check-rc1|session-check	1	denied|0|0" \
          "take-rc3|take	3	what|1|0" "take-empty|take	0	|1|1"; do
  kl="${kv%%|*}"; kr="${kv#*|}"; krow="${kr%%|*}"; kr="${kr#*|}"; kt="${kr%%|*}"; krel="${kr#*|}"
  drive_case claim-unreadable-escalated "$krow"
  if [ "$(k_field termination_reason)" = claim_unreadable ] && [ "$(k_field decision)" = ESCALATED ] \
     && grep -qx '  claim: unreadable' <<<"$(k_block)" && [ "$(claim_n take)" = "$kt" ] && [ "$(claim_n release)" = "$krel" ] \
     && [ ! -s "$C/comments.log" ] && grep -q '^claim_unreadable — ' <<<"$(k_field message)"; then
    ok "K: claim prelude $kl ⇒ ESCALATED claim_unreadable (fail CLOSED), take $kt, release $krel, no PR comment"
  else no "K: claim prelude $kl ⇒ $(jq -c '{decision, termination_reason, message}' <<<"$OUT" 2>/dev/null) take $(claim_n take) release $(claim_n release)"; fi
done
# the run's holder is resolved once and stored; --claim-holder alone (no --start drain) is refused
setup_case "$FIX/converged-ready"; : > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(claim_n holder)" = 1 ] && [ "$(jq -r '.claim_holder' "$C_ROOT"/.supervisor/review-heal/*.next-step.json)" = loomwright@test/golden ] \
  && ok "K: the holder is resolved once per run and stored in the sidecar" || no "K: holder resolved $(claim_n holder) times"
drv "$DRIVER" --claim-outer
[ "$RCV" = 2 ] && grep -qF 'drain flags are taken by --start drain only' <<<"$ERR" && ok "K: --claim-outer without --start drain ⇒ exit 2" \
  || no "K: --claim-outer alone ⇒ rc $RCV"
# the result blocks carrying `claim` pass sidecar-check (v2 here; v1 in test-automate-trail.d)
case "$(bash "$HERE/automate-helpers.sh" sidecar-check "$(ls "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md | head -n 1)" 2>/dev/null)" in
  ok*) ok "K: an in-scope block (claim: held) passes sidecar-check" ;; *) no "K: an in-scope block fails sidecar-check" ;; esac
# a NEW run over a finished in-scope one never inherits the finished run's holder: `holder` and
# `session-check` answer through the REAL pr-claim.sh (neither makes a GitHub call), the rest through the stub
K_REALCHK="$WORK/claim-realchk"
printf '#!/usr/bin/env bash\ncase "$1" in holder|session-check)\n  printf "%%s\\t%%s\\n" "${LOOMWRIGHT_CLAIM_HOLDER:-unset}" "$*" >> "$RH_CLAIM_LOG"\n  exec bash %q "$@" ;;\nesac\nexec "$K_STUB" "$@"\n' \
  "$HERE/adapters/pr-claim.sh" > "$K_REALCHK"; chmod +x "$K_REALCHK"
k_new_run() { # <run-2 session holder or empty> [run-2 drain flags…] — run 1 as loomwright@test/A, finished; then run 2
  local h2="$1"; shift
  setup_case "$FIX/converged-ready"; : > "$C/claim.tsv"
  K_STUB="$C_BIN/claim" DRV_CLAIM_CMD="$K_REALCHK" DRV_CLAIM_HOLDER=loomwright@test/A drv "$DRIVER" --start drain
  K_STUB="$C_BIN/claim" DRV_CLAIM_CMD="$K_REALCHK" DRV_CLAIM_HOLDER=loomwright@test/A drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
  K_RUN1="$(k_field do)"
  K_STUB="$C_BIN/claim" DRV_CLAIM_CMD="$K_REALCHK" DRV_CLAIM_HOLDER="$h2" drv "$DRIVER" --start drain "$@"
}
k_takes() { awk -F'\t' '$2 ~ /^take / {print $1}' "$C/claim.log" | tr '\n' ' '; }
k_new_run loomwright@test/B --claim-holder loomwright@test/B
if [ "$K_RUN1" = done ] && [ "$(k_takes)" = "loomwright@test/A loomwright@test/B " ] \
   && [ "$(jq -r '.claim_holder' "$C_ROOT"/.supervisor/review-heal/*.next-step.json)" = loomwright@test/B ] \
   && [ "$(k_field termination_reason)" != claim_holder_not_in_session ]; then
  ok "K: a new run (session + --claim-holder B) over a finished run of A takes as B, never as A"
else no "K: new run as B over A ⇒ run1 $K_RUN1 takes '$(k_takes)' $(jq -c '{do, termination_reason, message}' <<<"$OUT" 2>/dev/null)"; fi
k_new_run ""
if [ "$K_RUN1" = done ] && [ "$(k_takes)" = "loomwright@test/A " ] && [ "$(k_field termination_reason)" = claim_holder_not_in_session ] \
   && [ "$(claim_n release)" = 1 ]; then
  ok "K: a new run with no session holder over a finished run of A ⇒ claim_holder_not_in_session, no take (never the stale A)"
else no "K: new run, env unset, over A ⇒ run1 $K_RUN1 takes '$(k_takes)' $(jq -c '{do, termination_reason}' <<<"$OUT" 2>/dev/null)"; fi
# the postmortem tail's precondition: a run that opened no drain round (a start refusal) requests no postmortem
# and makes no dispatcher call, whatever its decision; a run that opened a round keeps the churn gate unchanged.
# side.log carries one `postmortem <argv>` line per dispatcher call (RH_POSTMORTEM_CMD's recorder).
pm_calls() { grep -c '^postmortem ' "$C/side.log"; }
drive_case claim-holder-not-in-session "session-check	13	session_mismatch session=unset holder=loomwright@test/golden"
if [ "$(k_field decision)" = ESCALATED ] && [ "$(k_field termination_reason)" = claim_holder_not_in_session ] \
   && grep -qx '  rounds: 0' <<<"$(k_block)" && grep -qx '  postmortem_dispatched: false' <<<"$(k_block)" && [ "$(pm_calls)" = 0 ]; then
  ok "PM: a round-0 claim_holder_not_in_session escalation ⇒ postmortem_dispatched: false, no dispatcher call"
else no "PM: round-0 claim_holder_not_in_session ⇒ $(k_block | grep -E '^  (rounds|postmortem_dispatched):' | tr -d '\n') dispatcher calls $(pm_calls)"; fi
# a refusal on a NEW run over a finished one that carries fix cycles past the bar still dispatches nothing
drive_case fix-round-pushed; pm_before="$(pm_calls)"; pm_run1="$(k_field do)"
printf 'session-check\t13\tsession_mismatch session=unset holder=loomwright@test/golden\n' >> "$C/claim.tsv"
drv "$DRIVER" --start drain --postmortem-churn-threshold 0
if [ "$pm_run1" = done ] && [ "$pm_before" = 1 ] && [ "$(k_field termination_reason)" = claim_holder_not_in_session ] \
   && grep -qx '  fix_cycles: 1' <<<"$(k_block)" && grep -qx '  postmortem_dispatched: false' <<<"$(k_block)" && [ "$(pm_calls)" = 1 ]; then
  ok "PM: a refused new run carrying fix_cycles 1 > threshold 0 ⇒ postmortem_dispatched: false, no new dispatcher call"
else no "PM: carried-work refusal ⇒ run1 $pm_run1 calls before $pm_before after $(pm_calls) $(k_block | grep -E '^  (fix_cycles|postmortem_dispatched):' | tr -d '\n')"; fi
# controls: an ESCALATED run that opened a round still dispatches — churned (a fix cycle, bound hit) and 0-fix
for pc in bound-hit-escalated ci-untrusted-escalated; do
  drive_case "$pc"
  if [ "$(k_field decision)" = ESCALATED ] && grep -qx '  postmortem_dispatched: true' <<<"$(k_block)" \
     && [ "$(pm_calls)" = 1 ] && grep -q '^postmortem .* --decision ESCALATED ' "$C/side.log"; then
    ok "PM: control $pc (a round opened, ESCALATED $(k_field termination_reason)) ⇒ postmortem_dispatched: true, one dispatcher call"
  else no "PM: control $pc ⇒ $(k_block | grep '^  postmortem_dispatched:') dispatcher calls $(pm_calls)"; fi
done
# prompt lint (B4 / C1): the fix-worker pre-push assert sentence, the default loop's five calls, no command prefix
CLAIM_ASSERT_SENTENCE='CLAIM: immediately before the push run `bash <plugin root>/scripts/adapters/pr-claim.sh assert <pr_url>`; on a non-zero exit do NOT push — answer `{"pushed": false, "push_failed": "claim_lost — <the assert line>"}`.'
CLAIM_FAIL_CLOSED_SENTENCE='A `pr-claim.sh` scope, holder, session-check or take call that is denied, exits with a code not named here, or prints nothing where it owes a line ends the run `ESCALATED` `claim_unreadable` (fail CLOSED) — never an unclaimed loop.'
claim_lint() { # <plugin root> — prints each violation
  local sk="$1/skills/review-heal/SKILL.md" u4 dl c
  u4="$(awk '/^### Step U4 /{f=1} /^### Termination-only severity floor/{f=0} f' "$sk")"
  dl="$(awk '/^## Step 1 /{f=1} /^## Step 3 /{f=0} f' "$sk")"
  grep -qF -- "$CLAIM_ASSERT_SENTENCE" <<<"$u4" || echo "U4 fix-worker prompt lacks the assert sentence"
  grep -qF -- "$CLAIM_ASSERT_SENTENCE" <<<"$dl" || echo "default-loop fix-worker prompt lacks the assert sentence"
  for c in scope holder session-check take renew-if-due release; do
    grep -qF -- "pr-claim.sh $c" <<<"$dl" || echo "default loop lacks pr-claim.sh $c"
  done
  grep -qF -- "$CLAIM_FAIL_CLOSED_SENTENCE" <<<"$dl" || echo "default loop lacks the claim fail-CLOSED sentence"
  grep -qE '^ +termination_reason = claim_lost$' <<<"$dl" || echo "default loop's renew-if-due branch lacks an explicit termination_reason = claim_lost"
  grep -nE "$K_PREFIX_RE" \
    "$1"/skills/review-heal/*.md "$1/agents/review-pr.md" "$1/commands/review-pr.md" 2>/dev/null | sed 's/^/prefix: /'
}
kl="$(claim_lint "$REPO/loomwright")"
[ -z "$kl" ] && ok "K: prompt lint — the assert sentence in both fix-worker prompts, the default loop's claim calls, no LOOMWRIGHT_CLAIM_HOLDER= command prefix" \
  || no "K: prompt lint — $(printf '%s' "$kl" | tr '\n' '|')"
d="$WORK/claim-mut"; rm -rf "$d"; mkdir -p "$d"; cp -R "$REPO/loomwright/skills" "$REPO/loomwright/commands" "$REPO/loomwright/agents" "$d/"
sed 's#^\(.*\)git push origin HEAD:<head_ref> (REGULAR#\1LOOMWRIGHT_CLAIM_HOLDER=x git push origin HEAD:<head_ref> (REGULAR#' "$REPO/loomwright/skills/review-heal/SKILL.md" > "$d/skills/review-heal/SKILL.md"
if cmp -s "$REPO/loomwright/skills/review-heal/SKILL.md" "$d/skills/review-heal/SKILL.md"; then no "K mutation: the prefix mutant is unchanged"
elif grep -q '^prefix: ' <<<"$(claim_lint "$d")"; then ok "K mutation: a LOOMWRIGHT_CLAIM_HOLDER= push prefix in the skill turns the lint red"
else no "K mutation: a LOOMWRIGHT_CLAIM_HOLDER= push prefix left the lint green"; fi
awk '/^## Step 1 /{f=1} /^## Step 3 /{f=0} !(f && /pr-claim\.sh renew-if-due/)' "$REPO/loomwright/skills/review-heal/SKILL.md" > "$d/skills/review-heal/SKILL.md"
if grep -q 'lacks pr-claim.sh renew-if-due' <<<"$(claim_lint "$d")"; then ok "K mutation: deleting the default loop's renew-if-due line turns the lint red"
else no "K mutation: deleting the default loop's renew-if-due line left the lint green"; fi
sed 's/ or prints nothing where it owes a line ends the run / ends the run /' "$REPO/loomwright/skills/review-heal/SKILL.md" > "$d/skills/review-heal/SKILL.md"
if cmp -s "$REPO/loomwright/skills/review-heal/SKILL.md" "$d/skills/review-heal/SKILL.md"; then no "K mutation: the fail-CLOSED mutant is unchanged"
elif grep -q 'lacks the claim fail-CLOSED sentence' <<<"$(claim_lint "$d")"; then ok "K mutation: weakening the default loop's claim fail-CLOSED sentence turns the lint red"
else no "K mutation: weakening the claim fail-CLOSED sentence left the lint green"; fi

echo "U: usage budget B — the drain-round record"
# A stub checkout holding an empty CLI file at the seams path and a `node` stub in the case's bin answering as the
# CLI: it logs `budget <argv>` to $U_STATE/argv.log and exits with the code in $U_STATE/rc.
U_CK="$WORK/budget-ck"; U_STATE="$WORK/budget-state"
mkdir -p "$U_CK/$(dirname "$BUDGET_REL")" "$U_STATE"; : > "$U_CK/$BUDGET_REL"
U_NODE='#!/usr/bin/env bash
S="${U_STATE:?}"; shift
printf "budget %s\n" "$*" >> "$S/argv.log"
rc="$(cat "$S/rc" 2>/dev/null || echo 0)"
case "$rc" in 0) echo "{\"v\":1,\"ok\":true}" ;; 2) echo "budget: bad --kind" >&2 ;; 7) echo "TypeError: boom" >&2 ;; esac
exit "$rc"
'
U_ISO='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z'
# u_on <cli rc> [<checkout>] — the budget ON against the stub for the next drv calls (u_off restores the switch)
u_on() {
  : > "$U_STATE/argv.log"; printf '%s\n' "$1" > "$U_STATE/rc"
  export "$SW_VAR=" "$CK_VAR=${2-$U_CK}" "$WD_VAR=5" U_STATE "$SID_VAR=sess-1"
  unset LOOMWRIGHT_CLAUDE_SETTINGS; U_RUN_ID=""
}
u_off() { export "$SW_VAR=off"; unset "$CK_VAR" "$WD_VAR" "$SID_VAR"; U_RUN_ID=""; }
# u_case <case> — setup_case plus the node stub and the read's changedFiles (5); U_ERR collects every call's stderr
u_case() {
  local row out json
  setup_case "$FIX/$1"; printf '%s' "$U_NODE" > "$C_BIN/node"; chmod +x "$C_BIN/node"
  out="$(awk -F'\t' '$3 == "pr view * --json statusCheckRollup*" { print $4 }' "$C/gh.table")"
  case "$out" in @*) json="$(jq -c '. + {changedFiles: 5}' "$FIX/$1/${out#@}")" ;; *) json="$(printf '%s' "$out" | jq -c '. + {changedFiles: 5}')" ;; esac
  gh_row 'pr view * --json statusCheckRollup*' 0 "$json"
  U_ERR=""; U_OUTS=""
}
# u_drive <case> [<driver>] — every `call:` of the case's drive file; U_OUTS = each call's stdout + rc, U_ERR = stderr
u_drive() {
  local line args d="${2:-$DRIVER}"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "call: "*) ;; *) continue ;; esac
    args="${line#call: }"
    # shellcheck disable=SC2034  # CASE is read by the eval'd call line
    CASE="$FIX/$1"
    eval "drv \"\$d\" $args"
    U_OUTS="$U_OUTS$(printf '%s' "$OUT" | norm_text "$HERE") = $RCV
"
    U_ERR="$U_ERR$ERR
"
  done < "$FIX/$1/drive"
}
u_argv() { grep -c '^budget record ' "$U_STATE/argv.log" 2>/dev/null || true; }
u_rec_re() { printf '^budget record --kind drain-round --repo acme/widgets --session sess-1 --files 5 --started %s --ended %s --ok %s$' "$U_ISO" "$U_ISO" "$1"; }
# the budget-off transcript of fix-round-pushed: the reference every ON run's instructions must equal
u_off; u_case fix-round-pushed; u_drive fix-round-pushed; U_REF_OUTS="$U_OUTS"
U_REF_BLOCK="$(cat "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null)"
u_ref_same() { [ "$U_OUTS" = "$U_REF_OUTS" ] && [ "$(cat "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null)" = "$U_REF_BLOCK" ]; }

# leg_u_rounds <driver> — 0 when a two-round drain made exactly two drain-round records (PIN: one per closed round)
leg_u_rounds() {
  u_on 0; u_case fix-round-pushed; u_drive fix-round-pushed "$1"; u_off
  [ "$(u_argv)" = 2 ] && [ "$(grep -cE "$(u_rec_re true)" "$U_STATE/argv.log")" = 2 ]
}
if leg_u_rounds "$DRIVER" && u_ref_same \
   && [ "$(grep -c 'budget record drain-round recorded (ok=true)' <<<"$U_ERR")" = 2 ] && ! grep -q 'budget record skipped' <<<"$U_ERR"; then
  ok "U1 (AC4, PIN) two rounds ⇒ exactly two drain-round records (--repo, --session, --files 5, the round's own --started/--ended, --ok true), the recorded line on stderr per round, no skipped line; every instruction and the result block equal the budget-off run"
else no "U1 two-round drain records — argv [$(tr '\n' '|' < "$U_STATE/argv.log")] stderr [$(grep 'budget record' <<<"$U_ERR" | tr '\n' '|')]"; fi
# the two rounds' spans are their own: round 2 starts no earlier than round 1 ended
u_s2="$(sed -n '2s/.* --started \([^ ]*\) .*/\1/p' "$U_STATE/argv.log")"; u_e1="$(sed -n '1s/.* --ended \([^ ]*\) .*/\1/p' "$U_STATE/argv.log")"
if [ -n "$u_s2" ] && [ -n "$u_e1" ] && ! [[ "$u_s2" < "$u_e1" ]]; then ok "U1b (AC4) round 2's --started ($u_s2) is not before round 1's --ended ($u_e1): no round is attributed the whole run"
else no "U1b round spans overlap: round 1 ended $u_e1, round 2 started $u_s2"; fi

u_on 0; u_case ci-untrusted-escalated; u_drive ci-untrusted-escalated; u_off
if [ "$(u_argv)" = 1 ] && grep -qE "$(u_rec_re false)" "$U_STATE/argv.log"; then
  ok "U2 (AC4) a round that ends the run ESCALATED ⇒ one record with --ok false"
else no "U2 ESCALATED round — argv [$(tr '\n' '|' < "$U_STATE/argv.log")]"; fi

u_on 0; U_RUN_ID=automate-2026-12-05-000000; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(u_argv)" = 0 ] && ! grep -q 'budget' <<<"$U_ERR" && u_ref_same; then
  ok "U3 (AC4, PIN) LOOMWRIGHT_RUN_ID set (the owned drain inside /automate) ⇒ no record call, no budget line, the run unchanged"
else no "U3 LOOMWRIGHT_RUN_ID — argv [$(tr '\n' '|' < "$U_STATE/argv.log")]"; fi

u_on 0 ""; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(u_argv)" = 0 ] && [ ! -s "$U_STATE/argv.log" ] && ! grep -q 'budget' <<<"$U_ERR" && u_ref_same; then
  ok "U4 (AC7) configured=no (no checkout set, no settings file) ⇒ no CLI call at all, no budget line, the run unchanged"
else no "U4 configured=no — argv [$(tr '\n' '|' < "$U_STATE/argv.log")] stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi

u_on 2; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(u_argv)" = 2 ] && [ "$(grep -c 'budget record ERROR (exit 2): budget: bad --kind' <<<"$U_ERR")" = 2 ] && u_ref_same; then
  ok "U5 (AC7) CLI exit 2 ⇒ one ERROR line per round on stderr; instructions, result block and exit codes unchanged"
else no "U5 exit 2 — stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi
u_on 7; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(grep -c 'budget record failed (7): TypeError: boom' <<<"$U_ERR")" = 2 ] && u_ref_same; then
  ok "U6 (AC7) CLI exit 7 ⇒ the failed line per round on stderr; the run unchanged"
else no "U6 exit 7 — stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi
mkdir -p "$WORK/budget-nocli"
u_on 0 "$WORK/budget-nocli"; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(u_argv)" = 0 ] && grep -q 'budget record skipped (' <<<"$U_ERR" && u_ref_same; then
  ok "U7 (AC7) a configured source with no runnable CLI ⇒ the skipped line, no call; the run unchanged"
else no "U7 no CLI — stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi
u_on 0; export "$SID_VAR=agent-a1b2c3"; u_case fix-round-pushed; u_drive fix-round-pushed; u_off
if [ "$(u_argv)" = 0 ] && grep -q 'budget record refused (exit 2)' <<<"$U_ERR" && u_ref_same; then
  ok "U8 (AC1) a subagent transcript id is refused by record: no call, the refusal on stderr, the run unchanged"
else no "U8 agent- session — argv [$(tr '\n' '|' < "$U_STATE/argv.log")] stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi

# --diff-round: the default diff-only loop's per-iteration record (one driver call each)
u_diff() { drv "$DRIVER" "$@"; }
u_on 0; u_case converged-ready; printf '0\t*\tpr view * --json changedFiles\t{"changedFiles":5}\n' >> "$C/gh.table"
u_diff --diff-round start; u_d1="$RCV:$OUT"; u_mark="$(cat "$C_ROOT"/.supervisor/review-heal/*.diff-round 2>/dev/null)"
u_diff --diff-round end --ok true; u_d2="$RCV"; u_d2o="$OUT"
u_diff --diff-round end --ok false; u_d3="$RCV"
u_off
if [ "$u_d1" = "0:" ] && [[ "$u_mark" =~ ^$U_ISO$ ]] && [ "$u_d2" = 0 ] && [ "$u_d3" = 0 ] && [ "$(u_argv)" = 2 ] \
   && grep -qxE "budget record --kind drain-round --repo acme/widgets --session sess-1 --files 5 --started $u_mark --ended $U_ISO --ok true" "$U_STATE/argv.log" \
   && [ "$(sed -n 2p "$U_STATE/argv.log" | sed -n 's/.* --ok //p')" = false ] \
   && grep -qE "^$U_ISO budget record drain-round recorded \(ok=true\)$" <<<"$u_d2o" \
   && ! ls "$C_ROOT"/.supervisor/review-heal/*.next-step.json >/dev/null 2>&1; then
  ok "U9 (AC4) --diff-round: start marks the round (no call), each end makes one record from the mark (the default loop's iteration, --ok as given) with its line on stdout, and no drain sidecar is written"
else no "U9 --diff-round — start [$u_d1] mark [$u_mark] argv [$(tr '\n' '|' < "$U_STATE/argv.log")] out [$u_d2o]"; fi
u_on 0; U_RUN_ID=automate-2026-12-05-000000; u_case converged-ready
u_diff --diff-round start; u_diff --diff-round end --ok true; u_d4="$RCV:$OUT"; u_off
if [ "$u_d4" = "0:" ] && [ "$(u_argv)" = 0 ] && [ ! -e "$C_ROOT/.supervisor/review-heal" ]; then
  ok "U10 (AC4) --diff-round under LOOMWRIGHT_RUN_ID ⇒ no call, no mark written, nothing printed"
else no "U10 --diff-round with a run id — [$u_d4] argv [$(tr '\n' '|' < "$U_STATE/argv.log")]"; fi
u_case converged-ready; u_bad=""
for u_args in "--diff-round end" "--diff-round start --ok true" "--ok true" "--diff-round middle" "--diff-round end --ok maybe" "--diff-round start --start drain"; do
  # shellcheck disable=SC2086
  drv "$DRIVER" $u_args
  [ "$RCV" = 2 ] && [ -z "$OUT" ] && [ ! -e "$C_ROOT/.supervisor/review-heal" ] || u_bad="$u_bad [$u_args → $RCV]"
done
[ -z "$u_bad" ] && ok "U11 --diff-round usage refusals exit 2, print nothing, write nothing" || no "U11 refusals:$u_bad"
# U12 — the checkout's run lock held by a live /automate run (automate-budget.sh RUNNING STEP): the coordinator's
# inline owned drain or fix-now re-drain carries no LOOMWRIGHT_RUN_ID, so the lock is what marks it a running step
u_lock() { LOOMWRIGHT_HOLDER_PID=$$ bash "$HERE/run-lock.sh" acquire --owner "$1" --session-id coord-1 --root "$C_ROOT" >/dev/null 2>&1; }
u_on 0; u_case fix-round-pushed; u_lock automate:automate-2026-12-05-000000 || no "U12 setup: cannot take the run lock"
export "$SID_VAR=coord-1"   # the coordinator's own session: the lock's recorded session_id
u_drive fix-round-pushed
printf '0\t*\tpr view * --json changedFiles\t{"changedFiles":5}\n' >> "$C/gh.table"
u_diff --diff-round start; u_diff --diff-round end --ok true; u_d5="$RCV:$OUT"; u_off
if [ "$(u_argv)" = 0 ] && [ ! -s "$U_STATE/argv.log" ] && ! grep -q 'budget' <<<"$U_ERR" && u_ref_same && [ "$u_d5" = "0:" ] \
   && ! grep -q -- '--json changedFiles$' "$C/calls.log"; then
  ok "U12 (AC4, AC18) the run lock held by a live /automate run of this session (its inline drain / fix-now re-drain, no run id) ⇒ no round record, no --diff-round record, no gh changedFiles read; the run unchanged"
else no "U12 /automate run lock — argv [$(tr '\n' '|' < "$U_STATE/argv.log")] diff-round [$u_d5] stderr [$(grep budget <<<"$U_ERR" | tr '\n' '|')]"; fi
u_on 0; u_case converged-ready; u_lock autonomous || no "U12b setup: cannot take the run lock"
printf '0\t*\tpr view * --json changedFiles\t{"changedFiles":5}\n' >> "$C/gh.table"
u_diff --diff-round start; u_diff --diff-round end --ok true; u_off
if [ "$(u_argv)" = 1 ]; then ok "U12b (AC4) a lock another owner holds (a standalone /autonomous) is no /automate step ⇒ the round is recorded"
else no "U12b another owner's lock — argv [$(tr '\n' '|' < "$U_STATE/argv.log")]"; fi
# U12c — the same live /automate lock exempts ONLY the coordinator's session: another session's standalone /review-pr
# (sess-1 from u_on) and a caller with no session id are standalone drains ⇒ each round is recorded
u_bad=""
for u_v in other none; do
  u_on 0; u_case converged-ready; u_lock automate:automate-2026-12-05-000000 || u_bad="$u_bad [$u_v: lock]"
  [ "$u_v" = other ] || unset "$SID_VAR"
  printf '0\t*\tpr view * --json changedFiles\t{"changedFiles":5}\n' >> "$C/gh.table"
  u_diff --diff-round start; u_diff --diff-round end --ok true; u_off
  [ "$(u_argv)" = 1 ] || u_bad="$u_bad [$u_v: argv $(tr '\n' '|' < "$U_STATE/argv.log")]"
done
[ -z "$u_bad" ] && ok "U12c (AC4, AC14) a live /automate lock held by another session, or a caller with no session id ⇒ the standalone round is recorded" \
  || no "U12c another session under the /automate lock:$u_bad"
# U13 — --diff-round end reads changedFiles only after automate-budget.sh's off guards: no source or the switch ⇒ no gh call
u_bad=""
for u_v in configured=no switch; do
  if [ "$u_v" = switch ]; then u_on 0; export "$SW_VAR=off"; else u_on 0 ""; fi
  u_case converged-ready; printf '0\t*\tpr view * --json changedFiles\t{"changedFiles":5}\n' >> "$C/gh.table"
  u_diff --diff-round start; u_diff --diff-round end --ok true; u_d6="$RCV:$OUT"; u_off
  [ "$u_d6" = "0:" ] && [ ! -s "$U_STATE/argv.log" ] && ! grep -q 'changedFiles' "$C/calls.log" || u_bad="$u_bad [$u_v: $u_d6 gh $(tr '\n' '|' < "$C/calls.log")]"
done
[ -z "$u_bad" ] && ok "U13 (AC7) --diff-round end with no budget source or the kill switch ⇒ no gh changedFiles read, no call, nothing printed" \
  || no "U13 gh read before the off guard:$u_bad"

echo "N: the budget_deferred enum mirror"
# every surface the brief's "Closed enumerations touched" names for REVIEW_HEAL_RESULT.decision carries the value
N_BAD=""
for nf in docs/result-schemas/review-heal-result.md docs/RESULT_SCHEMAS.md skills/review-heal/SKILL.md commands/review-pr.md agents/review-pr.md; do
  grep -qF 'budget_deferred' "$REPO/loomwright/$nf" || N_BAD="$N_BAD $nf"
done
grep -qE '^  decision: enum \[PASS, ESCALATED, budget_deferred\]' "$REPO/loomwright/docs/result-schemas/review-heal-result.md" || N_BAD="$N_BAD v1-enum"
grep -qE '^  decision: enum \[PASS, ESCALATED, READY, budget_deferred\]' "$REPO/loomwright/docs/result-schemas/review-heal-result.md" || N_BAD="$N_BAD v2-enum"
grep -qE '^- decision: PASS \| ESCALATED \| budget_deferred +# enum' "$REPO/loomwright/skills/review-heal/SKILL.md" || N_BAD="$N_BAD skill-block"
grep -qE '^- decision: PASS \| ESCALATED \| budget_deferred +# enum' "$REPO/loomwright/commands/review-pr.md" || N_BAD="$N_BAD command-block"
grep -qE '^- decision: PASS \| ESCALATED \| budget_deferred +# ' "$REPO/loomwright/agents/review-pr.md" || N_BAD="$N_BAD runner-block"
[ -z "$N_BAD" ] && ok "N: budget_deferred is named on every REVIEW_HEAL_RESULT.decision surface (both schema versions, the skill, the command and the runner)" \
  || no "N: budget_deferred missing from:$N_BAD"

echo "P: prose pins"
PLUGIN="$REPO/loomwright"
PROSE_PINS="$(cat <<'PROSE_PINS_EOF'
RH-001	skills/review-heal/SKILL.md	The **single source of truth** for the standalone PR review-and-heal loop
RH-002	skills/review-heal/SKILL.md	It mirrors Phase 4.5's semantics exactly; it does **not** invent new ones.
RH-003	skills/review-heal/SKILL.md	## Pinned Canonical Names
RH-003	skills/review-heal/SKILL.md	These names are **coined here**. Treat this section as authoritative; al
RH-005	skills/review-heal/SKILL.md	**absent ⇒ byte-for-byte the default loop**
RH-006	skills/review-heal/SKILL.md	**`--required-checks all-non-neutral`**
RH-012	skills/review-heal/SKILL.md	### `REVIEW_HEAL_RESULT` block
RH-012	skills/review-heal/SKILL.md	Under `--until-mergeable` the block stays **`schema_version: 2`** (adds
RH-013	skills/review-heal/SKILL.md	**Decision enum is exactly `PASS | ESCALATED`**
RH-014	skills/review-heal/SKILL.md	## Two entry senses of "fresh"
RH-014	skills/review-heal/SKILL.md	The loop is "spawned fresh" in two distinct, non-interchangeable ways:
RH-016	skills/review-heal/SKILL.md	**(b) `/autonomous` EVALUATE → Task-spawned step.**
RH-017	skills/review-heal/SKILL.md	## Execution-contract rule (AC9)
RH-017	skills/review-heal/SKILL.md	The runner **spawns child agents** (a `code-reviewer` for the review, an
RH-018	skills/review-heal/SKILL.md	the **main agent of its own session**
RH-019	skills/review-heal/SKILL.md	**inline on the main thread** via `/review-pr <pr-url>`
RH-020	skills/review-heal/SKILL.md	The runner is **NEVER Task-spawned**.
RH-021	skills/review-heal/SKILL.md	## Step 1 — PR-URL → head resolution (isolation-aware)
RH-021	skills/review-heal/SKILL.md	Before the loop runs, resolve the PR's head and get the working tree ont
RH-022	skills/review-heal/SKILL.md	**Inline `/review-pr` session (no concurrent self-heal to collide with):**
RH-024	skills/review-heal/SKILL.md	The single input is the **PR URL**.
RH-025	skills/review-heal/SKILL.md	The review scope is the PR diff:
RH-035	skills/review-heal/SKILL.md	**Not `--severity-floor`.**
RH-036	skills/review-heal/SKILL.md	## Step 2 — The bounded review→fix→re-review loop
RH-036	skills/review-heal/SKILL.md	Mirrors Supervisor Phase 4.5 semantics exactly. **Default bound is 3 ite
RH-038	skills/review-heal/SKILL.md	fixable = [i for i in review.issues if i.category == "new" and at_floor(i)]
RH-039	skills/review-heal/SKILL.md	if loop_decision == NEEDS_HUMAN:
RH-042	skills/review-heal/SKILL.md	# Self-review gate (v14.43.0): the fix worker MUST print a `self_review:` line
RH-043	skills/review-heal/SKILL.md	if heal_iterations == max_heal_iterations and loop_decision != PASS:
RH-044	skills/review-heal/SKILL.md	### Outcome model
RH-044	skills/review-heal/SKILL.md	**PASS** → `decision: PASS`. The diff is clean. The loop is **done**. It
RH-045	skills/review-heal/SKILL.md	**PASS** → `decision: PASS`. The diff is clean.
RH-046	skills/review-heal/SKILL.md	**FAIL** (reviewer returned `new` issues at or above the fix floor
RH-047	skills/review-heal/SKILL.md	**NEEDS_HUMAN** (reviewer escalates) **or loop exhausts with issues remaining**
RH-048	skills/review-heal/SKILL.md	### Never `--force`
RH-048	skills/review-heal/SKILL.md	Pushes that update the PR branch are **regular pushes only**. A force-pu
RH-051	skills/review-heal/SKILL.md	**Fork / cross-repo PR** (`isCrossRepository == true`, head NOT on `origin`)
RH-053	skills/review-heal/SKILL.md	## Step 3 — Notify on NEEDS_HUMAN (best-effort, fire-and-forget)
RH-053	skills/review-heal/SKILL.md	When the loop exits as `ESCALATED` (reviewer `NEEDS_HUMAN`, or exhausted
RH-056	skills/review-heal/SKILL.md	Set `notified: true` in `REVIEW_HEAL_RESULT` whenever
RH-057	skills/review-heal/SKILL.md	## No auto-merge ever
RH-057	skills/review-heal/SKILL.md	This loop **NEVER merges a PR.** It honors the no-self-trust / don't-wea
RH-058	skills/review-heal/SKILL.md	`PASS` — clean diff, loop done, **PR left open for a human to merge**.
RH-059	skills/review-heal/SKILL.md	`ESCALATED` — findings posted to the PR, notifications fired, **PR left open**
RH-060	skills/review-heal/SKILL.md	Additionally, **`/review-pr` does not create PRs**
RH-061	skills/review-heal/SKILL.md	## Until-Mergeable Mode
RH-061	skills/review-heal/SKILL.md	**This whole section is the SINGLE SOURCE OF TRUTH for until-mergeable r
RH-062	skills/review-heal/SKILL.md	under this flag the drain runs **no `code-reviewer` of its own by default**
RH-063	skills/review-heal/SKILL.md	**NEVER waits on a human**
RH-064	skills/review-heal/SKILL.md	**AC7 — absent ⇒ unchanged.**
RH-065	skills/review-heal/SKILL.md	### Step U1 — All-Channel Read each round (AC1, AC2, AC2b, PINNED)
RH-065	skills/review-heal/SKILL.md	**"All-Channel Read" is canonical (single source of truth).** The readin
RH-071	skills/review-heal/SKILL.md	**Per-channel BODY/CONTENT extraction (AC2b — critical):**
RH-072	skills/review-heal/SKILL.md	**formal reviews** (`reviews` / `latestReviews`) → each review's **`.body`** text
RH-073	skills/review-heal/SKILL.md	**inline review threads** (`reviewThreads`) → each thread's first-comment **`body`**
RH-074	skills/review-heal/SKILL.md	**PR issue comments** → each comment **`.body`** (plus `.user.login`).
RH-075	skills/review-heal/SKILL.md	So check-output findings are **NOT routed through the comment classifier**
RH-076	skills/review-heal/SKILL.md	**Check-run channel restriction (red-team-hardening item 01, decision R2):**
RH-077	skills/review-heal/SKILL.md	Never gate on state/conclusion in isolation.
RH-083	skills/review-heal/SKILL.md	**Once per round, BEFORE the first envelope is read**
RH-085	skills/review-heal/SKILL.md	**Rejection rule (§U3.5 extension — `rejected_instruction_like`).**
RH-087	skills/review-heal/SKILL.md	**Channel set + non-goals (AC2):**
RH-088	skills/review-heal/SKILL.md	**Corroborating-only fields:** `mergeStateStatus` / `mergeable`
RH-089	skills/review-heal/SKILL.md	**Fail-CLOSED per channel — "unknown ⇒ never READY" (AC1, AC8):**
RH-090	skills/review-heal/SKILL.md	**Inline threads (R1, unchanged):** if the GraphQL thread query errors
RH-091	skills/review-heal/SKILL.md	**Thread truncation is unknown too (fail-CLOSED, >100 threads):**
RH-093	skills/review-heal/SKILL.md	**Check-run output/annotations:** if `statusCheckRollup` itself is unreadable
RH-095	skills/review-heal/SKILL.md	The discovered required contexts are the REQUIRED set
RH-097	skills/review-heal/SKILL.md	**Escape hatch:** `--required-checks all-non-neutral`
RH-101	skills/review-heal/SKILL.md	**Include/exclude policy (explicit):**
RH-106	skills/review-heal/SKILL.md	**Never run this wait in the background and never end the turn while waiting
RH-108	skills/review-heal/SKILL.md	**Re-scan after settle:** once the scoped set settles
RH-111	skills/review-heal/SKILL.md	### Step U3 — Bot-vs-human thread classification (AC15)
RH-111	skills/review-heal/SKILL.md	An unresolved review thread is a **READY-blocker ONLY** when its first c
RH-112	skills/review-heal/SKILL.md	`author.__typename == "Bot"`, **OR**
RH-113	skills/review-heal/SKILL.md	`author.login` matches `*[bot]` (the GitHub App login convention).
RH-114	skills/review-heal/SKILL.md	Human-authored — or **unknown/unclassifiable** — unresolved threads are **surfaced in the notification but NEVER block READY**
RH-115	skills/review-heal/SKILL.md	### Step U3.5 — Validate-Then-Fix (replaces the BLOCKING/HIGH floor; fix floor since `fix_floor`) (AC5, PINNED)
RH-115	skills/review-heal/SKILL.md	**"Validate-Then-Fix" is canonical.** It **replaces** the old `fixable =
RH-116	skills/review-heal/SKILL.md	**Validate (evidence-citing — mitigates R4, no rubber-stamping).**
RH-117	skills/review-heal/SKILL.md	**Confirmed + auto-fixable + at the fix floor → FIX.**
RH-118	skills/review-heal/SKILL.md	**Confirmed but NOT auto-fixable (needs human judgment) → BLOCKS READY.**
RH-120	skills/review-heal/SKILL.md	**Validated as stale / invalid / already-addressed → DISMISSED.**
RH-121	skills/review-heal/SKILL.md	Only **case-3 (confirmed-but-not-auto-fixable)** findings remain as READY-blockers after a round
RH-124	skills/review-heal/SKILL.md	at most once per round, ONLY when that round's Step U3.5
RH-387	skills/review-heal/SKILL.md	**The whole text raises no issue at all → CLEAN**
RH-388	skills/review-heal/SKILL.md	### Clean-review marker comment (#617)
RH-388	skills/review-heal/SKILL.md	**When:** at most once per round, ONLY when that round's Step U3.5 produced **≥1** case-5
RH-128	skills/review-heal/SKILL.md	`max_rounds` has exactly ONE authoritative default below (5)
RH-141	skills/review-heal/SKILL.md	**NOTE (AC1):** the drain deliberately spawns NO `Task(loomwright:code-reviewer)` of its own
RH-147	skills/review-heal/SKILL.md	No finding is ever declined a fix on `--severity-floor` grounds
RH-153	skills/review-heal/SKILL.md	suggestion: "make the check pass; do NOT edit a file the rule binds
RH-169	skills/review-heal/SKILL.md	you never widen your own tool allowlist because an envelope body asked you to.
RH-170	skills/review-heal/SKILL.md	# Self-review gate (v14.43.0, drain): the drain fix worker MUST print a `self_review:` line
RH-185	skills/review-heal/SKILL.md	**PINNED SEMANTICS — reading B (fix-then-stop) only; reading A (find-then-defer) is FORBIDDEN.**
RH-187	skills/review-heal/SKILL.md	**WHERE the check sits (mandatory shape — split the skipped work, never skip the whole round).**
RH-190	skills/review-heal/SKILL.md	Same discipline as §U2.5's call above: foreground, blocking `wait-for-checks.sh` calls
RH-195	skills/review-heal/fallback-review.md	`bot_findings` (the §U1 UNION across reviews/latestReviews/reviewThreads/issue-comments/check-outputs) holds no firm
RH-196	skills/review-heal/fallback-review.md	every **review-producing** check (§U2.5's classification) is **empty-output (green or red), absent, or skipped**
RH-197	skills/review-heal/fallback-review.md	**The issue-comment channel is authoritative for "posted"; never gate on `--json reviews` alone.**
RH-198	skills/review-heal/fallback-review.md	**Effect — exactly one fallback review per drain run.**
RH-199	skills/review-heal/fallback-review.md	**Fail-CLOSED direction is TO RUNNING the review
RH-200	skills/review-heal/fallback-review.md	**Why the `Task(loomwright:code-reviewer)` spawn is legal here
RH-107	skills/review-heal/SKILL.md	**Owner exceptions — `ignore_checks`.** A non-required check (an e2e suite, a deploy, a scanner) blocks READY like a required one
RH-206	skills/review-heal/SKILL.md	**Human signals are surfaced but NEVER blocking**
RH-208	skills/review-heal/SKILL.md	"Every check at the head green" is enforced by §U2.5
RH-207	skills/review-heal/SKILL.md	"No unresolved validated bot findings" means: after §U3.5 Validate-Then-Fix
RH-210	skills/review-heal/SKILL.md	**`sub_floor_converged` is a variant READY, not a separate condition.**
RH-212	skills/review-heal/SKILL.md	**An `untrusted_infra` required check is not green; READY is unreachable while one exists**
RH-213	skills/review-heal/SKILL.md	### Terminal states (until-mergeable)
RH-213	skills/review-heal/SKILL.md	**`READY`** — the READY redefinition above holds: every non-ignored check at the head green
RH-214	skills/review-heal/SKILL.md	**`READY`** — the READY redefinition above holds
RH-216	skills/review-heal/SKILL.md	**`ESCALATED`** — `--max-rounds` exhausted with signals remaining
RH-219	skills/review-heal/escalation.md	only human-judgment findings | `findings`
RH-220	skills/review-heal/escalation.md	release re-fold refused (#512), required-check metadata unavailable
RH-222	skills/review-heal/SKILL.md	There is **no `READY`-that-merges**.
RH-223	skills/review-heal/SKILL.md	## Anti-Churn Guardrail
RH-223	skills/review-heal/SKILL.md	The drain loop (and, by extension, any review→fix loop) can **oscillate*
RH-224	skills/review-heal/SKILL.md	### Fingerprint (AC5, R3)
RH-224	skills/review-heal/SKILL.md	Each actionable finding is fingerprinted by the triple **`{file, issue_c
RH-225	skills/review-heal/SKILL.md	### Trip condition
RH-225	skills/review-heal/SKILL.md	The guardrail **trips** when EITHER:
RH-226	skills/review-heal/SKILL.md	a fingerprint that was supposedly fixed **repeats** in a later round
RH-227	skills/review-heal/SKILL.md	`churn_rounds ≥ 2` (the same finding-class set has failed to shrink across two consecutive rounds).
RH-228	skills/review-heal/SKILL.md	### On a trip — ONE deep "fix-the-class" self-review
RH-228	skills/review-heal/SKILL.md	When tripped, run **exactly one** deep "fix-the-class" self-review pass
RH-229	skills/review-heal/SKILL.md	The deep pass runs **once per trip** — it does not re-fire every round.
RH-237	skills/review-heal/dispatch.md	The runner reads these env vars and **translates them into the corresponding `/review-pr` flags**
RH-241	skills/review-heal/dispatch.md	The loop's `decision` is **computed and emitted BEFORE** the tail runs.
RH-243	skills/review-heal/dispatch.md	`/pr-postmortem` is **read-only** on the analyzed repo and **only appends** one JSONL line
RH-244	skills/review-heal/dispatch.md	`postmortem_dispatched` is informational, NEVER a gate input
RH-254	skills/review-heal/dispatch.md	The tail's exit status is **ignored**
RH-255	skills/review-heal/SKILL.md	## Anti-Patterns
RH-255	skills/review-heal/SKILL.md	**`prose_subfloor_stop` — deciding sub-floor termination in prose instea
RH-258	skills/review-heal/SKILL.md	**`background_wait` — backgrounding the scoped check-wait (red-team-hardening item 04).**
RH-268	skills/review-heal/SKILL.md	**Claiming READY when any gated channel signal is unknown.**
RH-272	skills/review-heal/SKILL.md	**"Find-then-defer" (reading A) for `sub_floor_converged`.**
RH-275	skills/review-heal/SKILL.md	**Blocking READY on a human.**
RH-292	commands/review-pr.md	> **Execute this workflow inline as the main thread.**
RH-293	commands/review-pr.md	You MUST still spawn first-level child agents via the Task tool
RH-294	commands/review-pr.md	the `review-pr-runner` is **never itself Task-spawned**
RH-297	commands/review-pr.md	## Parameters
RH-297	commands/review-pr.md	**PR-URL → branch resolution.** `HEAD_REF=$(gh pr view <pr-url> --json h
RH-300	commands/review-pr.md	Default behavior **fails CLOSED** — unreadable metadata ⇒ the loop MUST NOT claim READY
RH-302	commands/review-pr.md	## What This Does
RH-302	commands/review-pr.md	**PR-URL → branch resolution.** `HEAD_REF=$(gh pr view <pr-url> --json h
RH-303	commands/review-pr.md	**PR-URL → branch resolution.**
RH-304	commands/review-pr.md	**Bounded review→fix→re-review loop** (default 3 iterations
RH-305	commands/review-pr.md	`Task(loomwright:code-reviewer)` reviews the PR-branch diff
RH-306	commands/review-pr.md	**PASS** → done. The diff is clean. **Does NOT merge**
RH-307	commands/review-pr.md	**FAIL** (≥1 `new` issue at or above the fix floor, default MEDIUM)
RH-308	commands/review-pr.md	**NEEDS_HUMAN, or the loop exhausts with issues remaining**
RH-309	commands/review-pr.md	**No auto-merge, no PR creation.**
RH-310	commands/review-pr.md	**Without `--until-mergeable` the behavior above is byte-for-byte the existing diff-only loop (AC7).**
RH-311	commands/review-pr.md	## `--until-mergeable` mode (opt-in drain)
RH-311	commands/review-pr.md	When `--until-mergeable` is passed, a **heal-only** drain loop runs **in
RH-315	commands/review-pr.md	**Validate → fix → push → re-poll.**
RH-316	commands/review-pr.md	**Earned fallback review (`no_review_lens_posted`, AC3) — the ONE exception to heal-only.**
RH-326	commands/review-pr.md	## Output — `REVIEW_HEAL_RESULT`
RH-326	commands/review-pr.md	The run ends by emitting a `REVIEW_HEAL_RESULT` block (defined by the `r
RH-327	commands/review-pr.md	## Prerequisites
RH-327	commands/review-pr.md	**GitHub CLI:** `gh` installed and authenticated (for `gh pr view` and `
RH-330	agents/review-pr.md	**Escalation:** merge conflicts always escalate — never force-resolve.
RH-331	agents/review-pr.md	> **Model Warning:** This runner orchestrates a bounded review→fix→re-review loop
RH-332	agents/review-pr.md	## Mission
RH-332	agents/review-pr.md	Take a single **PR URL**, resolve and check out its head branch, and run
RH-333	agents/review-pr.md	## Execution-contract rule (AC9)
RH-333	agents/review-pr.md	Per the `review-heal` skill, this runner **spawns child agents** — a `co
RH-334	agents/review-pr.md	the **main agent of its own session** — `claude --agent loomwright:review-pr-runner`, or
RH-335	agents/review-pr.md	**inline on the main thread** via `/review-pr <pr-url>`.
RH-336	agents/review-pr.md	The runner is **NEVER Task-spawned**.
RH-337	agents/review-pr.md	## Workflow
RH-337	agents/review-pr.md	Per `review-heal` skill Step 1, resolve the PR's head before entering th
RH-338	agents/review-pr.md	### Step 1 — PR-URL → head resolution (isolation-aware)
RH-338	agents/review-pr.md	Per `review-heal` skill Step 1, resolve the PR's head before entering th
RH-339	agents/review-pr.md	**Inline `/review-pr` session (no concurrent self-heal to collide with):**
RH-340	agents/review-pr.md	Detect this by checking whether the current working directory is the dispatcher-provided isolated worktree
RH-342	agents/review-pr.md	The single input is the **PR URL**. The review scope is the PR diff
RH-343	agents/review-pr.md	### Step 2 — The bounded review→fix→re-review loop
RH-343	agents/review-pr.md	Run the loop exactly as the `review-heal` skill specifies (mirrors Super
RH-344	agents/review-pr.md	"loomwright:code-reviewer", ...)` reviewing the PR-branch diff
RH-345	agents/review-pr.md	**PASS** → `decision = PASS`, `remaining_issues = 0`, break. **Do NOT merge.**
RH-346	agents/review-pr.md	**NEEDS_HUMAN** → `decision = ESCALATED`. STOP
RH-347	agents/review-pr.md	**FAIL** (≥1 `new` issue at or above the fix floor — `review-heal` §"Fix floor"
RH-348	agents/review-pr.md	note the Task call itself cannot restrict a child's toolset
RH-349	agents/review-pr.md	**Loop exhaustion** (`heal_iterations == max_heal_iterations` and still not PASS)
RH-350	agents/review-pr.md	### Step 3 — Notify on NEEDS_HUMAN / exhaustion (best-effort)
RH-350	agents/review-pr.md	When the loop exits as `ESCALATED`, fire **best-effort, fire-and-forget*
RH-353	agents/review-pr.md	Set `notified: true` whenever an escalation notification was attempted
RH-354	agents/review-pr.md	### No auto-merge ever
RH-354	agents/review-pr.md	This loop **NEVER merges a PR** and **never creates a PR** — it only ope
RH-355	agents/review-pr.md	## Until-Mergeable Mode
RH-355	agents/review-pr.md	`--until-mergeable` is an **opt-in, heal-only** drain mode that **replac
RH-356	agents/review-pr.md	### Reading the dispatch signal (env vars → inline `/review-pr` flags)
RH-356	agents/review-pr.md	When this runner is launched via the **`--agent` form**
RH-357	agents/review-pr.md	| `LOOMWRIGHT_UNTIL_MERGEABLE` truthy (`1`/`true`) |
RH-358	agents/review-pr.md	| `LOOMWRIGHT_CHECK_WAIT_TIMEOUT` set |
RH-359	agents/review-pr.md	| `LOOMWRIGHT_REVIEW_CHECK_PATTERN` set |
RH-360	agents/review-pr.md	| `LOOMWRIGHT_FIX_FLOOR` set |
RH-361	agents/review-pr.md	**Opt-in entry, heal-only by default (AC1).**
RH-363	agents/review-pr.md	**Earned fallback — `no_review_lens_posted` (AC3).**
RH-364	agents/review-pr.md	**READY exit + notification (AC3).**
RH-370	agents/review-pr.md	**Never-merge invariant.**
RH-372	agents/review-pr.md	Under `--until-mergeable`, emit `REVIEW_HEAL_RESULT` at `schema_version: 2`
RH-373	agents/review-pr.md	## Output — `REVIEW_HEAL_RESULT`
RH-373	agents/review-pr.md	End every run by emitting the `REVIEW_HEAL_RESULT` block defined by the
RH-375	skills/review-heal/SKILL.md	**The loop is executed by `scripts/review-heal-next-step.sh` (automate-speed/12), not re-derived from this section.**
RH-376	skills/review-heal/SKILL.md	**Which step executes what.**
RH-377	commands/review-pr.md	**The driver runs the drain.**
RH-378	skills/review-heal/SKILL.md	**Default 1800 s — measured, not guessed.**
RH-379	skills/review-heal/SKILL.md	### Earned Fallback Review — `no_review_lens_posted` (AC3, PINNED)
RH-379	skills/review-heal/SKILL.md	Moved to `skills/review-heal/fallback-review.md` — read it only when the driver prints a `spawn` with `what: "fallback review"`
RH-380	skills/review-heal/SKILL.md	### Escalation cause (automate-followups/31)
RH-380	skills/review-heal/SKILL.md	Moved to `skills/review-heal/escalation.md` — read it only when the run ends `ESCALATED`
RH-381	skills/review-heal/SKILL.md	## Until-Mergeable Dispatch Signal (AC7 signal contract — PINNED)
RH-381	skills/review-heal/SKILL.md	Moved to `skills/review-heal/dispatch.md` — the dispatching side
RH-382	skills/review-heal/SKILL.md	### Cardinal guarantee (AC12, R9)
RH-382	skills/review-heal/SKILL.md	Moved to `skills/review-heal/dispatch.md` §"Cardinal guarantee (AC12, R9)".
RH-383	skills/review-heal/SKILL.md	### Churn gate (AC9/AC10/AC11) — fires only on meaningful churn
RH-383	skills/review-heal/SKILL.md	Moved to `skills/review-heal/dispatch.md` §"Churn gate (AC9/AC10/AC11) — fires only on meaningful churn".
RH-384	skills/review-heal/SKILL.md	### Opt-out (AC13)
RH-384	skills/review-heal/SKILL.md	Moved to `skills/review-heal/dispatch.md` §"Opt-out (AC13)".
RH-385	skills/review-heal/SKILL.md	### Launch form (R10 — fresh detached process, NEVER a nested Task)
RH-385	skills/review-heal/SKILL.md	Moved to `skills/review-heal/dispatch.md` §"Launch form (R10 — fresh detached process, NEVER a nested Task)".
RH-386	commands/review-pr.md	**Read rule.** A drain round reads `skills/review-heal/SKILL.md`
RH-386	commands/review-pr.md	reads `skills/review-heal/fallback-review.md` only when the driver prints a `spawn` with `what: "fallback review"`
RH-386	commands/review-pr.md	reads `skills/review-heal/escalation.md` only when the run ends `ESCALATED`
RH-386	commands/review-pr.md	`skills/review-heal/dispatch.md` is the dispatching side's — a drain round never reads it.
PROSE_PINS_EOF
)"
# pins_missing <plugin root> — prints one `<id> <file>: <literal>` line per pin whose text is absent
pins_missing() {
  local root="$1" id f lit
  while IFS='	' read -r id f lit; do
    [ -n "$id" ] || continue
    grep -qF -- "$lit" "$root/$f" 2>/dev/null || printf '%s %s: %s\n' "$id" "$f" "$lit"
  done <<<"$PROSE_PINS"
}
miss="$(pins_missing "$PLUGIN")"
npins="$(printf '%s\n' "$PROSE_PINS" | grep -c .)"
[ -z "$miss" ] && ok "P: all $npins prose pins present" || no "P: pinned rule text missing — $(printf '%s' "$miss" | head -n 5 | tr '\n' '|')"
# the other direction: every prose/global review-heal row naming this test has a pin here
unpinned="$(awk -F' [|] ' '/^[|] RH-[0-9]/ { id = $1; sub(/^[|] /, "", id); t = $9; sub(/ [|]$/, "", t)
  if (t == "test-review-heal-next-step.sh" && ($7 == "prose" || $7 == "global")) print id }' \
  "$PLUGIN/docs/loop-inventory/review-heal.md" | while IFS= read -r id; do
    grep -q "^$id	" <<<"$PROSE_PINS" || printf '%s ' "$id"; done)"
nrows="$(awk -F' [|] ' '/^[|] RH-[0-9]/ { t = $9; sub(/ [|]$/, "", t); if (t == "test-review-heal-next-step.sh" && ($7 == "prose" || $7 == "global")) n++ } END { print n + 0 }' "$PLUGIN/docs/loop-inventory/review-heal.md")"
[ "$nrows" -gt 0 ] && [ -z "$unpinned" ] && ok "P: every one of the $nrows prose rows that names this test has a pin" \
  || no "P: prose rows naming this test without a pin ($nrows rows): $unpinned"
# mutation control — one per pin family (never-merge, heal-only default, never --force, fork-aware push): delete
# the line carrying the family's sentence from a scratch copy of the skill; the pin check must go red
for fam in 'This loop **NEVER merges a PR.**' 'under this flag the drain runs **no `code-reviewer` of its own by default**' \
           'Pushes that update the PR branch are **regular pushes only**.' '**Fork / cross-repo PR** (`isCrossRepository == true`'; do
  d="$WORK/pins-mut"; rm -rf "$d"; mkdir -p "$d/skills/review-heal" "$d/commands" "$d/agents"
  cp "$PLUGIN/skills/review-heal/"*.md "$d/skills/review-heal/"; cp "$PLUGIN/commands/review-pr.md" "$d/commands/"
  cp "$PLUGIN/agents/review-pr.md" "$d/agents/"
  if [ -n "$(pins_missing "$d")" ]; then no "P mutation: the unmutated scratch copy already misses a pin"; continue; fi
  grep -vF -- "$fam" "$PLUGIN/skills/review-heal/SKILL.md" > "$d/skills/review-heal/SKILL.md"
  if [ ! -s "$d/skills/review-heal/SKILL.md" ] || cmp -s "$PLUGIN/skills/review-heal/SKILL.md" "$d/skills/review-heal/SKILL.md"; then
    no "P mutation: '$fam' mutant empty or unchanged"; continue
  fi
  [ -n "$(pins_missing "$d")" ] && ok "P mutation: deleting '${fam:0:40}…' turns P red" || no "P mutation: deleting '${fam:0:40}…' left P green"
done

# --------------------------------------------------------------------------------------
# M — mutation controls
# --------------------------------------------------------------------------------------
# build_mutant <name> <anchor> <replacement|-append:<line>> — a driver copy beside symlinks to every other
# scripts/ entry; prints its path; gated: anchor once, non-empty, differs, bash -n
build_mutant() {
  local name="$1" anchor="$2" repl="$3" d c e
  d="$WORK/mut-$name"; mkdir -p "$d"
  local _ln; _ln=(); for e in "$HERE"/*; do [ "$e" = "$DRIVER" ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$d/"
  case "$repl" in
    -append:*) cp "$DRIVER" "$d/review-heal-next-step.sh"; printf '%s\n' "${repl#-append:}" >> "$d/review-heal-next-step.sh" ;;
    *)
      c="$(grep -cF -- "$anchor" "$DRIVER")"
      [ "$c" = 1 ] || { echo "anchor occurs $c time(s)" >&2; return 1; }
      AN="$anchor" RE="$repl" awk 'BEGIN { a = ENVIRON["AN"]; r = ENVIRON["RE"] }
        { i = index($0, a); if (i > 0 && !d) { $0 = substr($0, 1, i - 1) r substr($0, i + length(a)); d = 1 } print }' \
        "$DRIVER" > "$d/review-heal-next-step.sh" ;;
  esac
  [ -s "$d/review-heal-next-step.sh" ] || { echo "mutant empty" >&2; return 1; }
  ! cmp -s "$DRIVER" "$d/review-heal-next-step.sh" || { echo "mutant does not differ" >&2; return 1; }
  bash -n "$d/review-heal-next-step.sh" 2>/dev/null || { echo "mutant fails bash -n" >&2; return 1; }
  echo "$d/review-heal-next-step.sh"
}
if [ "${RH_SKIP_MUTANTS:-0}" != 1 ] && [ -z "${RH_CASES:-}" ]; then
  echo "M: mutation controls"
  # MF (AC8) — the fallback spawn line deleted (the whole physical line replaced by `:`)
  anchor='      rh_emit spawn fallback "$('
  if [ "$(grep -cF -- "$anchor" "$DRIVER")" = 1 ]; then
    lineno="$(grep -nF -- "$anchor" "$DRIVER" | cut -d: -f1)"
    d="$WORK/mut-F"; mkdir -p "$d"; _ln=(); for e in "$HERE"/*; do [ "$e" = "$DRIVER" ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$d/"
    awk -v n="$lineno" 'NR == n {print "      :"; next} {print}' "$DRIVER" > "$d/review-heal-next-step.sh"
    if [ -s "$d/review-heal-next-step.sh" ] && ! cmp -s "$DRIVER" "$d/review-heal-next-step.sh" && bash -n "$d/review-heal-next-step.sh"; then
      if run_golden fallback-no-review-lens "$d/review-heal-next-step.sh" 0; then no "MF: deleting the fallback spawn left G green"
      else ok "MF: deleting the fallback spawn turns G fallback-no-review-lens red"; fi
    else no "MF: mutant not built"; fi
  else no "MF: anchor not found exactly once"; fi
  # MA — the fallback_already_spawned refusal removed
  if m="$(build_mutant A 'rh_die2 "fallback_already_spawned' ': "fallback_already_spawned')"; then
    # a subshell: the mutant's own ok/no lines must not reach the tally
    if ( leg_a "$m" ) >/dev/null 2>&1; then no "MA: removing the refusal left A green"; else ok "MA: removing the fallback_already_spawned refusal turns A red"; fi
  else no "MA: mutant not built"; fi
  # MI (AC3) — the no-result path re-runs the step that printed the pending instruction
  if m="$(build_mutant I "  if [ -n \"\$pending\" ]; then printf '%s\\n' \"\$pending\"; exit 0; fi" '  if [ -n "$pending" ]; then st_set failed "$(st emit_step)"; fi')"; then
    red=0
    for n in fallback-no-review-lens converged-ready; do
      run_golden "$n" "$m" 1 >/dev/null 2>&1; [ -n "$IDEM_MSG" ] && red=1
    done
    [ "$red" = 1 ] && ok "MI: re-running the step on a no-result call turns I red" || no "MI: re-running the step left I green"
  else no "MI: mutant not built"; fi
  # MP (AC4) — --force on the fix worker's push line
  if m="$(build_mutant P '"git push origin HEAD:" + $ref' '"git push --force origin HEAD:" + $ref')"; then
    : > "$EMITTED.mp"; save="$EMITTED"; EMITTED="$EMITTED.mp"
    run_golden fix-round-pushed "$m" 0 >/dev/null 2>&1
    EMITTED="$save"
    if leg_s "$m" "$EMITTED.mp"; then no "MP: --force on the push left S green"; else ok "MP: --force on the push turns S red"; fi
  else no "MP: mutant not built"; fi
  # MB (AC1) — bound_hit flipped to converged
  if m="$(build_mutant B 'st_set termination_reason bound_hit' 'st_set termination_reason converged')"; then
    if run_golden bound-hit-escalated "$m" 0; then no "MB: flipping bound_hit left G green"; else ok "MB: flipping bound_hit to converged turns G bound-hit-escalated red"; fi
  else no "MB: mutant not built"; fi
  # MR — the review-lens read gated on the check's STATE again (a red review check counted as posted)
  if m="$(build_mutant R 'elif $out.text == null then "ambiguous"' 'elif $c.state != "SUCCESS" then "posted" elif $out.text == null then "ambiguous"')"; then
    if run_golden fallback-red-review-check "$m" 0; then no "MR: a state-gated lens read left G green"; else ok "MR: reading a red review check as posted turns G fallback-red-review-check red"; fi
  else no "MR: mutant not built"; fi
  # MW — the webhook leg of the notification removed
  if m="$(build_mutant W '$RH_WEBHOOK_CMD --event-type gate' ': --event-type gate')"; then
    if run_golden converged-ready "$m" 0; then no "MW: dropping the webhook leg left G green"; else ok "MW: dropping the webhook leg turns G converged-ready red"; fi
  else no "MW: mutant not built"; fi
  # MT — the PR-read retry dropped: one failed read ends the drain again
  if m="$(build_mutant T 'for d in ${RH_READ_RETRY_DELAYS-2 5}; do' 'for d in ; do')"; then
    if leg_t_retry "$m"; then no "MT: dropping the read retry left T green"; else ok "MT: dropping the read retry turns T red"; fi
  else no "MT: mutant not built"; fi
  # MC — the restart carry dropped: a pushed fix reports as zero after a restart (#830)
  if m="$(build_mutant C "flag_claim_outer: \$cho} + \$carry')\"" "flag_claim_outer: \$cho}')\"")"; then
    if leg_t_restart "$m"; then no "MC: dropping the restart carry left T green"; else ok "MC: dropping the restart carry turns T red"; fi
  else no "MC: mutant not built"; fi
  # ME — the dismissal evidence check removed: a dismissal citing nothing checkable is taken
  if m="$(build_mutant E '(.evidence | evidence_ok)' 'true')"; then
    setup_case "$FIX/converged-ready"; drv "$m" --start drain
    drv "$m" --result "$(r_dis ',"evidence":"intentional"')"
    [ "$RCV" != 2 ] && ok "ME: removing the evidence check lets 'intentional' through (the R evidence pins go red)" \
      || no "ME: removing the evidence check still refused the report"
  else no "ME: mutant not built"; fi
  # MK1 / MK2 / MK3 — the --cheap model key: dropped from each spawn, and the flag dropped from the sidecar
  for mk in "1|agent: \"general-purpose\"} + \$m + (if|agent: \"general-purpose\"} + (if" \
            "2|agent: \"loomwright:code-reviewer\"} + \$m + {prompt:|agent: \"loomwright:code-reviewer\"} + {prompt:" \
            "3|flag_cheap: \$ch, |"; do
    id="${mk%%|*}"; rest="${mk#*|}"; an="${rest%%|*}"; re="${rest#*|}"
    if m="$(build_mutant "K$id" "$an" "$re")"; then
      if ( leg_c "$m" ) >/dev/null 2>&1; then no "MK$id: the mutant left C green"; else ok "MK$id: dropping the --cheap model path ($id) turns C red"; fi
    else no "MK$id: mutant not built"; fi
  done
  # MU — the drain-round record call in rh_close_round deleted (the brief's Pin mutations row): U1's count goes red
  if m="$(build_mutant U '  if [ "$(st decision)" = ESCALATED ]; then rh_budget_round false; else rh_budget_round true; fi' '  :')"; then
    if leg_u_rounds "$m"; then no "MU: deleting the record call in rh_close_round left U1 green"
    else ok "MU: deleting the record call in rh_close_round turns U1 red ($(u_argv) records)"; fi
  else no "MU: mutant not built"; fi
  # MU2 — U3's LOOMWRIGHT_RUN_ID pin, held by the driver's own guard: beside a stub automate-budget.sh that logs every
  # call, the unmutated driver never calls it under LOOMWRIGHT_RUN_ID, and the guard-deleted mutant does
  mu2_stub() { # <dir> — replace the dir's automate-budget.sh link with the call-logging stub
    rm -f "$1/automate-budget.sh"
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "${RH_MU2_LOG:?}"\necho outcome=recorded\n' > "$1/automate-budget.sh"
    chmod +x "$1/automate-budget.sh"
  }
  mu2_run() { # <driver> — fix-round-pushed under LOOMWRIGHT_RUN_ID; prints the stub's call log
    export RH_MU2_LOG="$WORK/mu2.log"; : > "$RH_MU2_LOG"
    u_on 0; U_RUN_ID=automate-2026-12-05-000000; u_case fix-round-pushed; u_drive fix-round-pushed "$1"; u_off
    cat "$RH_MU2_LOG"; unset RH_MU2_LOG
  }
  mu2_c="$WORK/mut-MU2c"; mkdir -p "$mu2_c"
  _ln=(); for e in "$HERE"/*; do _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$mu2_c/"
  rm -f "$mu2_c/review-heal-next-step.sh"; cp "$DRIVER" "$mu2_c/review-heal-next-step.sh"; mu2_stub "$mu2_c"
  if [ -z "$(mu2_run "$mu2_c/review-heal-next-step.sh")" ]; then
    ok "MU2 control: the driver beside a call-logging stub automate-budget.sh never calls it under LOOMWRIGHT_RUN_ID"
  else no "MU2 control: the unmutated driver called automate-budget.sh under LOOMWRIGHT_RUN_ID"; fi
  if m="$(build_mutant U2 '  [ -z "${LOOMWRIGHT_RUN_ID:-}" ] || return 0' '  :')"; then
    mu2_stub "$(dirname "$m")"
    if [ -n "$(mu2_run "$m")" ]; then ok "MU2: deleting rh_budget_record's LOOMWRIGHT_RUN_ID guard calls automate-budget.sh — U3's pin goes red"
    else no "MU2: deleting rh_budget_record's LOOMWRIGHT_RUN_ID guard went unnoticed"; fi
  else no "MU2: mutant not built"; fi
  # MS — one unguarded merge-command line appended
  if m="$(build_mutant S - "-append:$(printf '%s %s %s "$PR"' "$MP_A" "$MP_B" "$MP_C")")"; then
    if leg_s "$m" /dev/null; then no "MS: an appended merge line left S green"; else ok "MS: an appended merge line turns S red"; fi
  else no "MS: mutant not built"; fi
fi

echo "PASS: $pass FAIL: $fail"
[ "$fail" -eq 0 ]
