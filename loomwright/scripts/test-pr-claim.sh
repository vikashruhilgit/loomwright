#!/usr/bin/env bash
# test-pr-claim.sh — pr-claim.sh against a stub gh that keeps a comment store and a call log, so
# every leg is offline. Pins the CLAIM.md v1 rules (marker format, who counts, liveness, the
# earliest-created holder, take / renew / release / assert), the scope gate (no GitHub call out of
# scope or without gh), the holder rule, session-check, the lease range, parity with the reference
# strings in fixtures/pr-claim-contract-v1.json, and a prompt-lint against a holder command prefix.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="$HERE/pr-claim.sh"
FIX="$HERE/fixtures/pr-claim-contract-v1.json"
PLUGIN="$(cd "$HERE/.." && pwd)"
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
cat > "$BIN/gh" <<'EOF'
#!/usr/bin/env bash
S="${STUB_DIR:?}"; C="$S/comments.json"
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
  */labels) printf '%s %s %s\n' "$method" "$path" "${field#*=}" >> "$S/gh.log" ;;
  *) printf '%s %s\n' "$method" "$path" >> "$S/gh.log" ;;
esac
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
       -u STUB_FAIL -u STUB_GARBAGE -u STUB_PAGES -u STUB_CREATE_ASSOC -u STUB_HOSTNAME)

reset_state() { rm -rf "$S"; mkdir -p "$S"; echo '[]' > "$S/comments.json"; : > "$S/labels"; : > "$S/gh.log"; echo 1000 > "$S/nextid"; }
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
for f in "$PLUGIN"/scripts/*.sh; do
  case "${f##*/}" in test-*) continue ;; esac
  h="$(grep -nE '(echo|printf)[^#]*LOOMWRIGHT_CLAIM_HOLDER=' "$f" 2>/dev/null || true)"
  [ -z "$h" ] || hits="$hits$f: $h
"
done
check $([ "$scanned" = 3 ] && [ -z "$hits" ]; echo $?) "agents/skills/commands and script-printed text carry no holder prefix" "$hits"
check $(! grep -q 'LOOMWRIGHT_CLAIM_HOLDER=' "$T/transcript"; echo $?) "nothing pr-claim.sh printed in this suite carries a holder prefix" "$(grep -m1 'LOOMWRIGHT_CLAIM_HOLDER=' "$T/transcript")"

echo
echo "test-pr-claim: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
