#!/usr/bin/env bash
# test-non-interactive-gates-seam.sh — static seam test for the question gates' CAN'T-ASK branches
# (agnostic-phase1/04): every gate that may run where nobody can answer — a `--non-interactive` run,
# or a spawned subagent (the host removes the ask tool from every subagent's tool set) — must fail
# CLOSED with a NAMED status string instead of hanging or improvising.
#
# Every surface here is MARKDOWN — prompt text an agent executes — so there is nothing to run; a
# grep is the only thing that can hold the wiring. Modelled on test-brief-conformance-seam.sh:
# ok()/no() helpers DEFINED here, a "RESULT: N passed, M failed" tail, exit 1 on any failure, paths
# from $BASH_SOURCE so it runs from any CWD under ci.yml's `loomwright/scripts/test-*.sh` glob.
# Static only: no gh, no network. bash 3.2 / BSD userland safe.
#
# Asserts (Product Owner + /automate prompt intake):
#   (a) agents/product-owner.md carries the can't-ask branch line INSIDE the Context Setup step 4
#       soft gate, and the line names: the `--non-interactive` flag, the subagent case, that the
#       TTY probe is never the sole signal, that nothing is persisted, and the machine-readable
#       `po_gate: needs_owner (<n> flags)` line.
#   (b) commands/product-owner.md (which embeds a copy of the agent) carries the SAME branch line,
#       byte-for-byte, also inside its soft gate — the agent<->command mirror.
#   (c) `po_gate: needs_owner` appears in both PO files (the requirement's literal grep).
#   (d) /product-owner's `## Parameters` documents `--non-interactive` with the needs_owner outcome.
#   (e) skills/automate-loop/SKILL.md §2 `### Prompt source` subsection names `needs_owner` and
#       passes `--non-interactive` to /product-owner.
#   (f) commands/automate.md's `"<prompt>"` and `--non-interactive-fallback` parameter rows each
#       reference `needs_owner`.
#   (g) every other gate in docs/ARCHITECTURE_CONTRACTS.md §"Question-gate inventory" reachable in a
#       non-interactive / subagent / headless context names its can't-ask status (Launch Pad + its
#       agent<->command rule mirror, Supervisor, supervisor-config, autonomous-loop, automate-loop);
#       the inventory sits right before ## Failure Escalation Summary and no row's NEW
#       behaviour cell (the LAST cell) contains "undefined" (case-insensitive substring).
#       Launch Pad's per-gate statuses and Supervisor's adjudication status are matched INSIDE their
#       gate's own section (heading → next heading of the same or higher level), not file-wide, so
#       deleting one gate's branch cannot hide behind the Critical Rules summary or the flag table.
#       The RESUME gate names `resume_requires_flag_non_interactive` (skill, command, inventory) and
#       the withdrawn auto-continue status `resume_continued_non_interactive` appears on no surface;
#       the AUT-EXISTING gate names `existing_work_non_interactive` (intake.md, the command's
#       `"<prompt>"` row, its inventory row);
#       Launch Pad also names `save_requires_flag_non_interactive` (no flag ⇒ no save), so the
#       flag must be DELIVERED: autonomous-loop PLAN forwards `--non-interactive` to the inlined
#       Launch Pad only under `--non-interactive-fallback`, separate from the /supervisor forward set
#       (whose EXECUTE step 1 table is the complete set — pinned by its row, never by a count), and
#       commands/autonomous.md (forward-set note, flag row, flow diagram) says so.
#   (h) re-check: subtask 1's PO / automate strings still resolve.
#   (r) no unapproved rubric: autonomous-loop PLAN step 2 requests rubric auto-authoring only when
#       `--non-interactive-fallback` was NOT passed (the run then ends at `no_rubric_in_non_interactive`
#       and step 7 freezes nothing); Launch Pad Phase 5 step 7, its Can't-ask rule (agent + command
#       mirror) and the inventory say so. Each predicate was checked red on the pre-fix files. The
#       multi-iteration-only PLAN text (auto-authoring, freeze) lives in
#       skills/autonomous-loop/multi-iteration.md's `## PLAN — multi-iteration additions` (automate-speed/13).
#   (p) /automate prompt intake: any `po_gate: needs_owner` line prints
#       `automate: po_needs_owner_non_interactive (<n> flags)`, writes no run file and is never recorded
#       `## Status: done` (intake.md §"Prompt source", both command rows, invariants.md, the inventory's
#       PO row); PO gets `--non-interactive` on the flag OR an absent ask tool; a file that appeared
#       anyway is never enqueued; the interactive 0-files bullet is byte-unchanged; §12's `/loop` driver
#       does not re-tick the stop.
#   (q) `AUT-QUEUE`'s can't-ask branch: §"`--limit N`" and the §2 intro name both triggers, the
#       `queue-confirm --cant-ask` call and its ONE `skipped AUT-QUEUE: cannot ask (<reason>), …` line
#       (byte-equal to the helper's own output); helpers.md and the command row say so; the inventory
#       has an `AUT-QUEUE` row; the print-mode probe fixture parses and the inventory cites it, its HP
#       "no ask tool" claim following the fixture's recorded runs.
#   (m3) MUTATION CONTROLS for (p)/(q): each predicate goes red on its COPY mutant (gated non-empty +
#       differs).
#   (m) MUTATION CONTROL: delete the can't-ask branch line from a COPY of agents/product-owner.md;
#       gate the mutant on non-empty + differs-from-original; the (a) predicate MUST fail on it.
#       Without this, (a) could be green while asserting nothing.
#   (m2) MUTATION CONTROL: delete the Phase 2.5 NO-GO can't-ask branch from a COPY of
#       agents/launch-pad.md (gated non-empty + differs); the section-scoped NO-GO predicate MUST fail
#       on it, although the file still names `no_go_non_interactive` in its Critical Rules and table.
#
# EXTENDING: further gates append their own section ABOVE the `---- (m)` block using
# `gate_has_status <label> <file> <status-string>` (one named status per gate) — keep each gate's
# predicate a silent function if it also gets a mutation control.
#
# EXPLICIT LIMIT: this pins the WIRING (the branch text exists, sits where the gate is, names its
# status). It cannot prove an agent takes the branch — that is prompt behaviour, observable only in a
# real non-interactive or subagent run. No PO fixture-level test exists (the PO flow has no harness);
# this suite is seam-only for it.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$HERE/.." && pwd)"

PO_AGENT="$PLUGIN_ROOT/agents/product-owner.md"
PO_CMD="$PLUGIN_ROOT/commands/product-owner.md"
# The automate-loop skill is a split index (parallel-automate/22): read its documented-order assembly
# (index segments + split files); a failed assembly leaves no file, so the surface check below fails.
AUTO_D="$(mktemp -d)"; trap 'rm -rf "$AUTO_D" 2>/dev/null' EXIT
AUTO_SKILL="$AUTO_D/SKILL.md"
bash "$HERE/fixtures/automate-loop-split/assemble.sh" "$PLUGIN_ROOT/skills/automate-loop/SKILL.md" "$AUTO_SKILL"
AUTO_CMD="$PLUGIN_ROOT/commands/automate.md"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

for f in "$PO_AGENT" "$PO_CMD" "$AUTO_SKILL" "$AUTO_CMD"; do
  [ -f "$f" ] || no "MISSING surface: $f"
done
if [ "$fail" -ne 0 ]; then
  echo
  echo "RESULT: $pass passed, $fail failed"
  exit 1
fi

# gate_has_status <label> <file> <status-string> — the generic per-gate assertion: the gate's file
# names its fail-closed status string (fixed-string match).
gate_has_status() {
  if grep -qF -- "$3" "$2"; then
    ok "$1 names its can't-ask status \`$3\`"
  else
    no "$1 does not name its can't-ask status \`$3\` ($2)"
  fi
}

# po_branch_line <file> — prints the PO can't-ask branch line found INSIDE the soft gate (from the
# `**Soft gate with user confirmation` line up to Context Setup step 5 `**Load Product Context**`);
# empty when absent. Silent: used on the real files AND the mutant.
po_branch_line() {
  awk '
    { t = $0; sub(/^[[:space:]]+/, "", t) }
    index(t, "**Soft gate with user confirmation") == 1 { in_gate = 1; next }
    in_gate && index(t, "**Load Product Context**") > 0 { in_gate = 0 }
    in_gate && index(t, "**Can'\''t-ask branch") == 1 { print t; exit }
  ' "$1"
}

# po_branch_ok <file> — exit 0 iff the soft gate carries a can't-ask branch line naming every
# required element. Silent (no ok/no side effects) so the mutation control can reuse it.
po_branch_ok() {
  line="$(po_branch_line "$1")"
  [ -n "$line" ] || return 1
  case "$line" in *'`--non-interactive`'*) ;; *) return 1 ;; esac
  case "$line" in *'subagent'*'the ask tool is absent'*) ;; *) return 1 ;; esac
  case "$line" in *'never from a stdin-TTY probe alone'*) ;; *) return 1 ;; esac
  case "$line" in *'create no Beads tasks and persist no requirements file'*) ;; *) return 1 ;; esac
  case "$line" in *'`po_gate: needs_owner (<n> flags)`'*) ;; *) return 1 ;; esac
  return 0
}

# section_body <file> <heading-prefix> — prints the lines of the `### ` subsection whose heading
# starts with <heading-prefix>, up to the next `### ` / `## ` heading.
section_body() {
  awk -v h="$2" '
    index($0, h) == 1 { in_sec = 1; next }
    in_sec && (/^### / || /^## /) { in_sec = 0 }
    in_sec { print }
  ' "$1"
}

# heading_section <file> <heading-prefix> — prints the lines after the first heading line starting
# with <heading-prefix>, up to the next heading of the SAME OR HIGHER level (fewer-or-equal `#`).
# Silent: used on the real files AND the mutants.
heading_section() {
  awk -v h="$2" '
    function level(line,   n) { n = 0; while (substr(line, n + 1, 1) == "#") n++; return n }
    !in_sec && index($0, h) == 1 { in_sec = 1; lvl = level($0); next }
    in_sec && /^#+ / && level($0) <= lvl { exit }
    in_sec { print }
  ' "$1"
}

# section_names <file> <heading-prefix> <status> — exit 0 iff the gate's own section names <status>.
# Captured text + case (no `| grep -q` under pipefail).
section_names() {
  body="$(heading_section "$1" "$2")"
  [ -n "$body" ] || return 1
  case "$body" in *"$3"*) return 0 ;; esac
  return 1
}

# section_has_status <label> <file> <heading-prefix> <status> — reporting wrapper.
section_has_status() {
  if section_names "$2" "$3" "$4"; then
    ok "$1 names its can't-ask status \`$4\` inside its own section ($3)"
  else
    no "$1 does not name its can't-ask status \`$4\` inside its own section ($3 in $2)"
  fi
}

# ---- (a) PO agent: the can't-ask branch inside the soft gate -------------------------------------
if po_branch_ok "$PO_AGENT"; then
  ok "(a) agents/product-owner.md soft gate carries the full can't-ask branch"
else
  no "(a) agents/product-owner.md soft gate lacks the can't-ask branch (or it misses a required element: --non-interactive / subagent + absent ask tool / TTY-not-alone / persist nothing / po_gate line)"
fi

# ---- (b) agent<->command mirror: same branch text, same place ------------------------------------
if po_branch_ok "$PO_CMD"; then
  ok "(b) commands/product-owner.md soft gate carries the full can't-ask branch"
else
  no "(b) commands/product-owner.md soft gate lacks the can't-ask branch"
fi
agent_line="$(po_branch_line "$PO_AGENT")"
cmd_line="$(po_branch_line "$PO_CMD")"
if [ -n "$agent_line" ] && [ "$agent_line" = "$cmd_line" ]; then
  ok "(b) the branch line is byte-identical in agent and command (mirror)"
else
  no "(b) the branch line differs between agents/product-owner.md and commands/product-owner.md (mirror drift)"
fi

# ---- (c) the requirement's literal grep -----------------------------------------------------------
gate_has_status "(c) agents/product-owner.md" "$PO_AGENT" 'po_gate: needs_owner'
gate_has_status "(c) commands/product-owner.md" "$PO_CMD" 'po_gate: needs_owner'

# ---- (d) /product-owner ## Parameters documents --non-interactive --------------------------------
params="$(awk '
  /^## Parameters/ { in_sec = 1; next }
  in_sec && /^## / { in_sec = 0 }
  in_sec { print }
' "$PO_CMD")"
ni_param="$(printf '%s\n' "$params" | grep -F -- '**--non-interactive**' | head -1 || true)"
case "$ni_param" in
  *'po_gate: needs_owner'*) ok "(d) ## Parameters documents --non-interactive with the needs_owner outcome" ;;
  '') no "(d) ## Parameters does not document --non-interactive" ;;
  *) no "(d) ## Parameters --non-interactive entry does not name po_gate: needs_owner" ;;
esac

# ---- (e) automate-loop §2 Prompt source ----------------------------------------------------------
prompt_src="$(section_body "$AUTO_SKILL" '### Prompt source')"
if [ -z "$prompt_src" ]; then
  no "(e) skills/automate-loop/SKILL.md has no '### Prompt source' subsection"
else
  case "$prompt_src" in
    *'needs_owner'*) ok "(e) §2 Prompt source names needs_owner" ;;
    *) no "(e) §2 Prompt source does not name needs_owner" ;;
  esac
  case "$prompt_src" in
    *'/product-owner "<prompt>" --non-interactive'*) ok "(e) §2 Prompt source passes --non-interactive to /product-owner" ;;
    *) no "(e) §2 Prompt source does not pass --non-interactive to /product-owner" ;;
  esac
fi

# ---- (f) commands/automate.md parameter rows -----------------------------------------------------
prompt_row="$(grep -E '^\| `"<prompt>"` \|' "$AUTO_CMD" | head -1 || true)"
case "$prompt_row" in
  *'needs_owner'*) ok "(f) commands/automate.md \"<prompt>\" row references needs_owner" ;;
  *) no "(f) commands/automate.md \"<prompt>\" row does not reference needs_owner" ;;
esac
nif_row="$(grep -E '^\| `--non-interactive-fallback` \|' "$AUTO_CMD" | head -1 || true)"
case "$nif_row" in
  *'needs_owner'*) ok "(f) commands/automate.md --non-interactive-fallback row references needs_owner" ;;
  *) no "(f) commands/automate.md --non-interactive-fallback row does not reference needs_owner" ;;
esac

# ---- (g) every other gate the inventory marks reachable in MN / SA / HP (subtask 2) -------------
# One assertion per changed gate: its file names its can't-ask status string.
# agents/launch-pad.md is a split index too (Phases 2.5-6 live in skills/supervisor-readiness/launch-pad/):
# read its documented-order assembly; a failed assembly leaves no file, so the surface check below fails.
LP_AGENT="$AUTO_D/launch-pad.md"
bash "$HERE/fixtures/automate-loop-split/assemble.sh" "$PLUGIN_ROOT/agents/launch-pad.md" "$LP_AGENT"
LP_CMD="$PLUGIN_ROOT/commands/launch-pad.md"
SV_AGENT="$PLUGIN_ROOT/agents/supervisor.md"
SV_CFG="$PLUGIN_ROOT/skills/supervisor-config/SKILL.md"
AL_SKILL="$PLUGIN_ROOT/skills/autonomous-loop/SKILL.md"
# The multi-iteration-only protocol (EVALUATE gates, rubric auto-authoring + freeze) moved here; Step 0
# loads it unless --single-iteration (automate-speed/13).
AL_MULTI="$PLUGIN_ROOT/skills/autonomous-loop/multi-iteration.md"
ARCH="$PLUGIN_ROOT/docs/ARCHITECTURE_CONTRACTS.md"
for f in "$LP_AGENT" "$LP_CMD" "$SV_AGENT" "$SV_CFG" "$AL_SKILL" "$AL_MULTI" "$ARCH"; do
  [ -f "$f" ] || no "MISSING surface: $f"
done
LP_P2='### Phase 2: DISCOVER'; LP_P25='### Phase 2.5: FEASIBILITY'
LP_P55='### Phase 5.5: PLAN REVIEW'; LP_P6='### Phase 6: REFINE & SAVE'
section_has_status "(g) agents/launch-pad.md Phase 2 clarification" "$LP_AGENT" "$LP_P2" 'clarification_needed_non_interactive'
section_has_status "(g) agents/launch-pad.md Phase 2.5 NO-GO" "$LP_AGENT" "$LP_P25" 'no_go_non_interactive'
section_has_status "(g) agents/launch-pad.md Phase 5.5 NEEDS_HUMAN" "$LP_AGENT" "$LP_P55" 'needs_human_non_interactive'
for s in needs_human_non_interactive saved_on_pass_non_interactive save_requires_flag_non_interactive \
         plan_review_fail_non_interactive memory_candidates_deferred_non_interactive; do
  section_has_status "(g) agents/launch-pad.md Phase 6" "$LP_AGENT" "$LP_P6" "$s"
done
# agent<->command mirror: the Can't-ask rule bullet is byte-identical in both Launch Pad files.
lp_rule() { grep -F -- "- **Can't-ask rule:**" "$1" | head -1; }
lp_a="$(lp_rule "$LP_AGENT")"; lp_c="$(lp_rule "$LP_CMD")"
if [ -n "$lp_a" ] && [ "$lp_a" = "$lp_c" ]; then
  ok "(g) Launch Pad Can't-ask rule is byte-identical in agent and command (mirror)"
else
  no "(g) Launch Pad Can't-ask rule missing or differs between agents/ and commands/launch-pad.md"
fi
case "$lp_a" in
  *'executing as a subagent'*'never from a stdin-TTY probe alone'*) ok "(g) Launch Pad rule keys on flag + subagent, not the TTY probe alone" ;;
  *) no "(g) Launch Pad rule does not name the subagent signal / TTY-not-alone" ;;
esac
section_has_status "(g) commands/launch-pad.md NO-GO" "$LP_CMD" "$LP_P25" 'no_go_non_interactive'
section_has_status "(g) agents/supervisor.md adjudication" "$SV_AGENT" '#### Adjudication Handling' 'adjudication_required_non_interactive'
for s in init_input_missing_non_interactive \
         preflight_overlap_detected gh_unavailable_non_interactive children_unsettled; do
  gate_has_status "(g) agents/supervisor.md" "$SV_AGENT" "$s"
done
gate_has_status "(g) skills/supervisor-config/SKILL.md INIT" "$SV_CFG" 'init_input_missing_non_interactive'
for s in non_interactive_without_fallback rubric_gate_closed_non_interactive no_rubric_in_non_interactive \
         review_heal_escalated_non_interactive launch_pad_cant_ask_non_interactive; do
  gate_has_status "(g) skills/autonomous-loop/SKILL.md" "$AL_SKILL" "$s"
done
# The gates themselves (PR-base verification, review-heal escalation, rubric gate, no-rubric gate) live
# in multi-iteration.md, so each names its can't-ask status there too.
for s in rubric_gate_closed_non_interactive no_rubric_in_non_interactive \
         review_heal_escalated_non_interactive pr_base_verify_skipped_non_interactive; do
  gate_has_status "(g) skills/autonomous-loop/multi-iteration.md" "$AL_MULTI" "$s"
done
for s in no_source_non_interactive resume_requires_flag_non_interactive resume_ambiguous; do
  gate_has_status "(g) skills/automate-loop/SKILL.md" "$AUTO_SKILL" "$s"
done
gate_has_status "(g) commands/automate.md bare row" "$AUTO_CMD" 'no_source_non_interactive'
gate_has_status "(g) commands/automate.md bare row" "$AUTO_CMD" 'resume_requires_flag_non_interactive'
gate_has_status "(g) ARCHITECTURE_CONTRACTS.md RESUME row" "$ARCH" 'resume_requires_flag_non_interactive'
# AUT-EXISTING (prompt intake found existing work): its can't-ask stop is named on the split file that
# runs it, the command's "<prompt>" row and the inventory row (read by name, not via the assembled index).
gate_has_status "(g) skills/automate-loop/intake.md Existing work" "$PLUGIN_ROOT/skills/automate-loop/intake.md" 'existing_work_non_interactive'
prompt_row_ex="$(grep -E '^\| `"<prompt>"` \|' "$AUTO_CMD" | head -1 || true)"
case "$prompt_row_ex" in
  *'existing_work_non_interactive'*) ok "(g) commands/automate.md \"<prompt>\" row names its can't-ask status \`existing_work_non_interactive\`" ;;
  *) no "(g) commands/automate.md \"<prompt>\" row does not name \`existing_work_non_interactive\`" ;;
esac
arch_ex_row="$(grep -F '(`AUT-EXISTING`, human-only)' "$ARCH" | head -1 || true)"
case "$arch_ex_row" in
  *'existing_work_non_interactive'*) ok "(g) ARCHITECTURE_CONTRACTS.md AUT-EXISTING row names its can't-ask status \`existing_work_non_interactive\`" ;;
  *) no "(g) ARCHITECTURE_CONTRACTS.md AUT-EXISTING row does not name \`existing_work_non_interactive\`" ;;
esac
# The withdrawn auto-continue branch (a can't-ask path that substituted for --resume) must not come
# back on any surface. Captured, not piped into grep -q (pipefail-safe).
auto_continue_hits="$(grep -rlF -- 'resume_continued_non_interactive' "$PLUGIN_ROOT/agents" "$PLUGIN_ROOT/commands" "$PLUGIN_ROOT/skills" "$PLUGIN_ROOT/docs" 2>/dev/null || true)"
if [ -z "$auto_continue_hits" ]; then
  ok "(g) no surface names the withdrawn auto-continue status resume_continued_non_interactive"
else
  no "(g) the withdrawn auto-continue status resume_continued_non_interactive is still named: $auto_continue_hits"
fi
# The Launch Pad can't-ask rule keys on a flag (inline on the main thread it is not a subagent), so
# the /autonomous PLAN step must actually DELIVER that flag — and only under --non-interactive-fallback.
# Captured, not piped into grep -q (pipefail-safe).
AUT_CMD="$PLUGIN_ROOT/commands/autonomous.md"
[ -f "$AUT_CMD" ] || no "MISSING surface: $AUT_CMD"
al_plan="$(awk '/^## PLAN/{p=1; next} p && /^## /{exit} p' "$AL_SKILL")"
lp_fwd="$(printf '%s\n' "$al_plan" | grep -F -- '**Launch Pad forward' | head -1 || true)"
case "$lp_fwd" in
  *'`--non-interactive-fallback` was passed at INIT'*'`<requirement_path> --source-requirement <requirement_path> --non-interactive`'*'exactly two forwards'*'an interactive run'*'without the second'*)
    ok "(g) autonomous-loop PLAN forwards --non-interactive to Launch Pad, only under --non-interactive-fallback" ;;
  '') no "(g) autonomous-loop PLAN has no Launch Pad forward (the Can't-ask rule's flag never reaches the inlined Launch Pad)" ;;
  *) no "(g) autonomous-loop PLAN Launch Pad forward misses the condition / the flag / the interactive-unchanged clause" ;;
esac
case "$lp_fwd" in
  *'does not touch the `/supervisor` forward set in EXECUTE step 1 (the table there is the complete set)'*)
    ok "(g) the Launch Pad forward is stated as separate from the /supervisor forward set (its EXECUTE step 1 table)" ;;
  *) no "(g) the Launch Pad forward no longer says it leaves the /supervisor forward set (the EXECUTE step 1 table) untouched" ;;
esac
# the /supervisor forward set is the EXECUTE step 1 table: pinned by its lead-in and its rows, never by a count (a
# count here would be a second copy of the table's length)
sv_set="$(grep -F -- '**Auto-forwarded flags (the complete `/supervisor` forward set):**' "$AL_SKILL" | head -1 || true)"
case "$sv_set" in
  *'the table below is the complete set'*'and no other flag'*) ok "(g) autonomous-loop EXECUTE step 1 names its table as the complete /supervisor forward set" ;;
  *) no "(g) autonomous-loop EXECUTE step 1 /supervisor forward-set line missing or changed" ;;
esac
al_exec="$(awk '/^## EXECUTE/{p=1; next} p && /^## /{exit} p' "$AL_SKILL")"
sv_rows="$(awk '/\*\*Auto-forwarded flags \(the complete `\/supervisor` forward set\):\*\*/{t=1; next} t && /^[[:space:]]*\|/{print; r=1; next} t && r{exit}' <<<"$al_exec" \
  | sed -n 's/^[[:space:]]*| `\([^`]*\)` |.*/\1/p' | grep -v '^Flag$' | tr '\n' '|')"
case "$sv_rows" in
  *'--cheap|'*'--max-tokens N|'*'--skip-test-guard|'*) ok "(g) the /supervisor forward-set table carries the --cheap, --max-tokens N and --skip-test-guard rows" ;;
  *) no "(g) the /supervisor forward-set table lost a row (--cheap / --max-tokens N / --skip-test-guard): '$sv_rows'" ;;
esac
case "$(printf '%s\n' "$al_exec" | grep -F -- '/supervisor job: <current_brief_path>' | head -1)" in
  *'[--skip-test-guard]'*) ok "(g) the EXECUTE step 1 /supervisor invocation template carries [--skip-test-guard]" ;;
  *) no "(g) the EXECUTE step 1 /supervisor invocation template does not carry [--skip-test-guard]" ;;
esac
cheap_note="$(grep -F -- '`--cheap` interaction note' "$AUT_CMD" | head -1 || true)"
case "$cheap_note" in
  *'**No other flag is forwarded to `/supervisor`.**'*'two forwards to Launch Pad'*'only when `--non-interactive-fallback` was passed at INIT'*)
    ok "(g) commands/autonomous.md forward-set note names the separate Launch Pad forward" ;;
  *) no "(g) commands/autonomous.md forward-set note does not name the separate Launch Pad forward" ;;
esac
case "$cheap_note" in
  *'is the complete set'*'`--skip-test-guard` (unconditional-when-present'*) ok "(g) commands/autonomous.md forward-set note points to the table as the complete set and names --skip-test-guard" ;;
  *) no "(g) commands/autonomous.md forward-set note does not point to the SKILL.md table or omits --skip-test-guard" ;;
esac
diagram_fwd="$(grep -F -- '▶ + --non-interactive under --non-interactive-fallback' "$AUT_CMD" | head -1 || true)"
if [ -n "$diagram_fwd" ]; then
  ok "(g) commands/autonomous.md flow diagram shows the PLAN-step Launch Pad forward"
else
  no "(g) commands/autonomous.md flow diagram does not show the PLAN-step Launch Pad forward"
fi
nif_aut_row="$(grep -E '^\| `--non-interactive-fallback` \|' "$AUT_CMD" | head -1 || true)"
case "$nif_aut_row" in
  *'separately to the inlined Launch Pad'*) ok "(g) commands/autonomous.md --non-interactive-fallback row names the Launch Pad forward" ;;
  *) no "(g) commands/autonomous.md --non-interactive-fallback row does not name the Launch Pad forward" ;;
esac
# The inventory section exists and sits immediately before ## Failure Escalation Summary.
prev_h2="$(awk '/^## /{ if ($0 == "## Failure Escalation Summary") { print last; exit } last = $0 }' "$ARCH")"
if [ "$prev_h2" = "## Question-gate inventory" ]; then
  ok "(g) ARCHITECTURE_CONTRACTS.md has ## Question-gate inventory right before ## Failure Escalation Summary"
else
  no "(g) ## Question-gate inventory missing or not immediately before ## Failure Escalation Summary (got: $prev_h2)"
fi
inv="$(awk '/^## Question-gate inventory/{p=1; next} p && /^## /{exit} p' "$ARCH")"
# inv_undefined_rows <text> — prints every table row whose LAST cell contains "undefined"
# (case-insensitive substring: catches 'undefined', 'undefined ' and 'undefined (TBD)'). Silent.
inv_undefined_rows() {
  printf '%s\n' "$1" | awk -F'|' '/^\|/ && NF > 2 { c = tolower($(NF-1)); if (index(c, "undefined") > 0) print }'
}
inv_undef="$(inv_undefined_rows "$inv")"
if [ -n "$inv_undef" ]; then
  no "(g) an inventory row's NEW can't-ask behaviour cell contains 'undefined': $inv_undef"
else
  ok "(g) no inventory row's new can't-ask behaviour cell contains 'undefined'"
fi
# (h) subtask 1's PO / automate strings still resolve after subtask 2's edits (re-check, not preservation).
gate_has_status "(h) re-check agents/product-owner.md" "$PO_AGENT" 'po_gate: needs_owner (<n> flags)'
gate_has_status "(h) re-check commands/product-owner.md" "$PO_CMD" 'po_gate: needs_owner (<n> flags)'
gate_has_status "(h) re-check skills/automate-loop/SKILL.md" "$AUTO_SKILL" 'needs_owner'
gate_has_status "(h) re-check commands/automate.md" "$AUTO_CMD" 'needs_owner'

# ---- (r) no unapproved rubric: auto-authoring is gated off under --non-interactive-fallback --------
# An auto-authored Outcomes Rubric's only approval is the human approve/edit at Launch Pad Phase 6;
# under the Launch Pad forward Phase 6 saves on PASS unattended, so the loop must not request one.
# Silent predicates over captured text (no `| grep -q` under pipefail), reused on 7a402cb copies.
al_rubric_gate_ok() {
  plan="$(awk '/^## PLAN/{p=1; next} p && /^## /{exit} p' "$1")"
  directive="$(printf '%s\n' "$plan" | grep -F -- '**Conditional auto-authoring directive' | head -1 || true)"
  case "$directive" in *'AND `--non-interactive-fallback` was NOT passed at INIT, the inlined directive ALSO'*) ;; *) return 1 ;; esac
  never="$(printf '%s\n' "$plan" | grep -F -- '**Never under `--non-interactive-fallback`:**' | head -1 || true)"
  case "$never" in *'requests NO authoring'*"step 7's freeze cannot fire"*'`status: done, status_reason: "no_rubric_in_non_interactive"`'*) ;; *) return 1 ;; esac
  freeze="$(printf '%s\n' "$plan" | grep -F -- '**Non-interactive no-op:**' | head -1 || true)"
  case "$freeze" in *'never freezes a rubric that no human approved'*) ;; *) return 1 ;; esac
  return 0
}
lp_rubric_gate_ok() {
  step7="$(grep -F -- '**Outcomes Rubric auto-authoring (guarded' "$1" | head -1 || true)"
  case "$step7" in *'**Never when this run cannot ask**'*'`no_rubric_in_non_interactive`'*) ;; *) return 1 ;; esac
  return 0
}
lp_rule_rubric_ok() {
  rule="$(grep -F -- "- **Can't-ask rule:**" "$1" | head -1 || true)"
  case "$rule" in *'no Outcomes Rubric is auto-authored when the run cannot ask'*) ;; *) return 1 ;; esac
  return 0
}
if al_rubric_gate_ok "$AL_MULTI"; then
  ok "(r) autonomous-loop PLAN step 2 requests no rubric authoring under --non-interactive-fallback (no-rubric outcome named; step 7 freeze skipped)"
else
  no "(r) autonomous-loop PLAN step 2/7 do not gate rubric auto-authoring off under --non-interactive-fallback"
fi
if lp_rubric_gate_ok "$LP_AGENT"; then
  ok "(r) agents/launch-pad.md Phase 5 step 7 authors no rubric when the run cannot ask"
else
  no "(r) agents/launch-pad.md Phase 5 step 7 still authors a rubric a can't-ask Phase 6 would save unapproved"
fi
if lp_rule_rubric_ok "$LP_AGENT" && lp_rule_rubric_ok "$LP_CMD"; then
  ok "(r) the Launch Pad Can't-ask rule (agent + command mirror) states no rubric is auto-authored"
else
  no "(r) the Launch Pad Can't-ask rule (agent or command) does not state that no rubric is auto-authored"
fi
inv_rubric="$(printf '%s\n' "$inv" | grep -F -- '| Launch Pad Outcomes Rubric auto-authoring' | head -1 || true)"
case "$inv_rubric" in
  *'no_rubric_in_non_interactive'*) ok "(r) the Question-gate inventory has the rubric auto-authoring row naming no_rubric_in_non_interactive" ;;
  *) no "(r) the Question-gate inventory has no rubric auto-authoring row naming no_rubric_in_non_interactive" ;;
esac

# ---- (p) /automate prompt intake: a PO needs_owner stop is a named stop, never a `done` run ------
# Silent predicates over captured text (no `| grep -q` under pipefail), reused on the (m3) mutants.
INTAKE="$PLUGIN_ROOT/skills/automate-loop/intake.md"
INV_MD="$PLUGIN_ROOT/skills/automate-loop/invariants.md"
HELPERS_MD="$PLUGIN_ROOT/skills/automate-loop/helpers.md"
PROBE="$HERE/fixtures/print-mode-ask-probe.json"
for f in "$INTAKE" "$INV_MD" "$HELPERS_MD"; do
  [ -f "$f" ] || no "MISSING surface: $f"
done
PO_STOP='automate: po_needs_owner_non_interactive (<n> flags)'
# po_owner_lines <file> — the `### Prompt source` lines that name needs_owner (the PO stop bullet)
po_owner_lines() { section_body "$1" '### Prompt source' | grep -F -- 'needs_owner' || true; }
# po_stop_ok <file> — A1/E1: the bullet prints the named stop line, writes no run file, names "any
# `needs_owner` line", and no needs_owner line still records the stop as `## Status: done`.
po_stop_ok() {
  pl="$(po_owner_lines "$1")"
  [ -n "$pl" ] || return 1
  case "$pl" in *"$PO_STOP"*) ;; *) return 1 ;; esac
  case "$pl" in *'creates no run file and enqueues nothing'*) ;; *) return 1 ;; esac
  case "$pl" in *'`<n>` copied from PO'*'never recomputed'*) ;; *) return 1 ;; esac
  case "$pl" in *'any `needs_owner` line'*) ;; *) return 1 ;; esac
  case "$pl" in *'## Status: done'*|*'same terminal shape'*) return 1 ;; esac
  return 0
}
# po_flag_ok <file> — A3: PO gets --non-interactive on BOTH can't-ask triggers; only an interactive run passes no flag
po_flag_ok() {
  pl="$(po_owner_lines "$1")"
  case "$pl" in *'`--non-interactive-fallback`, or the ask tool is absent'*'/product-owner "<prompt>" --non-interactive'*'only an interactive run passes no flag'*) return 0 ;; esac
  return 1
}
# po_anyway_ok <file> — A2: a file that appeared anyway is named in the report, never enqueued; PO never re-run flagless
po_anyway_ok() {
  pl="$(po_owner_lines "$1")"
  case "$pl" in *'never enqueue a file that appeared anyway (name it in the printed report)'*'never re-run PO without the flag'*) return 0 ;; esac
  return 1
}
ZERO_FILES='- **0 generated files ⇒ report + stop** (never wedge) — the run file records `## Status: done`, `remaining: 0` with a `## Progress` note that the prompt produced no items.'
# zero_files_ok <file> — E2: the interactive 0-files bullet is byte-unchanged (a whole line)
zero_files_ok() { grep -qxF -- "$ZERO_FILES" "$1"; }
if po_stop_ok "$INTAKE"; then ok "(p) A1/E1 §2 Prompt source: any needs_owner line prints \`$PO_STOP\`, no run file, never \`## Status: done\`"; else no "(p) A1/E1 §2 Prompt source does not name the PO stop line / no run file / any needs_owner line, or still records it as done"; fi
if po_flag_ok "$INTAKE"; then ok "(p) A3 §2 Prompt source passes --non-interactive to PO on the flag OR an absent ask tool"; else no "(p) A3 §2 Prompt source does not name both can't-ask triggers for PO's --non-interactive"; fi
if po_anyway_ok "$INTAKE"; then ok "(p) A2 a file that appeared anyway is named in the report and never enqueued; PO is never re-run without the flag"; else no "(p) A2 §2 Prompt source lost the appeared-anyway rule"; fi
if zero_files_ok "$INTAKE"; then ok "(p) E2 the interactive 0-generated-files bullet is byte-unchanged"; else no "(p) E2 the 0-generated-files bullet changed"; fi
# A1 on the other surfaces: both command rows, the invariants' effects list, the inventory's PO row
prompt_row_p="$(grep -E '^\| `"<prompt>"` \|' "$AUTO_CMD" | head -1 || true)"
nif_row_p="$(grep -E '^\| `--non-interactive-fallback` \|' "$AUTO_CMD" | head -1 || true)"
inv_po_row="$(printf '%s\n' "$inv" | grep -F -- '| Product Owner pre-persist soft gate |' | head -1 || true)"
inv_md_line="$(grep -F -- '`--non-interactive-fallback` also governs the engine' "$INV_MD" | head -1 || true)"
for pair in "commands/automate.md \"<prompt>\" row|$prompt_row_p" "commands/automate.md --non-interactive-fallback row|$nif_row_p" \
            "invariants.md --non-interactive-fallback effects|$inv_md_line" "ARCHITECTURE_CONTRACTS.md Product Owner row|$inv_po_row"; do
  lbl="${pair%%|*}"; txt="${pair#*|}"
  case "$txt" in
    *'po_needs_owner_non_interactive'*) ok "(p) A1 $lbl names \`po_needs_owner_non_interactive\`" ;;
    *) no "(p) A1 $lbl does not name \`po_needs_owner_non_interactive\`" ;;
  esac
  case "$txt" in
    *'like 0 generated files'*|*'same terminal shape'*|*'## Status: done'*) no "(p) A1 $lbl still describes the PO stop as a done run" ;;
    *) ok "(p) A1 $lbl no longer describes the PO stop as a done run" ;;
  esac
done
old_shape="$(grep -rlF -- 'the same terminal shape as 0 generated files' "$PLUGIN_ROOT/agents" "$PLUGIN_ROOT/commands" "$PLUGIN_ROOT/skills" "$PLUGIN_ROOT/docs" 2>/dev/null || true)"
if [ -z "$old_shape" ]; then ok "(p) A1 no surface says the PO stop has \"the same terminal shape as 0 generated files\""; else no "(p) A1 the old done-shaped PO stop wording is still on: $old_shape"; fi
# A4: the /loop driver must not re-tick a po_needs_owner_non_interactive stop
loop_drv="$(heading_section "$AUTO_SKILL" '### `/loop` driver')"
case "$loop_drv" in
  *'resume_requires_flag_non_interactive'*'resume_ambiguous'*'po_needs_owner_non_interactive'*'stops it the same way'*) ok "(p) A4 §12 /loop driver stops on po_needs_owner_non_interactive with the resume stops" ;;
  *) no "(p) A4 §12 /loop driver does not list po_needs_owner_non_interactive as a no-re-tick stop" ;;
esac

# ---- (q) /automate AUT-QUEUE: a can't-ask branch on the flag OR an absent ask tool ----------------
QC_SKIP='skip — cannot ask (<reason>), limit <limit> caps the run'
QC_PROG='skipped AUT-QUEUE: cannot ask (<reason>), limit <limit> caps the run'
# limit_cant_ask_ok <file> — A6: §"--limit N" names both triggers, the --cant-ask call, the helper line and
# the ONE Progress line, and that gate-auto.sh is not consulted; the old "no queue-confirm call" is gone
limit_cant_ask_ok() {
  lim="$(section_body "$1" '### `--limit N`')"
  cl="$(printf '%s\n' "$lim" | grep -F -- 'queue-confirm --cant-ask <reason>' | head -1 || true)"
  case "$cl" in *'`--non-interactive-fallback`, or the ask tool is absent'*) ;; *) return 1 ;; esac
  case "$cl" in *'`gate-auto.sh` is not consulted'*) ;; *) return 1 ;; esac
  case "$cl" in *"$QC_SKIP"*"ONE \`## Progress\` line \`$QC_PROG\`"*'capped by `--limit`'*) ;; *) return 1 ;; esac
  case "$lim" in *'no `queue-confirm` call'*|*'no new `## Progress` line'*) return 1 ;; esac
  return 0
}
if limit_cant_ask_ok "$INTAKE"; then ok "(q) A6 §2 --limit N: a run that cannot ask (flag or no ask tool) calls queue-confirm --cant-ask and appends ONE skipped AUT-QUEUE: cannot ask line"; else no "(q) A6 §2 --limit N does not wire the can't-ask queue-confirm call on both triggers (or still says no queue-confirm call)"; fi
intro2="$(awk '/^## §2/{p=1; next} p && /^### /{exit} p' "$INTAKE")"
case "$intro2" in
  *'`--non-interactive-fallback`, or the ask tool is absent'*'`queue-confirm --cant-ask`'*'one `## Progress` line records it'*) ok "(q) A6 the §2 intro names both triggers and the --cant-ask skip line" ;;
  *) no "(q) A6 the §2 intro does not name both can't-ask triggers and the recorded skip" ;;
esac
# the prose's Progress line is the helper's own text after `skip — `, byte for byte (Subtask 1's contract)
HELPER="$HERE/automate-helpers.sh"
qc_out="$(bash "$HELPER" queue-confirm --cant-ask no_ask_tool prompt 7 5 2>/dev/null || true)"
want_out="$(printf '%s' "$QC_SKIP" | sed 's/<reason>/no_ask_tool/; s/<limit>/5/')"
want_prog="$(printf '%s' "$QC_PROG" | sed 's/<reason>/no_ask_tool/; s/<limit>/5/')"
if [ "$qc_out" = "$want_out" ] && [ "skipped AUT-QUEUE: ${qc_out#skip — }" = "$want_prog" ]; then
  ok "(q) A6 the helper's --cant-ask line and intake.md's Progress line agree byte for byte"
else
  no "(q) A6 queue-confirm --cant-ask printed '$qc_out', which does not match intake.md's '$QC_SKIP' / '$QC_PROG'"
fi
qc_row="$(grep -E '^\| `queue-confirm` \|' "$HELPERS_MD" | head -1 || true)"
case "$qc_row" in
  *'[--cant-ask flag\|no_ask_tool]'*'it wins over `--cant-ask`'*"$QC_SKIP"*) ok "(q) A6 helpers.md queue-confirm row names --cant-ask, its line, and the lane skip winning" ;;
  *) no "(q) A6 helpers.md queue-confirm row does not name --cant-ask / its skip line / the lane skip winning" ;;
esac
case "$nif_row_p" in
  *'queue-confirm --cant-ask flag'*'skipped AUT-QUEUE: cannot ask (flag)'*'--cant-ask no_ask_tool'*) ok "(q) A6 commands/automate.md --non-interactive-fallback row names the --cant-ask skip and the no-ask-tool trigger" ;;
  *) no "(q) A6 commands/automate.md --non-interactive-fallback row does not name the --cant-ask skip on both triggers" ;;
esac
# aut_queue_row_ok <file> — the inventory's AUT-QUEUE row: contexts MI; MN; HP; never SA, and a last cell
# naming the skipped AUT-QUEUE: cannot ask line
aut_queue_row_ok() {
  inv_q="$(awk '/^## Question-gate inventory/{p=1; next} p && /^## /{exit} p' "$1")"
  row="$(printf '%s\n' "$inv_q" | grep -F -- '(`AUT-QUEUE`) |' | head -1 || true)"
  [ -n "$row" ] || return 1
  last="$(printf '%s\n' "$row" | awk -F'|' '{ print $(NF-1) }')"
  case "$last" in *'skipped AUT-QUEUE: cannot ask'*) ;; *) return 1 ;; esac
  case "$row" in *'| MI; MN'*'HP'*'never SA'*) return 0 ;; esac
  return 1
}
if aut_queue_row_ok "$ARCH"; then ok "(q) A6 the Question-gate inventory has an AUT-QUEUE row (MI; MN; HP; never SA) whose last cell names skipped AUT-QUEUE: cannot ask"; else no "(q) A6 the Question-gate inventory has no AUT-QUEUE row naming skipped AUT-QUEUE: cannot ask"; fi
# probe_fixture_ok <json> — C1: the print-mode probe parses and has a non-empty runs[], each with a host version
probe_fixture_ok() {
  python3 -I - "$1" >/dev/null 2>&1 <<'PY'
import json, re, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
r = d["runs"]
assert isinstance(r, list) and r
for x in r:
    assert re.match(r"^[0-9]+\.[0-9]+\.[0-9]+$", str(x["host"])) and isinstance(x["ask_tool_present"], bool)
assert d["_what"] and d["_how_to_reproduce"]
PY
}
if [ -f "$PROBE" ] && probe_fixture_ok "$PROBE"; then ok "(q) C1 print-mode-ask-probe.json parses with a non-empty runs[], each carrying a host version"; else no "(q) C1 print-mode-ask-probe.json is missing, unparsable, or has no run with a host version"; fi
case "$inv" in
  *'scripts/fixtures/print-mode-ask-probe.json'*) ok "(q) C1 the inventory's context paragraph cites the print-mode probe fixture" ;;
  *) no "(q) C1 the inventory does not cite scripts/fixtures/print-mode-ask-probe.json" ;;
esac
# the inventory's HP claim follows the fixture: "has no ask tool" only while every recorded run saw none
probe_any_present="$(python3 -I -c 'import json,sys; print(any(r["ask_tool_present"] for r in json.load(open(sys.argv[1]))["runs"]))' "$PROBE" 2>/dev/null || echo unreadable)"
case "$probe_any_present:$inv" in
  False:*'has no ask tool in its tool set'*) ok "(q) C1 the inventory's HP claim (no ask tool) matches every probe run" ;;
  True:*'has no ask tool in its tool set'*) no "(q) C1 a probe run saw the ask tool PRESENT but the inventory still says HP has none" ;;
  True:*) ok "(q) C1 a probe run saw the ask tool present and the inventory makes no absence claim" ;;
  *) no "(q) C1 the probe fixture's ask_tool_present could not be read, or the inventory's HP claim is missing ($probe_any_present)" ;;
esac

# ---- (m3) MUTATION CONTROLS for (p) / (q): each predicate must go RED on its mutant ---------------
M3_DIR="$(mktemp -d)"
trap 'rm -rf "$M3_DIR" "$AUTO_D" "${MUT_DIR:-}" 2>/dev/null' EXIT
# m3_check <label> <original> <mutant> <predicate> — the mutant is trusted only when non-empty and different
m3_check() {
  if [ -s "$3" ] && ! cmp -s "$2" "$3"; then
    if "$4" "$3"; then no "(m3) $1: the predicate PASSED against the mutant — it is vacuous"; else ok "(m3) $1: the predicate fails against the mutant (load-bearing)"; fi
  else
    no "(m3) $1: mutant invalid (empty, or identical to the original)"
  fi
}
m3_sub() {  # <file> <out> <line-needle> <from> <to> — replace <from> by <to> on the lines holding <line-needle>
  N="$3" F="$4" T="$5" awk 'BEGIN { n = ENVIRON["N"]; f = ENVIRON["F"]; t = ENVIRON["T"] }
    index($0, n) && (i = index($0, f)) { $0 = substr($0, 1, i - 1) t substr($0, i + length(f)) } { print }' "$1" > "$2"
}
m3_sub "$INTAKE" "$M3_DIR/m1a.md" 'needs_owner' "$PO_STOP" '## Status: done'
m3_check "M1a PO stop restored to ## Status: done" "$INTAKE" "$M3_DIR/m1a.md" po_stop_ok
m3_sub "$INTAKE" "$M3_DIR/m1b.md" 'queue-confirm --cant-ask <reason>' ", or the ask tool is absent from the coordinator's tool set" ''
m3_check "M1b ask-tool-absent trigger dropped from --limit N" "$INTAKE" "$M3_DIR/m1b.md" limit_cant_ask_ok
m3_sub "$INTAKE" "$M3_DIR/a3.md" 'needs_owner' ", or the ask tool is absent from the coordinator's tool set" ''
m3_check "A3 ask-tool-absent trigger dropped from the PO bullet" "$INTAKE" "$M3_DIR/a3.md" po_flag_ok
m3_sub "$INTAKE" "$M3_DIR/a2.md" 'needs_owner' 'never enqueue a file that appeared anyway' 'enqueue any file'
m3_check "A2 appeared-anyway rule deleted" "$INTAKE" "$M3_DIR/a2.md" po_anyway_ok
m3_sub "$INTAKE" "$M3_DIR/e2.md" '0 generated files' '(never wedge)' '(never stall)'
m3_check "E2 0-files bullet reworded" "$INTAKE" "$M3_DIR/e2.md" zero_files_ok
m3_sub "$ARCH" "$M3_DIR/arch.md" '(`AUT-QUEUE`) |' 'skipped AUT-QUEUE: cannot ask' 'skipped'
m3_check "inventory AUT-QUEUE row last cell loses skipped AUT-QUEUE: cannot ask" "$ARCH" "$M3_DIR/arch.md" aut_queue_row_ok
if [ -f "$PROBE" ]; then
  m3_sub "$PROBE" "$M3_DIR/probe.json" '"runs": [' '"runs": [' '"runs_": ['
  m3_check "probe fixture runs[] renamed" "$PROBE" "$M3_DIR/probe.json" probe_fixture_ok
fi

# ---- (further gates append their sections here, above the mutation control) ---------------------

# ---- (m) MUTATION CONTROL: (a) must go RED when the PO can't-ask branch is deleted ---------------
MUT_DIR="$(mktemp -d)"
trap 'rm -rf "$MUT_DIR" "$AUTO_D" "$M3_DIR" 2>/dev/null' EXIT
MUT="$MUT_DIR/product-owner.md"
grep -vF "**Can't-ask branch" "$PO_AGENT" > "$MUT"
if [ -s "$MUT" ] && ! cmp -s "$PO_AGENT" "$MUT"; then
  ok "(m) mutant is non-empty and differs from the original (a valid mutant)"
  if po_branch_ok "$MUT"; then
    no "(m) PO can't-ask assertion (a) PASSED against the mutant — the assertion is vacuous"
  else
    ok "(m) PO can't-ask assertion (a) fails against the mutant (the assertion is load-bearing)"
  fi
else
  no "(m) mutant invalid (empty, or identical to the original) — the mutation control cannot be trusted"
fi

# ---- (m2) MUTATION CONTROL: the scoped NO-GO predicate must go RED when that branch is deleted ---
MUT2="$MUT_DIR/launch-pad.md"
grep -vF "**Cannot ask** (Can't-ask rule) → no option is auto-picked" "$LP_AGENT" > "$MUT2"
if [ -s "$MUT2" ] && ! cmp -s "$LP_AGENT" "$MUT2"; then
  ok "(m2) Launch Pad mutant is non-empty and differs from the original (a valid mutant)"
  if section_names "$MUT2" "$LP_P25" 'no_go_non_interactive'; then
    no "(m2) scoped NO-GO assertion PASSED against the mutant — the section scoping is vacuous"
  else
    ok "(m2) scoped NO-GO assertion fails against the mutant (the section scoping is load-bearing)"
  fi
else
  no "(m2) Launch Pad mutant invalid (empty, or identical to the original) — the mutation control cannot be trusted"
fi

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
