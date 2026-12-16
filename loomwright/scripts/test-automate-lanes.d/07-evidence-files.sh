declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# ---- EV: the Validation reader's evidence files (automate-lanes.d/evidence.sh) --------------------------------
# A step the PR body leaves NOT-RUN is looked up in the docs/evidence/*.md files the PR adds or changes; only a
# declared `Verdict: <PASS|FAIL|NOT-RUN> for [<item>] Validation <n>` line (column 0, outside a fence) counts —
# labelled for the gated item, or unlabelled in a file the PR ADDED. Every leg
# runs validation-gate (or lane-readiness) against its own `gh` stub, $T/ev-gh, through LOOMWRIGHT_GH_BIN:
#   pr view <pr> --json body | body,headRefOid   the body in $EV_BODY
#   pr view <pr> --json headRefOid,files         the changed paths in $EV_CHANGED, head $EV_SHA; each file's
#                                                changeType is ADDED, or the `=<TYPE>` after its path (`=-`: none)
#   api repos/o/r/contents/[<pkg>/]docs/evidence?ref=$EV_SHA   the listing of that dir under $EV_TREE
#                                                (EV_FAIL=list:<dir> fails only that dir's listing)
#   api -H 'Accept: application/vnd.github.raw' repos/o/r/contents/<path>?ref=$EV_SHA   the file's text
# Any other call (another ref included) exits 1. EV_FAIL=view|list|read|body makes that call fail (body: both PR-body reads). Every call is
# logged to $EV_CALLS. Groups: EV1 AC1 · EV2 AC2 · EV3 AC3 · EV4 AC4 · EV5 AC5 · EV6 AC6 · EV7 AC7 · EV8 AC8 ·
# EV9 AC9 · EV10 AC10 (EV10i–k: an unreadable body is never looked up) · EV11 AC11 · EV12 no file lookup where none belongs ·
# EV14 the item scope (labelled lines, unlabelled only in an ADDED file, another item's line ignored) · EV15 a sub-package's
# <pkg>/docs/evidence/*.md (run automate-2026-12-09-005520 L20, PR #1215) · EV13 the brief's Pin mutations
# (each one-line mutant built from $SB, gated: anchor once, non-empty, differs, bash -n).
EV="$T/ev7"; EVT="$T/ev7-tree"; mkdir -p "$EV/.supervisor/automate" "$EV/reqs" "$EVT/docs/evidence"
EVRF="$EV/.supervisor/automate/ev.md"; EVPR=https://github.com/o/r/pull/7
export EV_SHA=0123456789abcdef0123456789abcdef01234567 EV_CALLS="$T/ev.calls" EV_CHANGED="$T/ev.changed" EV_BODY="$T/ev.body" EV_TREE="$EVT"
printf '# Automate Run: ev\n## Status: running\n\n## Current\n- item: reqs/one.md | status: running | pr: %s | branch: f\n- pause_reason: null\n\n## Progress\n- 2026-11-03T09:00:00Z picked reqs/one.md\n' "$EVPR" > "$EVRF"
printf '# one\n## Validation (must pass before merge)\n1. **Baseline:** the suite on base and branch.\n2. **Running system:** run it for real.\n## Notes\n' > "$EV/reqs/one.md"
printf '# two\n## Validation (must pass before merge)\n1. **Baseline:** the suite.\n2. **Running system — load:** three clones.\n3. **Running system — merge:** one real merge.\n' > "$EV/reqs/two.md"
printf '# dup\n## Validation\n1. **Running system:** a.\n1. **Running system — again:** b.\n' > "$EV/reqs/dup.md"
printf '# static\n## Validation\n1. **Baseline:** the suite.\n' > "$EV/reqs/static.md"
cat > "$T/ev-gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$EV_CALLS"
if [ "$1 $2" = "pr view" ]; then
  case "$*" in
    *"--json headRefOid,files") [ "${EV_FAIL:-}" = view ] && exit 1
      jq -n --rawfile c "$EV_CHANGED" --arg s "$EV_SHA" '{headRefOid: $s, files: [$c | split("\n")[] | select(. != "") | split("=") as $p
        | {path: $p[0], additions: 1, deletions: 0} + (($p[1] // "ADDED") as $t | if $t == "-" then {} else {changeType: $t} end)]}' ;;
    *"--json body,headRefOid") [ "${EV_FAIL:-}" = body ] && exit 1; jq -n --rawfile b "$EV_BODY" --arg s "$EV_SHA" '{body: $b, headRefOid: $s}' ;;
    *"--json body") [ "${EV_FAIL:-}" = body ] && exit 1; jq -n --rawfile b "$EV_BODY" '{body: $b}' ;;
    *) exit 1 ;;
  esac
  exit 0
fi
[ "$1" = api ] || exit 1
if [ "$2" = -H ]; then
  [ "${EV_FAIL:-}" = read ] && exit 1
  [ "$3" = "Accept: application/vnd.github.raw" ] || exit 1
  case "$4" in "repos/o/r/contents/"*"?ref=$EV_SHA") ;; *) exit 1 ;; esac
  p="${4#repos/o/r/contents/}"; p="${p%%\?*}"; [ -f "$EV_TREE/$p" ] || exit 1; cat "$EV_TREE/$p"; exit 0
fi
[ "${EV_FAIL:-}" = list ] && exit 1
case "$2" in "repos/o/r/contents/"*"?ref=$EV_SHA") ;; *) exit 1 ;; esac
dir="${2#repos/o/r/contents/}"; dir="${dir%%\?*}"
case "$dir" in docs/evidence|*/docs/evidence) ;; *) exit 1 ;; esac
[ "${EV_FAIL:-}" = "list:$dir" ] && exit 1
# a dir absent at the head: what `gh api` does on the Contents API's 404 (probed 2026-12-16) — exit 1, the
# error object on stdout, never `[]`
[ -d "$EV_TREE/$dir" ] || { printf '%s\n' '{"message":"Not Found","documentation_url":"https://docs.github.com/rest/repos/contents#get-repository-content","status":"404"}'; echo 'gh: Not Found (HTTP 404)' >&2; exit 1; }
for f in "$EV_TREE/$dir"/*; do
  [ -e "$f" ] || continue; t=file; [ -d "$f" ] && t=dir
  jq -n --arg n "${f##*/}" --arg d "$dir" --arg t "$t" '{name: $n, path: ($d + "/" + $n), type: $t}'
done | jq -s .
EOF
chmod +x "$T/ev-gh"
# ev_set <body> <changed paths (space-separated)> [<file>=<text> …] — one leg's PR: its body, its changed-file
# list and the evidence tree at its head (printf-escaped texts); a bare <file> lands in docs/evidence/, a <file>
# holding a `/` at that repo-relative path (a sub-package's `<pkg>/docs/evidence/<f>.md`); the call log emptied.
ev_set() {
  local kv f; printf "$1" > "$EV_BODY"; printf '%s\n' $2 > "$EV_CHANGED"; shift 2
  rm -rf "$EVT"; mkdir -p "$EVT/docs/evidence"
  for kv in "$@"; do
    f="${kv%%=*}"; case "$f" in */*) ;; *) f="docs/evidence/$f" ;; esac
    mkdir -p "$EVT/$(dirname "$f")"; printf "${kv#*=}" > "$EVT/$f"
  done
  : > "$EV_CALLS"
}
ev() { LOOMWRIGHT_GH_BIN="$T/ev-gh" LOOMWRIGHT_LANES_HELPERS="$HERE/automate-helpers.sh" bash "${EV_S:-$S}" validation-gate "$EVRF" "${1:-reqs/one.md}" "${2-$EVPR}" 2>&1; }
ev_rows() { ( export LOOMWRIGHT_GH_BIN="$T/ev-gh"; . "${EV_S:-$S}"; d="$(mktemp -d)"; _lanes_validation_rows "$EV/$1" "$EV_BODY" 1 "$EVPR" "$d/ev"; rm -rf "$d" ) 2>/dev/null | cut -f1,4,5; }
EVFIX=' — add `Verdict: PASS for one Validation 2` and the fenced output to the step'"'"'s docs/evidence/ or <pkg>/docs/evidence/ file in this PR'
EVOK='# Evidence (Validation 2)\n\nVerdict: PASS for Validation 2\n\n```\n$ run it\npassed: 3 failed: 0\n```\n'
EVSHA7="${EV_SHA:0:7}"
check "EV0 fixture: the stub answers the changed-file list" \
  "$(ev_set '' 'docs/evidence/x.md'; LOOMWRIGHT_GH_BIN="$T/ev-gh" "$T/ev-gh" pr view "$EVPR" --json headRefOid,files | jq -c '[.headRefOid, [.files[].path]]')" "[\"$EV_SHA\",[\"docs/evidence/x.md\"]]"

# EV1 AC1: a declared PASS + fenced output in a file the PR changes ⇒ ok, naming the file.
EV1_WANT="validation-gate: ok — 1 running-system step(s) evidenced (V2 in docs/evidence/x.md)"
ev_set '## Summary\nNothing pasted here.\n' 'docs/evidence/x.md src/a.sh' "x.md=$EVOK"
out="$(ev)"; rc=$?
check "EV1 AC1 declared PASS + fenced output in a changed docs/evidence/ file ⇒ ok naming the file, exit 0" "$rc|$out" "0|$EV1_WANT"
check "EV1b … read at the PR head: the listing and the raw read carry ?ref=<headRefOid>, once each" \
  "$(grep -c "?ref=$EV_SHA\$" "$EV_CALLS" | tr -d ' '):$(grep -c 'vnd.github.raw repos/o/r/contents/docs/evidence/x.md' "$EV_CALLS" | tr -d ' ')" "2:1"
check "EV1c an ok with no file-evidenced step prints exactly today's line" \
  "$(ev_set 'Validation 1\n```\nok\n```\nValidation 2\n```\nran\n```\n' 'docs/evidence/x.md' "x.md=$EVOK"; ev)" "validation-gate: ok — 1 running-system step(s) evidenced"

# EV2 AC2: the declared verdict outranks the words in the output (a fixture expected to FAIL).
EVFAILOUT='# Evidence\n\nVerdict: PASS for Validation 2\n\n```\ndecision: FAIL\nFAIL - leg x (expected)\n```\n'
ev_set '' 'docs/evidence/x.md' "x.md=$EVFAILOUT"
check "EV2 AC2 FAIL inside the fenced output, declared PASS ⇒ still evidenced" "$(ev)" "$EV1_WANT"

# EV3 AC3: a step the PR body evidences is decided by the body alone — byte-identical, no extra gh call.
ev_set 'Validation 1\n```\npassed: 5\n```\nValidation 2 — run for real:\n```\npeak load 3.1\n```\n' 'docs/evidence/x.md' \
  "x.md=# E\n\nVerdict: FAIL for Validation 2\n\n\`\`\`\nx\n\`\`\`\n"
out="$(ev)"
check "EV3 AC3 body-evidenced step ⇒ today's ok line, byte for byte" "$out" "validation-gate: ok — 1 running-system step(s) evidenced"
check "EV3b … and the evidence files cost no gh call (only the body read)" "$(cat "$EV_CALLS")" "gh pr view $EVPR --json body"
ev_set 'Validation 1\n```\npassed: 5\n```\nValidation 2\n```\nFAIL - the load test\n```\n' 'docs/evidence/x.md' "x.md=$EVOK"
check "EV3c a body FAIL is final: a file declaring PASS never overrides it, and is never fetched" \
  "$(ev)|$(grep -c 'headRefOid,files' "$EV_CALLS" | tr -d ' ')" "validation-gate: unrun — V2 Running system: pasted output shows FAIL|0"

# EV4 AC4: lane-readiness reads the same rows (the one shared reader) — result and evidence source match.
EVP=automate-2026-11-03-090000; EVL="$T/ev7-lanes/$EVP/L1"; mkdir -p "$EVL/.supervisor/automate" "$EVL/reqs" "$T/ev7-primary"
jq -n --arg p "$T/ev7-primary" --arg r "$EVP" '{lane: "L1", run_id: ($r + "-L1"), parent_run_id: $r, primary: $p}' > "$EVL/.supervisor/lane.json"
printf -- '- [ ] reqs/one.md\n' > "$EVL/.supervisor/lane-backlog.md"; cp "$EV/reqs/one.md" "$EVL/reqs/one.md"
printf '# Automate Run: %s-L1\n\n## Current\n- item: reqs/one.md | status: awaiting_merge | pr: %s | branch: f\n- pause_reason: ready_for_release\n\n## Progress\n- 2026-11-03T09:00:00Z picked reqs/one.md\n' "$EVP" "$EVPR" > "$EVL/.supervisor/automate/$EVP-L1.md"
EVRD="$EVL/.supervisor/automate/$EVP-L1.merge-readiness.md"
ev_rd() { LOOMWRIGHT_GH_BIN="$T/ev-gh" bash "${EV_S:-$S}" lane-readiness "$EVL" >/dev/null 2>&1; grep '^  - V2 ' "$EVRD" 2>/dev/null; }
ev_set '' 'docs/evidence/x.md' "x.md=$EVOK"
rd="$(ev_rd)"; gv="$(ev)"
check "EV4 AC4 lane-readiness's V2 row: PASS, the evidence file named" "$rd" "  - V2 Running system: PASS — declared PASS with fenced output in docs/evidence/x.md"
check "EV4b … the same step and file validation-gate names" "${gv##*(}" "V2 in ${rd##* in })"
ev_set '' 'docs/evidence/x.md' "x.md=# E\n\nVerdict: NOT-RUN for Validation 2\n\n\`\`\`\nx\n\`\`\`\n"
rd="$(ev_rd)"; gv="$(ev)"
check "EV4c … and a non-PASS row carries validation-gate's exact evidence text" "${rd#  - V2 Running system: NOT-RUN — }" "${gv#validation-gate: unrun — V2 Running system: }"

# EV5 AC5: a declared PASS in a file the PR does NOT change is never used.
EV5_WANT="validation-gate: unrun — V2 Running system: no evidence in the PR body; no changed docs/evidence/ file declares Validation 2 (docs/evidence/other.md: no declared verdict line)$EVFIX"
ev_set '' 'docs/evidence/other.md' "x.md=$EVOK" 'other.md=# Other\n\n```\nunrelated\n```\n'
check "EV5 AC5 a declared PASS in an unchanged file is not used ⇒ unrun" "$(ev)" "$EV5_WANT"

# EV6 AC6: a file with no declared verdict line (PR #802's shape) evidences no step, and is named.
EV802='# Validation 4 — the gate on a real run (V4)\n\n## Validation 4\n\n```\nvalidation-gate: ok\n```\n'
EV6_WANT="validation-gate: unrun — V2 Running system: no evidence in the PR body; no changed docs/evidence/ file declares Validation 2 (docs/evidence/x.md: no declared verdict line)$EVFIX"
ev_set '' 'docs/evidence/x.md' "x.md=$EV802"
check "EV6 AC6 headings and (V<n>) never declare: the file is named as having no declared verdict line" "$(ev)" "$EV6_WANT"
ev_set '' 'docs/evidence/x.md' 'x.md=# E\n\n```\nVerdict: PASS for Validation 2\n```\n  Verdict: PASS for Validation 2\nVerdict: PASS for V2\nVerdict: pass for Validation 2\nVerdict: PASS for Validation 2 (see below)\n'
check "EV6b a Verdict line inside a fence, indented, or off the form declares nothing" "$(ev)" "$EV6_WANT"
ev_set '' 'src/a.sh docs/evidence/sub/y.md' "x.md=$EVOK"
check "EV6c the PR changes no docs/evidence/*.md file ⇒ unrun naming that, and no listing call" \
  "$(ev)|$(grep -c 'contents/docs/evidence' "$EV_CALLS" | tr -d ' ')" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; the PR adds or changes no docs/evidence/*.md file$EVFIX|0"
ev_set '' 'docs/evidence/gone.md' "x.md=$EVOK"
check "EV6d a changed evidence path absent at the head (the PR deleted it) is no candidate ⇒ unrun naming the head" "$(ev)" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; the PR adds or changes no docs/evidence/*.md file at ${EV_SHA:0:7}$EVFIX"

# EV7 AC7: a file declaring one step evidences only that step.
ev_set '' 'docs/evidence/x.md' 'x.md=# E\n\nVerdict: PASS for Validation 3\n\n```\nmerged\n```\n'
has "EV7 AC7 two Running system steps, the file declares V3 only ⇒ unrun naming V2" "$(ev reqs/two.md)" \
  "validation-gate: unrun — V2 Running system — load: no evidence in the PR body; no changed docs/evidence/ file declares Validation 2"
check "EV7b … the shared reader's rows: V2 NOT-RUN, V3 PASS from the file" "$(ev_rows reqs/two.md | cut -f1,2 | tr '\t\n' ':,')" "1:NOT-RUN,2:NOT-RUN,3:PASS,"
ev_set '' 'docs/evidence/x.md' 'x.md=# E\n\nVerdict: PASS for Validation 2\nVerdict: PASS for Validation 3\n\n```\nboth ran\n```\n'
check "EV7c one file declaring both steps ⇒ ok naming each" "$(ev reqs/two.md)" \
  "validation-gate: ok — 2 running-system step(s) evidenced (V2 in docs/evidence/x.md, V3 in docs/evidence/x.md)"

# EV8 AC8: a declared verdict that is not a pass.
ev_set '' 'docs/evidence/x.md' "x.md=# E\n\nVerdict: FAIL for Validation 2\n\n\`\`\`\nboom\n\`\`\`\n"
check "EV8 AC8 declared FAIL ⇒ FAIL naming the file (unrun)" "$(ev)" "validation-gate: unrun — V2 Running system: no evidence in the PR body; docs/evidence/x.md: declared FAIL"
ev_set '' 'docs/evidence/x.md' "x.md=# E\n\nVerdict: NOT-RUN for Validation 2\n\n\`\`\`\nnot yet\n\`\`\`\n"
check "EV8b declared NOT-RUN ⇒ NOT-RUN naming the file" "$(ev)" "validation-gate: unrun — V2 Running system: no evidence in the PR body; docs/evidence/x.md: declared NOT-RUN$EVFIX"
ev_set '' 'docs/evidence/a.md docs/evidence/b.md' "a.md=$EVOK" "b.md=# B\n\nVerdict: FAIL for Validation 2\n\n\`\`\`\nboom\n\`\`\`\n"
check "EV8c several files declaring one step: the worst declared result wins, naming its file" "$(ev)" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; docs/evidence/b.md: declared FAIL"
ev_set '' 'docs/evidence/a.md docs/evidence/b.md' "a.md=$EVOK" "b.md=# B\n\nVerdict: NOT-RUN for Validation 2\n"
check "EV8d … NOT-RUN outranks PASS" "$(ev)" "validation-gate: unrun — V2 Running system: no evidence in the PR body; docs/evidence/b.md: declared NOT-RUN$EVFIX"

# EV9 AC9: a declared PASS with no fenced output.
ev_set '' 'docs/evidence/x.md' 'x.md=# E\n\nVerdict: PASS for Validation 2\n\nIt ran fine.\n'
check "EV9 AC9 declared PASS, no fenced output ⇒ NOT-RUN \"declared but no output\", naming the file" "$(ev)" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; docs/evidence/x.md: declared but no output$EVFIX"

# EV10 AC10: anything unreadable fails CLOSED — NOT-RUN with the reason, one line, exit 0.
EV10_WANT="validation-gate: unrun — V2 Running system: no evidence in the PR body; evidence files unreadable: the PR's changed-file list ($EVPR)$EVFIX"
ev_set '' 'docs/evidence/x.md' "x.md=$EVOK"
out="$(EV_FAIL=view ev)"; rc=$?
check "EV10 AC10 the changed-file list unreadable ⇒ NOT-RUN with the reason, ONE line, exit 0" "$rc|$(printf '%s\n' "$out" | wc -l | tr -d ' ')|$out" "0|1|$EV10_WANT"
check "EV10b the docs/evidence/ listing unreadable ⇒ NOT-RUN with the reason" "$(EV_FAIL=list ev)" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; evidence files unreadable: the docs/evidence/ listing at $EVSHA7$EVFIX"
check "EV10c a candidate file unreadable ⇒ NOT-RUN with the reason (an unread file never counts)" "$(EV_FAIL=read ev)" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; evidence files unreadable: docs/evidence/x.md at $EVSHA7$EVFIX"
ev_set '' 'docs/evidence/x.md' "x.md=$EVOK"
out="$(ev reqs/one.md https://x/pull/7)"
check "EV10d a PR value that is not a https://github.com/<o>/<r>/pull/<n> URL ⇒ NOT-RUN, no evidence gh call" \
  "$out|$(grep -cE 'headRefOid,files|gh api' "$EV_CALLS" | tr -d ' ')" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; evidence files unreadable: the PR value is not a https://github.com/<owner>/<repo>/pull/<n> URL$EVFIX|0"
: > "$EV_CALLS"
check "EV10e no PR ⇒ NOT-RUN (body unreadable, no file lookup), no gh call at all" "$(ev reqs/one.md "")|$(wc -l < "$EV_CALLS" | tr -d ' ')" \
  "validation-gate: unrun — V2 Running system: PR body unreadable: no PR recorded|0"
ev_set '' 'docs/evidence/x.md docs/evidence/a;b.md' "x.md=$EVOK" 'a;b.md=Verdict: FAIL for Validation 2\n'
check "EV10f a candidate name outside [A-Za-z0-9._-] is never read ⇒ NOT-RUN with the reason" "$(ev)" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; evidence files unreadable: a file name outside A-Z a-z 0-9 . _ - in docs/evidence/$EVFIX"
ev_set '' 'docs/evidence/x.md' "x.md=$EVOK"
check "EV10g lane-readiness: the changed-file list unreadable ⇒ the V2 row NOT-RUN with the same reason" \
  "$(EV_FAIL=view ev_rd)" "  - V2 Running system: NOT-RUN — no evidence in the PR body; evidence files unreadable: the PR's changed-file list ($EVPR)$EVFIX"
check "EV10h an evidence cache dir that cannot be created ⇒ NOT-RUN with the reason (never a missing row)" \
  "$( ( export LOOMWRIGHT_GH_BIN="$T/ev-gh"; . "$S"; _lanes_validation_rows "$EV/reqs/one.md" "$EV_BODY" 1 "$EVPR" /dev/null/ev ) 2>/dev/null | awk -F'\t' '$1 == 2 { print $4 "|" $5 }')" \
  "NOT-RUN|no evidence in the PR body; evidence files unreadable: no scratch dir$EVFIX"

# EV10i: an unreadable PR body is never looked up in the files — it might hold a FAIL, which is final. The body
# says FAIL under Validation 2 and a changed file declares PASS: readable ⇒ the body's FAIL; body read failing ⇒
# still unrun (PR body unreadable), never ok, and no evidence-file gh call is made.
EV10I_BODY='Validation 2\n```\nFAIL: boom\n```\n'
ev_set "$EV10I_BODY" 'docs/evidence/x.md' "x.md=$EVOK"
check "EV10i body readable + FAIL, a changed file declaring PASS ⇒ the body's FAIL is final" "$(ev)" \
  "validation-gate: unrun — V2 Running system: pasted output shows FAIL"
EV10I_WANT="validation-gate: unrun — V2 Running system: PR body unreadable ($EVPR)"
ev_set "$EV10I_BODY" 'docs/evidence/x.md' "x.md=$EVOK"
out="$(EV_FAIL=body ev)"; rc=$?
check "EV10j the same PR with the body read failing ⇒ unrun naming the unreadable body (never ok), exit 0, no file lookup" \
  "$rc|$out|$(grep -cE 'headRefOid,files|gh api' "$EV_CALLS" | tr -d ' ')" "0|$EV10I_WANT|0"
ev_set "$EV10I_BODY" 'docs/evidence/x.md' "x.md=$EVOK"
check "EV10k lane-readiness: the body read failing ⇒ the V2 row NOT-RUN naming the unreadable body (agrees with the gate)" \
  "$(EV_FAIL=body ev_rd)" "  - V2 Running system: NOT-RUN — PR body unreadable ($EVPR)"

# EV11 AC11: an unrun step's remedy points at the evidence file, never at the PR body.
ev_voc=""
for o in "$EV5_WANT" "$EV6_WANT" "$EV10_WANT" "$(ev_set '' 'docs/evidence/x.md' 'x.md=# E\n\nVerdict: PASS for Validation 2\n'; ev)"; do
  case "$o" in *"$EVFIX") ;; *) ev_voc="$ev_voc [no remedy: $o]" ;; esac
  case "${o##*— add }" in *"PR body"*|*paste*) ev_voc="$ev_voc [remedy names the PR body: $o]" ;; esac
done
check "EV11 AC11 every evidence-file unrun ends in the remedy (verdict line + fenced output in the docs/evidence/ file), never the PR body" "${ev_voc:-none}" none

# EV12: no evidence-file lookup where none belongs.
ev_set '' 'docs/evidence/x.md' 'x.md=# E\n\nVerdict: PASS for Validation 1\n\n```\nx\n```\n'
check "EV12 a duplicate-number row stays fail-CLOSED NOT-RUN (no lookup: the number is ambiguous)" "$(ev reqs/dup.md)" \
  "validation-gate: unrun — V1 Running system: entry number 1 is not unique in the item's ## Validation section (renumber the item)"
check "EV12b … and no evidence gh call was made for it" "$(grep -c 'headRefOid,files' "$EV_CALLS" | tr -d ' ')" 0
ev_set '' 'docs/evidence/x.md' "x.md=$EVOK"
check "EV12c no running-system step ⇒ none, with no gh call at all" "$(ev reqs/static.md)|$(wc -l < "$EV_CALLS" | tr -d ' ')" \
  "validation-gate: none — no running-system step in reqs/static.md|0"
cp "$EVRF" "$T/ev-rf.bak"
out="$(LOOMWRIGHT_GH_BIN="$T/ev-gh" LOOMWRIGHT_LANES_HELPERS="$HERE/automate-helpers.sh" bash "$S" validation-gate "$EVRF" reqs/one.md "$EVPR" --waive 2 --words "owner words" 2>&1)"
check "EV12d the waiver path reads no PR and no evidence file (no gh call)" "$out|$(wc -l < "$EV_CALLS" | tr -d ' ')" "validation-gate: waiver recorded — V2 Running system|0"
cp "$T/ev-rf.bak" "$EVRF"

# EV14: the item scope — only the gated item's lines count. EVSHARED is a shared file holding another story's
# unlabelled V2 PASS + fenced output, then this item's unrun section (the shape that once passed on the other
# story's verdict); the gated item is reqs/one.md (stem `one`).
EVSHARED='# Live claim\n\n## Story 01\n\nVerdict: PASS for Validation 2\n\n```\n$ run it\npassed: 3 failed: 0\n```\n\n## Story 02 — drains\n\nV2 status: unrun\n'
EVUNL='docs/evidence/x.md: unlabelled verdict in a file this PR does not add — name the item'
EV14_WANT="validation-gate: unrun — V2 Running system: no evidence in the PR body; no changed docs/evidence/ file declares Validation 2 ($EVUNL)$EVFIX"
ev_set '' 'docs/evidence/x.md=MODIFIED' "x.md=$EVSHARED"
check "EV14 AC1 another story's unlabelled PASS in a file the PR MODIFIED ⇒ unrun naming the file, then the labelled remedy" "$(ev)" "$EV14_WANT"
EV1L_WANT="validation-gate: ok — 1 running-system step(s) evidenced (V2 in docs/evidence/x.md)"
ev_lv=""
for lb in one reqs/one reqs/one.md ./reqs/one.md ./reqs/one; do
  ev_set '' 'docs/evidence/x.md=MODIFIED' "x.md=${EVSHARED}\nVerdict: PASS for $lb Validation 2\n\n\`\`\`\n\$ live drain\ndrained: 1\n\`\`\`\n"
  o="$(ev)"; [ "$o" = "$EV1L_WANT" ] || ev_lv="$ev_lv [$lb: $o]"
done
check "EV14b AC2 a line labelled for this item (stem, path, path.md, ./path) + fenced output in the MODIFIED file ⇒ ok naming the file" "${ev_lv:-none}" none
ev_set '' 'docs/evidence/x.md=MODIFIED' "x.md=${EVSHARED}\nVerdict: PASS for one Validation 2\n\n\`\`\`\n\$ live drain\ndrained: 1\n\`\`\`\n"
check "EV14c AC5 lane-readiness's V2 row agrees with the gate for the labelled line (PASS, the file named)" "$(ev_rd)" "  - V2 Running system: PASS — declared PASS with fenced output in docs/evidence/x.md"
ev_set '' 'docs/evidence/x.md=MODIFIED' "x.md=$EVSHARED"
rd="$(ev_rd)"; gv="$(ev)"
check "EV14d AC5 lane-readiness's V2 row for the MODIFIED shared file: NOT-RUN with validation-gate's exact evidence text" \
  "${rd#  - V2 Running system: NOT-RUN — }" "${gv#validation-gate: unrun — V2 Running system: }"
EVOTHER_WANT="validation-gate: unrun — V2 Running system: no evidence in the PR body; no changed docs/evidence/ file declares Validation 2$EVFIX"
EVOTHERP='# E\n\nVerdict: PASS for two Validation 2\n\n```\nran\n```\n'
EVOTHERF='# E\n\nVerdict: FAIL for reqs/two.md Validation 2\n\n```\nboom\n```\n'
ev_set '' 'docs/evidence/x.md' "x.md=$EVOTHERP"
check "EV14e AC3 the only V2 line is labelled for another item (PASS) ⇒ it neither passes nor fails: unrun" "$(ev)" "$EVOTHER_WANT"
ev_set '' 'docs/evidence/x.md' "x.md=$EVOTHERF"
check "EV14f AC3 … labelled for another item (FAIL) ⇒ unrun, and no declared FAIL names it" "$(ev)" "$EVOTHER_WANT"
ev_set '' 'docs/evidence/x.md=-' "x.md=$EVOK"
check "EV14g AC4 no changeType in the PR's file list + an unlabelled PASS ⇒ it does not count (fail CLOSED)" "$(ev)" "$EV14_WANT"
ev_set '' 'docs/evidence/x.md=RENAMED' "x.md=$EVOK"
check "EV14h … a RENAMED file's unlabelled PASS does not count either" "$(ev)" "$EV14_WANT"
ev_set '' 'docs/evidence/x.md=ADDED' "x.md=$EVOK"
check "EV14i AC6 an explicitly ADDED file's unlabelled PASS + fenced output ⇒ ok exactly as before" "$(ev)" "$EV1L_WANT"
ev_set '' 'docs/evidence/a.md docs/evidence/b.md=MODIFIED' "a.md=$EVOK" "b.md=# B\n\nVerdict: FAIL for one Validation 2\n\n\`\`\`\nboom\n\`\`\`\n"
check "EV14j AC7 worst wins across this item's lines: a labelled FAIL outranks an ADDED file's unlabelled PASS" "$(ev)" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; docs/evidence/b.md: declared FAIL"
ev_set '' 'docs/evidence/a.md docs/evidence/b.md' "a.md=$EVOK" "b.md=# B\n\nVerdict: FAIL for two Validation 2\n\n\`\`\`\nboom\n\`\`\`\n"
check "EV14k AC7 … counting only this item's lines: another item's FAIL never outranks this item's PASS" "$(ev)" \
  "validation-gate: ok — 1 running-system step(s) evidenced (V2 in docs/evidence/a.md)"
ev_set '' 'docs/evidence/x.md=MODIFIED' "x.md=# E\n\nVerdict: PASS for elsewhere/one Validation 2\n\n\`\`\`\nran\n\`\`\`\n"
check "EV14l the documented limit: a same-stem item in another folder shares the label (basename match)" "$(ev)" "$EV1L_WANT"
# EV14m–o: a labelled line's fenced output is its own — a fence after it, before the next Verdict line.
EV14M_WANT="validation-gate: unrun — V2 Running system: no evidence in the PR body; docs/evidence/x.md: declared but no output$EVFIX"
ev_set '' 'docs/evidence/x.md=MODIFIED' "x.md=${EVSHARED}\nVerdict: PASS for one Validation 2\n\nIt ran fine.\n"
check "EV14m a labelled PASS with no output of its own in the MODIFIED shared file ⇒ declared but no output (another story's fence never stands in)" "$(ev)" "$EV14M_WANT"
ev_set '' 'docs/evidence/x.md=MODIFIED' "x.md=# E\n\nVerdict: PASS for two Validation 2\n\nVerdict: PASS for two Validation 3\n\n\`\`\`\nboth ran\n\`\`\`\n"
check "EV14n labelled lines with only blank lines between share the fence that follows ⇒ ok naming each" "$(ev reqs/two.md)" \
  "validation-gate: ok — 2 running-system step(s) evidenced (V2 in docs/evidence/x.md, V3 in docs/evidence/x.md)"
ev_set '' 'docs/evidence/x.md=MODIFIED' "x.md=# E\n\nVerdict: PASS for one Validation 2\n\n## The repro\n\nRan it:\n\n\`\`\`\nok\n\`\`\`\n"
check "EV14o a labelled line, then a heading and prose before its fence ⇒ ok (the fence is still its own)" "$(ev)" "$EV1L_WANT"
ev_set '' 'docs/evidence/x.md=MODIFIED' "x.md=# E\n\nVerdict: PASS for one Validation 2\n\nVerdict: PASS for other Validation 2\n\n\`\`\`\nother ran\n\`\`\`\n"
check "EV14p a labelled line, a blank, then ANOTHER item's line over one fence ⇒ declared but no output (a label change ends the group)" "$(ev)" "$EV14M_WANT"
ev_set '' 'docs/evidence/x.md=MODIFIED' "x.md=# E\n\nVerdict: PASS for one Validation 2\n\nVerdict: PASS — story 02 reran\n\n\`\`\`\nstory 02 ran\n\`\`\`\n"
check "EV14q a non-matching \`Verdict:\` line between a labelled line and the fence ⇒ declared but no output (any Verdict line ends the group)" "$(ev)" "$EV14M_WANT"
ev_set '' 'docs/evidence/x.md=MODIFIED' "x.md=# E\n\nVerdict: PASS for reqs/two.md Validation 2\n\nVerdict: PASS for two Validation 3\n\n\`\`\`\nboth ran\n\`\`\`\n"
check "EV14r … two spellings of one label (reqs/two.md, two) still group over one fence ⇒ ok naming each" "$(ev reqs/two.md)" \
  "validation-gate: ok — 2 running-system step(s) evidenced (V2 in docs/evidence/x.md, V3 in docs/evidence/x.md)"

# EV15: a sub-package's evidence — `<pkg>/docs/evidence/*.md` the PR changes is read exactly like the root's (the
# live case: run automate-2026-12-09-005520 lane L20, PR #1215 put its labelled PASS in
# selvedge/docs/evidence/read-only-and-ready.md and parked validation_unrun). Verdict-line rules unchanged.
EVPKG='# Read-only mode and ready check\n\nRun on the live CLI.\n\nVerdict: PASS for one Validation 2\n\n## The run\n\n```\n$ selvedge ready --read-only\nready: ok (read-only)\n```\n'
EV15_WANT="validation-gate: ok — 1 running-system step(s) evidenced (V2 in selvedge/docs/evidence/read-only-and-ready.md)"
ev_set '' 'selvedge/docs/evidence/read-only-and-ready.md=MODIFIED selvedge/src/ready.ts' "selvedge/docs/evidence/read-only-and-ready.md=$EVPKG"
out="$(ev)"; rc=$?
check "EV15 the live case: a labelled PASS + fenced output in the only changed evidence file, selvedge/docs/evidence/ ⇒ ok naming it, exit 0" "$rc|$out" "0|$EV15_WANT"
check "EV15b … the sub-package's dir is listed at the head and no root listing is made" \
  "$(grep -c "api repos/o/r/contents/selvedge/docs/evidence?ref=$EV_SHA\$" "$EV_CALLS" | tr -d ' '):$(grep -c 'api repos/o/r/contents/docs/evidence?ref=' "$EV_CALLS" | tr -d ' ')" "1:0"
check "EV15c lane-readiness's V2 row agrees: PASS naming the sub-package file" "$(ev_rd)" \
  "  - V2 Running system: PASS — declared PASS with fenced output in selvedge/docs/evidence/read-only-and-ready.md"
ev_set '' 'docs/evidence/a.md selvedge/docs/evidence/b.md=MODIFIED' "a.md=$EVOK" "selvedge/docs/evidence/b.md=# B\n\nVerdict: FAIL for one Validation 2\n\n\`\`\`\nboom\n\`\`\`\n"
check "EV15d root and sub-package files both changed: the worst declared result wins across both, naming its file" "$(ev)" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; selvedge/docs/evidence/b.md: declared FAIL"
ev_set '' 'selvedge/docs/evidence/x.md=MODIFIED' "selvedge/docs/evidence/x.md=$EVSHARED"
check "EV15e an unlabelled PASS in a MODIFIED sub-package file does not count (the ADDED-only rule), naming that file" "$(ev)" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; no changed docs/evidence/ file declares Validation 2 (selvedge/docs/evidence/x.md: unlabelled verdict in a file this PR does not add — name the item)$EVFIX"
ev_set '' 'selvedge/docs/evidence/x.md' "selvedge/docs/evidence/x.md=$EVOK"
check "EV15f … and counts in an ADDED one, as at the root" "$(ev)" "validation-gate: ok — 1 running-system step(s) evidenced (V2 in selvedge/docs/evidence/x.md)"
EVPKGF='# Y\n\nVerdict: FAIL for one Validation 2\n\n```\nboom\n```\n'
EV15G_WANT="validation-gate: ok — 1 running-system step(s) evidenced (V2 in selvedge/docs/evidence/x.md)"
ev_set '' 'selvedge/docs/evidence/x.md' "selvedge/docs/evidence/x.md=$EVOK" "selvedge/docs/evidence/y.md=$EVPKGF" "other/docs/evidence/z.md=$EVPKGF"
check "EV15g a FAIL in an unchanged file of the same sub-package dir, or of an untouched package, is never read: only changed paths count" \
  "$(ev)|$(grep -c 'other/docs/evidence\|selvedge/docs/evidence/y.md' "$EV_CALLS" | tr -d ' ')" "$EV15G_WANT|0"
ev_set '' 'a/b/docs/evidence/x.md selvedge/docs/evidence/sub/y.md selvedge/evidence/z.md' \
  "a/b/docs/evidence/x.md=$EVOK" "selvedge/docs/evidence/sub/y.md=$EVOK" "selvedge/evidence/z.md=$EVOK"
check "EV15h deeper or off-shape paths (a/b/docs/evidence/, <pkg>/docs/evidence/sub/, <pkg>/evidence/) are no candidate, and list nothing" \
  "$(ev)|$(grep -c 'gh api' "$EV_CALLS" | tr -d ' ')" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; the PR adds or changes no docs/evidence/*.md file$EVFIX|0"
ev_set '' 'docs/evidence/x.md selvedge/docs/evidence/b.md' "x.md=$EVOK" "selvedge/docs/evidence/b.md=$EVOK"
check "EV15i a sub-package listing unreadable fails CLOSED, naming that dir — the root file's PASS never stands alone" "$(EV_FAIL=list:selvedge/docs/evidence ev)" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; evidence files unreadable: the selvedge/docs/evidence/ listing at $EVSHA7$EVFIX"
EV15J_WANT="validation-gate: unrun — V2 Running system: no evidence in the PR body; the PR adds or changes no docs/evidence/*.md file at $EVSHA7$EVFIX|0"
ev_set '' 'selvedge/docs/evidence/gone.md=DELETED'
check "EV15j the PR deletes a sub-package's only evidence file (its dir gone at the head) ⇒ no candidate, never listed (no 404 read as unreadable)" \
  "$(ev)|$(grep -c 'gh api' "$EV_CALLS" | tr -d ' ')" "$EV15J_WANT"
ev_set '' 'selvedge/docs/evidence/x.md=MODIFIED'
check "EV15j2 … a changed, not deleted, path whose dir is missing at the head still fails CLOSED (the listing's 404)" "$(ev)" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; evidence files unreadable: the selvedge/docs/evidence/ listing at $EVSHA7$EVFIX"
ev_set '' 'docs/evidence/old.md=DELETED selvedge/docs/evidence/x.md' "selvedge/docs/evidence/x.md=$EVOK"
check "EV15j3 … a deletion-only dir beside a package's ADDED evidence: only the package is listed, its PASS counts" \
  "$(ev)|$(grep -c 'api repos/o/r/contents/docs/evidence?ref=' "$EV_CALLS" | tr -d ' ')" "validation-gate: ok — 1 running-system step(s) evidenced (V2 in selvedge/docs/evidence/x.md)|0"
ev_set '' 'we;ird/docs/evidence/x.md' "x.md=$EVOK"
check "EV15k a package dir name outside [A-Za-z0-9._-] is never listed ⇒ NOT-RUN with the reason (fail CLOSED), no listing call" \
  "$(ev)|$(grep -c 'gh api' "$EV_CALLS" | tr -d ' ')" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; evidence files unreadable: a package directory name outside A-Z a-z 0-9 . _ - above docs/evidence/$EVFIX|0"

# EV13: the brief's Pin mutations — each one-line edit turns its pin red.
# ev_mut <name> <anchor (fixed string, must occur once in $SB)> <sed program> — the mutant's path, or nothing.
ev_mut() {
  local d="$T/evmut/$1"; mkdir -p "$d"; cp "$HERE/resolve-loomwright-root.sh" "$d/" 2>/dev/null
  [ "$(grep -cF -- "$2" "$SB")" = 1 ] || return 0
  sed "$3" "$SB" > "$d/automate-lanes.sh"
  if [ -s "$d/automate-lanes.sh" ] && ! cmp -s "$SB" "$d/automate-lanes.sh" && bash -n "$d/automate-lanes.sh"; then printf '%s' "$d/automate-lanes.sh"; fi
}
# ev_red <leg> <mutant> <want> <setup + run, eval'd with EV_S set> — the mutant must NOT print <want>.
ev_red() {
  local got
  if [ -z "$2" ]; then bad "$1 mutant not built (anchor not once, empty, no difference, or bash -n failed)"; return; fi
  got="$(EV_S="$2"; eval "$4")"
  if [ "$got" != "$3" ]; then ok "$1 (mutant prints: ${got:0:160})"; else bad "$1 — the mutant still passes: the pin is vacuous"; fi
}
ev_red "EV13a the file read removed (# ev-read: content) turns EV1 red" "$(ev_mut read '# ev-read: content' '/# ev-read: content$/d')" \
  "$EV1_WANT" "ev_set '' 'docs/evidence/x.md' \"x.md=\$EVOK\"; ev"
ev_red "EV13b the changed-only filter removed (# ev-filter: changed-only) turns EV5 red" "$(ev_mut filter '# ev-filter: changed-only' '/# ev-filter: changed-only$/d')" \
  "$EV5_WANT" "ev_set '' 'docs/evidence/other.md' \"x.md=\$EVOK\" 'other.md=# Other\n\n\`\`\`\nunrelated\n\`\`\`\n'; ev"
ev_red "EV13c the FAIL-in-output exemption removed (# ev-exempt) turns EV2 red" "$(ev_mut exempt '# ev-exempt: declared verdict outranks output words' '/# ev-exempt: declared verdict outranks output words$/d')" \
  "$EV1_WANT" "ev_set '' 'docs/evidence/x.md' \"x.md=\$EVFAILOUT\"; ev"
ev_red "EV13d the unreadable-list guard removed (# ev-closed: unreadable list) turns EV10 red" "$(ev_mut closed '# ev-closed: unreadable list' '/# ev-closed: unreadable list$/d')" \
  "$EV10_WANT" "ev_set '' 'docs/evidence/x.md' \"x.md=\$EVOK\"; EV_FAIL=view ev"
ev_red "EV13e lane-readiness's reader call without its evdir turns EV4 red" \
  "$(ev_mut flip '"$pr" "$tmp/ev" > "$tmp/val"' 's#"$pr" "$tmp/ev" > "$tmp/val"#"$pr" "" > "$tmp/val"#')" \
  "  - V2 Running system: PASS — declared PASS with fenced output in docs/evidence/x.md" "ev_set '' 'docs/evidence/x.md' \"x.md=\$EVOK\"; ev_rd"
ev_red "EV13g the readable-body guard removed (gh_ok) turns EV10j red (an unreadable body lifted by a file)" \
  "$(ev_mut bodyguard '[ "$gh_ok" != 0 ] && [ "$du" != 1 ]' 's#\[ "\$gh_ok" != 0 \] && \[ "\$du" != 1 \]#[ "$du" != 1 ]#')" \
  "$EV10I_WANT" "ev_set \"\$EV10I_BODY\" 'docs/evidence/x.md' \"x.md=\$EVOK\"; EV_FAIL=body ev"
ev_red "EV13f the gate's unrun line removed turns AL1 red (05's pin of the changed unrun text)" \
  "$(ev_mut unrun 'echo "$G unrun — V$n $title: $ev"; return 0' '/^    echo "\$G unrun — V\$n \$title: \$ev"; return 0$/d')" \
  "$AL1_WANT" 'VG_S="$EV_S" vg "$VGRF" reqs/pa16.md "$VGPR"'
ev_red "EV13h the item-label match removed (# ev-label: item match) turns EV14b red" \
  "$(ev_mut label '# ev-label: item match' '/# ev-label: item match$/d')" "$EV1L_WANT" \
  "ev_set '' 'docs/evidence/x.md=MODIFIED' \"x.md=\${EVSHARED}\\nVerdict: PASS for reqs/one.md Validation 2\\n\\n\\\`\\\`\\\`\\nlive\\n\\\`\\\`\\\`\\n\"; ev"
EVMUT_ADD="$(ev_mut added '# ev-added: unlabelled only in an ADDED file' '/# ev-added: unlabelled only in an ADDED file$/d')"
ev_red "EV13i the ADDED-only rule removed (# ev-added) turns EV14 red (the MODIFIED shared file)" "$EVMUT_ADD" \
  "$EV14_WANT" "ev_set '' 'docs/evidence/x.md=MODIFIED' \"x.md=\$EVSHARED\"; ev"
ev_red "EV13i2 … and turns EV14g red (no changeType)" "$EVMUT_ADD" "$EV14_WANT" "ev_set '' 'docs/evidence/x.md=-' \"x.md=\$EVOK\"; ev"
EVMUT_OTH="$(ev_mut other "# ev-other: another item's line ignored" "/# ev-other: another item's line ignored\$/d")"
ev_red "EV13j another item's line counted (# ev-other removed) turns EV14e red (its PASS)" "$EVMUT_OTH" \
  "$EVOTHER_WANT" "ev_set '' 'docs/evidence/x.md' \"x.md=\$EVOTHERP\"; ev"
ev_red "EV13j2 … and turns EV14f red (its FAIL)" "$EVMUT_OTH" "$EVOTHER_WANT" "ev_set '' 'docs/evidence/x.md' \"x.md=\$EVOTHERF\"; ev"
ev_red "EV13k the per-line fence removed (# ev-own-fence) turns EV14m red (another story's fence stands in)" \
  "$(ev_mut ownfence "# ev-own-fence: a labelled line needs its own group's fence" "/# ev-own-fence: a labelled line needs its own group's fence\$/d")" "$EV14M_WANT" \
  "ev_set '' 'docs/evidence/x.md=MODIFIED' \"x.md=\${EVSHARED}\\nVerdict: PASS for one Validation 2\\n\\nIt ran fine.\\n\"; ev"
ev_red "EV13l the path rule narrowed back to root-only (# ev-pkg) turns EV15 red (the live case reads unrun again)" \
  "$(ev_mut pkg '# ev-pkg: a sub-package' '/# ev-pkg: a sub-package/s#(\[^/]+/)?##')" "0|$EV15_WANT" \
  "ev_set '' 'selvedge/docs/evidence/read-only-and-ready.md=MODIFIED' \"selvedge/docs/evidence/read-only-and-ready.md=\$EVPKG\"; out=\"\$(ev)\"; echo \"\$?|\$out\""
ev_red "EV13m the changed-only filter removed (# ev-filter) turns EV15g red (an unchanged sub-package file read)" \
  "$(ev_mut filter2 '# ev-filter: changed-only' '/# ev-filter: changed-only$/d')" "$EV15G_WANT" \
  "ev_set '' 'selvedge/docs/evidence/x.md' \"selvedge/docs/evidence/x.md=\$EVOK\" \"selvedge/docs/evidence/y.md=\$EVPKGF\"; ev"
ev_red "EV13n the package-name guard removed (# ev-pkg-name) turns EV15k red (an off-charset dir is listed)" \
  "$(ev_mut pkgname '# ev-pkg-name: never listed' '/# ev-pkg-name: never listed$/d')" \
  "validation-gate: unrun — V2 Running system: no evidence in the PR body; evidence files unreadable: a package directory name outside A-Z a-z 0-9 . _ - above docs/evidence/$EVFIX|0" \
  "ev_set '' 'we;ird/docs/evidence/x.md' \"x.md=\$EVOK\"; o=\"\$(ev)\"; echo \"\$o|\$(grep -c 'gh api' \"\$EV_CALLS\" | tr -d ' ')\""
ev_red "EV13o the deletion-only skip removed (# ev-skip-deleted) turns EV15j red (the gone dir is listed, its 404 reads unreadable)" \
  "$(ev_mut skipdel '# ev-skip-deleted: a deletion-only dir is never listed' '/# ev-skip-deleted: a deletion-only dir is never listed$/d')" "$EV15J_WANT" \
  "ev_set '' 'selvedge/docs/evidence/gone.md=DELETED'; o=\"\$(ev)\"; echo \"\$o|\$(grep -c 'gh api' \"\$EV_CALLS\" | tr -d ' ')\""
