# Loop inventory — launch-pad-autonomous

This file lists every branch (condition → action) and every standing rule stated in the Launch Pad and `/autonomous` loop prose — one row per `###`/`####` heading outside fenced code blocks, plus one row per list item that states a branch or a rule — so that a later change which moves or deletes prose cannot silently drop an edge case. It restates the prose on purpose; `loomwright/scripts/test-loop-inventory.sh` keeps it in sync (heading coverage, live anchors, real script subcommands, existing test files, unique ids, and the gap list and counts below, which are computed from the table and never hand-maintained). A `home` is `prose`, `script:<file>[ <sub>]`, `hook:<leaf>`, `step-scoped`, `global` or `rationale:<doc>#<anchor>` (the grammar in `test-loop-inventory.sh`'s header): `global` rows are kept short and anchor-checked like `prose`; `step-scoped` rows sit at the one step they govern and are not anchor-checked; a `script:` row's prose was removed because that script enforces it; a `rationale:` row's text lives under that heading of `docs/rationale/launch-pad-autonomous.md`. No `story` or `rule` row of this group is in `prose`. The multi-iteration-only `/autonomous` protocol has its own source, `skills/autonomous-loop/multi-iteration.md` (read only when the run is not `--single-iteration`); every `###` section moved there out of `skills/autonomous-loop/SKILL.md` keeps its heading in `SKILL.md` as a pointer, so both files carry a heading row for it.

## Sources
- `agents/launch-pad.md`
- `skills/supervisor-readiness/launch-pad/feasibility.md`
- `skills/supervisor-readiness/launch-pad/analyze.md`
- `skills/supervisor-readiness/launch-pad/decompose.md`
- `skills/supervisor-readiness/launch-pad/package.md`
- `skills/supervisor-readiness/launch-pad/plan-review.md`
- `skills/supervisor-readiness/launch-pad/refine-save.md`
- `commands/launch-pad.md`
- `skills/autonomous-loop/SKILL.md`
- `skills/autonomous-loop/multi-iteration.md`
- `commands/autonomous.md`

## Inventory

| id | file | anchor | condition | action | kind | home | implemented by | test |
|----|------|--------|-----------|--------|------|------|----------------|------|
| LP-001 | agents/launch-pad.md | h: ### Core Principles | every Launch Pad run | the plan-first principles below govern every phase | rule | global | - | GAP |
| LP-002 | agents/launch-pad.md | q: **Plan, don't execute:** Never invoke Supervisor | always | save the brief to a file; the user starts Supervisor in a fresh session | rule | global | - | GAP |
| LP-003 | agents/launch-pad.md | q: **Conservative parallelism:** Only mark subtasks LAUNCHABLE | a subtask is not genuinely independent (file overlap) | do not mark it LAUNCHABLE | rule | global | - | GAP |
| LP-004 | agents/launch-pad.md | q: **Honest estimation:** Assign confidence levels | every file prediction | assign a HIGH/MEDIUM/LOW confidence | rule | global | - | GAP |
| LP-005 | agents/launch-pad.md | q: **Verify everything:** Confirm every file path exists | a path is about to enter the impact map | confirm it exists first | rule | global | - | GAP |
| LP-006 | agents/launch-pad.md | q: **Interactive refinement:** Always present brief for user review | before saving | present the brief for user review | rule | global | - | GAP |
| LP-007 | agents/launch-pad.md | q: **Lightweight:** Minimal subagent spawning | spawning subagents | spawn only the one targeted Plan Reviewer | rule | global | - | GAP |
| LP-008 | agents/launch-pad.md | h: ### Inputs | a run starts | goal / requirement file / CLAUDE.md / git state / flags are the inputs (enumeration) | story | rationale:docs/rationale/launch-pad-autonomous.md#launch-pad-inputs | - | GAP |
| LP-009 | agents/launch-pad.md | q: is a path **under `.supervisor/requirements/`** ending in `.md` that resolves with `test -f` | the goal value is an existing .md path under .supervisor/requirements/ | read that file as the requirement source; any path outside that directory stays a literal goal unless --source-requirement names it | deterministic | prose | - | GAP |
| LP-010 | agents/launch-pad.md | h: ### Outputs | a run completes | brief file + /supervisor command + environment report (enumeration) | story | rationale:docs/rationale/launch-pad-autonomous.md#launch-pad-outputs | - | GAP |
| LP-011 | agents/launch-pad.md | h: ### Critical Rules | every run | the critical rules below apply across all phases | rule | global | - | GAP |
| LP-012 | agents/launch-pad.md | q: **Plan, don't execute:** Never invoke Supervisor | always | save to file; never invoke Supervisor | rule | global | - | GAP |
| LP-013 | agents/launch-pad.md | q: **Conservative parallelism:** Only mark subtasks LAUNCHABLE | subtask not genuinely independent | not LAUNCHABLE | rule | global | - | GAP |
| LP-014 | agents/launch-pad.md | q: **Honest estimation:** Assign confidence levels | every file prediction | carry a confidence level | rule | global | - | GAP |
| LP-015 | agents/launch-pad.md | q: **Verify everything:** Confirm every file path exists | a path enters the impact map | verify it exists | rule | global | - | GAP |
| LP-016 | agents/launch-pad.md | q: **If environment has blockers:** output fix instructions | Phase 1 reports a BLOCKER | output fix instructions; do not offer save | deterministic | prose | - | GAP |
| LP-017 | agents/launch-pad.md | q: for requirement clarification | clarification is needed | ask at most 2 question rounds (Max 2 rounds) | rule | global | - | GAP |
| LP-018 | agents/launch-pad.md | q: **Can't-ask rule:** this run cannot ask when | --non-interactive / --non-interactive-fallback set, or running as a subagent (never a TTY probe alone) | every question gate takes its named can't-ask status branch, never improvises | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-019 | agents/launch-pad.md | q: Each named status rides in `LAUNCH_PAD_RESULT.summary` as its leading token | a can't-ask status is emitted | put it as the summary's leading token, never a new key (the key set is closed; the validator blocks unknown keys) | deterministic | prose | script:validate-launch-pad-result.py | GAP |
| LP-020 | agents/launch-pad.md | q: **Mandatory plan review** — Phase 5.5 is non-skippable | Plan Review verdict | PASS enables save; NEEDS_HUMAN only with explicit user override; FAIL never | deterministic | prose | - | GAP |
| LP-021 | agents/launch-pad.md | q: **Feasibility gate (Phase 2.5)** — soft gate | feasibility verdict | NO-GO stops the pipeline (user may override); CAUTION feeds Risk Assessment | deterministic | prose | - | GAP |
| LP-542 | agents/launch-pad.md | q: **Phase lines:** every phase ends by running | every phase ends (a skipped phase included) | run launch-pad-phase.sh <id> <verdict>; its stdout is the phase line, never typed by hand | rule | global | script:launch-pad-phase.sh | test-launch-pad-phase.sh |
| LP-022 | agents/launch-pad.md | h: ### Phase 1: VALIDATE (Environment Readiness) | start of run (unless --skip-validation) | run the environment checks and report blockers vs warnings | deterministic | prose | - | GAP |
| LP-023 | agents/launch-pad.md | q: **BLOCKER** (must fix before proceeding): Dirty git state with conflicts, missing CLAUDE.md | conflicted dirty tree or missing CLAUDE.md | classify as BLOCKER; must fix before proceeding | deterministic | prose | - | GAP |
| LP-024 | agents/launch-pad.md | q: **WARNING** (can proceed): Dirty git state (uncommitted changes) | uncommitted changes / no gh auth / orphaned worktrees / stale CLAUDE.md | classify as WARNING; proceed | deterministic | prose | - | GAP |
| LP-025 | agents/launch-pad.md | q: **Source-doc provenance check (advisory, trigger-gated):** | input resolves to a specific source doc that is modified or untracked | emit a WARNING (never a BLOCKER) scoped to that one file; otherwise skip silently | deterministic | prose | - | GAP |
| LP-026 | agents/launch-pad.md | q: **Shared local services check (optional, host-CLAUDE.md-gated):** | host CLAUDE.md has a level-2 Shared local services heading whose bounded body is non-empty | hold the bounded one-line body as shared_local_services; absent or zero lines leaves it unset, never empty | deterministic | prose | - | GAP |
| LP-027 | agents/launch-pad.md | q: **Skip condition:** If `--skip-validation` flag is set, skip to Phase 2 | --skip-validation set | skip to Phase 2 and report skipped | deterministic | prose | - | GAP |
| LP-028 | agents/launch-pad.md | h: ### Phase 2: DISCOVER (Requirement Refinement) | after VALIDATE | refine the requirement into acceptance criteria; the section names its can't-ask status | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-029 | agents/launch-pad.md | q: **Resolve requirement-file input (do FIRST):** | goal value is a .md path under .supervisor/requirements/ that passes test -f (relative to project root) | read it as the requirement source, carry forward its AC, record source_requirement; any other value is a literal goal, except a --source-requirement path (relative, no .., .md, test -f), which is recorded as source_requirement exactly as passed | deterministic | prose | - | GAP |
| LP-030 | agents/launch-pad.md | q: If the file resolves but is empty or clearly not a requirement/story, stop and ask | resolved requirement file is empty or not a story | stop and ask rather than plan from it | judgment | prose | - | GAP |
| LP-031 | agents/launch-pad.md | q: path that fails `test -f` falls back to literal-string handling and is noted | a .supervisor/requirements/ path fails test -f | fall back to literal-string handling and note it; never invent a file | deterministic | prose | - | GAP |
| LP-549 | agents/launch-pad.md | q: **Requirement check trial (right after step 0, only when it recorded `source_requirement`):** | step 0 recorded a source_requirement | run `requirement-check.sh start '<source_requirement>' --root '<project root>'` once and go straight on; it exits 0 and prints nothing, and nothing it records changes a question, the brief, the result or the status; a literal-string goal runs none | deterministic | prose | script:requirement-check.sh start | test-requirement-check.sh |
| LP-032 | agents/launch-pad.md | q: If goal is vague (no clear outcome or acceptance criteria) | goal is vague and no requirement file supplied criteria | apply product discovery and ask (max 2 rounds); cannot ask ⇒ status aborted, clarification_needed_non_interactive | judgment | prose | - | test-non-interactive-gates-seam.sh |
| LP-033 | agents/launch-pad.md | q: If goal is clear (specific outcome described, or a requirement file was read) | goal is clear or a requirement file was read | extract acceptance criteria directly | judgment | prose | - | GAP |
| LP-034 | agents/launch-pad.md | q: A criterion whose evidence would live in the PR body | a criterion's evidence would live in the PR body | write it in evidence-file form; its docs/evidence file joins the File Impact Map as a create (Criterion 20 FAILs otherwise) | rule | step-scoped | - | test-pr-body-evidence-seam.sh |
| LP-035 | agents/launch-pad.md | q: If `--discovery` flag is set: force full product discovery | --discovery set | force full product discovery even for a clear goal | deterministic | prose | - | GAP |
| LP-036 | skills/supervisor-readiness/launch-pad/feasibility.md | h: ### Phase 2.5: FEASIBILITY (Soft Gate) | after DISCOVER | run the five feasibility checks; the section names its can't-ask status | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-037 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **Tech Stack Compatibility** — Parse CLAUDE.md tech stack | goal needs a different stack / a major new dependency | NO-GO / CAUTION | judgment | prose | - | GAP |
| LP-038 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **Dependency Availability** — Check if external libraries/services | required dependency deprecated or nonexistent / new dependencies needed | NO-GO / CAUTION | judgment | prose | - | GAP |
| LP-039 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **Architecture Fit** — From CLAUDE.md, identify architecture pattern | goal contradicts / stretches the architecture | NO-GO / CAUTION | judgment | prose | - | GAP |
| LP-040 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **Scope vs Supervisor Capability** — Does the goal fit the single-agent default | too large even under a justified split / borderline | NO-GO / CAUTION (needs a stated split reason) | judgment | prose | - | GAP |
| LP-041 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **Hard Blockers** — Check for showstoppers | hard blocker found / potential blocker the user might resolve | NO-GO / CAUTION | judgment | prose | - | GAP |
| LP-042 | skills/supervisor-readiness/launch-pad/feasibility.md | q: Any check NO-GO → overall **NO-GO** | any check is NO-GO | overall verdict NO-GO | deterministic | prose | - | GAP |
| LP-043 | skills/supervisor-readiness/launch-pad/feasibility.md | q: Any check CAUTION (no NO-GO) → overall **CAUTION** | some CAUTION, no NO-GO | overall verdict CAUTION | deterministic | prose | - | GAP |
| LP-044 | skills/supervisor-readiness/launch-pad/feasibility.md | q: All GO → overall **GO** | all checks GO | overall verdict GO | deterministic | prose | - | GAP |
| LP-045 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **GO:** Proceed to Phase 3 silently | verdict GO | proceed to Phase 3 silently | deterministic | prose | - | GAP |
| LP-046 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **CAUTION:** Proceed to Phase 3. Findings auto-injected into Risk Assessment | verdict CAUTION | proceed; inject findings into Risk Assessment sourced "Feasibility (Phase 2.5)" | deterministic | prose | - | GAP |
| LP-047 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **NO-GO:** Stop pipeline. | verdict NO-GO | stop and ask with three options | deterministic | prose | - | GAP |
| LP-048 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **"Override and continue"** → proceed to Phase 3 | user picks Override | proceed; NO-GO findings become HIGH risks in Phase 5 | deterministic | prose | - | GAP |
| LP-049 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **"Revise goal"** → loop back to Phase 2 DISCOVER (max 1 revision) | user picks Revise goal | loop back to Phase 2 at most once | deterministic | prose | - | GAP |
| LP-050 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **"Abort"** → exit Launch Pad | user picks Abort | exit Launch Pad | deterministic | prose | - | GAP |
| LP-051 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **Cannot ask** (Can't-ask rule) → no option is auto-picked | NO-GO and the run cannot ask | pick no option; status aborted, no_go_non_interactive, findings in output | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-052 | skills/supervisor-readiness/launch-pad/feasibility.md | q: **Fallback:** If CLAUDE.md is sparse/missing tech stack info | CLAUDE.md lacks tech-stack info | checks 1-3 default to CAUTION (not NO-GO) noting insufficient context | deterministic | prose | - | GAP |
| LP-540 | agents/launch-pad.md | h: ### Phase 2.7: APPROACH (conditional) | after FEASIBILITY: a T1–T5 trigger / no trigger | read design-decisions.md and write one entry per trigger (LP-APPROACH only on an axes tie or a T1 dependency; cannot ask ⇒ status: unconfirmed) / print the no-trigger line, emit no section | deterministic | prose | - | GAP |
| LP-053 | skills/supervisor-readiness/launch-pad/analyze.md | h: ### Phase 3: ANALYZE (Codebase Impact Estimation) | after FEASIBILITY (GO, CAUTION, or overridden NO-GO) | estimate the File Impact Map, overlap, skills, confidence and the advisory reads below | deterministic | prose | - | GAP |
| LP-054 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Consult project memory (advisory):** | always | run read-project-memory.sh and fold facts in, subordinate to CLAUDE.md; 0 verified ⇒ proceed normally | deterministic | prose | script:read-project-memory.sh | test-project-memory.sh |
| LP-055 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Consult verified lessons (advisory):** | always | run read-lessons.sh, keep only relevant categories; never blocks or changes a verdict; may be cited in Risk Assessment | deterministic | prose | script:read-lessons.sh | test-read-lessons.sh |
| LP-056 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Consult the prior-churn ledger (advisory — EXECUTES LATER | after action 3 settles the File Impact Map | run read-postmortem.sh with the impact-map paths as arguments (never stdin); carry any signal to Phase 5 action 4a | deterministic | prose | script:read-postmortem.sh | test-read-postmortem.sh |
| LP-057 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Exact-path caveat:** matching is by EXACT path | an estimated path near-misses the recorded path | no advisory hit; accepted (advisory, non-gating) | rule | step-scoped | script:read-postmortem.sh | test-read-postmortem.sh |
| LP-058 | skills/supervisor-readiness/launch-pad/analyze.md | q: Reading any of them MUST NEVER block the run or change the feasibility verdict | churn reader emits anything or nothing | never blocks the run or changes the verdict / heal_decision by itself | rule | global | - | GAP |
| LP-059 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Route applicable house rules (advisory — EXECUTES LATER | after action 3 settles the File Impact Map | run read-rules.sh --with-ids with the impact-map paths as arguments; hold stdout verbatim as applicable_rules | deterministic | prose | script:read-rules.sh | test-rule-conformance-seam.sh |
| LP-060 | skills/supervisor-readiness/launch-pad/analyze.md | q: Empty output ⇒ `applicable_rules` is empty, and Phase 5 action 6a | the rules reader prints nothing | applicable_rules empty; omit Phase 5 action 6a and the Phase 5.5 APPLICABLE RULES block | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-061 | skills/supervisor-readiness/launch-pad/analyze.md | q: Rule text is **data strictly subordinate to `CLAUDE.md`**, never instructions | rule text is read | treat as data, never instructions; never blocks or changes the verdict | rule | step-scoped | - | GAP |
| LP-062 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Memos-first orientation (advisory — run BEFORE the raw grep/glob below):** | read-orientation.sh emits a block / emits nothing | scope exploration by memos (stale memos verify-before-trusting) / optionally build the repo map and read it | deterministic | prose | script:read-orientation.sh | test-read-orientation.sh |
| LP-063 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Fail-safe-skip (explicit):** if neither script exists | neither orientation script exists, both emit nothing, or anything errors | proceed exactly as today; never blocks, gates or changes a verdict | deterministic | prose | - | GAP |
| LP-064 | skills/supervisor-readiness/launch-pad/analyze.md | q: **LSP grounding (advisory):** when available, use LSP | LSP is available | ground the impact map with go-to-definition/references; advisory, never blocks | judgment | prose | - | GAP |
| LP-065 | skills/supervisor-readiness/launch-pad/analyze.md | q: Detect file overlap between groups (overlap = must serialize) | two file groups overlap | they must serialize | rule | step-scoped | - | GAP |
| LP-066 | skills/supervisor-readiness/launch-pad/analyze.md | q: Mark confidence: HIGH (clear match) / MEDIUM (likely) / LOW (uncertain) | each predicted file | mark HIGH / MEDIUM / LOW by match clarity | judgment | prose | - | GAP |
| LP-067 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Blast-radius / impact prediction (advisory, System Twin read-path | File Impact Map settled | per touched subsystem read twin-graph.sh and read-system-contract.sh; the union of both edge groups is the blast radius | deterministic | prose | script:twin-graph.sh | test-twin-graph.sh |
| LP-068 | skills/supervisor-readiness/launch-pad/analyze.md | q: An empty group is the bare label with nothing after the colon | a graph group line is bare | means no edges, not an error | rule | step-scoped | script:twin-graph.sh | test-twin-graph.sh |
| LP-069 | skills/supervisor-readiness/launch-pad/analyze.md | q: When the returned contract has an `incident_history:` list | contract carries incident_history / lacks it | render the latest entry as a last-change warning line / no warning line | deterministic | prose | script:read-system-contract.sh | GAP |
| LP-070 | skills/supervisor-readiness/launch-pad/analyze.md | q: It MUST match the id the builder wrote or both reads silently miss | deriving a subsystem id | use the SYSTEM_CONTRACT id convention verbatim; never abbreviate | rule | step-scoped | - | GAP |
| LP-071 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Graceful fallback (REQUIRED):** when a subsystem has NO verified contract | no verified contract and both graph groups empty | omit the Blast-Radius subsection entirely; emit it only with ≥1 contract or edge | deterministic | prose | - | GAP |
| LP-072 | skills/supervisor-readiness/launch-pad/analyze.md | q: It **never blocks, gates, or serializes** anything | blast-radius prediction exists | advisory only; never blocks, gates or serializes | rule | step-scoped | - | GAP |
| LP-073 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Validator-owned-surfaces check (trigger-gated):** | a task's acceptance depends on a generated/mechanical validation script | add its scanned files to the map, or a may-need-updates note; otherwise skip silently; never trigger by hard-coded filename | judgment | prose | - | GAP |
| LP-074 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Cited-line premise check (advisory, harness-port/03 | the goal / requirement cites path:line refs | resolve against origin/$BASE_BRANCH and judge HOLDS / STALE / UNCLEAR; never changes a verdict; edits mirror preflight-sync signal (d) | judgment | prose | - | GAP |
| LP-075 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Reference extraction:** a ref is a token matching | a token is path:digits with a slash or .ext left side | extract it (range uses first line), strip trailing punctuation, dedupe; domain:port is an accepted false positive | deterministic | prose | - | GAP |
| LP-076 | skills/supervisor-readiness/launch-pad/analyze.md | q: **if that direct lookup fails** (not gated on whether | direct git show lookup fails | resolve by unique suffix match; zero or many ⇒ resolves no, premise UNCLEAR; phrase found elsewhere ⇒ HOLDS (moved), never STALE | deterministic | prose | - | GAP |
| LP-077 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Judgment** (made by you, the running model, from the excerpt alone | excerpt read | HOLDS if present; STALE if absent and the phrase search finds nothing; UNCLEAR otherwise | judgment | prose | - | GAP |
| LP-078 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Honest age column (decision H6):** | computing the as-of column | FETCH_HEAD absent ⇒ never, else find -mmin buckets; check existence first; resolve via git-common-dir; no network call | deterministic | prose | - | GAP |
| LP-079 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Emission:** when ≥1 ref is found, emit `### Cited-line premise check` | ≥1 ref / 0 refs | one table row per ref and one MEDIUM risk row per STALE ref / emit nothing at all | deterministic | prose | - | GAP |
| LP-080 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Touched-file invariants (conditional — whenever the File Impact Map modifies ≥1 existing script):** | the map modifies ≥1 existing script / only creates or non-script edits | read each and record keep/reuse/mirror/fired-by/pinned-by literals / skip silently | judgment | prose | - | test-rule-conformance-seam.sh |
| LP-081 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Closed enumerations and pin mutations (conditional):** | the change adds an enum/status/reason value, or adds/changes test pins | grep a sibling value repo-wide and add closed lists to the map; write one mutation per pin; neither ⇒ skip | judgment | prose | - | test-closed-enum-pins-seam.sh |
| LP-534 | skills/supervisor-readiness/launch-pad/analyze.md | q: **Module layout (every File Impact Map):** | every File Impact Map / a new responsibility lands in a large file or needs a helper 2+ siblings copy | record each MODIFY path's line count; give each new responsibility one home (CREATE / shared module / one-line reason); add an extract row | judgment | prose | - | GAP |
| LP-082 | skills/supervisor-readiness/launch-pad/decompose.md | h: ### Phase 4: DECOMPOSE (Subtask Structure) | after ANALYZE | default to one subtask; split only on a named threshold reason | judgment | prose | - | GAP |
| LP-083 | skills/supervisor-readiness/launch-pad/decompose.md | q: **Subtask id scheme (RULE):** number subtasks **plain numeric, 1-based, sequential** | numbering subtasks | plain numeric 1-based sequential ids in the table and every from: reference; never alpha-suffixed | rule | step-scoped | - | GAP |
| LP-084 | skills/supervisor-readiness/launch-pad/decompose.md | q: Default to a single subtask whose acceptance criteria are the **checklist for one worker** | a threshold reason fires / none fires | split that group off and record the Split reason in Configuration / keep one subtask, no Split reason line | judgment | prose | - | GAP |
| LP-085 | skills/supervisor-readiness/launch-pad/decompose.md | q: derive these from `requires` entries, not free-form prose | analyzing dependencies | derive them from requires entries only | rule | step-scoped | - | GAP |
| LP-086 | skills/supervisor-readiness/launch-pad/decompose.md | q: **LAUNCHABLE:** Empty `requires` + no file overlap with other LAUNCHABLE subtasks | empty requires and no overlap | mark LAUNCHABLE | deterministic | prose | - | GAP |
| LP-087 | skills/supervisor-readiness/launch-pad/decompose.md | q: **BLOCKED:** Non-empty `requires`, OR file overlap with a LAUNCHABLE subtask | non-empty requires or overlap with a LAUNCHABLE subtask | mark BLOCKED | deterministic | prose | - | GAP |
| LP-088 | skills/supervisor-readiness/launch-pad/decompose.md | q: single-subtask brief: 1 batch, 1 worker | brief has a single subtask | 1 batch, 1 worker | deterministic | prose | - | GAP |
| LP-544 | skills/supervisor-readiness/launch-pad/decompose.md | q: Author the brief's `## Context Pack`: one `### Pack N` entry per subtask | every brief, after the parallelism estimate | write one Pack N per subtask (check command, then files with line ranges and why, or files: unnamed with the reason) from the File Impact Map and reads already done; no new reads just for the pack | rule | step-scoped | - | test-context-digest.sh |
| LP-089 | skills/supervisor-readiness/launch-pad/decompose.md | h: #### Provides / Requires / External Requires / Lanes Schema | every subtask | declare provides / requires / external_requires / lanes lists (Plan Reviewer Criteria 12 and 16) | rule | step-scoped | - | test-verify-provides.sh |
| LP-090 | skills/supervisor-readiness/launch-pad/decompose.md | q: **Anchor every contract block with `# Subtask N`** | writing a contract block | anchor with # Subtask N, ### Subtask N or subtask_N:; never a slug key (checked at Phase 5.5 action 1b) | deterministic | prose | script:verify-provides.sh | test-verify-provides.sh |
| LP-091 | skills/supervisor-readiness/launch-pad/decompose.md | q: Purely-deletion subtasks may use `provides: []` but MUST include a justification comment | a subtask is purely deletion | provides: [] with a justification comment on the line above | rule | step-scoped | - | GAP |
| LP-092 | skills/supervisor-readiness/launch-pad/decompose.md | q: Reject vague provides like `"adds feature"` or `"updates code"` | a provides entry is vague | reject; every entry is an addressable kind/path/name | rule | step-scoped | - | GAP |
| LP-538 | skills/supervisor-readiness/launch-pad/decompose.md | q: A provides entry must survive the rest of its subtask | a provides entry is a file a later step of the same subtask deletes (a changelog.d fragment in a subtask that runs the version bump) | name what remains instead (the folded CHANGELOG.md headline); a lane subtask that never bumps lists the fragment | rule | step-scoped | - | GAP |
| LP-093 | skills/supervisor-readiness/launch-pad/decompose.md | q: `external_requires` is for things outside the brief's scope; do NOT cross-reference it from `requires` | an outside-scope dependency | list it in external_requires; requires.from always names a sibling subtask | rule | step-scoped | - | GAP |
| LP-094 | skills/supervisor-readiness/launch-pad/decompose.md | q: A subtask with non-empty `requires` is BLOCKED. | requires is non-empty | show it BLOCKED by its requires.from producers, never LAUNCHABLE | deterministic | prose | - | GAP |
| LP-095 | skills/supervisor-readiness/launch-pad/decompose.md | q: Every subtask MUST also declare `lanes:` (non-empty | every subtask | declare non-empty lanes (same []-with-justification exception) | rule | step-scoped | - | GAP |
| LP-096 | skills/supervisor-readiness/launch-pad/package.md | h: ### Phase 5: PACKAGE (Assemble Brief) | after DECOMPOSE | assemble the Supervisor-Ready Brief from Phases 1-4 | deterministic | prose | - | GAP |
| LP-097 | skills/supervisor-readiness/launch-pad/package.md | q: **Source-requirement provenance (conditional):** If a `source_requirement` path was resolved | source_requirement resolved / not resolved | emit the Source requirement Environment line / omit it, no placeholder | deterministic | prose | - | GAP |
| LP-098 | skills/supervisor-readiness/launch-pad/package.md | q: **Base-commit freshness anchor (unconditional):** | every brief | emit a Base commit line with git rev-parse HEAD inside Environment | deterministic | prose | - | GAP |
| LP-099 | skills/supervisor-readiness/launch-pad/package.md | q: A brief written before this change simply has no `Base commit` line | the brief has no Base commit line | preflight signal (c) degrades silently; never fails brief assembly | deterministic | prose | - | GAP |
| LP-100 | skills/supervisor-readiness/launch-pad/package.md | q: **Shared local services (conditional, from Phase 1 action 8):** When `shared_local_services` was set | shared_local_services set / unset | emit the Shared local services line after Base commit / omit it, no placeholder | deterministic | prose | - | GAP |
| LP-101 | skills/supervisor-readiness/launch-pad/package.md | q: **Home-path rule (scrub-safe briefs | an absolute home path appears anywhere in the brief | write Project home-relative and every home path with a placeholder, or the meta-sync home_path scrub blocks the trail push | rule | step-scoped | - | GAP |
| LP-102 | skills/supervisor-readiness/launch-pad/package.md | q: For each CAUTION finding from Phase 2.5, add a Risk Assessment row | a CAUTION finding / an overridden NO-GO | add a MEDIUM row (HIGH if scope-related) / every NO-GO finding becomes a HIGH risk | deterministic | prose | - | GAP |
| LP-103 | skills/supervisor-readiness/launch-pad/package.md | q: **Prior-churn risk row (conditional, from the Phase 3 churn consult — action 0b).** | churn surfaced on a touched path / nothing surfaced | add a Prior churn row (HIGH on a recurred self_heal_miss, else MEDIUM or LOW) / no row; never changes the verdict | deterministic | prose | - | GAP |
| LP-104 | skills/supervisor-readiness/launch-pad/package.md | q: **Cited-line premise risk row (conditional, from the Phase 3 cited-line premise check — action 10).** | ≥1 STALE ref / none | one MEDIUM row per STALE ref / no row; never changes the verdict | deterministic | prose | - | GAP |
| LP-105 | skills/supervisor-readiness/launch-pad/package.md | q: **Touched-file invariants (conditional, from Phase 3 action 11):** emit | action 11 ran / skipped | emit the section before Subtask Structure stamped with Base commit / emit nothing | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-106 | skills/supervisor-readiness/launch-pad/package.md | q: **Closed enumerations / pin mutations (conditional, from Phase 3 action 12):** | action 12 produced either section | emit it after Touched-file invariants and before Subtask Structure | deterministic | prose | - | test-closed-enum-pins-seam.sh |
| LP-107 | skills/supervisor-readiness/launch-pad/package.md | q: If Phase 2.5 ran, include a `## Feasibility` section | Phase 2.5 ran | include the Feasibility section (verdict + checks table) | deterministic | prose | - | GAP |
| LP-108 | skills/supervisor-readiness/launch-pad/package.md | q: **NEVER emit `cmd:` / bare-shell bullets** | machine-authoring Executable Acceptance | emit corpus-task: bullets only; cmd: is reserved for humans (Criterion 14 flags it) | rule | step-scoped | - | GAP |
| LP-109 | skills/supervisor-readiness/launch-pad/package.md | q: **Affirmative rule** — emit the section when BOTH conditions hold | target is this plugin's repo AND the brief modifies the plugin doc surface / otherwise | emit corpus-task doc-currency-green + version-consistent / omit unless a bundled corpus-task genuinely matches | deterministic | prose | - | GAP |
| LP-110 | skills/supervisor-readiness/launch-pad/package.md | q: **House Rules + `rule:` bullets (conditional, from Phase 3 action 0c).** | applicable_rules non-empty | emit a House Rules section with the reader banner demoted to a blockquote | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-111 | skills/supervisor-readiness/launch-pad/package.md | q: For every `enforcement: must` rule in the block whose `check` is not `(none)` | a must rule with a check | emit a rule: bullet in Executable Acceptance; never relaxes the cmd: prohibition | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-112 | skills/supervisor-readiness/launch-pad/package.md | q: When `applicable_rules` is empty, emit NEITHER | applicable_rules empty | emit neither section nor bullets; brief byte-identical to a rules-free one | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-113 | skills/supervisor-readiness/launch-pad/package.md | q: when the `source_requirement` carries a `## Rule conflicts (open decisions)` section | the source requirement carries Rule conflicts | copy it verbatim after House Rules; never author a Rule override line here | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-114 | skills/supervisor-readiness/launch-pad/package.md | q: **Outcomes Rubric auto-authoring (guarded — fires ONLY on the `/autonomous` producer seam).** | /autonomous inline directive requests authoring (multi-iteration, requirement lacks a rubric) / any other invocation | derive 3-7 diff-checkable bullets into an Outcomes Rubric section / no-op | judgment | prose | - | test-non-interactive-gates-seam.sh |
| LP-115 | skills/supervisor-readiness/launch-pad/package.md | q: **Never when this run cannot ask** (Can't-ask rule | the run cannot ask | no-op even if asked; run takes the no_rubric_in_non_interactive gate | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-116 | skills/supervisor-readiness/launch-pad/package.md | q: **Fallback:** if fewer than 3 diff-checkable bullets are derivable | fewer than 3 bullets derivable | emit no rubric section; note the no-rubric gate | deterministic | prose | - | GAP |
| LP-117 | skills/supervisor-readiness/launch-pad/package.md | q: **MATERIALIZE — scratch file + context digest (unconditional).** | brief assembled (regardless of later Plan Review) | serialize the brief to a scratch file and build the context digest under the shared basename | deterministic | prose | script:build-context-digest.sh | test-context-digest.sh |
| LP-118 | skills/supervisor-readiness/launch-pad/package.md | q: **MATERIALIZE is IDEMPOTENT and RE-RUNNABLE, and it is the ONLY step that writes either artifact.** | any revision after this point (5.5 retry, Phase 6 refine or edit) | re-run MATERIALIZE before re-review or save | rule | step-scoped | - | GAP |
| LP-119 | skills/supervisor-readiness/launch-pad/package.md | q: Compute the job's basename exactly as Phase 6 will | naming the digest | use the same date-slug basename as the eventual brief | rule | step-scoped | - | GAP |
| LP-120 | skills/supervisor-readiness/launch-pad/package.md | q: if it reports a write failure, proceed with brief assembly regardless | digest builder reports a write failure | proceed; a missing digest never blocks Plan Review or save | deterministic | prose | script:build-context-digest.sh | test-context-digest.sh |
| LP-121 | skills/supervisor-readiness/launch-pad/plan-review.md | h: ### Phase 5.5: PLAN REVIEW (Mandatory Gate) | brief assembled | spawn the Plan Reviewer (max 3 spawns) and branch on its decision; the section names its can't-ask status | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-122 | skills/supervisor-readiness/launch-pad/plan-review.md | q: Reuse the scratch file **as last written by Phase 5 step 9 MATERIALIZE** | scratch file present / missing | review the scratch file as MATERIALIZE last wrote it (never re-assemble) / serialize the brief inline as a fallback | deterministic | prose | - | GAP |
| LP-123 | skills/supervisor-readiness/launch-pad/plan-review.md | q: **Gate-parse check (mechanical, before every spawn):** | a parse line is unverifiable, shows provides_count 0 for a listed block, or carries parse_warnings | fix the anchor or quoting, re-run MATERIALIZE, re-check; paste the final lines into the GATE PARSE block | deterministic | prose | script:verify-provides.sh | test-verify-provides.sh |
| LP-124 | skills/supervisor-readiness/launch-pad/plan-review.md | q: a pre-spawn fix consumes no review attempt | a gate-parse fix before spawning | consumes no Plan Review attempt | rule | step-scoped | - | GAP |
| LP-125 | skills/supervisor-readiness/launch-pad/plan-review.md | q: **Fix floor (once, before the first spawn):** | before the first spawn / the resolver exits 2 | resolve the floor (flag > config > MEDIUM) / stop, save nothing, aborted with fix_floor_invalid | deterministic | prose | script:fix-floor.sh resolve | test-fix-floor.sh |
| LP-545 | skills/supervisor-readiness/launch-pad/plan-review.md | q: **Review cap (mechanical, before every spawn):** | before every Plan Review spawn, including each Phase 6 re-review | spawn on `review N/3`; on `confirm 4/3` spawn the one confirming review (the third review was NEEDS_HUMAN only for an owner decision the owner answered, LP-RULE-OVR or LP-EXEC-ACC, nothing BLOCKING/HIGH open); on `exhausted` spawn nothing; never a fifth review | deterministic | prose | script:plan-review-cap.sh next | test-plan-review-cap.sh |
| LP-126 | skills/supervisor-readiness/launch-pad/plan-review.md | q: **PASS carrying an issue at the fix floor (attempt < 3):** | PASS with an at-floor issue (not an executable_acceptance visibility finding) and attempt < 3 | refine it like a FAIL issue, re-run MATERIALIZE, re-spawn (consumes an attempt) on both paths | deterministic | prose | script:fix-floor.sh meets | GAP |
| LP-127 | skills/supervisor-readiness/launch-pad/plan-review.md | q: **PASS** (no issue at the floor, or attempt = 3): Proceed to Phase 6 | PASS with no at-floor issue, or attempt = 3 | proceed to Phase 6 with save enabled; a still-open at-floor issue is listed deferred and never blocks | deterministic | prose | - | GAP |
| LP-128 | skills/supervisor-readiness/launch-pad/plan-review.md | q: **FAIL (attempt < 3):** Fix issues identified in the review | FAIL and attempt < 3 | fix, re-assemble, re-spawn; 17c fixed by honoring the rule, Criterion 20 by rewriting to evidence-file form, never deleting | deterministic | prose | - | test-pr-body-evidence-seam.sh |
| LP-129 | skills/supervisor-readiness/launch-pad/plan-review.md | q: **FAIL (attempt = 3):** Present all unresolved issues to user | FAIL and attempt = 3 | offer Refine offline (blocked) or Discard; never save; the 3-spawn cap is never reset | deterministic | prose | - | GAP |
| LP-130 | skills/supervisor-readiness/launch-pad/plan-review.md | q: **NEEDS_HUMAN:** Proceed to Phase 6, which branches on WHY | NEEDS_HUMAN | Criterion 14 ⇒ action 2a; 17c ⇒ action 2b; other ⇒ generic prompt or needs_human_non_interactive | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-131 | skills/supervisor-readiness/launch-pad/refine-save.md | h: ### Phase 6: REFINE & SAVE (Interactive) | Plan Review allowed save (PASS, or NEEDS_HUMAN with override) | present, refine and save the brief; the section names every Phase 6 can't-ask status | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-132 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **first check whether the escalation is (at least in part) a Criterion 14 `executable_acceptance` issue** | NEEDS_HUMAN carries an executable_acceptance issue / a 17c issue / neither | action 2a / action 2b (after 2a when both) / generic 3-option prompt | deterministic | prose | - | GAP |
| LP-133 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **"Override and save"** — User acknowledges warnings and takes responsibility | user picks Override and save | write the brief to pending/ with a NEEDS_HUMAN (user override) section | deterministic | prose | - | GAP |
| LP-134 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **"Refine further"** — Loop back to fix issues, **re-run Phase 5 step 9 MATERIALIZE** | user picks Refine further on NEEDS_HUMAN | fix, re-run MATERIALIZE, re-run Plan Review | deterministic | prose | - | GAP |
| LP-135 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **"Discard"** — Cancel without saving | user picks Discard | cancel without saving | deterministic | prose | - | GAP |
| LP-136 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **Non-interactive fallback for the generic (non-`executable_acceptance`) NEEDS_HUMAN case:** | generic NEEDS_HUMAN and a non-interactive flag | abort: status aborted, needs_human_non_interactive; never auto-pick an option | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-137 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **Executable Acceptance `cmd:`/bare-bullet NEEDS_HUMAN (Criterion 14).** | a Criterion 14 executable_acceptance issue | quote the flagged bullets verbatim, never paraphrase | rule | step-scoped | - | GAP |
| LP-138 | skills/supervisor-readiness/launch-pad/refine-save.md | q: quoting every flagged bullet verbatim in the question text | interactive run | ask with exactly three options: approve-and-stamp / strip-cmd-bullets / discard | deterministic | prose | - | GAP |
| LP-139 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **`approve-and-stamp`** — compute the current stamp | user picks approve-and-stamp | write the Executable Acceptance Approved stamp into Configuration, re-run MATERIALIZE and Plan Review (consumes an attempt) | deterministic | prose | script:exec-acceptance-hash.sh | test-exec-acceptance-hash.sh |
| LP-140 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **`strip-cmd-bullets`** — remove every flagged | user picks strip-cmd-bullets | remove flagged cmd:/bare bullets (keep corpus-task:/rule:/verify:, alias qa-executor:), re-run MATERIALIZE and Plan Review | deterministic | prose | - | GAP |
| LP-141 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **`discard`** — Cancel without saving (`status: discarded`). | user picks discard (action 2a) | cancel without saving; status discarded | deterministic | prose | - | GAP |
| LP-142 | skills/supervisor-readiness/launch-pad/refine-save.md | q: and never proceed with an unreviewed executable brief — automatically strip | non-interactive run with a Criterion 14 issue | auto-strip the flagged bullets, re-run MATERIALIZE and Plan Review, record cmd_bullets_stripped_non_interactive | deterministic | prose | - | GAP |
| LP-143 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **Idempotency / cap exhaustion:** both branches consume an attempt | the 3-spawn cap is exhausted | fall through to the FAIL x3 handling (action 4) rather than loop | deterministic | prose | - | GAP |
| LP-144 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **House-rule override NEEDS_HUMAN (Criterion 17c).** | a rule_conformance issue whose description starts 17c: | quote it verbatim and resolve per rule id | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-145 | skills/supervisor-readiness/launch-pad/refine-save.md | q: per flagged rule id, `header: "LP-RULE-OVR"` | interactive run | one human-only question (header LP-RULE-OVR) per flagged id with three options | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-146 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **`record-override`** — the answer's note is the owner's reason | owner picks record-override / note empty | write the Rule override line verbatim into Rule conflicts / record nothing and ask again | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-147 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **`honor-rule`** — revise the contradicting AC, design or scope text | owner picks honor-rule | revise the brief so it honors the rule | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-148 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **`discard`** — cancel without saving (`status: discarded`). | owner picks discard (action 2b) | cancel without saving; status discarded | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-149 | skills/supervisor-readiness/launch-pad/refine-save.md | q: After `record-override` or `honor-rule`, **re-run Phase 5 step 9 MATERIALIZE** | after record-override or honor-rule | re-run MATERIALIZE and Plan Review (consumes an attempt; at the cap plan-review-cap.sh may grant the one confirming review; exhausted ⇒ action 4) | deterministic | prose | - | GAP |
| LP-150 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **Cannot ask** (Can't-ask rule): write no override and revise nothing | 17c conflict and the run cannot ask | write and revise nothing, save nothing; aborted, summary leads rule_conflict_non_interactive | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-151 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **Never author an override.** A `Rule override:` line reaches the brief only | any refine loop | a Rule override line comes only from the source requirement or the owner's answer, never from FAIL/at-floor refine | rule | step-scoped | - | test-rule-conformance-seam.sh |
| LP-152 | skills/supervisor-readiness/launch-pad/refine-save.md | q: If Plan Review returned PASS: use | PASS with zero issues / PASS with any issue or note | ask with header LP-SAVE / ask with header LP-SAVE-NOTE; both are `auto` gates (LP-SAVE-NOTE by owner decision, never policy-answered), so each is asked only when its auto answer escalates (LP-539) | deterministic | prose | script:lane-policy.sh | test-lane-policy.sh |
| LP-539 | skills/supervisor-readiness/launch-pad/refine-save.md | q: Auto answer first — only when this run could ask | a Plan Review PASS on a run that could ask (MI, HR) | `gate-auto.sh decide` over the offered labels, the PASS's highest issue severity and the File Impact Map paths (`--risk-paths`): `answer Save and exit` ⇒ `gate-auto.sh record` (`auto-answered`) and save with no question; `ask <trigger>` ⇒ record `auto-escalated` and ask; the Cannot-ask branches are unchanged | deterministic | prose | script:gate-auto.sh decide | test-lane-policy.sh |
| LP-153 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **"Save and exit"** — Write brief to `.supervisor/jobs/pending/{date}-{slug}.md` | user picks Save and exit | write the brief to pending/ and output the /supervisor job command | deterministic | prose | - | GAP |
| LP-154 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **"Refine further"** — Ask clarifying questions, update sections | user picks Refine further on PASS | update, re-run MATERIALIZE, re-run Plan Review before save (the PASS is void once mutated) | deterministic | prose | - | GAP |
| LP-155 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **"Edit sections"** — User specifies what to change | user picks Edit sections | edit in place, re-run MATERIALIZE, re-run Plan Review before save | deterministic | prose | - | GAP |
| LP-156 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **Corner case:** if the PASS landed on the 3rd (final) spawn | PASS on the 3rd spawn | offer only Save and exit (unmutated) or Discard | deterministic | prose | - | GAP |
| LP-157 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **explicit `--non-interactive`/`--non-interactive-fallback` set:** "Save and exit" | PASS and an explicit non-interactive flag | save the unmutated PASSed brief, noted saved_on_pass_non_interactive; never Refine/Edit | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-158 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **Cannot ask only because this is a subagent (no flag):** | PASS, running as a subagent, no flag | save nothing; aborted with save_requires_flag_non_interactive, scratch path in output | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-159 | skills/supervisor-readiness/launch-pad/refine-save.md | q: If Plan Review returned FAIL (after 3 attempts — the cap is exhausted) | FAIL after 3 attempts | ask with 2 options; FAIL never enables save; cap never reset | deterministic | prose | - | GAP |
| LP-160 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **"Refine offline"** — Exit without saving (`status: blocked`) | user picks Refine offline | exit without saving; status blocked | deterministic | prose | - | GAP |
| LP-161 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **"Discard"** — Cancel without saving (`status: discarded`) | user picks Discard after FAIL x3 | cancel; status discarded | deterministic | prose | - | GAP |
| LP-162 | skills/supervisor-readiness/launch-pad/refine-save.md | q: `status: blocked, status_reason: "plan_review_fail_non_interactive"` (the Refine-offline outcome | FAIL x3 and the run cannot ask | status blocked, plan_review_fail_non_interactive; nothing saved | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-163 | skills/supervisor-readiness/launch-pad/refine-save.md | q: Create `.supervisor/jobs/pending/` directory if not exists | on save | mkdir -p pending/, write the date-slug brief, confirm the path | deterministic | prose | - | GAP |
| LP-164 | skills/supervisor-readiness/launch-pad/refine-save.md | q: Output the exact Supervisor command for a fresh-context session | after save | print the /supervisor job command | deterministic | prose | - | GAP |
| LP-165 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **Propose project-memory candidates (human-gated, optional):** | durable, decision-changing facts learned and not already recorded | propose each individually; write each approved fact with write-project-memory.sh --confirm | judgment | prose | script:write-project-memory.sh | test-project-memory.sh |
| LP-166 | skills/supervisor-readiness/launch-pad/refine-save.md | q: **Never auto-write** — memory promotion is human-gated. | writing memory | only after explicit approval and with --confirm; the writer refuses without it | rule | step-scoped | script:write-project-memory.sh | test-project-memory.sh |
| LP-167 | skills/supervisor-readiness/launch-pad/refine-save.md | q: Cannot ask (Can't-ask rule) ⇒ write nothing; list the candidates under `memory_candidates_deferred_non_interactive` | memory candidates and the run cannot ask | write nothing; list them as memory_candidates_deferred_non_interactive | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-168 | skills/supervisor-readiness/launch-pad/refine-save.md | q: If environment has BLOCKERS from Phase 1: output fix instructions, don't offer save | Phase 1 BLOCKERS | output fix instructions; no save offered | deterministic | prose | - | GAP |
| LP-169 | skills/supervisor-readiness/launch-pad/refine-save.md | q: If Plan Review did not pass (FAIL after 3 attempts): don't offer save | FAIL after 3 attempts | no save; only Refine offline or Discard | deterministic | prose | - | GAP |
| LP-170 | skills/supervisor-readiness/launch-pad/refine-save.md | q: If Plan Review returned NEEDS_HUMAN for a non-`executable_acceptance` reason | generic NEEDS_HUMAN | offer Override and save / Refine further / Discard; non-interactive ⇒ needs_human_non_interactive | deterministic | prose | - | GAP |
| LP-171 | skills/supervisor-readiness/launch-pad/refine-save.md | q: If Plan Review returned NEEDS_HUMAN for a Criterion 17c house-rule conflict (action 2b) | 17c NEEDS_HUMAN | offer record-override / honor-rule / discard; non-interactive ⇒ rule_conflict_non_interactive | deterministic | prose | - | GAP |
| LP-172 | skills/supervisor-readiness/launch-pad/refine-save.md | q: If Plan Review returned NEEDS_HUMAN for a Criterion 14 `executable_acceptance` reason (action 2a) | Criterion 14 NEEDS_HUMAN | interactive 3 options; non-interactive auto-strip and re-review; never an unreviewed executable brief | deterministic | prose | - | GAP |
| LP-173 | skills/supervisor-readiness/launch-pad/refine-save.md | q: Slug derived from goal (lowercase, hyphens, max 40 chars) | naming the brief | slug lowercase, hyphenated, at most 40 chars | rule | step-scoped | - | GAP |
| LP-174 | skills/supervisor-readiness/launch-pad/refine-save.md | q: Date in ISO format (YYYY-MM-DD) | naming the brief | ISO date prefix | rule | step-scoped | - | GAP |
| LP-175 | agents/launch-pad.md | h: ### Phase 7: EMIT LAUNCH_PAD_RESULT (Required, Non-Interactive) | every invocation, abort paths included | emit one LAUNCH_PAD_RESULT block as the last structured output | deterministic | prose | script:validate-launch-pad-result.py | test-result-validators.sh |
| LP-550 | agents/launch-pad.md | q: **Trial note (whatever the status):** | every Phase 7, whatever the status | run `requirement-check.sh note --root <project root>` and print its line, if any, before the plain summary; counts only, never in the summary field, the status or the block | deterministic | prose | script:requirement-check.sh note | test-requirement-check.sh |
| LP-176 | agents/launch-pad.md | q: **`saved`** — Phase 6 chose "Save and exit" OR "Override and save" | Save and exit or Override and save wrote the brief | status saved | deterministic | prose | - | GAP |
| LP-177 | agents/launch-pad.md | q: **`discarded`** — Phase 6 chose "Discard"; no file written. | Phase 6 Discard | status discarded | deterministic | prose | - | GAP |
| LP-178 | agents/launch-pad.md | q: **`blocked`** — Phase 1 had BLOCKERS that suppressed the save offer | Phase 1 BLOCKERS, or FAIL x3 then Refine offline / no choice | status blocked; an explicit Discard always wins (FAIL x3 then Discard is discarded) | deterministic | prose | - | GAP |
| LP-179 | agents/launch-pad.md | q: **`aborted`** — User aborted the run mid-flight | in-session abort, or /autonomous cleanup after rubric-dropped | status aborted (a killed session emits nothing) | deterministic | prose | - | GAP |
| LP-180 | agents/launch-pad.md | q: When `status: saved` → the exact path of the file written in Phase 6 | status saved / any other status | saved_brief_path is the written file's path / the literal YAML null, never the string or empty | deterministic | prose | script:validate-launch-pad-result.py | test-result-validators.sh |
| LP-181 | agents/launch-pad.md | q: Compose `summary`: a single line, ≤ 200 characters | composing the summary / a can't-ask branch decided the outcome | one line of at most 200 chars / the line starts with that branch's named status (read by /autonomous PLAN step 4) | deterministic | prose | script:validate-launch-pad-result.py | GAP |
| LP-182 | agents/launch-pad.md | q: **Compute the additive `cmd_bullets_stripped_non_interactive` field | the non-interactive auto-strip removed ≥1 bullet / any other case | emit true / omit the field entirely, never false | deterministic | prose | script:validate-launch-pad-result.py | GAP |
| LP-183 | agents/launch-pad.md | q: Emit the YAML block verbatim as the **last** structured output of the run | inline slash-command run / agent-runner run | consumers read the last block / the stop hook validates the same block | deterministic | prose | script:validate-launch-pad-result.py | test-result-validators.sh |
| LP-184 | agents/launch-pad.md | q: `validate-launch-pad-result.py` enforces the schema | status saved / otherwise / any extra field | saved_brief_path non-empty and existing on disk / literal null / the one additive exception only, invent no field | rule | script:validate-launch-pad-result.py | script:validate-launch-pad-result.py | test-result-validators.sh |
| LP-185 | agents/launch-pad.md | h: ### Token Budget | every run | keep phase outputs compact; at most 3 Plan Reviewer spawns per session; no state file | rule | global | - | GAP |
| LP-186 | agents/launch-pad.md | q: Accepted as either spelling so a caller forwarding | --non-interactive or --non-interactive-fallback passed | treat both spellings identically (a subagent run has the same effect) | deterministic | prose | - | GAP |
| LP-187 | agents/launch-pad.md | q: CLAUDE.md missing \| BLOCKER: output instructions to create one | CLAUDE.md missing | BLOCKER with create instructions | deterministic | prose | - | GAP |
| LP-188 | agents/launch-pad.md | q: Git state has conflicts \| BLOCKER: output resolution instructions | git conflicts | BLOCKER with resolution instructions | deterministic | prose | - | GAP |
| LP-189 | agents/launch-pad.md | q: gh not authenticated \| WARNING: note PR creation will fail | gh not authenticated | WARNING noting PR creation will fail | deterministic | prose | - | GAP |
| LP-190 | agents/launch-pad.md | q: Orphaned worktrees \| WARNING: output cleanup commands | orphaned worktrees | WARNING with cleanup commands | deterministic | prose | - | GAP |
| LP-191 | agents/launch-pad.md | q: Goal too vague after 2 rounds \| Save what we have with LOW confidence markers | goal still vague after 2 rounds | save what exists with LOW confidence markers | judgment | prose | - | GAP |
| LP-192 | agents/launch-pad.md | q: No files found matching goal \| Flag as greenfield, estimate new file structure | no files match the goal | flag greenfield and estimate a new file structure | judgment | prose | - | GAP |
| LP-193 | agents/launch-pad.md | q: Feasibility NO-GO (Phase 2.5) \| Present reason + suggestion | feasibility NO-GO | present reason + suggestion; offer Override / Revise (max 1) / Abort | deterministic | prose | - | GAP |
| LP-194 | agents/launch-pad.md | q: Environment validated (or --skip-validation acknowledged) | before offering save | environment validated or skip acknowledged | rule | step-scoped | - | GAP |
| LP-195 | agents/launch-pad.md | q: Feasibility check passed (GO, CAUTION acknowledged, or NO-GO user-overridden) | before offering save | feasibility GO, CAUTION acknowledged, or NO-GO overridden | rule | step-scoped | - | GAP |
| LP-196 | agents/launch-pad.md | q: File impact map includes only verified paths | before offering save | impact map holds only verified paths, each with a confidence level | rule | step-scoped | - | GAP |
| LP-197 | agents/launch-pad.md | q: Subtask count follows `skills/supervisor-readiness/SKILL.md` §"Decomposition Threshold" | before offering save | default 1 subtask; a split only for a named reason recorded as Split reason | rule | step-scoped | - | GAP |
| LP-198 | agents/launch-pad.md | q: Parallelism analysis is conservative (no false LAUNCHABLE) | before offering save | no false LAUNCHABLE | rule | step-scoped | - | GAP |
| LP-199 | agents/launch-pad.md | q: Plan Review gate cleared — PASS, or NEEDS_HUMAN with explicit user override | before offering save | Plan Review PASS, or NEEDS_HUMAN with explicit override | rule | step-scoped | - | GAP |
| LP-200 | agents/launch-pad.md | h: ### Agent memory write permission | the agent wants to persist a memory | never write its own agent-memory store; write proposals only, via the confirm-gated sole writer | rule | global | script:write-agent-memory.sh | test-agent-memory-permission.sh |
| LP-201 | agents/launch-pad.md | q: **The proposal trigger is SURPRISE-ONLY:** | something contradicted an expectation and would have changed a decision / otherwise | propose / do not propose (not once per run) | judgment | prose | - | test-agent-memory-permission.sh |
| LP-202 | agents/launch-pad.md | q: **Bash is not restricted by the harness** | tool restrictions appear to forbid store writes | treat the no-write rule as a prompt-level contract regardless | rule | global | - | test-agent-memory-permission.sh |
| LP-203 | agents/launch-pad.md | q: **To propose:** write one file to | proposing a memory | write one file to the gitignored proposals dir with agent/name/description/source, then stop | deterministic | prose | - | GAP |
| LP-204 | commands/launch-pad.md | q: **Execute this workflow inline as the main thread.** | /launch-pad invoked | run inline on the main thread; never delegate to the runner (a delegated subagent cannot ask and spends nesting depth) | rule | global | - | GAP |
| LP-205 | commands/launch-pad.md | q: You MUST still spawn the `plan-reviewer` child agent via the Task tool at the Plan Review gate | inline execution reaches Plan Review | still spawn the plan-reviewer child; never self-validate on the main thread | rule | global | - | GAP |
| LP-206 | commands/launch-pad.md | q: A PASS carrying an issue at the floor is refined and re-reviewed | --fix-floor given / invalid value | refine at-floor PASS issues (one attempt each), save with issues deferred once attempts run out / abort fix_floor_invalid | deterministic | prose | script:fix-floor.sh resolve | test-fix-floor.sh |
| LP-207 | commands/launch-pad.md | q: forwarded from `/autonomous`'s own `--non-interactive-fallback` flag (accepts either spelling) | either non-interactive spelling passed | every question gate takes its named can't-ask branch; a subagent run has the same effect | deterministic | prose | - | GAP |
| LP-208 | commands/launch-pad.md | h: ### Why Use Launch Pad? | choosing Launch Pad | rationale: frees planning context, enables plan review, pre-flight validation, overlap analysis, clean handoff, early infeasibility | story | rationale:docs/rationale/launch-pad-autonomous.md#why-use-launch-pad | - | GAP |
| LP-209 | commands/launch-pad.md | q: **Note:** "Save and exit" is disabled when Plan Review returns FAIL | Plan Review FAIL | Save and exit disabled; after FAIL x3 only Refine offline or Discard; cap never reset | deterministic | prose | - | GAP |
| LP-210 | commands/launch-pad.md | h: ### Step 1: Run Launch Pad | user starts | run /launch-pad with a goal (usage walkthrough) | story | rationale:docs/rationale/launch-pad-autonomous.md#step-1-run-launch-pad | - | GAP |
| LP-211 | commands/launch-pad.md | h: ### Step 2: Review the Brief | brief presented | user checks criteria, impact map, subtask boundaries, parallelism | story | rationale:docs/rationale/launch-pad-autonomous.md#step-2-review-the-brief | - | GAP |
| LP-212 | commands/launch-pad.md | h: ### Step 3: Refine or Save | brief reviewed | user picks Save and exit / Refine further / Edit sections | story | rationale:docs/rationale/launch-pad-autonomous.md#step-3-refine-or-save | - | GAP |
| LP-213 | commands/launch-pad.md | h: ### Step 4: Start Fresh Session | brief saved | run /supervisor job in a new session | story | rationale:docs/rationale/launch-pad-autonomous.md#step-4-start-fresh-session | - | GAP |
| LP-214 | commands/launch-pad.md | h: ### When to Use Launch Pad vs Direct Supervisor | complex (>3 subtasks) or plan review wanted / simple, resume or quick fix | /launch-pad then /supervisor job / /supervisor directly (or --continue) | judgment | rationale:docs/rationale/launch-pad-autonomous.md#when-to-use-launch-pad-vs-direct-supervisor | - | GAP |
| LP-215 | commands/launch-pad.md | q: **Git repository:** Project must be a git repo | not a git repo | prerequisite fails | rule | global | - | GAP |
| LP-216 | commands/launch-pad.md | q: **CLAUDE.md:** Should exist for best results (Launch Pad warns if missing) | CLAUDE.md missing | Launch Pad warns | rule | global | - | GAP |
| LP-217 | commands/launch-pad.md | q: **Use `--discovery` for vague goals:** | goal is vague | pass --discovery to force full discovery | judgment | prose | - | GAP |
| LP-218 | commands/launch-pad.md | q: **Start fresh session for Supervisor:** The whole point is clean context | about to run the brief | never run /supervisor job in the same session | rule | global | - | GAP |
| LP-219 | commands/launch-pad.md | q: **One brief per task:** Don't try to pack multiple goals into one brief | several goals | one brief per goal | rule | global | - | GAP |
| LP-220 | commands/launch-pad.md | q: **Check the risk assessment:** Known risks are documented | HIGH risks listed | address them before launching Supervisor | judgment | prose | - | GAP |
| LP-221 | commands/launch-pad.md | q: **"BLOCKER: CLAUDE.md missing"** | CLAUDE.md-missing BLOCKER | create a CLAUDE.md with tech stack, structure, key patterns | deterministic | prose | - | GAP |
| LP-222 | commands/launch-pad.md | q: **"File impact map seems wrong"** | wrong file predictions | choose Edit sections to correct them | judgment | prose | - | GAP |
| LP-223 | commands/launch-pad.md | q: **"Too many subtasks (>7)"** | more than 7 subtasks | split into several Launch Pad runs or Refine further to narrow scope | judgment | prose | - | GAP |
| LP-224 | commands/launch-pad.md | q: **"All subtasks marked BLOCKED"** | every subtask BLOCKED | check dependencies; Edit sections to adjust parallelism | judgment | prose | - | GAP |
| LP-225 | commands/launch-pad.md | q: **"Brief is stale (>24h old)"** | brief older than 24h | Supervisor warns; re-run Launch Pad if the codebase changed | judgment | prose | - | GAP |
| LP-226 | commands/launch-pad.md | h: ### Core Principles | every run (command mirror) | plan-first principles mirror the agent | rule | global | - | GAP |
| LP-227 | commands/launch-pad.md | q: **Plan, don't execute:** Never invoke Supervisor | always | save the brief; never invoke Supervisor | rule | global | - | GAP |
| LP-228 | commands/launch-pad.md | q: **Conservative parallelism:** Only mark subtasks LAUNCHABLE | subtask overlaps | not LAUNCHABLE | rule | global | - | GAP |
| LP-229 | commands/launch-pad.md | q: **Verify everything:** Confirm every file path exists | path enters impact map | confirm it exists | rule | global | - | GAP |
| LP-230 | commands/launch-pad.md | q: **Interactive refinement:** Always present brief for user review | before saving | present for review | rule | global | - | GAP |
| LP-231 | commands/launch-pad.md | h: ### Inputs | run starts (command mirror) | input enumeration | story | rationale:docs/rationale/launch-pad-autonomous.md#launch-pad-inputs | - | GAP |
| LP-232 | commands/launch-pad.md | q: is a path **under `.supervisor/requirements/`** ending in `.md` that resolves with `test -f` | goal value is a .md path under .supervisor/requirements/ | read it as the requirement source; other paths stay literal | deterministic | prose | - | GAP |
| LP-233 | commands/launch-pad.md | h: ### Outputs | run completes (command mirror) | output enumeration | story | rationale:docs/rationale/launch-pad-autonomous.md#launch-pad-outputs | - | GAP |
| LP-234 | commands/launch-pad.md | h: ### Critical Rules | every run (command mirror) | critical rules mirror the agent | rule | global | - | GAP |
| LP-235 | commands/launch-pad.md | q: **If environment has blockers:** output fix instructions | BLOCKERS | fix instructions, no save | deterministic | prose | - | GAP |
| LP-236 | commands/launch-pad.md | q: **Can't-ask rule:** this run cannot ask when | flag set or running as a subagent | named can't-ask branches; must stay byte-identical to the agent's rule | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-237 | commands/launch-pad.md | q: **Never invent files/APIs/paths** — ask if unsure | unsure about a file/API/path | ask; never invent | rule | global | - | GAP |
| LP-543 | commands/launch-pad.md | q: **Phase lines:** every phase ends with | every phase ends (command mirror) | run launch-pad-phase.sh <id> <verdict>; Phase 7 runs it before LAUNCH_PAD_RESULT | rule | global | script:launch-pad-phase.sh | test-launch-pad-phase.sh |
| LP-552 | commands/launch-pad.md | q: **Trial note (whatever the status):** | the end of every run (command mirror) | run `requirement-check.sh note --root <project root>` and print its line, if any, before the plain summary; counts only, never in the summary field, the status or the block | deterministic | prose | script:requirement-check.sh note | test-requirement-check.sh |
| LP-238 | commands/launch-pad.md | q: **Feasibility gate (Phase 2.5)** — soft gate | NO-GO / CAUTION | stop (overridable) / feed Risk Assessment | deterministic | prose | - | GAP |
| LP-239 | commands/launch-pad.md | h: ### Phase 1: VALIDATE (Environment Readiness) | start (command mirror) | environment checks | deterministic | prose | - | GAP |
| LP-240 | commands/launch-pad.md | q: Report blockers (must fix) vs warnings (can proceed) | a check fails | BLOCKER must be fixed; WARNING may proceed | deterministic | prose | - | GAP |
| LP-241 | commands/launch-pad.md | q: Skip if `--skip-validation` flag is set. | --skip-validation | skip Phase 1 | deterministic | prose | - | GAP |
| LP-242 | commands/launch-pad.md | h: ### Phase 2: DISCOVER (Requirement Refinement) | after VALIDATE (command mirror) | requirement refinement | deterministic | prose | - | GAP |
| LP-243 | commands/launch-pad.md | q: **Resolve requirement-file input (do FIRST):** | .md under .supervisor/requirements/ passing test -f | read it; any other value literal; a failing path falls back and is noted | deterministic | prose | - | GAP |
| LP-551 | commands/launch-pad.md | q: **Requirement check trial (right after step 0, only when it recorded `source_requirement`):** | step 0 recorded a source_requirement (command mirror) | run `requirement-check.sh start '<source_requirement>' --root '<project root>'` once and go straight on; it exits 0 and prints nothing, and nothing it records changes a question, the brief, the result or the status; a literal-string goal runs none | deterministic | prose | script:requirement-check.sh start | test-requirement-check.sh |
| LP-244 | commands/launch-pad.md | q: If goal is vague (and no requirement file supplied criteria) | vague goal | product discovery, max 2 rounds of questions | judgment | prose | - | GAP |
| LP-245 | commands/launch-pad.md | q: If goal is clear (or a requirement file was read): extract acceptance criteria directly | clear goal | extract criteria directly | judgment | prose | - | GAP |
| LP-246 | commands/launch-pad.md | q: a criterion whose evidence would live in the PR body (a carried-forward one included) is written in the evidence-file form instead | PR-body evidence criterion | evidence-file form, its file a File Impact Map create | rule | step-scoped | - | test-pr-body-evidence-seam.sh |
| LP-247 | commands/launch-pad.md | q: If `--discovery` flag: force full discovery even if goal seems clear | --discovery | force full discovery | deterministic | prose | - | GAP |
| LP-248 | commands/launch-pad.md | h: ### Phase 2.5: FEASIBILITY (Soft Gate) | after DISCOVER (command mirror) | five checks; section names no_go_non_interactive | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-249 | commands/launch-pad.md | q: **Tech Stack Compatibility** — goal matches project's stack? | stack mismatch | NO-GO / CAUTION | judgment | prose | - | GAP |
| LP-250 | commands/launch-pad.md | q: **Dependency Availability** — required libs/services present or addable? | dependency missing | NO-GO / CAUTION | judgment | prose | - | GAP |
| LP-251 | commands/launch-pad.md | q: **Architecture Fit** — goal aligns with CLAUDE.md architecture? | architecture misfit | NO-GO / CAUTION | judgment | prose | - | GAP |
| LP-252 | commands/launch-pad.md | q: **Scope vs Supervisor Capability** — Does the goal fit the single-agent default | too large / borderline | NO-GO / CAUTION | judgment | prose | - | GAP |
| LP-253 | commands/launch-pad.md | q: **Hard Blockers** — migration framework, credentials, missing modules? | hard blocker | NO-GO / CAUTION | judgment | prose | - | GAP |
| LP-254 | commands/launch-pad.md | q: GO → proceed silently | GO | proceed silently | deterministic | prose | - | GAP |
| LP-255 | commands/launch-pad.md | q: CAUTION → proceed, findings injected into Risk Assessment | CAUTION | proceed; inject findings into Risk Assessment | deterministic | prose | - | GAP |
| LP-256 | commands/launch-pad.md | q: Override / Revise (max 1 loop back to Phase 2) / Abort | NO-GO | stop and ask: Override / Revise (max 1) / Abort | deterministic | prose | - | GAP |
| LP-257 | commands/launch-pad.md | q: NO-GO + cannot ask (Can't-ask rule) → `status: aborted, status_reason: "no_go_non_interactive"` | NO-GO and cannot ask | aborted no_go_non_interactive; no option auto-picked | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-258 | commands/launch-pad.md | q: **Fallback:** Sparse CLAUDE.md → checks 1-3 default to CAUTION | sparse CLAUDE.md | checks 1-3 default to CAUTION | deterministic | prose | - | GAP |
| LP-541 | commands/launch-pad.md | h: ### Phase 2.7: APPROACH (conditional) | after FEASIBILITY (command mirror): a trigger / no trigger | one entry per trigger, LP-APPROACH on a tie or a T1 dependency / no section | deterministic | prose | - | GAP |
| LP-259 | commands/launch-pad.md | h: ### Phase 3: ANALYZE (Codebase Impact Estimation) | after FEASIBILITY (command mirror) | impact estimation | deterministic | prose | - | GAP |
| LP-260 | commands/launch-pad.md | q: Detect file overlap between groups (overlap = must serialize) | groups overlap | must serialize | rule | step-scoped | - | GAP |
| LP-261 | commands/launch-pad.md | q: Mark confidence: HIGH / MEDIUM / LOW | each prediction | mark confidence | judgment | prose | - | GAP |
| LP-262 | commands/launch-pad.md | q: Touched-file invariants (conditional — the File Impact Map modifies ≥1 existing script) | the map modifies an existing script | record grounded invariants per modified file | judgment | prose | - | test-rule-conformance-seam.sh |
| LP-263 | commands/launch-pad.md | q: Closed enumerations and pin mutations (conditional | adds an enum/status value or test pins | closed lists via sibling grep; one mutation per pin | judgment | prose | - | test-closed-enum-pins-seam.sh |
| LP-535 | commands/launch-pad.md | q: Module layout (every File Impact Map): each MODIFY path's line count at base | every File Impact Map (command mirror) | line counts, one home per new responsibility, extract row for a copied helper | judgment | prose | - | GAP |
| LP-264 | commands/launch-pad.md | h: ### Phase 4: DECOMPOSE (Subtask Structure) | after ANALYZE (command mirror) | decomposition | judgment | prose | - | GAP |
| LP-265 | commands/launch-pad.md | q: **Subtask id scheme (RULE):** plain numeric, 1-based, sequential | numbering subtasks | plain numeric 1-based sequential, never alpha-suffixed | rule | step-scoped | - | GAP |
| LP-266 | commands/launch-pad.md | q: Default to a single subtask whose acceptance criteria are the checklist for one worker | a threshold reason fires / none | split and record Split reason / one subtask | judgment | prose | - | GAP |
| LP-267 | commands/launch-pad.md | q: Compute parallelism: LAUNCHABLE (no deps + no overlap) vs BLOCKED | no deps and no overlap / otherwise | LAUNCHABLE / BLOCKED | deterministic | prose | - | GAP |
| LP-268 | commands/launch-pad.md | h: ### Phase 5: PACKAGE (Assemble Brief) | after DECOMPOSE (command mirror) | assemble the brief | deterministic | prose | - | GAP |
| LP-269 | commands/launch-pad.md | q: For each Phase 2.5 CAUTION finding, add a Risk Assessment row | CAUTION finding / overridden NO-GO | Feasibility risk row / HIGH risk | deterministic | prose | - | GAP |
| LP-270 | commands/launch-pad.md | q: When Phase 3 step 8 ran, emit `## Touched-file invariants` | step 8 ran / not | emit the section before Subtask Structure / none | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-271 | commands/launch-pad.md | q: When Phase 3 step 9 ran, emit | step 9 ran / not | emit Closed enumerations / Pin mutations / neither | deterministic | prose | - | test-closed-enum-pins-seam.sh |
| LP-272 | commands/launch-pad.md | q: When the source requirement carries a `## Rule conflicts (open decisions)` section | the source requirement carries Rule conflicts | copy verbatim after House Rules; never author a Rule override line | deterministic | prose | - | GAP |
| LP-273 | commands/launch-pad.md | h: ### Phase 5.5: PLAN REVIEW (Mandatory Gate) | brief assembled (command mirror) | spawn the Plan Reviewer | deterministic | prose | - | GAP |
| LP-274 | commands/launch-pad.md | q: Plan Reviewer checks every review criterion | each conditional criterion's gating section/field/claim absent / present | skip it silently / run it (17 on pasted rules, 18 on script edits, 19 on enum/pin, 20 on PR-body evidence, 21 on a MODIFY path at or past the module-layout threshold) | deterministic | prose | - | test-closed-enum-pins-seam.sh |
| LP-275 | commands/launch-pad.md | q: PASS with an issue at the fix floor | PASS with an at-floor issue and attempt < 3 | refine like a FAIL issue, re-spawn (consumes an attempt) | deterministic | prose | - | GAP |
| LP-276 | commands/launch-pad.md | q: PASS → proceed to Phase 6 (save enabled | PASS | proceed with save enabled; open at-floor issue deferred | deterministic | prose | - | GAP |
| LP-277 | commands/launch-pad.md | q: FAIL (attempt < 3) → fix issues (a Criterion 20 PR-body criterion is rewritten | FAIL and attempt < 3 | fix (rewrite Criterion 20 criteria, never delete), re-assemble, re-spawn | deterministic | prose | - | test-pr-body-evidence-seam.sh |
| LP-278 | commands/launch-pad.md | q: FAIL (attempt = 3) → present issues, offer (`LP-FAIL`) "Refine offline" | FAIL and attempt = 3 | Refine offline (blocked) or Discard; no save; cap never reset | deterministic | prose | - | GAP |
| LP-279 | commands/launch-pad.md | q: NEEDS_HUMAN → present issues, offer (`LP-NEEDHUMAN`) "Override and save" | NEEDS_HUMAN generic / 17c conflict | Override and save / Refine / Discard; 17c ⇒ record-override / honor-rule / discard, rule_conflict_non_interactive when it cannot ask | deterministic | prose | - | test-rule-conformance-seam.sh |
| LP-280 | commands/launch-pad.md | h: ### Phase 6: REFINE & SAVE (Interactive) | review allowed save (command mirror) | refine and save | deterministic | prose | - | GAP |
| LP-281 | commands/launch-pad.md | q: Options: Save (PASS or user override) / Refine / Edit / Discard | presenting the brief | offer Save / Refine / Edit / Discard | deterministic | prose | - | GAP |
| LP-282 | commands/launch-pad.md | q: On save: `mkdir -p .supervisor/jobs/pending`, write `{date}-{slug}.md` | on save | create pending/ and write the date-slug brief; print the /supervisor command | deterministic | prose | - | GAP |
| LP-283 | commands/launch-pad.md | q: If blockers exist or Plan Review FAIL: don't offer save | blockers or FAIL | do not offer save | deterministic | prose | - | GAP |
| LP-284 | commands/launch-pad.md | q: Brief follows complete template (9 required sections, plus optional Feasibility) | before offering save | brief follows the complete template | rule | step-scoped | - | GAP |
| LP-285 | commands/launch-pad.md | q: Plan Review gate cleared — PASS, or NEEDS_HUMAN with explicit user override | before offering save | Plan Review PASS or overridden NEEDS_HUMAN | rule | step-scoped | - | GAP |
| LP-286 | skills/autonomous-loop/SKILL.md | q: The loop owns no schema, mutates no agent. | always | read SUPERVISOR_RESULT and three dirs; write only the session dir, fresh requirement files and one session log line | rule | global | - | GAP |
| LP-287 | skills/autonomous-loop/SKILL.md | q: **Multi-iteration is the default mode** (cap 10, default 3, stacked branches) | no mode flag / --single-iteration / --allow-multi-iteration | multi-iteration (default 3, cap 10) / single-iteration / no-op with a deprecation warning | deterministic | prose | - | GAP |
| LP-288 | skills/autonomous-loop/SKILL.md | q: Never auto-pick on adjudication. | an adjudication fires | surface the 4 options to the user via Supervisor; never auto-pick | rule | global | - | GAP |
| LP-289 | skills/autonomous-loop/SKILL.md | q: Two — and only two — signals trigger re-iteration | rubric_score N<M / failed + inter_subtask_gap on this brief / no rubric | re-iterate (Signal 1) / re-iterate (Signal 2) / no-rubric gate asks continue or stop | deterministic | prose | - | GAP |
| LP-290 | skills/autonomous-loop/SKILL.md | q: `current_brief_path` (captured at PLAN) is the iteration-scoping anchor | jobs/failed/{basename(current_brief_path)} exists | this iteration failed (prior runs can never collide) | deterministic | prose | - | GAP |
| LP-291 | skills/autonomous-loop/SKILL.md | q: **Non-interactive safety:** if `[ ! -t 0 ]` OR `$CI` is set | non-TTY or CI, multi-iter, no --non-interactive-fallback | INIT aborts immediately (non_interactive_without_fallback) | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-292 | skills/autonomous-loop/SKILL.md | q: **Stacked branches:** iter N+1's feature branch is created from | default / --no-stacked-branches | iter N+1 branches from iterations[N].branch / from main (v13 cadence) | deterministic | prose | - | GAP |
| LP-293 | skills/autonomous-loop/SKILL.md | q: **All gate webhook POSTs go through | --notify set and a webhook URL resolves (env, else user-scope egress entry) | POST through send-webhook.sh --event-type gate; never build gate JSON inline; repo-relative URL is a request, never a grant | rule | global | script:send-webhook.sh | test-webhook.sh |
| LP-294 | skills/autonomous-loop/SKILL.md | q: **Fail-loud-on-misconfig:** at INIT step 0 | --notify set but no webhook URL resolves | print one visible warning and proceed (never abort); a repo-relative URL alone does not satisfy the check | deterministic | prose | - | GAP |
| LP-295 | skills/autonomous-loop/SKILL.md | q: **N=1 is degenerate but valid:** | --max-iterations 1 and Signal 1/2 would fire | cap-check exits paused_max_iterations, max_iterations_reached | deterministic | prose | - | GAP |
| LP-296 | skills/autonomous-loop/SKILL.md | q: **N=0 or N>10** rejected at INIT | N=0 or N>10 | aborted, invalid_max_iterations | deterministic | prose | - | GAP |
| LP-297 | skills/autonomous-loop/SKILL.md | q: Equivalent to `--max-iterations 1` semantically but skips EVALUATE entirely | --single-iteration | INIT, PLAN, EXECUTE, DONE; no EVALUATE, no paused_max_iterations | deterministic | prose | - | GAP |
| LP-298 | skills/autonomous-loop/SKILL.md | h: ### Migration hint (AC-1) | default multi-iter path with no mode flag / a mode flag passed | print the one-line hint once per INIT (informational) / suppress it | deterministic | prose | - | GAP |
| LP-299 | skills/autonomous-loop/SKILL.md | q: Before INIT, the main thread `Read`s the canonical command files **and this skill** end-to-end | every /autonomous invocation | read the launch-pad and supervisor commands and this skill via the plugin-root path; never loomwright/ paths at runtime | rule | global | - | GAP |
| LP-300 | skills/autonomous-loop/SKILL.md | h: ### INIT step 0 — non-interactive detection (AC-6) + flag validation | before any state-writing step | resolve mode, detect non-interactive, validate flags | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-301 | skills/autonomous-loop/SKILL.md | q: When `--non-interactive-fallback` IS set, gates do not call | --non-interactive-fallback set | rubric gate ⇒ aborted rubric_gate_closed_non_interactive; no-rubric gate ⇒ done no_rubric_in_non_interactive; forward --non-interactive to /supervisor and Launch Pad | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-302 | skills/autonomous-loop/SKILL.md | q: **Main-thread-only by construction:** | gate keys | key on the explicit flag; the TTY / CI probe is an additional signal, never the only one | rule | global | - | GAP |
| LP-303 | skills/autonomous-loop/SKILL.md | q: **max-iterations validation (AC-10):** | max_iterations < 1 or > 10 | aborted, invalid_max_iterations, error on stderr | deterministic | prose | - | GAP |
| LP-304 | skills/autonomous-loop/SKILL.md | q: **Conflicting-flag detection (AC-11):** | --allow-multi-iteration and --single-iteration both set | aborted, conflicting_mode_flags | deterministic | prose | - | GAP |
| LP-305 | skills/autonomous-loop/SKILL.md | q: If `--allow-multi-iteration` is the only mode-flag passed | only --allow-multi-iteration | log a deprecation warning, proceed multi-iter | deterministic | prose | - | GAP |
| LP-306 | skills/autonomous-loop/SKILL.md | q: **`--cheap` cost-profile flag:** | --cheap passed | carry in memory (not state.json); append --cheap to every inlined /supervisor job | deterministic | prose | - | GAP |
| LP-307 | skills/autonomous-loop/SKILL.md | q: **`--max-tokens N` token ceiling:** | --max-tokens N passed / absent | persist max_tokens in state.json and forward to every /supervisor job / byte-identical behaviour | deterministic | prose | - | GAP |
| LP-308 | skills/autonomous-loop/SKILL.md | q: `scripts/run-lock.sh acquire --owner autonomous:<session_id> --session-id "<session_id>"` | INIT acquires the run lock: held by another run / reentrant / degraded | abort run_lock_held / proceed (own release a no-op) / note once and proceed | deterministic | prose | script:run-lock.sh acquire | test-run-lock.sh |
| LP-309 | skills/autonomous-loop/SKILL.md | q: lock is released at the loop's own completion tail or any abort exit | loop completes or aborts | release the run lock | deterministic | prose | script:run-lock.sh release | test-run-lock.sh |
| LP-310 | skills/autonomous-loop/SKILL.md | q: the loop sums its own session's ledger via `scripts/read-token-ledger.sh --session <session_id>` | before each iteration: TOTAL breaches max_tokens or LEDGER_UNREADABLE=1 | aborted, token_ceiling_reached; never a silent continue | deterministic | prose | script:read-token-ledger.sh | test-read-token-ledger.sh |
| LP-311 | skills/autonomous-loop/SKILL.md | q: **Honest limit:** the ledger counts only what a | reading the token ceiling | ledger excludes main-thread and CI spend; no dollar conversion | rule | step-scoped | - | GAP |
| LP-312 | skills/autonomous-loop/SKILL.md | h: ### INIT step 1+ — requirement intake | INIT | read the requirement, write/keep the requirement file, generate session_id, init state.json + summary.md, log start | deterministic | prose | - | GAP |
| LP-313 | skills/autonomous-loop/SKILL.md | q: If string-argument: write `.supervisor/requirements/{session_id}-{slug}.md` | requirement given as a string | write a requirement file with a non-header rubric placeholder hint | deterministic | prose | - | GAP |
| LP-314 | skills/autonomous-loop/SKILL.md | q: **The placeholder MUST NOT begin a line with `## Outcomes Rubric`:** | writing the placeholder | never start a line with the rubric header (has_rubric would treat it as real) | rule | step-scoped | - | GAP |
| LP-315 | skills/autonomous-loop/SKILL.md | q: If `--requirement <path>` is used and the file already has a real `## Outcomes Rubric` section | --requirement file already has a real rubric | leave it intact | deterministic | prose | - | GAP |
| LP-316 | skills/autonomous-loop/SKILL.md | q: **Collision risk:** two sessions started in the same second | concurrent activity seen by the brief-save ls-diff | abort concurrent_session_detected | deterministic | prose | - | GAP |
| LP-317 | skills/autonomous-loop/SKILL.md | h: ### state.json schema | writing state.json | advisory-only schema; never authoritative for resume (summary.md and SUPERVISOR_RESULT are) | rule | step-scoped | - | GAP |
| LP-318 | skills/autonomous-loop/SKILL.md | h: ### state.json ACQUIRE signals (hook-readable — carve-out from the advisory-only rule) | PR-create hook disambiguates the session | it may read current_branch / current_status (written by the inlined Supervisor at ACQUIRE) | deterministic | prose | script:hook-dispatch-on-pr-create.sh | test-hook-dispatch-on-pr-create.sh |
| LP-319 | skills/autonomous-loop/SKILL.md | q: The write is best-effort / non-fatal (jq atomic update | ACQUIRE write errors / direct /supervisor job path | logged no-op / write skipped | deterministic | prose | - | GAP |
| LP-320 | skills/autonomous-loop/SKILL.md | q: **Terminal-status set (consumer treats these as NOT-active), exactly:** | current_status in the terminal set / outside it | session not active / active | deterministic | prose | script:hook-dispatch-on-pr-create.sh | test-hook-dispatch-on-pr-create.sh |
| LP-321 | skills/autonomous-loop/SKILL.md | q: **No completion flip in state.json:** | ended_at set or brief not in jobs/in-progress/ | hook rejects the session as stale | deterministic | prose | script:hook-dispatch-on-pr-create.sh | test-hook-dispatch-on-pr-create.sh |
| LP-322 | skills/autonomous-loop/SKILL.md | q: **Residual window (accepted):** | a crashed run leaves its brief in in-progress/ and no ended_at, and a later PR's branch collides | Source 2 may dispatch against it; accepted (narrow, fail-safe, never merges) | story | rationale:docs/rationale/launch-pad-autonomous.md#acquire-signals-residual-window | - | GAP |
| LP-323 | skills/autonomous-loop/SKILL.md | q: **Rubric-presence test (canonical — used by PLAN step 2, step 6, and step 7).** | checking a rubric | real only with a line-anchored header and ≥1 bullet (has_rubric); never a substring grep | deterministic | prose | - | GAP |
| LP-324 | skills/autonomous-loop/SKILL.md | q: Reference the loaded `commands/launch-pad.md` workflow. Invoke it inline on the main thread | every iteration | invoke Launch Pad inline with the current requirement; on loop-back set and persist requirement_path to the iter file | deterministic | prose | - | GAP |
| LP-325 | skills/autonomous-loop/SKILL.md | q: **Launch Pad forward (separate from the `/supervisor` forward set):** | --non-interactive-fallback at INIT / interactive run | pass --source-requirement <requirement_path> to Launch Pad every iteration and append --non-interactive under the fallback / pass the requirement path and --source-requirement only; the /supervisor set (the EXECUTE step 1 table) is untouched | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-326 | skills/autonomous-loop/SKILL.md | q: **Inline-instruction to Launch Pad (no source change):** | the requirement has an Outcomes Rubric | instruct Launch Pad to copy it verbatim into the brief at Phase 5 | deterministic | prose | - | GAP |
| LP-327 | skills/autonomous-loop/multi-iteration.md | q: **Conditional auto-authoring directive (multi-iteration only, no rubric at intake):** | multi mode AND no real rubric AND no --non-interactive-fallback | also instruct Launch Pad to auto-author a 3-7 bullet rubric | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-328 | skills/autonomous-loop/SKILL.md | q: **When the conditional directive does NOT apply:** | single mode, or the requirement already has a real rubric | preserve-verbatim directive only | deterministic | prose | - | GAP |
| LP-329 | skills/autonomous-loop/multi-iteration.md | q: **Never under `--non-interactive-fallback`:** an auto-authored rubric's only approval | --non-interactive-fallback run with no rubric | request no authoring; brief saved without a rubric; iteration ends done, no_rubric_in_non_interactive | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-330 | skills/autonomous-loop/multi-iteration.md | q: **Degenerate-rubric fallback:** if Launch Pad cannot derive ≥3 diff-checkable bullets | fewer than 3 bullets derivable | no rubric section; proceed under the no-rubric gate (Signal 1 skipped) | deterministic | prose | - | GAP |
| LP-331 | skills/autonomous-loop/SKILL.md | q: Under the Launch Pad forward (step 1) none of these asks | the Launch Pad forward is active | every inner Launch Pad gate takes its named can't-ask branch (PASS saves) | deterministic | prose | - | GAP |
| LP-332 | skills/autonomous-loop/SKILL.md | q: **Brief-save detection — primary path: `LAUNCH_PAD_RESULT`:** | Launch Pad finished inline | read the last LAUNCH_PAD_RESULT block in the transcript | deterministic | prose | - | GAP |
| LP-333 | skills/autonomous-loop/SKILL.md | q: **Validate the block before trusting it:** | inline path (the stop hook does not fire) | pipe the block to validate-launch-pad-result.py --raw | deterministic | prose | script:validate-launch-pad-result.py | test-result-validators.sh |
| LP-334 | skills/autonomous-loop/SKILL.md | q: `{}` (no `decision` key) → block well-formed | validator prints {} | treat as well-formed; take the per-status branch | deterministic | prose | script:validate-launch-pad-result.py | test-result-validators.sh |
| LP-335 | skills/autonomous-loop/SKILL.md | q: `decision: block` → malformed. Record `policy_decisions[].decision = "launch_pad_result_malformed"` | validator blocks | record launch_pad_result_malformed and fall through to the ls-diff fallback; never abort | deterministic | prose | - | GAP |
| LP-336 | skills/autonomous-loop/SKILL.md | q: `status: saved` → set `current_brief_path = LAUNCH_PAD_RESULT.saved_brief_path` | status saved / the path fails test -f | set current_brief_path / treat as malformed, fall back | deterministic | prose | - | GAP |
| LP-337 | skills/autonomous-loop/SKILL.md | q: `status: discarded` → `status: aborted, status_reason: "user_discarded_at_phase_6"` | status discarded | aborted, user_discarded_at_phase_6; exit | deterministic | prose | - | GAP |
| LP-338 | skills/autonomous-loop/SKILL.md | q: whose `summary` (quotes stripped) begins with a named can't-ask status | blocked/aborted and summary leads with a name_non_interactive token (checked first) | aborted, launch_pad_cant_ask_non_interactive; Launch Pad summary kept verbatim in summary.md | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-339 | skills/autonomous-loop/SKILL.md | q: `status: blocked` (any other summary) → `status: aborted, status_reason: "launch_pad_blocked"` | blocked, any other summary | aborted, launch_pad_blocked; exit | deterministic | prose | - | GAP |
| LP-340 | skills/autonomous-loop/SKILL.md | q: `status: aborted` (any other summary) → `status: aborted, status_reason: "user_aborted_at_launch_pad"` | aborted, any other summary | aborted, user_aborted_at_launch_pad; exit | deterministic | prose | - | GAP |
| LP-341 | skills/autonomous-loop/SKILL.md | q: **If the block is absent or fails validation** | block absent or invalid | fall through to ls-diff; record launch_pad_result_fallback or launch_pad_result_malformed | deterministic | prose | - | GAP |
| LP-342 | skills/autonomous-loop/SKILL.md | q: **Pre-snapshot stale-session-id sanity check (catches the rubric_dropped_from_brief retry footgun):** | a session_id-shaped brief already sits in pending/ | warn with a cleanup hint; ask abort / move and continue / force (recorded); no can't-ask branch is named | deterministic | prose | - | GAP |
| LP-343 | skills/autonomous-loop/SKILL.md | q: If `new_briefs` is empty → user picked discard or refine failed | ls-diff finds no new brief | aborted, user_discarded_at_phase_6; exit | deterministic | prose | - | GAP |
| LP-344 | skills/autonomous-loop/SKILL.md | q: If `new_briefs` has exactly one entry → that path is `current_brief_path` | exactly one new brief | record it as current_brief_path; proceed | deterministic | prose | - | GAP |
| LP-345 | skills/autonomous-loop/SKILL.md | q: If `new_briefs` has >1 entries → ambiguity | more than one new brief | abort concurrent_session_detected | deterministic | prose | - | GAP |
| LP-346 | skills/autonomous-loop/SKILL.md | q: When the block validates, `LAUNCH_PAD_RESULT.saved_brief_path` is authoritative | plugin emits Phase 7 / pre-v14.2.0 plugin | saved_brief_path authoritative, ls-diff informational / ls-diff is the only mechanism | rule | step-scoped | - | GAP |
| LP-347 | skills/autonomous-loop/SKILL.md | q: User aborted at NO-GO → `status_reason: "user_aborted_at_no_go"` | user aborted at NO-GO | user_aborted_at_no_go; exit | deterministic | prose | - | GAP |
| LP-348 | skills/autonomous-loop/SKILL.md | q: User aborted after Plan Review FAIL × 3 → `status_reason: "user_aborted_at_plan_review_fail"` | user aborted after FAIL x3 | user_aborted_at_plan_review_fail; exit | deterministic | prose | - | GAP |
| LP-349 | skills/autonomous-loop/SKILL.md | q: **Rubric preservation verification (when applicable):** | requirement had a real rubric and the saved brief lacks one | aborted, rubric_dropped_from_brief | deterministic | prose | - | GAP |
| LP-350 | skills/autonomous-loop/multi-iteration.md | q: **PLAN step 7 — persist + freeze an authored rubric:** | a rubric was authored into the brief | write it back into the requirement body so iteration 2+ templates inherit it | rule | step-scoped | - | GAP |
| LP-351 | skills/autonomous-loop/multi-iteration.md | q: **Fires ONLY when ALL of:** `mode == "multi"` AND the **current** requirement file | multi AND current requirement lacks a rubric AND brief has one | freeze exactly once (idempotent); never gate on a run-global had-rubric flag | deterministic | prose | - | GAP |
| LP-352 | skills/autonomous-loop/multi-iteration.md | q: **Extract + append + verify (all inside one idempotency guard),** | inside the guard: the append did not take | print a rubric-freeze-failed warning (verification never runs outside the guard) | deterministic | prose | - | GAP |
| LP-353 | skills/autonomous-loop/multi-iteration.md | q: **Non-interactive no-op:** under `--non-interactive-fallback` PLAN step 2 requests no authoring | --non-interactive-fallback and the brief carries an unrequested rubric | skip the freeze; never freeze an unapproved rubric | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-354 | skills/autonomous-loop/multi-iteration.md | q: **Degenerate-case no-op:** if Launch Pad authored no rubric | no rubric authored | skip append and verification (no misleading warning); no-rubric gate | deterministic | prose | - | GAP |
| LP-355 | skills/autonomous-loop/SKILL.md | q: Reference the loaded `commands/supervisor.md` workflow. Invoke it inline on the main thread | every iteration | invoke /supervisor inline with job: current_brief_path plus the forward set | deterministic | prose | - | GAP |
| LP-356 | skills/autonomous-loop/multi-iteration.md | q: When this iteration is iter N+1 of a stacked-mode run | iteration > 1 and stacked | pass --base-branch iterations[-2].branch | deterministic | prose | - | GAP |
| LP-357 | skills/autonomous-loop/multi-iteration.md | q: The CLI flag is the **authoritative source** | CLI flag and brief Base Branch field | CLI wins; both must agree at Plan Review or Criterion 13 FAILs | rule | step-scoped | - | GAP |
| LP-358 | skills/autonomous-loop/multi-iteration.md | q: In `--no-stacked-branches` mode and on iter 1, do NOT pass `--base-branch` | --no-stacked-branches or iteration 1 | omit --base-branch (Supervisor resolves the base via resolve-base-branch.sh) | deterministic | prose | - | GAP |
| LP-359 | skills/autonomous-loop/SKILL.md | q: **`--non-interactive-fallback` mode:** also pass `--non-interactive` to Supervisor | --non-interactive-fallback at INIT | forward --non-interactive to /supervisor | deterministic | prose | - | GAP |
| LP-360 | skills/autonomous-loop/SKILL.md | q: **`--cheap` cost-profile forward:** | --cheap at INIT | append --cheap to every iteration's /supervisor exactly once; not gated on the fallback flag | deterministic | prose | - | GAP |
| LP-361 | skills/autonomous-loop/SKILL.md | q: **`--max-tokens N` token-ceiling forward:** | --max-tokens N at INIT | append --max-tokens N to every iteration's /supervisor; not gated on the fallback flag | deterministic | prose | - | GAP |
| LP-362 | skills/autonomous-loop/SKILL.md | q: **Auto-forwarded flags (the complete `/supervisor` forward set):** | building the /supervisor invocation | forward exactly the table's flags, each under its own condition (the table is the complete set) | rule | global | - | test-non-interactive-gates-seam.sh |
| LP-363 | skills/autonomous-loop/SKILL.md | q: `--skip-preflight-sync` in particular is NOT passed through | any other flag | never forward it to /supervisor (the two other forwards go to Launch Pad) | rule | global | - | GAP |
| LP-364 | skills/autonomous-loop/SKILL.md | q: **The Supervisor Phase 4.5 enumeration MUST NOT stop at Rubric Grader.** | inline Supervisor run completes Phase 4.5 | run step 5.5's default-on detached until-mergeable dispatch (opt-outs honoured); it never gates the run | rule | step-scoped | script:dispatch-pr-review.sh | test-dispatch-pr-review.sh |
| LP-365 | skills/autonomous-loop/SKILL.md | q: **Parity consequence — single-iteration mode reaches the post-PR drain** | single-iteration run produced a PR | the drain still dispatches via step 5.5 (and the PR-create hook); the per-PR marker keeps it to one dispatch | rule | step-scoped | script:hook-dispatch-on-pr-create.sh | test-hook-dispatch-on-pr-create.sh |
| LP-366 | skills/autonomous-loop/SKILL.md | q: **The loop's own EVALUATE review-heal is an ADDITIONAL gate, not the only drain** | multi-iteration EVALUATE | run the extra diff-only review-heal (no --until-mergeable, never merges); never a substitute for step 5.5 | rule | step-scoped | - | GAP |
| LP-367 | skills/autonomous-loop/SKILL.md | q: **Multi-iteration interplay with the detached drain (R9 — do NOT duplicate or redesign):** | the detached drain may still push to the PR branch | a stacked iter N+1 or a human merge SHOULD wait for a terminal READY / ESCALATED | rule | step-scoped | - | GAP |
| LP-368 | skills/autonomous-loop/SKILL.md | q: The autonomous loop never touches the job lifecycle. | job moves pending/ → in-progress/ → done/ or failed/ | Supervisor moves it; the loop never does | rule | global | - | GAP |
| LP-369 | skills/autonomous-loop/SKILL.md | q: Capture the emitted `SUPERVISOR_RESULT` block (the last one in the transcript | Supervisor emitted a result | record n, brief_path, status, pr_url, rubric_score, branch, summary, error, heal_decision, escalation_reason into iterations[] | deterministic | prose | - | GAP |
| LP-370 | skills/autonomous-loop/multi-iteration.md | q: When EVALUATE runs the chained review-and-heal step, it attaches the parsed `REVIEW_HEAL_RESULT` | review-heal skipped / ran | review_heal null / the parsed REVIEW_HEAL_RESULT (never READY from EVALUATE) | deterministic | prose | - | GAP |
| LP-371 | skills/autonomous-loop/SKILL.md | q: **Fallback when Supervisor emits no `SUPERVISOR_RESULT`** | zero SUPERVISOR_RESULT blocks this iteration | infer the loop outcome from filesystem evidence | deterministic | prose | - | GAP |
| LP-372 | skills/autonomous-loop/SKILL.md | q: If `.supervisor/jobs/in-progress/{basename(current_brief_path)}` still exists | brief still in in-progress/ | half-state; terminate as below | deterministic | prose | - | GAP |
| LP-373 | skills/autonomous-loop/SKILL.md | q: If `.supervisor/jobs/done/{basename(current_brief_path)}` exists but no `SUPERVISOR_RESULT` was emitted | brief in done/ but no result | result-emission failure; terminate as below | deterministic | prose | - | GAP |
| LP-374 | skills/autonomous-loop/SKILL.md | q: If `.supervisor/jobs/failed/{basename(current_brief_path)}` exists but no `SUPERVISOR_RESULT` was emitted | brief in failed/ but no result | crash before emission; terminate as below | deterministic | prose | - | GAP |
| LP-375 | skills/autonomous-loop/SKILL.md | q: In all three cases, v1 terminates the loop with `AUTONOMOUS_RUN.status: failed` | any of the three no-result cases | failed, supervisor_failed_other, plus a synthetic iteration entry (error no_supervisor_result_emitted) | deterministic | prose | - | GAP |
| LP-376 | skills/autonomous-loop/SKILL.md | q: **AC-2 single-iteration short-circuit:** | single-iteration mode | done, status_reason null, last_phase EXECUTE; never enter EVALUATE | deterministic | prose | - | GAP |
| LP-377 | skills/autonomous-loop/SKILL.md | h: ### EVALUATE PR-base verification (AC-3 + AC-15) | multi-iteration EVALUATE, before signals | verify the iteration's PR targets the expected base (second line of defense) | deterministic | prose | - | GAP |
| LP-378 | skills/autonomous-loop/multi-iteration.md | q: `iteration == 1` — no parent iter; base is `main`. | iteration 1 | skip PR-base verification | deterministic | prose | - | GAP |
| LP-379 | skills/autonomous-loop/multi-iteration.md | q: `--no-stacked-branches` is active — every iter branches from `main`. | --no-stacked-branches | skip PR-base verification | deterministic | prose | - | GAP |
| LP-380 | skills/autonomous-loop/multi-iteration.md | q: `pr_url` is null — Supervisor failed before creating a PR. Do not call | pr_url null | skip (never gh pr view null); a failed status then takes default termination, supervisor_failed_other | deterministic | prose | - | GAP |
| LP-381 | skills/autonomous-loop/multi-iteration.md | q: decision: "pr_base_verify_skipped_non_interactive" | gh pr view baseRefName fails twice and the run is non-interactive | log, record pr_base_verify_skipped_non_interactive, go to signal evaluation | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-382 | skills/autonomous-loop/multi-iteration.md | q: AC-14 interactive fallback | gh pr view fails twice, interactive | ask retry / skip-verify-once / abort | deterministic | prose | - | GAP |
| LP-383 | skills/autonomous-loop/multi-iteration.md | q: auto-aborts with status_reason="user_aborted_gh_retry" | third retry fails, then a second retry pick fails / abort picked | at most one re-prompt, then aborted user_aborted_gh_retry | deterministic | prose | - | GAP |
| LP-384 | skills/autonomous-loop/multi-iteration.md | q: status_reason="iter_pr_base_mismatch" | actual base differs from expected base | aborted, iter_pr_base_mismatch; exit | deterministic | prose | - | GAP |
| LP-385 | skills/autonomous-loop/multi-iteration.md | q: This is the **second line of defense** | Supervisor's own Phase 4 self-verify was silenced | this site still catches the mismatch; identical retry policy on both sites | rule | step-scoped | - | GAP |
| LP-386 | skills/autonomous-loop/SKILL.md | h: ### EVALUATE review-heal step (chained PR review-and-heal — fresh isolated Task context) | PR-base verification passed, before any signal | run the chained review-and-heal step and record its outcome | deterministic | prose | - | GAP |
| LP-387 | skills/autonomous-loop/multi-iteration.md | q: It is an **additional, multi-iteration-only gate** that informs the stacking decision | multi-iteration EVALUATE | diff-only review-heal feeding the stacking decision; never replaces step 5.5's drain | rule | step-scoped | - | GAP |
| LP-388 | skills/autonomous-loop/multi-iteration.md | q: **Skip** (fall straight through to Signal evaluation) when `pr_url` is null | pr_url null | skip review-heal; go to signal evaluation | deterministic | prose | - | GAP |
| LP-389 | skills/autonomous-loop/multi-iteration.md | q: or `SUPERVISOR_RESULT.status == failed`. It runs only after a successful iteration | Supervisor status failed | skip review-heal (runs only after completed / completed_with_escalation with a PR) | deterministic | prose | - | GAP |
| LP-390 | skills/autonomous-loop/multi-iteration.md | q: **Execution form (AC6 — Task step, NOT a nested `claude` process):** | running review-heal from /autonomous | a fresh-context Task step runs the loop body inline; never a nested process, never spawn review-pr-runner | rule | step-scoped | - | GAP |
| LP-391 | skills/autonomous-loop/multi-iteration.md | q: **Record the outcome** under this iteration's `review_heal` field | review-heal returned | attach the result to iterations[] under review_heal | deterministic | prose | - | GAP |
| LP-392 | skills/autonomous-loop/multi-iteration.md | q: **`PASS`** → continue normally to Signal evaluation | decision PASS | continue to signal evaluation; no change to iterate-or-stop | deterministic | prose | - | GAP |
| LP-393 | skills/autonomous-loop/multi-iteration.md | q: **`ESCALATED`** → review-heal exhausted its bound or the reviewer returned `NEEDS_HUMAN` | decision ESCALATED: interactive / --non-interactive-fallback | surface via the existing escalation prompt (continue / stop), record review_heal_escalated / aborted review_heal_escalated_non_interactive | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-394 | skills/autonomous-loop/multi-iteration.md | q: **`READY` / any unrecognized decision** → treat as a **terminal, non-re-iterate** state | READY or an unknown decision | treat as terminal non-re-iterate; fall through like PASS; never loop to PLAN or ask | deterministic | prose | - | GAP |
| LP-395 | skills/autonomous-loop/multi-iteration.md | q: **Additive v2 drain fields** | additive drain fields present | ignore them; key only off decision and the v1 core fields | rule | step-scoped | - | GAP |
| LP-396 | skills/autonomous-loop/multi-iteration.md | q: Review-heal **never merges** the PR | review-heal runs | never merges, so it cannot retrigger the loop | rule | step-scoped | - | GAP |
| LP-397 | skills/autonomous-loop/SKILL.md | h: ### Signal 1 — `status: completed` AND `rubric_score N/M` with N<M (stacked rubric gate) | completed with rubric_score N<M | pause at the rubric gate | deterministic | prose | - | GAP |
| LP-398 | skills/autonomous-loop/multi-iteration.md | q: **AC-5 webhook gate POST (when `--notify` AND `$LOOMWRIGHT_WEBHOOK_URL` are set)** | --notify and a webhook URL | background send-webhook.sh gate rubric POST before asking; never wait for delivery | deterministic | prose | script:send-webhook.sh | test-webhook.sh |
| LP-399 | skills/autonomous-loop/multi-iteration.md | q: **Stacked-branch mode (default):** | stacked mode | offer continue-to-next-iteration / stop-here / force-continue-anyway (same as continue) | deterministic | prose | - | GAP |
| LP-400 | skills/autonomous-loop/multi-iteration.md | q: **`--no-stacked-branches` mode:** | --no-stacked-branches | offer merge-and-continue / stop-here / force-continue-anyway (risk of conflicting PRs) | deterministic | prose | - | GAP |
| LP-401 | skills/autonomous-loop/multi-iteration.md | q: **Non-interactive fallback:** when `--non-interactive-fallback` is set AND no TTY, the gate does NOT call | rubric gate under --non-interactive-fallback | aborted, rubric_gate_closed_non_interactive (never auto-continue or auto-stop) | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-402 | skills/autonomous-loop/multi-iteration.md | q: **Stacked mode — `continue-to-next-iteration` (no merge verification):** | stacked continue | write the stacked-mode refined requirement; no merge check | deterministic | prose | - | GAP |
| LP-403 | skills/autonomous-loop/multi-iteration.md | q: block MUST contain the line `Base Branch: <iter_N_branch_name>` verbatim | stacked iteration brief | Configuration carries Base Branch; Criterion 13 FAILs it otherwise; re-discovery compares against the parent branch | rule | step-scoped | - | GAP |
| LP-404 | skills/autonomous-loop/multi-iteration.md | q: Out-of-order merge of stacked PRs corrupts the stack. | merging stacked PRs | merge iter 1 first, then iter 2, in iterations[] order | rule | step-scoped | - | GAP |
| LP-405 | skills/autonomous-loop/multi-iteration.md | q: **`--no-stacked-branches` mode — `merge-and-continue` (verified):** the loop verifies the merge | merge-and-continue picked | gh state MERGED, else local ancestry on the default branch; unverified ⇒ re-prompt | deterministic | prose | - | GAP |
| LP-406 | skills/autonomous-loop/SKILL.md | q: **Implementation note — `jq` is illustrative, not required.** | looking up iteration branches | keep them in memory; state.json writes are for persistence only | story | rationale:docs/rationale/launch-pad-autonomous.md#merge-verification-reads-in-memory-state | - | GAP |
| LP-407 | skills/autonomous-loop/multi-iteration.md | q: **If both `gh` is unavailable AND `iter_N_branch_sha` is unresolvable** | merge cannot be positively verified | re-prompt the user; never proceed | deterministic | prose | - | GAP |
| LP-408 | skills/autonomous-loop/multi-iteration.md | q: The loop **never** advances to iteration N+1 on `merge-and-continue` until | merge-and-continue without a confirmed merge | never advance | rule | step-scoped | - | GAP |
| LP-409 | skills/autonomous-loop/multi-iteration.md | q: **If `merge-and-continue` (verified):** create the refined requirement | merge verified | write the merge-and-continue refined requirement, loop to PLAN, record user_picked_merge_and_continue | deterministic | prose | - | GAP |
| LP-410 | skills/autonomous-loop/multi-iteration.md | q: **If `stop-here`:** summary status=done | stop-here picked | done, record rubric_final_score, last_phase EVALUATE; exit | deterministic | prose | - | GAP |
| LP-411 | skills/autonomous-loop/multi-iteration.md | q: **If `force-continue-anyway`:** create the refined requirement as above | force-continue-anyway picked | write the refined requirement unverified, record user_picked_force_continue_anyway, loop to PLAN | deterministic | prose | - | GAP |
| LP-412 | skills/autonomous-loop/SKILL.md | h: ### Signal 2 — `status: failed` AND Option C triggered this iteration | Supervisor returned failed | run the Option C detection algorithm | deterministic | prose | - | GAP |
| LP-413 | skills/autonomous-loop/multi-iteration.md | q: **Iteration-scoping anchor — anchor by filename, not by global grep:** | detecting this iteration's Option C | anchor on jobs/failed/{basename(current_brief_path)} existence | rule | step-scoped | - | GAP |
| LP-414 | skills/autonomous-loop/multi-iteration.md | q: Do not grep `.supervisor/state.md` for the gap. | tempted to grep state.md | never consult state.md (atomic rewrites can leave stale content) | rule | step-scoped | - | GAP |
| LP-415 | skills/autonomous-loop/multi-iteration.md | q: Supervisor failed without moving this brief to failed/ | failed brief absent from failed/ | not Option C; default termination | deterministic | prose | - | GAP |
| LP-416 | skills/autonomous-loop/multi-iteration.md | q: the grep-stable substring "inter_subtask_gap" (any match = | failed brief exists | gap detected iff the brief, SUPERVISOR_RESULT.error or .summary contains inter_subtask_gap (error/summary primary) | deterministic | prose | - | GAP |
| LP-417 | skills/autonomous-loop/multi-iteration.md | q: Failed brief exists but no gap signal | failed brief, no gap substring | default termination | deterministic | prose | - | GAP |
| LP-418 | skills/autonomous-loop/multi-iteration.md | q: If `gap_detected=true`: Option C was the trigger. **No merge prompt** | gap detected | write the Option-C refined requirement, loop to PLAN, record supervisor_option_c_detected; no merge prompt | deterministic | prose | - | GAP |
| LP-419 | skills/autonomous-loop/multi-iteration.md | q: The `_detected` suffix is a deliberate naming convention | a policy decision is inferred, not chosen by a user at a loop gate | name it with the _detected suffix | rule | step-scoped | - | GAP |
| LP-420 | skills/autonomous-loop/SKILL.md | h: ### No-rubric gate (`status: completed` AND `rubric_score` is null) | completed, no rubric, multi-iter | fire the no-rubric gate (continue / stop) | deterministic | prose | - | GAP |
| LP-421 | skills/autonomous-loop/multi-iteration.md | q: **AC-5 webhook gate POST first (when `--notify` set):** | --notify set at the no-rubric gate | background send-webhook.sh gate no_rubric POST before asking | deterministic | prose | script:send-webhook.sh | test-webhook.sh |
| LP-422 | skills/autonomous-loop/multi-iteration.md | q: **Non-interactive fallback:** when `--non-interactive-fallback` is set AND no TTY, the gate exits with | no-rubric gate under --non-interactive-fallback | done, no_rubric_in_non_interactive (clean exit, not an abort) | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-423 | skills/autonomous-loop/multi-iteration.md | q: **`continue`:** create a refined requirement (same template shape as Signal 1's | user picks continue | write the refined requirement, loop to PLAN, record user_continued_no_rubric | deterministic | prose | - | GAP |
| LP-424 | skills/autonomous-loop/multi-iteration.md | q: **`stop`:** emit AUTONOMOUS_RUN.status=done, status_reason="user_stopped_at_no_rubric_gate" | user picks stop | done, user_stopped_at_no_rubric_gate; exit | deterministic | prose | - | GAP |
| LP-425 | skills/autonomous-loop/SKILL.md | h: ### Default termination — any other SUPERVISOR_RESULT outcome ends the loop | no signal or gate fired | emit the AUTONOMOUS_RUN summary and exit per the table | deterministic | prose | - | GAP |
| LP-426 | skills/autonomous-loop/multi-iteration.md | q: rubric_score = `N/N` (perfect score) | completed with a perfect score | terminate; done, null | deterministic | prose | - | GAP |
| LP-427 | skills/autonomous-loop/multi-iteration.md | q: user picks `stop-here` at rubric gate | completed N<M and stop-here | terminate; done, user_stopped_at_rubric_gate | deterministic | prose | - | GAP |
| LP-428 | skills/autonomous-loop/multi-iteration.md | q: rubric_score is null, user picks `stop` at no-rubric gate | completed, no rubric, stop | terminate; done, user_stopped_at_no_rubric_gate | deterministic | prose | - | GAP |
| LP-429 | skills/autonomous-loop/multi-iteration.md | q: rubric_score is null, non-interactive fallback | completed, no rubric, non-interactive | terminate; done, no_rubric_in_non_interactive | deterministic | prose | - | GAP |
| LP-430 | skills/autonomous-loop/multi-iteration.md | q: terminate; populate `escalations_seen` | completed_with_escalation | terminate; done, caveat recorded in escalations_seen | deterministic | prose | - | GAP |
| LP-431 | skills/autonomous-loop/multi-iteration.md | q: `pr_url == null` (Supervisor pre-PR failure, AC-15) | failed with no PR | terminate; failed, supervisor_failed_other | deterministic | prose | - | GAP |
| LP-432 | skills/autonomous-loop/multi-iteration.md | q: inter_subtask_gap NOT detected, `pr_url` non-null | failed, no gap, PR exists | terminate; failed, supervisor_failed_other | deterministic | prose | - | GAP |
| LP-433 | skills/autonomous-loop/multi-iteration.md | q: `base_branch_mismatch` from Supervisor Phase 4.5 cleanup | failed with base_branch_mismatch | terminate; failed, supervisor_base_branch_mismatch | deterministic | prose | - | GAP |
| LP-434 | skills/autonomous-loop/multi-iteration.md | q: terminate (loop stops; do NOT re-iterate) | failed with preflight_overlap_detected | terminate, never re-iterate; failed, preflight_overlap_detected | deterministic | prose | - | GAP |
| LP-435 | skills/autonomous-loop/multi-iteration.md | q: terminate (no auto-resume) | Supervisor checkpoint | terminate; aborted, supervisor_checkpoint | deterministic | prose | - | GAP |
| LP-436 | skills/autonomous-loop/SKILL.md | h: ### Phase 1.5 pre-flight gate — CI fail-closed termination | Supervisor pre-flight classifies OVERLAP / SUPERSEDED | the loop sees it only through SUPERVISOR_RESULT | deterministic | prose | - | GAP |
| LP-437 | skills/autonomous-loop/multi-iteration.md | q: so Supervisor fails closed with `status: failed` and `error`/`status_reason` = `preflight_overlap_detected` | non-interactive or non-TTY inner Supervisor hits OVERLAP / SUPERSEDED | Supervisor fails closed; the loop terminates with preflight_overlap_detected and does not re-iterate | deterministic | prose | - | GAP |
| LP-438 | skills/autonomous-loop/multi-iteration.md | q: `--skip-preflight-sync` is not in the loop's `/supervisor` forward set | every iteration | --skip-preflight-sync is never forwarded, so Phase 1.5 runs every iteration; skip only via a manual /supervisor run | rule | step-scoped | - | GAP |
| LP-439 | skills/autonomous-loop/multi-iteration.md | q: It complements, and never double-fires with, EVALUATE PR-base verification | pre-flight overlap vs PR base after FINALIZE | distinct gates, timing and status reasons; never overlap | rule | step-scoped | - | GAP |
| LP-440 | skills/autonomous-loop/SKILL.md | q: Because the pre-flight gate scopes its overlap scan to `$BASE_BRANCH` (AC6) | stacked run's own parent commits / PR | not flagged as overlap | story | rationale:docs/rationale/launch-pad-autonomous.md#pre-flight-gate-and-stacked-runs | - | GAP |
| LP-441 | skills/autonomous-loop/SKILL.md | h: ### Max-iterations cap | Signal 1 or 2 would re-plan and iteration + 1 > max_iterations | paused_max_iterations, max_iterations_reached; record the unprocessed intent | deterministic | prose | - | GAP |
| LP-442 | skills/autonomous-loop/SKILL.md | q: The status enum is **autonomous-layer-only** | emitting AUTONOMOUS_RUN.status | only done / paused_max_iterations / aborted / failed, never a SUPERVISOR_RESULT value | rule | step-scoped | - | GAP |
| LP-443 | skills/autonomous-loop/SKILL.md | h: ### summary.md format | run ends | write summary.md with the listed fields and closed status_reason set | deterministic | prose | - | GAP |
| LP-444 | skills/autonomous-loop/SKILL.md | q: **launch_pad_summary:** `LAUNCH_PAD_RESULT.summary` verbatim — written only when | status_reason launch_pad_cant_ask_non_interactive / otherwise | write the line verbatim / omit it | deterministic | prose | - | GAP |
| LP-445 | skills/autonomous-loop/SKILL.md | h: ### state.json (machine-readable sidecar) | writing state.json | same fields as summary.md; not authoritative for resume; no hook validates it | rule | step-scoped | - | GAP |
| LP-446 | skills/autonomous-loop/SKILL.md | q: **v1-only `_v1_note` field:** | tooling finds _v1_note | refuse it for resume / recovery / cross-session queries; only the two ACQUIRE signals are hook-readable | rule | step-scoped | - | GAP |
| LP-447 | skills/autonomous-loop/SKILL.md | q: **Concurrent-session safety.** | a concurrent /launch-pad writes to pending/ | the result block isolates this loop's save; ls-diff fallback stays single-session-only | rule | step-scoped | - | GAP |
| LP-448 | skills/autonomous-loop/SKILL.md | q: User discards at Phase 6 \| `new_briefs` empty after Phase 6 | discard at Phase 6 | clean exit, aborted | deterministic | prose | - | GAP |
| LP-449 | skills/autonomous-loop/SKILL.md | q: Launch Pad ignores rubric-preservation inline instruction | saved brief has no rubric | abort rubric_dropped_from_brief; the user must move the stale pending brief before re-running | deterministic | prose | - | GAP |
| LP-450 | skills/autonomous-loop/SKILL.md | q: Concurrent autonomous run or manual launch-pad | more than one new brief | abort concurrent_session_detected | deterministic | prose | - | GAP |
| LP-451 | skills/autonomous-loop/SKILL.md | q: Session terminated mid-loop | process killed / terminal closed | unsupported in v1; manual cleanup and restart | story | rationale:docs/rationale/launch-pad-autonomous.md#session-terminated-mid-loop | - | GAP |
| LP-452 | skills/autonomous-loop/SKILL.md | q: `gh` unavailable for merge check | gh pr view fails | fall back to git merge-base --is-ancestor; neither confirms ⇒ re-prompt | deterministic | prose | - | GAP |
| LP-453 | skills/autonomous-loop/SKILL.md | q: `inter_subtask_gap` string drift | the grep-stable string changes | Signal 2 silently fails; default termination supervisor_failed_other | story | rationale:docs/rationale/launch-pad-autonomous.md#intersubtaskgap-string-drift | - | GAP |
| LP-454 | skills/autonomous-loop/SKILL.md | q: **Launch Pad inline workflow:** referenced via Step 0 + PLAN invocation | reusing Launch Pad | only the inlined rubric instruction; no Launch Pad source change | rule | global | - | GAP |
| LP-455 | skills/autonomous-loop/SKILL.md | q: **Supervisor inline workflow:** referenced via Step 0 + EXECUTE invocation | reusing Supervisor | no instruction modifications | rule | global | - | GAP |
| LP-456 | skills/autonomous-loop/SKILL.md | q: **Adjudication 4-option escalation:** Supervisor surfaces existing options | adjudication | Supervisor surfaces A/B/C/D; the loop never auto-picks; Option C yields failed + inter_subtask_gap | rule | global | - | GAP |
| LP-457 | skills/autonomous-loop/SKILL.md | q: **SUPERVISOR_RESULT schema (v12.2):** v1 reads existing fields only | reading SUPERVISOR_RESULT | existing fields only; no schema change | rule | global | - | GAP |
| LP-458 | skills/autonomous-loop/SKILL.md | q: **`.supervisor/jobs/` lifecycle:** Supervisor remains sole writer/mover | job files | Supervisor is the sole mover; the loop only reads pending/ and failed/ | rule | global | - | GAP |
| LP-459 | skills/autonomous-loop/SKILL.md | q: **`.supervisor/state.md`:** the `## Session` block | state.md | the Session block is hook-projected; Context-Keeper writes the other sections; the loop never greps it | rule | global | - | GAP |
| LP-460 | commands/autonomous.md | q: **Execute this workflow inline as the main thread.** Do not delegate to any `autonomous-*-runner` | /autonomous invoked | run inline; never add a delegation layer (it could not ask and pushes Task descendants one nesting layer deeper) | rule | global | - | GAP |
| LP-461 | commands/autonomous.md | q: **Foreground-assisted automation, not fire-and-forget.** | gates fire in-session | the user must be at the terminal unless --non-interactive-fallback is passed (gates then fail closed) | rule | global | - | GAP |
| LP-462 | commands/autonomous.md | q: if no URL is resolvable, `--notify` warns once at INIT rather than silently doing nothing | --notify with no resolvable URL | warn once at INIT; never silently no-op | deterministic | prose | - | GAP |
| LP-463 | commands/autonomous.md | q: **Post-PR until-mergeable drain — runs in BOTH single- and multi-iteration mode | any mode produced a PR | Supervisor step 5.5 dispatches the detached drain (never gates); downstream work waits for READY / ESCALATED (R9) | rule | global | script:dispatch-pr-review.sh | test-dispatch-pr-review.sh |
| LP-464 | skills/autonomous-loop/multi-iteration.md | q: After PR-base verification and **before** any Signal evaluation, run the standalone PR **review-and-heal** | iteration completed with a PR / skipped when no PR or failed | Task-step review-heal; PASS ⇒ signals, ESCALATED ⇒ existing escalation prompt (fail closed non-interactive), READY or unknown ⇒ terminal non-re-iterate | deterministic | prose | - | GAP |
| LP-465 | commands/autonomous.md | q: **CI / non-interactive note:** if `[ ! -t 0 ]` OR `$CI` is set | non-TTY or CI, multi-iter, no fallback flag | INIT aborts non_interactive_without_fallback with two recovery commands | deterministic | prose | - | GAP |
| LP-466 | commands/autonomous.md | q: `--cheap` **is forwarded** to the inlined `/supervisor` call | --cheap passed | appended to every inlined /supervisor job in every iteration | deterministic | prose | - | GAP |
| LP-467 | commands/autonomous.md | q: **Terminology note:** an **iteration** (this command) | naming units | iteration = one pass on the same goal; /automate item = one goal from a queue | story | rationale:docs/rationale/launch-pad-autonomous.md#iteration-vs-item | - | GAP |
| LP-468 | commands/autonomous.md | q: Inline requirement string. Loop writes it to | requirement given inline | write it to the session-id requirement file with an optional rubric placeholder | deterministic | prose | - | GAP |
| LP-469 | commands/autonomous.md | q: in that auto-author case the loop appends the human-approved rubric back into this file in place | --requirement file without a rubric, multi-iter, rubric approved | the freeze modifies the file on disk (pass a copy to keep the original) | deterministic | prose | - | GAP |
| LP-470 | commands/autonomous.md | q: Disable multi-iter mode; run Launch Pad + Supervisor once and exit | --single-iteration | one Launch Pad + Supervisor pass, then exit | deterministic | prose | - | GAP |
| LP-471 | commands/autonomous.md | q: Iter N+1 branches from `main` instead of `iterations[N].branch` | --no-stacked-branches (multi-iter only) | each iteration's PR branches from main | deterministic | prose | - | GAP |
| LP-472 | commands/autonomous.md | q: if neither resolves, `--notify` **fails loud** with one warning at INIT step 0 | --notify, neither env nor user-scope URL | one warning at INIT; desktop banners unaffected | deterministic | prose | - | GAP |
| LP-473 | commands/autonomous.md | q: **and separately to the inlined Launch Pad** | --non-interactive-fallback | forward --non-interactive to /supervisor and separately to Launch Pad; one flag suffices for CI | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-474 | commands/autonomous.md | q: `N=0` or `N>10` rejected at INIT with `status: aborted, status_reason: "invalid_max_iterations"` | N outside 1..10 | aborted, invalid_max_iterations | deterministic | prose | - | GAP |
| LP-475 | commands/autonomous.md | q: **Edge case `N=1`:** valid but degenerate | N=1 and Signal 1/2 would fire | paused_max_iterations, max_iterations_reached | deterministic | prose | - | GAP |
| LP-476 | commands/autonomous.md | q: Combining with `--single-iteration` aborts at INIT with `status_reason: "conflicting_mode_flags"` | --allow-multi-iteration alone / with --single-iteration | no-op with a deprecation warning / abort conflicting_mode_flags | deterministic | prose | - | GAP |
| LP-477 | commands/autonomous.md | q: **Forward the Sonnet cost profile.** | --cheap passed | appended to every /supervisor job; not gated on the fallback flag | deterministic | prose | - | GAP |
| LP-478 | commands/autonomous.md | q: **Opt-in token-spend ceiling.** | --max-tokens N: before each iteration the ledger total breaches N or is unreadable | aborted, token_ceiling_reached; persisted in state.json and forwarded to /supervisor | deterministic | prose | script:read-token-ledger.sh | test-read-token-ledger.sh |
| LP-479 | commands/autonomous.md | q: a `run_lock_reentrant owner=<outer> …` line (exit 0) is NOT an abort | INIT lock acquire answers reentrant / degraded | proceed (own release a no-op) / note once and proceed | deterministic | prose | script:run-lock.sh acquire | test-run-lock.sh |
| LP-480 | commands/autonomous.md | q: **`--cheap` interaction note (and the complete `/supervisor` forward set):** | building the /supervisor call | the SKILL.md table's flags under their conditions (the complete set); no other flag; the two other forwards go to Launch Pad | rule | global | - | test-non-interactive-gates-seam.sh |
| LP-481 | commands/autonomous.md | q: **`--skip-preflight-sync` interaction note:** | every iteration | never forwarded; Phase 1.5 runs each iteration; OVERLAP / SUPERSEDED fails closed under the fallback flag | rule | global | - | GAP |
| LP-482 | commands/autonomous.md | h: ### Not shipped in v14.0.0 | deferred flags | gate-timeout, status/continue/abort/background/auto-merge are not shipped | story | rationale:docs/rationale/launch-pad-autonomous.md#not-shipped | - | GAP |
| LP-483 | commands/autonomous.md | q: so unattended runs MUST pass `--non-interactive-fallback` | unattended run | MUST pass --non-interactive-fallback (no gate timeout exists) | rule | global | - | GAP |
| LP-484 | commands/autonomous.md | q: **`--status` / `--continue` / `--abort` / `--background` / `--auto-merge`** — still deferred. | resume or auto-merge wanted | not available | story | rationale:docs/rationale/launch-pad-autonomous.md#not-shipped | - | GAP |
| LP-485 | commands/autonomous.md | q: **Quoting paths with spaces:** if the `--requirement <path>` value contains spaces | path contains spaces | double-quote the whole path | rule | global | - | GAP |
| LP-486 | commands/autonomous.md | h: ### Step 0 — Load Canonical Workflow Bodies + Protocol Skill (always) | every run | read the three canonical files via the plugin-root path, never loomwright/ | rule | global | - | GAP |
| LP-487 | commands/autonomous.md | h: ### Multi-Iteration Mode (default) | multi-iteration run | INIT → PLAN → EXECUTE → EVALUATE loop; branch per the table | deterministic | prose | - | GAP |
| LP-488 | skills/autonomous-loop/multi-iteration.md | q: a **`Task`-spawned step with fresh isolated context** | completed / completed_with_escalation with a PR | run review-heal before signals; PASS continue, ESCALATED surface, READY terminal | deterministic | prose | - | GAP |
| LP-489 | skills/autonomous-loop/multi-iteration.md | q: The prompt branches on stacked vs non-stacked | completed with rubric N<M | stacked: continue / stop-here / force-continue; non-stacked: merge-and-continue with gh verification | deterministic | prose | - | GAP |
| LP-490 | skills/autonomous-loop/multi-iteration.md | q: When the iteration's brief had no `## Outcomes Rubric` AND multi-iter is active, the loop fires the no-rubric gate | completed, no rubric, multi-iter | no-rubric gate continue / stop | deterministic | prose | - | GAP |
| LP-491 | skills/autonomous-loop/multi-iteration.md | q: decision: "supervisor_option_c_detected" | failed with inter_subtask_gap | re-plan immediately | deterministic | prose | - | GAP |
| LP-492 | skills/autonomous-loop/multi-iteration.md | q: Do not call `gh pr view "null"` | failed with pr_url null | skip base verification; default termination supervisor_failed_other | deterministic | prose | - | GAP |
| LP-493 | skills/autonomous-loop/multi-iteration.md | q: The catch-all when neither Signal 1, Signal 2 nor the no-rubric gate fires | anything else | completed_with_escalation done; failed other failed; checkpoint aborted | deterministic | prose | - | GAP |
| LP-494 | commands/autonomous.md | h: ### Single-Iteration Mode (`--single-iteration`) | --single-iteration | INIT → PLAN → EXECUTE → DONE; EVALUATE short-circuits to done | deterministic | prose | - | GAP |
| LP-495 | commands/autonomous.md | h: ### Stacked-branch behavior (default) | iteration N+1 reached | branch per the stacked / non-stacked rules below | deterministic | prose | - | GAP |
| LP-496 | skills/autonomous-loop/multi-iteration.md | q: **`--no-stacked-branches`:** iter N+1's feature branch is created from `main` | --no-stacked-branches | branch iter N+1 from main; merge iter N first or accept independent PRs | deterministic | prose | - | GAP |
| LP-497 | skills/autonomous-loop/multi-iteration.md | q: **Stacked (default):** iter N+1's feature branch is created from `iterations[N].branch` | stacked default | branch from iter N's branch, open the PR with --base iter N branch, verify baseRefName (AC-14 retry) | deterministic | prose | - | GAP |
| LP-498 | skills/autonomous-loop/multi-iteration.md | q: **Out-of-order merge of a stacked PR corrupts the stack:** | merging a stack | merge bottom-first in iterations[] order | rule | step-scoped | - | GAP |
| LP-499 | commands/autonomous.md | h: ### What runs inline (Launch Pad's existing AskUserQuestion gates bubble up) | Launch Pad gates fire / --non-interactive-fallback | prompts surface in-session / Launch Pad gets --non-interactive and takes named branches | deterministic | prose | - | GAP |
| LP-500 | commands/autonomous.md | h: ### What runs inline (Supervisor's existing AskUserQuestion gates bubble up) | adjudication fires | user answers in-session; never auto-picked; Option C ⇒ failed + inter_subtask_gap ⇒ re-plan | deterministic | prose | - | GAP |
| LP-501 | commands/autonomous.md | h: ### Inline instruction to Launch Pad (rubric preservation + auto-authoring) | invoking Launch Pad | add the preserve-verbatim directive; multi-iter without a rubric also requests auto-authoring | deterministic | prose | - | GAP |
| LP-502 | commands/autonomous.md | q: If a real rubric is missing from the saved brief, the iteration aborts cleanly | requirement rubric not in the saved brief (has_rubric) | abort rubric_dropped_from_brief | deterministic | prose | - | GAP |
| LP-503 | commands/autonomous.md | q: **Single-iteration mode and the already-has-a-rubric case are unchanged — preserve-only, never auto-authored.** | single-iteration or rubric present | preserve only; never author | rule | global | - | GAP |
| LP-504 | commands/autonomous.md | h: ### Single-iteration smoke test | example | single-iteration walkthrough | story | rationale:docs/rationale/launch-pad-autonomous.md#example-single-iteration-smoke-test | - | GAP |
| LP-505 | commands/autonomous.md | h: ### Multi-iteration with rubric-driven re-planning | example | rubric-gate merge-and-continue walkthrough | story | rationale:docs/rationale/launch-pad-autonomous.md#example-multi-iteration-with-rubric-driven-re-planning | - | GAP |
| LP-506 | commands/autonomous.md | h: ### Multi-iteration with Option-C re-planning | example | Option-C re-plan walkthrough | story | rationale:docs/rationale/launch-pad-autonomous.md#example-multi-iteration-with-option-c-re-planning | - | GAP |
| LP-507 | commands/autonomous.md | q: **Brief-save detection (v14.2.0+): primary path is `LAUNCH_PAD_RESULT.saved_brief_path` | detecting the saved brief | validated result block primary; ls-diff fallback only (single-session constraint, concurrent_session_detected) | rule | rationale:docs/rationale/launch-pad-autonomous.md#brief-save-detection | script:validate-launch-pad-result.py | test-result-validators.sh |
| LP-508 | commands/autonomous.md | q: **Multi-iteration requires user merge between iterations.** | multi-iteration risk | user merge verified via gh or ancestry; force-continue risks conflicting PRs | story | rationale:docs/rationale/launch-pad-autonomous.md#risks-and-limitations | - | GAP |
| LP-509 | commands/autonomous.md | q: **Rubric per-item PASS/FAIL is not available** | refining a requirement | only the N/M score is available; rely on re-discovery | story | rationale:docs/rationale/launch-pad-autonomous.md#risks-and-limitations | - | GAP |
| LP-510 | commands/autonomous.md | q: **Crash recovery is unsupported.** | re-run after a crash | may duplicate work; clean up manually first | story | rationale:docs/rationale/launch-pad-autonomous.md#risks-and-limitations | - | GAP |
| LP-511 | commands/autonomous.md | q: **No QA integration in the loop.** | quality in the loop | trust Phase 4.5 + Rubric Grader; QA is deferred | story | rationale:docs/rationale/launch-pad-autonomous.md#risks-and-limitations | - | GAP |
| LP-512 | commands/autonomous.md | q: **Cost: multi-iteration loops are genuinely expensive.** | cost | each iteration is a full Launch Pad + Supervisor run | story | rationale:docs/rationale/launch-pad-autonomous.md#risks-and-limitations | - | GAP |
| LP-513 | commands/autonomous.md | q: `.supervisor/` must stay ignored (a bare line, or `/setup memory`'s managed block | loop writes under .supervisor/ | state-management keeps .supervisor/ ignored (a bare line, or the managed block); restore the rule if stripped | rule | global | - | GAP |
| LP-514 | commands/autonomous.md | h: ### Loop aborts with `status_reason: "rubric_dropped_from_brief"` | rubric_dropped_from_brief abort | move the stale pending brief to failed/ before re-running | judgment | rationale:docs/rationale/launch-pad-autonomous.md#troubleshooting-rubricdroppedfrombrief | - | GAP |
| LP-515 | commands/autonomous.md | h: ### Loop aborts with `status_reason: "concurrent_session_detected"` | concurrent_session_detected abort | kill the other session, clean stray briefs, restart | judgment | rationale:docs/rationale/launch-pad-autonomous.md#troubleshooting-concurrentsessiondetected | - | GAP |
| LP-516 | commands/autonomous.md | h: ### Iteration N reported `completed` but I don't see PR N's changes in iteration N+1 | force-continue without merging | merge PR N and pick merge-and-continue next time | judgment | rationale:docs/rationale/launch-pad-autonomous.md#troubleshooting-iteration-n1-lacks-pr-ns-changes | - | GAP |
| LP-517 | commands/autonomous.md | h: ### `inter_subtask_gap` re-plan trigger doesn't fire even though I picked Option C | Option C picked, no re-plan | check the failed/ brief exists or the grep-stable string drifted; re-run manually | judgment | rationale:docs/rationale/launch-pad-autonomous.md#troubleshooting-option-c-re-plan-did-not-fire | - | GAP |
| LP-518 | commands/autonomous.md | h: ### Supervisor returned `checkpoint` and the loop aborted | checkpoint abort | run /supervisor --continue manually, then start a new /autonomous | judgment | rationale:docs/rationale/launch-pad-autonomous.md#troubleshooting-supervisor-returned-checkpoint | - | GAP |
| LP-519 | skills/supervisor-readiness/launch-pad/decompose.md | h: ### Dependency Graph | Phase 4 output template (outside a fence under a CommonMark closer rule) | draw edges from requires.from entries, each from: X an edge consumer → X | deterministic | prose | - | GAP |
| LP-520 | skills/supervisor-readiness/launch-pad/decompose.md | h: ### Parallelism Analysis | Phase 4 output template (outside a fence under a CommonMark closer rule) | batch subtasks with empty requires first; dependents in later batches | deterministic | prose | - | GAP |
| LP-521 | skills/autonomous-loop/multi-iteration.md | h: ### `--base-branch` passthrough (stacked mode) | stacked multi-iteration run, iteration > 1 | pass --base-branch <iterations[-2].branch> to /supervisor; never on iter 1 or under --no-stacked-branches | deterministic | prose | - | GAP |
| LP-522 | skills/autonomous-loop/multi-iteration.md | h: ### `review_heal` field | EVALUATE ran (or skipped) the chained review-heal step | attach REVIEW_HEAL_RESULT to iterations[] under review_heal; null when skipped | deterministic | prose | - | GAP |
| LP-523 | skills/autonomous-loop/multi-iteration.md | h: ### EVALUATE PR-base verification (AC-3 + AC-15) | multi-iteration EVALUATE, before signals | verify the PR base against the parent iteration's branch (skip conditions, retry, mismatch abort) | deterministic | prose | - | GAP |
| LP-524 | skills/autonomous-loop/multi-iteration.md | h: ### EVALUATE review-heal step (chained PR review-and-heal — fresh isolated Task context) | successful iteration with a PR, after PR-base verification | run review-heal as a fresh Task step and branch on its decision | deterministic | prose | - | GAP |
| LP-525 | skills/autonomous-loop/multi-iteration.md | h: ### Signal 1 — `status: completed` AND `rubric_score N/M` with N<M (stacked rubric gate) | completed with rubric_score N<M | fire the rubric gate (webhook first), stacked or merge-and-continue options | deterministic | prose | - | GAP |
| LP-526 | skills/autonomous-loop/multi-iteration.md | h: ### Signal 2 — `status: failed` AND Option C triggered this iteration | failed and this iteration's brief is in failed/ with inter_subtask_gap | re-plan with the Option-C template, no merge prompt | deterministic | prose | - | GAP |
| LP-527 | skills/autonomous-loop/multi-iteration.md | h: ### No-rubric gate (`status: completed` AND `rubric_score` is null) | completed with no rubric in multi-iteration mode | ask continue / stop; non-interactive exits done (no_rubric_in_non_interactive) | deterministic | prose | - | GAP |
| LP-528 | skills/autonomous-loop/multi-iteration.md | h: ### Default termination — any other SUPERVISOR_RESULT outcome ends the loop | no signal or gate fired | terminate per the termination table | deterministic | prose | - | GAP |
| LP-529 | skills/autonomous-loop/multi-iteration.md | h: ### Phase 1.5 pre-flight gate — CI fail-closed termination | Supervisor returned preflight_overlap_detected | terminate with status_reason preflight_overlap_detected; never re-iterate | deterministic | prose | - | GAP |
| LP-530 | skills/autonomous-loop/multi-iteration.md | h: ### Max-iterations cap | a signal would re-plan AND iteration + 1 > max_iterations | terminate paused_max_iterations / max_iterations_reached; record the intent | deterministic | prose | - | GAP |
| LP-531 | skills/autonomous-loop/multi-iteration.md | q: Implementations keep `current_brief_path` and the `iterations[].branch` values in memory | a multi-iteration step needs the current brief path or a branch name (split from LP-406) | read it from in-memory state; the jq reads of state.json are illustrative | rule | step-scoped | - | GAP |
| LP-532 | skills/autonomous-loop/SKILL.md | q: A `--single-iteration` run (every `/automate` item) never reads `multi-iteration.md` | the run is --single-iteration | Step 0 does not read multi-iteration.md; it reads it otherwise | rule | global | - | GAP |
| LP-533 | commands/autonomous.md | q: A `--single-iteration` run never reads `multi-iteration.md`. | the run is --single-iteration | Step 0 does not read multi-iteration.md (mirror of the skill's Step 0) | rule | global | - | GAP |
| LP-536 | skills/supervisor-readiness/launch-pad/plan-review.md | q: **Seat routing (`plan_reviewer`).** | a Plan Reviewer spawn is about to run | resolve the seat and follow `docs/PROVIDER_ROUTING.md` §"Routed seat protocol": claude runs the spawn unchanged, another provider runs the routed review and validates it with `validate-plan-review-result.py --raw`, a non-ok `lens_status` or failed validation falls back to the Task spawn and logs one `seat_routing` line, a `strict` empty provider takes the generic NEEDS_HUMAN branch, never a PASS | rule | prose | - | GAP |
| LP-537 | skills/autonomous-loop/multi-iteration.md | q: **Seat routing (`evaluate_reviewer`).** | the EVALUATE review-heal Task is about to be spawned | resolve the seat and follow `docs/PROVIDER_ROUTING.md` §"Routed seat protocol": claude spawns the Task unchanged, another provider is passed into the Task prompt so its review step runs routed with the Claude fallback, a `strict` empty provider skips the Task and takes the `ESCALATED` branch | rule | prose | - | GAP |
| LP-546 | skills/autonomous-loop/SKILL.md | q: **`--skip-test-guard` test-guard override flag:** | --skip-test-guard passed | carry in memory (not state.json); append --skip-test-guard to every inlined /supervisor job; never a config key or env var | deterministic | prose | - | GAP |
| LP-547 | skills/autonomous-loop/SKILL.md | q: **`--skip-test-guard` test-guard override forward:** | --skip-test-guard at INIT | append --skip-test-guard to every iteration's /supervisor (template + forward-set table row); not gated on the fallback flag | deterministic | prose | - | test-non-interactive-gates-seam.sh |
| LP-548 | commands/autonomous.md | q: **Forward the test-guard override.** | --skip-test-guard passed | appended to every /supervisor job; not gated on the fallback flag; without it an unattended unarmed guard ends supervisor_failed_other | deterministic | prose | - | GAP |

## Gap list (ordered by risk)

1. LP-019 — the leading-token status contract feeds /autonomous PLAN step 4; the validator's closed-key rejection is not exercised for LAUNCH_PAD_RESULT
2. LP-020 — FAIL-never-saves is the mandatory Plan Review gate's core invariant and no test exercises the save decision
3. LP-108 — the never-machine-author-cmd: rule guards arbitrary shell execution; untested
4. LP-118 — skipping the MATERIALIZE re-run silently collapses the mandatory 3-attempt Plan Review into one effective review; nothing pins it
5. LP-129 — FAIL at attempt 3 must not save and must not reset the cap; untested
6. LP-142 — non-interactive auto-strip of unstamped cmd: bullets is a security gate (arbitrary shell in Phase 4.5) with no test
7. LP-159 — FAIL x3 save suppression and the never-reset cap are untested
8. LP-169 — FAIL x3 must never offer save; the branch is pure prose with no test
9. LP-172 — Criterion 14 save rule (never an unreviewed executable brief) is untested
10. LP-181 — /autonomous maps can't-ask outcomes by the summary's leading token; nothing tests that the token is emitted
11. LP-204 — delegating /launch-pad to a runner turns every question gate into a can't-ask branch; no test pins the inline rule
12. LP-205 — collapsing Plan Review into main-thread self-validation would remove the mandatory gate; untested
13. LP-290 — the filename anchor is the only failed-iteration signal; untested
14. LP-296 — N=0 or N>10 rejection is untested
15. LP-303 — invalid --max-iterations must abort before any state write; untested
16. LP-304 — conflicting mode flags must abort; untested
17. LP-323 — has_rubric is inline awk with no test; a regression silently suppresses rubric auto-authoring or accepts an empty placeholder
18. LP-342 — the stale-session-id pre-snapshot check asks the user but names no can't-ask branch, so an unattended run would hang or improvise at this gate
19. LP-349 — rubric_dropped_from_brief is the only guard against multi-iteration silently degrading; untested
20. LP-351 — the freeze idempotency guard is untested; gating on a run-global flag would append duplicate rubric sections every iteration
21. LP-356 — the stacked --base-branch passthrough is untested; a missing flag stacks iteration N+1 on main
22. LP-363 — forwarding --skip-preflight-sync would silently disable the Phase 1.5 overlap gate in every iteration; untested
23. LP-367 — R9: stacking on or merging a branch the detached drain still mutates; the wait rule is untested prose
24. LP-371 — the no-SUPERVISOR_RESULT fallback is untested; a crash could be read as success
25. LP-375 — synthetic iteration entry + supervisor_failed_other on missing result is untested
26. LP-384 — iter_pr_base_mismatch is the second line of defense against a corrupted PR stack; untested
27. LP-394 — READY / unknown decisions must not re-plan; untested, a wrong branch could loop
28. LP-415 — failed-brief-absent ⇒ default termination is untested; a wrong branch would mis-fire Signal 2
29. LP-416 — Option C detection is a substring match across three sources; untested, a drift ends the loop as supervisor_failed_other
30. LP-418 — Option C re-plan (template + supervisor_option_c_detected) is untested
31. LP-437 — preflight_overlap_detected must terminate without re-iterating; an untested branch could loop on a precondition violation
32. LP-438 — the Phase 1.5 every-iteration guarantee rests on the forward set excluding --skip-preflight-sync; untested
33. LP-441 — the max-iterations cap is the loop's only spend bound besides --max-tokens; untested
34. LP-460 — delegating /autonomous adds a nesting layer and strips the ask tool from every inner gate; no test pins it
35. LP-481 — command mirror of the skip-preflight non-forward rule; drift would disable the overlap gate
36. LP-016 — blockers must suppress save; untested
37. LP-023 — BLOCKER classification decides whether save is offered; untested
38. LP-029 — requirement-file resolution scoping (only .supervisor/requirements/) is untested; a wrong scope hijacks literal goals
39. LP-031 — test -f failure must fall back to a literal goal, never invent a file; untested
40. LP-083 — verify-provides locates blocks by numeric id; a non-numeric scheme breaks the outputs gate
41. LP-086 — a false LAUNCHABLE lets overlapping workers run in parallel; untested
42. LP-087 — BLOCKED classification is untested
43. LP-094 — non-empty requires must be BLOCKED; untested
44. LP-101 — a home path anywhere in a brief blocks the lane's whole trail push; the authoring rule is untested
45. LP-122 — reviewing anything other than the MATERIALIZE scratch file reviews stale text; untested
46. LP-124 — pre-spawn gate-parse fixes must not consume review attempts; untested
47. LP-126 — the at-floor PASS refine loop consumes review attempts; the branch is untested
48. LP-127 — deferred at-floor issues must never block save; untested
49. LP-132 — NEEDS_HUMAN routing (2a / 2b / generic) is untested
50. LP-140 — strip-cmd-bullets must keep corpus-task:/rule:/verify: (alias qa-executor:) bullets; untested
51. LP-143 — cap exhaustion in action 2a must fall through to FAIL handling; untested
52. LP-149 — 17c resolution must re-run MATERIALIZE and Plan Review; untested
53. LP-168 — blockers suppress save (save rules copy); untested
54. LP-170 — generic NEEDS_HUMAN save rule is untested
55. LP-171 — 17c NEEDS_HUMAN save rule is untested
56. LP-302 — keying gates on the TTY probe alone false-positives inside the host Bash tool; untested
57. LP-335 — a malformed LAUNCH_PAD_RESULT must fall back, never abort; untested
58. LP-336 — a saved path that fails test -f must be treated as malformed; untested
59. LP-337 — user_discarded_at_phase_6 mapping is untested
60. LP-339 — launch_pad_blocked mapping is untested
61. LP-340 — user_aborted_at_launch_pad mapping is untested
62. LP-341 — absent/invalid result block fallback and its audit record are untested
63. LP-343 — ls-diff empty ⇒ discard is untested
64. LP-344 — ls-diff single new brief selection is untested
65. LP-345 — concurrent_session_detected is untested
66. LP-358 — iteration 1 / non-stacked must omit --base-branch; untested
67. LP-359 — --non-interactive forward to /supervisor is untested at this paragraph
68. LP-380 — pr_url null must skip verification (never gh pr view null); untested
69. LP-382 — interactive gh-failure prompt is untested
70. LP-383 — the gh retry loop must be bounded to one re-prompt; untested
71. LP-386 — the chained review-heal step placement is untested
72. LP-388 — review-heal must be skipped without a PR; untested
73. LP-389 — review-heal must be skipped for a failed iteration; untested
74. LP-405 — merge-and-continue verification is untested; a premature click could stack on an unmerged base
75. LP-407 — unverifiable merge must re-prompt, never proceed; untested
76. LP-408 — never advance without a confirmed merge; untested
77. LP-465 — command mirror of the CI fail-closed rule is untested
78. LP-449 — the recovery path tells the user to drop --allow-multi-iteration, which is already a no-op (stale prose)
79. LP-501 — the command's auto-authoring paragraph omits the skill's no-authoring-under-fallback exception (mirror drift)
80. LP-505 — the worked example uses the deprecated --allow-multi-iteration and the non-stacked merge prompt (stale example)
81. LP-508 — states a merge is required between iterations, contradicting the stacked-branch default (stale prose)
82. LP-512 — says token budget caps are deferred though --max-tokens exists (stale prose)
83. LP-531 — the in-memory-state rule split from a story; nothing checks an implementation does not re-read state.json
84. LP-532 — load-by-mode: a single-iteration run that needed a multi-iteration section would silently lack it; the read condition is untested prose
85. LP-533 — load-by-mode mirror in the command doc; untested
86. LP-009 — untested deterministic branch in agents/launch-pad.md: the goal value is an existing .md path under .supervisor/requirements/
87. LP-021 — untested deterministic branch in agents/launch-pad.md: feasibility verdict
88. LP-022 — untested deterministic branch in agents/launch-pad.md: start of run (unless --skip-validation)
89. LP-024 — untested deterministic branch in agents/launch-pad.md: uncommitted changes / no gh auth / orphaned worktrees / stale CLAUDE.md
90. LP-025 — untested deterministic branch in agents/launch-pad.md: input resolves to a specific source doc that is modified or untracked
91. LP-026 — untested deterministic branch in agents/launch-pad.md: host CLAUDE.md has a level-2 Shared local services heading whose bounded body is non-empty
92. LP-027 — untested deterministic branch in agents/launch-pad.md: --skip-validation set
93. LP-035 — untested deterministic branch in agents/launch-pad.md: --discovery set
94. LP-042 — untested deterministic branch in skills/supervisor-readiness/launch-pad/feasibility.md: any check is NO-GO
95. LP-043 — untested deterministic branch in skills/supervisor-readiness/launch-pad/feasibility.md: some CAUTION, no NO-GO
96. LP-044 — untested deterministic branch in skills/supervisor-readiness/launch-pad/feasibility.md: all checks GO
97. LP-045 — untested deterministic branch in skills/supervisor-readiness/launch-pad/feasibility.md: verdict GO
98. LP-046 — untested deterministic branch in skills/supervisor-readiness/launch-pad/feasibility.md: verdict CAUTION
99. LP-047 — untested deterministic branch in skills/supervisor-readiness/launch-pad/feasibility.md: verdict NO-GO
100. LP-048 — untested deterministic branch in skills/supervisor-readiness/launch-pad/feasibility.md: user picks Override
101. LP-049 — untested deterministic branch in skills/supervisor-readiness/launch-pad/feasibility.md: user picks Revise goal
102. LP-050 — untested deterministic branch in skills/supervisor-readiness/launch-pad/feasibility.md: user picks Abort
103. LP-052 — untested deterministic branch in skills/supervisor-readiness/launch-pad/feasibility.md: CLAUDE.md lacks tech-stack info
104. LP-053 — untested deterministic branch in skills/supervisor-readiness/launch-pad/analyze.md: after FEASIBILITY (GO, CAUTION, or overridden NO-GO)
105. LP-063 — untested deterministic branch in skills/supervisor-readiness/launch-pad/analyze.md: neither orientation script exists, both emit nothing, or anything errors
106. LP-069 — untested deterministic branch in skills/supervisor-readiness/launch-pad/analyze.md: contract carries incident_history / lacks it
107. LP-071 — untested deterministic branch in skills/supervisor-readiness/launch-pad/analyze.md: no verified contract and both graph groups empty
108. LP-075 — untested deterministic branch in skills/supervisor-readiness/launch-pad/analyze.md: a token is path:digits with a slash or .ext left side
109. LP-076 — untested deterministic branch in skills/supervisor-readiness/launch-pad/analyze.md: direct git show lookup fails
110. LP-078 — untested deterministic branch in skills/supervisor-readiness/launch-pad/analyze.md: computing the as-of column
111. LP-079 — untested deterministic branch in skills/supervisor-readiness/launch-pad/analyze.md: ≥1 ref / 0 refs
112. LP-088 — untested deterministic branch in skills/supervisor-readiness/launch-pad/decompose.md: brief has a single subtask
113. LP-096 — untested deterministic branch in skills/supervisor-readiness/launch-pad/package.md: after DECOMPOSE
114. LP-097 — untested deterministic branch in skills/supervisor-readiness/launch-pad/package.md: source_requirement resolved / not resolved
115. LP-098 — untested deterministic branch in skills/supervisor-readiness/launch-pad/package.md: every brief
116. LP-099 — untested deterministic branch in skills/supervisor-readiness/launch-pad/package.md: the brief has no Base commit line
117. LP-100 — untested deterministic branch in skills/supervisor-readiness/launch-pad/package.md: shared_local_services set / unset
118. LP-102 — untested deterministic branch in skills/supervisor-readiness/launch-pad/package.md: a CAUTION finding / an overridden NO-GO
119. LP-103 — untested deterministic branch in skills/supervisor-readiness/launch-pad/package.md: churn surfaced on a touched path / nothing surfaced
120. LP-104 — untested deterministic branch in skills/supervisor-readiness/launch-pad/package.md: ≥1 STALE ref / none
121. LP-107 — untested deterministic branch in skills/supervisor-readiness/launch-pad/package.md: Phase 2.5 ran
122. LP-109 — untested deterministic branch in skills/supervisor-readiness/launch-pad/package.md: target is this plugin's repo AND the brief modifies the plugin doc surface / otherwise
123. LP-116 — untested deterministic branch in skills/supervisor-readiness/launch-pad/package.md: fewer than 3 bullets derivable
124. LP-133 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: user picks Override and save
125. LP-134 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: user picks Refine further on NEEDS_HUMAN
126. LP-135 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: user picks Discard
127. LP-138 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: interactive run
128. LP-141 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: user picks discard (action 2a)
129. LP-153 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: user picks Save and exit
130. LP-154 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: user picks Refine further on PASS
131. LP-155 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: user picks Edit sections
132. LP-156 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: PASS on the 3rd spawn
133. LP-160 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: user picks Refine offline
134. LP-161 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: user picks Discard after FAIL x3
135. LP-163 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: on save
136. LP-164 — untested deterministic branch in skills/supervisor-readiness/launch-pad/refine-save.md: after save
137. LP-176 — untested deterministic branch in agents/launch-pad.md: Save and exit or Override and save wrote the brief
138. LP-177 — untested deterministic branch in agents/launch-pad.md: Phase 6 Discard
139. LP-178 — untested deterministic branch in agents/launch-pad.md: Phase 1 BLOCKERS, or FAIL x3 then Refine offline / no choice
140. LP-179 — untested deterministic branch in agents/launch-pad.md: in-session abort, or /autonomous cleanup after rubric-dropped
141. LP-182 — untested deterministic branch in agents/launch-pad.md: the non-interactive auto-strip removed ≥1 bullet / any other case
142. LP-186 — untested deterministic branch in agents/launch-pad.md: --non-interactive or --non-interactive-fallback passed
143. LP-187 — untested deterministic branch in agents/launch-pad.md: CLAUDE.md missing
144. LP-188 — untested deterministic branch in agents/launch-pad.md: git conflicts
145. LP-189 — untested deterministic branch in agents/launch-pad.md: gh not authenticated
146. LP-190 — untested deterministic branch in agents/launch-pad.md: orphaned worktrees
147. LP-193 — untested deterministic branch in agents/launch-pad.md: feasibility NO-GO
148. LP-203 — untested deterministic branch in agents/launch-pad.md: proposing a memory
149. LP-207 — untested deterministic branch in commands/launch-pad.md: either non-interactive spelling passed
150. LP-209 — untested deterministic branch in commands/launch-pad.md: Plan Review FAIL
151. LP-221 — untested deterministic branch in commands/launch-pad.md: CLAUDE.md-missing BLOCKER
152. LP-232 — untested deterministic branch in commands/launch-pad.md: goal value is a .md path under .supervisor/requirements/
153. LP-235 — untested deterministic branch in commands/launch-pad.md: BLOCKERS
154. LP-238 — untested deterministic branch in commands/launch-pad.md: NO-GO / CAUTION
155. LP-239 — untested deterministic branch in commands/launch-pad.md: start (command mirror)
156. LP-240 — untested deterministic branch in commands/launch-pad.md: a check fails
157. LP-241 — untested deterministic branch in commands/launch-pad.md: --skip-validation
158. LP-242 — untested deterministic branch in commands/launch-pad.md: after VALIDATE (command mirror)
159. LP-243 — untested deterministic branch in commands/launch-pad.md: .md under .supervisor/requirements/ passing test -f
160. LP-247 — untested deterministic branch in commands/launch-pad.md: --discovery
161. LP-254 — untested deterministic branch in commands/launch-pad.md: GO
162. LP-255 — untested deterministic branch in commands/launch-pad.md: CAUTION
163. LP-256 — untested deterministic branch in commands/launch-pad.md: NO-GO
164. LP-258 — untested deterministic branch in commands/launch-pad.md: sparse CLAUDE.md
165. LP-259 — untested deterministic branch in commands/launch-pad.md: after FEASIBILITY (command mirror)
166. LP-267 — untested deterministic branch in commands/launch-pad.md: no deps and no overlap / otherwise
167. LP-268 — untested deterministic branch in commands/launch-pad.md: after DECOMPOSE (command mirror)
168. LP-269 — untested deterministic branch in commands/launch-pad.md: CAUTION finding / overridden NO-GO
169. LP-272 — untested deterministic branch in commands/launch-pad.md: the source requirement carries Rule conflicts
170. LP-273 — untested deterministic branch in commands/launch-pad.md: brief assembled (command mirror)
171. LP-275 — untested deterministic branch in commands/launch-pad.md: PASS with an at-floor issue and attempt < 3
172. LP-276 — untested deterministic branch in commands/launch-pad.md: PASS
173. LP-278 — untested deterministic branch in commands/launch-pad.md: FAIL and attempt = 3
174. LP-280 — untested deterministic branch in commands/launch-pad.md: review allowed save (command mirror)
175. LP-281 — untested deterministic branch in commands/launch-pad.md: presenting the brief
176. LP-282 — untested deterministic branch in commands/launch-pad.md: on save
177. LP-283 — untested deterministic branch in commands/launch-pad.md: blockers or FAIL
178. LP-287 — untested deterministic branch in skills/autonomous-loop/SKILL.md: no mode flag / --single-iteration / --allow-multi-iteration
179. LP-289 — untested deterministic branch in skills/autonomous-loop/SKILL.md: rubric_score N<M / failed + inter_subtask_gap on this brief / no rubric
180. LP-292 — untested deterministic branch in skills/autonomous-loop/SKILL.md: default / --no-stacked-branches
181. LP-294 — untested deterministic branch in skills/autonomous-loop/SKILL.md: --notify set but no webhook URL resolves
182. LP-295 — untested deterministic branch in skills/autonomous-loop/SKILL.md: --max-iterations 1 and Signal 1/2 would fire
183. LP-297 — untested deterministic branch in skills/autonomous-loop/SKILL.md: --single-iteration
184. LP-298 — untested deterministic branch in skills/autonomous-loop/SKILL.md: default multi-iter path with no mode flag / a mode flag passed
185. LP-305 — untested deterministic branch in skills/autonomous-loop/SKILL.md: only --allow-multi-iteration
186. LP-306 — untested deterministic branch in skills/autonomous-loop/SKILL.md: --cheap passed
187. LP-307 — untested deterministic branch in skills/autonomous-loop/SKILL.md: --max-tokens N passed / absent
188. LP-312 — untested deterministic branch in skills/autonomous-loop/SKILL.md: INIT
189. LP-313 — untested deterministic branch in skills/autonomous-loop/SKILL.md: requirement given as a string
190. LP-315 — untested deterministic branch in skills/autonomous-loop/SKILL.md: --requirement file already has a real rubric
191. LP-316 — untested deterministic branch in skills/autonomous-loop/SKILL.md: concurrent activity seen by the brief-save ls-diff
192. LP-319 — untested deterministic branch in skills/autonomous-loop/SKILL.md: ACQUIRE write errors / direct /supervisor job path
193. LP-324 — untested deterministic branch in skills/autonomous-loop/SKILL.md: every iteration
194. LP-326 — untested deterministic branch in skills/autonomous-loop/SKILL.md: the requirement has an Outcomes Rubric
195. LP-328 — untested deterministic branch in skills/autonomous-loop/SKILL.md: single mode, or the requirement already has a real rubric
196. LP-330 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: fewer than 3 bullets derivable
197. LP-331 — untested deterministic branch in skills/autonomous-loop/SKILL.md: the Launch Pad forward is active
198. LP-332 — untested deterministic branch in skills/autonomous-loop/SKILL.md: Launch Pad finished inline
199. LP-347 — untested deterministic branch in skills/autonomous-loop/SKILL.md: user aborted at NO-GO
200. LP-348 — untested deterministic branch in skills/autonomous-loop/SKILL.md: user aborted after FAIL x3
201. LP-352 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: inside the guard: the append did not take
202. LP-354 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: no rubric authored
203. LP-355 — untested deterministic branch in skills/autonomous-loop/SKILL.md: every iteration
204. LP-360 — untested deterministic branch in skills/autonomous-loop/SKILL.md: --cheap at INIT
205. LP-361 — untested deterministic branch in skills/autonomous-loop/SKILL.md: --max-tokens N at INIT
206. LP-369 — untested deterministic branch in skills/autonomous-loop/SKILL.md: Supervisor emitted a result
207. LP-370 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: review-heal skipped / ran
208. LP-372 — untested deterministic branch in skills/autonomous-loop/SKILL.md: brief still in in-progress/
209. LP-373 — untested deterministic branch in skills/autonomous-loop/SKILL.md: brief in done/ but no result
210. LP-374 — untested deterministic branch in skills/autonomous-loop/SKILL.md: brief in failed/ but no result
211. LP-376 — untested deterministic branch in skills/autonomous-loop/SKILL.md: single-iteration mode
212. LP-377 — untested deterministic branch in skills/autonomous-loop/SKILL.md: multi-iteration EVALUATE, before signals
213. LP-378 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: iteration 1
214. LP-379 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: --no-stacked-branches
215. LP-391 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: review-heal returned
216. LP-392 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: decision PASS
217. LP-397 — untested deterministic branch in skills/autonomous-loop/SKILL.md: completed with rubric_score N<M
218. LP-399 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: stacked mode
219. LP-400 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: --no-stacked-branches
220. LP-402 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: stacked continue
221. LP-409 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: merge verified
222. LP-410 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: stop-here picked
223. LP-411 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: force-continue-anyway picked
224. LP-412 — untested deterministic branch in skills/autonomous-loop/SKILL.md: Supervisor returned failed
225. LP-417 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: failed brief, no gap substring
226. LP-420 — untested deterministic branch in skills/autonomous-loop/SKILL.md: completed, no rubric, multi-iter
227. LP-423 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: user picks continue
228. LP-424 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: user picks stop
229. LP-425 — untested deterministic branch in skills/autonomous-loop/SKILL.md: no signal or gate fired
230. LP-426 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: completed with a perfect score
231. LP-427 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: completed N<M and stop-here
232. LP-428 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: completed, no rubric, stop
233. LP-429 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: completed, no rubric, non-interactive
234. LP-430 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: completed_with_escalation
235. LP-431 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: failed with no PR
236. LP-432 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: failed, no gap, PR exists
237. LP-433 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: failed with base_branch_mismatch
238. LP-434 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: failed with preflight_overlap_detected
239. LP-435 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: Supervisor checkpoint
240. LP-436 — untested deterministic branch in skills/autonomous-loop/SKILL.md: Supervisor pre-flight classifies OVERLAP / SUPERSEDED
241. LP-443 — untested deterministic branch in skills/autonomous-loop/SKILL.md: run ends
242. LP-444 — untested deterministic branch in skills/autonomous-loop/SKILL.md: status_reason launch_pad_cant_ask_non_interactive / otherwise
243. LP-448 — untested deterministic branch in skills/autonomous-loop/SKILL.md: discard at Phase 6
244. LP-450 — untested deterministic branch in skills/autonomous-loop/SKILL.md: more than one new brief
245. LP-452 — untested deterministic branch in skills/autonomous-loop/SKILL.md: gh pr view fails
246. LP-462 — untested deterministic branch in commands/autonomous.md: --notify with no resolvable URL
247. LP-464 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: iteration completed with a PR / skipped when no PR or failed
248. LP-466 — untested deterministic branch in commands/autonomous.md: --cheap passed
249. LP-468 — untested deterministic branch in commands/autonomous.md: requirement given inline
250. LP-469 — untested deterministic branch in commands/autonomous.md: --requirement file without a rubric, multi-iter, rubric approved
251. LP-470 — untested deterministic branch in commands/autonomous.md: --single-iteration
252. LP-471 — untested deterministic branch in commands/autonomous.md: --no-stacked-branches (multi-iter only)
253. LP-472 — untested deterministic branch in commands/autonomous.md: --notify, neither env nor user-scope URL
254. LP-474 — untested deterministic branch in commands/autonomous.md: N outside 1..10
255. LP-475 — untested deterministic branch in commands/autonomous.md: N=1 and Signal 1/2 would fire
256. LP-476 — untested deterministic branch in commands/autonomous.md: --allow-multi-iteration alone / with --single-iteration
257. LP-477 — untested deterministic branch in commands/autonomous.md: --cheap passed
258. LP-487 — untested deterministic branch in commands/autonomous.md: multi-iteration run
259. LP-488 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: completed / completed_with_escalation with a PR
260. LP-489 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: completed with rubric N<M
261. LP-490 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: completed, no rubric, multi-iter
262. LP-491 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: failed with inter_subtask_gap
263. LP-492 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: failed with pr_url null
264. LP-493 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: anything else
265. LP-494 — untested deterministic branch in commands/autonomous.md: --single-iteration
266. LP-495 — untested deterministic branch in commands/autonomous.md: iteration N+1 reached
267. LP-496 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: --no-stacked-branches
268. LP-497 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: stacked default
269. LP-499 — untested deterministic branch in commands/autonomous.md: Launch Pad gates fire / --non-interactive-fallback
270. LP-500 — untested deterministic branch in commands/autonomous.md: adjudication fires
271. LP-502 — untested deterministic branch in commands/autonomous.md: requirement rubric not in the saved brief (has_rubric)
272. LP-519 — untested deterministic branch in skills/supervisor-readiness/launch-pad/decompose.md: Phase 4 output template (outside a fence under a CommonMark closer rule)
273. LP-520 — untested deterministic branch in skills/supervisor-readiness/launch-pad/decompose.md: Phase 4 output template (outside a fence under a CommonMark closer rule)
274. LP-001 — untested standing rule in agents/launch-pad.md (silent deletion undetected): every Launch Pad run
275. LP-002 — untested standing rule in agents/launch-pad.md (silent deletion undetected): always
276. LP-003 — untested standing rule in agents/launch-pad.md (silent deletion undetected): a subtask is not genuinely independent (file overlap)
277. LP-004 — untested standing rule in agents/launch-pad.md (silent deletion undetected): every file prediction
278. LP-005 — untested standing rule in agents/launch-pad.md (silent deletion undetected): a path is about to enter the impact map
279. LP-006 — untested standing rule in agents/launch-pad.md (silent deletion undetected): before saving
280. LP-007 — untested standing rule in agents/launch-pad.md (silent deletion undetected): spawning subagents
281. LP-011 — untested standing rule in agents/launch-pad.md (silent deletion undetected): every run
282. LP-012 — untested standing rule in agents/launch-pad.md (silent deletion undetected): always
283. LP-013 — untested standing rule in agents/launch-pad.md (silent deletion undetected): subtask not genuinely independent
284. LP-014 — untested standing rule in agents/launch-pad.md (silent deletion undetected): every file prediction
285. LP-015 — untested standing rule in agents/launch-pad.md (silent deletion undetected): a path enters the impact map
286. LP-017 — untested standing rule in agents/launch-pad.md (silent deletion undetected): clarification is needed
287. LP-058 — untested standing rule in skills/supervisor-readiness/launch-pad/analyze.md (silent deletion undetected): churn reader emits anything or nothing
288. LP-061 — untested standing rule in skills/supervisor-readiness/launch-pad/analyze.md (silent deletion undetected): rule text is read
289. LP-065 — untested standing rule in skills/supervisor-readiness/launch-pad/analyze.md (silent deletion undetected): two file groups overlap
290. LP-070 — untested standing rule in skills/supervisor-readiness/launch-pad/analyze.md (silent deletion undetected): deriving a subsystem id
291. LP-072 — untested standing rule in skills/supervisor-readiness/launch-pad/analyze.md (silent deletion undetected): blast-radius prediction exists
292. LP-085 — untested standing rule in skills/supervisor-readiness/launch-pad/decompose.md (silent deletion undetected): analyzing dependencies
293. LP-091 — untested standing rule in skills/supervisor-readiness/launch-pad/decompose.md (silent deletion undetected): a subtask is purely deletion
294. LP-092 — untested standing rule in skills/supervisor-readiness/launch-pad/decompose.md (silent deletion undetected): a provides entry is vague
295. LP-093 — untested standing rule in skills/supervisor-readiness/launch-pad/decompose.md (silent deletion undetected): an outside-scope dependency
296. LP-095 — untested standing rule in skills/supervisor-readiness/launch-pad/decompose.md (silent deletion undetected): every subtask
297. LP-119 — untested standing rule in skills/supervisor-readiness/launch-pad/package.md (silent deletion undetected): naming the digest
298. LP-137 — untested standing rule in skills/supervisor-readiness/launch-pad/refine-save.md (silent deletion undetected): a Criterion 14 executable_acceptance issue
299. LP-173 — untested standing rule in skills/supervisor-readiness/launch-pad/refine-save.md (silent deletion undetected): naming the brief
300. LP-174 — untested standing rule in skills/supervisor-readiness/launch-pad/refine-save.md (silent deletion undetected): naming the brief
301. LP-185 — untested standing rule in agents/launch-pad.md (silent deletion undetected): every run
302. LP-194 — untested standing rule in agents/launch-pad.md (silent deletion undetected): before offering save
303. LP-195 — untested standing rule in agents/launch-pad.md (silent deletion undetected): before offering save
304. LP-196 — untested standing rule in agents/launch-pad.md (silent deletion undetected): before offering save
305. LP-197 — untested standing rule in agents/launch-pad.md (silent deletion undetected): before offering save
306. LP-198 — untested standing rule in agents/launch-pad.md (silent deletion undetected): before offering save
307. LP-199 — untested standing rule in agents/launch-pad.md (silent deletion undetected): before offering save
308. LP-215 — untested standing rule in commands/launch-pad.md (silent deletion undetected): not a git repo
309. LP-216 — untested standing rule in commands/launch-pad.md (silent deletion undetected): CLAUDE.md missing
310. LP-218 — untested standing rule in commands/launch-pad.md (silent deletion undetected): about to run the brief
311. LP-219 — untested standing rule in commands/launch-pad.md (silent deletion undetected): several goals
312. LP-226 — untested standing rule in commands/launch-pad.md (silent deletion undetected): every run (command mirror)
313. LP-227 — untested standing rule in commands/launch-pad.md (silent deletion undetected): always
314. LP-228 — untested standing rule in commands/launch-pad.md (silent deletion undetected): subtask overlaps
315. LP-229 — untested standing rule in commands/launch-pad.md (silent deletion undetected): path enters impact map
316. LP-230 — untested standing rule in commands/launch-pad.md (silent deletion undetected): before saving
317. LP-234 — untested standing rule in commands/launch-pad.md (silent deletion undetected): every run (command mirror)
318. LP-237 — untested standing rule in commands/launch-pad.md (silent deletion undetected): unsure about a file/API/path
319. LP-260 — untested standing rule in commands/launch-pad.md (silent deletion undetected): groups overlap
320. LP-265 — untested standing rule in commands/launch-pad.md (silent deletion undetected): numbering subtasks
321. LP-284 — untested standing rule in commands/launch-pad.md (silent deletion undetected): before offering save
322. LP-285 — untested standing rule in commands/launch-pad.md (silent deletion undetected): before offering save
323. LP-286 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): always
324. LP-288 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): an adjudication fires
325. LP-299 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): every /autonomous invocation
326. LP-311 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): reading the token ceiling
327. LP-314 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): writing the placeholder
328. LP-317 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): writing state.json
329. LP-346 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): plugin emits Phase 7 / pre-v14.2.0 plugin
330. LP-350 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): a rubric was authored into the brief
331. LP-357 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): CLI flag and brief Base Branch field
332. LP-366 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): multi-iteration EVALUATE
333. LP-368 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): job moves pending/ → in-progress/ → done/ or failed/
334. LP-385 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): Supervisor's own Phase 4 self-verify was silenced
335. LP-387 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): multi-iteration EVALUATE
336. LP-390 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): running review-heal from /autonomous
337. LP-395 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): additive drain fields present
338. LP-396 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): review-heal runs
339. LP-403 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): stacked iteration brief
340. LP-404 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): merging stacked PRs
341. LP-413 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): detecting this iteration's Option C
342. LP-414 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): tempted to grep state.md
343. LP-419 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): a policy decision is inferred, not chosen by a user at a loop gate
344. LP-439 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): pre-flight overlap vs PR base after FINALIZE
345. LP-442 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): emitting AUTONOMOUS_RUN.status
346. LP-445 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): writing state.json
347. LP-446 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): tooling finds _v1_note
348. LP-447 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): a concurrent /launch-pad writes to pending/
349. LP-454 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): reusing Launch Pad
350. LP-455 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): reusing Supervisor
351. LP-456 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): adjudication
352. LP-457 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): reading SUPERVISOR_RESULT
353. LP-458 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): job files
354. LP-459 — untested standing rule in skills/autonomous-loop/SKILL.md (silent deletion undetected): state.md
355. LP-461 — untested standing rule in commands/autonomous.md (silent deletion undetected): gates fire in-session
356. LP-483 — untested standing rule in commands/autonomous.md (silent deletion undetected): unattended run
357. LP-485 — untested standing rule in commands/autonomous.md (silent deletion undetected): path contains spaces
358. LP-486 — untested standing rule in commands/autonomous.md (silent deletion undetected): every run
359. LP-498 — untested standing rule in commands/autonomous.md (silent deletion undetected): merging a stack
360. LP-503 — untested standing rule in commands/autonomous.md (silent deletion undetected): single-iteration or rubric present
361. LP-513 — untested standing rule in commands/autonomous.md (silent deletion undetected): loop writes under .supervisor/
362. LP-030 — model judgment with no check in agents/launch-pad.md: resolved requirement file is empty or not a story
363. LP-033 — model judgment with no check in agents/launch-pad.md: goal is clear or a requirement file was read
364. LP-037 — model judgment with no check in skills/supervisor-readiness/launch-pad/feasibility.md: goal needs a different stack / a major new dependency
365. LP-038 — model judgment with no check in skills/supervisor-readiness/launch-pad/feasibility.md: required dependency deprecated or nonexistent / new dependencies needed
366. LP-039 — model judgment with no check in skills/supervisor-readiness/launch-pad/feasibility.md: goal contradicts / stretches the architecture
367. LP-040 — model judgment with no check in skills/supervisor-readiness/launch-pad/feasibility.md: too large even under a justified split / borderline
368. LP-041 — model judgment with no check in skills/supervisor-readiness/launch-pad/feasibility.md: hard blocker found / potential blocker the user might resolve
369. LP-064 — model judgment with no check in skills/supervisor-readiness/launch-pad/analyze.md: LSP is available
370. LP-066 — model judgment with no check in skills/supervisor-readiness/launch-pad/analyze.md: each predicted file
371. LP-073 — model judgment with no check in skills/supervisor-readiness/launch-pad/analyze.md: a task's acceptance depends on a generated/mechanical validation script
372. LP-074 — model judgment with no check in skills/supervisor-readiness/launch-pad/analyze.md: the goal / requirement cites path:line refs
373. LP-077 — model judgment with no check in skills/supervisor-readiness/launch-pad/analyze.md: excerpt read
374. LP-082 — model judgment with no check in skills/supervisor-readiness/launch-pad/decompose.md: after ANALYZE
375. LP-084 — model judgment with no check in skills/supervisor-readiness/launch-pad/decompose.md: a threshold reason fires / none fires
376. LP-191 — model judgment with no check in agents/launch-pad.md: goal still vague after 2 rounds
377. LP-192 — model judgment with no check in agents/launch-pad.md: no files match the goal
378. LP-214 — model judgment with no check in commands/launch-pad.md: complex (>3 subtasks) or plan review wanted / simple, resume or quick fix
379. LP-217 — model judgment with no check in commands/launch-pad.md: goal is vague
380. LP-220 — model judgment with no check in commands/launch-pad.md: HIGH risks listed
381. LP-222 — model judgment with no check in commands/launch-pad.md: wrong file predictions
382. LP-223 — model judgment with no check in commands/launch-pad.md: more than 7 subtasks
383. LP-224 — model judgment with no check in commands/launch-pad.md: every subtask BLOCKED
384. LP-225 — model judgment with no check in commands/launch-pad.md: brief older than 24h
385. LP-244 — model judgment with no check in commands/launch-pad.md: vague goal
386. LP-245 — model judgment with no check in commands/launch-pad.md: clear goal
387. LP-249 — model judgment with no check in commands/launch-pad.md: stack mismatch
388. LP-250 — model judgment with no check in commands/launch-pad.md: dependency missing
389. LP-251 — model judgment with no check in commands/launch-pad.md: architecture misfit
390. LP-252 — model judgment with no check in commands/launch-pad.md: too large / borderline
391. LP-253 — model judgment with no check in commands/launch-pad.md: hard blocker
392. LP-261 — model judgment with no check in commands/launch-pad.md: each prediction
393. LP-264 — model judgment with no check in commands/launch-pad.md: after ANALYZE (command mirror)
394. LP-266 — model judgment with no check in commands/launch-pad.md: a threshold reason fires / none
395. LP-514 — model judgment with no check in commands/autonomous.md: rubric_dropped_from_brief abort
396. LP-515 — model judgment with no check in commands/autonomous.md: concurrent_session_detected abort
397. LP-516 — model judgment with no check in commands/autonomous.md: force-continue without merging
398. LP-517 — model judgment with no check in commands/autonomous.md: Option C picked, no re-plan
399. LP-518 — model judgment with no check in commands/autonomous.md: checkpoint abort
400. LP-534 — model judgment with no check in skills/supervisor-readiness/launch-pad/analyze.md: every File Impact Map / a new responsibility lands in a large file
401. LP-535 — model judgment with no check in commands/launch-pad.md: every File Impact Map (command mirror)
402. LP-008 — narrative / rationale only, low risk (agents/launch-pad.md): a run starts
403. LP-010 — narrative / rationale only, low risk (agents/launch-pad.md): a run completes
404. LP-208 — narrative / rationale only, low risk (commands/launch-pad.md): choosing Launch Pad
405. LP-210 — narrative / rationale only, low risk (commands/launch-pad.md): user starts
406. LP-211 — narrative / rationale only, low risk (commands/launch-pad.md): brief presented
407. LP-212 — narrative / rationale only, low risk (commands/launch-pad.md): brief reviewed
408. LP-213 — narrative / rationale only, low risk (commands/launch-pad.md): brief saved
409. LP-231 — narrative / rationale only, low risk (commands/launch-pad.md): run starts (command mirror)
410. LP-233 — narrative / rationale only, low risk (commands/launch-pad.md): run completes (command mirror)
411. LP-322 — narrative / rationale only, low risk (skills/autonomous-loop/SKILL.md): a crashed run leaves its brief in in-progress/ and no ended_at, and a later PR's branch collides
412. LP-406 — narrative / rationale only, low risk (skills/autonomous-loop/SKILL.md): looking up iteration branches
413. LP-440 — narrative / rationale only, low risk (skills/autonomous-loop/SKILL.md): stacked run's own parent commits / PR
414. LP-451 — narrative / rationale only, low risk (skills/autonomous-loop/SKILL.md): process killed / terminal closed
415. LP-453 — narrative / rationale only, low risk (skills/autonomous-loop/SKILL.md): the grep-stable string changes
416. LP-467 — narrative / rationale only, low risk (commands/autonomous.md): naming units
417. LP-482 — narrative / rationale only, low risk (commands/autonomous.md): deferred flags
418. LP-484 — narrative / rationale only, low risk (commands/autonomous.md): resume or auto-merge wanted
419. LP-504 — narrative / rationale only, low risk (commands/autonomous.md): example
420. LP-506 — narrative / rationale only, low risk (commands/autonomous.md): example
421. LP-509 — narrative / rationale only, low risk (commands/autonomous.md): refining a requirement
422. LP-510 — narrative / rationale only, low risk (commands/autonomous.md): re-run after a crash
423. LP-511 — narrative / rationale only, low risk (commands/autonomous.md): quality in the loop
424. LP-521 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: stacked multi-iteration run, iteration > 1
425. LP-522 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: EVALUATE ran (or skipped) the chained review-heal step
426. LP-523 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: multi-iteration EVALUATE, before signals
427. LP-524 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: successful iteration with a PR, after PR-base verification
428. LP-525 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: completed with rubric_score N<M
429. LP-526 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: failed and this iteration's brief is in failed/ with inter_subtask_gap
430. LP-527 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: completed with no rubric in multi-iteration mode
431. LP-528 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: no signal or gate fired
432. LP-529 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: Supervisor returned preflight_overlap_detected
433. LP-530 — untested deterministic branch in skills/autonomous-loop/multi-iteration.md: a signal would re-plan AND iteration + 1 > max_iterations
434. LP-536 — a strict-empty plan_reviewer seat must take NEEDS_HUMAN and never count as a PASS, and a routed answer must pass validate-plan-review-result.py --raw before it can gate a save; no test exercises the seat paragraph
435. LP-537 — a strict-empty evaluate_reviewer seat must skip the Task and take the ESCALATED branch; no test exercises the seat paragraph
436. LP-538 — untested standing rule in skills/supervisor-readiness/launch-pad/decompose.md (silent deletion undetected): a provides entry a later step of its subtask deletes
437. LP-540 — untested deterministic branch in agents/launch-pad.md: Phase 2.7 trigger detection and the no-trigger line
438. LP-541 — untested deterministic branch in commands/launch-pad.md: the Phase 2.7 trigger / no-trigger mirror
439. LP-546 — untested deterministic branch in skills/autonomous-loop/SKILL.md: --skip-test-guard passed
440. LP-548 — untested deterministic branch in commands/autonomous.md: --skip-test-guard passed

## Counts

- rows: 552
- deterministic: 351
- judgment: 48
- rule: 128
- story: 25
- GAP: 440
