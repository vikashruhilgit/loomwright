# Host limits in `commands[]`, from one entry-point pin rule

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1166

> **Origin (2026-12-03).** Items 1 and 6 of the Loomwright Studio host-contract proposal, plus the kernel-limit lessons of closed PR #1079 (branch `claude/caps-contract-fields-37c19d`, head 4eab57e; ESCALATED with one MEDIUM open). Token-level pins were bypassed in every review round (`/automate --resume` re-enters the merge without `--auto-merge`; a plain `run-lock.sh release` breaks a live lock without `--force-unlock`). Use the branch and its escalation comments as evidence, not as the spec.

**As a** host app drawing an action area with Manual / Ask / Auto modes,
**I want** each command in `capabilities.json` to say whether a host may offer it at all, and which of its flags or subcommands a host may never offer,
**so that** the host can build buttons from published data without ever crossing a kernel limit.

### Acceptance Criteria

**One pin rule over entry points**
- [ ] Given the generator, then exactly ONE rule maps an invocation to its required host limit (`never_from_host` ⊃ `manual_only`), and every surface that publishes something a host can run (commands now; reports, actions, signals in the next story) reads that same rule — no surface restates its own token list.
- [ ] Given the rule, then it pins entry points, with read-only allowlists rather than denylists:
  - `/automate` as a whole ⇒ `never_from_host` (it executes the merge gate in every mode, including bare and `--resume`);
  - `/janitor` as a whole ⇒ `manual_only` (its own flow can break the run lock);
  - `run-lock.sh` with any subcommand other than its read-only ones (`status`, `liveness`, `probe`) ⇒ `manual_only`;
  - `guard-backstop.sh` (restores protected files) and `guard-arm.sh` (disarms the test guard) ⇒ `manual_only`;
  - `automate-next-step.sh`, `gate-eval`, `--merge-parked`, `--auto-merge` ⇒ `never_from_host`;
  - matching is case-insensitive.
- [ ] Given each command, then `commands[]` publishes `host_limit` (the whole command: `never_from_host | manual_only | null`) and `host_limits` (per declared flag/subcommand the rule pins), so `/automate` reads `host_limit: never_from_host` with its merge flags listed.

**Contract**
- [ ] `CAPABILITIES_CONTRACT.md` documents `host_limit` and `host_limits`, states that a host never offers a `never_from_host` command/flag as a button and only shows a `manual_only` one for the owner to run, lists the pinned entry points, and states the honest limits (classification is a hand reading checked for form; a new script or command that reaches a pinned entry point must be added to the rule).
- [ ] `contract_schema_version` stays `1`; both fields are additive, and the compatibility paragraph lists them.

### Non-goals
- Declaring command detail (previous story).
- reports[], actions[], signals[] (next story), which read the same rule.
- Changing any command's behaviour; this only declares and publishes.

### Owner decisions
- 2026-12-03: `/janitor` is owner-only for a host — no host button, no signal starts it (owner answer, /product-owner session).
- 2026-12-03: stay at `contract_schema_version` 1, additive (owner answer, /product-owner session).

### Priority: MVP
**Rationale:** the pin rule and command limits are the foundation every other host surface reads; without them a host can offer the merge.

### Assumptions
- `/autonomous` and `/supervisor` never merge (documented), so their `host_limit` is null; they stay `exclusive`.

### Dependencies
- Depends on: Command detail (needs each command's declared flags and subcommands)
- Blocks: the host-surfaces registry story

### Risks
- A pinned entry point added later by a new script or command is missed unless the rule is updated; the contract's honest limits say so.

## Validation (must pass before merge)
1. **Static — generator tests:** `bash loomwright/scripts/test-build-capabilities.sh` passes, with a mutant per pinned entry point (including `/automate --resume`, bare `/automate`, `run-lock.sh release` without `--force-unlock`, case variants), each shown to be accepted by the pre-change generator and refused (or correctly limited) after.
2. **Static — repo gates:** `bash loomwright/scripts/build-capabilities.sh --check` clean; `bash scripts/ci-local.sh --affected` green.

## Depends on
2026-12-03-190509-command-detail-in-commands.md

## Touches
loomwright/scripts/build-capabilities.sh
loomwright/scripts/test-build-capabilities.sh
loomwright/docs/CAPABILITIES_CONTRACT.md
loomwright/capabilities.json
changelog.d/capabilities-host-limits.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-12T18:29:08Z
- **Brief:** .supervisor/jobs/done/2026-12-12-host-limits-entry-point-pin-rule.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1166
