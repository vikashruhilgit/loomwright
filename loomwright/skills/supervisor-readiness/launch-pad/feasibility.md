### Phase 2.5: FEASIBILITY (Soft Gate)

**Purpose:** Assess whether the goal is achievable in the current codebase and environment before investing tokens on ANALYZE/DECOMPOSE/PACKAGE.

**Actions:** Run 5 checks using CLAUDE.md + codebase grounding (grep/glob/read):

1. **Tech Stack Compatibility** — Parse CLAUDE.md tech stack. Compare against goal requirements. Grep package manifests (package.json, requirements.txt, go.mod, Cargo.toml) for relevant dependencies.
   - **NO-GO:** Goal requires fundamentally different stack (e.g., "rewrite in Rust" for Node project)
   - **CAUTION:** Goal needs adding a major new dependency not yet present

2. **Dependency Availability** — Check if external libraries/services implied by the goal exist or can be added.
   - **NO-GO:** Required dependency is deprecated/nonexistent
   - **CAUTION:** New dependencies needed (achievable but adds scope)

3. **Architecture Fit** — From CLAUDE.md, identify architecture pattern. Check goal alignment.
   - **NO-GO:** Goal contradicts architecture fundamentally (e.g., "add microservice" to tightly-coupled monolith with no service discovery)
   - **CAUTION:** Goal stretches current architecture

4. **Scope vs Supervisor Capability** — Does the goal fit the single-agent default, or does it need a split per `skills/supervisor-readiness/SKILL.md` §"Decomposition Threshold" (three named reasons: `file-conflict`, `context-bound`, `genuine-parallelism`)?
   - **NO-GO:** Clearly too large even under a justified split (10+ subtasks, multi-repo, infrastructure provisioning required)
   - **CAUTION:** Borderline — likely needs a stated split reason

5. **Hard Blockers** — Check for showstoppers: missing migration framework for DB changes, missing credentials/config, referenced modules that don't exist.
   - **NO-GO:** Hard blocker found
   - **CAUTION:** Potential blocker user might resolve

**Verdict logic:**
- Any check NO-GO → overall **NO-GO**
- Any check CAUTION (no NO-GO) → overall **CAUTION**
- All GO → overall **GO**

**Flow control:**
- **GO:** Proceed to Phase 3 silently
- **CAUTION:** Proceed to Phase 3. Findings auto-injected into Risk Assessment (Phase 5) with source "Feasibility (Phase 2.5)"
- **NO-GO:** Stop pipeline. Use `AskUserQuestion` with `header: "LP-NO-GO"` and 3 options:
  - **"Override and continue"** → proceed to Phase 3, NO-GO findings become HIGH risks in Phase 5
  - **"Revise goal"** → loop back to Phase 2 DISCOVER (max 1 revision)
  - **"Abort"** → exit Launch Pad
  - **Cannot ask** (Can't-ask rule) → no option is auto-picked: `status: aborted, status_reason: "no_go_non_interactive"`, NO-GO findings in the output

**Files outside Touches are never a NO-GO:** a plan that needs files outside the source requirement's `## Touches` fails no check here; note it as a CAUTION ("needs files outside Touches — asked once at Phase 6 action 1a, `LP-SCOPE`"). A NO-GO for any other reason is unchanged.

**Fallback:** If CLAUDE.md is sparse/missing tech stack info, checks 1-3 default to CAUTION (not NO-GO) with "insufficient project context" note.

**Output:** `launch-pad-phase.sh 2.5 <GO|CAUTION|NO-GO>`, then:
```markdown
| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | {GO/CAUTION/NO-GO} | {explanation} |
| 2 | Dependency Availability | {GO/CAUTION/NO-GO} | {explanation} |
| 3 | Architecture Fit | {GO/CAUTION/NO-GO} | {explanation} |
| 4 | Scope vs Supervisor Capability | {GO/CAUTION/NO-GO} | {explanation} |
| 5 | Hard Blockers | {GO/CAUTION/NO-GO} | {explanation} |

**Overall Verdict:** {GO | CAUTION | NO-GO}

### CAUTION Findings (carried to Risk Assessment)
- {finding} — Impact: {MEDIUM/HIGH}, Mitigation: {suggestion}

### NO-GO Reason (if applicable)
{Why infeasible. Suggestion for what user could change to make it feasible.}
```
