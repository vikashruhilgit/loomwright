#!/usr/bin/env bash
# test-pr-claim.sh — pr-claim.sh against a stub gh that keeps a comment store and a call log, so
# every leg is offline. Pins the docs/PR_CLAIM.md v1 rules (marker format, who counts — associations and
# trusted bots, liveness, the earliest-created holder, take / renew / release / assert), the opt-in scope
# gate (no GitHub call out of scope or without gh), the `scope` probe, the holder rule, session-check, the
# lease range, the strict lease_until form (fixtures/pr-claim/lease-until-vectors.json, read and written),
# parity with fixtures/pr-claim/pr-claim-contract-v1.json, the park and its on-park hook (every closed
# reason, the label/marker order from one shared stub log, the watchdog, a group TERM mid-hook, a
# nohup'd handover that survives a hook exiting 0, a timed-out hook's group killed), the libraries it loads, a grep
# leg that no file under loomwright/ reads another tool's park settings, and a prompt-lint against a
# holder command prefix.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="$HERE/pr-claim.sh"
FIX="$HERE/fixtures/pr-claim/pr-claim-contract-v1.json"
PLUGIN="$(cd "$HERE/.." && pwd)"
REPO_ROOT="$(cd "$PLUGIN/.." && pwd)"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
check() { if [ "$1" = 0 ]; then ok "$2"; else no "$2${3:+ — $3}"; fi; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
BIN="$T/bin"; S="$T/state"; mkdir -p "$BIN"
: > "$T/transcript"

NOW=1795867200                      # 2026-11-28T12:00:00Z
iso() { jq -nr --argjson t "$1" '$t | todate'; }
NOW_ISO="$(iso "$NOW")"
ME="loomwright@test-host/run-1"
RIVAL="loomwright@rival/run-9"
URL="https://github.com/vikashruhilgit/sandbox/pull/7"

# ---------------------------------------------------------------- stubs
# gh: `api [--paginate] [-X M] <path> [-f k=v]`. Appends "<METHOD> <path>[ <label>]" to gh.log.
# STUB_FAIL / STUB_GARBAGE: space-separated "<METHOD>#<n>" — the n-th call of that method (counted
# per pc invocation) fails
# (stderr "gh: $STUB_ERR", exit 1) or prints non-JSON. rival.json, when present, is appended to the
# store right after the next comment create (a rival created earlier that shows up late).
# `pr view <n> -R <slug> --json headRefOid` (the park's head read) logs as PRVIEW and prints
# $STUB_HEAD. Every call is also appended, prefixed `gh `, to shared.log, the park's order log (the hook
# stub writes there too). A created comment's author is STUB_CREATE_ASSOC (default OWNER), with
# user {login: STUB_CREATE_LOGIN (default me), type: STUB_CREATE_TYPE (default User)}.
cat > "$BIN/gh" <<'EOF'
#!/usr/bin/env bash
S="${STUB_DIR:?}"; C="$S/comments.json"
if [ "${1:-}" = pr ]; then
  n=$(( $(cat "$S/count.PRVIEW" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$S/count.PRVIEW"
  printf 'PRVIEW %s\n' "$*" >> "$S/gh.log"; printf 'gh PRVIEW %s\n' "$*" >> "$S/shared.log"
  for f in ${STUB_FAIL:-}; do
    if [ "$f" = "PRVIEW#$n" ]; then echo "gh: ${STUB_ERR:-HTTP 502: Bad Gateway}" >&2; exit 1; fi
  done
  printf '{"headRefOid":"%s"}\n' "${STUB_HEAD-0123456789abcdef0123456789abcdef01234567}"
  exit 0
fi
method=GET; path=""; field=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    api|--paginate) shift ;;
    -X) method="$2"; shift 2 ;;
    -f) field="$2"; shift 2 ;;
    *) path="$1"; shift ;;
  esac
done
n=$(( $(cat "$S/count.$method" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$S/count.$method"
case "$path" in
  */labels) line="$method $path ${field#*=}" ;;
  *) line="$method $path" ;;
esac
printf '%s\n' "$line" >> "$S/gh.log"; printf 'gh %s\n' "$line" >> "$S/shared.log"
for f in ${STUB_FAIL:-}; do
  if [ "$f" = "$method#$n" ]; then echo "gh: ${STUB_ERR:-HTTP 502: Bad Gateway}" >&2; echo "second line" >&2; exit 1; fi
done
for f in ${STUB_GARBAGE:-}; do
  if [ "$f" = "$method#$n" ]; then echo 'not json'; exit 0; fi
done
upd() { jq "$@" "$C" > "$C.t" && mv "$C.t" "$C"; }
case "$method $path" in
  "GET repos/"*"/comments?per_page=100")
    if [ "${STUB_PAGES:-1}" = 2 ]; then jq -c '.[0:(length/2|floor)]' "$C"; jq -c '.[(length/2|floor):]' "$C"
    else jq -c . "$C"; fi ;;
  "POST repos/"*"/issues/"*"/comments")
    id="$(cat "$S/nextid")"; echo $((id + 1)) > "$S/nextid"
    upd --argjson id "$id" --arg b "${field#body=}" --arg at "${STUB_CREATED_AT:?}" --arg as "${STUB_CREATE_ASSOC:-OWNER}" \
      --arg lg "${STUB_CREATE_LOGIN:-me}" --arg ty "${STUB_CREATE_TYPE:-User}" \
      '. + [{id: $id, body: $b, created_at: $at, author_association: $as, user: {login: $lg, type: $ty}}]'
    if [ -f "$S/rival.json" ]; then upd --slurpfile r "$S/rival.json" '. + $r'; rm -f "$S/rival.json"; fi
    jq -c --argjson id "$id" '.[] | select(.id == $id)' "$C" ;;
  "PATCH repos/"*"/issues/comments/"*)
    id="${path##*/}"
    upd --argjson id "$id" --arg b "${field#body=}" 'map(if .id == $id then .body = $b else . end)'
    jq -c --argjson id "$id" '.[] | select(.id == $id)' "$C" ;;
  "DELETE repos/"*"/issues/comments/"*)
    id="${path##*/}"
    if jq -e --argjson id "$id" 'any(.[]; .id == $id)' "$C" >/dev/null; then upd --argjson id "$id" 'map(select(.id != $id))'
    else echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi ;;
  "POST repos/"*"/labels")
    printf '%s\n' "${field#*=}" >> "$S/labels"; echo '[]' ;;
  "DELETE repos/"*"/labels/"*)
    name="$(printf '%s' "${path##*/}" | sed 's/%3A/:/g')"
    if grep -qx "$name" "$S/labels"; then grep -vx "$name" "$S/labels" > "$S/labels.t"; mv "$S/labels.t" "$S/labels"; echo '[]'
    else echo "gh: Label does not exist (HTTP 404)" >&2; exit 1; fi ;;
  *) echo "stub gh: unhandled $method $path" >&2; exit 1 ;;
esac
EOF
cat > "$BIN/hostname" <<'EOF'
#!/bin/sh
printf '%s\n' "${STUB_HOSTNAME-test-host}"
EOF
chmod +x "$BIN/gh" "$BIN/hostname"

# Every claim setting is scrubbed per leg, so an inherited value cannot turn a leg green
# (LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS keeps hermetic-test-env.sh's empty default: no network backoff).
UNSET=(-u LOOMWRIGHT_CLAIM_HOLDER -u LOOMWRIGHT_CLAIM_OWNERS -u LOOMWRIGHT_CLAIM_LEASE_MIN
       -u LOOMWRIGHT_CLAIM_NOW -u LOOMWRIGHT_GH_BIN -u LOOMWRIGHT_CLAIM_TRUSTED_BOTS
       -u LOOMWRIGHT_CLAIM_ON_PARK -u LOOMWRIGHT_CLAIM_WATCHDOG_S
       -u STUB_FAIL -u STUB_GARBAGE -u STUB_PAGES -u STUB_CREATE_ASSOC -u STUB_HOSTNAME -u STUB_HEAD
       -u STUB_CREATE_LOGIN -u STUB_CREATE_TYPE
       -u STUB_HOOK_OUT -u STUB_HOOK_RC -u STUB_HOOK_SLEEP
       -u LOOMWRIGHT_CLAIM_LOCAL_DIR -u LOOMWRIGHT_HOLDER_PID -u CLAUDE_PID)

reset_state() { rm -rf "$S"; mkdir -p "$S"; echo '[]' > "$S/comments.json"; : > "$S/labels"; : > "$S/gh.log"; : > "$S/shared.log"; : > "$S/node.log"; echo 1000 > "$S/nextid"; }
marker() { printf '<!-- loomwright-claim v1 holder=%s kind=%s lease_until=%s -->' "$1" "$2" "$3"; }
# add_comment <id> <created_epoch> <assoc> <body>
add_comment() {
  jq --argjson id "$1" --arg at "$(iso "$2")" --arg as "$3" --arg b "$4" \
    '. + [{id: $id, created_at: $at, author_association: $as, body: $b, user: {login: "u"}}]' \
    "$S/comments.json" > "$S/c.t" && mv "$S/c.t" "$S/comments.json"
}
# add_comment_by <id> <created_epoch> <assoc> <login> <user.type> <body>
add_comment_by() {
  jq --argjson id "$1" --arg at "$(iso "$2")" --arg as "$3" --arg lg "$4" --arg ty "$5" --arg b "$6" \
    '. + [{id: $id, created_at: $at, author_association: $as, body: $b, user: {login: $lg, type: $ty}}]' \
    "$S/comments.json" > "$S/c.t" && mv "$S/c.t" "$S/comments.json"
}
# add_marker <id> <created_epoch> <holder> <lease_epoch> [assoc] [kind]
add_marker() { add_comment "$1" "$2" "${5:-OWNER}" "$(marker "$3" "${6:-loomwright}" "$(iso "$4")")
human line"; }
label() { printf '%s\n' "$1" >> "$S/labels"; }
has_label() { grep -qx "$1" "$S/labels"; }
ghlog() { cat "$S/gh.log"; }
ghcount() { grep -c "$@" "$S/gh.log" || true; }
has_comment() { jq -e --argjson id "$1" 'any(.[]; .id == $id)' "$S/comments.json" >/dev/null; }
body_of() { jq -r --argjson id "$1" '.[] | select(.id == $id) | .body' "$S/comments.json"; }

# pc [VAR=val …] -- <args…>: run the SUT with the stubs; sets OUT ERR RC, appends to the transcript.
# The scope is opt-in, so pc sets the suite's owner EXPLICITLY (LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit);
# a leg's own assignment wins, and PC_NO_OWNERS=1 leaves the setting unset (the B1 legs).
pc() {
  local assigns=() own=(LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit)
  [ "${PC_NO_OWNERS:-0}" = 1 ] && own=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do assigns+=("$1"); shift; done
  shift
  rm -f "$S"/count.*   # STUB_FAIL / STUB_GARBAGE count calls per invocation
  env "${UNSET[@]}" PATH="$BIN:$PATH" STUB_DIR="$S" STUB_CREATED_AT="$NOW_ISO" ${own[@]+"${own[@]}"} \
    LOOMWRIGHT_CLAIM_NOW="$NOW" LOOMWRIGHT_CLAIM_HOLDER="$ME" LOOMWRIGHT_CLAIM_LOCAL_DIR="$T/local" \
    ${assigns[@]+"${assigns[@]}"} "$BASH" "${PC_SUT:-$SUT}" "$@" >"$T/o" 2>"$T/e"
  RC=$?; OUT="$(cat "$T/o")"; ERR="$(cat "$T/e")"
  { printf '%s\n' "$OUT"; printf '%s\n' "$ERR"; } >> "$T/transcript"
}

LEASE60="$(iso $((NOW + 3600)))"

echo "== usage =="
reset_state
pc -- ; check $([ "$RC" = 2 ]; echo $?) "no subcommand ⇒ exit 2" "rc=$RC"
pc -- frobnicate "$URL"; check $([ "$RC" = 2 ]; echo $?) "unknown subcommand ⇒ exit 2" "rc=$RC"
pc -- write-prefix "$URL"; check $([ "$RC" = 2 ]; echo $?) "there is no write-prefix subcommand (exit 2)" "rc=$RC"
# A1: guard and seams left with the vendor park — each is an unknown subcommand now (exit 2, no gh call)
for gone in guard seams; do
  reset_state; pc -- "$gone"
  check $([ "$RC" = 2 ] && grep -qx "pr-claim: unknown subcommand: $gone" <<<"$ERR" && [ -z "$OUT" ] && [ ! -s "$S/gh.log" ]; echo $?) \
    "A1: '$gone' is gone ⇒ unknown subcommand, exit 2, no gh call" "rc=$RC out=$OUT err=$ERR"
done
check $(! grep -qE '^ *(seams|guard)\)' "$SUT"; echo $?) "A1: no seams) or guard) case arm in pr-claim.sh"
pc -- take; check $([ "$RC" = 2 ]; echo $?) "take without <pr_url> ⇒ exit 2" "rc=$RC"
for bad in "https://github.com/vikashruhilgit/sandbox/issues/7" "vikashruhilgit/sandbox#7" \
           "https://github.com/vikashruhilgit/../pull/7" "https://github.com/vikashruhilgit/sandbox/pull/0"; do
  pc -- take "$bad"; check $([ "$RC" = 2 ] && [ ! -s "$S/gh.log" ]; echo $?) "bad pr_url refused, no gh call: $bad" "rc=$RC"
done
pc -- take "$URL" --bogus; check $([ "$RC" = 2 ]; echo $?) "unknown option ⇒ exit 2" "rc=$RC"

echo "== A10: out of scope / no gh ⇒ no GitHub call, skipped, exit 0 =="
for sub in take renew renew-if-due assert release; do
  reset_state
  pc -- "$sub" "https://github.com/someone-else/repo/pull/3"
  check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=out_of_scope" ] && [ ! -s "$S/gh.log" ]; echo $?) \
    "$sub on an out-of-scope owner ⇒ skipped reason=out_of_scope, empty gh log" "rc=$RC out=$OUT log=$(ghlog)"
done
reset_state
pc LOOMWRIGHT_CLAIM_OWNERS="acme, other" -- take "$URL"
check $([ "$OUT" = "skipped reason=out_of_scope" ] && [ ! -s "$S/gh.log" ]; echo $?) "an owner the list does not name is out of scope" "out=$OUT"
pc LOOMWRIGHT_CLAIM_OWNERS="acme, other" -- take "https://github.com/ACME/widget/pull/2"
check $([ "$RC" = 0 ] && grep -q '^GET repos/ACME/widget/issues/2/comments' "$S/gh.log"; echo $?) "owner list is comma/space separated and case-insensitive" "rc=$RC out=$OUT"
reset_state
pc LOOMWRIGHT_CLAIM_HOLDER=pr-merge LOOMWRIGHT_CLAIM_LEASE_MIN=500 -- take "https://github.com/someone-else/repo/pull/3"
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=out_of_scope" ]; echo $?) "out of scope is a no-op before holder/lease validation" "rc=$RC out=$OUT"
NOGH="$T/nogh"; mkdir -p "$NOGH"
for tool in jq tr sed mktemp rm grep; do
  p="$(command -v "$tool")" && ln -s "$p" "$NOGH/$tool"
done
reset_state
env "${UNSET[@]}" PATH="$NOGH" STUB_DIR="$S" LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit LOOMWRIGHT_CLAIM_HOLDER="$ME" "$BASH" "$SUT" take "$URL" >"$T/o" 2>"$T/e"; RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=gh_unavailable" ] && [ ! -s "$S/gh.log" ]; echo $?) "no gh on PATH ⇒ skipped reason=gh_unavailable" "rc=$RC out=$OUT"
pc LOOMWRIGHT_GH_BIN="$T/missing-gh" -- assert "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=gh_unavailable" ] && [ ! -s "$S/gh.log" ]; echo $?) "LOOMWRIGHT_GH_BIN not resolving ⇒ gh_unavailable" "rc=$RC out=$OUT"

echo "== A14: holder resolution and sanitising =="
reset_state
pc LOOMWRIGHT_CLAIM_HOLDER= STUB_HOSTNAME="My Mac.local" -- holder --run-id r1
check $([ "$RC" = 0 ] && [ "$OUT" = "loomwright@My-Mac/r1" ]; echo $?) "host 'My Mac.local' ⇒ loomwright@My-Mac/<id>" "rc=$RC out=$OUT"
GEN_HOLDER="$OUT"
LONG150="$(printf 'r%.0s' $(seq 1 150))"
pc LOOMWRIGHT_CLAIM_HOLDER= STUB_HOSTNAME="My Mac.local" -- holder --run-id "$LONG150"
check $([ "$RC" = 0 ] && [ "${#OUT}" = 100 ] && [ "${OUT#loomwright@My-Mac/r}" != "$OUT" ]; echo $?) "150-char run id ⇒ a 100-char holder" "rc=$RC len=${#OUT}"
LONG_HOLDER="$OUT"
pc LOOMWRIGHT_CLAIM_HOLDER= STUB_HOSTNAME="$(printf 'h%.0s' $(seq 1 60))" -- holder --run-id 'a b*c'
check $([ "$RC" = 0 ] && [ "$OUT" = "loomwright@$(printf 'h%.0s' $(seq 1 40))/a-b-c" ]; echo $?) "host cut to 40 chars; disallowed run-id chars ⇒ -" "out=$OUT"
pc LOOMWRIGHT_CLAIM_HOLDER= STUB_HOSTNAME="" -- holder --run-id r1
check $([ "$RC" = 2 ]; echo $?) "empty hostname ⇒ exit 2 (no host-less id)" "rc=$RC out=$OUT"
pc LOOMWRIGHT_CLAIM_HOLDER="loomwright@x y" -- holder
check $([ "$RC" = 2 ]; echo $?) "a space in the env value ⇒ exit 2" "rc=$RC out=$OUT"
pc LOOMWRIGHT_CLAIM_HOLDER=pr-merge -- holder
check $([ "$RC" = 2 ]; echo $?) "env pr-merge (no loomwright@ prefix) ⇒ exit 2" "rc=$RC out=$OUT"
pc -- holder --holder orca-bot@my-mac
check $([ "$RC" = 2 ]; echo $?) "flag orca-bot@my-mac ⇒ exit 2" "rc=$RC"
pc -- holder --holder 'loomwright@a*b'
check $([ "$RC" = 2 ]; echo $?) "flag failing HOLDER_RE ⇒ exit 2 (refused, never rewritten)" "rc=$RC out=$OUT"
pc -- holder --holder loomwright@flag/1 --run-id r1
check $([ "$RC" = 0 ] && [ "$OUT" = "loomwright@flag/1" ]; echo $?) "--holder wins over env and --run-id" "out=$OUT"
pc -- holder --run-id r1
check $([ "$RC" = 0 ] && [ "$OUT" = "$ME" ]; echo $?) "env wins over the generated id" "out=$OUT"
pc LOOMWRIGHT_CLAIM_HOLDER= -- holder
check $([ "$RC" = 2 ]; echo $?) "no flag, no env, no --run-id ⇒ exit 2" "rc=$RC"
pc LOOMWRIGHT_CLAIM_HOLDER=pr-merge -- take "$URL"
check $([ "$RC" = 2 ] && [ ! -s "$S/gh.log" ]; echo $?) "take with an invalid holder ⇒ exit 2, no gh call" "rc=$RC log=$(ghlog)"
reset_state
pc LOOMWRIGHT_CLAIM_HOLDER= -- take "$URL"
check $([ "$RC" = 2 ] && [ ! -s "$S/gh.log" ]; echo $?) "take never generates a holder ⇒ exit 2 without flag/env" "rc=$RC"

echo "== A15: session-check (no GitHub call) =="
reset_state
sc() { env "${UNSET[@]}" PATH="$BIN:$PATH" STUB_DIR="$S" "$@" "$BASH" "$SUT" session-check "$ME" >"$T/o" 2>"$T/e"; RC=$?; OUT="$(cat "$T/o")"; cat "$T/o" "$T/e" >> "$T/transcript"; }
sc LOOMWRIGHT_CLAIM_HOLDER="$ME"
check $([ "$RC" = 0 ] && [ -z "$OUT" ]; echo $?) "env == holder ⇒ exit 0" "rc=$RC out=$OUT"
sc
check $([ "$RC" = 13 ] && [ "$OUT" = "session_mismatch session=unset holder=$ME" ]; echo $?) "env unset ⇒ 13 session=unset" "rc=$RC out=$OUT"
sc LOOMWRIGHT_CLAIM_HOLDER=loomwright@other/2
check $([ "$RC" = 13 ] && [ "$OUT" = "session_mismatch session=loomwright@other/2 holder=$ME" ]; echo $?) "env different ⇒ 13" "rc=$RC out=$OUT"
check $([ ! -s "$S/gh.log" ]; echo $?) "session-check made no gh call"

echo "== A1 / A13: fresh take =="
reset_state; label loomwright:parked
pc -- take "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "taken holder=$ME lease_until=$LEASE60 comment=1000" ]; echo $?) "free PR ⇒ taken holder= lease_until=now+60m comment=" "rc=$RC out=$OUT err=$ERR"
check $([ "$(jq length "$S/comments.json")" = 1 ] && [ "$(ghcount '^POST .*/comments$')" = 1 ]; echo $?) "exactly one comment posted"
FIRST_LINE="$(body_of 1000 | sed -n 1p)"
check $([ "$FIRST_LINE" = "$(marker "$ME" loomwright "$LEASE60")" ]; echo $?) "the comment's first line is the v1 marker" "$FIRST_LINE"
EXPECT_ORDER="GET repos/vikashruhilgit/sandbox/issues/7/comments?per_page=100
POST repos/vikashruhilgit/sandbox/issues/7/comments
GET repos/vikashruhilgit/sandbox/issues/7/comments?per_page=100
POST repos/vikashruhilgit/sandbox/issues/7/labels loomwright:claimed
DELETE repos/vikashruhilgit/sandbox/issues/7/labels/loomwright%3Aparked"
check $([ "$(ghlog)" = "$EXPECT_ORDER" ]; echo $?) "read, post, re-read, THEN claimed label, THEN parked removal" "$(ghlog | tr '\n' '|')"
check $(has_label loomwright:claimed && ! has_label loomwright:parked; echo $?) "loomwright:claimed added, loomwright:parked removed"
reset_state
pc -- take "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "taken holder=$ME lease_until=$LEASE60 comment=1000" ]; echo $?) "parked label absent (404) is not a failure" "out=$OUT"
reset_state; label loomwright:parked
pc STUB_FAIL="DELETE#1" -- take "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "taken holder=$ME lease_until=$LEASE60 comment=1000 parked_label=remove_failed" ] && has_comment 1000 && has_label loomwright:claimed; echo $?) \
  "failed parked removal reported, take not undone" "rc=$RC out=$OUT"
reset_state; add_marker 5 $((NOW - 7200)) "$RIVAL" $((NOW - 60))
pc -- take "$URL"
check $([ "$RC" = 0 ] && ! has_comment 5 && has_comment 1000; echo $?) "free take deletes expired markers (best effort)" "rc=$RC out=$OUT"
reset_state
pc STUB_FAIL="POST#2" -- take "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "taken holder=$ME lease_until=$LEASE60 comment=1000 claimed_label=add_failed" ] && has_comment 1000; echo $?) \
  "failed claimed-label add reported, take not undone" "rc=$RC out=$OUT"

echo "== A2: held by another =="
reset_state; add_marker 10 $((NOW - 600)) "$RIVAL" $((NOW + 1800))
pc -- take "$URL"
check $([ "$RC" = 10 ] && [ "$OUT" = "held holder=$RIVAL kind=loomwright lease_until=$(iso $((NOW + 1800)))" ] && [ "$(ghlog)" = "GET repos/vikashruhilgit/sandbox/issues/7/comments?per_page=100" ]; echo $?) \
  "live rival ⇒ held …, exit 10, writes nothing" "rc=$RC out=$OUT log=$(ghlog | tr '\n' '|')"
reset_state; add_marker 10 $((NOW - 600)) "orca-bot@my-mac" $((NOW + 1800)) MEMBER orca-bot
pc -- take "$URL"
check $([ "$RC" = 10 ] && [ "${OUT#held holder=orca-bot@my-mac kind=orca-bot }" != "$OUT" ]; echo $?) "an orca-bot marker from a MEMBER holds it" "out=$OUT"

echo "== A3 / A13: take as renew =="
reset_state; label loomwright:parked; label loomwright:claimed
add_marker 50 $((NOW - 900)) "$ME" $((NOW + 600)); add_marker 60 $((NOW - 800)) "$ME" $((NOW + 900))
pc -- take "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "renewed holder=$ME lease_until=$LEASE60 comment=50" ]; echo $?) "our live marker ⇒ renewed …, exit 0" "rc=$RC out=$OUT err=$ERR"
check $([ "$(body_of 50 | sed -n 1p)" = "$(marker "$ME" loomwright "$LEASE60")" ] && ! has_comment 60 && [ "$(jq length "$S/comments.json")" = 1 ]; echo $?) \
  "edited in place, duplicate deleted, never a second marker"
check $([ "$(ghcount '^POST .*/comments$')" = 0 ] && [ "$(ghcount '^PATCH ')" = 1 ] && ! has_label loomwright:parked; echo $?) "no POST; one PATCH; parked removed"

echo "== A4 / A13: lost race =="
reset_state; label loomwright:parked
jq -n --arg b "$(marker "$RIVAL" loomwright "$(iso $((NOW + 1800)))")" --arg at "$(iso $((NOW - 5)))" \
  '{id: 1500, created_at: $at, author_association: "COLLABORATOR", body: $b, user: {login: "r"}}' > "$S/rival.json"
pc -- take "$URL"
check $([ "$RC" = 10 ] && [ "$OUT" = "held holder=$RIVAL kind=loomwright lease_until=$(iso $((NOW + 1800))) reason=lost-race" ]; echo $?) \
  "rival created earlier appears before the re-read ⇒ held … reason=lost-race, exit 10" "rc=$RC out=$OUT"
check $(! has_comment 1000 && has_comment 1500 && ! has_label loomwright:claimed && has_label loomwright:parked; echo $?) \
  "own comment deleted; claimed not added; parked kept"

echo "== A5: markers that never count (each ⇒ the PR reads free, so take posts) =="
counts_case() { # <desc> <expect counts 0|1> <body> [assoc]
  reset_state; add_comment 10 $((NOW - 600)) "${4-OWNER}" "$3"
  pc -- take "$URL"
  if [ "$2" = 1 ]; then check $([ "$RC" = 10 ]; echo $?) "counts: $1" "rc=$RC out=$OUT"
  else check $([ "$RC" = 0 ] && [ "${OUT#taken }" != "$OUT" ]; echo $?) "ignored: $1" "rc=$RC out=$OUT"; fi
}
LIVE="$(iso $((NOW + 1800)))"
for a in NONE CONTRIBUTOR FIRST_TIME_CONTRIBUTOR FIRST_TIMER MANNEQUIN ""; do
  counts_case "author_association '${a}'" 0 "$(marker "$RIVAL" loomwright "$LIVE")" "$a"
done
for a in OWNER MEMBER COLLABORATOR; do counts_case "author_association $a" 1 "$(marker "$RIVAL" loomwright "$LIVE")" "$a"; done
counts_case "version v2" 0 "<!-- loomwright-claim v2 holder=$RIVAL kind=loomwright lease_until=$LIVE -->"
counts_case "kind human" 0 "$(marker "$RIVAL" human "$LIVE")"
counts_case "invalid holder" 0 "$(marker 'bad*holder' loomwright "$LIVE")"
counts_case "marker mid-body" 1 "intro text $(marker "$RIVAL" loomwright "$LIVE") trailing"
counts_case "first match wins (first is invalid)" 0 "$(marker "$RIVAL" human "$LIVE")
$(marker "$RIVAL" loomwright "$LIVE")"
counts_case "double space between fields" 0 "<!-- loomwright-claim v1 holder=$RIVAL  kind=loomwright lease_until=$LIVE -->"
reset_state; jq -n --arg b "$(marker "$RIVAL" loomwright "$LIVE")" --arg at "$(iso $((NOW - 600)))" '[{id: 10, created_at: $at, body: $b}]' > "$S/comments.json"
pc -- take "$URL"; check $([ "$RC" = 0 ]; echo $?) "ignored: author_association missing" "rc=$RC out=$OUT"

echo "== A6: ordering and expiry =="
reset_state; add_marker 20 $((NOW - 100)) loomwright@first/x $((NOW + 1800)); add_marker 10 $((NOW - 50)) loomwright@second/y $((NOW + 1800))
pc -- take "$URL"
check $([ "$RC" = 10 ] && [ "${OUT#held holder=loomwright@first/x }" != "$OUT" ]; echo $?) "earlier created_at wins over a lower id" "out=$OUT"
reset_state; add_marker 31 $((NOW - 100)) loomwright@q/2 $((NOW + 1800)); add_marker 30 $((NOW - 100)) loomwright@p/1 $((NOW + 1800))
pc -- take "$URL"
check $([ "$RC" = 10 ] && [ "${OUT#held holder=loomwright@p/1 }" != "$OUT" ]; echo $?) "same created_at ⇒ lower comment id wins" "out=$OUT"
reset_state; add_marker 5 $((NOW - 200)) loomwright@old/1 $((NOW - 1)); add_marker 6 $((NOW - 100)) loomwright@new/2 $((NOW + 1800))
pc -- take "$URL"
check $([ "$RC" = 10 ] && [ "${OUT#held holder=loomwright@new/2 }" != "$OUT" ]; echo $?) "an earlier EXPIRED marker never counts" "out=$OUT"
reset_state; add_marker 5 $((NOW - 200)) "$RIVAL" "$NOW"
pc -- take "$URL"
check $([ "$RC" = 0 ]; echo $?) "now == lease_until ⇒ expired (free)" "rc=$RC out=$OUT"
reset_state; add_marker 5 $((NOW - 200)) "$RIVAL" $((NOW + 1))
pc -- take "$URL"
check $([ "$RC" = 10 ]; echo $?) "now == lease_until - 1s ⇒ live" "rc=$RC out=$OUT"
reset_state; add_marker 5 $((NOW - 200)) "$ME" $((NOW + 1800)); add_marker 6 $((NOW - 100)) "$RIVAL" $((NOW + 1800))
cp "$S/comments.json" "$S/two.json"
jq -c '[.[1], .[0]]' "$S/two.json" > "$S/comments.json"
pc STUB_PAGES=2 -- assert "$URL"
check $([ "$RC" = 0 ]; echo $?) "two pages are flattened and re-sorted (ours, earlier, on page 2)" "rc=$RC out=$OUT"

echo "== A7: renew / renew-if-due =="
reset_state; add_marker 50 $((NOW - 7200)) "$ME" $((NOW - 10))
pc -- renew "$URL"
check $([ "$RC" = 11 ] && [ "$OUT" = "expired holder=$ME" ] && [ "$(ghcount -v '^GET ')" = 0 ]; echo $?) "our marker expired ⇒ expired, exit 11, writes nothing" "rc=$RC out=$OUT"
reset_state
pc -- renew "$URL"
check $([ "$RC" = 11 ] && [ "$OUT" = "not_held holder=$ME" ]; echo $?) "no marker of ours ⇒ not_held, exit 11" "rc=$RC out=$OUT"
reset_state; add_marker 10 $((NOW - 600)) "$RIVAL" $((NOW + 1800))
pc -- renew "$URL"
check $([ "$RC" = 10 ] && [ "$(ghcount -v '^GET ')" = 0 ]; echo $?) "someone else live ⇒ held, exit 10" "rc=$RC out=$OUT"
reset_state; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 600))
pc -- renew "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "renewed holder=$ME lease_until=$LEASE60 comment=50" ] && [ "$(ghcount '^POST ')" = 0 ]; echo $?) "live claim ⇒ renewed in place" "rc=$RC out=$OUT"

echo "== A16: lease range and renew-if-due =="
reset_state
pc LOOMWRIGHT_CLAIM_LEASE_MIN=120 -- take "$URL"
check $([ "$RC" = 0 ] && [ "$(body_of 1000 | sed -n 1p)" = "$(marker "$ME" loomwright "$(iso $((NOW + 7200)))")" ]; echo $?) "lease 120 ⇒ lease_until = now+120m" "rc=$RC out=$OUT"
pc LOOMWRIGHT_CLAIM_LEASE_MIN=10 -- renew "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "renewed holder=$ME lease_until=$(iso $((NOW + 600))) comment=1000" ]; echo $?) "lease 10 accepted" "rc=$RC out=$OUT"
for bad in 121 9 0 abc 60m 060 -5 1000; do
  reset_state
  pc LOOMWRIGHT_CLAIM_LEASE_MIN="$bad" -- take "$URL"
  check $([ "$RC" = 2 ] && [ ! -s "$S/gh.log" ]; echo $?) "LOOMWRIGHT_CLAIM_LEASE_MIN=$bad ⇒ exit 2, no gh call" "rc=$RC"
done
reset_state; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 1860))
pc -- renew-if-due "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "not_due holder=$ME lease_until=$(iso $((NOW + 1860))) remaining_s=1860" ] && [ "$(ghcount -v '^GET ')" = 0 ]; echo $?) \
  "31 min of a 60 min lease left ⇒ not_due, writes nothing" "rc=$RC out=$OUT"
reset_state; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 1800))
pc -- renew-if-due "$URL"
check $([ "$RC" = 0 ] && [ "${OUT#not_due }" != "$OUT" ]; echo $?) "exactly half left ⇒ not_due (renews only UNDER half)" "out=$OUT"
reset_state; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 1740))
pc -- renew-if-due "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "renewed holder=$ME lease_until=$LEASE60 comment=50" ]; echo $?) "29 min left ⇒ renewed" "rc=$RC out=$OUT"
reset_state; add_marker 50 $((NOW - 7200)) "$ME" $((NOW - 1))
pc -- renew-if-due "$URL"
check $([ "$RC" = 11 ]; echo $?) "renew-if-due on an expired claim ⇒ 11" "rc=$RC out=$OUT"

echo "== A12: assert =="
reset_state; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 1800))
pc -- assert "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "asserted holder=$ME lease_until=$(iso $((NOW + 1800))) remaining_s=1800" ] && [ "$(ghcount -v '^GET ')" = 0 ]; echo $?) "live, 30 min left ⇒ 0, writes nothing" "rc=$RC out=$OUT"
reset_state; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 300))
pc -- assert "$URL"; check $([ "$RC" = 0 ]; echo $?) "exactly 5 min left ⇒ 0" "rc=$RC out=$OUT"
reset_state; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 299))
pc -- assert "$URL"; check $([ "$RC" = 11 ] && [ "${OUT#expiring }" != "$OUT" ]; echo $?) "under 5 min left ⇒ expiring, 11" "rc=$RC out=$OUT"
reset_state; add_marker 10 $((NOW - 600)) "$RIVAL" $((NOW + 1800))
pc -- assert "$URL"; check $([ "$RC" = 10 ]; echo $?) "someone else holds it ⇒ 10" "rc=$RC"
reset_state
pc -- assert "$URL"; check $([ "$RC" = 11 ] && [ "$(ghcount -v '^GET ')" = 0 ]; echo $?) "free ⇒ 11, writes nothing" "rc=$RC"

echo "== A11: unreadable ⇒ exit 12 (release stays 0) =="
reset_state
pc STUB_FAIL="GET#1" -- take "$URL"
check $([ "$RC" = 12 ] && [ "$OUT" = "unreadable reason=gh: HTTP 502: Bad Gateway" ] && [ "$(ghcount -v '^GET ')" = 0 ]; echo $?) "read fails ⇒ unreadable reason=<first error line>, 12" "rc=$RC out=$OUT"
pc STUB_GARBAGE="GET#1" -- take "$URL"
check $([ "$RC" = 12 ] && [ "${OUT#unreadable reason=unparseable comments JSON}" != "$OUT" ]; echo $?) "non-JSON comments ⇒ 12" "rc=$RC out=$OUT"
echo '{"message":"Bad credentials"}' > "$S/comments.json"
pc -- assert "$URL"
check $([ "$RC" = 12 ]; echo $?) "a page that is not an array ⇒ 12" "rc=$RC out=$OUT"
reset_state; jq -n '[{id: "x", created_at: "2026-11-28T11:00:00Z", body: ""}]' > "$S/comments.json"
pc -- assert "$URL"; check $([ "$RC" = 12 ]; echo $?) "a comment without a numeric id ⇒ 12" "rc=$RC"
reset_state
pc STUB_FAIL="POST#1" -- take "$URL"
check $([ "$RC" = 12 ] && [ "$(jq length "$S/comments.json")" = 0 ]; echo $?) "comment create fails ⇒ 12" "rc=$RC out=$OUT"
reset_state
pc STUB_FAIL="GET#2" -- take "$URL"
check $([ "$RC" = 12 ] && ! has_comment 1000 && ! has_label loomwright:claimed; echo $?) "re-read fails ⇒ 12, own comment deleted" "rc=$RC out=$OUT"
reset_state
pc STUB_CREATE_ASSOC=NONE -- take "$URL"
check $([ "$RC" = 12 ] && [ "${OUT#unreadable reason=claim comment 1000 }" != "$OUT" ] && ! has_comment 1000 && ! has_label loomwright:claimed; echo $?) \
  "own comment does not read back as a counting marker ⇒ 12, deleted" "rc=$RC out=$OUT"
reset_state; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 600))
pc STUB_FAIL="PATCH#1" -- renew "$URL"; check $([ "$RC" = 12 ]; echo $?) "renew edit fails ⇒ 12" "rc=$RC out=$OUT"
pc STUB_FAIL="GET#1" -- assert "$URL"; check $([ "$RC" = 12 ]; echo $?) "assert read fails ⇒ 12" "rc=$RC"
pc STUB_FAIL="GET#1" -- release "$URL"
check $([ "$RC" = 0 ] && [ "${OUT#release_failed reason=}" != "$OUT" ]; echo $?) "release read fails ⇒ release_failed, exit 0" "rc=$RC out=$OUT"

echo "== A8: release =="
reset_state; label loomwright:claimed
add_marker 50 $((NOW - 600)) "$ME" $((NOW + 600)); add_marker 51 $((NOW - 9000)) "$ME" $((NOW - 60)); add_marker 52 $((NOW - 9500)) "$RIVAL" $((NOW - 30))
pc -- release "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "released removed=2 label=removed" ] && ! has_comment 50 && ! has_comment 51 && has_comment 52 && ! has_label loomwright:claimed; echo $?) \
  "every marker of ours deleted (live and expired), label removed, others' comments kept" "rc=$RC out=$OUT"
reset_state; label loomwright:claimed
add_marker 50 $((NOW - 600)) "$ME" $((NOW + 600)); add_marker 60 $((NOW - 300)) "$RIVAL" $((NOW + 900))
pc -- release "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "released removed=1 label=kept" ] && has_label loomwright:claimed && has_comment 60; echo $?) "another live marker remains ⇒ label kept" "rc=$RC out=$OUT"
reset_state; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 600))
pc -- release "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "released removed=1 label=absent" ]; echo $?) "label already gone (404) ⇒ label=absent, exit 0" "rc=$RC out=$OUT"
reset_state; label loomwright:claimed; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 600))
pc STUB_FAIL="DELETE#1" -- release "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "released removed=0 label=kept delete_failed=1" ] && has_label loomwright:claimed; echo $?) \
  "our live marker could not be deleted ⇒ it still counts, label kept, exit 0" "rc=$RC out=$OUT"
reset_state; label loomwright:claimed
pc STUB_FAIL="DELETE#1" STUB_ERR="HTTP 500: boom" -- release "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "released removed=0 label=remove_failed" ]; echo $?) "label removal fails ⇒ reported, exit 0" "rc=$RC out=$OUT"
reset_state
pc LOOMWRIGHT_CLAIM_HOLDER=pr-merge -- release "$URL"
check $([ "$RC" = 0 ] && [ ! -s "$S/gh.log" ]; echo $?) "release with an invalid holder ⇒ exit 0, no gh call" "rc=$RC out=$OUT"
reset_state
pc -- release "https://github.com/vikashruhilgit/sandbox/issues/7"
check $([ "$RC" = 0 ] && [ "${OUT#release_failed reason=}" != "$OUT" ]; echo $?) "release with a bad pr_url ⇒ exit 0" "rc=$RC out=$OUT"

echo "== A17: parity with fixtures/pr-claim-contract-v1.json =="
check $(jq -e . "$FIX" >/dev/null; echo $?) "fixture is valid JSON"
check $([ "$(jq -r .holder_re "$FIX")" = '^[A-Za-z0-9._:@/+-]{1,100}$' ] \
  && [ "$(jq -r .marker_re "$FIX")" = '<!-- loomwright-claim v1 holder=(\S+) kind=(\S+) lease_until=(\S+) -->' ]; echo $?) "fixture carries HOLDER_RE and MARKER_RE"
MRE="$(jq -r .marker_re "$FIX")"; HRE="$(jq -r .holder_re "$FIX")"
reset_state
pc -- take "$URL"
L1="$(body_of 1000 | sed -n 1p)"; L2="$(body_of 1000 | sed -n 2p)"
render() { jq -r --arg h "$ME" --arg k loomwright --arg l "$LEASE60" "$1"' | gsub("\\$\\{holder\\}"; $h) | gsub("\\$\\{kind\\}"; $k) | gsub("\\$\\{leaseUntil\\}"; $l)' "$FIX"; }
check $([ "$L1" = "$(render .marker_template)" ]; echo $?) "written marker equals the reference serializeMarker form" "$L1"
check $([ "$L2" = "$(render .comment_line2_template)" ]; echo $?) "second line equals the reference claimCommentBody line" "$L2"
check $(jq -en --arg s "$L1" --arg re "$MRE" '$s | test($re)' >/dev/null; echo $?) "written marker matches MARKER_RE"
CAP="$(jq -rn --arg s "$L1" --arg re "$MRE" '[$s | match($re) | .captures[].string] | join(" ")')"
check $([ "$CAP" = "$ME loomwright $LEASE60" ]; echo $?) "MARKER_RE captures holder, kind, lease_until" "$CAP"
for h in "$GEN_HOLDER" "$LONG_HOLDER" "$ME"; do
  check $(jq -en --arg s "$h" --arg re "$HRE" '$s | test($re)' >/dev/null; echo $?) "holder output matches HOLDER_RE: ${h:0:40}"
done
check $([ "$(jq -r .claim_label "$FIX")" = loomwright:claimed ] && grep -qF "CLAIM_LABEL='loomwright:claimed'" "$SUT" \
  && [ "$(jq -r .max_lease_minutes "$FIX")" = 120 ] && grep -qx 'LEASE_MAX_MIN=120' "$SUT" \
  && [ "$(jq -c .kinds "$FIX")" = '["orca-bot","loomwright"]' ] && grep -qF 'select($k == "orca-bot" or $k == "loomwright")' "$SUT" \
  && [ "$(jq -c .trusted_associations "$FIX")" = '["OWNER","MEMBER","COLLABORATOR"]' ]; echo $?) "labels, kinds, associations and lease cap match the fixture"
n="$(jq '.holder_cases | length' "$FIX")"; i=0
while [ "$i" -lt "$n" ]; do
  h="$(jq -r ".holder_cases[$i].holder" "$FIX")"; v="$(jq -r ".holder_cases[$i].valid" "$FIX")"
  re_ok="$(jq -rn --arg s "$h" --arg re "$HRE" '$s | test($re)')"
  check $([ "$re_ok" = "$v" ]; echo $?) "fixture case agrees with HOLDER_RE: '${h:0:30}' valid=$v"
  case "$h" in
    loomwright@*|'')
      pc -- holder --holder "$h"
      if [ "$v" = true ]; then check $([ "$RC" = 0 ] && [ "$OUT" = "$h" ]; echo $?) "explicit holder accepted: '${h:0:30}'" "rc=$RC"
      else check $([ "$RC" = 2 ]; echo $?) "explicit holder refused: '${h:0:30}'" "rc=$RC"; fi ;;
  esac
  if [ -n "$h" ]; then
    counts_case "reader holder rule: '${h:0:30}'" "$([ "$v" = true ] && echo 1 || echo 0)" "$(marker "$h" loomwright "$LIVE")" COLLABORATOR
  fi
  i=$((i + 1))
done
# The fixture's lease cases are written for 12:30Z on the suite's own day; NOW is 12:00Z that day.
n="$(jq '.lease_cases | length' "$FIX")"; i=0
while [ "$i" -lt "$n" ]; do
  l="$(jq -r ".lease_cases[$i].lease_until" "$FIX")"; c="$(jq -r ".lease_cases[$i].counts" "$FIX")"
  counts_case "lease_until '$l'" "$([ "$c" = true ] && echo 1 || echo 0)" "$(marker "$RIVAL" loomwright "$l")"
  i=$((i + 1))
done
# Known divergences from claim.ts's Date.parse leniency (docs/evidence/pr-claim-live.md): the
# fractional-second, offset, minute-precision and no-Z forms are pinned as NOT counting, so none can
# drop out unseen.
check $([ "$(jq -c '[.lease_cases[] | select(.divergence == "claim_ts_date_parse") | [.lease_until, .counts]]' "$FIX")" \
  = '[["2026-11-28T12:30:00.123Z",false],["2026-11-28T12:30:00+00:00",false],["2026-11-28T12:30Z",false],["2026-11-28T12:30:00",false]]' ]; echo $?) \
  "fixture pins the .123Z fraction, +00:00, minute-precision and no-Z lease forms as not counting (claim.ts divergence)"

echo "== D1 / D3: strict lease_until — fixtures/lease-until-vectors.json through the marker reader =="
VEC="$HERE/fixtures/pr-claim/lease-until-vectors.json"
check $(jq -e '(.accept | length) > 0 and (.reject | length) > 0' "$VEC" >/dev/null; echo $?) "lease-until-vectors.json is valid JSON with accept and reject vectors"
ARE="$(jq -r .accept_re "$VEC")"
check $([ "$ARE" = '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' ]; echo $?) "the fixture's accept_re is the spec's strict form" "$ARE"
# Every vector is later than the fixture's `now`, so a reject a lenient parse let through would be
# LIVE (held, exit 10) rather than reading free by being in the past.
VNOW="$(jq -r '.now | fromdateiso8601' "$VEC")"
VLEASE="$(iso $((VNOW + 3600)))"
vector_case() { # <expect counts 0|1> <lease_until>
  reset_state; add_comment 10 $((NOW - 600)) COLLABORATOR "$(marker "$RIVAL" loomwright "$2")"
  pc LOOMWRIGHT_CLAIM_NOW="$VNOW" -- take "$URL"
  if [ "$1" = 1 ]; then
    check $([ "$RC" = 10 ] && [ "$OUT" = "held holder=$RIVAL kind=loomwright lease_until=$2" ]; echo $?) "accept vector counts (live, held): '$2'" "rc=$RC out=$OUT"
  else
    check $([ "$RC" = 0 ] && [ "$OUT" = "taken holder=$ME lease_until=$VLEASE comment=1000" ]; echo $?) "reject vector never counts (the PR reads free): '$2'" "rc=$RC out=$OUT"
  fi
}
DEF="$(sed -n '/^def lease_epoch_strict:/,/else null end;/p' "$SUT")"
check $([ -n "$DEF" ] && [ "$(grep -c '| lease_epoch_strict)' "$SUT")" = 1 ] \
  && grep -qF '($c.created_at | ts_epoch) as $ce' "$SUT" && grep -qF '($l | lease_epoch_strict) as $le' "$SUT"; echo $?) \
  "one jq def lease_epoch_strict, used once, for lease_until only; created_at keeps ts_epoch"
strict_of() { jq -nc --arg s "$1" "$DEF"' $s | lease_epoch_strict' 2>&1; }
for kind in accept reject; do
  n="$(jq ".$kind | length" "$VEC")"; i=0
  while [ "$i" -lt "$n" ]; do
    l="$(jq -r ".${kind}[$i].lease_until" "$VEC")"
    if [ "$kind" = accept ]; then
      check $([[ "$l" =~ $ARE ]]; echo $?) "accept vector matches accept_re: '$l'"
      vector_case 1 "$l"
      e="$(strict_of "$l")"
      check $([ "$e" = "$(jq -n --arg s "$l" '$s | fromdateiso8601')" ]; echo $?) "lease_epoch_strict gives the epoch of '$l'" "got=$e"
    else
      vector_case 0 "$l"
      e="$(strict_of "$l")"
      check $([ "$e" = null ]; echo $?) "lease_epoch_strict is null for '$l'" "got=$e"
    fi
    i=$((i + 1))
  done
done

echo "== D2: every lease pr-claim.sh writes is the strict form =="
reset_state
pc -- take "$URL"; W1="${OUT#*lease_until=}"; W1="${W1%% *}"; B1="$(body_of 1000 | sed -n 1p)"
pc LOOMWRIGHT_CLAIM_NOW=$((NOW + 1900)) -- renew-if-due "$URL"; W2="${OUT#*lease_until=}"; W2="${W2%% *}"; R2="$OUT"
pc LOOMWRIGHT_CLAIM_NOW=$((NOW + 2000)) -- renew "$URL"; W3="${OUT#*lease_until=}"; W3="${W3%% *}"; B3="$(body_of 1000 | sed -n 1p)"
check $([ "${R2#renewed }" != "$R2" ]; echo $?) "control: renew-if-due under half the lease renewed" "$R2"
bad=""
for w in "$W1" "$W2" "$W3" "${B1#*lease_until=}" "${B3#*lease_until=}"; do
  w="${w% -->}"
  [[ "$w" =~ $ARE ]] || bad="$bad '$w'"
done
check $([ -z "$bad" ]; echo $?) "take, renew-if-due and renew write lease_until in the accept_re form (result line and marker)" "$bad"

echo "== D4: scope probe — the scope check alone, no GitHub call =="
reset_state
pc -- scope "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "in_scope" ] && [ ! -s "$S/gh.log" ]; echo $?) "in-scope owner with gh ⇒ in_scope, exit 0, empty gh log" "rc=$RC out=$OUT log=$(ghlog)"
pc LOOMWRIGHT_CLAIM_OWNERS="acme, Other" -- scope "https://github.com/other/widget/pull/2"
check $([ "$RC" = 0 ] && [ "$OUT" = "in_scope" ] && [ ! -s "$S/gh.log" ]; echo $?) "scope reads LOOMWRIGHT_CLAIM_OWNERS (comma/space, case-insensitive)" "rc=$RC out=$OUT"
pc -- scope "https://github.com/someone-else/repo/pull/3"
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=out_of_scope" ] && [ ! -s "$S/gh.log" ]; echo $?) "out-of-scope owner ⇒ skipped reason=out_of_scope, exit 0, empty gh log" "rc=$RC out=$OUT"
pc LOOMWRIGHT_CLAIM_OWNERS="acme" -- scope "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=out_of_scope" ]; echo $?) "an owner the list does not name is out of scope for scope too" "rc=$RC out=$OUT"
pc LOOMWRIGHT_GH_BIN="$T/missing-gh" -- scope "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=gh_unavailable" ] && [ ! -s "$S/gh.log" ]; echo $?) "no gh ⇒ skipped reason=gh_unavailable, exit 0" "rc=$RC out=$OUT"
for bad in "https://github.com/vikashruhilgit/sandbox/issues/7" "vikashruhilgit/sandbox#7" ""; do
  pc -- scope ${bad:+"$bad"}
  check $([ "$RC" = 2 ] && [ ! -s "$S/gh.log" ]; echo $?) "scope with a bad or missing pr_url ⇒ exit 2: '$bad'" "rc=$RC out=$OUT"
done
pc LOOMWRIGHT_CLAIM_HOLDER=pr-merge LOOMWRIGHT_CLAIM_LEASE_MIN=500 LOOMWRIGHT_CLAIM_NOW=soon -- scope "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "in_scope" ] && [ ! -s "$S/gh.log" ]; echo $?) "scope validates no holder, lease or clock" "rc=$RC out=$OUT err=$ERR"
pc LOOMWRIGHT_CLAIM_HOLDER= -- scope "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "in_scope" ]; echo $?) "scope needs no holder in the session" "rc=$RC out=$OUT"
pc -- scope "$URL" --holder "$ME"
check $([ "$RC" = 2 ]; echo $?) "scope takes no --holder (exit 2)" "rc=$RC"
check $(grep -qE '^#   pr-claim\.sh scope +<pr_url>' "$SUT" && grep -qF 'pr-claim.sh scope <pr_url>' "$SUT"; echo $?) "the USAGE header and the usage text document pr-claim.sh scope"

# ================================================================ Part B — scope is opt-in
# The B1 legs run with the scope setting UNSET (PC_NO_OWNERS=1) or EMPTY, a live marker of ours and an
# executable on-park hook, so a call that wrongly ran would show in the gh log or the shared log.
. "$PLUGIN/scripts/wait-lib.sh"
P="vikashruhilgit/sandbox"
HEAD40="0123456789abcdef0123456789abcdef01234567"
# the on-park hook stub: records its argc, its five env words and its stdin, then answers. STUB_HOOK_OUT
# (stdout), STUB_HOOK_RC (exit, default 0), STUB_HOOK_SLEEP (seconds: a child that would write
# hook.after when it wakes, so a child surviving the watchdog kill leaves a file behind).
HOOK="$BIN/lw-on-park"
cat > "$HOOK" <<'EOF'
#!/usr/bin/env bash
S="${STUB_DIR:?}"
cat > "$S/hook.stdin"
{ echo ">>> hook"; printf 'argc: %s\n' "$#"
  printf 'repo: %s\npr: %s\nholder: %s\nhead: %s\nreason: %s\n' "${repo-<unset>}" "${pr-<unset>}" "${holder-<unset>}" \
    "${head-<unset>}" "${reason-<unset>}"
  echo "<<< hook"; } >> "$S/shared.log"
if [ -n "${STUB_HOOK_SLEEP:-}" ]; then
  ( sleep "$STUB_HOOK_SLEEP"; echo alive > "$S/hook.after" ) &
  echo "$$ $!" > "$S/hook.pids"
  wait
fi
[ -z "${STUB_HOOK_OUT:-}" ] || printf '%s\n' "$STUB_HOOK_OUT"
exit "${STUB_HOOK_RC:-0}"
EOF
# node: never expected to run (D1) — any call lands in node.log
cat > "$BIN/node" <<'EOF'
#!/usr/bin/env bash
printf 'node %s\n' "$*" >> "${STUB_DIR:?}/node.log"
exit 0
EOF
chmod +x "$HOOK" "$BIN/node"
printf '#!/bin/sh\nexit 0\n' > "$T/hook-noexec"; chmod 644 "$T/hook-noexec"
mkdir -p "$T/hook-dir"

# events: one line per gh call and per stub block (`<tool> <argv joined by spaces>`), in order.
events() {
  awk '/^>>> / { tool = $2; args = ""; on = 1; next }
       /^<<< / { print tool args; on = 0; next }
       on && /^argv: / { args = args " " substr($0, 7); next }
       on { next }
       /^gh / { print }' "$S/shared.log"
}
nonget() { events | grep -v '^gh GET ' || true; }
# field_of <tool> <n> <field>: that field of the tool's n-th block, one value per line.
field_of() {
  awk -v t="$1" -v n="$2" -v f="$3: " '
    /^>>> / { if ($2 == t) k++; on = ($2 == t && k == n); next }
    /^<<< / { on = 0; next }
    on && index($0, f) == 1 { print substr($0, length(f) + 1) }' "$S/shared.log"
}
has_block() { grep -q "^>>> $1\$" "$S/shared.log"; }
park_state() { reset_state; label loomwright:claimed; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 1800)); rm -f "$S/hook.stdin" "$S/hook.after" "$S/hook.pids"; }
note_line() { printf 'pr-claim: park handover=%s reason=%s pr=%s#7' "$1" "$2" "$P"; }
has_err_line() { grep -qxF "$1" <<<"$ERR"; }
EV_HEAD="gh PRVIEW pr view 7 -R $P --json headRefOid"
EV_FB="gh DELETE repos/$P/issues/comments/50
gh DELETE repos/$P/issues/7/labels/loomwright%3Aclaimed
gh POST repos/$P/issues/7/labels loomwright:parked"

echo "== B1 / B2: scope is opt-in — LOOMWRIGHT_CLAIM_OWNERS unset, empty, a match, no match =="
check $(! grep -q 'DEFAULT_OWNERS' "$SUT"; echo $?) "B1: DEFAULT_OWNERS no longer exists in pr-claim.sh"
b1() { # <unset|empty> <subcommand> [extra args…]
  local mode="$1" sub="$2"; shift 2
  park_state
  if [ "$mode" = unset ]; then PC_NO_OWNERS=1 pc LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" -- "$sub" "$URL" "$@"
  else pc LOOMWRIGHT_CLAIM_OWNERS= LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" -- "$sub" "$URL" "$@"; fi
  check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=out_of_scope" ] && [ ! -s "$S/gh.log" ] && [ ! -s "$S/shared.log" ] \
    && [ -z "$ERR" ] && has_comment 50; echo $?) \
    "B1: owners $mode ⇒ $sub $* on $P skipped reason=out_of_scope, empty gh log, exit 0" "rc=$RC out=$OUT err=$ERR log=$(ghlog | tr '\n' '|')"
}
for mode in unset empty; do
  for sub in scope take renew renew-if-due assert release; do b1 "$mode" "$sub"; done
  b1 "$mode" release --parked --reason r
done
reset_state
pc LOOMWRIGHT_CLAIM_OWNERS="a,b" -- take "https://github.com/a/r/pull/2"
check $([ "$RC" = 0 ] && [ "${OUT#taken }" != "$OUT" ] && grep -q '^GET repos/a/r/issues/2/comments' "$S/gh.log"; echo $?) "B2: owners a,b ⇒ a repo of a is in scope and taken as today" "rc=$RC out=$OUT"
reset_state
pc LOOMWRIGHT_CLAIM_OWNERS="a,b" -- take "https://github.com/B/r/pull/2"
check $([ "$RC" = 0 ] && [ "${OUT#taken }" != "$OUT" ] && grep -q '^GET repos/B/r/issues/2/comments' "$S/gh.log"; echo $?) "B2: owners a,b ⇒ a repo of B is in scope (any case)" "rc=$RC out=$OUT"
pc LOOMWRIGHT_CLAIM_OWNERS="a,b" -- scope "https://github.com/A/r/pull/2"
check $([ "$RC" = 0 ] && [ "$OUT" = in_scope ]; echo $?) "B2: scope agrees (owner A ⇒ in_scope)" "rc=$RC out=$OUT"
reset_state
pc LOOMWRIGHT_CLAIM_OWNERS="a,b" -- take "https://github.com/c/r/pull/2"
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=out_of_scope" ] && [ ! -s "$S/gh.log" ]; echo $?) "B2: owners a,b ⇒ a repo of c is out of scope, no call" "rc=$RC out=$OUT"
pc LOOMWRIGHT_CLAIM_OWNERS="a,b" -- take "https://github.com/ab/r/pull/2"
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=out_of_scope" ] && [ ! -s "$S/gh.log" ]; echo $?) "B2: owners a,b ⇒ owner ab (no list entry) is out of scope" "rc=$RC out=$OUT"

# ================================================================ Part C — trusted bot logins
echo "== C1 / C2 / C3: LOOMWRIGHT_CLAIM_TRUSTED_BOTS — exact login AND user.type Bot =="
BOT="studio-app[bot]"
c_case() { # <desc> <expect counts 0|1> <login> <user.type> [VAR=val …]
  local desc="$1" want="$2" lg="$3" ty="$4"; shift 4
  reset_state; add_comment_by 10 $((NOW - 600)) CONTRIBUTOR "$lg" "$ty" "$(marker "$RIVAL" loomwright "$LIVE")"
  pc "$@" -- take "$URL"
  if [ "$want" = 1 ]; then
    check $([ "$RC" = 10 ] && [ "$OUT" = "held holder=$RIVAL kind=loomwright lease_until=$LIVE" ]; echo $?) "C: counts — $desc" "rc=$RC out=$OUT err=$ERR"
  else
    check $([ "$RC" = 0 ] && [ "${OUT#taken }" != "$OUT" ]; echo $?) "C: never counts — $desc" "rc=$RC out=$OUT err=$ERR"
  fi
}
c_case "a CONTRIBUTOR Bot marker whose login is listed" 1 "$BOT" Bot LOOMWRIGHT_CLAIM_TRUSTED_BOTS="$BOT"
c_case "the same login listed among others (comma list, spaces around entries)" 1 "$BOT" Bot LOOMWRIGHT_CLAIM_TRUSTED_BOTS="other[bot] , $BOT ,"
c_case "the same CONTRIBUTOR Bot marker, setting unset (only the three associations count)" 0 "$BOT" Bot
c_case "the same marker, setting empty" 0 "$BOT" Bot LOOMWRIGHT_CLAIM_TRUSTED_BOTS=
c_case "a listed login whose comment has user.type User" 0 "$BOT" User LOOMWRIGHT_CLAIM_TRUSTED_BOTS="$BOT"
c_case "a listed login with no user.type" 0 "$BOT" "" LOOMWRIGHT_CLAIM_TRUSTED_BOTS="$BOT"
c_case "a lookalike: the listed login as a prefix (studio-app[bot]x)" 0 "${BOT}x" Bot LOOMWRIGHT_CLAIM_TRUSTED_BOTS="$BOT"
c_case "a lookalike: the listed login as a suffix (evil-studio-app[bot])" 0 "evil-$BOT" Bot LOOMWRIGHT_CLAIM_TRUSTED_BOTS="$BOT"
c_case "a lookalike: a login the listed one contains (app[bot])" 0 "app[bot]" Bot LOOMWRIGHT_CLAIM_TRUSTED_BOTS="$BOT"
c_case "case-sensitive: Studio-App[bot] does not match studio-app[bot]" 0 "Studio-App[bot]" Bot LOOMWRIGHT_CLAIM_TRUSTED_BOTS="$BOT"
reset_state; add_comment_by 10 $((NOW - 600)) OWNER someone User "$(marker "$RIVAL" loomwright "$LIVE")"
pc LOOMWRIGHT_CLAIM_TRUSTED_BOTS="$BOT" -- take "$URL"
check $([ "$RC" = 10 ]; echo $?) "C1: an OWNER (User) marker still counts with the setting set" "rc=$RC out=$OUT"
# an entry not ending [bot] is ignored, with ONE stderr line per run (the take reads twice)
c_case "an entry without the [bot] suffix is ignored (studio-app, type Bot)" 0 "studio-app" Bot LOOMWRIGHT_CLAIM_TRUSTED_BOTS="studio-app"
check $([ "$(printf '%s\n' "$ERR" | grep -c 'trusted_bot_invalid')" = 1 ] && has_err_line "pr-claim: trusted_bot_invalid value=studio-app"; echo $?) \
  "C2: an invalid entry warns exactly once: pr-claim: trusted_bot_invalid value=studio-app (the take read twice)" "err=$ERR"
c_case "a valid entry beside an invalid one still counts" 1 "$BOT" Bot LOOMWRIGHT_CLAIM_TRUSTED_BOTS="[bot],$BOT"
check $([ "$(printf '%s\n' "$ERR" | grep -c 'trusted_bot_invalid')" = 1 ] && has_err_line "pr-claim: trusted_bot_invalid value=[bot]"; echo $?) \
  "C2: a bare [bot] entry (no login before the suffix) is invalid, one line" "err=$ERR"
c_case "an entry with a space before the suffix is ignored" 0 "my app[bot]" Bot LOOMWRIGHT_CLAIM_TRUSTED_BOTS="my app[bot]"
check $(has_err_line "pr-claim: trusted_bot_invalid value=my app[bot]"; echo $?) "C2: the space-carrying entry warns" "err=$ERR"
# a line break inside one entry cannot smuggle a second login in: the whole entry is invalid, and the
# warning stays ONE line (its line break shown as a space)
c_case "an entry carrying a line break (x<LF>studio-app[bot]) never trusts x" 0 "x" Bot LOOMWRIGHT_CLAIM_TRUSTED_BOTS="x
$BOT"
check $([ "$(printf '%s\n' "$ERR" | grep -c .)" = 1 ] && has_err_line "pr-claim: trusted_bot_invalid value=x $BOT"; echo $?) \
  "C2: the line-break entry is one invalid entry, one stderr line" "err=$ERR"
reset_state
pc LOOMWRIGHT_CLAIM_TRUSTED_BOTS="$BOT" -- take "$URL"
check $([ "$RC" = 0 ] && [ -z "$ERR" ]; echo $?) "C2: a valid list writes nothing on stderr" "rc=$RC err=$ERR"
# C3: the take of a run whose gh account is the listed App
reset_state
pc LOOMWRIGHT_CLAIM_TRUSTED_BOTS="$BOT" STUB_CREATE_ASSOC=CONTRIBUTOR STUB_CREATE_LOGIN="$BOT" STUB_CREATE_TYPE=Bot -- take "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "taken holder=$ME lease_until=$LEASE60 comment=1000" ] && has_comment 1000 && has_label loomwright:claimed; echo $?) \
  "C3: a take whose comment is authored by a listed bot (CONTRIBUTOR, type Bot) reads back as the holder ⇒ taken …, exit 0" "rc=$RC out=$OUT err=$ERR"
pc LOOMWRIGHT_CLAIM_TRUSTED_BOTS="$BOT" -- assert "$URL"
check $([ "$RC" = 0 ] && [ "${OUT#asserted holder=$ME }" != "$OUT" ]; echo $?) "C3: the listed bot's claim then asserts" "rc=$RC out=$OUT"
reset_state
pc STUB_CREATE_ASSOC=CONTRIBUTOR STUB_CREATE_LOGIN="$BOT" STUB_CREATE_TYPE=Bot -- take "$URL"
check $([ "$RC" = 12 ] && [ "${OUT#unreadable reason=claim comment 1000 on $P#7 did not read back}" != "$OUT" ] && ! has_comment 1000; echo $?) \
  "C3 control: the same take with the bot NOT listed ⇒ did not read back, exit 12, own comment deleted" "rc=$RC out=$OUT"

# ================================================================ Part D — the park and its on-park hook
echo "== D: usage =="
reset_state
pc -- take "$URL" --parked; check $([ "$RC" = 2 ] && [ ! -s "$S/gh.log" ]; echo $?) "--parked on take ⇒ exit 2, no gh call" "rc=$RC"
pc -- release "$URL" --reason x
check $([ "$RC" = 0 ] && [ "${OUT#release_failed reason=}" != "$OUT" ] && [ ! -s "$S/gh.log" ]; echo $?) "--reason without --parked ⇒ release_failed, exit 0, no gh call" "rc=$RC out=$OUT"
pc -- release "$URL" --parked --reason
check $([ "$RC" = 0 ] && [ "${OUT#release_failed reason=}" != "$OUT" ] && [ ! -s "$S/gh.log" ]; echo $?) "--reason with no value ⇒ release_failed, exit 0" "rc=$RC out=$OUT"

echo "== D1 / D4: no hook ⇒ release, then the label; nothing else runs =="
for v in unset empty; do
  park_state
  if [ "$v" = unset ]; then pc -- release "$URL" --parked --reason r; else pc LOOMWRIGHT_CLAIM_ON_PARK= -- release "$URL" --parked --reason r; fi
  check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped reason=no_hook" ] && [ "$(nonget)" = "$EV_FB" ] \
    && [ "$(ghcount '^PRVIEW')" = 0 ] && ! has_block hook && [ ! -s "$S/node.log" ] && [ "$ERR" = "$(note_line skipped no_hook)" ] \
    && ! has_comment 50 && has_label loomwright:parked && ! has_label loomwright:claimed; echo $?) \
    "hook $v ⇒ marker deleted, claimed label off, THEN parked label; handover=skipped reason=no_hook, one park stderr line, no head read, no hook, no node" \
    "rc=$RC out=$OUT ev=$(nonget | tr '\n' '|') err=$ERR"
done
check $(! grep -qE 'settings(\.local)?\.json|LOOMWRIGHT_CLAUDE_SETTINGS|node ' "$SUT"; echo $?) "D1: pr-claim.sh reads no settings file and runs no node"

echo "== D2 / D4: the hook takes over (exit 0, one {\"ok\": true} object) =="
REASON_A="gate: required check ci failed (ubuntu)"
park_state
pc LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" STUB_HOOK_OUT='{"ok": true}' -- release "$URL" --parked --reason "$REASON_A"
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=done" ] && [ -z "$ERR" ]; echo $?) \
  "hook {\"ok\": true} exit 0 ⇒ released parked=added handover=done, exit 0, nothing on stderr" "rc=$RC out=$OUT err=$ERR"
check $([ "$(nonget)" = "$EV_HEAD
hook
gh POST repos/$P/issues/7/labels loomwright:parked" ]; echo $?) "order: one head read, the hook once, the parked label; no marker delete, no claimed-label removal" "$(nonget | tr '\n' '|')"
check $(has_comment 50 && has_label loomwright:claimed && has_label loomwright:parked && [ "$(grep -c '^>>> hook$' "$S/shared.log")" = 1 ]; echo $?) \
  "Loomwright deleted nothing: our marker and the claimed label stay (the hook owns them now)"
check $([ "$(field_of hook 1 argc)" = 0 ] && [ "$(field_of hook 1 repo)" = "$P" ] && [ "$(field_of hook 1 pr)" = 7 ] \
  && [ "$(field_of hook 1 holder)" = "$ME" ] && [ "$(field_of hook 1 head)" = "$HEAD40" ] && [ "$(field_of hook 1 reason)" = "$REASON_A" ] \
  && [ -f "$S/hook.stdin" ] && [ ! -s "$S/hook.stdin" ]; echo $?) \
  "the hook ran with no argv, empty stdin and exactly repo/pr/holder/head/reason as env words" "$(awk '/^>>> hook/,/^<<< hook/' "$S/shared.log" | tr '\n' '|')"
park_state
pc LOOMWRIGHT_CLAIM_ON_PARK=lw-on-park STUB_HOOK_OUT='{"ok":true,"by":"x"}' -- release "$URL" --parked
check $([ "$OUT" = "released parked=added handover=done" ] && [ "$(field_of hook 1 reason)" = unspecified ]; echo $?) \
  "a bare hook name resolves on PATH; extra fields beside ok:true still take over; no --reason ⇒ reason=unspecified" "out=$OUT"
park_state
pc LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" STUB_HOOK_OUT='{"ok":true}' -- release "$URL" --parked --reason "$(printf 'gate:\trequired  check\n   ci failed \t')"
check $([ "$(field_of hook 1 reason)" = "gate: required check ci failed" ]; echo $?) "a reason with a newline and tabs reaches the hook as one collapsed line" "$(field_of hook 1 reason)"
park_state
pc LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" STUB_HOOK_OUT='{"ok":true}' -- release "$URL" --parked --reason "$(printf 'x%.0s' $(seq 1 300))"
check $([ "$(field_of hook 1 reason | tr -d '\n' | wc -c | tr -d ' ')" = 200 ]; echo $?) "a 300-char reason reaches the hook cut to 200 chars"
park_state
pc LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" STUB_HOOK_OUT='{"ok":true}' STUB_HEAD="0123456789ABCDEF0123456789ABCDEF01234567" -- release "$URL" --parked
check $([ "$OUT" = "released parked=added handover=done" ] && [ "$(field_of hook 1 head)" = "$HEAD40" ]; echo $?) "an upper-case head SHA reaches the hook lower-case" "out=$OUT"
park_state
pc LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" STUB_HOOK_OUT='{"ok":true}' STUB_FAIL="POST#1" -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=failed handover=done" ] && grep -q '^pr-claim: parked_label=add_failed ' <<<"$ERR" && has_comment 50; echo $?) \
  "the parked label fails after a takeover ⇒ parked=failed handover=done, nothing deleted, exit 0" "rc=$RC out=$OUT err=$ERR"

echo "== D2 / D4: anything else is refused ⇒ release, then the label =="
refused() { # <desc> <reason> [VAR=val …]
  local desc="$1" why="$2"; shift 2
  park_state
  pc LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" "$@" -- release "$URL" --parked --reason r
  check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=refused reason=$why" ] && [ "$(nonget)" = "$EV_HEAD
hook
$EV_FB" ] && has_err_line "$(note_line refused "$why")" && ! has_comment 50 && has_label loomwright:parked && ! has_label loomwright:claimed; echo $?) \
    "$desc ⇒ handover=refused reason=$why: head read, the hook, THEN our marker deleted, THEN the label" "rc=$RC out=$OUT ev=$(nonget | tr '\n' '|') err=$ERR"
}
refused 'hook {"ok":false} exit 1' hook_failed STUB_HOOK_OUT='{"ok":false}' STUB_HOOK_RC=1
refused 'hook {"ok":true} but exit 1 (the exit code decides too)' hook_failed STUB_HOOK_OUT='{"ok":true}' STUB_HOOK_RC=1
refused 'hook exit 3 with no output' hook_failed STUB_HOOK_RC=3
refused 'hook {"ok":"true"} (a string) exit 0' hook_not_ok STUB_HOOK_OUT='{"ok":"true"}'
refused 'hook {} exit 0' hook_not_ok STUB_HOOK_OUT='{}'
refused 'hook text exit 0' hook_not_ok STUB_HOOK_OUT='all good'
refused 'hook two {"ok":true} objects exit 0' hook_not_ok STUB_HOOK_OUT='{"ok":true} {"ok":true}'
refused 'hook [{"ok":true}] (an array) exit 0' hook_not_ok STUB_HOOK_OUT='[{"ok":true}]'
refused 'hook with no output, exit 0' hook_no_answer
refused 'hook with whitespace-only output, exit 0' hook_no_answer STUB_HOOK_OUT='   '
park_state
pc LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" STUB_HOOK_OUT='{"ok":false}' STUB_HOOK_RC=1 STUB_FAIL="GET#1" -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=refused reason=hook_failed release_failed=gh: HTTP 502: Bad Gateway" ] && has_label loomwright:parked; echo $?) \
  "a fallback whose comment read fails ⇒ release_failed=… reported, the label still added, exit 0" "rc=$RC out=$OUT"

echo "== D2 / D4: the watchdog — a hook past LOOMWRIGHT_CLAIM_WATCHDOG_S leaves no child behind =="
park_state
t0="$(date +%s)"
pc LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" LOOMWRIGHT_CLAIM_WATCHDOG_S=1 STUB_HOOK_SLEEP=5 STUB_HOOK_OUT='{"ok":true}' -- release "$URL" --parked
t1="$(date +%s)"
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=refused reason=timeout" ] && [ "$(nonget)" = "$EV_HEAD
hook
$EV_FB" ] && has_err_line "$(note_line refused timeout)" && [ $((t1 - t0)) -lt 5 ]; echo $?) \
  "a hook hung past the watchdog ⇒ refused reason=timeout, release then label, before its child would wake" "rc=$RC out=$OUT ev=$(nonget | tr '\n' '|') took=$((t1 - t0))s"
gone=1; pids="$(cat "$S/hook.pids" 2>/dev/null)"
[ -n "$pids" ] || gone=0
for p in $pids; do wait_for_pid_gone "$p" 5 || gone=0; done
now_s="$(date +%s)"; [ "$now_s" -ge $((t0 + 7)) ] || sleep $((t0 + 7 - now_s))
check $([ "$gone" = 1 ] && [ ! -e "$S/hook.after" ]; echo $?) \
  "the hook and its sleeping child are gone: the marker file it would write 5 s in never appears (checked 7 s in)" "pids=$pids after=$(cat "$S/hook.after" 2>/dev/null)"
# A group TERM to pr-claim mid-hook (CI cancel, lane teardown): the hook leads its own group, so only
# pr-claim's EXIT-trap cleanup can end a grandchild the hook backgrounded and left (re-parented).
GHOOK="$T/hook-detach"
cat > "$GHOOK" <<'EOF'
#!/usr/bin/env bash
S="${STUB_DIR:?}"
( sleep 40 & echo "$!" > "$S/detached.pid" )
echo "$$" > "$S/ghook.pid"
sleep 30
EOF
chmod +x "$GHOOK"
park_state; rm -f "$S/detached.pid" "$S/ghook.pid" "$T/gpc.pid"
( set -m
  env "${UNSET[@]}" PATH="$BIN:$PATH" STUB_DIR="$S" STUB_CREATED_AT="$NOW_ISO" LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit \
    LOOMWRIGHT_CLAIM_NOW="$NOW" LOOMWRIGHT_CLAIM_HOLDER="$ME" LOOMWRIGHT_CLAIM_ON_PARK="$GHOOK" LOOMWRIGHT_CLAIM_WATCHDOG_S=60 \
    "$BASH" "$SUT" release "$URL" --parked >"$T/go" 2>"$T/ge" </dev/null &
  echo "$!" > "$T/gpc.pid" )
gpc="$(cat "$T/gpc.pid" 2>/dev/null)"
WAIT_LIB_WHAT="the hook's detached grandchild pid file" wait_for_cmd 10 test -s "$S/detached.pid" >/dev/null 2>&1
dp="$(cat "$S/detached.pid" 2>/dev/null)"; hp="$(cat "$S/ghook.pid" 2>/dev/null)"
gpg="$(ps -o pgid= -p "$gpc" 2>/dev/null | tr -d ' ')"
[ -n "$gpc" ] && [ "$gpg" = "$gpc" ] && kill -TERM -- "-$gpc" 2>/dev/null
gone=0; [ -n "$dp" ] && wait_for_pid_gone "$dp" 5 >/dev/null 2>&1 && gone=1
hgone=0; [ -n "$hp" ] && wait_for_pid_gone "$hp" 5 >/dev/null 2>&1 && hgone=1
for p in $dp $hp $gpc; do kill -KILL "$p" 2>/dev/null; done
check $([ "$gpg" = "$gpc" ] && [ "$gone" = 1 ] && [ "$hgone" = 1 ]; echo $?) \
  "a group TERM to pr-claim (its own group leader) mid-hook ⇒ the hook and the grandchild it detached are both gone" \
  "pc=$gpc pgid=$gpg hook=$hp gone=$hgone detached=$dp gone=$gone"
# A hook that hands over by backgrounding a worker (`nohup worker &`) and exits 0 with {"ok":true}:
# the takeover is done and the worker is the hook's to own, so pr-claim never signals it, neither when
# run_watched returns nor in pr-claim's EXIT trap (checked 2 s after pr-claim returned: a group
# TERM/KILL takes 1 s).
HHOOK="$T/hook-handover"
cat > "$HHOOK" <<'EOF'
#!/usr/bin/env bash
S="${STUB_DIR:?}"
nohup sleep 30 >/dev/null 2>&1 &
echo "$!" > "$S/handover.pid"
echo '{"ok":true}'
EOF
chmod +x "$HHOOK"
park_state; rm -f "$S/handover.pid"
pc LOOMWRIGHT_CLAIM_ON_PARK="$HHOOK" -- release "$URL" --parked
hp="$(cat "$S/handover.pid" 2>/dev/null)"
a1=0; [ -n "$hp" ] && kill -0 "$hp" 2>/dev/null && a1=1
sleep 2   # fixed-sleep-ok: quiet period — proves the handover worker is NOT killed (a group TERM/KILL takes 1 s)
a2=0; [ -n "$hp" ] && kill -0 "$hp" 2>/dev/null && a2=1
[ -z "$hp" ] || kill -KILL "$hp" 2>/dev/null
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=done" ] && [ "$a1" = 1 ] && [ "$a2" = 1 ]; echo $?) \
  "a hook that nohups a handover worker and exits 0 with {\"ok\":true} ⇒ handover=done, and the worker survives pr-claim" \
  "rc=$RC out=$OUT worker=$hp alive_at_return=$a1 alive_2s=$a2"
# A hook past the watchdog that detached a grandchild (re-parented, out of kill_tree's reach): the
# timeout kills the hook's whole process group, so the grandchild goes too.
park_state; rm -f "$S/detached.pid" "$S/ghook.pid"
pc LOOMWRIGHT_CLAIM_ON_PARK="$GHOOK" LOOMWRIGHT_CLAIM_WATCHDOG_S=1 -- release "$URL" --parked
dp="$(cat "$S/detached.pid" 2>/dev/null)"
gone=0; [ -n "$dp" ] && wait_for_pid_gone "$dp" 5 >/dev/null 2>&1 && gone=1
[ "$gone" = 1 ] || { [ -z "$dp" ] || kill -KILL "$dp" 2>/dev/null; }
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=refused reason=timeout" ] && [ "$gone" = 1 ]; echo $?) \
  "a hook past the watchdog that detached a grandchild ⇒ refused reason=timeout, and the grandchild is gone (its group is killed)" \
  "rc=$RC out=$OUT detached=$dp gone=$gone"
check $(grep -qF 'run_watched "$WATCHDOG_S"' "$SUT" && ! grep -qE '^(run_watched|kill_tree|descendants|one_line|first_line)\(\)' "$SUT"; echo $?) \
  "the hook runs under run_watched, which pr-claim.sh sources (it defines no watchdog of its own)"

echo "== D2 / D4: the hook never runs when the head cannot be read, or the hook is not an executable =="
skipped() { # <desc> <reason> <head read 0|1> [VAR=val …]
  local desc="$1" why="$2" hr="$3" ev; shift 3
  park_state
  pc "$@" -- release "$URL" --parked --reason r
  if [ "$hr" = 1 ]; then ev="$EV_HEAD
$EV_FB"; else ev="$EV_FB"; fi
  check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped reason=$why" ] && [ "$(nonget)" = "$ev" ] && ! has_block hook \
    && [ ! -f "$S/hook.stdin" ] && has_err_line "$(note_line skipped "$why")"; echo $?) \
    "$desc ⇒ handover=skipped reason=$why, the hook never ran, release then label" "rc=$RC out=$OUT ev=$(nonget | tr '\n' '|') err=$ERR"
}
skipped "head read fails" head_unreadable 1 LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" STUB_HOOK_OUT='{"ok":true}' STUB_FAIL="PRVIEW#1"
skipped "head not 40 hex" head_unreadable 1 LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" STUB_HOOK_OUT='{"ok":true}' STUB_HEAD=abc123
skipped "head empty" head_unreadable 1 LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" STUB_HOOK_OUT='{"ok":true}' STUB_HEAD=
skipped "hook path missing (no head read)" hook_not_executable 0 LOOMWRIGHT_CLAIM_ON_PARK="$T/no-such-hook"
skipped "hook not executable (no head read)" hook_not_executable 0 LOOMWRIGHT_CLAIM_ON_PARK="$T/hook-noexec"
skipped "hook is a directory (no head read)" hook_not_executable 0 LOOMWRIGHT_CLAIM_ON_PARK="$T/hook-dir"
skipped "a bare hook name not on PATH (no head read)" hook_not_executable 0 LOOMWRIGHT_CLAIM_ON_PARK=no-such-hook-on-path

echo "== D: out of scope, no gh, plain release ⇒ no hook =="
park_state
pc LOOMWRIGHT_CLAIM_OWNERS=acme LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" -- release "$URL" --parked --reason x
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=out_of_scope" ] && [ -z "$ERR" ] && [ ! -s "$S/gh.log" ] && [ ! -s "$S/shared.log" ]; echo $?) \
  "out of scope ⇒ skipped, empty gh and shared logs, no stderr line" "rc=$RC out=$OUT err=$ERR"
park_state
pc LOOMWRIGHT_GH_BIN="$T/missing-gh" LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=gh_unavailable" ] && [ "$ERR" = "$(note_line skipped gh_unavailable)" ] && [ ! -s "$S/shared.log" ]; echo $?) \
  "no gh ⇒ skipped reason=gh_unavailable + the park stderr line, no call" "rc=$RC out=$OUT err=$ERR"
park_state
pc LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" STUB_HOOK_OUT='{"ok":true}' -- release "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "released removed=1 label=removed" ] && ! has_block hook && ! has_label loomwright:parked \
  && [ "$(ghcount '^PRVIEW')" = 0 ]; echo $?) "a plain release never runs the hook, reads no head and adds no parked label" "rc=$RC out=$OUT"

echo "== D: no jq =="
NOJQ="$T/nojq"; mkdir -p "$NOJQ"
for tool in bash tr sed mktemp rm grep env date ps awk sleep cat mv cut; do
  p="$(command -v "$tool")" && ln -s "$p" "$NOJQ/$tool"
done
ln -s "$BIN/gh" "$NOJQ/gh"
nojq() { # [VAR=val …] -- <args…>: the SUT on the jq-less PATH
  local a=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do a+=("$1"); shift; done
  shift
  rm -f "$S"/count.*
  env "${UNSET[@]}" PATH="$NOJQ" STUB_DIR="$S" STUB_CREATED_AT="$NOW_ISO" LOOMWRIGHT_CLAIM_NOW="$NOW" LOOMWRIGHT_CLAIM_HOLDER="$ME" \
    LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit ${a[@]+"${a[@]}"} "$BASH" "$SUT" "$@" >"$T/o" 2>"$T/e"; RC=$?; OUT="$(cat "$T/o")"; ERR="$(cat "$T/e")"
  { printf '%s\n' "$OUT"; printf '%s\n' "$ERR"; } >> "$T/transcript"
}
park_state
nojq LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped reason=head_unreadable release_failed=jq is not installed" ] \
  && [ "$(nonget)" = "gh POST repos/$P/issues/7/labels loomwright:parked" ] && has_label loomwright:parked && ! has_block hook \
  && has_err_line "$(note_line skipped head_unreadable)"; echo $?) \
  "no jq with a hook set ⇒ no head read, the hook never runs, the label still added, release_failed reported" "rc=$RC out=$OUT ev=$(nonget | tr '\n' '|') err=$ERR"
park_state
nojq -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped reason=no_hook release_failed=jq is not installed" ] && has_label loomwright:parked; echo $?) \
  "no jq, no hook ⇒ no_hook, the label still added" "rc=$RC out=$OUT"
park_state
nojq -- release "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "release_failed reason=jq is not installed" ] && [ ! -s "$S/gh.log" ]; echo $?) \
  "no jq on PATH ⇒ plain release keeps release_failed, exit 0, no gh call" "rc=$RC out=$OUT"
for sub in take renew assert; do
  park_state
  nojq -- "$sub" "$URL"
  check $([ "$RC" = 12 ] && [ "$OUT" = "unreadable reason=jq is not installed" ] && [ ! -s "$S/gh.log" ]; echo $?) \
    "no jq on PATH ⇒ $sub fails CLOSED (exit 12), no gh call" "rc=$RC out=$OUT"
done

echo "== LIB: pr-claim.sh loads run-watched-lib.sh and net-transient.sh from its own directory =="
OUTL="$(cd "$HERE" && env "${UNSET[@]}" "$BASH" pr-claim.sh holder --holder "$ME" 2>&1)"
check $([ "$OUTL" = "$ME" ]; echo $?) "run by a bare name from its own directory, pr-claim.sh loads its libs" "$OUTL"
check $(grep -qE '^\. "\$RW_LIB"' "$SUT" && grep -qE '^[^#]*RW_LIB=.*run-watched-lib\.sh' "$SUT" && grep -qE '^[^#]*NET_LIB=.*/net-transient\.sh' "$SUT"; echo $?) \
  "pr-claim.sh sources the sibling run-watched-lib.sh and net-transient.sh"
LONE="$T/lone"; mkdir -p "$LONE"; cp "$SUT" "$LONE/"
env "${UNSET[@]}" PATH="$BIN:$PATH" LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit "$BASH" "$LONE/pr-claim.sh" release "$URL" >"$T/o" 2>"$T/e"
RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 0 ] && [ "$OUT" = "release_failed reason=cannot load $LONE/run-watched-lib.sh" ]; echo $?) \
  "pr-claim.sh without its lib: release stays fail-SAFE (release_failed, exit 0)" "rc=$RC out=$OUT"
env "${UNSET[@]}" PATH="$BIN:$PATH" LOOMWRIGHT_CLAIM_OWNERS=vikashruhilgit "$BASH" "$LONE/pr-claim.sh" take "$URL" >"$T/o" 2>"$T/e"
RC=$?; OUT="$(cat "$T/o")"
check $([ "$RC" = 12 ] && [ "$OUT" = "unreadable reason=cannot load $LONE/run-watched-lib.sh" ]; echo $?) \
  "pr-claim.sh without its lib: take fails CLOSED (unreadable, exit 12)" "rc=$RC out=$OUT"

echo "== D3: no file under loomwright/ reads another tool's park settings (excluded: docs/SPIKES) =="
# The needles are built here, so this file never contains them.
NP="LOOMWRIGHT_""OR""CA_"
D3_ARGS=(-e "${NP}CHECKOUT" -e "${NP}MERGE_BOT" -e "${NP}DEV_BOT" -e "${NP}PARK_HANDOFF" -e "OR""CA_CLI_COMMAND"
         -e "loomwright-claim""-guard" -e "claim-step"".js" -e "orchestration"" send")
# The one exclusion: docs/SPIKES/ is docs history.
# d3_scan <repo root>: prints `scanned=<n>` then every file under loomwright/ (what CI sees: tracked plus
# untracked-unignored) naming a needle, outside docs/SPIKES/. Outside a git work tree it greps the disk.
d3_scan() {
  local root="$1" n
  if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    n="$(git -C "$root" ls-files -z -co --exclude-standard -- loomwright | tr -cd '\0' | wc -c | tr -d ' ')"
    echo "scanned=$n"
    (cd "$root" && git ls-files -z -co --exclude-standard -- loomwright | xargs -0 grep -lF "${D3_ARGS[@]}" -- 2>/dev/null) \
      | grep -v '^loomwright/docs/SPIKES/' || true
  else
    n="$(find "$root/loomwright" -type f | wc -l | tr -d ' ')"
    echo "scanned=$n"
    (cd "$root" && grep -rlF "${D3_ARGS[@]}" loomwright 2>/dev/null) | grep -v '^loomwright/docs/SPIKES/' || true
  fi
}
RS="$(d3_scan "$REPO_ROOT")"
n="$(printf '%s\n' "$RS" | sed -n 's/^scanned=//p')"; hits="$(printf '%s\n' "$RS" | grep -v '^scanned=' || true)"
check $([ "${n:-0}" -gt 100 ] && [ -z "$hits" ]; echo $?) "D3: no file under loomwright/ outside docs/SPIKES reads a park setting of another tool or runs its CLI ($n files scanned)" "$hits"
FX="$T/d3fx"; mkdir -p "$FX/loomwright/scripts" "$FX/loomwright/docs/SPIKES"
git init -q "$FX" 2>/dev/null
echo "clean" > "$FX/loomwright/scripts/clean.sh"
printf 'n=%s\n' "${NP}CHECKOUT" > "$FX/loomwright/docs/SPIKES/budget.md"
printf 'history: %s\n' "claim-step"".js" > "$FX/loomwright/docs/SPIKES/old.md"
git -C "$FX" add -A >/dev/null 2>&1
clean="$(d3_scan "$FX" | grep -v '^scanned=' || true)"
printf '# reads %s\n' "${NP}CHECKOUT" > "$FX/loomwright/scripts/pr-claim.sh"
printf 'run %s\n' "orchestration"" send" > "$FX/loomwright/docs/other.md"
planted="$(d3_scan "$FX" | grep -v '^scanned=' | env LC_ALL=C sort | tr '\n' ' ')"
check $([ -z "$clean" ] && [ "$planted" = "loomwright/docs/other.md loomwright/scripts/pr-claim.sh " ]; echo $?) \
  "D3 control: clean with hits only under docs/SPIKES; a planted hit in a core script and in a non-SPIKES doc turns it red" "clean=$clean planted=$planted"

echo "== PROBE: probe-url — the scope probe URL of a checkout's origin (the one origin rule) =="
PU="$T/pu"; git init -q "$PU" 2>/dev/null
reset_state; pc -- probe-url "$PU"
check $([ "$RC" = 1 ] && [ -z "$OUT" ] && [ ! -s "$S/gh.log" ]; echo $?) "probe-url: no origin ⇒ exit 1, nothing printed, no GitHub call" "rc=$RC out=$OUT"
bad=""
for pair in "https://github.com/o-1/r.x.git|o-1/r.x" "https://tok@github.com/o/r|o/r" "git@github.com:o/r.git|o/r" "ssh://git@github.com/o/r/|o/r" \
            "https://gitlab.com/o/r.git|" "git@github.com:o/.git|" "file:///tmp/github.com/o/r|"; do
  git -C "$PU" remote remove origin 2>/dev/null; git -C "$PU" remote add origin "${pair%%|*}"
  pc -- probe-url "$PU"; want="${pair#*|}"
  if [ -n "$want" ]; then [ "$RC" = 0 ] && [ "$OUT" = "https://github.com/$want/pull/1" ] || bad="$bad ${pair%%|*}=>rc$RC:$OUT"
  else [ "$RC" = 1 ] && [ -z "$OUT" ] || bad="$bad ${pair%%|*}=>rc$RC:$OUT"; fi
done
check $([ -z "$bad" ]; echo $?) "probe-url: https (with userinfo, .git dropped), scp-style and ssh:// GitHub origins ⇒ <owner>/<repo>/pull/1; a non-GitHub origin ⇒ exit 1" "$bad"
pc -- probe-url
check $([ "$RC" = 2 ]; echo $?) "probe-url: no <checkout> ⇒ usage, exit 2" "rc=$RC"
git -C "$PU" remote remove origin 2>/dev/null; git -C "$PU" remote add origin https://github.com/o/r.git
pc -- probe-url "$PU"; pu_out="$OUT"; pc -- scope "$pu_out"
check $([ "$pu_out" = https://github.com/o/r/pull/1 ] && [ "$RC" = 0 ] && [ -n "$OUT" ]; echo $?) "probe-url: its URL is one scope accepts (a valid <pr_url>)" "probe=$pu_out scope rc=$RC out=$OUT"

echo "== A15: prompt-lint — no LOOMWRIGHT_CLAIM_HOLDER= command prefix in model-facing text =="
scanned=0; hits=""
for d in agents skills commands; do
  [ -d "$PLUGIN/$d" ] || { no "prompt-lint: $PLUGIN/$d missing (a 0-dir scan is not a pass)"; continue; }
  scanned=$((scanned + 1))
  h="$(grep -rn 'LOOMWRIGHT_CLAIM_HOLDER=' "$PLUGIN/$d" 2>/dev/null || true)"
  [ -z "$h" ] || hits="$hits$h
"
done
# Instruction text a script prints: an echo/printf/heredoc-free argument carrying the prefix. A
# script setting the variable in its OWN child's env (`env LOOMWRIGHT_CLAIM_HOLDER=… cmd`) is fine.
for f in "$PLUGIN"/scripts/*.sh "$PLUGIN"/scripts/adapters/*/*.sh; do
  case "${f##*/}" in test-*) continue ;; esac
  h="$(grep -nE '(echo|printf)[^#]*LOOMWRIGHT_CLAIM_HOLDER=' "$f" 2>/dev/null || true)"
  [ -z "$h" ] || hits="$hits$f: $h
"
done
check $([ "$scanned" = 3 ] && [ -z "$hits" ]; echo $?) "agents/skills/commands and script-printed text carry no holder prefix" "$hits"
check $(! grep -q 'LOOMWRIGHT_CLAIM_HOLDER=' "$T/transcript"; echo $?) "nothing pr-claim.sh printed in this suite carries a holder prefix" "$(grep -m1 'LOOMWRIGHT_CLAIM_HOLDER=' "$T/transcript")"

echo "== N: a transient GitHub error is retried; a refusal and an answer are not (automate-followups/41, L6) =="
CONN="error connecting to api.github.com"
# N1 — run automate-2026-12-17-202218 lane L6: renew-if-due's read failed with GitHub unreachable. Two failed reads,
# then GitHub answers: the renew goes through, exit 0, three reads made.
reset_state; add_marker 500 $((NOW - 100)) "$ME" $((NOW + 600))
pc STUB_FAIL="GET#1 GET#2" STUB_ERR="$CONN" LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS="0 0 0" -- renew-if-due "$URL"
check $([ "$RC" = 0 ] && [ "${OUT%% *}" = renewed ] && [ "$(ghcount '^GET ')" = 3 ]; echo $?) \
  "N1 renew-if-due: 2 connection errors then a read ⇒ renewed, exit 0 (3 reads)" "rc=$RC out=$OUT gets=$(ghcount '^GET ')"
check $(grep -q 'transient error — retrying' <<<"$ERR"; echo $?) "N1 each retry is named on stderr" "$ERR"
# N2 — the same error persisting past every delay: exit 12 as before, the error line kept
reset_state; add_marker 500 $((NOW - 100)) "$ME" $((NOW + 600))
pc STUB_FAIL="GET#1 GET#2 GET#3 GET#4" STUB_ERR="$CONN" LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS="0 0 0" -- renew-if-due "$URL"
check $([ "$RC" = 12 ] && [ "$OUT" = "unreadable reason=gh: $CONN" ] && [ "$(ghcount '^GET ')" = 4 ]; echo $?) \
  "N2 a persisting connection error ⇒ exit 12 after 1 + 3 tries, same line" "rc=$RC out=$OUT gets=$(ghcount '^GET ')"
# N3 — a 4xx reached GitHub and was refused: never retried (the mutation control for 'any non-zero is transient')
reset_state; add_marker 500 $((NOW - 100)) "$ME" $((NOW + 600))
pc STUB_FAIL="GET#1" STUB_ERR="HTTP 404: Not Found" LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS="0 0 0" -- renew-if-due "$URL"
check $([ "$RC" = 12 ] && [ "$(ghcount '^GET ')" = 1 ]; echo $?) "N3 HTTP 404 ⇒ exit 12 at once, one read" "rc=$RC gets=$(ghcount '^GET ')"
pc STUB_FAIL="GET#1" STUB_ERR="HTTP 401: Bad credentials" LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS="0 0 0" -- assert "$URL"
check $([ "$RC" = 12 ] && [ "$(ghcount '^GET ')" = 2 ]; echo $?) "N3 HTTP 401 ⇒ exit 12 at once (one more read in the log)" "rc=$RC gets=$(ghcount '^GET ')"
# N4 — a POST is tried once: the take's comment create whose answer was lost may have landed
reset_state
pc STUB_FAIL="POST#1" STUB_ERR="HTTP 502: Bad Gateway" LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS="0 0 0" -- take "$URL"
check $([ "$RC" = 12 ] && [ "$(ghcount '^POST ')" = 1 ]; echo $?) "N4 take's comment POST is never retried (one POST, exit 12)" "rc=$RC posts=$(ghcount '^POST ')"
# N5 — held by another stays an immediate answer: exit 10, never a retry of the answer itself
reset_state; add_marker 600 $((NOW - 100)) "$RIVAL" $((NOW + 1800))
pc LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS="0 0 0" -- renew-if-due "$URL"
check $([ "$RC" = 10 ] && [ "$(ghcount '^GET ')" = 1 ]; echo $?) "N5 held by another ⇒ exit 10 with one read" "rc=$RC out=$OUT"
pc STUB_FAIL="GET#1" STUB_ERR="$CONN" LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS="0" -- assert "$URL"
check $([ "$RC" = 10 ] && [ "${OUT%% *}" = held ]; echo $?) "N5 a retried read that answers 'held by another' ⇒ exit 10" "rc=$RC out=$OUT"
# N6 — the fix worker's pre-push assert recovers the same way; an empty delay list is one try
reset_state; add_marker 500 $((NOW - 100)) "$ME" $((NOW + 3000))
pc STUB_FAIL="GET#1" STUB_ERR="$CONN" LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS="0" -- assert "$URL"
check $([ "$RC" = 0 ] && [ "${OUT%% *}" = asserted ]; echo $?) "N6 assert: one connection error then a read ⇒ asserted" "rc=$RC out=$OUT"
pc STUB_FAIL="GET#1" STUB_ERR="$CONN" LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS="" -- assert "$URL"
check $([ "$RC" = 12 ]; echo $?) "N6 an empty LOOMWRIGHT_CLAIM_NET_RETRY_DELAYS ⇒ one try, exit 12" "rc=$RC out=$OUT"

echo "== DH: a holder whose process died on this host leaves the PR free (a killed drain) =="
# The leftover claim: a drain that is killed (kill -9 runs no trap), crashes or loses its session never
# calls release, so its marker stays live until the lease runs out and every other drain or lane is told
# `held`. take records the claiming process (LOOMWRIGHT_HOLDER_PID, else the harness session pid) with its start time
# in the host-local liveness record; the next take on this host treats a holder whose recorded process
# is gone, or whose pid now belongs to another process (start time differs), as free.
DH_H="loomwright@test-host/review-7-killed"
dh_rec() { printf '%s/%s' "$T/local" "$(printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '_')"; }
dh_marker_of() { jq -r --arg h "$1" '[.[] | select(.body | contains("holder=" + $h + " "))] | length' "$S/comments.json"; }
dh_start_holder() { # <pid var name> — a stand-in drain process that takes the claim as DH_H
  sleep 600 & DH_PID=$!
  pc LOOMWRIGHT_CLAIM_HOLDER="$DH_H" LOOMWRIGHT_HOLDER_PID="$DH_PID" -- take "$URL"
}
dh_kill() { kill -9 "$DH_PID" 2>/dev/null; wait "$DH_PID" 2>/dev/null; }

reset_state; rm -rf "$T/local"
dh_start_holder
check $([ "$RC" = 0 ] && [ "${OUT%% *}" = taken ] && [ -f "$(dh_rec "$DH_H")" ] \
  && awk -F'\t' -v p="$DH_PID" '$1=="pid" && $2==p {f=1} END {exit !f}' "$(dh_rec "$DH_H")" \
  && awk -F'\t' '$1=="pid_start" && $2!="" {f=1} END {exit !f}' "$(dh_rec "$DH_H")"; echo $?) \
  "DH0 take records the holder's pid and its start time in the local liveness record" "rc=$RC out=$OUT"
pc -- take "$URL"
check $([ "$RC" = 10 ] && [ "$OUT" = "held holder=$DH_H kind=loomwright lease_until=$LEASE60" ]; echo $?) \
  "DH1 the holder's process is alive ⇒ the next take is told held (exit 10)" "rc=$RC out=$OUT"
dh_kill
pc -- take "$URL"
check $([ "$RC" = 0 ] && [ "${OUT%% *}" = taken ] && [ "$(dh_marker_of "$DH_H")" = 0 ] && [ "$(dh_marker_of "$ME")" = 1 ] \
  && grep -q " reclaimed_dead=$DH_H" <<<"$OUT" && [ ! -e "$(dh_rec "$DH_H")" ]; echo $?) \
  "DH2 the holder was killed -9 ⇒ the next take deletes its marker and takes the PR (no lease wait)" "rc=$RC out=$OUT err=$ERR"

# DH3 the pid is alive but now names another process (its start time differs) ⇒ free
reset_state; rm -rf "$T/local"
dh_start_holder
awk -F'\t' 'BEGIN{OFS="\t"} $1=="pid_start" {$2="Thu Jan  1 00:00:00 1970"} {print}' "$(dh_rec "$DH_H")" > "$T/rec.t" \
  && mv "$T/rec.t" "$(dh_rec "$DH_H")"
pc -- take "$URL"
check $([ "$RC" = 0 ] && [ "${OUT%% *}" = taken ] && [ "$(dh_marker_of "$DH_H")" = 0 ]; echo $?) \
  "DH3 a reused pid (live, other start time) reads dead ⇒ taken" "rc=$RC out=$OUT"
dh_kill

# DH4 no local record (a holder on another machine, or one that named no process) ⇒ the lease decides, as before
reset_state; rm -rf "$T/local"; add_marker 600 $((NOW - 100)) "$RIVAL" $((NOW + 1800))
pc -- take "$URL"
check $([ "$RC" = 10 ] && [ "$(dh_marker_of "$RIVAL")" = 1 ]; echo $?) "DH4 no local record ⇒ held (exit 10), marker kept" "rc=$RC out=$OUT"

# DH5 a record written on another host (a shared HOME) is never trusted ⇒ held
reset_state; rm -rf "$T/local"
dh_start_holder; dh_kill
pc STUB_HOSTNAME=other-host -- take "$URL"
check $([ "$RC" = 10 ] && [ "$(dh_marker_of "$DH_H")" = 1 ]; echo $?) "DH5 a record from another host ⇒ held, marker kept" "rc=$RC out=$OUT"

# DH6 the dead holder's marker cannot be deleted ⇒ fail closed: held, nothing posted
reset_state; rm -rf "$T/local"
dh_start_holder; dh_kill
pc STUB_FAIL="DELETE#1" STUB_ERR="HTTP 403: Forbidden" -- take "$URL"
check $([ "$RC" = 10 ] && [ "$(dh_marker_of "$DH_H")" = 1 ] && [ "$(dh_marker_of "$ME")" = 0 ]; echo $?) \
  "DH6 the dead marker's delete fails ⇒ held (exit 10), no marker of ours" "rc=$RC out=$OUT"

# DH7 release clears the record; the harness session pid is the fallback when LOOMWRIGHT_HOLDER_PID is unset
reset_state; rm -rf "$T/local"
sleep 600 & DH_PID=$!
pc LOOMWRIGHT_CLAIM_HOLDER="$DH_H" CLAUDE_PID="$DH_PID" -- take "$URL"
check $([ "$RC" = 0 ] && awk -F'\t' -v p="$DH_PID" '$1=="pid" && $2==p {f=1} END {exit !f}' "$(dh_rec "$DH_H")" 2>/dev/null; echo $?) \
  "DH7 the harness session pid is recorded when LOOMWRIGHT_HOLDER_PID is unset" "rc=$RC out=$OUT"
pc LOOMWRIGHT_CLAIM_HOLDER="$DH_H" CLAUDE_PID="$DH_PID" -- release "$URL"
check $([ "$RC" = 0 ] && [ ! -e "$(dh_rec "$DH_H")" ]; echo $?) "DH7 release removes the holder's local record" "rc=$RC out=$OUT"
dh_kill
# no pid source at all ⇒ no record (the lease alone decides, the old behaviour)
reset_state; rm -rf "$T/local"
pc LOOMWRIGHT_CLAIM_HOLDER="$DH_H" -- take "$URL"
check $([ "$RC" = 0 ] && [ ! -e "$(dh_rec "$DH_H")" ]; echo $?) "DH7 no pid source ⇒ no record written" "rc=$RC out=$OUT"

# DH9 a renew re-records the process now holding the claim (a resumed session keeps the holder id)
reset_state; rm -rf "$T/local"
dh_start_holder; dh_kill
sleep 600 & DH_PID=$!
pc LOOMWRIGHT_CLAIM_HOLDER="$DH_H" LOOMWRIGHT_HOLDER_PID="$DH_PID" LOOMWRIGHT_CLAIM_NOW=$((NOW + 2400)) -- renew-if-due "$URL"
check $([ "$RC" = 0 ] && [ "${OUT%% *}" = renewed ] && awk -F'\t' -v p="$DH_PID" '$1=="pid" && $2==p {f=1} END {exit !f}' "$(dh_rec "$DH_H")"; echo $?) \
  "DH9 renew records the live process that renewed" "rc=$RC out=$OUT"
pc LOOMWRIGHT_CLAIM_NOW=$((NOW + 2400)) -- take "$URL"
check $([ "$RC" = 10 ]; echo $?) "DH9 after that renew the next take is told held" "rc=$RC out=$OUT"
dh_kill

# DH10 a park the on-park hook takes over drops our record: our process ending must not free the hook's PR
reset_state; rm -rf "$T/local"
sleep 600 & DH_PID=$!
pc LOOMWRIGHT_HOLDER_PID="$DH_PID" -- take "$URL"
had=$([ -f "$(dh_rec "$ME")" ]; echo $?)
pc LOOMWRIGHT_CLAIM_ON_PARK="$HOOK" STUB_HOOK_OUT='{"ok": true}' -- release "$URL" --parked
check $([ "$had" = 0 ] && [ "$OUT" = "released parked=added handover=done" ] && [ ! -e "$(dh_rec "$ME")" ]; echo $?) \
  "DH10 handover=done removes our liveness record" "had=$had rc=$RC out=$OUT"
dh_kill

# DH8 mutation control: a liveness rule that always answers alive brings the leftover claim back
mkdir -p "$T/mut"; cp "$HERE/run-watched-lib.sh" "$HERE/net-transient.sh" "$T/mut/"
sed 's/^holder_proc_alive() {$/holder_proc_alive() { return 0;/' "$SUT" > "$T/mut/pr-claim.sh"
if cmp -s "$SUT" "$T/mut/pr-claim.sh"; then no "DH8 the mutant sed matched nothing (holder_proc_alive renamed?)"; else
  reset_state; rm -rf "$T/local"
  dh_start_holder; dh_kill
  PC_SUT="$T/mut/pr-claim.sh" pc -- take "$URL"
  check $([ "$RC" = 10 ]; echo $?) "DH8 mutant (liveness always alive) ⇒ the killed holder still blocks (exit 10)" "rc=$RC out=$OUT"
fi

echo "== D2: every lease written anywhere in this suite is the strict form =="
written="$(grep -E '^(taken|renewed) ' "$T/transcript" | sed -n 's/.* lease_until=\([^ ]*\).*/\1/p')"
nw=0; bad=""
for w in $written; do
  nw=$((nw + 1))
  [[ "$w" =~ $ARE ]] || bad="$bad '$w'"
done
check $([ "$nw" -gt 10 ] && [ -z "$bad" ]; echo $?) "all $nw taken/renewed lease_until values match accept_re" "$bad"

echo
echo "test-pr-claim: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
