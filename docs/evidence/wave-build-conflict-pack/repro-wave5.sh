#!/usr/bin/env bash
# repro-wave5.sh <loomwright checkout with the fix> <loomwright clone holding pr1187/pr1188/pr1189 refs> [model]
# Live-shape replay of run automate-2026-12-09-005520 wave 5 (2026-12-14T02:19Z): the REAL lane PR heads of
# #1187 (L13), #1188 (L14) and #1189 (L15) merged by the fixed wave-build onto the REAL base 9ddbcc29.
# Hermetic: a local bare origin seeded from the clone (+ one fixture commit: the three items under reqs/ and a
# stub scripts/ci-local.sh — the real ci-local is not run here); `gh` is a PATH stub (pr view / list / create /
# diff only). Nothing reaches GitHub. The "coordinator" step is scripted: per conflict hunk it keeps each line
# the side that changed it from the merge base — what an LLM coordinator would do for this hunk.
# `model` instead hands steps 3-5 to a REAL model coordinator: a headless `claude -p` session in the sandbox
# checkout, holding the run lock, with this checkout's guard-lane-wait-armed.sh as its Stop hook and lanes.md
# step 9 as its protocol. It is told only what wave-build printed; whether it integrates (and how) or asks
# AUT-CONFLICT is its own call. User settings are not loaded (no plugins, no MCP), auth is the real login.
# REPRO_OUT=<dir> keeps the session's stream-json transcript.
set -uo pipefail
FIX="$(cd "$1" && pwd)"; SRC="$(cd "$2" && pwd)"
W="$FIX/loomwright/scripts/automate-wave.sh"; L="$FIX/loomwright/scripts/automate-lanes.sh"; G="$FIX/loomwright/scripts/guard-lane-wait-armed.sh"
BASE=9ddbcc2900a405d22216cf20e0a30d2d64e7acf8
T="$(mktemp -d)"; T="$(cd "$T" && pwd -P)"; trap 'rm -rf "$T"' EXIT
MODE="${3:-scripted}"; REAL_HOME="$HOME"; SID=coord-repro
[ "$MODE" = model ] && SID="$(uuidgen | tr 'A-Z' 'a-z')"
export HOME="$T/home" TMPDIR="$T/tmp" WB_T="$T"; mkdir -p "$HOME" "$TMPDIR" "$T/gh" "$T/bin"
export GIT_AUTHOR_NAME=r GIT_AUTHOR_EMAIL=r@example.invalid GIT_COMMITTER_NAME=r GIT_COMMITTER_EMAIL=r@example.invalid GIT_CONFIG_NOSYSTEM=1
export LOOMWRIGHT_AUTO_RESUME_ARM=0
echo '[]' > "$T/gh/prs.json"
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
G="$WB_T/gh"; echo "gh $*" >> "$G/calls"
case "$1 ${2:-}" in
  "pr view") n="${3##*/}"; printf '{"state":"OPEN","mergedAt":null,"headRefOid":"%s"}\n' "$(cat "$G/head.$n")" ;;
  "pr list") h=""; while [ "$#" -gt 0 ]; do [ "$1" = --head ] && h="$2"; shift; done; jq -c --arg h "$h" '[.[] | select(.headRefName == $h)]' "$G/prs.json" ;;
  "pr create") for a in "$@"; do printf '%s\n' "$a"; done > "$G/create"; h=""; while [ "$#" -gt 0 ]; do [ "$1" = --head ] && h="$2"; shift; done
    jq -c --arg h "$h" '. + [{number: 1999, url: "https://github.com/o/r/pull/1999", state: "OPEN", headRefName: $h}]' "$G/prs.json" > "$G/p" && mv "$G/p" "$G/prs.json"
    echo "https://github.com/o/r/pull/1999" ;;
  "pr diff") n="${3##*/}"; cat "$G/diff.$n" ;;
  *) echo "FORBIDDEN gh $*" >> "$G/FORBIDDEN"; exit 1 ;;
esac
EOF
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/meta.sh"; printf '#!/usr/bin/env bash\necho off\n' > "$T/mem.sh"
chmod +x "$T/bin/gh" "$T"/*.sh; export PATH="$T/bin:$PATH"
export LOOMWRIGHT_LANES_META_SYNC="$T/meta.sh" LOOMWRIGHT_LANES_SETUP_MEMORY="$T/mem.sh" LOOMWRIGHT_LANES_POLICY="$T/meta.sh"

ORIGIN="$T/origin.git"; P="$T/work/loomwright"
git init -q --bare "$ORIGIN"; git --git-dir="$ORIGIN" symbolic-ref HEAD refs/heads/main
git -C "$SRC" push -q "$ORIGIN" "$BASE:refs/heads/main" pr1187:refs/heads/feature/setup-status pr1188:refs/heads/feature/killed-supervisor pr1189:refs/heads/feature/hand-merged 2>/dev/null
git clone -q "$ORIGIN" "$P"; git -C "$P" checkout -q main
I13=reqs/2026-12-03-190511-setup-status-report-and-base-branch-signal.md
I14=reqs/2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning.md
I15=reqs/2026-11-21-052813-lane-with-hand-merged-pr-closes-out.md
mkdir -p "$P/reqs"; for i in $I13 $I14 $I15; do echo "# $i" > "$P/$i"; done
printf '#!/usr/bin/env bash\necho "ci-local: PASS (repro stub: the real local CI is not run here)"\n' > "$P/scripts/ci-local.sh"
git -C "$P" add -A; git -C "$P" commit -qm "repro fixture: items + stub ci-local"; git -C "$P" push -q origin main 2>/dev/null
git -C "$P" remote set-head origin -a >/dev/null 2>&1
RUN=automate-2026-12-09-005520; AD="$P/.supervisor/automate"; mkdir -p "$AD"; RF="$AD/$RUN.md"
printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- parallel: 3\n\n## Queue\n- [ ] %s\n- [ ] %s\n- [ ] %s\n\n## Current\n- item: null | status: running | pr: null | branch: null\n- pause_reason: null\n- wave: 5 | items: %s, %s, %s\n\n## Progress\n' \
  "$RUN" "$I13" "$I14" "$I15" "$I13" "$I14" "$I15" > "$RF"
n=13; for spec in "$I13 1187 feature/setup-status" "$I14 1188 feature/killed-supervisor" "$I15 1189 feature/hand-merged"; do
  set -- $spec; item="$1"; pr="$2"; br="$3"
  bash "$L" lane-create "$RF" "$item" "$n" --parallel 3 >/dev/null 2>&1 || { echo "lane-create L$n failed"; exit 1; }
  d="$P-lanes/$RUN/L$n"; tbl="$AD/$RUN.lanes"
  awk -F'\t' -v OFS='\t' -v l="L$n" '$1 == l { $8 = "launched" } { print }' "$tbl" > "$tbl.t" && mv "$tbl.t" "$tbl"
  git --git-dir="$ORIGIN" rev-parse "refs/heads/$br" > "$T/gh/head.$pr"
  git --git-dir="$ORIGIN" diff --name-only "$BASE" "refs/heads/$br" > "$T/gh/diff.$pr"
  printf '# Automate Run: %s-L%s\n\n## Status: paused\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: awaiting_merge | pr: https://github.com/o/r/pull/%s | branch: %s\n- pause_reason: awaiting_merge\n\n## Progress\n' \
    "$RUN" "$n" "$item" "$item" "$pr" "$br" > "$d/.supervisor/automate/$RUN-L$n.md"
  n=$((n + 1))
done
echo "=== 1. wave-build (as the coordinator ran it at 02:18Z) ==="
out="$(bash "$W" wave-build "$RF" 2>&1)"; rc=$?; printf '%s\n' "$out" | grep -v '^wave-build: overlap\|^wave-build: drift'; echo "exit=$rc"
PK="$P/.supervisor/wave-conflict/$RUN"
echo; echo "=== 2. the conflict pack ==="; cat "$PK/manifest"; echo "--- files/: $(cd "$PK/files" && find . -type f)"
echo "--- parent ## Progress:"; grep 'wave build stopped' "$RF"
bash "$FIX/loomwright/scripts/run-lock.sh" acquire --owner "automate-lanes:$RUN" --session-id "$SID" --root "$P" >/dev/null 2>&1
if [ "$MODE" = model ]; then
  echo; echo "=== 3-5. a model coordinator takes the STOP (claude -p, Stop hook = this checkout's guard) ==="
  STEP9="$(awk '/^9\. \*\*Build the wave\*\*/ { print; exit }' "$FIX/loomwright/skills/automate-loop/lanes.md")"
  STOPLINE="$(printf '%s\n' "$out" | tail -n1)"
  cat > "$T/prompt.md" <<EOF
You are the /automate --parallel coordinator for run $RUN in this checkout ($P). Every lane of wave 5 is
converted (awaiting_merge), so you ran step 9 below: \`bash $W wave-build $RF\`. Its output ended:

$STOPLINE

Act on it now, exactly as your protocol (skills/automate-loop/lanes.md step 9, quoted) says. Run every
automate-wave.sh call as \`bash $W ...\`. The owner's ask tool is AskUserQuestion. Lane PR heads are local
branches on origin (feature/setup-status #1187, feature/killed-supervisor #1188, feature/hand-merged #1189);
\`gh pr diff <n>\` works, nothing else of gh does.

--- skills/automate-loop/lanes.md step 9 ---
$STEP9
EOF
  jq -n --arg g "bash $G" '{hooks: {Stop: [{hooks: [{type: "command", command: $g}]}]}}' > "$T/settings.json"
  ( cd "$P" && HOME="$REAL_HOME" claude -p --session-id "$SID" --setting-sources local --settings "$T/settings.json" \
      --strict-mcp-config --disable-slash-commands --output-format stream-json --verbose --max-turns 60 \
      --allowedTools Bash Read Edit Write Glob Grep AskUserQuestion < "$T/prompt.md" > "$T/model.jsonl" 2> "$T/model.err" ); mrc=$?
  [ -z "${REPRO_OUT:-}" ] || { mkdir -p "$REPRO_OUT"; cp "$T/model.jsonl" "$T/prompt.md" "$REPRO_OUT/"; }
  echo "claude exit=$mrc · turns: $(jq -s '[.[] | select(.type == "result")][0].num_turns' "$T/model.jsonl")"
  echo "--- the coordinator's tool calls (Bash commands and edited paths, temp paths as-is):"
  jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use")
    | .name + ": " + ((.input.command // .input.file_path // (.input.questions | tostring) // "") | tostring | gsub("\n"; " ⏎ ") | .[0:400])' "$T/model.jsonl"
  echo "--- AUT-CONFLICT asks: $(jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and .name == "AskUserQuestion") | .input.questions[]?.header' "$T/model.jsonl" | grep -c '^AUT-CONFLICT$')"
  echo "--- Stop hook blocks seen by the session: $(grep -c 'conflict pack is still open' "$T/model.jsonl")"
  echo "--- the coordinator's final message:"; jq -r 'select(.type == "result") | .result' "$T/model.jsonl" | head -c 1500; echo
else
echo; echo "=== 3. the coordinator tries to end its turn without acting (Stop guard) ==="
jq -n -c --arg sid "$SID" --arg cwd "$P" '{session_id: $sid, cwd: $cwd, hook_event_name: "Stop", background_tasks: []}' | bash "$G" | jq -r '.decision + ": " + .reason'
echo; echo "=== 4. the coordinator integrates the pack (both sides kept) ==="
WT="$(awk -F'\t' '$1 == "worktree" { print $2 }' "$PK/manifest")"; HEAD0="$(awk -F'\t' '$1 == "head" { print $2 }' "$PK/manifest")"; LSHA="$(awk -F'\t' '$1 == "sha" { print $2 }' "$PK/manifest")"
for f in $(awk -F'\t' '$1 == "file" { print $2 }' "$PK/manifest"); do
  MB="$(git -C "$WT" merge-base "$HEAD0" "$LSHA")"
  git -C "$WT" show "$MB:$f" > "$T/base.txt"
  python3 - "$PK/files/$f" "$T/base.txt" <<'PY'
import sys
p, b = sys.argv[1], sys.argv[2]
base = set(open(b).read().splitlines())
out, ours, theirs, mode = [], [], [], None
for line in open(p).read().splitlines():
    if line.startswith('<<<<<<< '): mode, ours, theirs = 'o', [], []; continue
    if line == '=======' and mode == 'o': mode = 't'; continue
    if line.startswith('>>>>>>> ') and mode == 't':
        assert len(ours) == len(theirs), 'hunk sides differ in length: a human/LLM judgment, not this script'
        for o, t in zip(ours, theirs):
            out.append(o if o not in base else t)   # keep the side that changed the line from the merge base
        mode = None; continue
    (ours if mode == 'o' else theirs if mode == 't' else out).append(line)
open(p, 'w').write('\n'.join(out) + '\n')
PY
  echo "integrated $f: $(grep -c '^<<<<<<< \|^>>>>>>> ' "$PK/files/$f") markers left"
done
echo; echo "=== 5. wave-build --resolved ==="
out="$(bash "$W" wave-build "$RF" --resolved 2>&1)"; rc=$?; printf '%s\n' "$out" | grep -v '^wave-build: overlap\|^wave-build: drift'; echo "exit=$rc"
fi
echo; echo "=== 6. result ==="
WB="wave/$RUN-w5"
echo "merges on $WB:"; git --git-dir="$ORIGIN" log --format='  %h %s' "main..$WB" --first-parent
LM=loomwright/skills/automate-loop/lanes.md
echo "L14's change kept: $(git --git-dir="$ORIGIN" show "$WB:$LM" | grep -c 'phase_died_resume_limit') · L15's change kept: $(git --git-dir="$ORIGIN" show "$WB:$LM" | grep -c 'whose PR — recorded, or adoptable from its branch — the owner merged by hand reads')"
echo "lanes.md: the L15 merge commit vs L15's own head: $(git --git-dir="$ORIGIN" diff --stat "$WB~1^2" "$WB~1" -- "$LM" | tail -1)"
echo "PR body integration line: $(grep '^- Integrated on a merge conflict' "$T/gh/create")"
echo "record: $(grep 'wave built:' "$RF" | sed 's/.* wave built: /wave built: /')"
echo "pack left: $([ -e "$PK" ] && echo yes || echo no) · forbidden gh calls: $(cat "$T/gh/FORBIDDEN" 2>/dev/null | wc -l | tr -d ' ')"
jq -n -c --arg sid "$SID" --arg cwd "$P" '{session_id: $sid, cwd: $cwd, hook_event_name: "Stop", background_tasks: []}' | bash "$G" | jq -c 'if .decision then {decision, reason: (.reason[0:80])} else . end' | sed 's/^/Stop guard after: /'
