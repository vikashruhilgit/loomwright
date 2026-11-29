# Evidence: every first-worktree caller uses the run root

Change: the scripts that picked "their" checkout from the first entry of `git worktree list --porcelain` now
take it from `run-root.sh` — the state location from `lw_run_root`, repo identity from `lw_repo_main` — and
`test-run-root.sh` leg 18 pins `run-root.sh` as the only first-entry reader under `loomwright/scripts/`.
Recorded 2026-11-29 on macOS (Darwin 25.6.0, git 2.55.0) by the Supervisor's worker, on branch
`feature/every-first-worktree-caller-run-root` over base `bc26493` (the replayed scripts are those of
`75163d5`, the merge of subtasks 1–3).

Nothing in the fenced output blocks is hand-written or hand-edited. The replay script rewrites three paths in
its own output: the `mktemp -d` scratch directory reads `<T>`, and the two script directories read
`<base … scripts>` and `<this branch's scripts>`. The scratch directory was outside the repo and was removed at the end of the run.
`HOME`, the git config (`GIT_CONFIG_NOSYSTEM=1`) and the git identity were sandboxed, and
`LOOMWRIGHT_HOST_MODE` was unset.

## Validation 2: `meta-entry` in a linked worktree

The scratch world has a local bare `origin` whose `main` carries a branch-mode `.gitignore` block
(`setup-memory.sh apply --branch-mode loomwright-meta`) and whose `loomwright-meta` branch carries one paused
run file, `.supervisor/automate/automate-2026-11-29-000002.md` (pushed from a second clone with
`meta-sync.sh push`). `primary` is a clone of `origin`; `yellowtail` is a linked worktree of it, named after
the 2026-11-28 incident's worktree. `automate-helpers.sh meta-entry` then runs in `yellowtail` with no
`--root`: once with the base commit's scripts (`git archive bc26493 loomwright/scripts`), once with this
branch's. Each run gets a fresh world built the same way. `.supervisor/` is gitignored, so plain
`git status --porcelain` is empty in every state; the `--ignored` form, the file list under `.supervisor/`
and the checkout's own `<gitdir>/meta-base` (the pull's base marker) show where the pull landed.

The replay script, as run except that its comments are shortened:

```bash
#!/usr/bin/env bash
# usage: replay.sh <checkout> <base sha>
set -u
W="$1"; BASE="$2"
T="$(mktemp -d)"; T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@test.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@test.invalid
unset GIT_DIR GIT_WORK_TREE LOOMWRIGHT_HOST_MODE
mkdir -p "$HOME" "$T/base"
git -C "$W" archive "$BASE" loomwright/scripts | tar -x -C "$T/base"
FIXED="$W/loomwright/scripts"; BASESC="$T/base/loomwright/scripts"
RUN=".supervisor/automate/automate-2026-11-29-000002.md"
world() { # bare origin with main + loomwright-meta (one paused run file), clone `primary`, linked worktree `yellowtail`
  local w="$1"; mkdir -p "$w"
  git init -q --bare "$w/origin.git"; git --git-dir="$w/origin.git" symbolic-ref HEAD refs/heads/main
  git init -q "$w/seed"
  ( cd "$w/seed" && git symbolic-ref HEAD refs/heads/main && printf '.supervisor/\n' > .gitignore \
    && bash "$FIXED/setup-memory.sh" --root "$w/seed" apply --branch-mode loomwright-meta && rm -f .gitignore.backup.* \
    && echo code > app.txt && git add .gitignore app.txt && git commit -qm code \
    && git remote add origin "$w/origin.git" && git push -q origin main \
    && bash "$FIXED/meta-sync.sh" init --root "$w/seed" ) >/dev/null 2>&1
  git clone -q "$w/origin.git" "$w/other" >/dev/null 2>&1
  mkdir -p "$w/other/.supervisor/automate"
  printf '# Automate Run: automate-2026-11-29-000002\n\n## Status: paused\n' > "$w/other/$RUN"
  bash "$FIXED/meta-sync.sh" push --root "$w/other" --branch loomwright-meta >/dev/null 2>&1
  git clone -q "$w/origin.git" "$w/primary" >/dev/null 2>&1
  git -C "$w/primary" worktree add -q -b yellowtail "$w/yellowtail" >/dev/null 2>&1
}
snap() { # git status (plain and --ignored), managed files and meta-base, both checkouts
  local w="$1" c gd
  for c in primary yellowtail; do
    gd="$(git -C "$w/$c" rev-parse --absolute-git-dir)"
    echo "[$c] git status --porcelain"
    git -C "$w/$c" status --porcelain | sed 's/^/  /'
    echo "[$c] git status --porcelain --ignored"
    git -C "$w/$c" status --porcelain --ignored | sed 's/^/  /'
    echo "[$c] files under .supervisor/"
    ( cd "$w/$c" && find .supervisor -type f 2>/dev/null | LC_ALL=C sort | sed 's/^/  /' )
    echo "[$c] <gitdir>/meta-base: $([ -f "$gd/meta-base" ] && echo present || echo absent)"
  done
}
replay() { # replay <label> <scripts dir>
  local w="$T/$1"
  world "$w"
  echo "### $1 — scripts: $2"
  echo "--- before"
  snap "$w" | sed "s|$T|<T>|g"
  echo "--- \$ cd <T>/$1/yellowtail && bash <scripts>/automate-helpers.sh meta-entry"
  ( cd "$w/yellowtail" && bash "$2/automate-helpers.sh" meta-entry 2>&1 ); echo "exit=$?"
  echo "--- after"
  snap "$w" | sed "s|$T|<T>|g"
  echo
}
echo "git worktree list --porcelain (first entry = the primary), from the linked worktree:"
world "$T/probe"; ( cd "$T/probe/yellowtail" && git worktree list --porcelain | sed -n 's/^worktree //p' | sed "s|$T|<T>|g;s/^/  /" ); echo
replay before-base "$BASESC" | sed "s|$BASESC|<base $BASE scripts>|g"
replay after-fix "$FIXED" | sed "s|$FIXED|<this branch's scripts>|g"
```

Its output (`bash replay.sh <checkout> bc264937cdc7ed4073505e79156270ce345846a2`, exit 0):

```text
git worktree list --porcelain (first entry = the primary), from the linked worktree:
  <T>/probe/primary
  <T>/probe/yellowtail

### before-base — scripts: <base bc264937cdc7ed4073505e79156270ce345846a2 scripts>
--- before
[primary] git status --porcelain
[primary] git status --porcelain --ignored
[primary] files under .supervisor/
[primary] <gitdir>/meta-base: absent
[yellowtail] git status --porcelain
[yellowtail] git status --porcelain --ignored
[yellowtail] files under .supervisor/
[yellowtail] <gitdir>/meta-base: absent
--- $ cd <T>/before-base/yellowtail && bash <scripts>/automate-helpers.sh meta-entry
meta-entry: pulled loomwright-meta
exit=0
--- after
[primary] git status --porcelain
[primary] git status --porcelain --ignored
  !! .supervisor/
[primary] files under .supervisor/
  .supervisor/automate/automate-2026-11-29-000002.md
[primary] <gitdir>/meta-base: present
[yellowtail] git status --porcelain
[yellowtail] git status --porcelain --ignored
[yellowtail] files under .supervisor/
[yellowtail] <gitdir>/meta-base: absent

### after-fix — scripts: <this branch's scripts>
--- before
[primary] git status --porcelain
[primary] git status --porcelain --ignored
[primary] files under .supervisor/
[primary] <gitdir>/meta-base: absent
[yellowtail] git status --porcelain
[yellowtail] git status --porcelain --ignored
[yellowtail] files under .supervisor/
[yellowtail] <gitdir>/meta-base: absent
--- $ cd <T>/after-fix/yellowtail && bash <scripts>/automate-helpers.sh meta-entry
meta-entry: pulled loomwright-meta
exit=0
--- after
[primary] git status --porcelain
[primary] git status --porcelain --ignored
[primary] files under .supervisor/
[primary] <gitdir>/meta-base: absent
[yellowtail] git status --porcelain
[yellowtail] git status --porcelain --ignored
  !! .supervisor/
[yellowtail] files under .supervisor/
  .supervisor/automate/automate-2026-11-29-000002.md
[yellowtail] <gitdir>/meta-base: present
```

With the base scripts the incident reproduces: run in `yellowtail`, `meta-entry` pulled the run file and wrote
`meta-base` into `primary`, and `yellowtail` stayed empty. With this branch's scripts the same command wrote the
run file and `meta-base` into `yellowtail`, and `primary` is unchanged from its before state (no
`.supervisor/`, no `meta-base`). Both runs print the same one verdict line and exit 0. The primary-checkout
twin (`meta-entry` run in `primary` still pulls into `primary`) is test leg BM9 in
`loomwright/scripts/test-automate-helpers.d/12-meta.sh`, not part of this replay.

Verdict: PASS for Validation 2

## AC5: the static pin

`loomwright/scripts/test-run-root.sh` leg 18 scans every regular file under `loomwright/scripts/` except a
`test-*` file or directory and `fixtures/`, skips comment-only lines, and matches the two first-entry forms
AC5 names: `1s/^worktree //p`, and `worktree list --porcelain` piped to `head`. Its mutation controls run on a
scratch copy of the scanned tree. Leg 18's output from `bash loomwright/scripts/test-run-root.sh` (whole suite
exit 0):

```text
== 18. AC5: run-root.sh is the only first-entry reader under loomwright/scripts/ ==
  ok: the only first-entry read under loomwright/scripts/ is run-root.sh's one line
  ok: PREMISE: the scanner sees run-root.sh's lw_repo_main read (the leg can see a read at all)
  ok: PREMISE: the scratch copy scans like the tree
  ok: mutation (meta-sync.sh resolve-root re-reads the first entry: red, names meta-sync.sh)
  ok: mutation (the piped-to-head form in meta-sync.sh: red)
  ok: mutation (_meta_root re-reads the first entry (a .d part is scanned): red)
  ok: mutation (_nd_main= restored as a first-entry read: red)
  ok: mutation (_st_main= restored as a first-entry read: red)
  ok: mutation (wta_state_dir's main= restored as a first-entry read: red)
  ok: mutation (_sr_main= restored as a first-entry read: red)
  ok: mutation (the same read on a comment-only line: still green)
  ok: exclusions: a read in test-*, a test-*.d part or fixtures/ keeps it green
```

The leg was also checked from outside. In a `mktemp -d` copy of `loomwright/`, the base commit's
`main_root="$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')"` line inserted into
`meta-sync.sh` made the suite exit 1, with the leg's first assertion reading
`expected='run-root.sh=1' actual='meta-sync.sh=1 run-root.sh=1'`. The same was done, one copy each, with the
base commit's own first-entry line for `_nd_main=` (`notify-desktop.sh`), `_st_main=` (`send-telemetry.sh`),
`main=` (`worktree-audit.sh`'s `wta_state_dir`) and `_sr_main=` (`session-resume.sh`). Each made the suite exit
1, and the leg named the restored file. These four swaps cannot change behaviour (host-mode `lw_state_dir`
returns `$LOOMWRIGHT_HOST_STATE_DIR` whatever root it is given), so leg 18 is their pin.

Known limit: other ways of reading the first entry (`awk 'NR==1'`, `sed -n 1p`) are not matched. The leg pins
the two forms the base commit used.

## AC2: Touches scripts that already resolve their own checkout

Each row quotes the line that decides the script's checkout, read at `75163d5`. None of these scripts changes.

| Script | Deciding line | Why it is correct | Verdict |
|---|---|---|---|
| `loomwright/scripts/automate-trail.d/closeout.sh` | `( cd "$dir" 2>/dev/null && bash "$HERE/run-lock.sh" "$@" )` (in `_run_lock_in`) | Every lock call runs `run-lock.sh` inside the run file's own checkout with no `--root`, so the lock follows that checkout's run root. Its worktree scan's awk `n>1` skips only the first entry, the primary, which git cannot remove; it still reads every other entry. | already run-root-correct — no change |
| `loomwright/scripts/automate-lanes.d/park-leaks.sh` | `primary="$(cd "$(dirname "$table")/../.." && pwd -P)"` (in `automate-lanes.d/status.sh`; `LP_PRIMARY="$(cd "$d/../.." && pwd -P)"` in `status-read.sh` for the snapshot path) | `lanes_leaks`'s `<primary>` argument is derived from the lane table's own path, so it is the checkout that holds the run, primary or linked. | already run-root-correct — no change |
| `loomwright/scripts/migrate-branch-mode.sh` | `[ -n "$ROOT" ] \|\| ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" \|\| true` | An explicit `--root` wins; otherwise the checkout it runs in. | already run-root-correct — no change |
| `loomwright/scripts/propose-domain.sh` | `ROOT="$(pwd)"` | The directory it runs in. | already run-root-correct — no change |
| `loomwright/scripts/prove-rule-check.sh` | `TOP="$(git rev-parse --show-toplevel 2>/dev/null)" \|\| TOP=""` | The checkout it runs in. | already run-root-correct — no change |

## Named follow-ups (not changed here)

- `loomwright/hooks/hooks.json`'s `StopFailure` leaf still reads the first entry inline for its host-mode
  `failures.log`: `r=$(git worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')`. It is outside
  `loomwright/scripts/`, so leg 18 does not scan it. Its value feeds only `lw_state_dir`, which in host mode
  returns `$LOOMWRIGHT_HOST_STATE_DIR` whatever root it is given, so the log lands in the same directory either
  way. Moving it onto `lw_run_root` is a follow-up.
- `loomwright/skills/automate-loop/helpers.md`'s `sweep` row still names only `<primary>-lanes/` as the lane
  location. `sweep.sh` now also classifies a lane under the run root's `-lanes/` folder and reads the run
  root's `worktrees.log` beside the primary's.
