# --------------------------------------------------------------------------- #
# finalize-empty (SKILL §1.5 / §3 "`done`" / §4 step 1 — `resume-glob --finalize`)
# --------------------------------------------------------------------------- #
# finalize-empty <runfile> [--no-trail] — the second writer of `## Status: done` (the first is
# the §6 "Termination" exit of a live loop). `closeout` never writes `done`, even
# when it checks off the last Queue item: it leaves `## Status: paused`,
# `pause_reason: awaiting_go`, `## Current` item `status: done` (§3 "After a
# close-out"). This finalizes that state, and one more (the owner check-off shape
# below), and nothing else. The CLOSEOUT shape fires when ALL hold: `## Status: paused`,
# `pause_reason: awaiting_go`, `remaining` 0 (no `- [ ]` row), and the `## Current` item
# line's `status: done`. The OWNER CHECK-OFF shape fires when ALL hold: `## Status: paused`
# (any pause_reason), `remaining` 0, the `## Current` item's own Queue row checked off
# `- [x] <item>  # skipped: …` or `# abandoned: …` (§5 — the owner's recorded decision, the
# same evidence run-archive writes), and the run is not a `--parallel` coordinator. It closes
# the gap where an owner skip/abandon of a parked run's last item emptied the Queue but no
# writer moved `## Status:` off `paused`, leaving a finished run listed as parked
# (automate-2026-10-15-163325-L5). Both shapes are re-checked under the lock. Then, in order: `run-lock.sh acquire --owner automate-finalize:<run_id>`
# (held ⇒ one skipped line, nothing written); ONE validated rewrite through
# `runfile-write` (`## Status: done`, `## Current` `- pause_reason: null` — that
# line authored by `current-set --pause-reason null` on the staged copy; every
# other byte unchanged); `progress-append "<ts> auto-finalized: queue empty after
# closeout"` (the owner check-off shape: `… queue empty after owner check-off
# (<skipped|abandoned>)`); `trail-pr <runfile> --reason done` (the SAME call the Queue-resolved
# termination makes) and its line appended; ONE `<ts> process registry: <summary>`
# Progress line (`proc-registry.sh summary`, read-only; none ⇒ `proc-registry:
# summary — skipped: no output` — af/39g), then ONE `<ts> sweep (dry run): <summary>`
# Progress line (sweep_run, dry — af/39a); unless --no-trail, `trail-pr <runfile> --settle`
# (branch mode: the run file alone pushed once more, so the lines above reach the metadata
# branch; its line printed, never appended); branch mode OFF only, `trail-unstage
# <runfile>` (this is usually a FOREIGN run finalized from the current run's RESUME:
# its staged trail blobs would ride into the current run's next commit and make
# `_sync_primary` see a dirty index); the lock released in a trap.
# Prints `finalize-empty: finalized <runfile>` + the trail (+ unstage) lines, or ONE
# `finalize-empty: skipped — <reason>` line. Always exit 0 (fail-SAFE emitter).
# `--check` (any position): read-only — the same eligibility and checkout checks, then ONE
# line, `finalize-empty: eligible <runfile> (<closeout|owner check-off>)` or the skipped
# line; takes no lock and writes nothing (janitor's stale-state reader uses it).
FE_ROOT=""
FE_OWNER=""
FE_LOCKED=0
fe_release() {
  if [ "$FE_LOCKED" -eq 1 ] && [ -n "$FE_OWNER" ]; then
    _run_lock_in "$FE_ROOT" release --owner "$FE_OWNER" >/dev/null 2>&1
  fi
  FE_LOCKED=0
  return 0
}

# _fe_current_item <runfile> — the `## Current` item line's item path (text after `- item: `
# up to the first ` | `); empty when there is none.
_fe_current_item() {
  awk '/^## Current/{c=1;next} /^## /{c=0} c && /^- item: /{sub(/^- item: /,""); i=index($0," | "); if (i) $0=substr($0,1,i-1); print; exit}' "$1" 2>/dev/null
}

# _fe_owner_checkoff <runfile> — prints `skipped` or `abandoned` when the `## Current` item's
# own Queue row reads `- [x] <item>  # skipped: …` / `# abandoned: …` (queue-checkoff's
# excluded form, §5); prints nothing otherwise. Read-only; exact string compare, no regex.
_fe_owner_checkoff() {
  local item
  item="$(_fe_current_item "$1")"
  [ -n "$item" ] && [ "$item" != null ] || return 0
  FE_ITEM="$item" awk '
    BEGIN { item=ENVIRON["FE_ITEM"] }
    /^- \[x\] / {
      p=substr($0, 7)
      if (index(p, item "  # skipped: ") == 1) { print "skipped"; exit }
      if (index(p, item "  # abandoned: ") == 1) { print "abandoned"; exit }
    }' "$1" 2>/dev/null
}

# _fe_is_coordinator <runfile> — succeeds when `## Run Config` carries a `- parallel:` line
# (a `--parallel` coordinator run: its lanes close through lanes.md, never through here).
_fe_is_coordinator() {
  awk '/^## Run Config/{c=1;next} /^## /{c=0} c && /^-[[:space:]]*parallel:/{f=1} END{exit !f}' "$1" 2>/dev/null
}

# _fe_shape <runfile> — for an ELIGIBLE run: `closeout` (awaiting_go + ## Current status done)
# or `checkoff:<skipped|abandoned>` (the owner check-off shape). Read-only.
_fe_shape() {
  local reason cs mk
  reason="$(_fe_pause_reason "$1")"; cs="$(_fe_current_status "$1")"
  if [ "$reason" = awaiting_go ] && [ "$cs" = done ]; then echo closeout; return 0; fi
  mk="$(_fe_owner_checkoff "$1")"; echo "checkoff:${mk:-skipped}"
}

_fe_pause_reason() {
  awk '/^## Current/{c=1;next} /^## /{c=0} c && /^- pause_reason:/{sub(/^- pause_reason:[[:space:]]*/,""); sub(/[[:space:]]+$/,""); print; exit}' "$1" 2>/dev/null
}
_fe_current_status() {
  local cl
  cl="$(awk '/^## Current/{c=1;next} /^## /{c=0} c && /^- item: /{print; exit}' "$1" 2>/dev/null)"
  awk 'BEGIN{FS=" [|] "} {for(i=1;i<=NF;i++) if (index($i, "status: ")==1) {print substr($i, 9); exit}}' <<<"$cl"
}

# _fe_ineligible <runfile> — prints why the run is NOT a finalize candidate
# (nothing when it is). Read-only; the `skipped — <reason>` text. The closeout shape's
# reasons are unchanged; a run whose ## Current item the owner checked off skipped/abandoned
# passes the pause_reason and ## Current status checks (the owner check-off shape).
_fe_ineligible() {
  local rf="$1" st reason n cs mk
  st="$(sed -n 's/^## Status:[[:space:]]*\([A-Za-z_]*\).*/\1/p' "$rf" 2>/dev/null | head -n1)"
  if [ "$st" != "paused" ]; then echo "not paused"; return 0; fi
  reason="$(_fe_pause_reason "$rf")"
  mk="$(_fe_owner_checkoff "$rf")"
  if [ "$reason" != "awaiting_go" ] && [ -z "$mk" ]; then echo "pause_reason ${reason:-absent}, not awaiting_go"; return 0; fi
  n="$(grep -c '^- \[ \] ' "$rf" 2>/dev/null)"; n="${n:-0}"
  if [ "$n" != "0" ]; then echo "$n unchecked item(s) remain"; return 0; fi
  cs="$(_fe_current_status "$rf")"
  if [ "$reason" = "awaiting_go" ] && [ "$cs" = "done" ]; then return 0; fi
  if [ -z "$mk" ]; then echo "## Current status ${cs:-absent}, not done"; return 0; fi
  if _fe_is_coordinator "$rf"; then echo "coordinator run (its lanes close through lanes.md)"; return 0; fi
  return 0
}

# _in_lane_clone <root> — succeeds when <root> is a lane clone of `/automate
# --parallel N` (parallel-automate/05, D2): its `.supervisor/lane.json` marker is
# present (the file `automate-lanes.sh lane-info` prints; absent ⇒ not a lane —
# never guessed from the path or the run id).
_in_lane_clone() { [ -f "$1/.supervisor/lane.json" ]; }

# _lane_run_id <root> — the lane marker's `run_id`, or empty when absent/unreadable.
_lane_run_id() {
  [ -f "$1/.supervisor/lane.json" ] || return 0
  jq -r '.run_id // empty | strings' "$1/.supervisor/lane.json" 2>/dev/null | head -n1
}

finalize_empty() {
  # --no-trail (any position, like closeout's): every step runs exactly as above except
  # `trail-pr --reason done`, whose line reads `trail-pr: skipped — --no-trail` (printed and
  # appended where the trail's line goes) — for a caller that publishes nothing, a metadata-mode-off
  # lane's lane-convert-ready re-run (its run history stays in the lane's salvage).
  local runfile="" no_trail=0 check=0 a S="finalize-empty: skipped —"
  for a in "$@"; do
    case "$a" in
      --no-trail) no_trail=1 ;;
      --check) check=1 ;;
      *) [ -n "$runfile" ] || runfile="$a" ;;
    esac
  done
  if [ -z "$runfile" ] || [ ! -f "$runfile" ]; then echo "$S run file not found"; return 0; fi
  local rf_abs root rf_rel run_id why
  # Eligibility first (read-only): an ineligible run is a plain skip whatever the
  # checkout looks like, so resume-glob --finalize stays silent about it.
  why="$(_fe_ineligible "$runfile")"
  if [ -n "$why" ]; then echo "$S $why"; return 0; fi
  _fe_resolve "$runfile" || { echo "$S $FR_WHY"; return 0; }
  rf_abs="$FR_ABS"; root="$FR_ROOT"; rf_rel="$FR_REL"; run_id="$FR_RUN"
  why="$(_fe_ineligible "$rf_rel")"
  if [ -n "$why" ]; then echo "$S $why"; return 0; fi
  local shape; shape="$(_fe_shape "$rf_rel")"
  if [ "$check" -eq 1 ]; then
    case "$shape" in closeout) echo "finalize-empty: eligible $runfile (closeout)" ;; *) echo "finalize-empty: eligible $runfile (owner check-off)" ;; esac
    return 0
  fi
  local HLP="$HERE/automate-helpers.sh"

  FE_ROOT="$root"; FE_OWNER="automate-finalize:$run_id"
  local lk rc holder
  lk="$(_run_lock_in "$root" acquire --owner "$FE_OWNER" 2>/dev/null)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    holder="$(printf '%s\n' "$lk" | sed -n 's/.*run_lock_held owner=\([^ ]*\).*/\1/p' | head -n1)"
    echo "$S run lock held by ${holder:-unknown}"; return 0
  fi
  FE_LOCKED=1
  trap fe_release EXIT
  # Re-check under the lock: a closeout/PICK may have moved the file in between.
  why="$(_fe_ineligible "$rf_rel")"
  if [ -n "$why" ]; then fe_release; trap - EXIT; echo "$S $why"; return 0; fi

  # ONE validated rewrite of the real file: the first `## Status:` line's `paused`
  # → `done` (any trailing text kept) and `## Current`'s `- pause_reason:` → `null`.
  # The pause_reason line is authored by `current-set --pause-reason null` (the
  # run-level form — SKILL §3: every pause_reason write is a current-set call),
  # run against the STAGED copy so the run file still changes in one atomic
  # `runfile-write`: a failure at any step leaves it byte-unchanged and the run
  # still eligible, so a later `--finalize` retries cleanly. Staged to a file and
  # redirected — never a `generator | runfile-write` pipe (§3).
  local tmp; tmp="$(mktemp "${rf_abs}.fe.XXXXXX")" || { fe_release; trap - EXIT; echo "$S cannot stage the rewrite"; return 0; }
  if ! awk '
      !st && /^## Status:/ { sub(/^## Status:[[:space:]]*paused/, "## Status: done"); st=1; print; next }
      { print }' "$rf_rel" > "$tmp" \
     || ! grep -q '^## Status: done' "$tmp" \
     || ! bash "$HLP" current-set "$tmp" --pause-reason null >/dev/null 2>&1 \
     || ! bash "$HLP" runfile-write "$rf_rel" < "$tmp" >/dev/null 2>&1; then
    rm -f "$tmp"; fe_release; trap - EXIT
    echo "$S runfile-write refused"; return 0
  fi
  rm -f "$tmp"
  local ts; ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  local fe_line="auto-finalized: queue empty after closeout"
  case "$shape" in checkoff:*) fe_line="auto-finalized: queue empty after owner check-off (${shape#checkoff:})" ;; esac
  bash "$HLP" progress-append "$rf_rel" "$ts $fe_line" >/dev/null 2>&1
  echo "finalize-empty: finalized $runfile"
  # ORDER (automate-followups/36 A4 — kept on purpose): `## Status: done` is written ABOVE,
  # BEFORE trail-pr, because the trail PR is what carries that stamp to main; a trail cut
  # first would record `paused` and leave the done stamp uncommitted. Consequence: a FAILED
  # trail-pr is NOT retried by a later `resume-glob --finalize` (the run is no longer paused,
  # so _fe_ineligible skips it). Its failure line is appended to ## Progress below and printed;
  # the recovery is a hand `automate-helpers.sh trail-pr <runfile> --reason done` (idempotent).
  # The §6 "Termination" exit of a live loop has the same order and the same recovery.
  _fe_run_end "$root" "$rf_rel" "$rf_abs" "$ts" done "$no_trail"
  fe_release; trap - EXIT
  return 0
}

# _fe_resolve <runfile> — the checkout facts finalize-empty and run-archive both need, as
# globals: FR_ABS (absolute run file), FR_ROOT (its checkout top level), FR_REL (the run
# file relative to it), FR_RUN (run id); and it cds into FR_ROOT. Returns 1 with FR_WHY
# set (the `skipped — <reason>` text) when any of them cannot be read. In a lane clone
# (parallel-automate/05) only the lane's OWN run (lane.json run_id) is accepted; another
# run's file, or an unreadable run_id, is refused. Never run in a subshell: the globals
# and the cd are its output.
FR_ABS=""; FR_ROOT=""; FR_REL=""; FR_RUN=""; FR_WHY=""
_fe_resolve() {
  local d
  FR_ABS=""; FR_ROOT=""; FR_REL=""; FR_RUN=""; FR_WHY=""
  if ! command -v git >/dev/null 2>&1; then FR_WHY="git unavailable"; return 1; fi
  d="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || { FR_WHY="run file not found"; return 1; }
  FR_ABS="$d/$(basename "$1")"
  FR_ROOT="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)"
  if [ -z "$FR_ROOT" ]; then FR_WHY="not a git checkout"; return 1; fi
  FR_ROOT="$(cd "$FR_ROOT" && pwd -P)"
  case "$FR_ABS" in "$FR_ROOT"/*) FR_REL="${FR_ABS#"$FR_ROOT"/}" ;; *) FR_WHY="run file outside the checkout"; return 1 ;; esac
  FR_RUN="$(basename "$1" .md)"
  cd "$FR_ROOT" || { FR_WHY="cannot enter checkout"; return 1; }
  if _in_lane_clone "$FR_ROOT" && [ "$(_lane_run_id "$FR_ROOT")" != "$FR_RUN" ]; then
    FR_WHY="lane clone (not this lane's run)"; return 1
  fi
  return 0
}

# _fe_run_end <root> <rf_rel> <rf_abs> <ts> <trail_reason> <no_trail> — the steps every run
# end runs AFTER `## Status: done` is written (finalize-empty with `done`, run-archive with
# `abandoned`): trail-pr --reason <trail_reason> and its Progress line, the process registry
# and dry-run sweep Progress lines, then (unless no_trail) the branch-mode settle, then
# (branch mode off) trail-unstage. Prints each step's line. Always returns 0.
_fe_run_end() {
  local root="$1" rf_rel="$2" rf_abs="$3" ts="$4" treason="$5" no_trail="$6" l
  local HLP="$HERE/automate-helpers.sh"
  if [ "$no_trail" -eq 1 ]; then
    l="trail-pr: skipped — --no-trail"
  else
    l="$(bash "$HLP" trail-pr "$rf_abs" --reason "$treason" 2>/dev/null | tail -n1)"
    [ -n "$l" ] || l="trail-pr: skipped — no output"
  fi
  echo "$l"
  bash "$HLP" progress-append "$rf_rel" "$ts $l" >/dev/null 2>&1
  # af/39g: ONE `<ts> process registry: <summary>` line (proc-registry.sh summary —
  # read-only, one ps call) directly before the sweep line, in the same fail-safe
  # form: no summary line ⇒ the pinned skipped form.
  local rg
  rg="$(bash "$HERE/proc-registry.sh" summary 2>/dev/null </dev/null | grep '^proc-registry: summary — ' | tail -n1)"
  [ -n "$rg" ] || rg="proc-registry: summary — skipped: no output"
  bash "$HLP" progress-append "$rf_rel" "$ts process registry: $rg" >/dev/null 2>&1
  # af/39a: ONE dry-run sweep summary per run end, appended AFTER the trail line —
  # never inside the staged runfile rewrite above, never `--apply`. A subshell, so
  # the sweep can neither move this function's cwd nor touch its EXIT trap.
  local sw
  sw="$( (sweep_run --root "$root") 2>/dev/null | tail -n1)"
  case "$sw" in "sweep: summary — "*) ;; *) sw="sweep: summary — skipped: no output" ;; esac
  bash "$HLP" progress-append "$rf_rel" "$ts sweep (dry run): $sw" >/dev/null 2>&1
  # The run file's LAST write is above: in branch mode, push it alone once more so the
  # metadata branch holds the trail, registry and sweep lines too (trail-pr --settle — its
  # line is printed, never appended). --no-trail publishes nothing, so it settles nothing.
  if [ "$no_trail" -eq 0 ]; then
    l="$(bash "$HLP" trail-pr "$rf_abs" --settle 2>/dev/null | tail -n1)"
    echo "${l:-trail-pr: settle skipped — no output}"
  fi
  if [ "$(_branch_mode "$root")" = "off" ]; then
    l="$(bash "$HLP" trail-unstage "$rf_abs" 2>/dev/null | tail -n1)"
    echo "${l:-trail-unstage: skipped — no output}"
  fi
  return 0
}

# --------------------------------------------------------------------------- #
# run-archive (SKILL §4 step 4 — the AUT-RESUME `Archive` answer; §5)
# --------------------------------------------------------------------------- #
# run-archive <runfile> --reason <text> [--no-trail] — the third writer of `## Status: done`:
# the owner's decision to stop a run without finishing it. finalize-empty only accepts the
# state a merge close-out leaves (its `## Current` item `status: done`), which an abandoned run
# never reaches, so it is kept strict and this is a separate path. Fires on any run file whose
# `## Status:` is not already `done` and that is not a `--parallel` coordinator run (`## Run Config`
# `- parallel:` ⇒ `skipped — coordinator run …`: its lanes close through lanes.md). Under `run-lock.sh acquire --owner
# automate-archive:<run_id>` (held ⇒ one skipped line, nothing written), ONE validated rewrite
# through `runfile-write` of a staged copy: every `- [ ] <item>` checked off as
# `- [x] <item>  # abandoned: <reason>` (`queue-checkoff … abandoned`, §5), the first
# `## Status:` line replaced by `## Status: done`, and `## Current`'s `- pause_reason:` set to
# `null` (`current-set` run-level form). The `## Current` item line is NOT touched: it keeps the
# state the item really stopped in (never `done` for unmerged work), and its PR is left as it
# is — this command closes no PR. Then one `<ts> abandoned: <item> — <reason>` Progress line per
# item it checked off, one `<ts> archived: <n> item(s) checked off abandoned — <reason>` line
# (naming ## Current's PR when it is not done and has one), and the shared run end
# (_fe_run_end) with `trail-pr --reason abandoned`, whose evidence gate keeps any done claim of
# unmerged work off the trail. --reason is required, one line, no control characters.
# Prints `run-archive: archived <runfile> — <n> item(s) abandoned` + the run-end lines, or ONE
# `run-archive: skipped — <reason>` line. Always exit 0 (fail-SAFE emitter, like finalize-empty).
_ra_ineligible() {
  local st
  bash "$HERE/automate-helpers.sh" is-run-file "$1" >/dev/null 2>&1 || { echo "not a run file (no '# Automate Run:' title)"; return 0; }
  st="$(sed -n 's/^## Status:[[:space:]]*\([A-Za-z_]*\).*/\1/p' "$1" 2>/dev/null | head -n1)"
  if [ -z "$st" ]; then echo "no ## Status line"; return 0; fi
  if [ "$st" = done ]; then echo "already done"; return 0; fi
  # A `--parallel` coordinator run (its `## Run Config` carries `- parallel: N`, the line the driver's
  # ns_parallel reads) has live lanes, lane PRs and a wave to close; archiving its Queue would skip all of
  # that, so it is refused like the driver's rebuild / pick refuse it (coordinator_run). Any `parallel:`
  # key in that section refuses, parseable or not (fail closed).
  local par
  par="$(awk '/^## Run Config/{c=1;next} /^## /{c=0} c && /^-[[:space:]]*parallel:/{sub(/^-[[:space:]]*parallel:[[:space:]]*/,""); print; exit}' "$1" 2>/dev/null)"
  if awk '/^## Run Config/{c=1;next} /^## /{c=0} c && /^-[[:space:]]*parallel:/{f=1} END{exit !f}' "$1" 2>/dev/null; then
    echo "coordinator run (## Run Config parallel: ${par:-?}) — close it through lanes.md's wave close, never run-archive"
    return 0
  fi
  return 0
}

run_archive() {
  local runfile="" reason="" no_trail=0 S="run-archive: skipped —"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --reason) reason="${2:-}"; shift 2 || shift ;;
      --no-trail) no_trail=1; shift ;;
      *) [ -n "$runfile" ] || runfile="$1"; shift ;;
    esac
  done
  if [ -z "$runfile" ] || [ ! -f "$runfile" ]; then echo "$S run file not found"; return 0; fi
  case "$reason" in
    "") echo "$S --reason is required"; return 0 ;;
    *[[:cntrl:]]*) echo "$S --reason must be one line with no control characters"; return 0 ;;
  esac
  local rf_abs root rf_rel run_id why
  why="$(_ra_ineligible "$runfile")"
  if [ -n "$why" ]; then echo "$S $why"; return 0; fi
  _fe_resolve "$runfile" || { echo "$S $FR_WHY"; return 0; }
  rf_abs="$FR_ABS"; root="$FR_ROOT"; rf_rel="$FR_REL"; run_id="$FR_RUN"
  local HLP="$HERE/automate-helpers.sh"

  FE_ROOT="$root"; FE_OWNER="automate-archive:$run_id"
  local lk rc holder
  lk="$(_run_lock_in "$root" acquire --owner "$FE_OWNER" 2>/dev/null)"; rc=$?
  if [ "$rc" -ne 0 ]; then
    holder="$(printf '%s\n' "$lk" | sed -n 's/.*run_lock_held owner=\([^ ]*\).*/\1/p' | head -n1)"
    echo "$S run lock held by ${holder:-unknown}"; return 0
  fi
  FE_LOCKED=1
  trap fe_release EXIT
  why="$(_ra_ineligible "$rf_rel")"
  if [ -n "$why" ]; then fe_release; trap - EXIT; echo "$S $why"; return 0; fi

  # The items to check off, read once under the lock (the same `- [ ] ` rows `remaining` counts).
  local items n=0 item tmp ok=1
  items="$(sed -n 's/^- \[ \] //p' "$rf_rel")"
  tmp="$(mktemp "${rf_abs}.ra.XXXXXX")" || { fe_release; trap - EXIT; echo "$S cannot stage the rewrite"; return 0; }
  cp "$rf_rel" "$tmp" || ok=0
  while [ "$ok" = 1 ] && IFS= read -r item; do
    [ -n "$item" ] || continue
    bash "$HLP" queue-checkoff "$tmp" "$item" "$reason" abandoned >/dev/null 2>&1 || ok=0
    n=$((n + 1))
  done <<EOF
$items
EOF
  if [ "$ok" = 1 ]; then
    awk '!st && /^## Status:/ { print "## Status: done"; st=1; next } { print }' "$tmp" > "$tmp.s" && mv "$tmp.s" "$tmp" || ok=0
  fi
  if [ "$ok" != 1 ] \
     || grep -q '^- \[ \] ' "$tmp" \
     || ! grep -qx '## Status: done' "$tmp" \
     || ! bash "$HLP" current-set "$tmp" --pause-reason null >/dev/null 2>&1 \
     || ! bash "$HLP" runfile-write "$rf_rel" < "$tmp" >/dev/null 2>&1; then
    rm -f "$tmp" "$tmp.s"; fe_release; trap - EXIT
    echo "$S runfile-write refused"; return 0
  fi
  rm -f "$tmp"
  local ts cl cs cpr tail_note=""
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  while IFS= read -r item; do
    [ -n "$item" ] || continue
    bash "$HLP" progress-append "$rf_rel" "$ts abandoned: $item — $reason" >/dev/null 2>&1
  done <<EOF
$items
EOF
  cl="$(awk '/^## Current/{c=1;next} /^## /{c=0} c && /^- item: /{print; exit}' "$rf_rel" 2>/dev/null)"
  cs="$(awk 'BEGIN{FS=" [|] "} {for(i=1;i<=NF;i++) if (index($i, "status: ")==1) {print substr($i, 9); exit}}' <<<"$cl")"
  cpr="$(awk 'BEGIN{FS=" [|] "} {for(i=1;i<=NF;i++) if (index($i, "pr: ")==1) {print substr($i, 5); exit}}' <<<"$cl")"
  case "$cpr" in
    http://*/pull/*|https://*/pull/*) [ "$cs" = done ] || tail_note=" (## Current ${cs:-unknown} item's PR $cpr left as it is — not closed)" ;;
  esac
  bash "$HLP" progress-append "$rf_rel" "$ts archived: $n item(s) checked off abandoned — $reason$tail_note" >/dev/null 2>&1
  echo "run-archive: archived $runfile — $n item(s) abandoned"
  _fe_run_end "$root" "$rf_rel" "$rf_abs" "$ts" abandoned "$no_trail"
  fe_release; trap - EXIT
  return 0
}

# --------------------------------------------------------------------------- #
# closeout-others (SKILL §1.5 / §4 "Start order" / §8 — the cross-run close-out)
# --------------------------------------------------------------------------- #
# closeout-others <automate_dir> [--record <runfile>] — at start, BEFORE the PICK
# lock: for every `resume-glob` run file other than --record's whose `## Current`
# item line names a non-null item, a non-null `…/pull/<n>` pr, a status other than
# `done`, and whose PR `reconcile-item` reads `merged`, runs `closeout <that
# runfile> <item> <pr>` through the dispatcher (NO --session-id: its own
# `automate-closeout:<run_id>` lock and its own trail), then — branch mode OFF only
# — `trail-unstage <that runfile>` (a foreign run's staged trail blobs would ride
# into the current run's next commit and make `_sync_primary` see a dirty index).
# Per close-out: `closeout-others: <run_id> <item> <pr>`, that closeout's lines, the
# unstage line, that closeout's own `closeout-settle` answer (`complete` last, its
# 8-column `leftover` rows, or a `run_lock_held` row — per invocation, never
# interleaved; --cleanup ask, so nothing is cleaned here), and ONE record line `cross-run closeout <run_id> <item>: <complete |
# leftover <step> — <detail> | run_lock_held — <detail>; retried at the next start>`.
# A `run_lock_held` answer (a LIVE process holds the run lock) is not a leftover: the
# engine's close-out leftover gate never sees it, nothing parks, and the next start's
# closeout-others retries that run (its ## Current still names the merged item)
# — `closeout-others: recorded — …` when appended to --record's run file,
# `closeout-others: record — …` when there is no such file yet. The record line
# carries NO PR URL (a URL in a leftover detail becomes `<url>`), so
# `current-rebuild` can never attach another run's PR. Anything else (OPEN,
# closed-unmerged, unreadable, done, null) ⇒ that run is untouched and prints
# nothing. Never touches another run's Queue beyond closeout's own check-off.
# Always exit 0.
closeout_others() {
  local dir="" rec="" S="closeout-others: skipped —"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --record) rec="${2:-}"; shift 2 || shift ;;
      *) [ -z "$dir" ] && dir="$1"; shift ;;
    esac
  done
  if [ -z "$dir" ] || [ ! -d "$dir" ]; then echo "$S automate dir not found"; return 0; fi
  if ! command -v git >/dev/null 2>&1; then echo "$S git unavailable"; return 0; fi
  local d_abs root rec_abs="" HLP="$HERE/automate-helpers.sh"
  d_abs="$(cd "$dir" 2>/dev/null && pwd -P)" || { echo "$S automate dir not found"; return 0; }
  root="$(git -C "$d_abs" rev-parse --show-toplevel 2>/dev/null)"
  if [ -z "$root" ]; then echo "$S not a git checkout"; return 0; fi
  root="$(cd "$root" && pwd -P)"
  if [ -n "$rec" ] && [ -f "$rec" ]; then
    rec_abs="$(cd "$(dirname "$rec")" 2>/dev/null && pwd -P)/$(basename "$rec")"
  fi
  cd "$root" || { echo "$S cannot enter checkout"; return 0; }
  # parallel-automate/05 (Scope 3 amendment): a lane clone never closes out other
  # runs — the coordinator does that ONCE, in the primary, before the wave launches.
  # A marker `lane-info` rejects (wrong schema_version, no string run_id) still skips —
  # closing other runs out from inside a broken lane clone is the unsafe side — but the
  # line says so, instead of claiming a lane that `lane-info` reports is not one.
  if _in_lane_clone "$root"; then
    if bash "$HERE/automate-lanes.sh" lane-info --root "$root" >/dev/null 2>&1; then echo "$S lane clone"
    else echo "$S lane clone marker .supervisor/lane.json is not valid (lane-info: not a lane) — fix or remove it"; fi
    return 0
  fi
  local bm; bm="$(_branch_mode "$root")"
  local cands f cl item pr st run_id out verdict first held summ rl l tab=$'\t'
  cands="$(bash "$HLP" resume-glob "$d_abs" 2>/dev/null)"
  while IFS= read -r f; do
    [ -n "$f" ] && [ -f "$f" ] || continue
    if [ -n "$rec_abs" ] && [ "$f" = "$rec_abs" ]; then continue; fi
    cl="$(awk '/^## Current/{c=1;next} /^## /{c=0} c && /^- item: /{print; exit}' "$f" 2>/dev/null)"
    [ -n "$cl" ] || continue
    item="$(awk 'BEGIN{FS=" [|] "} {sub(/^- /,""); for(i=1;i<=NF;i++) if (index($i, "item: ")==1) {print substr($i, 7); exit}}' <<<"$cl")"
    pr="$(awk 'BEGIN{FS=" [|] "} {for(i=1;i<=NF;i++) if (index($i, "pr: ")==1) {print substr($i, 5); exit}}' <<<"$cl")"
    st="$(awk 'BEGIN{FS=" [|] "} {for(i=1;i<=NF;i++) if (index($i, "status: ")==1) {print substr($i, 9); exit}}' <<<"$cl")"
    [ -n "$item" ] && [ "$item" != null ] || continue
    case "$pr" in http://*/pull/*|https://*/pull/*) ;; *) continue ;; esac
    [ "$st" != done ] || continue
    [ "$(bash "$HLP" reconcile-item "$pr" 2>/dev/null | tail -n1)" = merged ] || continue
    run_id="$(basename "$f" .md)"
    echo "closeout-others: $run_id $item $pr"
    out="$(bash "$HLP" closeout "$f" "$item" "$pr" 2>/dev/null)"
    [ -n "$out" ] && printf '%s\n' "$out"
    if [ "$bm" = off ]; then
      l="$(bash "$HLP" trail-unstage "$f" 2>/dev/null | tail -n1)"
      echo "${l:-trail-unstage: skipped — no output}"
    fi
    verdict="$(printf '%s\n' "$out" | bash "$HLP" closeout-settle "$f" "$item" --pr "$pr" 2>/dev/null)"
    printf '%s\n' "$verdict" | grep -qE "^(complete\$|leftover$tab|run_lock_held$tab)" \
      || verdict="leftover$tab$run_id$tab$item$tab$pr${tab}classify${tab}closeout-settle printed nothing${tab}unsafe — closeout-settle gave no verdict${tab}bash automate-helpers.sh closeout $f $item $pr"
    printf '%s\n' "$verdict"
    first="$(printf '%s\n' "$verdict" | grep -m1 "^leftover$tab")"
    held="$(printf '%s\n' "$verdict" | grep -m1 "^run_lock_held$tab")"
    if [ "$(printf '%s\n' "$verdict" | tail -n1)" = complete ]; then
      summ="complete"
    elif [ -z "$first" ] && [ -n "$held" ]; then
      summ="run_lock_held — $(printf '%s' "$held" | cut -f6-); retried at the next start"
      summ="$(printf '%s' "$summ" | sed -E 's#https?://[^[:space:]]+#<url>#g')"
    else
      summ="leftover $(printf '%s' "$first" | cut -f5) — $(printf '%s' "$first" | cut -f6)"
      summ="$(printf '%s' "$summ" | sed -E 's#https?://[^[:space:]]+#<url>#g')"
    fi
    rl="cross-run closeout $run_id $item: $summ"
    if [ -n "$rec_abs" ] && bash "$HLP" progress-append "$rec_abs" "$(date -u +%Y-%m-%dT%H:%M:%SZ) $rl" >/dev/null 2>&1; then
      echo "closeout-others: recorded — $rl"
    else
      echo "closeout-others: record — $rl"
    fi
  done <<EOF
$cands
EOF
  return 0
}

