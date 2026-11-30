# Evidence — the validation gate counts only the gated item's evidence-file verdict

Real output from this repository, captured 2026-11-30 on branch `feature/automate-verdicts-scoped-done-pause-null`
(base `da75115`, with this change's `automate-lanes.d/evidence.sh` and `readiness.sh` applied). Nothing below is
hand-written except the prose and the headings. The one edit to the transcripts is path redaction: the scratch
fixture directories read `$FX` / `$FX2`, the base checkout (`git archive da75115 loomwright/scripts`) reads `$BASE`,
and commands run from `loomwright/`. The fixture lives in a scratch directory outside the repo and is not committed.

This is the requirement's Validation 2 repro for the shared-evidence-file defect: item `reqs/02-drains.md` has a
`**Running system — live drain:**` V2 step, the PR body evidences nothing, and the PR MODIFIED the shared file
`docs/evidence/pr-claim-live.md`, which holds story 01's unlabelled `Verdict: PASS for Validation 2` + fenced output
and then story 02's unrun section. `gh` is stubbed; its changed-file list carries `changeType: MODIFIED` for that
file, the shape the real gh returns for the PR that hit the defect (last block).

Verdict: PASS for 2026-11-30-144937-automate-validation-verdicts-and-done-pause-reason-are-scoped-to-their-owner Validation 2

## The fixture (`setup.sh`)

```bash
#!/usr/bin/env bash
# setup.sh <dir> [<extra evidence line>] — the shared-MODIFIED-file fixture for validation-gate.
set -eu
R="$1"; rm -rf "$R"; mkdir -p "$R/.supervisor/automate" "$R/reqs" "$R/tree/docs/evidence"
PR=https://github.com/o/r/pull/1036
printf '# Automate Run: r\n## Status: running\n\n## Current\n- item: reqs/02-drains.md | status: running | pr: %s | branch: f\n- pause_reason: null\n\n## Progress\n- 2026-11-30T09:00:00Z picked reqs/02-drains.md\n' "$PR" > "$R/.supervisor/automate/r.md"
printf '# 02 drains\n## Validation (must pass before merge)\n1. **Static — tests:** the suite.\n2. **Running system — live drain:** one real drain.\n' > "$R/reqs/02-drains.md"
printf '# PR claim live\n\n## Story 01 — claim\n\nVerdict: PASS for Validation 2\n\n```\n$ claim live\nclaimed: 1\n```\n\n## Story 02 — drains\n\nV2 status: unrun\n%s' "${2:-}" > "$R/tree/docs/evidence/pr-claim-live.md"
printf '## Summary\nDrains.\n' > "$R/body"
cat > "$R/gh" <<'GH'
#!/usr/bin/env bash
R="$(cd "$(dirname "$0")" && pwd)"; S=0123456789abcdef0123456789abcdef01234567
if [ "$1 $2" = "pr view" ]; then
  case "$*" in
    *"--json headRefOid,files") jq -n --arg s "$S" '{headRefOid: $s, files: [{path: "docs/evidence/pr-claim-live.md", changeType: "MODIFIED"}, {path: "src/drain.sh", changeType: "ADDED"}]}' ;;
    *"--json body"*) jq -n --rawfile b "$R/body" --arg s "$S" '{body: $b, headRefOid: $s}' ;;
    *) exit 1 ;;
  esac; exit 0
fi
[ "$1" = api ] || exit 1
if [ "$2" = -H ]; then p="${4#repos/o/r/contents/}"; p="${p%%\?*}"; cat "$R/tree/$p"; exit $?; fi
jq -n '[{name: "pr-claim-live.md", path: "docs/evidence/pr-claim-live.md", type: "file"}]'
GH
chmod +x "$R/gh"
```

## At this change: `unrun`, naming the unlabelled verdict and the labelled remedy

```text
$ bash setup.sh "$FX"
$ LOOMWRIGHT_GH_BIN="$FX/gh" bash scripts/automate-lanes.sh validation-gate "$FX/.supervisor/automate/r.md" reqs/02-drains.md https://github.com/o/r/pull/1036
validation-gate: unrun — V2 Running system — live drain: no evidence in the PR body; no changed docs/evidence/ file declares Validation 2 (docs/evidence/pr-claim-live.md: unlabelled verdict in a file this PR does not add — name the item) — add `Verdict: PASS for 02-drains Validation 2` and the fenced output to the step's docs/evidence/ file in this PR
exit=0
```

## At base `da75115`: the same fixture passed on story 01's verdict

```text
$ LOOMWRIGHT_GH_BIN="$FX/gh" bash "$BASE"/loomwright/scripts/automate-lanes.sh validation-gate "$FX/.supervisor/automate/r.md" reqs/02-drains.md https://github.com/o/r/pull/1036
validation-gate: ok — 1 running-system step(s) evidenced (V2 in docs/evidence/pr-claim-live.md)
exit=0
```

## At this change, with a line labelled for this item: `ok`

```text
$ bash setup.sh "$FX2" "$LABELLED"   # appends: Verdict: PASS for 02-drains Validation 2 + a fenced block
$ LOOMWRIGHT_GH_BIN="$FX2/gh" bash scripts/automate-lanes.sh validation-gate "$FX2/.supervisor/automate/r.md" reqs/02-drains.md https://github.com/o/r/pull/1036
validation-gate: ok — 1 running-system step(s) evidenced (V2 in docs/evidence/pr-claim-live.md)
exit=0
```

## The real changed-file list carries `changeType` (read-only `gh` call)

```text
$ gh pr view 1036 --json headRefOid,files | jq -c '[.files[] | select(.path | startswith("docs/evidence")) | {path, changeType}]'
[{"path":"docs/evidence/pr-claim-live.md","changeType":"MODIFIED"}]
```

The in-suite regression legs and their mutant pins are `test-automate-lanes.sh` part 07, EV14–EV14l and EV13h–EV13j2.
