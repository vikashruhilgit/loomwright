# automate-lanes.d/scope.sh — sourced by automate-lanes.sh (see its header). SCOPE: the files a brief plans
# outside its item's `## Touches`, read deterministically so no model computes the set difference
# (lane-scope-regate Part A). Reuses readiness.sh's declared-set readers — _lanes_declared (the Touches read:
# `plan-waves --touches`, companions included), _lanes_brief_paths (the brief grammar) and _lanes_is_declared
# (the matcher wave-build's overlap check and the scope fence use) — and copies none of them.
#
# scope-outside <item> <brief> [--root <dir>] — READ-ONLY. <item> is the requirement file (repo-relative, or
# absolute under the root); <brief> any readable brief file (Launch Pad passes its scratch brief). The root
# is --root, else `git rev-parse --show-toplevel`, else $PWD. The brief's paths are its Subtask Contracts
# `path:` values and `lanes:` entries (_lanes_brief_paths is key-aware: `external_requires:` entries are
# package names and prose, never read); `changelog.d/` paths are exempt, as the scope fence exempts them. Prints
# ONE first line, exit 0:
# A path the brief's own `## Scope widening` already records (accepted or pending-coordinator) is never listed again,
# so re-entering Launch Pad's Phase 6 asks only about new paths.
#   inside           every brief path is inside Touches (a brief naming no path included)
#   unknown          Touches reads `unknown …` (declared unknown, missing, unparsable): the item runs alone, so
#                    no widening is asked about; no list follows
#   outside <n>      then the <n> brief paths outside Touches, one per line, sorted
#   unreadable <n>   `plan-waves --touches` failed (a missing item, malformed companions): then EVERY brief
#                    path, one per line — fail CLOSED, never read as `inside`
# Exit 1 with one `automate-lanes: scope-outside: …` stderr line, nothing on stdout: usage, an unreadable
# brief, a root that is not a directory, no temp dir.
lanes_scope_outside() {
  local item="" brief="" root="" a tmp n f
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --root) [ "$#" -ge 2 ] || die "scope-outside: --root needs a value"; root="$2"; shift 2 ;;
      -*) die "scope-outside: unknown option $1 (usage: scope-outside <item> <brief> [--root <dir>])" ;;
      *) if [ -z "$item" ]; then item="$1"; elif [ -z "$brief" ]; then brief="$1"
         else die "scope-outside: unexpected argument $1 (usage: scope-outside <item> <brief> [--root <dir>])"; fi
         shift ;;
    esac
  done
  { [ -n "$item" ] && [ -n "$brief" ]; } || die "scope-outside: usage: scope-outside <item> <brief> [--root <dir>]"
  { [ -f "$brief" ] && [ -r "$brief" ]; } || die "scope-outside: brief unreadable: $brief"
  [ -n "$root" ] || root="$(git rev-parse --show-toplevel 2>/dev/null)" || root=""
  [ -n "$root" ] || root="$PWD"
  root="$(cd "$root" 2>/dev/null && pwd -P)" || die "scope-outside: root is not a directory"
  case "$item" in
    /*) a="$(cd "$(dirname "$item")" 2>/dev/null && pwd -P)" && item="$a/$(basename "$item")"
        item="${item#"$root"/}" ;;   # still absolute (outside the root) ⇒ plan-waves fails ⇒ `unreadable`
  esac
  tmp="$(mktemp -d 2>/dev/null)" || die "scope-outside: no temp dir"
  _lanes_declared "$root" "$item" "" "$tmp/touches"   # no brief: the Touches set alone
  # changelog.d/ is exempt (the fence's rule); external_requires never reaches here (the reader is key-aware)
  _lanes_brief_paths "$brief" 2>/dev/null | awk '!/^changelog\.d\//' | env LC_ALL=C sort -u > "$tmp/brief"
  _lanes_sg_widening "$brief" all > "$tmp/recorded"
  if [ "$LD_TOUCHES_READ" = failed ]; then
    n="$(grep -c . "$tmp/brief")"; echo "unreadable ${n:-0}"; cat "$tmp/brief"
  elif [ "$LD_TOUCHES" = unknown ]; then
    echo unknown
  else
    : > "$tmp/out"
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      _lanes_is_declared "$f" "$tmp/touches" || _lanes_is_declared "$f" "$tmp/recorded" || printf '%s\n' "$f" >> "$tmp/out"
    done < "$tmp/brief"
    n="$(grep -c . "$tmp/out")"
    if [ "${n:-0}" -eq 0 ]; then echo inside; else echo "outside $n"; cat "$tmp/out"; fi
  fi
  rm -rf "$tmp"
}

# scope-diff <item> --base <ref> [--root <dir>] — READ-ONLY: the scope fence's rule (_lanes_fence_outside) over
# `git diff --name-only --no-renames <ref>...HEAD`, declared set = _lanes_declared with no brief (Touches unknown
# declares nothing). ONE line, exit 0: `scope-diff: inside (<N> files)` | `outside — <first five>[, +<n> more]` |
# `unreadable — <why>`. Exit 1 (stderr) on usage / a root that is not a directory; <item> resolved as scope-outside.
lanes_scope_diff() {
  local item="" base="" root="" a tmp n
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --base|--root) [ "$#" -ge 2 ] && [ -n "$2" ] || die "scope-diff: $1 needs a value"; if [ "$1" = --base ]; then base="$2"; else root="$2"; fi; shift 2 ;;
      -*) die "scope-diff: unknown option $1 (usage: scope-diff <item> --base <ref> [--root <dir>])" ;;
      *) [ -z "$item" ] || die "scope-diff: unexpected argument $1 (usage: scope-diff <item> --base <ref> [--root <dir>])"; item="$1"; shift ;;
    esac
  done
  { [ -n "$item" ] && [ -n "$base" ]; } || die "scope-diff: usage: scope-diff <item> --base <ref> [--root <dir>]"
  [ -n "$root" ] || root="$(git rev-parse --show-toplevel 2>/dev/null)" || root=""
  root="$(cd "${root:-$PWD}" 2>/dev/null && pwd -P)" || die "scope-diff: root is not a directory"
  case "$item" in /*) a="$(cd "$(dirname "$item")" 2>/dev/null && pwd -P)" && item="$a/$(basename "$item")"; item="${item#"$root"/}" ;; esac
  case "$item" in /*) echo "scope-diff: unreadable — item outside the root: $item"; return 0 ;; esac
  [ -f "$root/$item" ] || { echo "scope-diff: unreadable — item missing: $item"; return 0; }
  tmp="$(mktemp -d 2>/dev/null)" || { echo "scope-diff: unreadable — no temp dir"; return 0; }
  git -C "$root" diff --name-only --no-renames "$base...HEAD" > "$tmp/files" 2>/dev/null \
    || { rm -rf "$tmp"; echo "scope-diff: unreadable — git diff $base...HEAD failed"; return 0; }
  _lanes_declared "$root" "$item" "" "$tmp/declared"
  _lanes_fence_outside "$tmp/files" "$tmp/declared" > "$tmp/out"
  n="$(grep -c . "$tmp/out")"
  if [ "${n:-0}" -eq 0 ]; then echo "scope-diff: inside ($(grep -c . "$tmp/files" | tr -d ' ') files)"
  else echo "scope-diff: outside — $(awk -v n="$n" 'NR <= 5 { printf "%s%s", (NR > 1 ? ", " : ""), $0 } END { if (n > 5) printf ", +%d more", n - 5 }' "$tmp/out")"; fi
  rm -rf "$tmp"
}

# ==================================================================================================================
# THE SCOPE RE-GATE (lane-scope-regate Part B). Inside a `--parallel N > 1` lane, automate-next-step.sh parks the lane
# `scope_hold` right after its Launch Pad phase saved a brief (the pinned `launch-pad saved <brief>` line first), before
# the Supervisor phase writes any code. The coordinator then compares the lane's FINAL file set with every other live
# lane of the wave (lane-scope-check) and decides (lane-scope-decide). Every save holds, so the check is two-way by
# construction: lane X compared against lane Y's reserved Touches (Y not saved yet) is compared again when Y saves.
#
# lane-scope-check <lane_dir|L<n>> — READ-ONLY, exit 0 (exit 1 only on usage / not a lane). The lane's set is
# _lanes_declared (Touches as the planner reserved it + the saved brief's `path:` / `lanes:` entries, changelog.d/
# dropped; never an `external_requires:` entry); each other live lane of the wave (a lane-table row not removed / abandoned whose item the
# parent `## Current` `- wave:` line names — every row when there is none) is read the same way when it has a saved
# brief this pass, else by its reserved Touches alone. Files are matched with _lanes_is_declared in BOTH directions
# (the matcher wave-build's _lanes_wave_overlap uses). Prints, in this order:
#   unreadable — <what>                    one per set that cannot be read (no saved brief, an unreadable brief,
#                                          `plan-waves --touches` failed, no lane-table row) — fail CLOSED: never clear
#   overlap — <file> shared with <L> (saved brief|reserved Touches)[, …]   one per shared file, sorted
#   drift — <item> changed since the brief was saved (<old>..<new>)   the requirement read (drift.sh's ONE reader,
#                                          lane-req-drift; when the lane saved a brief this pass, or the driver's RUN
#                                          check parked it on drift — a checkpoint re-pick, whose set is then read
#                                          from the brief it resumes) differs from the version the segment recorded
#                                          (<old> `unrecorded` when none was)
#   unreadable — requirement <item>: …     that read failed (fetch, missing path, unknown mode) — fail CLOSED
#   clear                                  only when no line above was printed (an `accepted` pair — the owner's
#                                          recorded Continue anyway for this exact drift — prints nothing)
#   widening — <path>                      one per path of the brief's `## Scope widening` section marked
#                                          `- decision: pending-coordinator` (a lane's Launch Pad never asks LP-SCOPE)
#
# lane-scope-decide <lane_dir|L<n>> <continue|serialize|defer|drop|revise> [--after L<m>]
#                   [--gate AUT-OVERLAP|LP-SCOPE|AUT-DRIFT]… [--owner-command '<cmd>'] — the coordinator's ONE writer for a
# held lane (the lane's run file must read `pause_reason: scope_hold` and no lane process may run; else refused, exit 1,
# nothing written). It re-runs the check itself. `--gate` (repeatable) names the question(s) the owner answered;
# `serialize`, `defer`, `drop` and `revise` always need one, `continue` needs `--gate AUT-OVERLAP` when the file-set check
# is not `clear`, `--gate AUT-DRIFT` when the requirement read is `drift`, and `--gate AUT-OVERLAP` or `LP-SCOPE` when a
# widening is pending (refused otherwise — the coordinator never continues past an overlap or a drift on its own). An
# `unreadable` requirement refuses `continue` whatever the gates: the lane stays held until a re-check reads, or Defer.
# Launching decisions need
# `--owner-command` (the launch authority: missing ⇒ `lane-scope-decide: BLOCKED — <lane> — no owner-invoked command
# — need the owner`, exit 3, nothing written).
#   continue   accepts a pending widening (`- decision: pending-coordinator` ⇒ `- accepted: <gate> <YYYY-MM-DD>` in the
#              lane's brief), releases the park (ONE validated runfile-write: `## Status: running` + `pause_reason:
#              null`), one lane line `scope re-gate released (continue)`, one parent line `scope re-gate: <lane> clear`
#              or `scope re-gate: <lane> continue in parallel — shares <files> with <lanes>` (`— unreadable: …` for an
#              unreadable set), then `lane-launch <lane_dir> --continue --owner-command '<cmd>'`: the lane's driver
#              resumes at RUN on the brief its `launch-pad saved` line names — never PICK, never a second Launch Pad.
#              On a drift (with --gate AUT-DRIFT) the lane line is `scope re-gate released (continue — superseded
#              requirement <old>..<new>)` — the pair drift.sh then reads `accepted` — and the parent line `scope re-gate:
#              <lane> continue on a superseded requirement <item> (<old>..<new>); file set: <the line above, lane dropped>`.
#   serialize  --after L<m> (a live lane of the wave): records `scope re-gate: scope_wait L<m> (serialize)` (lane) and
#              `scope re-gate: <lane> serialize — scope_wait: L<m>` (parent) once, and stays held until L<m> reads
#              ready_for_release / awaiting_merge / merged, or closed out after its merge (awaiting_go / done) — re-run it then. Refused, nothing written, when L<m> already
#              waits (directly or through others) for this lane: the wait could never end. Refused too when L<m> has
#              ended (escalated, failed, died, gone, no_pr_stop, removed …; a rate_limit park has not ended, it can be resumed): it
#              will never read ready without the owner, and a lane already waiting
#              on it reads undecided again (_lanes_scope_held), so the Stop guard and AUT-OVERLAP return. It reads L<m>'s PR head (`gh pr view
#              --json headRefOid,headRefName`), fetches that branch from origin into the held lane and checks the
#              fetched head IS that sha, then PRINTS the `git -C <lane> merge --no-ff <sha> -m …` to run on the held lane's checked-out
#              branch — its base, since the Supervisor phase has not created a feature branch yet (ACQUIRE starts the
#              branch at a local base that origin/<base> is an ancestor of, so it starts from the merge). This script runs
#              no merge (no lane subcommand merges); a conflict is the owner's, never force-resolved. Re-run once the
#              head is in HEAD: then the release and relaunch as `continue`.
#   defer      the item leaves this wave: refused on a dirty tree or a local commit not on origin; else one lane line,
#              salvage (`<lane>-deferred-…` under salvage/), the parent `- wave:` line rewritten without the item
#              (`current-wave`), the clone removed and its table state set `abandoned` — so no lane claims the item
#              (backlog's in_flight, pick-guard) — and two parent lines. The parent Queue row stays `- [ ]`, so the
#              next `plan-waves` plans it into a later wave. No ABANDONED stamp, no metadata push (nothing ran).
#              Keeps lane-remove's process, question and merge-watcher refusals, not its metadata one: a held lane's
#              run file is always unpushed in branch mode (that refusal would block every defer); salvage keeps it.
#   drop       `--gate LP-SCOPE` only (the owner's Stop): removed exactly like defer, then the parent Queue row is
#              checked off `# skipped:` so no later wave re-plans it. Prints `remaining: <n>`; the coordinator then runs
#              `trail-pr <parent run file> --reason skipped`, as for any skip check-off.
#   revise     releases with `scope re-gate released (revise) — keep off: <files>`: the driver re-plans (a new Launch
#              Pad phase whose prompt names those files) and the new save holds again. With --gate AUT-DRIFT (or a
#              `drift` read) the lane's requirement copy is refreshed FIRST — branch mode: `meta-sync pull --branch <Y>
#              --root <lane>` (lane-create's call); mode off: the primary's file copied in — so the new phase plans from
#              the current text; a failed refresh releases nothing. That save records the new version.
# A lane parked `no_pr_stop` (its plan stopped with no PR, no brief saved) takes `defer` and `drop` here too, with no
# --gate and no scope check, and nothing else: they are the one way such a lane leaves the wave for a later re-plan.
# A relaunch that is HELD or BLOCKED is printed after the release line; the release stands (`lane-status` reads it).
# The coordinator's writes into a held lane: its run file (the release / serialize lines), its brief's widening line,
# revise's requirement refresh, serialize's fetch of the other lane's head and its removal (defer).

# _lanes_sg_brief <lane_dir> <runfile> [resumed] — the brief the lane's current pass saved, as an absolute path: the
# last `launch-pad saved <brief>` line (or the driver brief-resume's `brief resumed <brief> — …`, or its died-phase
# resume's `died phase resumed <brief> — …`) after the last `picked` line (a `scope re-gate released (revise` line
# starts the plan over — the driver's ns_segment_brief rule, whose brief records this list mirrors); empty when there
# is none. With `resumed`: the brief a checkpoint
# re-pick resumes — the last save in ANY earlier segment (a revise release still starts over) — printed only when the
# current segment holds the driver's RUN drift park (a `scope_hold — requirement ` line), the one park a segment with
# no save of its own reaches. Supervisor moves a brief out of jobs/pending/ when it starts, so a recorded path that is
# gone is looked for by name under the other job folders; found nowhere, the recorded path is returned and reads
# unreadable (fail CLOSED).
_lanes_sg_brief() {
  local b
  b="$(awk -v r="${3:-}" '/^## / { sec = $0; next } sec == "## Progress" && /^- / { x = substr($0, 3); if (x ~ /^[0-9][0-9][0-9][0-9]-/) sub(/^[^ ]+ /, "", x)
      if (index(x, "picked ") == 1) { if (r == "") b = ""; h = 0 }
      else if (index(x, "scope re-gate released (revise") == 1) { b = ""; h = 0 }
      else if (index(x, "launch-pad saved ") == 1) b = substr(x, 18)
      else if (index(x, "brief resumed ") == 1) { b = substr(x, 15); sub(/ .*/, "", b) }
      else if (index(x, "died phase resumed ") == 1) { b = substr(x, 20); sub(/ .*/, "", b) }
      else if (index(x, "scope_hold — requirement ") == 1) h = 1 }
    END { if (b != "" && (r == "" || h)) print b }' "$2" 2>/dev/null)"
  [ -n "$b" ] || return 0
  case "$b" in /*) ;; *) b="$1/${b#./}" ;; esac
  if [ ! -f "$b" ]; then
    local d; for d in in-progress done failed; do
      [ -f "$1/.supervisor/jobs/$d/${b##*/}" ] && { printf '%s' "$1/.supervisor/jobs/$d/${b##*/}"; return 0; }
    done
  fi
  printf '%s' "$b"
}
# _lanes_sg_set <lane_dir> <item> <brief|""> <out> — _lanes_declared's set without changelog.d/ (the scope-outside
# rule); returns 1 when the Touches read failed
_lanes_sg_set() {
  _lanes_declared "$1" "$2" "$3" "$4.raw"
  awk '!/^changelog\.d\//' "$4.raw" > "$4" 2>/dev/null; rm -f "$4.raw"
  [ "$LD_TOUCHES_READ" = ok ]
}
# _lanes_sg_widening <brief> [all] — the paths of a `## Scope widening` section's `- decision: pending-coordinator`
# batches (the first word of each path line, backticks dropped; a batch is its path lines and the decision line after
# them, so a later batch's answer never re-asks an accepted one). With `all`, every path the section records.
_lanes_sg_widening() {
  awk -v all="${2:-}" '/^## / { s = ($0 == "## Scope widening"); next }
    s && /^- decision: pending-coordinator[[:space:]]*$/ { for (i = 1; i <= b; i++) L[++n] = B[i]; b = 0; next }
    s && /^- accepted:/ { if (all == "") b = 0; next }
    s && /^- decision:/ { next }
    s && /^- / { v = substr($0, 3); gsub(/`/, "", v); sub(/[[:space:]].*/, "", v); if (v ~ /[\/.]/) B[++b] = v }
    END { for (i = 1; i <= n; i++) print L[i]; if (all != "") for (i = 1; i <= b; i++) print B[i] }' "$1" 2>/dev/null
}
# _lanes_sg_wave_rows <lane> — `lane<TAB>path<TAB>item<TAB>run_id` of every OTHER live lane of <lane>'s wave
# (after _lane_ctx: LN_TABLE, LN_PRIMARY, LN_PARENT), the last table row per lane
_lanes_sg_wave_rows() {
  local items
  items="$(awk '/^## / { sec = $0; next } sec == "## Current" && /^- wave: / { print; exit }' "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.md" 2>/dev/null \
    | sed -n 's/^- wave: [^|]*| *items: *//p' | tr ',' '\n' | sed 's/^ *//; s/ *$//; /^$/d')"
  SG_ITEMS="$items" awk -F'\t' -v me="$1" '
    BEGIN { n = split(ENVIRON["SG_ITEMS"], a, "\n"); for (i = 1; i <= n; i++) if (a[i] != "") W[a[i]] = 1 }
    $1 ~ /^L[0-9][0-9]?$/ && $1 != me { if (!($1 in R)) O[++k] = $1; R[$1] = $0 }
    END { for (i = 1; i <= k; i++) { split(R[O[i]], c, "\t")
            if (c[8] != "removed" && c[8] != "abandoned" && (n == 0 || (c[3] in W))) print c[1] "\t" c[2] "\t" c[3] "\t" c[4] } }' "$LN_TABLE" 2>/dev/null
}
# _lanes_sg_req_held <runfile> — 0 when the current segment (after the last `picked` / revise release) holds the
# driver's RUN drift park line, `scope_hold — requirement drift …` or `… unreadable …`
_lanes_sg_req_held() {
  awk '/^## / { sec = $0; next } sec == "## Progress" && /^- / { x = substr($0, 3); if (x ~ /^[0-9][0-9][0-9][0-9]-/) sub(/^[^ ]+ /, "", x)
      if (index(x, "picked ") == 1 || index(x, "scope re-gate released (revise") == 1) h = 0
      else if (index(x, "scope_hold — requirement ") == 1) h = 1 } END { exit !h }' "$1" 2>/dev/null
}
# _lanes_sg_check — after _lane_ctx: the comparison lane-scope-check prints. Sets SG_KIND (clear | overlap |
# unreadable), SG_OUT (the printed lines), SG_FILES / SG_LANES (the shared files / the other lanes, comma-joined),
# SG_UNREAD (the unreadable parts, `; `-joined), SG_WIDEN (the pending widening, comma-joined), SG_BRIEF (this pass's
# save, else — on a checkpoint re-pick's RUN drift park — the resumed brief), and the requirement read kept apart from
# the file-set kind: SG_REQ (same | accepted | drift | unreadable, empty with no brief and no RUN drift park, and with
# `_lanes_sg_check noreq` — the file-set check alone, network-free, for a hold whose kind is read from its text) with its
# printed SG_REQ_LINE (drift / unreadable only) — drift.sh's RD_* hold the pair and the item.
_lanes_sg_check() {
  local tmp tab item sl sp si sr sb src f un="" ov rows rf="$LN_DIR/.supervisor/automate/$LN_RUN.md"
  tab="$(printf '\t')"; SG_KIND=""; SG_OUT=""; SG_FILES=""; SG_LANES=""; SG_UNREAD=""; SG_WIDEN=""; SG_REQ=""; SG_REQ_LINE=""
  tmp="$(mktemp -d 2>/dev/null)" || { SG_KIND=unreadable; SG_UNREAD="no temp dir"; SG_OUT="unreadable — no temp dir"; return 0; }
  item="$(_lt_get "$LN_TABLE" "$LN_LANE" 3 2>/dev/null)"
  SG_BRIEF="$(_lanes_sg_brief "$LN_DIR" "$rf")"
  [ -n "$SG_BRIEF" ] || SG_BRIEF="$(_lanes_sg_brief "$LN_DIR" "$rf" resumed)"
  if [ -z "$item" ] || [ "$item" = - ]; then un="$LN_LANE has no lane-table row in $LN_PARENT.lanes"
  elif [ -z "$SG_BRIEF" ]; then un="$LN_LANE has no saved brief this pass (no launch-pad saved line in its run file)"
  elif [ ! -f "$SG_BRIEF" ] || [ ! -r "$SG_BRIEF" ]; then un="$LN_LANE brief ${SG_BRIEF#"$LN_DIR"/}"
  elif ! _lanes_sg_set "$LN_DIR" "$item" "$SG_BRIEF" "$tmp/me"; then un="$LN_LANE Touches (plan-waves --touches failed)"
  fi
  : > "$tmp/sh"; : > "$tmp/un"
  [ -z "$un" ] || printf '%s\n' "$un" >> "$tmp/un"
  if [ -z "$un" ]; then
    rows="$(_lanes_sg_wave_rows "$LN_LANE")"
    while IFS="$tab" read -r sl sp si sr; do
      [ -n "$sl" ] || continue
      sb="$(_lanes_sg_brief "$sp" "$sp/.supervisor/automate/$sr.md")"
      if [ -n "$sb" ] && { [ ! -f "$sb" ] || [ ! -r "$sb" ]; }; then printf '%s brief %s\n' "$sl" "${sb#"$sp"/}" >> "$tmp/un"; continue; fi
      if [ -n "$sb" ]; then src="saved brief"; else src="reserved Touches"; fi
      if [ ! -d "$sp" ] || ! _lanes_sg_set "$sp" "$si" "$sb" "$tmp/o"; then printf '%s Touches (plan-waves --touches failed)\n' "$sl" >> "$tmp/un"; continue; fi
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        if _lanes_is_declared "$f" "$tmp/o"; then printf '%s\t%s (%s)\n' "$f" "$sl" "$src" >> "$tmp/sh"; fi
      done < "$tmp/me"
      while IFS= read -r f; do
        [ -n "$f" ] || continue
        if _lanes_is_declared "$f" "$tmp/me"; then printf '%s\t%s (%s)\n' "$f" "$sl" "$src" >> "$tmp/sh"; fi
      done < "$tmp/o"
    done <<<"$rows"
  fi
  ov="$(env LC_ALL=C sort -u "$tmp/sh" | awk -F'\t' '{ if (!($1 in L)) { P[++n] = $1; L[$1] = $2 } else L[$1] = L[$1] ", " $2 }
    END { for (i = 1; i <= n; i++) print "overlap — " P[i] " shared with " L[P[i]] }')"
  SG_FILES="$(cut -f1 "$tmp/sh" | env LC_ALL=C sort -u | paste -sd ',' - | sed 's/,/, /g')"
  SG_LANES="$(cut -f2 "$tmp/sh" | sed 's/ (.*//' | env LC_ALL=C sort -u | paste -sd ',' - | sed 's/,/, /g')"
  if [ -n "$SG_BRIEF" ] && [ -r "$SG_BRIEF" ]; then SG_WIDEN="$(_lanes_sg_widening "$SG_BRIEF" | paste -sd ',' - | sed 's/,/, /g')"; fi
  if [ -s "$tmp/un" ]; then SG_KIND=unreadable; SG_UNREAD="$(paste -sd ';' "$tmp/un" | sed 's/;/; /g')"
  elif [ -n "$ov" ]; then SG_KIND=overlap
  else SG_KIND=clear; fi
  # the requirement read (drift.sh): for a lane building on a brief (this pass's save, or the one a checkpoint re-pick
  # resumes) and for any lane the driver's RUN check parked on drift — with neither the set reads unreadable
  if [ "${1:-}" != noreq ] && { [ -n "$SG_BRIEF" ] || _lanes_sg_req_held "$rf"; }; then
    _lanes_rd_check; SG_REQ="$RD_KIND"
    case "$RD_KIND" in
      drift) SG_REQ_LINE="drift — $RD_ITEM changed since the brief was saved ($RD_OLD..$RD_NEW)" ;;
      unreadable) SG_REQ_LINE="unreadable — $RD_WHY" ;;
    esac
  fi
  SG_OUT="$(sed 's/^/unreadable — /' "$tmp/un"; [ -z "$ov" ] || printf '%s\n' "$ov"; [ -z "$SG_REQ_LINE" ] || printf '%s\n' "$SG_REQ_LINE"
    [ "$SG_KIND" != clear ] || [ -n "$SG_REQ_LINE" ] || echo clear)"
  if [ -n "$SG_WIDEN" ]; then
    SG_OUT="$(printf '%s\n' "$SG_OUT"; printf '%s\n' "$SG_WIDEN" | tr ',' '\n' | sed 's/^ *//; /^$/d; s/^/widening — /')"
  fi
  rm -rf "$tmp"
  return 0
}

lanes_scope_check() {
  local target="${1:-}" dir
  [ "$#" -eq 1 ] || die "lane-scope-check: usage: lane-scope-check <lane_dir|L<n>>"
  dir="$(_lanes_resolve "$target")"
  _lane_ctx "$dir" || die "lane-scope-check: not a lane: $target"
  # a serialized lane is not re-gated: its first line says it waits and what the next step is (the lines below are the
  # same read-only check, for the record — none of them is an owner question while the wait stands)
  local wl ww wst wp
  if wl="$(_lanes_sg_wait_of "$LN_TABLE" "$LN_LANE")"; then
    IFS="$(printf '\t')" read -r ww wst wp <<<"$wl"
    printf 'waiting — %s\n' "$(_lanes_sg_wait_text "$LN_LANE" "$ww" "$wst" "$wp")"
  fi
  _lanes_sg_check
  printf '%s\n' "$SG_OUT"
}

# _lanes_sg_release <lane runfile> <release tail> — `## Status: running` + `pause_reason: null` in ONE validated
# runfile-write of a staged copy, then the lane line `scope re-gate released <tail>`; 1 with SG_WHY on a failure
_lanes_sg_release() {
  local stg out=""
  stg="$(mktemp "${TMPDIR:-/tmp}/lane-scope.XXXXXX" 2>/dev/null)" || { SG_WHY="no temp file"; return 1; }
  if ! awk '!d && /^## Status:/ { print "## Status: running"; d = 1; next } { print }' "$1" > "$stg" 2>/dev/null \
     || ! out="$(bash "$HELPERS" current-set "$stg" --pause-reason null 2>&1 </dev/null)" \
     || ! out="$(bash "$HELPERS" runfile-write "$1" < "$stg" 2>&1)"; then
    rm -f "$stg"; SG_WHY="the release write failed: $(printf '%s\n' "${out:-awk}" | head -1)"; return 1
  fi
  rm -f "$stg"
  bash "$HELPERS" progress-append "$1" "$(now_utc) scope re-gate released $2" >/dev/null 2>&1 </dev/null \
    || { SG_WHY="the release line could not be appended"; return 1; }
}
# _lanes_sg_launch <owner command> — the existing decision-free relaunch (LOOMWRIGHT_LANES_SCOPE_LAUNCH: test seam),
# summarized by its OUTCOME line: the first `lane-launch: ` line (launched, refused, BLOCKED, HELD), never a launch
# note (a `launch: …` line, such as a missing connector) that lane-launch prints before it. Output with no
# `lane-launch: ` line falls back to its first non-empty line. One awk read to EOF: no early-exit pipe under pipefail.
# `lane-answer <lane> scope_hold --without-gate-optout` (LN_WITHOUT_OPTOUT=1) carries that flag to the relaunch.
_lanes_sg_launch() {
  local out wo=""
  [ "${LN_WITHOUT_OPTOUT:-0}" = 1 ] && wo=--without-gate-optout
  if [ -n "${LOOMWRIGHT_LANES_SCOPE_LAUNCH:-}" ]; then
    # shellcheck disable=SC2086
    out="$($LOOMWRIGHT_LANES_SCOPE_LAUNCH "$LN_DIR" --continue --owner-command "$1" $wo 2>&1 </dev/null)"
  else out="$(bash "$SELF" lane-launch "$LN_DIR" --continue --owner-command "$1" $wo 2>&1 </dev/null)"; fi
  printf '%s\n' "$out" | awk 'o == "" && index($0, "lane-launch: ") == 1 { o = $0 } n == "" && $0 != "" { n = $0 }
    END { print (o != "" ? o : n) }'
}
_lanes_sg_parent() { bash "$HELPERS" progress-append "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.md" "$(now_utc) scope re-gate: $1" >/dev/null 2>&1 </dev/null; }
# _sg_gate <code> — inside lanes_scope_decide: 0 when the owner's answer named <code> (one of its --gate values)
_sg_gate() { case " $gates " in *" $1 "*) return 0 ;; esac; return 1; }
# _lanes_sg_refresh — revise on a requirement drift: the lane's requirement copy refreshed from where drift.sh reads
# it (branch mode: meta-sync pull of the lane, lane-create's own call, which also moves meta-sync's base for the item;
# mode off: the primary's file copied in). Sets SG_REFRESHED; 1 with SG_WHY (nothing is released then).
_lanes_sg_refresh() {
  local mb out
  SG_REFRESHED=""
  _lanes_rd_item || { SG_WHY="the requirement refresh failed: $RD_WHY"; return 1; }
  mb="$(_lanes_meta_branch "$LN_DIR")" || { SG_WHY="the requirement refresh failed: the metadata mode is unknown"; return 1; }
  if [ -n "$mb" ]; then
    out="$(bash "$META_SYNC" pull --branch "$mb" --root "$LN_DIR" 2>&1 </dev/null)" \
      || { SG_WHY="the requirement refresh failed: meta-sync pull --branch $mb: $(printf '%s\n' "$out" | sed '/^$/d' | head -1)"; return 1; }
    SG_REFRESHED="$RD_ITEM from origin/$mb"
  else
    { mkdir -p "$(dirname "$LN_DIR/$RD_ITEM")" && cp "$LN_PRIMARY/$RD_ITEM" "$LN_DIR/$RD_ITEM"; } 2>/dev/null \
      || { SG_WHY="the requirement refresh failed: $RD_ITEM could not be copied from the primary checkout"; return 1; }
    SG_REFRESHED="$RD_ITEM from the primary checkout"
  fi
}

lanes_scope_decide() {
  local target="" dec="" after="" gate="" gates="" own="" dir rf pause pid st line="" tail="" keep tab r ap ai ar ast pr num j sha hr fh br m g wg
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --after|--gate|--owner-command) [ "$#" -ge 2 ] || die "lane-scope-decide: $1 needs a value"
        case "$1" in --after) after="$2" ;; --owner-command) own="$2" ;;
          *) case "$2" in ''|AUT-OVERLAP|LP-SCOPE|AUT-DRIFT) gates="$gates $2" ;;   # --gate: one catalog code each (no glob)
               *) die "lane-scope-decide: --gate must be AUT-OVERLAP, LP-SCOPE or AUT-DRIFT" ;; esac ;;
        esac; shift 2 ;;
      -*) die "lane-scope-decide: unknown option $1" ;;
      *) if [ -z "$target" ]; then target="$1"; elif [ -z "$dec" ]; then dec="$1"; else die "lane-scope-decide: unexpected argument $1"; fi; shift ;;
    esac
  done
  case "$dec" in continue|serialize|defer|drop|revise) ;; *) die "lane-scope-decide: usage: lane-scope-decide <lane_dir|L<n>> <continue|serialize|defer|drop|revise> [--after L<m>] [--gate AUT-OVERLAP|LP-SCOPE|AUT-DRIFT]… [--owner-command '<cmd>']" ;; esac
  # --gate is repeatable; `gate` is the answered codes' display form, deduplicated (one code reads as before)
  for g in $gates; do case ", $gate, " in *", $g, "*) ;; *) gate="${gate:+$gate, }$g" ;; esac; done
  dir="$(_lanes_resolve "$target")"
  _lane_ctx "$dir" || die "lane-scope-decide: not a lane: $target"
  _sgr() { echo "lane-scope-decide: refused — $LN_LANE — $1"; return 1; }
  rf="$LN_DIR/.supervisor/automate/$LN_RUN.md"; tab="$(printf '\t')"
  pause="$(_lanes_runfile_fields "$rf" | cut -f2)"
  case "$pause" in
    scope_hold) ;;
    no_pr_stop) case "$dec" in defer|drop) gate=no_pr_stop ;; *) _sgr "parked no_pr_stop — only defer or drop apply: there is no brief to continue from; nothing written"; return 1 ;; esac ;;
    *) _sgr "not held (pause_reason ${pause:--}) — nothing written"; return 1 ;;
  esac
  pid="$(_lt_get "$LN_TABLE" "$LN_LANE" 5)"; st="$(_lt_get "$LN_TABLE" "$LN_LANE" 6)"
  if lanes_proc_alive "$pid" "$st" "$LN_DIR"; then _sgr "a lane process runs (pid $pid) — nothing written"; return 1; fi
  [ "$dec" != drop ] || _sg_gate LP-SCOPE || [ "$gate" = no_pr_stop ] || { _sgr "drop answers only LP-SCOPE — pass --gate LP-SCOPE; nothing written"; return 1; }
  case "$dec" in serialize|defer|drop|revise)
    [ -n "$gate" ] || { _sgr "$dec is the owner's answer — name the question with --gate AUT-OVERLAP|LP-SCOPE|AUT-DRIFT; nothing written"; return 1; } ;; esac
  case "$dec" in continue|serialize|revise)
    [ -n "$own" ] || { echo "lane-scope-decide: BLOCKED — $LN_LANE — no owner-invoked command — need the owner"; return 3; } ;; esac
  SG_REQ=""; SG_REQ_LINE=""; SG_REFRESHED=""
  [ "$pause" = no_pr_stop ] || _lanes_sg_check
  case "$dec" in
    continue)
      # an unreadable requirement is never continued past, whatever the gates (fail CLOSED): re-check, or Defer
      if [ "$SG_REQ" = unreadable ]; then
        _sgr "the requirement re-check reads $SG_REQ_LINE — continue is refused on an unreadable requirement, whatever the gate: re-run lane-scope-check once it reads, or Defer; nothing written"; return 1
      fi
      if [ "$SG_REQ" = drift ] && ! _sg_gate AUT-DRIFT; then
        _sgr "the requirement re-check reads $SG_REQ_LINE — continue needs the owner's AUT-DRIFT answer (--gate AUT-DRIFT); nothing written"; return 1
      fi
      if [ "$SG_KIND" != clear ] && ! _sg_gate AUT-OVERLAP; then
        _sgr "the re-check reads $SG_KIND ($(printf '%s\n' "$SG_OUT" | head -1)) — continue needs the owner's AUT-OVERLAP answer (--gate AUT-OVERLAP); nothing written"; return 1
      fi
      if [ -n "$SG_WIDEN" ] && ! _sg_gate AUT-OVERLAP && ! _sg_gate LP-SCOPE; then
        _sgr "the brief's widening is pending ($SG_WIDEN) — continue needs the owner's LP-SCOPE answer (--gate LP-SCOPE); nothing written"; return 1
      fi
      case "$SG_KIND" in
        clear) line="$LN_LANE clear" ;;
        overlap) line="$LN_LANE continue in parallel — shares $SG_FILES with $SG_LANES" ;;
        *) line="$LN_LANE continue in parallel — unreadable: $SG_UNREAD${SG_FILES:+; shares $SG_FILES with $SG_LANES}" ;;
      esac
      tail="(continue)"
      if [ "$SG_REQ" = drift ]; then   # the owner's Continue anyway: the exact pair drift.sh reads back as `accepted`
        tail="(continue — superseded requirement $RD_OLD..$RD_NEW)"
        line="$LN_LANE continue on a superseded requirement $RD_ITEM ($RD_OLD..$RD_NEW); file set: ${line#"$LN_LANE "}"
      fi ;;
    revise)
      keep="$SG_FILES"; [ -n "$keep" ] || keep="$SG_WIDEN"
      if _sg_gate AUT-DRIFT || [ "$SG_REQ" = drift ]; then   # the new Launch Pad phase reads the current requirement
        _lanes_sg_refresh || { _sgr "$SG_WHY — nothing released"; return 1; }
      fi
      tail="(revise)${keep:+ — keep off: $keep}"
      line="$LN_LANE revise — re-runs its Launch Pad phase ($gate)${SG_REFRESHED:+ on the current requirement, $SG_REFRESHED}" ;;
    serialize)
      case "$after" in L[0-9]|L[0-9][0-9]) ;; *) _sgr "serialize needs --after L<m> (the lane it waits for); nothing written"; return 1 ;; esac
      r="$(_lanes_sg_wave_rows "$LN_LANE" | awk -F'\t' -v a="$after" '$1 == a')"
      [ -n "$r" ] || { _sgr "$after is no other live lane of this wave; nothing written"; return 1; }
      IFS="$tab" read -r _ ap ai ar <<<"$r"
      if _lanes_sg_wait_cycle "$LN_LANE" "$after"; then
        _sgr "serializing after $after would deadlock: $after already waits for $LN_LANE — nothing written; choose Continue in parallel, Defer to next wave or Revise"; return 1
      fi
      ast="$(_lanes_state_of "$after")"
      case "$ast" in escalated|failed|died|lost_to_reset|gone|drain_died|no_pr_stop|abandoned|removed|missing)
        _sgr "$after ended $ast, so it will never read ready_for_release — nothing written; ask AUT-OVERLAP again"; return 1 ;;
      esac
      if ! awk -v a="$after" '/^- / { x = substr($0, 3); if (x ~ /^[0-9][0-9][0-9][0-9]-/) sub(/^[^ ]+ /, "", x)
            if (index(x, "scope_hold — ") == 1) w = 0; else if (x == "scope re-gate: scope_wait " a " (serialize)") w = 1 } END { exit !w }' "$rf" 2>/dev/null; then
        bash "$HELPERS" progress-append "$rf" "$(now_utc) scope re-gate: scope_wait $after (serialize)" >/dev/null 2>&1 </dev/null \
          || { _sgr "the scope_wait line could not be appended"; return 1; }
        _lanes_sg_parent "$LN_LANE serialize — scope_wait: $after${SG_FILES:+ (shares $SG_FILES)}" \
          || echo "lane-scope-decide: WARNING — the parent ## Progress line could not be appended" >&2
      fi
      case "$ast" in ready_for_release|awaiting_merge|merged|awaiting_go|done) ;;   # awaiting_go / done: closed out after its merge
        *) echo "lane-scope-decide: held — $LN_LANE waits for $after ($ast); re-run this command once lane-wait reports $after ready_for_release"; return 0 ;;
      esac
      pr="$(_lanes_dash "$(_lanes_runfile_fields "$ap/.supervisor/automate/$ar.md" | cut -f3)")"; num="${pr##*/}"
      case "$num" in ''|*[!0-9]*) _sgr "$after records no PR in its run file — nothing merged, still held"; return 1 ;; esac
      j="$("$LANES_GH" pr view "$pr" --json headRefOid,headRefName 2>/dev/null </dev/null)"
      sha="$(jq -r '.headRefOid // empty' <<<"$j" 2>/dev/null)"; hr="$(jq -r '.headRefName // empty' <<<"$j" 2>/dev/null)"
      if [ "${#sha}" != 40 ] || [ -n "$(printf '%s' "$sha" | tr -d '0-9a-f')" ] || [ -z "$hr" ]; then
        _sgr "$after's PR #$num head unreadable — nothing merged, still held"; return 1
      fi
      [ -z "$(git -C "$LN_DIR" status --porcelain 2>/dev/null)" ] || { _sgr "dirty working tree — nothing merged, still held"; return 1; }
      br="$(git -C "$LN_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null)"
      if ! git -C "$LN_DIR" merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
        git -C "$LN_DIR" fetch -q origin "$hr" </dev/null 2>/dev/null || { _sgr "git fetch origin $hr failed — nothing merged, still held"; return 1; }
        fh="$(git -C "$LN_DIR" rev-parse -q --verify FETCH_HEAD 2>/dev/null)"
        [ "$fh" = "$sha" ] || { _sgr "origin $hr is at ${fh:-nothing}, not PR #$num's exact head $sha — nothing merged, still held"; return 1; }
        # automate-lanes.sh executes no merge (the AG6 static guard: no lane subcommand merges): the merge of the exact
        # head is PRINTED, run by hand in the held lane (a conflict is the owner's, never force-resolved), then this
        # same command re-run sees the head in HEAD and releases
        # The line names the lane with `git -C`, never a `cd <lane> &&` chain: a host gate that refuses chains admits the
        # one exact `git -C <lane> merge --no-ff <sha> -m "<msg>"` (Studio, run automate-2026-12-09-005520, events 112263
        # and 112543: a coordinator chained `cd` onto the printed bare merge, twice, and was refused both times)
        m="$(printf 'Merge lane %s (%s) PR #%s — serialized before %s (scope re-gate)' "$after" "$ai" "$num" "$LN_LANE" | sed 's/[\\"$`]/\\&/g')"
        local gd="$LN_DIR"; case "$gd" in *[!A-Za-z0-9._/-]*) gd="'$(printf '%s' "$gd" | sed "s/'/'\\\\''/g")'" ;; esac
        echo "lane-scope-decide: integrate — $LN_LANE stays held; $after's PR #$num head is fetched: run the next line as it is (one command, no cd, no pipe; a conflict stops: the owner resolves it, never forced), then re-run this command"
        echo "git -C $gd merge --no-ff $sha -m \"$m\""
        return 0
      fi
      tail="(serialized after $after — merged PR #$num head ${sha:0:12})"
      line="$LN_LANE serialized after $after — merged $after's PR #$num exact head ${sha:0:12} into $br" ;;
    defer|drop)
      m="$(_lanes_pending_question "$LN_INBOX")" && { _sgr "awaiting_input — unanswered question $m; nothing written"; return 1; }
      m="$(_lanes_live_watchers "$LN_DIR")"; [ -z "$m" ] || { _sgr "live merge watcher (pid ${m%%"$tab"*}); nothing written"; return 1; }
      [ -z "$(git -C "$LN_DIR" status --porcelain 2>/dev/null)" ] || { _lanes_remove_event "dirty working tree"; _sgr "dirty working tree — nothing written"; return 1; }
      for br in $(git -C "$LN_DIR" for-each-ref --format='%(refname:short)' refs/heads 2>/dev/null); do
        m="$(git -C "$LN_DIR" rev-list --count "$br" --not --remotes=origin 2>/dev/null)" || m=""
        case "$m" in 0) ;; *) _lanes_remove_event "branch $br: ${m:-an unreadable count of} commit(s) not on origin"; _sgr "branch $br: ${m:-an unreadable count of} commit(s) not on origin — nothing written"; return 1 ;; esac
      done
      _lanes_sg_defer "$dec"; return $? ;;
  esac
  # a widening is accepted only by an answer that listed it: LP-SCOPE or AUT-OVERLAP (never AUT-DRIFT alone)
  wg=""; if _sg_gate LP-SCOPE; then wg=LP-SCOPE; elif _sg_gate AUT-OVERLAP; then wg=AUT-OVERLAP; fi
  if [ -n "$SG_WIDEN" ] && [ -n "$wg" ] && [ "$dec" != revise ] && [ -n "$SG_BRIEF" ]; then
    if awk -v g="$wg" -v d="$(date -u +%Y-%m-%d)" '/^## / { s = ($0 == "## Scope widening") }
        s && /^- decision: pending-coordinator[[:space:]]*$/ { print "- accepted: " g " " d; next } { print }' "$SG_BRIEF" > "$SG_BRIEF.tmp.$$" 2>/dev/null; then
      mv "$SG_BRIEF.tmp.$$" "$SG_BRIEF"; line="$line; widening accepted ($wg): $SG_WIDEN"
    else rm -f "$SG_BRIEF.tmp.$$"; _sgr "the brief's widening line could not be rewritten — nothing released"; return 1; fi
  fi
  _lanes_sg_release "$rf" "$tail" || { _sgr "$SG_WHY"; return 1; }
  _lanes_sg_parent "$line" || echo "lane-scope-decide: WARNING — the parent ## Progress line could not be appended" >&2
  echo "lane-scope-decide: released $LN_LANE $tail"
  echo "lane-scope-decide: relaunch — $(_lanes_sg_launch "$own")"
}

# _lanes_sg_defer <defer|drop> — lane-scope-decide defer / drop, in its scope (after the refusals): the lane leaves
# this wave unclaimed; `drop` also checks its Queue row off, so no later wave plans it again
_lanes_sg_defer() {
  local how="$1" prf="$LN_PRIMARY/.supervisor/automate/$LN_PARENT.md" wl k="" items rest item sv out by="the scope re-gate ($gate)"
  [ "$gate" = no_pr_stop ] && by="the owner after its no-PR stop"
  item="$(_lt_get "$LN_TABLE" "$LN_LANE" 3)"
  bash "$HELPERS" progress-append "$rf" "$(now_utc) scope re-gate: $([ "$how" = drop ] && echo dropped || echo 'deferred to the next wave') ($gate)" >/dev/null 2>&1 </dev/null \
    || { _sgr "the lane line could not be appended — nothing removed"; return 1; }
  sv="$(_lanes_salvage "$LN_DIR" "$LN_ROOT/salvage" "$LN_LANE-deferred")" || { _lanes_remove_event "salvage failed"; _sgr "salvage failed — nothing removed"; return 1; }
  wl="$(awk '/^## / { sec = $0; next } sec == "## Current" && /^- wave: / { print; exit }' "$prf" 2>/dev/null)"
  if [ -n "$wl" ]; then
    k="$(printf '%s' "$wl" | sed -n 's/^- wave: *\([0-9][0-9]*\).*/\1/p')"
    items="$(printf '%s' "$wl" | sed -n 's/^- wave: [^|]*| *items: *//p')"
    rest="$(printf '%s\n' "$items" | tr ',' '\n' | sed 's/^ *//; s/ *$//; /^$/d' | grep -vxF -- "$item" | paste -sd ',' -)"
    if [ -n "$rest" ]; then out="$(bash "$HELPERS" current-wave "$prf" --wave "$k" --items "$rest" 2>&1 </dev/null)"
    else out="$(bash "$HELPERS" current-wave "$prf" --wave null 2>&1 </dev/null)"; fi \
      || { _sgr "current-wave failed ($(printf '%s\n' "$out" | head -1)) — the lane is kept (salvage $sv)"; return 1; }
  fi
  rm -rf "$LN_DIR" || { _sgr "could not remove $LN_DIR"; return 1; }
  _lt_set "$LN_TABLE" "$LN_LANE" 8 abandoned || echo "lane-scope-decide: WARNING — the lane table state could not be set" >&2
  bash "$HELPERS" progress-append "$prf" "lane abandoned: $LN_LANE ($LN_RUN) — deferred to the next wave by $by; salvage kept at <primary>-lanes/$LN_PARENT/salvage/${sv##*/}" >/dev/null 2>&1 </dev/null \
    || echo "lane-scope-decide: WARNING — the parent abandon line could not be appended" >&2
  _lanes_event lane-remove pass removed
  if [ "$how" = drop ]; then
    _lanes_sg_parent "$LN_LANE drop — $item checked off, stopped by $by" \
      || echo "lane-scope-decide: WARNING — the parent ## Progress line could not be appended" >&2
    out="$(bash "$HELPERS" queue-checkoff "$prf" "$item" "stopped by $by" skipped 2>&1 </dev/null)" \
      || { _sgr "the lane is removed but $item could not be checked off ($(printf '%s\n' "$out" | head -1)) — check it off by hand"; return 1; }
    echo "lane-scope-decide: dropped $LN_LANE — $item is checked off # skipped; the lane is removed (salvage $sv)"
    echo "remaining: $(bash "$HELPERS" remaining "$prf" 2>/dev/null </dev/null)"
    return 0
  fi
  _lanes_sg_parent "$LN_LANE defer to next wave — $item left unchecked for the next plan-waves${SG_FILES:+ (shared $SG_FILES with $SG_LANES)}" \
    || echo "lane-scope-decide: WARNING — the parent ## Progress line could not be appended" >&2
  echo "lane-scope-decide: deferred $LN_LANE — $item leaves wave ${k:-?} unchecked; the lane is removed (salvage $sv)"
}

# _lanes_sg_wait_cycle <me> <after> — 0 when <after> already waits, directly or through other held lanes, for <me>
_lanes_sg_wait_cycle() {
  local held cur="$2" w i=0
  held="$(_lanes_scope_held "$LN_TABLE")"
  while [ "$i" -lt 100 ]; do
    w="$(printf '%s\n' "$held" | awk -F'\t' -v l="$cur" '$1 == l { print $5 }')"
    case "$w" in ''|-) return 1 ;; "$1") return 0 ;; esac
    cur="$w"; i=$((i + 1))
  done
  return 0   # a wait chain this long is a cycle among other lanes: fail CLOSED
}
# _lanes_sg_wait_broken <table> <lane> — 0 when the awaited <lane> can never reach ready_for_release: removed,
# abandoned or gone in the table, its clone or run gone, a died marker, or its run parked on a terminal reason
_lanes_sg_wait_broken() {
  local tab path run ts f
  tab="$(printf '\t')"
  IFS="$tab" read -r path run ts <<<"$(awk -F'\t' -v l="$2" '$1 == l { r = $2 "\t" $4 "\t" $8 } END { print r }' "$1" 2>/dev/null)"
  [ -n "$path" ] || return 0
  case "$ts" in removed|abandoned|gone) return 0 ;; esac
  { [ -d "$path" ] && [ ! -e "$path.died" ]; } || return 0
  f="$path/.supervisor/automate/$run.md"
  [ -f "$f" ] || return 1
  grep -qE '^- pause_reason: *(escalated|failed|drain_died|gone|no_pr_stop)[[:space:]]*$' "$f"
}
# _lanes_scope_held <table> — READ-ONLY, fail SAFE, network-free: one `lane<TAB>path<TAB>held_at<TAB>decided (0|1)<TAB>
# scope_wait lane|-<TAB>kind` row per lane-table lane whose run file parks `pause_reason: scope_hold`. `decided` = a
# `scope re-gate` line follows the lane's last `scope_hold —` line, except a serialize whose awaited lane has ended, which
# reads undecided again (nothing would ever release it). `kind` is read from that last `scope_hold —` line's TEXT, never
# from a fetch: `drift` (`scope_hold — requirement drift …`, the driver's RUN park), `unreadable` (`scope_hold —
# requirement unreadable …`), else `plain` (the save-time hold). Read by `lane-status --inbox` (_lanes_scope_inbox_rows)
# and the coordinator's Stop hook guard-lane-wait-armed.sh (an undecided hold blocks the turn end).
_lanes_scope_held() {
  local tab lane path item run row rl ra rd rw rk table="$1"
  tab="$(printf '\t')"
  awk -F'\t' '$1 ~ /^L[0-9][0-9]?$/ { if (!($1 in R)) O[++n] = $1; R[$1] = $0 } END { for (i = 1; i <= n; i++) print R[O[i]] }' "$1" 2>/dev/null \
    | while IFS="$tab" read -r lane path item run _; do
        [ -f "$path/.supervisor/automate/$run.md" ] || continue
        row="$(awk -v l="$lane" -v p="$path" '/^## / { sec = $0; next }
          sec == "## Current" && /^- pause_reason: *scope_hold[[:space:]]*$/ { h = 1 }
          sec == "## Progress" && /^- / { x = substr($0, 3); t = ""
            if (x ~ /^[0-9][0-9][0-9][0-9]-/) { t = x; sub(/ .*/, "", t); sub(/^[^ ]+ /, "", x) }
            if (index(x, "scope_hold — ") == 1) { at = t; d = 0; w = "-"
              k = (index(x, "scope_hold — requirement drift ") == 1 ? "drift" : (index(x, "scope_hold — requirement unreadable") == 1 ? "unreadable" : "plain")) }
            else if (index(x, "scope re-gate") == 1) { d = 1; if (index(x, "scope re-gate: scope_wait ") == 1) { w = substr(x, 27); sub(/ .*/, "", w) } } }
          END { if (h) printf "%s\t%s\t%s\t%d\t%s\t%s\n", l, p, (at == "" ? "unknown" : at), d, (w == "" ? "-" : w), (k == "" ? "plain" : k) }' "$path/.supervisor/automate/$run.md" 2>/dev/null)"
        [ -n "$row" ] || continue
        IFS="$tab" read -r rl _ ra rd rw rk <<<"$row"
        if [ "$rd" = 1 ] && [ "$rw" != - ] && _lanes_sg_wait_broken "$table" "$rw"; then row="$rl$tab$path$tab$ra${tab}0$tab-$tab$rk"; fi
        printf '%s\n' "$row"
      done
}
# _lanes_sg_wait_of <table> <lane> — READ-ONLY, network-free: when <lane> is held and its last decision is `serialize
# --after L<m>` (_lanes_scope_held: decided, a scope_wait lane), ONE `<L<m>><TAB><ready|waiting><TAB><L<m>'s park>` line,
# exit 0; else exit 1. `ready` = L<m>'s run file parks ready_for_release, awaiting_merge or awaiting_go, or reads status
# done with no park (closed out after its merge) — the states in which re-running the same serialize integrates its head
# (lane-scope-decide's own rule, which also takes merged from gh). Read from L<m>'s run file, never from gh, so the inbox
# and lane-status stay network-free for it.
_lanes_sg_wait_of() {
  local tab row w path run p st
  tab="$(printf '\t')"
  row="$(_lanes_scope_held "$1" 2>/dev/null | awk -F'\t' -v l="$2" '$1 == l && $4 == 1 && $5 != "-"')"
  [ -n "$row" ] || return 1
  IFS="$tab" read -r _ _ _ _ w _ <<<"$row"
  IFS="$tab" read -r path run <<<"$(awk -F'\t' -v l="$w" '$1 == l { r = $2 "\t" $4 } END { print r }' "$1" 2>/dev/null)"
  IFS="$tab" read -r st p _ <<<"$(_lanes_runfile_fields "$path/.supervisor/automate/$run.md")"
  case "$p" in -|null|'') [ "$st" = done ] && p=done ;; esac
  case "$p" in ready_for_release|awaiting_merge|awaiting_go|done) printf '%s\tready\t%s\n' "$w" "$p" ;; *) printf '%s\twaiting\t%s\n' "$w" "${p:--}" ;; esac
}
# _lanes_sg_wait_text <lane> <after> <ready|waiting> <after's park> — the ONE sentence for a serialized lane, shared by
# the `--inbox` row, `lane-status`'s reason and lane-scope-check's `waiting —` line. It says plainly that there is no
# owner question (run automate-2026-12-09-005520, 2026-12-12: a coordinator re-gated a waiting L9 as if it were held
# undecided and asked the owner AUT-DRIFT, while the step was the serialize re-run).
_lanes_sg_wait_text() {
  if [ "$3" = ready ]; then
    printf '%s waits for %s (Serialize) and %s now reads %s: no owner question — the coordinator re-runs lane-scope-decide %s serialize --after %s --gate AUT-OVERLAP --owner-command <cmd> now' "$1" "$2" "$2" "$4" "$1" "$2"
  else
    printf '%s waits for %s (Serialize): no owner question — the coordinator re-runs lane-scope-decide %s serialize --after %s --gate AUT-OVERLAP --owner-command <cmd> once %s reads ready_for_release or closes out' "$1" "$2" "$1" "$2" "$2"
  fi
}

# _lanes_sg_question [<hold kind>] — after _lane_ctx + _lanes_sg_check: the OWNER question the held lane's check calls
# for, the ONE builder of both its `lane-status --inbox` row and `lane-answer <lane> scope_hold`'s validation (so a host
# shows and answers exactly one question). <hold kind> is _lanes_scope_held's column 6 (plain | drift | unreadable, read
# from the hold line's TEXT); the requirement read is SG_REQ when the check made it, else that kind. Sets SQ_Q (a
# question object in the inbox question shape: header, question, options [{label}]) and SQ_MAP (`<label><TAB><decision>
# <TAB><after|-><TAB><gate>[ <gate>…]` per option, the lane-scope-decide call that label means; its first gate is the
# question's header).
#   requirement drift | unreadable   header AUT-DRIFT: Revise ⇒ revise · Continue anyway ⇒ continue · Defer ⇒ defer
#                        (--gate AUT-DRIFT); an overlap / unreadable set or a pending widening shown beside it is named,
#                        and Continue anyway carries its gate too (AUT-OVERLAP, or LP-SCOPE for a widening alone) — ONE
#                        question; an unreadable requirement says lane-scope-decide refuses continue until it reads
#   clear, no widening   header scope_clear, no options, SQ_MAP empty — no owner decision (the coordinator continues it)
#   clear + widening     header LP-SCOPE: Extend Touches ⇒ continue · Revise plan ⇒ revise · Stop ⇒ drop (--gate LP-SCOPE)
#   overlap | unreadable header AUT-OVERLAP: Serialize ⇒ serialize --after <the one other lane> (offered only when exactly
#                        one other lane shares files) · Continue in parallel ⇒ continue · Defer to next wave ⇒ defer ·
#                        Revise ⇒ revise (--gate AUT-OVERLAP); a pending widening is named, and accepted by continue
# The labels are lane-policy.sh catalog's for those three gates (pinned by the tests that read them). What
# "Continue in parallel" costs at wave build is said in the question (_lanes_sg_parallel_note), never in a label.
#
# _lanes_sg_perpr — after _lane_ctx: 0 when the lane's parent run recorded `- wave_mode: off` (per-PR mode: each lane
# parks on its own PR, no wave PR), read from the parent run file as every lane-create reads it (_lanes_wave_off); no
# parent context, or a run with no such line, is wave mode (1). _lanes_sg_where prints how a question names the other
# lanes: `in this wave`, or `running beside it` in per-PR mode; _lanes_sg_defer_words what Defer to next wave does.
_lanes_sg_perpr() { [ -n "${LN_PRIMARY:-}" ] && [ -n "${LN_PARENT:-}" ] && _lanes_wave_off "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.md"; }
_lanes_sg_where() { if _lanes_sg_perpr; then printf 'running beside it'; else printf 'in this wave'; fi; }
_lanes_sg_others() { if _lanes_sg_perpr; then printf 'the other running lanes'; else printf 'the rest of its wave'; fi; }
_lanes_sg_defer_words() {
  if _lanes_sg_perpr; then printf 'defer it (it leaves the running lanes and is planned again when a lane frees)'
  else printf 'defer to the next wave'; fi
}
#
# _lanes_sg_parallel_note [<label>] — after _lanes_sg_check: the ONE sentence saying what a parallel run of the shared
# files means at wave build, led by the option that continues in parallel (default "Continue in parallel"; the
# AUT-DRIFT question passes "Continue anyway"), so every question that offers a parallel run says what it costs. Only when SG_KIND is overlap and EVERY shared file is a declared generated file
# (_lanes_gen_of over the primary's .agent/generated-files.tsv) does it say wave-build regenerates them; otherwise
# it names the hand-written ones and says a conflict there stops the wave build until the coordinator integrates it
# from its conflict pack (or asks the owner AUT-CONFLICT when it cannot; wave-build step 6) (an unreadable set is
# never called generated-only — what cannot be compared might be anything — though its known generated files are
# still named as regenerated). In PER-PR mode (the parent run's `- wave_mode: off`, _lanes_sg_perpr) there is no wave
# build: each lane opens its own PR, so the sentence says the second to merge is behind the base and a conflict in the
# shared files parks that lane escalated for the owner (the lane-base-check re-pass, lanes.md "Per-PR mode") — and a
# generated file is no exception, since nothing regenerates it on a base re-pass.
_lanes_sg_parallel_note() {
  local f gen="" hand="" lb="${1:-Continue in parallel}"
  if _lanes_sg_perpr; then
    if [ -n "$SG_FILES" ] && [ "$SG_KIND" = overlap ]; then
      printf '%s' "$lb means each lane opens its own PR changing $SG_FILES: once one merges, the other is behind the base, and a conflict there parks that lane escalated for you to resolve on its PR branch (per-PR mode: no wave build integrates them, and no shared file is regenerated)."
    else
      printf '%s' "$lb means each lane opens its own PR: once one merges, the other is behind the base, and a conflict in what cannot be compared parks that lane escalated for you to resolve on its PR branch (per-PR mode: no wave build integrates them)."
    fi
    return 0
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if _lanes_gen_of "$LN_PRIMARY" "$f" >/dev/null 2>&1; then gen="${gen:+$gen, }$f"; else hand="${hand:+$hand, }$f"; fi
  done <<SGEOF
$(printf '%s\n' "$SG_FILES" | awk -F', ' '{ for (i = 1; i <= NF; i++) print $i }')
SGEOF
  if [ "$SG_KIND" = overlap ] && [ -n "$gen" ] && [ -z "$hand" ]; then
    printf '%s' "$lb is safe for them: every shared file is generated ($gen), so wave-build regenerates it with its declared generator on the merged tree."
  elif [ -n "$hand" ]; then
    printf '%s' "$lb means a conflict in $hand (hand-written) stops the wave build until the coordinator integrates it (or asks you AUT-CONFLICT when it cannot)${gen:+ — only $gen is generated and regenerated at wave build}."
  else
    printf '%s' "$lb means a conflict in what cannot be compared stops the wave build until the coordinator integrates it (or asks you AUT-CONFLICT when it cannot)${gen:+ — the shared files it does know of ($gen) are generated and regenerated at wave build}."
  fi
}
_lanes_sg_question() {
  local item hdr q opts="" tab l rk="${SG_REQ:-}" cg
  tab="$(printf '\t')"; SQ_MAP=""; SQ_Q=""
  case "$rk" in drift|unreadable) ;; *) case "${1:-}" in drift|unreadable) rk="$1" ;; esac ;; esac
  item="$(_lt_get "$LN_TABLE" "$LN_LANE" 3 2>/dev/null)"; case "$item" in ''|-) item="no item" ;; esac
  if [ "$rk" = drift ] || [ "$rk" = unreadable ]; then
    hdr=AUT-DRIFT; cg="AUT-DRIFT"
    if [ "$rk" = drift ]; then
      q="$LN_LANE is held before its Supervisor phase: its requirement changed since the brief was saved ($item"
      [ "${SG_REQ:-}" != drift ] || q="$q, $RD_OLD..$RD_NEW"; q="$q)."
    else
      q="$LN_LANE is held before its Supervisor phase: its requirement could not be read ($item"
      [ -z "${SG_REQ_LINE:-}" ] || q="$q — ${SG_REQ_LINE#unreadable — }"; q="$q); continue is refused until it reads."
    fi
    case "$SG_KIND" in
      overlap) q="$q It also shares $SG_FILES with $SG_LANES $(_lanes_sg_where) (Continue anyway also continues in parallel). $(_lanes_sg_parallel_note 'Continue anyway')"; cg="$cg AUT-OVERLAP" ;;
      unreadable) q="$q Its file set cannot be compared with $(_lanes_sg_others): $SG_UNREAD (Continue anyway also continues in parallel). $(_lanes_sg_parallel_note 'Continue anyway')"; cg="$cg AUT-OVERLAP" ;;
    esac
    if [ -n "$SG_WIDEN" ]; then
      q="$q It also plans files outside its Touches: $SG_WIDEN (Continue anyway accepts them)."
      case "$cg" in *AUT-OVERLAP*) ;; *) cg="$cg LP-SCOPE" ;; esac
    fi
    q="$q Revise the plan on the current requirement, continue anyway, or $(_lanes_sg_defer_words)?"
    SQ_MAP="Revise${tab}revise${tab}-${tab}AUT-DRIFT
Continue anyway${tab}continue${tab}-${tab}$cg
Defer${tab}defer${tab}-${tab}AUT-DRIFT"
  elif [ "$SG_KIND" = clear ] && [ -z "$SG_WIDEN" ]; then
    SQ_Q="$(jq -n -c --arg l "$LN_LANE" '{header: "scope_clear", options: [],
      question: ($l + " is held before its Supervisor phase and its scope check is clear: the coordinator continues it (lane-scope-decide " + $l + " continue) — no owner decision")}')"
    return 0
  elif [ "$SG_KIND" = clear ]; then
    hdr=LP-SCOPE
    q="$LN_LANE ($item) plans files outside its Touches: $SG_WIDEN. Extend its Touches to cover them, revise the plan to stay inside them, or stop this item?"
    SQ_MAP="Extend Touches${tab}continue${tab}-${tab}$hdr
Revise plan${tab}revise${tab}-${tab}$hdr
Stop${tab}drop${tab}-${tab}$hdr"
  else
    hdr=AUT-OVERLAP
    if [ "$SG_KIND" = overlap ]; then q="$LN_LANE ($item) shares $SG_FILES with $SG_LANES $(_lanes_sg_where)."
    else q="$LN_LANE ($item) cannot be compared with $(_lanes_sg_others): $SG_UNREAD${SG_FILES:+; it shares $SG_FILES with $SG_LANES}."; fi
    q="$q $(_lanes_sg_parallel_note)"
    [ -z "$SG_WIDEN" ] || q="$q It also plans files outside its Touches: $SG_WIDEN (Continue in parallel or Serialize accepts them)."
    case "$SG_LANES" in
      L[0-9]|L[0-9][0-9])
        q="$q Serialize after $SG_LANES (wait for its PR, then take its head first), continue in parallel, $(_lanes_sg_defer_words), or revise the plan to keep off the shared files?"
        SQ_MAP="Serialize${tab}serialize${tab}$SG_LANES${tab}$hdr
" ;;
      *) q="$q Continue in parallel, $(_lanes_sg_defer_words), or revise the plan?" ;;
    esac
    SQ_MAP="${SQ_MAP}Continue in parallel${tab}continue${tab}-${tab}$hdr
Defer to next wave${tab}defer${tab}-${tab}$hdr
Revise${tab}revise${tab}-${tab}$hdr"
  fi
  while IFS="$tab" read -r l _; do opts="$opts${opts:+|}$l"; done <<<"$SQ_MAP"
  SQ_Q="$(jq -n -c --arg h "$hdr" --arg q "$q" --arg o "$opts" '{header: $h, question: $q, options: ($o | split("|") | map({label: .}))}')"
}
# _lanes_sg_held_check <hold kind> — after _lane_ctx: the check _lanes_sg_question builds from. A plain hold makes the
# full check (its requirement read included, so a drift found at the re-gate is the AUT-DRIFT question); a hold the
# driver parked on requirement drift (kind drift | unreadable, from its hold line's TEXT) makes the file-set check only:
# the kind already names the question, and --inbox stays network-free for it. lane-scope-decide re-reads all of it.
_lanes_sg_held_check() { if [ "${1:-plain}" = plain ]; then _lanes_sg_check; else _lanes_sg_check noreq; fi; }

# _lanes_scope_inbox_rows <table> — the held lanes as `lane-status --inbox` rows (its JSON shape: at, lane, id, qs; id
# `scope_hold`): an undecided hold is the owner question _lanes_sg_question builds from a fresh check
# (_lanes_sg_held_check) — a question a host shows and answers with `lane-answer <lane_dir> scope_hold` — and a
# serialized one names its wait (no options: nothing to answer). A lane whose context cannot be read is still listed,
# with no options (fail CLOSED: never silently dropped, never answerable on a guess).
_lanes_scope_inbox_rows() {
  local tab lane path at d w k
  tab="$(printf '\t')"
  _lanes_scope_held "$1" | while IFS="$tab" read -r lane path at d w k; do
    if [ "$d" = 1 ] && [ "$w" != - ]; then
      local wst wp
      IFS="$tab" read -r _ wst wp <<<"$(_lanes_sg_wait_of "$1" "$lane")"
      jq -n -c --arg at "$at" --arg l "$lane" --arg w "$w" --arg q "$(_lanes_sg_wait_text "$lane" "$w" "${wst:-waiting}" "${wp:--}")" \
        '{at: $at, lane: $l, id: "scope_hold", qs: [{header: "scope_wait", question: $q, options: []}]}'
    else
      ( if _lane_ctx "$path" >/dev/null 2>&1; then _lanes_sg_held_check "$k"; _lanes_sg_question "$k"; fi
        [ -n "${SQ_Q:-}" ] || SQ_Q="$(jq -n -c --arg l "$lane" '{header: "AUT-OVERLAP", options: [],
          question: ($l + " is held before its Supervisor phase (scope_hold) and its lane context cannot be read: the owner decides with lane-scope-decide")}')"
        jq -n -c --arg at "$at" --arg l "$lane" --argjson q "$SQ_Q" '{at: $at, lane: $l, id: "scope_hold", qs: [$q]}' )
    fi
  done
}

# lane-answer <lane_dir> scope_hold --owner-command '<cmd>' [--via <client>] [--answered-by <who>] [--without-gate-optout] [--answer <label> [--note-file <path>] | --answers-file <path>]
#   (no flag: stdin {"answers": {"0": "<label>"}}; the answer is read once by relay.sh _lanes_answer_input; a note is
#   accepted and reported "note not delivered": a scope decision carries no note)
# _lanes_scope_answer <owner_cmd> <via> [<answered_by>] — the answer to a held lane's scope question (the `scope_hold`
# inbox row), from the coordinator or a host: re-runs the check, rebuilds the SAME question (_lanes_sg_question), accepts
# only one of its labels, records `scope re-gate: <lane> owner answered <gate>: <label> (via <client>)` on the parent run
# file, or `<lane> answered <gate>: <label> (by <who>, via <client>)` when another chose (`--answered-by`) — and applies the matching `lane-scope-decide` (its own refusals, writes and relaunch unchanged; its exit code is
# returned). Refused, exit 1, nothing written: no held lane, a serialized lane (it waits — nothing to answer), a clear
# hold with no widening (no owner decision), an answer that is not one of the labels. No owner command ⇒ `BLOCKED`,
# exit 3. A note is not carried: the decision has no lane session to hand it to.
_lanes_scope_answer() {
  local owner="$1" via="$2" by="${3-owner}" who in row d w k qf out lab m dec after gate gates g tab
  local -a ga=()
  tab="$(printf '\t')"
  case "$via" in ''|*[!A-Za-z0-9_.-]*) via=cli ;; esac
  case "${by// /}" in *[!A-Za-z0-9_.,-]*) who="" ;; *) case "$by" in owner) who="owner answered" ;; [A-Za-z0-9]*) who="answered" ;; *) who="" ;; esac ;; esac
  { [ -n "$who" ] && [ "${#by}" -le 48 ]; } || die "lane-answer: refused — --answered-by '$by': use owner, or 1-48 of letters, digits, space and _.,- starting with a letter or digit"
  in="$LN_ANSWER_IN"
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$in" || die "lane-answer: refused — answers are not a JSON object"
  row="$(_lanes_scope_held "$LN_TABLE" | awk -F'\t' -v l="$LN_LANE" '$1 == l')"
  [ -n "$row" ] || die "lane-answer: refused — $LN_LANE is not held at the scope re-gate (no scope_hold question)"
  IFS="$tab" read -r _ _ _ d w k <<<"$row"
  [ "$d" = 1 ] && [ "$w" != - ] && die "lane-answer: refused — $LN_LANE waits for $w (Serialize): nothing to answer; re-run lane-scope-decide $LN_LANE serialize --after $w --gate AUT-OVERLAP once $w reads ready_for_release or closes out"
  _lanes_sg_held_check "$k"; _lanes_sg_question "$k"
  [ -n "$SQ_MAP" ] || die "lane-answer: refused — $LN_LANE: no owner decision (its scope check is clear with no widening): the coordinator continues it"
  qf="$(mktemp "${TMPDIR:-/tmp}/lane-scope-q.XXXXXX" 2>/dev/null)" || die "lane-answer: refused — no temp file"
  jq -n -c --argjson q "$SQ_Q" '{questions: [$q]}' > "$qf"
  out="$(_lanes_validate_answers "$qf" "$in")" || { rm -f "$qf"; die "lane-answer: refused — $(sed -E 's/^jq: error \(at [^)]*\): //' <<<"$out")"; }
  rm -f "$qf"
  lab="$(jq -r 'to_entries[0].value // empty' <<<"$out" 2>/dev/null)"
  m="$(awk -F'\t' -v l="$lab" '$1 == l' <<<"$SQ_MAP")"
  [ -n "$m" ] || die "lane-answer: refused — \"$lab\" maps to no scope decision"
  IFS="$tab" read -r _ dec after gates <<<"$m"
  gate="${gates%% *}"   # the question's header; the rest are the gates its option also answers (AUT-DRIFT's Continue anyway)
  for g in $gates; do ga+=(--gate "$g"); done
  [ -n "$owner" ] || { echo "lane-answer: BLOCKED — $LN_LANE — no owner-invoked command — need the owner"; return 3; }
  [ -z "$(jq -r '.note // empty' <<<"$in" 2>/dev/null)" ] || echo "lane-answer: note not delivered — a scope decision has no lane session to carry it"
  _lanes_sg_parent "$LN_LANE $who $gate: $lab ($([ "$by" = owner ] || printf 'by %s, ' "$by")via $via)" \
    || echo "lane-answer: WARNING — the parent ## Progress line could not be appended" >&2
  echo "lane-answer: $LN_LANE $gate — $lab ⇒ lane-scope-decide $dec${after:+ --after $after}" | sed 's/ --after -$//'
  if [ "$after" = - ]; then lanes_scope_decide "$LN_DIR" "$dec" "${ga[@]}" --owner-command "$owner"
  else lanes_scope_decide "$LN_DIR" "$dec" --after "$after" "${ga[@]}" --owner-command "$owner"; fi
}
