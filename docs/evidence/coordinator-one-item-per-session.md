# Evidence — the /automate coordinator runs one item per session

Real output from this repository, captured 2026-12-03 on branch `feature/coordinator-runs-one-item-per-session`
(base `d80f013`, with this change's `automate-next-step.sh` applied). Nothing below is hand-written except the prose,
the headings and path redaction: the checkout reads `<repo>`, the sandbox directory `$SB`, and one long spawn
instruction is shortened where marked. The script lives in the session's scratch directory and is not committed.

This is the requirement's Validation 3 (running system). **What was run instead of a real two-session `/automate`:**
the worker cannot open a second Claude Code session, so the two coordinator sessions are the driver's own
`--session-id` values `sess-A` and `sess-B`. The driver is the real `automate-next-step.sh` (the real
`run-lock.sh`, `automate-helpers.sh` and `claude --help` for phase-check), in a scratch git checkout with `HOME`
relocated, `gh` stubbed (no open PR, so the trail gate reads clear), the usage budget off and the PR claim out of
scope. Item 1's earlier phases are seeded lines (its `picked`, its coordinator's `session_id sess-A (…)
phase=driver` line, a Launch Pad phase line from another session, `gate-eval: MERGE`); the driver itself then closes
item 1 in session A (CHECK OFF, entered through the driver's `NEXT_STEP_FROM=checkoff` seam), session A calls
`--start pick` (what the coordinator does on `{"do":"done","status":"running"}`) and `--resume`, both refused
`same_session` with the run file byte-unchanged and no run lock taken, and session B's `--resume` picks item 2.

Verdict: PASS for 2026-12-03-104202-coordinator-runs-one-item-per-session Validation 3

The same script against the base driver (`git archive d80f013 loomwright/scripts`) picks item 2 in session A at
step 2 — `{"do":"spawn","step":"plan","item":".supervisor/requirements/demo/item-2.md","what":"launch pad phase",…}`
and a `picked .supervisor/requirements/demo/item-2.md` line followed by `session_id sess-A
(.supervisor/requirements/demo/item-2.md) phase=driver`: the session that closed item 1 carried on into item 2.

The unit cases (the RECONCILE close-out of a human-merged item, `# skipped:` closes, `--same-session`, the missing
driver line, `--inline-phases`, lanes, `--parallel`, the first item, a re-pick) are
`loomwright/scripts/test-automate-next-step.d/18-same-session.sh`.

## The script (`ss-evidence.sh`)

```bash
#!/usr/bin/env bash
# ss-evidence.sh <driver> — the sandbox two-item run of this evidence file (not committed)
set -u
D="$1"   # the driver: <repo>/loomwright/scripts/automate-next-step.sh
SB="$(mktemp -d "${TMPDIR:-/tmp}/ss-evidence.XXXXXX")"; SB="$(cd "$SB" && pwd -P)"
R="$SB/repo"; mkdir -p "$R/.supervisor/automate" "$SB/bin" "$SB/home"
cd "$R" && git init -q . && git symbolic-ref HEAD refs/heads/main
# gh stub: no open PR anywhere (the trail gate reads clear); every other gh call fails loudly
printf '#!/usr/bin/env bash\ncase "$*" in "pr list"*) echo "[]" ;; "auth status"*) ;; *) echo "gh-stub: unmatched: $*" >&2; exit 1 ;; esac\n' > "$SB/bin/gh"; chmod +x "$SB/bin/gh"
export HOME="$SB/home" PATH="$SB/bin:$PATH" LOOMWRIGHT_BUDGET=off LOOMWRIGHT_CLAIM_OWNERS=claim-scope-none
RUN=automate-2026-12-03-200000
RF="$R/.supervisor/automate/$RUN.md"
I1=.supervisor/requirements/demo/item-1.md; I2=.supervisor/requirements/demo/item-2.md
PR=https://github.com/acme/widgets/pull/41
cat > "$RF" <<EOF
# Automate Run: same-session evidence (item-1, item-2)
## Status: running
## Source
- backlog demo
## Run Config
- mode: auto-merge | limit: 5 | trust_unprotected: false
## Queue
- [ ] $I1
- [ ] $I2
## Current
- item: $I1 | status: done | pr: $PR | branch: feature/item-1
- pause_reason: null
## Progress
- 2026-12-03T20:00:00Z run created
- 2026-12-03T20:00:05Z picked $I1
- 2026-12-03T20:00:06Z session_id sess-A ($I1) phase=driver
- 2026-12-03T20:00:07Z session_id lp-1 ($I1) phase=launch-pad
- 2026-12-03T20:40:00Z gate-eval: MERGE
EOF
echo "SANDBOX=$SB"
step() { echo "=== \$ $*"; "$@" 2>"$SB/err"; echo "= exit $?"; echo "--- stderr:"; cat "$SB/err"; }
echo "### 1. session A closes item-1 (CHECK OFF, the auto-merge path's step after gate-eval MERGE)"
step env NEXT_STEP_FROM=checkoff bash "$D" "$RF" --session-id sess-A
echo "### 2. session A: --start pick (what the coordinator does on {\"do\":\"done\",\"status\":\"running\"})"
cp "$RF" "$SB/before2.md"
step bash "$D" "$RF" --start pick --session-id sess-A
cmp -s "$SB/before2.md" "$RF" && echo "run file byte-unchanged: yes" || echo "run file byte-unchanged: NO"
ls "$R/.supervisor/automate/"
echo "### 3. session A: /automate --resume (the driver's --resume entry, --run latest)"
cp "$RF" "$SB/before3.md"
step bash "$D" --resume "$R/.supervisor/automate" --run latest --session-id sess-A
cmp -s "$SB/before3.md" "$RF" && echo "run file byte-unchanged: yes" || echo "run file byte-unchanged: NO"
[ -e "$R/.supervisor/run.lock" ] && echo "run lock: held" || echo "run lock: free"
echo "### 4. session B: /automate --resume"
step bash "$D" --resume "$R/.supervisor/automate" --run latest --session-id sess-B
echo "### run file ## Queue / ## Current / ## Progress after step 4"
sed -n '/^## Queue/,$p' "$RF"
```

## The transcript (`bash ss-evidence.sh <repo>/loomwright/scripts/automate-next-step.sh`)

```text
### 1. session A closes item-1 (CHECK OFF, the auto-merge path's step after gate-eval MERGE)
=== $ env NEXT_STEP_FROM=checkoff bash <repo>/loomwright/scripts/automate-next-step.sh $SB/repo/.supervisor/automate/automate-2026-12-03-200000.md --session-id sess-A
{"do":"done","step":"terminate","run_id":"automate-2026-12-03-200000","item":".supervisor/requirements/demo/item-1.md","pr":"https://github.com/acme/widgets/pull/41","coordinator_model":"session","status":"running","remaining":1}
= exit 0
--- stderr:
### 2. session A: --start pick (what the coordinator does on {"do":"done","status":"running"})
=== $ bash <repo>/loomwright/scripts/automate-next-step.sh $SB/repo/.supervisor/automate/automate-2026-12-03-200000.md --start pick --session-id sess-A
{"do":"done","step":"pick","run_id":"automate-2026-12-03-200000","item":".supervisor/requirements/demo/item-1.md","pr":"https://github.com/acme/widgets/pull/41","coordinator_model":"session","status":"stopped","stop":"same_session","run_file":"$SB/repo/.supervisor/automate/automate-2026-12-03-200000.md","message":"same_session — .supervisor/requirements/demo/item-1.md was closed in this coordinator session (sess-A): one item per session. Start a NEW Claude Code session and run /automate --resume there to pick .supervisor/requirements/demo/item-2.md with a fresh context; to continue in this session instead, re-run with --same-session. Nothing picked; this step wrote nothing (on a --resume start, the start steps closeout-others and resume-glob --finalize ran first)"}
= exit 0
--- stderr:
next-step: same_session — .supervisor/requirements/demo/item-1.md was closed in session sess-A (this one); .supervisor/requirements/demo/item-2.md not picked (start a new session, or pass --same-session)
run file byte-unchanged: yes
automate-2026-12-03-200000.md
automate-2026-12-03-200000.next-step.json
### 3. session A: /automate --resume (the driver's --resume entry, --run latest)
=== $ bash <repo>/loomwright/scripts/automate-next-step.sh --resume $SB/repo/.supervisor/automate --run latest --session-id sess-A
{"do":"done","step":"pick","run_id":"automate-2026-12-03-200000","item":".supervisor/requirements/demo/item-1.md","pr":"https://github.com/acme/widgets/pull/41","coordinator_model":"session","status":"stopped","stop":"same_session","run_file":"$SB/repo/.supervisor/automate/automate-2026-12-03-200000.md","message":"same_session — .supervisor/requirements/demo/item-1.md was closed in this coordinator session (sess-A): one item per session. Start a NEW Claude Code session and run /automate --resume there to pick .supervisor/requirements/demo/item-2.md with a fresh context; to continue in this session instead, re-run with --same-session. Nothing picked; this step wrote nothing (on a --resume start, the start steps closeout-others and resume-glob --finalize ran first)"}
= exit 0
--- stderr:
next-step: same_session — .supervisor/requirements/demo/item-1.md was closed in session sess-A (this one); .supervisor/requirements/demo/item-2.md not picked (start a new session, or pass --same-session)
run file byte-unchanged: yes
run lock: free
### 4. session B: /automate --resume
=== $ bash <repo>/loomwright/scripts/automate-next-step.sh --resume $SB/repo/.supervisor/automate --run latest --session-id sess-B
{"do":"spawn","step":"plan","run_id":"automate-2026-12-03-200000","item":".supervisor/requirements/demo/item-2.md","pr":null,"coordinator_model":"session","what":"launch pad phase","session":"fresh","phase":"launch-pad", … (invocation, prompt, launch, sidecar and then elided: the ordinary Launch Pad phase spawn; its launch line carries --coordinator-session sess-B)}
= exit 0
--- stderr:
### run file ## Queue / ## Current / ## Progress after step 4
## Queue
- [x] .supervisor/requirements/demo/item-1.md
- [ ] .supervisor/requirements/demo/item-2.md
## Current
- item: .supervisor/requirements/demo/item-2.md | status: running | pr: null | branch: null
- pause_reason: null
## Progress
- 2026-12-03T20:00:00Z run created
- 2026-12-03T20:00:05Z picked .supervisor/requirements/demo/item-1.md
- 2026-12-03T20:00:06Z session_id sess-A (.supervisor/requirements/demo/item-1.md) phase=driver
- 2026-12-03T20:00:07Z session_id lp-1 (.supervisor/requirements/demo/item-1.md) phase=launch-pad
- 2026-12-03T20:40:00Z gate-eval: MERGE
- 2026-12-03T07:25:31Z checked off .supervisor/requirements/demo/item-1.md — merged https://github.com/acme/widgets/pull/41; remaining: 1
- trail-gate: clear — no open trail PR; sync skipped — base_branch_unresolved
- trail-unstage: skipped — nothing staged
- 2026-12-03T07:25:34Z budget: off (LOOMWRIGHT_BUDGET=off)
- 2026-12-03T07:25:34Z picked .supervisor/requirements/demo/item-2.md
- 2026-12-03T07:25:34Z session_id sess-B (.supervisor/requirements/demo/item-2.md) phase=driver
```
