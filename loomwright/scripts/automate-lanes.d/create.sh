# ==================================================================================================
# ---- one item, one live lane: the create reservation ---------------------------------------------
# A lane-create takes ~a minute (clone, fetch, metadata pull) before its table row exists, and two coordinators of
# one run can fill at the same moment. Run automate-2026-12-17-202218, 2026-12-22: after PR #1286 merged, LW's own
# auto-resume coordinator and the host's --resume coordinator both ran fleet-closeout, both read `refill — 1 item(s)
# can start now` and both ran lane-create on review-loop-honours-the-repos-routing: the first cloned L18 (18:25:20 →
# 18:26:15, no row yet), the second's `lane-create … 18` (18:25:56) found no L18 row, salvaged the half-made L18
# directory as a "leftover" and created L19 on the SAME item (18:26:01) — two live lanes on one item, and the fill
# logged only `running 5 of 5 lanes`. The item check and the reservation now happen together, under the lane-table
# lock, BEFORE anything is created: _lanes_create_claim refuses an item that has a live lane (a row not removed or
# abandoned), an item or lane number another live lane-create is making (a `<table>.creating/L<n>` stamp: holder
# line, then the item), and an item a scope re-gate deferred while its overlap still holds (_lanes_defer_holds,
# fill.sh). A stamp whose holder is dead is cleared; the stamp is removed with the row write or the abort.

# _lanes_create_claim <table> <lane> <item> <parent_runfile> — 0 with the stamp written; 1 with LC_WHY set.
_lanes_create_claim() {
  local table="$1" lane="$2" item="$3" rf="$4" d="$1.creating" f h it live dh LDW_N LDW_HOLD LDW_WHO
  LC_WHY=""
  _lt_lock "$table" || { LC_WHY="lane table lock busy (live holder): $table.lock"; return 1; }
  mkdir -p "$d" 2>/dev/null || :   # mkdir-ok: a missing dir fails the stamp write below
  live="$(mktemp "${TMPDIR:-/tmp}/lane-create-live.XXXXXX")" || { _lt_unlock "$table"; LC_WHY="mktemp failed"; return 1; }
  [ -f "$table" ] && awk -F'\t' '$1 ~ /^L[0-9][0-9]?$/ && $8 != "removed" && $8 != "abandoned" { print $1 "\t" $3 "\t" $8 }' "$table" > "$live" 2>/dev/null
  h="$(CL_ITEM="$(_clean "$item")" awk -F'\t' '$2 == ENVIRON["CL_ITEM"] { print $1 " (" $3 ")"; exit }' "$live")"
  if [ -n "$h" ]; then
    LC_WHY="$item already has a live lane, $h — one item, one live lane; nothing created"
  else
    for f in "$d"/L*; do
      [ -f "$f" ] || continue
      h="$(sed -n 1p "$f" 2>/dev/null)"; it="$(sed -n 2p "$f" 2>/dev/null)"
      if [ -z "$h" ] || _lt_holder_dead "$h"; then rm -f "$f"; continue; fi
      if [ "${f##*/}" = "$lane" ]; then LC_WHY="lane $lane is being created right now by another lane-create (pid ${h%% *}, item $it); nothing created"; break; fi
      if [ "$it" = "$item" ]; then LC_WHY="$item is being created right now as ${f##*/} by another lane-create (pid ${h%% *}) — one item, one live lane; nothing created"; break; fi
    done
  fi
  if [ -z "$LC_WHY" ]; then
    dh="$(_lanes_defer_holds "$rf" "$live" | CL_ITEM="$item" awk -F'\t' '$1 == ENVIRON["CL_ITEM"] { print; exit }')"
    if [ -n "$dh" ]; then
      _lanes_defer_lanes_words "$(printf '%s' "$dh" | cut -f5)"
      [ "$LDW_N" -gt 1 ] || LDW_WHO="that lane"
      LC_WHY="$item was deferred to the next wave by $(printf '%s' "$dh" | cut -f3)'s scope re-gate at $(printf '%s' "$dh" | cut -f2) for sharing $(printf '%s' "$dh" | cut -f4) with $(printf '%s' "$dh" | cut -f5), which still $LDW_HOLD — it starts once $LDW_WHO merges and is removed (lane-fill names it); nothing created"
    fi
  fi
  rm -f "$live"
  if [ -z "$LC_WHY" ]; then
    printf '%s\n%s\n' "$(_lt_me)" "$item" > "$d/$lane" 2>/dev/null || LC_WHY="cannot write the create stamp $d/$lane"
  fi
  _lt_unlock "$table"
  [ -z "$LC_WHY" ]
}
# _lanes_create_unclaim <table> <lane> — remove this process's stamp (never another's).
_lanes_create_unclaim() {
  local f="$1.creating/$2"
  [ -f "$f" ] && [ "$(sed -n 1p "$f" 2>/dev/null)" = "$(_lt_me)" ] && rm -f "$f"
  rmdir "$1.creating" 2>/dev/null
  return 0
}

# lane-create <parent_runfile> <item> <n> [--parallel N] [--max-tokens T] [--cheap]
lanes_create() {
  local runfile="" item="" n="" par="" maxt="" a single=0 cheap=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --parallel) _lanes_need "$#" lane-create "$1"; par="$2"; shift 2; if [ "$par" = 1 ]; then single=1; else single=0; fi ;;
      --max-tokens) _lanes_need "$#" lane-create "$1"; maxt="$2"; shift 2 ;;
      --cheap) cheap=1; shift ;;
      *) if [ -z "$runfile" ]; then runfile="$1"; elif [ -z "$item" ]; then item="$1"; elif [ -z "$n" ]; then n="$1"
         else die "lane-create: unexpected argument '$1'"; fi; shift ;;
    esac
  done
  [ -n "$runfile" ] && [ -n "$item" ] && [ -n "$n" ] || die "usage: lane-create <parent_runfile> <item> <n> [--parallel N] [--max-tokens T] [--cheap]"
  # The lane NUMBER is an identity across the whole run (waves and re-run lanes included), not the
  # parallel count, so every caller takes 1..99 and a FRESH number (the table refusal below). Single-lane
  # mode is an EXPLICIT `--parallel 1` — never inferred from `par`, whose default is n.
  case "$n" in [1-9]|[1-9][0-9]) ;; *) die "lane-create: lane number must be 1..99 (got '$n')" ;; esac
  if [ -z "$par" ]; then
    case "$n" in [1-9]|10) par="$n" ;; *) die "lane-create: lane number $n needs an explicit --parallel N (the default N is the lane number)" ;; esac
  fi
  case "$par" in [1-9]|10) ;; *) die "lane-create: --parallel must be 1..10 (got '$par')" ;; esac
  case "$maxt" in ''|*[!0-9]*) [ -z "$maxt" ] || die "lane-create: --max-tokens must be a whole number" ;; esac
  case "$item" in /*|*..*) die "lane-create: item must be the canonical repo-relative path (got '$item')" ;; esac
  [ -f "$runfile" ] || die "lane-create: run file not found: $runfile"
  local rdir parent primary
  rdir="$(cd "$(dirname "$runfile")" && pwd -P)"; parent="$(basename "$runfile" .md)"
  case "$parent" in ''|*/*|.*|*-L[0-9]|*-L[0-9][0-9]) die "lane-create: bad parent run file name '$parent'" ;; esac
  [ "$(basename "$rdir")" = automate ] && [ "$(basename "$(dirname "$rdir")")" = .supervisor ] \
    || die "lane-create: run file must live in <primary>/.supervisor/automate/"
  primary="$(cd "$rdir/../.." && pwd -P)"
  # a held run starts no new lane (a new wave, or single-lane mode's next item): automate-hold.sh
  local hw
  if hw="$(bash "${LOOMWRIGHT_HOLD_CMD:-$HERE/automate-hold.sh}" check "$rdir/$parent.md" 2>/dev/null)" && [ -n "$hw" ]; then
    die "lane-create: refused — the run is held ($hw); nothing created — release it first (automate-hold.sh release)"
  fi
  [ "$(git -C "$primary" rev-parse --show-toplevel 2>/dev/null)" = "$primary" ] || die "lane-create: $primary is not a git checkout root"
  [ -f "$primary/$item" ] || die "lane-create: item not found in the primary: $item"
  local url; url="$(git -C "$primary" remote get-url origin 2>/dev/null)"
  [ -n "$url" ] || die "lane-create: refused — the primary has no origin remote"
  # The base comes from the ONE resolver (wave.sh _lanes_base_of) run in the PRIMARY: its
  # .supervisor/config.json `.base_branch` is the project's choice (the lane gets a copy below), and the
  # resolver owns the `remote set-head origin -a` attempt. Unresolved/invalid ⇒ the lane is refused with
  # the status token on stderr, before anything is created.
  local base
  if ! base="$(_lanes_base_of "$primary" 2>&1)"; then
    printf '%s\n' "$base" >&2
    echo "lane-create: refused — ${base%%$'\n'*} (the base branch of $primary)" >&2
    return 1
  fi
  local lane="L$n" lroot="$primary-lanes/$parent" C run_id="$parent-L$n" table="$rdir/$parent.lanes"
  C="$lroot/$lane"
  local spent=""
  # Every lane takes a FRESH number: one already in this run's table (live, removed or abandoned) is
  # refused — its run id, salvage, logs and `<run_id>-L<n>` metadata on the meta branch belong to an
  # earlier item, and reusing it would overwrite them. Nothing is created.
  if [ -f "$table" ] && awk -F'\t' -v l="$lane" '$1 == l { f = 1 } END { exit !f }' "$table" 2>/dev/null; then
    echo "lane-create: refused — lane $lane already used in this run (each lane takes a fresh number)" >&2
    return 1
  fi
  if [ "$single" = 1 ]; then
    # Whole-run token ceiling (owner decision 3): T bounds the RUN, not each lane.
    if [ -n "$maxt" ]; then
      if ! spent="$(_lanes_single_spent "$table" "$runfile")"; then
        echo "lane-create: refused — token_ceiling ledger_unreadable" >&2; return 1
      fi
      if [ "$spent" -ge "$((10#$maxt))" ]; then
        echo "lane-create: refused — token_ceiling total=$spent max=$((10#$maxt))" >&2; return 1
      fi
    fi
  fi
  # Per-PR mode (the automation profile's `wave: off`, N > 1 only): the run's mode is recorded ONCE, by its
  # first lane (an empty lane table), so a profile change never flips a run mid-way; a run with lanes and no
  # `wave_mode` line started before the key existed and stays `on`. Single-lane mode never reads it.
  # The read and the record run under the lane-table lock (the lock every lane-table writer takes), so two
  # concurrent first creates cannot both record: the second finds the line and only reads it.
  local perpr=0 wm=""
  if [ "$single" = 0 ] && [ "$par" -gt 1 ]; then
    _lt_lock "$table" || { echo "lane-create: refused — lane table lock busy (live holder): $table.lock" >&2; return 1; }
    wm="$(_lanes_wave_mode "$runfile")"
    if [ -z "$wm" ]; then
      if [ -s "$table" ] && awk -F'\t' '$1 ~ /^L[0-9][0-9]?$/ { f = 1 } END { exit !f }' "$table" 2>/dev/null; then wm=on
      else wm="$(_lanes_wave_mode_record "$runfile" "$primary")"; fi
    fi
    _lt_unlock "$table"
    [ "$wm" = off ] && perpr=1
  fi
  # The run's merge setting (_lanes_auto_merge, wave-mode.sh) — only for a lane that parks on its OWN PR
  # (single-lane or per-PR mode): `auto_merge: true` in lane.json routes its READY park through the trusted gate.
  local am=0
  if [ "$single" = 1 ] || [ "$perpr" = 1 ]; then am="$(_lanes_auto_merge "$runfile" "$primary")"; fi
  # the item another run of this checkout finished (its text unchanged since) or is building: no lane (elsewhere.sh)
  local ew; ew="$(bash "$HELPERS" queue-elsewhere "$runfile" --item "$item" --root "$primary" 2>/dev/null </dev/null | awk -F'\t' '$1 == "done" || $1 == "building" { print $5; exit }')"
  if [ -n "$ew" ]; then
    echo "lane-create: refused — $item: $ew; nothing created (queue-elsewhere $runfile --apply settles its row)" >&2; return 1
  fi
  # one item, one live lane — reserved under the lane-table lock before anything is created (see above)
  if ! _lanes_create_claim "$table" "$lane" "$item" "$runfile"; then
    echo "lane-create: refused — $LC_WHY" >&2; return 1
  fi
  if [ -e "$C" ]; then
    local sv; sv="$(_lanes_salvage "$C" "$lroot/salvage" "$lane-leftover")"
    _lanes_create_unclaim "$table" "$lane"
    echo "lane-create: refused — leftover lane directory $C (salvaged to ${sv:-<salvage failed>}); never reused" >&2
    return 1
  fi
  mkdir -p "$lroot" || { _lanes_create_unclaim "$table" "$lane"; die "lane-create: cannot create $lroot"; }
  _abort() { rm -rf "$C"; _lanes_create_unclaim "$table" "$lane"; echo "lane-create: aborted $lane — $1 (clone removed)" >&2; return 1; }
  git clone -q --local "$primary" "$C" 2>/dev/null || { _abort "clone failed"; return 1; }
  # origin = the primary's remote URL BEFORE any fetch; prune the refs the --local clone inherited.
  git -C "$C" remote set-url origin "$url" || { _abort "could not set origin"; return 1; }
  git -C "$C" fetch -q --prune origin 2>/dev/null || { _abort "fetch from origin failed"; return 1; }
  git -C "$C" for-each-ref --format='%(refname)' refs/remotes/origin | while IFS= read -r a; do
    git -C "$C" rev-parse -q --verify "$a" >/dev/null 2>&1 || git -C "$C" update-ref -d "$a" 2>/dev/null
  done
  # Not a base resolution (the base was resolved in the primary above): a --local clone inherits
  # refs/remotes/origin/HEAD pointing at the PRIMARY's current branch, so re-point it at the real
  # origin's HEAD — an in-lane resolve-base-branch.sh with no config would otherwise read that branch.
  git -C "$C" remote set-head origin -a >/dev/null 2>&1
  git -C "$C" checkout -q -B "$base" "origin/$base" 2>/dev/null || { _abort "base branch origin/$base not found"; return 1; }
  # metadata pull (always --branch); non-zero ⇒ abort the lane.
  local mb
  if ! mb="$(_lanes_meta_branch "$C")"; then _abort "metadata mode unknown"; return 1; fi
  if [ -n "$mb" ]; then
    bash "$META_SYNC" pull --branch "$mb" --root "$C" >/dev/null 2>&1 || { _abort "meta-sync pull --branch $mb failed"; return 1; }
  fi
  [ -f "$C/$item" ] || { _abort "item $item absent in the lane after the metadata pull"; return 1; }
  mkdir -p "$C/.supervisor/automate" "$C/.supervisor/inbox/questions" "$C/.supervisor/inbox/answers" || { _abort "cannot create .supervisor"; return 1; }
  local cf
  for cf in config.json notify-config.json; do
    if [ -f "$primary/.supervisor/$cf" ]; then cp -p "$primary/.supervisor/$cf" "$C/.supervisor/$cf" || { _abort "cannot copy $cf"; return 1; }; fi
  done
  local mt=null
  if [ -n "$maxt" ]; then
    if [ "$single" = 1 ]; then mt=$((10#$maxt - spent)); else mt=$((10#$maxt / par)); fi
  fi
  # Policy carry (parallel-automate/21 B5): `lane-policy.sh resolve` runs HERE, in the primary — the rules
  # stamp is keyed per clone, so a lane can never verify the project policy itself. Its report lines
  # (`lane-policy: project policy ignored — …`, `lane-policy: dropped …`) reach this command's stderr
  # verbatim. Anything but a non-empty answers object with a policy_sha (no policy, a usage error, an
  # unreadable result) carries `"policy": null` — the lane then relays every question as before.
  local pol pj=null ps=none
  pol="$(bash "$POLICY" resolve "$runfile" --root "$primary" </dev/null)" || pol=""
  if jq -e 'type == "object" and (.policy_sha | type) == "string" and (.answers | type) == "object"
      and (.answers | length) > 0' >/dev/null 2>&1 <<<"$pol"; then
    pj="$(jq -c . <<<"$pol")"; ps="$(jq -r '"\(.policy_sha[0:12]):\(.answers | length)"' <<<"$pol")"
  fi
  # `cheap: true` (only under --cheap; absent otherwise) is the lane's own record of the coordinator's cost
  # profile: every spawn of the lane (launch.sh) and its in-lane driver (automate-next-step.sh) read it, so
  # a lane resume keeps the profile without the coordinator re-passing it.
  # `auto_gates: false` (only when the parent run's `## Run Config` carries `auto_gates: off`; absent
  # otherwise, so every other lane.json is byte-identical) carries the run's off switch for the `auto` gate
  # tier into the lane, where `gate-auto.sh decide` reads it. The line match is gate-auto.sh's own
  # `_ga_runconfig_off` (`- auto_gates: <any value but on>` on its own line or as a ` | `-separated
  # field), kept in step.
  local ag=0
  awk '/^## / { sec = $0; next }
    sec == "## Run Config" && /^-[ \t]/ { n = split($0, fs, "|")
      for (i = 1; i <= n; i++) { x = fs[i]; if (i == 1) sub(/^-/, "", x); gsub(/^[ \t]+|[ \t]+$/, "", x)
        if (x ~ /^auto_gates:/) { sub(/^auto_gates:[ \t]*/, "", x); if (x != "on") f = 1 } } }
    END { exit !f }' "$runfile" 2>/dev/null && ag=1
  jq -n --arg lane "$lane" --arg run "$run_id" --arg parent "$parent" --arg primary "$primary" \
    --argjson parallel "$par" --argjson mt "$mt" --arg created "$(now_utc)" --argjson policy "$pj" \
    --argjson single "$single" --argjson cheap "$cheap" --argjson ag "$ag" --argjson perpr "$perpr" --argjson am "$am" \
    '{schema_version: 1, lane: $lane, run_id: $run, parent_run_id: $parent, primary: $primary,
      parallel: $parallel, max_tokens: $mt, created: $created, policy: $policy}
      + (if $single == 1 then {single_lane: true} else {} end)
      + (if $perpr == 1 then {per_pr: true} else {} end)
      + (if $am == 1 then {auto_merge: true} else {} end)
      + (if $cheap == 1 then {cheap: true} else {} end)
      + (if $ag == 1 then {auto_gates: false} else {} end)' > "$C/.supervisor/lane.json" \
    || { _abort "cannot write lane.json"; return 1; }
  printf -- '- [ ] %s\n' "$item" > "$C/.supervisor/lane-backlog.md" || { _abort "cannot write the backlog"; return 1; }
  _lanes_merge_hooks "$C/.claude/settings.local.json" "bash \"$PLUGIN_ROOT/scripts/automate-lanes.sh\" relay-hook" \
    || { _abort "cannot merge the relay hooks"; return 1; }
  local porc; porc="$(git -C "$C" status --porcelain 2>/dev/null)"
  [ -z "$porc" ] || { _abort "lane is not clean after setup: $(printf '%s' "$porc" | head -3 | tr '\n' ' ')"; return 1; }
  _lt_lock "$table" || { _abort "lane table lock busy (live holder): $table.lock"; return 1; }
  if [ ! -s "$table" ]; then
    { printf '%s\n' "$LT_HEADER"
      printf '# not carried into lanes: .claude/settings.local.json (relay hooks only), the rules stamp, Claude auto-memory\n'; } > "$table"
  fi
  # Re-check under the lock (the fresh-number refusal above ran unlocked): a row that appeared since is
  # never replaced.
  if awk -F'\t' -v l="$lane" '$1 == l { f = 1 } END { exit !f }' "$table" 2>/dev/null; then
    _lt_unlock "$table"; _abort "lane $lane already used in this run (each lane takes a fresh number)"; return 1
  fi
  printf '%s\t%s\t%s\t%s\t-\t-\t-\tcreated\t-\t-\n' "$lane" "$C" "$(_clean "$item")" "$run_id" >> "$table"
  _lanes_create_unclaim "$table" "$lane"   # the row now holds the item
  _lt_unlock "$table"
  _lanes_ov_index_write "$primary" "$parent" </dev/null   # D80 live-wave index (overlap.sh), fail-SAFE
  echo "lane-create: $lane $C run_id=$run_id item=$item meta=${mb:-off} policy=$ps$([ "$cheap" = 1 ] && printf ' cheap=on')$([ "$perpr" = 1 ] && printf ' wave=off')$([ "$am" = 1 ] && printf ' merge=auto')"
}

