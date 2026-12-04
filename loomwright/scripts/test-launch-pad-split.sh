#!/usr/bin/env bash
# test-launch-pad-split.sh — structural self-test for the launch-pad prompt split.
#
# agents/launch-pad.md stays the Launch Pad INDEX at its old path (the runner's system prompt and the
# path every citation names). Phases 2.5, 3, 4, 5, 5.5 and 6 moved verbatim, one `###` phase section
# per file, into skills/supervisor-readiness/launch-pad/ (never under agents/, which would count as a
# new agent). The index uses the automate-loop split markers, so the shared
# fixtures/automate-loop-split/assemble.sh (reused, never copied) turns it back into the
# documented-order text: `<!-- split:begin ../skills/supervisor-readiness/launch-pad/<file> -->` …
# `<!-- split:end … -->` around each moved section's index entries, and `<!-- index-only:begin -->` …
# `<!-- index-only:end -->` around the read table, which exists only in the index.
#
# HEADING READER — ONE fence reading, the NAIVE TOGGLE: every line opening with ``` flips the fence
# state, and a `##`..`######` line outside a fence is a heading. Not test-automate-loop-split.sh's
# CommonMark headings(): the pre-split Phase 4 output template nests a ```yaml fence inside a
# ```markdown fence, so a CommonMark reading leaves a fence open across the split boundary and hides
# the Phase 5/5.5 headings in the assembly while the index shows them. Under the naive toggle every
# split boundary (a `### Phase` heading line) sits outside every fence, so index and assembly agree.
#
# Checks:
#   A. the index assembles (exit 0, non-empty);
#   B. INDEX ENTRIES — each split block holds exactly its file's headings, in order, each followed by
#      one `See [<file>](<file>).` line; each split file starts with its first heading;
#   C. NO ORPHANS — every *.md in skills/supervisor-readiness/launch-pad/ is named by exactly one block;
#   C2. UNDER THE SPLIT DIR (AC4) — every block names a path under skills/supervisor-readiness/launch-pad/,
#      and agents/ holds only tracked agent files (a split file under agents/ would count as an agent);
#   D. HEADINGS — the index's heading sequence (index-only blocks dropped) equals the assembly's;
#   K. CORE ONLY (AC1) — outside split blocks the index's `### Phase` headings are exactly Phase 1, 2,
#      2.7 and 7, and the index keeps its runner frontmatter, shared prefix and LAUNCH_PAD_RESULT;
#   F. READ TABLE — the index-only read table names every split file, in documented (block) order, as
#      `Read(${<install-root variable>}/skills/supervisor-readiness/launch-pad/<file>)` (the variable is
#      matched by shape, so this test names no harness token);
#   F2. COMMAND NOTE — the inline path (/launch-pad, /autonomous, the /automate phase) follows
#      commands/launch-pad.md, not the index's read table, so its one `> **Section files:**` line must
#      carry the `Read(${<install-root variable>}/skills/supervisor-readiness/launch-pad/<file>)`
#      instruction and name every split file with its phase, in block order (`Phase 2.5 \`feasibility.md\``
#      … `Phase 6 \`refine-save.md\``) — the list and each phase derived from the index's blocks and
#      each split file's first heading, never a literal;
#   G. RARE BRANCHES (AC5) — each rare-branch needle occurs in exactly its split file (no other split
#      file) and nowhere in the index;
#   E. MOVE-ONLY — the assembly equals the pre-split file byte for byte: its sha256, size and line count
#      match fixtures/launch-pad-split/move-only.txt (recorded from base 9b61a46; no git history needed).
#      It proves the SPLIT COMMIT: once a later COMMIT edits the index or a split file (each hashed with
#      its index-only blocks dropped, against the fixture's split-time rows), it prints one SKIP line.
#      An edit that is only in the work tree (HEAD still holds the split-time text) keeps the proof
#      running, so a hand-applied mutant fails it; with no git it retires on any edit;
#   M. MUTATION CONTROLS — one per check, on a scratch mirror of the plugin's split surfaces (the mirror
#      must pass first), each mutant gated on non-empty + differs from its source.
# Read-only; scratch files under mktemp -d. Exit 0 = all pass, 1 = any failure.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PLUGIN/.." && pwd)"
ASM="$HERE/fixtures/automate-loop-split/assemble.sh"
FIXTURE="$HERE/fixtures/launch-pad-split/move-only.txt"
# drop_index_only / index_only / blocks / physical: the shared split-marker readers (one copy).
. "$HERE/fixtures/automate-loop-split/split-markers-lib.sh"
IDX="agents/launch-pad.md"                         # plugin-relative
CMD="commands/launch-pad.md"                       # plugin-relative
SDIR="skills/supervisor-readiness/launch-pad"     # plugin-relative
BASE="9b61a46409ebb58847ee458f7fc54317cb3156db"
# Rare-branch needles (AC5): "<needle>|<split file>".
NEEDLES='FAIL (attempt < 3)|plan-review.md
- decision: pending-coordinator|refine-save.md'

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP" 2>/dev/null' EXIT

sha256() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then sha256sum | awk '{print $1}'
  else return 1; fi
}
# heads <file> — the naive-toggle heading reader (see the header).
heads() { awk '/^```/ {f = !f; next} !f && /^#{2,6} /' "$1"; }
# outside_blocks <file> — the lines outside split blocks (markers dropped).
outside_blocks() { awk '/^<!-- split:begin [^ ]+ -->$/ {s = 1; next} /^<!-- split:end [^ ]+ -->$/ {s = 0; next} !s' "$1"; }

# Every check takes <root> (a plugin root holding $IDX and $SDIR) and prints one line per problem.
check_assembles() {
  bash "$ASM" "$1/$IDX" > "$TMP/asm.$$" 2> "$TMP/asm.err" && [ -s "$TMP/asm.$$" ] && return 0
  echo "    $IDX does not assemble: $(head -1 "$TMP/asm.err")"; return 1
}
check_entries() {
  local root="$1" probs=0 f b e sf
  [ -n "$(blocks "$root/$IDX")" ] || { echo "    $IDX: no split blocks"; return 1; }
  while IFS="$(printf '\t')" read -r f b e; do
    sf="$root/agents/$f"
    if [ ! -s "$sf" ]; then echo "    $f: split file missing or empty"; probs=$((probs+1)); continue; fi
    [ "$(head -1 "$sf")" = "$(heads "$sf" | head -1)" ] || { echo "    $f: does not start with its first heading"; probs=$((probs+1)); }
    heads "$sf" | awk -v f="$f" 'NR > 1 {print ""} {print; print ""; print "See [" f "](" f ")."}' > "$TMP/want.$$"
    awk -v b="$b" -v e="$e" 'NR > b && NR < e' "$root/$IDX" > "$TMP/have.$$"
    if [ ! -s "$TMP/want.$$" ]; then echo "    $f: holds no heading"; probs=$((probs+1))
    elif ! cmp -s "$TMP/want.$$" "$TMP/have.$$"; then
      echo "    $f: its block is not exactly one heading + 'See [$f]($f).' entry per heading of the file"
      diff "$TMP/want.$$" "$TMP/have.$$" | sed -n '1,6s/^/      /p'; probs=$((probs+1))
    fi
  done <<EOF
$(blocks "$root/$IDX")
EOF
  [ "$probs" -eq 0 ]
}
# check_orphans <root> — C: every split-dir *.md named by exactly one block.
check_orphans() {
  local root="$1" probs=0 f b e p x cnt
  : > "$TMP/named.$$"
  while IFS="$(printf '\t')" read -r f b e; do
    [ -n "$f" ] || continue
    p="$(physical "$root/agents" "$f")" && echo "$p" >> "$TMP/named.$$"
  done <<EOF
$(blocks "$root/$IDX")
EOF
  for x in "$root/$SDIR"/*.md; do
    [ -f "$x" ] || continue
    p="$(physical "$root/$SDIR" "${x##*/}")"
    cnt="$(grep -cxF -- "$p" "$TMP/named.$$")"
    [ "$cnt" = "1" ] || { echo "    $SDIR/${x##*/}: named by $cnt split block(s) (want exactly 1)"; probs=$((probs+1)); }
  done
  [ "$probs" -eq 0 ]
}
# check_under <root> — C2: every block names a file inside $SDIR.
check_under() {
  local root="$1" probs=0 f b e p sd
  sd="$(cd "$root/$SDIR" 2>/dev/null && pwd -P)" || { echo "    $SDIR missing"; return 1; }
  while IFS="$(printf '\t')" read -r f b e; do
    [ -n "$f" ] || continue
    p="$(physical "$root/agents" "$f")" || p=""
    case "$p" in "$sd"/*.md) ;; *) echo "    block names $f — not under $SDIR/"; probs=$((probs+1)) ;; esac
  done <<EOF
$(blocks "$root/$IDX")
EOF
  [ "$probs" -eq 0 ]
}
# check_headings <root> — D: index heading sequence (index-only dropped) == assembly's.
check_headings() {
  drop_index_only "$1/$IDX" > "$TMP/noio.$$"; heads "$TMP/noio.$$" > "$TMP/ih.$$"
  bash "$ASM" "$1/$IDX" > "$TMP/asmh.$$" 2>/dev/null || { echo "    $IDX does not assemble"; return 1; }
  heads "$TMP/asmh.$$" > "$TMP/ah.$$"
  cmp -s "$TMP/ih.$$" "$TMP/ah.$$" && return 0
  echo "    heading sequences differ (index < > assembled):"; diff "$TMP/ih.$$" "$TMP/ah.$$" | sed -n '1,6s/^/      /p'
  return 1
}
# check_core <root> — K: only the core phases outside split blocks; the runner's fixed parts kept.
check_core() {
  local root="$1" probs=0 got want
  outside_blocks "$root/$IDX" > "$TMP/core.$$"
  got="$(heads "$TMP/core.$$" | grep '^### Phase ' | sed -E 's/^### (Phase [0-9.]+):.*/\1/' | tr '\n' ' ')"
  want="Phase 1 Phase 2 Phase 2.7 Phase 7 "
  [ "$got" = "$want" ] || { echo "    phases outside split blocks: [$got] — want [$want]"; probs=$((probs+1)); }
  for x in 'name: loomwright:launch-pad-runner' 'maxTurns: 55' '<!-- SHARED-AGENT-PREFIX v1 BEGIN -->' '## LAUNCH_PAD_RESULT'; do
    grep -qxF -- "$x" "$TMP/core.$$" || { echo "    index lost the line '$x'"; probs=$((probs+1)); }
  done
  [ "$probs" -eq 0 ]
}
# check_readtable <root> — F: the read table names every split file, in block order.
check_readtable() {
  local root="$1"
  blocks "$root/$IDX" | cut -f1 | sed 's|.*/||' > "$TMP/rt-want.$$"
  index_only "$root/$IDX" | grep -oE 'Read\(\$\{[A-Z][A-Z0-9_]*\}/skills/supervisor-readiness/launch-pad/[A-Za-z0-9._-]+\.md\)' \
    | sed -E 's|.*/([^/]+\.md)\)$|\1|' > "$TMP/rt-have.$$"
  [ -s "$TMP/rt-want.$$" ] && cmp -s "$TMP/rt-want.$$" "$TMP/rt-have.$$" && return 0
  echo "    read table names [$(tr '\n' ' ' < "$TMP/rt-have.$$")] — want [$(tr '\n' ' ' < "$TMP/rt-want.$$")]"; return 1
}
# check_cmdnote <root> — F2: the command's Section files note Reads and names every split file + phase.
check_cmdnote() {
  local root="$1" probs=0 f b e line n
  n="$(grep -c '^> \*\*Section files:\*\* ' "$root/$CMD" 2>/dev/null)"; n="${n:-0}"
  [ "$n" = "1" ] || { echo "    $CMD: $n '> **Section files:**' line(s) (want exactly 1)"; return 1; }
  line="$(grep '^> \*\*Section files:\*\* ' "$root/$CMD")"
  printf '%s\n' "$line" | grep -qE 'Read\(\$\{[A-Z][A-Z0-9_]*\}/skills/supervisor-readiness/launch-pad/<file>\)' \
    || { echo "    $CMD: the Section files note lost its Read(<install root>/skills/supervisor-readiness/launch-pad/<file>) instruction"; probs=$((probs+1)); }
  : > "$TMP/cn-want.$$"
  while IFS="$(printf '\t')" read -r f b e; do
    [ -n "$f" ] || continue
    printf '%s `%s`\n' "$(heads "$root/agents/$f" | head -1 | sed -E 's/^#+ (Phase [0-9.]+):.*/\1/')" "${f##*/}" >> "$TMP/cn-want.$$"
  done <<EOF
$(blocks "$root/$IDX")
EOF
  printf '%s\n' "$line" | grep -oE 'Phase [0-9.]+ `[A-Za-z0-9._-]+\.md`' > "$TMP/cn-have.$$"
  if ! { [ -s "$TMP/cn-want.$$" ] && cmp -s "$TMP/cn-want.$$" "$TMP/cn-have.$$"; }; then
    echo "    $CMD: the Section files note names [$(tr '\n' ' ' < "$TMP/cn-have.$$")] — want [$(tr '\n' ' ' < "$TMP/cn-want.$$")]"; probs=$((probs+1))
  fi
  [ "$probs" -eq 0 ]
}
# check_needles <root> — G: each rare-branch needle only in its split file.
check_needles() {
  local root="$1" probs=0 n f x c
  while IFS='|' read -r n f; do
    [ -n "$n" ] || continue
    c="$(grep -cF -- "$n" "$root/$SDIR/$f" 2>/dev/null)"; c="${c:-0}"
    [ "$c" -ge 1 ] || { echo "    '$n' is not in $f"; probs=$((probs+1)); }
    for x in "$root/$SDIR"/*.md; do
      [ "${x##*/}" = "$f" ] && continue
      grep -qF -- "$n" "$x" && { echo "    '$n' also occurs in ${x##*/}"; probs=$((probs+1)); }
    done
    grep -qF -- "$n" "$root/$IDX" && { echo "    '$n' occurs in the index $IDX"; probs=$((probs+1)); }
  done <<EOF
$NEEDLES
EOF
  [ "$probs" -eq 0 ]
}
# proof_matches <assembled file> — 0 iff its sha256 / bytes / lines equal the fixture's original row.
proof_matches() {
  local want got
  want="$(awk -F '\t' '$1 == "original" {print $3 " " $4 " " $5}' "$FIXTURE")"
  got="$(sha256 < "$1") $(wc -c < "$1" | tr -d ' ') $(wc -l < "$1" | tr -d ' ')"
  [ -n "$want" ] && [ "$want" = "$got" ]
}
# edited_since_split <root> [head] — " <rel>" per split-time surface whose index-only-dropped hash
# differs; with `head`, the surface as COMMITTED at HEAD in $REPO (read from git, never the work tree).
edited_since_split() {
  local p want out="" pr h
  while IFS="$(printf '\t')" read -r p want; do
    [ -n "$p" ] || continue
    pr="${p#loomwright/}"
    if [ "${2:-}" = "head" ]; then
      # absent at HEAD (the split not committed yet) is not a committed edit
      git -C "$REPO" cat-file -e "HEAD:$p" 2>/dev/null || continue
      h="$(git -C "$REPO" show "HEAD:$p" | drop_index_only | sha256)"
    elif [ -f "$1/$pr" ]; then h="$(drop_index_only "$1/$pr" | sha256)"
    else out="$out $p(gone)"; continue; fi
    [ "$h" = "$want" ] || out="$out $p"
  done <<EOF
$(awk -F '\t' '$1 == "split-time" {print $2 "\t" $3}' "$FIXTURE")
EOF
  printf '%s' "$out"
}
# edited_is_empty <root> — 0 iff no split-time surface under <root> reads as edited (E gating).
edited_is_empty() { [ -z "$(edited_since_split "$1")" ]; }
# check_proof <root> — E core (no gating): the assembly matches the fixture's original row.
check_proof() {
  bash "$ASM" "$1/$IDX" "$TMP/proof.$$" 2>/dev/null || { echo "    $IDX does not assemble"; return 1; }
  proof_matches "$TMP/proof.$$" && return 0
  echo "    assembled $IDX differs from the pre-split original"; return 1
}

echo "== A. the index assembles =="
if out="$(check_assembles "$PLUGIN")"; then
  ok "A: $IDX assembles ($(wc -l < "$TMP/asm.$$" | tr -d ' ') lines from the index + $(bash "$ASM" --files "$PLUGIN/$IDX" | wc -l | tr -d ' ') split files)"
else no "A:"; printf '%s\n' "$out"; fi

echo "== B. index entries mirror each split file's headings =="
if out="$(check_entries "$PLUGIN")"; then ok "B: every split block holds one heading + See entry per heading of its file"
else no "B: index entries drifted:"; printf '%s\n' "$out"; fi

echo "== C. no orphan split file; every block names the split directory (AC4) =="
if out="$(check_orphans "$PLUGIN")"; then ok "C: every $SDIR/*.md is named by exactly one split block"
else no "C:"; printf '%s\n' "$out"; fi
if out="$(check_under "$PLUGIN")"; then ok "C2: every split block names a file under $SDIR/"
else no "C2:"; printf '%s\n' "$out"; fi
if git -C "$REPO" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  nag="$(git -C "$REPO" ls-files -- 'loomwright/agents/*.md' | wc -l | tr -d ' ')"
  ndir="$(ls "$PLUGIN"/agents/*.md 2>/dev/null | wc -l | tr -d ' ')"
  [ "$nag" = "$ndir" ] && [ "$ndir" -gt 0 ] && ok "C2: agents/ holds only tracked agent files ($ndir) — the split added none" \
    || no "C2: agents/ has $ndir *.md on disk vs $nag tracked — a split file under agents/ would count as an agent"
else echo "  note: not a git work tree — the tracked agents/ count is skipped (the block-path check above still holds AC4)"; fi

echo "== D. every pre-split heading is still at the old path =="
if out="$(check_headings "$PLUGIN")"; then ok "D: index heading sequence == assembled heading sequence ($(wc -l < "$TMP/ih.$$" | tr -d ' ') headings, naive-toggle reading)"
else no "D:"; printf '%s\n' "$out"; fi

echo "== K. the index holds only the core (AC1) =="
if out="$(check_core "$PLUGIN")"; then ok "K: outside split blocks only Phase 1, 2, 2.7 and 7; frontmatter, shared prefix and LAUNCH_PAD_RESULT kept"
else no "K:"; printf '%s\n' "$out"; fi

echo "== F. the read table names every split file, in documented order =="
if out="$(check_readtable "$PLUGIN")"; then ok "F: the index-only read table Reads all $(wc -l < "$TMP/rt-want.$$" | tr -d ' ') split files under the install root, in block order"
else no "F:"; printf '%s\n' "$out"; fi

echo "== F2. the command's Section files note Reads every split file, with its phase =="
if out="$(check_cmdnote "$PLUGIN")"; then ok "F2: $CMD's Section files note Reads under the install root and names all $(wc -l < "$TMP/cn-want.$$" | tr -d ' ') split files with their phase, in block order"
else no "F2:"; printf '%s\n' "$out"; fi

echo "== G. rare-branch needles live only in their split file (AC5) =="
if out="$(check_needles "$PLUGIN")"; then ok "G: 'FAIL (attempt < 3)' only in plan-review.md, '- decision: pending-coordinator' only in refine-save.md"
else no "G:"; printf '%s\n' "$out"; fi

echo "== E. move-only: the assembly is the pre-split file, byte for byte =="
e_ran=0
if ! printf 'x' | sha256 >/dev/null 2>&1; then
  no "E: no sha256 tool (shasum / sha256sum) — the move-only proof cannot run (never read as clean)"
elif [ ! -s "$FIXTURE" ] || [ -z "$(awk -F '\t' '$1 == "original"' "$FIXTURE")" ] || [ -z "$(awk -F '\t' '$1 == "split-time"' "$FIXTURE")" ]; then
  no "E: fixture missing or without original / split-time rows: $FIXTURE"
else
  edited="$(edited_since_split "$PLUGIN")"
  # retired: the work tree differs from the split, and (with git) only where HEAD differs too.
  retired=""
  if [ -n "$edited" ]; then
    if git -C "$REPO" rev-parse --verify -q HEAD >/dev/null 2>&1; then
      committed="$(edited_since_split "$PLUGIN" head)"; retired=1
      for e in $edited; do case " $committed " in *" $e "*) ;; *) retired="" ;; esac; done
      [ -n "$retired" ] || echo "  note: uncommitted edit to split surface(s):$edited — E runs until the edit is committed"
    else retired=1; fi
  fi
  if [ -n "$retired" ]; then
    echo "  SKIP: E move-only proof — split surface(s) edited by a commit since the launch-pad split:$edited (it proves the split commit only)"
  elif e_ran=1 && out="$(check_proof "$PLUGIN")"; then
    ok "E: assembled $IDX == its pre-split original (sha256, size and line count)"
  else
    no "E:"; printf '%s\n' "$out"
    git -C "$REPO" cat-file -e "$BASE:loomwright/$IDX" 2>/dev/null \
      && git -C "$REPO" show "$BASE:loomwright/$IDX" | diff - "$TMP/proof.$$" | sed -n '1,8s/^/      /p'
  fi
  if git -C "$REPO" cat-file -e "$BASE^{commit}" 2>/dev/null; then
    git -C "$REPO" show "$BASE:loomwright/$IDX" > "$TMP/base-orig"
    proof_matches "$TMP/base-orig" && ok "E: the fixture's original row equals git show ${BASE%"${BASE#???????}"}:loomwright/$IDX" \
      || no "E: the fixture's original row differs from git show ${BASE%"${BASE#???????}"}"
  else
    echo "  note: base ${BASE%"${BASE#???????}"} not in this clone — the fixture's original row is trusted as committed"
  fi
fi

echo "== M. mutation controls =="
# A scratch mirror of the split surfaces; it must pass every check before any mutant is judged.
M="$TMP/m/plug"
mirror() {
  rm -rf "$M"; mkdir -p "$M/.claude-plugin" "$M/agents" "$M/commands" "$M/$SDIR"
  printf '{}\n' > "$M/.claude-plugin/plugin.json"
  cp "$PLUGIN/$IDX" "$M/$IDX"; cp "$PLUGIN/$CMD" "$M/$CMD"; cp "$PLUGIN/$SDIR"/*.md "$M/$SDIR/"
}
mirror
base_ok=1
for c in check_assembles check_entries check_orphans check_under check_headings check_core check_readtable check_cmdnote check_needles; do
  "$c" "$M" >/dev/null || { base_ok=0; no "the unmutated mirror fails $c — mutation controls are inconclusive"; }
done
prove="$e_ran"
if [ "$prove" -eq 0 ]; then
  echo "  note: E did not run on this tree — the move-only mutation controls run only while the proof runs"
else check_proof "$M" >/dev/null || { base_ok=0; no "the unmutated mirror fails check_proof — E control inconclusive"; }; fi
# mut <label> <check> <file in mirror> <source> — gated (non-empty, differs); the check must reject it.
mut() {
  if [ -s "$3" ] && ! cmp -s "$3" "$4"; then
    "$2" "$M" >/dev/null && no "MUTATION CONTROL: $1 was ACCEPTED ($2)" || ok "MUTATION CONTROL: $1 is REJECTED ($2)"
  else no "could not build the mutant: $1 — control inconclusive"; fi
  mirror
}
if [ "$base_ok" -eq 1 ]; then
  RS='See [../skills/supervisor-readiness/launch-pad/refine-save.md]'
  awk -v s="$RS" 'index($0, s) != 1' "$PLUGIN/$IDX" > "$M/$IDX"
  mut "the refine-save.md entry's See line deleted" check_entries "$M/$IDX" "$PLUGIN/$IDX"
  awk '$0 == "<!-- split:end ../skills/supervisor-readiness/launch-pad/feasibility.md -->" {next} {print}' "$PLUGIN/$IDX" > "$M/$IDX"
  mut "the feasibility.md split:end marker deleted (unclosed block)" check_assembles "$M/$IDX" "$PLUGIN/$IDX"
  awk '$0 == "<!-- index-only:begin -->" {s = 1} $0 == "<!-- index-only:end -->" {s = 0} s {gsub(/launch-pad\/plan-review\.md/, "")} {print}' "$PLUGIN/$IDX" > "$M/$IDX"
  mut "the read-table row's launch-pad/plan-review.md deleted" check_readtable "$M/$IDX" "$PLUGIN/$IDX"
  awk '{gsub(/, Phase 6 `refine-save\.md`/, "")} {print}' "$PLUGIN/$CMD" > "$M/$CMD"
  mut "', Phase 6 refine-save.md' deleted from the command's Section files note" check_cmdnote "$M/$CMD" "$PLUGIN/$CMD"
  awk '/^> \*\*Section files:\*\* / {gsub(/`Read\([^)]*\)`/, "the section file")} {print}' "$PLUGIN/$CMD" > "$M/$CMD"
  mut "the Read(...) instruction deleted from the command's Section files note" check_cmdnote "$M/$CMD" "$PLUGIN/$CMD"
  awk '$0 == "#### Provides / Requires / External Requires / Lanes Schema" {next} {print}' "$PLUGIN/$IDX" > "$M/$IDX"
  mut "the index's decompose.md entry heading deleted" check_headings "$M/$IDX" "$PLUGIN/$IDX"
  awk '!d && /^<!-- split:begin .*decompose\.md -->$/ {print "### Phase 4: DECOMPOSE (kept in the index)"; print ""; d = 1} {print}' "$PLUGIN/$IDX" > "$M/$IDX"
  mut "a moved phase heading outside its split block" check_core "$M/$IDX" "$PLUGIN/$IDX"
  printf '### Orphan\n\nunreferenced.\n' > "$M/$SDIR/orphan.md"
  mut "an unreferenced launch-pad/orphan.md" check_orphans "$M/$SDIR/orphan.md" /dev/null
  cp "$PLUGIN/$SDIR/analyze.md" "$M/skills/supervisor-readiness/analyze.md"
  sed -E 's#^<!-- split:(begin|end) \.\./skills/supervisor-readiness/launch-pad/analyze\.md -->$#<!-- split:\1 ../skills/supervisor-readiness/analyze.md -->#' \
    "$PLUGIN/$IDX" > "$M/$IDX"
  mut "the analyze.md block pointed at a copy outside launch-pad/" check_under "$M/$IDX" "$PLUGIN/$IDX"
  awk '{gsub(/- decision: pending-coordinator/, "")} {print}' "$PLUGIN/$SDIR/refine-save.md" > "$M/$SDIR/refine-save.md"
  mut "'- decision: pending-coordinator' deleted from refine-save.md" check_needles "$M/$SDIR/refine-save.md" "$PLUGIN/$SDIR/refine-save.md"
  if [ "$prove" -eq 1 ]; then
    sed 's/^\*\*Purpose:\*\* Estimate which files will be modified or created\.$/**Purpose:** Estimate the files to modify or create./' \
      "$PLUGIN/$SDIR/analyze.md" > "$M/$SDIR/analyze.md"
    mut "analyze.md's Purpose line reworded" check_proof "$M/$SDIR/analyze.md" "$PLUGIN/$SDIR/analyze.md"
    # E gating: an index-only edit leaves every surface at its split-time hash; any other edit does not.
    awk '{print} !d && $0 == "<!-- index-only:begin -->" {print "M index-only note."; d = 1}' "$PLUGIN/$IDX" > "$M/$IDX"
    if [ -s "$M/$IDX" ] && ! cmp -s "$M/$IDX" "$PLUGIN/$IDX"; then
      [ -z "$(edited_since_split "$M")" ] && ok "MUTATION CONTROL: an index-only edit keeps the index at its split-time hash (E gating)" \
        || no "MUTATION CONTROL: an index-only edit changed the index's split-time hash (E gating)"
    else no "could not build the index-only mutant — E gating control inconclusive"; fi
    mirror
    awk '{print} !d && $0 == "<!-- index-only:end -->" {print "M text outside index-only."; d = 1}' "$PLUGIN/$IDX" > "$M/$IDX"
    mut "text added outside index-only blocks" edited_is_empty "$M/$IDX" "$PLUGIN/$IDX"
  fi
fi

echo
echo "test-launch-pad-split: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
