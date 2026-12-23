#!/usr/bin/env bash
# pr-claim.sh — Loomwright's PR claim, the one implementation of docs/PR_CLAIM.md (the spec: marker
# format, who counts, liveness, the holder rule, the operations, every setting and the park). A claim
# says "one automation is working this PR; everyone else keep off": one issue comment on the PR carrying
#
#   <!-- loomwright-claim v1 holder=<id> kind=loomwright lease_until=<ISO, second precision, Z> -->
#
# plus the `loomwright:claimed` label (search only — never decided from). Any tool that writes the v1
# marker (kind `loomwright` or `orca-bot`) reads and is read the same way; the parity fixture
# fixtures/pr-claim/pr-claim-contract-v1.json pins the strings and regexes.
#
# USAGE:
#   pr-claim.sh take          <pr_url> [--holder <id>]   take, or renew a live claim of ours
#   pr-claim.sh renew         <pr_url> [--holder <id>]   renew a LIVE claim of ours (never revives)
#   pr-claim.sh renew-if-due  <pr_url> [--holder <id>]   renew only when under half the lease remains
#   pr-claim.sh assert        <pr_url> [--holder <id>]   0 only when we hold it with >= 5 min left
#   pr-claim.sh release       <pr_url> [--holder <id>]   delete our markers (fail-SAFE, always 0)
#   pr-claim.sh release       <pr_url> --parked [--reason <text>] [--holder <id>]
#                                                        the park: the on-park hook, else release; then
#                                                        the parked label (PARK below)
#   pr-claim.sh holder        [--holder <id>] [--run-id <id>]   print the resolved holder id
#   pr-claim.sh session-check <holder>                   0 iff $LOOMWRIGHT_CLAIM_HOLDER is <holder>
#   pr-claim.sh scope         <pr_url>                   print in_scope or skipped reason=… (SCOPE)
#   pr-claim.sh probe-url     <checkout>                 print the scope probe URL of its origin (PROBE)
#   <pr_url> is https://github.com/<owner>/<repo>/pull/<n>.
#
# HOLDER: --holder <id>, else $LOOMWRIGHT_CLAIM_HOLDER, else (`holder` only, with --run-id) the
# generated `loomwright@<host>/<run-id>`. An explicit value must start with `loomwright@` and match
# HOLDER_RE ^[A-Za-z0-9._:@/+-]{1,100}$, else exit 2 — refused, never rewritten. The holder lives
# in the SESSION env: there is no command-prefix form, and nothing this script prints carries one.
#
# SCOPE (opt-in, fail-OPEN, no GitHub call): the claim runs only on a repo whose owner is listed in
# LOOMWRIGHT_CLAIM_OWNERS (comma or space separated, case-insensitive). Unset or blank lists no owner, so
# every repo is out of scope. Out of scope, or no gh binary (${LOOMWRIGHT_GH_BIN:-gh}) ⇒
# `skipped reason=out_of_scope|gh_unavailable`, exit 0. The scope check runs BEFORE holder and lease
# validation, so an out-of-scope call is a total no-op. `scope <pr_url>` is that same check and nothing
# else: in scope with gh present it prints `in_scope`; otherwise the `skipped reason=…` line above; exit 0
# either way, a bad <pr_url> exits 2. It makes no GitHub call and validates no holder or lease, so a
# caller asks it instead of copying the owner rule.
#
# WHO COUNTS: a marker counts when its author's author_association is OWNER, MEMBER or COLLABORATOR, or
# when its user.login equals one login listed in LOOMWRIGHT_CLAIM_TRUSTED_BOTS exactly (comma separated,
# case-sensitive) AND its user.type is `Bot`. A listed entry must be `<name>[bot]`, letters, digits and
# hyphens before the suffix GitHub reserves for Apps; any other entry is ignored with one
# `pr-claim: trusted_bot_invalid value=<v>` stderr line. Unset or empty: only the three associations count.
#
# OUTPUT (one stdout line) and EXIT:
#   0   taken holder= lease_until= comment=  | renewed … | not_due … | asserted … | released … |
#       skipped reason=…  | in_scope (scope) | <holder id> (holder) | nothing (session-check match)
#   2   usage: bad arguments, bad pr_url, invalid holder, LOOMWRIGHT_CLAIM_LEASE_MIN outside 10–120
#   10  held holder=<theirs> kind= lease_until= [reason=lost-race]   (someone else holds it)
#   11  expired | not_held | expiring   (no live claim of ours: take again)
#   12  unreadable reason=<first error line>   (in scope, a read/write failed: fail CLOSED)
#   13  session_mismatch session=<value|unset> holder=<holder>
#   1   probe-url only: the checkout has no GitHub origin (nothing printed)
# `release` exits 0 on every path (lease expiry frees the PR if it fails); its failures print
# `release_failed reason=…`. Label add/remove failures never undo a take: they are reported as
# `claimed_label=add_failed` / `parked_label=remove_failed` on the result line and on stderr.
#
# LEASE: LOOMWRIGHT_CLAIM_LEASE_MIN, default 60, 10–120 accepted (the spec's 120-minute cap), so no
# marker is ever written with lease_until past now+120 min. Lease arithmetic is epoch seconds in jq
# (now / todate / fromdateiso8601), never `date` flags (BSD and GNU differ). Every lease this script
# writes is `todate` of whole epoch seconds: YYYY-MM-DDTHH:MM:SSZ, UTC, no fraction — the only form the
# reader counts (lease_epoch_strict below).
#
# PARK (`release --parked`; fail-SAFE, exit 0 on every path). Out of scope or no gh: the `skipped
# reason=…` line above, no call (no gh also writes the park stderr line). Otherwise, in order:
#   1. LOOMWRIGHT_CLAIM_ON_PARK unset or empty ⇒ the fallback (4) with handover=skipped reason=no_hook:
#      no head read, no hook, no other process.
#   2. the hook must resolve (`command -v`) to an executable regular file, else skipped
#      hook_not_executable; then ONE head read (`gh pr view <n> -R <o/r> --json headRefOid`), lowercased,
#      must be 40 hex, else skipped head_unreadable (with no jq the head cannot be read: head_unreadable).
#   3. run the hook ONCE under the watchdog (run-watched-lib.sh's run_watched; LOOMWRIGHT_CLAIM_WATCHDOG_S,
#      whole seconds 1–999, default 20; a timed-out hook is killed with its whole process tree and
#      process group; a hook that exits on its own keeps what it left running, so a `nohup worker &`
#      handover survives; no --reap-leftovers) as
#        env repo=<o/r> pr=<n> holder=<holder> head=<sha> reason=<one line, ≤200 chars> <hook>
#      with stdin /dev/null and no argv (reason: --reason collapsed to one line, else `unspecified`).
#      Only exit 0 with exactly ONE JSON object on stdout whose top-level `ok` is the boolean true is a
#      takeover: the hook now owns every marker on the PR (ours included), so nothing is deleted; the
#      parked label is added ⇒ `released parked=added|failed handover=done`.
#      Anything else is refused ⇒ the fallback with handover=refused and the reason: timeout (killed by
#      the watchdog, exit 124), hook_failed (a non-zero exit, or a kill not reported as 124), hook_no_answer (exit 0, no output), hook_not_ok (exit 0,
#      any other output: `{"ok":"true"}`, `{}`, text, two objects).
#   4. fallback: plain release FIRST (every marker of this holder deleted), THEN the parked label.
#      ⇒ released parked=added|failed handover=skipped|refused reason=<why>[ release note]
# Closed reasons: no_hook, hook_not_executable, head_unreadable (skipped: the hook did not run);
# hook_failed, hook_not_ok, hook_no_answer, timeout (refused: it ran). Every park but out_of_scope and
# handover=done writes one `pr-claim: park handover=<h> reason=<r> pr=<o/r>#<n>` stderr line.
#
# PROBE (`probe-url <checkout>`, no GitHub call, no scope check): the synthetic
# `https://github.com/<owner>/<repo>/pull/1` built from the checkout's `origin` remote (https, https with
# userinfo, ssh:// or scp-style git@; a trailing `.git` or `/` dropped), the URL a caller hands `scope` to
# ask whether its repo is in the claim scope. Exit 1 with nothing printed for a missing or non-GitHub
# origin (out of the claim scope, fail-OPEN); exit 2 for a bad argument. The one copy of the origin
# rule: the driver and the lane launcher both ask this query.
#
# DEAD HOLDER (LIVENESS RECORD below; PR_CLAIM.md "A dead holder on this machine"): take records the claiming
# process on this host; a later take here releases a holder whose recorded process is gone, then takes the PR
# (` reclaimed_dead=<holder>` on the taken line). LOOMWRIGHT_CLAIM_LOCAL_DIR is where the records live.
#
# TEST SEAMS: LOOMWRIGHT_GH_BIN (the gh binary), LOOMWRIGHT_CLAIM_NOW (epoch seconds standing in
# for the clock; digits only). Self-test: test-pr-claim.sh. Portability: bash 3.2, BSD + GNU.

set -u
export LC_ALL=C

CLAIM_LABEL='loomwright:claimed'
CLAIM_LABEL_PATH='loomwright%3Aclaimed'
PARKED_LABEL_PATH='loomwright%3Aparked'
CLAIM_KIND='loomwright'
LEASE_DEFAULT_MIN=60
LEASE_MIN_MIN=10
LEASE_MAX_MIN=120
ASSERT_MIN_LEFT_S=300
CONTRACT_URL='https://github.com/vikashruhilgit/loomwright/blob/main/loomwright/docs/PR_CLAIM.md'

GH_BIN="${LOOMWRIGHT_GH_BIN:-gh}"

USAGE='usage: pr-claim.sh {take|renew|renew-if-due|assert|release} <pr_url> [--holder <id>]
       pr-claim.sh release <pr_url> --parked [--reason <text>] [--holder <id>]
       pr-claim.sh holder [--holder <id>] [--run-id <id>]
       pr-claim.sh session-check <holder>
       pr-claim.sh scope <pr_url>
       pr-claim.sh probe-url <checkout>'

TMPD=""
# RUN_PID (run-watched-lib.sh): the park's watched hook, killed with its tree AND its process group if
# this script exits early — the hook leads its own group, so a group signal to this script never reaches
# it, and a grandchild it backgrounded and left (re-parented) is out of kill_tree's reach. RUN_PID is
# empty once the hook has exited on its own, so a handover it left running is never signalled here.
cleanup() {
  if [ -n "${RUN_PID:-}" ]; then kill_tree "$RUN_PID"; kill_group "$RUN_PID"; fi
  if [ -n "$TMPD" ]; then rm -rf "$TMPD"; fi
}
trap cleanup EXIT

warn() { printf 'pr-claim: %s\n' "$*" >&2; }

# park_note <handover> <reason>: the one stderr line of a park the hook did not take over.
park_note() {
  printf 'pr-claim: park handover=%s reason=%s pr=%s#%s\n' "$1" "$2" "${SLUG:-?}" "${PRNUM:-?}" >&2
}

# usage_fail <message>: exit 2, except under `release`, which is fail-SAFE on every path.
usage_fail() {
  warn "$1"
  if [ "${SUB:-}" = "release" ]; then
    printf 'release_failed reason=%s\n' "$1"
    exit 0
  fi
  printf '%s\n' "$USAGE" >&2
  exit 2
}

# unreadable <reason>: fail CLOSED (exit 12), except under `release` (exit 0).
unreadable() {
  if [ "${SUB:-}" = "release" ]; then
    warn "release: $1"
    printf 'release_failed reason=%s\n' "$1"
    exit 0
  fi
  printf 'unreadable reason=%s\n' "$1"
  exit 12
}

lower() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }

# HOLDER_RE ^[A-Za-z0-9._:@/+-]{1,100}$ (src/claim.ts). LC_ALL=C makes the class byte-wise.
valid_holder() {
  [ "${#1}" -ge 1 ] && [ "${#1}" -le 100 ] || return 1
  case "$1" in *[!A-Za-z0-9._:@/+-]*) return 1 ;; esac
  return 0
}

# Every character outside the holder alphabet becomes `-`.
sanitize_id() { printf '%s' "$1" | tr -c 'A-Za-z0-9._:@/+-' '-'; }

# The watchdog helpers (run_watched, kill_tree, descendants, one_line, first_line) live in
# run-watched-lib.sh beside this file. Located without dirname: the self-test runs this script on a PATH
# of a few named tools. A missing lib fails like an unreadable store (release: release_failed, exit 0).
case "${BASH_SOURCE[0]}" in */*) RW_LIB="${BASH_SOURCE[0]%/*}/run-watched-lib.sh" ;; *) RW_LIB=./run-watched-lib.sh ;; esac
# shellcheck source=run-watched-lib.sh disable=SC1091
. "$RW_LIB" || { SUB="${1:-}"; unreadable "cannot load $RW_LIB"; }

# ---------------------------------------------------------------- arguments
SUB="${1:-}"
[ "$#" -gt 0 ] && shift

PR_URL=""; HOLDER_FLAG=""; HOLDER_FLAG_SET=0; RUN_ID=""; POSITIONAL=""
PARKED=0; REASON=""; REASON_SET=0
parse_flags() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --holder)
        [ "$#" -ge 2 ] || usage_fail "--holder needs a value"
        HOLDER_FLAG="$2"; HOLDER_FLAG_SET=1; shift 2 ;;
      --run-id)
        [ "$SUB" = "holder" ] || usage_fail "--run-id is only for the holder subcommand"
        [ "$#" -ge 2 ] || usage_fail "--run-id needs a value"
        RUN_ID="$2"; shift 2 ;;
      --parked)
        [ "$SUB" = "release" ] || usage_fail "--parked is only for the release subcommand"
        PARKED=1; shift ;;
      --reason)
        [ "$SUB" = "release" ] || usage_fail "--reason is only for release --parked"
        [ "$#" -ge 2 ] || usage_fail "--reason needs a value"
        REASON="$2"; REASON_SET=1; shift 2 ;;
      --*) usage_fail "unknown option: $1" ;;
      *)
        [ -z "$POSITIONAL" ] || usage_fail "unexpected argument: $1"
        POSITIONAL="$1"; shift ;;
    esac
  done
}

# ---------------------------------------------------------------- holder
HOLDER=""
# resolve_holder <may_generate 0|1>: sets HOLDER or exits 2 (release: 0).
resolve_holder() {
  local v src
  if [ "$HOLDER_FLAG_SET" = 1 ]; then
    v="$HOLDER_FLAG"; src="--holder"
  elif [ -n "${LOOMWRIGHT_CLAIM_HOLDER:-}" ]; then
    v="$LOOMWRIGHT_CLAIM_HOLDER"; src="LOOMWRIGHT_CLAIM_HOLDER"
  else
    [ "$1" = 1 ] || usage_fail "no holder: pass --holder or set LOOMWRIGHT_CLAIM_HOLDER in the session env"
    [ -n "$RUN_ID" ] || usage_fail "no holder: pass --holder, set LOOMWRIGHT_CLAIM_HOLDER, or give --run-id to generate one"
    local host rid id
    host="$(hostname -s 2>/dev/null)" || host=""
    host="${host%.local}"
    host="$(sanitize_id "$host")"
    host="${host:0:40}"
    [ -n "$host" ] || usage_fail "no holder: hostname -s printed nothing to build loomwright@<host>/<run-id> from"
    rid="$(sanitize_id "$RUN_ID")"
    id="loomwright@${host}/${rid}"
    id="${id:0:100}"
    valid_holder "$id" || usage_fail "generated holder fails HOLDER_RE: $id"
    HOLDER="$id"
    return 0
  fi
  case "$v" in
    loomwright@*) ;;
    *) usage_fail "$src must start with loomwright@ (got: $v)" ;;
  esac
  valid_holder "$v" || usage_fail "$src fails ^[A-Za-z0-9._:@/+-]{1,100}\$ (refused, never rewritten): $v"
  HOLDER="$v"
}

# ---------------------------------------------------------------- session-check (no GitHub call)
if [ "$SUB" = "session-check" ]; then
  [ "$#" -eq 1 ] || usage_fail "session-check takes exactly one <holder>"
  if [ -n "${LOOMWRIGHT_CLAIM_HOLDER:-}" ] && [ "$LOOMWRIGHT_CLAIM_HOLDER" = "$1" ]; then
    exit 0
  fi
  printf 'session_mismatch session=%s holder=%s\n' "${LOOMWRIGHT_CLAIM_HOLDER:-unset}" "$1"
  exit 13
fi

case "$SUB" in
  holder)
    parse_flags "$@"
    [ -z "$POSITIONAL" ] || usage_fail "holder takes no positional argument"
    resolve_holder 1
    printf '%s\n' "$HOLDER"
    exit 0 ;;
  probe-url)
    [ "$#" -eq 1 ] && [ -n "$1" ] || usage_fail "probe-url takes exactly one <checkout>"
    pu="$(git -C "$1" remote get-url origin 2>/dev/null)" || exit 1
    pu_re='^(https://([^@/]+@)?|ssh://git@|git@)github\.com[:/]([A-Za-z0-9-]+)/([A-Za-z0-9_.-]+)/?$'
    [[ "$pu" =~ $pu_re ]] || exit 1
    pu_o="${BASH_REMATCH[3]}"; pu_r="${BASH_REMATCH[4]%.git}"
    case "$pu_r" in ''|.|..) exit 1 ;; esac
    printf 'https://github.com/%s/%s/pull/1\n' "$pu_o" "$pu_r"
    exit 0 ;;
  take|renew|renew-if-due|assert|release) parse_flags "$@" ;;
  scope)
    parse_flags "$@"
    [ "$HOLDER_FLAG_SET" = 0 ] || usage_fail "scope takes only <pr_url> (it resolves no holder)" ;;
  '') usage_fail "missing subcommand" ;;
  *) usage_fail "unknown subcommand: $SUB" ;;
esac

[ "$REASON_SET" = 0 ] || [ "$PARKED" = 1 ] || usage_fail "--reason is only for release --parked"
PR_URL="$POSITIONAL"
[ -n "$PR_URL" ] || usage_fail "$SUB needs a <pr_url>"
url_re='^https://github\.com/([A-Za-z0-9-]+)/([A-Za-z0-9_.-]+)/pull/([1-9][0-9]*)([/?#].*)?$'
[[ "$PR_URL" =~ $url_re ]] || usage_fail "not a GitHub PR URL: $PR_URL"
OWNER="${BASH_REMATCH[1]}"; REPO="${BASH_REMATCH[2]}"; PRNUM="${BASH_REMATCH[3]}"
case "$REPO" in .|..) usage_fail "not a GitHub PR URL: $PR_URL" ;; esac
SLUG="$OWNER/$REPO"

# ---------------------------------------------------------------- scope (before ANY GitHub call)
# Opt-in: only an owner listed in LOOMWRIGHT_CLAIM_OWNERS is in scope; an empty list matches nothing.
in_scope() {
  local list o want
  want="$(lower "$OWNER")"
  list="$(printf '%s' "${LOOMWRIGHT_CLAIM_OWNERS:-}" | tr ',' ' ')"
  set -f
  for o in $list; do
    if [ "$(lower "$o")" = "$want" ]; then set +f; return 0; fi
  done
  set +f
  return 1
}
if ! in_scope; then printf 'skipped reason=out_of_scope\n'; exit 0; fi
if ! command -v "$GH_BIN" >/dev/null 2>&1; then
  [ "$PARKED" = 0 ] || park_note skipped gh_unavailable
  printf 'skipped reason=gh_unavailable\n'; exit 0
fi
# `scope` is exactly the check above: no holder, lease, clock or GitHub call after it.
if [ "$SUB" = scope ]; then printf 'in_scope\n'; exit 0; fi

resolve_holder 0

LEASE_MIN="$LEASE_DEFAULT_MIN"
if [ "$SUB" = take ] || [ "$SUB" = renew ] || [ "$SUB" = renew-if-due ]; then
  if [ -n "${LOOMWRIGHT_CLAIM_LEASE_MIN:-}" ]; then
    case "$LOOMWRIGHT_CLAIM_LEASE_MIN" in
      [1-9]|[1-9][0-9]|[1-9][0-9][0-9]) LEASE_MIN="$LOOMWRIGHT_CLAIM_LEASE_MIN" ;;
      *) usage_fail "LOOMWRIGHT_CLAIM_LEASE_MIN must be a whole number of minutes, $LEASE_MIN_MIN-$LEASE_MAX_MIN (got: $LOOMWRIGHT_CLAIM_LEASE_MIN)" ;;
    esac
    if [ "$LEASE_MIN" -lt "$LEASE_MIN_MIN" ] || [ "$LEASE_MIN" -gt "$LEASE_MAX_MIN" ]; then
      usage_fail "LOOMWRIGHT_CLAIM_LEASE_MIN must be $LEASE_MIN_MIN-$LEASE_MAX_MIN (got: $LEASE_MIN)"
    fi
  fi
fi

# No jq: fail CLOSED (release: release_failed), except `release --parked`, whose fallback still adds
# the label (no jq needed): it reports release_failed=jq is not installed, and with a hook set it cannot
# read the head (head_unreadable), so the hook never runs.
JQ_OK=1
if ! command -v jq >/dev/null 2>&1; then
  [ "$PARKED" = 1 ] || unreadable "jq is not installed"
  JQ_OK=0
fi

# LOOMWRIGHT_CLAIM_TRUSTED_BOTS (WHO COUNTS above): read once per run, so each invalid entry warns once.
# A valid entry is <name>[bot] with only letters, digits and hyphens in <name> (an App login): nothing else
# can ride along — an entry carrying a newline would otherwise become two logins in the list below.
TRUSTED_JSON='[]'
TRUSTED_RE='^[A-Za-z0-9][A-Za-z0-9-]*\[bot\]$'
trusted_bots() {
  local list e valid="" old_ifs="$IFS"
  list="${LOOMWRIGHT_CLAIM_TRUSTED_BOTS:-}"
  [ -n "$list" ] || return 0
  IFS=','
  set -f
  for e in $list; do
    e="$(printf '%s' "$e" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    [ -n "$e" ] || continue
    if [[ "$e" =~ $TRUSTED_RE ]]; then
      valid="$valid$e
"
    else
      warn "trusted_bot_invalid value=$(printf '%s' "$e" | tr '\r\n\t' '   ')"
    fi
  done
  set +f
  IFS="$old_ifs"
  if [ "$JQ_OK" = 1 ] && [ -n "$valid" ]; then
    TRUSTED_JSON="$(printf '%s' "$valid" | jq -Rsc 'split("\n") | map(select(length > 0))')" || TRUSTED_JSON='[]'
  fi
}
trusted_bots
TMPD="$(mktemp -d "${TMPDIR:-/tmp}/pr-claim.XXXXXX")" || TMPD=""
[ -n "$TMPD" ] || unreadable "cannot create a temp dir"

case "${LOOMWRIGHT_CLAIM_NOW:-}" in
  '') if [ "$JQ_OK" = 1 ]; then NOW="$(jq -n 'now | floor')" || NOW=""; else NOW=0; fi ;;
  *[!0-9]*) usage_fail "LOOMWRIGHT_CLAIM_NOW must be epoch seconds" ;;
  *) NOW="$LOOMWRIGHT_CLAIM_NOW" ;;
esac
case "$NOW" in ''|*[!0-9]*) unreadable "cannot read the clock" ;; esac

iso_of() { jq -nr --argjson t "$1" '$t | todate'; }

# ---------------------------------------------------------------- GitHub calls
GH_ERR=""
# NETWORK RETRY (automate-followups/41; run automate-2026-12-17-202218 lane L6: one `error connecting to
# api.github.com` on a renew-if-due read ended a healthy drain for good). A call whose failure is TRANSIENT —
# net-transient.sh's one answer: a connection error or an HTTP 5xx, never a 4xx or a refusal — is tried again after
# each delay in LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS (seconds, default `5 15 30 60`, about two minutes; an empty value
# is no retry). Only a read or an idempotent write is retried: GET, PATCH (the renew edits our one marker in place)
# and DELETE. A POST (the take's comment create, the label add) is tried ONCE — a POST whose answer was lost may have
# landed, and a retry could post a second marker. The exit codes do not change: a held / expired / not_held answer
# is never an error here, and a call still failing after the delays is the same exit 12 as before.
NET_LIB="${BASH_SOURCE[0]%/*}/net-transient.sh"
case "${BASH_SOURCE[0]}" in */*) ;; *) NET_LIB=./net-transient.sh ;; esac
# shellcheck source=net-transient.sh disable=SC1091
# no library ⇒ nothing is transient and every call reads as a POST: one try, as before
. "$NET_LIB" 2>/dev/null || { net_transient() { return 1; }; net_gh_method() { printf POST; }; }
NET_DELAYS="${LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS-5 15 30 60}"
case "$NET_DELAYS" in *[!0-9\ ]*) NET_DELAYS="5 15 30 60" ;; esac
# gh_api <args…>: runs `gh api <args…>`; stdout in $TMPD/out, first stderr line in GH_ERR.
gh_api() {
  local rc d m
  m="$(net_gh_method "$@")"   # what gh will send: a field or body with no -X is a POST, never retried
  "$GH_BIN" api "$@" </dev/null >"$TMPD/out" 2>"$TMPD/err"
  rc=$?
  if [ "$rc" != 0 ] && [ "$m" != POST ]; then
    for d in $NET_DELAYS; do
      net_transient "$(tr -d '\r' <"$TMPD/err")" || break
      warn "gh api $m failed with a transient error — retrying in ${d}s: $(tr -d '\r' <"$TMPD/err" | sed -n '/[^[:space:]]/{p;q;}')"
      sleep "$d"
      "$GH_BIN" api "$@" </dev/null >"$TMPD/out" 2>"$TMPD/err"
      rc=$?
      [ "$rc" = 0 ] && break
    done
  fi
  GH_ERR="$(tr -d '\r' <"$TMPD/err" | sed -n '/[^[:space:]]/{p;q;}')"
  [ -n "$GH_ERR" ] || GH_ERR="gh api exited $rc"
  return "$rc"
}
err_is_404() { grep -qiE 'HTTP 404|Label does not exist|Not Found' "$TMPD/err" 2>/dev/null; }

# The counting-marker reader (PR_CLAIM.md "Marker format", "Who counts", "Liveness", "The holder").
# Input: the slurped `gh api --paginate` pages. Output: every COUNTING marker, sorted by created_at
# then comment id, each {id, holder, kind, lease_until, lease_epoch, live}. A marker counts only
# when its author is OWNER/MEMBER/COLLABORATOR or a trusted bot ($trusted: an exact login whose
# user.type is Bot), the FIRST MARKER_RE match in the body has a valid holder, a v1 kind and a strict
# lease. lease_until counts only in the one form the spec writes, YYYY-MM-DDTHH:MM:SSZ, AND only when it
# is a real UTC time: its epoch, formatted back with todate, gives the same string
# (lease_epoch_strict). So 2026-02-30, 2027-02-29,
# 24:00:00 and :60 never count, nor do a fraction (.000Z, .5Z), any offset, a lowercase z, a date
# alone, no seconds, a leading space or RFC 1123. No fraction is truncated. The vectors are pinned in
# fixtures/lease-until-vectors.json. GitHub's created_at only orders markers, so it keeps the
# lenient parse (ts_epoch, which also takes a fraction).
CLAIMS_JQ='
def ts_epoch:
  if type == "string"
     and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?Z\\z")
  then (sub("\\.[0-9]+Z\\z"; "Z") | try fromdateiso8601 catch null)
  else null end;
def lease_epoch_strict:
  if type == "string"
     and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\\z")
  then (. as $s | (try fromdateiso8601 catch null)
        | if . == null then null elif (todate == $s) then . else null end)
  else null end;
if all(.[]; type == "array") then (add // []) else error("a comments page is not an array") end
| [ .[]
    | if type == "object" and (.id | type) == "number" then . else error("a comment has no numeric id") end
    | . as $c
    | ($c.created_at | ts_epoch) as $ce
    | if $ce == null then error("comment \($c.id) has an unparseable created_at") else . end
    | ($c.author_association // "") as $a
    | (if ($c.user | type) == "object" then $c.user else {} end) as $u
    | select($a == "OWNER" or $a == "MEMBER" or $a == "COLLABORATOR"
             or ($u.type == "Bot" and ($u.login | type) == "string" and any($trusted[]; . == $u.login)))
    | (if ($c.body | type) == "string" then $c.body else "" end)
    | [match("<!-- loomwright-claim v1 holder=(\\S+) kind=(\\S+) lease_until=(\\S+) -->")]
    | select(length > 0)
    | (.[0].captures | map(.string)) as [$h, $k, $l]
    | select($h | test("\\A[A-Za-z0-9._:@/+-]{1,100}\\z"))
    | select($k == "orca-bot" or $k == "loomwright")
    | ($l | lease_epoch_strict) as $le
    | select($le != null)
    | {id: $c.id, holder: $h, kind: $k, lease_until: $l, lease_epoch: $le,
       created_epoch: $ce, live: ($le > $now)}
  ]
| sort_by(.created_epoch, .id)
'

CLAIMS="[]"
# read_claims: sets CLAIMS, or returns 1 with the reason in GH_ERR.
read_claims() {
  gh_api --paginate "repos/$SLUG/issues/$PRNUM/comments?per_page=100" || return 1
  if ! CLAIMS="$(jq -cs --argjson now "$NOW" --argjson trusted "$TRUSTED_JSON" "$CLAIMS_JQ" <"$TMPD/out" 2>"$TMPD/jqerr")"; then
    GH_ERR="unparseable comments JSON: $(sed -n '1p' "$TMPD/jqerr")"
    return 1
  fi
  return 0
}

# The holder: the earliest-created LIVE counting marker. Sets W_ID W_HOLDER W_KIND W_LEASE W_EPOCH
# (all empty when the PR is free).
winner() {
  local line
  line="$(printf '%s' "$CLAIMS" | jq -r 'map(select(.live)) | .[0]
    | if . == null then "" else [.id, .holder, .kind, .lease_until, .lease_epoch] | @tsv end')"
  W_ID=""; W_HOLDER=""; W_KIND=""; W_LEASE=""; W_EPOCH=""
  [ -n "$line" ] || return 0
  IFS="$(printf '\t')" read -r W_ID W_HOLDER W_KIND W_LEASE W_EPOCH <<EOF
$line
EOF
}

# claim_ids <jq select expr>: comment ids of counting markers matching it, one per line.
claim_ids() {
  printf '%s' "$CLAIMS" | jq -r --arg me "$HOLDER" ".[] | select($1) | .id"
}

claim_body() {
  printf '<!-- loomwright-claim v1 holder=%s kind=%s lease_until=%s -->\n' "$1" "$CLAIM_KIND" "$2"
  printf '\360\237\224\222 Claimed by `%s` (%s) until %s. ' "$1" "$CLAIM_KIND" "$2"
  printf 'Other automation should leave this PR alone until the claim is released or the lease expires. '
  printf 'Contract: %s' "$CONTRACT_URL"
}

delete_comment() { gh_api -X DELETE "repos/$SLUG/issues/comments/$1" >/dev/null; }

# remove_label <url-encoded name>: 0 removed, 3 was not on the PR (404), 1 failed.
remove_label() {
  if gh_api -X DELETE "repos/$SLUG/issues/$PRNUM/labels/$1"; then return 0; fi
  if err_is_404; then return 3; fi
  return 1
}

PARKED_NOTE=""
# A successful take (taken or renewed) removes `loomwright:parked`; a failure never undoes it.
drop_parked_label() {
  remove_label "$PARKED_LABEL_PATH"
  if [ "$?" -eq 1 ]; then
    warn "parked_label=remove_failed pr=$SLUG#$PRNUM: $GH_ERR"
    PARKED_NOTE=" parked_label=remove_failed"
  fi
}

print_held() { # [extra]
  printf 'held holder=%s kind=%s lease_until=%s%s\n' "$W_HOLDER" "$W_KIND" "$W_LEASE" "${1:-}"
}

# No live claim of ours: `expired` when a marker of ours exists (all expired), else `not_held`.
print_not_live() {
  if [ -n "$(claim_ids '.holder == $me')" ]; then
    printf 'expired holder=%s\n' "$HOLDER"
  else
    printf 'not_held holder=%s\n' "$HOLDER"
  fi
}

# renew_apply: we are the live holder (winner() ran). Edit our marker in place with a fresh lease,
# then delete duplicate markers of ours (best effort). Sets NEW_LEASE. Fails CLOSED on the edit.
NEW_LEASE=""
renew_apply() {
  local id
  NEW_LEASE="$(iso_of $((NOW + LEASE_MIN * 60)))" || unreadable "cannot format the lease"
  gh_api -X PATCH "repos/$SLUG/issues/comments/$W_ID" -f "body=$(claim_body "$HOLDER" "$NEW_LEASE")" \
    >/dev/null || unreadable "$GH_ERR"
  for id in $(claim_ids ".holder == \$me and .id != $W_ID"); do
    delete_comment "$id" || warn "could not delete duplicate marker comment $id: $GH_ERR"
  done
}

# ---------------------------------------------------------------- the holder's process (LIVENESS RECORD)
# A drain that is killed (kill -9 runs no trap), crashes or loses its session never calls release, so its
# marker stayed live until the lease ran out and every other drain or lane on that PR was told `held`. So a
# successful take records the process the claim lives as long as, in a host-local file per holder under
# LOCAL_DIR (TSV: holder, host, pid, pid_start): LOOMWRIGHT_HOLDER_PID when it is a live pid, else the harness's own
# session pid (run-lock.sh's claude_pid tier: the drain's own process), else nothing is recorded and the lease
# alone decides, as before. pid_start is `env TZ=UTC0 LC_ALL=C ps -o lstart=`, trimmed — run-lock.sh's
# fingerprint, so a pid the OS gave to another process reads dead. The next take on THIS host that finds the
# PR held by a holder with a record (same holder id, same host) whose process is not alive deletes that
# holder's markers and takes the PR as free; a delete that fails is `held` (fail CLOSED). No record (a holder
# on another machine, a bot, a holder that named no process) is never judged. A renew or renew-if-due of a
# live claim re-records (a resumed session, or a drain under --claim-outer, that keeps the same holder names its
# own live process). release, and a park the on-park hook took
# over, delete our record.
LOCAL_DIR="${LOOMWRIGHT_CLAIM_LOCAL_DIR:-${LOOMWRIGHT_MACHINE_STATE_DIR:-${HOME:-}/.local/state/loomwright/machine}/pr-claim-holders}"
RECLAIMED=""
local_rec() { printf '%s/%s' "$LOCAL_DIR" "$(printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_')"; }
this_host() { local h; h="$(hostname -s 2>/dev/null)" || h=""; printf '%s' "${h%.local}"; }
proc_lstart() {
  env TZ=UTC0 LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | head -n 1
}
# a recordable pid: decimal, no leading zero, > 1 (run-lock.sh is_holder_pid), and alive now
holder_pid_ok() { case "${1:-}" in ''|*[!0-9]*|0*|1) return 1 ;; esac; kill -0 "$1" 2>/dev/null; }
# holder_proc_alive <pid> <pid_start> — run-lock.sh's holder_alive rule: kill -0 succeeds AND the pid's
# current start time equals the recorded one.
holder_proc_alive() {
  [ -n "${1:-}" ] && kill -0 "$1" 2>/dev/null || return 1
  [ -n "${2:-}" ] && [ "$(proc_lstart "$1")" != "$2" ] && return 1
  return 0
}
rec_get() { awk -F'\t' -v k="$2" '$1==k {print $2; exit}' "$1" 2>/dev/null; }
# record_holder — best effort, after a successful take; never changes the take's answer
record_holder() {
  local pid="" start host rec
  if holder_pid_ok "${LOOMWRIGHT_HOLDER_PID:-}"; then pid="$LOOMWRIGHT_HOLDER_PID"
  else
    local session_pid="${CLAUDE_PID:-}"   # the harness's session pid (run-lock.sh holder_pid, tier claude_pid)
    holder_pid_ok "$session_pid" && pid="$session_pid"
  fi
  [ -n "$pid" ] || return 0
  start="$(proc_lstart "$pid")"; host="$(this_host)"
  [ -n "$start" ] && [ -n "$host" ] || return 0
  rec="$(local_rec "$HOLDER")"
  mkdir -p "$LOCAL_DIR" 2>/dev/null || return 0
  printf 'holder\t%s\nhost\t%s\npid\t%s\npid_start\t%s\n' "$HOLDER" "$host" "$pid" "$start" >"$rec.$$" 2>/dev/null \
    && mv -f "$rec.$$" "$rec" 2>/dev/null || rm -f "$rec.$$" 2>/dev/null
  return 0
}
forget_holder() { rm -f "$(local_rec "$1")" 2>/dev/null; return 0; }
# holder_dead <holder> — 0 only when THIS host recorded <holder>'s process and it is not alive
holder_dead() {
  local rec host
  rec="$(local_rec "$1")"
  [ -f "$rec" ] || return 1
  [ "$(rec_get "$rec" holder)" = "$1" ] || return 1
  host="$(this_host)"
  [ -n "$host" ] && [ "$(rec_get "$rec" host)" = "$host" ] || return 1
  [ -n "$(rec_get "$rec" pid)" ] || return 1
  holder_proc_alive "$(rec_get "$rec" pid)" "$(rec_get "$rec" pid_start)" && return 1
  return 0
}
# reclaim_dead_holder — the winner's process is dead: delete every marker of that holder and re-read.
# Returns 1 (the caller answers held) when a delete or the re-read fails.
reclaim_dead_holder() {
  local id dead="$W_HOLDER"
  for id in $(printf '%s' "$CLAIMS" | jq -r --arg h "$dead" '.[] | select(.holder == $h) | .id'); do
    delete_comment "$id" || { warn "could not delete dead holder $dead's marker comment $id: $GH_ERR"; return 1; }
  done
  warn "reclaimed holder=$dead pr=$SLUG#$PRNUM: its process (pid $(rec_get "$(local_rec "$dead")" pid)) is no longer running"
  forget_holder "$dead"
  RECLAIMED="${RECLAIMED} reclaimed_dead=$dead"
  read_claims || return 1
  winner
  return 0
}

# ---------------------------------------------------------------- subcommands
cmd_take() {
  local id mine
  read_claims || unreadable "$GH_ERR"
  winner
  # A holder whose recorded process died on this host holds nothing (LIVENESS RECORD); at most 5 in a row.
  local n=0
  while [ -n "$W_ID" ] && [ "$W_HOLDER" != "$HOLDER" ] && [ "$n" -lt 5 ] && holder_dead "$W_HOLDER"; do
    reclaim_dead_holder || { print_held; exit 10; }
    n=$((n + 1))
  done
  if [ -n "$W_ID" ] && [ "$W_HOLDER" != "$HOLDER" ]; then print_held; exit 10; fi
  if [ -n "$W_ID" ]; then
    # Taking what we already hold is a renew: one marker, edited in place.
    renew_apply
    drop_parked_label
    record_holder
    printf 'renewed holder=%s lease_until=%s comment=%s%s\n' "$HOLDER" "$NEW_LEASE" "$W_ID" "$PARKED_NOTE"
    exit 0
  fi
  # Free. Expired markers no longer count; delete them (best effort).
  for id in $(claim_ids '.live | not'); do delete_comment "$id" || true; done
  NEW_LEASE="$(iso_of $((NOW + LEASE_MIN * 60)))" || unreadable "cannot format the lease"
  gh_api -X POST "repos/$SLUG/issues/$PRNUM/comments" -f "body=$(claim_body "$HOLDER" "$NEW_LEASE")" \
    || unreadable "$GH_ERR"
  mine="$(jq -r '.id | numbers' <"$TMPD/out" 2>/dev/null)"
  case "$mine" in ''|*[!0-9]*) unreadable "the created claim comment has no numeric id" ;; esac
  # Race check (PR_CLAIM.md "take", step 4): re-read; the earliest-created live marker wins.
  if ! read_claims; then
    local why="$GH_ERR"
    delete_comment "$mine" || warn "could not delete our claim comment $mine: $GH_ERR"
    unreadable "$why"
  fi
  winner
  if [ "$W_ID" != "$mine" ]; then
    delete_comment "$mine" || warn "could not delete our losing claim comment $mine: $GH_ERR"
    if [ -n "$W_ID" ]; then print_held " reason=lost-race"; exit 10; fi
    unreadable "claim comment $mine on $SLUG#$PRNUM did not read back as a counting marker (is the gh account an owner, member or collaborator of the repo, or a bot listed in LOOMWRIGHT_CLAIM_TRUSTED_BOTS?)"
  fi
  local label_note=""
  if ! gh_api -X POST "repos/$SLUG/issues/$PRNUM/labels" -f "labels[]=$CLAIM_LABEL" >/dev/null; then
    warn "claimed_label=add_failed pr=$SLUG#$PRNUM: $GH_ERR"
    label_note=" claimed_label=add_failed"
  fi
  drop_parked_label
  record_holder
  printf 'taken holder=%s lease_until=%s comment=%s%s%s%s\n' "$HOLDER" "$NEW_LEASE" "$mine" "$label_note" "$PARKED_NOTE" "$RECLAIMED"
  exit 0
}

cmd_renew() { # <if_due 0|1>
  read_claims || unreadable "$GH_ERR"
  winner
  if [ -n "$W_ID" ] && [ "$W_HOLDER" != "$HOLDER" ]; then print_held; exit 10; fi
  # An expired claim is never revived: take again, so a late renew cannot beat a fresh taker.
  if [ -z "$W_ID" ]; then print_not_live; exit 11; fi
  if [ "$1" = 1 ] && [ $(( (W_EPOCH - NOW) * 2 )) -ge $((LEASE_MIN * 60)) ]; then
    record_holder
    printf 'not_due holder=%s lease_until=%s remaining_s=%s\n' "$HOLDER" "$W_LEASE" $((W_EPOCH - NOW))
    exit 0
  fi
  renew_apply
  record_holder
  printf 'renewed holder=%s lease_until=%s comment=%s\n' "$HOLDER" "$NEW_LEASE" "$W_ID"
  exit 0
}

cmd_assert() {
  read_claims || unreadable "$GH_ERR"
  winner
  if [ -n "$W_ID" ] && [ "$W_HOLDER" != "$HOLDER" ]; then print_held; exit 10; fi
  if [ -z "$W_ID" ]; then print_not_live; exit 11; fi
  if [ $((W_EPOCH - NOW)) -lt "$ASSERT_MIN_LEFT_S" ]; then
    printf 'expiring holder=%s lease_until=%s remaining_s=%s\n' "$HOLDER" "$W_LEASE" $((W_EPOCH - NOW))
    exit 11
  fi
  printf 'asserted holder=%s lease_until=%s remaining_s=%s\n' "$HOLDER" "$W_LEASE" $((W_EPOCH - NOW))
  exit 0
}

# release_plain: delete every marker of ours; remove `loomwright:claimed` only when no counting
# live marker remains (a marker of ours whose delete failed still counts). Never exits non-zero.
# Sets REL_REMOVED REL_FAILED REL_LABEL (removed|absent|kept|remove_failed).
REL_REMOVED=0; REL_FAILED=0; REL_LABEL=kept
release_plain() {
  local id live_left=0
  forget_holder "$HOLDER"
  for id in $(claim_ids '.holder == $me'); do
    if delete_comment "$id"; then
      REL_REMOVED=$((REL_REMOVED + 1))
    else
      REL_FAILED=$((REL_FAILED + 1))
      warn "release: could not delete our claim comment $id: $GH_ERR"
      [ -n "$(claim_ids ".id == $id and .live")" ] && live_left=1
    fi
  done
  [ -n "$(claim_ids '.holder != $me and .live')" ] && live_left=1
  REL_LABEL=kept
  if [ "$live_left" = 0 ]; then
    remove_label "$CLAIM_LABEL_PATH"
    case "$?" in
      0) REL_LABEL=removed ;;
      3) REL_LABEL=absent ;;
      *) REL_LABEL=remove_failed; warn "release: could not remove $CLAIM_LABEL: $GH_ERR" ;;
    esac
  fi
}

cmd_release() {
  read_claims || unreadable "$GH_ERR"
  release_plain
  local note=""
  [ "$REL_FAILED" -eq 0 ] || note=" delete_failed=$REL_FAILED"
  printf 'released removed=%s label=%s%s\n' "$REL_REMOVED" "$REL_LABEL" "$note"
  exit 0
}

# ---------------------------------------------------------------- release --parked (PARK in the header)
PARKED_LABEL='loomwright:parked'
WATCHDOG_S=20
case "${LOOMWRIGHT_CLAIM_WATCHDOG_S:-}" in
  [1-9]|[1-9][0-9]|[1-9][0-9][0-9]) WATCHDOG_S="$LOOMWRIGHT_CLAIM_WATCHDOG_S" ;;
esac

PARKED_STATUS=failed
add_parked_label() {
  if gh_api -X POST "repos/$SLUG/issues/$PRNUM/labels" -f "labels[]=$PARKED_LABEL" >/dev/null; then
    PARKED_STATUS=added
  else
    PARKED_STATUS=failed
    warn "parked_label=add_failed pr=$SLUG#$PRNUM: $GH_ERR"
  fi
}

# release_for_park: the plain release, never exiting. Sets REL_NOTE (empty unless something failed).
REL_NOTE=""
release_for_park() {
  REL_NOTE=""
  if [ "$JQ_OK" = 0 ]; then
    warn "release: jq is not installed"
    REL_NOTE=" release_failed=jq is not installed"
  elif read_claims; then
    release_plain
    [ "$REL_FAILED" -eq 0 ] || REL_NOTE=" delete_failed=$REL_FAILED"
  else
    warn "release: $GH_ERR"
    REL_NOTE=" release_failed=$(one_line "$GH_ERR")"
  fi
}

# park_fallback <refused|skipped> <reason>: release first, THEN the label. Exits 0.
park_fallback() {
  release_for_park
  add_parked_label
  printf 'released parked=%s handover=%s reason=%s%s\n' "$PARKED_STATUS" "$1" "$2" "$REL_NOTE"
  park_note "$1" "$2"
  exit 0
}

HEAD_SHA=""
cmd_release_parked() {
  local hook="${LOOMWRIGHT_CLAIM_ON_PARK:-}" p why
  # 1. no hook: release, then the label; nothing else runs.
  [ -n "$hook" ] || park_fallback skipped no_hook
  # 2. the hook must be an executable file; then the one head read.
  p="$(command -v -- "$hook" 2>/dev/null)" || p=""
  [ -n "$p" ] && [ -f "$p" ] && [ -x "$p" ] || park_fallback skipped hook_not_executable
  if [ "$JQ_OK" = 1 ] && "$GH_BIN" pr view "$PRNUM" -R "$SLUG" --json headRefOid </dev/null >"$TMPD/head" 2>"$TMPD/err"; then
    HEAD_SHA="$(jq -r '.headRefOid | strings' <"$TMPD/head" 2>/dev/null)" || HEAD_SHA=""
  fi
  HEAD_SHA="$(lower "$HEAD_SHA")"
  [[ "$HEAD_SHA" =~ ^[0-9a-f]{40}$ ]] || park_fallback skipped head_unreadable
  why="$(one_line "$REASON")"
  [ -n "$why" ] || why=unspecified
  # 3. the hook, once, watched; its answer is judged by the exit code AND one {"ok": true} object. No
  # --reap-leftovers: a hook that exits on its own may hand over by leaving a worker running.
  run_watched "$WATCHDOG_S" "$TMPD" /dev/null hook \
    env repo="$SLUG" pr="$PRNUM" holder="$HOLDER" head="$HEAD_SHA" reason="$why" "$p"
  # a timeout is the watchdog's whole contract: RUN_TIMED_OUT=1 AND RUN_RC=124. A killed hook whose
  # status disagrees is a broken watchdog, refused as hook_failed and never read for an answer.
  if [ "$RUN_TIMED_OUT" != 0 ]; then
    [ "$RUN_RC" = 124 ] && park_fallback refused timeout
    park_fallback refused hook_failed
  fi
  if [ "$RUN_RC" = 0 ] \
    && jq -se 'length == 1 and (.[0] | type == "object") and .[0].ok == true' <"$TMPD/hook.out" >/dev/null 2>&1; then
    # the hook took the PR over: it owns every marker now, so none is deleted here — and our liveness
    # record goes, so our process ending can never free a PR the hook now holds.
    forget_holder "$HOLDER"
    add_parked_label
    printf 'released parked=%s handover=done\n' "$PARKED_STATUS"
    exit 0
  fi
  [ "$RUN_RC" = 0 ] || park_fallback refused hook_failed
  grep -q '[^[:space:]]' "$TMPD/hook.out" 2>/dev/null || park_fallback refused hook_no_answer
  park_fallback refused hook_not_ok
}

case "$SUB" in
  take) cmd_take ;;
  renew) cmd_renew 0 ;;
  renew-if-due) cmd_renew 1 ;;
  assert) cmd_assert ;;
  release) if [ "$PARKED" = 1 ]; then cmd_release_parked; else cmd_release; fi ;;
esac
