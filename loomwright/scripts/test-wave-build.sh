#!/usr/bin/env bash
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
# test-wave-build.sh — hermetic self-tests for automate-wave.sh `wave-build` (the one writer of a wave
# branch). Fixture: a bare fake origin + a "primary" clone holding the items, a stub
# scripts/ci-local.sh + scripts/bump-version.sh and a plugin.json; lanes made by the REAL
# `automate-lanes.sh lane-create` (meta-sync / setup-memory / policy stubbed through its seams), each
# lane's feature branch pushed to the fake origin and its run file parked by hand. `gh` is a PATH stub
# answering `pr view`, `pr list` and `pr create` (argv recorded) — any `pr merge` or `api` call is
# recorded as FORBIDDEN and fails the suite. The real automate-helpers.sh runs progress-append and
# reconcile-item. No network, no real gh.
#
# Groups: W1 happy path (base, planner order, exact shas, ci in the worktree, release last, push, one
#   pr create, Progress line, worktree removed, primary byte-identical) · W2 idempotent re-run (done) ·
#   W3 refusals (PR not OPEN, lane not parked, branch on origin, local branch, live lock) — nothing
#   created · W4 STOPs (ci failure, bump failure, conflict) — nothing pushed, worktree kept · W5 no
#   ci-local / no bump-version ⇒ skipped lines, PR still opened · W6 static guards + mutation controls ·
#   W10 a conflict on a file .agent/generated-files.tsv declares is regenerated (mixed / failing ⇒ STOP) ·
#   W15 the wave PR title: item slugs and the real wave number, from run automate-2026-12-09-005520's lane rows ·
#   W16 ci_gate: github ⇒ only --early, affected ⇒ --affected, local / empty / unknown ⇒ the full run, a refused
#   flag ⇒ the full run said in a line, a red --early STOPs, the real reader on a non-GitHub origin ⇒ full
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="$HERE/automate-wave.sh"
L="$HERE/automate-lanes.sh"
T="$(cd "$(mktemp -d)" && pwd -P)"
SLEEP_PID=""
cleanup() { [ -n "$SLEEP_PID" ] && kill "$SLEEP_PID" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$3] got [$2]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "missing [$3] in [$(printf '%s' "$2" | head -c 900)]" ;; esac; }
hasnt() { case "$2" in *"$3"*) bad "$1" "unexpected [$3]" ;; *) ok "$1" ;; esac; }

export HOME="$T/home"; mkdir -p "$HOME" "$T/tmp"
export TMPDIR="$T/tmp"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_NOSYSTEM=1
unset LOOMWRIGHT_GH_BIN LOOMWRIGHT_LANES_HELPERS
export WB_T="$T"

# ---- stubs ------------------------------------------------------------------------------------------
BIN="$T/bin"; mkdir -p "$BIN" "$T/gh"
echo '[]' > "$T/gh/prs.json"
cat > "$BIN/gh" <<'EOF'
#!/usr/bin/env bash
G="$WB_T/gh"; echo "gh $*" >> "$G/calls"
case "$1 ${2:-}" in
  "pr view")
    n="${3##*/}"; st="$(cat "$G/state.$n" 2>/dev/null)"; st="${st:-OPEN}"; sha="$(cat "$G/head.$n" 2>/dev/null)"
    ma=null; [ "$st" = MERGED ] && ma='"2026-10-11T00:00:00Z"'
    printf '{"state":"%s","mergedAt":%s,"headRefOid":"%s"}\n' "$st" "$ma" "$sha" ;;
  "pr list")
    [ -n "${STUB_LIST_FAIL:-}" ] && exit 1
    h=""; while [ "$#" -gt 0 ]; do [ "$1" = --head ] && h="$2"; shift; done
    jq -c --arg h "$h" '[.[] | select(.headRefName == $h)]' "$G/prs.json" ;;
  "pr create")
    [ -n "${STUB_CREATE_FAIL:-}" ] && { echo "gh $*" >> "$G/create-failed"; echo "pull request create failed: stub" >&2; exit 1; }
    k="$(ls "$G" | grep -c '^create\.')"; k=$((k + 1)); h=""
    for a in "$@"; do printf '%s\n' "$a"; done > "$G/create.$k"
    while [ "$#" -gt 0 ]; do [ "$1" = --head ] && h="$2"; shift; done
    url="https://github.com/o/r/pull/$((900 + k))"
    jq -c --arg h "$h" --arg u "$url" --argjson n "$((900 + k))" '. + [{number: $n, url: $u, state: "OPEN", headRefName: $h}]' \
      "$G/prs.json" > "$G/prs.tmp" && mv "$G/prs.tmp" "$G/prs.json"
    echo "$url" ;;
  "pr diff") n="${3##*/}"; cat "$G/diff.$n" 2>/dev/null || exit 1 ;;
  "pr merge"|"api "*) echo "FORBIDDEN gh $*" >> "$G/FORBIDDEN"; exit 1 ;;
  *) echo "FORBIDDEN-UNKNOWN gh $*" >> "$G/FORBIDDEN"; exit 1 ;;
esac
EOF
cat > "$T/meta-sync.sh" <<'EOF'
#!/usr/bin/env bash
# `status` (wave-build step 4c) answers from $WB_T/meta-status (else synced) and logs its --root; all else exit 0
if [ "${1:-}" = status ]; then
  r=""; while [ "$#" -gt 0 ]; do [ "$1" = --root ] && r="$2"; shift; done; echo "$r" >> "$WB_T/meta-status.calls"
  [ "${STUB_META_STATUS_RC:-0}" = 0 ] || exit "$STUB_META_STATUS_RC"
  [ -z "${STUB_META_FAIL_ROOT:-}" ] || [ "$r" != "$STUB_META_FAIL_ROOT" ] || exit 1
  cat "$WB_T/meta-status" 2>/dev/null || echo "synced 0000000 on loomwright-meta"
fi
exit 0
EOF
cat > "$T/setup-memory.sh" <<'EOF'
#!/usr/bin/env bash
echo "${STUB_MODE:-off}"
EOF
cat > "$T/policy.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$BIN/gh" "$T"/*.sh
export PATH="$BIN:$PATH"
export LOOMWRIGHT_LANES_META_SYNC="$T/meta-sync.sh" LOOMWRIGHT_LANES_SETUP_MEMORY="$T/setup-memory.sh" LOOMWRIGHT_LANES_POLICY="$T/policy.sh"

# ---- fixture: origin + primary ------------------------------------------------------------------------
ORIGIN="$T/origin.git"; P="$T/work/primary"
git init -q --bare "$ORIGIN"; git --git-dir="$ORIGIN" symbolic-ref HEAD refs/heads/main
git init -q "$P"; git -C "$P" checkout -q -b main
printf '.supervisor/*\n.claude/settings.local.json\n' > "$P/.gitignore"
IA="reqs/parallel-automate/21-a.md"; IB="reqs/parallel-automate/22-b.md"
mkdir -p "$P/reqs/parallel-automate" "$P/scripts" "$P/loomwright/.claude-plugin" "$P/changelog.d"
echo "# a" > "$P/$IA"; echo "# b" > "$P/$IB"; echo base > "$P/shared.txt"
printf '{\n  "name": "fixture",\n  "version": "1.0.0"\n}\n' > "$P/loomwright/.claude-plugin/plugin.json"
printf '<!-- bump: minor -->\nfixture fragment\nbody\n' > "$P/changelog.d/x.md"
cat > "$P/scripts/ci-local.sh" <<'EOF'
#!/usr/bin/env bash
echo "$PWD" >> "$WB_T/ci.calls"; echo "${1:-full}" >> "$WB_T/ci.args"
# STUB_CI_REFUSE_FLAG: refuse any flag as a usage error (a project whose ci-local.sh predates --early)
if [ -n "${STUB_CI_REFUSE_FLAG:-}" ] && [ -n "${1:-}" ]; then echo "ci-local: unknown argument: $1 (try --help)" >&2; exit 2; fi
if [ "${STUB_CI_RC:-0}" = 0 ]; then echo "ci-local${1:+ $1}: PASS after 3s (stub)"; exit 0; fi
echo "ci-local: FAIL (stub)"; exit "$STUB_CI_RC"
EOF
cat > "$P/scripts/bump-version.sh" <<'EOF'
#!/usr/bin/env bash
echo "$PWD" >> "$WB_T/bump.calls"
if [ "${STUB_BUMP_RC:-0}" != 0 ]; then echo "bump-version: refused — stub failure"; exit "$STUB_BUMP_RC"; fi
sed 's/"1.0.0"/"1.1.0"/' loomwright/.claude-plugin/plugin.json > plugin.tmp && mv plugin.tmp loomwright/.claude-plugin/plugin.json
rm -f changelog.d/x.md
echo "bump-version: bumped 1.0.0 -> 1.1.0 (minor, from fragments); folded 1 fragment(s): changelog.d/x.md"
EOF
git -C "$P" add -A; git -C "$P" commit -qm init
git -C "$P" remote add origin "$ORIGIN"; git -C "$P" push -q -u origin main 2>/dev/null
git -C "$P" remote set-head origin -a >/dev/null 2>&1
mkdir -p "$P/.supervisor/automate"
MAIN0="$(git -C "$P" rev-parse HEAD)"

# mk_parent <run_id> [<## Current wave line>] — a parent run file
mk_parent() {
  printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- parallel: 2\n\n## Queue\n- [ ] %s\n- [ ] %s\n\n## Current\n- item: null | status: null\n%s\n## Progress\n' \
    "$1" "$IA" "$IB" "${2:+$2
}" > "$P/.supervisor/automate/$1.md"
}
# solo <parent runfile> <command…> — run it with every other run file and lane table of $P set aside, then put back: the
# parents share their items, and lane-create refuses an item another run is building (test-automate-elsewhere.sh).
solo() {
  local rf="$1" d hold f rc; shift; d="$(dirname "$rf")"; hold="$(mktemp -d "$T/solo.XXXXXX")"
  for f in "$d"/*.md "$d"/*.lanes; do
    case "$f" in "$rf"|"${rf%.md}.lanes") continue ;; esac
    [ ! -f "$f" ] || mv "$f" "$hold/"
  done
  "$@"; rc=$?
  for f in "$hold"/*; do [ ! -f "$f" ] || mv "$f" "$d/"; done
  rmdir "$hold"; return "$rc"
}
# mk_lane <parent> <n> <item> <pr number> <file> <content> — lane-create, then a pushed feature branch
# carrying one commit, the lane table row moved to `launched`, the run file parked awaiting_merge.
mk_lane() {
  local parent="$1" n="$2" item="$3" pr="$4" f="$5" c="$6" d tbl
  solo "$P/.supervisor/automate/$parent.md" bash "$L" lane-create "$P/.supervisor/automate/$parent.md" "$item" "$n" >/dev/null 2>&1 || bad "lane-create $parent L$n"
  d="$T/work/primary-lanes/$parent/L$n"; tbl="$P/.supervisor/automate/$parent.lanes"
  git -C "$d" checkout -q -b "feature/$parent-$n"; echo "$c" > "$d/$f"; git -C "$d" add "$f"; git -C "$d" commit -qm "lane $n work"
  git -C "$d" push -q origin "feature/$parent-$n" 2>/dev/null
  git -C "$d" rev-parse HEAD > "$T/gh/head.$pr"; printf '%s\n' "$f" > "$T/gh/diff.$pr"
  awk -F'\t' -v OFS='\t' -v l="L$n" '$1 == l { $8 = "launched" } { print }' "$tbl" > "$tbl.tmp" && mv "$tbl.tmp" "$tbl"
  park_lane "$parent" "$n" "$item" "$pr" awaiting_merge awaiting_merge
}
park_lane() { # <parent> <n> <item> <pr> <status> <pause_reason>
  printf '# Automate Run: %s-L%s\n\n## Status: paused\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: %s | pr: https://github.com/o/r/pull/%s | branch: feature/x\n- pause_reason: %s\n\n## Progress\n' \
    "$1" "$2" "$3" "$3" "$5" "$4" "$6" > "$T/work/primary-lanes/$1/L$2/.supervisor/automate/$1-L$2.md"
}
wb() { bash "$S" wave-build "$@" 2>&1; }
# pack_stop <run_id> [branch] — the merge_conflict STOP's tail after `in <files> — ` (the conflict pack and the --resolved step)
pack_stop() { printf "integrate it: edit each file under %s/files/ to keep both sides (wave-plan's conflict rules), then run wave-build %s --wave-branch %s --resolved; if it cannot be resolved safely, ask the owner ONE AUT-CONFLICT question" "$P/.supervisor/wave-conflict/$1" "$P/.supervisor/automate/$1.md" "${2:-wave/$1-w1}"; }
pstate() { printf '%s|%s|%s\n' "$(git -C "$P" symbolic-ref HEAD)" "$(git -C "$P" rev-parse HEAD)" "$(git -C "$P" status --porcelain --untracked-files=all)"; git -C "$P" ls-files -s | cksum; }
refs_state() { git -C "$P" for-each-ref --format='%(refname) %(objectname)' refs/heads; git -C "$P" worktree list --porcelain; git --git-dir="$ORIGIN" for-each-ref; } 2>/dev/null
origin_has() { git --git-dir="$ORIGIN" rev-parse -q --verify "refs/heads/$1" >/dev/null 2>&1 && echo yes || echo no; }
ncreate() { ls "$T/gh" | grep -c '^create\.' | tr -d ' '; }
kept_wt() { printf '%s\n' "$1" | sed -n 's/.*worktree kept at \(.*\)$/\1/p' | tail -1; }
drop_local() { # <worktree> <branch> — the owner's hand cleanup after a STOP
  [ -n "$1" ] && git -C "$P" worktree remove --force "$1" >/dev/null 2>&1; git -C "$P" branch -D "$2" >/dev/null 2>&1; rm -rf "$(dirname "${1:-/nonexistent}")"
}

A=automate-2026-10-11-100000; RFA="$P/.supervisor/automate/$A.md"
mk_parent "$A" "- wave: 3 | items: $IB, $IA"
mk_lane "$A" 1 "$IA" 11 a.txt "lane one"
mk_lane "$A" 2 "$IB" 12 b.txt "lane two"
SHA11="$(cat "$T/gh/head.11")"; SHA12="$(cat "$T/gh/head.12")"

# #618 script events: W1 / W3 / W4 run with events ON (TEE, no consent — HOME is sandboxed) and each
# asserts its ONE event; the byte-identical primary checks then also prove the emit disturbs nothing.
EVW="$T/events.jsonl"
ev_on() { : > "$EVW"; export LOOMWRIGHT_SCRIPT_EVENTS=1 LOOMWRIGHT_SCRIPT_EVENT_TEE="$EVW"; }
ev_off() { export LOOMWRIGHT_SCRIPT_EVENTS=0; unset LOOMWRIGHT_SCRIPT_EVENT_TEE; }
ev_got() { python3 -I -c 'import json,sys
print(";".join("%s/%s/%s/%s" % (d["script"], d["step"], d["outcome"], d["code"]) for d in (json.loads(l) for l in open(sys.argv[1]) if l.strip())))' "$EVW"; }

# ---- W1: happy path ---------------------------------------------------------------------------------
# pr-claim 03 (no push to the base): W1 runs under a PASS-THROUGH git that logs every push's argv and the branch
# its checkout is on (W1z below); removed again right after W1, so every later group runs the plain git
# (the stub and the matcher are the shared ones, push-log-lib.sh — part 16's P1/P2 judge the same way)
. "$HERE/push-log-lib.sh"
WB_REAL_GIT="$(command -v git)"; : > "$T/push.log"
pl_git_stub "$BIN/git" "$T/push.log" pass "$WB_REAL_GIT"
P0="$(pstate)"
WB_OMAIN0="$(git --git-dir="$ORIGIN" rev-parse -q --verify refs/heads/main 2>/dev/null)"
ev_on; out="$(wb "$RFA")"; rc=$?; ev_off
rm -f "$BIN/git"
WB_PUSHES="$(grep -c . "$T/push.log" | tr -d ' ')"
WB_CTL="$(pl_matcher_control main "$T/push.ctl")"
# the ref check is independent of how a push is spelled: origin's main must not have moved, whatever the log says
WB_OMAIN1="$(git --git-dir="$ORIGIN" rev-parse -q --verify refs/heads/main 2>/dev/null)"
check "W1z (pr-claim 03) wave-build's pushes under a push-logging git: at least one, none landing on main (destination resolved per refspec), origin main unmoved (matcher control: every control line classified)" \
  "$([ "$WB_PUSHES" -ge 1 ] && echo pushed):$(pl_base_pushes "$T/push.log" main):$([ -n "$WB_OMAIN0" ] && [ "$WB_OMAIN1" = "$WB_OMAIN0" ] && echo main-unmoved || echo "main $WB_OMAIN0 -> $WB_OMAIN1"):$([ "${WB_CTL%/*}" = "${WB_CTL#*/}" ] && echo ctl-ok || echo "ctl $WB_CTL")" "pushed::main-unmoved:ctl-ok"
check "W1x (#618) one script event: pass ok" "$(ev_got)" "automate-wave/wave-build/pass/ok"
printf '%s\n' "$out" | sed 's/^/       | /'
WBR="wave/$A-w3"
check "W1 exit 0, last line names the opened PR" "$rc:$(printf '%s\n' "$out" | tail -n1)" "0:wave-build: opened — https://github.com/o/r/pull/901"
check "W1b the wave branch is on origin" "$(origin_has "$WBR")" yes
FP="$(git --git-dir="$ORIGIN" log --first-parent --reverse --format='%P|%s' "main..$WBR")"
check "W1c off origin/main: two --no-ff merges in PLANNER order with the exact head shas, then the release commit LAST" "$FP" \
"$MAIN0 $SHA12|Merge lane L2 ($IB) PR #12
$(git --git-dir="$ORIGIN" rev-parse "$WBR~2") $SHA11|Merge lane L1 ($IA) PR #11
$(git --git-dir="$ORIGIN" rev-parse "$WBR~1")|chore(release): v1.1.0 — fold wave 3 fragments (pa/22, pa/21)"
# A script makes this commit, not a model: no model co-author trailer (claude-review, PR #473).
check "W1d the release commit carries no Co-Authored-By trailer" "$(git --git-dir="$ORIGIN" log -1 --format=%B "$WBR" | grep -c '^Co-Authored-By:' | tr -d ' ')" 0
check "W1e the release commit carries the bump (plugin.json 1.1.0, fragment folded)" \
  "$(git --git-dir="$ORIGIN" show "$WBR:loomwright/.claude-plugin/plugin.json" | jq -r .version):$(git --git-dir="$ORIGIN" ls-tree --name-only "$WBR" changelog.d/ | wc -l | tr -d ' ')" "1.1.0:0"
CIP="$(head -1 "$T/ci.calls" 2>/dev/null)"
case "$CIP" in "$T/tmp/automate-wave-$A-w3."*/wt) ok "W1f ci-local ran inside the temporary worktree ($CIP)" ;; *) bad "W1f ci-local ran inside the temporary worktree" "got [$CIP]" ;; esac
check "W1g … and bump-version in the same worktree" "$(head -1 "$T/bump.calls" 2>/dev/null)" "$CIP"
check "W1h gh pr create called exactly once" "$(ncreate)" 1
check "W1i … with --base main --head <wave branch> and the title" \
  "$(awk 'p == "--base" || p == "--head" || p == "--title" { print p "=" $0 } { p = $0 }' "$T/gh/create.1" | paste -sd '|' -)" \
  "--base=main|--head=$WBR|--title=Wave 3 ($A): pa/22, pa/21"
BODY="$(cat "$T/gh/create.1")"
has "W1j body lists each lane with its merged head sha" "$BODY" "| L2 | \`$IB\` | #12 | \`$SHA12\` |"
has "W1j2 … in planner order" "$(printf '%s\n' "$BODY" | grep -n '^| L' | paste -sd ' ' -)" "| L2 "
has "W1k body: local CI result" "$BODY" "Local CI: pass"
has "W1l body: release commit" "$BODY" "v1.1.0 (\`scripts/bump-version.sh\`), the last commit"
has "W1m body: merging marks the lane PRs merged, then --resume runs fleet-closeout" "$BODY" "\`/automate --resume $A\` runs \`fleet-closeout\`"
check "W1n body ends with the Claude Code line" "$(tail -n1 "$T/gh/create.1")" "🤖 Generated with [Claude Code](https://claude.com/claude-code)"
check "W1o ONE parent Progress line, timestamped like every other" "$(grep -cE -- "^- [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z wave built: $WBR — PR https://github.com/o/r/pull/901 \(lanes: L2 PR #12, L1 PR #11; ci pass; release v1\.1\.0; overlap none\)$" "$RFA" | tr -d ' ')" 1
WT1="$(printf '%s\n' "$out" | sed -n 's/^wave-build: worktree — \([^ ]*\) on .*/\1/p')"
check "W1p the temporary worktree is removed (and its tmp dir), the branch kept locally" \
  "$([ -e "$WT1" ] && echo kept || echo gone):$([ -e "$(dirname "$WT1")" ] && echo kept || echo gone):$(git -C "$P" worktree list | wc -l | tr -d ' '):$(git -C "$P" rev-parse "$WBR")" \
  "gone:gone:1:$(git --git-dir="$ORIGIN" rev-parse "$WBR")"
check "W1q GUARD: the primary's branch, HEAD, status and index are byte-identical" "$(pstate)" "$P0"
check "W1r the wave-build lock is released" "$([ -e "$P/.supervisor/automate/$A.wave-build.lock" ] && echo held || echo free)" free
check "W1s no lane branch was touched on origin" "$(git --git-dir="$ORIGIN" rev-parse "feature/$A-1"):$(git --git-dir="$ORIGIN" rev-parse "feature/$A-2")" "$SHA11:$SHA12"
check "W1t one line per step, in order" "$(printf '%s\n' "$out" | sed -n 's/^wave-build: \([a-z]*\) — .*/\1/p' | paste -sd ' ' -)" \
  "overlap drift drift worktree merge merge ci release push record cleanup watch opened"
has "W1t2 step 13: the wave watcher line names the PR (disarmed here by hermetic-test-env.sh)" "$out" "wave-build: watch — auto-resume: wave watch not armed (LOOMWRIGHT_AUTO_RESUME_ARM=0)"
has "W1u the overlap check ran first: no file shared by two lanes" "$out" "wave-build: overlap — none — no file is changed by more than one lane of this wave"
has "W1v … each lane's other drift is one line (these items declare no Touches)" "$out" "wave-build: drift — L2 changed 1 file(s) with its Touches unknown; no other lane of this wave changed them"
hasnt "W1w … and a wave with no shared file adds no PR-body section" "$BODY" "Files changed by more than one lane"

# ---- W2: idempotent re-run (through the helpers dispatcher) -----------------------------------------
R0="$(refs_state)"; SP="$(cksum < "$RFA")"
ev_on; out="$(bash "$HERE/automate-helpers.sh" wave-build "$RFA" 2>&1)"; rc=$?; ev_off
check "W2 re-run with the wave PR open ⇒ watch, then done, exit 0 (via automate-helpers.sh)" "$rc:$out" "0:wave-build: watch — auto-resume: wave watch not armed (LOOMWRIGHT_AUTO_RESUME_ARM=0)
wave-build: done — wave PR https://github.com/o/r/pull/901 already open"
# W2x: the re-run after a hand-opened wave PR is the step's completion report (lanes.md step 9) — it
# must send `pass ok`, the event that closes the step's open telemetry threads (#630, #640, #658).
check "W2x … and sends the step's pass ok event" "$(ev_got)" "automate-wave/wave-build/pass/ok"
check "W2b … no new commit, ref, worktree or PR; the parent run file byte-unchanged" "$(refs_state):$(ncreate):$(cksum < "$RFA")" "$R0:1:$SP"

# ---- W3: refusals — exit 1, nothing created ---------------------------------------------------------
R0="$(refs_state)"
echo MERGED > "$T/gh/state.12"
ev_on; out="$(wb "$RFA" --wave-branch wave/not-open)"; rc=$?; ev_off
check "W3x (#618) one script event: fail lane_not_ready (never the lane / PR text)" "$(ev_got)" "automate-wave/wave-build/fail/lane_not_ready"
check "W3 a lane PR not OPEN ⇒ refused, exit 1" "$rc:$(printf '%s\n' "$out" | grep -cxF 'wave-build: refused — L2 PR #12 is MERGED, not OPEN' | tr -d ' ')" "1:1"
check "W3b … nothing created (refs, worktrees, origin), no pr create" "$(refs_state):$(ncreate)" "$R0:1"
rm -f "$T/gh/state.12"
park_lane "$A" 1 "$IA" 11 running null
out="$(wb "$RFA" --wave-branch wave/not-parked)"; rc=$?
check "W3c a lane not parked ⇒ refused naming lane-status's state, exit 1" "$rc:$(printf '%s\n' "$out" | grep -c '^wave-build: refused — L1 is not parked (lane-status reads stalled; ' | tr -d ' ')" "1:1"
check "W3d … nothing created" "$(refs_state):$(ncreate)" "$R0:1"
park_lane "$A" 1 "$IA" 11 ready_for_release ready_for_release
out="$(wb "$RFA" --wave-branch wave/rfr-ok --help-not-a-flag)"; rc=$?
check "W3e an unknown flag is refused, exit 1" "$rc:$out" "1:wave-build: refused — unknown flag '--help-not-a-flag'"
git -C "$P" push -q origin "main:refs/heads/wave/exists" 2>/dev/null; R0="$(refs_state)"
out="$(wb "$RFA" --wave-branch wave/exists)"; rc=$?
check "W3f the wave branch already on origin with no open PR ⇒ refused, exit 1, nothing created" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^wave-build: refused — wave/exists already exists on origin with no open PR' | tr -d ' '):$(refs_state)" "1:1:$R0"
git -C "$P" branch wave/local-only "$MAIN0"; R0="$(refs_state)"
out="$(wb "$RFA" --wave-branch wave/local-only)"; rc=$?
check "W3g a local branch of that name that is not a dead wave-build's (no lane merge, no wave-build worktree) ⇒ refused with the AUT-REBUILD ask, exit 1, nothing created" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^wave-build: refused — local branch wave/local-only already exists and is not a dead wave-build'"'"'s (it holds no lane merge of this wave and no wave-build worktree) — nothing changed; ask the owner ONE AUT-REBUILD question' | tr -d ' '):$(refs_state)" "1:1:$R0"
hasnt "W3g2 … and never tells anyone to run git by hand" "$out" "git branch -D"
git -C "$P" branch -D wave/local-only >/dev/null
out="$(STUB_LIST_FAIL=1 wb "$RFA" --wave-branch wave/list-fail)"; rc=$?
check "W3h gh pr list unreadable ⇒ refused (fail closed), exit 1" "$rc:$(printf '%s\n' "$out" | grep -c '^wave-build: refused — cannot read the PRs from wave/list-fail' | tr -d ' ')" "1:1"
# a LIVE holder of the wave-build lock refuses (no wait); a dead holder's lock is reclaimed
sleep 30 & SLEEP_PID=$!
mkdir "$P/.supervisor/automate/$A.wave-build.lock"
printf '%s %s\n' "$SLEEP_PID" "$(env LC_ALL=C ps -o lstart= -p "$SLEEP_PID" | tr -s ' ' | sed 's/^ //; s/ $//')" > "$P/.supervisor/automate/$A.wave-build.lock/holder"
out="$(LOOMWRIGHT_WAVE_LOCK_WAIT_S=0 wb "$RFA" --wave-branch wave/locked)"; rc=$?
check "W3i a live wave-build lock holder ⇒ refused naming it, exit 1" "$rc:$(printf '%s\n' "$out" | grep -c "^wave-build: refused — another wave-build for $A is running (lock .*holder pid $SLEEP_PID)" | tr -d ' ')" "1:1"
check "W3j … the foreign lock is left alone" "$(cat "$P/.supervisor/automate/$A.wave-build.lock/holder" | cut -d' ' -f1)" "$SLEEP_PID"
kill "$SLEEP_PID" 2>/dev/null; wait "$SLEEP_PID" 2>/dev/null; SLEEP_PID=""
out="$(LOOMWRIGHT_WAVE_LOCK_WAIT_S=0 wb "$RFA" --wave-branch wave/exists)"
has "W3k a dead holder's lock is reclaimed (the run reaches the next refusal)" "$out" "wave-build: refused — wave/exists already exists on origin"
check "W3l … and released again" "$([ -e "$P/.supervisor/automate/$A.wave-build.lock" ] && echo held || echo free)" free
check "W3m usage with no parent run file ⇒ refused, exit 1" "$(wb; echo "rc=$?")" "wave-build: refused — usage: wave-build <parent_runfile> [--wave-branch <name>] [--resolved]
rc=1"

# ---- W4: STOPs — exit 2, nothing pushed, worktree kept -----------------------------------------------
P0="$(pstate)"
ev_on; out="$(STUB_CI_RC=1 wb "$RFA" --wave-branch wave/ci-fail)"; rc=$?; ev_off
check "W4x (#618) one script event: fail ci_failed" "$(ev_got)" "automate-wave/wave-build/fail/ci_failed"
KW="$(kept_wt "$out")"
check "W4 a failing local CI ⇒ STOPPED, exit 2" "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: STOPPED — local CI failed (exit 1: ci-local: FAIL (stub)) — log .*/ci-local.log; nothing pushed; worktree kept at ' | tr -d ' ')" "2:1"
check "W4b … nothing pushed, no pr create, the worktree kept (both merges in it), lock released" \
  "$(origin_has wave/ci-fail):$(ncreate):$([ -d "$KW" ] && git -C "$KW" log --merges --format=%s origin/main..HEAD | wc -l | tr -d ' '):$([ -e "$P/.supervisor/automate/$A.wave-build.lock" ] && echo held || echo free)" "no:1:2:free"
check "W4c … the primary is byte-identical" "$(pstate)" "$P0"
drop_local "$KW" wave/ci-fail
out="$(STUB_BUMP_RC=1 wb "$RFA" --wave-branch wave/bump-fail)"; rc=$?
KW="$(kept_wt "$out")"
check "W4d a failing release step ⇒ STOPPED, exit 2, nothing pushed, no pr create" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: STOPPED — release step failed (bump-version.sh exit 1: bump-version: refused — stub failure)' | tr -d ' '):$(origin_has wave/bump-fail):$(ncreate):$([ -d "$KW" ] && echo kept)" "2:1:no:1:kept"
drop_local "$KW" wave/bump-fail
B=automate-2026-10-11-110000; RFB="$P/.supervisor/automate/$B.md"
mk_parent "$B"
mk_lane "$B" 1 "$IA" 21 shared.txt "one side"
mk_lane "$B" 2 "$IB" 22 shared.txt "other side"
out="$(wb "$RFB")"; rc=$?
KW="$(kept_wt "$out")"
check "W4e a conflict ⇒ STOPPED naming the lane, PR and files, exit 2 (lane-table order, wave 1)" \
  "$rc:$(printf '%s\n' "$out" | tail -n1)" \
  "2:wave-build: STOPPED — conflict merging L2 (PR #22) in shared.txt — $(pack_stop "$B"); worktree kept at $KW"
has "W4e2 … the overlap check named the shared file and both lanes BEFORE anything was created" \
  "$(printf '%s\n' "$out" | sed -n '1,/^wave-build: worktree/p')" "wave-build: overlap — shared.txt changed by L1 (Touches unknown), L2 (Touches unknown)"
check "W4f … merge aborted (clean, no MERGE_HEAD), L1 merged before it, nothing pushed, no pr create, ci never ran" \
  "$(git -C "$KW" status --porcelain | wc -l | tr -d ' '):$(git -C "$KW" rev-parse -q --verify MERGE_HEAD >/dev/null && echo merging || echo none):$(git -C "$KW" log --merges --format=%s origin/main..HEAD):$(origin_has "wave/$B-w1"):$(ncreate):$(wc -l < "$T/ci.calls" | tr -d ' ')" \
  "0:none:Merge lane L1 ($IA) PR #21:no:1:3"
drop_local "$KW" "wave/$B-w1"
rm -rf "$P/.supervisor/wave-conflict/$B"
out="$(wb "$RFB" --wave-branch wave/custom-conflict)"; rc=$?
KW="$(kept_wt "$out")"
check "W4f2 a conflict on a --wave-branch build names that branch in the --resolved step" \
  "$rc:$(printf '%s\n' "$out" | tail -n1)" \
  "2:wave-build: STOPPED — conflict merging L2 (PR #22) in shared.txt — $(pack_stop "$B" wave/custom-conflict); worktree kept at $KW"
drop_local "$KW" wave/custom-conflict; rm -rf "$P/.supervisor/wave-conflict/$B"
NP="$(grep -c 'wave built:' "$RFA" | tr -d ' ')"
out="$(STUB_CREATE_FAIL=1 wb "$RFA" --wave-branch wave/create-fail)"; rc=$?
KW="$(kept_wt "$out")"
check "W4g gh pr create failing AFTER the push ⇒ STOPPED, exit 2, naming the pushed branch and the command" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: STOPPED — gh pr create failed: .* — wave/create-fail IS pushed; attempt 1 of 3: the next wave-build retries the PR step (or open the PR by hand: gh pr create --base main --head wave/create-fail); worktree kept at ' | tr -d ' ')" "2:1"
check "W4h … the branch is on origin, no PR recorded, no Progress line, the worktree kept" \
  "$(origin_has wave/create-fail):$(jq 'length' "$T/gh/prs.json"):$(grep -c 'wave built:' "$RFA" | tr -d ' '):$([ -d "$KW" ] && echo kept)" "yes:1:$NP:kept"
# GAP L: the next pass re-enters the failed PR step (never `branch_exists` on its own pushed build), bounded, then parks.
# Pre-fix every re-run here refused `wave/create-fail already exists on origin with no open PR` and the wave sat.
RTM="$P/.supervisor/automate/$A.wave-pr-retry"
TIP4="$(git --git-dir="$ORIGIN" rev-parse wave/create-fail)"; NCI4="$(wc -l < "$T/ci.calls" | tr -d ' ')"
check "W4i0 … the retry marker names the pushed branch at its tip, attempt 1" \
  "$(awk -F'\t' '$1 == "branch" || $1 == "sha" || $1 == "attempts" { print $2 }' "$RTM" 2>/dev/null | paste -sd ':' -)" "wave/create-fail:$TIP4:1"
# the retry runs only after step 4c: a requirement amended in a lane since the build is refused as on a first build
printf 'local_ahead 1\n  %s\n' "$IA" > "$T/meta-status"; NC4C="$(ncreate)"
out="$(STUB_MODE="on loomwright-meta" wb "$RFA" --wave-branch wave/create-fail)"; rc=$?
rm -f "$T/meta-status"
check "W4i1 … a lane requirement ahead of the metadata branch ⇒ refused before the retry (no gh pr create, still attempt 1)" \
  "$rc:$(printf '%s\n' "$out" | grep -c "^wave-build: refused — L1: its requirement $IA was changed in the lane" | tr -d ' '):$(printf '%s\n' "$out" | grep -c '^wave-build: retry' | tr -d ' '):$(ncreate):$(awk -F'\t' '$1 == "attempts" { print $2 }' "$RTM")" \
  "1:1:0:$NC4C:1"
out="$(STUB_CREATE_FAIL=1 wb "$RFA" --wave-branch wave/create-fail)"; rc=$?
check "W4i a re-run RETRIES the PR step (attempt 2 of 3) and STOPs again — no rebuild, no CI, no second push" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^wave-build: retry — the PR step for wave/create-fail' | tr -d ' '):$(printf '%s\n' "$out" | tail -n1 | grep -c ' — wave/create-fail IS pushed; attempt 2 of 3: the next wave-build retries the PR step' | tr -d ' '):$(wc -l < "$T/ci.calls" | tr -d ' '):$(git --git-dir="$ORIGIN" rev-parse wave/create-fail)" \
  "2:1:1:$NCI4:$TIP4"
NCR="$(ncreate)"
out="$(wb "$RFA" --wave-branch wave/create-fail)"; rc=$?
RTU="https://github.com/o/r/pull/$((900 + NCR + 1))"
check "W4j … and once gh answers, the retry opens the wave PR (attempt 3 of 3), exit 0" \
  "$rc:$(printf '%s\n' "$out" | tail -n1)" "0:wave-build: opened — $RTU (the PR step retried, attempt 3 of 3)"
check "W4j2 … one Progress line for it, the kept worktree removed, the marker gone, the same base/head/title" \
  "$(grep -c "wave built: wave/create-fail — PR $RTU (lanes: L2 PR #12, L1 PR #11; ci pass" "$RFA" | tr -d ' '):$([ -d "$KW" ] && echo kept || echo gone):$([ -e "$RTM" ] && echo marker || echo none):$(awk 'p == "--base" || p == "--head" || p == "--title" { print p "=" $0 } { p = $0 }' "$T/gh/create.$(ncreate)" | paste -sd '|' -)" \
  "1:gone:none:--base=main|--head=wave/create-fail|--title=Wave 3 ($A): pa/22, pa/21"
git -C "$P" branch -D wave/create-fail >/dev/null 2>&1
# the bound: LOOMWRIGHT_WAVE_PR_ATTEMPTS=2 ⇒ the 2nd failure says the next pass parks; the 3rd pass parks (ONE line, once)
out="$(STUB_CREATE_FAIL=1 LOOMWRIGHT_WAVE_PR_ATTEMPTS=2 wb "$RFA" --wave-branch wave/create-park)"; KWP="$(kept_wt "$out")"
out="$(STUB_CREATE_FAIL=1 LOOMWRIGHT_WAVE_PR_ATTEMPTS=2 wb "$RFA" --wave-branch wave/create-park)"; rc=$?
check "W4k the last allowed try STOPs saying the next pass parks it" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c 'IS pushed; attempt 2 of 2, the last: the next wave-build parks it' | tr -d ' ')" "2:1"
NCP="$(ncreate)"
for _ in 1 2; do out="$(STUB_CREATE_FAIL=1 LOOMWRIGHT_WAVE_PR_ATTEMPTS=2 wb "$RFA" --wave-branch wave/create-park)"; rc=$?; done
check "W4l … then every pass is refused pr_create_exhausted (no gh pr create), with ONE parked Progress line" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: refused — the PR step for wave/create-park failed 2 time(s) (last: pull request create failed: stub) — parked, not retried again; wave/create-park IS pushed; open the PR by hand: gh pr create --base main --head wave/create-park' | tr -d ' '):$(ncreate):$(grep -c 'wave build parked: the wave PR for wave/create-park could not be opened after 2 attempt(s) (last: pull request create failed: stub)' "$RFA" | tr -d ' ')" \
  "1:1:$NCP:1"
# a moved lane head is never retried onto: the pushed wave no longer holds what the lanes are
printf 'branch\twave/create-park\nsha\t%s\nbase\tmain\ntitle\tt\nheads\tL2=0000 L1=0000\nattempts\t1\n' "$(git --git-dir="$ORIGIN" rev-parse wave/create-park)" > "$RTM"
out="$(wb "$RFA" --wave-branch wave/create-park)"; rc=$?
check "W4m a lane head that moved since the build ⇒ the old branch_exists refusal, naming why, no gh pr create" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: refused — wave/create-park already exists on origin with no open PR, and a lane head moved since it was built' | tr -d ' '):$(ncreate)" "1:1:$NCP"
rm -f "$RTM" "$RTM.body"
out="$(wb "$RFA" --wave-branch wave/create-park)"; rc=$?
check "W4n no retry marker ⇒ the old refusal unchanged" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^wave-build: refused — wave/create-park already exists on origin with no open PR — open one by hand' | tr -d ' ')" "1:1"
drop_local "$KWP" wave/create-park
# LOOMWRIGHT_WAVE_PR_ATTEMPTS=1: the first failure is the last try, so its STOP says the next pass parks (never "retries")
out="$(STUB_CREATE_FAIL=1 LOOMWRIGHT_WAVE_PR_ATTEMPTS=1 wb "$RFA" --wave-branch wave/create-one)"; rc=$?; KW1="$(kept_wt "$out")"
check "W4q a bound of 1 ⇒ the first failure's STOP says the next wave-build parks it" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c 'IS pushed; attempt 1 of 1, the last: the next wave-build parks it; open the PR by hand: gh pr create --base main --head wave/create-one; worktree kept at ' | tr -d ' ')" "2:1"
NC1="$(ncreate)"; out="$(LOOMWRIGHT_WAVE_PR_ATTEMPTS=1 wb "$RFA" --wave-branch wave/create-one)"; rc=$?
check "W4q2 … and the next pass parks it, with no gh pr create" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: refused — the PR step for wave/create-one failed 1 time(s)' | tr -d ' '):$(ncreate)" "1:1:$NC1"
rm -f "$RTM" "$RTM.body"; drop_local "$KW1" wave/create-one
# the two defensive branches: a retry marker that cannot be written ⇒ the old hand-open STOP, saying so, no marker left;
# a marker that cannot be UPDATED mid-retry ⇒ a WARNING line and the STOP still names the attempt
mkdir -p "$RTM.body"   # a directory where the body file goes: the first write fails
out="$(STUB_CREATE_FAIL=1 wb "$RFA" --wave-branch wave/create-nomark)"; rc=$?; KWN="$(kept_wt "$out")"
rmdir "$RTM.body"
check "W4o a retry marker that cannot be written ⇒ STOPPED naming the hand-open command and why, no marker left" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c 'IS pushed; open the PR by hand: gh pr create --base main --head wave/create-nomark (the retry marker could not be written); worktree kept at ' | tr -d ' '):$([ -e "$RTM" ] && echo marker || echo none)" \
  "2:1:none"
drop_local "$KWN" wave/create-nomark
out="$(STUB_CREATE_FAIL=1 wb "$RFA" --wave-branch wave/create-noupd)"; KWU="$(kept_wt "$out")"
mkdir -p "$T/bin-mk"; RMK="$(command -v mktemp)"
printf '#!/usr/bin/env bash
case "$*" in *wave-pr-retry*) exit 1 ;; esac
exec %s "$@"
' "$RMK" > "$T/bin-mk/mktemp"; chmod +x "$T/bin-mk/mktemp"
out="$(PATH="$T/bin-mk:$PATH" STUB_CREATE_FAIL=1 wb "$RFA" --wave-branch wave/create-noupd)"; rc=$?
check "W4p a marker that cannot be updated mid-retry ⇒ one WARNING line, and the STOP still names attempt 2" \
  "$rc:$(printf '%s\n' "$out" | grep -c "^wave-build: record — WARNING: the retry marker $RTM could not be updated\$" | tr -d ' '):$(printf '%s\n' "$out" | tail -n1 | grep -c 'IS pushed; attempt 2 of 3: the next wave-build retries the PR step' | tr -d ' ')" \
  "2:1:1"
rm -rf "$T/bin-mk" "$RTM" "$RTM.body"; drop_local "$KWU" wave/create-noupd

# ---- W5: no scripts/ci-local.sh, no scripts/bump-version.sh — skipped, PR still opened ---------------
git clone -q "$ORIGIN" "$T/other" 2>/dev/null; git -C "$T/other" rm -q -r scripts; git -C "$T/other" commit -qm "drop scripts"; git -C "$T/other" push -q origin main 2>/dev/null
NC0="$(wc -l < "$T/ci.calls" | tr -d ' ')"
out="$(wb "$RFA" --wave-branch wave/noscripts)"; rc=$?
has "W5 ci skipped line" "$out" "wave-build: ci — skipped (no scripts/ci-local.sh; the wave PR's CI is the gate)"
has "W5b release skipped line" "$out" "wave-build: release — skipped (no scripts/bump-version.sh; run this project's release step on the wave branch)"
check "W5c … the PR is still opened, exit 0; the last commit is the last merge; Progress line says skipped" \
  "$rc:$(printf '%s\n' "$out" | tail -n1):$(git --git-dir="$ORIGIN" log -1 --format=%s wave/noscripts):$(grep -c 'wave built: wave/noscripts — PR https://github.com/o/r/pull/903 (lanes: L2 PR #12, L1 PR #11; ci skipped; release skipped; overlap none)$' "$RFA" | tr -d ' '):$(wc -l < "$T/ci.calls" | tr -d ' ')" \
  "0:wave-build: opened — https://github.com/o/r/pull/903:Merge lane L1 ($IA) PR #11:1:$NC0"
check "W5d gh was never asked to merge (no pr merge / api call in the whole suite)" "$(cat "$T/gh/FORBIDDEN" 2>/dev/null)" ""

# ---- W6: static guards + mutation controls ------------------------------------------------------------
noncomment() { grep -nE "$1" "$2" | grep -vE '^[0-9]+:[[:space:]]*#'; }
g_merge() { noncomment 'pr[[:space:]]+merge|merge[[:space:]]+--squash|--admin' "$1"; }
g_force() { noncomment 'git( -C "[^"]*")? push' "$1" | grep -E -- '--force|(^|[[:space:]])-f([[:space:]]|$)|[[:space:]]"?\+|--mirror|--delete|--all|--tags'; }
g_pushes() { noncomment 'git( -C "[^"]*")? push' "$1"; }
g_push_target() { g_pushes "$1" | grep -vE 'push[[:space:]]+(-q[[:space:]]+)?(-u[[:space:]]+)?origin[[:space:]]+"\$wb"[[:space:]]+2>&1'; }
check "W6 automate-wave.sh has no executable PR merge (pr merge / --squash / --admin)" "$(g_merge "$S")" ""
check "W6b … no force / mirror / delete / +refspec push" "$(g_force "$S")" ""
check "W6c … exactly one git push, and it names only the wave-branch variable" "$(g_pushes "$S" | wc -l | tr -d ' '):$(g_push_target "$S")" "1:"
# W6d reads the lanes code through the entry point's own _lanes_bundle (the entry with every
# automate-lanes.d/ module expanded at its source point — ONE file, so `grep -n` keeps its `N:` prefix
# and the comment filter still matches): the guard covers the modules, not just the thin entry point.
# Its input is automate-lanes.sh + the automate-lanes.d/*.sh modules it sources by name.
w6d_hits() { grep -nE 'gh pr merge|gate-eval|git( -C [^ ]+)? (merge|push)( |$)' "$1" | grep -vE '^[0-9]+:[[:space:]]*#' | grep -vE 'LANE_DISALLOWED_FIXED=|disallow="|echo "git |printf .git merge'; }
eval "$(awk '/^_lanes_bundle\(\) \{$/,/^}$/' "$L")"
LB="$T/automate-lanes.bundle.sh"
_lanes_bundle "$L" > "$LB" && [ -s "$LB" ] && bash -n "$LB" || bad "W6d could not build the automate-lanes.sh bundle (entry + automate-lanes.d/)"
check "W6d automate-lanes.sh still has no executable git merge / push (AG6's shape)" \
  "$(w6d_hits "$LB")" ""
MUT="$T/mut"; mkdir -p "$MUT"
# W6d2 planted violation: an executable push in one automate-lanes.d/ MODULE (scratch copy) must be
# reported by W6d's input — proof the guard reads the modules
mkdir -p "$MUT/lanes"; cp "$L" "$MUT/lanes/"; cp -R "$HERE/automate-lanes.d" "$MUT/lanes/"
printf '%s\n' '  git push origin HEAD' >> "$MUT/lanes/automate-lanes.d/wave.sh"
_lanes_bundle "$MUT/lanes/automate-lanes.sh" > "$MUT/lanes.bundle.sh"
if ! cmp -s "$HERE/automate-lanes.d/wave.sh" "$MUT/lanes/automate-lanes.d/wave.sh" && [ -s "$MUT/lanes.bundle.sh" ] && bash -n "$MUT/lanes.bundle.sh"; then
  ok "W6d2 module mutant valid (differs, bundle non-empty, bash -n)"; else bad "W6d2 module mutant invalid"; fi
check "W6d3 mutation (an executable git push in automate-lanes.d/wave.sh) is caught by W6d's input" \
  "$(w6d_hits "$MUT/lanes.bundle.sh" | sed 's/^[0-9]*://')" "  git push origin HEAD"
mut_ok() { [ -s "$1" ] && ! cmp -s "$S" "$1" && bash -n "$1"; }
awk '{ print } /^  # 10. the wave PR$/ { print "  \"$LANES_GH\" pr merge \"$wb\" --merge >/dev/null 2>&1" }' "$S" > "$MUT/m1.sh"
if mut_ok "$MUT/m1.sh"; then ok "W6e mutant 1 valid (non-empty, differs, bash -n)"; else bad "W6e mutant 1 invalid"; fi
check "W6f mutation (an executable gh pr merge) is caught" "$(g_merge "$MUT/m1.sh" | wc -l | tr -d ' ')" 1
sed 's/push -q -u origin "\$wb"/push -q --force -u origin "$wb"/' "$S" > "$MUT/m2.sh"
if mut_ok "$MUT/m2.sh"; then ok "W6g mutant 2 valid"; else bad "W6g mutant 2 invalid"; fi
check "W6h mutation (a force push) is caught" "$(g_force "$MUT/m2.sh" | wc -l | tr -d ' ')" 1
awk '{ print } /^  # 9. push/ { print "  git -C \"$wt\" push -q origin \"HEAD:refs/heads/$base\" >/dev/null 2>&1" }' "$S" > "$MUT/m3.sh"
if mut_ok "$MUT/m3.sh"; then ok "W6i mutant 3 valid"; else bad "W6i mutant 3 invalid"; fi
check "W6j mutation (a push of another ref) is caught" "$(g_push_target "$MUT/m3.sh" | wc -l | tr -d ' ')" 1
sed 's/push -q -u origin "\$wb"/push -q -u origin "+$wb"/' "$S" > "$MUT/m4.sh"
if mut_ok "$MUT/m4.sh"; then ok "W6k mutant 4 valid"; else bad "W6k mutant 4 invalid"; fi
check "W6l mutation (a +refspec force push) is caught by both guards" "$(g_force "$MUT/m4.sh" | wc -l | tr -d ' '):$(g_push_target "$MUT/m4.sh" | wc -l | tr -d ' ')" "1:1"
# (the needle is assembled at run time: CLAUDE.md's sanctioned-executor grep must not count this file)
SQ="$(printf 'gh pr %s --%s' merge squash)"
check "W6m the literal squash-merge command string appears nowhere in automate-wave.sh" "$(grep -cF -- "$SQ" "$S" | tr -d ' ')" 0
check "W6n helpers dispatches wave-build to automate-wave.sh (one arm)" \
  "$(grep -cE '^ +wave-build\) exec bash "\$\(dirname "\$0"\)/automate-wave.sh" "\$cmd" "\$@" ;;$' "$HERE/automate-helpers.sh" | tr -d ' ')" 1

# ---- W7: single-lane mode (`--parallel 1`, twin-remediation/08b) — no wave, no wave PR ------------------
SLP=automate-2026-10-14-100000; RFSL="$P/.supervisor/automate/$SLP.md"
mk_parent "$SLP"; sed 's/^- parallel: 2$/- parallel: 1/' "$RFSL" > "$RFSL.tmp" && mv "$RFSL.tmp" "$RFSL"
solo "$RFSL" bash "$L" lane-create "$RFSL" "$IA" 1 --parallel 1 >/dev/null 2>&1 || bad "W7 lane-create --parallel 1"
park_lane "$SLP" 1 "$IA" 71 awaiting_merge awaiting_merge
R7="$(refs_state)"; N7="$(ncreate)"; S7="$(cksum < "$RFSL")"; G7="$(cat "$T/gh/calls" 2>/dev/null | wc -l | tr -d ' ')"
out="$(wb "$RFSL")"; rc=$?
check "W7 a parent whose Run Config carries - parallel: 1 ⇒ refused single-lane mode (no wave PR), exit 1" "$rc:$out" \
  "1:wave-build: refused — single-lane mode (no wave PR)"
check "W7b … nothing created or read: refs, worktrees, origin, PRs, gh calls and the parent run file unchanged" \
  "$(refs_state):$(ncreate):$(cksum < "$RFSL"):$(cat "$T/gh/calls" 2>/dev/null | wc -l | tr -d ' ')" "$R7:$N7:$S7:$G7"

# ---- W8: same-wave overlap (warn-only, owner decision 2026-10-17) ---------------------------------------
# L1 declares a1.txt but also edits shared2.txt (line 1) and d1.txt; L2 declares shared2.txt and edits
# line 10. The merge is clean, so only the overlap check says the two lanes changed one file.
git -C "$T/other" pull -q --ff-only origin main 2>/dev/null
seq 1 10 > "$T/other/shared2.txt"; git -C "$T/other" add shared2.txt; git -C "$T/other" commit -qm "shared2"; git -C "$T/other" push -q origin main 2>/dev/null
git -C "$P" pull -q --ff-only origin main 2>/dev/null
C=automate-2026-10-17-100000; RFC="$P/.supervisor/automate/$C.md"
mk_parent "$C" "- wave: 1 | items: $IA, $IB"
mk_lane "$C" 1 "$IA" 31 a1.txt "lane one"
mk_lane "$C" 2 "$IB" 32 shared2.txt "$(seq 1 9; echo ten-by-L2)"
D1="$T/work/primary-lanes/$C/L1"; D2="$T/work/primary-lanes/$C/L2"
{ echo one-by-L1; seq 2 10; } > "$D1/shared2.txt"; echo drift > "$D1/d1.txt"
git -C "$D1" add shared2.txt d1.txt; git -C "$D1" commit -qm "lane 1 drift"; git -C "$D1" push -q origin "feature/$C-1" 2>/dev/null
git -C "$D1" rev-parse HEAD > "$T/gh/head.31"; printf 'a1.txt\nd1.txt\nshared2.txt\nchangelog.d/c.md\n' > "$T/gh/diff.31"
printf '# a\n\n## Touches\na1.txt\n' > "$D1/$IA"; printf '# b\n\n## Touches\nshared2.txt\n' > "$D2/$IB"
G8="$(cat "$T/gh/calls" | wc -l | tr -d ' ')"; R8="$(refs_state)"
pl="$(bash "$L" wave-plan "$RFC" 2>&1)"; rc=$?
check "W8 wave-plan (read-only) prints the shared file, both lanes and their Touches standing, exit 0" "$rc:$(printf '%s\n' "$pl" | grep '^# overlap' | paste -sd '|' -)" \
  "0:# overlap — shared2.txt changed by L1 (outside its Touches), L2 (declared)"
check "W8b … and L1's other drift as one line (shared2.txt is not counted twice; changelog.d/ never counts)" "$(printf '%s\n' "$pl" | grep '^# drift')" \
  "# drift — L1 changed 1 file(s) outside its Touches; no other lane of this wave changed them"
check "W8c … wave-plan stayed read-only (refs unchanged, only gh reads)" "$(refs_state):$(sed -n "$((G8 + 1)),\$p" "$T/gh/calls" | awk '{ print $2 " " $3 }' | sort -u | paste -sd ',' -)" "$R8:pr diff,pr view"
mv "$T/gh/diff.32" "$T/gh/diff.32.off"
pl="$(bash "$L" wave-plan "$RFC" 2>&1)"
has "W8d an unreadable lane diff ⇒ one NOT-RUN line, never a silent 'none'" "$pl" "# overlap — NOT-RUN — L2 PR #32 diff unreadable"
has "W8d2 … the other lanes are still checked" "$pl" "# drift — L1 changed 2 file(s) outside its Touches"
mv "$T/gh/diff.32.off" "$T/gh/diff.32"
# PR #586 review: one declared set for both readers — a file L1's BRIEF declares (`path:`) is declared in the
# overlap check too, exactly as lane-readiness's scope fence counts it, never "outside its Touches".
mkdir -p "$D1/.supervisor/jobs/in-progress"; printf '# brief for %s\nfiles:\n  - path: "shared2.txt"\n' "$IA" > "$D1/.supervisor/jobs/in-progress/b1.md"
pl="$(bash "$L" wave-plan "$RFC" 2>&1)"
check "W8m a brief-declared path reads declared in the overlap check, as the scope fence reads it" "$(printf '%s\n' "$pl" | grep '^# overlap')" \
  "# overlap — shared2.txt changed by L1 (declared), L2 (declared)"
rm -rf "$D1/.supervisor/jobs"
out="$(wb "$RFC")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
URL8="$(printf '%s\n' "$out" | sed -n 's/^wave-build: opened — \(https:[^ ]*\).*/\1/p')"
check "W8e warn-only: the wave is still built and its PR opened, exit 0; the result line names the overlap" "$rc:$(printf '%s\n' "$out" | tail -n1)" \
  "0:wave-build: opened — $URL8 (overlap: 1 file(s) changed by 2+ lanes of this wave — listed in the PR body; review them before merging)"
has "W8f the overlap line is printed before the worktree is created" "$(printf '%s\n' "$out" | sed -n '1,/^wave-build: worktree/p')" \
  "wave-build: overlap — shared2.txt changed by L1 (outside its Touches), L2 (declared)"
check "W8g both lanes merged (the clean merge the check exists for)" "$(git --git-dir="$ORIGIN" log --merges --format=%s "main..wave/$C-w1" | wc -l | tr -d ' '):$(git --git-dir="$ORIGIN" show "wave/$C-w1:shared2.txt" | sed -n '1p;10p' | paste -sd ',' -)" "2:one-by-L1,ten-by-L2"
BODY8="$(cat "$T/gh/create.$(ncreate)")"
has "W8h the wave PR body lists the shared file under its own heading" "$BODY8" "### Files changed by more than one lane"
has "W8i … with both lanes and their Touches standing" "$BODY8" "- \`shared2.txt\` — L1 (outside its Touches), L2 (declared)"
check "W8j the Progress record carries the overlap count" "$(grep -c "wave built: wave/$C-w1 — PR $URL8 (lanes: L1 PR #31, L2 PR #32; ci skipped; release skipped; overlap 1 file(s) changed by 2+ lanes)$" "$RFC" | tr -d ' ')" 1
check "W8k lane-status still reads the wave record (lanes + PR) with the overlap clause appended" \
  "$(bash "$L" lane-status "$RFC" --json 2>/dev/null | jq -c --arg u "$URL8" '[.waves[] | select(.pr == $u) | .lanes]')" '[["L1","L2"]]'
check "W8l no lane was held or reordered: both lane PR heads are merged parents" \
  "$(git --git-dir="$ORIGIN" log --merges --format=%P "main..wave/$C-w1" | awk '{ print $2 }' | sort | paste -sd ',' -)" "$(printf '%s\n%s\n' "$(cat "$T/gh/head.31")" "$(cat "$T/gh/head.32")" | sort | paste -sd ',' -)"

# ---- W10: a conflict on a DECLARED generated file is regenerated on the merged tree ------------------
# .agent/generated-files.tsv declares gen.json, written by tools/gen.sh from inputs/*.txt (a stand-in for
# loomwright/capabilities.json + build-capabilities.sh). Two lanes each add an input and their own regenerated
# gen.json ⇒ gen.json conflicts. wave-build regenerates it (both inputs), commits the merge and opens the PR.
# A mixed conflict (gen.json + a hand-written file) still STOPs, as does a generator that fails.
git -C "$T/other" pull -q --ff-only origin main 2>/dev/null
mkdir -p "$T/other/.agent" "$T/other/tools" "$T/other/inputs"
printf '# fixture\ngen.json\tbash tools/gen.sh\n' > "$T/other/.agent/generated-files.tsv"
cat > "$T/other/tools/gen.sh" <<'GEOF'
#!/usr/bin/env bash
echo "$PWD" >> "$WB_T/gen.calls"
[ "${STUB_GEN_RC:-0}" = 0 ] || { echo "gen: stub failure"; exit "$STUB_GEN_RC"; }
[ "${STUB_GEN_MODE:-}" != markers ] || exit 0   # writes nothing: gen.json keeps the merge's conflict markers
cat inputs/*.txt > gen.json
[ "${STUB_GEN_MODE:-}" != stray ] || echo stray > extra.txt   # also writes a file it is not declared for
GEOF
echo base > "$T/other/inputs/0-base.txt"; echo base > "$T/other/gen.json"; echo hand > "$T/other/hand.txt"
git -C "$T/other" add -A; git -C "$T/other" commit -qm "generated-file fixture"; git -C "$T/other" push -q origin main 2>/dev/null
git -C "$P" pull -q --ff-only origin main 2>/dev/null
pl="$(bash "$L" wave-plan "$RFA" 2>&1)"
has "W10 wave-plan's conflict rules name the declared generated file and its generator (from the table)" "$pl" \
  "#     (here: gen.json — bash tools/gen.sh)"
# w10_lane <parent> <n> <item> <pr> <input> [<hand.txt content>] — an input + its regenerated gen.json (+ hand.txt)
w10_lane() {
  local d
  mk_lane "$1" "$2" "$3" "$4" "inputs/$5.txt" "$5"
  d="$T/work/primary-lanes/$1/L$2"
  (cd "$d" && cat inputs/*.txt > gen.json)
  [ -z "${6:-}" ] || echo "$6" > "$d/hand.txt"
  git -C "$d" add -A; git -C "$d" commit -qm "lane $2 regenerated gen.json"; git -C "$d" push -q origin "feature/$1-$2" 2>/dev/null
  git -C "$d" rev-parse HEAD > "$T/gh/head.$4"; git -C "$d" diff --name-only "origin/main...HEAD" > "$T/gh/diff.$4"
}
G=automate-2026-12-12-100000; RFG="$P/.supervisor/automate/$G.md"
mk_parent "$G" "- wave: 1 | items: $IA, $IB"
w10_lane "$G" 1 "$IA" 61 a; w10_lane "$G" 2 "$IB" 62 b
: > "$T/gen.calls"
out="$(wb "$RFG")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
URLG="$(printf '%s\n' "$out" | sed -n 's/^wave-build: opened — \(https:[^ ]*\).*/\1/p')"
check "W10a two lanes' gen.json conflict ⇒ regenerated, not STOPPED: exit 0, the wave PR opened" "$rc:$([ -n "$URLG" ] && echo opened)" "0:opened"
has "W10b … one regenerated line naming the file, its generator and the lane" "$out" \
  "wave-build: regenerated — gen.json by its generator on the merged tree (bash tools/gen.sh), merging L2 (PR #62)"
check "W10c … the wave branch's gen.json is the generator's output over BOTH lanes' inputs" \
  "$(git --git-dir="$ORIGIN" show "wave/$G-w1:gen.json" | paste -sd ',' -)" "base,a,b"
check "W10d … both lane merges are --no-ff merge commits carrying the exact heads, in planner order" \
  "$(git --git-dir="$ORIGIN" log --first-parent --reverse --merges --format='%P|%s' "main..wave/$G-w1" | awk -F'|' '{ split($1, p, " "); print p[2] "|" $2 }' | paste -sd ';' -)" \
  "$(cat "$T/gh/head.61")|Merge lane L1 ($IA) PR #61;$(cat "$T/gh/head.62")|Merge lane L2 ($IB) PR #62"
check "W10e … the generator ran once, inside the temporary worktree" \
  "$(grep -c . "$T/gen.calls" | tr -d ' '):$(case "$(head -1 "$T/gen.calls")" in "$T/tmp/automate-wave-$G-w1."*/wt) echo in-wt ;; *) head -1 "$T/gen.calls" ;; esac)" "1:in-wt"
has "W10f … and the wave PR body lists the regenerated file and its lane" "$(cat "$T/gh/create.$(ncreate)")" \
  "- Regenerated on a merge conflict (by the generator \`.agent/generated-files.tsv\` declares, on the merged tree): gen.json (L2)"
# W10g — mixed: gen.json AND hand-written hand.txt conflict ⇒ the plain conflict STOP, no regeneration
H=automate-2026-12-12-110000; RFH="$P/.supervisor/automate/$H.md"
mk_parent "$H" "- wave: 1 | items: $IA, $IB"
w10_lane "$H" 1 "$IA" 63 c "hand by L1"; w10_lane "$H" 2 "$IB" 64 d "hand by L2"
: > "$T/gen.calls"
out="$(wb "$RFH")"; rc=$?
KW="$(kept_wt "$out")"
check "W10g a mixed conflict (generated + hand-written) ⇒ STOPPED merge_conflict naming both files, exit 2" "$rc:$(printf '%s\n' "$out" | tail -n1)" \
  "2:wave-build: STOPPED — conflict merging L2 (PR #64) in gen.json, hand.txt — $(pack_stop "$H"); worktree kept at $KW"
check "W10h … no generator ran, no regenerated line, the merge aborted clean, nothing pushed" \
  "$(grep -c . "$T/gen.calls" | tr -d ' '):$(printf '%s\n' "$out" | grep -c '^wave-build: regenerated' | tr -d ' '):$(git -C "$KW" status --porcelain | wc -l | tr -d ' '):$(origin_has "wave/$H-w1")" "0:0:0:no"
check "W10g2 … the pack carries hand.txt to edit and gen.json as generated (never hand-edited)" \
  "$(awk -F'\t' '$1 == "file" || $1 == "generated" { print $1 "=" $2 }' "$P/.supervisor/wave-conflict/$H/manifest" | paste -sd '|' -):$([ -e "$P/.supervisor/wave-conflict/$H/files/gen.json" ] && echo copied)" \
  "generated=gen.json|file=hand.txt:"
echo "hand by L1 and L2" > "$P/.supervisor/wave-conflict/$H/files/hand.txt"
: > "$T/gen.calls"
out="$(wb "$RFH" --resolved)"; rc=$?
check "W10g3 --resolved on the mixed pack: hand.txt from the pack, gen.json regenerated on the merged tree, PR opened, exit 0" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^wave-build: resolved — hand.txt, gen.json merging L2 (PR #64), integrated from the conflict pack$' | tr -d ' '):$(grep -c . "$T/gen.calls" | tr -d ' '):$(git --git-dir="$ORIGIN" show "wave/$H-w1:hand.txt"):$(git --git-dir="$ORIGIN" show "wave/$H-w1:gen.json" | paste -sd ',' -):$(origin_has "wave/$H-w1")" \
  "0:1:1:hand by L1 and L2:base,c,d:yes"
# W10i — a generator that fails ⇒ STOPPED regen_failed, the merge aborted, nothing pushed
I=automate-2026-12-12-120000; RFI="$P/.supervisor/automate/$I.md"
mk_parent "$I" "- wave: 1 | items: $IA, $IB"
w10_lane "$I" 1 "$IA" 65 e; w10_lane "$I" 2 "$IB" 66 f
ev_on; out="$(STUB_GEN_RC=3 wb "$RFI")"; rc=$?; ev_off
KW="$(kept_wt "$out")"
check "W10i a failing generator ⇒ STOPPED naming the file, the generator and its exit, exit 2" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c "^wave-build: STOPPED — conflict merging L2 (PR #66) in gen.json: its generator failed (bash tools/gen.sh exit 3) — log .*/regen.log — merge aborted; nothing pushed; worktree kept at " | tr -d ' ')" "2:1"
check "W10j … one script event fail/regen_failed; merge aborted clean (no MERGE_HEAD); nothing pushed" \
  "$(ev_got):$(git -C "$KW" rev-parse -q --verify MERGE_HEAD >/dev/null && echo merging || echo none):$(git -C "$KW" status --porcelain | wc -l | tr -d ' '):$(origin_has "wave/$I-w1")" \
  "automate-wave/wave-build/fail/regen_failed:none:0:no"
drop_local "$KW" "wave/$I-w1"
# W10i2/W10i3 — the two failures found AFTER the files are staged still name the conflicted file (gen.json), never
# an empty `in :` — a generator leaving conflict markers, and one also writing a file it is not declared for
for w10m in markers stray; do
  I2="automate-2026-12-12-12$([ "$w10m" = markers ] && echo 1 || echo 2)000"; RFI2="$P/.supervisor/automate/$I2.md"
  mk_parent "$I2" "- wave: 1 | items: $IA, $IB"
  w10_lane "$I2" 1 "$IA" "$([ "$w10m" = markers ] && echo 71 || echo 73)" "m1$w10m"; w10_lane "$I2" 2 "$IB" "$([ "$w10m" = markers ] && echo 72 || echo 74)" "m2$w10m"
  out="$(STUB_GEN_MODE=$w10m wb "$RFI2")"; rc=$?
  KW="$(kept_wt "$out")"
  # the stray file stays in the kept worktree as evidence (merge --abort leaves untracked files; the STOP line names it)
  if [ "$w10m" = markers ]; then why="gen.json still carries conflict markers after its generator ran"; n2=72; left=""
  else why="its generator also changed files it is not declared for (extra.txt)"; n2=74; left="?? extra.txt"; fi
  check "W10i-$w10m a generator that $([ "$w10m" = markers ] && echo 'leaves conflict markers' || echo 'writes an undeclared file') ⇒ STOPPED regen_failed naming gen.json, merge aborted clean, nothing pushed" \
    "$rc:$(printf '%s\n' "$out" | tail -n1):$(git -C "$KW" rev-parse -q --verify MERGE_HEAD >/dev/null && echo merging || echo none):$(git -C "$KW" status --porcelain --untracked-files=all):$(origin_has "wave/$I2-w1")" \
    "2:wave-build: STOPPED — conflict merging L2 (PR #$n2) in gen.json: $why — merge aborted; nothing pushed; worktree kept at $KW:none:$left:no"
  drop_local "$KW" "wave/$I2-w1"
done
# W10m — the TABLE itself conflicts (two lanes each append their own row) beside a gen.json conflict ⇒ the plain
# merge_conflict STOP naming both, no generator run: a half-merged table is never read as a declaration
M10=automate-2026-12-12-125000; RFM10="$P/.supervisor/automate/$M10.md"
mk_parent "$M10" "- wave: 1 | items: $IA, $IB"
for n10 in 1 2; do
  it10="$IA"; [ "$n10" = 1 ] || it10="$IB"
  w10_lane "$M10" "$n10" "$it10" "7$((4 + n10))" "t$n10"
  d10="$T/work/primary-lanes/$M10/L$n10"
  printf 'new%s.json\tbash tools/gen.sh\n' "$n10" >> "$d10/.agent/generated-files.tsv"
  git -C "$d10" commit -qam "lane $n10 declares new$n10.json"; git -C "$d10" push -q origin "feature/$M10-$n10" 2>/dev/null
  git -C "$d10" rev-parse HEAD > "$T/gh/head.7$((4 + n10))"; git -C "$d10" diff --name-only "origin/main...HEAD" > "$T/gh/diff.7$((4 + n10))"
done
: > "$T/gen.calls"
out="$(wb "$RFM10")"; rc=$?
KW="$(kept_wt "$out")"
check "W10m the table itself conflicted (beside gen.json) ⇒ STOPPED merge_conflict naming both, no generator run, merge aborted clean" \
  "$rc:$(printf '%s\n' "$out" | tail -n1):$(grep -c . "$T/gen.calls" | tr -d ' '):$(git -C "$KW" status --porcelain | wc -l | tr -d ' ')" \
  "2:wave-build: STOPPED — conflict merging L2 (PR #76) in .agent/generated-files.tsv, gen.json — no conflict pack (the generated-files table itself conflicted): ask the owner ONE AUT-CONFLICT question; worktree kept at $KW:0:0"
drop_local "$KW" "wave/$M10-w1"
# W10k — mutation control: with the table row removed the SAME two-lane fixture STOPs (the table is load-bearing)
J=automate-2026-12-12-130000; RFJ="$P/.supervisor/automate/$J.md"
mk_parent "$J" "- wave: 1 | items: $IA, $IB"
git -C "$T/other" pull -q --ff-only origin main 2>/dev/null
printf '# fixture, no rows\n' > "$T/other/.agent/generated-files.tsv"
git -C "$T/other" commit -qam "undeclare gen.json"; git -C "$T/other" push -q origin main 2>/dev/null
git -C "$P" pull -q --ff-only origin main 2>/dev/null
w10_lane "$J" 1 "$IA" 67 g; w10_lane "$J" 2 "$IB" 68 h
out="$(wb "$RFJ")"; rc=$?
KW="$(kept_wt "$out")"
check "W10k mutation: gen.json NOT declared ⇒ the same conflict STOPs merge_conflict (the table, not a hard-coded path, decides)" \
  "$rc:$(printf '%s\n' "$out" | tail -n1)" \
  "2:wave-build: STOPPED — conflict merging L2 (PR #68) in gen.json — $(pack_stop "$J"); worktree kept at $KW"
check "W10k2 the merge_conflict stop is preceded by ONE landed line (D80, merge-overlap-landed): a lane-vs-lane conflict, nothing landed on main" \
  "$(printf '%s\n' "$out" | tail -n2 | head -n1)" \
  "wave-build: landed — main moved under L2: 0 commit(s) since its merge-base, none shares its files"
drop_local "$KW" "wave/$J-w1"

# W10l the repo's own table declares loomwright/capabilities.json with its generator (the live case)
check "W10l this repo's .agent/generated-files.tsv declares loomwright/capabilities.json ⇒ build-capabilities.sh" \
  "$(bash -c '. "$1"; _lanes_gen_of "$2" loomwright/capabilities.json' _ "$L" "$(cd "$HERE/../.." && pwd)" 2>/dev/null)" "bash loomwright/scripts/build-capabilities.sh"

# ---- W11: a hand-written conflict is integrated by the coordinator, never left as free text -------------
# Live shape (run automate-2026-12-09-005520, wave 5, 2026-12-14): two lanes each rewrote the same two adjacent
# bullets of a skill file (lanes.md). wave-build STOPs on it as before, but now writes a CONFLICT PACK inside the
# primary checkout (.supervisor/wave-conflict/<run_id>/: a manifest + each conflicted file with its markers), so a
# coordinator confined to its own checkout can integrate both sides there; `wave-build --resolved` then redoes the
# merge itself, takes the resolved files, commits it and finishes the build (CI, release, push, PR, record).
git -C "$T/other" pull -q --ff-only origin main 2>/dev/null
printf -- '- intro\n- no_pr_stop: never resume it.\n- died: the owner decides.\n- owner note: a file argument.\n- parks are per lane.\n' > "$T/other/doc.md"
git -C "$T/other" checkout -q "$MAIN0" -- scripts   # W5 dropped them: this wave runs the local CI and the release step
git -C "$T/other" add doc.md scripts; git -C "$T/other" commit -qm "doc fixture"; git -C "$T/other" push -q origin main 2>/dev/null
git -C "$P" pull -q --ff-only origin main 2>/dev/null
K=automate-2026-12-14-100000; RFK="$P/.supervisor/automate/$K.md"; PACK="$P/.supervisor/wave-conflict/$K"
mk_parent "$K" "- wave: 5 | items: $IA, $IB"
mk_lane "$K" 1 "$IA" 81 doc.md "$(printf -- '- intro\n- no_pr_stop: never resume it, or a died phase past its bound.\n- died: the owner decides; resume its own run.\n- owner note: a file argument.\n- parks are per lane.')"
mk_lane "$K" 2 "$IB" 82 doc.md "$(printf -- '- intro\n- no_pr_stop: never resume it.\n- died: the owner decides. A hand-merged dead lane reads merged.\n- owner note: a file argument.\n- parks are per lane.')"
H81="$(cat "$T/gh/head.81")"; H82="$(cat "$T/gh/head.82")"
out="$(wb "$RFK")"; rc=$?
KW="$(kept_wt "$out")"
check "W11 a hand-written conflict ⇒ STOPPED merge_conflict naming the pack and the --resolved step, exit 2 (never 'integrate by hand')" \
  "$rc:$(printf '%s\n' "$out" | tail -n1)" \
  "2:wave-build: STOPPED — conflict merging L2 (PR #82) in doc.md — integrate it: edit each file under $PACK/files/ to keep both sides (wave-plan's conflict rules), then run wave-build $RFK --wave-branch wave/$K-w5 --resolved; if it cannot be resolved safely, ask the owner ONE AUT-CONFLICT question; worktree kept at $KW"
check "W11b … the pack: a manifest naming lane, PR, head, wave branch, worktree and file, and the file with both sides' markers" \
  "$(awk -F'\t' '$1 ~ /^(lane|pr|sha|branch|worktree|file)$/ { print $1 "=" $2 }' "$PACK/manifest" | paste -sd '|' -):$(grep -c '^<<<<<<< \|^>>>>>>> ' "$PACK/files/doc.md" | tr -d ' ')" \
  "lane=L2|pr=82|sha=$H82|branch=wave/$K-w5|worktree=$KW|file=doc.md:2"
check "W11c … the stop is recorded on the parent ## Progress (a host sees it), the merge aborted, nothing pushed" \
  "$(grep -c "wave build stopped: conflict merging L2 (PR #82) in doc.md — conflict pack .supervisor/wave-conflict/$K$" "$RFK" | tr -d ' '):$(git -C "$KW" status --porcelain | wc -l | tr -d ' '):$(origin_has "wave/$K-w5")" "1:0:no"
# W11n — the live 2026-12-15 sequence: a host ran this build as its own step, so the STOPPED line went to the host's log,
# and the host woke a fresh coordinator with a plain `/automate --resume <run_id>`. The resume driver reads THIS pack (the
# real writer's manifest, not a fixture) and routes to the same --resolved command the STOP line names
NSO="$(cd "$P" && bash "$HERE/automate-next-step.sh" --resume "$P/.supervisor/automate" --run "$K" --non-interactive --session-id sess-woken-w11 2>/dev/null)"
check "W11n a woken coordinator's --resume reads the real pack: next=wave_conflict, its integrate == the STOP line's --resolved command, AUT-CONFLICT" \
  "$(printf '%s' "$NSO" | jq -r --arg ws "$HERE/automate-wave.sh" '[.stop, .next, .wave_conflict.lane, (.wave_conflict.pr | tostring), (.wave_conflict.files | join(",")), .wave_conflict.question.header,
      (.wave_conflict.integrate == ("bash " + $ws + " wave-build " + .run_file + " --wave-branch " + .wave_conflict.branch + " --resolved") | tostring), .wave_conflict.branch] | join("|")' 2>/dev/null)" \
  "coordinator_run|wave_conflict|L2|82|doc.md|AUT-CONFLICT|true|wave/$K-w5"
R11="$(refs_state)"; n11="$(ncreate)"
out="$(wb "$RFK")"; rc=$?
check "W11d a plain re-run while the pack is open ⇒ refused naming the exact integrate-or-ask step (files, --resolved, AUT-CONFLICT), exit 1, nothing created" \
  "$rc:$(printf '%s\n' "$out" | tail -n1):$(refs_state | cksum)" \
  "1:wave-build: refused — wave/$K-w5 holds a stopped build's conflict pack ($PACK) for L2 (PR #82) in doc.md — a plain wave-build cannot run while it is open; integrate it: edit each file under $PACK/files/ to keep both sides (wave-plan's conflict rules), then run wave-build $RFK --wave-branch wave/$K-w5 --resolved; if it cannot be resolved safely, ask the owner ONE AUT-CONFLICT question (Resolve with my note · Keep parked):$(printf '%s\n' "$R11" | cksum)"
out="$(wb "$RFK" --wave-branch wave/other-name)"; rc=$?
check "W11d2 … a plain re-run asking another --wave-branch is refused too, naming the branch the pack records (not the requested one)" \
  "$rc:$(printf '%s\n' "$out" | tail -n1):$(refs_state | cksum)" \
  "1:wave-build: refused — wave/$K-w5 holds a stopped build's conflict pack ($PACK) for L2 (PR #82) in doc.md — a plain wave-build cannot run while it is open; integrate it: edit each file under $PACK/files/ to keep both sides (wave-plan's conflict rules), then run wave-build $RFK --wave-branch wave/$K-w5 --resolved; if it cannot be resolved safely, ask the owner ONE AUT-CONFLICT question (Resolve with my note · Keep parked):$(printf '%s\n' "$R11" | cksum)"
out="$(wb "$RFK" --resolved)"; rc=$?
check "W11e --resolved with conflict markers still in the pack ⇒ refused naming the file, exit 1, nothing changed" \
  "$rc:$(printf '%s\n' "$out" | tail -n1):$(refs_state | cksum):$(ncreate)" \
  "1:wave-build: refused — doc.md in the conflict pack still carries conflict markers — finish integrating it, then re-run --resolved:$(printf '%s\n' "$R11" | cksum):$n11"
RESOLVED="$(printf -- '- intro\n- no_pr_stop: never resume it, or a died phase past its bound.\n- died: the owner decides; resume its own run. A hand-merged dead lane reads merged.\n- owner note: a file argument.\n- parks are per lane.')"
printf '%s\n' "$RESOLVED" > "$PACK/files/doc.md"
sed 's/^head\t.*/head\t0000000000000000000000000000000000000000/' "$PACK/manifest" > "$T/m.stale"; cp "$PACK/manifest" "$T/m.keep"; cp "$T/m.stale" "$PACK/manifest"
out="$(wb "$RFK" --resolved)"; rc=$?
check "W11f a stale pack (the wave branch moved since the stop) ⇒ refused, exit 1, nothing changed" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c "^wave-build: refused — the conflict pack is stale: wave/$K-w5 is at .* not the 000000000000 the stop recorded" | tr -d ' '):$(refs_state | cksum)" \
  "1:1:$(printf '%s\n' "$R11" | cksum)"
cp "$T/m.keep" "$PACK/manifest"
: > "$T/ci.calls"
out="$(wb "$RFK" --resolved)"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
URL11="$(printf '%s\n' "$out" | sed -n 's/^wave-build: opened — \(https:[^ ]*\).*/\1/p')"
check "W11g --resolved integrates the coordinator's file, finishes the build and opens the wave PR, exit 0" \
  "$rc:$([ -n "$URL11" ] && echo opened):$(origin_has "wave/$K-w5")" "0:opened:yes"
has "W11h … one resolved line naming the file and the lane" "$out" "wave-build: resolved — doc.md merging L2 (PR #82), integrated from the conflict pack"
check "W11i … the wave branch carries the integrated file, L1 then L2 merged at their exact heads, the release commit last" \
  "$(git --git-dir="$ORIGIN" show "wave/$K-w5:doc.md" | cksum):$(git --git-dir="$ORIGIN" log --merges --format=%P "main..wave/$K-w5" | awk '{ a[NR] = $2 } END { for (i = NR; i > 0; i--) print a[i] }' | paste -sd ',' -):$(git --git-dir="$ORIGIN" log -1 --format=%s "wave/$K-w5" | cut -c1-17)" \
  "$(printf '%s\n' "$RESOLVED" | cksum):$H81,$H82:chore(release): v"
check "W11j … the merge commit changes nothing outside the conflicted file beyond what the lane brought (the lane's own diff)" \
  "$(git --git-dir="$ORIGIN" diff --name-only "wave/$K-w5~1^2" "wave/$K-w5~1" | paste -sd ',' -)" "doc.md"
check "W11k … CI ran on the integrated tree" "$(grep -c . "$T/ci.calls" | tr -d ' ')" 1
BODY11="$(cat "$T/gh/create.$(ncreate)")"
has "W11l … the wave PR body lists the integrated file and its lane for the owner's review" "$BODY11" \
  "- Integrated on a merge conflict (by the coordinator, from the conflict pack — review it before merging): doc.md (L2)"
check "W11m … the Progress record names both lanes and the integration" \
  "$(grep -c "wave built: wave/$K-w5 — PR $URL11 (lanes: L1 PR #81, L2 PR #82; ci pass; release v1.1.0; overlap 1 file(s) changed by 2+ lanes; integrated doc.md (L2))$" "$RFK" | tr -d ' ')" 1
check "W11n … the pack and the temporary worktree are gone" "$([ -e "$PACK" ] && echo pack):$([ -d "$KW" ] && echo wt)" ":"
mkdir -p "$PACK/files"; printf 'lane\tL2\nbranch\twave/%s-w5-r2\n' "$K" > "$PACK/manifest"   # a stale pack left by a rebuilt wave
out="$(wb "$RFK" --resolved)"; rc=$?
check "W11q an open wave PR clears a leftover conflict pack of this run (it would hold the Stop guard forever)" "$([ -e "$PACK" ] && echo pack)" ""
check "W11o --resolved once the PR is open ⇒ the idempotent done line, exit 0" "$rc:$(printf '%s\n' "$out" | tail -n1)" "0:wave-build: done — wave PR $URL11 already open"
L2=automate-2026-12-14-110000; RFL2="$P/.supervisor/automate/$L2.md"
mk_parent "$L2" "- wave: 1 | items: $IA, $IB"
out="$(wb "$RFL2" --resolved)"; rc=$?
check "W11p --resolved with no conflict pack ⇒ refused, exit 1" "$rc:$(printf '%s\n' "$out" | tail -n1)" \
  "1:wave-build: refused — --resolved: no conflict pack at $P/.supervisor/wave-conflict/$L2 (nothing stopped on a conflict)"

# ---- W12: a dead build recovers itself (run automate-2026-12-09-005520, wave 6, 2026-12-14) ----------------
# wave-build merged both lanes into its local wave branch, then its process was killed in local CI (exit 143):
# no lock holder, nothing on origin, no PR — only the local branch and its kept worktree. A re-run used to refuse
# `branch_exists` and tell the owner to `git worktree remove` / `git branch -D` by hand. Now it reclaims a branch
# that is provably its own dead build and rebuilds; anything else is ONE AUT-REBUILD ask, never shell steps.
D=automate-2026-12-14-170000; RFD="$P/.supervisor/automate/$D.md"
mk_parent "$D" "- wave: 6 | items: $IA, $IB"
mk_lane "$D" 1 "$IA" 61 d1.txt "dead one"
mk_lane "$D" 2 "$IB" 62 d2.txt "dead two"
out="$(STUB_CI_RC=143 wb "$RFD")"; rc=$?
KW="$(kept_wt "$out")"; DTIP="$(git -C "$P" rev-parse -q --verify "refs/heads/wave/$D-w6")"
check "W12 fixture: the killed build left the local branch (both lane merges) and its worktree, nothing on origin" \
  "$rc:$([ -d "$KW" ] && echo kept):$(git -C "$P" log --merges --format=%s "origin/main..wave/$D-w6" | wc -l | tr -d ' '):$(origin_has "wave/$D-w6")" "2:kept:2:no"
# the process was killed, not stopped: its lock holder is a dead pid (reclaimed), and CI left a file in the worktree
mkdir "$P/.supervisor/automate/$D.wave-build.lock"; printf '999999 Mon Dec 14 17:02:06 2026\n' > "$P/.supervisor/automate/$D.wave-build.lock/holder"
echo partial > "$KW/ci-leftover.txt"
NC0="$(ncreate)"
out="$(wb "$RFD")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "W12a a re-run reclaims its own dead build and opens the wave PR, exit 0" "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: opened — https://' | tr -d ' ')" "0:1"
has "W12b … one reclaimed line naming the branch, its old tip and why it is dead" "$out" \
  "wave-build: reclaimed — wave/$D-w6 at ${DTIP:0:12}: a dead build's (lane merges L1 PR #61, L2 PR #62; no live wave-build, not on origin, no PR) — its worktree and branch removed, rebuilding from origin/main"
check "W12c … the old worktree and its temporary folder are gone, one new PR, the branch on origin with both merges and the release commit" \
  "$([ -e "$KW" ] && echo wt):$([ -e "$(dirname "$KW")" ] && echo tmp):$(( $(ncreate) - NC0 )):$(git --git-dir="$ORIGIN" log --first-parent --format=%s "main..wave/$D-w6" | sed 's/ (.*//' | paste -sd ',' -)" \
  "::1:chore(release): v1.1.0 — fold wave 6 fragments,Merge lane L2,Merge lane L1"
check "W12d … the parent ## Progress records the reclaimed tip (recoverable) before the wave built line" \
  "$(grep -c "wave build reclaimed: wave/$D-w6 at $DTIP — a dead build's (lane merges L1 PR #61, L2 PR #62)" "$RFD" | tr -d ' '):$(grep -c "wave built: wave/$D-w6 — PR" "$RFD" | tr -d ' ')" "1:1"
# --- ambiguous: refused, nothing touched, ONE AUT-REBUILD ask that names a fresh branch ---
amb_line() { printf "ask the owner ONE AUT-REBUILD question (Build on a fresh branch ⇒ run wave-build %s --wave-branch %s · Keep parked)" "$1" "$2"; }
# (a) a commit that is not a lane merge of this wave (someone's hand work on the branch)
out="$(STUB_CI_RC=143 wb "$RFD" --wave-branch wave/hand)"; KW="$(kept_wt "$out")"
echo "hand edit" > "$KW/hand.txt"; git -C "$KW" add hand.txt; git -C "$KW" commit -qm "hand fix on the wave branch"
R0="$(refs_state)"
out="$(wb "$RFD" --wave-branch wave/hand)"; rc=$?
check "W12e a branch carrying a commit that is not one of this wave's lane merges ⇒ refused, exit 1, refs and worktrees untouched" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c "^wave-build: refused — local branch wave/hand already exists and is not a dead wave-build's (it carries $(git -C "$KW" rev-parse --short=12 HEAD) \"hand fix on the wave branch\", not one of this wave's lane merges) — nothing changed; $(amb_line "$RFD" wave/hand-r2)\$" | tr -d ' '):$(refs_state)" "1:1:$R0"
# (b) the suggested fresh branch skips a name already taken (locally, here)
git -C "$P" branch wave/hand-r2 "$MAIN0"
out="$(wb "$RFD" --wave-branch wave/hand)"
has "W12f … the fresh branch it names is the first -r<n> free locally and on origin" "$out" "$(amb_line "$RFD" wave/hand-r3)"
git -C "$P" branch -D wave/hand-r2 >/dev/null; drop_local "$KW" wave/hand
# (c) the branch checked out somewhere that is not a wave-build worktree
out="$(STUB_CI_RC=143 wb "$RFD" --wave-branch wave/elsewhere)"; KW="$(kept_wt "$out")"
git -C "$P" worktree remove --force "$KW"; rm -rf "$(dirname "$KW")"; git -C "$P" worktree add -q "$T/my-checkout" wave/elsewhere
R0="$(refs_state)"
out="$(wb "$RFD" --wave-branch wave/elsewhere)"; rc=$?
check "W12g a branch checked out outside wave-build's own temporary worktrees ⇒ refused, exit 1, untouched" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c "is not a dead wave-build's (it is checked out at $T/my-checkout, not a wave-build worktree)" | tr -d ' '):$(refs_state)" "1:1:$R0"
git -C "$P" worktree remove --force "$T/my-checkout"; git -C "$P" branch -D wave/elsewhere >/dev/null
# (d) a CLOSED PR once came from the branch
out="$(STUB_CI_RC=143 wb "$RFD" --wave-branch wave/closed-pr)"; KW="$(kept_wt "$out")"
jq -c '. + [{number: 977, url: "https://github.com/o/r/pull/977", state: "CLOSED", headRefName: "wave/closed-pr"}]' "$T/gh/prs.json" > "$T/gh/prs.tmp" && mv "$T/gh/prs.tmp" "$T/gh/prs.json"
R0="$(refs_state)"
out="$(wb "$RFD" --wave-branch wave/closed-pr)"; rc=$?
check "W12h a branch some PR came from (closed) ⇒ refused, exit 1, untouched" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c "is not a dead wave-build's (PR #977 (CLOSED) came from it)" | tr -d ' '):$(refs_state)" "1:1:$R0"
drop_local "$KW" wave/closed-pr
# (e) a dead build whose worktree folder is already gone (TMPDIR cleaned) is still its own: reclaimed
out="$(STUB_CI_RC=143 wb "$RFD" --wave-branch wave/tmp-gone)"; KW="$(kept_wt "$out")"; rm -rf "$(dirname "$KW")"
out="$(wb "$RFD" --wave-branch wave/tmp-gone)"; rc=$?
check "W12i a dead build whose temporary folder was cleaned away is reclaimed (its worktree record goes with it)" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^wave-build: reclaimed — wave/tmp-gone at ' | tr -d ' '):$(git -C "$P" worktree list --porcelain | grep -c "^worktree $(dirname "$KW")" | tr -d ' ')" "0:1:0"
# (f) a build that reached its release commit and then stopped at the push (push_failed): the tip is the release
# commit, which the dead-build check allows only at the tip — reclaimed, rebuilt and pushed on the re-run
printf '#!/usr/bin/env bash\nwhile read -r o n r; do case "$r" in refs/heads/wave/push-fail) echo "rejected by stub" >&2; exit 1 ;; esac; done\nexit 0\n' > "$ORIGIN/hooks/pre-receive"; chmod +x "$ORIGIN/hooks/pre-receive"
out="$(wb "$RFD" --wave-branch wave/push-fail)"; rc=$?; KW="$(kept_wt "$out")"
rm -f "$ORIGIN/hooks/pre-receive"
PTIP="$(git -C "$P" rev-parse -q --verify refs/heads/wave/push-fail)"
check "W12k fixture: a push_failed STOP after the release commit — exit 2, the release commit at the tip, nothing on origin" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: STOPPED — the push of wave/push-fail failed' | tr -d ' '):$(git -C "$P" log -1 --format=%s wave/push-fail | grep -c '^chore(release): v1.1.0 — fold wave 6 fragments' | tr -d ' '):$(origin_has wave/push-fail)" "2:1:1:no"
out="$(wb "$RFD" --wave-branch wave/push-fail)"; rc=$?
check "W12l … a re-run reclaims it (lane merges then the release commit at the tip) and opens the wave PR" \
  "$rc:$(printf '%s\n' "$out" | grep -c "^wave-build: reclaimed — wave/push-fail at ${PTIP:0:12}: a dead build's (lane merges L1 PR #61, L2 PR #62; " | tr -d ' '):$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: opened — https://' | tr -d ' '):$([ -e "$KW" ] && echo wt):$(origin_has wave/push-fail)" "0:1:1::yes"
# (g) a locked worktree on the branch is never reclaimed (someone pinned it on purpose)
out="$(STUB_CI_RC=143 wb "$RFD" --wave-branch wave/locked-wt)"; KW="$(kept_wt "$out")"
git -C "$P" worktree lock --reason "kept for inspection" "$KW"
R0="$(refs_state)"
out="$(wb "$RFD" --wave-branch wave/locked-wt)"; rc=$?
check "W12m a dead build whose worktree is locked ⇒ refused with the AUT-REBUILD ask, exit 1, refs and worktrees untouched" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c "^wave-build: refused — local branch wave/locked-wt already exists and is not a dead wave-build's (its worktree $KW is locked) — nothing changed; $(amb_line "$RFD" wave/locked-wt-r2)\$" | tr -d ' '):$(refs_state):$([ -d "$KW" ] && echo kept)" "1:1:$R0:kept"
git -C "$P" worktree unlock "$KW"; drop_local "$KW" wave/locked-wt
# (h) a same-named local branch with unrelated history (an orphan): no merge-base with origin/main ⇒ refused, untouched
OTREE="$(git -C "$P" mktree </dev/null)"; OSHA="$(git -C "$P" commit-tree "$OTREE" -m "orphan root" </dev/null)"
git -C "$P" branch wave/orphan "$OSHA"; R0="$(refs_state)"
out="$(wb "$RFD" --wave-branch wave/orphan)"; rc=$?
check "W12n a local wave branch of unrelated history (orphan) ⇒ refused with the AUT-REBUILD ask, exit 1, untouched" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c "^wave-build: refused — local branch wave/orphan already exists and is not a dead wave-build's (it shares no history with origin/main) — nothing changed; $(amb_line "$RFD" wave/orphan-r2)\$" | tr -d ' '):$(refs_state)" "1:1:$R0"
git -C "$P" branch -D wave/orphan >/dev/null
# (i) the reclaim itself fails (git branch -D refused: the ref is locked by another git) ⇒ refused reclaim_failed,
# exit 1, naming the failure; the branch stays and nothing is built
out="$(STUB_CI_RC=143 wb "$RFD" --wave-branch wave/reclaim-fail)"; KW="$(kept_wt "$out")"
RLOCK="$P/.git/refs/heads/wave/reclaim-fail.lock"; : > "$RLOCK"; NC0="$(ncreate)"
ev_on; out="$(wb "$RFD" --wave-branch wave/reclaim-fail)"; rc=$?; ev_off
check "W12o a reclaim whose git branch -D fails ⇒ refused naming it, exit 1, one fail reclaim_failed event, no PR, nothing on origin, the branch kept" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c "^wave-build: refused — reclaiming the dead build on wave/reclaim-fail failed: removed worktree $KW; git branch -D wave/reclaim-fail failed: .* — the branch is kept, and a re-run reclaims the rest\$" | tr -d ' '):$(ev_got):$(( $(ncreate) - NC0 )):$(origin_has wave/reclaim-fail):$(git -C "$P" rev-parse -q --verify refs/heads/wave/reclaim-fail >/dev/null && echo kept)" \
  "1:1:automate-wave/wave-build/fail/reclaim_failed:0:no:kept"
rm -f "$RLOCK"
out="$(wb "$RFD" --wave-branch wave/reclaim-fail)"; rc=$?
check "W12p … and once the lock is gone, a re-run reclaims the half-reclaimed branch (no worktree left, its lane merges still prove it) and opens the wave PR" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^wave-build: reclaimed — wave/reclaim-fail at ' | tr -d ' '):$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: opened — https://' | tr -d ' '):$(origin_has wave/reclaim-fail)" "0:1:1:yes"
check "W12j no forbidden gh call in W12" "$(cat "$T/gh/FORBIDDEN" 2>/dev/null)" ""

# ---- W13: the owner's standing wave-branch ruling (run automate-2026-12-09-005520, wave 6, 2026-12-15) ----------
# The owner's 10:23 reply ruled: build wave 6 with --wave-branch wave/<run>-w6 and leave the dead build's local -w1
# and its worktree alone. Only the session that got the reply knew it; the coordinator woken at 11:51 ran a plain
# wave-build, whose default branch was the dead -w1 (the run's wave line reads `wave: 1`), and step 4a reclaimed and
# rebuilt it. Recorded by run-owner-note, the ruling is the resolver's default: a plain build follows it.
G=automate-2026-12-15-102350; RFG="$P/.supervisor/automate/$G.md"
mk_parent "$G" "- wave: 1 | items: $IA, $IB"
mk_lane "$G" 1 "$IA" 71 g1.txt "ruled one"
mk_lane "$G" 2 "$IB" 72 g2.txt "ruled two"
out="$(STUB_CI_RC=143 wb "$RFG")"; KW="$(kept_wt "$out")"; GTIP="$(git -C "$P" rev-parse -q --verify "refs/heads/wave/$G-w1")"
check "W13 fixture: a killed build left the dead local wave/<run>-w1 and its worktree" "$([ -d "$KW" ] && echo kept):$([ -n "$GTIP" ] && echo tip)" "kept:tip"
GN="$T/g-reply.txt"
printf 'Owner rulings for wave 6, in this order:\n1. L17 (#1195) first: fix in the lane before any wave build.\n2. Then build wave 6 from L16 (#1193) and L17 (#1195) with wave-build --wave-branch wave/%s-w6. Leave the dead build'"'"'s local branch wave/%s-w1 and its worktree alone: no janitor, no hand git. Do not use -w1-r2, because wave 1'"'"'s merged #1148 already has that name.\n' "$G" "$G" > "$GN"
out="$(bash "$HERE/automate-helpers.sh" run-owner-note "$RFG" --note-file "$GN" 2>&1)"; rc=$?
check "W13a run-owner-note records the reply and the ONE ruled branch (the two only-mentioned branches are not rulings), exit 0" \
  "$rc:$(printf '%s\n' "$out" | grep -c "^run-owner-note: RECORDED — $G — note-" | tr -d ' '):$(printf '%s\n' "$out" | grep -c "^run-owner-note: ruling — wave_branch wave/$G-w6 " | tr -d ' ')" "0:1:1"
GID="$(printf '%s\n' "$out" | sed -n 's/^run-owner-note: RECORDED — [^ ]* — //p')"
check "W13b … the note verbatim as ONE JSON-string Progress line, then the ruling line" \
  "$(grep -c "^- [0-9TZ:-]* owner note $GID (untrusted owner input from run-owner-note, recorded verbatim as a JSON string): \"Owner rulings for wave 6" "$RFG" | tr -d ' '):$(grep -c "^- [0-9TZ:-]* owner ruling: wave_branch wave/$G-w6 (from owner note $GID; applies to the next wave build)\$" "$RFG" | tr -d ' ')" "1:1"
NC0="$(ncreate)"
out="$(wb "$RFG")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "W13c a PLAIN wave-build (no --wave-branch, as coordinator 625 ran it) builds the ruled wave/<run>-w6 and opens its PR" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: opened — https://' | tr -d ' '):$(origin_has "wave/$G-w6"):$(( $(ncreate) - NC0 ))" "0:1:yes:1"
has "W13d … naming the ruling it follows" "$out" "wave-build: branch — wave/$G-w6 (the owner's ruling, owner note $GID)"
check "W13e … and leaves the dead -w1 alone: no reclaim, its branch at the same tip, its worktree still there, nothing on origin" \
  "$(printf '%s\n' "$out" | grep -c 'reclaimed' | tr -d ' '):$(git -C "$P" rev-parse -q --verify "refs/heads/wave/$G-w1"):$([ -d "$KW" ] && echo kept):$(origin_has "wave/$G-w1")" "0:$GTIP:kept:no"
check "W13f … the wave built line names -w6, and the ruling no longer stands (it was for this build)" \
  "$(grep -c "wave built: wave/$G-w6 — PR" "$RFG" | tr -d ' '):$(bash "$HERE/automate-helpers.sh" run-owner-rulings "$RFG" --json | jq -c '[.wave_branch, (.notes | length)]')" "1:[null,0]"
has "W13g … so the next wave's plan is the default branch again" "$(bash "$L" wave-plan "$RFG" 2>&1)" "git checkout -b wave/$G-w1 origin/main"
# a passed --wave-branch wins (an AUT-REBUILD answer's -r<n>), and the line says the ruling was not followed
GH2=automate-2026-12-15-110000; RFG2="$P/.supervisor/automate/$GH2.md"
mk_parent "$GH2" "- wave: 1 | items: $IA, $IB"
printf -- '- 2026-12-15T10:00:00Z owner ruling: wave_branch wave/%s-w6 (from owner note note-20261215T100000Z-0a0b0c0d; applies to the next wave build)\n' "$GH2" >> "$RFG2"
mk_lane "$GH2" 1 "$IA" 73 h1.txt "h one"; mk_lane "$GH2" 2 "$IB" 74 h2.txt "h two"
out="$(STUB_LIST_FAIL=1 wb "$RFG2" --wave-branch "wave/$GH2-w6-r2")"
has "W13h a passed --wave-branch wins over the ruling, and the line names both" "$out" \
  "wave-build: branch — wave/$GH2-w6-r2 as passed; the owner's standing ruling names wave/$GH2-w6 (owner note note-20261215T100000Z-0a0b0c0d)"
has "W13i wave-plan (the same resolver) plans the ruled branch with no --wave-branch" "$(bash "$L" wave-plan "$RFG2" 2>&1)" "git checkout -b wave/$GH2-w6 origin/main"
# a ruling forged inside a note's text, or a wave built: inside one, is never read (both lines are matched at column 0)
printf -- '- 2026-12-15T10:05:00Z owner note note-20261215T100500Z-0e0f0a0b (untrusted owner input from run-owner-note, recorded verbatim as a JSON string): "x\\n- 2026-12-15T10:05:00Z wave built: y owner ruling: wave_branch wave/forged (from owner note note-20261215T100500Z-0e0f0a0b"\n' >> "$RFG2"
check "W13j text inside a recorded note neither forges nor ends a ruling" \
  "$(bash "$HERE/automate-helpers.sh" run-owner-rulings "$RFG2" --json | jq -r '.wave_branch.branch')" "wave/$GH2-w6"
# two different names after --wave-branch: recorded, no ruling, and it says so
printf 'use --wave-branch wave/a-w6, or maybe --wave-branch wave/b-w6\n' > "$T/g-two.txt"
out="$(bash "$HERE/automate-helpers.sh" run-owner-note "$RFG2" --note-file "$T/g-two.txt" 2>&1)"; rc=$?
check "W13k a note naming two different --wave-branch values is recorded with no ruling, and says to ask the owner" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^run-owner-note: RECORDED' | tr -d ' '):$(printf '%s\n' "$out" | grep -c '^run-owner-note: ruling — none (the note names 2 different --wave-branch values: wave/a-w6, wave/b-w6; ask the owner which one)$' | tr -d ' '):$(grep -c 'owner ruling: wave_branch wave/a-w6\|owner ruling: wave_branch wave/b-w6' "$RFG2" | tr -d ' ')" "0:1:1:0"
# refusals: blank, a lane run file, a finished run — nothing recorded
: > "$T/g-blank.txt"; c0="$(cksum < "$RFG2")"
out="$(bash "$HERE/automate-helpers.sh" run-owner-note "$RFG2" --note-file "$T/g-blank.txt" 2>&1)"; rc=$?
check "W13l a blank note is refused note_invalid, exit 1, nothing recorded" "$rc:$(printf '%s' "$out" | grep -c "^run-owner-note: refused — $GH2 — note_invalid — the note file is blank" | tr -d ' '):$([ "$c0" = "$(cksum < "$RFG2")" ] && echo same)" "1:1:same"
out="$(bash "$HERE/automate-helpers.sh" run-owner-note "$T/work/primary-lanes/$GH2/L1/.supervisor/automate/$GH2-L1.md" --note-file "$GN" 2>&1)"; rc=$?
check "W13m a lane's run file is refused not_a_parent (a lane takes lane-launch --owner-note-file)" "$rc:$(printf '%s' "$out" | grep -c '^run-owner-note: refused — ? — not_a_parent — ' | tr -d ' ')" "1:1"

# ---- W14: a lane's in-lane requirement amendment is published before its wave builds (run …-005520, L17) ------
# L17 was converted at the wave end (its metadata pushed), then resumed with the owner's ruling: it amended its
# requirement's acceptance criteria in its own checkout (10:29Z) and re-parked. Nothing pushed that edit — only the
# post-merge close-out would — so the wave PR would ship code the published requirement contradicts. Branch mode:
# a wave lane whose item requirement meta-sync reads ahead of the metadata branch refuses the build, naming the step.
J=automate-2026-12-15-102900; RFJ="$P/.supervisor/automate/$J.md"
mk_parent "$J" "- wave: 1 | items: $IA, $IB"
mk_lane "$J" 1 "$IA" 81 j1.txt "j one"; mk_lane "$J" 2 "$IB" 82 j2.txt "j two"
JL1="$T/work/primary-lanes/$J/L1"
printf 'local_ahead 2\n  .supervisor/automate/%s-L1.md\n  %s\n' "$J" "$IA" > "$T/meta-status"
R0="$(refs_state)"; n0="$(ncreate)"; rm -f "$T/meta-status.calls"
ev_on; out="$(STUB_MODE="on loomwright-meta" wb "$RFJ")"; rc=$?; ev_off
check "W14a branch mode: a lane's requirement ahead of the metadata branch ⇒ refused, exit 1, ONE line for that lane naming lane-convert-ready" \
  "$rc:$(printf '%s\n' "$out" | grep -c "^wave-build: refused — L1: its requirement $IA was changed in the lane and is not on loomwright-meta (local_ahead 2) — publish it first: run lane-convert-ready $JL1 (it re-runs the lane's metadata push), then wave-build again\$" | tr -d ' '):$(printf '%s\n' "$out" | grep -c '^wave-build: refused — L2' | tr -d ' ')" "1:1:0"
check "W14b … nothing created (refs, worktrees, origin, no PR), one fail requirement_unpublished event, status read in each lane" \
  "$(refs_state):$(ncreate):$(ev_got):$(sort "$T/meta-status.calls" | paste -sd ',' -)" "$R0:$n0:automate-wave/wave-build/fail/requirement_unpublished:$JL1,$T/work/primary-lanes/$J/L2"
printf 'conflict 1\n  %s (deleted locally)\n' "$IA" > "$T/meta-status"
out="$(STUB_MODE="on loomwright-meta" wb "$RFJ")"; rc=$?
has "W14c a conflicting (or locally deleted) requirement is refused the same way" "$out" "wave-build: refused — L1: its requirement $IA was changed in the lane and is not on loomwright-meta (conflict 1)"
out="$(STUB_MODE="on loomwright-meta" STUB_META_STATUS_RC=1 wb "$RFJ")"; rc=$?
check "W14d an unreadable meta-sync status fails closed: refused meta_unreadable for each lane, exit 1" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^wave-build: refused — L[12]: meta-sync status unreadable' | tr -d ' ')" "1:2"
# mixed: L1's requirement is ahead, the LATER lane L2's status is unreadable ⇒ both lines, and the one code is the
# specific requirement_unpublished (not the last lane's meta_unreadable)
printf 'local_ahead 1\n  %s\n' "$IA" > "$T/meta-status"
ev_on; out="$(STUB_MODE="on loomwright-meta" STUB_META_FAIL_ROOT="$T/work/primary-lanes/$J/L2" wb "$RFJ")"; rc=$?; ev_off
check "W14d2 L1 unpublished + a later L2 unreadable ⇒ both lanes' lines, exit 1, ONE fail requirement_unpublished event" \
  "$rc:$(printf '%s\n' "$out" | grep -c "^wave-build: refused — L1: its requirement $IA was changed in the lane" | tr -d ' '):$(printf '%s\n' "$out" | grep -c '^wave-build: refused — L2: meta-sync status unreadable' | tr -d ' '):$(ev_got)" \
  "1:1:1:automate-wave/wave-build/fail/requirement_unpublished"
printf 'unreachable\n' > "$T/meta-status"
out="$(STUB_MODE="on loomwright-meta" wb "$RFJ")"; rc=$?
has "W14e an unreachable metadata branch fails closed" "$out" "wave-build: refused — L1: the metadata branch loomwright-meta is unreachable"
out="$(STUB_MODE="unknown no mode line" wb "$RFJ")"; rc=$?
has "W14f an unknown metadata mode fails closed" "$out" "wave-build: refused — L1: metadata mode unknown (cannot prove its requirement $IA is published)"
rm -f "$T/meta-status.calls"
out="$(STUB_MODE=off STUB_LIST_FAIL=1 wb "$RFJ")"
check "W14g mode off (no metadata branch): no status read" "$([ -e "$T/meta-status.calls" ] && echo read || echo none)" "none"
printf 'local_ahead 1\n  .supervisor/automate/%s-L1.md\n' "$J" > "$T/meta-status"
out="$(STUB_MODE="on loomwright-meta" wb "$RFJ")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "W14h only OTHER unpushed files (the requirement published) ⇒ the build goes on and opens the wave PR" \
  "$rc:$(printf '%s\n' "$out" | tail -n1 | grep -c '^wave-build: opened — https://' | tr -d ' ')" "0:1"
rm -f "$T/meta-status" "$T/meta-status.calls"

# ---- W9: the base comes from resolve-base-branch.sh (AC2 / AC9) -------------------------------------
# origin/HEAD stays → main, but the gitignored .supervisor/config.json names `release` (a branch one
# commit ahead of main, so the two bases are distinguishable): lanes are cut off origin/release and
# the wave is built off origin/release with `--base release`. Then an unresolved base (no config,
# origin/HEAD unset and unsettable, gh failing) ⇒ refused, exit 1, nothing created.
git -C "$P" checkout -q -b relprep main; echo rel > "$P/rel.txt"; git -C "$P" add rel.txt; git -C "$P" commit -qm "release-only commit"
git -C "$P" push -q origin relprep:refs/heads/release 2>/dev/null; git -C "$P" checkout -q main; git -C "$P" branch -q -D relprep
git -C "$P" fetch -q origin 2>/dev/null
REL0="$(git --git-dir="$ORIGIN" rev-parse refs/heads/release)"
printf '{"base_branch":"release"}\n' > "$P/.supervisor/config.json"
check "W9 fixture: origin/HEAD → main while the config names release" "$(git -C "$P" symbolic-ref -q --short refs/remotes/origin/HEAD)" origin/main
E=automate-2026-10-27-100000; RFE="$P/.supervisor/automate/$E.md"
mk_parent "$E" "- wave: 1 | items: $IA, $IB"
mk_lane "$E" 1 "$IA" 51 r1.txt "rel lane one"
mk_lane "$E" 2 "$IB" 52 r2.txt "rel lane two"
check "W9a lane-create cut the lane off origin/release (the configured base)" \
  "$(git -C "$T/work/primary-lanes/$E/L1" rev-parse "feature/$E-1^")" "$REL0"
out="$(wb "$RFE")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
k9="$(ncreate)"
check "W9b AC2: wave-build exits 0 and opens the wave PR with --base release" \
  "$rc:$(awk 'p == "--base" { print p "=" $0 } { p = $0 }' "$T/gh/create.$k9")" "0:--base=release"
check "W9c … the wave branch's first merge sits on origin/release" \
  "$(git --git-dir="$ORIGIN" log --first-parent --reverse --format='%P' "release..wave/$E-w1" | head -1 | cut -d' ' -f1)" "$REL0"
rm -f "$P/.supervisor/config.json"
git --git-dir="$ORIGIN" symbolic-ref HEAD refs/heads/nope
git -C "$P" symbolic-ref -d refs/remotes/origin/HEAD 2>/dev/null
NOGH="$T/nogh"; mkdir -p "$NOGH"; printf '#!/usr/bin/env bash\nexit 1\n' > "$NOGH/gh"; chmod +x "$NOGH/gh"
R0="$(refs_state)"; n0="$(ncreate)"
out="$(PATH="$NOGH:$PATH" wb "$RFE" --wave-branch wave/unresolved)"; rc=$?
check "W9d an unresolved base ⇒ refused naming base_branch_unresolved, exit 1 (never a main guess)" \
  "$rc:$(printf '%s\n' "$out" | grep -cxF 'wave-build: refused — base_branch_unresolved' | tr -d ' ')" "1:1"
check "W9e … nothing created (refs, worktrees, origin), no pr create" "$(refs_state):$(ncreate)" "$R0:$n0"

# ---- W15: the wave PR's title — item slugs and the real wave number (run automate-2026-12-09-005520) ----------
# Live inputs (fixtures/wave-title/): PR #1192 (wave 5, L13–L15) was titled "Wave 5 (…): re/2026, re/2026, re/2026" and
# PR #1206 (wave 6, L16–L17, recorded `- wave: 1` before current-wave renumbered re-plans) "Wave 1 (…): re/2026, re/2026".
FX="$HERE/fixtures/wave-title"; R15=automate-2026-12-09-005520
w15() { (. "$S" >/dev/null 2>&1; "$@"); }
w15_items() { awk -F'\t' -v l=" $1 " 'index(l, " " $1 " ") { print $3 }' "$FX/$R15.lanes"; }
w15_title() { # <k as recorded> <lanes> <run file>
  w15 _wb_title "$(w15 _wb_real_wave "$3" "$1" "$2")" "$R15" "$(w15_items "$2" | w15 _wb_ids)"
}
grep -v 'wave/automate-2026-12-09-005520-w5 ' "$FX/$R15.md" > "$T/w15-w5.md"
check "W15a wave 5 (PR #1192's lanes): each item by its slug, wave 5" "$(w15_title 5 "L13 L14 L15" "$T/w15-w5.md")" \
  "Wave 5 ($R15): setup-status-report-and-base-branch-signal, killed-supervisor-phase-resumes-instead-of-replanning, lane-with-hand-merged-pr-closes-out"
check "W15b wave 6 (PR #1206's lanes, recorded '- wave: 1'): each item by its slug, numbered past the five built waves" \
  "$(w15_title 1 "L16 L17" "$FX/$R15.md")" \
  "Wave 6 ($R15): capabilities-declare-host-callable-reports-and-actions, automate-finds-existing-work-before-writing-a-story"
check "W15c a wave whose own lanes are already recorded built (a rebuild after its PR was closed) keeps its number" \
  "$(w15 _wb_real_wave "$FX/$R15.md" 5 "L15 L13 L14"):$(w15 _wb_real_wave "$FX/$R15.md" 7 "L18 L19"):$(w15 _wb_real_wave "$T/nonexistent.md" 3 "L1")" "5:7:3"
printf '# Automate Run: r\n## Progress\n- 2026-01-01T00:00:00Z wave built: wave/r-w1 — PR u (lanes: L1 PR #1; ci pass)\n- 2026-01-02T00:00:00Z wave built: wave/r-w3 — PR u (lanes: L5 PR #5, L6 PR #6; ci pass)\n- 2026-01-03T00:00:00Z wave built: wave/r-w4 — PR u (lanes: L7 PR #7; ci pass)\n' > "$T/w15-edge.md"
check "W15c2 a stale k another wave holds, for lanes already built as wave 3: wave 3 (that line's number, never the stale k)" \
  "$(w15 _wb_real_wave "$T/w15-edge.md" 1 "L6 L5"):$(w15 _wb_real_wave "$T/w15-edge.md" 3 "L5 L6"):$(w15 _wb_real_wave "$T/w15-edge.md" 1 "L8")" "3:3:5"
printf '# Automate Run: r\n## Progress\n- 2026-01-01T00:00:00Z wave built: wave/r-w0 — PR u (lanes: L9 PR #9; ci pass)\n' > "$T/w15-w0.md"
check "W15c3 a wave recorded built as wave 0 keeps 0 (the own-line match is a flag, not the number's truthiness)" \
  "$(w15 _wb_real_wave "$T/w15-w0.md" 2 "L9")" "0"
check "W15d the numeric-prefix ids are unchanged (pa/21, ch/01, tl/07; a plain name ⇒ <initials>/<basename>)" \
  "$(printf '%s\n' parallel-automate/21-x.md changes/01-y.md twin-loop/07-z.md docs/readme.md | w15 _wb_ids)" "pa/21, ch/01, tl/07, do/readme"
check "W15e three dated items from one day are three distinct ids; one slug twice is told apart by its stamp" \
  "$(printf '%s\n' r/2026-12-04-143405-a-b.md r/2026-12-04-143406-c-d.md r/2026-12-04-150000-e.md | w15 _wb_ids)|$(printf '%s\n' r/2026-12-04-143405-same.md r/2026-12-05-same.md | w15 _wb_ids)" \
  "a-b, c-d, e|same@2026-12-04-143405, same@2026-12-05"
check "W15e2 a shared id with no date stamp (or one stamp in two dirs) is told apart by its position, never a bare @" \
  "$(printf '%s\n' pa/07-x.md pa/07-y.md b/2026-01-01-000001-s.md c/2026-01-01-000001-s.md r/2026-02-02-t.md | w15 _wb_ids)" \
  "pa/07~1, pa/07~2, s@2026-01-01-000001~3, s@2026-01-01-000001~4, t"
t15="$(w15 _wb_title 6 "$R15" "$(printf 'x%.0s' $(seq 1 300))")"
check "W15f a title past GitHub's 256-character limit is cut to 256 bytes ending in …; a short one is untouched" \
  "$(printf '%s' "$t15" | env LC_ALL=C wc -c | tr -d ' '):$(case "$t15" in *…) echo ell ;; esac):$(w15 _wb_title 2 r a)" "256:ell:Wave 2 (r): a"
check "W15g wave-build titles and numbers its PR through the helpers (no inline 'Wave \$k (\$parent)')" \
  "$(grep -c 'title="\$(_wb_title "\$k" "\$parent" "\$ids")"' "$S"):$(grep -c '_wb_real_wave "\$WV_RF"' "$S"):$(grep -c 'title="Wave \$k' "$S")" "1:1:0"

# ---- W16: ci_gate — ONE source of truth per wave head (rolling-pool item 5, "check once") ---------------
# Live case (run automate-2026-12-09-005520): every wave's merged tree ran the full local ci-local.sh (35–93 min a
# try) and then GitHub CI ran the same suite on the wave PR. A ci-gate reader stub (LOOMWRIGHT_WAVE_CI_GATE) answers
# each mode; the real reader is tested in test-automation-profile.sh. Each build: fresh lanes, its own wave branch.
# W9 left the base unresolved on purpose; this group names main
printf '{"base_branch":"main"}\n' > "$P/.supervisor/config.json"
CGR="$T/ci-gate-stub.sh"
printf '%s\n' '#!/usr/bin/env bash' 'echo "$*" >> "$WB_T/ci-gate.calls"' 'printf '"'"'%s\n'"'"' "${STUB_CI_GATE_LINE-}"' > "$CGR"
W16S="$S"
w16() { # <run_id> <wave branch> — two fresh lanes, then one wave-build under the reader stub; sets out rc BODY
  local id="$1" n0
  mk_parent "$id"; mk_lane "$id" 1 "$IA" "${W16N}1" "w16-$id-a.txt" a; mk_lane "$id" 2 "$IB" "${W16N}2" "w16-$id-b.txt" b
  : > "$T/ci.args"; : > "$T/ci-gate.calls"; n0="$(ncreate)"
  out="$(LOOMWRIGHT_WAVE_CI_GATE="$CGR" bash "$W16S" wave-build "$P/.supervisor/automate/$id.md" --wave-branch "$2" 2>&1)"; rc=$?
  BODY=""; [ "$(ncreate)" = "$n0" ] || BODY="$(cat "$T/gh/create.$(ncreate)")"
}
GHL="ci_gate github — ci_gate: auto (source: default); main requires 1 check(s) (ci), so the PR's GitHub CI is the gate; only the cheap local checks run (scripts/ci-local.sh --early)"
W16N=161; STUB_CI_GATE_LINE="$GHL" w16 automate-2026-12-17-160001 wave/w16-github
check "W16a github: exit 0, and ci-local ran ONCE with --early — the cheap checks, not the full suite" "$rc:$(paste -sd ' ' - < "$T/ci.args")" "0:--early"
check "W16a2 … the reader was asked for this primary and base" "$(cat "$T/ci-gate.calls")" "ci-gate $P --base main"
has "W16b the gate it chose is one line, naming the required check" "$out" "wave-build: ci gate — github — ci_gate: auto (source: default); main requires 1 check(s) (ci)"
has "W16c the ci line says the full suite was NOT run locally and what gates it" "$out" "wave-build: ci — cheap checks pass (ci-local --early: PASS after 3s (stub)); the full suite was NOT run locally: the wave PR's required checks are the gate"
has "W16d the PR body says so too — never a bare 'pass'" "$BODY" "Local CI: the cheap checks only (\`scripts/ci-local.sh --early\`"
has "W16d2 … and tells the owner to merge only once the required checks are green" "$BODY" "Merge only once they are green"
check "W16e the Progress record names the gate" "$(grep -c "wave built: wave/w16-github — .*; ci cheap pass, required checks gate; release" "$P/.supervisor/automate/automate-2026-12-17-160001.md" | tr -d ' ')" 1
W16N=162; STUB_CI_GATE_LINE="ci_gate affected — ci_gate: affected (source: profile); the tests the change touches run locally (scripts/ci-local.sh --affected)" \
  w16 automate-2026-12-17-160002 wave/w16-affected
check "W16f affected: ci-local ran once with --affected" "$rc:$(paste -sd ' ' - < "$T/ci.args")" "0:--affected"
has "W16f2 … the record says affected pass" "$(grep 'wave built: wave/w16-affected' "$P/.supervisor/automate/automate-2026-12-17-160002.md")" "; ci affected pass; release"
W16N=163; STUB_CI_GATE_LINE="ci_gate local — ci_gate: local (source: profile); the full local CI is the gate" \
  w16 automate-2026-12-17-160003 wave/w16-local
check "W16g local: the full run, no flag; the record says ci pass" "$rc:$(paste -sd ' ' - < "$T/ci.args"):$(grep -c 'wave built: wave/w16-local — .*; ci pass; release' "$P/.supervisor/automate/automate-2026-12-17-160003.md" | tr -d ' ')" "0:full:1"
# fail CLOSED toward the full gate: the reader is fail-safe (exit 0), so an empty or unknown answer must read local
W16N=164; STUB_CI_GATE_LINE="" w16 automate-2026-12-17-160004 wave/w16-empty
check "W16h an EMPTY reader answer runs the full suite (never the cheap set alone)" "$rc:$(paste -sd ' ' - < "$T/ci.args")" "0:full"
has "W16h2 … and says why" "$out" "wave-build: ci gate — local — the ci_gate reading was empty or unreadable"
W16N=165; STUB_CI_GATE_LINE="ci_gate github-ish — garbage" w16 automate-2026-12-17-160005 wave/w16-garbage
check "W16i an unknown answer also runs the full suite" "$rc:$(paste -sd ' ' - < "$T/ci.args")" "0:full"
# a project ci-local.sh that refuses the flag (usage, exit 2) gets the full run — said, never a skipped gate
W16N=166; STUB_CI_REFUSE_FLAG=1 STUB_CI_GATE_LINE="$GHL" w16 automate-2026-12-17-160006 wave/w16-refused
check "W16j a refused --early falls back to the full run (two calls: --early, then full), exit 0" "$rc:$(paste -sd ' ' - < "$T/ci.args")" "0:--early full"
has "W16j2 … the fallback is one line" "$out" "wave-build: ci gate — this project's scripts/ci-local.sh refused --early (exit 2: ci-local: unknown argument: --early (try --help)); running the full local CI instead"
check "W16j3 … and the record says the full pass, not the cheap one" "$(grep -c 'wave built: wave/w16-refused — .*; ci pass; release' "$P/.supervisor/automate/automate-2026-12-17-160006.md" | tr -d ' ')" 1
# a red cheap check still STOPs before anything is pushed (the cheap set is a gate, not advice)
W16N=167; STUB_CI_RC=1 STUB_CI_GATE_LINE="$GHL" w16 automate-2026-12-17-160007 wave/w16-red
check "W16k a red --early run STOPs (exit 2), nothing pushed, no PR" "$rc:$(origin_has wave/w16-red):$BODY" "2:no:"
has "W16k2 … the STOP names the flag" "$out" "wave-build: STOPPED — local CI (--early) failed (exit 1"
# the REAL reader on this fixture (a local-path origin, so no GitHub slug): local, naming why
mk_parent automate-2026-12-17-160008; mk_lane automate-2026-12-17-160008 1 "$IA" 1681 w16-real-a.txt a
: > "$T/ci.args"; out="$(wb "$P/.supervisor/automate/automate-2026-12-17-160008.md" --wave-branch wave/w16-real)"; rc=$?
check "W16l the real reader on a non-GitHub origin: the full run" "$rc:$(paste -sd ' ' - < "$T/ci.args")" "0:full"
has "W16l2 … saying why" "$out" "wave-build: ci gate — local — ci_gate: auto (source: default"
has "W16l3 … origin is not a github.com repo" "$out" "origin is not a github.com repo, so no required check was read; the full local CI is the gate"
# MUTATION CONTROL: a copy (in a scratch copy of this scripts dir) whose fallback reads github on an unknown
# answer runs only --early on an empty answer — the leg W16h pins
MUTD="$T/mut-scripts"; cp -R "$HERE" "$MUTD"
sed 's/\*) WB_CIG_MODE=local; out=/*) WB_CIG_MODE=github; out=/' "$S" > "$MUTD/automate-wave.sh"
if cmp -s "$S" "$MUTD/automate-wave.sh" || ! bash -n "$MUTD/automate-wave.sh"; then bad "W16m MUTATION CONTROL: the mutant is identical or does not parse — inconclusive"
else
  W16S="$MUTD/automate-wave.sh"; W16N=169; STUB_CI_GATE_LINE="" w16 automate-2026-12-17-160009 wave/w16-mut; W16S="$S"
  check "W16m MUTATION CONTROL: a doubt-reads-github copy runs only --early on an empty answer (W16h catches it)" "$(paste -sd ' ' - < "$T/ci.args")" "--early"
fi
rm -rf "$MUTD"

echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
