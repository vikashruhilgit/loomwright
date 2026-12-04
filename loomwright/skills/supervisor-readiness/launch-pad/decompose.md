### Phase 4: DECOMPOSE (Subtask Structure)

**Purpose:** Default to ONE subtask; split only per `skills/supervisor-readiness/SKILL.md` §"Decomposition Threshold" (three named reasons: `file-conflict`, `context-bound`, `genuine-parallelism`).

**Actions:**

> **Subtask id scheme (RULE):** number subtasks **plain numeric, 1-based, sequential** (`1, 2, 3, …`) — never alpha-suffixed (`1a`/`1b`) and never any other prefixed form. Use this scheme in the Subtask Structure table's `#` column AND in every `from:` reference in the Subtask Contracts YAML. Full rule + rationale: `skills/supervisor-readiness/SKILL.md` §"Subtask Structure" (do not restate it here).

1. Default to a single subtask whose acceptance criteria are the **checklist for one worker** — not a template for generating subtasks. Split a Phase 3 file group off into its own subtask only when one of the threshold's three named reasons fires; when it does, record the triggering reason verbatim as `- **Split reason:** <reason>` in the brief's `## Configuration` (omit the line entirely for a single-subtask brief — see the threshold section for the exact recording rule)
2. For each subtask: title, acceptance criteria subset, estimated files, skill references, **structured `provides` / `requires` / `external_requires` / `lanes` lists**
3. Analyze dependencies (which subtasks depend on which) — derive these from `requires` entries, not free-form prose
4. Compute parallelism:
   - **LAUNCHABLE:** Empty `requires` + no file overlap with other LAUNCHABLE subtasks
   - **BLOCKED:** Non-empty `requires`, OR file overlap with a LAUNCHABLE subtask
5. Estimate batches and recommended worker count (single-subtask brief: 1 batch, 1 worker)
6. Author the brief's `## Context Pack`: one `### Pack N` entry per subtask (its check command, then its files with line ranges and why, or `files: unnamed` with the reason), from the Phase 3 File Impact Map and the reads already done — no new reads just for the pack. Format and rules: `skills/supervisor-readiness/SKILL.md` §"Context Pack" (do not restate them here)

#### Provides / Requires / External Requires / Lanes Schema

Every subtask MUST declare what it produces (`provides`), what it consumes from siblings (`requires`), and what paths it owns (`lanes`). These structured lists replace ad-hoc dependency prose and feed Plan Reviewer Criterion 12 (provides/requires) and Criterion 16 (lanes) plus Execute Manager's pre-spawn verification gate.

**`provides` items** — one of three kinds, all addressable on disk after the subtask completes:

- `{kind: "file", path: "<relative-path>"}` — a file that must exist after the subtask completes
- `{kind: "symbol", path: "<relative-path>", name: "<identifier|heading|frontmatter-key>"}` — a named identifier, heading, or frontmatter field present in that file
- `{kind: "type", path: "<relative-path>", name: "<TypeName>"}` — a TypeScript / language type defined in that file

**`requires` items** — references to outputs a sibling subtask must produce first:

- `{from: "<sibling-subtask-id>", kind: "file"|"symbol"|"type", path: "<path>", name: "<name>"}`

**`external_requires`** — a separate top-level YAML list of free-text strings naming things outside the brief's scope (third-party APIs, OS-level CLIs, undocumented Claude Code features). These are NOT cross-referenced from `requires`.

**`lanes`** — a separate top-level YAML list of repo-relative path globs the subtask OWNS. Full contract, including the reachability-based lane-collision test and the visibility-vs-preservation distinction: `skills/supervisor-readiness/SKILL.md` §"Lane Declaration Schema" (do not restate it here).

**Example subtask block:**

```yaml
# Subtask 2 — JWT guard (BLOCKED by #1)
provides:
  - {kind: "file", path: "src/auth/jwt.guard.ts"}
  - {kind: "symbol", path: "src/auth/jwt.guard.ts", name: "JwtAuthGuard"}
requires:
  - {from: "1", kind: "type", path: "src/auth/types.ts", name: "AuthContext"}
lanes:
  - "src/auth/jwt.guard.ts"
external_requires:
  - "@nestjs/passport >= 10.0"
```

**Authoring rules (enforced by Plan Reviewer Criterion 12 for provides/requires, Criterion 16 for lanes):**

- **Anchor every contract block with `# Subtask N`** (N = its Subtask Structure `#` id), `### Subtask N`, or a `subtask_N:` key — the `outputs_verified` gate (`scripts/verify-provides.sh`) locates the block ONLY by that token. Never anchor with a slug key (`subtask_id: foo-01`); extra keys are fine *under* a real anchor. Checked mechanically before review (Phase 5.5 action 1b)
- Every subtask SHOULD have a non-empty `provides`. Purely-deletion subtasks may use `provides: []` but MUST include a justification comment on the line above (e.g. `# provides: [] — pure deletion, removes deprecated module`)
- Reject vague provides like `"adds feature"` or `"updates code"` — every entry MUST be a `{kind: file|symbol|type, path, name?}` addressable on disk
- A provides entry must survive the rest of its subtask: the gate checks it on disk once the subtask completes, after every step of it has run. Never list a file a later step deletes — the usual case is a `changelog.d/` fragment in a subtask that also runs the version bump, which folds the fragment into `CHANGELOG.md` and deletes it. Name what remains instead (`{kind: "symbol", path: "CHANGELOG.md", name: "<headline>"}`). A lane subtask that writes the fragment and never bumps lists the fragment itself
- `external_requires` is for things outside the brief's scope; do NOT cross-reference it from `requires` (the `from` field of `requires` MUST point to a sibling subtask ID, never an external item)
- A subtask with non-empty `requires` is BLOCKED. The parallelism analysis MUST show it as blocked by the producing subtask(s) listed in its `requires.from` set, never as LAUNCHABLE
- Every subtask MUST also declare `lanes:` (non-empty, same `[]`-with-justification exception as `provides`)

**Output:** `launch-pad-phase.sh 4 <N subtasks>`, then:
```markdown
### Subtask Structure

| # | Title | Criteria | Est. Files | Skills | Status |
|---|-------|----------|-----------|--------|--------|
| 1 | {title} | {criteria subset} | {count} | {skills} | LAUNCHABLE |
| 2 | {title} | {criteria subset} | {count} | {skills} | LAUNCHABLE |
| 3 | {title} | {criteria subset} | {count} | {skills} | BLOCKED (by #1) |

### Subtask Contracts

For each subtask, emit a YAML block with `provides`, `requires`, `lanes`, and `external_requires`:

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "src/auth/jwt.guard.ts"}
  - {kind: "symbol", path: "src/auth/jwt.guard.ts", name: "JwtAuthGuard"}
  - {kind: "type", path: "src/auth/types.ts", name: "AuthContext"}
requires: []
lanes:
  - "src/auth/jwt.guard.ts"
  - "src/auth/types.ts"
external_requires:
  - "@nestjs/passport >= 10.0"

# Subtask 3
provides:
  - {kind: "file", path: "src/auth/auth.controller.ts"}
  - {kind: "symbol", path: "src/auth/auth.controller.ts", name: "AuthController"}
requires:
  - {from: "1", kind: "symbol", path: "src/auth/jwt.guard.ts", name: "JwtAuthGuard"}
  - {from: "1", kind: "type", path: "src/auth/types.ts", name: "AuthContext"}
lanes:
  - "src/auth/auth.controller.ts"
external_requires: []
```

### Dependency Graph

```
Subtask 1 ──→ Subtask 3
Subtask 2 (independent)
```

(Edges derived from `requires.from` entries: each `from: "X"` becomes an edge `consumer → X`.)

> **Reading this example under the Decomposition Threshold:** only subtasks 1 and 2 justify the split (5 and 3 files, zero overlap → `genuine-parallelism`). Subtasks 3 and 4 are dependency-ordered extensions riding on that already-justified split, not independent grounds to fan out — a smaller goal with no qualifying reason stays a SINGLE subtask.

### Parallelism Analysis

- **Batch 1:** Subtask 1, Subtask 2 (parallel — both have empty `requires`)
- **Batch 2:** Subtask 3 (after Subtask 1 — has `requires` entries pointing at Subtask 1)
- **Recommended workers:** {N}
- **Estimated batches:** {N}
```
