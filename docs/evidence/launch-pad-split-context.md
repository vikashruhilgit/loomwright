# Evidence — Launch Pad reads its phase sections on demand (Validation 4)

Requirement: `.supervisor/requirements/2026-12-03-104205-launch-pad-loads-only-the-parts-of-its-prompt-it-needs.md`
(Validation 4; AC8 of brief `2026-12-03-launch-pad-loads-prompt-parts-on-demand`). Captured 2026-12-04 on macOS
(Darwin 25.6.0), Claude Code CLI `2.1.333 (Claude Code)`, model `claude-opus-5-5`, from branch
`feature/launch-pad-loads-prompt-parts-on-demand` (split commit `69ab37f` plus the consumer re-points of this
change, uncommitted at capture time; none of them is read by a Launch Pad run except `resolve-routing.sh seats`).

**Status in one line:** one real Launch Pad phase, run from the split plugin on this same requirement and base, saved
a brief that the Plan Reviewer passed (`PASS`, attempt 3 of 3; attempts 1 and 2 were also `PASS` with MEDIUM issues
that Launch Pad refined). Its main-thread average context per call was **145,576**, against **~197k** (the
requirement's 2026-12-03 baseline) and **171,728** (this item's own pre-change Launch Pad phase, read below). The
first call fell from 126,335 to 61,568.

Verdict: PASS for 2026-12-03-104205-launch-pad-loads-only-the-parts-of-its-prompt-it-needs Validation 4

## Method

1. **Project under plan = the base, plugin = the branch.** A scratch `git clone` of this checkout was put on
   `main` at base `9b61a46` (the base the pre-change phase planned against), its `origin` pointed at the GitHub
   remote, and the requirement file, `.supervisor/memory/*.md` and `.supervisor/config.json` (minus its
   `webhook_url`, so the probe sent no notification) were copied in. A `.supervisor/lane.json` with `parallel: 2`
   (lane `L9` of a probe parent run, `primary` a scratch directory) reproduced the pre-change phase's lane setting,
   so Phase 6 action 1a takes the lane branch (`decision: pending-coordinator`) as it did then. The plugin is a
   frozen `rsync` copy of this checkout's `loomwright/` (`diff -rq` clean at copy time, version 18.5.0).
2. **One phase session, the real launcher.** A probe run file
   `.supervisor/automate/lpprobe-20261204-L9.md` (a `## Queue` row and a `picked` line) and then, from the clone's
   root:

   ```bash
   env -u CLAUDE_PLUGIN_ROOT LOOMWRIGHT_ROOT=<plugin copy> bash <plugin copy>/scripts/automate-lanes.sh phase-check
   env -u CLAUDE_PLUGIN_ROOT LOOMWRIGHT_ROOT=<plugin copy> bash <plugin copy>/scripts/automate-lanes.sh \
     phase-launch .supervisor/automate/lpprobe-20261204-L9.md launch-pad \
     --owner-command 'AC8 probe: one Launch Pad phase on the split plugin (subtask 2 worker, scratch clone)' \
     --coordinator-session lpprobe-coordinator -- "<the driver's launch-pad phase prompt>"
   env -u CLAUDE_PLUGIN_ROOT LOOMWRIGHT_ROOT=<plugin copy> bash <plugin copy>/scripts/automate-lanes.sh \
     phase-wait .supervisor/automate/lpprobe-20261204-L9.md launch-pad --timeout 540   # repeated until done
   ```

   The prompt is `automate-next-step.sh`'s `ns_plan` text with `--non-interactive`:
   `/loomwright:launch-pad goal: <item> --source-requirement <item> --non-interactive — If the requirement file at
   <item> has an ## Outcomes Rubric section, copy it verbatim … write its LAUNCH_PAD_RESULT block verbatim … to
   <clone>/.supervisor/automate/lpprobe-20261204-L9.launch-pad-result.md.` The session's `system/init` line lists
   one `loomwright` plugin, `source: loomwright@inline`, path = the plugin copy, version 18.5.0.
   `phase-wait` printed `phase-wait: done — session 514d9b50-6138-4764-bac9-b181d112dc7b result …launch-pad-result.md`.
3. **The driver's two Progress lines**, written by hand after the phase ended (the driver writes them in a real run),
   stamped just after the transcript's last message (02:51:47.733Z):

   ```text
   - 2026-12-04T02:51:48Z session_id 514d9b50-6138-4764-bac9-b181d112dc7b (<item>) phase=launch-pad
   - 2026-12-04T02:51:48Z launch-pad saved .supervisor/jobs/pending/2026-12-04-launch-pad-loads-sections-on-demand.md
   ```

4. **The report**, from the clone's root, with this branch's reader:

   ```bash
   bash <this checkout>/loomwright/scripts/read-token-ledger.sh --per-item .supervisor/automate/lpprobe-20261204-L9.md --call-mix
   ```

   Exit 0, stderr empty.

## The phase result and the Plan Reviewer decision

`LAUNCH_PAD_RESULT` sidecar, verbatim:

```text
LAUNCH_PAD_RESULT:
  schema_version: 1
  status: saved
  saved_brief_path: .supervisor/jobs/pending/2026-12-04-launch-pad-loads-sections-on-demand.md
  summary: "saved_on_pass_non_interactive: Plan Review PASS 3/3 (2 at-floor refines); 29 paths outside Touches recorded pending-coordinator; overlap 69ab37f flagged HIGH"
```

The three Plan Reviewer transcripts (`subagents/agent-*.jsonl` of the session) each end with `decision: PASS`; the
phase markers read `PASS with 5 MEDIUM, refining (attempt 1/3)`, `PASS with 2 MEDIUM, refining (attempt 2/3)`,
`PASS (attempt 3/3)`. The saved brief is the attempt-3 PASS, saved through Phase 6's `saved_on_pass_non_interactive`
branch. ("overlap 69ab37f" is the clone seeing this branch's own split commit in its refs, a probe artifact.)

**Every section file was read at its phase.** From the session's stream log (plugin-copy paths): Phase 2.5
`Read feasibility.md`; at the 2.7 → 3 step `cat analyze.md`; before Phase 4 `cat decompose.md package.md`; Phase 5.5
`Read plan-review.md`; Phase 6 `Read refine-save.md` (read once early, when it checked for the lane hold). The
markers ran 1, 2, 2.5, 2.7, 3, 4, 5, 5.5 ×3, 6, 7. The inline command path never read the plugin's
`agents/launch-pad.md` whole (one `sed` of its `## LAUNCH_PAD_RESULT` section at Phase 7); the base checkout's
unsplit `agents/launch-pad.md` was read in two small ranges as the subject of the plan.

## Report output — after the change (this run)

```text
**Run `lpprobe-20261204-L9`** — per-item cost. Every token figure is **real usage** (`message.usage` from Claude Code transcripts, each message counted once by `message.id`); context = input + cache_creation + cache_read; no dollar figures; the proxy ledger is not mixed in. Phase rows need not add up to their item row: time and tokens in the gaps between phase boundaries belong to no phase.

| Item / phase | Window (UTC) | Wall | Context tokens (real usage) | Output tokens (real usage) | Turns (main) | Peak context (real usage, main) | Subagent tokens by type (real usage, context/output) | Model calls (main) | Avg context per call (main / agents) | First-call context (main / agents) |
|---|---|---|---|---|---|---|---|---|---|---|
| **.supervisor/requirements/2026-12-03-104205-launch-pad-loads-only-the-parts-of-its-prompt-it-needs.md** | 12-04 02:35:26 → 02:51:48 (no parked line — to launch-pad saved) | not recorded | 9068080 (main 6987653) | 106345 (main 51985) | 48 | 211537 | plan-reviewer 2080427/54360 | 80 (main 48) | 145576 / 65013 | 61568 / 28896 |
| ↳ Launch Pad | 12-04 02:35:26 → 02:51:48 | 16m 22s | 9068080 (main 6987653) | 106345 (main 51985) | 48 | 211537 | plan-reviewer 2080427/54360 | 80 (main 48) | 145576 / 65013 | 61568 / 28896 |
| ↳ Build | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded |
| ↳ Phase 4.5 | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded |
| ↳ Decide | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded |

- `.supervisor/requirements/2026-12-03-104205-launch-pad-loads-only-the-parts-of-its-prompt-it-needs.md`: session ids tried 514d9b50-6138-4764-bac9-b181d112dc7b — 4 transcript file(s)

| Item | Agent type | Instances | Calls | Calls per instance | First-call context (mean) | look-up | read | tests/checks | edit/write | git/gh | wait/poll | agent | no tool | other |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **.supervisor/requirements/2026-12-03-104205-launch-pad-loads-only-the-parts-of-its-prompt-it-needs.md** | main | 1 | 48 | 48.0 | 61568 | 23.3% | 21.5% | 0.0% | 11.1% | 3.0% | 0.0% | 10.6% | 5.6% | 25.0% |
| **.supervisor/requirements/2026-12-03-104205-launch-pad-loads-only-the-parts-of-its-prompt-it-needs.md** | plan-reviewer | 3 | 32 | 10.7 | 28896 | 64.0% | 25.7% | 0.0% | 0.0% | 0.0% | 0.0% | 0.0% | 10.3% | 0.0% |

- **.supervisor/requirements/2026-12-03-104205-launch-pad-loads-only-the-parts-of-its-prompt-it-needs.md**: single-tool calls 54 of 80 (67.5%); a single-tool look-up directly after another single-tool look-up (same transcript): 424436 context tokens (4.7% of the item total 9068080)
```

(The call-mix table's header paragraph is omitted above; the rows are verbatim.)

## Before the change — this item's own Launch Pad phase

The lane run that planned this change, `automate-2026-12-03-052437-L5`, ran its Launch Pad phase on the same
requirement and base with the installed plugin 18.3.0 (session `f266f631-5ec9-4114-bdd2-659e780290a7`). Same
reader, read-only, from this checkout's root:

```bash
bash loomwright/scripts/read-token-ledger.sh --per-item .supervisor/automate/automate-2026-12-03-052437-L5.md --call-mix
```

```text
| ↳ Launch Pad | 12-03 17:23:21 → 12-04 01:40:49 | 8h 17m 28s | 10879643 (main 8242937) | 101060 (main 51280) | 48 | 231503 | plan-reviewer 2636706/49780 | 83 (main 48) | 171728 / 75334 | 126335 / 38432 |
```

(Its window includes the owner's wait at the `LP-SAVE` question, hence the wall time; tokens count only messages.)

| Figure (main thread) | 2026-12-03 baseline (requirement) | Pre-change, this item | After the change, this item |
|---|---|---|---|
| Avg context per call | ~197k | 171,728 | **145,576** |
| First-call context | — | 126,335 | **61,568** |
| Calls | median 46 | 48 | 48 |
| Phase context tokens (main) | ~12.5M per item (whole phase) | 8,242,937 | **6,987,653** |

## Limits

- **One run, and a confound.** The pre-change phase was launched by plugin 18.3.0, whose phase sessions loaded
  the owner's nine claude.ai connectors (212 tools); this run's launcher (18.5.0) passes `--strict-mcp-config`
  (35 tools). `docs/evidence/phase-sessions-strict-mcp.md` measured that at 9,479 tokens per call. Taking it off
  the pre-change average leaves ~162k, still above 145,576, so the split accounts for roughly 16k per call here and
  about 55k of the 65k first-call drop. Model behaviour also varies run to run (this run refined twice; the
  pre-change one asked the owner at `LP-SAVE`).
- **Non-interactive, not interactive.** The probe passed `--non-interactive`, so Phase 6 saved on PASS without the
  `gate-auto.sh` auto-answer step and the `LP-SAVE` ask the interactive pre-change run took. That changes a few
  calls, not the per-call prompt weight.
- **Probe run file, not a driver run.** The two Progress lines after the phase were written by hand in the driver's
  format; nothing went past the save (no Supervisor phase). The scratch clone, its run file and the saved brief
  were not kept in the repo.
