declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# TR — the trusted-root refusal at `round` (TRUSTED ROOT in the driver header): trusted_root_changed /
# trusted_root_unreadable. The real cases run the driver's DEFAULT read (git fetch from a local fixture origin +
# the real classify-risk.sh --trusted-root); the trusted-root lists are read from the classifier, never typed here.
# --------------------------------------------------------------------------------------
echo "TR: the trusted-root refusal (classify-risk.sh --trusted-root at every round)"
TR_CR="$HERE/classify-risk.sh"
TR_ANY="$(sed -n "s/^TRUSTED_ROOT_ANYDEPTH='\(.*\)'\$/\1/p" "$TR_CR")"
TR_ROOT="$(sed -n "s/^TRUSTED_ROOT_ROOTONLY='\(.*\)'\$/\1/p" "$TR_CR")"
[ -n "$TR_ANY" ] && [ -n "$TR_ROOT" ] && ok "TR: the classifier's own lists read (any depth: $TR_ANY; root only: $TR_ROOT)" \
  || no "TR: cannot read TRUSTED_ROOT_ANYDEPTH / TRUSTED_ROOT_ROOTONLY from classify-risk.sh"

# the fixture origin: a bare repo with `main` (base: src/a.txt, CLAUDE.md, .agent/rules/process.json); each case pushes
# its head commit to refs/pull/7/head there, and the sandbox root is a git checkout whose `origin` is that repo
TR_G="$WORK/tr-git"; TR_O="$TR_G/origin.git"; TR_W="$TR_G/w"
mkdir -p "$TR_G/home" "$TR_W"
tg() { HOME="$TR_G/home" GIT_CONFIG_NOSYSTEM=1 git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
trg() { tg -C "$TR_W" "$@"; }
{ tg init -q --bare "$TR_O" && tg -C "$TR_O" symbolic-ref HEAD refs/heads/main && trg init -q && trg checkout -qb main \
  && mkdir -p "$TR_W/src" "$TR_W/.agent/rules" && printf 'a\n' > "$TR_W/src/a.txt" && printf '# rules\n' > "$TR_W/CLAUDE.md" \
  && printf '{}\n' > "$TR_W/.agent/rules/process.json" && trg add -A && trg commit -qm base \
  && trg remote add origin "$TR_O" && trg push -q origin main; } >/dev/null 2>&1 \
  && ok "TR: the fixture origin is built" || no "TR: cannot build the fixture origin"
# tr_head <shell snippet, run in the work tree with $P set> [<path P>] — one commit on top of main (detached: called in a
# command substitution, so it keeps no counter); prints its sha
tr_head() {
  local sha
  { trg checkout -q --detach main && ( cd "$TR_W" && P="${2:-}" && eval "$1" ) && trg add -A && trg commit -qm "head: $1 ${2:-}"; } >/dev/null 2>&1 || return 1
  sha="$(trg rev-parse HEAD 2>/dev/null)"; trg checkout -q main >/dev/null 2>&1
  printf '%s' "$sha"
}
TR_ADD='mkdir -p "$(dirname "$P")" && printf "x\n" > "$P"'
TR_META_FORK='{"baseRefName":"main","headRefName":"feature/widget-config","isCrossRepository":true}'
# tr_case <head sha> [<meta json>] — converged-ready in a fresh sandbox whose root is a git checkout of the fixture
# origin, the PR head (gh and refs/pull/7/head) at <sha>; ONE `--start drain` call through the driver's DEFAULT
# trusted-root read. TR_DRV picks the driver (default: the real one); DRV_PR_IS_FORK comes from the caller.
tr_case() {
  setup_case "$FIX/converged-ready" || return 1
  { tg init -q "$C_ROOT" && tg -C "$C_ROOT" remote add origin "$TR_O" && trg push -qf origin "$1:refs/pull/7/head"; } >/dev/null 2>&1 || return 1
  gh_row 'pr view * --json headRefOid' 0 "{\"headRefOid\":\"$1\"}"
  [ -z "${2:-}" ] || gh_row 'pr view * --json baseRefName,headRefName,isCrossRepository' 0 "$2"
  sed "s/sha=$SHA_A/sha=$1/" "$C/seq/wait.lines" > "$C/seq/w.t" && mv "$C/seq/w.t" "$C/seq/wait.lines"
  DRV_TRUSTED_ROOT_CMD="" drv "${TR_DRV:-$DRIVER}" --start drain
}
tr_block() { cat "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null; }
# tr_refused <reason> <literal on the comment> — 0 when the last call printed `done` ESCALATED <reason>: cause other,
# 0 remaining, the message led by the slug, exactly ONE PR comment (its header names the reason, its body the
# literal), the notification fired; TR_WHY otherwise
tr_refused() {
  local b; b="$(tr_block)"; TR_WHY=""
  [ "$RCV" = 0 ] || TR_WHY="$TR_WHY rc=$RCV"
  [ "$(jq -r '.do' <<<"$OUT" 2>/dev/null)" = done ] || TR_WHY="$TR_WHY do=$(jq -r '.do // "none"' <<<"$OUT" 2>/dev/null)/$(jq -r '.what // ""' <<<"$OUT" 2>/dev/null)"
  [ "$(jq -r '.decision' <<<"$OUT" 2>/dev/null)" = ESCALATED ] || TR_WHY="$TR_WHY decision"
  [ "$(jq -r '.termination_reason' <<<"$OUT" 2>/dev/null)" = "$1" ] || TR_WHY="$TR_WHY termination_reason=$(jq -r '.termination_reason' <<<"$OUT" 2>/dev/null)"
  case "$(jq -r '.message' <<<"$OUT" 2>/dev/null)" in "$1 — "*) ;; *) TR_WHY="$TR_WHY message" ;; esac
  grep -qx '  escalation_cause: other' <<<"$b" && grep -qx '  remaining_issues: 0' <<<"$b" \
    && grep -qx "  termination_reason: $1" <<<"$b" || TR_WHY="$TR_WHY block"
  [ "$(grep -c '^----$' "$C/comments.log")" = 1 ] && grep -qxF "review-heal drain ESCALATED ($1)" "$C/comments.log" \
    && grep -qF -- "$2" "$C/comments.log" || TR_WHY="$TR_WHY comment"
  grep -qF "notify ESCALATED $PR ESCALATED — $PR ($1)" "$C/side.log" || TR_WHY="$TR_WHY notify"
  [ -z "$TR_WHY" ]
}
tr_proceeds() { [ "$RCV" = 0 ] && [ "$(jq -r '.what' <<<"$OUT" 2>/dev/null)" = "validate findings" ] && [ ! -s "$C/comments.log" ]; }

# AC9 control: a clean diff through the real default read ⇒ the round goes on (the validate spawn, no comment)
TR_CLEAN="$(tr_head "$TR_ADD" src/b.txt)"
tr_case "$TR_CLEAN"
tr_proceeds && ok "TR: a diff with no trusted-root file, the real fetch + classifier ⇒ the round goes on (validate spawn, no comment)" \
  || no "TR: clean real read ⇒ rc $RCV $(jq -c '{do,what,decision,termination_reason,message}' <<<"$OUT" 2>/dev/null)"

# AC4: one case per entry of the classifier's own lists — any-depth names (a file under a directory) one level down, a file under each
# `/`-terminated root-only directory, each root-only file — against the real classifier
TR_FIRST=""; TR_ROOTCASE=""
for n in $TR_ANY $TR_ROOT; do
  case " $TR_ANY " in *" $n "*) p="pkg/$n"; case "$n" in */) p="${p}rules/x.md" ;; esac ;; *) case "$n" in */) p="${n}x.json" ;; *) p="$n" ;; esac ;; esac
  want="$(printf '%s' "$p" | tr '[:upper:]' '[:lower:]')"
  sha="$(tr_head "$TR_ADD" "$p")" || { no "TR: AC4 cannot commit $p"; continue; }
  [ -n "$TR_FIRST" ] || TR_FIRST="$sha"
  case " $TR_ROOT " in *" $n "*) [ -n "$TR_ROOTCASE" ] || TR_ROOTCASE="$sha" ;; esac
  tr_case "$sha"
  tr_refused trusted_root_changed "- \`$want\`" && ok "TR: AC4 a PR changing $p (list entry $n) ⇒ ESCALATED trusted_root_changed before any spawn, the comment names $want" \
    || no "TR: AC4 $p ⇒$TR_WHY"
done

# AC5: a deleted rules file and a renamed CLAUDE.md (both sides of a rename are read: --no-renames)
TR_DEL="$(tr_head 'tg rm -q .agent/rules/process.json')"
tr_case "$TR_DEL"
tr_refused trusted_root_changed '- `.agent/rules/process.json`' && ok "TR: AC5 a PR deleting .agent/rules/process.json ⇒ trusted_root_changed" \
  || no "TR: AC5 delete ⇒$TR_WHY"
TR_REN="$(tr_head 'tg mv CLAUDE.md notes.md')"
tr_case "$TR_REN"
tr_refused trusted_root_changed '- `claude.md`' && ok "TR: AC5 a PR renaming CLAUDE.md ⇒ trusted_root_changed naming claude.md" \
  || no "TR: AC5 rename ⇒$TR_WHY"

# AC7: a fork PR changing CLAUDE.md ⇒ trusted_root_changed wins over fork_no_push, and no session is spawned at all
TR_ROOTMD="$(tr_head 'printf "# changed\n" > CLAUDE.md')"
tr_case "$TR_ROOTMD" "$TR_META_FORK"
tr_refused trusted_root_changed '- `claude.md`' && ok "TR: AC7 a fork PR (isCrossRepository) changing CLAUDE.md ⇒ trusted_root_changed, never fork_no_push, no spawn" \
  || no "TR: AC7 fork ⇒$TR_WHY"
DRV_PR_IS_FORK=1 tr_case "$TR_ROOTMD"
tr_refused trusted_root_changed '- `claude.md`' && ok "TR: AC7 the launcher's review-only signal (LOOMWRIGHT_PR_IS_FORK=1) ⇒ trusted_root_changed too" \
  || no "TR: AC7 launcher fork ⇒$TR_WHY"

# AC8 (the real default read): a base the origin does not have ⇒ the fetch fails ⇒ trusted_root_unreadable naming it;
# a head the fetched refs do not hold ⇒ the classifier's bad_ref ⇒ trusted_root_unreadable naming it
tr_case "$TR_CLEAN" '{"baseRefName":"no-such-base","headRefName":"feature/widget-config","isCrossRepository":false}'
tr_refused trusted_root_unreadable 'fetch_failed: ' && ok "TR: AC8 a base the fetch cannot read ⇒ trusted_root_unreadable, the comment names fetch_failed" \
  || no "TR: AC8 fetch failure ⇒$TR_WHY"
# a base name git refuses as a branch (the dispatcher's step 3b check) ⇒ trusted_root_unreadable naming bad_base_ref,
# before any fetch (no FETCH_HEAD in the checkout)
tr_badbase() { # <base name> [<driver>]
  TR_DRV="${2:-}" tr_case "$TR_CLEAN" "$(jq -cn --arg b "$1" '{baseRefName: $b, headRefName: "feature/widget-config", isCrossRepository: false}')"
}
for b in -x a..b; do
  tr_badbase "$b"
  tr_refused trusted_root_unreadable "bad_base_ref: $b" && [ ! -e "$C_ROOT/.git/FETCH_HEAD" ] \
    && ok "TR: AC8 a base name git refuses ('$b') ⇒ trusted_root_unreadable naming bad_base_ref, no fetch" \
    || no "TR: AC8 bad base '$b' ⇒$TR_WHY$([ -e "$C_ROOT/.git/FETCH_HEAD" ] && printf ' fetched')"
done
setup_case "$FIX/converged-ready"
{ tg init -q "$C_ROOT" && tg -C "$C_ROOT" remote add origin "$TR_O" && trg push -qf origin "$TR_CLEAN:refs/pull/7/head"; } >/dev/null 2>&1
DRV_TRUSTED_ROOT_CMD="" drv "$DRIVER" --start drain   # the gh head (SHA_A) is a commit nothing holds
tr_refused trusted_root_unreadable 'unclassifiable: bad_ref' && ok "TR: AC8 a head the fetched refs do not hold ⇒ trusted_root_unreadable, the comment names unclassifiable: bad_ref" \
  || no "TR: AC8 bad_ref ⇒$TR_WHY"

# AC8 (stubbed answers through the seam): every answer that is not one clean JSON list is unreadable, never clean
# tr_stub <answer text> — converged-ready with RH_TRUSTED_ROOT_CMD a stand-in printing <answer> (argv to $C/tr.argv)
tr_stub() {
  setup_case "$FIX/converged-ready" || return 1
  printf '%s' "$1" > "$C/tr.answer"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" > "%s/tr.argv"\ncat "%s/tr.answer"\n' "$C" "$C" > "$C_BIN/trfix"; chmod +x "$C_BIN/trfix"
  DRV_TRUSTED_ROOT_CMD="$C_BIN/trfix" drv "${TR_DRV:-$DRIVER}" --start drain
}
tr_stub '{"trusted_root":[],"source":"classify-risk.sh"}'
tr_proceeds && case "$(cat "$C/tr.argv")" in "main $SHA_A --root $C_ROOT"|"main $SHA_A --root $C_ROOT_P") true ;; *) false ;; esac \
  && ok "TR: the seam is called as <base> <head sha> --root <checkout>, and a clean answer goes on" \
  || no "TR: seam argv '$(cat "$C/tr.argv" 2>/dev/null)' (want 'main $SHA_A --root <the sandbox root>'), rc $RCV $(jq -c '{do,what}' <<<"$OUT" 2>/dev/null)"
tr_stub '{"trusted_root":null,"reasons":["unclassifiable: git_failed"],"source":"classify-risk.sh"}'
tr_refused trusted_root_unreadable 'unclassifiable: git_failed' && ok "TR: AC8 an unclassifiable classifier answer ⇒ trusted_root_unreadable with its reason on the comment" \
  || no "TR: AC8 unclassifiable ⇒$TR_WHY"
tr_stub ''
tr_refused trusted_root_unreadable 'printed nothing' && ok "TR: AC8 an empty-output classifier ⇒ trusted_root_unreadable (never clean)" \
  || no "TR: AC8 empty output ⇒$TR_WHY"
for ans in 'not json' '{"trusted_root":[1]}' '{"high_risk":false}' '[]' '{"trusted_root":[]}
{"trusted_root":[]}'; do
  tr_stub "$ans"
  tr_refused trusted_root_unreadable 'trusted_root_unreadable — ' && ok "TR: AC8 the answer '$(printf '%s' "$ans" | tr '\n' '|')' ⇒ trusted_root_unreadable" \
    || no "TR: AC8 answer '$(printf '%s' "$ans" | tr '\n' '|')' ⇒$TR_WHY"
done
# the path list is capped on the comment (the count stays whole); the paths sit under the classifier's first
# `/`-terminated root-only entry
TR_DIR=""; for n in $TR_ROOT; do case "$n" in */) TR_DIR="$n"; break ;; esac; done
tr_stub "$(jq -cn --arg d "$TR_DIR" '{trusted_root: [range(0; 13) | $d + "f\(.).json"], source: "classify-risk.sh"}')"
tr_refused trusted_root_changed 'this PR changes 13 trusted-root file(s)' && grep -qxF -- "- \`${TR_DIR}f9.json\`" "$C/comments.log" \
  && ! grep -qF -- "${TR_DIR}f10.json" "$C/comments.log" && grep -qxF -- '- … and 3 more' "$C/comments.log" \
  && ok "TR: 13 paths ⇒ the comment names 10 and counts the rest" || no "TR: the capped list ⇒$TR_WHY $(tr '\n' '|' < "$C/comments.log" | cut -c1-300)"

# AC6: the head moves to a commit that changes CLAUDE.md ⇒ the next round refuses before any spawn
tr_moved() { # <driver> — fix-round-pushed: round 1 clean, the fix pushed, round 2's head answers claude.md
  local d="$1"
  setup_case "$FIX/fix-round-pushed" || return 1
  printf '%s\n' '{"trusted_root":[],"source":"classify-risk.sh"}' '{"trusted_root":["claude.md"],"source":"classify-risk.sh"}' > "$C/seq/trusted-root.lines"
  drv "$d" --start drain; drv "$d" --result-file "$FIX/fix-round-pushed/report-1.json"
  [ "$(jq -r '.what' <<<"$OUT" 2>/dev/null)" = "fix worker" ] || { TR_WHY=" round 1 did not reach the fix worker"; return 1; }
  drv "$d" --result-file "$FIX/fix-round-pushed/report-2.json"
  tr_refused trusted_root_changed '- `claude.md`' || return 1
  [ "$(grep -c '' "$C/trusted-root.log" 2>/dev/null)" = 2 ] && grep -q "^trusted-root main $SHA_B --root " <(sed -n 2p "$C/trusted-root.log") \
    || { TR_WHY=" trusted-root calls: $(tr '\n' '|' < "$C/trusted-root.log" 2>/dev/null)"; return 1; }
}
tr_moved "$DRIVER" && ok "TR: AC6 a head moved to a CLAUDE.md change ⇒ round 2 reads it and refuses before any spawn (one check per round)" \
  || no "TR: AC6 head move ⇒$TR_WHY; side: $(tr '\n' '|' < "$C/side.log" | cut -c1-300)"

# AC10: in all three docs the trusted-root check line comes before the first `git checkout "$HEAD_REF"` (within 10 lines)
TR_DOCS="commands/review-pr.md agents/review-pr.md skills/review-heal/SKILL.md"
tr_order() { # <plugin root> — prints each doc whose checkout is not preceded by the check
  local f t c
  for f in $TR_DOCS; do
    c="$(grep -nF -- 'git checkout "$HEAD_REF"' "$1/$f" | head -n 1 | cut -d: -f1)"
    t="$(grep -nF -- 'classify-risk.sh" --trusted-root' "$1/$f" | awk -F: -v c="${c:-0}" '$1 < c { l = $1 } END { print l + 0 }')"
    [ -n "$c" ] && [ "$t" -gt 0 ] && [ $((c - t)) -le 10 ] || printf '%s ' "$f"
  done
}
TR_BAD="$(tr_order "$REPO/loomwright")"
[ -z "$TR_BAD" ] && ok "TR: AC10 the trusted-root check precedes the head checkout in $TR_DOCS" || no "TR: AC10 doc order wrong in: $TR_BAD"

# mutation controls (build_mutant: 15-mutants.sh, the part before this one in the same pool group)
# tr_cr_mutant <name> <anchor> <replacement> — a scratch scripts dir: every file of $HERE linked, classify-risk.sh
# mutated (its anchor occurring once); prints that dir's driver path
tr_cr_mutant() {
  local d="$WORK/trcr-$1" e
  mkdir -p "$d"; for e in "$HERE"/*; do [ "$e" = "$TR_CR" ] || ln -s "$e" "$d/"; done
  [ "$(grep -cF -- "$2" "$TR_CR")" = 1 ] || return 1
  AN="$2" RE="$3" awk 'BEGIN { a = ENVIRON["AN"]; r = ENVIRON["RE"] }
    { i = index($0, a); if (i > 0 && !d) { $0 = substr($0, 1, i - 1) r substr($0, i + length(a)); d = 1 } print }' "$TR_CR" > "$d/classify-risk.sh"
  [ -s "$d/classify-risk.sh" ] && ! cmp -s "$TR_CR" "$d/classify-risk.sh" && bash -n "$d/classify-risk.sh" 2>/dev/null || return 1
  printf '%s' "$d/review-heal-next-step.sh"
}
if [ "${RH_SKIP_MUTANTS:-0}" != 1 ] && [ -z "${RH_CASES:-}" ]; then
  if ! declare -F build_mutant >/dev/null; then no "TR mutation controls: build_mutant is not defined (15-mutants.sh must run first)"
  else
    if m="$(build_mutant TR1 '  rh_trusted_root "$h" || return 0' '  :')"; then
      TR_DRV="$m" tr_case "$TR_FIRST"
      if tr_refused trusted_root_changed 'trusted_root_changed'; then no "MTR1: deleting the trusted-root call from rh_round left AC4 green"
      else ok "MTR1: deleting the trusted-root call from rh_round turns the AC4 refusal red"; fi
    else no "MTR1: mutant not built"; fi
    if m="$(build_mutant TR2 '$tail" "$1"' '" "$1"')"; then
      if run_golden trusted-root-changed-escalated "$m" 0; then no "MTR2: dropping the path list from the refusal comment left golden trusted-root-changed-escalated green"
      else ok "MTR2: dropping the path list from the refusal comment turns golden trusted-root-changed-escalated red"; fi
    else no "MTR2: mutant not built"; fi
    if m="$(build_mutant TR3 '  out="$(rh_trusted_root_call "$(st base)" "$1")"' '  out="$(rh_trusted_root_call "$(st base)" "$1")"; [ -n "$out" ] || return 0')"; then
      TR_DRV="$m" tr_stub ''
      if tr_refused trusted_root_unreadable 'printed nothing'; then no "MTR3: reading empty output as clean left the empty-output case green"
      else ok "MTR3: reading empty classifier output as clean turns the empty-output case red"; fi
    else no "MTR3: mutant not built"; fi
    if m="$(build_mutant TR4 '  rh_trusted_root "$h" || return 0' '  { [ "$(st round_opened)" = true ] || rh_trusted_root "$h"; } || return 0')"; then
      if tr_moved "$m"; then no "MTR4: checking only the first round left the head-move case green"
      else ok "MTR4: checking only while no round has opened turns the head-move case red"; fi
    else no "MTR4: mutant not built"; fi
    if m="$(build_mutant TR5 '  rh_trusted_root "$h" || return 0' '  { [ "$(st fork)" = true ] || rh_trusted_root "$h"; } || return 0')"; then
      TR_DRV="$m" tr_case "$TR_ROOTMD" "$TR_META_FORK"
      if tr_refused trusted_root_changed '- `claude.md`'; then no "MTR5: skipping the check on a fork left the fork case green"
      else ok "MTR5: skipping the check when st fork is true turns the fork case red"; fi
    else no "MTR5: mutant not built"; fi
    if m="$(tr_cr_mutant TR6 '  for n in $TR_ROOT_L; do' '  for n in ; do')"; then
      TR_DRV="$m" tr_case "$TR_ROOTCASE"
      if tr_refused trusted_root_changed 'trusted_root_changed'; then no "MTR6: a classifier applying only the any-depth half left the root-only AC4 case green"
      else ok "MTR6: a classifier applying only the TR_ANY_L half turns a root-only AC4 case red"; fi
    else no "MTR6: classifier mutant not built"; fi
    if m="$(tr_cr_mutant TR7 'diff --name-only --no-renames -z "$base...$head" > "$tmp/trpaths"' 'diff --name-only -z "$base...$head" > "$tmp/trpaths"')"; then
      TR_DRV="$m" tr_case "$TR_REN"
      if tr_refused trusted_root_changed '- `claude.md`'; then no "MTR7: dropping --no-renames left the rename case green"
      else ok "MTR7: dropping --no-renames from the trusted-root diff read turns the AC5 rename case red"; fi
    else no "MTR7: classifier mutant not built"; fi
    if m="$(build_mutant TR9 '  if [ -z "$1" ] || ! git -C "$ROOT" check-ref-format --branch "$1" </dev/null >/dev/null 2>&1; then' '  if false; then')"; then
      tr_badbase a..b "$m"
      if tr_refused trusted_root_unreadable 'bad_base_ref: a..b' && [ ! -e "$C_ROOT/.git/FETCH_HEAD" ]; then no "MTR9: dropping the base-name check left the bad-base case green"
      else ok "MTR9: dropping the base-name check from rh_trusted_root_call turns the bad-base case red"; fi
    else no "MTR9: mutant not built"; fi
    d="$WORK/tr-docs"; rm -rf "$d"; mkdir -p "$d/commands" "$d/agents" "$d/skills/review-heal"
    cp "$REPO/loomwright/commands/review-pr.md" "$d/commands/"; cp "$REPO/loomwright/agents/review-pr.md" "$d/agents/"
    cp "$REPO/loomwright/skills/review-heal/SKILL.md" "$d/skills/review-heal/"
    awk '/classify-risk\.sh" --trusted-root/ && !moved { held = held $0 "\n"; next }
         { print } /git checkout "\$HEAD_REF"/ && held != "" && !moved { printf "%s", held; moved = 1 }' \
      "$REPO/loomwright/commands/review-pr.md" > "$d/commands/review-pr.md"
    if cmp -s "$REPO/loomwright/commands/review-pr.md" "$d/commands/review-pr.md"; then no "MTR8: doc-order mutant unchanged"
    elif [ -n "$(tr_order "$d")" ]; then ok "MTR8: moving the --trusted-root line below the checkout in commands/review-pr.md turns AC10 red"
    else no "MTR8: moving the --trusted-root line below the checkout left AC10 green"; fi
  fi
fi
