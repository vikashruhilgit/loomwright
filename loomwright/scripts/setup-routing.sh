#!/usr/bin/env bash
# setup-routing.sh — deterministic engine for the `/setup providers` module: view, write and
# remove the per-seat provider routing a repo asks for (the `.routing` key of
# `<repo>/.supervisor/config.json`) and the user's per-repo consent for it (the
# `repos.<slug>.providers` array and the per-seat `repos.<slug>.write_grants.<seat>` arrays of the
# USER-SCOPE `~/.claude/loomwright/egress.json`).
# `setup-providers.sh` stays the check-only probe; this is the one writer.
#
# WHAT IT WRITES — and the whole list is two files:
#   <repo>/.supervisor/config.json   key `.routing` ONLY        (apply --seat / --seats /
#                                                               --on-unavailable, revoke --seat /
#                                                               --seats, remove)
#   ~/.claude/loomwright/egress.json keys `.repos.<slug>.providers` (apply --grant, revoke --grant,
#                                    remove) and `.repos.<slug>.write_grants` (apply --grant-write,
#                                    revoke --grant / --grant-write, remove) ONLY
#   Each is a jq merge or a jq `del`, never a rewrite from scratch, so every other key at every
#   level is preserved. Each rewrite of a pre-existing file makes one timestamped backup sibling
#   `<file>.backup.<ts>` first. No .gitignore write, no git ref write, no git history.
#
# CONSENT IS THE CALLER'S, NOT THIS SCRIPT'S. `--seat` only REQUESTS a route in the repo's own
# config (resolve-routing.sh treats that as `provider_not_granted` until a grant exists). `--grant`
# writes the user-scope grant, so the command layer (docs/command-parts/setup/providers.md) must
# run it only after an AskUserQuestion that names the provider and states what is sent to it.
# `--grant-write <seat>=<provider>` writes the per-seat WRITE grant a write seat also needs, after
# its own separate consent question. A seat write never writes a grant or a write grant; a grant
# write never writes a seat or a write grant; a write-grant write never writes a seat or a grant.
#
# WHICH PROVIDERS. A non-Claude provider named by --seat <read-seat> or --grant must have a row in
# `setup-providers.sh check` whose verdict is `usable for read-only seats` or `usable for write
# seats` (a write-seat-usable provider is also usable read-only); any other verdict, or no row, is
# REFUSED. A non-Claude provider named by --seat <write-seat> or --grant-write must read exactly
# `usable for write seats` (else REFUSED provider_not_write_usable; no row is provider_not_probed),
# AND this repo must not refuse routed edits: `adapters/providers/write-run.sh --check-repo` on the
# repo's git top level (the one home of that rule; asked once per run) must read `ok`, else REFUSED
# write_blocked_here naming its write_status and notes (a repo outside git, or no answer from the
# check, refuses too: a routed edit could not run there). Read seats and --grant never ask it.
# `claude` is always accepted as a seat value and needs (and takes) no grant. The seat ids are
# asked of `resolve-routing.sh seats` / `write-seats` and the provider list of the check — none is
# restated.
#
# SUBCOMMANDS
#   status [--json]
#       Read-only. `--json` prints the same reading as ONE JSON object for a host (the cockpit report
#       `routing-status`; shape in do_status_json's comment below). Without it: Prints the config path, the raw `.routing` cell, this repo's slug, its
#       user-scope grants (PROVIDER_GRANTS) and write grants (PROVIDER_WRITE_GRANTS), the providers
#       the repo merely requests (REPO_REQUESTED_PROVIDERS — informational, nothing grants from it),
#       and one line per read and write seat from `resolve-routing.sh seat <id>` (the resolution
#       every run will actually use). It does
#       NOT run the provider probe: the command layer renders `setup-providers.sh check` itself.
#   apply [--seat <id>=<provider>[:<model>]]... [--grant <provider>]... [--grant-write <write-seat>=<provider>]... [--on-unavailable <v>]
#       --seat   set `.routing.seats.<id>`; repeat the same id for an ordered preference list.
#       --grant  add the provider to this repo's `providers` grant (user scope).
#       --grant-write  add the provider to this repo's `write_grants.<write-seat>` (user scope).
#       --on-unavailable fallback_to_default|strict   set `.routing.on_unavailable`.
#       At least one of the four is required (else a usage error). Every refusal happens before
#       any write, so a refused apply writes nothing. Idempotent by byte-comparison: when the
#       document it would write equals the one on disk (in jq's normal form) it writes nothing
#       and makes no backup. This run asks `setup-providers.sh check --reuse` (once) when it
#       names a non-Claude provider: that re-probes every provider unless a fresh passing verdict
#       is reused under the reuse window (`setup-providers.sh` header §"VERDICT CACHE"), and each
#       reused verdict it names is shown as one `apply verdict: reused — …` line. A REFUSED
#       provider_not_usable / provider_not_write_usable line ends with the check's
#       `Downgraded: <column> — <raw reason>.` when the check printed one.
#   revoke [--seat <id>]... [--grant <p>]... [--grant-write <write-seat>=<p>]...
#       take back ONE thing, never everything: --seat deletes `.routing.seats.<id>` (back to the
#       default); --grant takes <p> out of this repo's `providers` grant AND every `write_grants`
#       list (a write seat needs both, so nothing of this repo is sent to <p> afterwards);
#       --grant-write takes <p> out of `write_grants.<write-seat>` only. Emptied lists and objects are
#       deleted. Needs no probe (taking consent back calls no provider). At least one is required.
#   remove
#       delete `.routing` from the repo config and this repo's `providers` grant and
#       `write_grants` — nothing else.
#       Each is backup-first and parse-gated; a target with nothing to remove is a no-op.
#
# HEADLINE LINES (the command layer relays them verbatim; one per target per run, prefixed with
# the subcommand and the target — `apply routing:`, `apply grant:`, `apply write grant:`,
# `remove routing:`, `remove grant:`, `revoke routing:`, `revoke grant:` — plus one
# `apply verdict: reused — <the check's reused: text>` per reused provider the run names)
#   applied (created <file>)   applied  (+ `  backup: <path>`)   removed  (+ `  backup: <path>`)
#   revoked (+ `  backup: <path>`)
#   no-op — <why>              REFUSED (<reason>) — <why>        ABORTED (<reason>) — <why>
#   REFUSED reasons: unknown_seat | invalid_route | invalid_on_unavailable | invalid_provider_name |
#                    invalid_model | provider_not_probed | provider_not_usable |
#                    provider_not_write_usable | write_blocked_here | claude_needs_no_grant |
#                    no_repo_slug
#   ABORTED reasons: jq_unavailable | config_unparseable | routing_unexpected_shape |
#                    egress_unparseable | egress_unexpected_shape | symlink | path_outside_repo |
#                    containment_unavailable | no_home | seat_list_unavailable | no_backup_name |
#                    backup_failed | write_failed
#   (symlink: `mv` would replace a link with a regular file, so a symlinked target is refused.
#   path_outside_repo: the REPO config's physical location is not under the repo — a committed
#   `.supervisor -> /elsewhere` — refused by contained-path-lib.sh, which is loaded from this
#   script's directory (containment_unavailable when it cannot be). The user-scope egress.json
#   keeps its leaf-only `symlink` check: it lives outside any repo on purpose.)
#
# FAIL-SAFE CONTRACT (mirrors setup-base-branch.sh): every REFUSED / ABORTED branch writes
# nothing, makes no backup, and exits 0. A malformed target (unparseable, or not exactly one JSON
# object) ABORTS and is never "repaired". Only a usage error (missing subcommand, unknown
# subcommand or flag, a flag on the wrong subcommand, a missing or empty value, a value holding a
# newline) exits 2. A value of the wrong SHAPE (`--seat` or `--grant-write` without `=`, an
# `--on-unavailable` other than the two words) is REFUSED (invalid_route / invalid_on_unavailable), exit 0: a host passes
# one owner-chosen value per cockpit action, and a bad one is that value's refusal, not a usage error.
#
# USAGE
#   setup-routing.sh status [--json] [--repo <dir>]
#   setup-routing.sh apply [--seat <id>=<p>[:<m>]]... [--seats <id>=<p>[:<m>],...] [--grant <p>]...
#                          [--grant-write <write-seat>=<p>]...
#                          [--on-unavailable <v>] [--repo <dir>]
#   setup-routing.sh revoke [--seat <id>]... [--seats <id>,...] [--grant <p>]... [--grant-write <write-seat>=<p>]... [--repo <dir>]
#   setup-routing.sh remove [--repo <dir>]
#     --repo <dir>   repository whose .supervisor/config.json (and slug) is used (default: the git
#                    top-level of the current directory, else the current directory)
#
# Portability: bash 3.2 / BSD userland safe. jq is `command -v`-guarded and probed functionally.

set -uo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
ROUTING_RESOLVER="$script_dir/resolve-routing.sh"
EGRESS_RESOLVER="$script_dir/resolve-egress-config.sh"
PROBE="$script_dir/setup-providers.sh"
WRITE_RUN="$script_dir/adapters/providers/write-run.sh"
ME="setup-routing"
NL=$'\n'
TAB=$'\t'

# Return convention of apply_*/remove_* below: status 1 = "this target was written" (so a caller
# prints the verify block); status 0 = nothing was written (no-op, REFUSED or ABORTED).

usage_die() {
  printf '%s: usage error: %s\n' "$ME" "$1" >&2
  printf '%s: usage: setup-routing.sh status [--json] | apply [--seat <id>=<p>[:<m>]]... [--seats <id>=<p>[:<m>],...] [--grant <p>]... [--grant-write <write-seat>=<p>]... [--on-unavailable <v>] | revoke [--seat <id>]... [--seats <id>,...] [--grant <p>]... [--grant-write <write-seat>=<p>]... | remove [--repo <dir>]\n' "$ME" >&2
  exit 2
}

SUBCMD="${1:-}"
[ $# -gt 0 ] && shift
SEAT_ARGS=""
GRANT_ARGS=""
WGRANT_ARGS=""
ON_UNAV=""
JSON=0
REPO=""
REPO_GIVEN=0

case "$SUBCMD" in
  status|apply|revoke|remove) ;;
  -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  '') usage_die "missing subcommand" ;;
  *) usage_die "unknown subcommand: $SUBCMD" ;;
esac

while [ $# -gt 0 ]; do
  case "$1" in
    --repo) [ $# -ge 2 ] || usage_die "--repo needs a value"; REPO="$2"; REPO_GIVEN=1; shift 2 ;;
    --seat)
      case "$SUBCMD" in apply|revoke) ;; *) usage_die "--seat is only valid for apply and revoke" ;; esac
      [ $# -ge 2 ] || usage_die "--seat needs a value"
      case "$2" in *"$NL"*) usage_die "--seat value contains a newline" ;; esac
      [ -n "$2" ] || usage_die "--seat needs a value"
      # The value's SHAPE (`<id>=<p>[:<m>]` for apply, a bare id for revoke) is checked with the other
      # values in validation: a malformed value is a REFUSED headline (exit 0, nothing written), so a
      # host passing one owner-chosen value gets a refusal, not a usage error.
      SEAT_ARGS="${SEAT_ARGS}${2}${NL}"
      shift 2 ;;
    --seats)
      # Several --seat values in one word, comma separated, so a host saving many seats runs ONE apply
      # (and so one provider check) instead of one per seat. Each item is checked exactly as a --seat
      # value. An empty item (a leading, trailing or doubled comma) becomes the value `,`, which every
      # shape check REFUSES (invalid_route for apply, unknown_seat for revoke): never silently skipped.
      case "$SUBCMD" in apply|revoke) ;; *) usage_die "--seats is only valid for apply and revoke" ;; esac
      [ $# -ge 2 ] || usage_die "--seats needs a value"
      case "$2" in *"$NL"*) usage_die "--seats value contains a newline" ;; esac
      [ -n "$2" ] || usage_die "--seats needs a value"
      _rest="$2,"
      while [ -n "$_rest" ]; do
        _item="${_rest%%,*}"; _rest="${_rest#*,}"
        [ -n "$_item" ] || _item=","
        SEAT_ARGS="${SEAT_ARGS}${_item}${NL}"
      done
      shift 2 ;;
    --json)
      [ "$SUBCMD" = status ] || usage_die "--json is only valid for status"
      JSON=1
      shift ;;
    --grant)
      case "$SUBCMD" in apply|revoke) ;; *) usage_die "--grant is only valid for apply and revoke" ;; esac
      [ $# -ge 2 ] || usage_die "--grant needs a provider name"
      case "$2" in *"$NL"*) usage_die "--grant value contains a newline" ;; esac
      [ -n "$2" ] || usage_die "--grant needs a provider name"
      GRANT_ARGS="${GRANT_ARGS}${2}${NL}"
      shift 2 ;;
    --grant-write)
      case "$SUBCMD" in apply|revoke) ;; *) usage_die "--grant-write is only valid for apply and revoke" ;; esac
      [ $# -ge 2 ] || usage_die "--grant-write needs <write-seat>=<provider>"
      case "$2" in *"$NL"*) usage_die "--grant-write value contains a newline" ;; esac
      [ -n "$2" ] || usage_die "--grant-write needs <write-seat>=<provider>"
      WGRANT_ARGS="${WGRANT_ARGS}${2}${NL}"
      shift 2 ;;
    --on-unavailable)
      [ "$SUBCMD" = apply ] || usage_die "--on-unavailable is only valid for apply"
      [ $# -ge 2 ] || usage_die "--on-unavailable needs fallback_to_default or strict"
      case "$2" in *"$NL"*) usage_die "--on-unavailable value contains a newline" ;; esac
      [ -n "$2" ] || usage_die "--on-unavailable needs fallback_to_default or strict"
      ON_UNAV="$2"
      shift 2 ;;
    *) usage_die "unknown argument: $1" ;;
  esac
done
if [ "$SUBCMD" = apply ] && [ -z "$SEAT_ARGS" ] && [ -z "$GRANT_ARGS" ] && [ -z "$WGRANT_ARGS" ] && [ -z "$ON_UNAV" ]; then
  usage_die "apply needs at least one of --seat, --grant, --grant-write, --on-unavailable"
fi
if [ "$SUBCMD" = revoke ] && [ -z "$SEAT_ARGS" ] && [ -z "$GRANT_ARGS" ] && [ -z "$WGRANT_ARGS" ]; then
  usage_die "revoke needs at least one of --seat, --grant, --grant-write"
fi

if [ "$REPO_GIVEN" -eq 1 ]; then
  { [ -n "$REPO" ] && [ -d "$REPO" ]; } || usage_die "--repo '$REPO' is not a directory"
  REPO="$(cd "$REPO" && pwd)"
else
  REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || REPO=""
  [ -n "$REPO" ] || REPO="$(pwd)"
fi
CFG="$REPO/.supervisor/config.json"
EGRESS="${HOME:-}/.claude/loomwright/egress.json"

# jq PRESENCE is not jq FUNCTION — probe it, and treat broken exactly like absent.
jq_works() {
  command -v jq >/dev/null 2>&1 || return 1
  printf '{}' | jq -e . >/dev/null 2>&1
}

# file_is_object <file> — the WHOLE file parses as exactly one JSON object (slurped, so trailing
# junk or a second document is refused).
file_is_object() {
  jq -se 'length == 1 and (.[0] | type) == "object"' "$1" >/dev/null 2>&1
}

# backup_path <file> — a `<file>.backup.<ts>` sibling that does not exist yet; pid- then
# counter-suffixed on a same-second collision; EMPTY (status 1) when every name is taken, so a
# caller aborts rather than overwrite an earlier backup.
backup_path() {
  local base cand i
  base="$1.backup.$(date +%Y%m%d-%H%M%S 2>/dev/null || echo unknown)"
  [ ! -e "$base" ] && { printf '%s' "$base"; return 0; }
  cand="$base.p$$"
  [ ! -e "$cand" ] && { printf '%s' "$cand"; return 0; }
  i=1
  while [ "$i" -le 50 ]; do
    cand="$base.p$$.$i"
    [ ! -e "$cand" ] && { printf '%s' "$cand"; return 0; }
    i=$((i + 1))
  done
  return 1
}

# stage_and_replace <label> <file> <doc> — parse-gate the composed document, stage it beside the
# target and atomically replace. Prints the ABORTED headline (returning 1) on any failure.
stage_and_replace() {
  local label="$1" file="$2" doc="$3" tmp tmp_failed=""
  if ! printf '%s' "$doc" | jq -se 'length == 1 and (.[0] | type) == "object"' >/dev/null 2>&1; then
    echo "$label: ABORTED (write_failed) — the composed document is not a JSON object; $file is unchanged."
    return 1
  fi
  tmp="$file.tmp.$$"
  # Keep the target's mode across the replace: stage over a `cp -p` copy of it (truncating keeps the
  # mode), so a 0600 egress.json never comes back 0644. A new egress.json is created owner-only.
  if [ -e "$file" ]; then
    cp -p "$file" "$tmp" 2>/dev/null || tmp_failed=1
  elif [ "$file" = "$EGRESS" ]; then
    ( umask 077 && : > "$tmp" ) 2>/dev/null || tmp_failed=1
  fi
  if [ -n "$tmp_failed" ] || ! printf '%s\n' "$doc" > "$tmp" 2>/dev/null || ! mv "$tmp" "$file" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null
    echo "$label: ABORTED (write_failed) — could not replace $file; it is unchanged."
    return 1
  fi
  return 0
}

# write_backed_up <label> <file> <doc> — backup, then stage_and_replace. Sets BACKUP_WRITTEN.
write_backed_up() {
  local label="$1" file="$2" doc="$3" backup
  backup="$(backup_path "$file")" || {
    echo "$label: ABORTED (no_backup_name) — every candidate backup name for $file is taken; nothing was written."
    return 1
  }
  cp -p "$file" "$backup" 2>/dev/null || {
    echo "$label: ABORTED (backup_failed) — could not back up $file; refusing to rewrite it unbacked-up. Nothing was written."
    return 1
  }
  if ! stage_and_replace "$label" "$file" "$doc"; then
    rm -f "$backup" 2>/dev/null
    return 1
  fi
  BACKUP_WRITTEN="$backup"
  return 0
}

# create_new <label> <file> <doc> — the target does not exist yet: make its directory and write it.
create_new() {
  local label="$1" file="$2" doc="$3"
  mkdir -p "$(dirname "$file")" 2>/dev/null || {
    echo "$label: ABORTED (write_failed) — could not create $(dirname "$file"); nothing was written."
    return 1
  }
  stage_and_replace "$label" "$file" "$doc"
}

refuse_symlink() { # refuse_symlink <label> <file>
  [ -L "$2" ] || return 0
  echo "$1: ABORTED (symlink) — $2 is a symlink; edit its target by hand. Nothing was written."
  return 1
}

# refuse_cfg <label> — the repo-scope twin of refuse_symlink: return 1 (headline printed) when $CFG
# is a symlink or its physical location is outside $REPO. The library loads lazily, from the
# executed script's directory; one that cannot load refuses (fail CLOSED).
refuse_cfg() {
  # shellcheck source=contained-path-lib.sh
  . "$script_dir/contained-path-lib.sh" 2>/dev/null || {
    echo "$1: ABORTED (containment_unavailable) — contained-path-lib.sh could not be loaded, so $CFG cannot be checked. Nothing was written."
    return 1
  }
  cpl_check_write "$1" "$CFG" "$REPO" symlink
}

# repo_slug — this repo's key in the user-scope file, exactly as resolve-egress-config.sh derives it.
repo_slug() {
  ( cd "$REPO" 2>/dev/null && bash "$EGRESS_RESOLVER" 2>/dev/null ) | sed -n 's/^REPO_SLUG=//p' | head -n 1
}

# egress_key <name> — one KEY=VALUE line's value from the resolver, run from the repo.
egress_key() {
  ( cd "$REPO" 2>/dev/null && bash "$EGRESS_RESOLVER" 2>/dev/null ) | sed -n "s/^$1=//p" | head -n 1
}

# routing_cell — the raw `.routing` value as a status cell.
routing_cell() {
  if [ ! -f "$CFG" ]; then printf 'absent (no config.json)'; return 0; fi
  if ! jq_works; then printf 'not probed (jq unavailable or non-functional)'; return 0; fi
  if ! file_is_object "$CFG"; then printf 'UNPARSEABLE (not exactly one JSON object) — apply/remove would ABORT'; return 0; fi
  jq -c 'if has("routing") | not then "absent" else .routing end' "$CFG" 2>/dev/null
}

do_status() {
  local slug grants wgrants requested id line
  echo "== providers routing =="
  echo "config: $CFG"
  echo "config .routing: $(routing_cell)"
  slug="$(egress_key REPO_SLUG)"
  grants="$(egress_key PROVIDER_GRANTS)"
  wgrants="$(egress_key PROVIDER_WRITE_GRANTS)"
  requested="$(egress_key REPO_REQUESTED_PROVIDERS)"
  echo "repo slug: ${slug:-(none — not inside a git repo)}"
  echo "user-scope file: $EGRESS"
  echo "grants (user scope, this repo): ${grants:-(none)}"
  echo "write grants (user scope, this repo, <seat>:<provider>): ${wgrants:-(none)}"
  echo "requested by this repo's config (informational — nothing grants from it): ${requested:-(none)}"
  echo "resolved seats (resolve-routing.sh):"
  if [ ! -r "$ROUTING_RESOLVER" ]; then
    echo "  (resolve-routing.sh not found at $ROUTING_RESOLVER)"
    return 0
  fi
  { bash "$ROUTING_RESOLVER" seats 2>/dev/null; bash "$ROUTING_RESOLVER" write-seats 2>/dev/null; } | while IFS= read -r line; do
    id="${line%% *}"
    [ -n "$id" ] || continue
    bash "$ROUTING_RESOLVER" seat "$id" --repo "$REPO" 2>/dev/null | awk -F= -v id="$id" '
      $1 == "PROVIDER" { p = substr($0, 10) } $1 == "MODEL" { m = substr($0, 7) }
      $1 == "SOURCE" { s = substr($0, 8) } $1 == "REASON" { r = substr($0, 8) }
      END { printf "  %s: provider=%s model=%s source=%s reason=%s\n", id, p, m, s, r }'
  done
}

# ---- provider verdicts (apply only) ------------------------------------------------------
VERDICTS=""
VERDICT_NOTES=""
VERDICTS_LOADED=0
REUSE_SHOWN=" "
load_verdicts() {
  [ "$VERDICTS_LOADED" -eq 0 ] || return 0
  VERDICTS_LOADED=1
  # Rows start at column 0 and end `=> <verdict>`; the label is `<name>` or `<name> (<cli>)`.
  # A row's indented `downgraded:` / `reused:` note lines follow it (setup-providers.sh header
  # §"NOTE LINES"); every other indented line is ignored. Kinds: V verdict, D downgrade, R reuse.
  VERDICTS="$(bash "$PROBE" check --reuse 2>/dev/null </dev/null | awk '
    /^[^[:space:]]/ && index($0, " => ") {
      v = $0; sub(/^.* => /, "", v)
      n = $0; sub(/:.*/, "", n); sub(/ .*/, "", n)
      print "V\t" n "\t" v
      cur = n
      next
    }
    /^[^[:space:]]/ || /^$/ { cur = ""; next }
    cur != "" && index($0, "    downgraded: ") == 1 { print "D\t" cur "\t" substr($0, 17) }
    cur != "" && index($0, "    reused: ") == 1 { print "R\t" cur "\t" substr($0, 13) }')"
  VERDICT_NOTES="$(awk -F'\t' '$1 != "V"' <<<"$VERDICTS")"
  VERDICTS="$(awk -F'\t' '$1 == "V" { print $2 "\t" $3 }' <<<"$VERDICTS")"
}

verdict_of() {
  awk -F'\t' -v n="$1" '$1 == n { print $2; exit }' <<<"$VERDICTS"
}

# note_of <kind D|R> <name> — the check's downgraded: / reused: text for <name>, or nothing.
note_of() {
  awk -F'\t' -v k="$1" -v n="$2" '$1 == k && $2 == n { print $3; exit }' <<<"$VERDICT_NOTES"
}

# downgrade_suffix <name> — ` Downgraded: <column> — <raw reason>.` from the check, or nothing.
downgrade_suffix() {
  local d
  d="$(note_of D "$1")"
  [ -z "$d" ] || printf ' Downgraded: %s.' "$d"
}

# show_reuse <name> — once per run, the headline saying the check reused <name>'s verdict.
show_reuse() {
  local r
  case "$REUSE_SHOWN" in *" $1 "*) return 0 ;; esac
  REUSE_SHOWN="$REUSE_SHOWN$1 "
  r="$(note_of R "$1")"
  [ -z "$r" ] || echo "apply verdict: reused — $r"
}

# provider_usable <label> <name> — 0 when the check marks <name> usable for read-only or write seats.
provider_usable() {
  local v
  load_verdicts
  v="$(verdict_of "$2")"
  show_reuse "$2"
  case "$v" in
    "usable for read-only seats"|"usable for write seats") return 0 ;;
    "")
      echo "$1: REFUSED (provider_not_probed) — '$2' has no row in \`setup-providers.sh check\`; nothing was written."
      return 1 ;;
    *)
      echo "$1: REFUSED (provider_not_usable) — \`setup-providers.sh check\` reports '$2' as: $v. Only a provider marked 'usable for read-only seats' or 'usable for write seats' can be routed to; nothing was written.$(downgrade_suffix "$2")"
      return 1 ;;
  esac
}

# provider_write_usable <label> <name> <write-seat> — 0 only when the SAME check (one probe per
# run, load_verdicts) marks <name> exactly `usable for write seats`.
provider_write_usable() {
  local v
  load_verdicts
  v="$(verdict_of "$2")"
  show_reuse "$2"
  case "$v" in
    "usable for write seats") repo_write_ok "$1" "$3" ;;
    "")
      echo "$1: REFUSED (provider_not_probed) — '$2' has no row in \`setup-providers.sh check\`; nothing was written."
      return 1 ;;
    *)
      echo "$1: REFUSED (provider_not_write_usable) — \`setup-providers.sh check\` reports '$2' as: $v. Write seat '$3' takes only a provider marked exactly 'usable for write seats'; nothing was written.$(downgrade_suffix "$2")"
      return 1 ;;
  esac
}

# repo_write_ok <label> <write-seat> — 0 when `write-run.sh --check-repo` reads `ok` on this repo's
# git top level (asked once per run); else prints REFUSED (write_blocked_here) and returns 1. The
# repo-settings rule itself lives in write-run.sh only.
REPO_CHECK=""
REPO_CHECK_LOADED=0
repo_write_ok() {
  local top out st notes
  if [ "$REPO_CHECK_LOADED" -eq 0 ]; then
    REPO_CHECK_LOADED=1
    top="$(git -C "$REPO" rev-parse --show-toplevel 2>/dev/null)" || top=""
    if [ -z "$top" ]; then
      REPO_CHECK="not checked: $REPO is not inside a git repository, so a routed edit cannot run there"
    elif [ ! -r "$WRITE_RUN" ]; then
      REPO_CHECK="not checked: write-run.sh is missing at $WRITE_RUN"
    else
      out="$(bash "$WRITE_RUN" --check-repo --worktree "$top" 2>/dev/null </dev/null | head -n 1)"
      st="$(printf '%s' "$out" | sed -n 's/^{"repo_check":"\([a-z_]*\)".*/\1/p')"
      notes="$(printf '%s' "$out" | jq -r '.notes // empty' 2>/dev/null)" || notes=""
      case "$st" in
        ok) REPO_CHECK="ok" ;;
        "") REPO_CHECK="not checked: write-run.sh --check-repo gave no answer for $top" ;;
        *) REPO_CHECK="$st: ${notes:-(no notes)}" ;;
      esac
    fi
  fi
  [ "$REPO_CHECK" = "ok" ] && return 0
  echo "$1: REFUSED (write_blocked_here) — $REPO_CHECK. Write seat '$2' would refuse every routed edit in this repo; nothing was written."
  return 1
}

# ---- apply -------------------------------------------------------------------------------
PAIRS=""          # "<seat>\t<provider>[:<model>]" lines, validated
GRANT_LIST=""     # validated provider names, one per line
WGRANT_PAIRS=""   # "<write-seat>\t<provider>" lines, validated

validate_apply_args() {
  local seat_ids write_ids entry sid val prov model g
  seat_ids=""
  write_ids=""
  if [ -n "$SEAT_ARGS" ] || [ -n "$WGRANT_ARGS" ]; then
    if [ -r "$ROUTING_RESOLVER" ]; then
      seat_ids=" $(bash "$ROUTING_RESOLVER" seats 2>/dev/null | awk '{printf "%s ", $1}')"
      write_ids=" $(bash "$ROUTING_RESOLVER" write-seats 2>/dev/null | awk '{printf "%s ", $1}')"
    fi
    if [ -z "${seat_ids# }" ] || [ -z "${write_ids# }" ]; then
      echo "apply: ABORTED (seat_list_unavailable) — \`resolve-routing.sh seats\` or \`write-seats\` printed nothing; nothing was written."
      return 1
    fi
  fi
  case "$ON_UNAV" in
    ""|fallback_to_default|strict) ;;
    *) echo "apply: REFUSED (invalid_on_unavailable) — '$ON_UNAV' is not fallback_to_default or strict; nothing was written."; return 1 ;;
  esac
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    case "$entry" in
      ?*=?*) ;;
      *) echo "apply: REFUSED (invalid_route) — '$entry' is not <seat>=<provider>[:<model>]; nothing was written."; return 1 ;;
    esac
    sid="${entry%%=*}"
    val="${entry#*=}"
    case "$sid" in
      ""|*[!a-z0-9_]*) echo "apply: REFUSED (unknown_seat) — '$sid' is not a seat id (see \`resolve-routing.sh seats\`); nothing was written."; return 1 ;;
    esac
    case "$seat_ids$write_ids" in
      *" $sid "*) ;;
      *) echo "apply: REFUSED (unknown_seat) — '$sid' is not a seat id (see \`resolve-routing.sh seats\` and \`write-seats\`); nothing was written."; return 1 ;;
    esac
    prov="${val%%:*}"
    model=""
    case "$val" in *:*) model="${val#*:}" ;; esac
    case "$prov" in
      ""|*[!A-Za-z0-9_-]*) echo "apply: REFUSED (invalid_provider_name) — '$prov' must match [A-Za-z0-9_-]+; nothing was written."; return 1 ;;
    esac
    case "$model" in
      *[!A-Za-z0-9._/@+:-]*) echo "apply: REFUSED (invalid_model) — '$model' has a character outside [A-Za-z0-9._/@+:-]; nothing was written."; return 1 ;;
    esac
    if [ "$prov" != claude ]; then
      case "$write_ids" in
        *" $sid "*) provider_write_usable apply "$prov" "$sid" || return 1 ;;
        *) provider_usable apply "$prov" || return 1 ;;
      esac
    fi
    PAIRS="${PAIRS}${sid}${TAB}${val}${NL}"
  done <<EOF
$SEAT_ARGS
EOF
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    case "$entry" in
      ?*=?*) ;;
      *) echo "apply: REFUSED (invalid_route) — '$entry' is not <write-seat>=<provider>; nothing was written."; return 1 ;;
    esac
    sid="${entry%%=*}"
    prov="${entry#*=}"
    case "$sid" in
      ""|*[!a-z0-9_]*) echo "apply: REFUSED (unknown_seat) — '$sid' is not a write seat id (see \`resolve-routing.sh write-seats\`); nothing was written."; return 1 ;;
    esac
    case "$write_ids" in
      *" $sid "*) ;;
      *) echo "apply: REFUSED (unknown_seat) — '$sid' is not a write seat id (see \`resolve-routing.sh write-seats\`); nothing was written."; return 1 ;;
    esac
    case "$prov" in
      ""|*[!A-Za-z0-9_-]*) echo "apply: REFUSED (invalid_provider_name) — '$prov' must match [A-Za-z0-9_-]+ (a write grant names a provider, never a model); nothing was written."; return 1 ;;
    esac
    if [ "$prov" = claude ]; then
      echo "apply: REFUSED (claude_needs_no_grant) — claude never needs a grant or a write grant; nothing was written."
      return 1
    fi
    provider_write_usable apply "$prov" "$sid" || return 1
    WGRANT_PAIRS="${WGRANT_PAIRS}${sid}${TAB}${prov}${NL}"
  done <<EOF
$WGRANT_ARGS
EOF
  while IFS= read -r g; do
    [ -n "$g" ] || continue
    case "$g" in
      *[!A-Za-z0-9_-]*) echo "apply: REFUSED (invalid_provider_name) — '$g' must match [A-Za-z0-9_-]+; nothing was written."; return 1 ;;
    esac
    if [ "$g" = claude ]; then
      echo "apply: REFUSED (claude_needs_no_grant) — claude never needs a grant; nothing was written."
      return 1
    fi
    provider_usable apply "$g" || return 1
    GRANT_LIST="${GRANT_LIST}${g}${NL}"
  done <<EOF
$GRANT_ARGS
EOF
  return 0
}

apply_routing() {
  local label="apply routing" seats_json proposed current
  if ! jq_works; then
    echo "$label: ABORTED (jq_unavailable) — jq is unavailable or non-functional; nothing was written."
    return 0
  fi
  refuse_cfg "$label" || return 0
  seats_json="$(printf '%s' "$PAIRS" | jq -Rn '
    reduce (inputs | select(length > 0) | split("\t")) as $p ({};
      (.[$p[0]] // []) as $a
      | .[$p[0]] = (if ($a | index($p[1])) != null then $a else $a + [$p[1]] end))
    | map_values(if length == 1 then .[0] else . end)' 2>/dev/null)"
  [ -n "$seats_json" ] || seats_json="{}"
  # shellcheck disable=SC2016
  local filter='.routing = ((.routing // {})
      | (if ($seats | length) > 0 then .seats = ((.seats // {}) + $seats) else . end)
      | (if $ou != "" then .on_unavailable = $ou else . end))'
  if [ ! -f "$CFG" ]; then
    proposed="$(printf '{}' | jq --argjson seats "$seats_json" --arg ou "$ON_UNAV" "$filter" 2>/dev/null)"
    create_new "$label" "$CFG" "$proposed" || return 0
    echo "$label: applied (created $CFG)"
    return 1   # signals "wrote something" to the caller
  fi
  if ! file_is_object "$CFG"; then
    echo "$label: ABORTED (config_unparseable) — $CFG is not exactly one JSON object. Nothing was written and no backup was made; fix it by hand first."
    return 0
  fi
  if ! jq -e '(.routing // {}) | type == "object" and ((.seats // {}) | type == "object")' "$CFG" >/dev/null 2>&1; then
    echo "$label: ABORTED (routing_unexpected_shape) — .routing (or .routing.seats) in $CFG is not an object. Nothing was written; fix it by hand first."
    return 0
  fi
  proposed="$(jq --argjson seats "$seats_json" --arg ou "$ON_UNAV" "$filter" "$CFG" 2>/dev/null)"
  current="$(jq . "$CFG" 2>/dev/null)"
  if [ -z "$proposed" ]; then
    echo "$label: ABORTED (write_failed) — could not compose the merged document; nothing was written."
    return 0
  fi
  if [ "$proposed" = "$current" ]; then
    echo "$label: no-op — already configured ($CFG already holds this routing); nothing was written."
    return 0
  fi
  BACKUP_WRITTEN=""
  write_backed_up "$label" "$CFG" "$proposed" || return 0
  echo "$label: applied"
  echo "  backup: $BACKUP_WRITTEN"
  return 1
}

apply_grant() {
  local label="apply grant" slug names_json proposed current
  if ! jq_works; then
    echo "$label: ABORTED (jq_unavailable) — jq is unavailable or non-functional; nothing was written."
    return 0
  fi
  if [ -z "${HOME:-}" ]; then
    echo "$label: ABORTED (no_home) — HOME is unset, so the user-scope file cannot be located; nothing was written."
    return 0
  fi
  slug="$(repo_slug)"
  if [ -z "$slug" ]; then
    echo "$label: REFUSED (no_repo_slug) — $REPO is not inside a git repository, so there is no slug to key the grant by; nothing was written."
    return 0
  fi
  refuse_symlink "$label" "$EGRESS" || return 0
  names_json="$(printf '%s' "$GRANT_LIST" | jq -Rn '[inputs | select(length > 0)] | unique' 2>/dev/null)"
  [ -n "$names_json" ] || names_json="[]"
  # shellcheck disable=SC2016
  local filter='.schema_version = (.schema_version // 1)
      | .repos = (.repos // {})
      | .repos[$s].providers = ((.repos[$s].providers // []) as $cur | $cur + ($g - $cur))'
  if [ ! -f "$EGRESS" ]; then
    proposed="$(printf '{}' | jq --arg s "$slug" --argjson g "$names_json" "$filter" 2>/dev/null)"
    create_new "$label" "$EGRESS" "$proposed" || return 0
    echo "$label: applied (created $EGRESS) — granted for $slug: $(printf '%s' "$GRANT_LIST" | tr '\n' ' ')"
    return 1
  fi
  if ! file_is_object "$EGRESS"; then
    echo "$label: ABORTED (egress_unparseable) — $EGRESS is not exactly one JSON object. Nothing was written and no backup was made; fix it by hand first."
    return 0
  fi
  if ! jq -e --arg s "$slug" '((.repos // {}) | type == "object") and (((.repos // {})[$s] // {}) | type == "object") and ((((.repos // {})[$s] // {}).providers // []) | type == "array")' "$EGRESS" >/dev/null 2>&1; then
    echo "$label: ABORTED (egress_unexpected_shape) — .repos, .repos[\"$slug\"] or its .providers in $EGRESS has the wrong type. Nothing was written; fix it by hand first."
    return 0
  fi
  proposed="$(jq --arg s "$slug" --argjson g "$names_json" "$filter" "$EGRESS" 2>/dev/null)"
  current="$(jq . "$EGRESS" 2>/dev/null)"
  if [ -z "$proposed" ]; then
    echo "$label: ABORTED (write_failed) — could not compose the merged document; nothing was written."
    return 0
  fi
  if [ "$proposed" = "$current" ]; then
    echo "$label: no-op — already granted ($EGRESS already lists these providers for $slug); nothing was written."
    return 0
  fi
  BACKUP_WRITTEN=""
  write_backed_up "$label" "$EGRESS" "$proposed" || return 0
  echo "$label: applied — granted for $slug: $(printf '%s' "$GRANT_LIST" | tr '\n' ' ')"
  echo "  backup: $BACKUP_WRITTEN"
  return 1
}

# apply_write_grant — merge WGRANT_PAIRS into `.repos.<slug>.write_grants.<seat>` arrays (append,
# existing order kept). Writes that key ONLY: never `.providers`, never the repo config.
apply_write_grant() {
  local label="apply write grant" slug wg_json proposed current
  if ! jq_works; then
    echo "$label: ABORTED (jq_unavailable) — jq is unavailable or non-functional; nothing was written."
    return 0
  fi
  if [ -z "${HOME:-}" ]; then
    echo "$label: ABORTED (no_home) — HOME is unset, so the user-scope file cannot be located; nothing was written."
    return 0
  fi
  slug="$(repo_slug)"
  if [ -z "$slug" ]; then
    echo "$label: REFUSED (no_repo_slug) — $REPO is not inside a git repository, so there is no slug to key the write grant by; nothing was written."
    return 0
  fi
  refuse_symlink "$label" "$EGRESS" || return 0
  wg_json="$(printf '%s' "$WGRANT_PAIRS" | jq -Rn '
    reduce (inputs | select(length > 0) | split("\t")) as $p ({};
      (.[$p[0]] // []) as $a
      | .[$p[0]] = (if ($a | index($p[1])) != null then $a else $a + [$p[1]] end))' 2>/dev/null)"
  [ -n "$wg_json" ] || wg_json="{}"
  # shellcheck disable=SC2016
  local filter='.schema_version = (.schema_version // 1)
      | .repos = (.repos // {})
      | .repos[$s].write_grants = (reduce ($w | to_entries[]) as $e ((.repos[$s].write_grants // {});
          .[$e.key] = ((.[$e.key] // []) as $cur | $cur + ($e.value - $cur))))'
  if [ ! -f "$EGRESS" ]; then
    proposed="$(printf '{}' | jq --arg s "$slug" --argjson w "$wg_json" "$filter" 2>/dev/null)"
    create_new "$label" "$EGRESS" "$proposed" || return 0
    echo "$label: applied (created $EGRESS) — write-granted for $slug: $(printf '%s' "$WGRANT_PAIRS" | tr '\t\n' ': ')"
    return 1
  fi
  if ! file_is_object "$EGRESS"; then
    echo "$label: ABORTED (egress_unparseable) — $EGRESS is not exactly one JSON object. Nothing was written and no backup was made; fix it by hand first."
    return 0
  fi
  if ! jq -e --arg s "$slug" '((.repos // {}) | type == "object") and (((.repos // {})[$s] // {}) | type == "object")
      and ((((.repos // {})[$s] // {}).write_grants // {}) | type == "object" and all(.[]; type == "array"))' "$EGRESS" >/dev/null 2>&1; then
    echo "$label: ABORTED (egress_unexpected_shape) — .repos, .repos[\"$slug\"], its .write_grants or a seat's array in $EGRESS has the wrong type. Nothing was written; fix it by hand first."
    return 0
  fi
  proposed="$(jq --arg s "$slug" --argjson w "$wg_json" "$filter" "$EGRESS" 2>/dev/null)"
  current="$(jq . "$EGRESS" 2>/dev/null)"
  if [ -z "$proposed" ]; then
    echo "$label: ABORTED (write_failed) — could not compose the merged document; nothing was written."
    return 0
  fi
  if [ "$proposed" = "$current" ]; then
    echo "$label: no-op — already write-granted ($EGRESS already holds these write grants for $slug); nothing was written."
    return 0
  fi
  BACKUP_WRITTEN=""
  write_backed_up "$label" "$EGRESS" "$proposed" || return 0
  echo "$label: applied — write-granted for $slug: $(printf '%s' "$WGRANT_PAIRS" | tr '\t\n' ': ')"
  echo "  backup: $BACKUP_WRITTEN"
  return 1
}

do_apply() {
  local wrote=0
  validate_apply_args || return 0
  if [ -n "$PAIRS" ] || [ -n "$ON_UNAV" ]; then
    apply_routing || wrote=1
  fi
  if [ -n "$GRANT_LIST" ]; then
    apply_grant || wrote=1
  fi
  if [ -n "$WGRANT_PAIRS" ]; then
    apply_write_grant || wrote=1
  fi
  if [ "$wrote" -eq 1 ]; then
    echo "verify:"; do_status
  fi
}

# ---- remove ------------------------------------------------------------------------------
remove_routing() {
  local label="remove routing" proposed
  if ! jq_works; then
    echo "$label: ABORTED (jq_unavailable) — jq is unavailable or non-functional; nothing was written."
    return 0
  fi
  refuse_cfg "$label" || return 0
  if [ ! -f "$CFG" ]; then
    echo "$label: no-op — $CFG does not exist; nothing was written."
    return 0
  fi
  if ! file_is_object "$CFG"; then
    echo "$label: ABORTED (config_unparseable) — $CFG is not exactly one JSON object. Nothing was written and no backup was made; fix it by hand first."
    return 0
  fi
  if ! jq -e 'has("routing")' "$CFG" >/dev/null 2>&1; then
    echo "$label: no-op — $CFG has no .routing; nothing was written."
    return 0
  fi
  proposed="$(jq 'del(.routing)' "$CFG" 2>/dev/null)"
  if [ -z "$proposed" ]; then
    echo "$label: ABORTED (write_failed) — could not compose the document; nothing was written."
    return 0
  fi
  BACKUP_WRITTEN=""
  write_backed_up "$label" "$CFG" "$proposed" || return 0
  echo "$label: removed (.routing deleted; every other key kept)"
  echo "  backup: $BACKUP_WRITTEN"
  return 1
}

remove_grant() {
  local label="remove grant" slug proposed
  if ! jq_works; then
    echo "$label: ABORTED (jq_unavailable) — jq is unavailable or non-functional; nothing was written."
    return 0
  fi
  if [ -z "${HOME:-}" ]; then
    echo "$label: ABORTED (no_home) — HOME is unset, so the user-scope file cannot be located; nothing was written."
    return 0
  fi
  slug="$(repo_slug)"
  if [ -z "$slug" ]; then
    echo "$label: REFUSED (no_repo_slug) — $REPO is not inside a git repository, so there is no slug to find a grant by; nothing was written."
    return 0
  fi
  refuse_symlink "$label" "$EGRESS" || return 0
  if [ ! -f "$EGRESS" ]; then
    echo "$label: no-op — $EGRESS does not exist; nothing was written."
    return 0
  fi
  if ! file_is_object "$EGRESS"; then
    echo "$label: ABORTED (egress_unparseable) — $EGRESS is not exactly one JSON object. Nothing was written and no backup was made; fix it by hand first."
    return 0
  fi
  if ! jq -e --arg s "$slug" '((.repos // {}) | type == "object") and (((.repos // {})[$s] // {}) | type == "object")' "$EGRESS" >/dev/null 2>&1; then
    echo "$label: ABORTED (egress_unexpected_shape) — .repos or .repos[\"$slug\"] in $EGRESS is not an object. Nothing was written; fix it by hand first."
    return 0
  fi
  if ! jq -e --arg s "$slug" '((.repos // {})[$s] // {}) | has("providers") or has("write_grants")' "$EGRESS" >/dev/null 2>&1; then
    echo "$label: no-op — $EGRESS has no providers grant or write grants for $slug; nothing was written."
    return 0
  fi
  proposed="$(jq --arg s "$slug" 'del(.repos[$s].providers) | del(.repos[$s].write_grants)' "$EGRESS" 2>/dev/null)"
  if [ -z "$proposed" ]; then
    echo "$label: ABORTED (write_failed) — could not compose the document; nothing was written."
    return 0
  fi
  BACKUP_WRITTEN=""
  write_backed_up "$label" "$EGRESS" "$proposed" || return 0
  echo "$label: removed (providers grant and write grants for $slug deleted; every other key kept)"
  echo "  backup: $BACKUP_WRITTEN"
  return 1
}

do_remove() {
  local wrote=0
  remove_routing || wrote=1
  remove_grant || wrote=1
  if [ "$wrote" -eq 1 ]; then
    echo "verify:"; do_status
  fi
}

# ---- status --json -----------------------------------------------------------------------
# do_status_json — the same reading as `status`, as ONE JSON object (schema_version 1) for a host:
#   schema_version 1
#   repo           this repo's slug, or null outside a git repo
#   config_path    the repo config's absolute path; routing_state  present | absent | no_config |
#                  unparseable; routing  the raw `.routing` value when present, else null
#   egress_path    the user-scope file's absolute path
#   grants         the providers granted for this repo (user scope), [] when none
#   write_grants   {<write-seat>: [<provider>…]}, {} when none
#   requested      the providers the repo's own config requests — informational, nothing grants from it
#   seats[]        one per read seat then write seat, in the resolver's order:
#                  {id, kind: read|write, provider, model, source, reason, on_unavailable, configured}
#                  — provider/model/source/reason/on_unavailable are `resolve-routing.sh seat <id>`'s
#                  answer (the resolution a run uses; an EMPTY string becomes null), configured is the
#                  raw `.routing.seats.<id>` cell or null.
# Read-only. Without a working jq it prints {"schema_version":1,"error":"jq_unavailable"} (still exit 0).
do_status_json() {
  local slug grants wgrants requested state routing line id kind seats_tsv
  if ! jq_works; then
    printf '{"schema_version":1,"error":"jq_unavailable"}\n'
    return 0
  fi
  slug="$(egress_key REPO_SLUG)"
  grants="$(egress_key PROVIDER_GRANTS)"
  wgrants="$(egress_key PROVIDER_WRITE_GRANTS)"
  requested="$(egress_key REPO_REQUESTED_PROVIDERS)"
  routing="null"
  if [ ! -f "$CFG" ]; then
    state="no_config"
  elif ! file_is_object "$CFG"; then
    state="unparseable"
  elif jq -e 'has("routing")' "$CFG" >/dev/null 2>&1; then
    state="present"
    routing="$(jq -c '.routing' "$CFG" 2>/dev/null)"
    [ -n "$routing" ] || routing="null"
  else
    state="absent"
  fi
  seats_tsv=""
  if [ -r "$ROUTING_RESOLVER" ]; then
    seats_tsv="$( {
      bash "$ROUTING_RESOLVER" seats 2>/dev/null | awk '{print $1 "\tread"}'
      bash "$ROUTING_RESOLVER" write-seats 2>/dev/null | awk '{print $1 "\twrite"}'
    } | while IFS="$TAB" read -r id kind; do
      [ -n "$id" ] || continue
      bash "$ROUTING_RESOLVER" seat "$id" --repo "$REPO" 2>/dev/null | awk -F= -v id="$id" -v kind="$kind" '
        { k = $1; v = substr($0, length(k) + 2); gsub(/\t/, " ", v) }
        k == "PROVIDER" { p = v } k == "MODEL" { m = v } k == "SOURCE" { s = v }
        k == "REASON" { r = v } k == "ON_UNAVAILABLE" { o = v }
        END { printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n", id, kind, p, m, s, r, o }'
    done )"
  fi
  printf '%s' "$seats_tsv" | jq -Rn \
    --arg slug "$slug" --arg cfg "$CFG" --arg egress "$EGRESS" --arg state "$state" \
    --argjson routing "$routing" --arg grants "$grants" --arg wgrants "$wgrants" --arg requested "$requested" '
    def list($s): $s | split(",") | map(select(length > 0));
    def nul: if . == "" then null else . end;
    ($routing | if type == "object" then (.seats // {}) else {} end) as $cells
    | {
        schema_version: 1,
        repo: ($slug | nul),
        config_path: $cfg,
        routing_state: $state,
        routing: $routing,
        egress_path: $egress,
        grants: list($grants),
        write_grants: (reduce (list($wgrants)[] | split(":")) as $p ({};
          .[$p[0]] = ((.[$p[0]] // []) + [$p[1:] | join(":")]))),
        requested: list($requested),
        seats: [inputs | select(length > 0) | split("\t") | {
          id: .[0], kind: .[1], provider: (.[2] | nul), model: (.[3] | nul), source: (.[4] | nul),
          reason: (.[5] | nul), on_unavailable: (.[6] | nul), configured: ($cells[.[0]] // null)
        }]
      }' 2>/dev/null || printf '{"schema_version":1,"error":"compose_failed"}\n'
}

# ---- revoke ------------------------------------------------------------------------------
# revoke takes back ONE thing at a time, never everything (that is `remove`):
#   --seat <id>                    delete `.routing.seats.<id>` (the seat falls back to the default,
#                                  Claude); `.routing.seats` goes when it is left empty, and `.routing`
#                                  when it is left `{}`.
#   --grant <provider>             take <provider> out of this repo's `providers` grant AND out of every
#                                  `write_grants.<seat>` list: a write seat needs the read grant too, so
#                                  after this nothing of this repo is sent to <provider>.
#   --grant-write <seat>=<provider> take <provider> out of `write_grants.<seat>` only.
# An emptied list or object is deleted, not left behind. Revoking needs no probe: taking consent back
# never calls a provider. Same fail-safe contract as apply/remove: every REFUSED / ABORTED writes
# nothing; a target with nothing to take back is a no-op; each rewrite is backup-first.
# Headlines: `revoke routing:`, `revoke grant:` (one for --grant and --grant-write together).
RV_SEATS=""; RV_GRANTS=""; RV_WGRANTS=""
validate_revoke_args() {
  local ids write_ids entry sid prov
  if [ -n "$SEAT_ARGS" ] || [ -n "$WGRANT_ARGS" ]; then
    ids=""; write_ids=""
    if [ -r "$ROUTING_RESOLVER" ]; then
      ids=" $(bash "$ROUTING_RESOLVER" seats 2>/dev/null | awk '{printf "%s ", $1}')"
      write_ids=" $(bash "$ROUTING_RESOLVER" write-seats 2>/dev/null | awk '{printf "%s ", $1}')"
    fi
    if [ -z "${ids# }" ] || [ -z "${write_ids# }" ]; then
      echo "revoke: ABORTED (seat_list_unavailable) — \`resolve-routing.sh seats\` or \`write-seats\` printed nothing; nothing was written."
      return 1
    fi
  fi
  while IFS= read -r sid; do
    [ -n "$sid" ] || continue
    case "$sid" in
      *[!a-z0-9_]*) echo "revoke: REFUSED (unknown_seat) — '$sid' is not a seat id (see \`resolve-routing.sh seats\` and \`write-seats\`); nothing was written."; return 1 ;;
    esac
    case "$ids$write_ids" in
      *" $sid "*) ;;
      *) echo "revoke: REFUSED (unknown_seat) — '$sid' is not a seat id (see \`resolve-routing.sh seats\` and \`write-seats\`); nothing was written."; return 1 ;;
    esac
    RV_SEATS="${RV_SEATS}${sid}${NL}"
  done <<EOT
$SEAT_ARGS
EOT
  while IFS= read -r prov; do
    [ -n "$prov" ] || continue
    case "$prov" in
      *[!A-Za-z0-9_-]*) echo "revoke: REFUSED (invalid_provider_name) — '$prov' must match [A-Za-z0-9_-]+; nothing was written."; return 1 ;;
    esac
    [ "$prov" != claude ] || { echo "revoke: REFUSED (claude_needs_no_grant) — claude never holds a grant; nothing was written."; return 1; }
    RV_GRANTS="${RV_GRANTS}${prov}${NL}"
  done <<EOT
$GRANT_ARGS
EOT
  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    case "$entry" in
      ?*=?*) ;;
      *) echo "revoke: REFUSED (invalid_route) — '$entry' is not <write-seat>=<provider>; nothing was written."; return 1 ;;
    esac
    sid="${entry%%=*}"; prov="${entry#*=}"
    case "$write_ids" in
      *" $sid "*) ;;
      *) echo "revoke: REFUSED (unknown_seat) — '$sid' is not a write seat id (see \`resolve-routing.sh write-seats\`); nothing was written."; return 1 ;;
    esac
    case "$prov" in
      ""|*[!A-Za-z0-9_-]*) echo "revoke: REFUSED (invalid_provider_name) — '$prov' must match [A-Za-z0-9_-]+; nothing was written."; return 1 ;;
    esac
    RV_WGRANTS="${RV_WGRANTS}${sid}${TAB}${prov}${NL}"
  done <<EOT
$WGRANT_ARGS
EOT
  return 0
}

revoke_routing() {
  local label="revoke routing" ids_json proposed current
  if ! jq_works; then
    echo "$label: ABORTED (jq_unavailable) — jq is unavailable or non-functional; nothing was written."
    return 0
  fi
  refuse_cfg "$label" || return 0
  if [ ! -f "$CFG" ]; then
    echo "$label: no-op — $CFG does not exist, so no seat is routed; nothing was written."
    return 0
  fi
  if ! file_is_object "$CFG"; then
    echo "$label: ABORTED (config_unparseable) — $CFG is not exactly one JSON object. Nothing was written and no backup was made; fix it by hand first."
    return 0
  fi
  if ! jq -e '(.routing // {}) | type == "object" and ((.seats // {}) | type == "object")' "$CFG" >/dev/null 2>&1; then
    echo "$label: ABORTED (routing_unexpected_shape) — .routing (or .routing.seats) in $CFG is not an object. Nothing was written; fix it by hand first."
    return 0
  fi
  ids_json="$(printf '%s' "$RV_SEATS" | jq -Rn '[inputs | select(length > 0)]' 2>/dev/null)"
  [ -n "$ids_json" ] || ids_json="[]"
  # shellcheck disable=SC2016
  proposed="$(jq --argjson ids "$ids_json" '
    if has("routing") | not then . else
      .routing.seats = ((.routing.seats // {}) | with_entries(select(.key as $k | ($ids | index($k)) == null)))
      | (if (.routing.seats | length) == 0 then del(.routing.seats) else . end)
      | (if (.routing | length) == 0 then del(.routing) else . end)
    end' "$CFG" 2>/dev/null)"
  current="$(jq . "$CFG" 2>/dev/null)"
  if [ -z "$proposed" ]; then
    echo "$label: ABORTED (write_failed) — could not compose the document; nothing was written."
    return 0
  fi
  if [ "$proposed" = "$current" ]; then
    echo "$label: no-op — none of these seats is routed in $CFG; nothing was written."
    return 0
  fi
  BACKUP_WRITTEN=""
  write_backed_up "$label" "$CFG" "$proposed" || return 0
  echo "$label: revoked — back to the default: $(printf '%s' "$RV_SEATS" | tr '\n' ' ')"
  echo "  backup: $BACKUP_WRITTEN"
  return 1
}

revoke_grant() {
  local label="revoke grant" slug g_json w_json proposed current
  if ! jq_works; then
    echo "$label: ABORTED (jq_unavailable) — jq is unavailable or non-functional; nothing was written."
    return 0
  fi
  if [ -z "${HOME:-}" ]; then
    echo "$label: ABORTED (no_home) — HOME is unset, so the user-scope file cannot be located; nothing was written."
    return 0
  fi
  slug="$(repo_slug)"
  if [ -z "$slug" ]; then
    echo "$label: REFUSED (no_repo_slug) — $REPO is not inside a git repository, so there is no slug to find a grant by; nothing was written."
    return 0
  fi
  refuse_symlink "$label" "$EGRESS" || return 0
  if [ ! -f "$EGRESS" ]; then
    echo "$label: no-op — $EGRESS does not exist, so nothing is granted; nothing was written."
    return 0
  fi
  if ! file_is_object "$EGRESS"; then
    echo "$label: ABORTED (egress_unparseable) — $EGRESS is not exactly one JSON object. Nothing was written and no backup was made; fix it by hand first."
    return 0
  fi
  if ! jq -e --arg s "$slug" '((.repos // {}) | type == "object") and (((.repos // {})[$s] // {}) | type == "object")
      and ((((.repos // {})[$s] // {}).providers // []) | type == "array")
      and ((((.repos // {})[$s] // {}).write_grants // {}) | type == "object" and all(.[]; type == "array"))' "$EGRESS" >/dev/null 2>&1; then
    echo "$label: ABORTED (egress_unexpected_shape) — .repos, .repos[\"$slug\"], its .providers, its .write_grants or a seat's array in $EGRESS has the wrong type. Nothing was written; fix it by hand first."
    return 0
  fi
  g_json="$(printf '%s' "$RV_GRANTS" | jq -Rn '[inputs | select(length > 0)]' 2>/dev/null)"
  w_json="$(printf '%s' "$RV_WGRANTS" | jq -Rn '[inputs | select(length > 0) | split("\t") | {seat: .[0], provider: .[1]}]' 2>/dev/null)"
  [ -n "$g_json" ] || g_json="[]"
  [ -n "$w_json" ] || w_json="[]"
  # shellcheck disable=SC2016
  proposed="$(jq --arg s "$slug" --argjson g "$g_json" --argjson w "$w_json" '
    if ((.repos // {})[$s] // null) == null then . else
      .repos[$s] |= (
        (if has("providers") then .providers -= $g else . end)
        | (if has("write_grants") then
             .write_grants |= (with_entries(.key as $k
               | .value -= ($g + [$w[] | select(.seat == $k) | .provider]))
               | with_entries(select(.value | length > 0)))
           else . end)
        | (if has("providers") and (.providers | length) == 0 then del(.providers) else . end)
        | (if has("write_grants") and (.write_grants | length) == 0 then del(.write_grants) else . end))
    end' "$EGRESS" 2>/dev/null)"
  current="$(jq . "$EGRESS" 2>/dev/null)"
  if [ -z "$proposed" ]; then
    echo "$label: ABORTED (write_failed) — could not compose the document; nothing was written."
    return 0
  fi
  if [ "$proposed" = "$current" ]; then
    echo "$label: no-op — $EGRESS holds none of these grants for $slug; nothing was written."
    return 0
  fi
  BACKUP_WRITTEN=""
  write_backed_up "$label" "$EGRESS" "$proposed" || return 0
  echo "$label: revoked for $slug —$( [ -n "$RV_GRANTS" ] && printf ' no longer granted (read and write): %s' "$(printf '%s' "$RV_GRANTS" | tr '\n' ' ')")$( [ -n "$RV_WGRANTS" ] && printf ' write grant taken back: %s' "$(printf '%s' "$RV_WGRANTS" | tr '\t\n' ': ')")"
  echo "  backup: $BACKUP_WRITTEN"
  return 1
}

do_revoke() {
  local wrote=0
  validate_revoke_args || return 0
  if [ -n "$RV_SEATS" ]; then
    revoke_routing || wrote=1
  fi
  if [ -n "$RV_GRANTS" ] || [ -n "$RV_WGRANTS" ]; then
    revoke_grant || wrote=1
  fi
  if [ "$wrote" -eq 1 ]; then
    echo "verify:"; do_status
  fi
}

case "$SUBCMD" in
  status) if [ "$JSON" -eq 1 ]; then do_status_json; else do_status; fi ;;
  apply) do_apply ;;
  revoke) do_revoke ;;
  remove) do_remove ;;
esac
exit 0
