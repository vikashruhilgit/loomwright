# Evidence — a done /automate run carries no park reason

Real output from this repository, captured 2026-11-30 on branch `feature/automate-verdicts-scoped-done-pause-null`
(base `da75115`, with this change's `automate-next-step.sh` applied). Nothing below is hand-written except the prose
and the headings. The one edit to the transcripts is path redaction: the base checkout
(`git archive da75115 loomwright/scripts`) reads `$BASE`, the repro script below reads `done-repro.sh`, and the
commands run from the repo root (the golden run from `loomwright/`). The script lives in a scratch directory outside
the repo and is not committed.

This is the requirement's Validation 2 repro for the stale-`pause_reason` defect: the golden case
`termination-queue-resolved` seeded with `- pause_reason: run_lock_held` (the run-level reason an earlier PICK park
left when this run's own merge-watcher closeout held the lock), its last row checked off as closeout does, then
driven through the driver's `## Status: done` exit. On the base driver the done run file keeps `run_lock_held`;
on this branch it reads `- pause_reason: null`, and the run file the done trail push sent already reads null.

Verdict: PASS for 2026-11-30-144937-automate-validation-verdicts-and-done-pause-reason-are-scoped-to-their-owner Validation 2

## The repro (`done-repro.sh`)

```bash
#!/usr/bin/env bash
# done-repro.sh <scripts dir> — termination-queue-resolved seeded with `- pause_reason: run_lock_held`, driven
# through the scripts dir's automate-next-step.sh done exit (gh stubbed, the run lock a no-op stub); prints the
# driver's instruction and the done run file's ## Status / ## Current lines.
set -u
SD="$(cd "$1" && pwd)"; FX="$SD/fixtures/automate-golden/termination-queue-resolved"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
mkdir -p "$W/bin" "$W/home" "$W/repo/.supervisor/automate"
printf '#!/usr/bin/env bash\ncase "$*" in "pr list"*) echo "[]" ;; "pr create"*) echo https://github.com/vikashruhilgit/loomwright/pull/560 ;; "auth status"*) ;; *) exit 1 ;; esac\n' > "$W/bin/gh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$W/bin/lock"; chmod +x "$W/bin/gh" "$W/bin/lock"
export HOME="$W/home" PATH="$W/bin:$PATH" GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=r GIT_AUTHOR_EMAIL=r@example.invalid \
  GIT_COMMITTER_NAME=r GIT_COMMITTER_EMAIL=r@example.invalid NEXT_STEP_LOCK_CMD="$W/bin/lock" LOOMWRIGHT_PROC_REGISTRY_DIR="$W/procs"
cd "$W/repo" && git init -q . && git symbolic-ref HEAD refs/heads/main && ( . "$FX/setup" ) >/dev/null 2>&1
RF="$W/repo/.supervisor/automate/automate-2026-10-13-181331.md"
sed 's/^- pause_reason: null$/- pause_reason: run_lock_held/' "$FX/input.md" > "$RF"
echo "seeded: $(grep '^- pause_reason:' "$RF")"
bash "$SD/automate-helpers.sh" queue-checkoff "$RF" .supervisor/requirements/parallel-automate/18-backlog-board-and-right-size.md >/dev/null
NEXT_STEP_FROM=terminate bash "$SD/automate-next-step.sh" "$RF" --inline-phases 2>/dev/null; echo "exit $?"
grep -E '^## Status:|^- pause_reason:' "$RF"
# the trail push (trail-pr --reason done) runs after the reset: the run file it pushed
O="$W/origin.git"; for b in $(git --git-dir="$O" for-each-ref --format='%(refname:short)' refs/heads/ | grep -v '^main$'); do
  printf 'pushed %s: %s\n' "$b" "$(git --git-dir="$O" show "${b}:.supervisor/automate/automate-2026-10-13-181331.md" 2>/dev/null | grep '^- pause_reason:' || echo 'run file not in this branch')"
done
```

## Base driver (`da75115`) — the defect

```
$ bash done-repro.sh $BASE/loomwright/scripts
seeded: - pause_reason: run_lock_held
{"do":"done","step":"terminate","run_id":"automate-2026-10-13-181331","item":".supervisor/requirements/automate-followups/39a-sweep-and-janitor.md","pr":"https://github.com/vikashruhilgit/loomwright/pull/555","coordinator_model":"session","status":"done","remaining":0}
exit 0
## Status: done
- pause_reason: run_lock_held
pushed chore/automate-2026-10-13-181331-trail-1: - pause_reason: run_lock_held
```

## This branch — the done exit resets the reason before the trail push

```
$ bash done-repro.sh loomwright/scripts
seeded: - pause_reason: run_lock_held
{"do":"done","step":"terminate","run_id":"automate-2026-10-13-181331","item":".supervisor/requirements/automate-followups/39a-sweep-and-janitor.md","pr":"https://github.com/vikashruhilgit/loomwright/pull/555","coordinator_model":"session","status":"done","remaining":0}
exit 0
## Status: done
- pause_reason: null
pushed chore/automate-2026-10-13-181331-trail-1: - pause_reason: null
```

## The golden cases — the new one green, the two existing termination cases unchanged

`termination-done-clears-pause-reason` is the committed form of this repro. The two existing cases' fixture
directories have no diff against the base, and both still match.

```
$ NS_CASES="termination-done-clears-pause-reason termination-queue-resolved termination-limit-reached" bash scripts/test-automate-next-step.sh --part 01-golden-idem-gates
  ok: driver passes bash -n
-- G. golden parity (AC1)
  ok: every required TAIL case carries next-step.results
  ok: termination-done-clears-pause-reason: run file matches expected.md
  ok: termination-queue-resolved: run file matches expected.md
  ok: termination-limit-reached: run file matches expected.md
PASS: 5 FAIL: 0
$ git diff --stat da75115 -- scripts/fixtures/automate-golden/termination-queue-resolved scripts/fixtures/automate-golden/termination-limit-reached
```

The mutant pin `MD` in `test-automate-next-step.d/09-mutants-tail.sh` deletes the `# ns-done: pause_reason reset`
line and asserts this golden case turns red.
