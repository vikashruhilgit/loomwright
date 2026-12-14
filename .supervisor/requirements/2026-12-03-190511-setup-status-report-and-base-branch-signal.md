# Register setup-status as a host report, with its first signal

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1187

> **Origin (2026-12-03).** The join of the setup-status story and the host-surfaces registry story: the closed PR #1079's contract deferred "`setup status --json` is not listed yet; its report and the base-branch signal arrive in a follow-up".

**As a** host app,
**I want** `setup-status.sh --json` listed in `reports[]` with a committed sample, and a signal that fires when a module the owner relies on is not set up,
**so that** the action area shows setup gaps and offers the right `/setup` step without the host hard-coding module names.

### Acceptance Criteria
- [ ] Given the registry, then a `setup-status` report entry names the script, `--json`, its emitter, its declared `schema_version`, measured runtime and `background`, and validates against a committed scrubbed sample of a real run.
- [ ] Given the base-branch row, then a signal on its `state` (type string) with a condition such as `!= "done"` resolves to the `/setup` command with the `base-branch` subcommand (a declared subcommand, not pinned).
- [ ] Given any further signal added on setup-status rows, then it passes every registry rule from the previous story (no signal to an exclusive, limited or owner-only target).
- [ ] The contract's deferral sentence about setup-status is removed in the same change.

### Non-goals
- New setup modules or changes to setup-status itself.

### Owner decisions
- 2026-12-03: setup-status first; this entry comes last, after both it and the registry have merged (owner answer, /product-owner session).

### Priority: Phase 2
**Rationale:** useful once both foundations exist; small.

### Assumptions
- A field path on a row selected by module name may need the registry's field-path syntax to address an array element by key; if it cannot, the signal uses a path the sample supports and the story states the limit.

### Dependencies
- Depends on: setup-status story; host-surfaces registry story
- Blocks: none

### Risks
- The field-path checker may not address one row of `modules[]`; resolve during planning.

## Validation (must pass before merge)
1. **Static — generator tests:** `bash loomwright/scripts/test-build-capabilities.sh` passes with the new report and signal, plus a mutant showing a wrong field path or type for the new signal is refused.
2. **Static — repo gates:** `bash loomwright/scripts/build-capabilities.sh --check` clean; `bash scripts/ci-local.sh --affected` green.

## Depends on
2026-12-03-190508-one-machine-readable-setup-status.md
2026-12-03-190510-host-surfaces-registry-reports-actions-signals.md

## Touches
loomwright/docs/host-surfaces.json
loomwright/docs/host-surfaces-samples
loomwright/docs/CAPABILITIES_CONTRACT.md
loomwright/capabilities.json
loomwright/scripts/test-build-capabilities.sh
changelog.d/capabilities-setup-status-report.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-14T04:57:23Z
- **Brief:** .supervisor/jobs/done/2026-12-14-setup-status-report-and-base-branch-signal.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1187
