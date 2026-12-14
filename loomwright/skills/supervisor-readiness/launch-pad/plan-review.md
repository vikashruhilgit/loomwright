### Phase 5.5: PLAN REVIEW (Mandatory Gate)

**Purpose:** Validate the assembled brief for gaps, correctness, and pattern alignment. This is a HARD GATE — PASS enables save; NEEDS_HUMAN enables save only with explicit user override; FAIL never enables save.

**Actions:**

1. Reuse the scratch file **as last written by Phase 5 step 9 MATERIALIZE** (do NOT re-assemble the brief here, so the reviewer sees exactly what Phase 6 will save). **On a retry, MATERIALIZE has already been re-run by the FAIL branch below, so this file holds the REVISED brief.** If the scratch file is missing, serialize the assembled brief from Phase 5 into a text block here as a fallback
1b. **Gate-parse check (mechanical, before every spawn):** for each id N in the Subtask Structure table, run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/verify-provides.sh" <scratch-file> N --parse-only` (the same parser the `outputs_verified` gate runs, no disk checks). Any `unverifiable` line, or `provides_count: 0` for a block that lists entries, is a contract anchor the gate cannot find — fix the anchor (Phase 4 authoring rules); a line carrying `parse_warnings` is a field the gate misreads — fix its quoting (escape an inner `"` as `\"`, or single-quote it). Then re-run MATERIALIZE, and re-check before spawning (a pre-spawn fix consumes no review attempt). Paste the final lines into the spawn prompt's `--- GATE PARSE ---` block — Plan Reviewer has no Bash and treats them as authoritative for Criterion 12
1c. **Fix floor (once, before the first spawn):** `FIX_FLOOR=$(bash "${CLAUDE_PLUGIN_ROOT}/scripts/fix-floor.sh" resolve --flag "<--fix-floor value, empty when absent>" --root .)` — the ONE severity threshold Phase 4.5 and `/review-pr` also fix by (flag > `.supervisor/config.json` `.fix_floor` > `MEDIUM`). Exit 2 ⇒ stop, save nothing: `status: aborted`, `summary: "fix_floor_invalid: <the script's stderr line>"`.
1d. **Review cap (mechanical, before every spawn):** `CAP=$(bash "${CLAUDE_PLUGIN_ROOT}/scripts/plan-review-cap.sh" next --spent <reviews spawned so far> [--last <the latest decision> --max-severity <its highest issue severity, NONE when it had none>] [--owner-resolved LP-RULE-OVR] [--owner-resolved LP-EXEC-ACC])` (one `--owner-resolved` per owner gate answered; both when Phase 6 actions 2a and 2b fired on the same review) is the ONE rule for whether another review may spawn; never count it in prose. `review N/3` ⇒ spawn attempt N. `confirm 4/3 owner_resolved=<gate>` ⇒ spawn the one **confirming review**: the review that used the last attempt returned NEEDS_HUMAN only for an owner decision (Criterion 17c `LP-RULE-OVR` answered `record-override` / `honor-rule`, or Criterion 14 `LP-EXEC-ACC` answered `approve-and-stamp` / `strip-cmd-bullets`), nothing BLOCKING/HIGH is open, and the owner has answered, so the edited brief gets one review instead of ending unsaved. `exhausted N/3` ⇒ spawn nothing and take the branch below for the latest decision at the cap (FAIL or NEEDS_HUMAN ⇒ action 4 `LP-FAIL`; PASS ⇒ save, any at-floor issue `deferred`). A confirming review is reported `(attempt 4/3, confirming)`; its result follows the attempt = 3 rules, and no input ever earns a fifth review. Exit 2 is a call error: fix the call, never read it as `review`.
2. Spawn Plan Reviewer as a subagent with brief text + CLAUDE.md context + the GATE PARSE lines + (when `source_requirement` is set) that file `Read` verbatim at spawn time into the `--- SOURCE REQUIREMENT ---` block — Plan Reviewer Criterion 22 maps the brief against it, and without it rates a brief that names a `Source requirement:` `skipped`
3. Parse PLAN_REVIEW_RESULT from reviewer output
4. Decision handling:
   - **PASS carrying an issue at the fix floor (attempt < 3):** an issue whose `fix-floor.sh meets "<severity>" "$FIX_FLOOR"` prints `fix` — excluding a `category: executable_acceptance` visibility finding, which no refine resolves — is refined exactly like a FAIL issue: fix it in the brief, re-run MATERIALIZE, re-spawn (consumes an attempt). No human is needed (the same author-side fix the FAIL branch makes), so this runs on both paths.
   - **PASS** (no issue at the floor, or attempt = 3): Proceed to Phase 6 (save enabled). An at-floor issue still open after the third review never blocks — it is listed in the Phase 5.5 table with Resolution `deferred` and save stays enabled; only BLOCKING/HIGH (FAIL) ever blocks save.
   - **FAIL (attempt < 3):** Fix issues identified in the review, re-assemble affected brief sections, re-spawn reviewer. A 17c issue is fixed only by revising the brief to honor the rule, never by writing a `Rule override:` line (Phase 6 action 2b). A Criterion 20 `pr_body_evidence` issue is fixed by rewriting that criterion in the evidence-file form its suggestion gives (the file added to the File Impact Map and the subtask's `lanes:`), never by deleting the criterion. A Criterion 22 `requirement_fit` issue is fixed by adding coverage for a `missing` requirement line, never by dropping the line; an `extra` unit (refined at the fix floor like this branch) is removed or linked to the requirement line it serves
   - **FAIL (attempt = 3):** Present all unresolved issues to user. Offer (`LP-FAIL`): "Refine offline" (exit, `status: blocked` — fix and start a new session) or "Discard". Do NOT save; the 3-spawn cap is never reset within a session.
   - **NEEDS_HUMAN:** Proceed to Phase 6, which branches on WHY: a Criterion 14 `executable_acceptance` escalation goes through action 2a (`LP-EXEC-ACC`: `approve-and-stamp` / `strip-cmd-bullets` / `discard`, interactive; auto-strip, non-interactive); a Criterion 17c house-rule conflict goes through action 2b (`LP-RULE-OVR`: `record-override` / `honor-rule` / `discard`; `rule_conflict_non_interactive` when it cannot ask); any other reason uses the generic `LP-NEEDHUMAN` "Override and save" / "Refine further" / "Discard" prompt (or aborts `needs_human_non_interactive` when non-interactive)

**Seat routing (`plan_reviewer`).** Before each Plan Reviewer spawn, run `resolve-routing.sh seat plan_reviewer` (from the install root's `scripts/`) and follow `docs/PROVIDER_ROUTING.md` §"Routed seat protocol", which owns the procedure: `PROVIDER=claude` runs the spawn contract below unchanged; any other provider runs `lens-run.sh --role plan_reviewer` and validates `result_text` with `validate-plan-review-result.py --raw`; a non-`ok` `lens_status` or a failed validation runs the Task spawn instead and logs `seat_routing plan_reviewer provider=<p> reason=<r>`. The routed prompt is the spawn contract's prompt (the brief and any SOURCE REQUIREMENT block ride in it) and the diff file is empty. A `strict` seat with an empty `PROVIDER` runs no reviewer and takes the generic NEEDS_HUMAN branch below, never a PASS. Everything after the parsed `PLAN_REVIEW_RESULT` is unchanged.

**Retry loop:**

```
attempt = 0
max_attempts = 3

loop:
  cap = plan-review-cap.sh next --spent attempt ...   # action 1d, before EVERY spawn
  if cap starts with "exhausted":
    → spawn nothing; take the exhausted path for the latest decision
      (refine-save.md: PASS ⇒ action 3 save, at-floor issues deferred;
       FAIL or NEEDS_HUMAN ⇒ action 4 LP-FAIL), and leave the loop
  # cap is "review N/3" or "confirm 4/3 owner_resolved=<gate>"
  attempt += 1
  result = spawn_plan_reviewer(brief, claude_md_context, source_requirement)

  if result.decision == PASS:
    at_floor = [i for i in result.issues if i.category != "executable_acceptance"
                and fix-floor.sh meets i.severity FIX_FLOOR == "fix"]
    if at_floor and attempt < max_attempts:
      → fix at_floor in the brief, RE-RUN Phase 5 step 9 MATERIALIZE, re-review (consumes an attempt), loop
    → proceed to Phase 6 (save enabled; any still-open at_floor issue is listed `deferred`, never blocks)

  if result.decision == NEEDS_HUMAN:
    if any(issue.category == "executable_acceptance" for issue in result.issues):
      # Phase 6 action 2a — ALWAYS resolved without a generic 3-option prompt.
      if non_interactive:
        → auto-strip flagged cmd:/bare bullets, record cmd_bullets_stripped_non_interactive=true
        → RE-RUN Phase 5 step 9 MATERIALIZE, re-review (consumes an attempt), loop
      else:
        → AskUserQuestion (header "LP-EXEC-ACC") quoting flagged bullets verbatim
        → options: "approve-and-stamp" | "strip-cmd-bullets" | "discard"
        → approve-and-stamp: write the Configuration stamp (exec-acceptance-hash.sh),
          RE-RUN MATERIALIZE, re-review (consumes an attempt; at the cap this owner
          answer earns the one confirming review, plan-review-cap.sh), loop
        → strip-cmd-bullets: remove flagged bullets, RE-RUN MATERIALIZE,
          re-review (consumes an attempt; at the cap this owner
          answer earns the one confirming review, plan-review-cap.sh), loop
        → discard: exit (status: discarded)
    elif any(issue.category == "rule_conformance" and issue.description.startswith("17c:")
             for issue in result.issues):
      # Phase 6 action 2b — the owner overrides the advisory rule or the brief honors it.
      if non_interactive:
        → abort: status: aborted, summary "rule_conflict_non_interactive: <ids>"
      → AskUserQuestion (header "LP-RULE-OVR") per flagged id: "record-override" | "honor-rule" | "discard"
      → record-override / honor-rule: edit the brief, RE-RUN MATERIALIZE,
        re-review (consumes an attempt), loop; at the cap, plan-review-cap.sh next
        --owner-resolved LP-RULE-OVR prints `confirm`: the one confirming review
    else:
      # Generic NEEDS_HUMAN (no executable_acceptance or 17c issue involved).
      if non_interactive:
        → abort: status: aborted, status_reason: "needs_human_non_interactive"
      → first Phase 6 action 1a (the LP-SCOPE ask, when scope-outside lists paths)
      → present issues to user via AskUserQuestion (header "LP-NEEDHUMAN")
      → options: "Override and save" | "Refine further" | "Discard"
      → if override: proceed to Phase 6 with user-acknowledged warnings
      → if refine: loop back to relevant phase, then re-review
        (re-review consumes an attempt; if attempt >= max_attempts the only
         remaining options are "Override and save" or "Discard" — no further spawns)
      → if discard: exit

  if result.decision == FAIL:
    if attempt >= max_attempts:
      → present all unresolved issues to user (header "LP-FAIL")
      → options: "Refine offline" (exit, status: blocked) | "Discard"
      → do NOT allow save to pending/ — FAIL never enables save,
        and the cap is never reset within a session
    else:
      → fix issues from reviewer feedback
      → re-assemble brief
      → RE-RUN Phase 5 step 9 MATERIALIZE  # never skip: action 1 reuses the scratch
        # file, so without it attempt 2 re-reviews the text attempt 1 rejected
      → loop
```

**Spawn contract:**

```
Task(
  description: "Plan Review: validate Supervisor-Ready Brief",
  prompt: "Review the following Supervisor-Ready Brief for quality, completeness, and correctness.

--- BRIEF START ---
{complete brief text from Phase 5}
--- BRIEF END ---

--- GATE PARSE ---
{one verify-provides.sh --parse-only JSON line per subtask id, from action 1b}
--- GATE PARSE END ---

--- APPLICABLE RULES ---
{applicable_rules verbatim, from Phase 3 action 0c — OMIT this whole block, both markers included, when applicable_rules is empty}
--- APPLICABLE RULES END ---

--- SOURCE REQUIREMENT ---
{the source_requirement file verbatim, from Phase 2 step 0 — OMIT this whole block, both markers included, when source_requirement is unset}
--- SOURCE REQUIREMENT END ---

Project CLAUDE.md context:
{relevant patterns, tech stack, directory structure — max 500 tokens}

Check every review criterion. Output a PLAN_REVIEW_RESULT block.",
  subagent_type: "loomwright:plan-reviewer"
)
```

**Output:** `launch-pad-phase.sh 5.5 <decision> (attempt N/3)`, then:
```markdown
**Reviewer decision:** {PASS | FAIL (attempt N/3) | NEEDS_HUMAN}
**Requirement fit:** {the reviewer's `requirement_fit`: fulfils | under | over | skipped}
**Issues found:** {count} ({blocking} blocking, {high} high, {medium} medium, {low} low)
**Attempts:** {N}/3

### Issues (if any)
| # | Severity | Section | Description | Resolution |
|---|----------|---------|-------------|------------|
| 1 | {sev} | {section} | {description} | {fixed | deferred | warning} |

### Requirement fit
{the reviewer's `### Requirement fit` table, verbatim — one row per requirement line and per brief unit}

**Result:** Proceeding to Phase 6 {save enabled | save disabled}
```
