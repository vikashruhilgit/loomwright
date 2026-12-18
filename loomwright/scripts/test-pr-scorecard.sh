#!/usr/bin/env bash
# test-pr-scorecard.sh — self-tests for pr-scorecard.sh (the PR scorecard: one card of the signals
# Loomwright already records, built read-only and upserted as ONE own PR comment). The contract it
# checks is docs/result-schemas/pr-scorecard.md; the suite reads that doc's field list and its
# `### Header line` order instead of restating them. Deterministic, NO network: `gh` is the stub
# fixtures/pr-scorecard/stub-gh.sh (through LOOMWRIGHT_GH_BIN), which records every call and refuses
# any merge, PR edit, `/pulls` write or delete. Each case builds its own `.supervisor/` tree and git
# repo under one temp dir. Prints "RESULT: N passed, M failed"; exit 1 on any failure.
#
# Fixtures (fixtures/pr-scorecard/):
#   full/session-logs/  three session logs: sess-a (pr_created + an older session_end), sess-b (the
#                       resumed run: the newest session_end, rubric 4/5, heal_iterations 2), sess-z
#                       (another PR, /pull/70, whose URL has /pull/7 as a prefix — never joined)
#   full/automate/      one /automate run file: sess-a and sess-b on the PR's item, the PR's
#                       `parked awaiting_merge <url> — gate-eval PARK: rubric_unsatisfied` line, and
#                       a newer MERGE line for /pull/70 plus a bare `gate-eval: MERGE` (never attributed)
#   full/expected.header the golden header line of the full fixture (AC6)
#   stub-gh.sh          the gh double
# The drain-rounds ledger (rounds 3) is written by drain-rounds.sh itself, and the git repo (base
# `origin/main`, heads feat/widgets = an auth path, feat/docs = a docs path, feat/hostile = a path
# full of Markdown/HTML metacharacters) is built with fixed author/committer data, so the head SHA
# in the golden is stable.
#
# Covers (each case is a function run against the real script; AC22 re-runs targeted cases
# against mutated copies of the script):
#   AC1  six rows; rubric 4/5, Phase 4.5 iterations 2, drain rounds 3; token TOTAL = the sum of
#        read-token-ledger.sh --session over both joined sessions (never the other PR's session)
#   AC2  the risk row's high_risk + reasons equal classify-risk.sh run directly on the same refs
#   AC3  the gate row copies the attributed PARK line verbatim, marked `head unpinned`, never `current`
#   AC4  /verify is always `unavailable (no PR-attributable verify source)`, even beside a legacy
#        verify dir and a run-folder verdict; the builder names neither path
#   AC5  the machine block: one object, schema_version 1, URL, head, timestamp, a status per signal,
#        no `header` field, and its key paths equal the doc's field list (in two fixtures)
#   AC6  line 1 the marker, line 2 the committed golden byte for byte
#   AC7  every header token re-rendered from the block by the doc's rule; builder order = doc order
#   AC8  post creates one comment, then edits that same comment after a signal changed
#   AC9  missing signals read their statuses (not_evaluated, no rubric, not_run, unavailable
#        (no session_end)); every slot present; no MERGE, pass, 0 or blank
#   AC10 another PR's gate lines and a bare `gate-eval: MERGE` are never attributed
#   AC11 no merge executor, next-step script or `pr merge` in the builder; `gate-eval` only inside the
#        matcher literal; the stub refuses merge / PR edit / pulls / delete calls
#   AC12 an absent head reads `unclassifiable` with the classifier's reason; false reads `not high`
#   AC13 LEDGER_UNREADABLE=1 ⇒ `unavailable`; EVENTS=0 and proxy-only ⇒ `not recorded`; never 0
#   AC14 a non-Loomwright URL ⇒ not_loomwright_pr; LOOMWRIGHT_HOST_MODE=1 ⇒ host_mode_unsupported
#   AC15 another author's marker comment is never edited; two own cards ⇒ edit the oldest, name the
#        other, create none, delete none
#   AC16 hostile path and gate text: one marker line, one header line, parseable block, no link,
#        image, comment close, tag or code span formed
#   AC17 no aggregate in any header (%, /100, grade, score: N, image, URL, certified, passed all)
#   AC19 gh missing / unauthenticated / list, create or edit failing ⇒ one stderr line, exit 0
#   AC20 jq missing (LOOMWRIGHT_JQ_BIN and PATH) ⇒ one stderr line, no card, no gh call, exit 0
#   AC21 pr_scorecard_post false ⇒ no write, "posting is off"; malformed config ⇒ no write, named
#   Edge statuses (no AC of their own): malformed rubric_score, an unrecognised gate outcome and a
#        non-integer heal_iterations read their `unavailable (…)` status; a non-PR URL is bad_pr_url
#   Gate writer shapes: every shape in the builder's gate-line matcher, and the three full lines,
#        are still written by automate-next-step.sh (a reworded park line fails here, not silently)
#   Unread branches: a --root that is not a directory, a dangling run-root link, an unreadable or
#        directory config, a comment list gh returns but that does not parse, a tied run with no
#        joined session, a corrupt drain ledger and unreadable classifier output each read their
#        named refusal or status
#   AC22 mutation copies — each must make at least one targeted case fail
# AC18 (the card dropped by the classifier's marker filter) lives in test-classify-bot-review.sh.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/pr-scorecard.sh"
FIX="$HERE/fixtures/pr-scorecard"
DOC="$HERE/../docs/result-schemas/pr-scorecard.md"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
why() { echo "    - $*"; return 1; }

if ! command -v jq >/dev/null 2>&1 || ! command -v git >/dev/null 2>&1; then
  echo "test-pr-scorecard: jq or git not available — cannot exercise the builder; skipping (treated as pass)."
  echo; echo "RESULT: 0 passed, 0 failed"; exit 0
fi
# The session running this suite may be a Loomwright host session; only the host-mode case sets it.
unset LOOMWRIGHT_HOST_MODE LOOMWRIGHT_GH_BIN LOOMWRIGHT_JQ_BIN

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/r" "$TMP/s" "$TMP/mut"
: > "$TMP/forbidden-all.log"; : > "$TMP/unknown-all.log"

URL='https://github.com/acme/widgets/pull/7'
URL70='https://github.com/acme/widgets/pull/70'
MARKER='<!-- loomwright:pr-scorecard -->'
LABEL='Loomwright PR scorecard — internal, advisory, not a merge decision'
VERIFY='unavailable (no PR-attributable verify source)'
# The characters that break each target format: `"` and `\` (JSON built as text), `|` (a table
# cell), `&` (an entity) next to the Markdown/HTML link, image, comment and code-span openers.
HOSTILE_PATH='src/auth/a`b-->c](d)![e](f) q"t b\s|p&amp;.txt'
# Autolink triggers in changed paths: a bare www. domain, an issue reference and a mention.
HOSTILE_WWW='www.evil.example/auth-login.txt'
HOSTILE_REF='src/auth/@octocat #1 x.txt'
EXPECTED_HEAD7='627ccd7'
GHBIN="$TMP/bin/gh"
mkdir -p "$TMP/bin"; cp "$FIX/stub-gh.sh" "$GHBIN"; chmod +x "$GHBIN"

# ---- the git repo every root copies (fixed identity and dates ⇒ fixed SHAs) -------------------
# A caller's git routing (a hook's GIT_DIR, a hash override) must not reach the fixture repos.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_DEFAULT_HASH GIT_CEILING_DIRECTORIES
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
  GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid GIT_AUTHOR_DATE='1764547200 +0000' \
  GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid GIT_COMMITTER_DATE='1764547200 +0000'
TPL="$TMP/tpl"; mkdir -p "$TPL"
(
  cd "$TPL" || exit 1
  git init -q && git symbolic-ref HEAD refs/heads/main \
  && printf 'base\n' > README.txt && git add README.txt && git commit -q -m base \
  && git update-ref refs/remotes/origin/main HEAD \
  && git checkout -q -b feat/widgets && mkdir -p src/auth && printf 'session\n' > src/auth/session.txt \
  && git add src && git commit -q -m high \
  && git checkout -q -b feat/docs main && mkdir -p docs && printf 'notes\n' > docs/notes.txt \
  && git add docs && git commit -q -m low \
  && git checkout -q -b feat/hostile main && mkdir -p src/auth www.evil.example && printf 'x\n' > "$HOSTILE_PATH" \
  && printf 'x\n' > "$HOSTILE_WWW" && printf 'x\n' > "$HOSTILE_REF" \
  && git add src www.evil.example && git commit -q -m hostile \
  && git checkout -q main
) >/dev/null 2>&1 || { echo "test-pr-scorecard: could not build the fixture git repo"; echo "RESULT: 0 passed, 1 failed"; exit 1; }
HIGH="$(git -C "$TPL" rev-parse feat/widgets)"
LOW="$(git -C "$TPL" rev-parse feat/docs)"
HOSTILE="$(git -C "$TPL" rev-parse feat/hostile)"
ABSENT='0123456789abcdef0123456789abcdef01234567'

# The full fixture: repo + the committed .supervisor tree + a drain ledger written by its owner.
TPLF="$TMP/tpl-full"; cp -R "$TPL" "$TPLF"
mkdir -p "$TPLF/.supervisor/logs" "$TPLF/.supervisor/automate"
cp "$FIX/full/session-logs/"*.jsonl "$TPLF/.supervisor/logs/"
cp "$FIX/full/automate/"*.md "$TPLF/.supervisor/automate/"
( cd "$TPLF" && bash "$HERE/drain-rounds.sh" init "$URL" 5 && for _ in 1 2 3; do bash "$HERE/drain-rounds.sh" bump "$URL"; done ) >/dev/null 2>&1

# ---- helpers -------------------------------------------------------------------------------
NROOT=0
# newroot <tag> [template] — a fresh root (ROOT) and stub state dir (STUB): head = feat/widgets,
# login lw-bot, no comments.
newroot() {
  NROOT=$((NROOT + 1))
  ROOT="$TMP/r/$NROOT-$1"; STUB="$TMP/s/$NROOT-$1"
  cp -R "${2:-$TPLF}" "$ROOT"; mkdir -p "$STUB"
  set_head "$HIGH"
  echo lw-bot > "$STUB/login"; echo '[]' > "$STUB/comments.json"
}
set_head() { printf '{"headRefOid":"%s","headRefName":"%s","baseRefName":"main"}\n' "$1" "${2:-feat/widgets}" > "$STUB/prview.json"; }
# reset_sup — an empty .supervisor/ (logs/, automate/) for a root built from scratch.
reset_sup() { rm -rf "$ROOT/.supervisor"; mkdir -p "$ROOT/.supervisor/logs" "$ROOT/.supervisor/automate"; }
wlog() { local sid="$1"; shift; printf '%s\n' "$@" >> "$ROOT/.supervisor/logs/$sid.jsonl"; }
se_line() { printf '{"event":"session_end","ts":"%s","pr_url":"%s","rubric_score":%s,"heal_iterations":%s}' "$1" "$URL" "$2" "$3"; }
tok_line() { printf '{"event":"token_ledger","session_id":"%s","input_tokens":%s,"output_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s}' "$@"; }
# runfile_tied <progress lines…> — a run file whose ## Current ties reqs/07-widgets.md to the PR.
runfile_tied() {
  {
    printf '%s\n' "# Automate Run: automate-v — backlog reqs/" "## Status: running" "## Queue" "- [ ] reqs/07-widgets.md" \
      "## Current" "- item: reqs/07-widgets.md | status: running | pr: $URL | branch: feat/widgets" "## Progress" \
      "- 2026-12-01T08:59:00Z picked reqs/07-widgets.md"
    [ $# -eq 0 ] || printf '%s\n' "$@"
  } > "$ROOT/.supervisor/automate/automate-v.md"
}

# run_sc <script> <build|post> [url] — run against ROOT/STUB. Sets RC, OUT, ERR, BLK (the machine
# block line), HDR (line 2). Any refused or unmodelled stub call is collected for run_case.
run_sc() {
  local sc="$1" cmd="$2" url="${3:-$URL}"
  env PRSC_STUB_DIR="$STUB" LOOMWRIGHT_GH_BIN="${GH_OVERRIDE:-$GHBIN}" \
    bash "$sc" "$cmd" "$url" --root "$ROOT" > "$TMP/out" 2> "$TMP/err" < /dev/null
  RC=$?
  OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
  BLK="$(awk 'p { print; exit } $0 == "```json" { p = 1 }' "$TMP/out")"
  HDR="$(sed -n 2p "$TMP/out")"
  if [ -s "$STUB/forbidden.log" ]; then cat "$STUB/forbidden.log" >> "$TMP/forbidden-all.log"; : > "$STUB/forbidden.log"; fi
  if [ -s "$STUB/unknown.log" ]; then cat "$STUB/unknown.log" >> "$TMP/unknown-all.log"; : > "$STUB/unknown.log"; fi
  return 0
}
bj() { printf '%s' "$BLK" | jq -r "$1" 2>/dev/null; }
# slot <n> — header field n split on " · " (0 label, 1 head, 2 gate, 3 risk, 4 rubric, 5 /verify, 6 rounds).
slot() { printf '%s' "$HDR" | jq -Rr --argjson n "$1" 'split(" · ")[$n] // ""'; }
nslots() { printf '%s' "$HDR" | jq -Rr 'split(" · ") | length'; }
row() { grep -F -- "| $1 |" "$TMP/out" | head -n 1; }
ncalls() { local n; n="$(grep -cE -- "$1" "$STUB/calls.log" 2>/dev/null)"; echo "${n:-0}"; }
nwrites() { ncalls '-X (POST|PATCH|PUT|DELETE)|--method'; }
nerr() { grep -c '' "$TMP/err" 2>/dev/null || true; }
comments() { jq -r "$1" "$STUB/comments.json" 2>/dev/null; }
# A slot or cell value that reads as zero: a bare 0 token.
has_zero() { grep -Eq '(^|[^0-9A-Za-z./])0($|[^0-9A-Za-z./])' <<<"$1"; }

DOC_ORDER="$(sed -n '/pr-scorecard-header-order:begin/,/pr-scorecard-header-order:end/p' "$DOC" \
  | sed -n 's/^[0-9][0-9]*\. `\([a-z_0-9]*\)`.*/\1/p' | tr '\n' ' ' | sed 's/ *$//')"
DOC_FIELDS="$(sed -n '/pr-scorecard-fields:begin/,/pr-scorecard-fields:end/p' "$DOC" \
  | sed -n 's/^| `\([^`]*\)` |.*/\1/p' | env LC_ALL=C sort -u)"
block_fields() { printf '%s' "$BLK" | jq -r '[paths | select(all(.[]; type == "string")) | join(".")] | unique[]' 2>/dev/null | env LC_ALL=C sort -u; }

# render_header — the header re-rendered from the machine block by the doc's `### Header line` rule
# and the DOC's slot order (never the builder's).
render_header() {
  printf '%s' "$BLK" | jq -r --arg label "$LABEL" --arg order "$DOC_ORDER" '
    def part($p): if $p.status == "available" then ($p.value | tostring) else $p.status end;
    . as $B
    | [$label, "head " + $B.head_sha[0:7]]
      + [$order | split(" ")[] | . as $k | $B.signals[$k] as $s
         | if $k == "merge_gate" then "gate " + (if $s.status == "available"
             then (if $s.outcome == "MERGE" then "MERGE" else "PARK: " + $s.reason_code end) + " (" + $s.head_mark + ")"
             else $s.status end)
           elif $k == "risk_class" then "risk " + (if $s.status == "available"
             then (if $s.high_risk == true then "high" else "not high" end) else $s.status end)
           elif $k == "rubric" then "rubric " + (if $s.status == "available" then $s.score else $s.status end)
           elif $k == "verify" then "/verify " + $s.status
           elif $k == "review_rounds" then "rounds phase 4.5 " + part($s.phase45_iterations) + ", drain " + part($s.drain_rounds)
           else error("doc slot \($k) has no rule here") end]
    | join(" · ")' 2>/dev/null
}

# run_case <fn> <script> — 0 when the case passes AND no stub call was refused or unmodelled.
run_case() {
  local f0 u0 rc
  f0="$(wc -c < "$TMP/forbidden-all.log")"; u0="$(wc -c < "$TMP/unknown-all.log")"
  "$1" "$2"; rc=$?
  if [ "$(wc -c < "$TMP/forbidden-all.log")" -ne "$f0" ]; then why "stub refused a call: $(tail -n 1 "$TMP/forbidden-all.log")"; rc=1; fi
  if [ "$(wc -c < "$TMP/unknown-all.log")" -ne "$u0" ]; then why "unmodelled gh call: $(tail -n 1 "$TMP/unknown-all.log")"; rc=1; fi
  return "$rc"
}
check() { local d="$1"; shift; if run_case "$1" "$SCRIPT"; then ok "$d"; else no "$d"; fi; }

# =============================================================================================
# Cases. Each takes the script path, builds its own root(s), and returns 0 on pass.
# =============================================================================================

case_ac1_full() {
  local sc="$1" a b sum labels
  newroot full; run_sc "$sc" build
  [ "$RC" -eq 0 ] || why "rc=$RC err=$ERR" || return 1
  labels="$(grep -E '^\| (Merge gate|Risk class|Rubric|/verify|Review rounds|Tokens) \|' "$TMP/out" | cut -d'|' -f2 | sed 's/^ //; s/ $//' | tr '\n' ',')"
  [ "$labels" = "Merge gate,Risk class,Rubric,/verify,Review rounds,Tokens," ] || why "rows: $labels" || return 1
  [ "$(bj '.signals.rubric.score')" = "4/5" ] || why "rubric $(bj '.signals.rubric')" || return 1
  [ "$(bj '.signals.review_rounds.phase45_iterations.value')" = 2 ] || why "phase 4.5 $(bj '.signals.review_rounds')" || return 1
  [ "$(bj '.signals.review_rounds.drain_rounds.value')" = 3 ] || why "drain $(bj '.signals.review_rounds')" || return 1
  [ "$(bj '.joined_sessions | sort | join(",")')" = "sess-a,sess-b" ] || why "joined $(bj '.joined_sessions')" || return 1
  a="$(bash "$HERE/read-token-ledger.sh" --session sess-a --root "$ROOT" | sed -n 's/.*TOTAL=\([0-9]*\).*/\1/p')"
  b="$(bash "$HERE/read-token-ledger.sh" --session sess-b --root "$ROOT" | sed -n 's/.*TOTAL=\([0-9]*\).*/\1/p')"
  [ "${a:-0}" -gt 0 ] && [ "${b:-0}" -gt 0 ] || why "fixture precondition: both sessions carry tokens (a=$a b=$b)" || return 1
  sum=$((a + b))
  [ "$(bj '.signals.tokens.status')" = available ] && [ "$(bj '.signals.tokens.total')" = "$sum" ] \
    || why "tokens $(bj '.signals.tokens.total') != $a + $b" || return 1
  grep -qF "TOTAL $sum " < <(row Tokens) || why "token row: $(row Tokens)" || return 1
  grep -qF "| 4/5 (session" < <(row Rubric) || why "rubric row: $(row Rubric)" || return 1
  grep -qF "Phase 4.5 iterations: 2 · drain rounds: 3" < <(row 'Review rounds') || why "rounds row: $(row 'Review rounds')" || return 1
}

case_ac2_risk() {
  local sc="$1" head direct
  for head in "$HIGH" "$LOW"; do
    newroot risk; set_head "$head"; run_sc "$sc" build
    direct="$(bash "$HERE/classify-risk.sh" origin/main "$head" --root "$ROOT" 2>/dev/null | jq -c '{high_risk, reasons}')"
    [ "$(bj '.signals.risk_class | {high_risk, reasons} | tojson')" = "$direct" ] \
      || why "head $head: card $(bj '.signals.risk_class | tojson') vs classifier $direct" || return 1
    [ "$(bj '.signals.risk_class.source')" = classify-risk.sh ] || why "source label" || return 1
  done
  printf '%s' "$direct" | jq -e '.high_risk == false' >/dev/null || why "precondition: the docs head is not high risk ($direct)" || return 1
}

case_ac3_gate() {
  local sc="$1" want want_row
  newroot gate; run_sc "$sc" build
  want="2026-12-01T10:05:00Z parked awaiting_merge $URL — gate-eval PARK: rubric_unsatisfied"
  # The row shows the same line with its URL made a non-link (a zero-width space after the scheme).
  want_row="2026-12-01T10:05:00Z parked awaiting_merge https:&#8203;//${URL#https://} — gate-eval PARK: rubric_unsatisfied"
  [ "$(bj '.signals.merge_gate.line')" = "$want" ] || why "line: $(bj '.signals.merge_gate.line')" || return 1
  [ "$(bj '.signals.merge_gate | [.status, .outcome, .reason_code, .head_mark] | join("|")')" = "available|PARK|rubric_unsatisfied|head unpinned" ] \
    || why "gate: $(bj '.signals.merge_gate | tojson')" || return 1
  grep -qF "$want_row · head unpinned" < <(row 'Merge gate') || why "row: $(row 'Merge gate')" || return 1
  [ "$(slot 2)" = "gate PARK: rubric_unsatisfied (head unpinned)" ] || why "slot: $(slot 2)" || return 1
  grep -qi current < <(row 'Merge gate'; slot 2; bj '.signals.merge_gate | tojson') && { why "gate marked current"; return 1; }
  return 0
}

case_ac4_verify() {
  local sc="$1" r
  newroot verify
  mkdir -p "$ROOT/.supervisor/verify/run-1" "$ROOT/.selvedge/runs/r1"
  printf '%s\n' "{\"event\":\"run_start\",\"branch\":\"feat/widgets\",\"head\":\"$HIGH\"}" '{"event":"run_end","verdict":"pass"}' \
    > "$ROOT/.supervisor/verify/run-1/evidence.jsonl"
  printf '%s\n' '| pass | fail | skip |' '|---|---|---|' '| 5 passed | 0 failed | 0 skipped |' > "$ROOT/.supervisor/verify/run-1/summary.md"
  printf '%s\n' '{"verdict":"PASS","passed":5,"failed":0}' > "$ROOT/.selvedge/runs/r1/verdict.json"
  run_sc "$sc" build
  [ "$(bj '.signals.verify | tojson')" = "{\"status\":\"$VERIFY\"}" ] || why "block: $(bj '.signals.verify | tojson')" || return 1
  [ "$(slot 5)" = "/verify $VERIFY" ] || why "slot: $(slot 5)" || return 1
  r="$(row /verify)"
  grep -qiE 'passed|current|not_run' <<<"$r" && { why "row: $r"; return 1; }
  grep -qiw 'pass' <<<"$r" && { why "row reads pass: $r"; return 1; }
  has_zero "$r" && { why "row reads 0: $r"; return 1; }
  grep -qF '.supervisor/verify' "$sc" && { why "builder names .supervisor/verify"; return 1; }
  grep -qF '.selvedge' "$sc" && { why "builder names .selvedge"; return 1; }
  return 0
}

# ac5_one — the block contract for the current run.
ac5_one() {
  printf '%s' "$BLK" | jq -e --arg u "$URL" --arg h "$1" '
    type == "object" and .schema_version == 1 and .pr_url == $u and .head_sha == $h
    and (.built_at | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))
    and ([.signals | keys[]] | sort) == (["merge_gate","risk_class","rubric","verify","review_rounds","tokens"] | sort)
    and all(.signals[]; type == "object" and (.status | type) == "string")' >/dev/null 2>&1 \
    || why "block shape: $(printf '%s' "$BLK" | head -c 300)" || return 1
  printf '%s' "$BLK" | jq -e 'has("header") | not' >/dev/null 2>&1 || why "block carries a header field" || return 1
  [ -n "$DOC_FIELDS" ] || why "the doc's field list did not parse" || return 1
  [ "$(block_fields)" = "$DOC_FIELDS" ] \
    || why "field list differs from the doc: $(diff <(block_fields) <(printf '%s\n' "$DOC_FIELDS") | tr '\n' ' ' | head -c 300)" || return 1
}
case_ac5_block() {
  local sc="$1"
  newroot block; run_sc "$sc" build; ac5_one "$HIGH" || return 1
  newroot block-sparse; reset_sup; wlog sess-s "$(se_line 2026-12-01T09:00:00Z null 1)"
  run_sc "$sc" build; ac5_one "$HIGH" || return 1
}

case_ac6_golden() {
  local sc="$1"
  [ "${HIGH:0:7}" = "$EXPECTED_HEAD7" ] || why "the fixture repo's head is ${HIGH:0:7}, the golden expects $EXPECTED_HEAD7 (git produced a different commit)" || return 1
  grep -qE "^$LABEL · head $EXPECTED_HEAD7 · gate PARK: rubric_unsatisfied \(head unpinned\) · risk high · rubric 4/5 · /verify unavailable \(no PR-attributable verify source\) · rounds phase 4\.5 2, drain 3$" \
    "$FIX/full/expected.header" || why "the golden itself lost a required token or its order" || return 1
  newroot golden; run_sc "$sc" build
  [ "$(sed -n 1p "$TMP/out")" = "$MARKER" ] || why "line 1: $(sed -n 1p "$TMP/out")" || return 1
  sed -n 2p "$TMP/out" | cmp -s - "$FIX/full/expected.header" || why "line 2: $HDR" || return 1
}

case_ac7_render() {
  local sc="$1" builder_order t
  builder_order="$(sed -n 's/^HEADER_SLOT_ORDER="\(.*\)"$/\1/p' "$sc")"
  [ -n "$DOC_ORDER" ] && [ "$builder_order" = "$DOC_ORDER" ] || why "builder order '$builder_order' != doc order '$DOC_ORDER'" || return 1
  for t in full sparse prcreated absent low; do
    newroot "render-$t"
    case "$t" in
      sparse) reset_sup; wlog sess-s "$(se_line 2026-12-01T09:00:00Z null 1)" ;;
      prcreated) reset_sup; wlog sess-p "{\"event\":\"pr_created\",\"ts\":\"2026-12-01T09:00:00Z\",\"url\":\"$URL\",\"session_id\":\"sess-p\"}" ;;
      absent) set_head "$ABSENT" ;;
      low) set_head "$LOW" ;;
    esac
    run_sc "$sc" build
    [ "$RC" -eq 0 ] && [ -n "$HDR" ] || why "$t: no card (err=$ERR)" || return 1
    [ "$HDR" = "$(render_header)" ] || why "$t: header '$HDR' != rendered '$(render_header)'" || return 1
  done
}

case_ac8_upsert() {
  local sc="$1" id hdr1
  newroot upsert; run_sc "$sc" post
  [ "$RC" -eq 0 ] || why "rc=$RC" || return 1
  [ "$(ncalls '-X POST')" -eq 1 ] && [ "$(ncalls '-X PATCH')" -eq 0 ] || why "first post calls: $(cat "$STUB/calls.log")" || return 1
  [ "$(comments 'length')" = 1 ] || why "comments after first post: $(comments 'length')" || return 1
  [ "$(comments '.[0].body' | sed -n 1p)" = "$MARKER" ] || why "first line of the comment" || return 1
  run_sc "$sc" build; hdr1="$HDR"
  [ "$(comments '.[0].body' | sed -n 2p)" = "$hdr1" ] || why "second line of the comment is not the header" || return 1
  id="$(comments '.[0].id')"
  ( cd "$ROOT" && bash "$HERE/drain-rounds.sh" bump "$URL" ) >/dev/null 2>&1
  run_sc "$sc" post
  [ "$(ncalls '-X POST')" -eq 1 ] && [ "$(ncalls "-X PATCH repos/acme/widgets/issues/comments/$id")" -eq 1 ] \
    || why "second post calls: $(cat "$STUB/calls.log" | tr '\n' ';')" || return 1
  [ "$(comments 'length')" = 1 ] && [ "$(comments '.[0].id')" = "$id" ] || why "comments after second post: $(comments 'map(.id)')" || return 1
  grep -qF 'drain 4' < <(comments '.[0].body' | sed -n 2p) || why "edited header: $(comments '.[0].body' | sed -n 2p)" || return 1
  grep -qF 'drain rounds: 4' < <(comments '.[0].body') || why "edited row lacks the new value" || return 1
  [ "$(comments '.[0].body' | sed -n 2p)" != "$hdr1" ] || why "header unchanged after the signal changed" || return 1
}

# ac9_slots_clean — every slot present and none reads MERGE, pass, 0 or blank.
ac9_slots_clean() {
  local i v
  [ "$(nslots)" = 7 ] || why "slots: $(nslots) in '$HDR'" || return 1
  for i in 2 3 4 5 6; do
    v="$(slot "$i")"
    case "$v" in "gate "?*|"risk "?*|"rubric "?*|"/verify "?*|"rounds "?*) ;; *) why "slot $i blank or unlabelled: '$v'"; return 1 ;; esac
    grep -qiE 'MERGE|(^|[^a-z])pass' <<<"$v" && { why "slot $i: $v"; return 1; }
    has_zero "$v" && { why "slot $i reads 0: $v"; return 1; }
  done
  return 0
}
case_ac9_missing() {
  local sc="$1"
  newroot missing; reset_sup; wlog sess-s "$(se_line 2026-12-01T09:00:00Z null 1)" "$(tok_line sess-s 1 1 1 1)"
  run_sc "$sc" build
  [ "$RC" -eq 0 ] || why "rc=$RC err=$ERR" || return 1
  [ "$(slot 2)" = "gate not_evaluated" ] || why "gate slot: $(slot 2)" || return 1
  [ "$(slot 4)" = "rubric no rubric" ] || why "rubric slot: $(slot 4)" || return 1
  [ "$(slot 5)" = "/verify $VERIFY" ] || why "verify slot: $(slot 5)" || return 1
  [ "$(slot 6)" = "rounds phase 4.5 1, drain not_run" ] || why "rounds slot: $(slot 6)" || return 1
  grep -qF '| not_evaluated |' < <(row 'Merge gate') || why "gate row: $(row 'Merge gate')" || return 1
  grep -qF 'drain rounds: not_run' < <(row 'Review rounds') || why "rounds row: $(row 'Review rounds')" || return 1
  ac9_slots_clean || return 1
  newroot prcreated; reset_sup
  wlog sess-p "{\"event\":\"pr_created\",\"ts\":\"2026-12-01T09:00:00Z\",\"url\":\"$URL\",\"session_id\":\"sess-p\"}"
  run_sc "$sc" build
  [ "$(bj '.signals.rubric.status')" = "unavailable (no session_end)" ] || why "rubric: $(bj '.signals.rubric | tojson')" || return 1
  [ "$(slot 4)" = "rubric unavailable (no session_end)" ] || why "rubric slot: $(slot 4)" || return 1
  [ "$(bj '.signals.review_rounds.phase45_iterations.status')" = "unavailable (no session_end)" ] || why "phase 4.5 status" || return 1
  grep -qF 'phase 4.5 unavailable (no session_end)' < <(slot 6) || why "rounds slot: $(slot 6)" || return 1
  ac9_slots_clean || return 1
}

case_ac10_attribution() {
  local sc="$1"
  newroot attrib; reset_sup; wlog sess-s "$(se_line 2026-12-01T09:00:00Z '"3/5"' 1)"
  runfile_tied \
    "- 2026-12-01T09:10:00Z gate-eval: MERGE" \
    "- 2026-12-01T09:11:00Z parked awaiting_merge $URL70 — gate-eval MERGE" \
    "- 2026-12-01T09:12:00Z merge-parked $URL70 — PARK: ci_red (checks failing)" \
    "- 2026-12-01T09:13:00Z merged $URL70 through the merge gate (gate-eval MERGE)" \
    "- 2026-12-01T09:14:00Z note: gate-eval MERGE expected soon for $URL" \
    "- 2026-12-01T09:15:00Z parked awaiting_merge https://github.com/other/repo/pull/7 — gate-eval MERGE"
  run_sc "$sc" build
  [ "$RC" -eq 0 ] || why "rc=$RC err=$ERR" || return 1
  [ "$(bj '.signals.merge_gate | [.status, (.outcome // "null"), (.line // "null")] | join("|")')" = "not_evaluated|null|null" ] \
    || why "gate: $(bj '.signals.merge_gate | tojson')" || return 1
  [ "$(slot 2)" = "gate not_evaluated" ] || why "slot: $(slot 2)" || return 1
}

case_ac11_no_merge() {
  local sc="$1" s e bad
  grep -nE 'automate-helpers\.sh|automate-next-step\.sh|pr merge' "$sc" && { why "builder names a merge path"; return 1; }
  s="$(grep -n "^GATE_LINE_MATCHER_JQ='" "$sc" | head -n 1 | cut -d: -f1)"
  e="$(awk -v s="${s:-0}" 'NR > s && /^];.$/ { print NR; exit }' "$sc")"
  [ -n "$s" ] && [ -n "$e" ] || why "gate-line matcher literal not found" || return 1
  bad="$(grep -n 'gate-eval' "$sc" | awk -F: -v s="$s" -v e="$e" '$1 <= s || $1 >= e')"
  [ -z "$bad" ] || why "gate-eval outside the matcher literal: $bad" || return 1
  # The stub refuses what the card must never do (its self-test, on a scratch state dir).
  mkdir -p "$TMP/stub-self"; : > "$TMP/stub-self/forbidden.log"
  local c n=0
  for c in "pr merge $URL --squash" "pr edit $URL --body x" "api -X PATCH repos/acme/widgets/pulls/7" "api -X DELETE repos/acme/widgets/issues/comments/1"; do
    # shellcheck disable=SC2086
    PRSC_STUB_DIR="$TMP/stub-self" "$GHBIN" $c >/dev/null 2>&1
    [ $? -eq 97 ] && n=$((n + 1))
  done
  [ "$n" -eq 4 ] && [ "$(grep -c '' "$TMP/stub-self/forbidden.log")" -eq 4 ] || why "stub refused $n of 4" || return 1
  newroot nomerge; run_sc "$sc" post
  [ "$RC" -eq 0 ] && [ "$(comments 'length')" = 1 ] || why "post: rc=$RC err=$ERR" || return 1
}

case_ac12_risk_map() {
  local sc="$1" direct
  newroot unclass; set_head "$ABSENT"; run_sc "$sc" build
  direct="$(bash "$HERE/classify-risk.sh" origin/main "$ABSENT" --root "$ROOT" 2>/dev/null | jq -c '.reasons')"
  [ "$(bj '.signals.risk_class.status')" = unclassifiable ] && [ "$(bj '.signals.risk_class.high_risk')" = null ] \
    || why "risk: $(bj '.signals.risk_class | tojson')" || return 1
  [ "$(bj '.signals.risk_class.reasons | tojson')" = "$direct" ] && grep -q 'unclassifiable: ' <<<"$direct" \
    || why "reasons $(bj '.signals.risk_class.reasons | tojson') vs $direct" || return 1
  grep -qF '| unclassifiable |' < <(row 'Risk class') && grep -qF 'unclassifiable: ' < <(row 'Risk class') || why "row: $(row 'Risk class')" || return 1
  [ "$(slot 3)" = "risk unclassifiable" ] || why "slot: $(slot 3)" || return 1
  newroot notheigh; set_head "$LOW"; run_sc "$sc" build
  [ "$(slot 3)" = "risk not high" ] || why "slot for false: $(slot 3)" || return 1
  grep -qiwE 'low|safe' <<<"$HDR" && { why "header says low/safe: $HDR"; return 1; }
  return 0
}

case_ac13_tokens() {
  local sc="$1" r
  # (a) every joined session's ledger unreadable
  newroot tok-unreadable; reset_sup; runfile_tied "- 2026-12-01T09:00:01Z session_id sess-q (reqs/07-widgets.md)"
  grep -q 'LEDGER_UNREADABLE=1' < <(bash "$HERE/read-token-ledger.sh" --session sess-q --root "$ROOT") || why "precondition: sess-q unreadable" || return 1
  run_sc "$sc" build
  case "$(bj '.signals.tokens.status')" in unavailable*) ;; *) why "unreadable: $(bj '.signals.tokens | tojson')"; return 1 ;; esac
  [ "$(bj '.signals.tokens.total')" = null ] || why "unreadable total: $(bj '.signals.tokens.total')" || return 1
  r="$(row Tokens | cut -d'|' -f3-)"
  grep -q 'TOTAL' <<<"$r" && { why "row shows a total: $r"; return 1; }
  has_zero "$r" && { why "row reads 0: $r"; return 1; }
  # (b) readable, EVENTS=0;  (c) only proxy lines
  for t in events0 proxy; do
    newroot "tok-$t"; reset_sup; wlog sess-e "$(se_line 2026-12-01T09:00:00Z '"3/5"' 1)"
    [ "$t" = proxy ] && wlog sess-e '{"event":"token_ledger","session_id":"sess-e","proxy":true,"transcript_bytes":900}' \
      '{"event":"token_ledger","session_id":"sess-e","proxy":true,"transcript_bytes":40}'
    run_sc "$sc" build
    [ "$(bj '.signals.tokens.status')" = "not recorded" ] && [ "$(bj '.signals.tokens.total')" = null ] \
      || why "$t: $(bj '.signals.tokens | tojson')" || return 1
    r="$(row Tokens | cut -d'|' -f3-)"
    grep -qiE '0 tokens|TOTAL' <<<"$r" && { why "$t row: $r"; return 1; }
    has_zero "$r" && { why "$t row reads 0: $r"; return 1; }
  done
  return 0
}

case_ac14_refusals() {
  local sc="$1" cmd
  for cmd in build post; do
    newroot "notlw-$cmd"; run_sc "$sc" "$cmd" 'https://github.com/acme/widgets/pull/99'
    [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(nerr)" -eq 1 ] && grep -q 'not_loomwright_pr' <<<"$ERR" \
      || why "$cmd not-loomwright: rc=$RC out=$(printf '%s' "$OUT" | head -c 80) err=$ERR" || return 1
    [ ! -s "$STUB/calls.log" ] || why "$cmd not-loomwright called gh: $(cat "$STUB/calls.log")" || return 1
    newroot "host-$cmd"
    LOOMWRIGHT_HOST_MODE=1 run_sc "$sc" "$cmd"
    [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(nerr)" -eq 1 ] && grep -q 'host_mode_unsupported' <<<"$ERR" \
      || why "$cmd host mode: rc=$RC out=$(printf '%s' "$OUT" | head -c 80) err=$ERR" || return 1
    [ ! -s "$STUB/calls.log" ] || why "$cmd host mode called gh" || return 1
  done
}

case_ac15_author() {
  local sc="$1" other body2
  # (a) only another author's marker comment exists ⇒ it is untouched and an own card is created
  newroot author-other
  other="$(printf '%s\nforged by someone else' "$MARKER")"
  jq -n -c --arg b "$other" '[{id: 100, user: {login: "someone-else"}, body: $b, created_at: "2026-11-30T00:00:00Z"}]' > "$STUB/comments.json"
  run_sc "$sc" post
  [ "$(ncalls '-X PATCH')" -eq 0 ] && [ "$(ncalls '-X POST')" -eq 1 ] || why "(a) calls: $(tr '\n' ';' < "$STUB/calls.log")" || return 1
  [ "$(comments '.[] | select(.id == 100) | .body')" = "$other" ] || why "(a) other author's comment changed" || return 1
  [ "$(comments '[.[] | select(.user.login == "lw-bot")] | length')" = 1 ] || why "(a) no own card created" || return 1
  # (b) two own cards (login case differs) + another author's + an own non-card comment
  newroot author-two; echo 'LW-Bot' > "$STUB/login"
  jq -n -c --arg m "$MARKER" '[
     {id: 201, user: {login: "lw-bot"}, body: ($m + "\nnewer own card"), created_at: "2026-12-03T00:00:00Z"},
     {id: 100, user: {login: "someone-else"}, body: ($m + "\nforged"), created_at: "2026-11-30T00:00:00Z"},
     {id: 199, user: {login: "lw-bot"}, body: "an own comment that is not a card", created_at: "2026-11-29T00:00:00Z"},
     {id: 200, user: {login: "lw-bot"}, body: ($m + "\nolder own card"), created_at: "2026-12-02T00:00:00Z"}]' > "$STUB/comments.json"
  run_sc "$sc" post
  [ "$(ncalls '-X POST')" -eq 0 ] && [ "$(ncalls '-X PATCH')" -eq 1 ] \
    && [ "$(ncalls '-X PATCH repos/acme/widgets/issues/comments/200( |$)')" -eq 1 ] \
    || why "(b) calls: $(tr '\n' ';' < "$STUB/calls.log")" || return 1
  [ "$(ncalls 'DELETE')" -eq 0 ] || why "(b) a delete call" || return 1
  grep -q 'duplicate_card' <<<"$ERR" && grep -qw '201' <<<"$ERR" || why "(b) stderr: $ERR" || return 1
  [ "$(comments 'length')" = 4 ] || why "(b) comment count $(comments 'length')" || return 1
  [ "$(comments '.[] | select(.id == 201) | .body' | sed -n 2p)" = "newer own card" ] || why "(b) newer card edited" || return 1
  [ "$(comments '.[] | select(.id == 100) | .body' | sed -n 2p)" = "forged" ] || why "(b) other author's card edited" || return 1
  body2="$(comments '.[] | select(.id == 200) | .body' | sed -n 2p)"
  run_sc "$sc" build
  [ -n "$HDR" ] && [ "$body2" = "$HDR" ] || why "(b) the oldest own card does not hold the card's header: $body2" || return 1
}

case_ac16_hostile() {
  local sc="$1" rest vis direct
  newroot hostile; set_head "$HOSTILE" feat/hostile
  # The gate line: a reason with -->, ](, ![, a backtick, a tag, autolink triggers (a bare www.
  # domain, a scheme URL, an issue reference, a GH-N reference, a mention, an email), emphasis
  # (_em_, __bold__), backslash escapes (GH\-12, \_x\_), a double quote and a backslash (JSON
  # built as text), a table pipe, an entity, * and ~ emphasis and a carriage return, then a raw
  # newline whose continuation is not a Progress line.
  printf '%s\r%s\n%s\n' \
    "- 2026-12-01T12:00:00Z parked awaiting_merge $URL — gate-eval PARK: rubric_unsatisfied (x --> y](z) ![i](j) \`k\` <b>b</b> www.evil.example http://evil.example #12 @octocat a@evil.example GH\\-12 \\_x\\_ _em_ __bold__ GH-12 gh-7 q\"uote back\\slash a|b &lt;i&gt; *st* ~~del~~)" \
    " tail after a carriage return -->" "injected continuation ![x](y) -->" >> "$ROOT/.supervisor/automate/automate-fixture.md"
  run_sc "$sc" build
  [ "$RC" -eq 0 ] || why "rc=$RC err=$ERR" || return 1
  [ "$(sed -n 1p "$TMP/out")" = "$MARKER" ] || why "line 1" || return 1
  [ "$(grep -cF -- '<!--' "$TMP/out")" -eq 1 ] || why "a second comment opener" || return 1
  case "$HDR" in "$LABEL · "*) ;; *) why "line 2 is not the header: $HDR"; return 1 ;; esac
  [ -z "$(sed -n 3p "$TMP/out")" ] || why "the header spilled onto line 3: $(sed -n 3p "$TMP/out")" || return 1
  [ "$(printf '%s' "$HDR" | tr -d '\r')" = "$HDR" ] || why "header holds a carriage return" || return 1
  [ "$(bj '.signals.merge_gate.reason_code')" = rubric_unsatisfied ] || why "reason code: $(bj '.signals.merge_gate.reason_code')" || return 1
  grep -qF -- '--> y](z) ![i](j)' < <(bj '.signals.merge_gate.line') || why "gate line lost its text: $(bj '.signals.merge_gate.line')" || return 1
  # A `"` and a `\` survive the machine block exactly (JSON built by concatenation breaks on them).
  grep -qF -- 'gh-7 q"uote back\slash a|b &lt;i&gt; *st* ~~del~~)' < <(bj '.signals.merge_gate.line') \
    || why "gate line lost its quote/backslash text: $(bj '.signals.merge_gate.line')" || return 1
  # The classifier names a path holding `"` or `\` in git's quoted form, which carries both
  # characters; the block keeps the classifier's reasons byte for byte.
  direct="$(bash "$HERE/classify-risk.sh" origin/main "$HOSTILE" --root "$ROOT" 2>/dev/null | jq -c '.reasons')"
  grep -qF -- 'q\"t b\\s|p&amp;.txt' < <(jq -r '.[]' <<<"$direct") || why "precondition: the classifier names the quote/backslash path: $direct" || return 1
  [ "$(bj '.signals.risk_class.reasons | tojson')" = "$direct" ] || why "reasons $(bj '.signals.risk_class.reasons | tojson') vs $direct" || return 1
  grep -qF -- "$HOSTILE_WWW" < <(bj '.signals.risk_class.reasons[]') && grep -qF -- "$HOSTILE_REF" < <(bj '.signals.risk_class.reasons[]') \
    || why "precondition: the classifier names the www. and #N paths: $(bj '.signals.risk_class.reasons')" || return 1
  rest="$(sed -n '2,$p' "$TMP/out")"
  # Rendered Markdown outside the machine block (a fenced code block forms no autolink): no bare
  # www. domain, scheme URL, issue reference, mention or email is left whole.
  vis="$(printf '%s\n' "$rest" | awk 'p { p = 0; next } $0 == "```json" { p = 1; next } { print }')"
  grep -qF 'www&#8203;.evil.example' <<<"$vis" && grep -qF '#&#8203;1 x.txt' <<<"$vis" \
    || why "the www. path or the #N path was not broken in the risk row: $(row 'Risk class' | head -c 300)" || return 1
  grep -qiE 'www\.|://|(^|[^&])#[0-9]|@' <<<"$vis" \
    && { why "an autolink trigger left whole: $(printf '%s' "$vis" | grep -oiE '.{0,30}(www\.|://|(^|[^&])#[0-9]|@).{0,30}' | head -n 1)"; return 1; }
  # Emphasis and GH-N: the hostile _em_ / __bold__ / GH-12 are entity-escaped or broken, while an
  # underscore between two alphanumerics (rubric_unsatisfied) is left as it is.
  grep -qF '&#95;em&#95; &#95;&#95;bold&#95;&#95; GH-&#8203;12 gh-&#8203;7' <<<"$vis" \
    || why "_em_ / __bold__ / GH-12 not escaped: $(row 'Merge gate' | head -c 600)" || return 1
  # A backslash becomes &#92;, so it cannot escape the next character and undo the GH-N or
  # underscore step (GH\-12 would render as GH-12, \_x\_ as _x_).
  grep -qF 'GH&#92;-12 &#92;&#95;x&#92;&#95; &#95;em' <<<"$vis" \
    || why "GH\\-12 / \\_x\\_ not escaped: $(row 'Merge gate' | head -c 600)" || return 1
  grep -qF "\\" <<<"$vis" && { why "a raw backslash left: $(grep -oE '.{0,30}[\\].{0,30}' <<<"$vis" | head -n 1)"; return 1; }
  grep -qF 'PARK: rubric_unsatisfied' <<<"$vis" || why "an intraword underscore was escaped: $(row 'Merge gate' | head -c 300)" || return 1
  # A table pipe, an entity and * / ~ emphasis become entities; every table row keeps three cells.
  grep -qF 'q"uote back&#92;slash a&#124;b &amp;lt;i&amp;gt; &#42;st&#42; &#126;&#126;del&#126;&#126;)' <<<"$vis" \
    || why "| / & / * / ~ not escaped in the gate row: $(row 'Merge gate' | head -c 900)" || return 1
  grep -qF 'q&#92;"t b&#92;&#92;s&#124;p&amp;amp;.txt' <<<"$vis" || why "| / & / \\ not escaped in the risk row: $(row 'Risk class' | head -c 600)" || return 1
  awk -F'|' '/^\|/ && NF != 5 { bad = 1 } END { exit !bad }' <<<"$vis" \
    && { why "a table row without exactly three cells: $(awk -F'|' '/^\|/ && NF != 5' <<<"$vis" | head -n 1 | head -c 200)"; return 1; }
  grep -qE '[*~]' <<<"$vis" && { why "a raw * or ~ left: $(grep -oE '.{0,30}[*~].{0,30}' <<<"$vis" | head -n 1)"; return 1; }
  grep -qE '(^|[^A-Za-z0-9_])_|_($|[^A-Za-z0-9_])|[Gg][Hh]-[0-9]' <<<"$vis" \
    && { why "an emphasis underscore or GH-N left whole: $(grep -oE '.{0,30}((^|[^A-Za-z0-9_])_|_($|[^A-Za-z0-9_])|[Gg][Hh]-[0-9]).{0,30}' <<<"$vis" | head -n 1)"; return 1; }
  grep -qF -- '-->' <<<"$rest" && { why "a comment close: $(printf '%s' "$rest" | grep -F -- '-->' | head -n 1 | head -c 200)"; return 1; }
  grep -qF -- '](' <<<"$rest" && { why "a link: $(printf '%s' "$rest" | grep -F -- '](' | head -n 1 | head -c 200)"; return 1; }
  grep -qF -- '![' <<<"$rest" && { why "an image"; return 1; }
  grep -qF '`' < <(printf '%s\n' "$rest" | grep -vxE '```(json)?') && { why "a code span"; return 1; }
  grep -qF '<' < <(printf '%s\n' "$rest" | grep -vxE '<details><summary>PR_SCORECARD machine block \(schema_version 1\)</summary>|</details>') \
    && { why "a raw tag: $(printf '%s\n' "$rest" | grep -F '<' | grep -v details | head -n 1 | head -c 200)"; return 1; }
  return 0
}

case_ac17_no_aggregate() {
  local sc="$1" t
  for t in full sparse hostile; do
    newroot "agg-$t"
    case "$t" in
      sparse) reset_sup; wlog sess-s "$(se_line 2026-12-01T09:00:00Z null 1)" ;;
      hostile) set_head "$HOSTILE" feat/hostile ;;
    esac
    run_sc "$sc" build
    [ -n "$HDR" ] || why "$t: no header" || return 1
    grep -qiE '%|/100|grade|score: *[0-9]|!\[|http://|https://|certified|passed all' <<<"$HDR" \
      && { why "$t: aggregate-shaped header: $HDR"; return 1; }
    [ -z "$(sed -n 3p "$TMP/out")" ] || why "$t: header is not one line" || return 1
  done
  return 0
}

case_ac19_gh_failsafe() {
  local sc="$1" mode
  newroot gh-missing
  GH_OVERRIDE="$TMP/no-such-gh" run_sc "$sc" post
  [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(nerr)" -eq 1 ] && grep -q 'gh_unavailable' <<<"$ERR" || why "gh missing: rc=$RC err=$ERR" || return 1
  for mode in create edit user list view; do
    newroot "gh-$mode"; : > "$STUB/fail.$mode"
    [ "$mode" = edit ] && jq -n -c --arg m "$MARKER" '[{id: 300, user: {login: "lw-bot"}, body: ($m + "\nold"), created_at: "2026-12-02T00:00:00Z"}]' > "$STUB/comments.json"
    run_sc "$sc" post
    [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(nerr)" -eq 1 ] || why "$mode failure: rc=$RC out=$(printf '%s' "$OUT" | head -c 80) err=$ERR" || return 1
    case "$mode" in
      view) grep -q 'gh_pr_view_failed' <<<"$ERR" ;;
      user) grep -q 'gh_identity_unreadable' <<<"$ERR" ;;
      list) grep -q 'gh_comments_unreadable' <<<"$ERR" ;;
      create|edit) grep -q 'gh_write_failed' <<<"$ERR" ;;
    esac || why "$mode failure not named: $ERR" || return 1
    case "$mode" in view|user|list) [ "$(nwrites)" -eq 0 ] || why "$mode failure still wrote" || return 1 ;; esac
  done
}

case_ac20_jq_missing() {
  local sc="$1" cmd bb
  bb="$(command -v bash)"
  mkdir -p "$TMP/nojq-bin"; [ -e "$TMP/nojq-bin/dirname" ] || ln -s "$(command -v dirname)" "$TMP/nojq-bin/dirname"
  for cmd in build post; do
    newroot "nojq-$cmd"
    LOOMWRIGHT_JQ_BIN="$TMP/no-such-jq" run_sc "$sc" "$cmd"
    [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(nerr)" -eq 1 ] && [ ! -s "$STUB/calls.log" ] \
      || why "$cmd LOOMWRIGHT_JQ_BIN missing: rc=$RC out=$(printf '%s' "$OUT" | head -c 80) err=$ERR" || return 1
    PATH="$TMP/nojq-bin" PRSC_STUB_DIR="$STUB" LOOMWRIGHT_GH_BIN="$GHBIN" "$bb" "$sc" "$cmd" "$URL" --root "$ROOT" > "$TMP/out" 2> "$TMP/err" < /dev/null
    RC=$?
    [ "$RC" -eq 0 ] && [ ! -s "$TMP/out" ] && [ "$(nerr)" -eq 1 ] && [ ! -s "$STUB/calls.log" ] \
      || why "$cmd no jq on PATH: rc=$RC err=$(cat "$TMP/err")" || return 1
  done
}

case_ac21_offswitch() {
  local sc="$1" cfg
  newroot off; echo '{"pr_scorecard_post": false}' > "$ROOT/.supervisor/config.json"
  run_sc "$sc" post
  [ "$RC" -eq 0 ] && [ "$(nwrites)" -eq 0 ] && grep -q 'posting is off' <<<"$ERR" || why "off: rc=$RC err=$ERR" || return 1
  for cfg in '{"pr_scorecard_post": fal' '{"pr_scorecard_post": "no"}' '["pr_scorecard_post"]'; do
    newroot malformed; printf '%s\n' "$cfg" > "$ROOT/.supervisor/config.json"
    run_sc "$sc" post
    [ "$RC" -eq 0 ] && [ "$(nwrites)" -eq 0 ] && grep -q 'config_malformed' <<<"$ERR" \
      && grep -qF '.supervisor/config.json' <<<"$ERR" || why "malformed '$cfg': rc=$RC err=$ERR" || return 1
  done
  for cfg in '{"pr_scorecard_post": true, "other": 1}' '{}'; do
    newroot on; printf '%s\n' "$cfg" > "$ROOT/.supervisor/config.json"
    run_sc "$sc" post
    [ "$(ncalls '-X POST')" -eq 1 ] || why "on '$cfg' did not post: err=$ERR" || return 1
  done
}

case_edge_statuses() {
  local sc="$1"
  newroot edge; reset_sup; wlog sess-m "$(se_line 2026-12-01T09:00:00Z '"7/5"' '"two"')"
  runfile_tied "- 2026-12-01T09:10:00Z parked awaiting_merge $URL — gate-eval WAIT (not a gate outcome)"
  run_sc "$sc" build
  [ "$RC" -eq 0 ] || why "rc=$RC err=$ERR" || return 1
  [ "$(bj '.signals.rubric.status')" = "unavailable (malformed rubric_score)" ] && [ "$(bj '.signals.rubric.score')" = null ] \
    || why "rubric: $(bj '.signals.rubric | tojson')" || return 1
  [ "$(bj '.signals.merge_gate | [.status, (.outcome // "null"), (.head_mark // "null")] | join("|")')" = "unavailable (unrecognised gate outcome)|null|null" ] \
    || why "gate: $(bj '.signals.merge_gate | tojson')" || return 1
  [ "$(bj '.signals.review_rounds.phase45_iterations.status')" = "unavailable (no heal_iterations)" ] || why "iterations: $(bj '.signals.review_rounds | tojson')" || return 1
  [ "$(slot 2)" = "gate unavailable (unrecognised gate outcome)" ] && [ "$(slot 4)" = "rubric unavailable (malformed rubric_score)" ] \
    || why "slots: $(slot 2) / $(slot 4)" || return 1
  ac9_slots_clean || return 1
  newroot badurl; run_sc "$sc" build 'https://github.com/acme/widgets/issues/7'
  [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(nerr)" -eq 1 ] && grep -q 'bad_pr_url' <<<"$ERR" && [ ! -s "$STUB/calls.log" ] \
    || why "bad url: rc=$RC err=$ERR" || return 1
}

# The gate-line matcher copies line shapes another script writes; each must still be written there.
case_gate_writer_shapes() {
  local sc="$1" w="$HERE/automate-next-step.sh" s e shapes p lit n=0
  [ -f "$w" ] || why "the gate-line writer $w is missing" || return 1
  s="$(grep -n "^GATE_LINE_MATCHER_JQ='" "$sc" | head -n 1 | cut -d: -f1)"
  e="$(awk -v s="${s:-0}" 'NR > s && /^];.$/ { print NR; exit }' "$sc")"
  [ -n "$s" ] && [ -n "$e" ] || why "gate-line matcher literal not found" || return 1
  shapes="$(awk -v s="$s" -v e="$e" 'NR > s && NR < e' "$sc" | sed -n 's/^ *{p: "\(.*\)", tail: [a-z]*},\{0,1\}$/\1/p')"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    n=$((n + 1))
    lit="$(printf '%s' "$p" | sed 's/\\(\$u)/$PR/')"
    grep -qF -- "$lit" "$w" || why "matcher shape '$p' is not written by automate-next-step.sh (looked for '$lit')" || return 1
  done <<EOF_SHAPES
$shapes
EOF_SHAPES
  [ "$n" -eq 3 ] || why "matcher shapes parsed: $n, want 3" || return 1
  for lit in 'parked awaiting_merge $PR — gate-eval $gl' 'merged $PR through the merge gate (gate-eval MERGE)' 'merge-parked $PR — PARK: $reason ($detail)'; do
    grep -qF -- "$lit" "$w" || why "automate-next-step.sh no longer writes '$lit'" || return 1
  done
}

# refused <code> — no card, one stderr line naming <code>, exit 0, nothing written.
refused() {
  [ "$RC" -eq 0 ] && [ -z "$OUT" ] && [ "$(nerr)" -eq 1 ] && grep -qE -- "$1" <<<"$ERR" && [ "$(nwrites)" -eq 0 ] \
    || why "want $1: rc=$RC out=$(printf '%s' "$OUT" | head -c 80) err=$ERR" || return 1
}
case_unread_branches() {
  local sc="$1" d p r
  # --root that is not a directory
  newroot root-file; ROOT="$ROOT/README.txt"; run_sc "$sc" build
  refused root_unreadable || return 1
  [ ! -s "$STUB/calls.log" ] || why "root_unreadable called gh" || return 1
  # a dangling run-root link (no --root: the builder resolves it)
  newroot link-dangling; printf '%s\n' "$TMP/no-such-run-root" > "$ROOT/.git/loomwright-run-root"
  ( cd "$ROOT" && bash "$HERE/run-root.sh" resolve >/dev/null 2>&1 ); [ $? -eq 3 ] || why "precondition: the link does not read as dangling" || return 1
  ( cd "$ROOT" && env PRSC_STUB_DIR="$STUB" LOOMWRIGHT_GH_BIN="$GHBIN" bash "$sc" build "$URL" > "$TMP/out" 2> "$TMP/err" < /dev/null ); RC=$?
  OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
  refused run_root_link_dangling || return 1
  # config.json unreadable (mode 000; skipped when the runner reads it anyway) and a directory
  newroot cfg-000; echo '{}' > "$ROOT/.supervisor/config.json"; chmod 000 "$ROOT/.supervisor/config.json"
  if [ ! -r "$ROOT/.supervisor/config.json" ]; then run_sc "$sc" post; refused config_unreadable || return 1; fi
  chmod 644 "$ROOT/.supervisor/config.json"
  newroot cfg-dir; mkdir -p "$ROOT/.supervisor/config.json"; run_sc "$sc" post
  refused 'config_(unreadable|malformed)' || return 1
  # gh lists the comments (exit 0) but the list does not parse
  for r in 'not json at all' '{"message":"Not Found"}'; do
    newroot list-bad; printf '%s\n' "$r" > "$STUB/comments.raw"; run_sc "$sc" post
    refused gh_comments_unreadable || return 1
  done
  # a tied run with no session_id line: no joined session, no review-round source
  newroot no-session; reset_sup; runfile_tied; run_sc "$sc" build
  [ "$RC" -eq 0 ] && [ -n "$HDR" ] || why "no-session: no card (err=$ERR)" || return 1
  [ "$(bj '.joined_sessions | length')" = 0 ] || why "joined: $(bj '.joined_sessions')" || return 1
  [ "$(bj '.signals.tokens.status')" = "unavailable (no joined session)" ] && [ "$(bj '.signals.tokens.total')" = null ] \
    || why "tokens: $(bj '.signals.tokens | tojson')" || return 1
  [ "$(bj '.signals.review_rounds.status')" = "unavailable (no review-round source)" ] || why "rounds: $(bj '.signals.review_rounds | tojson')" || return 1
  r="$(row Tokens | cut -d'|' -f3-)"
  grep -q 'TOTAL' <<<"$r" && { why "token row shows a total: $r"; return 1; }
  has_zero "$r" && { why "token row reads 0: $r"; return 1; }
  ac9_slots_clean || return 1
  # a corrupt drain-rounds ledger
  newroot drain-bad
  _had_ng=0; shopt -q nullglob && _had_ng=1; shopt -s nullglob
  set -- "$ROOT"/.supervisor/drain-rounds/*.json
  [ "$_had_ng" -eq 1 ] || shopt -u nullglob
  [ $# -gt 0 ] || why "precondition: the full fixture has no drain ledger" || return 1
  for p in "$@"; do printf 'garbage{\n' > "$p"; done
  run_sc "$sc" build
  [ "$(bj '.signals.review_rounds.drain_rounds | [.status, (.value // "null")] | join("|")')" = "unavailable (unreadable drain ledger)|null" ] \
    || why "drain: $(bj '.signals.review_rounds | tojson')" || return 1
  [ "$(slot 6)" = "rounds phase 4.5 2, drain unavailable (unreadable drain ledger)" ] || why "rounds slot: $(slot 6)" || return 1
  # classifier output that does not parse (a copy of the builder beside a classifier double)
  d="$TMP/cls-bad-$NROOT"; mkdir -p "$d"
  for p in "$HERE"/*; do
    case "$(basename "$p")" in pr-scorecard.sh|classify-risk.sh) ;; *) ln -s "$p" "$d/$(basename "$p")" 2>/dev/null ;; esac
  done
  cp "$sc" "$d/pr-scorecard.sh"; printf '#!/usr/bin/env bash\necho "not json"\n' > "$d/classify-risk.sh"
  newroot cls-bad; run_sc "$d/pr-scorecard.sh" build
  [ "$(bj '.signals.risk_class | [.status, (.high_risk | tojson)] | join("|")')" = "unavailable (classifier output unreadable)|null" ] \
    || why "risk: $(bj '.signals.risk_class | tojson') err=$ERR" || return 1
  [ "$(slot 3)" = "risk unavailable (classifier output unreadable)" ] || why "risk slot: $(slot 3)" || return 1
  grep -qiE 'not high|\| high' < <(row 'Risk class') && { why "risk row reads a class: $(row 'Risk class')"; return 1; }
  return 0
}

# A recorded 0 is a value: heal_iterations 0 on the joined session_end and a drain ledger exactly as
# `drain-rounds.sh init` writes it before any bump (rounds 0) both read available 0, never a status.
# (has_zero / ac9_slots_clean assert the opposite for MISSING signals, so they are not applied here.)
case_zero_rounds() {
  local sc="$1"
  newroot zero-rounds; reset_sup; wlog sess-z0 "$(se_line 2026-12-01T09:00:00Z '"4/5"' 0)"
  ( cd "$ROOT" && bash "$HERE/drain-rounds.sh" init "$URL" 5 ) >/dev/null 2>&1
  [ "$(cd "$ROOT" && bash "$HERE/drain-rounds.sh" read "$URL" 2>/dev/null | jq -c '{rounds, max_rounds}')" = '{"rounds":0,"max_rounds":5}' ] \
    || why "precondition: the init-only ledger is not {rounds:0,max_rounds:5}" || return 1
  run_sc "$sc" build
  [ "$RC" -eq 0 ] || why "rc=$RC err=$ERR" || return 1
  [ "$(bj '.signals.review_rounds.phase45_iterations | [.status, (.value | tojson)] | join("|")')" = "available|0" ] \
    || why "phase 4.5: $(bj '.signals.review_rounds | tojson')" || return 1
  [ "$(bj '.signals.review_rounds.drain_rounds | [.status, (.value | tojson)] | join("|")')" = "available|0" ] \
    || why "drain: $(bj '.signals.review_rounds | tojson')" || return 1
  [ "$(slot 6)" = "rounds phase 4.5 0, drain 0" ] || why "rounds slot: $(slot 6)" || return 1
  grep -qF "Phase 4.5 iterations: 0 · drain rounds: 0" < <(row 'Review rounds') || why "rounds row: $(row 'Review rounds')" || return 1
  [ "$HDR" = "$(render_header)" ] || why "header '$HDR' != rendered '$(render_header)'" || return 1
}

echo "== PR scorecard cases (real builder) =="
check "AC1 full fixture: six rows, rubric 4/5, iterations 2, drain 3, tokens summed over both joined sessions" case_ac1_full
check "AC2 the risk row equals classify-risk.sh run directly on the same refs (high and not-high heads)" case_ac2_risk
check "AC3 the attributed PARK line is copied verbatim, marked head unpinned, never current" case_ac3_gate
check "AC4 /verify is always unavailable (no PR-attributable verify source); no verify path in the builder" case_ac4_verify
check "AC5 the machine block's shape, no header field, and key paths equal the doc's field list" case_ac5_block
check "AC6 line 1 is the marker and line 2 equals fixtures/pr-scorecard/full/expected.header" case_ac6_golden
check "AC7 each header token re-renders from the block by the doc rule; builder order equals doc order" case_ac7_render
check "AC8 post creates one card, then edits that same card in place after a signal changed" case_ac8_upsert
check "AC9 missing signals read their statuses; every slot present; no MERGE/pass/0/blank" case_ac9_missing
check "AC10 another PR's gate lines and a bare gate-eval: MERGE are never attributed" case_ac10_attribution
check "AC11 no merge path in the builder; gate-eval only in the matcher literal; stub refuses merge/edit/pulls/delete" case_ac11_no_merge
check "AC12 null high_risk reads unclassifiable with the reason; false reads not high" case_ac12_risk_map
check "AC13 unreadable ledger reads unavailable; EVENTS=0 and proxy-only read not recorded; never 0" case_ac13_tokens
check "AC14 a non-Loomwright URL and host mode are refused with one stderr line, no card, no gh call" case_ac14_refusals
check "AC15 another author's marker comment is never edited; two own cards edit the oldest, name the other" case_ac15_author
check "AC16 hostile path and gate text form no link, image, comment close, tag or code span" case_ac16_hostile
check "AC17 no header carries an aggregate, a URL or an image, and each is one line" case_ac17_no_aggregate
check "AC19 gh missing, unauthenticated, or a failing read/create/edit: one stderr line, exit 0" case_ac19_gh_failsafe
check "AC20 jq missing: one stderr line, no card, no gh call, exit 0" case_ac20_jq_missing
check "AC21 pr_scorecard_post false or a malformed config writes nothing and says why" case_ac21_offswitch
check "Gate writer shapes: every matcher shape and the three full gate lines are still written by automate-next-step.sh" case_gate_writer_shapes
check "Unread branches: non-directory root, dangling run-root link, unreadable/directory config, unparseable comment list, no joined session, corrupt drain ledger, unreadable classifier output" case_unread_branches
check "Edge statuses: a malformed rubric_score, an unrecognised gate outcome and a non-integer heal_iterations read unavailable; a non-PR URL is refused" case_edge_statuses
check "Zero rounds: heal_iterations 0 and an init-only drain ledger (rounds 0) read available 0, not a status" case_zero_rounds

# =============================================================================================
# AC22 — mutation copies. Each copy changes ONE thing in the builder; at least one targeted case
# must fail on it. A mutant whose pattern is not found in the builder is UNPROVEN (a failure).
# =============================================================================================
# The mutant dir links every sibling script, so the copy calls the same readers as the original.
_had_ng=0; shopt -q nullglob && _had_ng=1; shopt -s nullglob
SIBLINGS=("$HERE"/*)
[ "$_had_ng" -eq 1 ] || shopt -u nullglob

# mutant <name> — reads OLD and NEW (literal strings) and writes $TMP/mut/<name>/pr-scorecard.sh,
# replacing the first occurrence. Prints the mutant path; returns 1 when OLD is absent.
mutant() {
  local d="$TMP/mut/$1" p
  mkdir -p "$d"
  for p in "${SIBLINGS[@]}"; do
    [ "$(basename "$p")" = pr-scorecard.sh ] || ln -s "$p" "$d/$(basename "$p")" 2>/dev/null
  done
  jq -R -j -s --arg old "$OLD" --arg new "$NEW" '
    split($old) as $p | if ($p | length) < 2 then error("absent") else $p[0] + $new + ($p[1:] | join($old)) end
  ' "$SCRIPT" > "$d/pr-scorecard.sh" 2>/dev/null || return 1
  # jq -j writes the string as is, so the copy differs from the original only by the mutation.
  cmp -s "$d/pr-scorecard.sh" "$SCRIPT" && return 1
  printf '%s\n' "$d/pr-scorecard.sh"
}
# caught <name> <description> <case fn…> — ok when at least one case fails on the mutant.
caught() {
  local name="$1" desc="$2" m f hit=""
  shift 2
  if ! m="$(mutant "$name")"; then no "AC22 mutant '$name' UNPROVEN — its pattern is not in pr-scorecard.sh"; return; fi
  for f in "$@"; do
    if ! run_case "$f" "$m" > "$TMP/mut/$name.log" 2>&1; then hit="$f"; break; fi
  done
  if [ -n "$hit" ]; then
    ok "AC22 mutant '$name' ($desc) caught by $hit: $(grep -m 1 '^    - ' "$TMP/mut/$name.log" | sed 's/^    - //' | head -c 160)"
  else no "AC22 mutant '$name' ($desc) passed every targeted case: $*"; fi
}

echo "== AC22 mutation copies =="
OLD='{status: "not_run", value: null}'; NEW='{status: "available", value: 0}'
caught drain-zero "a not_run drain ledger rendered as 0" case_ac9_missing
OLD='{status: "not_evaluated", line: null,'; NEW='{status: "pass", line: null,'
caught gate-pass "a missing gate outcome rendered as pass" case_ac9_missing case_ac10_attribution
OLD='elif $k == "verify" then "/verify " + $s.status'; NEW='elif $k == "verify" then empty'
caught slot-dropped "a non-available header slot dropped" case_ac6_golden case_ac9_missing case_ac7_render
OLD='+ [$slots | split(" ")[] | slot(.)] | join(" · ")'; NEW='+ [$slots | split(" ")[] | slot(.)] + ["score: 4/6"] | join(" · ")'
caught aggregate "a score: N/6 aggregate appended to the header" case_ac17_no_aggregate case_ac6_golden
OLD='if [ -n "$TARGET" ]; then'; NEW='if false; then'
caught always-create "post always takes the create branch" case_ac8_upsert case_ac15_author
OLD='HEADER_SLOT_ORDER="merge_gate risk_class rubric verify review_rounds"'; NEW='HEADER_SLOT_ORDER="merge_gate verify rubric risk_class review_rounds"'
caught reorder "the builder's slot order with /verify and risk swapped" case_ac7_render case_ac6_golden
OLD='{p: "parked awaiting_merge \($u) — gate-eval ", tail: true},'; NEW='{p: "parked awaiting_merge ", tail: true},'
caught attribution "the URL slot dropped from the park shape" case_ac10_attribution
OLD='($ok | map(.f.TOTAL) | add // 0) as $tot'; NEW='($ok | map(.f.TOTAL) | first // 0) as $tot'
caught tokens-first "TOTAL from the first joined session only" case_ac1_full
OLD='--argjson risk "$RISK"'; NEW="--argjson risk '{\"high_risk\":false,\"reasons\":[]}'"
caught risk-fixed "the risk row from a fixed object, not the classifier" case_ac2_risk
OLD='head_mark: "head unpinned", run_file: $g.run_file'; NEW='head_mark: "current", run_file: $g.run_file'
caught gate-current "an available gate marked current" case_ac3_gate
OLD='{status: "unavailable (ledger unreadable)", total: null,'; NEW='{status: "available", total: 0,'
caught ledger-zero "LEDGER_UNREADABLE=1 rendered as an available TOTAL 0" case_ac13_tokens
OLD='{status: "not recorded", total: null,'; NEW='{status: "available", total: 0,'
caught events-zero "EVENTS=0 rendered as an available 0" case_ac13_tokens
OLD="VERIFY_STATUS='unavailable (no PR-attributable verify source)'"; NEW="VERIFY_STATUS='not_run'"
caught verify-not-run "the /verify row as not_run" case_ac4_verify
OLD='# ---- post: upsert one own comment'; NEW='"$GH" pr edit "$URL" --body x >/dev/null 2>&1 </dev/null
# ---- post: upsert one own comment'
caught pr-edit "post also edits the PR body" case_ac11_no_merge case_ac8_upsert
OLD='then "high" else "not high" end'; NEW='then "high" else "low" end'
caught risk-low "high_risk false rendered as low" case_ac12_risk_map
OLD='"risk " + (if $s.status == "available" then (if $s.high_risk == true then "high" else "not high" end) else $s.status end)'
NEW='"risk " + (if $s.high_risk == true then "high" else "not high" end)'
caught risk-null "high_risk null rendered as not high" case_ac12_risk_map
OLD="if [ \"\$(printf '%s' \"\$JOIN\" | \"\$JQ\" -r '.loomwright')\" != true ]; then"; NEW='if false; then'
caught lw-check "the Loomwright-opened check skipped" case_ac14_refusals
OLD='if [ "${LOOMWRIGHT_HOST_MODE:-}" = 1 ]; then'; NEW='if false; then'
caught host-mode "the host-mode refusal removed" case_ac14_refusals
OLD='| select((((.user.login)? | strings) // "" | ascii_downcase) == ($login | ascii_downcase))'; NEW='| .'
caught author "the own-author comparison dropped" case_ac15_author
OLD='| sort_by(.created_at, .id) | map(.id)'; NEW='| sort_by(.created_at, .id) | reverse | map(.id)'
caught newest "the newest own card chosen" case_ac15_author
OLD='($B | tojson | gsub("<"; "\\u003c") | gsub(">"; "\\u003e") | gsub("`"; "\\u0060") | gsub("!"; "\\u0021")
      | gsub("\\]\\("; "]\\u0028") | gsub("@"; "\\u0040")),'; NEW='($B | tojson),'
caught json-raw "the machine block line written without its escapes" case_ac16_hostile
# The gate line spliced into the block as text (CR stripped, so only a `"` or `\` can break it).
OLD='if [ -z "$BLOCK" ] || ! printf '"'%s'"' "$BLOCK" | "$JQ" -e '"'.schema_version == 1'"
NEW='GL="$(printf '"'%s'"' "$BLOCK" | "$JQ" -r '"'.signals.merge_gate.line // empty'"' | tr -d '"'\r'"')"
[ -z "$GL" ] || { BLOCK="$(printf '"'%s'"' "$BLOCK" | "$JQ" -c '"'.signals.merge_gate.line = \"@@GL@@\"'"')"; BLOCK="${BLOCK%%@@GL@@*}$GL${BLOCK#*@@GL@@}"; }
'"$OLD"
caught json-concat "the gate line spliced into the machine block by string concatenation" case_ac3_gate case_ac16_hostile
OLD='  def md: tostring |'; NEW='  def md: tostring; def md_unused: tostring |'
caught md-off "recorded values rendered without Markdown/HTML neutralising" case_ac16_hostile
OLD='| gsub("\\|"; "&#124;")'; NEW=''
caught pipe-off "a table pipe left whole in rendered values" case_ac16_hostile
OLD='| gsub("&"; "&amp;")'; NEW=''
caught amp-off "an & left unescaped in rendered values" case_ac16_hostile
OLD='| gsub("\\*"; "&#42;") | gsub("~"; "&#126;")'; NEW=''
caught star-tilde-off "* / ~ emphasis left whole in rendered values" case_ac16_hostile
OLD='note "gh_write_failed — creating the comment failed$(gh_why)"'; NEW='note "gh_write_failed — creating the comment failed$(gh_why)"; exit 1'
caught create-exit1 "exit 1 on a failed create" case_ac19_gh_failsafe
OLD="note \"jq_unavailable — '\$JQ' is missing or not functional; nothing built or posted\""; NEW="$OLD; exit 1"
caught jq-exit1 "exit 1 on a missing jq" case_ac20_jq_missing
OLD='      true|absent) ;;'; NEW='      true|absent|false) ;;'
caught off-ignored "pr_scorecard_post false read as on" case_ac21_offswitch
OLD='|| _pv="bad"'; NEW='|| _pv="absent"'
caught malformed-posts "a malformed config falling through to posting" case_ac21_offswitch
OLD='verify: {status: $verify},'; NEW='verify: {state: $verify},'
caught key-renamed "one signal key renamed (status -> state)" case_ac5_block
OLD='| gsub("(?<w>[Ww]{3})\\."; "\(.w)&#8203;.") | gsub("://"; ":&#8203;//")'; NEW=''
caught autolink-off "www. and scheme URL left whole in rendered values" case_ac16_hostile
OLD='| gsub("#(?<d>[0-9])"; "#&#8203;\(.d)") '; NEW=''
caught issue-ref-off "#N left whole in rendered values" case_ac16_hostile
OLD='| gsub("(?<g>[Gg][Hh])-(?<d>[0-9])"; "\(.g)-&#8203;\(.d)")'; NEW=''
caught gh-ref-off "GH-N left whole in rendered values" case_ac16_hostile
OLD='| gsub("\\\\"; "&#92;")'; NEW=''
caught backslash-off "a backslash left raw in rendered values" case_ac16_hostile
OLD='| gsub("(?<![A-Za-z0-9_])(?<u>_+)"; .u | gsub("_"; "&#95;")) | gsub("(?<u>_+)(?![A-Za-z0-9_])"; .u | gsub("_"; "&#95;"))'; NEW=''
caught underscore-off "an emphasis underscore (_em_, __bold__) left whole" case_ac16_hostile
OLD='| gsub("(?<![A-Za-z0-9_])(?<u>_+)"; .u | gsub("_"; "&#95;")) | gsub("(?<u>_+)(?![A-Za-z0-9_])"; .u | gsub("_"; "&#95;"))'; NEW='| gsub("_"; "&#95;")'
caught underscore-all "an intraword underscore (rubric_unsatisfied) escaped too" case_ac16_hostile case_ac6_golden
OLD='{p: "merge-parked \($u) — ", tail: true},'; NEW='{p: "merge_parked \($u) — ", tail: true},'
caught shape-drift "a matcher shape the writer does not write" case_gate_writer_shapes
OLD='else {status: "unavailable (unreadable drain ledger)", value: null} end'; NEW='else {status: "available", value: 0} end'
caught drain-bad-zero "a corrupt drain ledger rendered as 0" case_unread_branches
OLD='{status: "unavailable (no joined session)", total: null,'; NEW='{status: "available", total: 0,'
caught no-session-zero "no joined session rendered as an available 0" case_unread_branches
OLD='def nonneg_int: type == "number" and . >= 0 and . == floor;'; NEW='def nonneg_int: type == "number" and . > 0 and . == floor;'
caught zero-rejected "a recorded 0 review round read as unavailable" case_zero_rounds

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
