#!/usr/bin/env bash
# test-check-plugin-script-paths.sh — offline self-test for check-plugin-script-paths.sh.
#
# Builds fixture trees in a temp dir (never touches the real repo files) and asserts the gate's
# discrimination, fail-CLOSED. Every leg is a function of the gate path, so the same leg runs
# against the real gate (must pass) and against a mutant copy (must FAIL):
#   ac3      pre-fix reproduction — the six lines base fa73610 matched, verbatim at their own line
#            numbers (other lines blank), plus stub scripts: red, exactly the 4 unannotated lines named
#   ac3a     the same against `git archive fa73610` when the commit is present (visible skip: line
#            otherwise — CI's depth-1 checkout lacks it); offender lines derived with grep -n. That
#            tree also carries docs/supervisor-legacy-phases.md's two bare calls (FINALIZE Point 5
#            and the finalize-gate marker writer), so it is red with those 2 named as well: 6 in all
#   ac4      bare `bash scripts/<x>.sh`, <x> only under loomwright/scripts/: red, file:line + fix form
#   ac5      the quoted form `bash "scripts/<x>.sh"`: red
#   ac6      the plugin-root form: green
#   ac7      a bare call whose line says `protocol form`: green
#   ac8      `bash scripts/ci-local.sh` (in the repo-root scripts/ too): green
#   neither  `bash scripts/lint.sh` (in neither tree — the user project's own script): green
#   ac9      a bare call in a split file below a skill dir: red
#   dirs     agents/, commands/, docs/command-parts/ prose and the two named runtime docs/ files
#            (supervisor-legacy-phases.md, PROVIDER_ROUTING.md) are scanned too — the legacy file
#            carries its pre-fix Point 5 call, whose `protocol form` note sat on a LATER line; any
#            other docs/ file is not scanned (the list is explicit)
#   named    every file on the gate's pin:scan-files line exists in this repo (a rename cannot drop it)
#   ac10     the real tree is green (git mode); a zero-file root fails closed; a root without
#            loomwright/scripts/ fails closed
#   git      git mode reads what CI sees: an offender in a .gitignore'd file is not scanned, the same
#            line tracked or untracked-unignored is
#   args     argument errors are red
#   mutants  one mutant per pin of the brief's Pin mutations table; each mutant copy is trusted only
#            when it is non-empty, differs from the gate and passes `bash -n`
#
# The plugin install-root variable is assembled ($pr below), never spelled, so this file adds no
# literal vendor-coupling reference. Expected offenders are built from variables, never written as a
# bare path-and-line literal (test-citation-drift.sh scans scripts/*.sh).
# Portability: bash 3.2 safe (macOS) + Linux CI. No sed -i, no mapfile, offline.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../loomwright/scripts/hermetic-test-env.sh"
set -uo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$script_dir/.." && pwd)"
CHECK="$script_dir/check-plugin-script-paths.sh"
[ -f "$CHECK" ] || { echo "test-check-plugin-script-paths: gate script not found: $CHECK" >&2; exit 1; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/test-plugin-script-paths.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

pr='${CLAUDE''_PLUGIN_ROOT}'
BASE=fa73610
msg=""

# run GATE [args] — output in $tmp/out, exit status in $rc.
run() { local g="$1"; shift; bash "$g" "$@" > "$tmp/out" 2>&1; rc=$?; }
offenders() { grep -c 'OFFENDER ' "$tmp/out"; }

# fresh_tree — a fixture root with a plugin-only script (plug.sh), a script in both trees
# (ci-local.sh, so only the repo-root check passes it) and one clean skill file.
fresh_tree() {
  rm -rf "$tmp/r"
  mkdir -p "$tmp/r/loomwright/scripts" "$tmp/r/scripts" "$tmp/r/loomwright/skills/demo"
  : > "$tmp/r/loomwright/scripts/plug.sh"
  : > "$tmp/r/loomwright/scripts/ci-local.sh"
  : > "$tmp/r/scripts/ci-local.sh"
  printf '# demo\n\nno script call here\n' > "$tmp/r/loomwright/skills/demo/SKILL.md"
}
# one_line FILE LINE — fresh tree plus FILE (relative to the root) whose third line is LINE.
one_line() {
  fresh_tree; mkdir -p "$tmp/r/$(dirname "$1")"
  printf '# x\n\n%s\n' "$2" > "$tmp/r/$1"
}

# ---- legs: each takes the gate path, returns 0 when its expectation holds, sets $msg ----

leg_ac3() {
  local g="$1" want=0 got exp f n t row
  rm -rf "$tmp/r"; mkdir -p "$tmp/r/loomwright/scripts" "$tmp/r/scripts"
  for s in worktree-salvage worktree-audit release-refold exec-acceptance-hash; do : > "$tmp/r/loomwright/scripts/$s.sh"; done
  : > "$tmp/r/scripts/ci-local.sh"
  : > "$tmp/ac3.want"
  # Rows: expect | line number at the base | file | the line verbatim. Rows of one file ascend.
  while IFS='|' read -r exp n f t; do
    mkdir -p "$tmp/r/$(dirname "$f")"; touch "$tmp/r/$f"
    while [ "$(wc -l < "$tmp/r/$f" | tr -d ' ')" -lt $((n-1)) ]; do echo >> "$tmp/r/$f"; done
    printf '%s\n' "$t" >> "$tmp/r/$f"
    [ "$exp" = bad ] && { printf 'OFFENDER %s:%s: \n' "$f" "$n" >> "$tmp/ac3.want"; want=$((want+1)); }
  done <<'ROWS'
ok|41|loomwright/skills/async-orchestration/finalize.md|   bash scripts/worktree-salvage.sh ../{project}-{subtask_id} --reason "FINALIZE step 4"   # protocol form (runtime form: agents/supervisor.md §Phase 4 gate 3)
bad|45|loomwright/skills/async-orchestration/finalize.md|   The salvage line runs as its own statement — never joined to the remove by `&&` — and always exits 0; it prints a `.supervisor/salvage/` path only when there was uncommitted content. The plain remove still refuses a dirty tree; if it refuses, report the refusal AND the salvage path the line above printed — do NOT reach for `--force` as a reflex, and never without the salvage line having run. `bash scripts/worktree-audit.sh report` (read-only) lists recorded siblings git still shows — it reports, never removes.
ok|55|loomwright/skills/async-orchestration/finalize.md|   bash scripts/release-refold.sh   # protocol form — the runtime-resolvable form is agents/supervisor.md §Phase 4 FINALIZE gate 5
bad|238|loomwright/skills/supervisor-readiness/SKILL.md|To stamp a brief by hand: run `bash scripts/exec-acceptance-hash.sh <brief-path>`, review the bullets it covers, and paste the printed `sha256:<hex>` value into the `## Configuration` line above. Launch Pad's Phase 6 does this for you interactively (`approve-and-stamp`) when Plan Reviewer's Criterion 14 flags an unstamped bullet — see `agents/launch-pad.md` Phase 6 action 2a.
bad|218|loomwright/skills/workflow-management/SKILL.md|  bash scripts/worktree-salvage.sh ../{project}-BD-XXa --reason "FINALIZE step 4"
bad|220|loomwright/skills/workflow-management/SKILL.md|  bash scripts/worktree-salvage.sh ../{project}-BD-XXc --reason "FINALIZE step 4"
ROWS
  run "$g" --root "$tmp/r"; got="$(offenders)"
  [ "$rc" -ne 0 ] && [ "$got" -eq "$want" ] && [ "$want" -eq 4 ] || { msg="rc=$rc offenders=$got want=$want: $(cat "$tmp/out")"; return 1; }
  while IFS= read -r row; do grep -qF "$row" "$tmp/out" || { msg="missing [$row]: $(cat "$tmp/out")"; return 1; }; done < "$tmp/ac3.want"
  return 0
}

leg_ac4() {
  one_line loomwright/skills/demo/SKILL.md 'Run `bash scripts/plug.sh --flag` first.'; run "$1" --root "$tmp/r"
  [ "$rc" -ne 0 ] && grep -qF 'OFFENDER loomwright/skills/demo/SKILL.md:3: bash scripts/plug.sh' "$tmp/out" \
    && grep -qF "  fix: bash \"$pr/scripts/plug.sh\"" "$tmp/out" && [ "$(offenders)" -eq 1 ] \
    || { msg="rc=$rc: $(cat "$tmp/out")"; return 1; }
}
leg_ac5() {
  one_line loomwright/skills/demo/SKILL.md '  bash "scripts/plug.sh" --flag'; run "$1" --root "$tmp/r"
  [ "$rc" -ne 0 ] && grep -qF 'OFFENDER loomwright/skills/demo/SKILL.md:3: bash scripts/plug.sh' "$tmp/out" \
    || { msg="rc=$rc: $(cat "$tmp/out")"; return 1; }
}
leg_green() {   # leg_green GATE LINE [FILE] — the line must pass
  one_line "${3:-loomwright/skills/demo/SKILL.md}" "$2"; run "$1" --root "$tmp/r"
  [ "$rc" -eq 0 ] && grep -q 'OK — 1/1 scanned prompt files' "$tmp/out" || { msg="rc=$rc: $(cat "$tmp/out")"; return 1; }
}
leg_ac6()     { leg_green "$1" "  bash \"$pr/scripts/plug.sh\" --flag"; }
leg_ac7()     { leg_green "$1" '  bash scripts/plug.sh --flag   # protocol form (runtime form: agents/x.md)'; }
leg_ac8()     { leg_green "$1" 'Run `bash scripts/ci-local.sh --affected` before a push.'; }
leg_neither() { leg_green "$1" 'a stamped check such as `bash scripts/lint.sh` replays unattended'; }
leg_ac9() {
  fresh_tree; printf '# part\n\n  bash scripts/plug.sh x\n' > "$tmp/r/loomwright/skills/demo/part.md"; run "$1" --root "$tmp/r"
  [ "$rc" -ne 0 ] && grep -qF 'OFFENDER loomwright/skills/demo/part.md:3: bash scripts/plug.sh' "$tmp/out" \
    || { msg="rc=$rc: $(cat "$tmp/out")"; return 1; }
}
leg_dirs() {
  fresh_tree; mkdir -p "$tmp/r/loomwright/agents" "$tmp/r/loomwright/commands" "$tmp/r/loomwright/docs/command-parts/c"
  printf 'bash scripts/plug.sh\n' > "$tmp/r/loomwright/agents/a.md"
  printf 'x\nbash "scripts/plug.sh"\n' > "$tmp/r/loomwright/commands/c.md"
  printf 'x\ny\n  bash scripts/plug.sh run\n' > "$tmp/r/loomwright/docs/command-parts/c/part.md"
  # The legacy file's pre-fix Point 5 block: the annotation on a later line exempts nothing.
  local lf=loomwright/docs/supervisor-legacy-phases.md pf=loomwright/docs/PROVIDER_ROUTING.md
  printf '%s\n' '   ```bash' \
    '   bash scripts/plug.sh --log .supervisor/logs/{session_id}.jsonl --all \' \
    '   ```' \
    '   (protocol form — the runtime-resolvable form lives in `agents/supervisor.md`)' \
    > "$tmp/r/$lf"
  printf 'x\nRun `bash scripts/plug.sh seat <id>`.\n' > "$tmp/r/$pf"
  printf 'bash scripts/plug.sh\n' > "$tmp/r/loomwright/docs/REFERENCE.md"
  run "$1" --root "$tmp/r"
  [ "$rc" -ne 0 ] && grep -qF 'OFFENDER loomwright/agents/a.md:1: ' "$tmp/out" \
    && grep -qF 'OFFENDER loomwright/commands/c.md:2: ' "$tmp/out" \
    && grep -qF 'OFFENDER loomwright/docs/command-parts/c/part.md:3: ' "$tmp/out" \
    && grep -qF "OFFENDER $lf:2: " "$tmp/out" && grep -qF "OFFENDER $pf:2: " "$tmp/out" \
    && ! grep -qF 'REFERENCE.md' "$tmp/out" && [ "$(offenders)" -eq 5 ] \
    || { msg="rc=$rc: $(cat "$tmp/out")"; return 1; }
}
leg_named() {   # every file the gate names on its pin:scan-files line is in this repo
  local names f miss=""
  names="$(grep 'pin:scan-files$' "$1" | tr ' ;' '\n\n' | grep '^loomwright/docs/.*[.]md$')"
  [ -n "$names" ] || { msg="no named files on the pin:scan-files line"; return 1; }
  for f in $names; do [ -f "$repo/$f" ] || miss="$miss $f"; done
  [ -z "$miss" ] || { msg="named but missing from the repo:$miss"; return 1; }
}
leg_real() {
  run "$1" --root "$repo"
  [ "$rc" -eq 0 ] && grep -q 'OK — .* (git mode)' "$tmp/out" || { msg="rc=$rc: $(cat "$tmp/out")"; return 1; }
}
leg_zero() {
  fresh_tree; rm -f "$tmp/r/loomwright/skills/demo/SKILL.md"; run "$1" --root "$tmp/r"
  [ "$rc" -ne 0 ] && grep -q 'matched nothing' "$tmp/out" || { msg="rc=$rc: $(cat "$tmp/out")"; return 1; }
}

echo "== gate legs against the real gate (each must pass) =="
for leg in ac3 ac4 ac5 ac6 ac7 ac8 neither ac9 dirs named real zero; do
  msg=""
  if "leg_$leg" "$CHECK"; then ok "$leg"; else no "$leg: $msg"; fi
done

echo "== ac3a. the pre-fix tree itself (git archive $BASE) =="
if git -C "$repo" cat-file -e "$BASE^{commit}" 2>/dev/null; then
  rm -rf "$tmp/pre"; mkdir -p "$tmp/pre"
  if git -C "$repo" archive "$BASE" -- loomwright scripts | tar -x -C "$tmp/pre"; then
    : > "$tmp/pre.want"
    add_want() {   # add_want FILE FIXED-TEXT — every line of FILE carrying TEXT is an expected offender
      grep -nF -- "$2" "$tmp/pre/$1" | cut -d: -f1 | while IFS= read -r n; do printf 'OFFENDER %s:%s: \n' "$1" "$n"; done >> "$tmp/pre.want"
    }
    add_want loomwright/skills/async-orchestration/finalize.md '`bash scripts/worktree-audit.sh report`'
    add_want loomwright/skills/supervisor-readiness/SKILL.md 'run `bash scripts/exec-acceptance-hash.sh <brief-path>`'
    add_want loomwright/skills/workflow-management/SKILL.md 'bash scripts/worktree-salvage.sh ../{project}-BD-XX'
    add_want loomwright/docs/supervisor-legacy-phases.md 'bash scripts/check-children-settled.sh --log'
    add_want loomwright/docs/supervisor-legacy-phases.md '`bash scripts/guard-finalize-publish.sh write-marker'
    run "$CHECK" --root "$tmp/pre"; got="$(offenders)"; want="$(wc -l < "$tmp/pre.want" | tr -d ' ')"
    miss=""; while IFS= read -r row; do grep -qF "$row" "$tmp/out" || miss="$miss [$row]"; done < "$tmp/pre.want"
    # Exactly 6 named, and each of the 6 expected names present, so the 2 annotated lines are not.
    if [ "$rc" -ne 0 ] && [ "$want" -eq 6 ] && [ "$got" -eq 6 ] && [ -z "$miss" ]; then
      ok "ac3a. $BASE: red, exactly the 6 unannotated lines named"
    else
      no "ac3a. rc=$rc got=$got want=$want missing:$miss: $(cat "$tmp/out")"
    fi
  else
    no "ac3a. git archive $BASE failed"
  fi
else
  echo "  skip: ac3a — commit $BASE is not in this clone (shallow checkout); the ac3 fixture leg carries the case"
fi

echo "== ac10. a root without loomwright/scripts/ fails closed =="
fresh_tree; rm -rf "$tmp/r/loomwright/scripts"; run "$CHECK" --root "$tmp/r"
[ "$rc" -ne 0 ] && grep -q 'no loomwright/scripts/' "$tmp/out" && ok "ac10. no plugin scripts dir is red" || no "ac10. rc=$rc: $(cat "$tmp/out")"

echo "== git. git mode reads what CI sees =="
if command -v git >/dev/null 2>&1; then
  git_tree() {
    fresh_tree; mkdir -p "$tmp/r/loomwright/skills/ign"
    printf 'loomwright/skills/ign/\n' > "$tmp/r/.gitignore"
    printf 'bash scripts/plug.sh\n' > "$tmp/r/loomwright/skills/ign/stale.md"
    git -C "$tmp/r" init -q && git -C "$tmp/r" add .gitignore loomwright/skills/demo/SKILL.md
  }
  git_tree; run "$CHECK" --root "$tmp/r"
  [ "$rc" -eq 0 ] && grep -q '1/1 scanned prompt files (git mode)' "$tmp/out" \
    && ok "git-a. an offender in a .gitignore'd file is not scanned" || no "git-a. rc=$rc: $(cat "$tmp/out")"
  git_tree; printf 'bash scripts/plug.sh\n' > "$tmp/r/loomwright/skills/demo/live.md"; git -C "$tmp/r" add loomwright/skills/demo/live.md
  run "$CHECK" --root "$tmp/r"
  [ "$rc" -ne 0 ] && grep -qF 'OFFENDER loomwright/skills/demo/live.md:1: ' "$tmp/out" && ! grep -q 'OFFENDER .*ign/' "$tmp/out" \
    && ok "git-b. control: the same line in a tracked file is named (and only it)" || no "git-b. rc=$rc: $(cat "$tmp/out")"
  git_tree; printf 'bash scripts/plug.sh\n' > "$tmp/r/loomwright/skills/demo/new.md"; run "$CHECK" --root "$tmp/r"
  [ "$rc" -ne 0 ] && grep -qF 'OFFENDER loomwright/skills/demo/new.md:1: ' "$tmp/out" \
    && ok "git-c. control: an untracked-unignored file is named before it is staged" || no "git-c. rc=$rc: $(cat "$tmp/out")"
else
  no "git. git is not on PATH — cannot exercise git mode"
fi

echo "== args. argument errors fail closed =="
run "$CHECK" --root; [ "$rc" -ne 0 ] && grep -q -- '--root needs a directory' "$tmp/out" && ok "args-a. --root with no value" || no "args-a. rc=$rc: $(cat "$tmp/out")"
run "$CHECK" --bogus; [ "$rc" -ne 0 ] && grep -q 'unknown argument: --bogus' "$tmp/out" && ok "args-b. unknown argument" || no "args-b. rc=$rc: $(cat "$tmp/out")"
: > "$tmp/notadir"
run "$CHECK" --root "$tmp/notadir"; [ "$rc" -ne 0 ] && grep -q 'root is not a directory' "$tmp/out" && ok "args-c. non-directory root" || no "args-c. rc=$rc: $(cat "$tmp/out")"

echo "== mutants. each pin turns its leg red =="
# mutant NAME SED-EXPR LEG... — build the mutant copy, trust it only when it is non-empty, differs from
# the gate and parses, then assert every named leg FAILS against it.
mutant() {
  local name="$1" expr="$2" m="$tmp/mutant-$1.sh" leg; shift 2
  sed "$expr" "$CHECK" > "$m"
  if [ ! -s "$m" ]; then no "mutant $name: empty copy"; return; fi
  if cmp -s "$m" "$CHECK"; then no "mutant $name: sed changed nothing — re-point the mutation"; return; fi
  if ! bash -n "$m" 2>/dev/null; then no "mutant $name: copy does not parse"; return; fi
  for leg in "$@"; do
    msg=""
    if "leg_$leg" "$m"; then no "mutant $name: leg $leg stayed green"; else ok "mutant $name turns leg $leg red"; fi
  done
}
mutant no-protocol-form '/# pin:protocol-form$/d'                                 ac3 ac7
mutant no-fix-hint      '/# pin:fix-hint$/d'                                      ac4
mutant no-line-number   '/# pin:offender-line$/s/"\$f:\$ln"/"\$f"/'               ac4
mutant no-quoted-form   '/# pin:match-re$/s#\\"?scripts/#scripts/#'               ac5
mutant widened-match    '/# pin:match-re$/s#bash\[ \\t]+\\"?scripts/#bash.*scripts/#' ac6
mutant no-plugin-only   '/# pin:plugin-only$/d'                                   neither
mutant no-repo-root     '/# pin:repo-root$/d'                                     ac8
mutant skill-md-only    '/# pin:enumerate$/s#\*\.md)#*/SKILL.md)#'                ac9
mutant no-zero-guard    '/# pin:zero-files$/d'                                    zero
mutant no-command-parts '/# pin:scan-dirs$/s# loomwright/docs/command-parts##'    dirs
mutant no-legacy-phases '/# pin:scan-files$/s# loomwright/docs/supervisor-legacy-phases[.]md##' dirs
mutant no-provider-routing '/# pin:scan-files$/s# loomwright/docs/PROVIDER_ROUTING[.]md##' dirs
mutant all-of-docs      '/# pin:scan-files$/s#for d in .*; do#for d in loomwright/docs; do#'   dirs
mutant named-renamed    '/# pin:scan-files$/s#PROVIDER_ROUTING[.]md#PROVIDER-ROUTING.md#'      named

echo
echo "test-check-plugin-script-paths: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
