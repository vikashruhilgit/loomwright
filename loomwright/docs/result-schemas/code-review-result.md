## CODE_REVIEW_RESULT

Produced by Code Reviewer agent on review completion.

```yaml
CODE_REVIEW_RESULT:
  schema_version: 3                    # integer, required — v3 adds review_mode + consistency audit fields
  review_mode: enum [diff_review, consistency_audit]  # required — plan/prompt review is an audit_focus, not a mode
  audit_focus: string[]                # required — non-empty iff review_mode=consistency_audit; else []
                                       # allowed values: mirrored_prompt, metadata, counts, docs, hooks, plan_prompt
                                       # A single audit may carry multiple focus tags.
  trigger_paths_detected: string[]     # required — subset of reviewed paths matching audit trigger surfaces
                                       # (agents/, commands/, skills/, docs/, plugin.json,
                                       # hooks.json, .supervisor/jobs/, README.md, CLAUDE.md,
                                       # .claude-plugin/README.md, SKILLS_INDEX.md). Empty = no trigger fired.
                                       # INVARIANT: non-empty ⇒ review_mode MUST equal "consistency_audit".
  scope_expanded: string[]             # required — files added beyond the original diff; [] if no expansion
  files_checked: string[]              # required, non-empty — all files actually read during review
  consistency_checks:                  # required when review_mode=consistency_audit; omit otherwise
    mirrored_prompts:   enum [pass, fail, not_applicable]
    version_strings:    enum [pass, fail, not_applicable]   # authoritative-tier only
    counts:             enum [pass, fail, not_applicable]
    workflow_alignment: enum [pass, fail, not_applicable]
    hooks_parity:       enum [pass, fail, not_applicable]   # advisory; fail cannot raise severity > LOW
  consistency_summary: string          # required when review_mode=consistency_audit
  decision: enum [PASS, FAIL, NEEDS_HUMAN]  # required
  issues: object[]                     # required (can be empty for PASS)
    - severity: enum [BLOCKING, HIGH, MEDIUM, LOW]
      category: enum [new, pre_existing, nit, drift]  # drift added in v3
      drift_kind: enum [version_authoritative, version_secondary, mirrored_prompt,
                        count, workflow, hooks_parity, wording]  # required when category=drift
      file: string                     # file path, or a sentinel: environment (environment-blocked run), brief (unaddressed acceptance criterion; omit line)
      line: integer                    # optional — line number
      description: string              # what's wrong
      suggestion: string               # optional — how to fix
      needs_human: boolean             # optional (heal-escalation/01) — true ONLY under decision=NEEDS_HUMAN, on the issue(s) a human must rule on; every other issue stays unmarked and is fixable
  pattern_proposals: object[]          # optional — patterns for CLAUDE.md
    - pattern: string
      file: string
      description: string
  knowledge_sources_used: string[]     # optional (v14.28.0+) — advisory, non-gating telemetry: which memory sources the reviewer consulted. Reviewer-reachable tags ONLY: `project_memory`, `agent_memory:code-reviewer`, `brain_context` (its consult reads per-agent + project memory) — a subset of, and spelled per, the canonical vocabulary in `docs/result-schemas/session-end-jsonl.md` §"Knowledge-source tag vocabulary". **(Retired 2026-08-17 — graphify-tier retirement.)** The reviewer's optional brain-context consult was removed with the tier; `brain_context` **stays in the reviewer-reachable vocabulary** (open set, no schema change; past emissions remain valid) but has **no live reviewer path that emits it** as of this change. The reviewer does NOT run `read-lessons.sh` or consult the System Twin, so it MUST NOT emit `lessons:<category>` or `twin:<path>` on a CODE_REVIEW_RESULT (those belong to the cross-agent open set on SUPERVISOR_RESULT). Self-reported — records *claimed* usage, not machine-verified reads. Absent ⇒ "none used". NEVER changes the `decision`, NEVER blocks the PR; NOT enumerated by the Code Reviewer SubagentStop hook. Additive — does NOT bump `schema_version` (stays 3).
  house_rule_verdicts: object[]        # optional (#431/#432) — advisory, non-gating: one entry per house rule the
                                       # reviewer was given (`read-rules.sh --with-ids` output; agents/code-reviewer.md step 5c).
                                       # Absent ⇒ an older emitter, or no house rule applied. Never changes `decision`.
    - id: string                       # the rule's `id`, as the reader printed it
      verdict: enum [followed, violated, conflicts_with_requirement, not_applicable]
      reason: string                   # one line — what the reviewer saw; for conflicts_with_requirement, names the requirement
  cannot_determine: object[]           # optional (#433) — what no reading of the diff can settle (layout at a width,
                                       # computed contrast, real timing, evidence outside the diff). Admission rule: agents/code-reviewer.md step 5.
                                       # Absent ⇒ an older emitter, or nothing undecidable. Never a finding, never changes `decision`.
    - item: string                     # the property or acceptance criterion left undecided
      reason: string                   # one line — what would have to run or be read to decide it; empty or a bare "runtime-only" is rejected
  contract_impact: none | object[]     # required on v3 — the changed-contract consumers record (agents/code-reviewer.md step 4b).
                                       # The bare scalar `none` when the diff changes no contract; else a non-empty array, one entry
                                       # per changed contract. Absent, null, empty or `[]` is rejected. A v2 block carries no such field.
    - contract: string                 # the changed contract (a signature, a result field, an exit code, a CLI flag, an env var, …)
      consumers_found: integer         # >= 0 — every consumer found, inside or outside the diff
      search: enum [lsp, grep, repo_map]      # how the consumers were found
      verdict: enum [ok, broken, unverified]  # broken > unverified > ok; ok needs consumers_found >= 1, broken needs a listed issue
      reason: string                   # one line — what was read or run; for unverified, why it could not be checked
  summary: string                      # required — concise review summary
```

**Validation rules (schema_version: 3):**
- `schema_version` must equal `3` (v2 still accepted for backward compatibility / legacy agent memory)
- `review_mode` must be one of: `diff_review`, `consistency_audit`
- `audit_focus` is required; non-empty iff `review_mode == consistency_audit`; each element ∈ {mirrored_prompt, metadata, counts, docs, hooks, plan_prompt}
- `trigger_paths_detected` is required (may be empty)
- **Cross-field invariant:** if `trigger_paths_detected` is non-empty → `review_mode` MUST equal `consistency_audit`
- `files_checked` must be a non-empty array
- `scope_expanded` must be present (may be empty for `diff_review`)
- When `review_mode == consistency_audit`: `consistency_checks` object with all 5 sub-keys present; `consistency_summary` non-empty
- `decision` must be one of: `PASS`, `FAIL`, `NEEDS_HUMAN`
- Each issue must include `category` ∈ {new, pre_existing, nit, drift}
- When `category == drift`: `drift_kind` required
- **`drift_kind` severity caps are enforced** (issues violating these caps are rejected):
  - `drift_kind ∈ {count, version_secondary}` → severity MUST be `≤ MEDIUM`
  - `drift_kind ∈ {hooks_parity, wording}` → severity MUST be `≤ LOW`
  - `drift_kind ∈ {version_authoritative, mirrored_prompt, workflow}` → no cap
- When `decision=FAIL`: `issues` must contain at least one issue with `category ∈ {new, drift}` AND severity ∈ {BLOCKING, HIGH}. Because of the caps above, `count`, `version_secondary`, `hooks_parity`, and `wording` drift cannot satisfy FAIL on their own
- When `decision=NEEDS_HUMAN`: `issues` must be non-empty
- `needs_human` (per issue) is optional (additive, heal-escalation/01, schema version unchanged at 3). When present it MUST be a boolean, and `true` is rejected under any decision but `NEEDS_HUMAN` (v3 rule o). It is never REQUIRED: a `NEEDS_HUMAN` block with no marked issue stays valid (every earlier emitter), and Supervisor Phase 4.5 reads it as "every issue needs a human" — today's behaviour. With ≥1 marked issue, Phase 4.5 runs one fix round for the unmarked at-floor issues before it escalates, and never fixes a marked one (`skills/self-heal-advisory/SKILL.md`, the `NEEDS_HUMAN` branch of the heal loop).
- An issue with the `file: environment` sentinel, matched in any letter case (an environment-blocked review: the diff could not be read — the diff command failed, or it returned empty while the PR has changed files — or git/bash/permissions failed) is allowed only under `decision: NEEDS_HUMAN`, with or without `needs_human`; under `PASS` or `FAIL` the block is rejected (v3 rule q, cross-field, no new field and no schema version change). A review that did not run is never a clean pass, and never a `FAIL` a fix worker could act on; `/review-pr` and Phase 4.5 map that `NEEDS_HUMAN` to `ESCALATED`.
- `knowledge_sources_used` is optional (additive in v14.28.0, schema version unchanged at 3). When present it MUST be an array of short lowercase source-tag strings drawn ONLY from the reviewer-reachable subset `project_memory`, `agent_memory:code-reviewer`, `brain_context` of the canonical vocabulary in `docs/result-schemas/session-end-jsonl.md` §"Knowledge-source tag vocabulary" — the Code Reviewer does not run `read-lessons.sh` or consult the System Twin, so `lessons:<category>` / `twin:<path>` MUST NOT appear here (they are valid on SUPERVISOR_RESULT, whose run does read those). **(Retired 2026-08-17 — graphify-tier retirement.)** The reviewer's optional brain-context consult was removed with the tier, so no live reviewer path emits `brain_context`; the tag **stays in the reviewer-reachable vocabulary** (open set, no schema change — stays 3; past emissions remain valid). The value is **self-reported** (claimed usage, not machine-verified). Absent ⇒ "none used". The field is **advisory and non-gating**: it NEVER changes the `decision`, NEVER blocks the PR, and is NOT enumerated by the Code Reviewer SubagentStop hook, so blocks with or without it validate unchanged. Pre-v14.28.0 blocks without this field remain valid.
- `house_rule_verdicts` is optional (additive, #431/#432 — schema version unchanged at 3). Absent ⇒ valid (every earlier emitter; a review with no applicable house rule), and `[]` is valid. When present the hook checks SHAPE only (v3 rule m): an array of mappings, each with exactly the keys `id` / `verdict` / `reason`, non-empty `id` and `reason`, `verdict` ∈ {followed, violated, conflicts_with_requirement, not_applicable}, and no `id` twice. **No rule ties a verdict to `decision`:** a `violated` or `conflicts_with_requirement` entry on a PASS block is legal, and a verdict is never a finding. A malformed field blocks the stop like any malformed field (the reviewer re-emits); what the verdicts SAY never does. A `must` rule's verdict is the reviewer's static read only — the stamped-check gate (`scripts/rules-gate-verdict.sh`) is unchanged. Supervisor Phase 4.5 projects the field into its `house_rules_line` report line (`skills/self-heal-advisory/SKILL.md` §"House-rule verdicts line").
- `cannot_determine` is optional (additive, #433 — schema version unchanged at 3). Absent ⇒ valid, and `[]` is valid. When present the hook checks (v3 rule n): an array of mappings, each with exactly the keys `item` / `reason`, a non-empty `item`, and a non-empty `reason` that is more than a bare runtime label (`runtime-only`, `runtime`, `unknown` and the like — the validator's `BARE_RUNTIME_REASONS`). It cannot judge whether a real reason is correct, only that one was given. The field replaces the old one-line `cannot_determine` summary for brief-conformance criteria (`agents/code-reviewer.md` step 5a) and also records any UI property that needs a rendered page; the step-3 interaction-behaviour lens questions are never admissible. No caller reads the field today; it is for the human reading the review.
- `contract_impact` is REQUIRED on every `schema_version: 3` block (v3 rule p). It became required without a version bump, an owner-decided exception recorded in `schema-versioning.md`; a `schema_version: 2` block carries no such field and is never checked for one. The value is either the bare scalar `none` (the diff changes no contract) or a non-empty array of mappings, one per changed contract. An absent field blocks (`is missing the contract_impact field`); null, empty, `[]` or any other scalar blocks with a different reason (`contract_impact must be none or a non-empty array`). Each entry has exactly the keys `contract` / `consumers_found` / `search` / `verdict` / `reason`: a non-empty `contract` and `reason`, `consumers_found` an integer ≥ 0, `search` ∈ {lsp, grep, repo_map}, `verdict` ∈ {ok, broken, unverified}; an extra key blocks. Two cross-field rules: `verdict: ok` with `consumers_found: 0` blocks (zero hits are never `ok`; record `unverified` with the reason), and a block with at least one `broken` entry and an empty `issues` array blocks (a broken consumer is a finding). Entry verdict precedence is `broken` > `unverified` > `ok`. Every entry-level block message names `contract_impact[<index>]`, and every rule-p message ends `(v3 rule p)`. **No rule ties a verdict to `decision`:** a `broken` entry whose issue is a MEDIUM stale doc sits legally on a PASS block, and `unverified` binds to the verdict by the reviewer's own step-5 rule, not by the hook. In a heal round with a DO-NOT-REPORT line, a broken consumer whose finding matches a dismissed fingerprint is recorded `unverified`, its `reason` naming the dismissed finding, so a `broken` entry always has a listed issue behind it. An environment-blocked review writes one `unverified` entry, never `none`. No caller parses the field today: the hook checks it and the human reading the review uses it.
- `summary` must be present

**Validation rules (schema_version: 2, legacy):**
- `schema_version` must equal `2`
- `decision` must be one of: `PASS`, `FAIL`, `NEEDS_HUMAN`
- When `decision=FAIL`: `issues` must contain at least one `new` issue with BLOCKING or HIGH severity
- When `decision=NEEDS_HUMAN`: `issues` must be non-empty
- Each issue must include `category` ∈ {new, pre_existing, nit}
- Only `new` issues with BLOCKING/HIGH severity can trigger FAIL
- `summary` must be present
- `contract_impact` is not part of v2: a v2 block validates without it, and one that carries it is not checked

**Migration notes (v2 → v3):**
- v3 introduces review modes and a repo-consistency audit contract. Existing v2 producers remain valid.
- The `drift` category and `drift_kind` enum make consistency-audit findings first-class issues rather than free-text notes, and the severity caps prevent advisory drift (counts, hooks parity, wording) from blocking PRs.
- Plan/prompt review is represented as `audit_focus: plan_prompt` (not a distinct `review_mode`), so a single audit touching both prompts and metadata emits one result with multiple focus tags instead of requiring mode precedence rules.
- The `trigger_paths_detected` ↔ `review_mode` cross-field invariant is what makes the new hook enforcement possible: the reviewer is accountable to its own self-report of which trigger surfaces the diff touched.

---

