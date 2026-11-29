#!/usr/bin/env bash
# test-run-root.sh — self-tests for run-root.sh, THE run-root rule (where a run's `.supervisor/` lives),
# and for the places that rely on it: loom-log-owner.sh's `loom_main_root` delegate, the `mark` line
# after every worktree-add site in agents/execute-manager.md and skills/async-orchestration/SKILL.md,
# and dispatch-pr-review.sh's fail-safe mark of its review-drain worktree.
#
# Every repo below is a scratch repo under one mktemp dir, with HOME and the git config isolated, so
# nothing here depends on the checkout the suite runs from being a primary or a linked worktree.
#
# Covers:
#   1. primary: lw_run_root prints exactly what the old first-entry anchoring block printed.
#   2. an unmarked linked worktree resolves to ITSELF, never to the primary.
#   3. `mark`: a marked worktree (and a subdir of it) resolves to the run root that created it — the
#      primary or a linked run root; a link is one hop (mark from a marked worktree writes its root).
#   4. dangling link (removed checkout, relative path, another repo, a subdir, an empty file) =>
#      return 3, nothing on stdout, exactly one `run_root_link_dangling: <R>` stderr line.
#   5. not a repo => return 1, nothing printed.
#   6. lw_repo_main: the first listed worktree, the old block's output, from any worktree.
#   7. lw_repo_run_roots: every run root once; skips a prunable (deleted) entry and a dangling entry;
#      return 4 when `git worktree list` fails inside a repo; return 1 outside one.
#   8. `mark` refusals (exit 2, named reason, no link file): primary checkout, worktree == resolved
#      root, unresolvable dir (incl. a dangling one), another repository, not a worktree, bad usage.
#   9. executed forms: resolve / repo-main / repo-run-roots / unknown subcommand.
#  10. sourcing run-root.sh has no side effects and is safe under `set -u` / `set -e`.
#  11. loom-log-owner.sh: loom_main_root delegates to lw_repo_main; a copy alone still defines
#      loom_log_owner and its loom_main_root returns 1 (callers fail safe); no restated first-entry read.
#  12. prose pin: every `git worktree add` line in the two prose surfaces is followed by its own
#      `run-root.sh" mark <same path>` line (the one-shot dep form included).
#  13. dispatch-pr-review.sh marks its drain worktree beside the audit note, fail-safe.
#  14. every state / log / ledger / identity / lock / lifecycle / pr_created writer, run from the
#      primary, an unmarked linked worktree, a worker worktree marked from each, and a dangling-link
#      worktree, writes under that checkout's run root and nothing under any other checkout's
#      `.supervisor/`; a dangling link writes nothing, exits 0 (run-lock acquire: 1) and names
#      `run_root_link_dangling` on stderr.
#  15. a standalone copy without run-root.sh: the strict writers write nothing; emit-token-ledger,
#      read-token-ledger and run-lock keep their `$PWD` fallback.
#  16. AC3 grep leg: no writer reads the first listed worktree itself or calls loom_main_root /
#      lw_repo_main, and every writer calls lw_run_root; the same for check-children-settled.sh and
#      guard-finalize-publish.sh; supervisor-next-step.sh has no first-entry read, takes its
#      finalize-children log from lw_run_root and its guard-arm identity from lw_repo_main.
#  17. check-children-settled.sh: a relative repo-shaped --log is read under the cwd's run root (a
#      marked worker worktree, a subdir); absolute as given; not a repo => cwd-relative; a dangling
#      link => unverifiable run_root_link_dangling; one mutant per branch.
#  18. AC5 static pin: under loomwright/scripts/ (test-* and fixtures/ excluded, comment-only lines
#      skipped) the ONLY first-entry read (`1s/^worktree //p`, or `worktree list --porcelain` piped
#      to `head`) is run-root.sh's one line. Mutation controls on a scratch copy of the tree: a read
#      re-inserted into meta-sync.sh (both forms), automate-helpers.d/meta.sh, and the host-mode-only
#      swaps (`_nd_main=` / `_st_main=` / worktree-audit's `main=` / `_sr_main=`) each turn it red;
#      the same read in a test-* file, a test-*.d part, fixtures/ or a comment line keeps it green.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
RR="$HERE/run-root.sh"
LLO="$HERE/loom-log-owner.sh"
DISPATCH="$HERE/dispatch-pr-review.sh"
PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS+1)); }
no() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1  expected='$2' actual='$3'"; fi; }

[ -f "$RR" ] || { echo "FATAL: $RR missing"; exit 1; }
[ -f "$DISPATCH" ] || { echo "FATAL: $DISPATCH missing"; exit 1; }
command -v git >/dev/null 2>&1 || { echo "FATAL: git required"; exit 1; }

SB="$(mktemp -d)" || exit 1
SB="$(cd "$SB" && pwd -P)"
trap 'rm -rf "$SB" 2>/dev/null || true' EXIT INT TERM

# Isolate git from the caller: no inherited repo pointers, no user/system config.
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_CEILING_DIRECTORIES
export HOME="$SB/home" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME"
g() { git -c user.name=t -c user.email=t@t.invalid -c init.defaultBranch=main -c commit.gpgsign=false "$@"; }
new_repo() { mkdir -p "$SB/$1" && g -C "$SB/$1" init -q && g -C "$SB/$1" commit -q --allow-empty -m init && printf '%s' "$SB/$1"; }
add_wt() { g -C "$1" worktree add -q -b "$3" "$2" >/dev/null 2>&1 && printf '%s' "$2"; }
gitdir() { git -C "$1" rev-parse --absolute-git-dir 2>/dev/null; }
old_block() { ( cd "$1" && git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p' ); }
# call <func> [args...] — run one run-root.sh function in a subshell; sets OUT, RC, ERR.
call() { OUT="$( ( . "$RR"; "$@" ) 2>"$SB/err" )"; RC=$?; ERR="$(cat "$SB/err")"; }
nlines() { if [ -z "$1" ]; then echo 0; else printf '%s\n' "$1" | wc -l | tr -d ' '; fi; }

P="$(new_repo primary)" || { echo "FATAL: scratch repo"; exit 1; }
W1="$(add_wt "$P" "$SB/wt1" b1)" || { echo "FATAL: worktree add"; exit 1; }
mkdir -p "$P/sub/dir" "$W1/sub"

echo "== 1. primary: byte-identical to the old first-entry anchoring =="
call lw_run_root "$P"
eq "primary: rc 0" "0" "$RC"
eq "primary: prints its own toplevel" "$P" "$OUT"
eq "primary: equals the old first-entry block" "$(old_block "$P")" "$OUT"
call lw_run_root "$P/sub/dir"
eq "primary subdir: resolves to the primary" "$P" "$OUT"
OUT="$(cd "$P/sub/dir" && ( . "$RR"; lw_run_root ))"
eq "no argument: resolves the cwd" "$P" "$OUT"
eq "PREMISE: the old block from a linked worktree read the primary" "$P" "$(old_block "$W1")"

echo "== 2. an unmarked linked worktree is its own run root =="
call lw_run_root "$W1"
eq "unmarked linked: rc 0" "0" "$RC"
eq "unmarked linked: resolves to itself, not the primary" "$W1" "$OUT"
call lw_run_root "$W1/sub"
eq "unmarked linked subdir: resolves to the worktree" "$W1" "$OUT"
eq "unmarked linked: no stderr" "" "$ERR"

echo "== 3. mark: a marked worktree resolves to the run root that created it =="
W2="$(add_wt "$P" "$SB/wt2" b2)"
mkdir -p "$W2/deep"
MO="$(cd "$P" && bash "$RR" mark "$W2" . 2>/dev/null)"; MRC=$?
eq "mark from the primary: exit 0" "0" "$MRC"
eq "mark: prints one run_root_marked line" "run_root_marked: $W2 -> $P" "$MO"
eq "mark: the link file holds the resolved root" "$P" "$(cat "$(gitdir "$W2")/loomwright-run-root" 2>/dev/null)"
case "$(gitdir "$W2")" in "$P/.git/worktrees/"*) ok "mark: the link lives in the per-worktree git dir" ;; *) no "link dir: $(gitdir "$W2")" ;; esac
[ ! -e "$W2/loomwright-run-root" ] && ok "mark: nothing written inside the work tree" || no "link file in the work tree"
call lw_run_root "$W2"
eq "marked worktree: rc 0" "0" "$RC"
eq "marked worktree: resolves to the primary run root" "$P" "$OUT"
call lw_run_root "$W2/deep"
eq "marked worktree subdir: resolves to the run root" "$P" "$OUT"
W3="$(add_wt "$P" "$SB/wt3" b3)"
bash "$RR" mark "$W3" "$W1" >/dev/null 2>&1
call lw_run_root "$W3"
eq "worktree marked from a LINKED run root resolves to it" "$W1" "$OUT"
W4="$(add_wt "$P" "$SB/wt4" b4)"
bash "$RR" mark "$W4" "$W2" >/dev/null 2>&1
eq "mark from a marked worktree writes its RESOLVED root (one hop)" "$P" "$(cat "$(gitdir "$W4")/loomwright-run-root" 2>/dev/null)"
call lw_run_root "$W4"
eq "one hop: resolves to the primary" "$P" "$OUT"
bash "$RR" mark "$W3" "$W1" >/dev/null 2>&1; MRC=$?
eq "re-marking the same worktree is idempotent (exit 0)" "0" "$MRC"

echo "== 4. dangling link => return 3, one named stderr line, nothing on stdout =="
W5="$(add_wt "$P" "$SB/wt5" b5)"
W6="$(add_wt "$P" "$SB/wt6" b6)"
bash "$RR" mark "$W5" "$W6" >/dev/null 2>&1
eq "PREMISE: wt5 is linked to wt6" "$W6" "$(cat "$(gitdir "$W5")/loomwright-run-root" 2>/dev/null)"
g -C "$P" worktree remove --force "$W6" >/dev/null 2>&1
[ ! -d "$W6" ] && ok "PREMISE: the linked run root is gone" || no "wt6 still present"
call lw_run_root "$W5"
eq "removed run root: rc 3" "3" "$RC"
eq "removed run root: nothing on stdout" "" "$OUT"
eq "removed run root: the one named stderr line" "run_root_link_dangling: $W6" "$ERR"
eq "removed run root: exactly one stderr line" "1" "$(nlines "$ERR")"
dangle_case() { # dangle_case <label> <link content>
  local lbl="$1" wt=""; shift
  DG=$((DG + 1))
  wt="$(add_wt "$P" "$SB/dg$DG" "dg$DG")"
  printf '%s\n' "$1" > "$(gitdir "$wt")/loomwright-run-root"
  call lw_run_root "$wt"
  eq "$lbl: rc 3" "3" "$RC"
  eq "$lbl: nothing on stdout" "" "$OUT"
  eq "$lbl: one named stderr line" "run_root_link_dangling: $1" "$ERR"
}
Q="$(new_repo other)"
DG=0
dangle_case "relative link path" "wt1"
dangle_case "link to another repository's checkout" "$Q"
dangle_case "link to a subdir of the run root" "$P/sub"
dangle_case "link to a plain directory" "$SB/home"
dangle_case "empty link file" ""

echo "== 5. not a repo => return 1, nothing printed =="
mkdir -p "$SB/notrepo"
call lw_run_root "$SB/notrepo"
eq "not a repo: rc 1" "1" "$RC"
eq "not a repo: nothing on stdout" "" "$OUT"
call lw_run_root "$SB/does-not-exist"
eq "missing dir: rc 1" "1" "$RC"

echo "== 6. lw_repo_main: repo identity (the first listed worktree) =="
call lw_repo_main "$W1"
eq "from a linked worktree: the primary" "$P" "$OUT"
eq "equals the old first-entry block" "$(old_block "$W1")" "$OUT"
call lw_repo_main "$W2"
eq "from a marked worktree: the primary" "$P" "$OUT"
call lw_repo_main "$SB/notrepo"
eq "not a repo: rc 1" "1" "$RC"

echo "== 7. lw_repo_run_roots: every run root once, from the FULL list =="
W7="$(add_wt "$P" "$SB/wt7" b7)"
rm -rf "$W7"
case "$(git -C "$P" worktree list --porcelain)" in *"worktree $W7"*) ok "PREMISE: the deleted wt7 is still listed (prunable)" ;; *) no "PREMISE: wt7 not listed" ;; esac
call lw_repo_run_roots "$W2"
eq "rc 0" "0" "$RC"
# Expected: the primary (itself, wt2, wt4), wt1 (itself, wt3) and every unmarked dg-* worktree is
# dangling, so prints nothing; wt5 dangling; wt6 removed; wt7 deleted.
EXP="$(printf '%s\n%s\n' "$P" "$W1" | sort)"
eq "prints exactly the primary and wt1" "$EXP" "$(printf '%s\n' "$OUT" | sort)"
eq "each root once (deduplicated)" "2" "$(nlines "$OUT")"
case "$OUT" in *"$W7"*) no "the deleted wt7 was printed" ;; *) ok "a deleted (prunable) entry prints nothing" ;; esac
case "$OUT" in *"$W5"*|*"$W6"*) no "a dangling entry was printed" ;; *) ok "a dangling-link entry prints nothing" ;; esac
case "$OUT" in *"$W2"*|*"$W3"*|*"$W4"*) no "a marked worktree printed itself" ;; *) ok "a marked worktree prints its run root, not itself" ;; esac
eq "no stderr from a dangling entry" "" "$ERR"
STUB="$SB/stub"; mkdir -p "$STUB"
REAL_GIT="$(command -v git)"
cat > "$STUB/git" <<EOF
#!/usr/bin/env bash
case " \$* " in *" worktree list "*) echo "stub: worktree list fails" >&2; exit 128 ;; esac
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$STUB/git"
OUT="$( ( PATH="$STUB:$PATH"; . "$RR"; lw_repo_run_roots "$P" ) 2>/dev/null )"; RC=$?
eq "list command fails inside a repo: rc 4 (cannot tell)" "4" "$RC"
eq "list command fails: nothing printed" "" "$OUT"
OUT="$( ( PATH="$STUB:$PATH"; . "$RR"; lw_run_root "$W1" ) 2>/dev/null )"
eq "PREMISE: the stub leaves other git commands working" "$W1" "$OUT"
call lw_repo_run_roots "$SB/notrepo"
eq "not a repo: rc 1" "1" "$RC"

echo "== 8. mark refusals: exit 2, a named reason, no link file =="
W8="$(add_wt "$P" "$SB/wt8" b8)"
refuse_case() { # refuse_case <label> <reason> <file that must not exist> <mark args...>
  local lbl="$1" why="$2" f="$3"; shift 3
  local e rc
  e="$(bash "$RR" mark "$@" 2>&1 >/dev/null)"; rc=$?
  eq "$lbl: exit 2" "2" "$rc"
  case "$e" in "run-root: mark refused: $why"*) ok "$lbl: names $why" ;; *) no "$lbl: stderr='$e'" ;; esac
  eq "$lbl: one stderr line" "1" "$(nlines "$e")"
  [ ! -e "$f" ] && ok "$lbl: no link file written" || no "$lbl: link file written at $f"
}
refuse_case "the primary checkout" primary_checkout "$P/.git/loomwright-run-root" "$P" "$W1"
refuse_case "worktree equals the resolved root" worktree_is_run_root "$(gitdir "$W8")/loomwright-run-root" "$W8" "$W8"
refuse_case "unresolvable dir" dir_unresolvable "$(gitdir "$W8")/loomwright-run-root" "$W8" "$SB/notrepo"
refuse_case "dangling dir" dir_unresolvable "$(gitdir "$W8")/loomwright-run-root" "$W8" "$W5"
refuse_case "a run root in another repository" different_repository "$(gitdir "$W8")/loomwright-run-root" "$W8" "$Q"
QW="$(add_wt "$Q" "$SB/qwt" qb)"
refuse_case "a worktree of another repository" different_repository "$(gitdir "$QW")/loomwright-run-root" "$QW" "$P"
refuse_case "not a worktree" not_a_worktree "$SB/notrepo/loomwright-run-root" "$SB/notrepo" "$P"
e="$(bash "$RR" mark "$W8" 2>&1 >/dev/null)"; rc=$?
eq "mark with one argument: exit 2" "2" "$rc"
[ ! -e "$(gitdir "$W8")/loomwright-run-root" ] && ok "bad usage: no link file" || no "bad usage wrote a link"

echo "== 9. executed forms =="
eq "resolve: one newline-terminated line" "1" "$(bash "$RR" resolve "$W2" | wc -l | tr -d ' ')"
eq "resolve: the run root" "$P" "$(bash "$RR" resolve "$W2")"
bash "$RR" resolve "$SB/notrepo" >"$SB/o" 2>&1; rc=$?
eq "resolve not a repo: exit 1" "1" "$rc"
eq "resolve not a repo: no output" "" "$(cat "$SB/o")"
O="$(bash "$RR" resolve "$W5" 2>"$SB/e")"; rc=$?
eq "resolve dangling: exit 3" "3" "$rc"
eq "resolve dangling: nothing on stdout" "" "$O"
eq "resolve dangling: the named line" "run_root_link_dangling: $W6" "$(cat "$SB/e")"
eq "repo-main: the primary" "$P" "$(bash "$RR" repo-main "$W1")"
eq "repo-run-roots: the function's output, newline-terminated" "$( ( . "$RR"; lw_repo_run_roots "$P" ) )" "$(bash "$RR" repo-run-roots "$P")"
bash "$RR" frobnicate >/dev/null 2>&1; rc=$?
eq "unknown subcommand: exit 2" "2" "$rc"
bash "$RR" >/dev/null 2>&1; rc=$?
eq "no subcommand: exit 2" "2" "$rc"

echo "== 10. sourcing has no side effects =="
O="$( ( before="$-"; . "$RR"; [ "$-" = "$before" ] && echo same || echo changed ) 2>&1 )"
eq "sourcing prints nothing and leaves shell options alone" "same" "$O"
O="$( ( . "$RR"; declare -F lw_run_root lw_repo_main lw_repo_run_roots | wc -l | tr -d ' ' ) 2>&1 )"
eq "sourcing defines the three functions" "3" "$O"
O="$( ( set -u; . "$RR"; lw_run_root "$W2"; echo; lw_repo_run_roots "$SB/notrepo"; echo "rc=$?" ) 2>&1 )"
eq "safe under set -u" "$P
rc=1" "$O"
O="$( ( set -e; . "$RR"; x="$(lw_run_root "$SB/notrepo")" || true; echo alive ) 2>&1 )"
eq "safe under set -e" "alive" "$O"

echo "== 11. loom-log-owner.sh: loom_main_root is a delegate =="
O="$( ( . "$LLO"; loom_main_root "$W1" ) 2>&1 )"
eq "loom_main_root from a linked worktree: the primary (unchanged)" "$P" "$O"
O="$( ( . "$LLO"; loom_main_root "$SB/notrepo"; echo "rc=$?" ) 2>&1 )"
eq "loom_main_root not a repo: nothing, rc 1" "rc=1" "$O"
O="$( cd "$P" && ( . "$LLO"; loom_main_root ) 2>&1 )"
eq "loom_main_root no argument: the cwd's repo" "$P" "$O"
grep -q 'lw_repo_main' "$LLO" && ok "loom_main_root names lw_repo_main" || no "no lw_repo_main in loom-log-owner.sh"
grep -v '^[[:space:]]*#' "$LLO" | grep -q 'worktree list --porcelain' && no "loom-log-owner.sh restates the first-entry read" || ok "loom-log-owner.sh carries no first-entry read of its own"
mkdir -p "$SB/solo"; cp "$LLO" "$SB/solo/"
O="$( ( . "$SB/solo/loom-log-owner.sh"; echo "sourced"; declare -F loom_log_owner >/dev/null && echo owner-defined; loom_main_root "$W1"; echo "rc=$?" ) 2>&1 )"
eq "copy without run-root.sh: sources silently, loom_log_owner defined, loom_main_root rc 1" "sourced
owner-defined
rc=1" "$O"

echo "== 12. prose pin: a mark line after every worktree-add site =="
prose_pin() { # prints SITES <n> plus one line per defect
  awk '
    { line[NR] = $0 }
    END {
      n = 0
      for (i = 1; i <= NR; i++) if (line[i] ~ /git worktree add/) {
        n++
        if (line[i] ~ /run-root\.sh/) print "FOLDED " i
        if (!match(line[i], /\.\.\/[^ `]*/)) { print "NOPATH " i; continue }
        p = substr(line[i], RSTART, RLENGTH)
        found = 0
        for (j = i + 1; j <= NR; j++) if (index(line[j], "run-root.sh\" mark " p " ") > 0) { found = 1; break }
        if (!found) print "UNMARKED " i " " p
      }
      print "SITES " n
    }' "$1"
}
for f in agents/execute-manager.md skills/async-orchestration/SKILL.md; do
  R="$(prose_pin "$PLUGIN/$f")"
  sites="$(printf '%s\n' "$R" | sed -n 's/^SITES //p')"
  [ "${sites:-0}" -ge 3 ] && ok "$f: PREMISE: $sites worktree-add sites found (one-shot dep form included)" || no "$f: only ${sites:-0} worktree-add sites found"
  defects="$(printf '%s\n' "$R" | grep -v '^SITES ')"
  eq "$f: every worktree-add site is followed by its own run-root.sh mark line" "" "$defects"
done
grep -q 'one-shot' "$PLUGIN/agents/execute-manager.md" && grep -q 'one-shot' "$PLUGIN/skills/async-orchestration/SKILL.md" \
  && ok "PREMISE: both surfaces still carry the one-shot dep form" || no "a one-shot dep form went missing"

echo "== 13. dispatch-pr-review.sh marks its drain worktree, fail-safe =="
NOTE_LN="$(grep -n 'worktree-audit.sh" note created "\$WT_PATH"' "$DISPATCH" | head -1 | cut -d: -f1)"
MARK_LN="$(grep -n 'bash "\$RUN_ROOT_SH" mark "\$WT_PATH"' "$DISPATCH" | head -1 | cut -d: -f1)"
[ -n "$NOTE_LN" ] && [ -n "$MARK_LN" ] && [ "$MARK_LN" -gt "$NOTE_LN" ] && [ $((MARK_LN - NOTE_LN)) -le 12 ] \
  && ok "the mark runs right after the audit note (lines $NOTE_LN -> $MARK_LN)" || no "mark not beside the audit note (note=$NOTE_LN mark=$MARK_LN)"
grep -q 'RUN_ROOT_SH="\$(dirname "\$0")/run-root.sh"' "$DISPATCH" && ok "run-root.sh is found beside the dispatcher" || no "RUN_ROOT_SH not beside the dispatcher"
grep -q 'log "run-root.sh missing' "$DISPATCH" && ok "a missing run-root.sh is one log line" || no "no missing-run-root.sh log line"
grep -q 'log "run-root.sh mark failed' "$DISPATCH" && ok "a failed mark is one log line" || no "no failed-mark log line"
# The fail-safe shape run end to end: the dispatcher's mark block, cut out verbatim, runs against a
# real drain-shaped worktree with and without run-root.sh beside it.
BLOCK="$(awk '/^RUN_ROOT_SH=/{f=1} f{print} f&&/^fi$/{exit}' "$DISPATCH")"
mkdir -p "$SB/disp-with" "$SB/disp-without"
cp "$RR" "$SB/disp-with/"
printf '%s\n' "log() { printf \"dispatch-pr-review: %s\\n\" \"\$1\" >&2; }" "$BLOCK" "echo continued" > "$SB/disp-with/blk.sh"
cp "$SB/disp-with/blk.sh" "$SB/disp-without/blk.sh"
WD="$(add_wt "$P" "$SB/proj-review-abc" bd)"
O="$(cd "$P" && WT_PATH="$WD" REPO_TOPLEVEL="$P" bash -c '. "$0"' "$SB/disp-with/blk.sh" 2>&1)"
eq "with run-root.sh: dispatch continues, nothing logged" "continued" "$O"
call lw_run_root "$WD"
eq "with run-root.sh: the drain worktree resolves to the dispatching run root" "$P" "$OUT"
WE="$(add_wt "$P" "$SB/proj-review-def" be)"
O="$(cd "$P" && WT_PATH="$WE" REPO_TOPLEVEL="$P" bash -c '. "$0"' "$SB/disp-without/blk.sh" 2>&1)"
case "$O" in "dispatch-pr-review: run-root.sh missing"*"continued") ok "without run-root.sh: one log line, dispatch continues" ;; *) no "without run-root.sh: '$O'" ;; esac
O="$(cd "$P" && WT_PATH="$P" REPO_TOPLEVEL="$P" bash -c '. "$0"' "$SB/disp-with/blk.sh" 2>&1)"
case "$O" in "dispatch-pr-review: run-root.sh mark failed"*"continued") ok "a refused mark: one log line, dispatch continues" ;; *) no "refused mark: '$O'" ;; esac

echo "== 14. every writer writes under the run root, and nowhere else =="
# One scratch repo, five checkouts, each with an identical decoy `.supervisor/` (a running state.md
# for run-1 plus a logs dir), so a writer that picked the wrong checkout lands somewhere visible:
#   primary           — the primary checkout (its own run root; today's behaviour, byte-identical)
#   linked            — an UNMARKED linked worktree, e.g. one a host created (its own run root)
#   worker            — a worker worktree marked from the primary (resolves to the primary)
#   worker-of-linked  — a worker worktree marked from the linked run root (resolves to linked)
#   dangling          — a worktree whose link names a checkout that was removed (writes nothing)
command -v jq >/dev/null 2>&1 || { echo "FATAL: jq required"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "FATAL: python3 required"; exit 1; }
WP="$(new_repo wprimary)"
WLK="$(add_wt "$WP" "$SB/wlinked" w-linked)"
WWK="$(add_wt "$WP" "$SB/wworker" w-worker)"
WWL="$(add_wt "$WP" "$SB/wworkerl" w-worker-l)"
WGONE="$(add_wt "$WP" "$SB/wgone" w-gone)"
WDG="$(add_wt "$WP" "$SB/wdangling" w-dangling)"
( cd "$WP" && bash "$RR" mark "$WWK" . ) >/dev/null 2>&1
( cd "$WLK" && bash "$RR" mark "$WWL" . ) >/dev/null 2>&1
bash "$RR" mark "$WDG" "$WGONE" >/dev/null 2>&1
g -C "$WP" worktree remove --force "$WGONE" >/dev/null 2>&1
eq "PREMISE: the worker worktree resolves to the primary" "$WP" "$(bash "$RR" resolve "$WWK" 2>/dev/null)"
eq "PREMISE: the linked worker worktree resolves to the linked run root" "$WLK" "$(bash "$RR" resolve "$WWL" 2>/dev/null)"
eq "PREMISE: the unmarked linked worktree resolves to itself" "$WLK" "$(bash "$RR" resolve "$WLK" 2>/dev/null)"
bash "$RR" resolve "$WDG" >/dev/null 2>&1; rc=$?
eq "PREMISE: the dangling worktree's link is dangling (exit 3)" "3" "$rc"
eq "PREMISE: the old first-entry block from the linked worktree read the primary" "$WP" "$(old_block "$WLK")"

LOC_NAMES="primary linked worker worker-of-linked dangling"
loc_dir() { case "$1" in primary) echo "$WP" ;; linked) echo "$WLK" ;; worker) echo "$WWK" ;; worker-of-linked) echo "$WWL" ;; dangling) echo "$WDG" ;; esac; }
loc_branch() { git -C "$(loc_dir "$1")" branch --show-current 2>/dev/null; }
# where_root <name> — the run root a writer started in that checkout must write under ("" = nowhere).
where_root() { case "$1" in primary|worker) echo primary ;; linked|worker-of-linked) echo linked ;; *) echo "" ;; esac; }
reset_sup() { # reset_sup <log-seed kind> [expected root name] — decoy state in all five checkouts
  # Identical everywhere, except kind `ended`: only the expected run root (every checkout when there
  # is none) holds a RUNNING state.md, so a reprojector that read another checkout's state.md finds
  # it already terminal and does nothing — a wrong read is visible even though build-state.sh
  # re-resolves its own root.
  local n d i=0 st
  for n in $LOC_NAMES; do
    i=$((i + 1)); d="$(loc_dir "$n")"; st=running
    [ "$1" = ended ] && [ -n "${2:-}" ] && [ "$n" != "$2" ] && st=completed
    rm -rf "$d/.supervisor"; mkdir -p "$d/.supervisor/logs"
    printf '## Session\n- session_id: run-1\n- status: %s\n- phase: EXECUTE\n- branch: %s\n' "$st" "$(loc_branch "$n")" > "$d/.supervisor/state.md"
    case "$1" in
      owned) printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"run-1","cc_session_id":"cc-1","ts":"2026-11-29T00:00:00Z"}\n' > "$d/.supervisor/logs/run-1.jsonl" ;;
      ended) printf '%s\n' '{"event":"subtask_complete","type":"subtask_complete","session_id":"run-1","cc_session_id":"cc-1","ts":"2026-11-29T00:00:00Z"}' \
               '{"event":"session_end","type":"session_end","session_id":"run-1","status":"completed","ts":"2026-11-29T00:01:00Z"}' > "$d/.supervisor/logs/run-1.jsonl" ;;
      tokens) printf '{"event":"token_ledger","session_id":"run-1","input_tokens":%s,"output_tokens":0,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}\n' "$((i * 100))" > "$d/.supervisor/logs/run-1.jsonl" ;;
    esac
  done
}
tokens_of() { local i=0 n; for n in $LOC_NAMES; do i=$((i + 1)); [ "$n" = "$1" ] && { echo "$((i * 100))"; return; }; done; }
snap_one() { ( cd "$1" 2>/dev/null && find .supervisor \( -type f -exec cksum {} \; \) -o \( -type d -print \) 2>/dev/null | sort | cksum ); }
snap_all() { local n; for n in $LOC_NAMES; do printf '%s=%s\n' "$n" "$(snap_one "$(loc_dir "$n")")"; done; }
changed() { # changed <before> <after> — the checkout names whose `.supervisor/` changed
  local n b a out=""
  for n in $LOC_NAMES; do
    b="$(printf '%s\n' "$1" | sed -n "s/^$n=//p")"; a="$(printf '%s\n' "$2" | sed -n "s/^$n=//p")"
    [ "$b" = "$a" ] || out="${out:+$out }$n"
  done
  printf '%s' "$out"
}
TRANSCRIPT="$SB/agent-transcript.jsonl"; printf 'ABCDEFGHIJ' > "$TRANSCRIPT"
# The worker-stop and spawn payloads are the suite fixtures other tests already load (the host's
# payload shape lives there, once); only the stop fixture's transcript path VALUE is pointed at a
# real 10-byte file, so emit-token-ledger.sh has something to measure.
STOP_FIX="$HERE/progress-event-fixtures/subagentstop-full.json"
TASK_FIX="$HERE/progress-event-fixtures/spawn-probe-2026-09-02/posttooluse-task-1.json"
[ -f "$STOP_FIX" ] && [ -f "$TASK_FIX" ] || { echo "FATAL: payload fixtures missing"; exit 1; }
PAY_STOP="$SB/pay-stop.json"
sed "s#/nonexistent/agent-transcript.jsonl#$TRANSCRIPT#" "$STOP_FIX" > "$PAY_STOP"
grep -qF "$TRANSCRIPT" "$PAY_STOP" && ok "PREMISE: the stop payload points at the real transcript" || no "PREMISE: transcript path not substituted"
PAY_TASK="$TASK_FIX"
PAY_LIFE="$SB/pay-life.json"; jq -n '{session_id:"cc-1", agent_id:"a-1", agent_type:"loomwright:worker"}' > "$PAY_LIFE"
PAY_END="$SB/pay-end.json"; jq -n '{session_id:"cc-1", hook_event_name:"SessionEnd", reason:"other"}' > "$PAY_END"
PAY_PR="$HERE/fixtures/posttooluse-gh-pr-create.json"
[ -f "$PAY_PR" ] || { echo "FATAL: $PAY_PR missing"; exit 1; }

# invoke_writer <writer path> <cwd> <expected root dir> — the writer's own invocation, as its hook (or
# caller) runs it. A function, not a `case` inside `$( … )`: bash 3.2 mis-parses that form.
invoke_writer() {
  local sh="$1" cwd="$2" exp="$3"
  case "${sh##*/}" in
    emit-progress-event.sh|emit-token-ledger.sh) bash "$sh" < "$PAY_STOP" ;;
    build-state.sh) bash "$sh" run-1 ;;
    emit-agent-identity.sh) bash "$sh" < "$PAY_TASK" ;;
    emit-lifecycle.sh) bash "$sh" waiting ask_user < "$PAY_LIFE" ;;
    reproject-state-on-terminal.sh) bash "$sh" </dev/null ;;
    seed-run-owner.sh) jq -nc --arg fp "$exp/.supervisor/state.md" --arg cwd "$cwd" \
        '{session_id:"cc-1", hook_event_name:"PostToolUse", tool_name:"Write", cwd:$cwd, tool_input:{file_path:$fp}}' | bash "$sh" ;;
    close-stranded-run.sh) bash "$sh" < "$PAY_END" ;;
    read-token-ledger.sh) bash "$sh" --session run-1 ;;
    run-lock.sh) bash "$sh" acquire --owner loc-test --session-id run-1 ;;
    hook-dispatch-on-pr-create.sh) bash "$sh" < "$PAY_PR" ;;
  esac
}
# run_writer <scripts dir> <writer> <cwd name> — run one writer from that checkout; sets OUT, RC, ERR.
# Each writer's seed kind is applied by the caller (reset_sup).
run_writer() {
  local sd="$1" w="$2" cwd; cwd="$(loc_dir "$3")"
  local exp; exp="$(where_root "$3")"; exp="$(loc_dir "${exp:-dangling}")"
  OUT="$( cd "$cwd" && unset LOOMWRIGHT_HOST_MODE LOOMWRIGHT_AGENT_TYPE \
    && export LOOMWRIGHT_HOLDER_PID=$$ LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1 \
    && invoke_writer "$sd/$w" "$cwd" "$exp" 2>"$SB/werr" )"; RC=$?
  ERR="$(cat "$SB/werr" 2>/dev/null)"
}
seed_kind() { case "$1" in build-state.sh|close-stranded-run.sh) echo owned ;; reproject-state-on-terminal.sh) echo ended ;; read-token-ledger.sh) echo tokens ;; *) echo base ;; esac; }
WRITERS="build-state.sh emit-progress-event.sh emit-token-ledger.sh emit-agent-identity.sh emit-lifecycle.sh reproject-state-on-terminal.sh seed-run-owner.sh close-stranded-run.sh read-token-ledger.sh run-lock.sh hook-dispatch-on-pr-create.sh"
for w in $WRITERS; do
  [ -f "$HERE/$w" ] || { no "$w: missing"; continue; }
  for n in $LOC_NAMES; do
    exp="$(where_root "$n")"
    reset_sup "$(seed_kind "$w")" "$exp"
    BEFORE="$(snap_all)"
    run_writer "$HERE" "$w" "$n"
    CH="$(changed "$BEFORE" "$(snap_all)")"
    case "$w" in
      read-token-ledger.sh)   # a reader: it writes nothing anywhere and reads the run root's ledger
        eq "$w from $n: writes nothing" "" "$CH"
        if [ -n "$exp" ]; then
          case "$OUT" in "INPUT=$(tokens_of "$exp") "*) ok "$w from $n: reads the $exp run root's ledger" ;; *) no "$w from $n: read '$OUT'" ;; esac
        else
          case "$OUT" in *"LEDGER_UNREADABLE=1"*) ok "$w from $n: the fail-SAFE all-zero line" ;; *) no "$w from $n: read '$OUT'" ;; esac
        fi ;;
      *)
        if [ -n "$exp" ]; then
          eq "$w from $n: writes under the $exp run root only" "$exp" "$CH"
        else
          eq "$w from $n: writes nothing anywhere" "" "$CH"
        fi ;;
    esac
    if [ -n "$exp" ]; then
      eq "$w from $n: exit 0" "0" "$RC"
    else
      case "$w" in
        run-lock.sh) eq "$w from $n: acquire refuses (exit 1) — never a lock it did not take" "1" "$RC" ;;
        *) eq "$w from $n: exit 0" "0" "$RC" ;;
      esac
      case "$w" in
        hook-dispatch-on-pr-create.sh) ;;   # its record-only subshell discards all output by contract
        *) case "$ERR" in *"run_root_link_dangling: $WGONE"*) ok "$w from $n: names run_root_link_dangling on stderr" ;; *) no "$w from $n: stderr='$ERR'" ;; esac ;;
      esac
    fi
  done
done
reset_sup base
run_writer "$HERE" emit-progress-event.sh worker
eq "the event from the worker worktree carries the SESSION branch (the run root's), not the subtask's" \
  "main" "$(tail -1 "$WP/.supervisor/logs/run-1.jsonl" 2>/dev/null | jq -r '.branch // empty' 2>/dev/null)"
reset_sup base
run_writer "$HERE" emit-progress-event.sh linked
eq "the event from the linked run root carries ITS branch" \
  "w-linked" "$(tail -1 "$WLK/.supervisor/logs/run-1.jsonl" 2>/dev/null | jq -r '.branch // empty' 2>/dev/null)"
reset_sup base
run_writer "$HERE" run-lock.sh dangling
for sub in "release --owner loc-test" status liveness probe; do
  O="$( cd "$WDG" && bash "$HERE/run-lock.sh" $sub 2>/dev/null )"; rc=$?
  eq "run-lock.sh $sub from a dangling link: exit 0, nothing on stdout" "0:" "$rc:$O"
done

echo "== 15. a standalone copy without run-root.sh keeps each writer's own fallback =="
# The strict writers write nothing; the three with a `$PWD` fallback (emit-token-ledger.sh,
# read-token-ledger.sh, run-lock.sh) take it — run from the marked worker worktree, so the cwd and
# the run root differ and the fallback is visible.
NORR="$SB/norr"; mkdir -p "$NORR"; cp -R "$HERE/." "$NORR/" 2>/dev/null; rm -rf "$NORR/run-root.sh" "$NORR/__pycache__"
[ ! -e "$NORR/run-root.sh" ] && ok "PREMISE: the copy has no run-root.sh" || no "PREMISE: run-root.sh still in the copy"
for w in $WRITERS; do
  reset_sup "$(seed_kind "$w")" worker
  BEFORE="$(snap_all)"
  run_writer "$NORR" "$w" worker
  CH="$(changed "$BEFORE" "$(snap_all)")"
  case "$w" in
    emit-token-ledger.sh|run-lock.sh) eq "$w without run-root.sh: the \$PWD fallback (the worker worktree)" "worker" "$CH" ;;
    read-token-ledger.sh)
      eq "$w without run-root.sh: writes nothing" "" "$CH"
      case "$OUT" in "INPUT=$(tokens_of worker) "*) ok "$w without run-root.sh: the \$PWD fallback (reads the worker worktree)" ;; *) no "$w without run-root.sh: read '$OUT'" ;; esac ;;
    *) eq "$w without run-root.sh: writes nothing (fail SAFE)" "" "$CH" ;;
  esac
  eq "$w without run-root.sh: exit 0" "0" "$RC"
done

echo "== 16. AC3: no writer, FINALIZE reader or guard reads the first listed worktree or uses repo identity for state =="
# Comment lines are skipped; a trailing comment on a code line still counts (strict). The writers
# first, then the FINALIZE readers and the guard.
for w in $WRITERS; do
  code="$(grep -v '^[[:space:]]*#' "$HERE/$w" 2>/dev/null)"
  grep -q 'worktree list --porcelain' <<<"$code" && no "$w: reads git worktree list --porcelain itself" || ok "$w: no first-entry read of its own"
  grep -qE '(^|[^A-Za-z0-9_])(loom_main_root|lw_repo_main)([^A-Za-z0-9_]|$)' <<<"$code" \
    && no "$w: calls loom_main_root / lw_repo_main" || ok "$w: never calls loom_main_root / lw_repo_main"
  grep -q 'lw_run_root' <<<"$code" && ok "$w: resolves through lw_run_root" || no "$w: no lw_run_root call"
done
# Reader / guard half: the FINALIZE readers and the finalize-publish guard. supervisor-next-step.sh lists
# EVERY worktree elsewhere (crash report, branch map) and reads repo identity for the guard-arm state
# through lw_repo_main, so for it the leg asserts no FIRST-entry read and an lw_run_root state read.
for w in check-children-settled.sh guard-finalize-publish.sh; do
  code="$(grep -v '^[[:space:]]*#' "$HERE/$w" 2>/dev/null)"
  grep -q 'worktree list --porcelain' <<<"$code" && no "$w: reads git worktree list --porcelain itself" || ok "$w: no worktree-list read of its own"
  grep -qE '(^|[^A-Za-z0-9_])(loom_main_root|lw_repo_main)([^A-Za-z0-9_]|$)' <<<"$code" \
    && no "$w: calls loom_main_root / lw_repo_main" || ok "$w: never calls loom_main_root / lw_repo_main"
  grep -q 'lw_run_root' <<<"$code" && ok "$w: resolves through lw_run_root" || no "$w: no lw_run_root call"
done
code="$(grep -v '^[[:space:]]*#' "$HERE/supervisor-next-step.sh" 2>/dev/null)"
grep -qF "1s/^worktree //p" <<<"$code" && no "supervisor-next-step.sh: reads the first listed worktree itself" || ok "supervisor-next-step.sh: no first-entry read of its own"
grep -qE 'rr="\$\(lw_run_root "\$ROOT"' <<<"$code" && ok "supervisor-next-step.sh: finalize-children's log comes from lw_run_root" || no "supervisor-next-step.sh: no lw_run_root log read"
grep -qE 'main_root="\$\(lw_repo_main ' <<<"$code" && ok "supervisor-next-step.sh: the guard-arm read uses lw_repo_main (identity, not state)" || no "supervisor-next-step.sh: sn_test_guard not on lw_repo_main"

echo "== 17. check-children-settled.sh: a relative --log is read under the run root =="
if ! command -v jq >/dev/null 2>&1; then
  echo "  skip: jq missing — check-children-settled.sh needs it (section 17 did not run)"
else
  CCS="$HERE/check-children-settled.sh"
  W17="$(add_wt "$P" "$SB/wt17" b17)"
  bash "$RR" mark "$W17" "$P" >/dev/null 2>&1
  mkdir -p "$P/.supervisor/logs"
  printf '{"event":"agent_identity","agent_id":"k1"}\n{"event":"agent_lifecycle","state":"ended","agent_id":"k1","seam":"subagent_stop"}\n' > "$P/.supervisor/logs/s17.jsonl"
  [ ! -e "$W17/.supervisor" ] && ok "PREMISE: the worker worktree holds no .supervisor/ of its own" || no "wt17 has a .supervisor/"
  ccs_status() { # <script> <cwd> <log> -> STATUS / REASON
    local o; o="$(cd "$2" && unset LOOMWRIGHT_HOST_MODE && bash "$1" --log "$3" --all 2>/dev/null)"
    STATUS="$(printf '%s' "$o" | jq -r '.status // empty' 2>/dev/null)"; REASON="$(printf '%s' "$o" | jq -r '.reason // empty' 2>/dev/null)"
  }
  ccs_status "$CCS" "$W17" ".supervisor/logs/s17.jsonl"
  eq "relative --log from a marked worker worktree: read under its run root => settled" "settled" "$STATUS"
  ccs_status "$CCS" "$W17" "./.supervisor/logs/s17.jsonl"
  eq "./-prefixed relative --log: the same run-root read" "settled" "$STATUS"
  ccs_status "$CCS" "$P/sub/dir" ".supervisor/logs/s17.jsonl"
  eq "relative --log from a subdir of the primary: read under the run root" "settled" "$STATUS"
  ccs_status "$CCS" "$W17" "$P/.supervisor/logs/s17.jsonl"
  eq "absolute --log: read as given" "settled" "$STATUS"
  ccs_status "$CCS" "$W5" ".supervisor/logs/s17.jsonl"
  eq "dangling link: unverifiable" "unverifiable" "$STATUS"
  eq "dangling link: reason run_root_link_dangling" "run_root_link_dangling" "$REASON"
  NOTREPO="$SB/not-a-repo17"; mkdir -p "$NOTREPO/.supervisor/logs"; cp "$P/.supervisor/logs/s17.jsonl" "$NOTREPO/.supervisor/logs/"
  ccs_status "$CCS" "$NOTREPO" ".supervisor/logs/s17.jsonl"
  eq "not a repo: the cwd-relative read, as before" "settled" "$STATUS"
  # pin mutations, each in its own dir beside a run-root.sh copy
  M17="$SB/m17"; mkdir -p "$M17/a" "$M17/b"; cp "$RR" "$M17/a/"; cp "$RR" "$M17/b/"
  sed 's|^          0) log="\$_cs_rr/\${log#./}" ;;$|          0) : ;;|' "$CCS" > "$M17/a/check-children-settled.sh"
  sed '/^          3)$/,/exit 0 ;;$/d' "$CCS" > "$M17/b/check-children-settled.sh"
  cmp -s "$CCS" "$M17/a/check-children-settled.sh" && no "mutant a: sed changed nothing" || {
    ccs_status "$M17/a/check-children-settled.sh" "$W17" ".supervisor/logs/s17.jsonl"
    eq "mutation (cwd-relative read): the worker worktree's missing log reads no_identity_rows" "no_identity_rows" "$STATUS"; }
  if cmp -s "$CCS" "$M17/b/check-children-settled.sh" || ! bash -n "$M17/b/check-children-settled.sh" 2>/dev/null; then no "mutant b: not built"
  else
    ccs_status "$M17/b/check-children-settled.sh" "$W5" ".supervisor/logs/s17.jsonl"
    eq "mutation (no return-3 branch): the dangling worktree reads its cwd log (no_identity_rows)" "no_identity_rows" "$STATUS"
  fi
fi

echo "== 18. AC5: run-root.sh is the only first-entry reader under loomwright/scripts/ =="
# A first-entry read is one of the two forms AC5 names: `1s/^worktree //p`, or `worktree list
# --porcelain` piped to `head`. Scanned: every regular file under the tree, recursively, except a
# `test-*` file or dir (a suite and its `.d` parts) and `fixtures/`. A comment-only line is skipped;
# a trailing comment on a code line still counts (strict, as leg 16). Other spellings of "the first
# entry" (`awk 'NR==1'`, `sed -n 1p`) are not matched — the pin covers the two forms in use at base.
FE_RE='1s/\^worktree //p|worktree list --porcelain.*\|[[:space:]]*head([^A-Za-z0-9_-]|$)'
fe_files() { ( cd "$1" && find . \( -name 'test-*' -o -name fixtures \) -prune -o -type f -print ) | env LC_ALL=C sort; }
fe_scan() { # fe_scan <scripts dir> — one `<relpath>:<line>:<text>` per first-entry read
  local f
  fe_files "$1" | while IFS= read -r f; do
    grep -nIE "$FE_RE" "$1/$f" 2>/dev/null | grep -vE '^[0-9]+:[[:space:]]*#' | FE_F="${f#./}" awk '{ print ENVIRON["FE_F"] ":" $0 }'
  done
}
# fe_verdict <scripts dir> — `<relpath>=<count>` per file holding a read, space-separated, sorted.
fe_verdict() {
  fe_scan "$1" | cut -d: -f1 | env LC_ALL=C sort | uniq -c \
    | awk '{ n = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]/, ""); printf "%s%s=%s", (NR > 1 ? " " : ""), $0, n }'
}
FE_HITS="$(fe_scan "$HERE")"
eq "the only first-entry read under loomwright/scripts/ is run-root.sh's one line" "run-root.sh=1" "$(fe_verdict "$HERE")"
grep -q "^run-root.sh:[0-9]*:.*_m=\"\$(git -C \"\$_dir\" worktree list --porcelain" <<<"$FE_HITS" \
  && ok "PREMISE: the scanner sees run-root.sh's lw_repo_main read (the leg can see a read at all)" \
  || no "PREMISE: run-root.sh's lw_repo_main read not found by the scanner — hits: $FE_HITS"
# Mutation controls, each on a scratch copy of the scanned tree (never the checkout's own files).
M18="$SB/m18"; mkdir -p "$M18"
fe_files "$HERE" | while IFS= read -r f; do mkdir -p "$M18/$(dirname "$f")" && cp -p "$HERE/$f" "$M18/$f"; done
eq "PREMISE: the scratch copy scans like the tree" "run-root.sh=1" "$(fe_verdict "$M18")"
FE_READ="git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p'"
fe_mutant() { # fe_mutant <relpath> <exact anchor line> <line inserted after it> <expected verdict> <label>
  FE_A="$2" FE_L="$3" awk '!d && $0 == ENVIRON["FE_A"] { print; print ENVIRON["FE_L"]; d = 1; next } { print }' \
    "$HERE/$1" > "$M18/$1"
  if cmp -s "$HERE/$1" "$M18/$1"; then no "mutant ($5): not built — anchor line not found in $1"
  else eq "mutation ($5)" "$4" "$(fe_verdict "$M18")"; fi
  cp -p "$HERE/$1" "$M18/$1"
}
fe_mutant meta-sync.sh '  main_root=""' "  main_root=\"\$($FE_READ)\"" \
  "meta-sync.sh=1 run-root.sh=1" "meta-sync.sh resolve-root re-reads the first entry: red, names meta-sync.sh"
fe_mutant meta-sync.sh '  main_root=""' "  main_root=\"\$(git worktree list --porcelain 2>/dev/null | head -n 1)\"" \
  "meta-sync.sh=1 run-root.sh=1" "the piped-to-head form in meta-sync.sh: red"
fe_mutant automate-helpers.d/meta.sh '  local r="${1:-}" rc=0' "    r=\"\$($FE_READ)\"" \
  "automate-helpers.d/meta.sh=1 run-root.sh=1" "_meta_root re-reads the first entry (a .d part is scanned): red"
fe_mutant notify-desktop.sh '    _nd_main=""' "    _nd_main=\"\$($FE_READ)\"" \
  "notify-desktop.sh=1 run-root.sh=1" "_nd_main= restored as a first-entry read: red"
fe_mutant send-telemetry.sh '    _st_main=""' "    _st_main=\"\$($FE_READ)\"" \
  "run-root.sh=1 send-telemetry.sh=1" "_st_main= restored as a first-entry read: red"
fe_mutant worktree-audit.sh '  local main=""' "  main=\"\$(git -C \"\$1\" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')\"" \
  "run-root.sh=1 worktree-audit.sh=1" "wta_state_dir's main= restored as a first-entry read: red"
fe_mutant session-resume.sh '    _sr_main=""' "    _sr_main=\"\$($FE_READ)\"" \
  "run-root.sh=1 session-resume.sh=1" "_sr_main= restored as a first-entry read: red"
fe_mutant meta-sync.sh '  main_root=""' "  # main_root=\"\$($FE_READ)\"" \
  "run-root.sh=1" "the same read on a comment-only line: still green"
# Exclusions: the same read in a suite, a suite's .d part and a fixture is out of scope (AC5).
mkdir -p "$M18/test-zz18.d" "$M18/fixtures"
for f in test-zz18.sh test-zz18.d/01-part.sh fixtures/zz18.sh; do printf 'r="$(%s)"\n' "$FE_READ" > "$M18/$f"; done
eq "exclusions: a read in test-*, a test-*.d part or fixtures/ keeps it green" "run-root.sh=1" "$(fe_verdict "$M18")"

echo ""
echo "RESULT  pass=$PASS  fail=$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
