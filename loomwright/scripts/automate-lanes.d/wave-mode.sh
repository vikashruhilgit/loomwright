# ==================================================================================================
# wave-mode.sh — per-PR mode (the automation profile's `wave: off`, skills/automate-loop/lanes.md
# "Per-PR mode"): the run's recorded mode (_lanes_wave_mode / _lanes_wave_off), its one-time record on the
# parent's `## Run Config` through runfile-write (_lanes_wave_mode_record, called by lane-create), and the
# merge queue's READ-ONLY base check (lanes_base_check, `lane-base-check`). Split out of wave.sh to keep
# each module within 800 lines; it reads wave.sh's _lanes_base_of / _lanes_gen_table at call time.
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
lanes_base_check() {
  local rf="${1:-}" doc base tab lane path run state pr head o r cmp ba n=0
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
    [ "$state" = awaiting_merge ] || continue
    if [[ ! "$pr" =~ ^https?://[^/]+/([^/]+)/([^/]+)/pull/[0-9]+$ ]]; then
      echo "lane-base-check: unknown — $lane ${pr:--}: no PR recorded"; continue
    fi
    o="${BASH_REMATCH[1]}"; r="${BASH_REMATCH[2]}"
    head="$(cd "$LP_PRIMARY" && "$LANES_GH" pr view "$pr" --json headRefOid --jq .headRefOid 2>/dev/null </dev/null)"
    [[ "$head" =~ ^[0-9a-f]{40}$ ]] || { echo "lane-base-check: unknown — $lane $pr: its head is unreadable"; continue; }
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
