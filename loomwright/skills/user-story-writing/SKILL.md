---
name: user-story-writing
description: Write clear user stories with testable acceptance criteria. Use for requirements definition and feature scoping.
allowed-tools: [Read]
version: "1.4.0"
lastUpdated: "2026-10-22"
---

# User Story Writing Skill

Write clear, actionable user stories with testable acceptance criteria following the INVEST principles.

## Quick Rules

- Format: "As a [specific role], I want [capability], so that [business value]"
- Acceptance criteria use Given/When/Then format
- Include edge cases and error scenarios
- Stories must be Independent, Negotiable, Valuable, Estimable, Small, Testable (INVEST)
- **Small means "fits one PR"**, not "one finding": small enough to review in one PR, large enough to pay a run's fixed cost. When two stories touch the same files, prefer one story with Parts (§"Requirement Shape")
- One story = one user goal (not multiple unrelated features bundled)

## When to Use This Skill

- Use when defining new features or requirements
- Use when breaking down epics into stories
- Use when documenting acceptance criteria
- Do NOT use for technical tasks (use Beads tasks instead)

## Requirement Shape

Decide the shape **before writing any file**. Items written one finding at a time come out too small to pay a full run; ten findings merged into one come out too big to plan (a 10-Part item failed Plan Review three times on the 7-subtask cap, then its 4-Part subtask kept hitting the worker's turn limit).

### Shape decision

| Shape | Use when |
|---|---|
| **One item** | It fits one PR: about 30 files or fewer in `## Touches` (count a directory's files), at most 7 subtasks, at most 2 Parts per subtask |
| **One item with Parts** (`## Part A — …`, `## Part B — …`) | Same theme and shared files, and it still fits one PR |
| **A set of items plus a plan doc** | Anything bigger. Each item in the set fits one PR; the set gets one plan doc (template below) |

Check it with `automate-helpers.sh right-size <item>` (advisory, never a gate): one `small` / `ok` / `large` / `unknown` line per item, counted from its companion-expanded `## Touches`, the set the planner reserves (a directory counts its files). `small` ⇒ merge it into a named candidate, or run `automate-helpers.sh merge-items`, which copies each original verbatim as a Part and writes nothing if a line would be lost; `large` ⇒ split by Part into a set; `unknown` ⇒ name its files in `## Touches` if you can. Thresholds are the `right_size_*` keys of `.supervisor/config.json` (defaults: the helper's config reader). Aim: small enough to review in one PR, large enough to pay the run's fixed cost; when two stories touch the same files, prefer one story with parts.

### Item rules

- **Every item is self-contained.** A run receives only the item file, so the item carries everything the work needs. A hand-written item uses this shape (a Product Owner story uses the Story Template below, which carries the same machine-read sections):

  ```markdown
  # NN — <one-line outcome>

  ## Status: pending

  ## Problem
  ## Goal
  ## Scope
  ## Non-goals
  ## Owner decisions (from _BACKLOG.md)
  <!-- only when the plan doc records an owner decision this item's run must obey; see "Honest limit" below -->
  ## Acceptance criteria
  ## Validation (must pass before merge)
  ## Measurements
  <!-- only when a criterion needs repeated runs or timing; see the next rule -->
  ## Depends on
  ## Touches
  ```
- **Measurements are not acceptance.** A criterion that needs repeated runs (N×), wall-clock timing, or an idle or loaded machine goes under `## Measurements`, never `## Acceptance criteria`. It names the frozen commit it runs against (`git worktree add <tmp> <sha>`), so later edits cannot invalidate a run, and it runs after the code is complete — never inside a worker's turn budget. The worker's own acceptance for it is "the harness exists and passes once".
- **Evidence lives in a committed file, never the PR body.** A criterion that needs pasted commands, measured values or rejected alternatives names a committed evidence file as where they go: "then `docs/evidence/<slug>.md` contains …, and the PR body links to it" (Markdown, never `*.log`, which is commonly gitignored). The PR body is written before review and no fix task can edit it, so a criterion that only the body can satisfy is never healed (`skills/supervisor-readiness/SKILL.md` §"Acceptance Criteria"; Plan Reviewer Criterion 20 FAILs it on the Launch Pad path). A `## Validation (must pass before merge)` Running system step follows the same rule: whoever runs it puts its fenced output in the step's committed `docs/evidence/<slug>.md` with the declared line `Verdict: PASS for <item-stem> Validation <n>` (column 0, outside any fence; the item file's stem, then the step's number — unlabelled counts only in a file the PR adds; a stem shared across folders shares a label), and the `/automate` validation gate reads that file when the PR adds or changes it (a sub-package one top-level directory down may use `<pkg>/docs/evidence/<slug>.md` instead; no deeper path is read), and parks rather than looping a heal round when no step evidence is found.
- **New findings join an existing theme.** A new item, Part, or "considered and not queued" row goes into that theme's plan doc. Do not start a new `*-followups` folder.

### Shaping a set for parallel waves

`/automate --parallel N` runs up to N items at once, each lane on the same base and blind to the others, so a set is only as parallel as its `## Touches` are disjoint, and only as safe as they are honest. For a set of 2+ items, after `--lint` passes and before the plan doc:

1. **Plan it.** Write the item paths (Checklist order) one per line to a temp file; run `automate-helpers.sh plan-waves <file> --max <item count> --explain`. A width of the item count caps nothing, so the waves show the set's natural parallelism, and `explain` names why each later item waits.
2. **Reshape needless serialisation.** For `conflicts with <item> on <path>`: merge same-file items into one item with Parts, move the shared change into one item the others depend on, or split until Touches are disjoint. Name the files of a `Touches unknown` item if you can. Keep real dependencies, and never drop a path to widen a wave: an undeclared file is the drift that collides inside a wave. Re-lint and re-plan, at most two rounds; report what still serialises and why.
3. **Name the hotspots**: files many items may edit without declaring them (a barrel `index.ts`, shared types, test helpers, top-level docs). Give each to exactly one item per wave (declared there; the others' Scope says to leave it alone), or, when the coupling is structural (editing X always means editing Y), propose a `.agent/companions.json` rule (`{"when": "<glob>", "add": ["<path>"]}`) in the plan doc. Never write that file: it is a committed standing rule for every later plan, so the owner adds it.
4. **Choose N from the plan, never a fixed default**: the owner's N when the request names one; else the widest wave the work justifies, lower when items are large or risky (a wave merges as one PR the owner reviews). 1 is a valid answer.
5. **Record it in the plan doc's `## Run`**: the `/automate --backlog <plan doc> --parallel N` line (no `--parallel` when N is 1) and why that N, the final `wave <k>:` lines, one line per remaining serialisation (`03 waits on 01: both edit src/index.ts`), each hotspot and its owner, any proposed companions rule.

Afterwards the engine checks: at wave end `wave-build` names every file two lanes of one wave changed (warn-only), so an undeclared hotspot shows there, after the lanes ran.

### Plan-doc template

A requirement set has ONE plan doc, `<folder>/_BACKLOG.md` (the name `/automate --backlog` reads; Product Owner names its own `_BACKLOG-{YYYY-MM-DD-HHMMSS}-{slug}.md`). Sections in this order:

<!-- plan-doc-template:begin -->
```markdown
# <Theme> — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
<the problem this set solves, with the measured baseline when one exists>

## Owner decisions
<binding on every item; the owner's section — "none recorded" until the owner writes them>

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| 01 | <outcome> | none | 02 |
| 02 | <outcome> | none | 01 |

## Run
/automate --backlog <path of this file>
<mode (safe / --auto-merge / --parallel N) and run rules, e.g. "no new follow-up items">
<--parallel N only: why that N, the final wave lines, serialisations, hotspots (§"Shaping a set for parallel waves")>

## Considered and not queued
<idea — why not, so nobody re-proposes it without new evidence>

## Revisit when
<the trigger that reopens this set>

## Checklist
- [ ] .supervisor/requirements/<folder>/01-<slug>.md
- [ ] .supervisor/requirements/<folder>/02-<slug>.md
```
<!-- plan-doc-template:end -->

- **The status stamp is load-bearing:** `/automate --folder` skips a file stamped `## Status: done`, so the plan doc is never enqueued as an item.
- **The checklist is the only machine-read part.** `/automate --backlog` reads every `- [ ] <path>` line in file order (repo-root-relative paths; an optional `  # note` after two spaces) and skips a line whose item file is stamped done. So keep `- [ ]` lines out of every other section, and keep the checklist last.
- **Honest limit:** each item's run receives only `--requirement <item>`, never the plan doc. An owner decision an item's run must obey is ALSO copied into that item under `## Owner decisions (from _BACKLOG.md)`.

## Story Template

```markdown
**BD-XX: [Story Title]** (type: story)

**As a** [specific role with context],
**I want** [specific capability or action],
**so that** [measurable business value or outcome].

### Acceptance Criteria

**Happy Path:**
- [ ] Given [precondition], when [action], then [expected outcome]
- [ ] Given [valid input], when [submitted], then [success response]

**Edge Cases:**
- [ ] Given [boundary condition], when [action], then [graceful handling]
- [ ] Given [empty/null input], when [submitted], then [appropriate validation]

**Error Scenarios:**
- [ ] Given [invalid state], when [action], then [clear error message]
- [ ] Given [system unavailable], when [action], then [fallback behavior]

### Non-goals
- [What this story does not deliver: each exclusion the owner stated, plus scope deferred to a later phase — or `none`]

### Owner decisions
- [Each decision the owner made in this session (an answered question, a stated constraint) — or `none recorded`]

### Priority
- [ ] MVP - Core functionality, must ship
- [ ] Phase 2 - Important but not blocking launch
- [ ] Nice-to-have - Future consideration

### Assumptions
- [Defect stories only, first bullet: Defect evidence: observed | reproduced | read, unverified — <what shows it>]
- [Assumption 1 that needs validation]
- [Assumption 2 about user behavior or system state]

### Dependencies
- Depends on: [Other stories or systems]
- Blocks: [Stories that depend on this]

### Risks
- [What could go wrong or cause delays]

### Success Metrics
- [How we measure if this story delivered value]

### Handoff
Ready for: `/orchestrator goal: "BD-XX"`

## Validation (must pass before merge)
1. **Static — [check]:** [what must pass; the project's own test or CI command when CLAUDE.md names one]
2. **Running system — [what is shown]:** [the outcome observed live, e.g. a hook firing, an agent's live answer, a UI flow; only when nothing static can show it; its output goes in `docs/evidence/<slug>.md`, or `<pkg>/docs/evidence/<slug>.md` for a sub-package, with its declared verdict line, labelled with this item's stem]

## Depends on
<none, or one story id or relative .md path per line>

## Touches
src/scheduling/
src/notifications/shift-assigned.ts
```

**Machine-read sections (`## Depends on`, `## Touches`).** Every persisted requirement file carries these two sections as **H2** headings — H2 in the file even though the template's own sections are H3 — so a planner can tell which stories may run at the same time. Grammar: one entry per line and nothing else on the line — no backticks, no bullets, no globs, no prose (blank lines are ignored):

- `## Depends on` — `none` as the sole line, or one dependency per line: a 1–3 digit id of a story in the same folder (`03`), or a relative path ending in `.md` (`../other-queue/02-x.md`). An id resolves only against `NN-*.md` siblings, so a timestamp-named story (`2026-10-03-101500-first-story.md`) must be referenced by its relative path, never by an id. A missing or unparseable section reads as "depends on every earlier story".
- `## Touches` — one repo-relative path per line (characters `A-Za-z0-9._/@+-` only, no leading `/`, no `.` or `..` segment, no `//`); a trailing `/` marks a directory; the sole line `unknown` when the touched set is not known. Any line that does not parse makes the whole section `unknown`, and an `unknown` story runs alone.

**Fill them; do not leave the defaults** (an undeclared story serialises the whole queue):

- **`## Touches` comes from your own file-impact reasoning.** List every path the story's Scope names or plainly implies — the files and directories the change will edit or create. Write the sole line `unknown` only when you truly cannot name the change site (e.g. a capability with no code yet to point at), never as a placeholder. Add what the shared-file sweep below finds.
- **Shared-file sweep.** When the story adds a new symbol, route, setting or category, find an existing similar feature and list the existing files that register, dispatch, configure or test it (an index, a policy table, wiring, the test that pins the list): the files the story plugs into, not only those it creates. No similar feature ⇒ say so in Assumptions and list what you can name (`unknown` only when you truly cannot). A file a `.agent/companions.json` rule already adds need not be listed again; a shared file every story of a kind needs belongs in such a rule (`{"when": "<glob>", "add": ["<path>"]}`), which the planner then adds on its own — propose it to the owner, never write the file. A contract change the sweep finds (a response shape, an accepted input form, a refusal a test pins) goes in the Acceptance Criteria, never as a Touches-only file; when the required form is unclear, ask the owner (Product Owner: a contract-change flag at Responsibilities 3a).
- **No prose inside the section, ever.** A condition ("only if a test exposes a defect"), a part label ("(part B)"), a comma list or a bullet makes the WHOLE section unknown. Put conditions in Scope; keep one bare path per line here.
- **Always write `## Depends on`** — `none` when the story depends on nothing. A missing section is not "none"; it makes the story wait for every earlier story. The template's `<none, or …>` line is a placeholder, not a default: `--lint` refuses it until you choose.
- **Check before handing off:** `automate-helpers.sh plan-waves <file|dir> --lint` (the `/automate` engine's helper script) prints `ok` / `ok (declared unknown)` or the exact bad line, its number and the reason for both sections, and exits 1 when either is missing or unparsable.

Keep them as the story's last sections (or follow them with another `##` heading): an `###` heading does not end an H2 section, so its text would be read as a bad `Touches` line. The prose `### Dependencies` block stays for humans and is never parsed — `## Depends on` / `## Touches` are the machine-read declarations.

**Non-goals, Owner decisions, Validation.** A run receives only the story file, so every story carries what the run must obey and the proof it must show:

- `### Non-goals` — what the story does not deliver: each thing the owner excluded in the session, plus scope deferred to a later phase; `none` when nothing is excluded.
- `### Owner decisions` — each decision the owner made in the session (an answered question, a stated constraint), in the owner's meaning; `none recorded` when no decision was made.
- `## Validation (must pass before merge)` — **H2** in the persisted file, like `## Depends on` / `## Touches`, because the `/automate` validation gate reads only an H2 section; placed before `## Depends on`. A numbered list; each entry opens with a bold title: `N. **Static — <check>:** …` for tests, lint or a CI check (name the project's own test or CI command when CLAUDE.md names one), `N. **Running system — <what is shown>:** …` when the outcome can only be shown in a running system (a hook firing, an agent's live answer, a UI flow). The gate requires evidence before READY (the step's committed evidence file, per the Evidence item rule above) for every entry whose title or text says "running system", so a static entry never uses those words, and a story with static entries only reads `none` there. Validation names the proof (what must be shown), never how to build it.
- **Never an empty Validation.** A story with no nameable proof is not persisted with an empty section: it is a missing-proof flag, raised at the confirmation gate (Product Owner: Responsibilities 3a).
- **Defect evidence.** A story that fixes a defect opens its `### Assumptions` with `- Defect evidence: <class> — <source>`: `observed` (a run, a log or an event row shows it), `reproduced` (a test fails on today's code, or traced values show it) or `read, unverified` (only a code read or a static review says so). Finding the named code is not proof the defect happens. A `read, unverified` defect is never persisted silently: the owner reproduces it first, rewrites it as a probe ("check whether X happens; fix only what the check shows", with no AC that presumes the defect), or proceeds knowing (Product Owner: an unproven-defect flag at Responsibilities 3a). The line stays in the persisted story, so a planner reading it can tell a claim nobody has seen.

## Example: Staff Scheduling Story

```markdown
**BD-15: Staff Shift Assignment** (type: story)

**As a** Staff Supervisor at a sports venue,
**I want** to assign staff members to shifts for upcoming events,
**so that** I have adequate coverage and can manage labor costs.

### Acceptance Criteria

**Happy Path:**
- [ ] Given an upcoming event, when I open shift assignment, then I see available staff and open shifts
- [ ] Given a staff member and open shift, when I assign them, then the shift shows as filled
- [ ] Given a completed assignment, when I save, then staff receives notification

**Edge Cases:**
- [ ] Given a staff member already assigned elsewhere, when I try to double-book, then I see a conflict warning
- [ ] Given no available staff, when I view shifts, then I see "understaffed" indicator

**Error Scenarios:**
- [ ] Given an event in the past, when I try to assign, then I see "cannot modify past events" error
- [ ] Given network failure during save, when assignment fails, then draft is preserved locally

### Non-goals
- Payroll export of assigned hours (BD-18)
- Automatic shift suggestions (deferred to Phase 2)

### Owner decisions
- A double-booking is a warning the supervisor can dismiss, never a hard block

### Priority
- [x] MVP - Core functionality, must ship

### Assumptions
- Staff availability is already entered in the system
- Events are created before shift assignment begins
- One staff member can work one shift per time slot

### Dependencies
- Depends on: BD-12 (Event Creation), BD-14 (Staff Profile Management)
- Blocks: BD-18 (Payroll Integration)

### Risks
- Complex conflict detection may need Phase 2 refinement
- Notification delivery depends on third-party service

### Success Metrics
- 90% of shifts filled 48 hours before event
- < 5% double-booking conflicts reported

### Handoff
Ready for: `/orchestrator goal: "BD-15"`

## Validation (must pass before merge)
1. **Static — test suite:** the project's test command passes, including a test that a double-booking shows the conflict warning
2. **Running system — an assignment notifies the staff member:** in a running app, assign a staff member to an open shift; the shift shows as filled and the staff member receives the notification

## Depends on
12-event-creation.md
14-staff-profile-management.md

## Touches
src/scheduling/shift-assignment/
src/notifications/
```

## Anti-Patterns

| Anti-Pattern | Problem | Better Approach |
|--------------|---------|-----------------|
| "As a user..." | Too vague, no context | "As a Staff Supervisor at a venue..." |
| Technical language | Not user-focused | Describe outcomes, not implementation |
| Unrelated features bundled | Not one goal; may not fit one PR | Split by goal; keep same-file work as one story with Parts (§"Requirement Shape") |
| Missing acceptance criteria | Untestable | Always include Given/When/Then |
| No business value | "...so that it works" | State measurable outcome |
| Implementation details | "...using React hooks" | Focus on what, not how |
| One finding per story | Too small to pay a run's fixed cost | Merge into the sibling that touches the same files |
| Timing / N× runs as acceptance | A worker waits on it inside its turn budget | Move it to `## Measurements` on a frozen commit |

## Acceptance Criteria Patterns

### Form Validation
```markdown
- [ ] Given invalid email format, when submitted, then show "Please enter valid email"
- [ ] Given missing required field, when submitted, then highlight field with error
- [ ] Given all valid inputs, when submitted, then proceed to next step
```

### List/Search Features
```markdown
- [ ] Given matching results exist, when searching, then show paginated results
- [ ] Given no results, when searching, then show "No results found" with suggestions
- [ ] Given large result set (>100), when loading, then show first page with "Load more"
```

### CRUD Operations
```markdown
- [ ] Given valid data, when creating, then item appears in list immediately
- [ ] Given item exists, when updating, then changes persist after refresh
- [ ] Given item has dependencies, when deleting, then show confirmation with impact
```

## Quality Checklist

Before finalizing a story:
- [ ] Role is specific (not generic "user")
- [ ] Capability is one discrete action
- [ ] Business value is measurable
- [ ] Acceptance criteria cover happy path
- [ ] Edge cases identified
- [ ] Error scenarios defined
- [ ] Priority assigned (MVP/Phase 2/Nice-to-have)
- [ ] Assumptions made explicit
- [ ] Dependencies listed
- [ ] `### Non-goals` and `### Owner decisions` written (`none recorded` when the owner decided nothing); `## Validation (must pass before merge)` has at least one entry, and an outcome only a running system can show has a Running system entry
- [ ] `## Depends on` written (`none` when none) and `## Touches` filled from Scope plus the shared-file sweep — `plan-waves --lint` says `ok`
- [ ] A set of 2+ items was planned with `plan-waves --explain`, reshaped where it serialised needlessly, and its waves and N are in the plan doc's `## Run` (§"Shaping a set for parallel waves")
- [ ] Risks identified
- [ ] Story is estimable (not too vague, not too large) and its shape was decided first — it fits one PR (§"Requirement Shape")

## See Also

- `skills/mvp-scoping/SKILL.md` - Prioritization framework
- `skills/product-discovery/SKILL.md` - Discovery before requirements
- `skills/domain-knowledge/SKILL.md` - Adding domain context to CLAUDE.md

