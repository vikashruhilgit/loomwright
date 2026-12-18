#!/usr/bin/env bash
# automate-wave.sh — the `/automate --parallel N` wave builder: the ONE writer of a wave branch.
# PROTOCOL AUTHORITY: `skills/automate-loop/SKILL.md` §14 ("The per-wave loop" step 9, "Wave close").
# Dispatched from `automate-helpers.sh` (`exec bash "$(dirname "$0")/automate-wave.sh" wave-build …`),
# so the helpers dispatcher and automate-lanes.sh stay free of any git merge / push; THIS script is the
# carve-out. It SOURCES automate-lanes.sh for the wave resolver (_lanes_wave_resolve) and the lane
# readers (_lanes_state_of, _lt_lock), so what it builds is exactly what `wave-plan` prints.
#
# Usage:
#   wave-build <parent_runfile> [--wave-branch <name>] [--resolved]
#       Performs the steps `automate-lanes.sh wave-plan` prints and stops at an OPEN wave PR. One
#       `wave-build: <step> — <detail>` line per step; the LAST line is the result (`opened`, `done`,
#       `STOPPED` or `refused`). It can run 15+ minutes (the local CI), so the coordinator runs it as a
#       BACKGROUND command and relays that last line.
#
# Steps, in order (owner decision 2026-10-11: the mechanical integration is the engine's; merging the
# wave PR into the base stays the owner's):
#   0. single    a parent whose `## Run Config` carries `- parallel: 1` (single-lane mode, no wave) ⇒
#                `wave-build: refused — single-lane mode (no wave PR)`, exit 1, nothing read or created.
#                Per-PR mode (`- wave_mode: off`, the automation profile's `wave: off`) is refused the same
#                way: `wave-build: refused — per-PR mode (wave_mode: off — …)`.
#   1. resolve   _lanes_wave_resolve (automate-lanes.sh): the wave's lanes in planner order (`## Current`
#                `- wave: <k> | items: …`, else the lane-table order), each lane PR's head sha and state
#                (`gh pr view <pr> --json headRefOid,state`), the base (resolve-base-branch.sh;
#                unresolved ⇒ refused, nothing created)
#                and the branch (--wave-branch, else the owner's standing ruling — an `owner ruling: wave_branch <b>`
#                Progress line `run-owner-note` wrote since the last `wave built:` — else `wave/<run_id>-w<k>`; a ruling
#                prints `wave-build: branch — <b> (the owner's ruling, owner note <id>)`).
#   2. lock      `<primary>/.supervisor/automate/<run_id>.wave-build.lock` — the lane table's lock
#                (holder = this process's pid + start time; a dead holder is reclaimed, a live one is
#                waited on for LOOMWRIGHT_WAVE_LOCK_WAIT_S, default 6, then refused). Released on every
#                exit path (EXIT trap). It deliberately does NOT take `run-lock.sh`: the primary's run
#                lock is the coordinator's `automate-lanes:<run_id>` for the whole wave, so a different
#                owner is refused and a `--session-id` re-entry excludes nobody (two re-entrant
#                wave-builds would both get in) — and releasing it would drop the coordinator's wave lock.
#   3. done      `gh pr list --head <wave-branch> --state all`: an OPEN PR from it ⇒ `wave-build: done —
#                wave PR <url> already open`, exit 0, nothing written (the idempotent re-run); a MERGED
#                one ⇒ refused (run fleet-closeout); unreadable ⇒ refused (fail CLOSED).
#   4. refuse    (exit 1, nothing created) — no lane table / no wave lanes; a wave item with no lane, no
#                PR, an unreadable head sha, or a PR not OPEN; a lane not parked (lane-status's state
#                must read `awaiting_merge` or `ready_for_release`); the wave branch already on origin
#                (no open PR from it — unless step 10a's retry marker names it); `git fetch origin` failed;
#                origin/<base> or a head sha not fetchable.
#   4c. published  (branch mode) each wave lane's item requirement must not be ahead of the metadata branch: meta-sync
#                `status --paths` in the lane listing it as local_ahead / conflict ⇒ refused `requirement_unpublished`,
#                naming `lane-convert-ready <lane_dir>` (which pushes it); an unknown mode or an unreadable status ⇒
#                refused `meta_unreadable`. Runs after the lane checks, before any fetch, branch or worktree.
#   4a. reclaim  the wave branch already a LOCAL branch (no `--resolved`): this run's own dead build — a killed or
#                STOPPED wave-build's, proven by its commits (only this wave's lane merges, then at most the release
#                commit), its worktrees (only wave-build's own temporary ones) and no PR of any state from it — is
#                reclaimed: worktrees and branch removed, one parent `## Progress` line `wave build reclaimed: <branch>
#                at <sha> — …`, one `wave-build: reclaimed — …` line, and the build goes on. Anything else ⇒ refused
#                (`branch_ambiguous`, nothing touched), the line asking the owner ONE AUT-REBUILD question
#                (`Build on a fresh branch` ⇒ re-run with the `--wave-branch <branch>-r<n>` it names · `Keep parked`).
#                See "a dead build" below.
#   4b. overlap  _lanes_wave_overlap (automate-lanes.sh, wave.sh): per lane ONE `gh pr diff --name-only`
#                read + the item's declared set (`plan-waves --touches`); one `wave-build: overlap — <file>
#                changed by L1 (outside its Touches), L3 (declared)` line per file 2+ lanes of the wave
#                changed, one `wave-build: drift — …` line per lane whose other drift no lane shares, or
#                `wave-build: overlap — none — …`. WARN-ONLY (owner decision 2026-10-17): it never
#                refuses, holds or reorders a lane; an unreadable diff is one `overlap — NOT-RUN` line.
#                The shared files also go into the wave PR body ("Files changed by more than one lane"),
#                the record line (`; overlap <n> file(s) changed by 2+ lanes` | `; overlap none`) and the
#                result line (`opened — <url> (overlap: <n> file(s) …)`), so the owner sees them in the
#                one line the coordinator relays.
#   5. worktree  `git worktree add -b <wave-branch> <tmp>/wt origin/<base>` off a fresh fetch — never
#                in the primary's working tree; the primary's checked-out branch and index never change.
#   6. merge     `git merge --no-ff <sha> -m "Merge lane <L> (<item>) PR #<n>"` per lane, planner order.
#                A conflict whose EVERY path is a declared generated file (`.agent/generated-files.tsv`, the
#                project's own table: `<path><TAB><generator>`, read from the merged tree — this repo declares
#                `loomwright/capabilities.json`) is regenerated: each generator runs once on the merged tree,
#                the files are `git add`ed and the merge commits (`wave-build: regenerated — …`). Any other
#                conflict ⇒ the CONFLICT PACK is written (<primary>/.supervisor/wave-conflict/<run_id>/: a manifest and
#                each conflicted hand-written file with its markers; see "the conflict pack" below), then `git merge
#                --abort` and STOPPED (exit 2, `merge_conflict`), nothing pushed, worktree kept, one parent `## Progress`
#                line `wave build stopped: conflict merging <L> (PR #n) in <files> — conflict pack …`, the stop line
#                naming the pack and `--resolved` (a conflict no pack can carry — no marker text, or the table itself
#                conflicted — says `no conflict pack (<why>)` and AUT-CONFLICT instead), preceded by ONE `wave-build: landed — <base> moved under <L>: …` line
#                (merge-overlap-landed, D80: the PRs on origin/<base> since the lane's merge-base that share a
#                conflicted file, or that none does); a generator that fails, leaves markers or changes an undeclared file ⇒ the
#                same, `regen_failed`. The regenerated files are listed in the wave PR body.
#   6b. --resolved  after a merge_conflict STOP, once the coordinator edited the pack's files: refused (exit 1,
#                nothing changed) with no pack, a pack for another branch, a wave branch that moved, a kept worktree
#                gone or not clean, a lane head that moved, a pack file still carrying markers, or a merge whose
#                conflicted set is no longer the pack's; else the kept worktree is reused, lanes already on the
#                branch print `(already on <branch>)`, the stopped lane is merged `--no-commit`, ONLY the pack's
#                files are taken in (plus its generated paths regenerated), the merge committed with its usual message
#                (`wave-build: resolved — <files> merging <L> (PR #n), integrated from the conflict pack`), the pack
#                removed, and steps 6–13 continue as on a first build; the PR body and the record line name the
#                integrated files (`integrated <files> (<L>)`). An already-open wave PR still reads `done` first.
#   7. ci        ONE source of truth for this head (rolling-pool item 5, "check once"), read from the per-repo
#                `ci_gate` key by `automation-profile.sh ci-gate` and printed as one `ci gate — <line>`:
#                github (auto, and the base requires status checks) ⇒ only the cheap checks run here,
#                `bash scripts/ci-local.sh --early` (the static gates, the loop-inventory and id-registry
#                checks — the early set), and the wave PR's required checks are the gate for the full suite;
#                local (the owner's choice, or auto when the base requires no check or its protection is
#                unreadable — every doubt) ⇒ the full `bash scripts/ci-local.sh`; affected ⇒ `--affected`.
#                Why: on run automate-2026-12-09-005520 every wave's merged tree ran the full local suite
#                (35–93 min a try, 16 tries in 7 waves) and then GitHub CI ran it again on the wave PR (16–21
#                min). A project script that refuses the flag (exit 2) gets the full run instead, said in a
#                line. Log under <tmp>/; non-zero, or a worktree the run left dirty ⇒ STOPPED. Absent ⇒
#                `ci — skipped (…)`. The record and the PR body say which gate ran — never a bare skip.
#   8. release   `bash scripts/bump-version.sh` when the worktree has it (it writes, never commits), then
#                `git add -A` + ONE commit `chore(release): v<version> — fold wave <k> fragments (<ids>)`
#                — the LAST commit. Failure ⇒ STOPPED. Absent ⇒ `release — skipped (…)`.
#   9. push      `git push -u origin <wave-branch>` — a regular push of the wave branch ONLY (never a
#                force push, never a lane branch, never the base). Failure ⇒ STOPPED, nothing on origin.
#  10. pr        `gh pr create --base <base> --head <wave-branch>` (title `Wave <k> (<run_id>): <ids>`, at most 256
#                characters). <ids>: each item's short id (_wb_short_id: a dated requirement's slug, else `pa/21`).
#                <k>: `## Current`'s `- wave:` number unless a `wave built:` line already claims it for other lanes,
#                then the highest built + 1 (_wb_real_wave); the release commit and the PR body print the same <k>.
#  10a. retry   (GAP L) a failed `gh pr create` writes `<primary>/.supervisor/automate/<run_id>.wave-pr-retry` (+ `.body`);
#                the next wave-build on that branch, once every lane check and step 4c pass, re-enters step 10 alone (no merge,
#                CI or push) while origin's tip is the sha it pushed and every lane head is the one it merged — one
#                `wave-build: retry — … attempt <n> of <max>` line, then `opened — <url> (the PR step retried, …)`, or
#                STOPPED again. LOOMWRIGHT_WAVE_PR_ATTEMPTS (default 3, the first try included) bounds it: the pass
#                after the last failed try parks it — ONE parent `## Progress` line `wave build parked: the wave PR for
#                <branch> could not be opened after <n> attempt(s) (last: …)` (written once) and `refused — …
#                parked, not retried again`, exit 1 (`pr_create_exhausted`). A moved tip or lane head ⇒ the old
#                `branch_exists` refusal, naming why. The PR opened by hand reads `done` at step 3 (marker removed).
#  11. record    ONE parent `## Progress` line via `automate-helpers.sh progress-append`:
#                `<ts> wave built: <wave-branch> — PR <url> (lanes: L1 PR #n, …; ci pass|cheap pass, required checks
#                gate|affected pass|skipped; release v<x>|skipped;
#                overlap none|<n> file(s) changed by 2+ lanes)`.
#  12. cleanup   the temporary worktree is removed (the branch stays: it is pushed); last line
#                `wave-build: opened — <url>` (+ ` (overlap: <n> file(s) …)` when step 4b found shared files).
#  13. watch     before the last line (opened, and the `done — … already open` re-run): ONE `wave-build: watch —
#                <line>` from `automate-auto-resume.sh arm-wave-watch <parent_runfile> <url>`, which starts the
#                detached wave watcher (one per run): the run resumes into the next wave when the PR merges
#                (skills/automate-loop/lanes.md §"Auto-resume"; disarmed by LOOMWRIGHT_AUTO_RESUME_ARM=0).
# It NEVER merges any PR (the sole merge executor is automate-helpers.sh gate-eval, SKILL §11), NEVER
# merges into the base, NEVER pushes or rewrites a lane branch, NEVER force-pushes.
#
# Exit: 0 opened, or done (already open) · 1 refused (nothing created) · 2 STOPPED (a local worktree and
# branch are kept for the owner at the printed path; nothing pushed — except a failed `gh pr create`
# AFTER the push, whose STOPPED line names the pushed branch, the attempt (step 10a retries it on the next pass)
# and the command to open the PR by hand).
# A correctness-bearing mutator: refusals fail CLOSED, and no STOPPED before step 9 leaves anything on
# origin. A re-run after a STOPPED or killed build reclaims its kept local branch and worktree (step 4a) and
# builds again; a merge_conflict STOP's open conflict pack blocks that until `--resolved`. Honest limits: the PR step's
# retry (step 10a) covers only a failed `gh pr create`; a wave PR whose GitHub CI goes red after it opened is not
# re-entered here (the wave watcher waits on its merge); reclaiming does not look for a
# process still running inside the old worktree (the wave-build lock excludes every other wave-build, and a killed
# build's local CI dies with it — exit 143 in the live case); a coordinator's `--resolved` integration on a reclaimed
# branch is not kept — the rebuild stops on the same conflict and writes a fresh pack. The lane PRs read merged on GitHub
# only when the wave PR is merged with a merge commit (their heads are then ancestors of the base).
#
# Test seams: LOOMWRIGHT_GH_BIN, LOOMWRIGHT_LANES_HELPERS (the progress-append / reconcile-item
# dispatcher), LOOMWRIGHT_WAVE_LOCK_WAIT_S, LOOMWRIGHT_WAVE_CI_GATE (step 7's ci-gate reader; the real one is
# automation-profile.sh, tested on its own in test-automation-profile.sh). bash 3.2 / BSD-userland safe.
set -uo pipefail

WAVE_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=automate-lanes.sh
. "$(dirname "$WAVE_SELF")/automate-lanes.sh" || { echo "wave-build: refused — automate-lanes.sh unreadable"; exit 1; }

WB_LOCKF=""; WB_WT=""
# #618 — one opt-in script event per wave-build (docs/TELEMETRY.md "What the engine reports"): a fixed
# code token set at the site (`_wb_refuse @code …` / `_wb_stop @code …`, or WB_CODE before an exit),
# emitted from the EXIT trap. No code ⇒ no event (usage, single-lane mode, an unresolvable run file).
WB_CODE=""; WB_OUTCOME=fail; WB_ROOT=""

_wb() { echo "wave-build: $*"; }
# _wb_watch <url> — step 13: arm the wave watcher (fail-safe: its line is reported, never a refusal)
_wb_watch() {
  local w; w="$(bash "$(dirname "$WAVE_SELF")/automate-auto-resume.sh" arm-wave-watch "$WV_RF" "$1" 2>&1 </dev/null | tail -n 1)"
  _wb "watch — ${w:-auto-resume: wave watch not armed (no output)}"
}
_wb_code() { case "${1:-}" in @*) WB_CODE="${1#@}"; return 0 ;; esac; return 1; }
_wb_refuse() { _wb_code "${1:-}" && shift; _wb "refused — $*"; exit 1; }
_wb_stop() { _wb_code "${1:-}" && shift; _wb "STOPPED — $*"; exit 2; }
_wb_on_exit() {
  [ -n "$WB_LOCKF" ] && _lt_unlock "$WB_LOCKF"
  if [ -n "$WB_CODE" ] && [ -n "$WB_ROOT" ]; then
    bash "$(dirname "$WAVE_SELF")/emit-script-event.sh" --root "$WB_ROOT" automate-wave wave-build \
      "$WB_OUTCOME" "$WB_CODE" >/dev/null 2>&1 </dev/null || true
  fi
  return 0
}

# _wb_short_id <item> — `<initials of the parent dir's hyphen words>/<leading number>` (the W2 commit
# precedent `pa/21, ch/01, tl/07`); no leading number ⇒ the basename; a one-word dir ⇒ its first 2 chars.
# A DATED name (`YYYY-MM-DD[-HHMM[SS]]-<slug>.md`, how /product-owner names every requirement) ⇒ the slug alone:
# its leading "number" is the year, so every item of a wave read `re/2026` (run automate-2026-12-09-005520:
# wave PRs #1148, #1192 and #1206 were all titled `…: re/2026, re/2026[, re/2026]`). Two items with one slug
# stay apart by their date stamp (`<slug>@<stamp>`), so a title never names the same id twice.
_wb_short_id() {
  local b d n ini slug
  b="$(basename "$1" .md)"; d="$(basename "$(dirname "$1")")"
  slug="$(printf '%s' "$b" | sed -n 's/^[0-9]\{4\}-[0-9][0-9]-[0-9][0-9]\(-[0-9]\{4,6\}\)\{0,1\}-\(.*[^-].*\)$/\2/p')"
  if [ -n "$slug" ]; then printf '%s' "$slug"; return 0; fi
  n="$(printf '%s' "$b" | sed -n 's/^\([0-9][0-9]*\).*/\1/p')"; [ -n "$n" ] || n="$b"
  case "$d" in .|''|/) printf '%s' "$n"; return 0 ;; esac
  ini="$(printf '%s' "$d" | awk -F- '{ s = ""; if (NF == 1) s = substr($1, 1, 2); else for (i = 1; i <= NF; i++) s = s substr($i, 1, 1); print s }')"
  printf '%s/%s' "$ini" "$n"
}

# _wb_ids — the wave's short ids, comma-joined in input order. Input: ONE item path per line on stdin, read
# whole once (`grep .`) — the caller pipes it in (`printf '%s' "$witems" | _wb_ids`); never call it with stdin
# left attached to a terminal or a parent's input. Stdin, not arguments: an item list is newline-separated
# already, and bash 3.2's `set -u` rejects "${a[@]}" of an empty array.
# Ties: an id two items share gets the item's date stamp (`<slug>@<YYYY-MM-DD-HHMMSS>`) when its name has one;
# an id STILL shared after that (no stamp, as `pa/07` for `07-x.md` + `07-y.md`, or one stamp in two dirs) gets
# the item's 1-based position in the wave (`pa/07~1`, `pa/07~2`), so the title never names one id twice.
_wb_ids() {
  local items ids n=0 i id st out=""
  items="$(grep . || true)"
  ids="$(while IFS= read -r i; do [ -n "$i" ] || continue; id="$(_wb_short_id "$i")"; printf '%s\n' "$id"; done <<EOF
$items
EOF
)"
  # pass 1: a shared id takes its stamp (an empty stamp leaves it as is)
  ids="$(n=0; while IFS= read -r i; do [ -n "$i" ] || continue; n=$((n + 1)); id="$(printf '%s\n' "$ids" | sed -n "${n}p")"
    if [ "$(printf '%s\n' "$ids" | grep -cxF -- "$id")" -gt 1 ]; then
      st="$(basename "$i" .md | sed -n 's/^\([0-9]\{4\}-[0-9][0-9]-[0-9][0-9]\(-[0-9]\{4,6\}\)\{0,1\}\)-.*/\1/p')"
      [ -z "$st" ] || id="$id@$st"
    fi
    printf '%s\n' "$id"; done <<EOF
$items
EOF
)"
  # pass 2: an id still shared takes its position
  while IFS= read -r id; do
    [ -n "$id" ] || continue; n=$((n + 1))
    [ "$(printf '%s\n' "$ids" | grep -cxF -- "$id")" -le 1 ] || id="$id~$n"
    out="${out:+$out, }$id"
  done <<EOF
$ids
EOF
  printf '%s' "$out"
}

# _wb_real_wave <parent_runfile> <k> <lanes> — (<lanes>: the wave's lane ids, space-separated) the wave's number as the title, PR body and release commit print it.
# `## Current`'s `- wave: <k>` is normally already unique (current-wave renumbers a re-plan's wave past the highest
# one built), but a line written before that rule — or by hand — can still name a number this run already built:
# run automate-2026-12-09-005520's sixth wave was recorded `- wave: 1` and its PR #1206 titled "Wave 1". The rule is
# current-wave's own: when a `## Progress` `wave built: <branch>` line (`…-w<n>` or a `-w<n>-r<m>` rebuild) already
# claims <k> for a DIFFERENT set of lanes, the number is the highest built + 1. A built line with exactly this wave's
# lanes is this wave itself (a rebuild after its PR was closed): the number is THAT line's own (the last such line),
# whatever <k> says, so a stale <k> that another wave holds never wins over it. Read-only; the branch name is never
# touched (the resolver chose it, and the done / reclaim checks key on it).
_wb_real_wave() {
  local rf="$1" k="$2" mine
  mine="$(printf '%s\n' $3 | grep . | sort -u | paste -sd ' ' -)"
  awk -v k="$k" -v mine="$mine" '
    /^## / { sec = $0; next }
    sec == "## Progress" && / wave built: / {
      b = $0; sub(/^.* wave built: /, "", b); sub(/ .*/, "", b)
      if (!match(b, /-w[0-9]+(-r[0-9]+)?$/)) next
      n = substr(b, RSTART + 2); sub(/-r[0-9]+$/, "", n); n += 0
      if (n > hi) hi = n
      l = $0; ls = ""
      if (match(l, /\(lanes: [^;)]*/)) { l = substr(l, RSTART + 8, RLENGTH - 8); c = split(l, a, /, */)
        for (i = 1; i <= c; i++) { sub(/ .*/, "", a[i]); if (a[i] != "") ids[a[i]] = 1 }
        m = 0; for (x in ids) srt[++m] = x
        for (i = 2; i <= m; i++) { v = srt[i]; j = i - 1; while (j > 0 && srt[j] > v) { srt[j + 1] = srt[j]; j-- } srt[j + 1] = v }
        for (i = 1; i <= m; i++) ls = ls (i > 1 ? " " : "") srt[i]
        delete ids; delete srt }
      if (ls == mine) { sf = 1; self = n }
      else if (n == k + 0) taken = 1
    }
    END { if (sf == 1) print self; else if (taken == 1) print hi + 1; else print k }' "$rf" 2>/dev/null || printf '%s' "$k"
}

# _wb_title <k> <run_id> <ids> — `Wave <k> (<run_id>): <ids>`, kept within GitHub's 256-character title limit by
# a BYTE cut: a title over 256 bytes is cut to its first 253 bytes plus `…` (3 bytes) = 256 bytes, which is never
# more than 256 characters whatever the locale. The ids and run id are ASCII (slugs, `L<n>`), so the cut never
# splits a character in practice; a non-ASCII byte at 253 could leave a partial character before the `…` (the PR
# body's lane table always lists every item in full).
_wb_title() {
  local t="Wave $1 ($2): $3"
  if [ "$(printf '%s' "$t" | env LC_ALL=C wc -c | tr -d ' ')" -gt 256 ]; then t="$(printf '%s' "$t" | env LC_ALL=C cut -c1-253)…"; fi
  printf '%s' "$t"
}

# _wb_regen <wt> <lane> <num> <msg> <tmp> — step 6's one recovery from a conflicted lane merge: when EVERY
# conflicted path is a declared generated file (_lanes_gen_of, the MERGED tree's .agent/generated-files.tsv),
# run each generator once on the merged tree, `git add` the files and commit the merge (exit 0, one
# `regenerated — …` line). Any undeclared path, a conflicted table, no merge in progress ⇒ exit 1 with
# WB_REGEN_WHY empty (the caller's plain conflict STOP). A generator that fails, leaves conflict markers,
# or changes any file it was not declared for ⇒ exit 1 with WB_REGEN_WHY set (the caller's regen_failed STOP); the
# caller's `merge --abort` restores tracked files, so an untracked stray stays in the kept worktree as evidence.
# WB_REGEN_FILES: the conflicted paths as read BEFORE any `git add` (the caller's STOP line names them; after the
# adds `git diff --diff-filter=U` no longer lists them)
WB_REGEN_WHY=""; WB_REGEN_ALL=""; WB_REGEN_FILES=""
_wb_regen() {
  local wt="$1" lane="$2" num="$3" msg="$4" tmp="$5" u p c cmds="" rc stray done_s="" nl
  nl="
"
  WB_REGEN_WHY=""; WB_REGEN_FILES=""
  git -C "$wt" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 || return 1
  u="$(git -C "$wt" diff --name-only --diff-filter=U 2>/dev/null)"
  [ -n "$u" ] || return 1
  WB_REGEN_FILES="$(printf '%s\n' "$u" | paste -sd ',' - | sed 's/,/, /g')"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    [ "$p" != .agent/generated-files.tsv ] || return 1
    c="$(_lanes_gen_of "$wt" "$p")" || return 1
    case "$nl$cmds$nl" in *"$nl$c$nl"*) ;; *) cmds="${cmds:+$cmds$nl}$c" ;; esac
  done <<WBEOF
$u
WBEOF
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    echo "== $lane PR #$num: $c" >> "$tmp/regen.log"
    (cd "$wt" && bash -c "$c") >> "$tmp/regen.log" 2>&1 </dev/null; rc=$?
    [ "$rc" = 0 ] || { WB_REGEN_WHY="its generator failed ($c exit $rc) — log $tmp/regen.log"; return 1; }
  done <<WBEOF
$cmds
WBEOF
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if grep -qE '^(<<<<<<<|>>>>>>>) ' "$wt/$p" 2>/dev/null; then WB_REGEN_WHY="$p still carries conflict markers after its generator ran"; return 1; fi
    git -C "$wt" add -- "$p" >/dev/null 2>&1 || { WB_REGEN_WHY="git add $p failed"; return 1; }
    done_s="${done_s:+$done_s, }$p"
  done <<WBEOF
$u
WBEOF
  # after the adds, every change must be staged: an unstaged, untracked or still-unmerged path is a file
  # the generator touched without being declared for it (the lane merge's own changes are all staged)
  stray="$(git -C "$wt" status --porcelain --untracked-files=all 2>/dev/null \
    | awk '{ x = substr($0, 1, 2) } substr(x, 2, 1) != " " || x ~ /U/ { print substr($0, 4) }' | head -3 | paste -sd ',' - | sed 's/,/, /g')"
  [ -z "$stray" ] || { WB_REGEN_WHY="its generator also changed files it is not declared for ($stray)"; return 1; }
  if ! c="$(git -C "$wt" commit -q -m "$msg" 2>&1 </dev/null)"; then
    WB_REGEN_WHY="the merge commit failed: $(printf '%s\n' "$c" | sed '/^$/d' | head -1)"; return 1
  fi
  WB_REGEN_ALL="${WB_REGEN_ALL:+$WB_REGEN_ALL, }$done_s ($lane)"
  _wb "regenerated — $done_s by its generator on the merged tree ($(printf '%s\n' "$cmds" | paste -sd ';' - | sed 's/;/; /g')), merging $lane (PR #$num)"
  return 0
}

# ---- the conflict pack (run automate-2026-12-09-005520, wave 5, 2026-12-14) ------------------------------------
# A hand-written conflict used to end the build on a free-text STOP the owner had to integrate by hand (git merge,
# ci-local, gh pr create in a temporary worktree the coordinator's checkout confinement cannot even reach). Now the
# stop writes a PACK inside the primary checkout, <primary>/.supervisor/wave-conflict/<run_id>/ — never under
# .supervisor/automate/ (run state no session may edit):
#   manifest   `<key><TAB><value>` lines: lane, pr, sha (the lane head), item, msg (the merge message), branch
#              (the wave branch), worktree (the kept one), head (the wave branch tip the merge ran on), then one
#              `file` line per conflicted hand-written path and one `generated` line per conflicted path the
#              project's .agent/generated-files.tsv declares (regenerated at --resolved, never hand-edited)
#   files/<p>  each `file` path as the merge left it, conflict markers included — the coordinator edits these
# `wave-build <rf> --resolved` re-checks the pack against the kept branch, redoes the lane's merge itself, takes in
# ONLY the pack's files (so the resolution cannot reach any other path), runs the generators, commits the merge,
# removes the pack and finishes the build. A conflict a pack cannot carry (no marker text: a modify/delete or a
# binary file, or the generated-files table itself) stops with no pack: the coordinator asks AUT-CONFLICT.
WB_PACK_WHY=""; WB_INTEG_ALL=""
# _wb_pack_dir <primary> <parent>
_wb_pack_dir() { printf '%s/.supervisor/wave-conflict/%s' "$1" "$2"; }
# _wb_pack_write <pack> <wt> <lane> <num> <sha> <item> <msg> <wb> <files, newline-separated> — 0 written, 1 with
# WB_PACK_WHY set (nothing left behind). Runs while the merge is still in progress (the markers are on disk).
_wb_pack_write() {
  local pk="$1" wt="$2" lane="$3" num="$4" sha="$5" item="$6" msg="$7" wb="$8" u="$9" p head tab
  tab="$(printf '\t')"
  WB_PACK_WHY=""
  head="$(git -C "$wt" rev-parse -q --verify HEAD 2>/dev/null)" || { WB_PACK_WHY="the wave branch tip is unreadable"; return 1; }
  rm -rf "$pk"; mkdir -p "$pk/files" 2>/dev/null || { WB_PACK_WHY="cannot create $pk"; return 1; }
  { printf 'lane\t%s\npr\t%s\nsha\t%s\nitem\t%s\nmsg\t%s\nbranch\t%s\nworktree\t%s\nhead\t%s\n' \
      "$lane" "$num" "$sha" "$item" "$msg" "$wb" "$wt" "$head"; } > "$pk/manifest" \
    || { rm -rf "$pk"; WB_PACK_WHY="cannot write $pk/manifest"; return 1; }
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    # a tab would break the manifest's key<TAB>value lines. A newline cannot reach here: the list is read one line
    # at a time, and git quotes such a name ("a\nb"), which then fails the -f check below (no conflict text)
    case "$p" in *"$tab"*) rm -rf "$pk"; WB_PACK_WHY="$p has a tab in its name"; return 1 ;; esac
    if [ "$p" = .agent/generated-files.tsv ]; then rm -rf "$pk"; WB_PACK_WHY="the generated-files table itself conflicted"; return 1; fi
    if _lanes_gen_of "$wt" "$p" >/dev/null 2>&1; then printf 'generated\t%s\n' "$p" >> "$pk/manifest"; continue; fi
    if [ ! -f "$wt/$p" ] || [ -L "$wt/$p" ] || ! grep -qE '^(<<<<<<<|>>>>>>>) ' "$wt/$p" 2>/dev/null; then
      rm -rf "$pk"; WB_PACK_WHY="$p has no conflict text to edit (deleted on one side, a link or a binary file)"; return 1
    fi
    mkdir -p "$pk/files/$(dirname "$p")" && cp "$wt/$p" "$pk/files/$p" \
      || { rm -rf "$pk"; WB_PACK_WHY="cannot copy $p into the pack"; return 1; }
    printf 'file\t%s\n' "$p" >> "$pk/manifest"
  done <<WBEOF
$u
WBEOF
  return 0
}
# _wb_pack_get <pack> <key> — the first value of <key> (`file` / `generated`: every value, one per line)
_wb_pack_get() { awk -F'\t' -v k="$2" '$1 == k { print substr($0, length(k) + 2); if (k != "file" && k != "generated") exit }' "$1/manifest" 2>/dev/null; }

# ---- the PR step's retry (GAP L) ---------------------------------------------------------------------------
# A `gh pr create` that fails AFTER the push left the wave branch on origin with no PR, and every later wave-build
# refused it `branch_exists` ("open one by hand"), so the wave sat until a person stepped in. Now the failure writes
# a retry marker beside the run file — `<primary>/.supervisor/automate/<run_id>.wave-pr-retry` (TSV `key<TAB>value`;
# local state, never synced) plus `<…>.wave-pr-retry.body` (the PR body) — and the next wave-build on that branch
# re-enters step 10 alone: no merge, no CI, no push. It re-enters only while origin's tip is still the sha the build
# pushed and every lane head is still the one it merged (else the old refusal, naming why); each try counts, and once
# LOOMWRIGHT_WAVE_PR_ATTEMPTS tries (default 3, the first included) have failed the next pass parks it: ONE parent
# `## Progress` line `wave build parked: …` (written once) and a `refused — … pr_create_exhausted` line.
_wb_retry_file() { printf '%s/.supervisor/automate/%s.wave-pr-retry' "$1" "$2"; }
_wb_retry_get() { awk -F'\t' -v k="$2" '$1 == k { print substr($0, length(k) + 2); exit }' "$1" 2>/dev/null; }
_wb_retry_max() { local m="${LOOMWRIGHT_WAVE_PR_ATTEMPTS:-3}"; case "$m" in ''|*[!0-9]*|0) m=3 ;; esac; printf '%s' "$m"; }
# _wb_heads — the wave's lane heads as `L<n>=<sha>` words (WV_ROWS `ok` rows, planner order)
_wb_heads() { printf '%s\n' "$WV_ROWS" | awk -F'\t' '$1 == "ok" { printf "%s%s=%s", (n++ ? " " : ""), $2, $8 }'; }
# _wb_retry_write <file> <branch> <sha> <base> <title> <heads> <attempts> <worktree> <record template> <overlap> <last>
_wb_retry_write() {
  local f="$1" t
  t="$(mktemp "$f.XXXXXX" 2>/dev/null)" || return 1
  { printf 'branch\t%s\nsha\t%s\nbase\t%s\ntitle\t%s\nheads\t%s\nattempts\t%s\nworktree\t%s\nrecord\t%s\noverlap\t%s\nlast\t%s\n' \
      "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "${10}" "$(printf '%s' "${11}" | tr '\t\n' '  ')"; } > "$t" && mv -f "$t" "$f"
}
# _wb_pr_retry <primary> <parent> <wb> — re-enter the PR step for the marker's pushed build; never returns on a
# refusal / STOP (exits), returns 0 after `opened`. Caller: step 4, once every lane check and step 4c passed.
_wb_pr_retry() {
  local primary="$1" parent="$2" wb="$3" f sha base title heads n max wt tpl wo last cur out url line now
  f="$(_wb_retry_file "$primary" "$parent")"
  sha="$(_wb_retry_get "$f" sha)"; base="$(_wb_retry_get "$f" base)"; title="$(_wb_retry_get "$f" title)"
  heads="$(_wb_retry_get "$f" heads)"; n="$(_wb_retry_get "$f" attempts)"; wt="$(_wb_retry_get "$f" worktree)"
  tpl="$(_wb_retry_get "$f" record)"; wo="$(_wb_retry_get "$f" overlap)"; last="$(_wb_retry_get "$f" last)"
  case "$n" in ''|*[!0-9]*) n=1 ;; esac
  max="$(_wb_retry_max)"
  cur="$(git -C "$primary" ls-remote --heads origin "refs/heads/$wb" 2>/dev/null </dev/null | awk 'NR == 1 { print $1 }')"
  [ -n "$cur" ] && [ "$cur" = "$sha" ] \
    || _wb_refuse @branch_exists "$wb already exists on origin with no open PR, and its tip (${cur:0:12}) is not the ${sha:0:12} the stopped build pushed, so the PR step is not retried — open one by hand, or delete the branch, or pass --wave-branch"
  [ "$(_wb_heads)" = "$heads" ] \
    || _wb_refuse @branch_exists "$wb already exists on origin with no open PR, and a lane head moved since it was built ($heads ⇒ $(_wb_heads)), so the PR step is not retried — build on a fresh branch: pass --wave-branch"
  if [ "$n" -ge "$max" ]; then
    if [ -z "$(_wb_retry_get "$f" parked)" ]; then
      now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
      line="$now wave build parked: the wave PR for $wb could not be opened after $n attempt(s) (last: ${last:-unknown}) — the branch is pushed at ${sha:0:12}; open it by hand: gh pr create --base $base --head $wb"
      bash "$HELPERS" progress-append "$WV_RF" "$line" >/dev/null 2>&1 || _wb "record — WARNING: the ## Progress line could not be appended to $parent.md: $line"
      printf 'parked\t%s\n' "$now" >> "$f"
    fi
    _wb_refuse @pr_create_exhausted "the PR step for $wb failed $n time(s) (last: ${last:-unknown}) — parked, not retried again; $wb IS pushed; open the PR by hand: gh pr create --base $base --head $wb, then re-run wave-build (it reads done)"
  fi
  n=$((n + 1))
  _wb "retry — the PR step for $wb (pushed at ${sha:0:12}), attempt $n of $max"
  if ! out="$(cd "$primary" && "$LANES_GH" pr create --base "$base" --head "$wb" --title "$title" --body-file "$f.body" 2>&1 </dev/null)"; then
    last="$(printf '%s\n' "$out" | sed '/^$/d' | tail -1 | cut -c1-200)"
    _wb_retry_write "$f" "$wb" "$sha" "$base" "$title" "$heads" "$n" "$wt" "$tpl" "$wo" "$last" \
      || _wb "record — WARNING: the retry marker $f could not be updated"
    if [ "$n" -ge "$max" ]; then
      _wb_stop @pr_create_failed "gh pr create failed: $last — $wb IS pushed; attempt $n of $max, the last: the next wave-build parks it; open the PR by hand: gh pr create --base $base --head $wb"
    fi
    _wb_stop @pr_create_failed "gh pr create failed: $last — $wb IS pushed; attempt $n of $max: the next wave-build retries the PR step (or open the PR by hand: gh pr create --base $base --head $wb)"
  fi
  url="$(printf '%s\n' "$out" | grep -E '^https?://' | tail -1)"
  [ -n "$url" ] || url="$(cd "$primary" && "$LANES_GH" pr list --head "$wb" --state open --json url --jq '.[0].url' 2>/dev/null </dev/null)"
  [ -n "$url" ] || url="(url unreadable — see gh pr list --head $wb)"
  line="$(date -u +%Y-%m-%dT%H:%M:%SZ) ${tpl//@WAVE_PR_URL@/$url}"
  if bash "$HELPERS" progress-append "$WV_RF" "$line" >/dev/null 2>&1; then _wb "record — $parent ## Progress: $line"
  else _wb "record — WARNING: the ## Progress line could not be appended to $parent.md: $line"; fi
  if [ -n "$wt" ] && [ -d "$wt" ]; then
    if git -C "$primary" worktree remove --force "$wt" >/dev/null 2>&1; then rm -rf "$(dirname "$wt")"; _wb "cleanup — worktree removed ($wb kept, pushed)"
    else _wb "cleanup — WARNING: git worktree remove refused; remove $wt by hand"; fi
  fi
  rm -f "$f" "$f.body"
  WB_OUTCOME=pass; WB_CODE=ok
  _wb_watch "$url"
  _wb "opened — $url (the PR step retried, attempt $n of $max)${wo:+ $wo}"
  return 0
}
# _wb_integrate <pack> <wt> — redo the pack's lane merge (--no-commit) and take the coordinator's files: 0 the merge
# is committed (one `resolved — …` line, the pack removed); 1 with WB_PACK_WHY set and the merge aborted (the wave
# branch, its worktree and the pack exactly as before — the caller refuses)
_wb_integrate() {
  local pk="$1" wt="$2" lane num sha msg u want p c cmds="" rc stray hand="" nl gens
  nl="
"
  WB_PACK_WHY=""
  lane="$(_wb_pack_get "$pk" lane)"; num="$(_wb_pack_get "$pk" pr)"; sha="$(_wb_pack_get "$pk" sha)"; msg="$(_wb_pack_get "$pk" msg)"
  GIT_MERGE_AUTOEDIT=no git -C "$wt" merge -q --no-ff --no-commit "$sha" >/dev/null 2>&1 </dev/null
  if ! git -C "$wt" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1; then
    WB_PACK_WHY="the merge of $lane (PR #$num) did not start in $wt"; return 1
  fi
  u="$(git -C "$wt" diff --name-only --diff-filter=U 2>/dev/null | env LC_ALL=C sort)"
  gens="$(_wb_pack_get "$pk" generated)"   # read once: the dedupe loop and the apply loop both walk it
  want="$({ _wb_pack_get "$pk" file; printf '%s\n' "$gens"; } | sed '/^$/d' | env LC_ALL=C sort)"
  if [ "$u" != "$want" ]; then
    git -C "$wt" merge --abort >/dev/null 2>&1
    WB_PACK_WHY="the conflict pack is stale: merging $lane now conflicts in [$(printf '%s' "$u" | paste -sd ',' -)], the pack names [$(printf '%s' "$want" | paste -sd ',' -)] — run wave-build again from a fresh branch"
    return 1
  fi
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    cp "$pk/files/$p" "$wt/$p" 2>/dev/null && git -C "$wt" add -- "$p" >/dev/null 2>&1 \
      || { git -C "$wt" merge --abort >/dev/null 2>&1; WB_PACK_WHY="cannot take $p from the pack"; return 1; }
    hand="${hand:+$hand, }$p"
  done <<WBEOF
$(_wb_pack_get "$pk" file)
WBEOF
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    c="$(_lanes_gen_of "$wt" "$p")" || { git -C "$wt" merge --abort >/dev/null 2>&1; WB_PACK_WHY="$p is no longer declared in .agent/generated-files.tsv"; return 1; }
    case "$nl$cmds$nl" in *"$nl$c$nl"*) ;; *) cmds="${cmds:+$cmds$nl}$c" ;; esac
  done <<WBEOF
$gens
WBEOF
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    (cd "$wt" && bash -c "$c") >> "$(dirname "$wt")/regen.log" 2>&1 </dev/null; rc=$?
    [ "$rc" = 0 ] || { git -C "$wt" merge --abort >/dev/null 2>&1; WB_PACK_WHY="a generator failed ($c exit $rc)"; return 1; }
  done <<WBEOF
$cmds
WBEOF
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if grep -qE '^(<<<<<<<|>>>>>>>) ' "$wt/$p" 2>/dev/null; then git -C "$wt" merge --abort >/dev/null 2>&1; WB_PACK_WHY="$p still carries conflict markers after its generator ran"; return 1; fi
    git -C "$wt" add -- "$p" >/dev/null 2>&1 || { git -C "$wt" merge --abort >/dev/null 2>&1; WB_PACK_WHY="git add $p failed"; return 1; }
    hand="${hand:+$hand, }$p"
  done <<WBEOF
$gens
WBEOF
  stray="$(git -C "$wt" status --porcelain --untracked-files=all 2>/dev/null \
    | awk '{ x = substr($0, 1, 2) } substr(x, 2, 1) != " " || x ~ /U/ { print substr($0, 4) }' | head -3 | paste -sd ',' - | sed 's/,/, /g')"
  [ -z "$stray" ] || { git -C "$wt" merge --abort >/dev/null 2>&1; WB_PACK_WHY="files outside the pack changed ($stray)"; return 1; }
  if ! c="$(git -C "$wt" commit -q -m "$msg" 2>&1 </dev/null)"; then
    git -C "$wt" merge --abort >/dev/null 2>&1; WB_PACK_WHY="the merge commit failed: $(printf '%s\n' "$c" | sed '/^$/d' | head -1)"; return 1
  fi
  rm -rf "$pk"
  WB_INTEG_ALL="${WB_INTEG_ALL:+$WB_INTEG_ALL, }$hand ($lane)"
  _wb "resolved — $hand merging $lane (PR #$num), integrated from the conflict pack"
  return 0
}

# ---- a dead build (run automate-2026-12-09-005520, wave 6, 2026-12-14) ------------------------------------------
# A wave-build killed mid-run (its local CI ended exit 143) leaves only its local wave branch and its temporary
# worktree: no live lock holder, nothing on origin, no PR. A re-run used to refuse `branch_exists` and tell the owner
# to `git worktree remove` / `git branch -D` by hand. Now, holding the wave-build lock (so no other wave-build of this
# run is alive), after step 3 (no open or merged PR) and step 4 (not on origin), the branch is RECLAIMED when it is
# provably this build's own: no PR of any state ever came from it; every worktree on it is wave-build's own temporary
# one (`<TMPDIR>/automate-wave-<run_id>-w<k>.XXXXXX/wt`, present or already cleaned away) and not locked; and every
# first-parent commit since origin/<base> is either one of THIS wave's lane merges (`Merge lane <L> (<item>) PR #<n>`
# whose merged head is the lane PR's head or an ancestor of it) or, at the tip, the release commit — with at least one
# such lane merge or worktree (an empty, worktree-less branch proves nothing). Reclaiming removes those worktrees (and
# their temporary folders) and the branch, records the old tip on the parent `## Progress` (`wave build reclaimed:
# <branch> at <sha> — …`: every commit on it is reproducible from the lane PRs, and the sha stays in the reflog), and
# the build continues from step 4b on a fresh origin/<base>. Anything else is ambiguous: refused, nothing touched, the
# line asking the owner ONE AUT-REBUILD question that names the first free `<branch>-r<n>` to build on instead.
# A branch holding this run's open conflict pack is never reclaimed (conflict_pack_open refuses first).
WB_DEAD_WHY=""; WB_DEAD_WTS=""; WB_DEAD_LANES=""
# _wb_dead_check <primary> <wb> <parent> <base> <pr list json> — 0 a dead build of this wave (WB_DEAD_WTS: its
# worktree paths, WB_DEAD_LANES: `L1 PR #n, …`), 1 with WB_DEAD_WHY set. Reads WV_ROWS; read-only.
_wb_dead_check() {
  local primary="$1" wb="$2" parent="$3" base="$4" j="$5" tip fork n wts lk p tab c pars subj p2 rkind rlane rpath ritem rrun rpr rnum rsha rst hit
  tab="$(printf '\t')"
  WB_DEAD_WHY=""; WB_DEAD_WTS=""; WB_DEAD_LANES=""
  tip="$(git -C "$primary" rev-parse -q --verify "refs/heads/$wb^{commit}" 2>/dev/null)" || { WB_DEAD_WHY="its tip is unreadable"; return 1; }
  n="$(jq -r --arg b "$wb" '[.[] | select(.headRefName == $b) | "#\(.number) (\(.state))"] | join(", ")' <<<"$j" 2>/dev/null)" \
    || { WB_DEAD_WHY="the PR list is unreadable"; return 1; }
  [ -z "$n" ] || { WB_DEAD_WHY="PR $n came from it"; return 1; }
  wts="$(git -C "$primary" worktree list --porcelain 2>/dev/null | awk -v b="refs/heads/$wb" '
    /^worktree / { p = substr($0, 10); br = ""; lk = 0; next }
    /^branch / { br = substr($0, 8); next }
    /^locked/ { lk = 1; next }
    /^$/ { if (p != "" && br == b) print lk "\t" p; p = ""; next }
    END { if (p != "" && br == b) print lk "\t" p }')"
  while IFS="$tab" read -r lk p; do
    [ -n "$p" ] || continue
    case "$p" in */automate-wave-"$parent"-w*.*/wt) ;; *) WB_DEAD_WHY="it is checked out at $p, not a wave-build worktree"; return 1 ;; esac
    [ "$lk" = 0 ] || { WB_DEAD_WHY="its worktree $p is locked"; return 1; }
    WB_DEAD_WTS="${WB_DEAD_WTS:+$WB_DEAD_WTS
}$p"
  done <<WBEOF
$wts
WBEOF
  fork="$(git -C "$primary" merge-base "$tip" "refs/remotes/origin/$base" 2>/dev/null)" || { WB_DEAD_WHY="it shares no history with origin/$base"; return 1; }
  while IFS="$tab" read -r c pars subj; do
    [ -n "$c" ] || continue
    hit=""
    case "$pars" in
      *" "*" "*) ;;
      *" "*)
        p2="${pars#* }"
        while IFS="$tab" read -r rkind rlane rpath ritem rrun rpr rnum rsha rst; do
          [ "$rkind" = ok ] && [ "$subj" = "Merge lane $rlane ($ritem) PR #$rnum" ] || continue
          { [ "$p2" = "$rsha" ] || git -C "$primary" merge-base --is-ancestor "$p2" "$rsha" 2>/dev/null; } && hit="$rlane PR #$rnum"
          break
        done <<WBEOF
$WV_ROWS
WBEOF
        ;;
      *) [ "$c" = "$tip" ] && case "$subj" in "chore(release): v"*" — fold wave "*) hit=release ;; esac ;;
    esac
    if [ -z "$hit" ]; then
      WB_DEAD_WHY="it carries $(git -C "$primary" rev-parse --short=12 "$c" 2>/dev/null) \"$(printf '%s' "$subj" | cut -c1-80)\", not one of this wave's lane merges"; return 1
    fi
    [ "$hit" = release ] || WB_DEAD_LANES="$hit${WB_DEAD_LANES:+, $WB_DEAD_LANES}"
  done <<WBEOF
$(git -C "$primary" log --first-parent --format="%H$tab%P$tab%s" "$fork..$tip" 2>/dev/null)
WBEOF
  [ -n "$WB_DEAD_LANES" ] || [ -n "$WB_DEAD_WTS" ] || { WB_DEAD_WHY="it holds no lane merge of this wave and no wave-build worktree"; return 1; }
  return 0
}
# _wb_dead_reclaim <primary> <wb> <parent> — remove a checked dead build's worktrees (their temporary folders too) and
# its branch: 0 done, 1 with WB_DEAD_WHY set — it stops at the first failure and names every step that already ran
# (`removed worktree <p>; git branch -D <wb> failed: … — the branch is kept, and a re-run reclaims the rest`: the branch
# still holds only this wave's lane merges, so the next wave-build's dead-build check passes again)
_wb_dead_reclaim() {
  local primary="$1" wb="$2" parent="$3" p d out done_s=""
  WB_DEAD_WHY=""
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if ! out="$(git -C "$primary" worktree remove --force "$p" 2>&1 </dev/null)"; then
      if [ -e "$p" ] || ! git -C "$primary" worktree prune >/dev/null 2>&1; then
        WB_DEAD_WHY="${done_s:+$done_s; }git worktree remove $p failed: $(printf '%s\n' "$out" | sed '/^$/d' | head -1)"
        [ -z "$done_s" ] || WB_DEAD_WHY="$WB_DEAD_WHY — the branch is kept, and a re-run reclaims the rest"
        return 1
      fi
    fi
    d="$(dirname "$p")"
    case "$(basename "$d")" in "automate-wave-$parent-w"*.*) rm -rf "$d" ;; esac
    done_s="${done_s:+$done_s; }removed worktree $p"
  done <<WBEOF
$WB_DEAD_WTS
WBEOF
  if ! out="$(git -C "$primary" branch -D "$wb" 2>&1 </dev/null)"; then
    WB_DEAD_WHY="${done_s:+$done_s; }git branch -D $wb failed: $(printf '%s\n' "$out" | sed '/^$/d' | head -1)"
    [ -z "$done_s" ] || WB_DEAD_WHY="$WB_DEAD_WHY — the branch is kept, and a re-run reclaims the rest"
    return 1
  fi
  return 0
}
# _wb_fresh_branch <primary> <wb> — the first `<wb without -r<n>>-r<n>` (n >= 2) that is neither a local branch nor on
# origin (one ls-remote; unreadable ⇒ the local check alone, the next build's own step 4 still refuses a remote one)
_wb_fresh_branch() {
  local primary="$1" stem="$2" r rem i=2
  r="$(printf '%s' "$stem" | sed -n 's/^\(.*\)-r\([0-9][0-9]*\)$/\2/p')"
  [ -z "$r" ] || { stem="${stem%-r"$r"}"; [ "$r" -lt 2 ] || i=$((r + 1)); }
  rem="$(git -C "$primary" ls-remote --heads origin "refs/heads/$stem-r*" 2>/dev/null </dev/null | awk '{ print $2 }')"
  while git -C "$primary" rev-parse -q --verify "refs/heads/$stem-r$i" >/dev/null 2>&1 \
     || grep -qxF "refs/heads/$stem-r$i" <<<"$rem"; do i=$((i + 1)); done
  printf '%s-r%s' "$stem" "$i"
}

# _wb_ci_gate <primary> <base> — step 7's one reading of ci_gate (automation-profile.sh `ci-gate`): sets
# WB_CIG_MODE (github | local | affected) and WB_CIG_LINE (the reader's line minus its `ci_gate ` prefix).
# The reader is fail-SAFE (exit 0, one line) and this is a correctness gate, so an empty, failed or unknown
# answer reads `local`: doubt runs the full local CI, never the cheap set alone.
_wb_ci_gate() {
  local out
  out="$(bash "${LOOMWRIGHT_WAVE_CI_GATE:-$(dirname "$WAVE_SELF")/automation-profile.sh}" ci-gate "$1" --base "$2" 2>/dev/null </dev/null | head -n 1)"
  case "$out" in
    "ci_gate github — "*) WB_CIG_MODE=github ;;
    "ci_gate affected — "*) WB_CIG_MODE=affected ;;
    "ci_gate local — "*) WB_CIG_MODE=local ;;
    *) WB_CIG_MODE=local; out="ci_gate local — the ci_gate reading was empty or unreadable ($(printf '%s' "$out" | tr '\000-\037' '?' | cut -c1-80)); the full local CI is the gate" ;;
  esac
  WB_CIG_LINE="${out#ci_gate }"
}

wave_build() {
  local rf="" wb="" resolved=0
  trap _wb_on_exit EXIT
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --wave-branch) [ "$#" -ge 2 ] || _wb_refuse "--wave-branch needs a value"; wb="$2"; shift 2 ;;
      --resolved) resolved=1; shift ;;
      -*) _wb_refuse "unknown flag '$1'" ;;
      *) [ -z "$rf" ] || _wb_refuse "unexpected argument '$1'"; rf="$1"; shift ;;
    esac
  done
  [ -n "$rf" ] || _wb_refuse "usage: wave-build <parent_runfile> [--wave-branch <name>] [--resolved]"
  # 0. single-lane mode (`## Run Config` `- parallel: 1`): there is no wave — each lane parks
  # awaiting_merge on its own PR — so nothing is built and nothing is created.
  if _lanes_single_parent "$rf"; then _wb_refuse "single-lane mode (no wave PR)"; fi
  # per-PR mode (`## Run Config` `- wave_mode: off`, the profile's `wave: off`): each lane parks on its own
  # PR and is merged on its own, so there is no wave to build either.
  if _lanes_wave_off "$rf"; then _wb_refuse "per-PR mode (wave_mode: off — no wave PR; each lane PR merges on its own)"; fi
  # --resolved needs the pack a conflict STOP wrote — checked first, so it names the pack whatever else is missing
  local pk=""
  if [ "$resolved" = 1 ]; then
    _lanes_parent_of "$rf" || _wb_refuse "$LP_WHY"
    pk="$(_wb_pack_dir "$LP_PRIMARY" "$LP_PARENT")"
    # no pack: refused here unless the wave still resolves — then an already-open wave PR reads done (step 3) first
    [ -f "$pk/manifest" ] || _lanes_wave_resolve "$rf" "$wb" \
      || _wb_refuse @no_conflict_pack "--resolved: no conflict pack at $pk (nothing stopped on a conflict)"
  fi
  # 1. resolve — the same resolver wave-plan prints from
  _lanes_wave_resolve "$rf" "$wb" || _wb_refuse "$WV_WHY"
  local parent="$WV_PARENT" primary="$WV_PRIMARY" base="$WV_BASE" k="$WV_K" tab n=0 bad=0
  WB_ROOT="$primary"
  local kind lane path item run pr num sha st ls out rc j url
  local wb_arg="$wb"
  wb="$WV_WB"; tab="$(printf '\t')"
  # the owner's standing ruling (run-owner-note): named on its own line, so the relayed output shows which branch the
  # owner ruled and whether this build follows it (a passed --wave-branch wins: an AUT-REBUILD answer's `-r<n>`)
  if [ -n "$WV_RULED" ]; then
    if [ -z "$wb_arg" ] || [ "$wb_arg" = "$WV_RULED" ]; then _wb "branch — $wb (the owner's ruling, owner note ${WV_RULED_NOTE:-?})"
    else _wb "branch — $wb as passed; the owner's standing ruling names $WV_RULED (owner note ${WV_RULED_NOTE:-?})"; fi
  fi
  n="$(printf '%s' "$WV_ROWS" | grep -c . | tr -d ' ')"
  [ "$n" != 0 ] || _wb_refuse @no_wave_lanes "no wave lanes in $parent.lanes"
  # 2. lock — one wave-build per run at a time (see the header: never run-lock.sh)
  WB_LOCKF="$primary/.supervisor/automate/$parent.wave-build"
  if ! LOOMWRIGHT_LANES_LOCK_WAIT_S="${LOOMWRIGHT_WAVE_LOCK_WAIT_S:-6}" _lt_lock "$WB_LOCKF"; then
    local h; h="$(_lt_holder "$WB_LOCKF.lock")"; WB_LOCKF=""
    _wb_refuse @lock_busy "another wave-build for $parent is running (lock $primary/.supervisor/automate/$parent.wave-build.lock, holder pid ${h%% *})"
  fi
  # 3. done — an open PR from the wave branch means the build already finished
  if ! j="$(cd "$primary" && "$LANES_GH" pr list --head "$wb" --state all --json number,url,state,headRefName --limit 50 2>/dev/null </dev/null)" \
     || ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$j"; then
    _wb_refuse @gh_read_failed "cannot read the PRs from $wb (gh pr list failed) — fail closed"
  fi
  url="$(jq -r --arg b "$wb" '[.[] | select(.headRefName == $b and .state == "OPEN") | .url] | first // empty' <<<"$j" 2>/dev/null)"
  if [ -n "$url" ]; then
    # an open wave PR ends any conflict this run stopped on (integrated, or rebuilt from a fresh branch)
    pk="$(_wb_pack_dir "$primary" "$parent")"; [ ! -d "$pk" ] || { rm -rf "$pk"; _wb "cleanup — conflict pack $pk removed (the wave PR is open)"; }
    # …and any PR-step retry for it (opened by hand after a failed gh pr create)
    pk="$(_wb_retry_file "$primary" "$parent")"; [ "$(_wb_retry_get "$pk" branch)" != "$wb" ] || rm -f "$pk" "$pk.body"; pk=""
    WB_OUTCOME=pass; WB_CODE=ok; _wb_watch "$url"; _wb "done — wave PR $url already open"; return 0
  fi
  url="$(jq -r --arg b "$wb" '[.[] | select(.headRefName == $b and .state == "MERGED") | .url] | first // empty' <<<"$j" 2>/dev/null)"
  [ -z "$url" ] || _wb_refuse @already_merged "wave PR $url from $wb is already merged — run fleet-closeout"
  # 4. refusals — nothing is created before every one of them passed
  local pr_retry=0
  git -C "$primary" ls-remote --exit-code --heads origin "refs/heads/$wb" >/dev/null 2>&1; rc=$?
  case "$rc" in
    0) # a pushed build whose PR step failed (its retry marker names this branch, and no PR of any state is from it)
       # re-enters the PR step once the lane checks below pass; anything else is the old refusal
       if [ "$resolved" = 0 ] && [ "$(_wb_retry_get "$(_wb_retry_file "$primary" "$parent")" branch)" = "$wb" ] \
          && [ "$(jq 'length' <<<"$j" 2>/dev/null)" = 0 ]; then
         pr_retry=1
       else
         _wb_refuse @branch_exists "$wb already exists on origin with no open PR — open one by hand, or delete the branch, or pass --wave-branch"
       fi ;;
    2) ;;
    *) _wb_refuse @origin_unreadable "cannot read origin (git ls-remote exit $rc) — fail closed" ;;
  esac
  [ -n "$pk" ] || pk="$(_wb_pack_dir "$primary" "$parent")"
  local pk_wt="" pk_head="" cur
  if [ "$resolved" = 1 ]; then
    [ -f "$pk/manifest" ] || _wb_refuse @no_conflict_pack "--resolved: no conflict pack at $pk (nothing stopped on a conflict)"
    # the pack must still describe the kept build: same branch, its tip unmoved, its worktree clean and idle, the
    # lane's PR head unchanged, every hand-written file free of markers — else refused, nothing touched
    [ "$(_wb_pack_get "$pk" branch)" = "$wb" ] || _wb_refuse @conflict_pack_stale "the conflict pack is for $(_wb_pack_get "$pk" branch), not $wb — pass the same --wave-branch as the stopped build"
    pk_wt="$(_wb_pack_get "$pk" worktree)"; pk_head="$(_wb_pack_get "$pk" head)"
    cur="$(git -C "$primary" rev-parse -q --verify "refs/heads/$wb" 2>/dev/null)" \
      || _wb_refuse @conflict_pack_stale "the conflict pack is stale: $wb no longer exists — run wave-build again"
    [ "$cur" = "$pk_head" ] || _wb_refuse @conflict_pack_stale "the conflict pack is stale: $wb is at ${cur:0:12} not the ${pk_head:0:12} the stop recorded — run wave-build again from a fresh branch"
    [ "$(git -C "$pk_wt" symbolic-ref -q HEAD 2>/dev/null)" = "refs/heads/$wb" ] \
      || _wb_refuse @conflict_pack_stale "the conflict pack's worktree $pk_wt is gone or not on $wb — run wave-build again from a fresh branch"
    if git -C "$pk_wt" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 || [ -n "$(git -C "$pk_wt" status --porcelain 2>/dev/null)" ]; then
      _wb_refuse @conflict_pack_stale "the kept worktree $pk_wt is not clean — the pack is the only place to integrate; restore it (git -C $pk_wt merge --abort / checkout .) and re-run --resolved"
    fi
    local pf
    while IFS= read -r pf; do
      [ -n "$pf" ] || continue
      [ -f "$pk/files/$pf" ] || _wb_refuse @conflict_pack_unresolved "$pf is missing from the conflict pack — restore it, then re-run --resolved"
      ! grep -qE '^(<<<<<<<|>>>>>>>) ' "$pk/files/$pf" 2>/dev/null \
        || _wb_refuse @conflict_pack_unresolved "$pf in the conflict pack still carries conflict markers — finish integrating it, then re-run --resolved"
    done <<WBEOF
$(_wb_pack_get "$pk" file)
WBEOF
  elif [ -f "$pk/manifest" ]; then
    # an open pack blocks every plain build of this run, whatever --wave-branch asks for: the refusal names the
    # branch the pack records (the stopped build's), never the one just requested. "Open" = a branch line naming a local
    # branch — the same predicate as automate-next-step's ns_wave_conflict_json and guard-lane-wait-armed's pack_pending
    local pkb; pkb="$(_wb_pack_get "$pk" branch)"
    if [ -n "$pkb" ] && git -C "$primary" rev-parse -q --verify "refs/heads/$pkb" >/dev/null 2>&1; then
      # the refusal is the step itself, not a pointer to it: a host that ran this build as its own step hands the
      # coordinator only this line (run automate-2026-12-09-005520, 2026-12-15), so it names the files, the --resolved
      # command and the one question — the same step automate-next-step routes every coordinator entry to
      local pkl pkn pkf
      pkl="$(_wb_pack_get "$pk" lane)"; pkn="$(_wb_pack_get "$pk" pr)"
      pkf="$( { _wb_pack_get "$pk" file; _wb_pack_get "$pk" generated; } | sed '/^$/d' | paste -sd ',' - | sed 's/,/, /g')"
      _wb_refuse @conflict_pack_open "$pkb holds a stopped build's conflict pack ($pk) for ${pkl:-a lane} (PR #${pkn:-?}) in ${pkf:-its files} — a plain wave-build cannot run while it is open; integrate it: edit each file under $pk/files/ to keep both sides (wave-plan's conflict rules), then run wave-build $rf --wave-branch $pkb --resolved; if it cannot be resolved safely, ask the owner ONE AUT-CONFLICT question (Resolve with my note · Keep parked)"
    fi
  fi
  # a local branch of that name: judged after the lane checks and the fetch (below), reclaimed only as a dead build
  local wb_local=0
  if [ "$resolved" = 0 ] && git -C "$primary" rev-parse -q --verify "refs/heads/$wb" >/dev/null 2>&1; then wb_local=1; fi
  LN_TABLE="$WV_TABLE"; LN_PRIMARY="$primary"; LN_PARENT="$parent"
  while IFS="$tab" read -r kind lane path item run pr num sha st; do
    [ -n "$kind" ] || continue
    case "$kind" in
      nolane) _wb "refused — wave item $item has no lane in $parent.lanes"; bad=1; continue ;;
      nopr) _wb "refused — $lane has no PR recorded in its run file"; bad=1; continue ;;
      nohead) _wb "refused — $lane PR #$num head sha unreadable"; bad=1; continue ;;
    esac
    [ "$st" = OPEN ] || { _wb "refused — $lane PR #$num is ${st/#-/unreadable}, not OPEN"; bad=1; continue; }
    ls="$(_lanes_state_of "$lane")"
    case "$ls" in awaiting_merge|ready_for_release) ;;
      *) _wb "refused — $lane is not parked (lane-status reads $ls; needs awaiting_merge or ready_for_release)"; bad=1 ;;
    esac
  done <<EOF
$WV_ROWS
EOF
  [ "$bad" = 0 ] || { WB_CODE=lane_not_ready; exit 1; }
  # 4c. requirement published — a lane that amended its item's requirement in its own checkout (an owner's ruling
  # changing the acceptance criteria) after its wave-end conversion pushed its metadata leaves that edit local:
  # nothing else pushes it until the post-merge close-out, so the wave PR would ship code the published requirement
  # contradicts (run automate-2026-12-09-005520, L17, 2026-12-15: AC2/AC6/AC11 amended in the lane at 10:29Z, the
  # metadata branch still at 2026-12-04). Branch mode only; meta-sync's own status reads it (it fetches the metadata
  # branch into the lane, as lane-remove's check does). Refused, nothing created, the step named: lane-convert-ready
  # on a parked lane re-runs its metadata pushes, the requirement included (no done claim, so the evidence gate keeps it).
  local mb ms rq
  while IFS="$tab" read -r kind lane path item run pr num sha st; do
    [ "$kind" = ok ] || continue
    if ! mb="$(_lanes_meta_branch "$path")"; then
      _wb "refused — $lane: metadata mode unknown (cannot prove its requirement $item is published)"; [ "$bad" = 3 ] || bad=2; continue
    fi
    [ -n "$mb" ] || continue
    if ! ms="$(bash "$META_SYNC" status --branch "$mb" --root "$path" --paths 2>/dev/null </dev/null)"; then
      _wb "refused — $lane: meta-sync status unreadable (cannot prove its requirement $item is published)"; [ "$bad" = 3 ] || bad=2; continue
    fi
    rq="${item#./}"
    case "$(printf '%s\n' "$ms" | head -n 1)" in
      unreachable*) _wb "refused — $lane: the metadata branch $mb is unreachable (cannot prove its requirement $rq is published)"; [ "$bad" = 3 ] || bad=2 ;;
      local_ahead*|conflict*)
        if grep -qxF -- "$rq" < <(printf '%s\n' "$ms" | sed -n '2,$p' | sed 's/^  //; s/ (deleted locally)$//'); then
          _wb "refused — $lane: its requirement $rq was changed in the lane and is not on $mb ($(printf '%s\n' "$ms" | head -n 1)) — publish it first: run lane-convert-ready $path (it re-runs the lane's metadata push), then wave-build again"
          bad=3
        fi ;;
    esac
  done <<EOF
$WV_ROWS
EOF
  # every lane's line is printed; the ONE event code is the most specific: a proven unpublished requirement (3) wins
  # over a lane whose state could not be read (2), whatever the planner order
  case "$bad" in 0) ;; 3) WB_CODE=requirement_unpublished; exit 1 ;; *) WB_CODE=meta_unreadable; exit 1 ;; esac
  # the PR step's retry (GAP L): the branch is already built and pushed, so only step 10 runs again — after the lane
  # checks AND 4c, so a requirement amended since the build is refused here exactly as on a first build
  if [ "$pr_retry" = 1 ]; then _wb_pr_retry "$primary" "$parent" "$wb"; return 0; fi
  git -C "$primary" fetch -q origin </dev/null >/dev/null 2>&1 || _wb_refuse @fetch_failed "git fetch origin failed"
  local bsha; bsha="$(git -C "$primary" rev-parse -q --verify "refs/remotes/origin/$base^{commit}" 2>/dev/null)"
  [ -n "$bsha" ] || _wb_refuse @fetch_failed "origin/$base not found after the fetch"
  while IFS="$tab" read -r kind lane path item run pr num sha st; do
    [ "$kind" = ok ] || continue
    git -C "$primary" cat-file -e "$sha^{commit}" 2>/dev/null && continue
    git -C "$primary" fetch -q origin "refs/pull/$num/head" </dev/null >/dev/null 2>&1
    git -C "$primary" cat-file -e "$sha^{commit}" 2>/dev/null || { _wb "refused — $lane PR #$num head $sha not fetchable from origin"; bad=1; }
  done <<EOF
$WV_ROWS
EOF
  [ "$bad" = 0 ] || { WB_CODE=fetch_failed; exit 1; }
  # 4a. a local wave branch: this run's own dead build is reclaimed; anything else is ONE AUT-REBUILD ask (header
  # "a dead build" above). The lock is held, step 3 read no open or merged PR and step 4 found nothing on origin.
  if [ "$wb_local" = 1 ]; then
    if ! _wb_dead_check "$primary" "$wb" "$parent" "$base" "$j"; then
      _wb_refuse @branch_ambiguous "local branch $wb already exists and is not a dead wave-build's ($WB_DEAD_WHY) — nothing changed; ask the owner ONE AUT-REBUILD question (Build on a fresh branch ⇒ run wave-build $rf --wave-branch $(_wb_fresh_branch "$primary" "$wb") · Keep parked)"
    fi
    local dtip; dtip="$(git -C "$primary" rev-parse -q --verify "refs/heads/$wb" 2>/dev/null)"
    _wb_dead_reclaim "$primary" "$wb" "$parent" || _wb_refuse @reclaim_failed "reclaiming the dead build on $wb failed: $WB_DEAD_WHY"
    bash "$HELPERS" progress-append "$WV_RF" "$(date -u +%Y-%m-%dT%H:%M:%SZ) wave build reclaimed: $wb at $dtip — a dead build's (lane merges ${WB_DEAD_LANES:-none}); rebuilt from origin/$base" >/dev/null 2>&1 </dev/null
    _wb "reclaimed — $wb at ${dtip:0:12}: a dead build's (lane merges ${WB_DEAD_LANES:-none}; no live wave-build, not on origin, no PR) — its worktree and branch removed, rebuilding from origin/$base"
  fi
  # 4b. overlap — the files more than one lane of this wave changed (warn-only: printed here, carried
  # into the wave PR body, the ## Progress record and the result line; never a refusal or a hold)
  _lanes_wave_overlap
  local wo_line
  while IFS= read -r wo_line; do [ -n "$wo_line" ] && _wb "$wo_line"; done <<EOF
$WO_LINES
EOF
  # 5. worktree — off the fresh origin/<base>, never in the primary's working tree (--resolved: the stopped
  # build's kept worktree, on the branch the pack was checked against above)
  local tmp wt ids="" lanes_s="" lanes_t="" witems="" wlanes=""
  if [ "$resolved" = 1 ]; then
    wt="$pk_wt"; tmp="$(dirname "$wt")"
    _wb "worktree — $wt on $wb (the stopped build's, at ${pk_head:0:12})"
  else
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/automate-wave-$parent-w$k.XXXXXX" 2>/dev/null)" || _wb_refuse @worktree_failed "mktemp failed"
    wt="$tmp/wt"
    if ! out="$(git -C "$primary" worktree add -q --no-track -b "$wb" "$wt" "$bsha" 2>&1 </dev/null)"; then
      rm -rf "$tmp"; _wb_refuse @worktree_failed "git worktree add failed: $(printf '%s\n' "$out" | head -1)"
    fi
    _wb "worktree — $wt on $wb off origin/$base ${bsha:0:12}"
  fi
  WB_WT="$wt"
  # 6. merges, planner order, exact head shas
  local msg files mnote=""
  while IFS="$tab" read -r kind lane path item run pr num sha st; do
    [ "$kind" = ok ] || continue
    msg="Merge lane $lane ($item) PR #$num"
    if [ "$resolved" = 1 ] && [ "$lane" = "$(_wb_pack_get "$pk" lane)" ] && [ -f "$pk/manifest" ]; then
      # the lane the stop was on: its PR head must be the one the pack was cut from, then the coordinator's
      # integration is taken in (_wb_integrate); any mismatch refuses with the branch exactly as it was
      [ "$sha" = "$(_wb_pack_get "$pk" sha)" ] \
        || _wb_refuse @conflict_pack_stale "the conflict pack is stale: $lane PR #$num head moved to ${sha:0:12} since the stop — run wave-build again from a fresh branch"
      _wb_integrate "$pk" "$wt" || _wb_refuse @conflict_pack_stale "$WB_PACK_WHY"
    elif [ "$resolved" = 1 ] && git -C "$wt" merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
      mnote=" (already on $wb)"
    elif ! out="$(GIT_MERGE_AUTOEDIT=no git -C "$wt" merge -q --no-ff "$sha" -m "$msg" 2>&1 </dev/null)" \
       && ! _wb_regen "$wt" "$lane" "$num" "$msg" "$tmp"; then
      files="$(git -C "$wt" diff --name-only --diff-filter=U 2>/dev/null | paste -sd ',' - | sed 's/,/, /g')"
      [ -z "$WB_REGEN_WHY" ] || { git -C "$wt" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 && git -C "$wt" merge --abort >/dev/null 2>&1; }
      [ -z "$WB_REGEN_WHY" ] || _wb_stop @regen_failed "conflict merging $lane (PR #$num) in ${WB_REGEN_FILES:-$files}: $WB_REGEN_WHY — merge aborted; nothing pushed; worktree kept at $wt"
      if [ -n "$files" ]; then
        # The conflict pack (header above): written while the markers are still on disk, then the merge aborts
        local pk_ok=0
        _wb_pack_write "$pk" "$wt" "$lane" "$num" "$sha" "$item" "$msg" "$wb" "$(git -C "$wt" diff --name-only --diff-filter=U 2>/dev/null)" && pk_ok=1
        git -C "$wt" merge --abort >/dev/null 2>&1
        # D80 Part E.5: name what landed on the base since this lane's merge-base and shares a conflicted file (a
        # report, network-free, read from the primary's fresh origin/<base>), one line before the stop
        _wb "landed — $( (lanes_merge_overlap_landed "$primary" --head "$sha" --base "$base" --files "$files" --label "$lane") 2>/dev/null </dev/null)"
        if [ "$pk_ok" = 1 ]; then
          bash "$HELPERS" progress-append "$WV_RF" "$(date -u +%Y-%m-%dT%H:%M:%SZ) wave build stopped: conflict merging $lane (PR #$num) in $files — conflict pack .supervisor/wave-conflict/$parent" >/dev/null 2>&1 </dev/null
          _wb_stop @merge_conflict "conflict merging $lane (PR #$num) in $files — integrate it: edit each file under $pk/files/ to keep both sides (wave-plan's conflict rules), then run wave-build $rf --wave-branch $wb --resolved; if it cannot be resolved safely, ask the owner ONE AUT-CONFLICT question; worktree kept at $wt"
        fi
        bash "$HELPERS" progress-append "$WV_RF" "$(date -u +%Y-%m-%dT%H:%M:%SZ) wave build stopped: conflict merging $lane (PR #$num) in $files — no conflict pack: $WB_PACK_WHY" >/dev/null 2>&1 </dev/null
        _wb_stop @merge_conflict "conflict merging $lane (PR #$num) in $files — no conflict pack ($WB_PACK_WHY): ask the owner ONE AUT-CONFLICT question; worktree kept at $wt"
      fi
      git -C "$wt" rev-parse -q --verify MERGE_HEAD >/dev/null 2>&1 && git -C "$wt" merge --abort >/dev/null 2>&1
      _wb_stop @merge_failed "merging $lane (PR #$num) failed: $(printf '%s\n' "$out" | sed '/^$/d' | head -1) — worktree kept at $wt"
    fi
    _wb "merge — $lane ($item) PR #$num ${sha:0:12}$mnote"; mnote=""
    witems="$witems$item
"; wlanes="$wlanes $lane"
    lanes_s="${lanes_s:+$lanes_s, }$lane PR #$num"
    lanes_t="$lanes_t| $lane | \`$item\` | #$num | \`$sha\` |
"
  done <<EOF
$WV_ROWS
EOF
  # the title's ids and number (one place: the release commit, the title and the body all print them)
  ids="$(printf '%s' "$witems" | _wb_ids)"
  k="$(_wb_real_wave "$WV_RF" "$k" "$wlanes")"
  # 7. CI — ONE source of truth for this head (ci_gate; header step 7), in the worktree
  local ci=skipped civ="" cig cigm flag dirty
  if [ -f "$wt/scripts/ci-local.sh" ]; then
    _wb_ci_gate "$primary" "$base"; cigm="$WB_CIG_MODE"; cig="$WB_CIG_LINE"
    _wb "ci gate — $cig"
    case "$cigm" in github) flag=--early ;; affected) flag=--affected ;; *) flag="" ;; esac
    (cd "$wt" && bash scripts/ci-local.sh $flag) > "$tmp/ci-local.log" 2>&1 </dev/null; rc=$?
    if [ "$rc" = 2 ] && [ -n "$flag" ]; then
      # the project's ci-local.sh refused the flag (a usage error): never a skipped gate — the full run instead
      _wb "ci gate — this project's scripts/ci-local.sh refused $flag (exit 2: $(grep . "$tmp/ci-local.log" 2>/dev/null | tail -1 | cut -c1-160)); running the full local CI instead"
      cigm=local; flag=""
      (cd "$wt" && bash scripts/ci-local.sh) > "$tmp/ci-local.log" 2>&1 </dev/null; rc=$?
    fi
    civ="$(grep '^ci-local' "$tmp/ci-local.log" 2>/dev/null | grep -E '^ci-local( --[a-z]+)?: (PASS|FAIL)' | tail -1 | cut -c1-200)"
    [ "$rc" = 0 ] || _wb_stop @ci_failed "local CI${flag:+ ($flag)} failed (exit $rc${civ:+: $civ}) — log $tmp/ci-local.log; nothing pushed; worktree kept at $wt"
    case "$cigm" in
      github) ci="cheap pass, required checks gate"; _wb "ci — cheap checks pass${civ:+ ($civ)}; the full suite was NOT run locally: the wave PR's required checks are the gate" ;;
      affected) ci="affected pass"; _wb "ci — affected pass${civ:+ ($civ)}; the full suite runs only in the wave PR's CI" ;;
      *) ci=pass; _wb "ci — pass${civ:+ ($civ)}" ;;
    esac
  else
    _wb "ci — skipped (no scripts/ci-local.sh; the wave PR's CI is the gate)"
  fi
  dirty="$(git -C "$wt" status --porcelain 2>/dev/null | head -3 | cut -c4- | paste -sd ',' - | sed 's/,/, /g')"
  [ -z "$dirty" ] || _wb_stop @worktree_dirty "the worktree is not clean before the release step ($dirty) — nothing pushed; worktree kept at $wt"
  # 8. release step — the LAST commit
  local ver="" rsha=""
  if [ -f "$wt/scripts/bump-version.sh" ]; then
    (cd "$wt" && bash scripts/bump-version.sh) > "$tmp/bump.log" 2>&1 </dev/null; rc=$?
    [ "$rc" = 0 ] || _wb_stop @release_failed "release step failed (bump-version.sh exit $rc: $(grep . "$tmp/bump.log" 2>/dev/null | tail -1 | cut -c1-200)) — log $tmp/bump.log; nothing pushed; worktree kept at $wt"
    if [ -f "$wt/loomwright/.claude-plugin/plugin.json" ]; then ver="$(jq -r '.version // empty' "$wt/loomwright/.claude-plugin/plugin.json" 2>/dev/null)"; fi
    [ -n "$ver" ] || ver="$(sed -n 's/^bump-version: bumped [^ ]* -> \([^ ]*\) .*/\1/p' "$tmp/bump.log" | tail -1)"
    ver="${ver#v}"
    [ -n "$ver" ] || _wb_stop @release_failed "release step ran but the new version is unreadable — log $tmp/bump.log; nothing pushed; worktree kept at $wt"
    [ -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ] || _wb_stop @release_failed "release step changed nothing — nothing pushed; worktree kept at $wt"
    if ! out="$(git -C "$wt" add -A 2>&1 && git -C "$wt" commit -q -m "chore(release): v$ver — fold wave $k fragments ($ids)" 2>&1 </dev/null)"; then
      _wb_stop @release_failed "release commit failed: $(printf '%s\n' "$out" | sed '/^$/d' | head -1) — nothing pushed; worktree kept at $wt"
    fi
    rsha="$(git -C "$wt" rev-parse HEAD)"
    _wb "release — v$ver committed ${rsha:0:12}"
  else
    _wb "release — skipped (no scripts/bump-version.sh; run this project's release step on the wave branch)"
  fi
  # 9. push — the wave branch only, a regular push
  if ! out="$(git -C "$wt" push -q -u origin "$wb" 2>&1 </dev/null)"; then
    _wb_stop @push_failed "the push of $wb failed: $(printf '%s\n' "$out" | sed '/^$/d' | head -1) — nothing pushed; worktree kept at $wt"
  fi
  _wb "push — origin/$wb at $(git -C "$wt" rev-parse --short=12 HEAD)"
  # 10. the wave PR
  local title body cil rel wo_body=""
  if [ "$WO_N" != 0 ]; then
    wo_body="
### Files changed by more than one lane

Every lane of this wave was built on the same base without seeing the others, so these files merged cleanly (or by hand) without anyone reviewing the lanes' changes to them together. Review each one as a single change before merging:

$(printf '%s\n' "$WO_LINES" | sed -n 's/^overlap — \(.*\) changed by \(.*\)$/- `\1` — \2/p')
"
  fi
  title="$(_wb_title "$k" "$parent" "$ids")"
  case "$ci" in
    pass) cil="pass${civ:+ (\`$civ\`)}" ;;
    cheap*) cil="the cheap checks only (\`scripts/ci-local.sh --early\`${civ:+: \`$civ\`}) — the full suite was not run locally, because this PR's required checks are the gate (\`$cig\`). Merge only once they are green" ;;
    affected*) cil="the tests the change touches only (\`scripts/ci-local.sh --affected\`${civ:+: \`$civ\`}) — the full suite runs only in this PR's CI (\`$cig\`)" ;;
    *) cil="skipped (no \`scripts/ci-local.sh\`; this PR's CI is the gate)" ;;
  esac
  if [ -n "$rsha" ]; then rel="\`${rsha:0:12}\` — v$ver (\`scripts/bump-version.sh\`), the last commit"; else rel="skipped (no \`scripts/bump-version.sh\`; run this project's release step on this branch before merging)"; fi
  body="Wave $k of \`/automate\` run \`$parent\`, built by \`wave-build\` (\`scripts/automate-wave.sh\`): each lane PR's exact head merged \`--no-ff\` in planner order onto \`origin/$base\`.

| Lane | Item | PR | Merged head |
|---|---|---|---|
$lanes_t
- Local CI: $cil${WB_REGEN_ALL:+
- Regenerated on a merge conflict (by the generator \`.agent/generated-files.tsv\` declares, on the merged tree): $WB_REGEN_ALL}${WB_INTEG_ALL:+
- Integrated on a merge conflict (by the coordinator, from the conflict pack — review it before merging): $WB_INTEG_ALL}
- Release commit: $rel
$wo_body
Merging this PR with a merge commit also marks each lane PR above merged on GitHub (their heads are ancestors of this branch; a squash merge would not). Then \`/automate --resume $parent\` runs \`fleet-closeout\`, which closes out and removes every lane. Nothing in the engine merges this PR — that stays the owner's.

🤖 Generated with [Claude Code](https://claude.com/claude-code)"
  local line rel_s=skipped; [ -z "$ver" ] || rel_s="v$ver"
  local wo_s="none"; [ "$WO_N" = 0 ] || wo_s="$WO_N file(s) changed by 2+ lanes"
  local rtpl="wave built: $wb — PR @WAVE_PR_URL@ (lanes: $lanes_s; ci $ci; release $rel_s; overlap $wo_s${WB_INTEG_ALL:+; integrated $WB_INTEG_ALL})"
  if ! out="$(cd "$wt" && "$LANES_GH" pr create --base "$base" --head "$wb" --title "$title" --body "$body" 2>&1 </dev/null)"; then
    # the PR step's retry (GAP L): the marker lets the next wave-build re-enter this step alone
    local rf_m rlast wo_r=""
    rf_m="$(_wb_retry_file "$primary" "$parent")"; rlast="$(printf '%s\n' "$out" | sed '/^$/d' | tail -1 | cut -c1-200)"
    [ "$WO_N" = 0 ] || wo_r="(overlap: $WO_N file(s) changed by 2+ lanes of this wave — listed in the PR body; review them before merging)"
    if printf '%s' "$body" > "$rf_m.body" \
       && _wb_retry_write "$rf_m" "$wb" "$(git -C "$wt" rev-parse HEAD)" "$base" "$title" "$(_wb_heads)" 1 "$wt" "$rtpl" "$wo_r" "$rlast"; then
      if [ "$(_wb_retry_max)" -le 1 ]; then   # the only try allowed was this one: say what the next pass does
        _wb_stop @pr_create_failed "gh pr create failed: $rlast — $wb IS pushed; attempt 1 of 1, the last: the next wave-build parks it; open the PR by hand: gh pr create --base $base --head $wb; worktree kept at $wt"
      fi
      _wb_stop @pr_create_failed "gh pr create failed: $rlast — $wb IS pushed; attempt 1 of $(_wb_retry_max): the next wave-build retries the PR step (or open the PR by hand: gh pr create --base $base --head $wb); worktree kept at $wt"
    fi
    rm -f "$rf_m.body"
    _wb_stop @pr_create_failed "gh pr create failed: $rlast — $wb IS pushed; open the PR by hand: gh pr create --base $base --head $wb (the retry marker could not be written); worktree kept at $wt"
  fi
  url="$(printf '%s\n' "$out" | grep -E '^https?://' | tail -1)"
  [ -n "$url" ] || url="$(cd "$wt" && "$LANES_GH" pr list --head "$wb" --state open --json url --jq '.[0].url' 2>/dev/null </dev/null)"
  [ -n "$url" ] || url="(url unreadable — see gh pr list --head $wb)"
  # 11. record
  line="$(date -u +%Y-%m-%dT%H:%M:%SZ) ${rtpl//@WAVE_PR_URL@/$url}"
  if bash "$HELPERS" progress-append "$WV_RF" "$line" >/dev/null 2>&1; then _wb "record — $parent ## Progress: $line"
  else _wb "record — WARNING: the ## Progress line could not be appended to $parent.md: $line"; fi
  # 12. cleanup — the branch stays (it is pushed); the temporary worktree goes
  if git -C "$primary" worktree remove --force "$wt" >/dev/null 2>&1; then rm -rf "$tmp"; _wb "cleanup — worktree removed ($wb kept, pushed)"
  else _wb "cleanup — WARNING: git worktree remove refused; remove $wt by hand"; fi
  [ ! -d "$pk" ] || { rm -rf "$pk"; _wb "cleanup — conflict pack $pk removed (the wave PR is open)"; }
  rm -f "$(_wb_retry_file "$primary" "$parent")" "$(_wb_retry_file "$primary" "$parent").body"   # a stale PR-step retry
  WB_OUTCOME=pass; WB_CODE=ok
  _wb_watch "$url"
  if [ "$WO_N" = 0 ]; then _wb "opened — $url"
  else _wb "opened — $url (overlap: $WO_N file(s) changed by 2+ lanes of this wave — listed in the PR body; review them before merging)"; fi
  return 0
}

wave_main() {
  local sub="${1:-}"; shift 2>/dev/null || true
  case "$sub" in
    wave-build) wave_build "$@" ;;
    -h|--help|help) awk 'NR >= 2 && /^#/ { sub(/^# ?/, ""); print; next } NR >= 2 { exit }' "$WAVE_SELF" ;;
    *) echo "wave-build: refused — unknown subcommand '$sub' (usage: automate-wave.sh wave-build <parent_runfile> [--wave-branch <name>])"; return 1 ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then wave_main "$@"; exit $?; fi
