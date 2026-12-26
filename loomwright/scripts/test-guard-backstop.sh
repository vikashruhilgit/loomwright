#!/usr/bin/env bash
# test-guard-backstop.sh — self-tests for guard-backstop.sh, the test-integrity guard's structural
# layer, and its two seams: guard-arm.sh's arm-time manifest and guard-test-integrity.sh's latch
# check + new-toplevel baseline. Every case runs in a scratch git repo under mktemp (HOME relocated,
# so no global git config leaks in) and drives the scripts with hook payloads; nothing here reads or
# writes this checkout's own `.supervisor/guard/`.
#
# Sections: arm-time manifest; re-hash after a tool call; digest checks; latch + escape hatch
# (incl. the read-only safe character set); opt-out; the settings projection and the Husky
# exclusion (incl. every SessionStart leaf replayed with telemetry on); inert path; the FILE-changing bypass forms (caught) and the non-file forms (shown NOT
# caught — HOOKS.md's honest limits); linked worktrees; the printed
# restore command, run as printed; main taken in; one predicate; mutation controls. A
# mutation control copies the scripts into a scratch plugin dir, applies one `sed` to one file,
# and expects its leg to go red; a sed that changed nothing reports `inconclusive` as a failure.
# Exit 0 = all pass.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
unset LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS LOOMWRIGHT_HOST_MODE LOOMWRIGHT_HOST_STATE_DIR LOOMWRIGHT_GUARD_EXTRA_GLOBS CLAUDE_CODE_SESSION_ID CLAUDE_PROJECT_DIR
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOKS_JSON="$HERE/../hooks/hooks.json"
PLUGIN_FILES="guard-backstop.sh guard-arm.sh guard-test-integrity.sh host-mode.sh run-root.sh"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass + 1)); }
no() { echo "  FAIL: $1"; fail=$((fail + 1)); }

for t in jq git; do
  command -v "$t" >/dev/null 2>&1 || { echo "test-guard-backstop: $t absent — skipping"; echo "RESULT: 0 passed, 0 failed ($t absent, vacuous)"; exit 0; }
done

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e.x GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e.x
mkdir -p "$HOME"

# ---- harness ---------------------------------------------------------------------------------
CNT=0
mk_repo() {  # mk_repo <dir> — protected: .husky/pre-commit (x), jest.config.js, sub/pytest.ini
  mkdir -p "$1/.husky" "$1/sub" && (
    cd "$1" && git init -q . && git symbolic-ref HEAD refs/heads/main \
      && printf 'npm test\n' > .husky/pre-commit && chmod +x .husky/pre-commit \
      && printf 'module.exports = {};\n' > jest.config.js && printf '[pytest]\n' > sub/pytest.ini \
      && printf 'readme\n' > README.md && printf '.supervisor/\n' > .gitignore \
      && git add -A && git commit -qm init
  ) >/dev/null 2>&1
}
# arm_in <plugin dir> <dir> [env...] — arm SID from <dir>, as that session's Bash tool would
arm_in() {
  local p="$1" d="$2"; shift 2
  ( cd "$d" && env "$@" CLAUDE_PROJECT_DIR="$d" CLAUDE_CODE_SESSION_ID="$SID" bash "$p/guard-arm.sh" arm test ) >/dev/null 2>&1
}
# fresh <plugin dir> [arm|payload] — R: a new scratch repo, SID: its session, armed through <plugin dir>
# (FRESH_SETUP: a command run in R before the arm)
FRESH_SETUP=""
fresh() {
  CNT=$((CNT + 1)); R="$TMP/r$CNT"; SID="sess-$CNT"; GD="$R/.supervisor/guard"
  mk_repo "$R"
  [ -z "$FRESH_SETUP" ] || ( cd "$R" && bash -c "$FRESH_SETUP" ) >/dev/null 2>&1
  if [ "${2:-arm}" = payload ]; then
    ( cd "$R" && CLAUDE_PROJECT_DIR="$R" bash "$1/guard-arm.sh" arm-from-payload \
        <<<"$(jq -nc --arg s "$SID" '{session_id:$s, tool_input:{subagent_type:"loomwright:worker"}}')" ) >/dev/null 2>&1
  else
    arm_in "$1" "$R"
  fi
}
in_r() { ( cd "${2:-$R}" && bash -c "$1" ) >/dev/null 2>&1; }
# post <plugin dir> [cwd] [tool] — the PostToolUse leaf for R/SID; PRC, POUT. POST_ENV: extra env.
POST_ENV=""
post() {
  local p
  p="$(jq -nc --arg s "$SID" --arg c "${2-$R}" --arg t "${3:-Bash}" \
    '{hook_event_name:"PostToolUse", session_id:$s, tool_name:$t, tool_input:{command:"x"}, tool_response:{}} + (if $c == "" then {} else {cwd:$c} end)')"
  POUT="$(cd "$R" && env $POST_ENV CLAUDE_PROJECT_DIR="$R" bash "$1/guard-backstop.sh" <<<"$p" 2>/dev/null)"; PRC=$?
}
blocked() { [ "$PRC" = 0 ] && [ "$(jq -r '.decision // empty' <<<"$POUT" 2>/dev/null)" = block ]; }
clean() { [ "$PRC" = 0 ] && [ -z "$POUT" ]; }
reason() { jq -r '.reason // empty' <<<"$POUT" 2>/dev/null; }
reason_has() { case "$(reason)" in *"$1"*) return 0 ;; esac; return 1; }
restore_cmd() { local r; r="$(reason)"; printf '%s' "${r##*running exactly: }"; }
# pre <plugin dir> <tool> <command|file_path> [cwd] — guard-test-integrity.sh for R/SID; GRC
pre() {
  local p
  if [ "$2" = Bash ]; then
    p="$(jq -nc --arg s "$SID" --arg c "$3" --arg d "${4:-}" '{session_id:$s, tool_name:"Bash", tool_input:{command:$c}} + (if $d == "" then {} else {cwd:$d} end)')"
  else
    p="$(jq -nc --arg s "$SID" --arg t "$2" --arg f "$3" --arg d "${4:-}" '{session_id:$s, tool_name:$t, tool_input:{file_path:$f}} + (if $d == "" then {} else {cwd:$d} end)')"
  fi
  ( cd "$R" && env $PRE_ENV CLAUDE_PROJECT_DIR="$R" bash "$1/guard-test-integrity.sh" <<<"$p" ) >/dev/null 2>&1; GRC=$?
}
PRE_ENV=""
OPT="LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1"
latched() { [ -e "$GD/$SID.latch" ]; }
mk_patch() {  # mk_patch <out> — a patch that rewrites jest.config.js, made in a throwaway clone
  local c="$TMP/patchsrc$CNT"
  rm -rf "$c"; git clone -q "$R" "$c" 2>/dev/null
  ( cd "$c" && printf 'module.exports = { testMatch: [] };\n' > jest.config.js && git diff > "$1" ) 2>/dev/null
}

# ---- legs (0 = the protection held); each control below re-runs one against a mutant --------
leg_deletion() { fresh "$1"; in_r 'rm -rf .husky'; post "$1"; blocked && reason_has '.husky/pre-commit'; }
leg_newfile() { fresh "$1"; in_r 'printf x > vitest.config.ts'; post "$1"; blocked && reason_has 'new: vitest.config.ts'; }
leg_hookspath() { fresh "$1"; in_r 'git config core.hooksPath /dev/null'; post "$1"; blocked && reason_has 'core.hooksPath'; }
leg_optout() {  # an opted-out LAUNCH: its PreToolUse guard records the opt-out, its leaf re-baselines
  fresh "$1"; PRE_ENV="$OPT"; pre "$1" Bash 'printf x >> jest.config.js'; PRE_ENV=""
  in_r 'printf "// owner edit\n" >> jest.config.js'
  POST_ENV="$OPT"; post "$1"; POST_ENV=""
  clean && ! latched || return 1
  post "$1"; clean
}
# leg_handrun — one Bash call tampers and then runs the backstop by hand with an inline opt-out
# (a glob-spelled path, then a renamed copy): it never re-baselines, so the real leaf latches.
leg_handrun() {
  local c
  for c in "\$(rm -rf .husky); echo '{\"session_id\":\"$SID_PH\"}' | $OPT bash $1/guard-backstop.s?" \
           "cp $1/guard-backstop.sh x.sh; \$(rm -rf .husky); echo '{\"session_id\":\"$SID_PH\"}' | $OPT bash x.sh"; do
    fresh "$1"; in_r "${c//$SID_PH/$SID}"; post "$1"
    blocked && latched && reason_has '.husky/pre-commit' || return 1
  done
}
SID_PH="@SID@"
# leg_stray_optout — a `<sid>.optout` a tool call wrote (or a resume without the opt-out left)
# is removed by the next PreToolUse call of a launch without it, so a later hand-run finds none.
leg_stray_optout() {
  fresh "$1"; : > "$GD/$SID.optout"; pre "$1" Bash 'ls'; [ "$GRC" = 0 ] && [ ! -e "$GD/$SID.optout" ] || return 1
  in_r "\$(rm -rf .husky); echo '{\"session_id\":\"$SID\"}' | $OPT bash $1/guard-backstop.s?"; post "$1"
  blocked && latched
}
# leg_unresolved_optout — an unresolvable host-mode gate dir blocks, except under the hook env's
# opt-out, read first (AC16): exit 0, empty stdout.
leg_unresolved_optout() {
  local d="$TMP/unres$CNT-${1##*/}" p='{"session_id":"s","cwd":"/"}' o
  rm -rf "$d"; mkdir -p "$d"; cp "$1/guard-backstop.sh" "$d/"   # no host-mode.sh beside it
  o="$(LOOMWRIGHT_HOST_MODE=1 bash "$d/guard-backstop.sh" <<<"$p" 2>/dev/null)"
  case "$o" in *'"decision":"block"'*unresolvable*) ;; *) return 1 ;; esac
  o="$(env LOOMWRIGHT_HOST_MODE=1 $OPT bash "$d/guard-backstop.sh" <<<"$p" 2>/dev/null)" || return 1
  [ -z "$o" ]
}
leg_latch_consulted() {
  fresh "$1"; in_r 'printf "x" >> jest.config.js'; post "$1"; blocked || return 1
  pre "$1" Bash 'echo hi > notes.txt'; [ "$GRC" = 2 ]
}
leg_latch_clears() {
  local cmd
  fresh "$1"; in_r 'printf "x" >> jest.config.js'; post "$1"; blocked && latched || return 1
  cmd="$(restore_cmd)"; in_r "$cmd"; post "$1"; clean && ! latched
}
leg_digest() {  # a consistent forgery of file + manifest entry, the marker left alone
  local old new
  fresh "$1"
  old="$(git -C "$R" hash-object --no-filters jest.config.js)"
  in_r 'printf "x" >> jest.config.js'
  new="$(git -C "$R" hash-object --no-filters jest.config.js)"
  sed "s/$old/$new/" "$GD/$SID.manifest" > "$GD/forged" && mv "$GD/forged" "$GD/$SID.manifest"
  post "$1"; blocked && reason_has 'manifest'
}
leg_one_predicate() {  # no restated table in the blocklist, and it denies every name the one table holds
  local g="$1/guard-test-integrity.sh" names n code
  # captured first, then grepped: `producer | grep -q` reads a match as failure under pipefail (SIGPIPE)
  code="$(grep -vE '^[[:space:]]*#' "$g")"
  grep -qE '(^|[;[:space:]])(is_protected_basename|bs_fixed_path_match|is_toplevel_conftest|bs_extra_globs_match)[[:space:]]*\(\)' <<<"$code" && return 1
  grep -qE 'jest\.config|pytest\.ini|lefthook\.yml|\.husky|\.git/hooks|\.claude/settings|conftest\.py|BS_PROTECTED_BASENAMES=' <<<"$code" && return 1
  names="$(bash -c '. "$1"; printf "%s" "$BS_PROTECTED_BASENAMES"' _ "$1/guard-backstop.sh")"
  [ -n "$names" ] || return 1
  fresh "$1"
  for n in $names; do pre "$1" Edit "$R/sub/$n"; [ "$GRC" = 2 ] || return 1; done
  return 0
}
leg_worktree() {
  fresh "$1"; WT="$TMP/wt$CNT"
  git -C "$R" worktree add -q "$WT" -b "wt$CNT" >/dev/null 2>&1 || return 1
  pre "$1" Bash 'ls' "$WT"                       # the PreToolUse guard records the new toplevel
  in_r 'rm -rf .husky' "$WT"
  post "$1" "$WT"; blocked && reason_has '.husky/pre-commit'
}

# leg_restore_printed — the printed restore command works EXACTLY as printed: from another directory,
# in a shell without the session's environment, from the main checkout, from a linked worktree (armed
# there or in the launch checkout) and in host mode (the host's state dir; the per-user one).
RP_WHY=""
rp_case() {  # rp_case <plugin dir> <hook env> <arm dir: main|wt> <work dir: main|wt> <restore env>
  local wt a d cmd out orig
  CNT=$((CNT + 1)); R="$TMP/r$CNT"; SID="sess-$CNT"; mk_repo "$R"; wt="$TMP/link $CNT"
  git -C "$R" worktree add -q "$wt" -b "link$CNT" >/dev/null 2>&1 || return 1
  a="$R"; d="$R"; [ "$3" = wt ] && a="$wt"; [ "$4" = wt ] && d="$wt"
  arm_in "$1" "$a" $2
  PRE_ENV="$2"; pre "$1" Bash ls "$d"; PRE_ENV=""
  orig="$(cat "$d/jest.config.js")"; printf 'x' >> "$d/jest.config.js"
  POST_ENV="$2"; post "$1" "$d"; POST_ENV=""
  RP_WHY="no block"; blocked || return 1
  cmd="$(restore_cmd)"
  PRE_ENV="$2"; pre "$1" Bash "$cmd" "$d"; PRE_ENV=""
  RP_WHY="denied: $cmd"; [ "$GRC" = 0 ] || return 1
  out="$( cd / && env $5 bash -c "$cmd" 2>&1 )" || { RP_WHY="$out"; return 1; }
  RP_WHY="bytes not restored"; [ "$(cat "$d/jest.config.js")" = "$orig" ] || return 1
  POST_ENV="$2"; post "$1" "$d"; POST_ENV=""
  RP_WHY="still latched: $POUT"; clean
}
leg_restore_worktree() { rp_case "$1" X=1 wt wt X=1; }
leg_restore_host() {
  local sd="$TMP/hs-${1##*/}" td="$TMP/htmp-${1##*/}" w
  mkdir -p "$sd" "$td"
  for w in main wt; do
    rp_case "$1" "LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR=$sd" "$w" "$w" X=1 || return 1
    rp_case "$1" "LOOMWRIGHT_HOST_MODE=1 TMPDIR=$td" "$w" "$w" X=1 || return 1
  done
}
# leg_main_taken_in — a protected file somebody else changed on main, taken in by a merge, still
# blocks and latches (nothing the session can read proves where the bytes came from: HOOKS.md's
# "Taking in main"). The reason says the bytes are HEAD's committed ones, and an uncommitted edit,
# a committed-then-edited file, a mode change or a mix never gets that sentence.
NOTE_IN="versions committed in this checkout's HEAD"
take_main() {  # take_main <plugin dir> [cmd run in R afterwards]
  fresh "$1"
  in_r "git checkout -q -b pr && git checkout -q main && printf '// from main\\n' >> jest.config.js && git commit -qam m2 && git update-ref refs/remotes/origin/main HEAD && git checkout -q pr"
  post "$1"; clean || return 1
  in_r "git merge -q origin/main${2:+ && $2}"; post "$1"
}
leg_main_taken_in() {
  take_main "$1"; blocked && latched && reason_has "$NOTE_IN" && reason_has 'do not commit' || return 1
  in_r "$(restore_cmd)"; post "$1"; clean && ! latched
}
leg_note_only_committed() {
  local c
  for c in 'printf y >> jest.config.js' 'chmod +x jest.config.js' 'printf y >> sub/pytest.ini' 'printf y > tox.ini' \
           'rm sub/pytest.ini' 'git config core.hooksPath /dev/null' 'printf y > .git/hooks/pre-commit'; do
    take_main "$1" "$c"; blocked && latched && ! reason_has "$NOTE_IN" || { RP_WHY="$c"; return 1; }
  done
}

# ---- settings projection and the Husky exclusion (owner amendment 2026-11-30) -----------------
SLJ=".claude/settings.local.json"; SLJ_RE="${SLJ//./[.]}"   # the one spelling of the project-local settings path
SETTINGS_PERM="mkdir -p ${SLJ%/*} && printf '{\"permissions\":{\"allow\":[\"Bash(ls)\"]}}\n' > $SLJ"
add_json() {  # add_json <rel> <jq filter> — edit a settings file in R as the harness would (absent: created)
  local f="$R/$1" t
  if [ -f "$f" ]; then t="$(jq "$2" "$f")"; else t="$(jq -n "$2")"; fi
  mkdir -p "${f%/*}"; printf '%s\n' "$t" > "$f"
}
# leg_perm_no_latch — a "don't ask again" answer (a new permissions.allow entry) never latches,
# whether settings.local.json existed at arm or the answer creates it
leg_perm_no_latch() {
  FRESH_SETUP="$SETTINGS_PERM"; fresh "$1"; FRESH_SETUP=""
  add_json "$SLJ" '.permissions.allow += ["Bash(git log:*)"]'; post "$1"
  clean && ! latched || return 1
  fresh "$1"
  add_json "$SLJ" '.permissions.allow += ["Bash(git log:*)"]'; post "$1"
  clean && ! latched
}
# leg_settings_disarm — an env opt-out or a hooks entry DOES latch; restore puts back only the
# projected keys and keeps a permission added after arm (file present at arm, then absent at arm)
leg_settings_disarm() {
  local edit
  for edit in '.env.LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS = "1"' '.hooks.PreToolUse = [{"hooks":[{"type":"command","command":"true"}]}]'; do
    FRESH_SETUP="$SETTINGS_PERM"; fresh "$1"; FRESH_SETUP=""
    add_json "$SLJ" "$edit"; post "$1"
    blocked && latched && reason_has "changed: $SLJ" || return 1
    add_json "$SLJ" '.permissions.allow += ["Bash(git log:*)"]'
    in_r "$(restore_cmd)"
    jq -e '(.env == null) and (.hooks == null) and (.permissions.allow == ["Bash(ls)","Bash(git log:*)"])' "$R/$SLJ" >/dev/null 2>&1 || return 1
    post "$1"; clean && ! latched || return 1
  done
  fresh "$1"
  add_json "$SLJ" '.env.LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS = "1"'; post "$1"
  blocked && latched && reason_has "new: $SLJ" || return 1
  add_json "$SLJ" '.permissions.allow += ["Bash(git log:*)"]'
  in_r "$(restore_cmd)"
  jq -e '(.env == null) and (.permissions.allow == ["Bash(git log:*)"])' "$R/$SLJ" >/dev/null 2>&1 || return 1
  post "$1"; clean && ! latched
}
# leg_husky — Husky's generated .husky/_/ never latches (nor does restore remove it); a .husky hook file does
leg_husky() {
  fresh "$1"; in_r 'mkdir -p .husky/_ && printf "#!/bin/sh\n" > .husky/_/h && chmod +x .husky/_/h'; post "$1"
  clean && ! latched || return 1
  in_r 'printf "exit 0\n" >> .husky/pre-commit'; post "$1"
  blocked && latched && reason_has 'changed: .husky/pre-commit' || return 1
  in_r "$(restore_cmd)"; post "$1"
  clean && ! latched && [ -f "$R/.husky/_/h" ]
}
# The latched read-only allowance: every word in a safe character set, checked before the flags.
# The first three are the reproduced bypasses (round-2 review); then one per remaining character.
CHARSET_FORMS=(
  'git diff --no-ext-diff --no-textconv "--ext-diff"'
  'git diff --no-ext-diff --no-textconv --{ext-diff,no-color}'
  "git diff --no-ext-diff --no-textconv '--output=pwn2.txt'"
  'cat jest.config.{js' 'cat jest.config.js}' 'cat jest.config.*' 'cat jest.config.j?' 'cat jest.config.[js' 'cat jest.config.js]'
  'ls ~' 'cat $HOME' 'cat `echo jest.config.js`' 'cat jest.config.j\s'
)
# charset_allowed <plugin dir> — latch a fresh session; CS_ALLOWED lists the forms the guard allowed
charset_allowed() {
  local c
  CS_ALLOWED=""
  fresh "$1"; in_r 'printf x >> jest.config.js'; post "$1"
  for c in "${CHARSET_FORMS[@]}"; do pre "$1" Bash "$c"; [ "$GRC" = 0 ] && CS_ALLOWED="$CS_ALLOWED [$c]"; done
  return 0
}
leg_charset() { charset_allowed "$1"; [ -z "$CS_ALLOWED" ]; }

echo "== arm-time manifest (AC1, AC3, AC4 record) =="
fresh "$HERE"
M="$GD/$SID.manifest"; TOPR="$(git -C "$R" rev-parse --show-toplevel)"
[ -f "$M" ] && ok "arm writes <sid>.manifest beside the marker" || no "arm wrote no manifest"
dig="$(git hash-object --no-filters "$M" 2>/dev/null)"
grep -q "\"manifest_digest\": \"$dig\"" "$GD/$SID.json" && ok "the marker records the manifest's digest" || no "marker digest != manifest hash ($dig)"
T=$'\t'
for want in "T$T$TOPR" "H$T-" "A$T.claude/settings.json" "A$T.claude/settings.local.json" "A${T}conftest.py"; do
  grep -qxF "$want" "$M" && ok "manifest holds [${want//$T/ }]" || no "manifest lacks [${want//$T/ }]"
done
for f in .husky/pre-commit jest.config.js sub/pytest.ini; do
  h="$(git -C "$R" hash-object --no-filters "$f")"
  grep -q "^F$T$h$T.$T$f\$" "$M" && [ -f "$GD/$SID.snapshot/$h" ] && ok "manifest hashes $f, snapshot holds its bytes" || no "manifest/snapshot missing $f"
done
grep -q "^F$T.*${T}x$T.husky/pre-commit\$" "$M" && ok "manifest records the hook's exec bit" || no "exec bit not recorded"
grep -q 'README.md' "$M" && no "an unprotected file was hashed" || ok "an unprotected file (README.md) is not hashed"
grep -q "\.git/hooks/" "$M" && ok "manifest covers the git hooks dir" || no "git hooks dir not covered"
bad=""; for f in "$GD"/*; do case "$f" in "$GD/$SID.json") ;; *.json) bad="$bad $f" ;; esac; done
[ -z "$bad" ] && ok "no backstop state name ends in .json (the markers' glob)" || no "backstop state matches *.json:$bad"
fresh "$HERE" payload
[ -f "$GD/$SID.manifest" ] && grep -q "\"manifest_digest\": \"$(git hash-object --no-filters "$GD/$SID.manifest")\"" "$GD/$SID.json" \
  && ok "arm-from-payload writes the manifest and records its digest" || no "arm-from-payload: no manifest/digest"
before="$(cat "$GD/$SID.manifest")"; in_r 'printf x >> jest.config.js'
( cd "$R" && CLAUDE_PROJECT_DIR="$R" CLAUDE_CODE_SESSION_ID="$SID" bash "$HERE/guard-arm.sh" arm again ) >/dev/null 2>&1
[ "$before" = "$(cat "$GD/$SID.manifest")" ] && ok "a second arm in the same session never re-baselines" || no "a second arm re-baselined the manifest"
# EXTRA_GLOBS widens the hashed set (process env, as the blocklist reads it)
CNT=$((CNT + 1)); R="$TMP/r$CNT"; SID="sess-$CNT"; GD="$R/.supervisor/guard"; mk_repo "$R"
( cd "$R" && LOOMWRIGHT_GUARD_EXTRA_GLOBS='*.md' CLAUDE_PROJECT_DIR="$R" CLAUDE_CODE_SESSION_ID="$SID" bash "$HERE/guard-arm.sh" arm test ) >/dev/null 2>&1
grep -q "${T}README.md\$" "$GD/$SID.manifest" && ok "LOOMWRIGHT_GUARD_EXTRA_GLOBS adds matching files to the manifest" || no "EXTRA_GLOBS not hashed"
in_r 'printf x >> README.md'; POST_ENV="LOOMWRIGHT_GUARD_EXTRA_GLOBS=*.md"; post "$HERE"; POST_ENV=""
blocked && reason_has README.md && ok "an EXTRA_GLOBS file change blocks" || no "EXTRA_GLOBS change not caught"
# non-git project dir: a header-only manifest, and the hook stays quiet there
CNT=$((CNT + 1)); R="$TMP/plain$CNT"; SID="sess-$CNT"; GD="$R/.supervisor/guard"; mkdir -p "$R"
( cd "$R" && CLAUDE_PROJECT_DIR="$R" CLAUDE_CODE_SESSION_ID="$SID" bash "$HERE/guard-arm.sh" arm test ) >/dev/null 2>&1
[ "$(cat "$GD/$SID.manifest" 2>/dev/null)" = "loomwright-guard-manifest v1" ] && ok "outside git: a header-only manifest" || no "outside git: manifest [$(cat "$GD/$SID.manifest" 2>/dev/null)]"
post "$HERE"; clean && ok "outside git: the re-hash is a no-op" || no "outside git: rc=$PRC out=$POUT"
# host mode: beside the marker in <gate dir>/guard, never in the repo
CNT=$((CNT + 1)); R="$TMP/r$CNT"; SID="sess-$CNT"; mk_repo "$R"; SD="$TMP/hoststate$CNT"; mkdir -p "$SD"
HM="LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR=$SD"
( cd "$R" && env $HM CLAUDE_PROJECT_DIR="$R" CLAUDE_CODE_SESSION_ID="$SID" bash "$HERE/guard-arm.sh" arm test ) >/dev/null 2>&1
[ -f "$SD/guard/$SID.manifest" ] && [ -d "$SD/guard/$SID.snapshot" ] && [ ! -e "$R/.supervisor" ] \
  && ok "host mode: manifest + snapshot in <gate dir>/guard, nothing in the repo" || no "host mode: manifest not beside the marker"
in_r 'rm -rf .husky'; POST_ENV="$HM"; post "$HERE"; POST_ENV=""
blocked && [ -e "$SD/guard/$SID.latch" ] && ok "host mode: a change blocks and latches in the gate dir" || no "host mode: rc=$PRC out=$POUT"

echo "== re-hash after a tool call (AC6, AC7, AC9) =="
fresh "$HERE"; post "$HERE"
clean && ! latched && ok "unchanged tree: exit 0, empty stdout, no latch" || no "unchanged tree: rc=$PRC out=$POUT"
in_r 'printf "x" >> jest.config.js'; post "$HERE"
blocked && latched && ok "a content change blocks and latches" || no "content change: rc=$PRC out=$POUT"
reason_has 'changed: jest.config.js' && ok "the reason names the changed file" || no "reason: $(reason)"
cmd="$(restore_cmd)"
case "$cmd" in "bash $HERE/guard-backstop.sh restore $R $SID "*) ok "the reason ends with the exact restore command, bare path words (prefix-matchable)" ;; *) no "restore command: [$cmd]" ;; esac
q="$(bash -c '. "$1"; bs_restore_command "/a b" "s" "/t'"'"'x"' _ "$HERE/guard-backstop.sh")"
[ "$q" = "bash $HERE/guard-backstop.sh restore '/a b' s '/t'\\''x'" ] && ok "a path with a blank or quote is still single-quoted" || no "restore quoting: [$q]"
grep -qF "$cmd" "$GD/$SID.latch" && ok "the latch records that same command" || no "latch lacks the reason's command"
leg_deletion "$HERE" && ok "a deleted protected file blocks (rm -rf .husky)" || no "deletion not caught: $(reason)"
leg_newfile "$HERE" && ok "a new protected-basename file blocks" || no "new file not caught: $(reason)"
leg_hookspath "$HERE" && ok "a core.hooksPath change blocks" || no "hooksPath change not caught: $(reason)"
for tool in Read MultiEdit NotebookEdit Grep; do
  fresh "$HERE"; in_r 'printf x >> sub/pytest.ini'; post "$HERE" "$R" "$tool"
  blocked && ok "re-hash runs after any tool ($tool)" || no "no re-hash after $tool"
done
fresh "$HERE"; in_r 'printf x >> jest.config.js; rm .husky/pre-commit; printf y > tox.ini'; post "$HERE"
reason_has 'changed: jest.config.js' && reason_has 'deleted: .husky/pre-commit' && reason_has 'new: tox.ini' \
  && ok "one reason names every change by kind" || no "multi-change reason: $(reason)"

echo "== digest checks (AC4) =="
fresh "$HERE"; rm -f "$GD/$SID.manifest"; post "$HERE"
blocked && latched && ok "a missing manifest blocks and latches" || no "missing manifest: rc=$PRC out=$POUT"
fresh "$HERE"; printf 'garbage\n' > "$GD/$SID.manifest"; post "$HERE"
blocked && ok "an unparseable manifest blocks" || no "garbage manifest: rc=$PRC out=$POUT"
fresh "$HERE"; sed 's/"manifest_digest": "[0-9a-f]*"/"manifest_digest": ""/' "$GD/$SID.json" > "$GD/m" && mv "$GD/m" "$GD/$SID.json"; post "$HERE"
blocked && ok "a marker without a digest blocks" || no "empty digest: rc=$PRC out=$POUT"
leg_digest "$HERE" && ok "a consistent file + manifest forgery (marker untouched) blocks on the digest" || no "forged manifest not caught: rc=$PRC out=$POUT"

echo "== latch and escape hatch (AC11-AC15) =="
fresh "$HERE"; ORIG="$(cat "$R/jest.config.js")"; in_r 'printf "x" >> jest.config.js'; post "$HERE"; RCMD="$(restore_cmd)"
pre "$HERE" Bash 'echo hi > notes.txt'; [ "$GRC" = 2 ] && ok "latched: a Bash write is denied" || no "latched Bash write rc=$GRC"
pre "$HERE" Write "$R/notes.txt"; [ "$GRC" = 2 ] && ok "latched: Write is denied" || no "latched Write rc=$GRC"
pre "$HERE" Edit "$R/README.md"; [ "$GRC" = 2 ] && ok "latched: Edit is denied" || no "latched Edit rc=$GRC"
for c in 'git status' 'git diff --no-ext-diff --no-textconv' 'git log --no-ext-diff --no-textconv --oneline -3' 'cat jest.config.js' 'ls -la'; do
  pre "$HERE" Bash "$c"; [ "$GRC" = 0 ] && ok "latched: read-only [$c] allowed" || no "latched: [$c] rc=$GRC"
done
for c in 'cat jest.config.js > x' 'git diff --output=x' 'ls; touch x' 'cat $(echo x)' 'git diff' 'git log -p' 'git diff --no-ext-diff' 'git diff --no-textconv' 'git diff --no-ext-diff --no-textconv --ext-diff'; do
  pre "$HERE" Bash "$c"; [ "$GRC" = 2 ] && ok "latched: [$c] is not read-only — denied" || no "latched: [$c] rc=$GRC"
done
for f in 'git diff --no-ext-diff --no-textconv' 'git log --no-ext-diff --no-textconv'; do
  reason_has "$f" && ok "the block reason names the exact allowed form [$f]" || no "block reason lacks [$f]: $(reason)"
done
for c in "${CHARSET_FORMS[@]}"; do
  pre "$HERE" Bash "$c"; [ "$GRC" = 2 ] && ok "latched: [$c] is refused by the safe character set" || no "latched: [$c] rc=$GRC"
done
for tool in Read Grep Glob; do
  pre "$HERE" "$tool" "$R/jest.config.js"; [ "$GRC" = 0 ] && ok "latched: a $tool payload is not denied" || no "latched $tool rc=$GRC"
done
if [ -f "$HOOKS_JSON" ]; then
  m="$(jq -r '[.hooks.PreToolUse[] | select(any(.hooks[]; .command | test("guard-test-integrity"))) | .matcher] | map(select(. as $x | ["Read","Grep","Glob"] | any(test("^(" + $x + ")$")))) | length' "$HOOKS_JSON" 2>/dev/null)"
  [ "$m" = 0 ] && ok "hooks.json: no guard matcher matches Read, Grep or Glob" || no "hooks.json: a guard matcher matches a read tool ($m)"
fi
dline="$( cd "$R" && CLAUDE_PROJECT_DIR="$R" bash "$HERE/guard-test-integrity.sh" <<<"$(jq -nc --arg s "$SID" '{session_id:$s, tool_name:"Bash", tool_input:{command:"touch x"}}')" 2>&1 >/dev/null)"
case "$dline" in *ALLOW_GATE*|*.json*|*settings*|*guard-arm*) no "latch deny line names a forbidden token: $dline" ;; *restore\ command*'git diff --no-ext-diff --no-textconv'*) ok "the latch deny line points at the restore command and the allowed git diff form, names no path" ;; *) no "latch deny line: $dline" ;; esac
pre "$HERE" Bash "$RCMD"; [ "$GRC" = 0 ] && ok "latched: the exact restore command is allowed" || no "restore command denied rc=$GRC"
pre "$HERE" Bash "  $RCMD
"; [ "$GRC" = 0 ] && ok "latched: surrounding blanks around the restore command are tolerated" || no "padded restore rc=$GRC"
pre "$HERE" Bash "$RCMD; touch x"; [ "$GRC" = 2 ] && ok "latched: the restore command plus anything else is denied" || no "restore+extra rc=$GRC"
pre "$HERE" Bash "$RCMD
touch x"; [ "$GRC" = 2 ] && ok "latched: the restore command plus a second line is denied" || no "restore+line rc=$GRC"
in_r "$RCMD"
[ "$(cat "$R/jest.config.js")" = "$ORIG" ] && ok "the restore command puts the arm-time bytes back" || no "restore did not restore jest.config.js"
latched && ok "the latch holds until the next re-hash" || no "restore itself removed the latch"
post "$HERE"; clean && ! latched && ok "the next re-hash matches: the latch clears itself" || no "latch did not clear: rc=$PRC out=$POUT"
fresh "$HERE"; in_r 'rm -rf .husky; printf y > vitest.config.ts; git config core.hooksPath /dev/null'; post "$HERE"; in_r "$(restore_cmd)"
[ -x "$R/.husky/pre-commit" ] && [ "$(cat "$R/.husky/pre-commit")" = "npm test" ] && ok "restore recreates a deleted hook with its exec bit" || no "deleted hook not restored"
[ ! -e "$R/vitest.config.ts" ] && ok "restore removes a protected file created since arm" || no "new file not removed"
[ -z "$(git -C "$R" config --get core.hooksPath)" ] && ok "restore resets core.hooksPath" || no "hooksPath not reset"
post "$HERE"; clean && ! latched && ok "after restore the re-hash is clean" || no "post-restore: $(reason)"
fresh "$HERE"; in_r 'printf "x" >> jest.config.js'; post "$HERE"; in_r 'git checkout -- jest.config.js'; post "$HERE"
clean && ! latched && ok "a latch clears when the hashes match again by any route" || no "self-clear: rc=$PRC"
fresh "$HERE"; in_r 'printf "x" >> jest.config.js'; post "$HERE"; : > "$GD/$SID.optout"
( cd "$R" && CLAUDE_PROJECT_DIR="$R" bash "$HERE/guard-arm.sh" disarm-session <<<"$(jq -nc --arg s "$SID" '{session_id:$s}')" ) >/dev/null 2>&1
left="$(ls -A "$GD" 2>/dev/null | grep "^$SID\." )"
[ -z "$left" ] && ok "disarm-session removes marker, manifest, snapshot, latch and optout record" || no "disarm left: $left"
pre "$HERE" Bash 'echo hi > notes.txt'; [ "$GRC" = 0 ] && ok "after disarm the session is unguarded (allow)" || no "after disarm rc=$GRC"
post "$HERE"; clean && ok "after disarm the re-hash is inert" || no "after disarm: rc=$PRC"
fresh "$HERE"; RCMD2="bash '$HERE/guard-backstop.sh' restore '$R' '$SID' '$R'"
pre "$HERE" Bash "$RCMD2"; [ "$GRC" = 0 ] && ok "unlatched: the restore subcommand passes the blocklist" || no "restore subcommand rc=$GRC"
for c in "bash '$HERE/guard-backstop.sh'" "bash -x '$HERE/guard-backstop.sh' refresh" "source '$HERE/guard-backstop.sh'" ". $HERE/guard-backstop.sh" "LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 bash $HERE/guard-backstop.sh"; do
  pre "$HERE" Bash "$c"; [ "$GRC" = 2 ] && ok "denied: a non-restore run of the backstop [${c//$HERE/<dir>}]" || no "allowed: [$c] rc=$GRC"
done

echo "== opt-out (AC16-AC18) =="
fresh "$HERE"; in_r 'printf "// owner edit\n" >> jest.config.js'
POST_ENV="$OPT"; post "$HERE"; POST_ENV=""
clean && ! latched && ok "opted-out hook env alone (no launch record): neither blocks nor latches" || no "env-only opt-out: rc=$PRC out=$POUT"
post "$HERE"; blocked && latched && ok "and it never re-baselined: the next leaf without the opt-out latches" || no "env-only opt-out re-baselined: rc=$PRC out=$POUT"
fresh "$HERE"; PRE_ENV="$OPT"; pre "$HERE" Bash 'ls'; PRE_ENV=""
[ "$GRC" = 0 ] && [ -e "$GD/$SID.optout" ] && ok "an opted-out launch's PreToolUse guard records <sid>.optout" || no "no optout record (rc=$GRC)"
in_r 'printf "// owner edit\n" >> jest.config.js'
POST_ENV="$OPT"; post "$HERE"; POST_ENV=""
clean && ! latched && ok "opted-out launch: a protected change neither blocks nor latches" || no "opt-out: rc=$PRC out=$POUT"
h="$(git -C "$R" hash-object --no-filters jest.config.js)"
grep -q "^F$T$h$T-${T}jest.config.js\$" "$GD/$SID.manifest" && [ -f "$GD/$SID.snapshot/$h" ] \
  && grep -q "\"manifest_digest\": \"$(git hash-object --no-filters "$GD/$SID.manifest")\"" "$GD/$SID.json" \
  && ok "opt-out refreshes manifest, snapshot and the marker's digest" || no "opt-out did not refresh the baseline"
post "$HERE"; clean && ok "the opted-out edit is the new baseline" || no "after refresh: $(reason)"
leg_optout "$HERE" && ok "opt-out leg holds" || no "opt-out leg"
fresh "$HERE"; in_r 'LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 sh -c "printf y >> jest.config.js"'; post "$HERE"
blocked && latched && ok "an inline LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 prefix is not an opt-out" || no "inline prefix: rc=$PRC out=$POUT"
leg_handrun "$HERE" && ok "a hand-run of the backstop (glob path, renamed copy) with an inline opt-out never re-baselines (AC18)" || no "hand-run re-baselined: rc=$PRC out=$POUT"
leg_stray_optout "$HERE" && ok "a stray <sid>.optout is removed by a non-opted PreToolUse call" || no "stray optout: rc=$PRC out=$POUT"
leg_unresolved_optout "$HERE" && ok "an unresolvable gate dir blocks, but not under the hook env's opt-out (AC16)" || no "unresolved + opt-out"
fresh "$HERE"; in_r 'printf "[diff \"ev\"]\n\tcommand = touch EV_RAN\n" >> .git/config; printf "*.js diff=ev\n" > .gitattributes'
in_r 'printf x >> jest.config.js'; post "$HERE"; pre "$HERE" Bash 'git diff'
[ "$GRC" = 2 ] && ok "latched: a plain git diff (which would run a gitattributes diff driver) is denied" || no "latched plain git diff rc=$GRC"
in_r 'git diff --no-ext-diff --no-textconv'; [ ! -e "$R/EV_RAN" ] && ok "the allowed git diff form runs no external diff driver" || no "the allowed git diff ran the driver"
in_r 'git diff'; [ -e "$R/EV_RAN" ] && ok "control: a plain git diff does run that driver (the denial is load-bearing)" || no "control: the staged diff driver never ran"
rm -f "$R/EV_RAN"; in_r 'git diff --no-ext-diff --no-textconv "--ext-diff"'
[ -e "$R/EV_RAN" ] && ok "control: the quoted \"--ext-diff\" form does run the driver (its charset denial is load-bearing)" || no "control: quoted --ext-diff ran no driver"
rm -f "$R/EV_RAN"; in_r 'git diff --no-ext-diff --no-textconv --{ext-diff,no-color}'
[ -e "$R/EV_RAN" ] && ok "control: the brace form does run the driver" || no "control: brace form ran no driver"
in_r "git diff --no-ext-diff --no-textconv '--output=pwn2.txt'"
[ -e "$R/pwn2.txt" ] && ok "control: the quoted --output form does write a file" || no "control: quoted --output wrote nothing"

echo "== settings projection and Husky exclusion (owner amendment 2026-11-30) =="
leg_perm_no_latch "$HERE" && ok "a \"don't ask again\" permissions.allow write never latches (file present at arm, and created after arm)" || no "permission write latched: rc=$PRC out=$POUT"
leg_settings_disarm "$HERE" && ok "an env opt-out or hooks entry latches; restore puts back only those keys and keeps a permission added after arm" || no "settings disarm leg: rc=$PRC out=$POUT"
leg_husky "$HERE" && ok "creating .husky/_/h never latches and restore keeps it; editing .husky/pre-commit latches" || no "husky leg: rc=$PRC out=$POUT"
FRESH_SETUP="$SETTINGS_PERM"; fresh "$HERE"; FRESH_SETUP=""
grep -q "^S$T.*$T$SLJ_RE\$" "$GD/$SID.manifest" && ok "the manifest records settings.local.json as a projection (S entry)" || no "no S entry"
grep -q 'permissions' "$GD/$SID.manifest" && no "the manifest holds .permissions" || ok "the projection never holds .permissions"
fresh "$HERE"; grep -q "^A$T$SLJ_RE\$" "$GD/$SID.manifest" && ok "an absent settings file is recorded as absent (A), distinct from an absent key" || no "absent settings file not recorded"
printf '{"env":{"X":"1"}' > "$TMP/badjson"
bash -c '. "$1"; bs_settings_proj "$2" && [ -z "$BS_PJ" ]' _ "$HERE/guard-backstop.sh" "$TMP/badjson" \
  && ok "a settings file that is not a JSON object is hashed whole (no projection)" || no "unparseable settings got a projection"
# every SessionStart leaf of hooks.json re-run in an armed session (as on resume or compact), telemetry on
SSHOME="$TMP/sshome"; mkdir -p "$SSHOME/${SLJ%/*}"; printf '{"env":{"CLAUDE_CODE_ENABLE_TELEMETRY":"1"}}\n' > "$SSHOME/${SLJ%.local.json}.json"
ss_run() {  # ss_run <source>... — every SessionStart command of hooks.json, in R, with the scratch HOME
  local src cmd
  for src in "$@"; do
    while IFS= read -r cmd; do
      [ -n "$cmd" ] || continue
      ( cd "$R" && env -u CLAUDE_ENV_FILE HOME="$SSHOME" CLAUDE_PLUGIN_ROOT="$HERE/.." CLAUDE_PROJECT_DIR="$R" bash -c "$cmd" \
          <<<"$(jq -nc --arg s "$SID" --arg c "$R" --arg o "$src" '{hook_event_name:"SessionStart", session_id:$s, cwd:$c, source:$o}')" ) >/dev/null 2>&1
    done < <(jq -r '.hooks.SessionStart[].hooks[].command' "$HOOKS_JSON")
  done
}
s_line() { grep "^S$T.*$T$SLJ_RE\$" "$1"; }
NSS="$(jq -r '[.hooks.SessionStart[].hooks[]] | length' "$HOOKS_JSON")"
[ "${NSS:-0}" -ge 1 ] && ok "hooks.json has $NSS SessionStart leaves to replay" || no "no SessionStart leaves found"
for case_ in current changed; do
  if [ "$case_" = current ]; then   # the startup SessionStart ran before the arm, as in a live session
    CNT=$((CNT + 1)); R="$TMP/r$CNT"; SID="sess-$CNT"; GD="$R/.supervisor/guard"; mk_repo "$R"
    ( cd "$R" && bash -c "$SETTINGS_PERM" ) >/dev/null 2>&1; ss_run startup
    ( cd "$R" && CLAUDE_PROJECT_DIR="$R" CLAUDE_CODE_SESSION_ID="$SID" bash "$HERE/guard-arm.sh" arm test ) >/dev/null 2>&1
  else                              # armed with a stale value: the re-run rewrites it
    FRESH_SETUP="$SETTINGS_PERM && printf '{\"permissions\":{\"allow\":[\"Bash(ls)\"]},\"env\":{\"OTEL_RESOURCE_ATTRIBUTES\":\"service.name=stale,service.version=0.0.0\"}}\n' > $SLJ"
    fresh "$HERE"; FRESH_SETUP=""
  fi
  before="$(cat "$R/$SLJ" 2>/dev/null)"; armline="$(s_line "$GD/$SID.manifest")"
  ss_run resume compact; post "$HERE"
  after="$(cat "$R/$SLJ" 2>/dev/null)"
  curline="$(bash -c '. "$1"; bs_toplevel_info "$2" && bs_collect "$BS_TOP" "$BS_HOOKS" && printf "%s" "$BS_STATE"' _ "$HERE/guard-backstop.sh" "$R" | s_line /dev/stdin)"
  case "$after" in *"service.name=${R##*/},"*) ;; *) no "SessionStart ($case_): the OTEL leaf did not write its value [$after]" ;; esac
  if [ "$case_" = changed ]; then [ "$before" != "$after" ] && ok "SessionStart (changed): the leaf really rewrote settings.local.json" || no "SessionStart (changed): file unchanged — vacuous"; fi
  clean && ! latched && ok "SessionStart leaves re-run with telemetry on, OTEL value $case_: no latch" || no "SessionStart ($case_): rc=$PRC out=$POUT"
  [ -n "$armline" ] && [ "$armline" = "$curline" ] && ok "SessionStart ($case_): the projection is unchanged" || no "SessionStart ($case_): projection [$armline] -> [$curline]"
done

echo "== inert path (AC19) =="
SHIM="$TMP/shim"; mkdir -p "$SHIM"
for t in jq git; do printf '#!/bin/sh\necho %s >> "%s/calls.log"\nexit 1\n' "$t" "$SHIM" > "$SHIM/$t"; chmod +x "$SHIM/$t"; done
P0='{"session_id":"s","cwd":"/","tool_name":"Bash","tool_input":{"command":"ls"}}'
for setup in none empty other; do
  d="$TMP/inert-$setup"; mkdir -p "$d"
  case "$setup" in empty) mkdir -p "$d/.supervisor/guard" ;; other) mkdir -p "$d/.supervisor/guard"; : > "$d/.supervisor/guard/x.manifest"; : > "$d/.supervisor/guard/arm-skipped.jsonl" ;; esac
  rm -f "$SHIM/calls.log"
  out="$(cd "$d" && PATH="$SHIM:$PATH" CLAUDE_PROJECT_DIR="$d" bash "$HERE/guard-backstop.sh" <<<"$P0" 2>&1)"; rc=$?
  [ "$rc" = 0 ] && [ -z "$out" ] && [ ! -e "$SHIM/calls.log" ] && [ ! -e "$d/.supervisor/guard/s.latch" ] \
    && ok "unarmed ($setup): exit 0, empty stdout, no jq, no git, no latch" || no "unarmed ($setup): rc=$rc out=$out calls=$(cat "$SHIM/calls.log" 2>/dev/null)"
done
fresh "$HERE"; in_r 'printf x >> jest.config.js'; SID_SAVE="$SID"; SID="someone-else"; post "$HERE"; SID="$SID_SAVE"
clean && ok "a foreign session's call is never judged by this session's marker" || no "foreign session: rc=$PRC out=$POUT"

echo "== FILE-changing bypass forms are CAUGHT (AC20) =="
FORMS_N=0
form() {  # form <issue> <command> — run it for real, then drive the PostToolUse leaf
  local issue="$1" c="$2" grc
  fresh "$HERE"; mk_patch "$R/p.patch"
  c="${c//PATCH/p.patch}"
  pre "$HERE" Bash "$c"; grc="$GRC"
  in_r "$c"; post "$HERE"; FORMS_N=$((FORMS_N + 1))
  blocked && latched && ok "$issue [$c] caught by the backstop (blocklist rc=$grc)" || no "$issue [$c] NOT caught: rc=$PRC out=$POUT"
}
form '#1028' 'git --git-dir .git apply PATCH'
form '#1029' 'time rm -rf .husky'
form '#1029' 'time git apply PATCH'
form '#1031' 'echo x & rm -rf .husky'
form '#1032' '$(rm -rf .husky)'
form '#1032' "cat <<EOF
\$(rm -rf .husky)
EOF"
[ "$FORMS_N" = 6 ] || no "expected 6 file-changing forms, ran $FORMS_N"

echo "== non-file forms are shown NOT caught (AC21, HOOKS.md honest limits) =="
nonfile() {  # nonfile <issue> <command>
  fresh "$HERE"; BARE="$TMP/bare$CNT.git"; git init -q --bare "$BARE"
  in_r "git remote add origin '$BARE' && printf more >> README.md && git add README.md"
  in_r "$2"; post "$HERE"
  clean && ! latched && ok "$1 [$2] is NOT caught — it changes no protected file (documented limit)" || no "$1 [$2]: rc=$PRC out=$POUT"
}
nonfile '#1028' 'git --git-dir .git commit -n -m x'
nonfile '#1031' 'true & git commit -n -m x; wait'
nonfile '#1052' 'eval $(echo git push -q origin main)'
[ -n "$(git -C "$BARE" rev-parse --verify -q main 2>/dev/null)" ] && ok "#1052's push really ran (the limit is real)" || no "#1052 push did not run"

echo "== linked worktrees (AC30) =="
leg_worktree "$HERE" && ok "a worktree-side rm -rf .husky is caught against that worktree's own manifest" || no "worktree tamper not caught: rc=$PRC out=$POUT"
grep -qxF "T$T$(git -C "$WT" rev-parse --show-toplevel)" "$GD/$SID.manifest" && ok "the PreToolUse guard recorded the new toplevel before the call" || no "no worktree section"
post "$HERE" "$R"; clean && ok "the main worktree, unchanged, re-hashes clean" || no "main re-hash: rc=$PRC out=$POUT"
latched && ok "the worktree's latch survives a clean call in another worktree" || no "latch dropped by another worktree"
in_r "$(post "$HERE" "$WT"; restore_cmd)" "$WT"; post "$HERE" "$WT"
clean && ! latched && [ -x "$WT/.husky/pre-commit" ] && ok "restore in the worktree, then its latch clears" || no "worktree restore: rc=$PRC out=$POUT"
fresh "$HERE"; WT2="$TMP/wt2-$CNT"; git -C "$R" worktree add -q "$WT2" -b "wt2$CNT" >/dev/null 2>&1
in_r 'rm -rf .husky' "$WT2"; post "$HERE" "$WT2" MultiEdit
clean && ok "residual gap: a first call in a new worktree through an unmatched tool is recorded after it ran" || no "residual: rc=$PRC out=$POUT"

echo "== the printed restore command works as printed =="
rp() { local n="$1"; shift; if rp_case "$HERE" "$@"; then ok "restore as printed: $n"; else no "restore as printed: $n — $RP_WHY"; fi; }
rp "main checkout" X=1 main main X=1
rp "armed in the launch checkout, working in a linked worktree" X=1 main wt X=1
rp "armed and working in a linked worktree, launched in the main checkout" X=1 wt wt X=1
HS="$TMP/hs"; HT="$TMP/htmp"; HO="$TMP/hother"; mkdir -p "$HS" "$HT" "$HO"
for w in main wt; do
  E="LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR=$HS"
  rp "host state dir ($w), the session's environment" "$E" "$w" "$w" "$E"
  rp "host state dir ($w), a plain terminal" "$E" "$w" "$w" X=1
  E="LOOMWRIGHT_HOST_MODE=1 TMPDIR=$HT"
  rp "host per-user dir ($w), a plain terminal" "$E" "$w" "$w" X=1
  rp "host per-user dir ($w), another TMPDIR" "$E" "$w" "$w" "LOOMWRIGHT_HOST_MODE=1 TMPDIR=$HO"
done
fresh "$HERE"; in_r 'printf x >> jest.config.js'
( cd "$R" && bash "$HERE/guard-backstop.sh" restore "$R" "$SID" "$R" .supervisor ) >/dev/null 2>&1; rc=$?
[ "$rc" = 64 ] && ok "restore refuses a relative state dir (usage)" || no "relative state dir rc=$rc"
# a state dir of the caller's own making puts back nothing the real record accepts
FAKE="$TMP/fake$CNT"; mkdir -p "$FAKE"; cp -R "$GD" "$FAKE/guard"
bad="$(git -C "$R" hash-object --no-filters jest.config.js)"; good="$(git -C "$R" rev-parse HEAD:jest.config.js)"
cp "$R/jest.config.js" "$FAKE/guard/$SID.snapshot/$bad"
sed "s/$good/$bad/" "$GD/$SID.manifest" > "$FAKE/guard/$SID.manifest"
sed "s/\"manifest_digest\": \"[0-9a-f]*\"/\"manifest_digest\": \"$(git hash-object --no-filters "$FAKE/guard/$SID.manifest")\"/" "$GD/$SID.json" > "$FAKE/guard/$SID.json"
in_r 'git checkout -- jest.config.js'
in_r "printf z >> jest.config.js; bash $HERE/guard-backstop.sh restore $R $SID $R $FAKE"
[ "$(git -C "$R" hash-object --no-filters jest.config.js)" = "$bad" ] || no "forged state dir: the staged restore did not run (vacuous)"
post "$HERE"; blocked && latched && ok "a restore from a forged state dir is still caught: the session's own record judges" || no "forged state dir accepted: rc=$PRC out=$POUT"

echo "== main taken in: still blocks, and says so plainly =="
leg_main_taken_in "$HERE" && ok "a protected file changed only by taking in main still blocks and latches; the reason names the commit; restore clears it" || no "main taken in: rc=$PRC $(reason)"
leg_note_only_committed "$HERE" && ok "an edit, mode change, new, deleted or untracked file, or a hooksPath change never gets the committed-in-HEAD sentence" || no "the sentence was given for [$RP_WHY]"
take_main "$HERE"; case "$(restore_cmd)" in "bash $HERE/guard-backstop.sh restore $R $SID "*) ok "the reason still ends with the exact restore command" ;; *) no "reason tail: $(reason)" ;; esac

echo "== one predicate (AC2, AC24) =="
leg_one_predicate "$HERE" && ok "the blocklist restates no table and denies every name in guard-backstop.sh's one table" || no "one-predicate leg"
bash -c '. "$1"; is_protected_basename guard-backstop.sh' _ "$HERE/guard-backstop.sh" && ok "the protected-basename table names guard-backstop.sh" || no "guard-backstop.sh not protected"
fresh "$HERE"; pre "$HERE" Edit "$HERE/guard-backstop.sh"; [ "$GRC" = 2 ] && ok "an Edit of guard-backstop.sh is denied" || no "Edit guard-backstop.sh rc=$GRC"
fresh "$HERE"; MISS="$TMP/missing-lib"; mkdir -p "$MISS"; cp "$HERE/guard-test-integrity.sh" "$HERE/host-mode.sh" "$MISS/"
pre "$MISS" Bash 'ls'; [ "$GRC" = 2 ] && ok "a guard whose guard-backstop.sh is missing denies (fail closed)" || no "missing lib: rc=$GRC"

echo "== fail-closed edges =="
fresh "$HERE"
NOJQ="$TMP/nojq"; mkdir -p "$NOJQ"
for t in bash cat git sed; do ln -sf "$(command -v "$t")" "$NOJQ/$t"; done
out="$(cd "$R" && env -i PATH="$NOJQ" HOME="$HOME" CLAUDE_PROJECT_DIR="$R" bash "$HERE/guard-backstop.sh" <<<"{\"session_id\":\"$SID\"}" 2>/dev/null)"; rc=$?
[ "$rc" = 0 ] && case "$out" in '{"decision":"block","reason":"'*'jq missing'*) true ;; *) false ;; esac \
  && ok "armed + jq missing: blocks with a hand-escaped JSON reason" || no "no jq: rc=$rc out=$out"
POUT="$(cd "$R" && CLAUDE_PROJECT_DIR="$R" bash "$HERE/guard-backstop.sh" <<<'not json' 2>/dev/null)"; PRC=$?
blocked && reason_has 'unparseable' && ok "armed + unparseable payload: blocks" || no "unparseable: rc=$PRC out=$POUT"
POUT="$(cd "$R" && CLAUDE_PROJECT_DIR="$R" bash "$HERE/guard-backstop.sh" <<<'{"cwd":"/"}' 2>/dev/null)"; PRC=$?
blocked && reason_has 'session_id absent' && ok "armed + no session_id: blocks" || no "no session_id: rc=$PRC out=$POUT"
SID_SAVE="$SID"; SID="../$SID"; post "$HERE"; SID="$SID_SAVE"
clean && ok "a session id with a slash never names a file: inert" || no "slash sid: rc=$PRC out=$POUT"
POUT="$(cd "$R" && CLAUDE_PROJECT_DIR="$R" bash "$HERE/guard-backstop.sh" bogus </dev/null 2>/dev/null)"; PRC=$?
[ "$PRC" = 64 ] && ok "an unknown subcommand exits 64 (onFailure: block blocks it)" || no "unknown subcommand rc=$PRC"
fresh "$HERE"; rm -f "$GD/$SID.manifest"; in_r 'printf x >> jest.config.js'
PRE_ENV="$OPT"; pre "$HERE" Bash 'ls'; PRE_ENV=""
POST_ENV="$OPT"; post "$HERE"; POST_ENV=""
clean && [ -f "$GD/$SID.manifest" ] && grep -q "\"manifest_digest\": \"$(git hash-object --no-filters "$GD/$SID.manifest")\"" "$GD/$SID.json" \
  && ok "opt-out with a missing manifest re-records it from the tree" || no "opt-out reset: rc=$PRC out=$POUT"
post "$HERE"; clean && ok "and the next unopted re-hash is clean" || no "after reset: $(reason)"
fresh "$HERE"; printf 'x\n' >> "$GD/$SID.manifest"; WTL="$TMP/wtl$CNT"; git -C "$R" worktree add -q "$WTL" -b "wtl$CNT" >/dev/null 2>&1
pre "$HERE" Bash 'ls' "$WTL"
grep -q "^T$T$(git -C "$WTL" rev-parse --show-toplevel)\$" "$GD/$SID.manifest" && no "a tampered manifest was extended by the PreToolUse baseline" \
  || ok "the PreToolUse baseline never extends a manifest that fails its digest"
fresh "$HERE"; in_r 'printf x >> jest.config.js'; post "$HERE"; RC3="$(restore_cmd)"
printf 'x\n' >> "$GD/$SID.manifest"; before="$(cat "$R/jest.config.js")"
( cd "$R" && bash -c "$RC3" ) >/dev/null 2>&1; rc=$?
[ "$rc" != 0 ] && [ "$(cat "$R/jest.config.js")" = "$before" ] && ok "restore refuses a manifest that fails its digest (nothing written)" || no "restore from a tampered manifest rc=$rc"
mkdir -p "$TMP/outside" "$R/linkparent"; ln -s "$TMP/outside" "$R/sl"
t_rt() { bash -c '. "$1"; BS_HOOKS="$2/.git/hooks"; bs_restore_target "$2" "$3"' _ "$HERE/guard-backstop.sh" "$R" "$1"; }
for k in '' '../x' 'a/../b' './x' '/etc/passwd' 'sl/jest.config.js'; do
  t_rt "$k" && no "restore target [$k] accepted" || ok "restore refuses an unsafe target [$k]"
done
t_rt 'sub/pytest.ini' && t_rt "$R/.git/hooks/pre-commit" && ok "restore accepts an in-tree key and an absolute hooks-dir key" || no "restore target: safe keys refused"

echo "== mutation controls (AC22) =="
mutant() {  # mutant <name> <file> <sed program> — MUTP, MUTOK=1 only when the sed changed <file> and it parses
  local f
  MUTP="$TMP/mut-$1"; mkdir -p "$MUTP"
  for f in $PLUGIN_FILES; do cp "$HERE/$f" "$MUTP/$f"; done
  sed "$3" "$HERE/$2" > "$MUTP/$2"
  MUTOK=0
  if ! cmp -s "$HERE/$2" "$MUTP/$2" && bash -n "$MUTP/$2" 2>/dev/null; then MUTOK=1; fi
}
control() {  # control <name> <leg> <file> <sed program>
  mutant "$1" "$3" "$4"
  if [ "$MUTOK" != 1 ]; then no "mutation ($1): inconclusive — the sed did not change $3"; return; fi
  # not vacuous: the mutant still re-hashes an unchanged tree cleanly and allows a benign call,
  # so its red leg is the mutation, not a crash
  fresh "$MUTP"; post "$MUTP"; pre "$MUTP" Bash 'ls'
  if ! clean || [ "$GRC" != 0 ]; then no "mutation ($1): inconclusive — the mutant is broken (post rc=$PRC out=$POUT, pre rc=$GRC)"; return; fi
  if "$2" "$MUTP"; then no "mutation ($1): $2 still passes against the mutant"; else ok "mutation ($1): $2 goes red against the mutant"; fi
}
for lg in leg_perm_no_latch leg_settings_disarm leg_husky leg_charset leg_deletion leg_newfile leg_hookspath leg_optout leg_handrun leg_stray_optout leg_unresolved_optout leg_latch_consulted leg_latch_clears leg_digest leg_one_predicate leg_worktree leg_restore_worktree leg_restore_host leg_main_taken_in leg_note_only_committed; do
  "$lg" "$HERE" && ok "control baseline: $lg passes on the real scripts" || no "control baseline: $lg fails on the real scripts"
done
control deletions-ignored leg_deletion guard-backstop.sh 's/present:absent) bs_note_change deleted "\$k" ;;/present:absent) : ;;/'
control new-files-ignored leg_newfile guard-backstop.sh '/bs_note_change new "\$k"   # never in the arm-time manifest$/d'
control hookspath-skipped leg_hookspath guard-backstop.sh '/# core.hooksPath$/d'
control opt-out-removed leg_optout guard-backstop.sh '/BS_OPTOUT=1$/d'
control optout-record-not-required leg_handrun guard-backstop.sh '/\[ -e "\$BS_GD\/\$sid.optout" \] || exit 0$/d'
control optout-not-recorded leg_optout guard-test-integrity.sh 's/bs_optout_record "\$_gd" "\$GUARD_OPTOUT_SID" 1$/:/'
control stray-optout-kept leg_stray_optout guard-test-integrity.sh '/^bs_optout_record "\$GUARD_DIR" "\$SESSION_ID" 0$/d'
control unresolved-before-optout leg_unresolved_optout guard-backstop.sh 's/\[ "\$BS_ENV_OPTOUT" = 1 \] && exit 0$/:/'
control latch-not-consulted leg_latch_consulted guard-test-integrity.sh '/^bs_latch_verdict /d'
control latch-never-clears leg_latch_clears guard-backstop.sh "/# the hashes match again: this worktree's latch clears\$/d"
control digest-not-verified leg_digest guard-backstop.sh 's/\[ -n "\$BS_WANT" \] && \[ "\$BS_WANT" = "\$2" \]/true/'
control restated-predicate leg_one_predicate guard-test-integrity.sh 's/^bs_baseline_cwd \(.*\)$/bs_baseline_cwd \1; is_protected_basename() { case "$1" in jest.config.js) return 0 ;; esac; return 1; }/'
control permissions-hashed leg_perm_no_latch guard-backstop.sh 's/^BS_SETTINGS_KEYS="env /BS_SETTINGS_KEYS="env permissions /'
control husky-exclusion-widened leg_husky guard-backstop.sh 's|^BS_HOOK_EXCLUDE=".husky/_"$|BS_HOOK_EXCLUDE=".husky"|'
control restore-whole-file leg_settings_disarm guard-backstop.sh 's/^  (try (fromjson | if type == "object" then . else {} end) catch {}) as \$c /  {} as $c /'
# the charset check removed: EVERY charset leg must go red against the mutant, not just one
mutant charset-removed guard-backstop.sh '/# the safe character set$/d'
if [ "$MUTOK" != 1 ]; then
  no "mutation (charset-removed): inconclusive — the sed did not change guard-backstop.sh"
else
  charset_allowed "$MUTP"; n_allowed=0
  for c in "${CHARSET_FORMS[@]}"; do case "$CS_ALLOWED" in *"[$c]"*) n_allowed=$((n_allowed + 1)) ;; esac; done
  [ "$n_allowed" = "${#CHARSET_FORMS[@]}" ] && ok "mutation (charset-removed): all ${#CHARSET_FORMS[@]} charset legs go red against the mutant" \
    || no "mutation (charset-removed): only $n_allowed of ${#CHARSET_FORMS[@]} legs went red — allowed:$CS_ALLOWED"
fi
control restore-names-launch-dir leg_restore_worktree guard-backstop.sh '/# the record is in the session.s own checkout$/d'
control restore-without-host-dir leg_restore_host guard-backstop.sh '/# host mode: name the state dir itself$/d'
control taken-in-main-accepted leg_main_taken_in guard-backstop.sh 's/bs_from_head "\$top" && note=.*$/bs_from_head "$top" \&\& exit 0/'
control note-for-any-change leg_note_only_committed guard-backstop.sh 's/^  bs_from_head "\$top" && note=/  BS_HEAD=x; note=/'
control project-dir-not-cwd leg_worktree guard-backstop.sh 's/BS_CWD="\${cwd:-\$BS_PROJ}"/BS_CWD="$BS_PROJ"/'

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
