# Supervisor Job: Start-of-session messages say what is waiting in plain words

## Environment
- **Project:** L12 (loomwright marketplace repo, `--parallel 3` lane L12 of automate-2026-12-09-005520)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 1 (the source requirement is under the gitignored `.supervisor/`, so it has no commit of its own — provenance comes from the lane backlog that named it)
- **Source requirement:** .supervisor/requirements/2026-11-13-220041-start-of-session-messages-in-plain-words.md
- **Base commit:** 7aa079e589b8a8444a8df6448581c2591ed35ceb

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Pure bash + jq edits to existing scripts and their bash test suites; no new tool. |
| 2 | Dependency Availability | GO | No new dependency. The glossary this story depends on (`loomwright/skills/plain-language/glossary.json`, from `2026-11-13-220040-plain-language-rule-and-glossary.md`, `## Status: done`, PR #1171, commit `d051f150` on main) is present. |
| 3 | Architecture Fit | GO | Wording changes at each notice's single producer; the SessionStart envelope, gates, markers and timeouts stay as they are. |
| 4 | Scope vs Supervisor Capability | CAUTION | 13 modify + 2 create = 15 files, over the `context-bound` bound of 12 files, so the work is split into 2 sequential subtasks. |
| 5 | Hard Blockers | CAUTION | Needs files outside the requirement's `## Touches`: the curation line is built in `curation-status.sh` (the requirement's assumption that every other notice lives in `session-resume.sh` does not hold for it), one more test pins the follow-up line as relayed by `automate-next-step.sh`, one more test pins the curation/stranded/repaired/orphan labels, and five docs quote the old line shapes. Recorded under `## Scope widening` for the coordinator's re-gate (lane run, never asked here). |

**Overall Verdict:** CAUTION

## Task
**Goal:** Rewrite every notice the SessionStart hook's `startup` arm (a newly opened session) can show so it says, in everyday words and with the glossary's phrases, what is waiting and the exact command to run — pinned by updated tests, inside the hook's size bound, and with the hook still failing safe.

**Problem Statement:**
The owner opening a new Claude session in a Loomwright project needs the notices at the top of the session to say plainly what is waiting and what to run, because today they are written in the plugin's internal words.
Currently a fresh session can show lines such as `automate: 113 follow-up drafts, oldest 17d — /backlog --state follow_up, then followup-bundle`, `<N> backlog items need a stamp — run /backlog --verify`, `**Stranded brief:** …`, `### Orphaned worktrees (advisory)` and `**Curation cadence:** …`. This makes the owner decode jargon (draft, stamp, stranded, orphaned, curation cadence) before acting.
Success looks like: each startup notice reads as a plain sentence naming what is waiting, keeps its exact copyable command, and the tests pin the new wording.

**Scope reading (stated so a reviewer can check it):** "start-of-session" = the hook's `startup` arm, the one that runs when the owner *opens a new session* (the story's "As the owner opening a new Claude session"); the requirement's Problem section lists exactly that arm's blocks. The arm's eight blocks, in the order `startup_arm_emit` composes them, are: (1) curation line, (2) stranded/repaired brief lines, (3) orphaned-worktrees section, (4) run-history (meta-branch) hint, (5) merge-watcher lines, (6) background-processes line, (7) backlog line, (8) follow-up line. Blocks 3, 4, 5 and 6 and the curation line are helpers the `resume`/`clear`/`compact` arm also calls, so their new wording shows there too. The resume arm's OWN `### …` sections (prior-session header, Section 1 brief headers, failed briefs, dead drains, twin store, stale run lock, recovery-hint bullets other than the meta hint, the house-rules and observability sections) are a prior-session summary, not a start-of-session notice, and keep their wording.

### Notice wording (the target — exact text; `<…>` are the existing runtime values)

| # | Producer (function / file) | Old | New |
|---|---|---|---|
| W1 | `followup_nudge` — `automate-helpers.d/followup.sh` (relayed verbatim by `followup_nudge_line` in `session-resume.sh` and by `automate-next-step.sh`'s PICK step) | `automate: <n> follow-up drafts, oldest <d>d — /backlog --state follow_up, then followup-bundle` | `Follow-up tasks from earlier reviews are waiting: <n> (written down for later, not started), the oldest <d> days old. See them with /backlog --state follow_up, then bundle the ones you want into a work item with followup-bundle` |
| W2 | `backlog_nudge_line` — `session-resume.sh` | `<n> backlog items need a stamp — run /backlog --verify` | `Backlog items waiting for you to confirm whether they are done: <n>. Check and mark them with /backlog --verify` |
| W3 | `proc_attention_line` — `session-resume.sh` | `**Background processes:** <n> item(s) need attention (<o> overdue, <a> orphaned, <u> unregistered) — inspect with `proc-registry.sh list --scan`; stop registered ones with `proc-registry.sh reap` (dry run first), unregistered ones with `/janitor`` | `**Background processes:** <n> need a look — <o> running longer than expected, <a> still running after the process that started them ended, <u> that look like the plugin's but are not in its process list. List them with `proc-registry.sh list --scan`; stop the plugin's own with `proc-registry.sh reap` (without --apply it only shows what it would stop), and the others with `/janitor`` |
| W4 | `meta_branch_hint_line` — `session-resume.sh` (also the resume arm's first Recovery-hints bullet) | `**Run history:** run history is on branch `<b>` and has not been pulled — run `meta-sync.sh pull` (the plugin's `scripts/meta-sync.sh pull --branch <b>`)` | `**Run history:** past runs for this project are recorded on branch `<b>`, and this copy has not fetched them yet — get them with `meta-sync.sh pull` (the plugin's `scripts/meta-sync.sh pull --branch <b>`)` |
| W5 | `stranded_briefs_startup_line` stranded row — `session-resume.sh` | `**Stranded brief:** <path> — evidence: <ev>` | `**Finished work still filed as in progress:** <path> — evidence: <ev>` |
| W6 | same function, `--repair` trailer | `Not resumable — the lifecycle move never ran. Finish it with: `bash <reconciler> --repair`` | `Do not resume these: their work is done, but the job file was never moved to .supervisor/jobs/done/. Move it with: `bash <reconciler> --repair`` |
| W7 | same function, repaired row | `**Repaired brief:** <path> → .supervisor/jobs/done/ (moved mechanically at SessionStart) — evidence: <ev>` | `**Finished job filed away:** <path> was moved to .supervisor/jobs/done/ at session start because its work had already finished — evidence: <ev>. Nothing to do.` |
| W8 | `orphaned_worktrees_block` heading — `session-resume.sh` | `### Orphaned worktrees (advisory)` | `### Leftover working folders (worktrees)` |
| W9 | same function, trailer with no `salvage` row | `Inspect with `git worktree list`; remove by hand with `git worktree remove <path>`, or keep one and stop this advisory with … — nothing here removes anything.` | `These separate working folders for one task (worktrees) were made by an earlier run and never removed. See them with `git worktree list`; remove one you no longer need with `git worktree remove <path>`, or keep it and stop this reminder with the plugin's `scripts/worktree-audit.sh note removed <abs-path>` run from this repo. Nothing here removes anything.` |
| W10 | same function, trailer when any row carries `salvage: N files` | `Inspect with `git worktree list`. A row carrying `salvage: N files` holds uncommitted or unpushed content — rescue it FIRST with … before any removal; a clean `merged` row may be removed with … Keep one and stop this advisory with … — nothing here removes anything.` | `These separate working folders for one task (worktrees) were made by an earlier run and never removed. A folder marked `salvage: N files` holds work that was never committed or pushed — save it first with `bash scripts/worktree-salvage.sh <path>` before removing anything; a folder marked only `merged` (no salvage) is safe to remove with `git worktree remove <path>`. See them with `git worktree list`; keep one and stop this reminder with the plugin's `scripts/worktree-audit.sh note removed <abs-path>` run from this repo. Nothing here removes anything.` |
| W11 | `automate_watch_lines` — `session-resume.sh` | `automate: merge watcher live pid=<p> PR <url> (run <run_id>)` | `automate: a background watcher (pid <p>) is waiting for PR <url> to be merged, then it finishes run <run_id>` |
| W12 | `cmd_nudge` frame — `curation-status.sh` | `**Curation cadence:** <parts> — thresholds are UNVALIDATED guesses; run the command(s), or set LOOMWRIGHT_CURATION_NUDGE=0 to silence.` | `**Past sessions to review:** <parts> — the counts that trigger this reminder are rough, unvalidated guesses; run the command(s) named to review them, or set LOOMWRIGHT_CURATION_NUDGE=0 to stop this reminder.` |

Rows not listed keep their bytes: each orphan row `- <path> (branch: …, created: …, session: …[, merged][, salvage: N files])` (the `merged` / `salvage: N files` tokens come from `worktree-audit.sh report`), the curation `<parts>` text (see the W12 note below), and every resume-arm-only line.

**W12 note — why the curation `<parts>` keep their nouns:** `<parts>` is built from `DREAMING_PENDING_NOUN` / `INSIGHTS_PENDING_NOUN`, constants that `curation-status.sh` names once "so the decline line and the nudge cannot drift". The `/dreaming` and `/insights` decline message also uses them, and that message is not a start-of-session notice (requirement non-goal: script output not shown at session start). Rewording the nouns would change the decline message too; giving the nudge its own nouns would break the file's own no-drift rule. So only the frame changes. The PR body and the changelog fragment say this.

## Acceptance Criteria
- [ ] AC1 — Given follow-up drafts older than the threshold, when a session starts, then the startup context carries W1 exactly (it names what they are, using the glossary's `follow-up draft` phrase "written down for later, not started", their count, the oldest's age in days, and `/backlog --state follow_up` and `followup-bundle` verbatim), and `automate-next-step.sh`'s interactive PICK step relays the same new line as `next-step: <W1> (reported — not a block)`.
- [ ] AC2 — Given each other startup notice `session-resume.sh` can emit (W2–W12), when it fires, then it reads as in the Notice wording table: what is waiting and what to do, in everyday words, with the glossary's phrases where a glossary term is meant (`worktree` → "separate working folder for one task"), and every command it names (`/backlog --verify`, `proc-registry.sh list --scan`, `proc-registry.sh reap`, `/janitor`, `meta-sync.sh pull`, `scripts/meta-sync.sh pull --branch <b>`, `bash <reconciler> --repair`, `git worktree list`, `git worktree remove <path>`, `bash scripts/worktree-salvage.sh <path>`, `scripts/worktree-audit.sh note removed <abs-path>`, `LOOMWRIGHT_CURATION_NUDGE=0`) byte-identical to today.
- [ ] AC3 — Given the tests that pin the old wording (`test-session-resume.sh`, `test-automate-helpers.d/19-followup.sh`, `test-automate-next-step.d/04-pick-resume.sh`, `test-host-mode.sh`, the help golden `fixtures/automate-helpers-help/followup.golden` read by `test-automate-helpers-dispatch.sh`), when this change lands, then they pin the new wording in the same change, and `grep -rnF` for each old literal (`follow-up drafts, oldest`, `need a stamp`, `item(s) need attention`, `has not been pulled`, `**Stranded brief:**`, `**Repaired brief:**`, `Not resumable` (the bare form too), `### Orphaned worktrees (advisory)`, `remove by hand`, `merge watcher live`, `**Curation cadence:**`) over `loomwright/` (outside `CHANGELOG.md`) finds only the resume arm's own unchanged section headers (`### Stranded briefs — …`, `### Repaired briefs — …`) or nothing.
- [ ] AC4 — Given several startup notices at once (all eight blocks firing, with enough orphaned worktrees to push the composed text past 8000 characters), when the session starts, then the startup envelope's `additionalContext` is at most 8000 characters (inside the documented ≤10k bound, the same `MAX_CHARS=8000` the resume arm uses), every one-line notice (W1–W4, W11, W12) and the stranded block are present in full, and only orphan rows are dropped — from the end, replaced by one line `- … and <k> more — see them with `git worktree list`` — and a new test in `test-session-resume.sh` pins this.
- [ ] AC5 — Given a notice whose wording another script or prompt matches on, when the sweep below finds one, then the matcher changes in the same change: `session-resume.sh`'s own stamp test `case "$body" in *"**Stranded brief:**"*)` matches the W5 label; `automate-next-step.sh` relays W1 verbatim (no parse — no change needed, its test pin changes); and the docs that restate a line shape (`loomwright/docs/HOOKS.md` SessionStart row and its worktree-audit row's `### Orphaned worktrees (advisory)` mention, `loomwright/docs/PITFALLS.md`, `loomwright/skills/automate-loop/per-item-loop.md` "SessionStart surfacing" bullet, `loomwright/skills/automate-loop/branch-mode.md` "SessionStart hint" bullet, `README.md` orphaned-worktrees bullet) quote the new wording. The curation `<parts>` nouns keep their wording for the reason in the W12 note.
- [ ] AC6 — Given a helper that times out or fails (the follow-up reader past `LOOMWRIGHT_SR_FOLLOWUP_TIMEOUT`, the backlog reader past `LOOMWRIGHT_SR_BACKLOG_TIMEOUT`, an absent or failing `proc-registry.sh`, `reconcile-jobs.sh`, `worktree-audit.sh` or `curation-status.sh`), when the session starts, then behaviour is unchanged: that notice is absent, the hook exits 0, and the existing fail-safe pins in `test-session-resume.sh` stay green unchanged (their assertions are on absence and exit code, not on wording).
- [ ] AC7 — Given the change installed, when a fresh session starts in a project with follow-up drafts waiting (this lane checkout has them), then a committed evidence file `docs/evidence/start-of-session-messages-in-plain-words.md` contains, at column 0 outside any fence, the line `Verdict: PASS for 2026-11-13-220041-start-of-session-messages-in-plain-words Validation 2`, and below it (no other `Verdict:` line between) the commands run and their fenced output: (a) the SessionStart hook output captured from a real fresh headless session started with the changed plugin (`claude -p --output-format stream-json --verbose --plugin-dir loomwright "…"`, the `SessionStart` hook-response event's output), and (b) `printf '{"source":"startup"}' | bash loomwright/scripts/session-resume.sh | jq -r .hookSpecificOutput.additionalContext` run from the repo root; the quoted notice reads in everyday words and still names `/backlog --state follow_up`. The verdict line may read `PASS` only when (a) was captured; when the fresh session could not run, the line reads `Verdict: UNVERIFIED for 2026-11-13-220041-start-of-session-messages-in-plain-words Validation 2 — <reason>` instead, (b) is still quoted, and the PR says Validation 2 is not proven. Every absolute home path in the quoted output is written `/Users/<name>/…`. The PR body links the file.
- [ ] AC8 — Given the change, when the worker hands back, then `bash scripts/ci-local.sh --affected` passes (requirement Validation 1), and the suites it may not map are run directly and pass: `loomwright/scripts/test-session-resume.sh`, `test-host-mode.sh`, `test-curation-status.sh`, `test-automate-helpers.sh`, `test-automate-helpers-dispatch.sh`, `test-automate-next-step.sh`, `test-reconcile-jobs.sh`, `test-loop-inventory.sh`.

## Scope widening
- loomwright/scripts/curation-status.sh
- loomwright/scripts/test-host-mode.sh
- loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh
- loomwright/docs/HOOKS.md
- loomwright/docs/PITFALLS.md
- loomwright/skills/automate-loop/per-item-loop.md
- loomwright/skills/automate-loop/branch-mode.md
- README.md
- docs/evidence/start-of-session-messages-in-plain-words.md
- accepted: AUT-OVERLAP 2026-12-13

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)
- When one surface restates a list, table or enumeration owned by another, the restating copy is updated in the SAME change as its authority, or it is replaced by a pointer to that authority — a second copy that drifts silently is the defect, not the drift.
  - id: process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| helper-built lines (subtask 1) | `loomwright/scripts/automate-helpers.d/followup.sh` (364), `loomwright/scripts/fixtures/automate-helpers-help/followup.golden` (2), `loomwright/scripts/test-automate-helpers.d/19-followup.sh` (355), `loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh` (227), `loomwright/scripts/curation-status.sh` (1116 — wording-only edit of `cmd_nudge`'s one `printf`, no new responsibility), `loomwright/scripts/test-session-resume.sh` (2128 — only the W1/W12 pins: `CURATION_MARK`, the `(v/AC-13)` case, `FNLINE`), `loomwright/scripts/test-host-mode.sh` (1277 — only the two `**Curation cadence:**` greps) | — | HIGH |
| hook-built lines + docs (subtask 2) | `loomwright/scripts/session-resume.sh` (1234 — wording edits in place, plus the AC4 orphan-row budget appended beside `startup_arm_emit`: the single place the startup envelope is composed, so the bound belongs there), `loomwright/scripts/test-session-resume.sh` (2128 — the hook's single suite; the AC4 size-bound case goes beside the existing startup-arm cases), `loomwright/scripts/test-host-mode.sh` (1277 — the stranded/repaired/orphan greps), `loomwright/docs/HOOKS.md` (150), `loomwright/docs/PITFALLS.md` (92), `loomwright/skills/automate-loop/per-item-loop.md` (132), `loomwright/skills/automate-loop/branch-mode.md` (11), `README.md` (655) | `changelog.d/start-of-session-messages-in-plain-words.md`, `docs/evidence/start-of-session-messages-in-plain-words.md` | HIGH |

> **Validator-owned surfaces:** `test-automate-helpers-dispatch.sh` compares `followup.sh`'s `#:` usage lines byte-for-byte with `fixtures/automate-helpers-help/followup.golden` (both in the map); `scripts/check-token-budget.sh` measures `skills/automate-loop/` (per-item-loop.md, branch-mode.md) — keep those two edits no longer than the text they replace so the budget entry needs no change; `scripts/check-doc-currency.sh` scans README.md and `loomwright/docs/` (no count or version claim is touched).

**Module layout:** no new module. The one new responsibility (AC4's orphan-row budget) lives in `session-resume.sh`'s `startup_arm_emit` / `orphaned_worktrees_block` (reason above). No helper is copied into a third file.

**Total estimated files:** 13 modify + 2 create (test-session-resume.sh and test-host-mode.sh are edited by both subtasks in sequence and counted once).

## Touched-file invariants

> Grounded at base `7aa079e589b8a8444a8df6448581c2591ed35ceb`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/session-resume.sh`** — keep: the fail-safe exit — every path ends `exit 0` and the emit chain ends `|| true` (`| jq -Rs '{hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: .}}' 2>/dev/null \`); the startup arm emits exactly ONE envelope (`startup_arm_emit` — never a second `jq -Rs`); the join rule `body="${body:+$body$nl}` so a quiet block adds no blank line and a nothing-to-say startup stays empty; braced marker writes (`{ : > "$marker"; } 2>/dev/null || true`); the stranded block's own cap (`if [ "${#body}" -gt 2000 ]; then`); every gate, marker, opt-out and timeout untouched (`LOOMWRIGHT_SR_FOLLOWUP_TIMEOUT:-5`, `LOOMWRIGHT_SR_BACKLOG_TIMEOUT:-10`, `LOOMWRIGHT_STRANDED_NUDGE`, `.backlog-nudge-shown`) — the requirement's non-goal; the resume arm's tail cap unchanged (`MAX_CHARS=8000`); `RUN_TITLE_ERE` byte-identical (a copy test-session-resume.sh compares with automate-helpers.sh). reuse: the follow-up line is relayed, never rebuilt (`(the line's only home — never rebuilt here)`); W1 changes only in followup.sh. mirror: the stranded-marker stamp `case "$body" in *"**Stranded brief:**"*)` must match the W5 label in the same edit, or the 24h debounce marker is never stamped and the advisory repeats every session; the header comment's block list and each function's comment restating its line (e.g. `` ONE line, `<N> backlog items need a stamp — run /backlog --verify` ``) are rewritten with `<n>`-style placeholders, never `%s`. fired by: `hooks.json` SessionStart (`session-resume.sh`), `startup)` arm `startup_arm_emit; exit 0`. pinned by: `test-session-resume.sh` (`STRANDED_MARK="**Stranded brief:**"`, `ORPHAN_HDR="### Orphaned worktrees (advisory)"`, `BPLINE=`, `BNLINE=`, `WLINE=`, the branch-mode `hint=`), `test-host-mode.sh` (`grep -qF '**Repaired brief:**'`), `test-reconcile-jobs.sh` (`*"Repaired briefs"*` — the resume arm's Section-1 header, which this change keeps).
- **`loomwright/scripts/automate-helpers.d/followup.sh`** — keep: `followup_nudge` is READ-ONLY and always exits 0 (`|| return 0`), ONE line or nothing; the threshold logic unchanged (`LOOMWRIGHT_FOLLOWUP_NUDGE_DAYS`). mirror: the `#:` usage line for `followup-nudge` quotes the line shape (`` ONE `automate: <n> follow-up drafts, oldest <d>d — /backlog --state follow_up, then followup-bundle` line ``) and must quote W1 with `<n>`/`<d>`; `fixtures/automate-helpers-help/followup.golden` must equal the `#:` lines byte-for-byte (`GOLDEN_DIR="$HERE/fixtures/automate-helpers-help"` in `test-automate-helpers-dispatch.sh`). fired by: `session-resume.sh` `followup_nudge_line` (`bash "$helper" followup-nudge --root "$PWD"`) and `automate-next-step.sh` (`fl="$(bash "$H" followup-nudge --root "$ROOT" 2>/dev/null | head -n 1)"`, relayed as `ns_err "$fl (reported — not a block)"` — verbatim, no parse). pinned by: `test-automate-helpers.d/19-followup.sh` (`FU_LINE20=`), `test-automate-next-step.d/04-pick-resume.sh` (`line='automate: 1 follow-up drafts`, and the two `grep -qF -- "follow-up drafts"` absence checks, which must grep a W1 literal so they still discriminate), `test-session-resume.sh` (`FNLINE=`).
- **`loomwright/scripts/curation-status.sh`** — keep: `nudge` is local-only and prints ONE line or nothing; the opt-out (`case "${LOOMWRIGHT_CURATION_NUDGE:-}" in 0|off|false|no) return 0 ;; esac`); the noun constants unchanged (`DREAMING_PENDING_NOUN='unreflected session log(s) carrying reflection signal'`) and still used by both `decline_message` and `cmd_nudge` (`The two nouns, named once so the decline line and the nudge cannot drift.`); the word "unvalidated" stays in the line (pinned case-insensitively). fired by: `session-resume.sh` `curation_nudge_line` (`line="$(bash "$probe" nudge 2>/dev/null || true)"`). pinned by: `test-curation-status.sh` (`grep -qE '/dreaming [0-9]+ unreflected session log'`, `grep -qi 'unvalidated'` — both stay green unchanged), `test-session-resume.sh` (`CURATION_MARK="**Curation cadence:**"`), `test-host-mode.sh` (`grep -qF '**Curation cadence:**'`).
- **`loomwright/scripts/test-session-resume.sh`, `loomwright/scripts/test-host-mode.sh`, `loomwright/scripts/test-automate-helpers.d/19-followup.sh`, `loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh`** — keep: every existing case's intent (presence, absence, exit code, marker, order such as `(v/AC-13) additionalContext STARTS with the curation line`); only the pinned literals change. reuse: the suite's own helpers (`ok`/`no`, `lastrc`, `ctx_of`, `fu_is`, `rec`). The `(w2)`/`(w3)` salvage discriminator currently keys on `remove by hand`; re-key it on the W9-only phrase `remove one you no longer need` so it still tells the two trailers apart. The `(w*)` mutant (`sed -i.bak 's|### Orphaned worktrees (advisory)\\n||'`) targets the W8 heading. Two more absence checks must be re-keyed so they still discriminate: `(z1)`'s `grep -qF -- "Not resumable"` (no `--repair` trailer when nothing is left stranded) → the W6-only phrase `Do not resume these`; and the branch-mode `grep -qF 'has not been pulled'` (meta-base present ⇒ no hint line) → the W4-only phrase `has not fetched them yet`.
- **`loomwright/skills/automate-loop/per-item-loop.md`** — keep the bullet's bold lead byte-identical (`**SessionStart surfacing (`session-resume.sh`):**`) — not because an anchor check reads it (inventory row AL-379's home is `script:session-resume.sh`, which `test-loop-inventory.sh` does not anchor-check), but so the change stays a wording edit of the quoted watcher line only; keep the replacement no longer than the text it replaces (`check-token-budget.sh` measures `skills/automate-loop/`); add no history reference (`scripts/check-prompt-history-refs.sh` baseline may only go down).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-automate-helpers.d/19-followup.sh` — `FU_LINE20` (W1) | flip `are waiting: %s` → `are queued: %s` in `loomwright/scripts/automate-helpers.d/followup.sh` |
| `loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh` — `leg_followup_nudge` `line=` (W1 relayed) | flip `are waiting: %s` → `are queued: %s` in `loomwright/scripts/automate-helpers.d/followup.sh` |
| `loomwright/scripts/test-session-resume.sh` — `FNLINE` (W1 at startup) | flip `are waiting: %s` → `are queued: %s` in `loomwright/scripts/automate-helpers.d/followup.sh` |
| `loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh` — the re-keyed `--non-interactive` absence check (W1 literal absent from stderr) | move the follow-up relay (`local fl; fl="$(bash "$H" followup-nudge` and the `ns_once once_pk_followup` line) above the `ns_interactive \|\| { NEXT=reconcile; return 0; }` guard in `loomwright/scripts/automate-next-step.sh` (reviewer applies it) |
| `loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh` — the re-keyed younger-than-threshold absence check (W1 literal absent from stderr) | flip `[ "${oldest:-0}" -gt "$days" ]` → `[ "${oldest:-0}" -ge 0 ]` in `loomwright/scripts/automate-helpers.d/followup.sh` |
| `loomwright/scripts/test-automate-helpers-dispatch.sh` — `followup.golden` (W1 usage line) | flip `Follow-up tasks from earlier reviews are waiting: <n>` → `Follow-up tasks: <n>` in `loomwright/scripts/automate-helpers.d/followup.sh` |
| `loomwright/scripts/test-session-resume.sh` — `BNLINE` and `(zb)` (W2) | flip `confirm whether they are done: %s` → `stamp: %s` in `loomwright/scripts/session-resume.sh` |
| `loomwright/scripts/test-session-resume.sh` — `BPLINE` `(bp1)` and the `(bp5)` unregistered line (W3) | flip `%s running longer than expected` → `%s overdue` in `loomwright/scripts/session-resume.sh` |
| `loomwright/scripts/test-session-resume.sh` — branch-mode `hint=` (W4, both arms) | flip `has not fetched them yet` → `has not been pulled` in `loomwright/scripts/session-resume.sh` |
| `loomwright/scripts/test-session-resume.sh` — `STRANDED_MARK` / `STRANDED_BRIEF_LINE` (W5); `test-host-mode.sh` stranded grep | delete `stranded_*) body=` in `loomwright/scripts/session-resume.sh` |
| `loomwright/scripts/test-session-resume.sh` — the `(o)` trailer check (W6) | flip `the job file was never moved` → `the move never ran` in `loomwright/scripts/session-resume.sh` |
| `loomwright/scripts/test-session-resume.sh` — `(z1)` re-keyed absence check `Do not resume these` (W6 trailer absent when nothing is stranded) | flip `[ -n "$body" ] && body="${body}Do not resume these` → `body="${body}Do not resume these` in `loomwright/scripts/session-resume.sh` (the trailer then prints with repaired-only output; reviewer applies it if the literal differs) |
| `loomwright/scripts/test-session-resume.sh` — branch-mode absence check re-keyed to `has not fetched them yet` (meta-base present ⇒ no hint) | delete `[ -e "$gd/meta-base" ] && return 0` in `loomwright/scripts/session-resume.sh` |
| `loomwright/scripts/test-session-resume.sh` — `(z1)`/`(z2)`/`(z5)` repaired line (W7); `test-host-mode.sh` repaired grep | delete `repaired)   repaired=` in `loomwright/scripts/session-resume.sh` |
| `loomwright/scripts/test-session-resume.sh` — `ORPHAN_HDR` (W8); `test-host-mode.sh` orphan grep | change the W8 heading in BOTH trailer `printf` lines of `orphaned_worktrees_block` to `### Worktrees` (two occurrences — reviewer applies it; or the worker factors the heading into one literal, which makes it `flip`-able) |
| `loomwright/scripts/test-session-resume.sh` — `(w3)` no-salvage trailer (W9) | flip `remove one you no longer need` → `remove it` in `loomwright/scripts/session-resume.sh` |
| `loomwright/scripts/test-session-resume.sh` — `(w2)` salvage trailer (W10) | flip `save it first with` → `see` in `loomwright/scripts/session-resume.sh` |
| `loomwright/scripts/test-session-resume.sh` — `WLINE` (W11) | flip `is waiting for PR $pr` → `watches PR $pr` in `loomwright/scripts/session-resume.sh` |
| `loomwright/scripts/test-session-resume.sh` — `CURATION_MARK` and `(v/AC-13)`; `test-host-mode.sh` curation greps (W12) | flip `**Past sessions to review:** %s` → `**Curation cadence:** %s` in `loomwright/scripts/curation-status.sh` |
| `loomwright/scripts/test-session-resume.sh` — the new AC4 size-bound case | make `startup_arm_emit` call `orphaned_worktrees_block` with no budget (drop the AC4 argument); the fixture's composed text then exceeds 8000 characters and the case must go red (reviewer applies it) |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Helper-built lines: follow-up (W1) and curation frame (W12), with their pins | AC1, AC2 (W12), AC3 (W1/W12 pins), AC6, AC8 | 7 modify, 0 create | `skills/plain-language/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |
| 2 | Hook-built lines (W2–W11), the AC4 size bound, docs, fragment and running-system evidence | AC2 (W2–W11), AC3 (remaining pins), AC4, AC5, AC6, AC7, AC8 | 8 modify, 2 create | `skills/plain-language/SKILL.md`, `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/automate-helpers.d/followup.sh", name: "Follow-up tasks from earlier reviews are waiting"}
  - {kind: "symbol", path: "loomwright/scripts/fixtures/automate-helpers-help/followup.golden", name: "Follow-up tasks from earlier reviews are waiting"}
  - {kind: "symbol", path: "loomwright/scripts/curation-status.sh", name: "**Past sessions to review:**"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-helpers.d/19-followup.sh", name: "Follow-up tasks from earlier reviews are waiting"}
  - {kind: "symbol", path: "loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh", name: "Follow-up tasks from earlier reviews are waiting"}
requires: []
lanes:
  - "loomwright/scripts/automate-helpers.d/followup.sh"
  - "loomwright/scripts/fixtures/automate-helpers-help/followup.golden"
  - "loomwright/scripts/test-automate-helpers.d/19-followup.sh"
  - "loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh"
  - "loomwright/scripts/curation-status.sh"
  - "loomwright/scripts/test-session-resume.sh"
  - "loomwright/scripts/test-host-mode.sh"
external_requires: []

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/session-resume.sh", name: "Finished work still filed as in progress"}
  - {kind: "symbol", path: "loomwright/scripts/session-resume.sh", name: "### Leftover working folders (worktrees)"}
  - {kind: "symbol", path: "loomwright/scripts/session-resume.sh", name: "Backlog items waiting for you to confirm whether they are done"}
  - {kind: "file", path: "changelog.d/start-of-session-messages-in-plain-words.md"}
  - {kind: "file", path: "docs/evidence/start-of-session-messages-in-plain-words.md"}
  - {kind: "symbol", path: "docs/evidence/start-of-session-messages-in-plain-words.md", name: "for 2026-11-13-220041-start-of-session-messages-in-plain-words Validation 2"}
requires:
  - {from: "1", kind: "symbol", path: "loomwright/scripts/automate-helpers.d/followup.sh", name: "Follow-up tasks from earlier reviews are waiting"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/curation-status.sh", name: "**Past sessions to review:**"}
lanes:
  - "loomwright/scripts/session-resume.sh"
  - "loomwright/scripts/test-session-resume.sh"
  - "loomwright/scripts/test-host-mode.sh"
  - "loomwright/docs/HOOKS.md"
  - "loomwright/docs/PITFALLS.md"
  - "loomwright/skills/automate-loop/per-item-loop.md"
  - "loomwright/skills/automate-loop/branch-mode.md"
  - "README.md"
  - "changelog.d/start-of-session-messages-in-plain-words.md"
  - "docs/evidence/start-of-session-messages-in-plain-words.md"
external_requires:
  - "claude CLI on PATH (AC7 (a) fresh headless session; when it cannot run, the verdict line reads UNVERIFIED with the reason, never PASS)"
```

**Subtask 1 notes:** W1 changes in followup.sh's `printf` and its `#:` usage line; regenerate nothing by hand except the golden (copy the two `#:` lines byte-for-byte). In test-session-resume.sh touch only `CURATION_MARK`, the `(v/AC-13)` `case` label and `FNLINE`; in test-host-mode.sh only the two `**Curation cadence:**` greps. Leave every other pin for subtask 2. The `04-pick-resume.sh` absence checks (`! grep -qF -- "follow-up drafts"`) must grep a W1 literal (e.g. `Follow-up tasks from earlier reviews`) so they still fail when the line appears.

**Subtask 2 notes:** sequential after subtask 1 in the same files (test-session-resume.sh, test-host-mode.sh) — legal shared editing, not a lane collision; re-verify subtask 1's pins still pass after your edit; re-key the `(z1)` and branch-mode absence checks named in the test-file invariant above. The changelog fragment is a lane fragment (no bump directive above `patch` is needed; never run `bump-version.sh` — lane PRs carry fragments only); it states the W12 note (curation nouns kept, and why). AC7's evidence file: quote output with home paths written `/Users/<name>/`.

## Context Pack

### Pack 1
- check: bash scripts/ci-local.sh --affected
- loomwright/scripts/automate-helpers.d/followup.sh:146-165 — `followup_nudge`, the W1 `printf`
- loomwright/scripts/automate-helpers.d/followup.sh:4 — the `#:` usage line quoting the line shape (mirrored by the golden)
- loomwright/scripts/fixtures/automate-helpers-help/followup.golden:1-2 — the golden copy of the `#:` lines
- loomwright/scripts/curation-status.sh:897-928 — `cmd_nudge`, the W12 frame `printf`
- loomwright/scripts/curation-status.sh:604-612 — `decline_message` and the shared noun constants (do not change)
- loomwright/scripts/automate-next-step.sh:2225-2228 — the PICK step relaying the line verbatim
- loomwright/scripts/test-automate-helpers.d/19-followup.sh:317-341 — FU6 pins
- loomwright/scripts/test-automate-next-step.d/04-pick-resume.sh:60-95 — `leg_followup_nudge`
- loomwright/scripts/test-session-resume.sh:259 — `CURATION_MARK`
- loomwright/scripts/test-session-resume.sh:1057 — `(v/AC-13)` starts-with-curation case
- loomwright/scripts/test-session-resume.sh:2092 — `FNLINE`
- loomwright/scripts/test-host-mode.sh:1066-1099 — the curation greps

### Pack 2
- check: bash scripts/ci-local.sh --affected
- loomwright/scripts/session-resume.sh:14-58 — header list of the startup-arm blocks (restates line shapes)
- loomwright/scripts/session-resume.sh:280-358 — `stranded_briefs_startup_line` (W5–W7, the stamp `case`)
- loomwright/scripts/session-resume.sh:368-406 — `orphaned_worktrees_block` (W8–W10)
- loomwright/scripts/session-resume.sh:436-452 — `meta_branch_hint_line` (W4)
- loomwright/scripts/session-resume.sh:474-492 — `automate_watch_lines` (W11)
- loomwright/scripts/session-resume.sh:509-526 — `proc_attention_line` (W3)
- loomwright/scripts/session-resume.sh:553-594 — `backlog_nudge_line` (W2)
- loomwright/scripts/session-resume.sh:708-733 — `startup_arm_emit` (AC4 budget goes here)
- loomwright/scripts/test-session-resume.sh:634-637 — stranded pins
- loomwright/scripts/test-session-resume.sh:1090-1254 — orphan pins, the heading mutant and `(w2)`/`(w3)`
- loomwright/scripts/test-session-resume.sh:1289-1335 — repaired pins
- loomwright/scripts/test-session-resume.sh:1541-1634 — branch-mode hint pins
- loomwright/scripts/test-session-resume.sh:1726-1896 — `(zb)`, `WLINE`, `BPLINE`, `BNLINE`
- loomwright/scripts/test-host-mode.sh:1067-1120 — stranded/repaired/orphan greps
- loomwright/docs/HOOKS.md:33 — worktree-audit row naming the orphaned-worktrees heading
- loomwright/docs/HOOKS.md:46 — SessionStart row quoting line shapes
- loomwright/docs/PITFALLS.md:37 — stranded line shape
- loomwright/docs/PITFALLS.md:52 — orphaned-worktrees heading
- loomwright/skills/automate-loop/per-item-loop.md:79 — watcher line shape (keep the bold lead)
- loomwright/skills/automate-loop/branch-mode.md:10 — run-history hint text
- README.md:585 — orphaned-worktrees heading

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `loomwright/scripts/test-session-resume.sh`, `loomwright/scripts/test-host-mode.sh` | YES (2 requires 1 — sequential sharing) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `loomwright/skills/plain-language/SKILL.md` (+ `glossary.json`), `loomwright/skills/unit-testing/SKILL.md` |
| 2 | `loomwright/skills/plain-language/SKILL.md` (+ `glossary.json`), `loomwright/skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): 15 files exceed one worker's `context-bound` bound | MEDIUM | Split into 2 sequential subtasks along producer lines; each subtask's pins are self-consistent so its suites are green at hand-back. |
| Feasibility (Phase 2.5): 9 paths sit outside the requirement's `## Touches` | MEDIUM | Recorded in `## Scope widening` as `pending-coordinator`; the coordinator's scope re-gate asks the owner once. Without them the curation line, a relayed-line test and five docs would keep the old wording. |
| A pin missed somewhere other than the swept tests keeps the old literal and fails CI | MEDIUM | AC3's repo-wide `grep -rnF` of every old literal; run `bash scripts/ci-local.sh --affected` and the named suites directly (test-session-resume.sh, test-host-mode.sh, test-curation-status.sh, test-automate-helpers.sh, test-automate-helpers-dispatch.sh, test-automate-next-step.sh, test-reconcile-jobs.sh, test-loop-inventory.sh). |
| The stranded-marker `case` keeps the old label, so the 24h debounce is never stamped and the advisory repeats every session | HIGH | Touched-file invariant (mirror); the existing marker-stamp pins in test-session-resume.sh go red if it is missed. |
| Longer sentences push the startup envelope past its bound (requirement risk) | MEDIUM | AC4: an 8000-character ceiling with orphan rows dropped first, pinned by a new all-blocks test. |
| Doc edits in `skills/automate-loop/` grow its token measure past the declared budget | LOW | Keep each replacement no longer than the text it replaces; run `scripts/check-token-budget.sh`. |
| The resume arm's own sections keep internal words | LOW | Deliberate scope reading (see `## Task`); a later story can cover the prior-session summary. |
| AC7's fresh headless session cannot run in the worker's environment | LOW | The verdict line then reads `UNVERIFIED` with the reason (never `PASS`); (b) still quotes the same hook script Claude Code runs, and the PR says Validation 2 is not proven. |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-13-start-of-session-messages-in-plain-words.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-13T06:00:57Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1180
- **Branch:** feature/start-of-session-messages-in-plain-words
- **Files changed:** 17
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Startup notices W1–W12 reworded in plain words at their single producers (followup.sh, curation-status.sh, session-resume.sh) with every pin and the five docs updated; 8000-char startup bound (orphan rows give way) pinned by (sb1)–(sb6); evidence file Verdict PASS from a real headless session. Phase 4.5: round 1 PASS with 1 MEDIUM (untested budget branches) fixed in f61d94ec; round 2 PASS with LOW-only findings (dismissed). Branch based on origin/main 529373f7 (after the guard latch on the brief base 7aa079e5 was cleared); pre-flight OVERLAP on HOOKS.md (#1172), owner chose proceed-anyway.

## Not verified
- **Startup context of a real new Claude session** — checked only through test-session-resume.sh in subtask 1; the live headless capture is subtask 2's AC7 (subtask 1)
- **test-reconcile-jobs.sh and test-loop-inventory.sh (AC8)** — not in subtask 1's run list; run by subtask 2 (subtask 1)
- **Resume/clear/compact rendering of the new W4 and W8–W11 lines in a real Claude session** — only the startup arm was captured live; resume-arm wording verified by test-session-resume.sh only (subtask 2)
- **Full ci-local --affected pass on the subtask-2 tree** — the worker re-ran only the failing suites; the Supervisor then ran ci-local --affected on the final tree (43/43 PASS) and the fix task re-ran it after f61d94ec (43/43 PASS) (subtask 2)
