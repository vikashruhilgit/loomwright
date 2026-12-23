#!/usr/bin/env bash
# test-replay-eval.sh — fixture-repo self-tests for replay-eval.sh, the local replay eval of the merge gate.
#
# Every case builds its own caller repo in this test's temp dir (squash landings, a revert, a fix naming the
# PR, fixed commit dates, a fixed --now), a stub `gh` on PATH that serves fixture PR JSON and logs argv, and a
# stub `merge-verdict` reached through LOOMWRIGHT_REPLAY_EVAL_HELPERS that serves one fixture verdict per PR
# and logs the --root it was given. No network: every fetch is file://. Exit 0 = all pass, 1 = any failure.
#
# CASE INDEX (each `chk_*` function returns 0 when its expectations hold; the mutants re-run them)
#   AC13 chk_ac13_matrix     four scored PRs → tp 1 fn 1 fp 1 tn 1, "1/2" / "1/2"; every key the doc lists
#   AC14 chk_ac14_coverage   unscorable / pending / unknown / other_base only in coverage; condition totals
#   AC15 chk_ac15_na         no would_block → precision "n/a"
#   AC16 chk_ac16_history    trend + cache lines, a cached second run, pending resolved by --now, --no-record;
#        chk_ac16_hash       a family-file byte misses the cache, an outcome-label.sh byte does not
#        chk_ac16_policy     the replay clone keeps the project's origin slug, so condition 6's classifier reads
#                            the owner's risk_paths (policy owner) with no transport allowed; an edit to that
#                            user-scope risk_paths misses the cache; a user-level protocol.file/https.allow=always
#                            (GIT_CONFIG_GLOBAL) or a GIT_CONFIG_PARAMETERS / GIT_CONFIG_COUNT override in the
#                            caller's env still cannot ls-remote from the clone (file:// and a loopback https URL)
#   AC17 chk_ac17_clone      separate scratch clones outside the checkout, caller unchanged, temp root empty
#                            (also after a stub exiting non-zero); a head fetched from refs/pull/N/head;
#                            no head anywhere → head_unavailable
#   AC18 chk_ac18_unreadable missing / non-zero / two objects / array / no conclusion → verdict_unreadable
#   AC19 chk_ac19_failsafe   gh failing, jq missing, git missing → one stderr line, unverified, nothing written
#   AC20 chk_ac20_ci         GITHUB_ACTIONS=true and CI=1 → refused_ci, no gh call, no clone; bad values with
#                            GITHUB_ACTIONS=true → still refused_ci, each bad value null
#   AC21 chk_ac21_local      GET-only gh argv, no write outside .supervisor/eval/, unmanaged paths, no public claim
#   AC22 chk_ac22_one_gate   no condition script, sources the labeler, no blame / revert code;
#        mutants             a non-scored PR in a cell, "0" for n/a, no CI refusal, no cache lookup, the clone's
#                            origin removed, the per-protocol guard dropped, GIT_CONFIG_PARAMETERS passed through —
#                            each red

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL="$SCRIPT_DIR/replay-eval.sh"
DOC="$SCRIPT_DIR/../docs/result-schemas/replay-eval-result.md"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
RE="$REAL"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
check() { if "$@"; then ok "$CASE"; else no "$CASE"; fi; }

TMP="$(mktemp -d)"
TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP" 2>/dev/null' EXIT

if ! command -v jq >/dev/null 2>&1; then
  echo "test-replay-eval: jq absent on this host — the eval cannot emit JSON; skipping."
  echo "RESULT: 0 passed, 0 failed (jq absent, vacuous)"
  exit 0
fi

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$TMP"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE LOOMWRIGHT_OUTCOME_LABEL_IGNORE LOOMWRIGHT_GH_BIN 2>/dev/null
D=86400
T0=1700000000
NOW1=$((T0 + 25 * D))   # PRs 1-5, 7 past their window; PR 6 (landed T0+20D) pending
NOW2=$((T0 + 40 * D))   # every window closed

# ---------------------------------------------------------------------------- stubs
STUB="$TMP/stub"        # per-case state: list.json, gh.log, gh.rc, v/<N>.json|.rc, mv.log
HDIR="$TMP/helpers"     # the stub helpers dir (the cache key hashes its *.sh)
BIN="$TMP/bin"          # the stub gh
TROOT="$TMP/tmproot"    # TMPDIR for every eval run
mkdir -p "$HDIR/automate-helpers.d" "$BIN" "$TROOT"
cat >"$BIN/gh" <<'EOF'
#!/usr/bin/env bash
{ printf 'gh'; for a in "$@"; do printf ' %s' "$a"; done; printf '\n'; } >>"$STUB/gh.log"
[ -f "$STUB/gh.rc" ] && exit "$(cat "$STUB/gh.rc")"
case "$1 $2" in "pr list") cat "$STUB/list.json" ;; *) exit 1 ;; esac
EOF
cat >"$HDIR/automate-helpers.sh" <<'EOF'
#!/usr/bin/env bash
# stub merge-verdict: logs <pr> <root> <root HEAD> <root git-common-dir> <merge present> <origin/HEAD>
url="$2"; root=""; shift 2
while [ $# -gt 0 ]; do case "$1" in --root) root="$2"; shift 2 ;; *) shift ;; esac; done
n="${url##*/}"
m="$(cat "$STUB/v/$n.merge" 2>/dev/null)"
mp=no; [ -n "$m" ] && git -C "$root" cat-file -e "$m^{commit}" 2>/dev/null && mp=yes
printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$n" "$root" "$(git -C "$root" rev-parse HEAD 2>/dev/null)" \
  "$(cd "$root" && git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" "$mp" \
  "$(git -C "$root" symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null)" >>"$STUB/mv.log"
# $STUB/policy names a real risk classifier: run it as condition 6 does (--owner-policy on the replay base) and log
# <policy> <the clone's protocol.allow> <the clone's origin url>
if [ -s "$STUB/policy" ]; then
  printf '%s\t%s\t%s\n' "$(bash "$(cat "$STUB/policy")" "$m^1" HEAD --root "$root" --owner-policy 2>/dev/null | jq -r '.policy // "none"')" \
    "$(git -C "$root" config --get protocol.allow)" "$(git -C "$root" remote get-url origin 2>/dev/null)" >>"$STUB/policy.log"
fi
# $STUB/probe names a local repo: try to reach it (file://) and a loopback https URL from the clone, under a user
# config that allows both protocols, and log <file result> <https result> (each `refused` when the clone's guard held)
if [ -s "$STUB/probe" ]; then
  pg="$STUB/probe.gitconfig"; printf '[protocol "file"]\n\tallow = always\n[protocol "https"]\n\tallow = always\n' >"$pg"
  pf=listed; GIT_CONFIG_GLOBAL="$pg" git -C "$root" ls-remote "file://$(cat "$STUB/probe")" >/dev/null 2>&1 || pf=refused
  ph=attempted
  GIT_CONFIG_GLOBAL="$pg" GIT_TERMINAL_PROMPT=0 git -C "$root" ls-remote https://127.0.0.1:9/x.git 2>&1 \
    | grep -F "transport 'https' not allowed" >/dev/null && ph=refused
  printf '%s\t%s\n' "$pf" "$ph" >>"$STUB/probe.log"
fi
[ -f "$STUB/v/$n.json" ] && cat "$STUB/v/$n.json"
[ -f "$STUB/v/$n.rc" ] && exit "$(cat "$STUB/v/$n.rc")"
exit 0
EOF
printf '# family file\n_x() { :; }\n' >"$HDIR/automate-helpers.d/merge-verdict.sh"
cp "$SCRIPT_DIR/outcome-label.sh" "$HDIR/outcome-label.sh"
# the profile reader the cache key's risk_policy_hash calls (beside the helpers, as in the plugin)
cp "$SCRIPT_DIR/automation-profile.sh" "$SCRIPT_DIR/resolve-egress-config.sh" "$HDIR/"
chmod +x "$BIN/gh" "$HDIR/automate-helpers.sh"

# verdict <conclusion> [<reason>] — a replay object with 2 sha_fixed and 3 not_replayable conditions
verdict() {
  local c="$1" r="${2:-}"
  if [ "$r" = pr_state_unreadable ]; then
    jq -cn '{schema_version: 1, mode: "replay", replay_conclusion: "unscorable", replay_reason: "pr_state_unreadable",
             merge_commit_sha: null, would_merge: false, conditions: []}'
    return
  fi
  jq -cn --arg c "$c" --arg r "$r" '{schema_version: 1, mode: "replay", replay_conclusion: $c,
      replay_reason: (if $r == "" then null else $r end), would_merge: false,
      conditions: [{id: "ctx_refusal", status: "not_replayable", replay_class: "live_state"},
                   {id: "cond2_base", status: "pass", replay_class: "sha_fixed"},
                   {id: "cond3_threads", status: "not_replayable", replay_class: "live_state"},
                   {id: "cond6_risk", status: (if $c == "would_block" then "fail" else "pass" end), replay_class: "sha_fixed"},
                   {id: "cond9_base_current", status: "not_replayable", replay_class: "live_state"}]}'
}

# ---------------------------------------------------------------------------- fixture repo
mkrepo() { rm -rf "$1"; mkdir -p "$1"; git -C "$1" init -q; git -C "$1" symbolic-ref HEAD refs/heads/main; }
cm() {
  local d="$1" e="$2" s="$3"
  git -C "$d" add -A
  if [ $# -ge 4 ]; then
    GIT_AUTHOR_DATE="@$e +0000" GIT_COMMITTER_DATE="@$e +0000" git -C "$d" commit -q --allow-empty -m "$s" -m "$4"
  else
    GIT_AUTHOR_DATE="@$e +0000" GIT_COMMITTER_DATE="@$e +0000" git -C "$d" commit -q --allow-empty -m "$s"
  fi
}
sha() { git -C "$1" rev-parse "${2:-HEAD}"; }

# head <repo> <pr> <epoch> — a PR head commit on branch pr/<N> (off main), printed as its sha
head_commit() {
  local R="$1" n="$2" e="$3"
  git -C "$R" checkout -q -b "pr/$n" main
  printf 'pr%s head\n' "$n" >"$R/head$n.txt"
  cm "$R" "$e" "wip $n"
  sha "$R"
  git -C "$R" checkout -q main
}
# land <repo> <pr> <epoch> — the squash landing `feat: pr N (#N)` on main
land() { printf 'pr%s wrote this\n' "$2" >"$1/f$2.txt"; cm "$1" "$3" "feat: pr $2 (#$2)"; }

# build <name> — caller repo $TMP/<name>/p with PRs 1-8 and its fixture list / verdicts in $STUB.
#   1 reverted, 2 follow_up_fix (names #2), 3 stayed, 4 stayed, 5 stayed (stub pr_state_unreadable),
#   6 pending (landed T0+20D), 7 unknown (mergeCommit is a branch commit: landing_not_on_base), 8 other_base
# Sets P, and H<N> / M<N> (head and merge sha per PR).
build() {
  P="$TMP/$1/p"; mkrepo "$P"
  printf '.supervisor/\n' >"$P/.gitignore"; printf 'base\n' >"$P/README.txt"
  cm "$P" "$T0" "init"
  mkdir -p "$P/.supervisor"; printf '{"base_branch":"main"}\n' >"$P/.supervisor/config.json"
  local n
  for n in 1 2 3 4 5 7 8; do
    eval "H$n=\$(head_commit \"\$P\" $n $((T0 + n * 60 - 30)))"
    land "$P" "$n" $((T0 + n * 60)); eval "M$n=\$(sha \"\$P\")"
  done
  M7="$H7"   # PR 7's mergeCommit is not on main's first-parent line
  git -C "$P" rm -q f1.txt; cm "$P" $((T0 + D)) 'Revert "feat: pr 1 (#1)"' "This reverts commit $M1."
  printf 'unrelated\n' >"$P/other.txt"; cm "$P" $((T0 + D + 60)) "fix: follow up for #2"
  H6="$(head_commit "$P" 6 $((T0 + 20 * D - 30)))"
  land "$P" 6 $((T0 + 20 * D)); M6="$(sha "$P")"
  rm -rf "$STUB"; mkdir -p "$STUB/v"; : >"$STUB/gh.log"; : >"$STUB/mv.log"
  for n in 1 2 3 4 5 6 7 8; do eval "printf '%s\n' \"\$M$n\"" >"$STUB/v/$n.merge"; done
  verdict would_block >"$STUB/v/1.json"; verdict would_pass >"$STUB/v/2.json"
  verdict would_block >"$STUB/v/3.json"; verdict would_pass >"$STUB/v/4.json"
  verdict unscorable pr_state_unreadable >"$STUB/v/5.json"; verdict would_pass >"$STUB/v/6.json"
  verdict would_pass >"$STUB/v/7.json"; verdict would_pass >"$STUB/v/8.json"
  list 1 2 3 4 5 6 7 8
}
# list <N>... — the stub gh's `pr list` answer for these PRs (PR 8 on base release; merged order = number)
list() {
  local n out="[]" b h m
  for n in "$@"; do
    b=main; [ "$n" = 8 ] && b=release
    eval "h=\${H$n:-}; m=\${M$n:-}"
    out="$(printf '%s' "$out" | jq -c --argjson n "$n" --arg b "$b" --arg h "$h" --arg m "$m" \
      '. + [{number: $n, url: "https://github.com/acme/widgets/pull/\($n)", baseRefName: $b,
             headRefOid: $h, mergeCommit: (if $m == "" then null else {oid: $m} end),
             mergedAt: "2023-11-\(10 + $n)T00:00:00Z"}]')"
  done
  printf '%s\n' "$out" >"$STUB/list.json"
}

# run [args...] — the eval (script $RE) on $P with the stubs; stdout to $OUT, stderr to $ERR, the result in $RES
run() {
  OUT="$TMP/out.txt"; ERR="$TMP/err.txt"
  ( cd "$P" && env -u CI -u GITHUB_ACTIONS STUB="$STUB" TMPDIR="$TROOT" PATH="$BIN:$PATH" \
      LOOMWRIGHT_REPLAY_EVAL_HELPERS="$HDIR/automate-helpers.sh" bash "$RE" "$@" ) >"$OUT" 2>"$ERR"
  RC=$?
  RES="$(sed -n 's/^REPLAY_EVAL_RESULT: //p' "$OUT")"
}
q() { printf '%s\n' "$RES" | jq -r "$1" 2>/dev/null; }
is() { [ "$(q "$1")" = "$2" ]; }
cell() { is ".prs[] | select(.pr == $1) | .cell // \"null\"" "$2"; }
lines_of() { if [ -f "$1" ]; then grep -c . "$1"; else echo 0; fi; }
EVAL_PRS() { printf '%s' "$P/.supervisor/eval/replay-prs.jsonl"; }
EVAL_RES() { printf '%s' "$P/.supervisor/eval/replay-results.jsonl"; }
# doc_keys <marker> — the keys a table in replay-eval-result.md lists, sorted, one per line
doc_keys() {
  awk -v s="<!-- fields:$1:start -->" -v e="<!-- fields:$1:end -->" '$0 == s { on = 1; next } $0 == e { on = 0 } on' "$DOC" \
    | grep -oE '^\| `[a-z_]+`' | sed 's/^| `//; s/`$//' | env LC_ALL=C sort
}
json_keys() { printf '%s\n' "$1" | jq -r "$2 | keys[]" 2>/dev/null | env LC_ALL=C sort; }
same_keys() { local a b; a="$(doc_keys "$1")"; b="$(json_keys "$2" "$3")"; [ -n "$a" ] && [ "$a" = "$b" ]; }

# ---------------------------------------------------------------------------- AC13 .. AC16
chk_ac13_matrix() {
  build ac13; list 1 2 3 4; run --now "$NOW1" --no-record
  [ "$RC" -eq 0 ] && is .status ok && is .matrix.tp 1 && is .matrix.fn 1 && is .matrix.fp 1 && is .matrix.tn 1 \
    && is .precision 1/2 && is .recall 1/2 && cell 1 tp && cell 2 fn && cell 3 fp && cell 4 tn \
    && is '.prs[] | select(.pr == 1) | .label' reverted && is '.prs[] | select(.pr == 2) | .by' names_pr \
    && [ "$(grep -c '^REPLAY_EVAL_RESULT: ' "$OUT")" -eq 1 ] && [ "$(tail -n 1 "$OUT" | cut -c1-20)" = "REPLAY_EVAL_RESULT: " ] \
    && same_keys result "$RES" . && same_keys coverage "$RES" .coverage && same_keys pr-row "$RES" '.prs[0]'
}

chk_ac14_coverage() {
  build ac14; run --now "$NOW1" --no-record
  is .status ok && is .selected 8 && is .coverage.scored 4 && is .coverage.unscorable.total 1 \
    && is '.coverage.unscorable.reasons | tojson' '{"pr_state_unreadable":1}' && is .coverage.pending 1 \
    && is .coverage.unknown.total 1 && is '.coverage.unknown.reasons | tojson' '{"landing_not_on_base":1}' \
    && is .coverage.other_base 1 && is .coverage.sha_fixed 12 && is .coverage.not_replayable 18 \
    && is .matrix.tp 1 && is .matrix.fp 1 && is .matrix.fn 1 && is .matrix.tn 1 \
    && cell 5 null && cell 6 null && cell 7 null && cell 8 null \
    && is '.prs[] | select(.pr == 6) | .coverage' pending && is '.prs[] | select(.pr == 8) | .coverage' other_base \
    && ! grep -q '^8	' "$STUB/mv.log"
}

chk_ac15_na() {
  build ac15; list 1 2 3 4; verdict would_pass >"$STUB/v/1.json"; verdict would_pass >"$STUB/v/3.json"
  run --now "$NOW1" --no-record
  is .status ok && is .precision n/a && is .recall 0/2 && is .matrix.tp 0 && is .matrix.fp 0
}

chk_ac16_history() {
  local c1 a b
  build ac16; list 1 2 3 4 6
  run --now "$NOW1"
  [ "$(lines_of "$(EVAL_RES)")" -eq 1 ] && [ "$(lines_of "$(EVAL_PRS)")" -eq 5 ] && [ "$(lines_of "$STUB/mv.log")" -eq 5 ] \
    && is .replayed 5 && is .cache_hits 0 && is .coverage.pending 1 || return 1
  c1="$(q '.matrix | tojson')"
  : >"$STUB/mv.log"; run --now "$NOW1"
  [ "$(lines_of "$STUB/mv.log")" -eq 0 ] && [ "$(lines_of "$(EVAL_RES)")" -eq 2 ] && [ "$(lines_of "$(EVAL_PRS)")" -eq 5 ] \
    && is .cache_hits 5 && is .replayed 0 && [ "$(q '.matrix | tojson')" = "$c1" ] \
    && [ "$(tail -n 1 "$(EVAL_RES)" | jq -c .matrix)" = "$c1" ] \
    && [ "$(tail -n 1 "$(EVAL_RES)" | jq -r 'has("prs")')" = false ] \
    && [ "$(tail -n 1 "$(EVAL_RES)" | jq -r '.recorded_at | type')" = string ] || return 1
  run --now "$NOW2"
  [ "$(lines_of "$STUB/mv.log")" -eq 0 ] && is .coverage.pending 0 && is .coverage.scored 5 && cell 6 tn \
    && is '.prs[] | select(.pr == 6) | .verdict_source' cache && [ "$(lines_of "$(EVAL_RES)")" -eq 3 ] || return 1
  a="$(cat "$(EVAL_PRS)" "$(EVAL_RES)" | cksum)"
  run --now "$NOW2" --no-record
  b="$(cat "$(EVAL_PRS)" "$(EVAL_RES)" | cksum)"
  is .status ok && [ "$a" = "$b" ] && same_keys cache-record "$(head -n 1 "$(EVAL_PRS)")" .
}

chk_ac16_hash() {
  build ac16h; list 1 2
  run --now "$NOW1"; [ "$(lines_of "$STUB/mv.log")" -eq 2 ] || return 1
  printf '# one byte\n' >>"$HDIR/outcome-label.sh"
  : >"$STUB/mv.log"; run --now "$NOW1"; [ "$(lines_of "$STUB/mv.log")" -eq 0 ] && is .cache_hits 2 || return 1
  printf '#\n' >>"$HDIR/automate-helpers.d/merge-verdict.sh"
  : >"$STUB/mv.log"; run --now "$NOW1"; [ "$(lines_of "$STUB/mv.log")" -eq 2 ] && is .cache_hits 0
}

# subshell body: the profile-store export never leaks into the next case
chk_ac16_policy() (
  local S="$TMP/apstore" r1
  build ac16p; list 1 2
  git -C "$P" remote add origin https://github.com/acme/widgets.git
  rm -rf "$S"; mkdir -p "$S"
  printf '{"schema_version":1,"repos":{"acme/widgets":{"risk_paths":["f9.txt"]}}}\n' >"$S/automation.json"
  printf '%s\n' "$SCRIPT_DIR/classify-risk.sh" >"$STUB/policy"; : >"$STUB/policy.log"
  export LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$S"
  run --now "$NOW1"
  is .status ok && is .replayed 2 && [ "$(lines_of "$STUB/policy.log")" -eq 2 ] || return 1
  [ "$(sort -u "$STUB/policy.log")" = "owner	never	https://github.com/acme/widgets.git" ] || return 1
  r1="$(q .risk_policy_hash)"; [ -n "$r1" ] && [ "$r1" != null ] || return 1
  [ "$(head -n 1 "$(EVAL_PRS)" | jq -r .risk_policy_hash)" = "$r1" ] || return 1
  : >"$STUB/mv.log"; run --now "$NOW1"
  [ "$(lines_of "$STUB/mv.log")" -eq 0 ] && is .cache_hits 2 || return 1
  printf '{"schema_version":1,"repos":{"acme/widgets":{"risk_paths":["f8.txt"]}}}\n' >"$S/automation.json"
  : >"$STUB/mv.log"; run --now "$NOW1"
  [ "$(lines_of "$STUB/mv.log")" -eq 2 ] && is .cache_hits 0 && [ "$(q .risk_policy_hash)" != "$r1" ] || return 1
  # no transport from the clone: not under a user-level per-protocol allow, nor under env config overrides
  rm -f "$(EVAL_PRS)"   # replay again (no cached verdict), so the stub runs inside each clone
  printf '%s\n' "$P" >"$STUB/probe"; : >"$STUB/probe.log"
  export GIT_CONFIG_PARAMETERS="'protocol.file.allow'='always' 'protocol.https.allow'='always'"
  export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always
  run --now "$NOW1" --no-record
  unset GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
  rm -f "$STUB/probe"
  is .status ok && is .replayed 2 && [ "$(lines_of "$STUB/probe.log")" -eq 2 ] && [ "$(sort -u "$STUB/probe.log")" = "refused	refused" ]
)

# subshell body: HDIR and the profile-store export never leak into the next case. A helpers copy with no
# automation-profile.sh beside it (the LOOMWRIGHT_REPLAY_EVAL_HELPERS override) still keys the cache on a fixed,
# non-null risk_policy_hash — the hash of the absence marker — distinct from the real reader's.
chk_ac16_policy_absent() (
  local S="$TMP/apstore-empty" N="$TMP/helpers-noap" r_real a1 a2 want
  build ac16pa; list 1 2
  rm -rf "$S" "$N"; mkdir -p "$S"; cp -R "$HDIR" "$N"; rm -f "$N/automation-profile.sh"
  [ ! -e "$N/automation-profile.sh" ] && [ -x "$N/automate-helpers.sh" ] || return 1
  export LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$S"
  run --now "$NOW1" --no-record
  [ "$RC" -eq 0 ] && is .status ok || return 1
  r_real="$(q .risk_policy_hash)"; [ -n "$r_real" ] && [ "$r_real" != null ] || return 1
  HDIR="$N"
  : >"$STUB/mv.log"; run --now "$NOW1"
  [ "$RC" -eq 0 ] && is .status ok && is .replayed 2 && ! grep -q 'unbound variable' "$ERR" || return 1
  a1="$(q .risk_policy_hash)"
  want="$(printf 'automation-profile.sh absent\n' | git hash-object --stdin)"
  [ "$a1" = "$want" ] && [ "$a1" != "$r_real" ] || return 1
  [ "$(head -n 1 "$(EVAL_PRS)" | jq -r .risk_policy_hash)" = "$a1" ] || return 1
  : >"$STUB/mv.log"; run --now "$NOW1"
  a2="$(q .risk_policy_hash)"
  [ "$RC" -eq 0 ] && [ "$a2" = "$a1" ] && is .cache_hits 2 && [ "$(lines_of "$STUB/mv.log")" -eq 0 ]
)

# ---------------------------------------------------------------------------- AC17 .. AC18
# snap <repo> — everything AC17 says must not change in the caller (files outside .git and .supervisor/eval)
snap() {
  ( cd "$1" && git rev-parse HEAD && git for-each-ref && git status --porcelain && git worktree list \
      && find . -path ./.git -prune -o -path ./.supervisor/eval -prune -o -type f -print | env LC_ALL=C sort \
         | while IFS= read -r f; do cksum "$f"; done )
}

chk_ac17_clone() {
  local before after G W n root h cdir mp oh roots
  build ac17; list 1 2 3 4 9 10
  # PR 9's head exists only on the GitHub-side remote, as refs/pull/9/head; PR 10's head exists nowhere
  G="$TMP/ac17/g.git"; W="$TMP/ac17/w"
  git init -q --bare "$G"; git -C "$G" symbolic-ref HEAD refs/heads/main; git -C "$P" remote add origin "$G"; git -C "$P" push -q "$G" main
  git clone -q "$G" "$W"; printf 'remote only\n' >"$W/r.txt"; cm "$W" $((T0 + 500)) "wip 9"
  H9="$(sha "$W")"; git -C "$W" push -q origin "HEAD:refs/pull/9/head"
  M9="$M4"; H10="0123456789abcdef0123456789abcdef01234567"; M10="$M4"
  list 1 2 3 4 9 10; verdict would_pass >"$STUB/v/9.json"; printf '%s\n' "$M9" >"$STUB/v/9.merge"
  verdict would_pass >"$STUB/v/10.json"
  printf '3\n' >"$STUB/v/3.rc"   # a stub that exits non-zero (with its JSON printed)
  before="$(snap "$P")"
  run --now "$NOW1" --no-record
  after="$(snap "$P")"
  [ -n "$before" ] && [ "$before" = "$after" ] || return 1
  [ -z "$(ls -A "$TROOT")" ] || return 1
  is '.prs[] | select(.pr == 3) | .replay_reason' verdict_unreadable && cell 3 null || return 1
  is '.prs[] | select(.pr == 10) | .replay_reason' head_unavailable \
    && is '.prs[] | select(.pr == 10) | .verdict_source' none && ! grep -q '^10	' "$STUB/mv.log" || return 1
  [ "$(lines_of "$STUB/mv.log")" -eq 5 ] || return 1
  roots="$(cut -f2 "$STUB/mv.log" | env LC_ALL=C sort -u | grep -c .)"
  [ "$roots" -eq 5 ] || return 1
  while IFS=$'\t' read -r n root h cdir mp oh; do
    case "$root/" in "$P/"*) return 1 ;; esac
    case "$root/" in "$TROOT/"*) : ;; *) return 1 ;; esac
    [ "$cdir" = "$root/.git" ] || return 1
    eval "[ \"\$h\" = \"\$H$n\" ]" || return 1
    [ "$mp" = yes ] && [ "$oh" = refs/remotes/origin/main ] || return 1
    git -C "$P" worktree list | grep -F -- "$root" >/dev/null && return 1
  done <"$STUB/mv.log"
  is '.prs[] | select(.pr == 9) | .verdict_source' replay
}

chk_ac18_unreadable() {
  build ac18; list 1 2 3 4 5
  rm -f "$STUB/v/1.json"                                                   # nothing printed
  printf '{"replay_conclusion":"would_pass","conditions":[]}\n' >"$STUB/v/2.json"; printf '1\n' >"$STUB/v/2.rc"
  { verdict would_pass; verdict would_pass; } >"$STUB/v/3.json"            # two objects
  printf '[{"replay_conclusion":"would_pass","conditions":[]}]\n' >"$STUB/v/4.json"   # not an object
  printf '{"replay_conclusion":"maybe","conditions":[]}\n' >"$STUB/v/5.json"           # unknown conclusion
  run --now "$NOW1"
  is .status ok && is .coverage.scored 0 && is .coverage.unscorable.total 5 \
    && is '.coverage.unscorable.reasons | tojson' '{"verdict_unreadable":5}' && is '.matrix | add' 0 \
    && [ "$(lines_of "$(EVAL_PRS)")" -eq 0 ]
}

# ---------------------------------------------------------------------------- AC19 .. AC22
# nobin <tool> — a PATH dir of symlinks to the tools a run needs, without <tool>
nobin() {
  local d="$TMP/no-$1" t p
  rm -rf "$d"; mkdir -p "$d"
  for t in bash sh env cat date mktemp rm mkdir dirname basename sort head tail tr grep awk sed cut wc ls cp mv \
           uname chmod git jq cksum find xargs tee; do
    [ "$t" = "$1" ] && continue
    p="$(command -v "$t" 2>/dev/null)" && [ -n "$p" ] && ln -s "$p" "$d/$t"
  done
  ln -s "$BIN/gh" "$d/gh"
  printf '%s' "$d"
}
# run_path <PATH> [args...] — like run, under a fixed PATH
run_path() {
  local pth="$1"; shift
  OUT="$TMP/out.txt"; ERR="$TMP/err.txt"
  ( cd "$P" && env -u CI -u GITHUB_ACTIONS STUB="$STUB" TMPDIR="$TROOT" PATH="$pth" \
      LOOMWRIGHT_REPLAY_EVAL_HELPERS="$HDIR/automate-helpers.sh" "$(command -v bash)" "$RE" "$@" ) >"$OUT" 2>"$ERR"
  RC=$?
  RES="$(sed -n 's/^REPLAY_EVAL_RESULT: //p' "$OUT")"
}
zero() { is .status unverified && is .selected 0 && is '.matrix | add' 0 && is .coverage.scored 0 && is '.prs | length' 0; }
nothing_written() { [ ! -e "$P/.supervisor/eval" ] && [ "$(lines_of "$STUB/mv.log")" -eq 0 ]; }

chk_ac19_failsafe() {
  build ac19; list 1 2
  printf '1\n' >"$STUB/gh.rc"; run --now "$NOW1"
  [ "$RC" -eq 0 ] && zero && is .reason gh_failed && [ "$(grep -c . "$ERR")" -eq 1 ] && grep -q 'gh' "$ERR" \
    && nothing_written || return 1
  rm -f "$STUB/gh.rc"; : >"$STUB/gh.log"
  run_path "$(nobin jq)" --now "$NOW1"
  [ "$RC" -eq 0 ] && zero && is .reason jq_missing && [ "$(grep -c . "$ERR")" -eq 1 ] && grep -q 'jq' "$ERR" \
    && nothing_written && [ "$(lines_of "$STUB/gh.log")" -eq 0 ] && same_keys result "$RES" . \
    && same_keys coverage "$RES" .coverage || return 1
  run_path "$(nobin git)" --now "$NOW1"
  [ "$RC" -eq 0 ] && zero && is .reason git_missing && [ "$(grep -c . "$ERR")" -eq 1 ] && grep -q 'git' "$ERR" \
    && nothing_written && [ "$(lines_of "$STUB/gh.log")" -eq 0 ]
}

chk_ac20_ci() {
  local v
  build ac20; list 1 2
  for v in GITHUB_ACTIONS=true CI=1; do
    : >"$STUB/gh.log"
    ( cd "$P" && env -u CI -u GITHUB_ACTIONS "$v" STUB="$STUB" TMPDIR="$TROOT" PATH="$BIN:$PATH" \
        LOOMWRIGHT_REPLAY_EVAL_HELPERS="$HDIR/automate-helpers.sh" bash "$RE" --now "$NOW1" ) >"$TMP/out.txt" 2>"$TMP/err.txt"
    RC=$?; RES="$(sed -n 's/^REPLAY_EVAL_RESULT: //p' "$TMP/out.txt")"
    [ "$RC" -eq 0 ] && is .status refused_ci && is .reason ci && is .selected 0 && is '.matrix | add' 0 \
      && [ "$(lines_of "$STUB/gh.log")" -eq 0 ] && nothing_written && [ -z "$(ls -A "$TROOT")" ] || return 1
  done
  # values the argv checks refuse: still refused_ci (never result_unbuildable), each one reported null
  ( cd "$P" && env -u CI -u GITHUB_ACTIONS GITHUB_ACTIONS=true STUB="$STUB" TMPDIR="$TROOT" PATH="$BIN:$PATH" \
      LOOMWRIGHT_REPLAY_EVAL_HELPERS="$HDIR/automate-helpers.sh" bash "$RE" --now abc --window-days x --limit 0 \
      --since soon ) >"$TMP/out.txt" 2>"$TMP/err.txt"
  RC=$?; RES="$(sed -n 's/^REPLAY_EVAL_RESULT: //p' "$TMP/out.txt")"
  [ "$RC" -eq 0 ] && is .status refused_ci && is .reason ci && is .now null && is .window_days null \
    && is .limit null && is .since null && [ "$(lines_of "$STUB/gh.log")" -eq 0 ] && nothing_written
}

chk_ac21_local() {
  local bad
  build ac21; run --now "$NOW1"
  is .status ok && [ "$(lines_of "$STUB/gh.log")" -ge 1 ] || return 1
  # GET reads only: every logged call is a `pr list`, and nothing writes
  bad="$(grep -vE '^gh pr list ' "$STUB/gh.log")"; [ -z "$bad" ] || return 1
  grep -E 'pr (comment|review|merge|edit|close|create)|api .*-X ?(POST|PATCH|PUT|DELETE)|--method ?(POST|PATCH|PUT|DELETE)' \
    "$STUB/gh.log" >/dev/null && return 1
  # --since narrows the same one read with a merged:>= search, still a `pr list`
  : >"$STUB/gh.log"; run --now "$NOW1" --no-record --since 2023-11-01
  is .status ok && is .since 2023-11-01 && [ "$(lines_of "$STUB/gh.log")" -eq 1 ] \
    && grep -E '^gh pr list .*--search merged:>=2023-11-01$' "$STUB/gh.log" >/dev/null || return 1
  ( TAB="$(printf '\t')"; . "$SCRIPT_DIR/meta-sync.d/managed.sh"
    ! is_managed .supervisor/eval/replay-prs.jsonl && ! is_managed .supervisor/eval/replay-results.jsonl \
      && is_managed .supervisor/eval/results.jsonl ) || return 1
  ! grep -E 'replay-eval|REPLAY_EVAL' "$REPO_ROOT/README.md" "$REPO_ROOT/.claude-plugin/marketplace.json" \
      "$REPO_ROOT/loomwright/.claude-plugin/plugin.json" >/dev/null
}

chk_ac22_one_gate() {
  ! grep -E 'classify-risk|rules-gate-verdict' "$REAL" >/dev/null \
    && grep -E '^\. "\$RE_HERE/outcome-label\.sh"$' "$REAL" >/dev/null \
    && ! grep -E 'blame|reverts commit|\[Rr\]evert|\^Revert' "$REAL" >/dev/null
}

# ---------------------------------------------------------------------------- run the cases
echo "test-replay-eval:"
CASE="AC13 four scored PRs give tp 1 fn 1 fp 1 tn 1 and every documented key"; check chk_ac13_matrix
CASE="AC14 unscorable / pending / unknown / other_base land only in coverage"; check chk_ac14_coverage
CASE="AC15 no would_block gives precision n/a"; check chk_ac15_na
CASE="AC16 trend + cache lines, cached rerun, pending resolved by --now, --no-record"; check chk_ac16_history
CASE="AC16 a family-file byte misses the cache, an outcome-label.sh byte does not"; check chk_ac16_hash
CASE="AC16 the replay clone reads the owner's risk_paths offline; a risk_paths edit misses the cache"; check chk_ac16_policy
CASE="AC16 no automation-profile.sh beside the helpers: a fixed non-null risk_policy_hash, stable, cached"; check chk_ac16_policy_absent
CASE="AC17 scratch clones outside the checkout, caller unchanged, temp root empty"; check chk_ac17_clone
CASE="AC18 an unreadable verdict is unscorable/verdict_unreadable, never scored"; check chk_ac18_unreadable
CASE="AC19 gh failing, jq or git missing: one stderr line, unverified, nothing written"; check chk_ac19_failsafe
CASE="AC20 CI / GITHUB_ACTIONS: refused_ci, no gh call, no clone"; check chk_ac20_ci
CASE="AC21 GET-only gh, unmanaged eval paths, no public claim"; check chk_ac21_local
CASE="AC22 no condition script, sources the labeler, no blame / revert code"; check chk_ac22_one_gate

# mutant <name> <sed program> <chk> — copy the plugin bits the eval reads, mutate one line of replay-eval.sh,
# and expect <chk> to FAIL (the mutant must differ from the real script, or the control proves nothing)
mutant() {
  local m="$TMP/mut-$1"
  rm -rf "$m"; mkdir -p "$m/scripts" "$m/docs" "$m/.claude-plugin"
  cp "$SCRIPT_DIR/outcome-label.sh" "$SCRIPT_DIR/resolve-base-branch.sh" "$m/scripts/"
  cp "$SCRIPT_DIR/../docs/outcome-label-ignore.json" "$m/docs/"
  cp "$SCRIPT_DIR/../.claude-plugin/plugin.json" "$m/.claude-plugin/"
  sed "$2" "$REAL" >"$m/scripts/replay-eval.sh"
  if cmp -s "$REAL" "$m/scripts/replay-eval.sh"; then no "MUTANT $1: the mutation changed nothing"; return; fi
  RE="$m/scripts/replay-eval.sh"
  if "$3"; then no "MUTANT $1 survived $3"; else ok "MUTANT $1 is caught by $3"; fi
  RE="$REAL"
}
mutant cell_for_unscored 's/if bucket != "scored" then null/if bucket == "other_base" then null/' chk_ac14_coverage
mutant zero_for_na 's/if \$d == 0 then "n\/a"/if $d == 0 then "0"/' chk_ac15_na
mutant no_ci_refusal '/^  _re_fail refused_ci ci /d' chk_ac20_ci
mutant no_cache_lookup '/hit="\$(_re_cache_get /d' chk_ac16_history
mutant origin_removed 's/remote set-url origin "\$up"/remote remove origin/' chk_ac16_policy
mutant no_per_protocol_guard 's/^  for pn in file git ssh http https ftp ftps ext; do$/  for pn in; do/' chk_ac16_policy
mutant absent_policy_unhashed 's/^    printf .automation-profile.sh absent\\n. | _re_git hash-object --stdin 2>\/dev\/null$/    :/' chk_ac16_policy_absent
mutant config_env_passed 's/ -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT / /' chk_ac16_policy

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
