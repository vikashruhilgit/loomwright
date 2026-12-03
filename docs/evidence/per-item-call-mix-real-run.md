# Per-item call counts and call mix — a real `/automate` run

Item: `.supervisor/requirements/2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did.md`
(Validation 3). Branch: `feature/per-item-report-model-calls`. Machine: the owner's Mac, macOS Darwin 25.6.0,
`/bin/bash` 3.2.57, jq 1.7.1. Date: 2026-12-03.

The run is `automate-2026-11-21-045321` (two items, qa-split 07 and 08). Its run file, session logs and the
Claude Code transcripts live in the primary checkout, so the reader from this branch was pointed there with
`--root`; transcripts come from the default Claude Code projects directory.

## Command

```bash
cd ~/Documents/work/AI/ai-agent-manager
bash ~/Documents/work/AI/ai-agent-manager-lanes/automate-2026-12-03-052437/L1/loomwright/scripts/read-token-ledger.sh \
  --per-item .supervisor/automate/automate-2026-11-21-045321.md \
  --root ~/Documents/work/AI/ai-agent-manager --call-mix
```

Exit status 0, stderr empty (no reason was named: every item resolved to transcripts, and the classifier was
readable).

## Output

```text
**Run `automate-2026-11-21-045321`** — per-item cost. Every token figure is **real usage** (`message.usage` from Claude Code transcripts, each message counted once by `message.id`); context = input + cache_creation + cache_read; no dollar figures; the proxy ledger is not mixed in. Phase rows need not add up to their item row: time and tokens in the gaps between phase boundaries belong to no phase.

| Item / phase | Window (UTC) | Wall | Context tokens (real usage) | Output tokens (real usage) | Turns (main) | Peak context (real usage, main) | Subagent tokens by type (real usage, context/output) | Model calls (main) | Avg context per call (main / agents) | First-call context (main / agents) |
|---|---|---|---|---|---|---|---|---|---|---|
| **.supervisor/requirements/qa-split/07-known-answer-set-held-out-from-the-builder.md** | 11-21 04:53:45 → 17:10:08 | 12h 16m 23s | 65741207 (main 30830518) | 452106 (main 126073) | 168 | 318277 | worker 23383772/195862; code-reviewer 5877478/52942; general-purpose 2615791/20916; plan-reviewer 2180495/32947; context-keeper 853153/23366 | 429 (main 168) | 183515 / 133757 | 157260 / 46426 |
| ↳ Launch Pad | 11-21 04:53:45 → 12:09:48 | 7h 16m 3s | 13093155 (main 10912660) | 84742 (main 51795) | 58 | 249275 | plan-reviewer 2180495/32947 | 86 (main 58) | 188149 / 77875 | 157260 / 45368 |
| ↳ Build | 11-21 12:09:48 → 15:17:10 | 3h 7m 22s | 33203575 (main 9082003) | 241686 (main 27138) | 57 | 198045 | worker 23383772/195862; context-keeper 737800/18686 | 213 (main 57) | 159333 / 154625 | 162562 / 34566 |
| ↳ Phase 4.5 | 11-21 15:17:10 → 15:42:38 | 25m 28s | 15782679 (main 8032730) | 111929 (main 36984) | 31 | 318277 | code-reviewer 5877478/52942; general-purpose 1757118/17323; context-keeper 115353/4680 | 97 (main 31) | 259120 / 117423 | 199308 / 60135 |
| ↳ ↳ iter 1 | 11-21 15:17:10 → 15:31:33 | 14m 23s | 8355764 (main 3592395) | 66193 (main 22149) | 15 | 266163 | code-reviewer 3006251/26721; general-purpose 1757118/17323 | 54 (main 15) | 239493 / 122138 | 199308 / 69385 |
| ↳ ↳ iter 2 | 11-21 15:31:33 → 15:39:44 | 8m 11s | 2871227 (main 0) | 26221 (main 0) | 0 | — | code-reviewer 2871227/26221 | 24 (main 0) | — / 119634 | — / 73835 |
| ↳ ↳ after iter 2 review (last fix + wrap-up) | 11-21 15:39:44 → 15:42:38 | 2m 54s | 4555688 (main 4440335) | 19515 (main 14835) | 16 | 318277 | context-keeper 115353/4680 | 19 (main 16) | 277521 / 38451 | 276796 / 32385 |
| ↳ Drain 1 — ESCALATED | 11-21 15:42:39 → 16:02:18 | 19m 39s | 3300722 (main 2442049) | 12618 (main 9025) | 20 | 178006 | general-purpose 858673/3593 | 31 (main 20) | 122102 / 78061 | 174306 / 65932 |
| ↳ Decide | 11-21 16:02:18 → 17:10:08 | 1h 7m 50s | 361076 (main 361076) | 1131 (main 1131) | 2 | 181066 | — | 2 (main 2) | 180538 / — | 180010 / — |
| **.supervisor/requirements/qa-split/08-eval-harness-and-the-phase-3-gate.md** | 11-21 17:37:50 → 11-22 12:32:06 | 18h 54m 16s | 85433093 (main 34613879) | 362315 (main 99136) | 211 | 255103 | worker 41281474/159545; code-reviewer 3771230/33894; plan-reviewer 3229090/42006; general-purpose 2002177/15125; context-keeper 535243/12609 | 465 (main 211) | 164047 / 200076 | 141684 / 47217 |
| ↳ Launch Pad | 11-21 17:37:50 → 18:04:49 | 26m 59s | 15711362 (main 12482272) | 93035 (main 51029) | 68 | 255103 | plan-reviewer 3229090/42006 | 108 (main 68) | 183563 / 80727 | 141684 / 45617 |
| ↳ Build | 11-21 18:04:49 → 11-22 02:36:01 | 8h 31m 12s | 56984948 (main 15168231) | 198581 (main 26427) | 96 | 188379 | worker 41281474/159545; context-keeper 535243/12609 | 262 (main 96) | 158002 / 251908 | 152636 / 33708 |
| ↳ Phase 4.5 | 11-22 02:36:01 → 12:11:52 | 9h 35m 51s | 8609786 (main 3208432) | 57301 (main 10382) | 18 | 242800 | code-reviewer 3771230/33894; general-purpose 1630124/13025 | 61 (main 18) | 178246 / 125613 | 190513 / 67216 |
| ↳ ↳ iter 1 | 11-22 02:36:01 → 03:55:30 | 1h 19m 29s | 5065067 (main 1293837) | 39164 (main 5270) | 6 | 232970 | code-reviewer 3771230/33894 | 33 (main 6) | 215640 / 139675 | 190513 / 67279 |
| ↳ ↳ after iter 1 review (last fix + wrap-up) | 11-22 03:55:30 → 12:11:52 | 8h 16m 22s | 3544719 (main 1914595) | 18137 (main 5112) | 12 | 242800 | general-purpose 1630124/13025 | 28 (main 12) | 159550 / 101883 | 241829 / 67152 |
| ↳ Drain 1 — READY | 11-22 12:11:53 → 12:32:01 | 20m 8s | 4126997 (main 3754944) | 13398 (main 11298) | 29 | 181466 | general-purpose 372053/2100 | 34 (main 29) | 129481 / 74411 | 175984 / 66059 |
| ↳ Decide | 11-22 12:32:01 → 12:32:06 | 0m 5s | no usage in window | no usage in window | no usage in window | — | — | — | — | — |

- `.supervisor/requirements/qa-split/07-known-answer-set-held-out-from-the-builder.md`: session ids tried 24f23966-cc87-4ab7-a880-84a423582797, 6ac4a19d-bf9e-4d45-9c88-bb8aebec5363, 201ddb34-5d1b-4b4c-94c1-03b3163c06ad, 09d9df8a-74b5-4bf1-8d75-d03ce6b8085a — 18 transcript file(s)
- `.supervisor/requirements/qa-split/08-eval-harness-and-the-phase-3-gate.md`: session ids tried 1cf18728-0528-4e2a-b945-7cfd0960f2e1, 5b482f82-6bc2-464f-9eab-35997a9a4149, de21dd7e-79db-48e4-a5d6-de2c05e8ac0f, f0f8846e-4e16-4ba8-8930-803a318f8f19 — 14 transcript file(s)

**Call mix** (`--call-mix`) — per item and agent type over the item window (`main` = the main thread). One call = one model message, counted once by `message.id`; an instance is one transcript. Each kind cell is that agent type's share of context tokens; a call with several tool uses splits its context evenly across their kinds, a call with none is `no tool`. Kinds and their matching rules: `token-ledger-call-kinds.sh` (a heuristic, by tool name and Bash command text).

| Item | Agent type | Instances | Calls | Calls per instance | First-call context (mean) | look-up | read | tests/checks | edit/write | git/gh | wait/poll | agent | no tool | other |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| **.supervisor/requirements/qa-split/07-known-answer-set-held-out-from-the-builder.md** | main | 4 | 168 | 42.0 | 106864 | 16.2% | 16.1% | 1.7% | 12.5% | 7.4% | 0.7% | 10.5% | 4.6% | 30.2% |
| **.supervisor/requirements/qa-split/07-known-answer-set-held-out-from-the-builder.md** | worker | 2 | 140 | 70.0 | 40354 | 16.0% | 15.3% | 4.6% | 16.2% | 2.7% | 23.9% | 0.0% | 1.8% | 19.5% |
| **.supervisor/requirements/qa-split/07-known-answer-set-held-out-from-the-builder.md** | code-reviewer | 2 | 48 | 24.0 | 70419 | 21.0% | 19.7% | 2.4% | 20.5% | 16.9% | 0.0% | 0.0% | 4.9% | 14.8% |
| **.supervisor/requirements/qa-split/07-known-answer-set-held-out-from-the-builder.md** | general-purpose | 2 | 26 | 13.0 | 66625 | 13.8% | 13.7% | 8.2% | 19.5% | 20.8% | 0.0% | 0.0% | 8.4% | 15.6% |
| **.supervisor/requirements/qa-split/07-known-answer-set-held-out-from-the-builder.md** | plan-reviewer | 3 | 28 | 9.3 | 45368 | 63.0% | 25.8% | 0.0% | 0.0% | 0.0% | 0.0% | 0.0% | 11.2% | 0.0% |
| **.supervisor/requirements/qa-split/07-known-answer-set-held-out-from-the-builder.md** | context-keeper | 5 | 19 | 3.8 | 31814 | 0.0% | 18.6% | 0.0% | 46.4% | 0.0% | 0.0% | 0.0% | 35.0% | 0.0% |
| **.supervisor/requirements/qa-split/08-eval-harness-and-the-phase-3-gate.md** | main | 4 | 211 | 52.8 | 102997 | 11.1% | 21.8% | 0.3% | 3.6% | 5.5% | 3.9% | 6.6% | 14.4% | 32.7% |
| **.supervisor/requirements/qa-split/08-eval-harness-and-the-phase-3-gate.md** | worker | 1 | 154 | 154.0 | 40308 | 21.7% | 4.2% | 2.9% | 13.1% | 3.5% | 29.3% | 0.0% | 0.9% | 24.5% |
| **.supervisor/requirements/qa-split/08-eval-harness-and-the-phase-3-gate.md** | code-reviewer | 1 | 27 | 27.0 | 67279 | 24.0% | 30.9% | 0.0% | 11.9% | 16.5% | 0.0% | 0.0% | 4.6% | 12.1% |
| **.supervisor/requirements/qa-split/08-eval-harness-and-the-phase-3-gate.md** | plan-reviewer | 3 | 40 | 13.3 | 45617 | 68.1% | 23.5% | 0.0% | 0.0% | 0.0% | 0.0% | 0.0% | 8.4% | 0.0% |
| **.supervisor/requirements/qa-split/08-eval-harness-and-the-phase-3-gate.md** | general-purpose | 2 | 21 | 10.5 | 66606 | 11.8% | 30.6% | 0.0% | 26.2% | 11.0% | 0.0% | 0.0% | 10.4% | 10.0% |
| **.supervisor/requirements/qa-split/08-eval-harness-and-the-phase-3-gate.md** | context-keeper | 3 | 12 | 4.0 | 31508 | 0.0% | 27.8% | 0.0% | 47.6% | 0.0% | 0.0% | 0.0% | 24.6% | 0.0% |

- **.supervisor/requirements/qa-split/07-known-answer-set-held-out-from-the-builder.md**: single-tool calls 356 of 429 (83.0%); a single-tool look-up directly after another single-tool look-up (same transcript): 2921787 context tokens (4.4% of the item total 65741207)
- **.supervisor/requirements/qa-split/08-eval-harness-and-the-phase-3-gate.md**: single-tool calls 375 of 465 (80.6%); a single-tool look-up directly after another single-tool look-up (same transcript): 3240873 context tokens (3.8% of the item total 85433093)
```

## Comparison with the 2026-12-02/03 hand analysis

The requirement's Evidence section gives the hand analysis's figures for "the last ~7 `/automate` items". It
does not list which items those were, so this run (2 items) is not the same sample. The definitions used here:
one call = one assistant message counted once by `message.id`; an instance = one transcript (a main session or
one `agent-<id>.jsonl`); first-call context = the context of an instance's first call in the item window.

| Figure | Hand analysis | This run (item 07 / item 08) | Gap |
|---|---|---|---|
| Worker calls per instance | ~78 | 70.0 (2 workers) / 154.0 (1 worker); 98.0 over both items (294 calls, 3 workers) | 07: -10%; 08: one long worker, +97%; pooled +26% |
| Single-tool calls | ~85% | 83.0% (356 of 429) / 80.6% (375 of 465); 81.8% pooled | 2 to 4.4 points below |
| Worker starting context | ~40k | 40354 / 40308 | within 1% |
| Average context per call | ~150k | 153243 (65741207 / 429) / 183727 (85433093 / 465) | 07: +2%; 08: +22% |
| Workers per item | 2.2 | 2 / 1 | — |
| Calls per item | ~524 | 429 / 465 | -18% / -11% |

**The worker per-instance gap is a sample difference, not a definition difference.** Item 08 had a single
worker that made 154 calls, which alone moves the two-item mean far from ~78. To check that the definitions,
not the sample, match the hand analysis, the same command was run over the five most recent run files in the
primary checkout (`automate-2026-11-30-095825`, `-121607`, `-145428`, `-185121` and `automate-2026-12-02-023645`,
seven items). Pooled with this run (nine items): workers made 956 calls over 13 instances, **73.5 per instance**
(6% below ~78), and **82.9% of calls used exactly one tool** (3351 of 4040; 2.1 points below ~85%). The worker
starting context is 40038 to 40884 on every one of those workers, the hand analysis's ~40k. The remaining
single-tool gap is small and has a known candidate cause the hand analysis cannot be re-checked for: Claude
Code writes each content block of a message as its own transcript line, so a count that classifies lines rather
than `message.id`-merged messages sees every line as one tool use and reads higher. The reader merges a
message's lines (union of their `tool_use` blocks by id), which is the rule the acceptance criteria require.

**Call-kind shares are not directly comparable, and the difference is explained, not tuned away.** Weighted by
each agent type's context, the item-level shares here are: item 07 look-up 17.8%, read 16.4%, tests/checks
3.0%, edit/write 14.8%, git/gh 6.8%, wait/poll 8.8%, agent 4.9%, no tool 4.4%, other 23.0%; item 08 look-up
18.9%, read 14.0%, tests/checks 1.5%, edit/write 9.2%, git/gh 4.9%, wait/poll 15.7%, agent 2.7%, no tool
7.2%, other 25.9%. Against the hand analysis (look-ups ~25%, tests/checks 17%, reads 6%, waiting 6%) three
classifier choices account for the gaps, each documented in `token-ledger-call-kinds.sh`'s header:

- A Bash command that sleeps or loops waiting on a result (`until … sleep`, `--wait`) is `wait/poll`, checked
  before tests/checks. Workers mostly wait on a backgrounded test run that way, so their test time lands in
  `wait/poll` (worker: 23.9% and 29.3%) rather than in `tests/checks`.
- `cat`, `head`, `tail` and `sed -n` are `read`, not look-ups, so reads are larger and look-ups smaller.
- `other` is large (main thread 30.2% and 32.7%) because the main thread's Bash calls are mostly the plugin's
  own driver steps (`bash $P/scripts/supervisor-next-step.sh …`, `run-lock.sh`, `reconcile-jobs.sh`) and inline
  `node -e` / `python3 -` programs. None of those is a look-up, read, test, edit, git or wait by its command
  text, so the classifier leaves them in `other`, its own visible column, instead of guessing.

The classifier was not adjusted to hit the hand analysis's numbers. One rule was added after reading this
run's `other` bucket: a script under a `tests/` (or `test/`) directory counts as tests/checks
(`bash selvedge/tests/run.sh` had read as `other`). A second rule came from code review: a Bash
command whose deciding segment writes a file through a `>`/`>>` redirect or a `| tee <file>` stage is
edit/write, whatever its first word (`cat > f <<'EOF'` had read as `read`, `echo x > f` as `other`). It
moved item 07's edit/write share from 11.9% to 14.1% and item 08's from 5.4% to 8.7%, out of read and other.
A third came from the next review: every pattern rule now reads the command with heredoc bodies removed and
multi-word quoted strings blanked to a placeholder, so a quoted redirect target (`cat > "$F" <<'EOF'`,
`echo x >> "$LOG"`) is a write and a `sleep` or `tail -f` inside quotes or a heredoc body is not wait/poll.
It moved item 07's edit/write share from 14.1% to 14.8% and item 08's from 8.7% to 9.2%, and item 08's
wait/poll from 17.0% to 15.7% (its worker's from 31.9% to 29.3%); the figures above are after all three rules.

Verdict: PASS for 2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did Validation 3

The report prints call counts and call-mix rows for both items, exits 0, and on the pooled nine-item sample it
is within 6% of the hand analysis's worker calls per agent and 2.1 points of its single-tool share. For this
two-item run alone the worker figure is further off (one 154-call worker), as the table above shows.
