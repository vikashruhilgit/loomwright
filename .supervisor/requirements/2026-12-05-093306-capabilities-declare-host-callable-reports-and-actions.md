# The automation profile's reader and writer are declared in the host surfaces registry

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1193

Source: Studio review of item 2026-12-05-093304, 2026-12-05. A host (Studio) may only call a Loomwright write that the installed plugin declares (Studio decision D53). Rewritten the same day: the first draft of this item designed its own `reports` / `actions` arrays, which duplicated `2026-12-03-190510-host-surfaces-registry-reports-actions-signals` (the registry, its shape rules and its fail-closed checks). This item now only adds two entries to that registry.

**As an** owner whose host app (Studio) edits Loomwright settings on my behalf,
**I want** `automation-profile.sh get` and `set` declared in the host surfaces registry,
**so that** Studio can show and change a repo's automation profile through a call the installed plugin promises, under the same checks as every other host action.

### Problem (checked against origin/main, 8dc8bac)

1. Item 093304 adds `loomwright/scripts/automation-profile.sh get|set`; Studio needs to call both from its owner-only route.
2. Item 190510 adds the registry (`loomwright/docs/host-surfaces.json`), its validation in `build-capabilities.sh`, and the `reports[]` / `actions[]` / `signals[]` arrays in `capabilities.json`. Neither item declares the profile script, because 190510 was written before 093304.

## Acceptance Criteria

- [ ] `loomwright/docs/host-surfaces.json` gains a report `automation-profile.get` (whole invocation `get {row}` style per 190510's rules, JSON output, a committed sample output under `loomwright/docs/host-surfaces-samples/`) and an action `automation-profile.set`, written in the registry's own shape with every field 190510 requires (`args`, `answer`, `refuses`, `effect`, `manual_only` / `never_from_host`, the pin rule's flag).
- [ ] The `set` action's `refuses` lists what `automation-profile.sh set` itself refuses (an unknown key, an invalid value), and its `--by` value is fixed to `studio` in the declared args, so a host call is always logged as `by studio`.
- [ ] Whether `set` may change `merge` to `auto` from a host is decided by 190510's existing rules (the registry's `effect` and the pin rule), not by a new rule here; the item records which way it came out in the PR body.
- [ ] `bash loomwright/scripts/build-capabilities.sh` regenerates `capabilities.json` with both entries, and `--check` passes on the committed file.
- [ ] No change to 190510's registry shape, validation or contract text; `contract_schema_version` stays 1.

## Non-goals
- The registry itself and its checks (item 190510).
- Studio's conformance refresh and call route (Studio repo).

## Owner decisions
- 2026-12-05 (this session): kept as its own item so the outward-contract change is reviewed separately; rewritten onto 190510's registry instead of a second design.

## Validation (must pass before merge)
1. **Static:** `bash loomwright/scripts/test-build-capabilities.sh` passes, including 190510's cases, with the two new entries present.
2. **Static:** `bash loomwright/scripts/build-capabilities.sh --check` passes on the committed file.
3. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.

## Priority: MVP

**Rationale:** Studio cannot use the 093304 profile without it; two registry entries.

### Dependencies
- Depends on: 2026-12-03-190510 (the registry), 2026-12-05-093304 (the script it declares)
- Blocks: Studio's conformance refresh

## Depends on
2026-12-03-190510-host-surfaces-registry-reports-actions-signals.md
2026-12-05-093304-per-repo-automation-profile-set-via-setup.md

## Touches
loomwright/docs/host-surfaces.json
loomwright/docs/host-surfaces-samples
loomwright/capabilities.json
changelog.d/host-surfaces-automation-profile.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-15T13:31:20Z
- **Brief:** .supervisor/jobs/done/2026-12-14-cockpit-declares-automation-profile.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1193
