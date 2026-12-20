#!/usr/bin/env bash
# test-pr-claim.sh — pr-claim.sh against a stub gh that keeps a comment store and a call log, so
# every leg is offline. Pins the CLAIM.md v1 rules (marker format, who counts, liveness, the
# earliest-created holder, take / renew / release / assert), the scope gate (no GitHub call out of
# scope or without gh), the `scope` probe, the holder rule, session-check, the lease range, the strict
# lease_until form (fixtures/lease-until-vectors.json, read and written), parity with the reference
# strings in fixtures/pr-claim-contract-v1.json, and a prompt-lint against a holder command prefix.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="$HERE/pr-claim.sh"
FIX="$HERE/fixtures/pr-claim-contract-v1.json"
PLUGIN="$(cd "$HERE/../../.." && pwd)"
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
# $STUB_HEAD. Every call is also appended, prefixed `gh `, to shared.log, the Part B order log.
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
      '. + [{id: $id, body: $b, created_at: $at, author_association: $as, user: {login: "me"}}]'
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

# Every claim/Orca variable is scrubbed per leg, so an inherited value cannot turn a leg green.
UNSET=(-u LOOMWRIGHT_CLAIM_HOLDER -u LOOMWRIGHT_CLAIM_OWNERS -u LOOMWRIGHT_CLAIM_LEASE_MIN
       -u LOOMWRIGHT_CLAIM_NOW -u LOOMWRIGHT_GH_BIN -u LOOMWRIGHT_ORCA_CHECKOUT
       -u LOOMWRIGHT_ORCA_DEV_BOT -u LOOMWRIGHT_ORCA_MERGE_BOT -u LOOMWRIGHT_ORCA_PARK_HANDOFF
       -u ORCA_CLI_COMMAND -u LOOMWRIGHT_CLAUDE_SETTINGS -u LOOMWRIGHT_CLAIM_WATCHDOG_S
       -u STUB_FAIL -u STUB_GARBAGE -u STUB_PAGES -u STUB_CREATE_ASSOC -u STUB_HOSTNAME -u STUB_HEAD
       -u STUB_CS_OUT -u STUB_CS_RC -u STUB_CS_SLEEP -u STUB_BACK_OUT -u STUB_BACK_RC
       -u STUB_ORCA_RC -u STUB_ORCA_ERR -u STUB_ORCA_SLEEP
       -u STUB_RCV_OUT -u STUB_RCV_RC -u STUB_RCV_SLEEP -u STUB_RCV_SNAP)

reset_state() { rm -rf "$S"; mkdir -p "$S"; echo '[]' > "$S/comments.json"; : > "$S/labels"; : > "$S/gh.log"; : > "$S/shared.log"; : > "$S/node.log"; echo 1000 > "$S/nextid"; }
marker() { printf '<!-- loomwright-claim v1 holder=%s kind=%s lease_until=%s -->' "$1" "$2" "$3"; }
# add_comment <id> <created_epoch> <assoc> <body>
add_comment() {
  jq --argjson id "$1" --arg at "$(iso "$2")" --arg as "$3" --arg b "$4" \
    '. + [{id: $id, created_at: $at, author_association: $as, body: $b, user: {login: "u"}}]' \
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
pc() {
  local assigns=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do assigns+=("$1"); shift; done
  shift
  rm -f "$S"/count.*   # STUB_FAIL / STUB_GARBAGE count calls per invocation
  env "${UNSET[@]}" PATH="$BIN:$PATH" STUB_DIR="$S" STUB_CREATED_AT="$NOW_ISO" \
    LOOMWRIGHT_CLAIM_NOW="$NOW" LOOMWRIGHT_CLAIM_HOLDER="$ME" ${assigns[@]+"${assigns[@]}"} \
    "$BASH" "$SUT" "$@" >"$T/o" 2>"$T/e"
  RC=$?; OUT="$(cat "$T/o")"; ERR="$(cat "$T/e")"
  { printf '%s\n' "$OUT"; printf '%s\n' "$ERR"; } >> "$T/transcript"
}

LEASE60="$(iso $((NOW + 3600)))"

echo "== usage =="
reset_state
pc -- ; check $([ "$RC" = 2 ]; echo $?) "no subcommand ⇒ exit 2" "rc=$RC"
pc -- frobnicate "$URL"; check $([ "$RC" = 2 ]; echo $?) "unknown subcommand ⇒ exit 2" "rc=$RC"
pc -- write-prefix "$URL"; check $([ "$RC" = 2 ]; echo $?) "there is no write-prefix subcommand (exit 2)" "rc=$RC"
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
check $([ "$OUT" = "skipped reason=out_of_scope" ] && [ ! -s "$S/gh.log" ]; echo $?) "LOOMWRIGHT_CLAIM_OWNERS set: the default owner is out of scope" "out=$OUT"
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
env "${UNSET[@]}" PATH="$NOGH" STUB_DIR="$S" LOOMWRIGHT_CLAIM_HOLDER="$ME" "$BASH" "$SUT" take "$URL" >"$T/o" 2>"$T/e"; RC=$?; OUT="$(cat "$T/o")"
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

echo "== A16: guard — is a claim-guard watching this session? (no GitHub call) =="
reset_state
GH_="$T/guard-home"; GR_="$T/guard-root"; rm -rf "$GH_" "$GR_"; mkdir -p "$GH_/.claude" "$GR_/.claude"
GM_="$("$BASH" "$SUT" seams | sed -n 's/^guard_marker=//p')"
gd() { env "${UNSET[@]}" -u CLAUDE_CONFIG_DIR -u ORCA_PANE_KEY -u ORCA_AGENT_PANE PATH="$BIN:$PATH" STUB_DIR="$S" HOME="$GH_" \
         LOOMWRIGHT_CLAUDE_MANAGED_SETTINGS= "$@" "$BASH" "$SUT" guard --root "$GR_" >"$T/o" 2>"$T/e"; RC=$?; OUT="$(cat "$T/o")"; cat "$T/o" "$T/e" >> "$T/transcript"; }
gd; check $([ "$RC" = 0 ] && [ "$OUT" = "guard=absent" ]; echo $?) "no settings name the guard ⇒ guard=absent" "rc=$RC out=$OUT"
echo '{"hooks":{}}' > "$GH_/.claude/settings.json"; echo '{}' > "$GR_/.claude/settings.json"
gd; check $([ "$OUT" = "guard=absent" ]; echo $?) "settings without the marker ⇒ guard=absent" "out=$OUT"
printf '{"hooks":{"PreToolUse":[{"hooks":[{"command":"node /x/hooks/claim-guard/main.js # %s"}]}]}}\n' "$GM_" > "$GH_/.claude/settings.json"
gd; check $([ "$RC" = 0 ] && [ "$OUT" = "guard=active source=user_settings" ]; echo $?) "the user settings name the guard ⇒ active source=user_settings" "rc=$RC out=$OUT"
echo '{}' > "$GH_/.claude/settings.json"; printf '# %s\n' "$GM_" > "$GR_/.claude/settings.local.json"
gd; check $([ "$OUT" = "guard=active source=project_local_settings" ]; echo $?) "the project's local settings name it ⇒ project_local_settings" "out=$OUT"
rm -f "$GR_/.claude/settings.local.json"; mkdir -p "$T/guard-cfg"; printf '# %s\n' "$GM_" > "$T/guard-cfg/settings.local.json"
gd CLAUDE_CONFIG_DIR="$T/guard-cfg"; check $([ "$OUT" = "guard=active source=user_local_settings" ]; echo $?) "CLAUDE_CONFIG_DIR is the user config dir" "out=$OUT"
printf '# %s\n' "$GM_" > "$T/guard-managed.json"
gd LOOMWRIGHT_CLAUDE_MANAGED_SETTINGS="$T/nope.json:$T/guard-managed.json"; check $([ "$OUT" = "guard=active source=managed_settings" ]; echo $?) "managed settings name it ⇒ managed_settings" "out=$OUT"
mkdir -p "$T/guard-dir.json"
gd LOOMWRIGHT_CLAUDE_SETTINGS="$T/guard-dir.json"; check $([ "$OUT" = "guard=active source=user_settings reason=unreadable" ]; echo $?) "an unreadable settings path ⇒ active, reason=unreadable (fail CLOSED)" "out=$OUT"
gd ORCA_PANE_KEY=p1; check $([ "$OUT" = "guard=active source=orca_terminal" ]; echo $?) "an Orca terminal ⇒ active source=orca_terminal" "out=$OUT"
gd; check $([ "$OUT" = "guard=absent" ]; echo $?) "back to no guard ⇒ guard=absent" "out=$OUT"
env "${UNSET[@]}" "$BASH" "$SUT" guard --bogus >/dev/null 2>&1; RC=$?
check $([ "$RC" = 2 ]; echo $?) "guard with a bad argument ⇒ exit 2" "rc=$RC"
check $([ ! -s "$S/gh.log" ]; echo $?) "guard made no gh call"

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
  && [ "$(jq -r .marker_re "$FIX")" = '<!-- loomwright-claim v1 holder=(\S+) kind=(\S+) lease_until=(\S+) -->' ]; echo $?) "fixture carries src/claim.ts's HOLDER_RE and MARKER_RE"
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
VEC="$HERE/fixtures/lease-until-vectors.json"
check $(jq -e '(.accept | length) > 0 and (.reject | length) > 0' "$VEC" >/dev/null; echo $?) "lease-until-vectors.json is valid JSON with accept and reject vectors"
ARE="$(jq -r .accept_re "$VEC")"
check $([ "$ARE" = '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$' ]; echo $?) "the fixture's accept_re is the strict CLAIM.md form" "$ARE"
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
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=out_of_scope" ]; echo $?) "LOOMWRIGHT_CLAIM_OWNERS set: the default owner is out of scope for scope too" "rc=$RC out=$OUT"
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

# ================================================================ Part B — release --parked
# Stubs: `node` on PATH logs to node.log and runs the stub claim-step.js with bash; the stub
# claim-step.js (in temp checkouts) and the stub orca (named by ORCA_CLI_COMMAND) each write their
# argv one per line, their stdin and their LOOMWRIGHT_CLAIM_HOLDER to shared.log, where the stub gh
# also logs every call, so one file shows the order. Behaviour per leg: STUB_CS_OUT / STUB_CS_RC /
# STUB_CS_SLEEP (handover), STUB_BACK_OUT / STUB_BACK_RC (the hand-back, told by --holder),
# STUB_ORCA_RC / STUB_ORCA_ERR / STUB_ORCA_SLEEP. With no STUB_*_OUT and exit 0, claim-step does
# the swap the real handover does (posts the --to marker, deletes the from holder's) and says ok.
# `receiver` (loomwright-orca docs/HANDOFF.md §"Receiver readiness") is answered before any of that and
# never swaps: STUB_RCV_RC (default 0), STUB_RCV_OUT (default: the contract's one {v, receiver,
# accepting, reason, since} object for exit 0 / 11 / 20, nothing for any other code), STUB_RCV_SLEEP;
# STUB_RCV_SNAP=1 copies the park's body file (under $TMPDIR) to rcv.body, so a leg with no send can read it.
. "$PLUGIN/scripts/wait-lib.sh"
cat > "$BIN/node" <<'EOF'
#!/usr/bin/env bash
printf 'node %s\n' "$*" >> "${STUB_DIR:?}/node.log"
exec bash "$@"
EOF
chmod +x "$BIN/node"
CKROOT="$T/checkouts"; CK="$CKROOT/orca"; CKA="$CKROOT/orca-alt"; CKE="$CKROOT/orca-empty"
CKD="$CKROOT/orca-dir"; CKS="$CKROOT/orca with space"
mkdir -p "$CK/cli/lib/cli/src" "$CKE/cli/lib/cli/src" "$CKD/cli/lib/cli/src/claim-step.js" "$CK/hooks/claim-guard"
cat > "$CK/cli/lib/cli/src/claim-step.js" <<'EOF'
S="${STUB_DIR:?}"; C="$S/comments.json"
from="${LOOMWRIGHT_CLAIM_HOLDER-}"; to=""; back=0; prev=""
for a in "$@"; do
  case "$prev" in --holder) back=1; from="$a" ;; --to) to="$a" ;; esac
  prev="$a"
done
{ echo ">>> claim-step"; for a in "$@"; do printf 'argv: %s\n' "$a"; done
  echo "stdin-begin"; cat; echo "stdin-end"
  printf 'holder: %s\n' "${LOOMWRIGHT_CLAIM_HOLDER-unset}"; echo "<<< claim-step"; } >> "$S/shared.log"
if [ "${1:-}" = receiver ]; then
  [ -z "${STUB_RCV_SNAP:-}" ] || cat "${TMPDIR:?}"/pr-claim.*/body > "$S/rcv.body" 2>/dev/null
  if [ -n "${STUB_RCV_SLEEP:-}" ]; then sleep "$STUB_RCV_SLEEP" & echo "$$ $!" > "$S/rcv.pids"; wait; fi
  rc="${STUB_RCV_RC:-0}"
  if [ -n "${STUB_RCV_OUT+x}" ]; then [ -z "$STUB_RCV_OUT" ] || printf '%s\n' "$STUB_RCV_OUT"
  else
    case "$rc" in
      0) printf '{ "v": 1, "receiver": "%s", "accepting": true, "reason": "%s accepts PR handoffs (switched on by the owner)", "since": "2026-12-01T10:00:00.000Z" }\n' "$to" "$to" ;;
      11) printf '{ "v": 1, "receiver": "%s", "accepting": false, "reason": "%s is not switched on", "since": null }\n' "$to" "$to" ;;
      20) printf '{ "v": 1, "receiver": "%s", "accepting": false, "reason": "no receivers mirror", "since": null }\n' "$to" ;;
    esac
  fi
  exit "$rc"
fi
if [ "$back" = 1 ]; then out="${STUB_BACK_OUT-}"; given="${STUB_BACK_OUT+x}"; rc="${STUB_BACK_RC:-0}"
else
  out="${STUB_CS_OUT-}"; given="${STUB_CS_OUT+x}"; rc="${STUB_CS_RC:-0}"
  if [ -n "${STUB_CS_SLEEP:-}" ]; then sleep "$STUB_CS_SLEEP" & echo "$$ $!" > "$S/cs.pids"; wait; fi
fi
if [ -z "$given" ] && [ "$rc" = 0 ]; then
  id="$(cat "$S/nextid")"; echo $((id + 1)) > "$S/nextid"
  jq --arg from "$from" --arg to "$to" --argjson id "$id" --arg at "${STUB_CREATED_AT:?}" '
    ($at | fromdateiso8601 + 3600 | todate) as $l
    | map(select((.body // "") | contains("loomwright-claim v1 holder=\($from) ") | not))
      + [{id: $id, created_at: $at, author_association: "OWNER", user: {login: "me"},
          body: "<!-- loomwright-claim v1 holder=\($to) kind=orca-bot lease_until=\($l) -->"}]' "$C" > "$C.t" && mv "$C.t" "$C"
  printf '{\n  "ok": true,\n  "removed": 1\n}\n'
elif [ -n "$out" ]; then
  printf '%s\n' "$out"
fi
exit "$rc"
EOF
cp -R "$CK" "$CKA"; cp -R "$CK" "$CKS"
ORCA_STUB="$T/orca-bin/orca"; mkdir -p "$T/orca-bin"
cat > "$ORCA_STUB" <<'EOF'
#!/usr/bin/env bash
S="${STUB_DIR:?}"
{ echo ">>> orca"; for a in "$@"; do printf 'argv: %s\n' "$a"; done
  echo "stdin-begin"; tee "$S/orca.body"; echo "stdin-end"
  printf 'holder: %s\n' "${LOOMWRIGHT_CLAIM_HOLDER-unset}"; echo "<<< orca"; } >> "$S/shared.log"
if [ -n "${STUB_ORCA_SLEEP:-}" ]; then sleep "$STUB_ORCA_SLEEP" & echo "$$ $!" > "$S/orca.pids"; wait; fi
[ -z "${STUB_ORCA_ERR:-}" ] || printf '%s\n' "$STUB_ORCA_ERR" >&2
exit "${STUB_ORCA_RC:-0}"
EOF
chmod +x "$ORCA_STUB"
printf '#!/bin/sh\nexit 0\n' > "$T/orca-bin/orca-noexec"; chmod 644 "$T/orca-bin/orca-noexec"

# Settings fixtures (LOOMWRIGHT_CLAUDE_SETTINGS — the real user settings file is never read here).
SET="$T/settings"; mkdir -p "$SET" "$T/home"
guard_cmd() { printf "'/usr/local/bin/node' '%s/hooks/claim-guard/lib/hooks/claim-guard/src/main.js' # loomwright-claim-guard" "$1"; }
settings() { # <file> <command>…
  local f="$1"; shift
  jq -n '{hooks: {PreToolUse: [$ARGS.positional[] | {matcher: "Bash", hooks: [{type: "command", command: .}]}]}}' --args "$@" > "$f"
}
settings "$SET/none.json" "echo hi" "node /x/hooks/claim-guard/main.js # another-tag"
settings "$SET/guard.json" "echo hi" "$(guard_cmd "$CK")"
settings "$SET/guard-alt.json" "$(guard_cmd "$CKA")"
settings "$SET/two-diff.json" "$(guard_cmd "$CK")" "$(guard_cmd "$CKA")"
settings "$SET/two-same.json" "$(guard_cmd "$CK")" "$(guard_cmd "$CK")  "
settings "$SET/space.json" "$(guard_cmd "$CKS")"
printf '{"hooks": {"PreToolUse": [' > "$SET/malformed.json"

# B9: every checkout is read-only. Old mtimes plus a later reference file: any write, create or
# delete inside a checkout makes something newer than the reference (no stat, whose flags differ).
find "$CKROOT" -exec touch -t 202001010000 {} +
touch -t 202001020000 "$T/ck.ref"
ck_snapshot() { find "$CKROOT" | env LC_ALL=C sort; find "$CKROOT" -type f -exec cksum {} + | env LC_ALL=C sort; }
ck_snapshot > "$T/ck.before"
CK_DIRTY=""
ck_check() {
  if [ -n "$(find "$CKROOT" -newer "$T/ck.ref")" ] || [ "$(ck_snapshot)" != "$(cat "$T/ck.before")" ]; then
    CK_DIRTY="$CK_DIRTY $1"
  fi
}

# pp [VAR=val …] -- <args…>: pc with the park wiring (stub orca, the stub checkout as env, a settings
# fixture with no guard entry, a temp HOME); a leg's own assignments come later and win.
PP_N=0
pp() {
  local a=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do a+=("$1"); shift; done
  pc HOME="$T/home" ORCA_CLI_COMMAND="$ORCA_STUB" LOOMWRIGHT_ORCA_CHECKOUT="$CK" \
    LOOMWRIGHT_CLAUDE_SETTINGS="$SET/none.json" ${a[@]+"${a[@]}"} "$@"
  PP_N=$((PP_N + 1)); ck_check "leg$PP_N"
}
# events: one line per gh call and per stub call (`<tool> <argv joined by spaces>`), in order.
events() {
  awk '/^>>> / { tool = $2; args = ""; on = 1; ins = 0; next }
       /^<<< / { print tool args; on = 0; next }
       on && /^stdin-begin$/ { ins = 1; next }
       on && /^stdin-end$/ { ins = 0; next }
       on && !ins && /^argv: / { args = args " " substr($0, 7); next }
       on { next }
       /^gh / { print }' "$S/shared.log"
}
nonget() { events | grep -v '^gh GET ' || true; }
# field_of <tool> <n> <argv|holder>: that field of the tool's n-th call, one value per line.
field_of() {
  awk -v t="$1" -v n="$2" -v f="$3: " '
    /^>>> / { if ($2 == t) k++; on = ($2 == t && k == n); ins = 0; next }
    /^<<< / { on = 0; next }
    on && /^stdin-begin$/ { ins = 1; next }
    on && /^stdin-end$/ { ins = 0; next }
    on && !ins && index($0, f) == 1 { print substr($0, length(f) + 1) }' "$S/shared.log"
}
has_block() { grep -q "^>>> $1\$" "$S/shared.log"; }
park_state() { reset_state; label loomwright:claimed; add_marker 50 $((NOW - 600)) "$ME" $((NOW + 1800)); }
# rel_then_label: our marker deleted BEFORE the parked label is added; no orca call.
rel_then_label() {
  local ev d l
  ev="$(events)"
  d="$(printf '%s\n' "$ev" | grep -n '^gh DELETE repos/vikashruhilgit/sandbox/issues/comments/50$' | cut -d: -f1)"
  l="$(printf '%s\n' "$ev" | grep -n '^gh POST repos/vikashruhilgit/sandbox/issues/7/labels loomwright:parked$' | cut -d: -f1)"
  [ -n "$d" ] && [ -n "$l" ] && [ "$d" -lt "$l" ] && ! has_block orca && ! has_comment 50 && has_label loomwright:parked
}
note_line() { printf 'pr-claim: park handover=%s handoff=%s reason=%s pr=vikashruhilgit/sandbox#7' "$1" "$2" "$3"; }
has_err_line() { grep -qxF "$1" <<<"$ERR"; }
# parse_handoff <file>: a test-local copy of loomwright-orca src/handoff.ts parseHandoff's rules
# (header line, each field once, round optional, REPO_RE, pr > 0, project, dev-bot `none` or
# HOLDER_RE, 40-hex head, round >= 1). Prints `ok` or `invalid: <problems>`.
parse_handoff() {
  jq -Rrs '
    (gsub("\r\n"; "\n") | split("\n") | map(gsub("^\\s+|\\s+$"; ""))) as $l
    | ([range(0; $l | length) | select($l[.] == "loomwright-handoff v1")] | .[0]) as $s
    | if $s == null then "invalid: no header" else
        (reduce ($l[$s + 1:][] | select(. != "") | capture("^(?<k>[a-z-]+):\\s*(?<v>.*)$")) as $m
          ({seen: {}, problems: []};
           if (["repo", "pr", "project", "dev-bot", "head", "round"] | index([$m.k])) == null then .
           elif (.seen | has($m.k)) then .problems += ["\($m.k) given twice"]
           else .seen[$m.k] = $m.v end))
        | .seen as $f
        | (.problems + [("repo", "pr", "project", "dev-bot", "head") | . as $k | select(($f | has($k)) | not) | "\($k) is missing"])
        | if length > 0 then . else
            [ (if ($f.repo | test("^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}$")) then empty else "repo" end),
              (if ($f.pr | sub("^#"; "") | test("^[0-9]+$")) and (($f.pr | sub("^#"; "") | tonumber) > 0) then empty else "pr" end),
              (if ($f.project | test("^[^\\s].{0,99}$")) then empty else "project" end),
              (if (($f["dev-bot"] | ascii_downcase) == "none") or ($f["dev-bot"] | test("^[A-Za-z0-9._:@/+-]{1,100}$")) then empty else "dev-bot" end),
              (if ($f.head | ascii_downcase | test("^[0-9a-f]{40}$")) then empty else "head" end),
              (if ($f | has("round") | not) or (($f.round | test("^[0-9]+$")) and (($f.round | tonumber) >= 1)) then empty else "round" end) ]
          end
        | if length == 0 then "ok" else "invalid: " + join("; ") end
      end' "$1"
}
HEAD40="0123456789abcdef0123456789abcdef01234567"
P="vikashruhilgit/sandbox"

echo "== B: usage =="
reset_state
pc -- take "$URL" --parked; check $([ "$RC" = 2 ] && [ ! -s "$S/gh.log" ]; echo $?) "--parked on take ⇒ exit 2, no gh call" "rc=$RC"
pc -- release "$URL" --reason x
check $([ "$RC" = 0 ] && [ "${OUT#release_failed reason=}" != "$OUT" ] && [ ! -s "$S/gh.log" ]; echo $?) "--reason without --parked ⇒ release_failed, exit 0, no gh call" "rc=$RC out=$OUT"
pc -- release "$URL" --parked --reason
check $([ "$RC" = 0 ] && [ "${OUT#release_failed reason=}" != "$OUT" ] && [ ! -s "$S/gh.log" ]; echo $?) "--reason with no value ⇒ release_failed, exit 0" "rc=$RC out=$OUT"

echo "== B1 / B2 / B11(a): main path — handover, label, send =="
park_state
REASON_A="gate: required check ci failed (ubuntu)"
pp LOOMWRIGHT_ORCA_DEV_BOT=lw-dev -- release "$URL" --parked --reason "$REASON_A"
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=done handoff=sent checkout=env" ] && [ -z "$ERR" ]; echo $?) \
  "released parked=added handover=done handoff=sent, exit 0, nothing on stderr" "rc=$RC out=$OUT err=$ERR"
EXPECT_EV="gh PRVIEW pr view 7 -R $P --json headRefOid
claim-step receiver --to pr-merge
claim-step handover --repo $P --pr 7 --to pr-merge --lease-minutes 60
gh POST repos/$P/issues/7/labels loomwright:parked
orca orchestration send --to bot:pr-merge --type status --subject loomwright-handoff $P#7 --body-file -"
check $([ "$(nonget)" = "$EXPECT_EV" ]; echo $?) "order: head read, receiver --to pr-merge (accepting, exit 0), handover --to pr-merge, label add, orca send" "$(nonget | tr '\n' '|')"
check $([ "$(field_of claim-step 1 holder)" = "$ME" ] && [ "$(field_of claim-step 2 holder)" = "$ME" ]; echo $?) "the receiver and the handover children's LOOMWRIGHT_CLAIM_HOLDER is the run's holder" "$(field_of claim-step 1 holder)|$(field_of claim-step 2 holder)"
check $([ "$(cat "$S/node.log")" = "node $CK/cli/lib/cli/src/claim-step.js receiver --to pr-merge
node $CK/cli/lib/cli/src/claim-step.js handover --repo $P --pr 7 --to pr-merge --lease-minutes 60" ]; echo $?) \
  "node ran <checkout>/cli/lib/cli/src/claim-step.js receiver …, then handover … exactly" "$(cat "$S/node.log")"
EXPECT_ARGV="orchestration
send
--to
bot:pr-merge
--type
status
--subject
loomwright-handoff $P#7
--body-file
-"
check $([ "$(field_of orca 1 argv)" = "$EXPECT_ARGV" ]; echo $?) "the send argv is exactly the B2 line" "$(field_of orca 1 argv | tr '\n' '|')"
check $([ "$(ghcount '^DELETE .*/issues/comments/')" = 0 ] && [ "$(jq -r '[.[] | .body] | join("|")' "$S/comments.json")" = "<!-- loomwright-claim v1 holder=pr-merge kind=orca-bot lease_until=$LEASE60 -->" ]; echo $?) \
  "no marker delete by pr-claim.sh: the handover moved the claim (one marker, pr-merge's)" "$(ghlog | tr '\n' '|')"
check $(has_label loomwright:parked; echo $?) "loomwright:parked is on"
EXPECT_BODY="loomwright-handoff v1
repo: $P
pr: 7
project: sandbox
dev-bot: lw-dev
head: $HEAD40
round: 1
reason: $REASON_A
holder: $ME"
BODY="$(cat "$S/orca.body")"
check $([ "$BODY" = "$EXPECT_BODY" ]; echo $?) "the body is the v1 form: header first, every field, dev-bot lw-dev, head, round 1, holder" "$BODY"
dup=""; for k in repo pr project dev-bot head round reason holder; do
  [ "$(grep -c "^$k: " "$S/orca.body")" = 1 ] || dup="$dup $k"
done
check $([ -z "$dup" ] && [ "$(sed -n 1p "$S/orca.body")" = "loomwright-handoff v1" ]; echo $?) "header first, each field exactly once" "$dup"
check $([ "$(parse_handoff "$S/orca.body")" = ok ]; echo $?) "the parseHandoff rules accept the body" "$(parse_handoff "$S/orca.body")"
grep -v '^head: ' "$S/orca.body" > "$T/nohead.body"
check $([ "$(parse_handoff "$T/nohead.body")" = "invalid: head is missing" ]; echo $?) "control: the parser copy refuses a body with no head" "$(parse_handoff "$T/nohead.body")"
park_state
pp -- release "$URL" --parked --reason "$(printf 'gate:\trequired  check\n   ci failed \t')"
check $([ "$RC" = 0 ] && [ "$(grep -c '^reason: ' "$S/orca.body")" = 1 ] && grep -qx 'reason: gate: required check ci failed' "$S/orca.body" && [ "$(parse_handoff "$S/orca.body")" = ok ]; echo $?) \
  "a reason with a newline and tabs reads back collapsed to one line" "$(grep '^reason' "$S/orca.body")"
park_state
pp -- release "$URL" --parked
check $([ "$RC" = 0 ] && grep -qx 'reason: unspecified' "$S/orca.body"; echo $?) "no --reason ⇒ reason: unspecified" "$(grep '^reason' "$S/orca.body")"
park_state
pp -- release "$URL" --parked --reason "$(printf 'x%.0s' $(seq 1 300))"
check $([ "$(grep '^reason: ' "$S/orca.body" | wc -c | tr -d ' ')" = 209 ]; echo $?) "a 300-char reason is cut to 200 chars" "$(grep '^reason' "$S/orca.body" | wc -c)"
park_state
pp STUB_HEAD="0123456789ABCDEF0123456789ABCDEF01234567" -- release "$URL" --parked
check $([ "$RC" = 0 ] && grep -qx "head: $HEAD40" "$S/orca.body"; echo $?) "an upper-case head SHA is sent lower-case" "out=$OUT"
park_state
pp STUB_CS_OUT='{"ok":true,"claim":{"holder":"pr-merge"}}' -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=done handoff=sent checkout=env" ]; echo $?) "control: {\"ok\":true,…} exit 0 proceeds" "out=$OUT"

echo "== B3 / B11(b): dev-bot =="
park_state
pp -- release "$URL" --parked
check $([ "$RC" = 0 ] && grep -qx 'dev-bot: none' "$S/orca.body" && grep -qx "holder: $ME" "$S/orca.body" && [ -z "$ERR" ]; echo $?) "LOOMWRIGHT_ORCA_DEV_BOT unset ⇒ dev-bot: none, no stderr" "err=$ERR"
for v in 'loomwright@x/y' none NONE 'bad bot'; do
  park_state
  pp LOOMWRIGHT_ORCA_DEV_BOT="$v" -- release "$URL" --parked
  check $([ "$RC" = 0 ] && grep -qx 'dev-bot: none' "$S/orca.body" && grep -qx "holder: $ME" "$S/orca.body" \
    && has_err_line "pr-claim: dev_bot_invalid value=$v" && [ "$(printf '%s\n' "$ERR" | grep -c .)" = 1 ]; echo $?) \
    "LOOMWRIGHT_ORCA_DEV_BOT='$v' ⇒ dev-bot: none + one dev_bot_invalid line" "err=$ERR"
done

echo "== B8 / B11(c): anything but ok:true falls back (release, then label, no send) =="
b8() { # <desc> <stub out> <stub rc> <reason>
  park_state
  pp STUB_CS_OUT="$2" STUB_CS_RC="$3" -- release "$URL" --parked
  check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=refused handoff=skipped reason=$4 checkout=env" ] && rel_then_label \
    && has_err_line "$(note_line refused skipped "$4")"; echo $?) \
    "$1 ⇒ handover=refused reason=$4, release then label, no send" "rc=$RC out=$OUT ev=$(events | tr '\n' '|') err=$ERR"
}
b8 'lost-race, exit 1' '{"ok":false,"reason":"lost-race"}' 1 lost-race
EXPECT_EV="gh PRVIEW pr view 7 -R $P --json headRefOid
claim-step receiver --to pr-merge
claim-step handover --repo $P --pr 7 --to pr-merge --lease-minutes 60
gh DELETE repos/$P/issues/comments/50
gh DELETE repos/$P/issues/7/labels/loomwright%3Aclaimed
gh POST repos/$P/issues/7/labels loomwright:parked"
check $([ "$(nonget)" = "$EXPECT_EV" ]; echo $?) "refused: the receiver (accepting), the handover attempt, then the marker delete, then the label add" "$(nonget | tr '\n' '|')"
b8 '{"ok":false,"reason":"held"} exit 1' '{"ok":false,"reason":"held"}' 1 held
b8 '{"ok":false,"error":…} exit 2' '{"ok":false,"error":"gh: HTTP 502"}' 2 'gh: HTTP 502'
b8 '{"ok":"true"} (a string)' '{"ok":"true"}' 0 'no ok:true answer (exit 0)'
b8 '{}' '{}' 0 'no ok:true answer (exit 0)'
b8 'non-JSON text, exit 0' 'all good' 0 'unparseable answer (exit 0)'
b8 'no output, exit 0' '' 0 'no answer (exit 0)'
b8 '{"ok":true} but exit 1' '{"ok":true}' 1 'no ok:true answer (exit 1)'

echo "== B5 / B11(d): pre-checks ⇒ no claim-step.js, no orca; release then label =="
# Each leg breaks ONE pre-check and leaves every other one passing (stub orca, jq, the stub
# checkout and claim-step.js, the stub node, a 40-hex head), so only the pre-check under test can
# end the run. A leg before the head read also asserts no head read (no PRVIEW): a later pre-check
# that happens to give the same reason would read the head first. The one exception is the
# no-checkout leg: with CHECKOUT empty, the claim-step.js check looks at /cli/lib/cli/src/claim-step.js,
# which this suite cannot create, so that check is indistinguishable from the empty-checkout one.
precheck() { # <desc> <reason> <checkout src> [VAR=val …]
  local desc="$1" why="$2" src="$3"; shift 3
  park_state
  pp "$@" -- release "$URL" --parked --reason r
  check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped handoff=skipped reason=$why checkout=$src" ] && rel_then_label \
    && [ ! -s "$S/node.log" ] && ! has_block claim-step && has_err_line "$(note_line skipped skipped "$why")" \
    && { [ "$why" = head_unreadable ] || [ "$(ghcount '^PRVIEW')" = 0 ]; }; echo $?) \
    "$desc ⇒ reason=$why, no node/claim-step/orca call, release then label" "rc=$RC out=$OUT ev=$(events | tr '\n' '|') err=$ERR"
}
precheck "orca absent" orca_unavailable env ORCA_CLI_COMMAND="$T/missing-orca"
precheck "orca not executable" orca_unavailable env ORCA_CLI_COMMAND="$T/orca-bin/orca-noexec"
precheck "no checkout resolved (env unset, settings without a guard entry)" claim_step_unavailable none LOOMWRIGHT_ORCA_CHECKOUT=
precheck "LOOMWRIGHT_ORCA_PARK_HANDOFF=0" disabled none LOOMWRIGHT_ORCA_PARK_HANDOFF=0
check $([ "$(ghcount '^PRVIEW')" = 0 ]; echo $?) "disabled reads no head"
precheck "head read fails" head_unreadable env STUB_FAIL="PRVIEW#1"
precheck "head not 40 hex" head_unreadable env STUB_HEAD=abc123
precheck "head empty" head_unreadable env STUB_HEAD=
NONODE="$T/nonode"; mkdir -p "$NONODE"
for tool in bash jq tr sed mktemp rm grep env date ps awk sleep cat mv cut; do
  p="$(command -v "$tool")" && ln -s "$p" "$NONODE/$tool"
done
ln -s "$BIN/gh" "$NONODE/gh"
park_state
env "${UNSET[@]}" PATH="$NONODE" STUB_DIR="$S" STUB_CREATED_AT="$NOW_ISO" LOOMWRIGHT_CLAIM_NOW="$NOW" LOOMWRIGHT_CLAIM_HOLDER="$ME" \
  HOME="$T/home" ORCA_CLI_COMMAND="$ORCA_STUB" LOOMWRIGHT_ORCA_CHECKOUT="$CK" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/none.json" \
  "$BASH" "$SUT" release "$URL" --parked >"$T/o" 2>"$T/e"; RC=$?; OUT="$(cat "$T/o")"; ERR="$(cat "$T/e")"
{ printf '%s\n' "$OUT"; printf '%s\n' "$ERR"; } >> "$T/transcript"
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped handoff=skipped reason=claim_step_unavailable checkout=env" ] && rel_then_label && ! has_block claim-step \
  && [ "$(ghcount '^PRVIEW')" = 0 ]; echo $?) \
  "no node on PATH ⇒ claim_step_unavailable, no head read, release then label" "rc=$RC out=$OUT err=$ERR"
# No jq (B6: nothing resolved ⇒ claim_step_unavailable): the marker read needs jq, so the release
# reports release_failed; the label add needs none and still runs. The NONODE dir minus jq, plus
# the suite's STUB node (never the real one), so the no-node pre-check passes and only the jq
# pre-check can end the run: past it, the head read (PRVIEW) would run and say head_unreadable.
NOJQ="$T/nojq"; mkdir -p "$NOJQ"
for tool in bash tr sed mktemp rm grep env date ps awk sleep cat mv cut; do
  p="$(command -v "$tool")" && ln -s "$p" "$NOJQ/$tool"
done
ln -s "$BIN/gh" "$NOJQ/gh"
ln -s "$BIN/node" "$NOJQ/node"
nojq() { # <args…>: the SUT on the jq-less PATH (the park wiring as in pp)
  rm -f "$S"/count.*
  env "${UNSET[@]}" PATH="$NOJQ" STUB_DIR="$S" STUB_CREATED_AT="$NOW_ISO" LOOMWRIGHT_CLAIM_NOW="$NOW" LOOMWRIGHT_CLAIM_HOLDER="$ME" \
    HOME="$T/home" ORCA_CLI_COMMAND="$ORCA_STUB" LOOMWRIGHT_ORCA_CHECKOUT="$CK" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/none.json" \
    "$BASH" "$SUT" "$@" >"$T/o" 2>"$T/e"; RC=$?; OUT="$(cat "$T/o")"; ERR="$(cat "$T/e")"
  { printf '%s\n' "$OUT"; printf '%s\n' "$ERR"; } >> "$T/transcript"
}
park_state
nojq release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped handoff=skipped reason=claim_step_unavailable checkout=env release_failed=jq is not installed" ] \
  && [ "$(nonget)" = "gh POST repos/$P/issues/7/labels loomwright:parked" ] && has_label loomwright:parked \
  && [ ! -s "$S/node.log" ] && ! has_block claim-step && ! has_block orca && [ "$(ghcount '^PRVIEW')" = 0 ] \
  && has_err_line "$(note_line skipped skipped claim_step_unavailable)"; echo $?) \
  "no jq on PATH (stub node present) ⇒ --parked still adds the label, reason=claim_step_unavailable, park stderr line, no head read, no node/orca" "rc=$RC out=$OUT ev=$(events | tr '\n' '|') err=$ERR"
park_state
nojq release "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "release_failed reason=jq is not installed" ] && [ ! -s "$S/gh.log" ]; echo $?) \
  "no jq on PATH ⇒ plain release keeps release_failed, exit 0, no gh call" "rc=$RC out=$OUT"
for sub in take renew assert; do
  park_state
  nojq "$sub" "$URL"
  check $([ "$RC" = 12 ] && [ "$OUT" = "unreadable reason=jq is not installed" ] && [ ! -s "$S/gh.log" ]; echo $?) \
    "no jq on PATH ⇒ $sub fails CLOSED (exit 12), no gh call" "rc=$RC out=$OUT"
done

echo "== B6: checkout resolution =="
park_state
pp LOOMWRIGHT_CLAUDE_SETTINGS="$SET/guard-alt.json" -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=done handoff=sent checkout=env" ] && grep -qF "node $CK/cli/" "$S/node.log" && ! grep -qF "$CKA" "$S/node.log"; echo $?) \
  "LOOMWRIGHT_ORCA_CHECKOUT wins over a guard entry naming another checkout" "out=$OUT node=$(cat "$S/node.log")"
park_state
pp LOOMWRIGHT_ORCA_CHECKOUT= LOOMWRIGHT_CLAUDE_SETTINGS="$SET/guard.json" -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=done handoff=sent checkout=claim_guard" ] && grep -qF "node $CK/cli/lib/cli/src/claim-step.js handover" "$S/node.log"; echo $?) \
  "env unset + the guard entry ⇒ that checkout, checkout=claim_guard" "out=$OUT node=$(cat "$S/node.log")"
park_state
pp LOOMWRIGHT_ORCA_CHECKOUT= LOOMWRIGHT_CLAUDE_SETTINGS="$SET/two-same.json" -- release "$URL" --parked
check $([ "$OUT" = "released parked=added handover=done handoff=sent checkout=claim_guard" ]; echo $?) "two guard entries naming the SAME checkout (one with trailing space) ⇒ resolved" "out=$OUT"
park_state
pp LOOMWRIGHT_ORCA_CHECKOUT= LOOMWRIGHT_CLAUDE_SETTINGS="$SET/space.json" -- release "$URL" --parked
check $([ "$OUT" = "released parked=added handover=done handoff=sent checkout=claim_guard" ] && grep -qF "node $CKS/cli/lib/cli/src/claim-step.js" "$S/node.log"; echo $?) \
  "a quoted checkout path with a space resolves whole (quotes stripped)" "out=$OUT node=$(cat "$S/node.log")"
for fx in none malformed two-diff missing; do
  precheck "env unset + settings '$fx'" claim_step_unavailable none LOOMWRIGHT_ORCA_CHECKOUT= LOOMWRIGHT_CLAUDE_SETTINGS="$SET/$fx.json"
done

echo "== B7: claim-step.js must be a regular file before node runs =="
precheck "checkout without claim-step.js" claim_step_unavailable env LOOMWRIGHT_ORCA_CHECKOUT="$CKE"
precheck "claim-step.js is a directory" claim_step_unavailable env LOOMWRIGHT_ORCA_CHECKOUT="$CKD"

echo "== B1(6) / B11(e): send fails after the handover ⇒ hand back, then release =="
NOBOT="There is no bot named pr-merge on this computer"
park_state
pp STUB_ORCA_RC=1 STUB_ORCA_ERR="$NOBOT" -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=done handoff=failed reason=$NOBOT restored=true checkout=env" ] \
  && has_err_line "$(note_line done failed "$NOBOT")" && ! grep -q 'restored=false' <<<"$ERR"; echo $?) \
  "handoff=failed reason=<orca's stderr> restored=true, exit 0" "rc=$RC out=$OUT err=$ERR"
EXPECT_EV="gh PRVIEW pr view 7 -R $P --json headRefOid
claim-step receiver --to pr-merge
claim-step handover --repo $P --pr 7 --to pr-merge --lease-minutes 60
gh POST repos/$P/issues/7/labels loomwright:parked
orca orchestration send --to bot:pr-merge --type status --subject loomwright-handoff $P#7 --body-file -
claim-step handover --repo $P --pr 7 --holder pr-merge --to $ME --lease-minutes 60
gh DELETE repos/$P/issues/comments/1001
gh DELETE repos/$P/issues/7/labels/loomwright%3Aclaimed"
check $([ "$(nonget)" = "$EXPECT_EV" ]; echo $?) "order: receiver, handover, label, send, hand-back (--holder pr-merge --to <holder>), release" "$(nonget | tr '\n' '|')"
check $([ "$(field_of claim-step 3 holder)" = pr-merge ] && [ "$(jq length "$S/comments.json")" = 0 ] && has_label loomwright:parked && ! has_label loomwright:claimed; echo $?) \
  "hand-back runs as pr-merge; afterwards no marker, parked on, claimed off"
park_state
pp STUB_ORCA_RC=1 STUB_ORCA_ERR="$NOBOT" STUB_BACK_OUT='{"ok":false,"reason":"not-held"}' STUB_BACK_RC=1 -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=done handoff=failed reason=$NOBOT restored=false checkout=env" ] \
  && grep -q '^pr-claim: park: restored=false: .*not-held' <<<"$ERR" && has_comment 1000 && has_label loomwright:claimed; echo $?) \
  "hand-back fails ⇒ restored=false + a stderr line; pr-merge's marker and the claimed label stay" "rc=$RC out=$OUT err=$ERR"

echo "== B5 / B11(f): the watchdog =="
park_state
t0="$(date +%s)"
pp LOOMWRIGHT_CLAIM_WATCHDOG_S=1 STUB_ORCA_SLEEP=30 -- release "$URL" --parked
t1="$(date +%s)"
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=done handoff=failed reason=timeout restored=true checkout=env" ] && [ $((t1 - t0)) -lt 15 ]; echo $?) \
  "a send that hangs past the watchdog ⇒ handoff=failed reason=timeout, hand-back, exit 0, well under the stub's 30 s" "rc=$RC out=$OUT took=$((t1 - t0))s"
check $([ "$(nonget | sed -n 6p)" = "claim-step handover --repo $P --pr 7 --holder pr-merge --to $ME --lease-minutes 60" ]; echo $?) "the hand-back follows the timed-out send" "$(nonget | tr '\n' '|')"
gone=1; pids="$(cat "$S/orca.pids" 2>/dev/null)"
[ -n "$pids" ] || gone=0
for p in $pids; do wait_for_pid_gone "$p" 5 || gone=0; done
check $([ "$gone" = 1 ]; echo $?) "the hung send stub and its sleep child are gone (marker-file pids)" "pids=$pids"
park_state
t0="$(date +%s)"
pp LOOMWRIGHT_CLAIM_WATCHDOG_S=1 STUB_CS_SLEEP=30 -- release "$URL" --parked
t1="$(date +%s)"
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=refused handoff=skipped reason=timeout checkout=env" ] && rel_then_label && [ $((t1 - t0)) -lt 15 ]; echo $?) \
  "a hung handover ⇒ refused reason=timeout, release then label" "rc=$RC out=$OUT took=$((t1 - t0))s"
gone=1; pids="$(cat "$S/cs.pids" 2>/dev/null)"
[ -n "$pids" ] || gone=0
for p in $pids; do wait_for_pid_gone "$p" 5 || gone=0; done
check $([ "$gone" = 1 ]; echo $?) "the hung claim-step stub and its sleep child are gone" "pids=$pids"

echo "== B11(g) / B5: out of scope, no gh, plain release ⇒ no claim-step.js, no orca =="
reset_state
pp -- release "https://github.com/someone-else/repo/pull/3" --parked --reason x
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=out_of_scope" ] && [ -z "$ERR" ] && [ ! -s "$S/gh.log" ] && [ ! -s "$S/shared.log" ] && [ ! -s "$S/node.log" ]; echo $?) \
  "out of scope ⇒ skipped, empty gh / claim-step / orca / node logs, no stderr line" "rc=$RC out=$OUT err=$ERR"
reset_state
pp LOOMWRIGHT_GH_BIN="$T/missing-gh" -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "skipped reason=gh_unavailable" ] && has_err_line "$(note_line skipped skipped gh_unavailable)" && [ ! -s "$S/shared.log" ] && [ ! -s "$S/node.log" ]; echo $?) \
  "no gh ⇒ skipped reason=gh_unavailable + the park stderr line, no call" "rc=$RC out=$OUT err=$ERR"
park_state
pp -- release "$URL"
check $([ "$RC" = 0 ] && [ "$OUT" = "released removed=1 label=removed" ] && ! has_block claim-step && ! has_block orca && [ ! -s "$S/node.log" ] \
  && ! has_label loomwright:parked && [ "$(ghcount '^PRVIEW')" = 0 ]; echo $?) "a plain release never hands over, labels or sends" "rc=$RC out=$OUT"

echo "== B1: label and release failures never stop the park =="
park_state
pp STUB_FAIL="POST#1" -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=failed handover=done handoff=sent checkout=env" ] && grep -q '^pr-claim: parked_label=add_failed ' <<<"$ERR" && has_block orca; echo $?) \
  "label add fails on the main path ⇒ parked=failed, the send still goes, exit 0" "rc=$RC out=$OUT err=$ERR"
park_state
pp STUB_FAIL="POST#1" STUB_ORCA_RC=1 STUB_ORCA_ERR=down -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=done handoff=failed reason=down restored=true checkout=env" ] && [ "$(ghcount '^POST .*/labels loomwright:parked$')" = 2 ]; echo $?) \
  "label add failed before a failed send ⇒ retried after the hand-back (parked=added)" "rc=$RC out=$OUT"
park_state
pp STUB_CS_OUT='{"ok":false,"reason":"held"}' STUB_CS_RC=1 STUB_FAIL="GET#1" -- release "$URL" --parked
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=refused handoff=skipped reason=held checkout=env release_failed=gh: HTTP 502: Bad Gateway" ] && has_label loomwright:parked && ! has_block orca; echo $?) \
  "fallback whose comment read fails ⇒ release_failed=… reported, the label still added, exit 0" "rc=$RC out=$OUT"

echo "== B14: receiver readiness — ask first; not accepting ⇒ release, label, status send to a stand-in =="
# loomwright-orca docs/HANDOFF.md §"Receiver readiness": `claim-step.js receiver --to <merge bot>` exits 0
# accepting, 11 not accepting, 20 unknown, 2 bad input / old CLI. Only exit 0 hands over. Each leg pins the
# exact non-GET call list (head read, the receiver, NO handover, our marker delete, the label, the send),
# the exact result line and the park stderr line. The merge-bot setting is unset, so the stand-in is the
# dev bot (lw-dev) unless a leg says otherwise.
RV_HEAD="gh PRVIEW pr view 7 -R $P --json headRefOid"
RV_ASK="claim-step receiver --to pr-merge"
RV_HO="claim-step handover --repo $P --pr 7 --to pr-merge --lease-minutes 60"
RV_REL="gh DELETE repos/$P/issues/comments/50
gh DELETE repos/$P/issues/7/labels/loomwright%3Aclaimed
gh POST repos/$P/issues/7/labels loomwright:parked"
rv_send() { printf 'orca orchestration send --to bot:%s --type status --subject loomwright-handoff %s#7 --body-file -' "$1" "$P"; }
rv_ev() { # <skipped|refused> <stand-in|""> — the expected non-GET call list of a receiver fallback
  printf '%s\n%s\n' "$RV_HEAD" "$RV_ASK"
  [ "$1" = skipped ] || printf '%s\n' "$RV_HO"
  printf '%s' "$RV_REL"
  [ -z "$2" ] || printf '\n%s' "$(rv_send "$2")"
}
rcv_fb() { # <desc> <skipped|refused> <reason> [VAR=val …] — the fallback reaches lw-dev and the send succeeds
  local desc="$1" ho="$2" why="$3"; shift 3
  park_state
  pp LOOMWRIGHT_ORCA_DEV_BOT=lw-dev "$@" -- release "$URL" --parked --reason r
  check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=$ho handoff=sent stand_in=lw-dev reason=$why checkout=env" ] \
    && [ "$(nonget)" = "$(rv_ev "$ho" lw-dev)" ] && has_err_line "$(note_line "$ho" sent "$why")" \
    && [ "$(jq length "$S/comments.json")" = 0 ] && has_label loomwright:parked && ! has_label loomwright:claimed \
    && [ "$(parse_handoff "$S/orca.body")" = ok ] && grep -qx 'dev-bot: lw-dev' "$S/orca.body" && grep -qx 'reason: r' "$S/orca.body" \
    && [ "$(field_of claim-step 1 holder)" = "$ME" ]; echo $?) \
    "$desc ⇒ handover=$ho, release then label then ONE status send to bot:lw-dev, reason=$why, exit 0" \
    "rc=$RC out=$OUT ev=$(nonget | tr '\n' '|') err=$ERR"
}
rcv_fb "receiver exit 11 (not accepting)" skipped not_accepting STUB_RCV_RC=11
rcv_fb "receiver exit 20 (unknown: no mirror)" skipped receiver_unknown STUB_RCV_RC=20
rcv_fb "receiver exit 2 (bad input / old CLI, nothing printed)" skipped receiver_unavailable STUB_RCV_RC=2
rcv_fb "receiver exit 7 (an unexpected code)" skipped receiver_unavailable STUB_RCV_RC=7
rcv_fb "receiver says accepting:true but exits 11 (the exit code decides)" skipped not_accepting STUB_RCV_RC=11 \
  STUB_RCV_OUT='{ "v": 1, "receiver": "pr-merge", "accepting": true, "reason": "x", "since": null }'
NA11='{ "ok": false, "reason": "not-accepting", "receiver": { "v": 1, "receiver": "pr-merge", "accepting": false, "reason": "pr-merge is not switched on", "since": null }, "receiverExit": 11, "holder": "'"$ME"'" }'
NA20='{ "ok": false, "reason": "not-accepting", "receiver": { "v": 1, "receiver": "pr-merge", "accepting": false, "reason": "no receivers mirror", "since": null }, "receiverExit": 20, "holder": "'"$ME"'" }'
rcv_fb "receiver exit 0, then handover refused not-accepting exit 11" refused not_accepting STUB_CS_OUT="$NA11" STUB_CS_RC=11
rcv_fb "receiver exit 0, then handover refused not-accepting exit 20" refused receiver_unknown STUB_CS_OUT="$NA20" STUB_CS_RC=20
# a handover refusal that is not `not-accepting` keeps today's no-send fallback, whatever its exit code
b8 '{"ok":false,"reason":"held"} exit 11 (not not-accepting)' '{"ok":false,"reason":"held"}' 11 held
b8 '{"ok":false,"reason":"not-accepting"} but exit 1 (the exit code decides)' '{"ok":false,"reason":"not-accepting"}' 1 not-accepting
# the receiver watchdog: a hung receiver ⇒ reason=timeout, no handover, its tree gone
park_state
t0="$(date +%s)"
pp LOOMWRIGHT_ORCA_DEV_BOT=lw-dev LOOMWRIGHT_CLAIM_WATCHDOG_S=1 STUB_RCV_SLEEP=30 -- release "$URL" --parked --reason r
t1="$(date +%s)"
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped handoff=sent stand_in=lw-dev reason=timeout checkout=env" ] \
  && [ "$(nonget)" = "$(rv_ev skipped lw-dev)" ] && has_err_line "$(note_line skipped sent timeout)" && [ $((t1 - t0)) -lt 15 ]; echo $?) \
  "a receiver hung past the watchdog ⇒ reason=timeout, no handover, release, label, send, well under the stub's 30 s" "rc=$RC out=$OUT ev=$(nonget | tr '\n' '|') took=$((t1 - t0))s"
gone=1; pids="$(cat "$S/rcv.pids" 2>/dev/null)"
[ -n "$pids" ] || gone=0
for p in $pids; do wait_for_pid_gone "$p" 5 || gone=0; done
check $([ "$gone" = 1 ]; echo $?) "the hung receiver stub and its sleep child are gone" "pids=$pids"
# the stand-in: the merge-bot setting first (even the non-accepting bot itself: a status message moves no claim)
park_state
pp LOOMWRIGHT_ORCA_MERGE_BOT=tony LOOMWRIGHT_ORCA_DEV_BOT=lw-dev STUB_RCV_RC=11 -- release "$URL" --parked --reason r
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped handoff=sent stand_in=tony reason=not_accepting checkout=env" ] \
  && [ "$(nonget)" = "$RV_HEAD
claim-step receiver --to tony
$RV_REL
$(rv_send tony)" ]; echo $?) \
  "stand-in = the merge-bot setting when set (receiver asked --to tony, send --to bot:tony, stand_in=tony)" "rc=$RC out=$OUT ev=$(nonget | tr '\n' '|')"
park_state
pp LOOMWRIGHT_ORCA_DEV_BOT=lw-dev STUB_RCV_RC=11 -- release "$URL" --parked --reason r
check $([ "$OUT" = "released parked=added handover=skipped handoff=sent stand_in=lw-dev reason=not_accepting checkout=env" ] \
  && [ "$(field_of orca 1 argv | sed -n '/^--to$/{n;p;}')" = bot:lw-dev ] && ! grep -q dev_bot_invalid <<<"$ERR"; echo $?) \
  "stand-in = the dev bot when the merge-bot setting is unset (send --to bot:lw-dev, stand_in=lw-dev)" "out=$OUT err=$ERR"
for v in 'bad bot' 'loomwright@x/y'; do
  park_state
  mkdir -p "$T/tmpd-none"; rm -rf "$T/tmpd-none"/*
  pp TMPDIR="$T/tmpd-none" LOOMWRIGHT_ORCA_DEV_BOT="$v" STUB_RCV_RC=11 STUB_RCV_SNAP=1 -- release "$URL" --parked --reason r
  check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped handoff=skipped stand_in=none reason=not_accepting checkout=env" ] \
    && [ "$(nonget)" = "$(rv_ev skipped "")" ] && ! has_block orca && has_err_line "$(note_line skipped skipped not_accepting)" \
    && [ "$(printf '%s\n' "$ERR" | grep -c 'dev_bot_invalid')" = 1 ] && has_err_line "pr-claim: dev_bot_invalid value=$v" \
    && grep -qx 'dev-bot: none' "$S/rcv.body" && [ "$(parse_handoff "$S/rcv.body")" = ok ]; echo $?) \
    "stand-in = none (merge-bot setting unset, dev bot '$v' invalid) ⇒ no send, handoff=skipped stand_in=none, ONE dev_bot_invalid line, body dev-bot: none" \
    "rc=$RC out=$OUT ev=$(nonget | tr '\n' '|') err=$ERR body=$(tr '\n' '|' < "$S/rcv.body" 2>/dev/null)"
done
park_state
pp STUB_RCV_RC=20 -- release "$URL" --parked --reason r
check $([ "$OUT" = "released parked=added handover=skipped handoff=skipped stand_in=none reason=receiver_unknown checkout=env" ] && ! has_block orca && [ -z "$(printf '%s\n' "$ERR" | grep dev_bot_invalid)" ]; echo $?) \
  "stand-in = none with both settings unset ⇒ no send, no dev_bot_invalid line" "out=$OUT err=$ERR"
# the fallback's send fails: no retry, no hand-back (the claim is already free)
park_state
pp LOOMWRIGHT_ORCA_DEV_BOT=lw-dev STUB_RCV_RC=11 STUB_ORCA_RC=1 STUB_ORCA_ERR="$NOBOT" -- release "$URL" --parked --reason r
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped handoff=failed stand_in=lw-dev reason=not_accepting ($NOBOT) checkout=env" ] \
  && [ "$(nonget)" = "$(rv_ev skipped lw-dev)" ] && [ "$(grep -c '^>>> claim-step$' "$S/shared.log")" = 1 ] && [ "$(grep -c '^>>> orca$' "$S/shared.log")" = 1 ] \
  && has_err_line "$(note_line skipped failed "not_accepting ($NOBOT)")" && [ "$(jq length "$S/comments.json")" = 0 ]; echo $?) \
  "the fallback send fails ⇒ handoff=failed, reason carries ' (<first error line>)', one send, no hand-back, exit 0" "rc=$RC out=$OUT ev=$(nonget | tr '\n' '|') err=$ERR"
park_state
pp LOOMWRIGHT_ORCA_DEV_BOT=lw-dev STUB_RCV_RC=11 LOOMWRIGHT_CLAIM_WATCHDOG_S=1 STUB_ORCA_SLEEP=30 -- release "$URL" --parked --reason r
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=added handover=skipped handoff=failed stand_in=lw-dev reason=not_accepting (timeout) checkout=env" ] \
  && [ "$(grep -c '^>>> claim-step$' "$S/shared.log")" = 1 ]; echo $?) \
  "the fallback send hangs past the watchdog ⇒ handoff=failed reason=not_accepting (timeout), no hand-back" "rc=$RC out=$OUT"
gone=1; pids="$(cat "$S/orca.pids" 2>/dev/null)"
[ -n "$pids" ] || gone=0
for p in $pids; do wait_for_pid_gone "$p" 5 || gone=0; done
check $([ "$gone" = 1 ]; echo $?) "the hung fallback send stub and its sleep child are gone" "pids=$pids"
# a label failure on the fallback never stops the send
park_state
pp LOOMWRIGHT_ORCA_DEV_BOT=lw-dev STUB_RCV_RC=11 STUB_FAIL="POST#1" -- release "$URL" --parked --reason r
check $([ "$RC" = 0 ] && [ "$OUT" = "released parked=failed handover=skipped handoff=sent stand_in=lw-dev reason=not_accepting checkout=env" ] && has_block orca; echo $?) \
  "the fallback's label add fails ⇒ parked=failed, the send still goes, exit 0" "rc=$RC out=$OUT"

echo "== B9: the checkouts were never written =="
check $([ -z "$CK_DIRTY" ] && [ "$PP_N" -gt 20 ]; echo $?) "file listing, contents and mtimes identical before and after every one of $PP_N legs" "dirty after:$CK_DIRTY"

echo "== B10: one place =="
B10_RE='orchestration send|claim-step\.js|ORCA_CLI_COMMAND|LOOMWRIGHT_ORCA_CHECKOUT|LOOMWRIGHT_ORCA_DEV_BOT|loomwright-claim-guard'
scanned=0
for d in scripts agents skills commands; do [ -d "$PLUGIN/$d" ] && scanned=$((scanned + 1)); done
hits="$(grep -rnE "$B10_RE" "$PLUGIN/scripts" "$PLUGIN/agents" "$PLUGIN/skills" "$PLUGIN/commands" 2>/dev/null \
  | grep -v -e "^$PLUGIN/scripts/adapters/orca/pr-claim\.sh:" -e "^$PLUGIN/scripts/adapters/orca/test-pr-claim\.sh:" \
      -e "^$PLUGIN/scripts/adapters/orca/fixtures/" || true)"
check $([ "$scanned" = 4 ] && [ -z "$hits" ]; echo $?) "release --parked in adapters/orca/pr-claim.sh is the only code naming the send, claim-step.js or the Orca settings" "$hits"
miss=""
for tok in 'orchestration send' 'claim-step.js' ORCA_CLI_COMMAND LOOMWRIGHT_ORCA_CHECKOUT LOOMWRIGHT_ORCA_DEV_BOT loomwright-claim-guard; do
  grep -qF -- "$tok" "$SUT" || miss="$miss $tok"
done
check $([ -z "$miss" ]; echo $?) "control: pr-claim.sh itself names every token the grep looks for" "$miss"

echo "== B12: seams — the setting names core tests read, each one the park actually uses =="
reset_state; pc -- seams
SEAMS_OUT="$OUT"
check $([ "$RC" = 0 ] && [ "$(printf '%s\n' "$SEAMS_OUT" | grep -c .)" = 6 ] && ! grep -q '^gh ' "$S/shared.log" 2>/dev/null && [ ! -s "$S/gh.log" ]; echo $?) "seams: exit 0, six lines, no GitHub call" "rc=$RC out=$SEAMS_OUT"
seam() { printf '%s\n' "$SEAMS_OUT" | sed -n "s/^$1=//p"; }
bad=""
for k in env_cli env_checkout env_dev_bot env_merge_bot claim_step_rel guard_marker; do
  [ "$(printf '%s\n' "$SEAMS_OUT" | grep -c "^$k=.")" = 1 ] || bad="$bad missing:$k"
done
# each variable name: read by the park through its name constant (${!NAME_CONST}) — and the leg drives it:
# the stub CLI named only through env_cli, the stub checkout only through env_checkout, the dev bot only
# through env_dev_bot and the merge bot only through env_merge_bot, then reads which the park used
for k in env_cli env_checkout env_dev_bot env_merge_bot; do
  v="$(seam "$k")"; [ -n "$v" ] && grep -qF "='$v'" "$SUT" || bad="$bad not_a_constant:$k=$v"
done
grep -qF "\$CHECKOUT/\$CLAIM_STEP_REL" "$SUT" && [ "$(seam claim_step_rel)" = "$(sed -n "s/^CLAIM_STEP_REL='\(.*\)'$/\1/p" "$SUT")" ] || bad="$bad claim_step_rel"
[ "# $(seam guard_marker)" = "$(sed -n "s/^GUARD_TAG='\(.*\)'$/\1/p" "$SUT")" ] || bad="$bad guard_marker"
check $([ -z "$bad" ]; echo $?) "seams: every value is a constant the park code reads" "$bad"
park_state
pc HOME="$T/home" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/none.json" "$(seam env_cli)=$ORCA_STUB" "$(seam env_checkout)=$CK" \
  "$(seam env_dev_bot)=lw-dev" "$(seam env_merge_bot)=merge-x" -- release "$URL" --parked --reason "seam leg"
check $([ "$OUT" = "released parked=added handover=done handoff=sent checkout=env" ] && has_block orca \
  && [ "$(field_of claim-step 1 argv | sed -n '1p;/^--to$/{n;p;}' | tr '\n' ' ')" = "receiver merge-x " ] \
  && [ "$(field_of claim-step 2 argv | sed -n '1p;/^--to$/{n;p;}' | tr '\n' ' ')" = "handover merge-x " ] && grep -qx 'dev-bot: lw-dev' "$S/orca.body" \
  && [ -f "$CK/$(seam claim_step_rel)" ]; echo $?) "seams: the park run with ONLY the seams names set uses each one (cli, checkout, dev bot, merge bot, claim-step path)" "$OUT"
park_state
pc HOME="$T/home" LOOMWRIGHT_CLAUDE_SETTINGS="$SET/guard.json" "$(seam env_cli)=$ORCA_STUB" -- release "$URL" --parked
check $(case "$OUT" in *" checkout=claim_guard") true ;; *) false ;; esac; echo $?) "seams: guard_marker — a settings hook command ending in it resolves the checkout" "$OUT"

echo "== B13: probe-url — the scope probe URL of a checkout's origin (the one origin rule) =="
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
