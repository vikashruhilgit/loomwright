# Reviewers and fixers batch their look-ups and read their rules once — evidence

Item: `.supervisor/requirements/2026-12-03-104204-reviewers-and-fixers-batch-look-ups-and-read-their-rules-once.md`
(Validation 3). Branch: `feature/reviewers-batch-lookups-read-once`. Machine: the owner's Mac, macOS Darwin 25.6.0,
`/bin/bash` 3.2.57, jq 1.7.1. Date: 2026-12-03.

**Status: the after-change measurement is PENDING.** The change is prompt text. The installed plugin picks it up only
after a release, so no `/automate` item could run on the new prompts before this PR merges. This file therefore
records the baseline and the two commands, and leaves every after-change figure pending. It carries no verdict line.
The owner runs Validation 3 on the first `/automate` item after the release that ships this change. The result goes
in the section at the end of this file.

## Baseline (2026-12-03)

### What the requirement's Evidence says

The requirement's Evidence section (the 2026-12-03 hand analysis of the last 6–12 `/automate` items) gives:

- 85% of all calls used one tool; 352 calls (9% of input) were a single look-up directly after another single look-up.
- Plan reviewer: 78% of its input went to look-ups; it re-read more unchanged files than any other agent (232k
  tokens over 12 items).
- 28% of all file reading (721k of 2.6M tokens) re-read a file unchanged since the agent's last read.
- Supervisor sessions read `self-heal-advisory/SKILL.md` and `on-entry.md` twice each (~37k).

It gives **no** plan-reviewer calls-per-review figure and **no** code-reviewer calls-per-spawn figure. Its 78% is a
hand classification, not the per-item report's `look-up` column. The baseline that Validation 3 compares against
must come from the same reader the after-change run uses, so it is the next table.

### The same reader, before the change

`docs/evidence/per-item-call-mix-real-run.md` (committed, same date) ran command 1 below over run
`automate-2026-11-21-045321` (items qa-split 07 and 08), before this change. Command 1 was re-run from this branch
over the same run file, and the four rows matched exactly. One plan-reviewer instance is one review, and one
code-reviewer instance is one spawn.

| Measure | Item 07 | Item 08 | Both items |
|---|---|---|---|
| Plan-reviewer calls per review | 9.3 (28 calls / 3) | 13.3 (40 / 3) | **11.3** (68 / 6) |
| Plan-reviewer look-up share (`look-up` column) | 63.0% | 68.1% | **≈66.0%** (weighted by plan-reviewer context, 2180495 / 3229090) |
| Code-reviewer calls per spawn | 24.0 (48 / 2) | 27.0 (27 / 1) | **25.0** (75 / 3) |

The reader's `look-up` share is lower than the hand analysis's 78% because `cat`, `head`, `tail`, `sed -n` and `Read`
count as `read`, not look-up (`token-ledger-call-kinds.sh`). The plan reviewer's `read` share was 25.8% and 23.5%.
The two figures measure different things, so neither is evidence about the other.

### Phase 4.5 protocol reads, before the change

Command 2 below, run over the same two items' Phase 4.5 windows (transcripts in the default Claude Code projects
directory):

```text
item 07 (Phase 4.5 11-21 15:17:10 → 15:42:38, two iterations)
SKILL.md Read calls=2 (ranged 1)  on-entry.md Read calls=1 (ranged 0)
compactions=0
item 08 (Phase 4.5 11-22 02:36:01 → 12:11:52, one iteration)
SKILL.md Read calls=2 (ranged 1)  on-entry.md Read calls=1 (ranged 0)
compactions=0
```

In both items, the second `SKILL.md` Read is a **continuation, not a re-read**. The first Read (no offset) returned
text that ends at line 366, and about two seconds later the Supervisor read `offset 367, limit 127` to get the rest.
Item 08 had only one iteration and shows the same pair, so the pair does not come from the old per-iteration read
wording. These two items do not reproduce the requirement's "twice each". The requirement does not name its items,
and the other runs were not re-checked here.

**What this means for Validation 3 (open, owner decision).** If command 2 counts every `Read` tool_use, as AC2 says,
`SKILL.md` at its current size (492 lines, 72100 bytes on this branch) takes two Read calls even when the Supervisor
reads it once. Then "each protocol file Read exactly once" cannot hold for `SKILL.md`. Command 2 prints ranged reads
separately so the owner can tell the two cases apart. Read once = **one Read with no offset, and every other Read of
the file a ranged continuation**. Re-read = a second Read with no offset, or a ranged Read that starts again inside
text already returned. Under the strict count, the protocol measure stays FAILED or pending until the owner decides
which count is right.

## Command 1 — call mix for one `/automate` item

Flags were checked against the script's usage line (`--per-item <run-file path | run_id> [--projects-dir <dir>]
[--root <checkout>]... [--call-mix]`). The exact form was run above over the baseline run:

```bash
ROOT=~/Documents/work/AI/ai-agent-manager          # the checkout whose .supervisor/ holds the run
RUN=<run_id>                                       # the post-change run, e.g. automate-2026-11-21-045321 for the baseline
bash "$ROOT/loomwright/scripts/read-token-ledger.sh" \
  --per-item "$ROOT/.supervisor/automate/$RUN.md" --root "$ROOT" --call-mix
```

Read from the **Call mix** table: the `plan-reviewer` row's `Calls per instance` (calls per review) and `look-up`
cell (look-up share); the `code-reviewer` row's `Calls per instance` (calls per spawn). With more than one item,
pool the rows as in the baseline table: sum the calls, then divide by the summed instances. From the item table, take
the `↳ Phase 4.5` window and its `↳ ↳ iter <n>` rows (the iteration count), plus the `session ids tried` line under the
table. Command 2 needs all three.

## Command 2 — Phase 4.5 protocol `Read` count in the Supervisor transcript

This counts the main-thread `Read` tool_use entries, one per tool_use id, whose `file_path` ends in
`self-heal-advisory/SKILL.md` or `self-heal-advisory/on-entry.md`. Only entries inside the item's Phase 4.5 window
count. It also counts compactions (`compact_boundary` records) in that window. Run it in bash:

```bash
P=~/.claude/projects/-Users-vikashruhil-Documents-work-AI-ai-agent-manager   # projects dir of $ROOT
FROM=<YYYY>-<MM-DD>T<HH:MM:SS>.000Z   # ↳ Phase 4.5 window start (UTC; the report prints MM-DD HH:MM:SS)
TO=<YYYY>-<MM-DD>T<HH:MM:SS>.000Z     # ↳ Phase 4.5 window end
set -- "$P/<cc-id-1>.jsonl" "$P/<cc-id-2>.jsonl"   # every <id>.jsonl that exists for the `session ids tried` ids
for f in "$@"; do [ -s "$f" ] || echo "missing transcript: $f"; done
jq -r --arg from "$FROM" --arg to "$TO" '
  select(.type == "assistant" and .timestamp >= $from and .timestamp < $to)
  | .message.content[]? | select(.type == "tool_use" and .name == "Read")
  | [.id, .input.file_path, (.input.offset // "")] | @tsv' "$@" | sort -u \
| awk -F'\t' '$2 ~ /self-heal-advisory\/SKILL\.md$/    { sk++; if ($3 != "") skr++ }
              $2 ~ /self-heal-advisory\/on-entry\.md$/ { oe++; if ($3 != "") oer++ }
              END { printf "SKILL.md Read calls=%d (ranged %d)  on-entry.md Read calls=%d (ranged %d)\n", sk, skr, oe, oer }'
jq -r --arg from "$FROM" --arg to "$TO" '
  select(.type == "system" and .subtype == "compact_boundary" and .timestamp >= $from and .timestamp < $to)
  | .timestamp' "$@" | sort -u | wc -l | awk '{ print "compactions=" $1 }'
```

Only main-thread transcripts (`$P/<id>.jsonl`) are passed. Subagent transcripts live under `$P/<id>/subagents/` and
are not Supervisor reads. A missing transcript gets its own `missing transcript:` line. Read the zero counts that
follow such a line as **not measured**, never as "read once". `.000Z` keeps a message in the window's first second
from sorting before `FROM`.

## After-change measurement (PENDING — owner-run after release)

| Measure | Baseline | After change | Below baseline? |
|---|---|---|---|
| Plan-reviewer calls per review | 11.3 | pending | pending |
| Plan-reviewer look-up share | ≈66.0% | pending | pending |
| Code-reviewer calls per spawn | 25.0 | pending | pending |
| `SKILL.md` Read calls in Phase 4.5 (ranged) | 2 (1) per item | pending | must be one read (see the open decision above) |
| `on-entry.md` Read calls in Phase 4.5 (ranged) | 1 (0) per item | pending | must be exactly 1 |
| Compactions in the Phase 4.5 window | 0 | pending | 0, or the re-read follows it |
| Phase 4.5 iterations | 2 / 1 | pending | more than one, if the item had more than one |

The PASS line for Validation 3 goes here only when all five measures hold on one real post-change item: the three
call figures are each below their baseline, and each protocol file is read once in a Phase 4.5 loop with no
compaction. Until then this file carries none.
