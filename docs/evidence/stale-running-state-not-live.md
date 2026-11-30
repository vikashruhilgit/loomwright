# A finished run's stale `running` state.md no longer gates publishes repo-wide (#1048)

Base commit: `9956653de20b629bf51cd5a1ef3cbd30a427a28b`. Head: this branch. Every measurement below was taken
on 2026-11-30 on an Apple M4 Pro (macOS, BSD userland, GNU bash 5.3 as `bash`, BSD grep 2.6.0). Temporary paths
are shown as `<tmp>`.

Two causes kept a finished run's `## Session` at `running`, and a third made that one stale file deny every
unknown-target publish in the repo:

- **A1.** `reproject-state-on-terminal.sh` looked for `"session_end"` only in the log's last 20 lines. A later
  drain appends its rows to the finished run's log and pushes the `session_end` out of that window. Check 2a now
  reads the last line naming `"session_end"` or `"subtask_complete"` over the whole log:
  `grep -E '"(session_end|subtask_complete)"' "$LOG_FILE" | tail -1 | grep -qF '"session_end"'`. It is still only
  a guard. `build-state.sh` re-decides with its own jq ordering rule, so a false pass costs one idempotent
  projection and never a wrong write. Check 1 (state.md not terminal) still runs first.
- **A2.** `close-stranded-run.sh` exited without projecting when the log's last line was already a
  `session_end`, and `build-state.sh` skips a projection under a held `.state.lock`. The idempotency arm now skips
  only the append and re-projects. `SCRIPT_DIR` is resolved above the arm. The `clear` deny-list, the lane and
  phase scopes and the ownership rules all run before it, so only the run's owner re-projects, and the
  `run.lock` release is not run on this branch, exactly as before.
- **B.** The guard's repo-wide walk (`repo_gated`, and the roots `add_unknown_roots` adds) read a sibling root's
  `status: running` as a live run with no other signal. A walk-only root now needs corroboration (the rule is
  below and in the guard's header `STALE WALK-ONLY ROOTS` and the `loomwright/docs/HOOKS.md` finalize-publish row).

## How fail-closed is kept

Passing a stale root widens an allow path of a fail-CLOSED guard, so the rule only lets a root through on
positive evidence and treats anything it cannot read as live.

- **STALE needs a positive end signal AND no live lock.** A walk-only root is STALE only when all three hold:
  (1) no `/automate` spawn is pending there (`root_spawn_pending`, the existing check); (2) `run-lock.sh
  liveness --root <R>` prints `unknown` or `dead`, and the lock is not a degraded TTL-only one
  (`run_lock_degraded: pid_source=ppid ttl_only=<N>s` on `status`'s stderr) whose `age=` is still below `<N>`.
  The lease is read from that line, never restated in the guard. (3) E1 or E2 holds. E1: in the root's own
  `<sid>.jsonl` the last of {`session_end`, `subtask_complete`} is `session_end`, by build-state's
  `LAST_RELEVANT_EVENT` jq filter (`.event` only, never a text match, so a quoted mention cannot fail open).
  E2: the newest of {the log's max `ts`, the `.owner` seed's `started_at`, the state.md mtime, the log mtime} is
  older than `LOOMWRIGHT_STALE_RUN_SECONDS` (default 86400; a value below the guard's `E2_FLOOR_SECONDS`
  reads as the default). A fresh `running` sibling with no end signal stays live (leg L4), at any override
  (leg L4b).
- **Everything unreadable stays LIVE.** These all leave the deny unchanged: `run-lock.sh` missing, a non-zero
  exit or any other output (`LOCK_CANT_TELL=1`, a literal that no environment variable can override), and
  `liveness` printing `alive`, or a `liveness` that changes across the `status` read. So does a HELD,
  non-degraded lock whose meta cannot be read: an empty meta (it exists between `take_lock`'s O_EXCL create and
  `write_meta`, and stays when `write_meta` fails), a lock dir with no meta file, or a `chmod 000` meta.
  `run-lock.sh` prints `liveness unknown` for those exactly as for no lock, and `status` prints
  `LOCKED owner= pid= age=-1` with no degraded line, so a held lock is not-live only when its meta is readable
  and names a dead holder (`liveness dead`, a numeric `pid=` and `age=`; leg L9, control m9). So do jq missing,
  E1's jq exiting non-zero (a part-way failure could have printed an early `session_end` alone; leg L10, control
  m10), an unreadable log, a log `ts` or seed `started_at` that is not
  strict `YYYY-MM-DDTHH:MM:SSZ`, an mtime `find` cannot read, and host mode unresolved or with no gate dir (leg
  L11, controls m12 and m13). A
  command the guard could not parse is covered too: the rule is armed (`STALE_ARMED=1`) only after `PUB_DIRS` is
  final, so step (iii)'s jq-missing / payload-unparseable `gated_resolve` reads every sibling at face value
  (leg L8). E2 rounds the threshold up to whole minutes for `find -mmin`, so rounding errs live.
- **The session's own root and known targets are unchanged.** The stale rule applies only to WALK-ONLY roots:
  in `repo_gated`, every root other than the session's that is not the run root of a known publish dir (and none
  at all when a known dir's run root cannot be told, a dangling link); in the `CHECK_ROOTS` loop, only the roots
  `add_unknown_roots` added that were not already present. A publish in a run's checkout on its branch is gated
  whatever the corroboration (leg L6, issued from a primary whose own run is not live so it reaches
  `repo_gated`). The escape stays `write-marker` / `close-stranded-run.sh`. The guard writes no file in guard
  mode. The L1 leg checksums the stale root's `.supervisor/` before and after.
- **A stale root is never passed silently.** Each one prints exactly one stderr line per invocation,
  `finalize_publish_guard: stale run at <root> (<signal>) not gating`, deduplicated across `repo_gated` and the
  loop. The allow is still `exit 0` with empty stdout.
- **The hooks.json leaf is unchanged:** `"onFailure": "block"`, and no `|| true`.

  ```json
  {
    "type": "command",
    "command": "bash \"${CLAUDE_PLUGIN_ROOT}/scripts/guard-finalize-publish.sh\"",
    "onFailure": "block"
  }
  ```

- **No new opt-out.** No env var, flag or config key disables the deny. `LOOMWRIGHT_STALE_RUN_SECONDS` is the
  projector's own backstop threshold, and E2 reads it with one bound the projector does not have: a value below
  the guard's floor (`E2_FLOOR_SECONDS`, a literal in the guard) reads as the default, so `0` cannot pass a
  sibling that logged a second ago (leg L4b, control m11). Honest limit: a value between the floor and the
  default still lets E2 call a lock-less, quiet walk-only sibling stale sooner, the same way it makes the
  projector close such a run sooner. A log `ts` or seed `started_at` in the future reads fresh (leg L4b). None
  of this touches the session's own root, a known target, or a root with a live lock.

Mutation controls in `loomwright/scripts/test-guard-finalize-publish.sh`, one per rule part. Each turns its leg
red (except m13, which pins that m12's host-mode line holds on its own) and reports `inconclusive` when its `sed`
changed nothing or produced invalid bash:

| Control | Mutation | Leg | Leg rc → mutant rc |
|---|---|---|---|
| m1 | `root_is_stale` returns STALE for every walk-only root | L3 (live `run.lock`) | 2 → 0 |
| m2 | the `lock_not_live` condition deleted | L3 | 2 → 0 |
| m3 | the E1 line deleted | L1 (`session_end` last) | 0 → 2 |
| m4 | `LOCK_CANT_TELL=1` → `0` | L5 (`run-lock.sh` missing) | 2 → 0 |
| m5 | the known-target exclusion in `repo_gated` dropped | L6 (known target, sibling checkout) | 2 → 0 |
| m6 | the degraded-lease line deleted | L7 (degraded young lock) | 2 → 0 |
| m7 | the E2 line deleted | L2 (all activity old) | 0 → 2 |
| m8 | `STALE_ARMED=0` → `1` | L8 (payload not JSON) | 2 → 0 |
| m9 | the held-lock line `[ "$_locked" = 1 ] \|\| return 0` → `return 0`: a held non-degraded lock reads not live | L9 (held lock, empty meta, `session_end` last) | 2 → 0 |
| m10 | E1's jq `\|\| return 1` → `\|\| true`: its exit status ignored | L10 (E1's jq prints `session_end`, then exits non-zero) | 2 → 0 |
| m11 | the E2 floor line deleted | L4b (`LOOMWRIGHT_STALE_RUN_SECONDS=0`, fresh sibling) | 2 → 0 |
| m12 | `stale_signal`'s host-mode can't-tell line and its empty-`LOG_DIR` check both dropped | L11a (host mode, no gate dir yet, all activity old) | 2 → 0 |
| m13 | only the empty-`LOG_DIR` check dropped: the host-mode line alone must still hold | L11a | 2 → 2 (denied for the missing marker, not `guard_unavailable`) |

Projector controls: `test-progress-state.sh` case 34b restores `tail -20` (the 21-row fixture stays `running`), and
case 34d mutates build-state's ordering rule to "session_end whenever one exists" (the fixture closes).
`test-close-stranded-run.sh` case 4h2 restores the arm's silent `exit 0` (state.md stays `running`).

## Cost of `reproject-state-on-terminal.sh`

The hook fires after every Bash tool call. Mean wall time per call over 50 calls, two interleaved rounds per
tree. The base tree is `git archive 9956653 loomwright/scripts`; head is this branch. Logs are synthetic
`agent_lifecycle` rows of about 320 bytes (the large one has 14,000 lines, 4,466,000 bytes).

```
bash cost.sh <base>/loomwright/scripts loomwright/scripts 50
```

| Path | Base (ms) | Head (ms) |
|---|---|---|
| no-op: state.md terminal (14,000-line log beside it) | 11.9 / 11.8 | 11.7 / 11.9 |
| log scan: state.md `running`, 10-line log, no `session_end` | 17.8 / 17.4 | 18.1 / 17.9 |
| log scan: state.md `running`, 14,000-line log, no `session_end` | 21.3 / 17.6 | 54.6 / 51.6 |

Reading it:

- The no-op path is unchanged: check 1 exits before any log read. This is the path every Bash call takes outside
  a live run.
- During a live run, every Bash call scans the whole log. On a 10-line log the difference is noise. On a
  ~14,000-line log it costs about 33 ms more per call than the old 20-line tail. That is the price of not missing
  a `session_end` behind later rows. A log that large was the fan-in incident's log (14,416 lines), which the run
  ownership gate has since stopped from forming.
- Alternatives measured on the same 4.4 MB log (50 calls each, per call): `tail -20 | grep -qF` 2.1 ms (the old
  check); `grep -E '"(session_end|subtask_complete)"' | tail -1 | grep -qF` 37.1 ms (the chosen check);
  `grep -F -e '"session_end"' -e '"subtask_complete"' | …` 65.8 ms; `LC_ALL=C grep -F …` 61.8 ms;
  `LC_ALL=C grep -E …` 41.0 ms. The chosen form is the fastest whole-log form measured.

## The requirement's Evidence table, re-run

`repro.sh <scripts dir>` builds each case in a fresh scratch repo and runs the scripts of one tree. A0, A1 and
A2 share one setup: state.md projected `running` from one owned `subtask_complete`, then a
`session_end completed` appended. A1 then appends 21 `agent_lifecycle` rows. A2 runs the hook while
`.supervisor/.state.lock` is held, removes the lock, then runs SessionEnd `close-stranded-run.sh` as the owner
(`{"session_id":"cc-own","hook_event_name":"SessionEnd","reason":"logout"}`). In B, a primary plus a linked
worktree whose state.md is `running`, whose own log ends in `session_end`, and which holds no `run.lock`. From
the primary, `cd "$D" && gh pr create -R octo/other --title t --body b` runs, an unknown target because `$D` is
a variable. B' is the same sibling holding a live `run.lock` (`sleep 300 &` passed as `LOOMWRIGHT_HOLDER_PID` to
`run-lock.sh acquire`).

```
bash repro.sh <base>/loomwright/scripts     # base 9956653
bash repro.sh loomwright/scripts            # head
```

| Case | Base 9956653 | Head |
|---|---|---|
| A0 control, reproject hook | rc 0, `completed` | rc 0, `completed` |
| A1, 21 rows after `session_end`, reproject hook | rc 0, **stays `running`** | rc 0, **`completed`** |
| A2, hook under a held `.state.lock`, then owner SessionEnd | hook rc 0 `running`; close-out rc 0, **stays `running`**, 1 `session_end` line | hook rc 0 `running`; close-out rc 0, **`completed`**, 1 `session_end` line |
| B, unknown target, stale sibling, no lock | **rc 2**, `denied — run FINALIZE point 5 first (no finalize-gate marker for plugin session plugsess-dead-0001 at run root <tmp>/b-sib, …)` | **rc 0**, empty stdout, stderr `finalize_publish_guard: stale run at <tmp>/b-sib (session_end last) not gating` |
| B', the same sibling with a live `run.lock` (`liveness` = `alive`) | rc 2, the same deny | **rc 2**, the same deny (no stale line) |

The suites carry the same cases as legs: `test-progress-state.sh` 34b (A1), `test-close-stranded-run.sh` 4h2
(A2), `test-guard-finalize-publish.sh` L1 (B) and L3 (B').

## Honest limits

- E2 reads a log refreshed by a foreign append as fresh. That errs live (fail-closed), as the requirement
  accepts.
- The trigger in A1 is a text match. A `subtask_complete` row that quotes `"session_end"` as a value passes it,
  which costs one idempotent `build-state.sh` call. `test-progress-state.sh` case 34d pins that the projector
  still decides by `.event`.
- Under host mode with no gate dir yet (`GATE_ABSENT`), the run's log and seed cannot be located, so a walk-only
  root reads live there.
- The timings were taken with GNU bash 5.3 and BSD grep on one machine. They show relative cost, not a budget.

## Appendix: the two scripts

Both run from the repo root with `bash <script> …`, under `set -u`, in their own `mktemp -d` dir.

`repro.sh`:

```bash
#!/usr/bin/env bash
# repro.sh <scripts dir> — the requirement's Evidence table (A0, A1, A2, B) plus the live-run.lock
# sibling, run against one tree of loomwright/scripts. Prints one line per case.
set -u
SD="$(cd "$1" && pwd)"
W="$(mktemp -d "${TMPDIR:-/tmp}/repro.XXXXXX")"; W="$(cd "$W" && pwd -P)"
HOLD=""
trap '[ -n "$HOLD" ] && kill "$HOLD" 2>/dev/null; rm -rf "$W"' EXIT
st() { sed -nE 's/^- status:[[:space:]]*//p' "$1/.supervisor/state.md"; }
repo() {
  local d="$W/$1"; mkdir -p "$d"
  ( cd "$d" && git init -q . && git config user.email t@e.x && git config user.name t \
      && echo a > a && git add a && git commit -qm init && git branch -M feature/r ) >/dev/null 2>&1
  printf '%s' "$d"
}
alog() { # alog <repo> <sid> — running state.md projected from one owned subtask_complete, then a session_end
  mkdir -p "$1/.supervisor/logs"
  printf '{"event":"subtask_complete","type":"subtask_complete","session_id":"%s","cc_session_id":"cc-own"}\n' "$2" > "$1/.supervisor/logs/$2.jsonl"
  bash "$SD/build-state.sh" "$2" "$1" >/dev/null 2>&1
  printf '{"event":"session_end","type":"session_end","session_id":"%s","status":"completed"}\n' "$2" >> "$1/.supervisor/logs/$2.jsonl"
}
# A0
R="$(repo a0)"; alog "$R" sid-a0
( cd "$R" && bash "$SD/reproject-state-on-terminal.sh" ); rc=$?
echo "A0 control: reproject hook -> rc=$rc status=$(st "$R")"
# A1
R="$(repo a1)"; alog "$R" sid-a1
for i in $(seq 1 21); do printf '{"event":"agent_lifecycle","state":"ended","agent_id":"d%s"}\n' "$i" >> "$R/.supervisor/logs/sid-a1.jsonl"; done
( cd "$R" && bash "$SD/reproject-state-on-terminal.sh" ); rc=$?
echo "A1 21 agent_lifecycle rows after session_end: reproject hook -> rc=$rc status=$(st "$R")"
# A2
R="$(repo a2)"; alog "$R" sid-a2
: > "$R/.supervisor/.state.lock"
( cd "$R" && bash "$SD/reproject-state-on-terminal.sh" ); rc1=$?
s1="$(st "$R")"; rm -f "$R/.supervisor/.state.lock"
out="$(cd "$R" && printf '{"session_id":"cc-own","hook_event_name":"SessionEnd","reason":"logout"}' | bash "$SD/close-stranded-run.sh" 2>&1)"; rc2=$?
ends="$(grep -c '"session_end"' "$R/.supervisor/logs/sid-a2.jsonl")"
echo "A2 hook under a held .state.lock -> rc=$rc1 status=$s1; lock removed; owner SessionEnd close-stranded-run.sh -> rc=$rc2 status=$(st "$R") session_end lines=$ends"
# B
P="$(repo b-pri)"; mkdir -p "$P/.supervisor"
( cd "$P" && git worktree add -q -b feature/dead "$W/b-sib" ) >/dev/null 2>&1
S="$W/b-sib"; mkdir -p "$S/.supervisor/logs"
printf '# State\n\n## Session\n- session_id: plugsess-dead-0001\n- branch: feature/dead\n- status: running\n' > "$S/.supervisor/state.md"
printf '{"event":"session_start","session_id":"plugsess-dead-0001","cc_session_id":"cc-dead"}\n{"event":"subtask_complete","session_id":"plugsess-dead-0001"}\n{"event":"session_end","type":"session_end","session_id":"plugsess-dead-0001","status":"completed"}\n' > "$S/.supervisor/logs/plugsess-dead-0001.jsonl"
CMD='cd "$D" && gh pr create -R octo/other --title t --body b'
PL="$(jq -n -c --arg c "$CMD" --arg w "$P" '{session_id:"cc-1",hook_event_name:"PreToolUse",tool_name:"Bash",cwd:$w,tool_input:{command:$c}}')"
OUT="$(CLAUDE_PROJECT_DIR="$P" bash "$SD/guard-finalize-publish.sh" 2>"$W/err" <<<"$PL")"; rc=$?
echo "B  sibling running, own log ends in session_end, no run.lock; from the primary: $CMD -> rc=$rc stdout=${OUT:+<deny JSON>} stderr=$(cat "$W/err")"
# B + a live run.lock at the sibling
sleep 300 >/dev/null 2>&1 & HOLD=$!
LOOMWRIGHT_HOLDER_PID="$HOLD" bash "$SD/run-lock.sh" acquire --owner supervisor --session-id plugsess-dead-0001 --root "$S" >/dev/null 2>&1
OUT="$(CLAUDE_PROJECT_DIR="$P" bash "$SD/guard-finalize-publish.sh" 2>"$W/err" <<<"$PL")"; rc=$?
echo "B' the same sibling holding a LIVE run.lock (liveness=$(bash "$SD/run-lock.sh" liveness --root "$S")) -> rc=$rc stderr=$(cat "$W/err")"
```

`cost.sh`:

```bash
#!/usr/bin/env bash
# cost.sh <base scripts dir> <head scripts dir> [N] — wall time of reproject-state-on-terminal.sh per call:
# the no-op path (state.md terminal) and the log-scan path (state.md running, no session_end) on a
# small log and a ~14,000-line log. Each figure is the mean of N calls, base and head interleaved.
set -u
BASE="$(cd "$1" && pwd)"; HEAD="$(cd "$2" && pwd)"; N="${3:-50}"
W="$(mktemp -d "${TMPDIR:-/tmp}/cost.XXXXXX")"; W="$(cd "$W" && pwd -P)"
trap 'rm -rf "$W"' EXIT
mk() { # mk <name> <status> <lines>
  local d="$W/$1" i
  mkdir -p "$d/.supervisor/logs"
  ( cd "$d" && git init -q . && git config user.email t@e.x && git config user.name t \
      && echo a > a && git add a && git commit -qm init ) >/dev/null 2>&1
  printf '## Session\n- session_id: sid-cost\n- status: %s\n- phase: EXECUTE\n- branch: main\n' "$2" > "$d/.supervisor/state.md"
  awk -v n="$3" 'BEGIN{for(i=1;i<=n;i++) printf "{\"event\":\"agent_lifecycle\",\"state\":\"ended\",\"agent_id\":\"a%06d\",\"seam\":\"subagent_stop\",\"cc_session_id\":\"0f0e0d0c-0b0a-4908-8706-050403020100\",\"agent_type\":\"loomwright:loomwright:worker\",\"ts\":\"2026-11-30T07:05:13Z\",\"pad\":\"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\"}\n", i}' > "$d/.supervisor/logs/sid-cost.jsonl"
  printf '%s' "$d"
}
NOOP="$(mk noop completed 14000)"; SMALL="$(mk small running 10)"; LARGE="$(mk large running 14000)"
measure() { # measure <scripts dir> <repo> -> mean ms per call
  local sd="$1" r="$2" t0 t1 i
  t0="$(python3 -c 'import time;print(time.time())')"
  for i in $(seq 1 "$N"); do ( cd "$r" && bash "$sd/reproject-state-on-terminal.sh" ) >/dev/null 2>&1; done
  t1="$(python3 -c 'import time;print(time.time())')"
  python3 -c "print('%.1f' % (($t1-$t0)*1000/$N))"
}
echo "log sizes: small $(wc -l < "$SMALL/.supervisor/logs/sid-cost.jsonl" | tr -d ' ') lines; large $(wc -l < "$LARGE/.supervisor/logs/sid-cost.jsonl" | tr -d ' ') lines, $(wc -c < "$LARGE/.supervisor/logs/sid-cost.jsonl" | tr -d ' ') bytes"
for c in "no-op (state.md terminal, 14,000-line log)|$NOOP" "log scan, small log|$SMALL" "log scan, ~14,000-line log|$LARGE"; do
  label="${c%%|*}"; r="${c#*|}"
  b1="$(measure "$BASE" "$r")"; h1="$(measure "$HEAD" "$r")"; b2="$(measure "$BASE" "$r")"; h2="$(measure "$HEAD" "$r")"
  echo "$label: base ${b1} / ${b2} ms, head ${h1} / ${h2} ms (mean of $N calls, two interleaved rounds)"
done
echo "status after all calls: noop=$(sed -nE 's/^- status:[[:space:]]*//p' "$NOOP/.supervisor/state.md") small=$(sed -nE 's/^- status:[[:space:]]*//p' "$SMALL/.supervisor/state.md") large=$(sed -nE 's/^- status:[[:space:]]*//p' "$LARGE/.supervisor/state.md")"
```
