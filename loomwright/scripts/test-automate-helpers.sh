#!/usr/bin/env bash
# test-automate-helpers.sh — self-tests for automate-helpers.sh (the `/automate`
# engine's pure-logic helpers). Runs in isolated temp dirs (never touches the real
# .supervisor/). Puts a STUBBED `gh` (and `git`) on PATH so reconcile + the
# auto-merge gate are exercised without any real GitHub call — NOTHING is ever
# merged. Exit 0 = all pass, 1 = any failure. Mirrors test-dispatch-pr-review.sh /
# test-measure-heal-signal.sh conventions. UNCOUNTED by the doc-currency gate.
#
# Covers (per the brief's Outcomes Rubric "Scriptable self-tests pass"):
#   A. config suppress/restore: normal restore, absent-file restore DELETES config,
#      malformed pre-existing config ABORTS (exit 2), crash-stranded backup restored;
#      AND (A7) config-orig is CALL-ORDER-INDEPENDENT — after config-suppress has
#      rewritten the live config to auto_review:false it reads the backup, so the
#      recorded auto_review_original keeps true/false/absent distinguishable;
#      plus both arms of the backup-given-but-missing FALLBACK (load-bearing
#      pre-suppress; a pinned known limit post-suppress).
#   B. run-file: atomic write produces a parseable file; append-only ## Progress
#      never loses prior lines; queue check-off flips the box (+ skipped form);
#      `remaining` counts ONLY "- [ ]" lines; (B9) runfile-write / progress-append /
#      queue-checkoff fail CLOSED — empty stdin, no title, no Status/Queue, a dropped
#      Progress prefix, the failed-awk pipe shape and a titleless target all leave the
#      run file byte-unchanged, with positive controls and a validation-removed mutant.
#      (B10, automate-followups/32 Part C) `## Current` moves only through a helper:
#      current-set's byte-diff (only the item/pause_reason lines move), every refusal
#      (exit 1, byte-unchanged), idempotency, pr/branch retention vs reset, the
#      run-level form; progress-append's current_not_set guard (exit 3, line kept;
#      `parked ` not guarded; the picked-mismatch arm with `./` and suffix forms) and
#      a w1-10 replay; current-rebuild against a stubbed gh (OPEN/MERGED/CLOSED/failing)
#      and its pause_reason null (B10i2, automate-followups/36 A3, mutant-controlled)
#      with foreign-PR, not-in-Queue and no-picked negatives; three gated mutants.
#      (ESC, automate-followups/31) escalation-cause: the s2-c/s2-d replays
#      (check_red_unrelated / check_pending), the related-file and tested-script
#      cases, every unreadable case failing closed to check_red, `other`, a gated
#      name-only-classifier mutant, a no-rerun/merge/push static scan; and
#      current-escalation's placement, idempotency, null removal and refusals.
#      Review iteration 1: every command of a failed step counts (two-command step,
#      mixed failed steps, no Run block ⇒ check_red; valid mutant), red before pending,
#      and current-set dropping the line on leaving `escalated` / a changed item.
#      V5: spaced (matrix) check names — `test (18.x)` pending and `build (ubuntu-latest)`
#      red keep the whole name + run id through the shared wait-for-checks-line.sh reader
#      and current-escalation; the shared word-split reader mutant; missing reader ⇒ check_red.
#   C. folder / backlog-doc resolvers (skip ## Status: done; documented order).
#   D. resume-glob lists only run files (is_run_file: `# Automate Run:` title) not
#      done — §6 result sidecars excluded, with a validated is_run_file mutant;
#      (D0b, automate-followups/19) the TOLERATED title forms — BOM, extra/no/inner
#      whitespace, lower case, 3-space indent — are listed one fixture each, while H2,
#      4-space- and tab-indented lines stay unlisted; the write validators accept a
#      tolerated title; two gated mutants (exact-match restored, indent cap lifted);
#      resume reconcile: belief pending but gh says merged ⇒ merged; belief checked
#      but gh says open ⇒ awaiting_merge; gh unreadable ⇒ awaiting_merge (fail closed);
#      gh CLOSED-unmerged ⇒ gone.
#   E. auto-merge gate fail-CLOSED on EACH of conditions 1-6 individually (incl.
#      both arms of cond. 2 base/SHA, both blocking reviewDecision arms CHANGES_REQUESTED
#      and REVIEW_REQUIRED of cond. 3, both arms of cond. 5 checks/rubric, and cond. 6
#      high_risk on `true` / `null` / missing / a non-boolean string / the JSON STRING
#      `"false"` (type-erasure guard: MERGE only on the JSON boolean; the same string-`"false"`
#      guard on cond. 3 `unresolved_human_thread`) — plus
#      `trust_unprotected: true` NOT overriding cond. 6), plus malformed-ctx
#      (ctx_unreadable) and a merge-command failure (merge_command_failed); AND the
#      all-pass MERGE case (`high_risk: false` + every other condition) fires
#      `gh pr merge --squash --match-head-commit <checked head>` exactly once; AND a head
#      that moves between the checks and the merge parks merge_command_failed with
#      nothing merged (the stub models GitHub's SHA-pin refusal); AND a mutation control (cond 6 deleted from a
#      COPY of gate_eval, gated on non-empty + differs + `bash -n`) turns the cond-6 PARK
#      cases red while the MERGE case stays green.
#   R. gate-eval condition 7 — the rules gate (section letter "R": "F" is already
#      learning-emit). A stub sibling rules-gate-verdict.sh (default verdict `none`, so
#      every Section E case is unchanged) drives: fail ⇒ PARK: rules_check_failed (<≤3
#      countable ids>), ok ⇒ MERGE, unresolved ⇒ rules_check_unresolved, unstamped with
#      countable ⇒ rules_unstamped (message text picked by the optional
#      unstamped_reason: drift with 0 live countable / legacy stamp get their own text, an
#      unknown reason still parks), none (advisory-only, even failing) ⇒ MERGE,
#      cmd_disabled ⇒ rules_cmd_disabled, every unreadable shape (non-JSON, empty,
#      non-object, missing/null/non-string/unknown verdict, non-zero exit, helper absent)
#      ⇒ rules_gate_unreadable; the refused ctx keys rules_gate/rules_ok/rules_check with
#      a call-log proof the helper never ran; cond-6-before-cond-7 precedence; two gated
#      mutants (PARK test deleted ⇒ MERGE; invocation commented out ⇒ fail-closed
#      rules_gate_unreadable) + a positive control; and an end-to-end leg against the
#      REAL rules-gate-verdict.sh / rules-check.sh / rules-replay-lib.sh siblings.
#      R11 (automate-followups/16): cond 7's checkout pin, on the harness's REAL git
#      checkout ($E_ROOT, whose HEAD the gh stub reports) — stale HEAD / non-checkout /
#      no-commit root ⇒ rules_gate_head_mismatch (a missing root names no base, so cond 2
#      parks it first ⇒ base_branch_unresolved); tracked edit, deletion,
#      staged file, untracked file (also under status.showUntrackedFiles=no), dirt in
#      the harness dir outside agent-memory, a nested x/.supervisor/, dirt seen from a
#      subdirectory --root, and a failing `git status` ⇒ rules_gate_dirty_tree — each
#      with 0 merges and the helper never called; .supervisor/-only, agent-memory-only
#      and ignored-only dirt still let the verdict decide; cond 6 still precedes the
#      pin; gated mutants (each pin deleted ⇒ its leg MERGEs) with an un-mutated control.
#      R11f (review iteration 1): local-only git state cannot hide dirt — assume-unchanged
#      and skip-worktree flags, .git/info/exclude, core.excludesFile, a self-ignoring
#      untracked .gitignore, env-injected config (GIT_CONFIG_COUNT) and a --root inside
#      .git/ (show-toplevel fails) all park rules_gate_dirty_tree; an untracked .gitignore
#      inside a committed-ignored directory does not; each new read has a gated mutant.
#      R11j-m (owner fix-now): a global excludesFile reached through [include] /
#      [includeIf] is honoured; one spelled through a directory alias of the checkout, or a
#      symlink into it, is not; submodules under a committed ignore=all (dirty, stale
#      commit, own info/exclude, own assume-unchanged) park while a clean pinned one
#      merges with both index files untouched; gated mutants for each.
#   F. learning-emit (engine-native ground-truth POSTMORTEM_RESULT line): happy path
#      (fix_cycles>0 → one drain_churn entry, review_rounds==fix_cycles), the zero-rule
#      (fix_cycles==0 non-escalated → categories:[] + review_rounds:0), zero-cycle
#      ESCALATED (→ review_rounds:1 + one drain_escalation entry), idempotency skip,
#      missing-field degrade, jq-absent no-write, fetch-fail integer-0 degrade,
#      injection-safe jq args, self_heal_misses derivation, read-postmortem visibility,
#      and the degraded-then-corrective emit (a degraded first emit must NOT block a
#      later complete one) with a legacy-key mutation control + skip-arm no-regression,
#      the REALISTIC degraded shape (--number passed, so both lines share repo#number)
#      + the floor-raising downstream join, degraded-after-degraded in isolation, and
#      empty-string-only changed_paths classified DEGRADED; PLUS --self-heal-rounds
#      (F14–F19): self_heal_rounds + one self_heal_churn entry asserted through the REAL
#      read-postmortem.sh output, a no-flag byte-identity pin against the base-commit
#      helper, fail-safe normalization + the restated zero-rule, self-heal-before-drain
#      ordering, key-unchanged idempotency, and a validated mutation control; PLUS (F20)
#      a flag-first call (ledger path omitted: --repo / --run-id / --help / empty first
#      arg) writes nothing in the cwd and prints ONE stderr usage line, with a mutation control.
#   G. brief-repair (fail-SAFE evidence-positive engine seam, v15.65.0): MERGED ⇒
#      the sibling reconcile-jobs.sh --repair --evidence moves the brief (AC-1/2/3/8),
#      OPEN/CLOSED ⇒ skipped with the reconciler NOT invoked (AC-6), TEN separate
#      fail-safe groups each proving run file / ## Status / gate-eval decision /
#      merge.log / brief unchanged (AC-5) — incl. the reconciler-REFUSED branch
#      (a colliding done/ file) and the missing-argument guard with gh never
#      asked — the two SKILL §6 seam pins with per-line
#      mutants (AC-9a), and the invocation-removed helper mutant beside real siblings
#      behind a positive gate (AC-9b).
#   H6. reconcile-status promotes a `## Status: brief-shipped` requirement on the
#      same merged-PR evidence as any other not-done file (owner decision
#      2026-10-13, #447): a plan row in the dry run, the §6 shape APPENDED under
#      the kept heading under --apply, an idempotent re-run; with no evidence (PR
#      open, self-citing diff, all-.supervisor/ diff, trail PR, no candidate) or a
#      parked heading, only the info row and a byte-unchanged file; mutation
#      control — the old unconditional early return restored ⇒ never promoted.
#   H7. reconcile-status never takes the engine's own trail PR as evidence: a
#      proposed/ draft and a Queue requirement cited ONLY by a merged
#      chore/<run_id>-trail-<n> PR body get no plan line (run
#      automate-2026-10-01-142337: proposed/ drafts read "would stamp done
#      (PR #321)", a trail PR); a trail candidate ahead of the real PR is
#      skipped, not fatal (the plan names the real PR); a near-miss branch
#      (`chore/x-trail-final`) is still evidence; mutation control — the
#      exclusion line neutered in a copy of the helper ⇒ the draft plans again.
#   H8. reconcile-status judges a body citation by the PR's DIFF: a PR that adds
#      the cited requirement (PR #359 queued meta-sync-followups/04 and read
#      "would stamp done") gets no plan line, while the same PR without it in
#      its diff does; an all-.supervisor/ diff is never evidence, on the
#      body-citation AND the branch-slug path (H8e); an unreadable
#      or truncated diff is no evidence, and a >100-file diff is re-read through
#      the paginated REST endpoint; mutation controls neuter each of the two
#      new checks in a copy of the helper and watch the leg go red.
#   H9. reconcile-status takes a body citation only on an IMPLEMENTS-shaped
#      line (2026-10-11: PR #470/#482/#457 bodies MENTIONED five requirements
#      and the dry run planned them done; PR #484's short-form citation was
#      missed because GitHub search does not find the full path): a passing
#      mention plans nothing; `Implements <full path>`, `Implements <short
#      slug>`, `Closes <id> (<path>)` and bold `Requirement:` plan; second-
#      clause, longer-slug, nested-dir and verb-prefix near misses do not; a
#      `proposed`/`parked` heading and a top-level task plan are never
#      candidates; mutation controls restore the any-mention rule, the
#      full-path search, the status gate and the task-plan skip, each red.
#   I. ceiling-check (red-team-hardening/06, PICK-time token ceiling; section letter
#      "I" — "H" is already used in-body by the reconcile-status H1-H9 tests above):
#      under-max
#      prints OK; over-max prints PARK: token_ceiling + non-zero total/max; a
#      LEDGER_UNREADABLE=1 reader answer PARKs as ledger_unreadable (fail CLOSED);
#      a missing run file dies (bad usage); a non-integer max_tokens dies; PLUS the
#      AC-mandated mutation control — a read-token-ledger.sh mutant whose numf()
#      always returns 0 makes the known-over-ceiling seam fixture wrongly print OK,
#      proving the breach-parks check is load-bearing, not vacuous.
#   W. plan-waves (parallel-automate/04, read-only wave planner; fixtures in mktemp -d with --root
#      = the fixture root): disjoint items share a wave; literal-prefix intersection; companion
#      expansion (file rules, "new" rules, directory entries); dependency ordering incl. an in-set
#      ../other dep; run-file merged-done / skipped / ABANDONED / two-heading done; a BOM +
#      lower-case titled run file still parsed as a run file (W6c); parked, pending
#      and transitive blocks; missing/unknown/malformed Touches runs alone; undeclared queue = one
#      per wave; explicit + implicit cycles, unknown ids and missing plan-set items exit 1 with empty
#      stdout; --max; malformed
#      or jq-less companions fail closed; fenced sections ignored; the harness-port shape; the
#      five-item fixture byte-for-byte; usage errors; read-only (spy git/gh); every real
#      parallel-automate Touches parses (SKIP when the gitignored queue is absent); the shipped
#      companions.json new rules cover check-doc-currency.sh FILES; two mutation controls.
#   X. plan-waves --explain / --lint (parallel-automate/10, same W harness): every --explain reason
#      shape on a fixture that produces it, the wave/blocked lines unchanged under --explain, errors
#      still exit 1 with empty stdout; --lint flags every malformed Touches / Depends on shape with
#      its line and reason, a declared `unknown` is `ok (declared unknown)` (exit 0), a missing
#      Depends on alone exits 1, dir / run-file / item-list / single-item inputs, no --max needed;
#      lint `ok` ⇔ the planner reads the section as known on every shape (one grammar); read-only;
#      a mutation control (a grammar copy that accepts a parenthetical turns X3 red); --explain
#      state never leaks into a later default call in the same shell (X2b); the three hand-copied
#      Touches grammars (helper / automate-dismissed.sh / propose-from-verify.sh) agree token-for-token (X7).
#   QG. automate-speed/01 (unanswered questions never hold a curated or parked run): queue-confirm
#      (QG1) — backlog n ≤ limit skips with the exact line (n == limit included), n > limit asks,
#      folder/prompt/unknown sources ask, --lane-backlog prints intake.md's lane reason byte for
#      byte, a signed / non-integer / leading-zero / >9-digit count asks with nothing on stderr,
#      a 9-digit count (the largest accepted) is judged normally,
#      a missing or extra argument exits 1; park-ask-gate (QG2, stubbed gh) — fix-now allowed only
#      on a written awaiting_merge park + this PR's merge-watch marker + an exact OPEN read,
#      MERGED / CLOSED / other / unreadable / `{}` ⇒ unavailable, a closed-out (done) item ⇒
#      unavailable, a `running` item, a missing or foreign marker, a foreign item or PR, a
#      missing / unreadable / item-less run file ⇒ refuse, usage errors exit 1, READ-ONLY, the
#      delayed-marker leg (marker ~2s after a --wait 5 call ⇒ ask) and a --wait 1 refusal; the
#      park-first order leg (QG3) over automate-next-step.sh's park / decide steps and the intake.md leg (QG4).
#      Every leg has a gated mutant (anchor unique, non-empty, differs, `bash -n`; prose mutants:
#      non-empty, differs, no line lost) that turns it red.
#   RZ / MI. parallel-automate/18b (right-size verdict + merge-items; hermetic trees, fixtures/right-size/):
#      small ⇒ ranked, capped merge candidates (shared files, same chain, same folder); never a parked /
#      proposed / done / operator-run / cycle-forming one; large by files / parts / both; the
#      right_size_small config key; unknown Touches never small; plan-doc sections + Measurements lines;
#      --json shape; exit 1 + empty stdout on errors; the ms/09+10 and iq/02-shaped checks; merge-items'
#      af/17 + af/25 golden and its difference from the hand merge, dependents re-pointed, the lost-line
#      post-check (body / Touches / Depends on) and refusals writing nothing; gated mutants (AC17 i-iii + pins).
#   TR / TB / TS. tier routing (22-tier; a hermetic git tree, items under its .supervisor/requirements/): tier's
#      trivial / standard / risky verdicts (the shared source/test split, classify-risk --paths incl. terraform/ and
#      packages/contracts/, its reasons and +N more cap; Touches unknown, item unreadable, config malformed, a
#      failing / null / missing classify-risk never trivial; the two thresholds; Part / Rule-conflicts headings;
#      --override and its risky refusal; several inputs in order; writes nothing); tier-brief's brief (9 sections,
#      verify-provides --parse-only, rubric + criteria verbatim, lanes / provides, refusals writing nothing);
#      tier-scope ok / over; gated mutants for the brief's pins.
#   BL. parallel-automate/18a (item-state / backlog / backlog-stamp; hermetic trees, fixtures/backlog-state/):
#      every fixture item reads its README state (every state of the closed set covered) and the totals sum
#      to the item count; the appended done stamp, a lane claim, a parked item's stale_run, conflict with
#      both dates, Kept open settling and re-raising, parked-into-X, gh failing ⇒ unverified, the one
#      right-size call, --unknown / --verify-list writing nothing, backlog-stamp's shapes and refusals;
#      gated mutants for the line-level pins. BL13 (dismissed-followups/01): a real-shape follow-up draft
#      reads follow_up, aged from its ledger row (else mtime, labelled; an unreadable ledger says so).
#   FU. dismissed-followups/01 (followup-bundle / followup-nudge; git checkouts in mktemp, real drafts from
#      dismissed-drafts + dismissed-decide): the dry run prints exactly the file --confirm writes and writes
#      nothing; --confirm adds ONE file, removes exactly the named drafts, one Progress line per draft with a
#      run file; every refusal writes nothing; a bundled per-finding / summary draft is not re-reported by
#      dismissed-drafts; injected finding text stays `> `-quoted; the nudge line and its threshold; gated mutants.
#   SG. standalone guard (issue #994; 20-standalone-guard): SG1 static — no part opens a cd group that runs
#      on after a failed cd (test-automate-trail.sh's scan, with its planted-shape control); SG3 — such a
#      group stops for an empty and a missing directory, and cd is this runner's empty-operand-refusing
#      function; SG2 — each part's first command is the re-exec guard naming itself, checked BEFORE a copy
#      is run alone from a scratch checkout with sentinel .supervisor/automate/ files beside a stub runner.
#   CS. closeout-settle (21-closeout-settle; the shared fixtures/closeout-leftover/ cases, each a real
#      scratch repo + the REAL closeout --no-trail piped to the REAL settle): every cases.tsv row under
#      --cleanup auto (safe ⇒ cleaned, one `closeout: cleaned` Progress line each, ends complete) and
#      --cleanup ask (nothing cleaned; 8-column rows, columns 1–6 = closeout-classify's, the class and
#      the command glob); --record-marker written only at ## Current done (line 1 the human summary),
#      removed on complete; a run_lock_held row passed through and a live lock holder cleaning nothing;
#      fail closed on no --pr / gh failing / no run file / no closeout: line; --cleanup's ask fallback;
#      static: one SETTLE_TABLE, one salvage gate (_co_wt_remove), no executed push/merge/reset/stash.
#   AP. gate-eval and the per-repo automation profile (22-required-reviews; sourced in base order before
#      07-rules-gate, which tears Section E's harness down): the REAL sibling automation-profile.sh beside
#      the gate copy, a scratch store via LOOMWRIGHT_AUTOMATION_PROFILE_DIR. merge: never parks
#      merge_disabled_by_profile before condition 1; a ctx required_reviews is refused; condition 3b counts
#      distinct non-author accounts whose latest APPROVED/CHANGES_REQUESTED/DISMISSED review is APPROVED on
#      the live head (required_reviews_unmet <have>/<N>, reviews_unreadable on any bad read, no read at 0);
#      profile trust_unprotected ORs into condition 4 and never overrides condition 6.
# >>> runner-only
#
# Layout (automate-speed/21): this file is the runner (header, shared setup, summary). The legs moved
# verbatim, in base order, into test-automate-helpers.d/NN-<name>.sh, sourced BY NAME at top level; a
# missing part aborts (exit 1). Section E's all-pass MERGE leg stays inline here, after 05-gate-eval.
# `bash test-automate-helpers.sh [<part>...]` (names without .sh) runs only those parts plus their
# prerequisites (the tah_prereq map in the loader below), in base order. With no argument it runs pool
# group 1 (TAH_GROUPS); `--group <g>` runs group g, `--all` every part in one process.
# <<< runner-only

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# $H is ONE file: the dispatcher's own _ah_bundle expansion of automate-helpers.sh with its
# automate-helpers.d/ family files inlined (parallel-automate/11), written beside a symlink to
# every other scripts/ entry — so each mutation `sed … "$H"` finds its text and every
# `$(dirname "$0")` sibling lookup resolves. Fails the whole suite if the bundle cannot be built.
ah_build_bundle() {
  local d e
  d="$(mktemp -d)" || return 1
  eval "$(awk '/^_ah_bundle\(\) \{$/,/^}$/' "$HERE/automate-helpers.sh")"
  local _ln; _ln=(); for e in "$HERE"/*; do
    [ "$e" = "$HERE/automate-helpers.sh" ] || _ln+=("$e")
  done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$d/" || return 1
  _ah_bundle "$HERE/automate-helpers.sh" > "$d/automate-helpers.sh" && [ -s "$d/automate-helpers.sh" ] || return 1
  echo "$d/automate-helpers.sh"
}
H="$(ah_build_bundle)" || { echo "FAIL: could not build the automate-helpers.sh bundle"; exit 1; }
# tah_gate_code <automate-helpers.sh> — the gate's decision code, the region GE_BODY_CKSUM pins and 05-gate-eval
# reads: from the shared condition-id list (`_GE_CONDITION_IDS=`) through gate_eval()'s closing `}` at column 0
# (the condition functions, the runner _ge_run and the entry). No such line prints nothing (the pin fails closed).
tah_gate_code() { awk '/^_GE_CONDITION_IDS=/ { on = 1 } on { print } on && /^gate_eval\(\) \{/ { g = 1 } g && /^}/ { exit }' "$1"; }

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

PR="https://github.com/acme/widgets/pull/42"

# ---- stub harness: a fake `gh` (+ `git`) on PATH, behavior driven by files in
# $STUBDIR so each test sets up the GitHub "reality" it wants. -----------------
make_stub_bin() {
  local bin="$1"
  mkdir -p "$bin"
  cat > "$bin/gh" <<'STUB'
#!/usr/bin/env bash
# Stub gh: reads canned responses from $GH_STUB_DIR.
#   pr view <url> --json ...<reviewDecision>...   -> cat pr-view-rd.json (or exit 1 if pr-view-rd-fail marker)
#   pr view <url> --json state,mergedAt,mergeCommit,headRefOid,baseRefName
#                                                  -> cat pr-view-merge.json (or exit 1 if pr-view-merge-fail marker):
#                                                     merge-verdict --replay's merge-facts read, matched on this exact
#                                                     field set (other helpers read `state,mergedAt` from pr-view.json)
#   pr view <url> --json ... (any OTHER field set) -> cat pr-view.json (or exit 1 if pr-view-fail marker)
#   pr merge --squash [--match-head-commit SHA] <url>
#                                                  -> append a line to merge.log, exit per marker;
#                                                     a merge-time-head file models a push that landed
#                                                     AFTER the gate's reads: like GitHub, a given
#                                                     --match-head-commit that differs from it is
#                                                     refused (MERGE_REFUSED, exit 1), and a merge
#                                                     WITHOUT the flag goes through regardless
#   api graphql -f query=...                       -> cat graphql.json (or exit 1 if graphql-fail marker)
#   api --method GET repos/.../rules/branches/<b>?… -> cat rulesets.json (default `[]`), logged to rulesets.log;
#                                                      a rulesets-fail marker exits 1 with an HTTP 500; a
#                                                      rulesets-error file holds verbatim error text (its
#                                                      `gh: ` lines to stderr, the rest to stdout), exit 1
#   api --method GET repos/<o>/<r>/rulesets/<id>     -> cat ruleset-detail-<id>.json (default: enforcement
#                                                      active, bypass_actors []), logged to ruleset-detail.log;
#                                                      a ruleset-detail-<id>-fail marker exits 1 (HTTP 404)
#   api repos/<o>/<r>/compare/<base>...<head>       -> cat compare.json (default behind_by 0), logged to compare.log;
#                                                      compare-fail exits 1, compare-sleep holds it N seconds,
#                                                      compare-moves reads behind_by 1 once merge.log has a merge
#   api repos/.../branches/main/protection          -> cat protection.json; protection-404 marker exits 1
#                                                      with "Not Found (HTTP 404)"; protection-fail
#                                                      marker exits 1 with an unrelated (non-404) error;
#                                                      a protection-error file holds verbatim error text:
#                                                      its `gh: ` lines go to stderr, the rest to stdout
#                                                      with no trailing newline (as gh prints a body), exit 1
set -u
if [ "${1:-}" = "pr" ] && [ "${2:-}" = "view" ]; then
  shift 2
  json_arg=""
  while [ $# -gt 0 ]; do
    if [ "$1" = "--json" ]; then json_arg="${2:-}"; fi
    shift
  done
  case "$json_arg" in
    *reviewDecision*)
      if [ -f "$GH_STUB_DIR/pr-view-rd-fail" ]; then exit 1; fi
      cat "$GH_STUB_DIR/pr-view-rd.json"
      exit 0
      ;;
    state)
      # 06d only (a pr-state-live marker): owner-note-queue's PR state — MERGED once merge.log holds a merge, else OPEN;
      # pr-state-force answers its own word (a lagging read); pr-state-fail exits 1. No marker ⇒ pr-view.json as before
      if [ ! -f "$GH_STUB_DIR/pr-state-live" ]; then [ ! -f "$GH_STUB_DIR/pr-view-fail" ] || exit 1; cat "$GH_STUB_DIR/pr-view.json"; exit 0; fi
      if [ -f "$GH_STUB_DIR/pr-state-fail" ]; then exit 1; fi
      if [ -f "$GH_STUB_DIR/pr-state-force" ]; then st="$(cat "$GH_STUB_DIR/pr-state-force")"
      elif grep -q '^MERGE_CALLED' "$GH_STUB_DIR/merge.log" 2>/dev/null; then st=MERGED; else st=OPEN; fi
      printf '{"state":"%s"}\n' "$st"; exit 0
      ;;
    state,mergedAt,mergeCommit,headRefOid,baseRefName)
      if [ -f "$GH_STUB_DIR/pr-view-merge-fail" ]; then exit 1; fi
      cat "$GH_STUB_DIR/pr-view-merge.json"
      exit 0
      ;;
    *)
      if [ -f "$GH_STUB_DIR/pr-view-fail" ]; then exit 1; fi
      cat "$GH_STUB_DIR/pr-view.json"
      exit 0
      ;;
  esac
fi
if [ "${1:-}" = "pr" ] && [ "${2:-}" = "merge" ]; then
  if [ -f "$GH_STUB_DIR/merge-time-head" ]; then
    mhc=""; prev=""
    for a in "$@"; do [ "$prev" = "--match-head-commit" ] && mhc="$a"; prev="$a"; done
    if [ -n "$mhc" ] && [ "$mhc" != "$(cat "$GH_STUB_DIR/merge-time-head")" ]; then
      echo "MERGE_REFUSED $*" >> "$GH_STUB_DIR/merge.log"; exit 1
    fi
  fi
  echo "MERGE_CALLED $*" >> "$GH_STUB_DIR/merge.log"
  if [ -f "$GH_STUB_DIR/merge-fail" ]; then exit 1; fi
  exit 0
fi
if [ "${1:-}" = "api" ] && [ "${2:-}" = "graphql" ]; then
  if [ -f "$GH_STUB_DIR/graphql-fail" ]; then exit 1; fi
  cat "$GH_STUB_DIR/graphql.json"
  exit 0
fi
if [ "${1:-}" = "api" ] && [ "${2:-}" = "--method" ] && case "${4:-}" in */rules/branches/*) true ;; *) false ;; esac; then
  echo "${4:-}" >> "$GH_STUB_DIR/rulesets.log"
  if [ -f "$GH_STUB_DIR/rulesets-fail" ]; then echo "gh: Internal Server Error (HTTP 500)" >&2; exit 1; fi
  if [ -f "$GH_STUB_DIR/rulesets-error" ]; then
    grep -v '^gh: ' "$GH_STUB_DIR/rulesets-error" | tr -d '\n'; grep '^gh: ' "$GH_STUB_DIR/rulesets-error" >&2; exit 1
  fi
  if [ -f "$GH_STUB_DIR/rulesets.json" ]; then cat "$GH_STUB_DIR/rulesets.json"; else echo '[]'; fi
  exit 0
fi
if [ "${1:-}" = "api" ] && [ "${2:-}" = "--method" ] && case "${4:-}" in repos/*/rulesets/*) true ;; *) false ;; esac; then
  # condition 4's per-ruleset detail read (gate-ruleset-bypass.sh): one GET per distinct ruleset_id
  rs_id="${4##*/}"
  echo "${4:-}" >> "$GH_STUB_DIR/ruleset-detail.log"
  if [ -f "$GH_STUB_DIR/ruleset-detail-$rs_id-fail" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
  if [ -f "$GH_STUB_DIR/ruleset-detail-$rs_id.json" ]; then cat "$GH_STUB_DIR/ruleset-detail-$rs_id.json"
  else printf '{"id":%s,"enforcement":"active","bypass_actors":[]}\n' "$rs_id"; fi
  exit 0
fi
if [ "${1:-}" = "api" ] && case "${2:-}" in repos/*/compare/*) true ;; *) false ;; esac; then
  # condition 9's base compare: compare.json (default behind_by 0 — the head contains the base), logged to
  # compare.log; a compare-fail marker exits 1; a compare-sleep file holds the call that many seconds.
  # Order matters: compare-sleep is read BEFORE the compare.log line is written. A concurrent case (06c W5/W6)
  # treats that line as "this call is asleep under the lock" and deletes compare-sleep at once; read after the
  # log write, a delete landing in between would skip the sleep and let the holder release before the waiter.
  cs="$(cat "$GH_STUB_DIR/compare-sleep" 2>/dev/null)" || cs=""
  echo "${2:-}" >> "$GH_STUB_DIR/compare.log"
  if [ -n "$cs" ]; then sleep "$cs"; fi
  if [ -f "$GH_STUB_DIR/compare-fail" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
  # compare-moves: the base moves once a merge went through (merge.log holds a MERGE_CALLED line), as GitHub's does
  if [ -f "$GH_STUB_DIR/compare-moves" ] && grep -q '^MERGE_CALLED' "$GH_STUB_DIR/merge.log" 2>/dev/null; then
    echo '{"status":"diverged","ahead_by":1,"behind_by":1}'; exit 0
  fi
  if [ -f "$GH_STUB_DIR/compare.json" ]; then cat "$GH_STUB_DIR/compare.json"; else echo '{"status":"ahead","ahead_by":1,"behind_by":0}'; fi
  exit 0
fi
if [ "${1:-}" = "api" ]; then
  if [ -f "$GH_STUB_DIR/protection-404" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
  if [ -f "$GH_STUB_DIR/protection-fail" ]; then echo "gh: Internal Server Error (HTTP 500)" >&2; exit 1; fi
  if [ -f "$GH_STUB_DIR/protection-error" ]; then
    grep -v '^gh: ' "$GH_STUB_DIR/protection-error" | tr -d '\n'; grep '^gh: ' "$GH_STUB_DIR/protection-error" >&2; exit 1
  fi
  cat "$GH_STUB_DIR/protection.json"
  exit 0
fi
exit 0
STUB
  chmod +x "$bin/gh"
}

run_h() { RUN_OUT="$( "$@" 2>/dev/null )"; RUN_RC=$?; }

# The automate-loop skill and the AUTOMATE_RUN doc are split indexes (parallel-automate/22): the prose
# seams below read their documented-order assembly (index segments + split files), never the index alone.
SPLIT_D="$(mktemp -d)"; SKILL_FILE="$SPLIT_D/automate-loop-skill.md"; RUN_DOC="$SPLIT_D/automate-run-all.md"
bash "$HERE/fixtures/automate-loop-split/assemble.sh" "$HERE/../skills/automate-loop/SKILL.md" "$SKILL_FILE" || no "cannot assemble skills/automate-loop/SKILL.md (index + split files)"
bash "$HERE/fixtures/automate-loop-split/assemble.sh" "$HERE/../docs/result-schemas/automate-run.md" "$RUN_DOC" || no "cannot assemble result-schemas/automate-run.md (index + split files)"
# >>> runner-only

# ---- legs: test-automate-helpers.d/<part>.sh (automate-speed/21) -------------------------------
# TAH_PARTS is the ONE part list (base order), TAH_PREREQ the ONE prerequisite map (<part>:<prerequisite>);
# no argument = every part, as before. "$@" is cleared before any part is sourced, so legs see the empty
# "$@" of base.
# bash 3.2 (macOS /bin/bash) treats `cd ""` as a successful no-op, so a fixture group `( cd "$X" || exit 1; … )`
# with an EMPTY $X ran on in the caller's directory. This cd (test-automate-trail.sh's, byte-for-byte) refuses
# an empty operand on every bash; 20-standalone-guard's SG3 pins it.
cd() { if [ "$#" -ge 1 ] && [ -z "$1" ]; then echo "cd: empty directory operand (a fixture path is unset)" >&2; return 1; fi; builtin cd "$@"; }
TAH_D="$HERE/test-automate-helpers.d"
TAH_PARTS="01-config 02-runfile 03-intake 04-resume 05-gate-eval-harness 05-gate-eval 05d-gate-eval-bypass 06-gate-eval-tail 20-merge-verdict 21-merge-verdict-replay 06b-overlap-gate 06c-base-current-lock 06d-owner-note-gate 22-required-reviews 07-rules-gate 08-learning-emit 09-brief-repair 10-reconcile-status 11-ceiling 12-meta 13-plan-waves 14-escalation 15-lane-seams 16-queue-gates 17-right-size 22-tier 18-backlog-fixture 18-backlog 18b-backlog-stamp 19-followup 20-standalone-guard 21-closeout-settle 23-intake-lookup"
TAH_PREREQ="05-gate-eval:05-gate-eval-harness 05d-gate-eval-bypass:05-gate-eval-harness 06-gate-eval-tail:05-gate-eval-harness 06b-overlap-gate:05-gate-eval-harness 06c-base-current-lock:05-gate-eval-harness 06d-owner-note-gate:05-gate-eval-harness 22-required-reviews:05-gate-eval-harness 07-rules-gate:05-gate-eval-harness 20-merge-verdict:05-gate-eval-harness 20-merge-verdict:05-gate-eval 20-merge-verdict:05d-gate-eval-bypass 20-merge-verdict:06-gate-eval-tail 21-merge-verdict-replay:05-gate-eval-harness 21-merge-verdict-replay:05-gate-eval 21-merge-verdict-replay:05d-gate-eval-bypass 21-merge-verdict-replay:06-gate-eval-tail 21-merge-verdict-replay:20-merge-verdict 18-backlog:18-backlog-fixture 18b-backlog-stamp:18-backlog-fixture"
tah_prereq() { local e; for e in $TAH_PREREQ; do [ "${e%%:*}" = "$1" ] && echo "${e#*:}"; done; }
# A part that does not parse would make `.` fail, skip every leg in it and leave the suite green, which
# the one-file base could not do. So a part must also pass `-n` before anything is sourced, under the
# SAME interpreter that will source it ($BASH), not whichever bash is first on PATH.
tah_part() {
  [ -f "$TAH_D/$1.sh" ] && [ -r "$TAH_D/$1.sh" ] || { echo "  FAIL: missing test part: test-automate-helpers.d/$1.sh"; exit 1; }
  "${BASH:-bash}" -n "$TAH_D/$1.sh" 2>/dev/null || { echo "  FAIL: test part does not parse (bash -n): test-automate-helpers.d/$1.sh"; exit 1; }
}
tah_known() { local p; for p in $TAH_PARTS; do [ "$p" = "$1" ] && return 0; done; return 1; }
# Every other place a part name is written must be a name in TAH_PARTS, or a part is silently never run:
# both sides of each TAH_PREREQ pair, each file in test-automate-helpers.d/, each tah_sel argument (the
# inline MERGE leg's guard), and BOTH copies on each source line (tah_run's argument and the sourced path).
for tah_e in $TAH_PREREQ; do
  tah_known "${tah_e%%:*}" || { echo "  FAIL: prerequisite map names a part not in TAH_PARTS: ${tah_e%%:*}"; exit 1; }
  tah_known "${tah_e#*:}" || { echo "  FAIL: prerequisite of ${tah_e%%:*} not in TAH_PARTS: ${tah_e#*:}"; exit 1; }
done
for tah_f in "$TAH_D"/*.sh; do
  [ -e "$tah_f" ] || continue
  tah_p="$(basename "$tah_f" .sh)"
  tah_known "$tah_p" || { echo "  FAIL: test part not in TAH_PARTS: test-automate-helpers.d/$tah_p.sh"; exit 1; }
done
# The runner reads its own text: its source lines must be exactly one `tah_run <p>` line sourcing
# $TAH_D/<p>.sh per TAH_PARTS entry, in TAH_PARTS order, and no other line may source from $TAH_D.
# Checked before any leg runs. (This comment, the grep pattern and the printf format are written so the
# grep does not match them.)
tah_want="$(for tah_p in $TAH_PARTS; do printf 'tah_run %s && . "%s/%s.sh"\n' "$tah_p" '$TAH_D' "$tah_p"; done)"
tah_have="$(grep -E '^tah_run |\. "\$TAH_D/' "${BASH_SOURCE[0]}")"
[ "$tah_have" = "$tah_want" ] || { echo "  FAIL: part-source lines differ from TAH_PARTS: want one 'tah_run <part> && . \"\$TAH_D/<part>.sh\"' per part, same name twice, in TAH_PARTS order"; exit 1; }
# Pool groups (part-groups-lib.sh): no argument runs group 1, `--group <g>` group g (test-automate-helpers.<g>.sh
# execs it, so the pool runs the groups at once), `--all` every part; part names select as below. A group's
# parts become the part list, so its prerequisites still come with it (keep a prerequisite in its parts'
# group, or it runs twice). The one deliberate exception: 18-backlog-fixture is in group 3 and is pulled into
# group 4 again as 18b-backlog-stamp's prerequisite, because both groups read the board it builds. It asserts
# nothing, so the second run adds its setup time to group 4, never a check. The map is checked before any
# leg: every part in exactly one group, a sibling
# per group >= 2. One process ran every part in 437 s on a quiet CI runner and timed out at 900 s on a
# loaded wave build (2026-12-11).
TAH_GROUPS="1=01-config,02-runfile,03-intake,04-resume,05-gate-eval-harness,05-gate-eval,05d-gate-eval-bypass,06-gate-eval-tail,20-merge-verdict,21-merge-verdict-replay,06b-overlap-gate,06c-base-current-lock,06d-owner-note-gate,22-required-reviews,07-rules-gate 2=08-learning-emit,09-brief-repair,10-reconcile-status,11-ceiling,12-meta,13-plan-waves,14-escalation,15-lane-seams,16-queue-gates 3=17-right-size,22-tier,18-backlog-fixture,18-backlog 4=18b-backlog-stamp,19-followup,20-standalone-guard,21-closeout-settle,23-intake-lookup"
. "$HERE/part-groups-lib.sh"   # pg_select; pg_tick: each part's wall time in the log
case "${1:-}" in
  ''|--group|--all) pg_select "$HERE/test-automate-helpers.sh" "$TAH_PARTS" "$TAH_GROUPS" "$@" || exit 1
                    echo "-- $PG_LABEL"; set -- $PG_SEL ;;
esac
TAH_ONLY=""; TAH_SEL=" $TAH_PARTS "
if [ "$#" -gt 0 ]; then
  TAH_ONLY=1; TAH_SEL=" "
  for tah_a in "$@"; do
    tah_known "$tah_a" || { echo "  FAIL: unknown test part: $tah_a (known: $TAH_PARTS)"; exit 1; }
    for tah_p in $(tah_prereq "$tah_a") "$tah_a"; do
      case "$TAH_SEL" in *" $tah_p "*) ;; *) TAH_SEL="$TAH_SEL$tah_p " ;; esac
    done
  done
fi
set --
tah_sel() {
  tah_known "$1" || { echo "  FAIL: part not in TAH_PARTS: $1"; exit 1; }
  case "$TAH_SEL" in *" $1 "*) return 0 ;; esac; return 1
}
# tah_done accumulates what was actually sourced, compared with tah_list (selection, base order) before
# RESULT: a backstop for a source line that is present but never executed.
tah_done=""
tah_run() { tah_sel "$1" || return 1; tah_part "$1"; tah_done="$tah_done $1"; pg_tick "$1"; }
tah_list=""; for tah_p in $TAH_PARTS; do tah_sel "$tah_p" && { tah_part "$tah_p"; tah_list="$tah_list $tah_p"; }; done
if [ -n "$TAH_ONLY" ]; then echo "== test-automate-helpers: parts$tah_list (in this order, prerequisites included) =="; fi
# <<< runner-only
tah_run 01-config && . "$TAH_D/01-config.sh"
tah_run 02-runfile && . "$TAH_D/02-runfile.sh"
tah_run 03-intake && . "$TAH_D/03-intake.sh"
tah_run 04-resume && . "$TAH_D/04-resume.sh"
tah_run 05-gate-eval-harness && . "$TAH_D/05-gate-eval-harness.sh"
tah_run 05-gate-eval && . "$TAH_D/05-gate-eval.sh"
# >>> runner-only
if tah_sel 05-gate-eval; then
# <<< runner-only
# --- All-pass MERGE fires `gh pr merge --squash` EXACTLY once, and the stub
# call log shows classify-risk.sh, gh pr view, gh api branches/.../protection,
# and the GraphQL threads query were each ACTUALLY invoked (AC1). ---
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ] \
   && grep -q -- '--squash' "$GH_STUB_DIR/merge.log" \
   && grep -qF -- "--match-head-commit $E_PR_HEAD" "$GH_STUB_DIR/merge.log" \
   && grep -qF "$PR" "$GH_STUB_DIR/merge.log"; then
  ok "gate all-pass: MERGE fires 'gh pr merge --squash --match-head-commit <checked head> <url>' exactly once"
else
  no "gate all-pass wrong (out='$RUN_OUT' merges=$(merges) log='$(cat "$GH_STUB_DIR/merge.log" 2>/dev/null)')"
fi

# >>> runner-only
fi
# <<< runner-only
tah_run 05d-gate-eval-bypass && . "$TAH_D/05d-gate-eval-bypass.sh"
tah_run 06-gate-eval-tail && . "$TAH_D/06-gate-eval-tail.sh"
tah_run 20-merge-verdict && . "$TAH_D/20-merge-verdict.sh"
tah_run 21-merge-verdict-replay && . "$TAH_D/21-merge-verdict-replay.sh"
tah_run 06b-overlap-gate && . "$TAH_D/06b-overlap-gate.sh"
tah_run 06c-base-current-lock && . "$TAH_D/06c-base-current-lock.sh"
tah_run 06d-owner-note-gate && . "$TAH_D/06d-owner-note-gate.sh"
tah_run 22-required-reviews && . "$TAH_D/22-required-reviews.sh"
tah_run 07-rules-gate && . "$TAH_D/07-rules-gate.sh"
tah_run 08-learning-emit && . "$TAH_D/08-learning-emit.sh"
tah_run 09-brief-repair && . "$TAH_D/09-brief-repair.sh"
tah_run 10-reconcile-status && . "$TAH_D/10-reconcile-status.sh"
tah_run 11-ceiling && . "$TAH_D/11-ceiling.sh"
tah_run 12-meta && . "$TAH_D/12-meta.sh"
tah_run 13-plan-waves && . "$TAH_D/13-plan-waves.sh"
tah_run 14-escalation && . "$TAH_D/14-escalation.sh"
tah_run 15-lane-seams && . "$TAH_D/15-lane-seams.sh"
tah_run 16-queue-gates && . "$TAH_D/16-queue-gates.sh"
tah_run 17-right-size && . "$TAH_D/17-right-size.sh"
tah_run 22-tier && . "$TAH_D/22-tier.sh"
tah_run 18-backlog-fixture && . "$TAH_D/18-backlog-fixture.sh"
tah_run 18-backlog && . "$TAH_D/18-backlog.sh"
tah_run 18b-backlog-stamp && . "$TAH_D/18b-backlog-stamp.sh"
tah_run 19-followup && . "$TAH_D/19-followup.sh"
tah_run 20-standalone-guard && . "$TAH_D/20-standalone-guard.sh"
tah_run 21-closeout-settle && . "$TAH_D/21-closeout-settle.sh"
tah_run 23-intake-lookup && . "$TAH_D/23-intake-lookup.sh"
# >>> runner-only
pg_tick
if [ -n "$TAH_ONLY" ]; then rm -rf "$SPLIT_D"; fi
[ "$tah_done" = "$tah_list" ] || { echo "  FAIL: parts sourced ($tah_done ) differ from parts selected ($tah_list ): a TAH_PARTS entry has no source line, or source lines are out of TAH_PARTS order"; exit 1; }
# <<< runner-only
# pr-claim 03: gate_eval() — the one merge executor — is byte-for-byte unchanged. The claim reaches it only through
# the env of the driver's child call (automate-next-step.sh), never through an edit here: its decision code (tah_gate_code:
# from `_GE_CONDITION_IDS=` through gate_eval()'s closing `}` at column 0) against a pinned cksum. A deliberate gate change re-pins this hash
# in the same change (and says why); a claim change never needs to. Last re-pin: auto-merge-configured-base —
# condition 2 resolves the base ONCE through the sibling resolve-base-branch.sh and requires the live base to equal
# it (the literal-`main` base check retired); condition 6 reuses that value as its diff base — a gate change.
# Re-pinned for merge-overlap-gate (Studio D80): condition 8, after condition 7, asks the sibling
# automate-lanes.sh merge-overlap and parks merge_overlap under the owner's `refuse` on a complex conflict or a
# failed check; `merge_overlap` joins the refused ctx keys — a gate change.
# Re-pinned for per-repo-automation-profile: the merge: never pre-check, condition 3b required_reviews and the profile's trust_unprotected OR in condition 4; `required_reviews` joins the refused ctx keys — a gate change.
# Re-pinned for per-repo-automation-profile: condition 3b counts only OWNER / MEMBER / COLLABORATOR approvals (authorAssociation; absent ⇒ reviews_unreadable) — a gate change.
# Re-pinned for auto-merge-with-parallel (rolling-pool item 2): condition 9 — the base-current compare — and the one
# `gh pr merge --squash` moved into _ge_locked_merge, run under the per-base merge lock; gate_eval now ends by calling
# it — a gate change.
# Re-pinned for gate-condition-4-rulesets: condition 4 reads each ruleset's detail through the sibling
# gate-ruleset-bypass.sh (counts only `enforcement: active` rules), parks rulesets_unreadable /
# ruleset_bypass_unreadable / protection_bypassable and flags human bypass actors on stderr; `bypass_actors` and
# `ruleset_enforceable` join the refused ctx keys — a gate change. Its review fix re-pins for condition 4's in-body
# park-order comment only: a counted rule's malformed check list parks rulesets_unreadable and a malformed classic
# bypass allowance parks ruleset_bypass_unreadable (judged in gate-ruleset-bypass.sh; no gate code line changed).
# Its second review fix moves the malformed classic bypass allowance into the classic branch of condition 4: it now
# parks protection_unreadable before the rules read (the classic read's park), and the park-order comment follows —
# a gate change.
# Re-pinned for gate-verdict-mode, and the pinned region widened with it: the condition code moved out of gate_eval() into
# the shared condition functions `_gec_<id>` run in order from `_GE_CONDITION_IDS` by `_ge_run`, which gate-eval and the
# read-only merge-verdict both call, so the pin now covers that whole region (tah_gate_code: the id list through gate_eval()'s
# closing brace). No decision, stdout line, order or park reason changed (every gate part's expectations pass unedited).
# Its review fix re-pins for condition 6's merge-verdict-only guard: with no agreed base it now reports its own reason,
# `high_risk_diff (not classified: the base check did not hold)`, instead of the classifier-failure text. gate-eval never
# reaches that guard (condition 2 parks first), so no gate decision, stdout line, order or park text changed.
# Re-pinned for owner-risk-policy (owner decision R5 amended 2026-12-22): condition 6 passes `--owner-policy`, so
# classify-risk.sh reads the owner's per-repo `risk_paths` from the user-scope automation profile itself — a gate
# change.
# Re-pinned for merge-verdict-review-nits (merged over owner-risk-policy: condition 6 in _gec_cond6_risk passes `--owner-policy`): RSB_FLAGS joins _GE_STATE_VARS (declared local, never a bare global);
# _gec_ctx_refusal sets ctx_ok only once the gate-owned-key refusal passed, and _ge_run gives a refused ctx's
# drain-backed conditions that refusal's reason under merge-verdict (gate-eval parks at the refusal first, so it reads
# no later condition either way); condition 2's dead second `__MISSING__` test is gone (the branch above it returns
# on that case). No gate-eval decision, stdout line, order or park text changed.
# Re-pinned for merge-verdict-replay-mode: the _GE_REPLAY_CLASS table, _GE_REPLAY_OBSERVED and _ge_replay_class beside
# _GE_DRAIN_IDS, a third `replay` branch of _ge_run (between the unchanged gate and verdict branches) and condition 6's
# optional base argument (no argument: the unchanged `origin/$base_b` line). No gate-eval decision, stdout line, order or
# park text changed (every gate part and the gate-eval-* next-step goldens pass unedited).
# Re-pinned for merge-verdict-replay-mode review iteration 1: _ge_replay_class reads _GE_REPLAY_CLASS through a here-string
# instead of a `printf | awk …exit` pipe (an early-exiting reader could SIGPIPE the writer under pipefail). Same output;
# no gate-eval decision, stdout line, order or park text changed.
# Re-pinned for merge-verdict-replay-mode review iteration 3: a whitespace-only indent fix in _gec_cond6_risk's `else`
# line, and a comment above _GE_REPLAY_CLASS saying cond2_base's sha_fixed class compares against today's base-branch
# resolution. No code, gate-eval decision, stdout line, order or park text changed.
# Re-pinned for a note to a working lane: cond10_owner_notes joins _GE_CONDITION_IDS (before cond9_base_current) and
# _GE_REPLAY_CLASS, and the comment above the list says why it sits there — a gate change (its function lives in
# automate-helpers.d/owner-notes.sh; the second read, inside the merge lock, is in _ge_locked_merge, above the region).
GE_BODY_CKSUM="3633878466 56904"
ge_got="$(tah_gate_code "$HERE/automate-helpers.sh" | cksum | tr -s ' \t' ' ')"
if [ "$ge_got" = "$GE_BODY_CKSUM" ]; then ok "gate decision code unchanged: _GE_CONDITION_IDS through gate_eval() (cksum $GE_BODY_CKSUM)"
else no "gate decision code (_GE_CONDITION_IDS through gate_eval()) changed: cksum '$ge_got', pinned '$GE_BODY_CKSUM'"; fi
# The intake family's --help segment, on every run (each group, each part selection, no argument): the $H bundle's
# --help holds fixtures/automate-helpers-help/intake.golden whole and in order, so a dropped `#:  intake-lookup`
# line turns any run of this suite red. (test-automate-helpers-dispatch.sh compares the real dispatcher's whole
# --help with every segment golden.)
ih_gold="$(cat "$HERE/fixtures/automate-helpers-help/intake.golden" 2>/dev/null)"
ih_help="$(bash "$H" --help 2>/dev/null)"
case "$ih_help" in
  *"$ih_gold"*) if [ -n "$ih_gold" ]; then ok "--help carries intake.golden whole (intake-lookup included)"; else no "intake.golden is empty or unreadable"; fi ;;
  *) no "--help does not carry intake.golden whole (a dropped or changed \`#:  \` line in automate-helpers.d/intake.sh?)" ;;
esac

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
