# Command detail in `commands[]`: effect, needs, exclusive, subcommands, flags

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1129

> **Origin (2026-12-03).** Items 1 and 6 of the Loomwright Studio host-contract proposal, plus the kernel-limit lessons of closed PR #1079 (branch `claude/caps-contract-fields-37c19d`, head 4eab57e; ESCALATED with one MEDIUM open). Token-level pins were bypassed in every review round (`/automate --resume` re-enters the merge without `--auto-merge`; a plain `run-lock.sh release` breaks a live lock without `--force-unlock`). Use the branch and its escalation comments as evidence, not as the spec.

**As a** host app drawing an action area with Manual / Ask / Auto modes,
**I want** each command in `capabilities.json` to say what it does (effect), what it needs, whether it owns the checkout, and its subcommands and flags,
**so that** the host can describe and group commands from published data instead of parsing command docs.

### Acceptance Criteria

**Command detail**
- [ ] Given every `loomwright/commands/*.md`, then its frontmatter declares `effect` (`read | local-write | outward`), `needs` (tools/env names), `exclusive` (takes the per-checkout run lock), `subcommands`, `flags`, and `effect_by` for any mode whose effect differs (never above `effect`); generation fails closed on a missing or off-enum key, a malformed list, or a declared flag/subcommand the command's doc (including its split parts) never mentions.
- [ ] Given generation, then `commands[]` publishes those fields, sorted, with empty lists/maps as `[]`/`{}`.

**Contract**
- [ ] `CAPABILITIES_CONTRACT.md` documents every new field and states the honest limit: the effect classification is a hand reading of each command's doc, checked for form, not for truth.
- [ ] `contract_schema_version` stays `1`; every field is additive, and the compatibility paragraph lists them.

### Non-goals
- Host limits and the pin rule (next story).
- reports[], actions[], signals[] (registry story).
- Changing any command's behaviour; this only declares and publishes.

### Owner decisions
- 2026-12-03: stay at `contract_schema_version` 1, additive (owner answer, /product-owner session).

### Priority: MVP
**Rationale:** the command facts every later host surface builds on.

### Assumptions
- Command frontmatter can carry the new keys without breaking the plugin loader (the closed PR did so for all commands).

### Dependencies
- Depends on: none
- Blocks: the host-limits story

### Risks
- Adding frontmatter grows command docs; the command-router size limit and token budgets must hold (`setup.md` was within bytes of its router limit). Keep runtime paths as `${CLAUDE_PLUGIN_ROOT}/...`; do not shorten them to fit.

## Validation (must pass before merge)
1. **Static — generator tests:** `bash loomwright/scripts/test-build-capabilities.sh` passes, with a frontmatter mutant per fail-closed rule (missing/off-enum key, malformed list, undocumented flag or subcommand, `effect_by` above `effect`), each shown to be accepted by the pre-change generator and refused after; a flag documented only in a split part is accepted.
2. **Static — repo gates:** `bash loomwright/scripts/build-capabilities.sh --check` clean; `bash scripts/ci-local.sh --affected` green (command parts, token budgets, doc currency, version bump fixtures, pipefail grep).

## Size note
Touches every command doc (a frontmatter block each). It stays one PR because the fail-closed check requires every command to declare the keys in the same change; the per-file edit is mechanical.

## Depends on
none

## Touches
loomwright/commands
loomwright/scripts/build-capabilities.sh
loomwright/scripts/test-build-capabilities.sh
loomwright/docs/CAPABILITIES_CONTRACT.md
loomwright/capabilities.json
loomwright/scripts/test-command-parts.sh
scripts/test-bump-version.sh
loomwright/docs/prompt-token-budgets.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md
changelog.d/capabilities-command-detail.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-10T12:45:54Z
- **Brief:** .supervisor/jobs/done/2026-12-09-command-detail-in-commands.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1129
