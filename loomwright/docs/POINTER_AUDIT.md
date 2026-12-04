# Pointer Audit — "Pointers, not payloads"

> Audit of every Task-spawn prompt / inter-agent handoff in the plugin sources
> (`agents/*.md`, `skills/*/SKILL.md`, `commands/*.md`) that instructed pasting
> >~1k chars of file-backed content into a spawn prompt. Each true paste site was
> either **converted** to `path + ≤200-char bounded summary + "Read only the sections
> you need"` or kept as a **justified exception** documented below. Verified from the
> files, not memory. Line numbers are as of the audit date (2026-07-20) and will
> drift — the section anchors are the durable reference.
>
> **Transport-only guarantee:** every conversion changes how content travels, never
> which gates, schemas, decisions, or spawn cardinality apply. No agent's behavior
> contract changed.

## The rule

When a spawn input is **file-backed** (job brief, plan file, corpus), pass:

1. the file **path** (repo-relative, or absolute where required — see worktree reality),
2. a **bounded ≤200-char summary**, and
3. the explicit instruction **"Read only the sections you need."**

Keep a paste ONLY where the consumer provably needs the full content every time —
each such exception is enumerated in the table with its justification.

**Worktree reality (hard constraint):** gitignored `.supervisor/` artifacts do **not**
exist inside linked git worktrees. A pointer handed to a worktree-resident consumer
(parallel-path workers) must **pin the main-checkout absolute path and say so in the
prompt text**. Consumers running at the project root (Orchestrator, Execute Manager,
Single-Agent-/Sequential-path Worker, Phase 4.5 spawns) can use the repo-relative path directly.
The normative statement of this rule lives in `skills/async-orchestration/SKILL.md`
Part 2 §"Subagent Spawn Contracts" ("Pointers, not payloads" paragraph).

## Audit table

| # | Site | file:line (at audit) | ~pasted chars | Converted / exception | Rationale |
|---|------|----------------------|---------------|-----------------------|-----------|
| 1 | Supervisor → Orchestrator spawn (`Acceptance criteria: {criteria}`) | `skills/async-orchestration/SKILL.md` §Subagent Spawn Contracts, ~L681 | 0.5–2k (brief acceptance-criteria section) | **CONVERTED** | Brief is file-backed; Orchestrator runs at the project root so the gitignored `.supervisor/jobs/in-progress/` path resolves. Now: brief pointer + ≤200-char summary + read-only-needed-sections. Beads `task: BD-XX` mode (no brief file) points at `bd show {task_id}` or passes criteria inline — the only non-file-backed input on this seam. |
| 2 | Supervisor → Execute Manager spawn (`Subtask list: [{ids, titles, criteria, files, skills, deps}]`) | `skills/async-orchestration/SKILL.md` §Subagent Spawn Contracts, ~L691; mirror in `agents/supervisor.md` §Parallel Path, ~L258 | 1–6k (full per-subtask criteria/file/skill lists) | **CONVERTED** (both mirror sites, kept in sync) | Now: brief pointer (main-checkout path — resolves for the EM, which runs at the project root, NOT inside worker worktrees) + compact index (ids/titles/deps only). EM reads criteria/files/skills/`provides:` from the brief itself (`agents/execute-manager.md` Inputs + Step 1 updated to match). **No-brief (`/supervisor task:`) mode:** no brief file exists — the contract falls back to `.supervisor/requirements/{slug}-plan.md` (Beads-absent) or `bd show {id}` (Beads), or inline criteria as a documented exception (same text at all mirror sites). |
| 3 | Supervisor → Single-Agent-path Worker spawn (`Acceptance criteria: {criteria}`) | `skills/async-orchestration/SKILL.md` §Subagent Spawn Contracts, ~L706 | 0.5–2k | **CONVERTED** | Now: brief pointer + ≤200-char summary. Safe because the Single-Agent-path worker's worktree path IS the project root, so the gitignored brief resolves (stated in the contract text). **No-brief (`/supervisor task:`) mode:** falls back to `.supervisor/requirements/{slug}-plan.md` (Beads-absent) or `bd show {id}` (Beads), or inline criteria as a documented exception. |
| 4 | Supervisor → Sequential-path Code Reviewer spawn (`Task context: {subtask_title} — {criteria}`) | `skills/async-orchestration/SKILL.md` §Subagent Spawn Contracts, ~L732 | 0.5–2k | **CONVERTED** | Same brief-backed criteria; reviewer runs blocking at the project root, path resolves. Now: title + ≤200-char summary + brief pointer. **No-brief (`/supervisor task:`) mode:** falls back to `.supervisor/requirements/{slug}-plan.md` (Beads-absent) or `bd show {id}` (Beads), or inline criteria as a documented exception. |
| 5 | Execute Manager → Worker spawn ("subtask details … criteria") | `agents/execute-manager.md` Step 3, ~L175 | 0.3–1.5k (can exceed 1k on rich criteria) | **CONVERTED** | Now: bounded ≤200-char criteria summary + the **pinned MAIN-CHECKOUT ABSOLUTE brief path** with "Read only your subtask's section" — pinned explicitly because these workers sit in worktrees where the gitignored brief is **absent** (the worktree-reality case). `provides:` stays verbatim (row 6). **No-brief (`/supervisor task:`) mode:** falls back to `.supervisor/requirements/{slug}-plan.md` (Beads-absent) or `bd show {id}` (Beads), or inline criteria as a documented exception — with the same worktree pin (the gitignored plan file is also absent inside worker worktrees, so its main-checkout absolute path is pinned). |
| 6 | Worker `provides:` YAML paste (`Provides (verbatim from the brief's Subtask Contracts)`) | `skills/async-orchestration/SKILL.md` §Worker contract ~L715; `agents/execute-manager.md` Step 3 ~L175; referenced by `agents/supervisor.md` ~L635 | typically <1k (a few YAML lines per subtask) | **EXCEPTION (kept, annotated inline)** | The worker's Step 5.5 outputs-verification re-reads `provides:` **from the spawn prompt** — it is the v12 outputs gate's required input; a pointer would make a correctness gate depend on a file read the worker may skip, and on the parallel path the gitignored brief is absent in the worktree. Small by construction. |
| 6b | Worker `lanes:` YAML paste (`Lanes (verbatim from the brief's Subtask Contracts)`) | `skills/async-orchestration/SKILL.md` §Worker contract; `agents/execute-manager.md` Task template | <1k | **EXCEPTION (kept)** | Same justification as row 6, and load-bearing for the same mechanical reason: the worker's lane-check step RE-READS `lanes:` from the spawn prompt to populate `out_of_lane`, so omitting it silently no-ops the lane gate rather than degrading it. The gitignored brief does not exist inside a linked worktree, so a pointer alone cannot serve the parallel path. Added v15.20.0 (D6); enumerated here because `async-orchestration/SKILL.md` cites this file as the register of paste exceptions. |
| 6c | Worker `Shared local services: <line>` paste (harness-port/06) | `skills/async-orchestration/SKILL.md` §Worker contract (Sequential-/Single-Agent-path Task template); `agents/execute-manager.md` Step 3 Task template (the SEPARATE, independently-authored parallel-path worker prompt — see row 5) | <0.3k (already bounded at the producer: ≤10 non-empty lines, fences stripped, `(truncated)` marker) | **EXCEPTION (kept, added this item)** | Worktree workers cannot read the brief; ≤10 lines, fences stripped, bounded at the producer (Launch Pad Phase 1 action 8 / Phase 5 step 3a) — mirrors rows 6/6b's justification style. OPTIONAL: omitted entirely from both spawn sites when the brief carries no `Shared local services` line. |
| 7 | Launch Pad → Plan Reviewer full-brief paste (`--- BRIEF START --- {complete brief text} --- BRIEF END ---`) | `skills/supervisor-readiness/launch-pad/plan-review.md` §Spawn contract (Phase 5.5) | 4–8k | **EXCEPTION (kept)** | The brief is **not file-backed at review time**: it exists only in Launch Pad's Phase 5 context — the save to `.supervisor/jobs/pending/` is gated ON the Plan Review outcome (PASS saves; FAIL never saves). Pre-saving a file just to point at it would invert the gate. The reviewer must also check every criterion against the full text every time — partial reads defeat the review. |
| 7b | Launch Pad → Plan Reviewer house-rules paste (`--- APPLICABLE RULES --- {read-rules.sh --with-ids output} --- APPLICABLE RULES END ---`, plan-time-rule-routing) | `skills/supervisor-readiness/launch-pad/plan-review.md` §Spawn contract (Phase 5.5); consumed by `agents/plan-reviewer.md` Criterion 17 | typically <1k (only the rules routed to the File Impact Map; omitted entirely when none apply) | **EXCEPTION (kept)** | Plan Reviewer has no `Bash`, so it cannot run `read-rules.sh` itself — the paste is its only view of the store, and Criterion 17 judges the full rule text (statement + id + enforcement + check) against the brief. The same block is also copied into the brief's `## House Rules` section, so it is already inside row 7's paste; the separate block is what makes Criterion 17's skip clause mechanical (block absent ⇒ skip). |
| 7c | Launch Pad → Plan Reviewer source-requirement paste (`--- SOURCE REQUIREMENT --- {the source_requirement file verbatim} --- SOURCE REQUIREMENT END ---`) | `skills/supervisor-readiness/launch-pad/plan-review.md` §Spawn contract (Phase 5.5); consumed by `agents/plan-reviewer.md` Criterion 22 | 1–5k (the requirement file; omitted entirely when the goal was a literal string) | **EXCEPTION (kept)** | The file is on disk, but a pointer would only work for the Task spawn: a routed Plan Reviewer seat (`docs/PROVIDER_ROUTING.md` §"Routed seat protocol") receives the spawn contract's prompt and nothing else, so the requirement has to ride in it like the brief does. Criterion 22 maps every requirement line against the brief, so a partial read defeats it, and the block's presence is what makes its rating mechanical (block absent while the brief names a `Source requirement:` ⇒ `skipped`, never a pass). |
| 8 | Phase 4.5 fix-task findings list (`{numbered list: file:line + description + suggestion}`) | `skills/self-heal-advisory/SKILL.md` Part 2 §"Review-and-fix loop" fix-task spawn prompt — the "Code Reviewer findings to address" list | 0.3–3k | **EXCEPTION (kept, annotated inline)** | **Not file-backed** — `CODE_REVIEW_RESULT` exists only in the reviewer Task's transcript, no durable on-disk artifact, so a pointer has nothing durable to point at. Already bounded by construction (`category=new` + severity ≥ HIGH only), and the fix worker provably needs each finding's full file:line + description + suggestion every time — they ARE the work items. Writing findings to a scratch file just to point at it would add a write path to a review seam that has none. |
| 9 | review-heal fix workers (`{fixable}` findings) | `skills/review-heal/SKILL.md` Step 2 ~L146 and §Validate-Then-Fix ~L404; described in `agents/review-pr.md` | 0.3–3k | **EXCEPTION (kept)** | Same rationale as row 8: transcript-backed review findings (plus validated bot findings resolved in-context from the GitHub API, also not file-backed), bounded, and the fixer needs the full finding text every time. |
| 10 | Phase 4.5 reviewer enrichment lines (`{prior_churn summary}` / `{house_rules summary}` / `{brief_conformance summary}`) | `skills/self-heal-advisory/SKILL.md` Part 2 §"Review-and-fix loop" reviewer spawn prompt — the three ADVISORY lines (PRIOR-CHURN / HOUSE-RULES / BRIEF-CONFORMANCE) directly after the DIFFERENT-LENS DIRECTIVE and ANTI-OVERLAP paragraphs (annotated 2026-09-27, v15.108.0: the every-iteration EXECUTION DIRECTIVE paragraph now sits between ANTI-OVERLAP and these lines) | bounded reader outputs | **ALREADY COMPLIANT (no change)** | These are the *summary half* of the pointer pattern by design: `read-postmortem.sh` / `read-bridge.sh` / `read-rules.sh` emit bounded digests of file-backed corpora. Pointing the reviewer at the raw corpora instead would UNBOUND the content and break two invariants: the readers' fail-safe self-gating (empty output ⇒ omit the line) and the "corpus is fed to the REVIEW lens only, never to workers/fixers" seam. **Annotation (2026-08-17, graphify-tier retirement):** `read-bridge.sh` and the `{area_knowledge summary}` enrichment line this row originally cited (dropped from the placeholder list 2026-09-13, when the pointer became a descriptive anchor) were retired with the tier; the `read-postmortem.sh` / `read-rules.sh` half of the row stays live. Historical row kept — this register is a point-in-time audit, annotated rather than rewritten. **Annotation (2026-09-13, brief-conformance):** a third enrichment line, `{brief_conformance summary}` (BRIEF-CONFORMANCE ADVISORY), joined the two live ones — the acceptance-criteria paste is bounded by the cap in Part 1 of the same skill and the line carries `{brief_path}` as the pointer for anything past the cap (pointer, not payload), so the row's verdict stands. |
| 11 | Rubric grader (`{numbered list of rubric_bullets}`) | `skills/self-heal-advisory/completion-tail.md` §"Outcomes Rubric grading" grader prompt — the "Rubric items" numbered list | 0.2–0.7k (3–7 one-line bullets by authoring rule) | **BELOW THRESHOLD (no change)** | Under 1k by construction, and the grader must score EVERY item — a partial read is a wrong grade. |
| 12 | System Twin contract-builder (`{incident_map}`) | `skills/self-heal-advisory/completion-tail.md` step 4.5 (§"Contract builder (WRITE path — completion tail only)") | small (touched subsystems only) | **BELOW THRESHOLD (no change)** | This-run derived in-context data, not file-backed; bounded to the run's touched subsystems. |
| 13 | `/dreaming` reflection-mode prompts | `commands/dreaming.md` INPUTS block, ~L102–110 | n/a | **ALREADY POINTER-NATIVE (no change)** | Inputs are numbered lists of **absolute paths** to session logs, worker summaries, and briefs; the reflection agent reads the files itself. This is the pattern's reference implementation. |
| 14 | QA Executor → QA Strategist spawns | `agents/qa-executor.md` ~L521, ~L603 | n/a | **ALREADY POINTER-NATIVE (no change)** | `Discovery data at: discovery/`, `Generated tests at: {testDir}/` — path pointers. |
| 15 | `/autonomous` review-heal Task step | `skills/autonomous-loop/multi-iteration.md` §"EVALUATE review-heal step (chained PR review-and-heal — fresh isolated Task context)" | n/a | **ALREADY POINTER-NATIVE (no change)** | Passes `pr_url` + skill reference; the Task resolves the branch and diff itself. |
| 16 | Phase 4.5 red-team advisory lens spawn | `skills/self-heal-advisory/completion-tail.md` §"Advisory red-team lens" | n/a | **ALREADY POINTER-NATIVE (no change)** | Passes branch, PR URL, and a diff *expression* (`git diff $BASE_BRANCH...HEAD`) — the reviewer computes the diff itself. |
| 17 | `/autonomous` refined-requirement templates (`<original requirement body … verbatim>`) | `skills/autonomous-loop/multi-iteration.md` §"Signal 1 — `status: completed` AND `rubric_score N/M` with N<M (stacked rubric gate)" (stacked-mode and merge-and-continue templates) and §"Signal 2 — `status: failed` AND Option C triggered this iteration" (Option-C template) | n/a | **OUT OF SCOPE (no change)** | These are file-**authoring** templates: they produce the next iteration's requirement file — the durable artifact that later handoffs point AT. The copy is artifact creation (with the rubric-freeze invariant attached), not a spawn-prompt paste. |
| 18 | Part 1 "Worker Prompt Template" teaching sketch (`**Acceptance criteria:** {criteria}`) | `skills/async-orchestration/SKILL.md` Part 1 §Background Worker Dispatch, ~L181 | 0.5–2k | **CONVERTED** | Teaching template for background-dispatch mechanics, now showing the same pointer shape as the normative contracts: bounded ≤200-char criteria summary + pinned MAIN-CHECKOUT ABSOLUTE brief path + "read only your subtask's section" (worktree-resident consumer — the worktree-reality case). `provides:` / house-rules / the no-brief (`/supervisor task:`) fallback are deliberately deferred to Part 2 §Subagent Spawn Contracts + `agents/execute-manager.md` Step 3 (the authorities), stated in a note beneath the template. |

Sites 1–5 and 18 were converted in this change; sites 6, **6b**, **6c**, 7–9 (with **7b** and
**7c**, the house-rules and source-requirement pastes) are the justified exceptions; sites 10–17 were audited and found already compliant, below threshold, or out of
scope. (Row 6b — the worker `lanes:` paste — was added later, in v15.20.0/D6, and row 6c — the
worker `Shared local services:` paste — later still, in harness-port/06; both are folded into
the exception count here so this sentence stays a complete index of the table above it.)

### Context digest

**New pointer-native artifact (v15.20.0, D6 — worker shared-context digest + explicit file
lanes).** The per-job `CONTEXT_DIGEST` file (`.supervisor/jobs/context-digests/{basename(brief_path)}`,
built by `scripts/build-context-digest.sh` — see `docs/RESULT_SCHEMAS.md` §"CONTEXT_DIGEST" for
the full artifact contract) is handed to every worker spawned on the job — on both the
Task-spawn carrier (`skills/async-orchestration/SKILL.md` §"Context digest pointer") and the
SDK-runner carrier (`sdk-spike/src/runner.ts`'s `contextDigestPointer`) — as a pointer from day
one; it is never pasted. The pointer is `path + ≤200-char summary + "Read only the sections you
need"`, following exactly **The rule** stated above.

**The worktree rule applies here too.** The digest lives under gitignored `.supervisor/`, so it
does **not exist inside a linked git worktree**. Parallel-path (worktree-resident) workers MUST
receive the **main-checkout absolute path** with the prompt saying so explicitly — the same rule
already governing the brief pointer at site 5 in the audit table above. Single-Agent-/
Sequential-path workers and Execute Manager (all project-root-resident) may use the repo-relative
path directly. A digest pointer resolved from inside a worktree would silently point at nothing —
this is the exact worktree-reality failure mode the **Worktree reality** paragraph above exists to
prevent, now extended to a second artifact alongside the brief itself.

## HONEST CACHE EXPECTATION (do not overclaim)

**Cross-agent prompt-cache reuse is structurally ZERO.** Prompt caching is a prefix
match over the WHOLE rendered request, and the harness renders each agent's `tools:` /
`disallowedTools:` frontmatter BEFORE the system prompt. Every agent type carries a
different tool set, so two different agent types diverge at position 0 no matter how
byte-identical their `.md` openings are. A shared leading block across agent prompts
**cannot** produce cross-agent cache reads — its value is **consistency, dedup, and a
smaller prompt inventory**, and it must be framed as exactly that.

**Empirical corroboration (`.supervisor/requirements/final-state/12-4c-unified-tools-lists.md`,
unified `tools:` superset across all agents):** this requirement unified `tools:` to one
byte-identical superset line for every agent, which mechanically confirms the prediction above
rather than clearing the floor. `disallowedTools` is **subtractive** on the effective rendered
toolset — observed directly via the discriminating control pair `product-owner` (`memory: project`
→ gains effective `Write`/`Edit` despite never declaring them) vs. `orchestrator` (no `memory:`,
otherwise a comparable read-only role → gains nothing), and via `code-reviewer` (`memory: project`
like the gaining agents, yet its `disallowedTools` blocks `Write`/`Edit` and it does NOT gain them).
Because `disallowedTools` still differs per agent after the unification (by design — see
`ARCHITECTURE_CONTRACTS.md` §"disallowedTools (Defense-in-Depth)"), the rendered frontmatter prefix
still diverges at position 0 across agent types even though `tools:` itself is now identical. The
512-token floor is **not cleared**; cross-agent reuse remains structurally zero, exactly as
predicted above.

### The effective-toolset model, and the evidence for it

Review of the unification PR challenged the `memory: project` grant as asserted-not-demonstrated,
and argued no single enforcement model could make both halves of the control-pair argument true.
One model does, and it fits **all 14** pre-unification agents:

```
effective = declared tools:  ∪  (memory: project ? {Write, Edit} : ∅)  −  disallowedTools
```

**How it was observed (state the method, since this is not CI-verifiable):** the Claude Code harness
registers each plugin agent with its *effective* toolset, which is visible to a main-thread session
in the available-agent list. Comparing that list against the pre-unification frontmatter on disk
gives the table below. This is an **environment observation, not a gate** — it cannot be asserted by
a CI check, which is exactly why it is written down here with its method rather than left implicit.

| Agent | `memory:` | Declared `Write`/`Edit` | Denies `W`/`E` | Effective `W`/`E` | Explained by |
|---|---|---|---|---|---|
| product-owner | project | no | no | **yes** | grant |
| qa-strategist | project | no | no | **yes** | grant |
| red-team-reviewer | project | no | no | **yes** | grant |
| launch-pad | project | Write only | no | **Write + Edit** | grant adds `Edit` |
| qa-executor | project | yes | no | yes | already declared |
| code-reviewer | project | no | **yes** | **no** | grant − denylist |
| orchestrator | none | no | no | **no** | no grant (control) |
| plan-reviewer | none | no | yes | no | no grant |
| rubric-grader | none | no | yes | no | no grant |
| execute-manager | none | no | no | **no** | no grant (control) |
| review-pr | none | no | no | **no** | no grant (control) |
| supervisor / worker / context-keeper | none | yes | no | yes | already declared |

**The two rows that carry the argument.** `orchestrator` and `execute-manager` had **no
`disallowedTools` at all** pre-unification and still did **not** have `Write`/`Edit` — so `tools:`
genuinely gates, and "the denylist is the only real gate" is false. `code-reviewer` had
`memory: project` and still did **not** have them — so the denylist genuinely subtracts. Both hold
at once; there is no contradiction.

**A corroboration that was offered and then withdrawn — it does not hold.** An earlier version of
this section cited `product-owner`'s §"Persistence Mode" writing `.supervisor/requirements/*.md` as
proof of an implicit `Write` grant. **That argument is invalid and is retracted here rather than
quietly deleted:** `product-owner`'s pre-unification `tools:` line already included `Bash`, which can
write a markdown file by redirection or heredoc without any `Write`/`Edit` tool. The behaviour is
fully explained without the grant, so it discriminates nothing. The table above rests **only** on the
registered effective toolset, not on this.

**What the evidence does and does not cover.** It covers *which tool names the harness registers* per
agent. It does **not** establish the harness's internal mechanism, and in particular does not show
whether a `memory: project` grant is a scoped memory-directory capability or the general-purpose
`Write`/`Edit` tools. Those are different things with different blast radii, and the distinction is
unresolved here.

**Consequence for the unification:** preserving `Write`/`Edit` for the four `memory: project` agents
is *status-quo preservation*, not a capability expansion — they have those tools today. Denying them
would have removed a live capability.

**One unresolved tension, recorded not smoothed over:** `qa-strategist` was documented as a
"read-only analyzer" while effectively holding `Write`/`Edit`. That contradiction is **pre-existing**
— true before the unification and untouched by it — and the Capability Matrix now reflects the
observed reality rather than the aspiration. Whether it *should* hold them is a real question, and a
separate one from this change.

**Where the cache win is real: SAME-ROLE respawns.** N workers in one Phase 3 wave,
and repeated reviewer / fix-worker spawns in the heal loop, already share identical
agent files — there, stable-prefix-first ordering within each spawn contract plus
volatile-last discipline (task id, paths, criteria summaries at the END of the prompt)
is what pays. The pointer conversions in this audit *help* that: a path + bounded
summary is a much smaller volatile tail than a pasted body, so more of each same-role
prompt is byte-stable across respawns.

**Measurement plan:** the token ledger (`emit-token-ledger.sh`, per-session JSONL
`token_ledger` lines) attributes the change — measure the cache-read share delta on
same-role respawn sequences (Phase 3 waves, heal-loop reviewer spawns) before/after.
Do NOT claim cross-agent cache reuse without ledger evidence (expected ≈ zero per the
above).

## Roadmap: Batch API (documented follow-up only — no code)

Anthropic's Message Batches API offers discounted, async processing that would suit
the plugin's non-interactive analysis surfaces (postmortem categorization, insights
corpus passes, dreaming distillation, eval runs). It is **out of scope for
implementation**: the plugin runs on the Claude Code subscription runtime — there is
no API-key path from hooks/agents to route requests through the Batch API. Recorded
here as a follow-up to revisit if/when an API-key execution path exists (e.g. the
quarantined SDK-runner spike graduating with its own credential model). No code, no
flags, no behavior change ships with this note.
