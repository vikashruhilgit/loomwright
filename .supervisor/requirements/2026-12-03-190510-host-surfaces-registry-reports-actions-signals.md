# Host surfaces registry: reports, guarded actions and signals

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1181

> **Origin (2026-12-03).** Items 2, 3 and 5 of the Loomwright Studio host-contract proposal. Prior art: closed PR #1079 (branch `claude/caps-contract-fields-37c19d`), whose registry `docs/host-surfaces.json` and validation went through two `/review-pr` runs. Its escalation comments list every bypass found and closed; use them as the adversarial test list.

**As a** host app,
**I want** a published list of the JSON reports I may run in the background, the guarded actions I may offer on their rows, and the signals that say when a report value needs the owner's attention and which command or action resolves it,
**so that** the action area can show live status and one-click fixes that the kernel limits still guard.

### Acceptance Criteria

**Registry and publication**
- [ ] Given a hand-written registry, then generation validates it fail-closed (one error line, exit 1) and publishes `reports[]`, `actions[]`, `signals[]` sorted in `capabilities.json`; only documented keys are accepted at every level.
- [ ] Given a report, then it names script, args, emitter, declared `schema_version` (checked against what the emitter writes), measured runtime and `background` (required when slow); its field paths are checked against a committed sample output of the report.
- [ ] Given an action, then `args` is the whole invocation with `{row}` / `{answer}` placeholders (each present exactly when its source is declared), `answer` is `{values, requires?}` or `{text}`, `refuses` lists what the script itself refuses, and `manual_only` / `never_from_host` are explicit.
- [ ] Given a signal, then it names a report field, a declared `type` matching the sample, a typed condition, and `resolved_by` a command (with declared args) or an action — never a script.

**Shapes are allowlisted**
- [ ] Every token anything can run is one plain word (no space, comma, `=`, quote, slash, newline; anchored `\A…\z`), or exactly `{row}` / `{answer}`.
- [ ] An action's `args[0]` is a literal subcommand word (never a placeholder or option); a free-text `{answer}` sits only directly after a value-taking flag (read from the script's usage text); an `answer.requires` entry is one flag.
- [ ] A script path is `scripts/` plus lowercase plain segments (no `.`/`..`, no case variant of a real script).

**Kernel limits from the one pin rule (previous story)**
- [ ] Given an action, then it must carry the flag the rule names for its script and every token it can carry (args, answer values, requires flags); `effect: outward` ⇒ `manual_only`; no refusal ⇒ `manual_only`.
- [ ] Given a report or a signal (they carry no kernel flags), then any pin on it is refused outright; a report passing `--confirm` is refused.
- [ ] Given a signal, then it is refused when it resolves to an `exclusive` command, a command with a non-null `host_limit` (so `/automate` and `/janitor`), a flag listed in that command's `host_limits`, or an action that is `manual_only` or `never_from_host`.
- [ ] The adversarial cases from the prior PR's reviews are each a test: placeholder or option as `args[0]`; free-text answer outside a value slot; whitespace/comma/`=`/newline tokens; `..` and case-variant script paths; signal → script; signal → `/automate` bare and `--resume` (also with `exclusive` flipped off); signal → `/janitor`; signal → `merge-pr` / `run-lock-force-unlock` actions; `run-lock.sh release --owner {answer}` without `--force-unlock`; report running `run-lock.sh release` or `gate-eval`; unknown keys.

**Contract**
- [ ] `CAPABILITIES_CONTRACT.md` documents the three arrays, the shape rules, the fail-closed list, and **host obligations**: args are passed as separate argv entries, never joined into a shell string; each placeholder becomes exactly one argv entry; a substituted value (row value, typed answer, requires-flag value) that is empty, begins with `-`, or holds a control character is refused; scripts run with stdin closed.
- [ ] Honest limits state what the generator cannot check: that a report only reads and an action's `effect` are the registry's word; words in a script's comments can satisfy the "argument appears in the script" check.
- [ ] The changelog fragment carries no count of reports or scripts (house rule: a count lives in one authoritative place).

### Non-goals
- The setup-status report entry and its base-branch signal (last story).
- A host implementation; this only publishes and validates.

### Owner decisions
- 2026-12-03: stay at `contract_schema_version` 1, additive (owner answer, /product-owner session).
- 2026-12-03: `/janitor` is owner-only for a host; a signal never starts it (owner answer, /product-owner session).

### Priority: MVP
**Rationale:** the action area's reports, buttons and nudges all come from this registry.

### Assumptions
- The initial registry can start from the closed PR's entries (backlog, backlog-verify-list, janitor, loop-evidence, feature-scorecard, curation-status, machine-load reports; janitor act / force-unlock, backlog stamp, follow-up bundle, merge gate, run-lock force-unlock, guard restore actions; the follow-up, unstamped, unknown, janitor, dreaming, insights, postmortem and scorecard signals), re-validated against main.
- Committed sample outputs are scrubbed real runs (strings blanked, numbers zeroed); a sample captured from live machine process rows must contain no machine-specific values.

### Dependencies
- Depends on: Host limits from one entry-point pin rule (shares the pin rule and generator)
- Blocks: the setup-status report entry story

### Risks
- New bypass routes; mitigated by allowlisted shapes, entry-point pins and the adversarial test list above.

## Validation (must pass before merge)
1. **Static — generator tests:** `bash loomwright/scripts/test-build-capabilities.sh` passes with one registry mutant per fail-closed rule and per adversarial case above, each accepted by the pre-change generator (or refused only by a later, unrelated check) and refused by the intended rule after; a positive control shows a read-only `run-lock.sh status` action is still accepted.
2. **Static — repo gates:** `bash loomwright/scripts/build-capabilities.sh --check` clean; `bash scripts/ci-local.sh --affected` green.

## Depends on
2026-12-03-190512-host-limits-from-one-entry-point-pin-rule.md

## Touches
loomwright/docs/host-surfaces.json
loomwright/docs/host-surfaces-samples
loomwright/scripts/build-capabilities.sh
loomwright/scripts/test-build-capabilities.sh
loomwright/docs/CAPABILITIES_CONTRACT.md
loomwright/capabilities.json
changelog.d/capabilities-host-surfaces-registry.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-13T21:26:38Z
- **Brief:** .supervisor/jobs/done/2026-12-13-cockpit-host-rules-hardening.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1181
