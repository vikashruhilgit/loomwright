#!/usr/bin/env bash
# pr-claim.sh — Loomwright's one implementation of the PR claim contract, loomwright-orca
# docs/CLAIM.md v1 (reference implementation: loomwright-orca src/claim.ts). A claim says "one
# automation is working this PR; everyone else keep off": one issue comment on the PR carrying
#
#   <!-- loomwright-claim v1 holder=<id> kind=loomwright lease_until=<ISO, second precision, Z> -->
#
# plus the `loomwright:claimed` label (search only — never decided from). The Orca bots and the
# claim-guard hook read these markers, so every rule below must match the reference exactly; the
# parity fixture fixtures/pr-claim-contract-v1.json pins the strings and regexes.
#
# USAGE:
#   pr-claim.sh take          <pr_url> [--holder <id>]   take, or renew a live claim of ours
#   pr-claim.sh renew         <pr_url> [--holder <id>]   renew a LIVE claim of ours (never revives)
#   pr-claim.sh renew-if-due  <pr_url> [--holder <id>]   renew only when under half the lease remains
#   pr-claim.sh assert        <pr_url> [--holder <id>]   0 only when we hold it with >= 5 min left
#   pr-claim.sh release       <pr_url> [--holder <id>]   delete our markers (fail-SAFE, always 0)
#   pr-claim.sh holder        [--holder <id>] [--run-id <id>]   print the resolved holder id
#   pr-claim.sh session-check <holder>                   0 iff $LOOMWRIGHT_CLAIM_HOLDER is <holder>
#   <pr_url> is https://github.com/<owner>/<repo>/pull/<n>.
#
# HOLDER: --holder <id>, else $LOOMWRIGHT_CLAIM_HOLDER, else (`holder` only, with --run-id) the
# generated `loomwright@<host>/<run-id>`. An explicit value must start with `loomwright@` and match
# HOLDER_RE ^[A-Za-z0-9._:@/+-]{1,100}$, else exit 2 — refused, never rewritten. The holder lives
# in the SESSION env: there is no command-prefix form, and nothing this script prints carries one.
#
# SCOPE (fail-OPEN, no GitHub call): a repo whose owner is not in LOOMWRIGHT_CLAIM_OWNERS (comma or
# space separated, case-insensitive; unset or blank = vikashruhilgit, the knob claim-guard reads), or
# no gh binary (${LOOMWRIGHT_GH_BIN:-gh}) ⇒ `skipped reason=out_of_scope|gh_unavailable`, exit 0.
# The scope check runs BEFORE holder and lease validation, so an out-of-scope call is a total no-op.
#
# OUTPUT (one stdout line) and EXIT:
#   0   taken holder= lease_until= comment=  | renewed … | not_due … | asserted … | released … |
#       skipped reason=…  | <holder id> (holder) | nothing (session-check match)
#   2   usage: bad arguments, bad pr_url, invalid holder, LOOMWRIGHT_CLAIM_LEASE_MIN outside 10–120
#   10  held holder=<theirs> kind= lease_until= [reason=lost-race]   (someone else holds it)
#   11  expired | not_held | expiring   (no live claim of ours: take again)
#   12  unreadable reason=<first error line>   (in scope, a read/write failed: fail CLOSED)
#   13  session_mismatch session=<value|unset> holder=<holder>
# `release` exits 0 on every path (lease expiry frees the PR if it fails); its failures print
# `release_failed reason=…`. Label add/remove failures never undo a take: they are reported as
# `claimed_label=add_failed` / `parked_label=remove_failed` on the result line and on stderr.
#
# LEASE: LOOMWRIGHT_CLAIM_LEASE_MIN, default 60, 10–120 accepted (CLAIM.md's 120-minute soft cap),
# so no marker is ever written with lease_until past now+120 min. Lease arithmetic is epoch seconds
# in jq (now / todate / fromdateiso8601), never `date` flags (BSD and GNU differ).
#
# TEST SEAMS: LOOMWRIGHT_GH_BIN (the gh binary), LOOMWRIGHT_CLAIM_NOW (epoch seconds standing in
# for the clock; digits only). Self-test: test-pr-claim.sh. Portability: bash 3.2, BSD + GNU.

set -u
export LC_ALL=C

CLAIM_LABEL='loomwright:claimed'
CLAIM_LABEL_PATH='loomwright%3Aclaimed'
PARKED_LABEL_PATH='loomwright%3Aparked'
CLAIM_KIND='loomwright'
DEFAULT_OWNERS='vikashruhilgit'
LEASE_DEFAULT_MIN=60
LEASE_MIN_MIN=10
LEASE_MAX_MIN=120
ASSERT_MIN_LEFT_S=300
CONTRACT_URL='https://github.com/vikashruhilgit/loomwright-orca/blob/main/docs/CLAIM.md'

GH_BIN="${LOOMWRIGHT_GH_BIN:-gh}"

USAGE='usage: pr-claim.sh {take|renew|renew-if-due|assert|release} <pr_url> [--holder <id>]
       pr-claim.sh holder [--holder <id>] [--run-id <id>]
       pr-claim.sh session-check <holder>'

TMPD=""
cleanup() { if [ -n "$TMPD" ]; then rm -rf "$TMPD"; fi; }
trap cleanup EXIT

warn() { printf 'pr-claim: %s\n' "$*" >&2; }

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

# ---------------------------------------------------------------- arguments
SUB="${1:-}"
[ "$#" -gt 0 ] && shift

PR_URL=""; HOLDER_FLAG=""; HOLDER_FLAG_SET=0; RUN_ID=""; POSITIONAL=""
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
  take|renew|renew-if-due|assert|release) parse_flags "$@" ;;
  '') usage_fail "missing subcommand" ;;
  *) usage_fail "unknown subcommand: $SUB" ;;
esac

PR_URL="$POSITIONAL"
[ -n "$PR_URL" ] || usage_fail "$SUB needs a <pr_url>"
url_re='^https://github\.com/([A-Za-z0-9-]+)/([A-Za-z0-9_.-]+)/pull/([1-9][0-9]*)([/?#].*)?$'
[[ "$PR_URL" =~ $url_re ]] || usage_fail "not a GitHub PR URL: $PR_URL"
OWNER="${BASH_REMATCH[1]}"; REPO="${BASH_REMATCH[2]}"; PRNUM="${BASH_REMATCH[3]}"
case "$REPO" in .|..) usage_fail "not a GitHub PR URL: $PR_URL" ;; esac
SLUG="$OWNER/$REPO"

# ---------------------------------------------------------------- scope (before ANY GitHub call)
in_scope() {
  local list o want any=0
  want="$(lower "$OWNER")"
  list="$(printf '%s' "${LOOMWRIGHT_CLAIM_OWNERS:-}" | tr ',' ' ')"
  set -f
  for o in $list; do
    any=1
    if [ "$(lower "$o")" = "$want" ]; then set +f; return 0; fi
  done
  set +f
  [ "$any" = 1 ] && return 1
  [ "$want" = "$DEFAULT_OWNERS" ]
}
if ! in_scope; then printf 'skipped reason=out_of_scope\n'; exit 0; fi
if ! command -v "$GH_BIN" >/dev/null 2>&1; then printf 'skipped reason=gh_unavailable\n'; exit 0; fi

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

command -v jq >/dev/null 2>&1 || unreadable "jq is not installed"
TMPD="$(mktemp -d "${TMPDIR:-/tmp}/pr-claim.XXXXXX")" || TMPD=""
[ -n "$TMPD" ] || unreadable "cannot create a temp dir"

case "${LOOMWRIGHT_CLAIM_NOW:-}" in
  '') NOW="$(jq -n 'now | floor')" || NOW="" ;;
  *[!0-9]*) usage_fail "LOOMWRIGHT_CLAIM_NOW must be epoch seconds" ;;
  *) NOW="$LOOMWRIGHT_CLAIM_NOW" ;;
esac
case "$NOW" in ''|*[!0-9]*) unreadable "cannot read the clock" ;; esac

iso_of() { jq -nr --argjson t "$1" '$t | todate'; }

# ---------------------------------------------------------------- GitHub calls
GH_ERR=""
# gh_api <args…>: runs `gh api <args…>`; stdout in $TMPD/out, first stderr line in GH_ERR.
gh_api() {
  local rc
  "$GH_BIN" api "$@" </dev/null >"$TMPD/out" 2>"$TMPD/err"
  rc=$?
  GH_ERR="$(tr -d '\r' <"$TMPD/err" | sed -n '/[^[:space:]]/{p;q;}')"
  [ -n "$GH_ERR" ] || GH_ERR="gh api exited $rc"
  return "$rc"
}
err_is_404() { grep -qiE 'HTTP 404|Label does not exist|Not Found' "$TMPD/err" 2>/dev/null; }

# The counting-marker reader (CLAIM.md "Marker format", "Who can claim", "Liveness", "The holder").
# Input: the slurped `gh api --paginate` pages. Output: every COUNTING marker, sorted by created_at
# then comment id, each {id, holder, kind, lease_until, lease_epoch, live}. A marker counts only
# when its author is OWNER/MEMBER/COLLABORATOR, the FIRST MARKER_RE match in the body has a valid
# holder, a v1 kind and a parseable lease. lease_until parses in the second-precision `Z` form; a
# `.<digits>Z` fraction is truncated first because the reference reader (Date.parse) counts it,
# and missing a marker Orca counts would mean two holders. Any other form is unparseable.
CLAIMS_JQ='
def ts_epoch:
  if type == "string"
     and test("\\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?Z\\z")
  then (sub("\\.[0-9]+Z\\z"; "Z") | try fromdateiso8601 catch null)
  else null end;
if all(.[]; type == "array") then (add // []) else error("a comments page is not an array") end
| [ .[]
    | if type == "object" and (.id | type) == "number" then . else error("a comment has no numeric id") end
    | . as $c
    | ($c.created_at | ts_epoch) as $ce
    | if $ce == null then error("comment \($c.id) has an unparseable created_at") else . end
    | ($c.author_association // "") as $a
    | select($a == "OWNER" or $a == "MEMBER" or $a == "COLLABORATOR")
    | (if ($c.body | type) == "string" then $c.body else "" end)
    | [match("<!-- loomwright-claim v1 holder=(\\S+) kind=(\\S+) lease_until=(\\S+) -->")]
    | select(length > 0)
    | (.[0].captures | map(.string)) as [$h, $k, $l]
    | select($h | test("\\A[A-Za-z0-9._:@/+-]{1,100}\\z"))
    | select($k == "orca-bot" or $k == "loomwright")
    | ($l | ts_epoch) as $le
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
  if ! CLAIMS="$(jq -cs --argjson now "$NOW" "$CLAIMS_JQ" <"$TMPD/out" 2>"$TMPD/jqerr")"; then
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

# ---------------------------------------------------------------- subcommands
cmd_take() {
  local id mine
  read_claims || unreadable "$GH_ERR"
  winner
  if [ -n "$W_ID" ] && [ "$W_HOLDER" != "$HOLDER" ]; then print_held; exit 10; fi
  if [ -n "$W_ID" ]; then
    # Taking what we already hold is a renew: one marker, edited in place.
    renew_apply
    drop_parked_label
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
  # Race check (CLAIM.md take step 4): re-read; the earliest-created live marker wins.
  if ! read_claims; then
    local why="$GH_ERR"
    delete_comment "$mine" || warn "could not delete our claim comment $mine: $GH_ERR"
    unreadable "$why"
  fi
  winner
  if [ "$W_ID" != "$mine" ]; then
    delete_comment "$mine" || warn "could not delete our losing claim comment $mine: $GH_ERR"
    if [ -n "$W_ID" ]; then print_held " reason=lost-race"; exit 10; fi
    unreadable "claim comment $mine on $SLUG#$PRNUM did not read back as a counting marker (is the gh account an owner, member or collaborator of the repo?)"
  fi
  local label_note=""
  if ! gh_api -X POST "repos/$SLUG/issues/$PRNUM/labels" -f "labels[]=$CLAIM_LABEL" >/dev/null; then
    warn "claimed_label=add_failed pr=$SLUG#$PRNUM: $GH_ERR"
    label_note=" claimed_label=add_failed"
  fi
  drop_parked_label
  printf 'taken holder=%s lease_until=%s comment=%s%s%s\n' "$HOLDER" "$NEW_LEASE" "$mine" "$label_note" "$PARKED_NOTE"
  exit 0
}

cmd_renew() { # <if_due 0|1>
  read_claims || unreadable "$GH_ERR"
  winner
  if [ -n "$W_ID" ] && [ "$W_HOLDER" != "$HOLDER" ]; then print_held; exit 10; fi
  # An expired claim is never revived: take again, so a late renew cannot beat a fresh taker.
  if [ -z "$W_ID" ]; then print_not_live; exit 11; fi
  if [ "$1" = 1 ] && [ $(( (W_EPOCH - NOW) * 2 )) -ge $((LEASE_MIN * 60)) ]; then
    printf 'not_due holder=%s lease_until=%s remaining_s=%s\n' "$HOLDER" "$W_LEASE" $((W_EPOCH - NOW))
    exit 0
  fi
  renew_apply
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

case "$SUB" in
  take) cmd_take ;;
  renew) cmd_renew 0 ;;
  renew-if-due) cmd_renew 1 ;;
  assert) cmd_assert ;;
  release) cmd_release ;;
esac
