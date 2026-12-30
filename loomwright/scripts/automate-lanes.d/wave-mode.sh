# ==================================================================================================
# wave-mode.sh — per-PR mode (the automation profile's `wave: off`, skills/automate-loop/lanes.md
# "Per-PR mode"): the run's recorded mode (_lanes_wave_mode / _lanes_wave_off), its one-time record on the
# parent's `## Run Config` through runfile-write (_lanes_wave_mode_record, called by lane-create), and the
# merge queue's READ-ONLY base check (lanes_base_check, `lane-base-check`). Split out of wave.sh to keep
# each module within 800 lines, with fleet-closeout's primary sync (_lanes_sync_primary) for the same reason; it reads wave.sh's _lanes_base_of / _lanes_gen_table at call time.
# ---- per-PR mode (the automation profile's `wave: off`) ---------------------------------------------
# _lanes_wave_mode <parent_runfile> — `on` | `off` from its `## Run Config` `- wave_mode: <v>[ (source: …)]`
# line (the one record of the run's mode); prints nothing when the run has no such line (a run started
# before the key existed, a sequential run, single-lane mode). A value other than on|off prints `on`.
_lanes_wave_mode() {
  awk '/^## / { c = ($0 ~ /^## Run Config[[:space:]]*$/); next }
       c && /^-[[:space:]]*wave_mode:/ { v = $0; sub(/^-[[:space:]]*wave_mode:[[:space:]]*/, "", v); sub(/[[:space:]].*/, "", v)
         print (v == "off" ? "off" : "on"); exit }' "${1:-/dev/null}" 2>/dev/null
}
# _lanes_wave_off <parent_runfile> — 0 when the run recorded `- wave_mode: off` (per-PR mode), else 1.
_lanes_wave_off() { [ "$(_lanes_wave_mode "${1:-}")" = off ]; }
# _lanes_auto_merge <parent_runfile> <primary> — the run's ONE merge setting, as a lane that parks on its own PR
# (single-lane or per-PR mode) reads it at lane-create: prints `1` (the lane's READY park goes through the
# trusted-merge gate, `automate-helpers.sh gate-eval`) or `0` (the owner merges). In order:
#   the profile's `merge: never` ⇒ 0, whatever the run says (init-check already refused --auto-merge on it);
#   the parent `## Run Config` `mode:` field reads `auto-merge` from the owner's own flag (`(source: flag)`, or a
#     legacy field with no marker) ⇒ 1 — `--auto-merge` is the run-wide override, the same flag a sequential run takes;
#   the profile's `merge: auto` ("merge automatically when everything is green") ⇒ 1;
#   anything else — `merge: ask`, an unreadable profile, no Run Config — ⇒ 0 (fail toward the owner's merge).
# Read at EVERY lane-create (as a sequential PICK re-reads the profile per item), so a profile change reaches the
# next lane, never a lane already running. Never called for a wave lane: its PR goes into the wave PR.
_lanes_auto_merge() {
  local rf="$1" root="$2" ap="${LOOMWRIGHT_LANES_PROFILE:-$HERE/automation-profile.sh}" pm m
  pm="$(bash "$ap" get "$root" merge --value 2>/dev/null </dev/null | head -n 1)"
  [ "$pm" != never ] || { echo 0; return 0; }
  m="$(awk '/^## / { c = ($0 ~ /^## Run Config[[:space:]]*$/); next }
       c && /^-[ \t]/ { n = split($0, fs, "|")
         for (i = 1; i <= n; i++) { x = fs[i]; if (i == 1) sub(/^-/, "", x); gsub(/^[ \t]+|[ \t]+$/, "", x)
           if (x ~ /^mode:/) { sub(/^mode:[ \t]*/, "", x); print x; exit } } }' "$rf" 2>/dev/null)"
  case "$m" in "auto-merge (source: flag)"|auto-merge) echo 1; return 0 ;; esac
  [ "$pm" = auto ] && { echo 1; return 0; }
  echo 0
}
# _lanes_wave_mode_record <parent_runfile> <primary> — the FIRST lane-create of an N > 1 run reads the repo's
# automation profile once (`automation-profile.sh get <primary> wave`, user scope only). `off` is recorded as
# `- wave_mode: off (source: profile)` in `## Run Config`, with ONE `## Progress` line; `on`, the default, and a
# profile that cannot be read write nothing (no line means wave mode). Prints the mode the run now has, read
# back from the file: `on` when the run has no `## Run Config` block to hold the line. Idempotent: a run that
# already holds a `wave_mode` line prints it and writes nothing (lane-create calls this under the table lock).
_lanes_wave_mode_record() {
  local rf="$1" root="$2" line v tmp ap="${LOOMWRIGHT_LANES_PROFILE:-$HERE/automation-profile.sh}"
  v="$(_lanes_wave_mode "$rf")"; [ -z "$v" ] || { echo "$v"; return 0; }
  line="$(bash "$ap" get "$root" wave 2>/dev/null </dev/null | grep -m1 '^wave: ')"
  v="$(printf '%s' "$line" | sed -nE 's/^wave: (on|off) \(source: profile\)$/\1/p')"
  [ "$v" = off ] || { echo on; return 0; }
  grep -q '^## Run Config[[:space:]]*$' "$rf" 2>/dev/null || { echo on; return 0; }
  # the parent run file has ONE writer path: stage the edit, then ONE validated `runfile-write` (as every other
  # parent write here: _lanes_sg_release, the hand-merged paused write); a refused write records nothing (on)
  tmp="$(mktemp "${TMPDIR:-/tmp}/lane-wave-mode.XXXXXX" 2>/dev/null)" || { echo on; return 0; }
  LN_LINE="- wave_mode: off (source: profile)" awk '
    BEGIN { line = ENVIRON["LN_LINE"] }
    /^## / { if (c && !done) { print line; done = 1 } c = ($0 ~ /^## Run Config[[:space:]]*$/); print; next }
    c && /^-[[:space:]]*wave_mode[[:space:]]*:/ { if (!done) { print line; done = 1 } next }
    { print }
    END { if (c && !done) print line }' "$rf" > "$tmp" 2>/dev/null \
    && bash "$HELPERS" runfile-write "$rf" < "$tmp" >/dev/null 2>&1 || { rm -f "$tmp"; echo on; return 0; }
  rm -f "$tmp"
  v="$(_lanes_wave_mode "$rf")"; [ -n "$v" ] || v=on
  [ "$v" != off ] || bash "$HELPERS" progress-append "$rf" "$(now_utc) wave mode: off (source: profile) — each lane parks on its own PR and is merged on its own; no wave PR (lanes.md \"Per-PR mode\")" >/dev/null 2>&1 </dev/null
  echo "$v"
}

# lane-base-check <parent_runfile> — READ-ONLY, per-PR mode's merge queue (the automation profile's
# `wave: off`; lanes.md "Per-PR mode"). Once a lane PR merges, every other lane parked `awaiting_merge`
# was made ready against an older base: it must take the new base and pass CI and review again before it
# may merge. For each lane `lane-status` reads `awaiting_merge` with a PR, ONE `gh pr view <pr> --json
# headRefOid` and ONE GitHub compare (`gh api repos/<o>/<r>/compare/<base>...<head>`, its `behind_by` —
# never mergeStateStatus) print
#   `lane-base-check: re-pass — <lane> <pr> is <k> commit(s) behind <base> — lane-launch <lane_dir>
#    --owner-command '<cmd>' --resume-run <lane run_id>`   (the coordinator runs it under the owner's command;
#    the lane's own RECONCILE merges the base, pushes through the guarded path, re-runs its drain, re-parks)
#   `lane-base-check: current — <lane> <pr> contains <base>`
#   `lane-base-check: unknown — <lane> <pr>: <why>`        (nothing to run; the next check reads again)
# then ONE `lane-base-check: <n> to re-pass` line. A run not in per-PR mode prints ONE `lane-base-check:
# skipped — …` line (its wave PR integrates the lanes). Never fetches, merges, pushes or launches.
# Exit 0; 1 when the parent run file is refused.
# _lanes_head_moved <lane_dir> <run_id> <state> <owner> <repo> <pr_head> <pr_url> — READ-ONLY: prints the lane checkout's short
# HEAD and returns 0 when the PR head moved ON THE FORGE past that checkout (the owner's "Update branch") in the shape
# the lane's RECONCILE re-drains (automate-next-step.sh ns_head_moved_due): the checkout's HEAD is not the PR head,
# GitHub's compare <HEAD>...<pr_head> reads `status: ahead` with `behind_by: 0`, and an escalated park's cause is a
# head-tied check cause (check_pending | check_red_unrelated | check_red), and the PR reads mergeable MERGEABLE (as
# ns_head_moved_due wants: a conflicting or not-yet-computed PR would make the relaunch a no-op). Anything unreadable
# ⇒ 1 (not named).
_lanes_head_moved() {
  local path="$1" run="$2" state="$3" o="$4" r="$5" head="$6" pr="$7" l cause cmp
  l="$(git -C "$path" rev-parse -q --verify HEAD 2>/dev/null)"
  [[ "$l" =~ ^[0-9a-f]{40}$ ]] && [ "$l" != "$head" ] || return 1
  if [ "$state" = escalated ]; then
    cause="$(awk '/^## Current/ { c = 1; next } /^## / { c = 0 } c && /^- escalation_cause: / { sub(/^- escalation_cause: /, ""); sub(/ \|.*/, ""); print; exit }' "$path/.supervisor/automate/$run.md" 2>/dev/null)"
    case "$cause" in check_pending|check_red_unrelated|check_red) ;; *) return 1 ;; esac
  fi
  cmp="$(cd "$LP_PRIMARY" && "$LANES_GH" api "repos/$o/$r/compare/$l...$head" 2>/dev/null </dev/null)"
  [ "$(jq -r '.status // empty' <<<"$cmp" 2>/dev/null)" = ahead ] && [ "$(jq -r '.behind_by // empty' <<<"$cmp" 2>/dev/null)" = 0 ] || return 1
  [ "$(cd "$LP_PRIMARY" && "$LANES_GH" pr view "$pr" --json mergeable --jq .mergeable 2>/dev/null </dev/null)" = MERGEABLE ] || return 1
  printf '%s' "${l:0:8}"
}
lanes_base_check() {
  local rf="${1:-}" doc base tab lane path run state pr head o r cmp ba hm n=0
  [ -n "$rf" ] && [ "$#" -le 1 ] || die "usage: lane-base-check <parent_runfile>"
  _lanes_parent_of "$rf" || { echo "lane-base-check: refused — $LP_WHY"; return 1; }
  rf="$LP_PRIMARY/.supervisor/automate/$LP_PARENT.md"
  if ! _lanes_wave_off "$rf"; then
    echo "lane-base-check: skipped — not per-PR mode (## Run Config has no wave_mode: off): the wave PR integrates the lanes"; return 0
  fi
  if ! base="$(_lanes_base_of "$LP_PRIMARY" 2>&1)"; then
    echo "lane-base-check: unknown — the base branch is unresolved (${base%%$'\n'*})"; echo "lane-base-check: 0 to re-pass"; return 0
  fi
  tab="$(printf '\t')"
  doc="$(bash "$SELF" lane-status "$rf" --json 2>/dev/null </dev/null)"
  if ! jq -e '(.lanes | type) == "array"' >/dev/null 2>&1 <<<"$doc"; then
    echo "lane-base-check: unknown — lane-status --json unreadable"; echo "lane-base-check: 0 to re-pass"; return 0
  fi
  while IFS="$tab" read -r lane path run state pr; do
    [ -n "$lane" ] || continue
    case "$state" in awaiting_merge|escalated) ;; *) continue ;; esac
    # an escalated lane is named only when its head moved (below); every unknown line stays the READY park's
    if [[ ! "$pr" =~ ^https?://[^/]+/([^/]+)/([^/]+)/pull/[0-9]+$ ]]; then
      [ "$state" = awaiting_merge ] && echo "lane-base-check: unknown — $lane ${pr:--}: no PR recorded"; continue
    fi
    o="${BASH_REMATCH[1]}"; r="${BASH_REMATCH[2]}"
    head="$(cd "$LP_PRIMARY" && "$LANES_GH" pr view "$pr" --json headRefOid --jq .headRefOid 2>/dev/null </dev/null)"
    if [[ ! "$head" =~ ^[0-9a-f]{40}$ ]]; then
      [ "$state" = awaiting_merge ] && echo "lane-base-check: unknown — $lane $pr: its head is unreadable"; continue
    fi
    if hm="$(_lanes_head_moved "$path" "$run" "$state" "$o" "$r" "$head" "$pr")"; then
      n=$((n + 1))
      echo "lane-base-check: re-pass — $lane $pr head moved on the forge to $head past the lane's checkout ($hm), no drain there — lane-launch $path --owner-command '<cmd>' --resume-run $run"
      continue
    fi
    [ "$state" = awaiting_merge ] || continue
    cmp="$(cd "$LP_PRIMARY" && "$LANES_GH" api "repos/$o/$r/compare/$base...$head" 2>/dev/null </dev/null)"
    ba="$(jq -r '.behind_by // empty' <<<"$cmp" 2>/dev/null)"
    case "$ba" in ''|*[!0-9]*) echo "lane-base-check: unknown — $lane $pr: the compare with $base is unreadable"; continue ;; esac
    if [ "$ba" -gt 0 ]; then
      n=$((n + 1))
      echo "lane-base-check: re-pass — $lane $pr is $ba commit(s) behind $base — lane-launch $path --owner-command '<cmd>' --resume-run $run"
    else
      echo "lane-base-check: current — $lane $pr contains $base"
    fi
  done < <(jq -r '.lanes[] | [.lane, .path, .run_id, .state, (.pr // "")] | @tsv' <<<"$doc" 2>/dev/null)
  echo "lane-base-check: $n to re-pass"
}

# lane-catchup <lane_root> [--base <branch>] — READ-ONLY on the lane's branch: the catch-up check a lane's GATE
# runs before its READY park (skills/automate-loop/lanes.md "Catch up before the READY park"). Why (run
# automate-2026-12-09-005520, wave 7, 2026-12-16): lane L19 parked ready with loop-inventory id AL-660 while main
# took its own AL-660; each branch was green alone, the merge was textually clean, and only the wave build's
# full local CI caught the duplicate id, after about 70 minutes, twice. This check catches that class in the lane:
#   1. `git fetch origin <base>` (the base: --base, else resolve-base-branch.sh on <lane_root>);
#   2. a throwaway worktree of the lane's HEAD (detached, under $TMPDIR — the lane's branch, index and working
#      tree are never touched) and, when HEAD does not contain origin/<base>, `git merge --no-ff origin/<base>` in
#      it, COMMITTED on that detached HEAD (no branch names it): a gate that reads `git merge-base origin/<base>
#      HEAD` (check-version-bump.sh, check-doc-currency.sh) must see the merge, not the lane's own head — with an
#      uncommitted merge both read the lane's old base and fail on a tree CI would pass (found replaying L19's
#      c3dd1801 against main at 37526711, 2026-12-17);
#   3. the project's CHEAP checks on that tree: the `early:` entries `scripts/ci-local.sh --list` prints (the
#      static gates, the loop-inventory check and the other early-marked tests — the project's own list, never
#      hand-kept here; not the full ci-local.sh), each run as `bash <entry>` from that tree's root, concurrently.
#      A project with no scripts/ci-local.sh has no cheap checks, and the line says so.
# Prints ONE line, exit 0:
#   `lane-catchup: current — HEAD contains origin/<b> (<tip>); <checks>`
#   `lane-catchup: behind — <k> commit(s) behind origin/<b> (<tip>); the merge is clean; <checks>`
#   `lane-catchup: conflict — merging origin/<b> (<tip>) conflicts in <files>`
#   `lane-catchup: red — <tree>: <entry> — <its first FAIL lines>[; …]`   (a cheap check failed on that tree)
#   `lane-catchup: unknown — <why>`                         (fail CLOSED at the gate: never read as ready; a merge that fails with no unmerged path — a lock, a hook — is `unknown — merging origin/<b> (<tip>) failed with no conflicting file: <git's first line>`, never a conflict)
# where <checks> is `cheap checks green (<n> early entries)` or `cheap checks: none (no scripts/ci-local.sh)`.
# Trust: the entries are read from the merged tree and run there — the same trust wave-build gives the
# scripts/ci-local.sh it runs from the merged wave tree.
# _lanes_cu_end <line> — lane-catchup's one exit: its throwaway worktree (CU_TMP/wt of CU_ROOT) goes first, then the line
_lanes_cu_end() {
  git -C "$CU_ROOT" worktree remove --force "$CU_TMP/wt" >/dev/null 2>&1; rm -rf "$CU_TMP"; git -C "$CU_ROOT" worktree prune >/dev/null 2>&1
  echo "$1"
}
lanes_catchup() {
  local root="${1:-}" base="" tip head tmp wt state="current" k=0 files list n=0 e i rc red="" d tree
  [ -n "$root" ] || die "usage: lane-catchup <lane_root> [--base <branch>]"
  shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --base) base="${2:-}"; [ -n "$base" ] || die "lane-catchup: --base needs a branch"; shift 2 ;;
      *) die "usage: lane-catchup <lane_root> [--base <branch>]" ;;
    esac
  done
  local C="lane-catchup:"
  git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "$C unknown — not a git checkout: $root"; return 0; }
  if [ -z "$base" ]; then base="$(_lanes_base_of "$root" 2>/dev/null | head -n 1)"; fi
  git check-ref-format --branch "$base" >/dev/null 2>&1 || { echo "$C unknown — the base branch is unresolved (${base:-none})"; return 0; }
  git -C "$root" fetch -q origin "$base" </dev/null >/dev/null 2>&1 || { echo "$C unknown — git fetch origin $base failed"; return 0; }
  tip="$(git -C "$root" rev-parse -q --verify "refs/remotes/origin/$base^{commit}" 2>/dev/null)"
  head="$(git -C "$root" rev-parse -q --verify "HEAD^{commit}" 2>/dev/null)"
  [[ "$tip" =~ ^[0-9a-f]{40}$ ]] && [[ "$head" =~ ^[0-9a-f]{40}$ ]] || { echo "$C unknown — origin/$base or HEAD unreadable"; return 0; }
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/lane-catchup.XXXXXX" 2>/dev/null)" || { echo "$C unknown — no temp dir"; return 0; }
  wt="$tmp/wt"; CU_ROOT="$root"; CU_TMP="$tmp"
  git -C "$root" worktree add -q --detach "$wt" "$head" </dev/null >/dev/null 2>&1 || { _lanes_cu_end "$C unknown — git worktree add failed"; return 0; }
  tree="HEAD"
  if ! git -C "$root" merge-base --is-ancestor "$tip" "$head" 2>/dev/null; then
    state=behind; k="$(git -C "$root" rev-list --count "$head..$tip" 2>/dev/null)"; tree="the merge with origin/$base (${tip:0:12})"
    if ! git -C "$wt" -c user.name=lane-catchup -c user.email=lane-catchup@localhost -c commit.gpgsign=false \
        merge -q --no-ff --no-edit -m "lane-catchup: merge origin/$base (throwaway)" "$tip" </dev/null >"$tmp/merge.err" 2>&1; then
      files="$(git -C "$wt" diff --name-only --diff-filter=U 2>/dev/null | head -n 5 | paste -sd ',' - | sed 's/,/, /g')"
      if [ -z "$files" ]; then   # no unmerged path: a lock, a hook or an internal error, never reported as a conflict
        d="$(grep -v '^[[:space:]]*$' "$tmp/merge.err" 2>/dev/null | head -n 1 | tr -s ' \t' ' ')"; [ -n "$d" ] || d="the merge exited non-zero with no message"
        _lanes_cu_end "$C unknown — merging origin/$base (${tip:0:12}) failed with no conflicting file: ${d:0:200}"; return 0
      fi
      _lanes_cu_end "$C conflict — merging origin/$base (${tip:0:12}) conflicts in $files"; return 0
    fi
  fi
  if [ -f "$wt/scripts/ci-local.sh" ]; then
    list="$(cd "$wt" && env LC_ALL=C bash scripts/ci-local.sh --list </dev/null 2>"$tmp/list.err")" \
      || { d="$(tail -n 1 "$tmp/list.err" 2>/dev/null | tr -s ' \t' ' ')"; _lanes_cu_end "$C unknown — scripts/ci-local.sh --list failed on $tree${d:+ (${d:0:200})}"; return 0; }
    mkdir -p "$tmp/out"
    while IFS= read -r e; do
      e="${e#early: }"; [ -n "$e" ] || continue
      n=$((n + 1)); printf '%s\n' "$e" > "$tmp/out/$n.entry"
      # shellcheck disable=SC2086  # an entry is `<script> [<argument>]`, as ci-local.sh lists it
      ( cd "$wt" && env LC_ALL=C bash $e </dev/null > "$tmp/out/$n.log" 2>&1; echo "$?" > "$tmp/out/$n.rc" ) &
    done < <(printf '%s\n' "$list" | grep '^early: ')
    wait
    i=0
    while [ "$i" -lt "$n" ]; do
      i=$((i + 1)); rc="$(cat "$tmp/out/$i.rc" 2>/dev/null)"
      [ "$rc" = 0 ] && continue
      d="$(grep -E 'FAIL' "$tmp/out/$i.log" 2>/dev/null | head -n 3 | tr -s ' \t' ' ' | paste -sd ';' - | sed 's/;/; /g')"
      [ -n "$d" ] || d="$(tail -n 1 "$tmp/out/$i.log" 2>/dev/null | tr -s ' \t' ' ')"
      red="${red:+$red; }$(cat "$tmp/out/$i.entry") — ${d:-exit ${rc:-unknown}}"
    done
    if [ -n "$red" ]; then _lanes_cu_end "$C red — $tree: ${red:0:600}"; return 0; fi
    [ "$n" -gt 0 ] || { _lanes_cu_end "$C unknown — scripts/ci-local.sh --list printed no early: entry on $tree"; return 0; }
    d="cheap checks green ($n early entries)"
  else
    d="cheap checks: none (no scripts/ci-local.sh)"
  fi
  if [ "$state" = current ]; then _lanes_cu_end "$C current — HEAD contains origin/$base (${tip:0:12}); $d"
  else _lanes_cu_end "$C behind — $k commit(s) behind origin/$base (${tip:0:12}); the merge is clean; $d"; fi
  return 0
}
# ---- the scope re-gate question's per-PR wording (scope.sh _lanes_sg_question / _lanes_sg_parallel_note) -----------
# _lanes_sg_perpr — after _lane_ctx: 0 when the lane's parent run recorded `- wave_mode: off` (per-PR mode: each lane
# parks on its own PR, no wave PR), read from the parent run file as every lane-create reads it (_lanes_wave_off); no
# parent context, or a run with no such line, is wave mode (1). _lanes_sg_where prints how a question names the other
# lanes: `in this wave`, or `running beside it` in per-PR mode; _lanes_sg_defer_words what Defer to next wave does.
_lanes_sg_perpr() { [ -n "${LN_PRIMARY:-}" ] && [ -n "${LN_PARENT:-}" ] && _lanes_wave_off "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.md"; }
# _lanes_sg_append <out> — after _lane_ctx: the owner's `append_files` (automation-profile.sh, user scope, read for the
# primary's repo), one path per line, when the parent run is per-PR (_lanes_sg_perpr); empty otherwise and on any
# failed read (fail-SAFE: no list = every shared file is an overlap). The scope re-gate (scope.sh _lanes_sg_check) never
# records a listed file as shared: items append to it, and a real conflict surfaces when the second PR catches up with
# the base. The fill planner reads the same key under the same condition (plan-waves _pw_load_append).
_lanes_sg_append() {
  : > "$1"
  _lanes_sg_perpr || return 0
  bash "$HERE/automation-profile.sh" get "$LN_PRIMARY" append_files --value 2>/dev/null </dev/null \
    | jq -r 'if type == "array" then .[] | select(type == "string" and length > 0) else empty end' > "$1" 2>/dev/null || : > "$1"
}
# lane-append-files <lane_dir> — READ-ONLY: the owner's `append_files` this lane may share with other work, one path per
# line, by the scope re-gate's own rule (_lanes_sg_append: the parent run records `- wave_mode: off`, the list read from
# the automation profile for the primary's repo). Nothing — exit 0 — when <lane_dir> is not a lane, the run is a wave
# run, no list is set, or the profile cannot be read: an empty answer means "no exemption", every shared file stays an
# overlap. Supervisor's Phase 1.5 PRE-FLIGHT SYNC route reads it (supervisor-next-step.sh sn_preflight_append_only), so
# the in-lane overlap gate, the fill planner and the scope re-gate agree on which files never block. Exit 2 on usage.
lanes_append_files() {
  [ "$#" -eq 1 ] && [ -n "$1" ] || { echo "lane-append-files: usage: lane-append-files <lane_dir>" >&2; return 2; }
  local tmp
  _lane_ctx "$1" 2>/dev/null || return 0
  tmp="$(mktemp "${TMPDIR:-/tmp}/lane-append.XXXXXX" 2>/dev/null)" || return 0
  _lanes_sg_append "$tmp"
  cat "$tmp" 2>/dev/null
  rm -f "$tmp"
  return 0
}
_lanes_sg_where() { if _lanes_sg_perpr; then printf 'running beside it'; else printf 'in this wave'; fi; }
_lanes_sg_others() { if _lanes_sg_perpr; then printf 'the other running lanes'; else printf 'the rest of its wave'; fi; }
_lanes_sg_defer_words() {
  if _lanes_sg_perpr; then printf 'defer it (it leaves the running lanes and is planned again when a lane frees)'
  else printf 'defer to the next wave'; fi
}
#
# _lanes_sg_perpr_note <label> — scope.sh _lanes_sg_parallel_note's sentence in per-PR mode: there is no wave build, each
# lane opens its own PR, so the second to merge is behind the base and a conflict in the shared files parks that lane
# escalated for the owner (lane-base-check's re-pass, lanes.md "Per-PR mode"); a declared generated file is no
# exception, since nothing regenerates it on a base re-pass.
_lanes_sg_perpr_note() {
  local lb="$1"
  if [ -n "$SG_FILES" ] && [ "$SG_KIND" = overlap ]; then
    printf '%s' "$lb means each lane opens its own PR changing $SG_FILES: once one merges, the other is behind the base, and a conflict there parks that lane escalated for you to resolve on its PR branch (per-PR mode: no wave build integrates them, and no shared file is regenerated)."
  else
    printf '%s' "$lb means each lane opens its own PR: once one merges, the other is behind the base, and a conflict in what cannot be compared parks that lane escalated for you to resolve on its PR branch (per-PR mode: no wave build integrates them)."
  fi
}

# _lanes_sync_primary <primary> — `git pull --ff-only` of the primary on its base branch; prints
# `pulled <base>` or `skipped — <reason>`. The refusal set mirrors automate-trail.sh's `_sync_primary`
# (closeout's step-4 sync): detached HEAD, another branch, tracked modifications, a failed fetch,
# already synced, a refused pull — never a reset, a stash, a checkout or a commit.
_lanes_sync_primary() {
  local p="$1" base cur st
  if ! base="$(_lanes_base_of "$p" 2>&1)"; then echo "skipped — ${base%%$'\n'*}"; return 0; fi
  cur="$(git -C "$p" symbolic-ref -q --short HEAD 2>/dev/null)"
  if [ -z "$cur" ]; then echo "skipped — primary checkout is on a detached HEAD"; return 0; fi
  if [ "$cur" != "$base" ]; then echo "skipped — primary checkout is on $cur, not $base"; return 0; fi
  if ! st="$(git -C "$p" status --porcelain --untracked-files=no 2>/dev/null)"; then echo "skipped — git status unreadable"; return 0; fi
  if [ -n "$st" ]; then echo "skipped — uncommitted tracked changes ($(printf '%s\n' "$st" | cut -c4- | head -3 | paste -sd ',' - | sed 's/,/, /g'))"; return 0; fi
  if ! git -C "$p" fetch -q origin >/dev/null 2>&1; then echo "skipped — git fetch failed"; return 0; fi
  if [ "$(git -C "$p" rev-parse -q --verify HEAD 2>/dev/null)" = "$(git -C "$p" rev-parse -q --verify "refs/remotes/origin/$base" 2>/dev/null)" ]; then
    echo "skipped — already synced ($base at origin/$base)"; return 0
  fi
  if ! git -C "$p" pull -q --ff-only origin "$base" >/dev/null 2>&1; then echo "skipped — git pull --ff-only refused (no reset attempted)"; return 0; fi
  echo "pulled $base"
}
