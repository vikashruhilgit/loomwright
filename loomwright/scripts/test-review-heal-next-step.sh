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
#   U   USAGE BUDGET B (AC4, AC7, AC1) against a stub budget command named from `usage-budget.sh seams`: a two-round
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
#   TG  THE TEST-INTEGRITY GUARD at `start` (RH_GUARD_CMD; every other leg's arm succeeds, so no golden moves).
#       Unattended (LOOMWRIGHT_PHASE_DIR set) + a failed arm (the stub, and the real guard-arm.sh with no session
#       id) ⇒ `guard-arm.sh arm review-heal` ran, then `done` ESCALATED test_guard_unarmed before any spawn:
#       escalation_cause other, remaining 0, no round, no postmortem, the message / PR comment led by
#       `test_guard_unarmed: <reason>`, the notification naming it, the claim released; attended ⇒ the drain goes
#       on (the validate spawn) with sidecar `guard_armed: failed: …` and one stderr line; `--skip-test-guard`
#       unattended ⇒ the drain goes on, sidecar `guard_decision: skipped_by_flag` beside the failure reason; a
#       successful arm (the real guard-arm.sh with a session id) ⇒ the same instruction as the stubbed arm, sidecar
#       `guard_armed: ok`; `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1` never satisfies the gate; --skip-test-guard without
#       --start drain ⇒ exit 2; unattended + a failed arm in host mode with an unsafe gate root ⇒ the Supervisor
#       driver's not_applicable reading ⇒ the drain goes on. Mutation controls on scratch copies: the arm call
#       deleted from rh_start, the flag read dropped, the LOOMWRIGHT_PHASE_DIR test dropped, the not_applicable
#       reading dropped — each turns its case red.
#   TR  THE TRUSTED-ROOT REFUSAL at `round` (RH_TRUSTED_ROOT_CMD; the _common/ stub answers clean, so no golden moves;
#       the golden trusted-root-changed-escalated pins the refusal byte for byte). Through the driver's DEFAULT read (git
#       fetch from a local fixture origin + the real classify-risk.sh --trusted-root): one case per entry of the
#       classifier's own TRUSTED_ROOT_ANYDEPTH / TRUSTED_ROOT_ROOTONLY (read from the script) ⇒ ESCALATED
#       trusted_root_changed before any spawn, cause other, ONE comment naming the lowercased path, the notification;
#       a deleted .agent/rules file and a renamed CLAUDE.md likewise; a fork PR (GitHub's flag, and the launcher's
#       LOOMWRIGHT_PR_IS_FORK=1) ⇒ trusted_root_changed, never fork_no_push; a base the fetch cannot read and a head the
#       fetched refs do not hold ⇒ trusted_root_unreadable naming the cause; a clean diff ⇒ the validate spawn. Through
#       stubbed answers: the seam argv, unclassifiable / empty / unparseable / non-string / two-line answers ⇒
#       trusted_root_unreadable (never clean), the comment's path list capped at 10 with a count; a head that moves to a
#       CLAUDE.md change ⇒ the next round refuses. A doc-order pin: the `classify-risk.sh" --trusted-root` line precedes
#       the first `git checkout "$HEAD_REF"` in commands/review-pr.md, agents/review-pr.md and the skill. Mutation
#       controls: the call deleted, the path list dropped from the comment, empty output read as clean, the check on the
#       first round only, the check skipped on a fork, a classifier applying only the any-depth half, a classifier
#       without --no-renames, the doc line moved below the checkout — each turns its case red.
#   DS  THE DRAIN_FIX WRITE SEAT at `start` (RH_ROUTING_CMD; every other leg runs the real resolver over fixtures with
#       no routing, so no golden moves). The real resolver from a marked drain worktree whose run root routes drain_fix
#       ⇒ the fix worker spawn carries write_seat (provider, model, on_unavailable, source config, prompt_file /
#       out_file in LOOMWRIGHT_DRAIN_SEAT_DIR) and the skill's `Write seat:` line with them filled in; unset ⇒ a driver
#       mktemp dir, removed at finish; one `seat_routing drain_fix …` stderr line at start and none after; resolved
#       once (a counting stub, across a stopped worker's re-spawn); unrouted ⇒ no write_seat key; a strict empty
#       PROVIDER ⇒ no fix worker, ESCALATED push_failed `write_seat_failed:…`, cause other; LOOMWRIGHT_PR_IS_FORK=1 on
#       a routed drain ⇒ no fix worker and a fixture bare origin's head ref unchanged (zero pushes).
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
# PARTS AND POOL GROUPS (2026-12-11): the legs live in test-review-heal-next-step.d/, one part per section, and
# run as pool groups (part-groups-lib.sh) so no one process runs past the per-test cap on a busy machine: the
# whole file took 447 s on a quiet CI runner. 00-defs.sh holds what more than one part reads. G, A, S and E stay
# in one group: S and E check every instruction G and A emitted. Default: group 1; --group <g>; --all.
RH_PARTS="01-golden 02-fallback 03-no-merge 04-enums 05-report 06-wait 07-branches 08-nonrequired 09-transient 10-cheap 11-claim 12-budget 13-budget-enum 14-prose-pins 15-mutants 16-test-guard 17-trusted-root 18-drain-fix-seat"
RH_GROUPS="1=01-golden,02-fallback,03-no-merge,04-enums,05-report,06-wait 2=07-branches,18-drain-fix-seat 3=08-nonrequired,09-transient,10-cheap,12-budget,13-budget-enum 4=11-claim,14-prose-pins 5=15-mutants,16-test-guard,17-trusted-root"
. "$HERE/part-groups-lib.sh"   # pg_select; pg_want; pg_tick
pg_select "$HERE/test-review-heal-next-step.sh" "$RH_PARTS" "$RH_GROUPS" "$@" || exit 1
echo "== test-review-heal-next-step: $PG_LABEL =="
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
clean_verdict named_required claimed claim_unreadable claim_lost claim_holder_not_in_session trusted_root_changed"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass + 1)); }
no() { echo "FAIL: $1"; fail=$((fail + 1)); }

# THE BUDGET: every round close records through automate-budget.sh. Every leg but U runs with the kill switch on,
# so no leg reaches a real budget source on the machine running this test, and the budget command setting is unset
# (U names its own stub). The setting NAMES come from the core reader's `usage-budget.sh seams`.
SEAMS="$(bash "$HERE/usage-budget.sh" seams)"
seam() { printf '%s\n' "$SEAMS" | sed -n "s/^$1=//p"; }
SW_VAR="$(seam env_switch)"; BC_VAR="$(seam env_cmd)"; WD_VAR="$(seam env_watchdog)"
[ -n "$SW_VAR" ] && [ -n "$BC_VAR" ] && [ -n "$WD_VAR" ] \
  || { echo "FAIL: usage-budget.sh seams is incomplete — cannot keep the budget off"; exit 1; }
export "$SW_VAR=off"
unset "$BC_VAR"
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
  for nm in wait probe rules escalation trusted-root; do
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
    # the trusted-root read: the sequential stub fed from trusted-root.lines (_common/ answers clean, so no golden
    # moves), logging to its own file so calls.log stays as it was; a leg sets DRV_TRUSTED_ROOT_CMD (empty = the
    # driver's default fetch + the real classify-risk.sh)
    export RH_TRUSTED_ROOT_CMD="${DRV_TRUSTED_ROOT_CMD-env RH_CALLS=$C/trusted-root.log $C_BIN/seq trusted-root}"
    # the PR claim: out of scope (acme is not a claim owner) unless a leg sets DRV_CLAIM_*; a case with a
    # claim.tsv (or a leg's DRV_CLAIM_CMD) answers through the stand-in above
    unset LOOMWRIGHT_CLAIM_OWNERS LOOMWRIGHT_CLAIM_HOLDER RH_CLAIM_CMD
    # the usage budget reads the settings this session loads: only the case's own HOME and root, never the
    # suite's (a setting installed on the machine, an Orca terminal, managed settings)
    unset CLAUDE_CONFIG_DIR LOOMWRIGHT_CLAUDE_SETTINGS ORCA_PANE_KEY ORCA_AGENT_PANE
    export LOOMWRIGHT_CLAUDE_MANAGED_SETTINGS=""
    # the launcher's review-only signal: never inherited from the suite's own env; a leg sets DRV_PR_IS_FORK
    unset LOOMWRIGHT_PR_IS_FORK
    [ -n "${DRV_PR_IS_FORK:-}" ] && export LOOMWRIGHT_PR_IS_FORK="$DRV_PR_IS_FORK"
    # the drain_fix seat: the real resolver (no routing in any fixture, so no golden moves) unless a leg sets
    # DRV_ROUTING_CMD; the dispatcher's seat scratch dir is never inherited either — a leg sets DRV_SEAT_DIR
    unset RH_ROUTING_CMD LOOMWRIGHT_DRAIN_SEAT_DIR
    [ -n "${DRV_ROUTING_CMD:-}" ] && export RH_ROUTING_CMD="$DRV_ROUTING_CMD"
    [ -n "${DRV_SEAT_DIR:-}" ] && export LOOMWRIGHT_DRAIN_SEAT_DIR="$DRV_SEAT_DIR"
    # the unattended signal (an /automate phase session exports it, and this suite runs inside one): never
    # inherited — every case is attended unless a leg sets DRV_PHASE_DIR. The guard arm succeeds (`true`) unless a
    # leg sets DRV_GUARD_CMD (empty = the real guard-arm.sh), so the goldens stay byte-identical
    unset LOOMWRIGHT_PHASE_DIR
    [ -n "${DRV_PHASE_DIR:-}" ] && export LOOMWRIGHT_PHASE_DIR="$DRV_PHASE_DIR"
    export RH_GUARD_CMD="${DRV_GUARD_CMD-true}"
    # host mode (the guard's not_applicable reading): never inherited either; a leg sets DRV_HOST_MODE (+ DRV_TMPDIR)
    unset LOOMWRIGHT_HOST_MODE
    [ -n "${DRV_HOST_MODE:-}" ] && export LOOMWRIGHT_HOST_MODE="$DRV_HOST_MODE"
    [ -n "${DRV_TMPDIR:-}" ] && export TMPDIR="$DRV_TMPDIR"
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

RH_D="$HERE/test-review-heal-next-step.d"; RH_DONE=""
rh_part() { [ -r "$RH_D/$1.sh" ] || { no "test part missing or unreadable: test-review-heal-next-step.d/$1.sh"; return 1; }; RH_DONE="$RH_DONE $1"; pg_tick "$1"; }
[ -r "$RH_D/00-defs.sh" ] || { echo "FAIL: missing test-review-heal-next-step.d/00-defs.sh"; exit 1; }; . "$RH_D/00-defs.sh"
pg_want 01-golden && rh_part 01-golden && . "$RH_D/01-golden.sh"
pg_want 02-fallback && rh_part 02-fallback && . "$RH_D/02-fallback.sh"
pg_want 03-no-merge && rh_part 03-no-merge && . "$RH_D/03-no-merge.sh"
pg_want 04-enums && rh_part 04-enums && . "$RH_D/04-enums.sh"
pg_want 05-report && rh_part 05-report && . "$RH_D/05-report.sh"
pg_want 06-wait && rh_part 06-wait && . "$RH_D/06-wait.sh"
pg_want 07-branches && rh_part 07-branches && . "$RH_D/07-branches.sh"
pg_want 08-nonrequired && rh_part 08-nonrequired && . "$RH_D/08-nonrequired.sh"
pg_want 09-transient && rh_part 09-transient && . "$RH_D/09-transient.sh"
pg_want 10-cheap && rh_part 10-cheap && . "$RH_D/10-cheap.sh"
pg_want 11-claim && rh_part 11-claim && . "$RH_D/11-claim.sh"
pg_want 12-budget && rh_part 12-budget && . "$RH_D/12-budget.sh"
pg_want 13-budget-enum && rh_part 13-budget-enum && . "$RH_D/13-budget-enum.sh"
pg_want 14-prose-pins && rh_part 14-prose-pins && . "$RH_D/14-prose-pins.sh"
pg_want 15-mutants && rh_part 15-mutants && . "$RH_D/15-mutants.sh"
pg_want 16-test-guard && rh_part 16-test-guard && . "$RH_D/16-test-guard.sh"
pg_want 17-trusted-root && rh_part 17-trusted-root && . "$RH_D/17-trusted-root.sh"
pg_want 18-drain-fix-seat && rh_part 18-drain-fix-seat && . "$RH_D/18-drain-fix-seat.sh"
pg_tick
[ "$RH_DONE " = "$PG_SEL" ] || no "parts sourced ($RH_DONE) differ from the parts selected ($PG_SEL): an RH_PARTS entry has no source line"
echo "PASS: $pass FAIL: $fail ($PG_LABEL)"
[ "$fail" -eq 0 ]
