### Phase 6: REFINE & SAVE (Interactive)

**Precondition:** Plan Review (Phase 5.5) must have passed — PASS enables save; NEEDS_HUMAN enables save only with explicit user override; FAIL never enables save.

**Purpose:** Let user review, refine, and save the brief.

**Actions:**

1. Present the assembled brief from Phase 5 with Plan Review status
1a. **Scope widening (`LP-SCOPE`, human-only), before the save question** (action 2's `LP-NEEDHUMAN`, action 3's `LP-SAVE` / `LP-SAVE-NOTE`; never on FAIL), only when Phase 2 step 0 recorded a `source_requirement`. A helper computes the list, never you: `bash "${CLAUDE_PLUGIN_ROOT}/scripts/automate-lanes.sh" scope-outside <source_requirement> <the scratch brief>`. It never lists a path the brief's `## Scope widening` already records, so re-entering this action asks only about new paths. Its first line:
   - `inside`, or `unknown` (the item declares no Touches and runs alone) ⇒ ask nothing.
   - `outside <n>` or `unreadable <n>` ⇒ ONE question, `header: "LP-SCOPE"`, listing every path it printed (for `unreadable`, say the item's Touches could not be read, so every brief path is listed), with exactly the options `Extend Touches` · `Revise plan` · `Stop`:
     - **`Extend Touches`** — write a `## Scope widening` section right after `## Acceptance Criteria` (or append to the one already there): one `- <path>` line per listed path, then `- accepted: LP-SCOPE <YYYY-MM-DD>`; re-run Phase 5 step 9 MATERIALIZE. The plan is unchanged, so the PASS stands. The save question that follows names none of these paths, not even as recorded: before you ask it, check its text, and if it contains a listed path or the words `Scope widening`, delete that sentence. A Plan Review issue whose only subject is one of them is dropped from that question and from `--max-severity`; every other issue keeps its effect, so a remaining issue or note still means `LP-SAVE-NOTE`.
     - **`Revise plan`** — revise the plan to stay inside Touches, re-run MATERIALIZE and Plan Review (consumes an attempt; an exhausted cap falls through to action 4); its result re-enters this action.
     - **`Stop`** — save nothing (`status: discarded`).
   - **In a `--parallel N > 1` lane** (`.supervisor/lane.json` exists and its `parallel` is above 1): ask nothing here, interactive or not, and the Cannot-ask branch below does not apply — write (or append to) the `## Scope widening` section with one `- <path>` line per listed path, then `- decision: pending-coordinator`, and go on to the save question as after `Extend Touches`. The coordinator's scope re-gate asks the owner once (`skills/automate-loop/lanes.md` step 8a).
   - A non-zero exit is a call error: fix the call; never read it as `inside`.
   - **Cannot ask** (Can't-ask rule), outside such a lane: save nothing, `status: aborted`, summary leading `scope_widening_non_interactive: <n> path(s) outside Touches`. The explicit flag does not change this: an unattended save never accepts a widening.
2. If Plan Review returned NEEDS_HUMAN, **first check whether the escalation is (at least in part) a Criterion 14 `executable_acceptance` issue** (`PLAN_REVIEW_RESULT.issues[].category == "executable_acceptance"` — the unstamped/stale `cmd:`/bare bullet gate). Action **2a** handles it on BOTH paths, in place of the generic prompt. A Criterion 17c house-rule conflict goes to action **2b** (after 2a when both fire). Otherwise (no `executable_acceptance` or 17c issue), use the generic 3-option `AskUserQuestion` with `header: "LP-NEEDHUMAN"` (no review attempt left ⇒ no "Refine further"):
   - **"Override and save"** — User acknowledges warnings and takes responsibility. Write brief to `.supervisor/jobs/pending/{date}-{slug}.md` with `## Plan Review: NEEDS_HUMAN (user override)` section
   - **"Refine further"** — Loop back to fix issues, **re-run Phase 5 step 9 MATERIALIZE** (rewrites the scratch file + rebuilds the digest from the revised text), then re-run Plan Review
   - **"Discard"** — Cancel without saving

   **Non-interactive fallback for the generic (non-`executable_acceptance`) NEEDS_HUMAN case:** when `--non-interactive`/`--non-interactive-fallback` is set, none of the three options can be safely auto-picked (silent override is unsafe; silent discard degrades the run) — abort instead of calling `AskUserQuestion`: `status: aborted, status_reason: "needs_human_non_interactive"`. Never for the executable_acceptance case (action 2a resolves it without a human).

2a. **Executable Acceptance `cmd:`/bare-bullet NEEDS_HUMAN (Criterion 14).** The flagged bullets are the `description` of the `executable_acceptance` issue that lists `cmd:`/bare bullets (verbatim; the LOW `verify:` and `unknown_kind` issues never trigger this action) — quote them exactly, never paraphrase them away.

   - **Interactive (no `--non-interactive`/`--non-interactive-fallback`):** use `AskUserQuestion` with `header: "LP-EXEC-ACC"`, quoting every flagged bullet verbatim in the question text, with exactly three options:
     - **`approve-and-stamp`** — compute the current stamp and write it into the brief's `## Configuration` section (append `- **Executable Acceptance Approved:** {stamp}` — create the `## Configuration` section if the brief has none), using `Edit`/`Write`:
       ```bash
       bash "${CLAUDE_PLUGIN_ROOT}/scripts/exec-acceptance-hash.sh" <scratch-brief-path>
       ```
       then **re-run Phase 5 step 9 MATERIALIZE** (rewrites the scratch file + digest from the now-stamped text) and **re-run Plan Review** (consumes an attempt from the shared 3-spawn cap). Proceed per the fresh result (a valid stamp makes Criterion 14 LOW/visibility-only, so this normally now PASSes).
     - **`strip-cmd-bullets`** — remove every flagged `cmd:`/bare bullet from the brief's `## Executable Acceptance` section (keep any `corpus-task:`/`rule:`/`verify:` bullets untouched, the `qa-executor:` alias included; an `unknown_kind` bullet is never flagged here, it never runs), **re-run Phase 5 step 9 MATERIALIZE**, then **re-run Plan Review** (consumes an attempt). Proceed per the fresh result.
     - **`discard`** — Cancel without saving (`status: discarded`).
   - **Non-interactive (`--non-interactive`/`--non-interactive-fallback` set):** never call `AskUserQuestion` and never proceed with an unreviewed executable brief — automatically strip every flagged `cmd:`/bare bullet from `## Executable Acceptance` (same removal as `strip-cmd-bullets` above; `corpus-task:`/`rule:`/`verify:`/`qa-executor:` bullets are untouched), **re-run Phase 5 step 9 MATERIALIZE**, then **re-run Plan Review** (consumes an attempt). Record `cmd_bullets_stripped_non_interactive = true` in session memory for Phase 7. Proceed per the fresh result (PASS, or NEEDS_HUMAN for unrelated reasons only — action 2's non-interactive fallback).
   - **Idempotency / cap exhaustion:** both branches consume an attempt from the shared 3-spawn Plan Review cap. If the cap is exhausted, fall through to the FAIL×3 handling (action 4) rather than looping again. `plan-review-cap.sh next` (Phase 5.5 action 1d) decides the cap, never a count here: after an owner `approve-and-stamp` / `strip-cmd-bullets` at the cap it prints `confirm` (the one confirming review, `--owner-resolved LP-EXEC-ACC`; when 2b also fires on this review, re-review once after both answers, passing both gates as 2b says); the non-interactive auto-strip is not an owner answer and never earns it.

2b. **House-rule override NEEDS_HUMAN (Criterion 17c).** Fires for each `category: "rule_conformance"` issue whose description starts `17c:` (an AC, design or scope line that contradicts an applicable advisory rule, with no owner override). Quote the issue's description verbatim.

   - **Interactive:** one `AskUserQuestion` per flagged rule id, `header: "LP-RULE-OVR"` (human-only, `docs/LANE_GATES.md`), naming the rule and the contradicting text, with exactly three options:
     - **`record-override`** — the answer's note is the owner's reason. Write `- Rule override: <id> — <the note, verbatim> (acknowledged by the owner: Launch Pad Phase 6, <YYYY-MM-DD>)` into the brief's `## Rule conflicts (open decisions)` section (create it after `## House Rules` if absent; set any pending conflict line for that id to `Owner's choice: override`). An empty note records nothing: ask again — the same `LP-RULE-OVR` question with the same three options, saying the reason goes in the note (the owner may still pick `honor-rule` or `discard`).
     - **`honor-rule`** — revise the contradicting AC, design or scope text so the brief honors the rule (set any pending line to `Owner's choice: honor the rule`).
     - **`discard`** — cancel without saving (`status: discarded`).
     After `record-override` or `honor-rule`, **re-run Phase 5 step 9 MATERIALIZE** and **re-run Plan Review** (consumes an attempt; an exhausted cap falls through to action 4, as in 2a). At the cap, the Phase 5.5 action 1d call `plan-review-cap.sh next --spent <n> --last NEEDS_HUMAN --owner-resolved LP-RULE-OVR --max-severity <that review's highest issue severity>` prints `confirm`: the owner's answer earns the one **confirming review**, so run it (the same edit may also fix that review's other at-floor issues). When action 2a also fired on this review (the owner answered `LP-EXEC-ACC` first, and one re-review follows both), pass both gates: `--owner-resolved LP-EXEC-ACC --owner-resolved LP-RULE-OVR`. Both earn ONE confirming review, never one each. Only `exhausted` falls through to action 4. Run that call before asking, and never tell the owner the plan cannot be re-reviewed when it prints `confirm`.
   - **Cannot ask** (Can't-ask rule): write no override and revise nothing; save nothing, `status: aborted`, summary leading `rule_conflict_non_interactive: <ids>`.
   - **Never author an override.** A `Rule override:` line reaches the brief only verbatim from the source requirement (Phase 5 action 6a (iii)) or from this action's owner answer, never from the FAIL or at-floor refine loop.

3. If Plan Review returned PASS: use `AskUserQuestion` with these exact labels — `header: "LP-SAVE"` when the PASS carries zero issues, `header: "LP-SAVE-NOTE"` (an `auto` gate by owner decision, asked whenever its auto answer escalates) when it carries any issue or note; never another header (gate catalog: `docs/LANE_GATES.md`, whose §"The `auto` tier" defines the helper below):
   - **Auto answer first — only when this run could ask** (never on the two Cannot-ask branches below, which keep their statuses unchanged). Write the File Impact Map's Modify and Create paths, one bare repo-relative path per line (drop each cell's backticks and its line count), to a scratch file, then run `gate-auto.sh decide <that header's code> --offered <label>… --max-severity <the PASS's highest issue severity, NONE when it has none> --risk-paths <scratch file>` (every `gate-auto.sh` call here is `bash "${CLAUDE_PLUGIN_ROOT}/scripts/gate-auto.sh" …`) — one `--offered` per label the ask would offer — plus `--runfile <the /automate run file>` when this Launch Pad runs inline inside an `/automate --inline-phases` run (an `/automate` phase session needs none: the helper resolves it from `$LOOMWRIGHT_PHASE_DIR`), and `--off` under `--no-auto-gates`. It prints one line:
     - `answer Save and exit` ⇒ ask nothing: run `gate-auto.sh record <the /automate run file passed to decide, else "-"> <code> "Save and exit" "<reason: the PASS's max severity, File Impact Map not high-risk>"` and take "Save and exit" below, the PASS's issues and notes carried exactly as an owner's "Save and exit" carries them.
     - `ask <trigger>` (or any other output) ⇒ `gate-auto.sh record <the /automate run file passed to decide, else "-"> <code> --escalated <trigger>`, then ask as below. A MEDIUM-or-higher issue escalates `severity`; a high-risk or unclassifiable path list escalates `high_risk`.
   - **"Save and exit"** — Write brief to `.supervisor/jobs/pending/{date}-{slug}.md`, output `/supervisor job: {path}` command
   - **"Refine further"** — Ask clarifying questions, update sections, **re-run Phase 5 step 9 MATERIALIZE**, then **re-run Plan Review before save** (consumes an attempt from the shared 3-spawn cap; the PASS is void once the brief is mutated)
   - **"Edit sections"** — User specifies what to change, update in-place, **re-run Phase 5 step 9 MATERIALIZE**, then **re-run Plan Review before save** (same rule: any post-PASS mutation voids the PASS and requires re-review; consumes an attempt from the shared cap). **Corner case:** if the PASS landed on the 3rd (final) spawn or on the confirming review (`plan-review-cap.sh next --last PASS` prints `exhausted`), no attempts remain — "Refine further"/"Edit sections" are not offered; only "Save and exit" (the unmutated PASSed brief) or "Discard"
   - **"Discard"** — Cancel without saving
   - **Cannot ask** (Can't-ask rule), **explicit `--non-interactive`/`--non-interactive-fallback` set:** "Save and exit" with the unmutated PASSed brief — never Refine/Edit (they need a human's content) — noted `saved_on_pass_non_interactive` in the Phase 6 output (the flag is the owner's opt-in to an unattended save, and the mandatory Plan Review passed).
   - **Cannot ask only because this is a subagent (no flag):** nothing stands in for the owner's go — save nothing, write nothing to `.supervisor/jobs/pending/`; `status: aborted, status_reason: "save_requires_flag_non_interactive"`, the PASSed scratch brief path in the output so the owner can re-run with the flag or interactively.
4. If Plan Review returned FAIL (after 3 attempts — the cap is exhausted), or the cap is exhausted after a NEEDS_HUMAN or a confirming review that did not PASS (`plan-review-cap.sh next` prints `exhausted`): use `AskUserQuestion` with `header: "LP-FAIL"` and 2 options. **FAIL never enables save**, and the 3-spawn cap is never reset within a session:
   - **"Refine offline"** — Exit without saving (`status: blocked`); the user fixes the issues and starts a new Launch Pad session
   - **"Discard"** — Cancel without saving (`status: discarded`)
   - **Cannot ask** (Can't-ask rule): `status: blocked, status_reason: "plan_review_fail_non_interactive"` (the Refine-offline outcome; nothing saved)
5. On save:
   - Create `.supervisor/jobs/pending/` directory if not exists:
     ```bash
     mkdir -p .supervisor/jobs/pending
     ```
   - Write brief file with naming convention: `{YYYY-MM-DD}-{slug}.md`
   - Confirm save with file path
6. Output the exact Supervisor command for a fresh-context session:
   ```
   /supervisor job: .supervisor/jobs/pending/{date}-{slug}.md
   ```
7. **Propose project-memory candidates (human-gated, optional):** if during ANALYZE you learned **durable, reusable, decision-changing** facts about *this codebase* that pass the Memory Core Principle asset test (`AGENT_GUIDELINES.md` §"Memory Core Principle") and are **not already** in `CLAUDE.md` or the project memory read in Phase 3, propose them via `AskUserQuestion` (`header: "LP-MEMORY"`) — e.g. *"📝 Remember for next time? — `<one-line fact>`"*, each individually acceptable/skippable. For every fact the user **explicitly approves**, write it:
   ```bash
   bash "${CLAUDE_PLUGIN_ROOT}/scripts/write-project-memory.sh" --fact "<approved fact>" --source "launch-pad:{slug}" --confirm
   ```
   **Never auto-write** — memory promotion is human-gated. **`--confirm` is required:** the committed store's sole writer is confirm-gated (`AGENT_GUIDELINES.md` §"Sole-writer confirm gates") and refuses without it; passing write-time validation is no substitute for the human's approval. Skip if nothing is memory-worthy or the user declines. Cannot ask (Can't-ask rule) ⇒ write nothing; list the candidates under `memory_candidates_deferred_non_interactive` in the output. (`{slug}` = the saved brief's basename without `.md`; Launch Pad runs at the repo root — the writer refuses a worktree CWD.)

**Save rules:**
- If environment has BLOCKERS from Phase 1: output fix instructions, don't offer save
- If Plan Review did not pass (FAIL after 3 attempts): don't offer save, only (`LP-FAIL`) "Refine offline" (exit, status: blocked) or "Discard"
- If Plan Review returned NEEDS_HUMAN for a non-`executable_acceptance` reason: offer (`LP-NEEDHUMAN`) "Override and save" (user takes responsibility), "Refine further", or "Discard" — non-interactively, abort with `status_reason: "needs_human_non_interactive"` instead (action 2)
- If Plan Review returned NEEDS_HUMAN for a Criterion 17c house-rule conflict (action 2b): offer (`LP-RULE-OVR`) `record-override` / `honor-rule` / `discard`; non-interactively, abort with `rule_conflict_non_interactive`
- If `scope-outside` lists brief paths outside the item's Touches (action 1a): ask `LP-SCOPE` once, before any save question; non-interactively, abort with `scope_widening_non_interactive` (a `--parallel N > 1` lane records them `pending-coordinator` instead)
- If Plan Review returned NEEDS_HUMAN for a Criterion 14 `executable_acceptance` reason (action 2a): interactively offer (`LP-EXEC-ACC`) `approve-and-stamp` / `strip-cmd-bullets` / `discard`; non-interactively, auto-strip the flagged bullets and re-review — never proceed with an unreviewed executable brief
- Slug derived from goal (lowercase, hyphens, max 40 chars)
- Date in ISO format (YYYY-MM-DD)

**Output:** `launch-pad-phase.sh 6 <saved PATH | outcome>`, then:
```markdown
**Plan Review:** {PASS | PASS (user override on NEEDS_HUMAN)}
**Attempts:** {N}/3

**Brief saved:** `.supervisor/jobs/pending/{date}-{slug}.md`

**To execute in a fresh session:**
```
/supervisor job: .supervisor/jobs/pending/{date}-{slug}.md
```

**Note:** Start a new Claude Code session so the Supervisor runs with clean context.
```
