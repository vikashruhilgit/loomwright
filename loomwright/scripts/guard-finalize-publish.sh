#!/usr/bin/env bash
# guard-finalize-publish.sh — FINALIZE point 5 by mechanism (automate-followups/33, Part B).
#
# Two modes, one file (so the marker format has exactly one writer and one reader):
#
#   guard-finalize-publish.sh                      PreToolUse[Bash] fail-CLOSED deny gate. Its
#                                                  hooks.json leaf carries NO `|| true` (CLAUDE.md
#                                                  §"Plugin Hooks"; the second fail-CLOSED command
#                                                  hook after guard-test-integrity.sh).
#   guard-finalize-publish.sh write-marker [--skip-children-check] [--if-live] [--expect-id <id>]...
#                                                  The ONLY writer of the finalize-gate marker.
#                                                  Flags in any order; an unknown one refuses
#                                                  (`bad_args`). `--if-live`: with no live run at
#                                                  the session's run root it prints
#                                                  {"status":"not_live",…} and exits 0, writing
#                                                  nothing (the guard asks no marker there); a
#                                                  live run gets exactly the checks below. For a
#                                                  caller that pushes whether or not a run is live
#                                                  (/automate's push retry).
#
# WHY: FINALIZE point 5 (the children-settled check) was a numbered prose step, and a lane ran it
# AFTER pushing and opening its PR — nothing refused that. Now a Supervisor run cannot `git push` /
# `gh pr create` until this script itself has run check-children-settled.sh for the current plugin
# session and HEAD. The marker is written by a script that runs the check, never by prose and never
# by a hand `Write` (which would let the same agent forge it). HONEST LIMIT: that last rule is a
# convention, not enforced — no hook denies a `Write`, `Edit` or Bash redirect to the marker path
# (the hooks.json `Write|Edit` leaf is guard-test-integrity.sh, which does not look at it), so an
# agent that writes the marker by hand gets past this gate.
#
# MARKER: `.supervisor/logs/<plugin_session_id>.finalize-gate` — keyed by the PLUGIN session id (the
# `## Session` block's `- session_id:` in `.supervisor/state.md`), never the Claude Code UUID:
#   {"children_check":"settled"|"no_identity_rows"|"skipped","children_status":"<join status>","head_sha":"<sha>","ts":"<utc>"}
#   plus `"ignored_worker_result_labels":[...]` only when a `## Worker Results` heading carried a
#   label instead of an agent id (resolve_worker_result_ids, #717) — a refusal carries it too.
# write-marker removes any stale marker FIRST, then writes one ONLY when check-children-settled.sh
# --all reads `settled` or `no_identity_rows` (recorded VERBATIM — nothing to check is a pass, never
# evidence of settlement), or when `--skip-children-check` is given (recorded as `skipped`). It
# refuses (`session_log_missing`) when the session log is absent or unreadable: the check reports
# that as `no_identity_rows` for its own fail-SAFE callers, and a gate must not consume it as a pass.
# One exception, decided after the check runs: a lane checkout whose check READ the lane's other logs
# (its output's `lane_logs` > 0 — check-children-settled.sh "THE LANE'S LOGS") is judged on the check's
# own verdict, so a resumed lane whose rows are all in those logs is not refused for the missing one.
# EXPECTED IDS (agnostic-phase1/02): the check is run with one `--expect-id` per worker id this run
# recorded — the `### {worker-id} ({subtask-id})` headings and `agent_id:` / `worker_id:` keys under
# state.md's `## Worker Results` (read_worker_result_ids) plus any explicit `--expect-id <id>`
# argument — so a recorded worker with no terminal row refuses `children_unsettled` even when its
# agent_identity row never landed, instead of recording `no_identity_rows`. A recorded token that is
# a LABEL, not an id (`### worker-1`), is dropped when the log's identity rows already record the
# spawns (resolve_worker_result_ids) — never expected, so it cannot refuse a settled run. A `## Worker Results`
# section with content but no readable id (a table, prose) refuses `worker_results_unparsed` (fail
# CLOSED; `--skip-children-check` is the escape). No section / an empty one and no argument ⇒ the
# check runs exactly as before.
# Any other outcome (unsettled / unverifiable / no active session / no HEAD) writes nothing and
# exits 1. HEAD moving after the marker invalidates it: re-run write-marker before every publish
# (Phase 4.5 heal pushes included) — it re-checks the children each time.
#
# WHERE (run-root.sh, sourced — the one run-root rule every writer uses): `.supervisor/` is read from
# a RUN ROOT. SESSION_ROOT = `lw_run_root "$PROJ"`, PROJ being the session dir (in a hook, the payload's
# `.cwd` when it is in the same repo as CLAUDE_PROJECT_DIR — run-root.sh's lw_session_dir): its own checkout (primary or linked),
# or, for a worker / review-drain worktree, the run root it was linked to at creation (`run-root.sh
# mark`). A link naming a checkout that no longer exists denies every publish `guard_unavailable:
# run_root_link_dangling` and write-marker refuses `run_root_link_dangling`; a project dir outside any
# repo falls back to the project dir itself. run-root.sh missing denies every publish
# `guard_unavailable: run-root.sh missing` and write-marker refuses `helper_missing`. The guard checks
# EVERY run root a publish touches (CHECK_ROOTS): SESSION_ROOT, the run root of each KNOWN publish dir
# inside a checkout, and — when any publish dir is UNKNOWN — every run root in the repo
# (`lw_repo_run_roots`, the FULL `git worktree list`, never its first entry; cannot list => deny). Each
# root that holds a live run gets steps (iv-b)-(vi) with that root's state, logs and marker, so an
# unknown target is in scope of EVERY live run in the repo (except a walk-only root that reads STALE,
# below), and a known target never reads the repo's first listed worktree. HEAD and the current branch are read from the checkout each publish
# RUNS IN — the payload's `cwd` moved by any `cd` / `git -C` before it (step (iv)'s walk), never just
# the session's project dir: a session in the main checkout that runs `cd <other-worktree> && git push`
# publishes that worktree's branch, not the run's. write-marker still records the project dir's HEAD.
#
# STALE WALK-ONLY ROOTS (#1048): a run root reached ONLY by the repo-wide walk — another worktree's
# root that `repo_gated` reads, or that `add_unknown_roots` adds for an unknown target and that was not
# already the session's root or a known target's — whose state.md reads running|checkpoint counts as a
# live run only with corroboration. It is STALE (passed: not a live run) iff ALL of:
#   (1) no pending `/automate` spawn at that root (root_spawn_pending, unchanged);
#   (2) `run-lock.sh liveness --root <R>` prints `unknown` or `dead` — except that a held lock whose
#       `status` stderr carries run-lock's own `run_lock_degraded: pid_source=ppid ttl_only=<N>s` line
#       and whose `age=<s>` is below <N> (a TTL-only lock inside its lease) counts as alive;
#   (3) a positive end signal: E1 — in the root's own `<sid>.jsonl` the last of {session_end,
#       subtask_complete} is `session_end` (build-state.sh's LAST_RELEVANT_EVENT jq filter, `.event`
#       only, never a text match); or E2 — the newest of {the max `ts` of any log line, the `.owner`
#       seed's `started_at`, the state.md mtime, the log mtime} is older than
#       LOOMWRIGHT_STALE_RUN_SECONDS (default 86400; a non-integer override, or one below the guard's
#       floor E2_FLOOR_SECONDS, reads as the default — so no value can make a quiet live run stale
#       sooner than the floor; the projector's own reading of the variable is unchanged).
# CAN'T TELL => LIVE (the deny is unchanged): run-lock.sh missing, a non-zero exit or any other output,
# `liveness` `alive` or a `liveness` that changes across the `status` read, a held non-degraded lock
# whose meta is empty, missing or unreadable (`liveness` `unknown`, `status` `LOCKED` with an empty
# `pid=` or a non-numeric `age=`), jq missing or E1's jq exiting non-zero, an unreadable log, a seed or
# timestamp that does not parse as strict `YYYY-MM-DDTHH:MM:SSZ`, an mtime `find` cannot read, host
# mode unresolved or with no gate dir. The rule is armed only once the command has been parsed
# (STALE_ARMED, after PUB_DIRS is final): step (iii)'s jq-missing / payload-unparseable read keeps
# every sibling at face value. Unchanged and read
# at face value: the session's own run root and the run root of every KNOWN publish target (inside
# repo_gated too). Each STALE root prints exactly one stderr line per invocation,
# `finalize_publish_guard: stale run at <root> (<signal>) not gating` (`session_end last` /
# `inactive over <N>s`); the allow is still exit 0 with empty stdout. No opt-out: no env var, flag or
# config key disables the deny. The guard never writes state.md; the escape for a run's own checkout
# stays `write-marker` / close-stranded-run.sh.
#
# HOST MODE (`LOOMWRIGHT_HOST_MODE=1`, host-mode.sh — sourced, the one resolver): the marker and the
# session log (+ its `.owner`) live in the gate dir's logs/ (host-mode.sh), never the repo; state.md is
# READ via `lw_state_md_read`. The run is LIVE on the UNION (read_live_session): the repo state.md
# (the agent-written seed) OR the gate-dir copy reads running|checkpoint; the session id and branch
# come from the copy that reads live (lw_state_md_read's file when both do). A missing or stale
# gate-dir copy never makes the gate allow. One exception (read_live_session's FINISHED RUN, run_ended): a
# gate copy that names the repo seed's own session id and reads completed|completed_with_escalation|failed
# ENDS the run when that run's gate log ends in a timestamped session_end, the repo seed was last written
# before it (Context-Keeper re-writes it on a resume), no `/automate` run spawn is pending and no live
# `supervisor:`/`autonomous:` run-lock holder exists — the repo seed, which nothing closes under host mode,
# is then not read. Anything it cannot read stays LIVE.
# Off: the paths above, unchanged. host-mode.sh failing
# to load with the switch ON denies every publish (`guard_unavailable`) and write-marker refuses
# `helper_missing` — the marker dir is unknowable;
# likewise an unresolvable gate dir (an unsafe/unwritable per-user D1 root, host-mode.sh header)
# denies every publish and write-marker refuses `gate_dir_unresolvable` (and, for a dangling
# run-root link, `run_root_link_dangling` — WHERE above). PRESENCE GATE: the guard
# path resolves through `lw_gate_state_dir_existing` (never creates); only write-marker, a gate
# writer, may create the per-user D1 root. An ABSENT gate dir has no marker, so a live repo seed is
# denied exactly as with an empty gate dir, and a non-live one is allowed at (ii).
#
# GUARD EVALUATION ORDER (cheap-first; no jq and no fork on the inert path):
#   (i)   raw payload contains neither `push` nor `create`         -> allow
#   (ii)  no `.supervisor/state.md`, no session_id, or status not running|checkpoint
#         (canonical `- status:` or bold `- **status:**`), AND no `/automate` run spawn pending
#         (a `.supervisor/automate/*.next-step.json` waiting on run-result, #937) — at SESSION_ROOT
#         and, when the project dir is a checkout, at every other run root of its repo
#         (`lw_repo_run_roots`; the list failing reads as gated — read only once (iv) found a
#         publish, or at (iii), so a non-publish never lists the worktrees)
#                                                                  -> UNGATED: the FINALIZE gates
#         below are off, but the walk still runs for (iv-a), then allows. (Before (iv-a) this step
#         allowed outright.)
#   (iii) jq missing / payload unparseable                         -> deny guard_unavailable
#         (UNGATED: no such deny — the (iv-a) permission-file check runs on the project dir, with
#         --pending read from the raw payload, then allows; the checker needs no jq)
#   (iv)  no `git push` / `gh pr create` simple command anywhere in the command string -> allow.
#         Backslash-newlines are removed; segments are cut QUOTE-AWARE (scan_cmd), only OUTSIDE quotes,
#         on && || ; | & ( ) and newlines (so `$(…)`, subshells, `cmd&` cut) — quoted text is an
#         argument, never a cut and never a `cd` — and NOT on the `&` of a redirection operator (`2>&1`,
#         `>&2`, `<&3`, `&>f`, `&>>f`, `>&-`), so `git 2>&1 push` stays one command. A construct that
#         runs code inside or around quotes (cmd_has_publish's header: `"$(…)"`, a quoted `$(` / `<(` /
#         `>(` or `() {` bash may evaluate later (`declare -a 'a[$(…)]=1'`), a backtick, `\(`,
#         `$'…'`, a complex `${…}`, an unterminated quote, a marker byte, a `#` right after `)` or a
#         redirect or anywhere but top level, a shell / source / eval reading stdin, a pipe, an fd
#         or a substitution's output, an eval / -c / alias / trap string the outer shell expands) falls back to the old quote-blind split AND makes the
#         target unknown; an unquoted `<<` here-doc falls back with the old rules; words are read
#         quote-aware (`"git"`, `-C "my dir"`, `X="a b"`) and unquoted redirections are dropped
#         whole, operator + fd + target, spaced or glued (`git >/dev/null push`, `git push>log`);
#         then skipped: VAR=x assignments, shell keywords (if/then/do/!/{),
#         wrapper words env/time/nohup/exec/sudo/doas/xargs/nice/timeout/command/builtin and their
#         options; the program's basename is matched (`/usr/bin/git`); git/gh GLOBAL options before
#         the subcommand are walked (`git --no-pager push`, `gh -R o/r pr create`); `bash|sh|zsh|dash|
#         ksh -c <string>` and `eval <words>` are unwrapped (nesting depth <= 3); an `alias` value, a
#         `trap` string and a `mapfile` / `readarray` / `compgen` / `complete` argument are code too,
#         unwrapped with the directory unknown.
#         The walk also records the directory each publish runs in (payload `cwd`, then `cd` /
#         `pushd` / `git -C`; `( … )` restores it; anything it cannot resolve is unknown = in scope).
#   (iv-a) permission files — EVERY publish, gated or not, every session: check-permission-files.sh
#         outgoing on each publish's checkout -> deny when an outgoing commit or the index adds
#         `.claude/settings.local.json` or a `.claude/settings.json` holding a secret shape (and, when
#         the same command also commits, the files on disk); checker missing / exit 3 -> deny
#         guard_unavailable. No opt-out. Then UNGATED -> allow.
#   Steps (iv-b)-(vi) run once per run root in CHECK_ROOTS (WHERE above), in order; every root
#   passing -> allow.
#   (iv-b) run-spawn gate (#937): a pending `/autonomous run` spawn -> every publish in its run's
#         checkout is denied `automate_run_unrun` unless a session other than the spawn's floor names
#         the publish's branch (the spawn's own Supervisor); then no live run at this root -> next root
#   (v)   session join (below): names which session is publishing, for the deny reason only
#   (vi)  scope: every publish runs outside this root's run — not a git checkout, a checkout whose run
#         root is another one (another repo, another worktree's own run), a DETACHED linked worktree
#         (the review-drain sibling), or a branch other than state.md's `- branch:` -> next root. An
#         unknown target is always in scope. Otherwise              -> deny unless this root's
#         marker exists, names children_check settled|no_identity_rows|skipped, and its head_sha
#         equals the HEAD of every in-scope checkout.
#
# KNOWN LIMITS (allowed, not detected — the guard is a tripwire for the documented publish steps,
# not a sandbox): a publish behind a variable or alias (`$G push`, `g=git; $g push`, a git alias such
# as `git -c alias.p=push p`, a shell function); a script file (`bash publish.sh`, `make release`);
# other wrappers (`ssh host git push`, `watch`, `parallel`, `caffeinate`, `script`, `env -S "…"`);
# nesting deeper than 3; other publish channels (`gh api …/pulls -X POST`, `git send-pack`, `curl` to
# the API, `hub`); a push from a detached linked worktree; a redirection whose target is itself a
# command substitution (`git >"$(…)" push` is cut at `(`); a refspec naming the run's branch from
# another checkout (`git push origin HEAD:<run-branch>` is scoped by the checkout, not the refspec);
# a `cd` in a pipeline element or behind a background `&` is read as if it leaked (it does not); a
# command string handed to a program other than `bash`/`sh`/`zsh`/`dash`/`ksh -c` or `eval` (`watch`,
# `su -c`, `script -c`, `flock -c`, `ssh`, `find -exec sh -c '…'`, `busybox sh -c`, a
# shell other than those five such as `fish` / `mksh` / `tcsh`) is read as text, like any quoted
# argument (a shell reached on stdin, a pipe, an fd or a substitution — `… | sh`, `bash <<<"…"`,
# `xargs … sh -c`, `source <( … )`, `eval $( … )` — is NOT in this limit: it falls back, so a publish
# spelled inside the substitution is found); code a program prints at run time (`eval $(echo git push)`,
# `source <(echo git push)`) — the guard reads the substitution, never its output; a
# command holding an unquoted `<<` here-doc keeps the old quote-blind reading as a whole, so a quoted
# separator plus `cd` anywhere in it can still move the judged directory (a `<<<` here-string is not
# affected). Quoted text is text: `git commit -m "a && git push"` is not a publish — unless it holds a
# code opener (`$(`, `<(`, `>(`, `() {`), which bash may evaluate later: that falls back.
#
# WHICH PUBLISHES ARE GATED (decision): every push that runs in the run's feature-branch checkout
# while `## Session` is running|checkpoint, WHICHEVER Claude Code session issues it (the owner, its
# subagents and workers, or any other session). A publish from another worktree or checkout, or on
# another branch, is allowed for every session (step (vi)). That covers FINALIZE's push + `gh pr create` AND each Phase 4.5 heal push
# (self-heal-advisory runs write-marker before each one). Inline drains — `/automate`'s owned
# `/review-pr --until-mergeable` drain, its fix-now re-drain, `/autonomous` EVALUATE's review-heal —
# share the Claude Code session but run only after the inner Supervisor's `session_end` made the
# status terminal, so the guard is inert for them by design (their own children never touch the
# finished run's log). If `session_end` never landed (a crashed run), a drain push on the run's
# branch IS gated: run write-marker, or close the stranded run (close-stranded-run.sh).
#
# SESSION JOIN (B2, 2026-11-12): the plugin session id comes from `.supervisor/state.md`; the run's
# owner is the run-creation seed `.supervisor/logs/<id>.owner` (seed-run-owner.sh) first, then the
# log's first line by loom_log_owner (loom-log-owner.sh — the SAME rule emit-lifecycle.sh uses,
# sourced, never restated). The join only names the publishing session in the deny reason ("this
# session", "owner unknown", "another session"); it never decides. DECISION (owner, 2026-11-12):
# a publish that runs in the run's checkout on the run's branch is gated for EVERY session — a
# resumed `/supervisor --continue` in a new Claude Code session, and a human pushing the run's branch
# from another tab, are refused too; the escape is `write-marker --skip-children-check`, which
# records the skip. What changed is scope (step (vi)): before, the branch was read from the
# session's project dir, so a session whose cwd was the run's checkout but whose push ran in its own
# worktree (`cd <wt> && git push`) was judged on the run's branch and denied.
#
# DENY MECHANICS: exit 2 AND `hookSpecificOutput.permissionDecision: "deny"` JSON on stdout, one
# stderr line — exactly guard-test-integrity.sh's shape. bash 3.2 / BSD userland safe.
#
# Co-located static suite: test-guard-finalize-publish.sh.
set -u

HERE="${BASH_SOURCE[0]%/*}"
[ "$HERE" = "${BASH_SOURCE[0]}" ] && HERE="."
PROJ="${CLAUDE_PROJECT_DIR:-$PWD}"
REASON_FIRST="run FINALIZE point 5 first"
NL='
'

# The shared rules (log ownership; the run-root rule) — sourced, never restated.
HELPER_OK=0
# shellcheck source=loom-log-owner.sh
. "$HERE/loom-log-owner.sh" 2>/dev/null && HELPER_OK=1
# RR_OK says run-root.sh loaded (lw_run_root / lw_repo_run_roots, header WHERE).
RR_OK=0
# shellcheck source=run-root.sh
. "$HERE/run-root.sh" 2>/dev/null && RR_OK=1
# Host mode (header): HOST_ON is the switch; HOST_HELPER_OK says the resolver loaded.
HOST_HELPER_OK=0; HOST_ON=0
# shellcheck source=host-mode.sh
. "$HERE/host-mode.sh" 2>/dev/null && HOST_HELPER_OK=1
if [ "$HOST_HELPER_OK" = 1 ]; then lw_host_mode && HOST_ON=1
elif [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then HOST_ON=1; fi

# ---- shared: where `.supervisor/` lives -----------------------------------------------------------
# A RUN ROOT (header WHERE), resolved by run-root.sh's lw_run_root — the same place build-state.sh and
# the emitters write it. SESSION_ROOT / SESSION_RC: lw_run_root of the project dir, computed once
# (session_root): 0 = a checkout's run root, 3 = a dangling worker-worktree link, 1 = not a repo
# (or run-root.sh missing). 1 and 3 fall back to the project dir here; a 3 forces the guard on at
# step (ii) and denies every publish after publish detection, and write-marker refuses it first.
ROOT=""; STATE_MD=""; LOG_DIR=""; REPO_STATE_MD=""; GATE_STATE_MD=""; GATE_UNRESOLVED=0; GATE_ABSENT=0
SESSION_ROOT=""; SESSION_RC=""
session_root() {
  [ -n "$SESSION_RC" ] && return 0
  SESSION_RC=1
  [ "$RR_OK" = 1 ] || return 0
  SESSION_ROOT="$(lw_run_root "$PROJ" 2>/dev/null)"; SESSION_RC=$?
  [ "$SESSION_RC" != 0 ] || [ -n "$SESSION_ROOT" ] || SESSION_RC=1
  return 0
}
# resolve_root [create] [root] — `create` only from write-marker (a gate WRITER: lw_gate_state_dir may
# create the per-user D1 root); the guard path passes nothing and resolves through the non-creating
# lw_gate_state_dir_existing, where an ABSENT gate dir (no run has created gate state yet) leaves
# GATE_ABSENT=1: no marker can exist, so a live repo seed is still denied (never allowed). <root>
# names the run root to read (the guard's per-root loop); without it, SESSION_ROOT.
resolve_root() {
  local _rc=0
  ROOT="${2:-}"; GATE_UNRESOLVED=0; GATE_ABSENT=0
  if [ -z "$ROOT" ]; then
    session_root
    [ "$SESSION_RC" = 0 ] && ROOT="$SESSION_ROOT"
  fi
  [ -n "$ROOT" ] || ROOT="$PROJ"
  STATE_MD="$ROOT/.supervisor/state.md"
  LOG_DIR="$ROOT/.supervisor/logs"
  REPO_STATE_MD="$STATE_MD"; GATE_STATE_MD="$STATE_MD"
  # host mode only: the writers' own resolver (host-mode.sh). Off it would reprint the two paths
  # above, so it is skipped — no forks on the cheap-first guard path.
  if [ "$HOST_HELPER_OK" = 1 ] && [ "$HOST_ON" = 1 ]; then
    if [ "${1:-}" = create ]; then
      LOG_DIR="$(lw_gate_state_dir "$ROOT")" || _rc=$?
    else
      LOG_DIR="$(lw_gate_state_dir_existing "$ROOT")" || _rc=$?
    fi
    if [ "$_rc" = 0 ]; then
      LOG_DIR="$LOG_DIR/logs"; GATE_STATE_MD="${LOG_DIR%/logs}/state.md"
      STATE_MD="$(lw_state_md_read "$ROOT")"
    elif [ "$_rc" = 2 ]; then
      # no gate dir yet: only the repo seed can say "live"; there is no marker and no session log
      LOG_DIR=""; GATE_ABSENT=1; STATE_MD="$REPO_STATE_MD"
    else
      # host mode only: unsafe/unwritable per-user D1 root — the marker dir is unknowable
      LOG_DIR=""; GATE_UNRESOLVED=1
    fi
  fi
}

# ---- shared: the `## Session` block of state.md (no jq) ------------------------------------------
# FORMAT-TOLERANT (as hook-dispatch-on-pr-create.sh): canonical `- status: running` and the bold
# `- **status:** running` / `- **Status:** running` forms. Keys read: session_id, status, branch.
# A state.md with no `## Session` header at all is read by first occurrence of each key in the file.
SESSION_ID=""; SESSION_STATUS=""; SESSION_BRANCH=""
read_session_block() {
  [ -f "$STATE_MD" ] || return 1
  local line val in_block=0 saw=0 b_id="" b_st="" b_br="" a_id="" a_st="" a_br=""
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "## Session"*) saw=1; in_block=1; continue ;;
      "## "*) [ "$in_block" = 1 ] && break; continue ;;
    esac
    line="${line//\*\*/}"
    val="${line#*:}"
    if [ "$in_block" = 1 ]; then
      case "$line" in
        "- "[Ss]"ession_id:"*) [ -n "$b_id" ] || b_id="$val" ;;
        "- "[Ss]"tatus:"*) [ -n "$b_st" ] || b_st="$val" ;;
        "- "[Bb]"ranch:"*) [ -n "$b_br" ] || b_br="$val" ;;
      esac
    elif [ "$saw" = 0 ]; then
      case "$line" in
        "- "[Ss]"ession_id:"*) [ -n "$a_id" ] || a_id="$val" ;;
        "- "[Ss]"tatus:"*) [ -n "$a_st" ] || a_st="$val" ;;
        "- "[Bb]"ranch:"*) [ -n "$a_br" ] || a_br="$val" ;;
      esac
    fi
  done < "$STATE_MD"
  if [ "$saw" = 0 ]; then b_id="$a_id"; b_st="$a_st"; b_br="$a_br"; fi
  SESSION_ID="$(printf '%s' "$b_id" | tr -cd 'A-Za-z0-9_-')"
  SESSION_STATUS="$(printf '%s' "$b_st" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
  SESSION_BRANCH="$(printf '%s' "$b_br" | tr -d '[:space:]')"
  [ -n "$SESSION_ID" ] || return 1
  case "$SESSION_STATUS" in
    running|checkpoint) return 0 ;;
  esac
  return 1
}

# ---- write-marker: the worker ids this run recorded (no jq) --------------------------------------
# `## Worker Results` is written by an LLM (Context-Keeper's `record_worker_result`), so its shape
# varies between runs. Two shapes are READ; every other non-empty shape is REFUSED by write-marker
# (`worker_results_unparsed`), never read as "no workers" — that would silently restore the
# `no_identity_rows` pass for a run that did spawn workers.
#
# One id per line, from either form (both may appear; duplicates are deduped by the join):
#  (1) HEADING — the first word of every `### {worker-id} ({subtask-id})` heading, the template form;
#      {worker-id} is the worker's Task-returned agent id (the same id the per-subtask `--agent-id`
#      gates join on). `**` / backticks / CR are stripped. A leading LABEL word is tolerated
#      (case-insensitive `worker` / `agent`, optionally followed by `:`, spaced or glued —
#      `### Worker agent-xxx (1)`, `### worker: a0fef8ff (1)`, `### agent:a0fef8ff`): the id is the
#      word after it. Fail direction kept: a label with no id word after it (`### Worker (1)`) and any
#      other unrecognised heading still yields its FIRST word — a recorded heading is never silently
#      dropped (an unmatched expected id refuses; it never passes).
#  (2) KEY — an `agent_id: <id>` or `worker_id: <id>` key (case-insensitive) on any non-table line:
#      a bullet (`- agent_id: a1b2`), a YAML-style continuation line (`  agent_id: a1b2` under
#      `- subtask: 1`), or a pipe-separated bullet (`- **subtask: 1** | agent_id: a1b2 | status: …`).
#      `*` / backticks / quotes / CR are stripped; the key must not be glued to a preceding word
#      character (`parent_agent_id:` is not read); the id ends at whitespace, `|`, `,` or `;`.
# NOT read (deliberately — a parser for every free shape is a parser nobody can review): table rows
# (a line whose first non-blank character is `|`), free prose, and any other key. No section prints
# nothing; worker_results_has_content says whether a section with zero ids must be refused.
read_worker_result_ids() {
  local f="${LIVE_STATE_MD:-$STATE_MD}"
  [ -f "$f" ] || return 0
  local line in_block=0 tok rest nxt kl
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "## Worker Results"*) in_block=1; continue ;;
      "## "*) [ "$in_block" = 1 ] && break; continue ;;
    esac
    [ "$in_block" = 1 ] || continue
    case "$line" in
      "### "*) ;;
      *)
        # (2) KEY form. A table row is never read (its first non-blank character is `|`).
        kl="$(printf '%s' "$line" | tr -d "\`*\"'\r")"
        kl="${kl#"${kl%%[![:space:]]*}"}"
        case "$kl" in "|"*) continue ;; esac
        kl=" $kl"   # so a key at line start is preceded by a non-word character too
        case "$kl" in
          *[!A-Za-z0-9_][Aa][Gg][Ee][Nn][Tt]_[Ii][Dd]:*) rest="${kl#*[!A-Za-z0-9_][Aa][Gg][Ee][Nn][Tt]_[Ii][Dd]:}" ;;
          *[!A-Za-z0-9_][Ww][Oo][Rr][Kk][Ee][Rr]_[Ii][Dd]:*) rest="${kl#*[!A-Za-z0-9_][Ww][Oo][Rr][Kk][Ee][Rr]_[Ii][Dd]:}" ;;
          *) continue ;;
        esac
        rest="${rest#"${rest%%[![:space:]]*}"}"
        tok="${rest%%[[:space:]|,;]*}"
        [ -n "$tok" ] && printf '%s\n' "$tok"
        continue ;;
    esac
    case "$line" in
      "### "*)
        rest="$(printf '%s' "${line#\#\#\# }" | tr -d '`*\r')"
        rest="${rest#"${rest%%[![:space:]]*}"}"
        tok="${rest%%[[:space:]]*}"
        case "$tok" in
          [Ww][Oo][Rr][Kk][Ee][Rr]|[Ww][Oo][Rr][Kk][Ee][Rr]:|[Aa][Gg][Ee][Nn][Tt]|[Aa][Gg][Ee][Nn][Tt]:)
            nxt="${rest#"$tok"}"
            nxt="${nxt#"${nxt%%[![:space:]]*}"}"
            nxt="${nxt%%[[:space:]]*}"
            case "$nxt" in ""|"("*) ;; *) tok="$nxt" ;; esac ;;
          [Ww][Oo][Rr][Kk][Ee][Rr]:?*|[Aa][Gg][Ee][Nn][Tt]:?*) tok="${tok#*:}" ;;
        esac
        [ -n "$tok" ] && printf '%s\n' "$tok" ;;
    esac
  done < "$f"
  return 0
}

# resolve_worker_result_ids <session_log> — sort read_worker_result_ids' tokens (stdin) into the ids
# to EXPECT and the labels to drop: one `id <tok>` or `label <tok>` line each (stdout).
# WHY (#717): the heading is model-written, and runs have filled it with a LABEL (`### worker-1`,
# `### subtask-3-worker`) instead of the Task-returned agent id — an id no log row can ever carry,
# so a run whose every worker settled refused `children_unsettled` on every retry. A token is
# dropped as a label only when BOTH hold:
#   - the session log has agent_identity rows, so the run's spawns ARE recorded deterministically
#     and `--all` already checks every one of them — the label adds no evidence; and
#   - the token is in no log row's `agent_id` AND has no run of 8+ hex characters, either case (the
#     shape of every agent id observed in this repo's logs: `a` + 16 hex).
# Anything else is kept (fail CLOSED): with no identity rows the recorded ids are the only evidence
# (agnostic-phase1/02, unchanged), and an id-shaped token with no row may be a worker whose hooks
# never fired. LIMIT: a label written in place of a worker whose identity row ALSO never landed
# names nothing either way — no reader of a label can recover the id it should have been.
# LIMIT: the hex test is an UNANCHORED substring scan, deliberately — a label carrying an 8-hex
# run (`subtask-deadbeef-worker`) is kept and refuses, the safe direction; anchoring it to one id
# shape would drop a real id of any other shape unchecked. Case-insensitive for the same reason:
# an id transcribed in upper case (`### A1B2C3D4…`) matches no log row and must still be kept.
resolve_worker_result_ids() {
  local log="$1" known has_ident tok
  known="$(jq -R -r '(fromjson? // empty) | (.agent_id? // empty) | strings' "$log" 2>/dev/null | sort -u)"
  has_ident="$(jq -R -r '(fromjson? // empty) | select(.event? == "agent_identity" and (.agent_id? // "") != "") | "y"' "$log" 2>/dev/null | head -n 1)"
  while IFS= read -r tok; do
    [ -n "$tok" ] || continue
    if [ "$has_ident" = y ] && ! grep -Fxq -- "$tok" <<<"$known" \
       && ! grep -Eiq '[0-9a-f]{8}' <<<"$tok"; then
      printf 'label %s\n' "$tok"
      continue
    fi
    printf 'id %s\n' "$tok"
  done
  return 0
}

# worker_results_has_content — exit 0 when state.md has a `## Worker Results` section carrying any
# line other than blanks and an `(empty)` / `(none)` placeholder (`*` / `_` / backticks stripped, case
# ignored); exit 1 otherwise (no file, no section, or an empty one). write-marker pairs it with a zero
# id count: content that yields no id is a shape this script cannot read, and is refused.
worker_results_has_content() {
  local f="${LIVE_STATE_MD:-$STATE_MD}"
  [ -f "$f" ] || return 1
  local line in_block=0 t
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "## Worker Results"*) in_block=1; continue ;;
      "## "*) [ "$in_block" = 1 ] && break; continue ;;
    esac
    [ "$in_block" = 1 ] || continue
    t="$(printf '%s' "$line" | tr -d '[:space:]*_`' | tr '[:upper:]' '[:lower:]')"
    case "$t" in ""|"(empty)"|"(none)") ;; *) return 0 ;; esac
  done < "$f"
  return 1
}

# read_live_session — read_session_block on $STATE_MD, plus host mode's UNION (header): when that file
# is not live but the OTHER copy (repo seed vs gate-dir projection) is, the run is still LIVE, and the
# session id AND branch are the LIVE copy's — never the non-live file's. A finished prior run's branch
# must not scope the live run out of the gate (step (v) would allow a push from the live run's own
# branch), and its id must not key the marker or the session-log join. write-marker and the guard both
# call this, so the marker key matches on both sides. $STATE_MD is left on lw_state_md_read's file
# either way; LIVE_STATE_MD names the copy that proved live (empty when neither did), and the
# `## Worker Results` readers above read THAT copy — the expected worker ids belong to the live run,
# never to a finished seed (wave/w1 integration of #445 x #450). Off: exactly read_session_block.
#
# (defined here, above read_live_session, because write-marker mode reads it too)
# an `/automate` run spawn that has not been answered (#937) keeps the guard on even with no live run:
# a stale, finished or absent state.md must not make a publish around the spawn free. Builtin glob +
# a builtin read per sidecar; no external program on this path (none may be on PATH).
# root_spawn_pending <dir> — exit 0 when <dir>/.supervisor/automate holds a sidecar waiting on run-result
root_spawn_pending() {
  local _sc _c
  for _sc in "$1"/.supervisor/automate/*.next-step.json; do
    [ -f "$_sc" ] || continue
    _c=""; IFS= read -r -d '' _c < "$_sc" || true
    case "$_c" in *'"next": "run-result"'*|*'"next":"run-result"'*) return 0 ;; esac
  done
  return 1
}
#
# seed_mtime <file> — the file's mtime in epoch seconds, or nothing. GNU `stat -c %Y` FIRST: BSD
# `stat -f %m` "succeeds" with garbage on Linux; each answer is checked numeric.
seed_mtime() {
  local _m
  _m="$(stat -c %Y "$1" 2>/dev/null)" || _m=""
  case "$_m" in ''|*[!0-9]*) _m="$(stat -f %m "$1" 2>/dev/null)" || _m="" ;; esac
  case "$_m" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s' "$_m"
}
# supervisor_lock_live <root> — 0 (LIVE) unless run-lock.sh says <root>'s run lock is unlocked, held by
# an owner other than `supervisor:*` / `autonomous:*`, or held by one of those with a `dead` holder. A
# standalone `/supervisor --continue` (and `/autonomous`) holds that lock for its whole run; a lane's
# lock is the lane session's (`automate:*`), held for the drain as for the Supervisor run, so it says
# nothing either way and is not read. run-lock.sh missing, failing or printing anything else: LIVE.
supervisor_lock_live() {
  local _st _lv
  [ -f "$HERE/run-lock.sh" ] || return 0
  _st="$("${BASH:-bash}" "$HERE/run-lock.sh" status --root "$1" 2>/dev/null)" || return 0
  case "$_st" in
    UNLOCKED) return 1 ;;
    "LOCKED owner=supervisor:"*|"LOCKED owner=autonomous:"*) ;;
    "LOCKED owner="*) return 1 ;;
    *) return 0 ;;
  esac
  _lv="$("${BASH:-bash}" "$HERE/run-lock.sh" liveness --root "$1" 2>/dev/null)" || return 0
  [ "$_lv" = dead ] && return 1
  return 0
}
# run_ended <sid> — 0 when the run <sid> provably ENDED and nothing has picked it up since. ALL of:
#   (1) its gate log `$LOG_DIR/<sid>.jsonl` (a readable regular file) has session_end as the last of
#       {session_end, subtask_complete} (stale_signal's E1 filter, `.event` only), and that session_end
#       carries a strict `YYYY-MM-DDTHH:MM:SSZ` `ts`;
#   (2) the repo seed, when present, was last written BEFORE that ts — a `/supervisor --continue`
#       resumes through Context-Keeper, which re-writes the seed, so a seed newer than the end (or
#       written in the same second) is a resumed run, LIVE;
#   (3) no `/automate` run spawn is pending at the run root (root_spawn_pending: a --continue spawn
#       about to resume this run);
#   (4) no live `supervisor:*` / `autonomous:*` run-lock holder at the run root (supervisor_lock_live).
# Anything unreadable — no log, jq missing or failing, no ts, an mtime that cannot be read — is 1: LIVE.
run_ended() {
  local _log _end _m
  [ -n "$LOG_DIR" ] && [ -n "${1:-}" ] && [ -n "$ROOT" ] || return 1
  _log="$LOG_DIR/$1.jsonl"
  [ -f "$_log" ] && [ ! -L "$_log" ] && [ -r "$_log" ] || return 1
  command -v jq >/dev/null 2>&1 || return 1
  _end="$(jq -n -R -r '[inputs | fromjson? | objects | select(.event? == "session_end" or .event? == "subtask_complete")]
      | last // {} | select(.event == "session_end") | .ts
      | select(type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))
      | fromdateiso8601' "$_log" 2>/dev/null)" || return 1
  case "$_end" in ''|*[!0-9]*) return 1 ;; esac
  if [ -e "$REPO_STATE_MD" ]; then
    _m="$(seed_mtime "$REPO_STATE_MD")" || return 1
    [ "$_m" -lt "$_end" ] || return 1
  fi
  root_spawn_pending "$ROOT" && return 1
  supervisor_lock_live "$ROOT" && return 1
  return 0
}
#
# ONE EXCEPTION, the finished run (LW-C, lanes L1/L3 of automate-2026-12-09-005520): the union does not
# read the repo seed when the gate copy has already ENDED that same run — lw_state_md_read picked the
# gate copy (it names the repo seed's session id), it reads completed|completed_with_escalation|failed,
# and run_ended holds (the log's last event is a timestamped session_end, the seed was written before
# it, no resume is pending or holding a Supervisor lock). Under host mode nothing deterministic writes
# the repo seed after Context-Keeper's last write, so it would keep a finished run live forever and gate
# every later push — a resume's, a fix re-drain's — on a marker only the gone session could write. A
# gate copy from another session, a missing one, a terminal one the log does not back, or a seed
# re-written after the end (a resumed run) keeps the union: LIVE.
LIVE_STATE_MD=""
read_live_session() {
  local keep="$STATE_MD" other rc
  SESSION_ID=""; SESSION_STATUS=""; SESSION_BRANCH=""; LIVE_STATE_MD=""
  if read_session_block; then LIVE_STATE_MD="$STATE_MD"; return 0; fi
  [ "$HOST_ON" = 1 ] || return 1
  if [ "$keep" = "$GATE_STATE_MD" ] && [ "$keep" != "$REPO_STATE_MD" ] && [ -n "$SESSION_ID" ]; then
    case "$SESSION_STATUS" in
      completed|completed_with_escalation|failed) run_ended "$SESSION_ID" && return 1 ;;
    esac
  fi
  other="$GATE_STATE_MD"; [ "$keep" = "$GATE_STATE_MD" ] && other="$REPO_STATE_MD"
  [ "$other" != "$keep" ] || return 1
  STATE_MD="$other"; SESSION_ID=""; SESSION_STATUS=""; SESSION_BRANCH=""
  read_session_block; rc=$?
  [ "$rc" = 0 ] && LIVE_STATE_MD="$other"
  STATE_MD="$keep"
  return "$rc"
}

# ======================================================================================
# write-marker mode
# ======================================================================================
if [ "${1:-}" = "write-marker" ]; then
  refuse() { printf '{"status":"refused","reason":"%s"}\n' "$1"; exit 1; }
  shift
  skip=0; bad_args=0; iflive=0
  EXPECT_ARGS=()   # explicit `--expect-id <id>` args, forwarded verbatim to the join
  # Flags in any order. An unknown argument refuses (`bad_args`) rather than being ignored: a
  # misspelt `--expect-id` silently dropped would pass the check on less evidence than asked for.
  # The refusal is only RECORDED here and issued after the stale marker is removed below, so a
  # refused call never leaves an earlier run's marker in place.
  while [ $# -gt 0 ]; do
    case "$1" in
      --skip-children-check) skip=1; shift ;;
      --if-live) iflive=1; shift ;;
      --expect-id)
        if [ $# -ge 2 ] && [ -n "$2" ]; then
          EXPECT_ARGS[${#EXPECT_ARGS[@]}]="--expect-id"; EXPECT_ARGS[${#EXPECT_ARGS[@]}]="$2"; shift 2
        else
          bad_args=1; break
        fi ;;
      --expect-id=?*) EXPECT_ARGS[${#EXPECT_ARGS[@]}]="--expect-id"; EXPECT_ARGS[${#EXPECT_ARGS[@]}]="${1#--expect-id=}"; shift ;;
      *) bad_args=1; break ;;
    esac
  done
  command -v jq >/dev/null 2>&1 || refuse "jq_missing"
  [ "$HELPER_OK" = 1 ] || refuse "helper_missing"
  [ "$RR_OK" = 1 ] || refuse "helper_missing"
  [ "$HOST_ON" = 1 ] && [ "$HOST_HELPER_OK" != 1 ] && refuse "helper_missing"
  session_root
  [ "$SESSION_RC" = 3 ] && refuse "run_root_link_dangling"
  resolve_root create
  [ "$GATE_UNRESOLVED" = 1 ] && refuse "gate_dir_unresolvable"
  # --if-live: no live run here means the guard has no marker to ask for at this root, so there is nothing to
  # write — `not_live`, exit 0, nothing written or removed. Every other refusal is unchanged (header).
  if ! read_live_session; then
    if [ "$iflive" = 1 ]; then
      [ "$bad_args" = 1 ] && refuse "bad_args"
      printf '{"status":"not_live","reason":"no_active_session"}\n'; exit 0
    fi
    refuse "no_active_session"
  fi
  MARKER="$LOG_DIR/$SESSION_ID.finalize-gate"
  SESSION_LOG="$LOG_DIR/$SESSION_ID.jsonl"
  rm -f "$MARKER" 2>/dev/null
  [ -e "$MARKER" ] && refuse "stale_marker_unremovable"
  [ "$bad_args" = 1 ] && refuse "bad_args"
  # HEAD of the session's OWN checkout (the one the publish runs from), not the main worktree's.
  head_sha="$(git -C "$PROJ" rev-parse HEAD 2>/dev/null)"
  [ -n "$head_sha" ] || refuse "no_head"
  ignored_labels=""
  if [ "$skip" = 1 ]; then
    check="skipped"; children_status="skipped"
  else
    # check-children-settled.sh reads a missing/unreadable log as `no_identity_rows` (fail-SAFE for
    # its own callers). A gate must not consume that as a pass: no log is no evidence at all.
    # Decided after the check runs: a LANE's resumed session may have no session log while the lane's other logs
    # (check-children-settled.sh "THE LANE'S LOGS") hold every row — then the check reports `lane_logs` > 0 and its
    # own verdict decides. Anything else with no session log refuses, exactly as before.
    log_ok=1; [ -f "$SESSION_LOG" ] && [ -r "$SESSION_LOG" ] || log_ok=0
    # The ids this run spawned and recorded (`## Worker Results` headings / agent_id: keys) are
    # EXPECTED: each must have a terminal row even when its agent_identity row never landed. No
    # section, or an empty one => no --expect-id => the join runs exactly as before. A section with
    # content but ZERO readable ids is refused (fail CLOSED): reading it as "no workers" would let a
    # run that spawned workers pass as no_identity_rows. Escape: --skip-children-check, after checking.
    worker_ids="$(read_worker_result_ids)"
    [ -n "$worker_ids" ] || ! worker_results_has_content || refuse "worker_results_unparsed"
    # Labels in place of agent ids are dropped here, not expected (resolve_worker_result_ids, #717).
    resolved="$(printf '%s\n' "$worker_ids" | resolve_worker_result_ids "$SESSION_LOG")"
    worker_ids="$(printf '%s\n' "$resolved" | sed -n 's/^id //p')"
    ignored_labels="$(printf '%s\n' "$resolved" | sed -n 's/^label //p')"
    while IFS= read -r wid; do
      [ -n "$wid" ] || continue
      EXPECT_ARGS[${#EXPECT_ARGS[@]}]="--expect-id"; EXPECT_ARGS[${#EXPECT_ARGS[@]}]="$wid"
    done <<EOF
$worker_ids
EOF
    # `${arr[@]+…}`: an empty array under `set -u` is an unbound-variable error on bash 3.2
    # Host mode runs it from $PROJ: the checker anchors its gate dir on the cwd's repo, which must be
    # the session repo resolve_root anchored on (never wherever the caller's shell happens to be).
    # $HERE may be relative, so the checker's path is made absolute BEFORE the cd. Off: unchanged.
    if [ "$HOST_ON" = 1 ]; then
      ccs="$(cd "$HERE" 2>/dev/null && pwd)/check-children-settled.sh"
      res="$(cd "$PROJ" 2>/dev/null && bash "$ccs" --log "$SESSION_LOG" --all ${EXPECT_ARGS[@]+"${EXPECT_ARGS[@]}"} 2>/dev/null)"
    else
      res="$(bash "$HERE/check-children-settled.sh" --log "$SESSION_LOG" --all ${EXPECT_ARGS[@]+"${EXPECT_ARGS[@]}"} 2>/dev/null)"
    fi
    lane_logs="$(printf '%s' "$res" | jq -r '.lane_logs // 0' 2>/dev/null)"
    case "$lane_logs" in ''|*[!0-9]*) lane_logs=0 ;; esac
    [ "$log_ok" = 1 ] || [ "$lane_logs" -gt 0 ] || refuse "session_log_missing"
    children_status="$(printf '%s' "$res" | jq -r '.status // empty' 2>/dev/null)"
    case "$children_status" in
      # recorded verbatim — `no_identity_rows` is a pass, never `settled` (async-orchestration point 5)
      settled|no_identity_rows) check="$children_status" ;;
      *)
        jq -n -c --arg r "children_${children_status:-unverifiable}" --arg l "$ignored_labels" \
          --argjson c "$(printf '%s' "${res:-null}" | jq -c . 2>/dev/null || echo null)" \
          '{status: "refused", reason: $r, children: $c}
           + (if $l == "" then {} else {ignored_worker_result_labels: ($l | split("\n"))} end)'
        exit 1 ;;
    esac
  fi
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)"
  [ "$HOST_ON" = 1 ] && umask 077
  mkdir -p "$LOG_DIR" 2>/dev/null || refuse "log_dir_unwritable"
  body="$(jq -n -c --arg c "$check" --arg cs "$children_status" --arg h "$head_sha" --arg t "$ts" \
    --arg l "$ignored_labels" \
    '{children_check: $c, children_status: $cs, head_sha: $h, ts: $t}
     + (if $l == "" then {} else {ignored_worker_result_labels: ($l | split("\n"))} end)')"
  tmp="$MARKER.tmp.$$"
  { printf '%s\n' "$body" > "$tmp"; } 2>/dev/null && mv -f "$tmp" "$MARKER" 2>/dev/null \
    || { rm -f "$tmp" 2>/dev/null; refuse "marker_write_failed"; }
  printf '%s\n' "$body"
  exit 0
fi

# ======================================================================================
# PreToolUse[Bash] guard mode
# ======================================================================================
json_escape() { local o="$1"; o="${o//\\/\\\\}"; o="${o//\"/\\\"}"; printf '%s' "$o"; }
deny() {
  local msg="finalize_publish_guard: denied — $1"
  printf '%s\n' "$msg" >&2
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$(json_escape "$msg")"
  exit 2
}
allow() { exit 0; }

# builtin read, no fork: the inert path below needs no external program at all
PAYLOAD=""
IFS= read -r -d '' PAYLOAD || true
# (i) cheap substring pre-filter -> allow (no jq, no git)
case "$PAYLOAD" in
  # `*create*`, not `*"pr create"*`: a gh global flag may sit between `pr` and `create`
  *push*|*create*) ;;
  *) allow ;;
esac
# The session's checkout: the hook process runs in the session's LAUNCH dir (CLAUDE_PROJECT_DIR), but a
# session working in a linked worktree of the same repo carries that worktree as the payload's `.cwd`
# (run-root.sh's lw_session_dir) — the checkout whose run this session drives and whose gates it ran.
# A `.cwd` in another repo, or none, keeps the project dir. SESSION_ROOT is lazy, so nothing has read
# PROJ yet.
[ "$RR_OK" = 1 ] && PROJ="$(lw_session_dir "$PAYLOAD" "$PROJ")"

# (ii) not a live Supervisor run of this repo -> allow (no jq). Host mode with an unloadable resolver
# cannot tell, so it is never "not live": it falls through and every publish is denied after (iv).
resolve_root
HOST_UNRESOLVED=0
SPAWN_PENDING=0
{ root_spawn_pending "$ROOT" || root_spawn_pending "$PROJ"; } && SPAWN_PENDING=1

# ---- the stale rule for WALK-ONLY run roots (header STALE WALK-ONLY ROOTS, #1048) -------------------
# STALE_ARMED is set only once step (iv) has parsed the command and PUB_DIRS is final (just before the
# gated_resolve that precedes `GATED = 1 or allow`). Step (iii)'s gated_resolve runs with it unset: a
# command the guard could not parse reads every sibling at face value (fail CLOSED).
STALE_ARMED=0
# LOCK_CANT_TELL is the verdict of a lock read that cannot tell: 1 = LIVE. A literal, never read from
# the environment — the stale rule has no opt-out and no knob.
LOCK_CANT_TELL=1
# E2_FLOOR_SECONDS — the smallest LOOMWRIGHT_STALE_RUN_SECONDS E2 honours; a smaller override reads as
# the default, so the variable cannot switch the deny off for a quiet lock-less sibling (`0` would call
# a run that logged a second ago stale). A literal, never read from the environment.
E2_FLOOR_SECONDS=3600
STALE_YES="$NL"; STALE_NO="$NL"; KNOWN_RR="$NL"; KNOWN_RR_DONE=0; KNOWN_RR_ALL=0; E2_SECONDS=""
# lock_not_live <root> — 0 when run-lock.sh says the run lock at <root> has no live holder: `liveness`
# prints `dead` or `unknown`, and the lock is not a degraded TTL-only one (`pid_source=ppid`) still
# inside its lease (`status`'s `age=<s>` below the `ttl_only=<N>s` of run-lock's own
# `run_lock_degraded` line — the lease is read from that line, never restated here). run-lock.sh
# missing, a non-zero exit or any other output returns LOCK_CANT_TELL. So does a HELD lock that is
# not a degraded one and whose meta cannot be read — an empty `pid=` or a non-numeric `age=` (an
# empty or unreadable meta: `liveness` prints `unknown` for it exactly as for no lock), or `liveness`
# `unknown` while `status` reads LOCKED — and a `liveness` that changes across the `status` read (a
# holder taking the lock between the two reads).
lock_not_live() {
  local _lv _lv2 _st _ln _seen=0 _locked=0 _age="" _ttl="" _pid=""
  [ -f "$HERE/run-lock.sh" ] || return "$LOCK_CANT_TELL"
  _lv="$("${BASH:-bash}" "$HERE/run-lock.sh" liveness --root "$1" 2>/dev/null)" || return "$LOCK_CANT_TELL"
  case "$_lv" in dead|unknown) ;; *) return "$LOCK_CANT_TELL" ;; esac
  _st="$("${BASH:-bash}" "$HERE/run-lock.sh" status --root "$1" 2>&1)" || return "$LOCK_CANT_TELL"
  _lv2="$("${BASH:-bash}" "$HERE/run-lock.sh" liveness --root "$1" 2>/dev/null)" || return "$LOCK_CANT_TELL"
  [ "$_lv2" = "$_lv" ] || return "$LOCK_CANT_TELL"
  while IFS= read -r _ln; do
    case "$_ln" in
      UNLOCKED) _seen=$((_seen + 1)) ;;
      "LOCKED "*" pid="*" age="*) _seen=$((_seen + 1)); _locked=1; _age="${_ln##* age=}"
        _pid="${_ln##* pid=}"; _pid="${_pid%% age=*}" ;;
      "run_lock_degraded: pid_source=ppid ttl_only="*s) _ttl="${_ln#run_lock_degraded: pid_source=ppid ttl_only=}"; _ttl="${_ttl%s}" ;;
      *) return "$LOCK_CANT_TELL" ;;
    esac
  done <<EOF
$_st
EOF
  [ "$_seen" = 1 ] || return "$LOCK_CANT_TELL"
  if [ -z "$_ttl" ]; then
    [ "$_locked" = 1 ] || return 0
    # a held, non-degraded lock is not-live only on a readable meta naming a dead holder
    [ "$_lv" = dead ] || return "$LOCK_CANT_TELL"
    case "$_pid" in ''|*[!0-9]*) return "$LOCK_CANT_TELL" ;; esac
    case "$_age" in ''|*[!0-9]*) return "$LOCK_CANT_TELL" ;; esac
    return 0
  fi
  # a degraded line belongs to a held lock with a readable lease and age (`age=-1`: unreadable ts)
  [ "$_locked" = 1 ] || return "$LOCK_CANT_TELL"
  case "$_ttl" in ''|*[!0-9]*) return "$LOCK_CANT_TELL" ;; esac
  case "$_age" in ''|*[!0-9]*) return "$LOCK_CANT_TELL" ;; esac
  [ "${#_ttl}" -le 12 ] && [ "${#_age}" -le 12 ] || return "$LOCK_CANT_TELL"
  [ "$_age" -lt "$_ttl" ] && return 1   # degraded lease: a TTL-only lock inside its lease is alive
  return 0
}
# e2_inactive <log> — E2: 0 when the newest evidence of activity is older than
# LOOMWRIGHT_STALE_RUN_SECONDS (default 86400; a non-integer override reads as the default, the
# projector's rule, and so does one below E2_FLOOR_SECONDS, the guard's own floor): the max `ts` of
# any log line and the `.owner` seed's `started_at` (jq `fromdateiso8601` against `now`, strict
# `YYYY-MM-DDTHH:MM:SSZ` only; a time in the future is the newest and reads fresh), and the state.md
# and log mtimes (`find -mmin +<M>`, M = the threshold in minutes rounded UP, so rounding errs LIVE; a
# future mtime never matches). Every source that exists must parse, or this returns 1 (LIVE). No
# shell date/stat helper is used.
e2_inactive() {
  local _log="$1" _seed="$LOG_DIR/$SESSION_ID.owner" _sa="" _s _m _v _f _got _l _n=0
  _s="${LOOMWRIGHT_STALE_RUN_SECONDS:-86400}"
  case "$_s" in ''|*[!0-9]*) _s=86400 ;; esac
  _s="${_s#"${_s%%[!0]*}"}"; [ -n "$_s" ] || _s=0   # leading zeros read as decimal, never octal
  [ "${#_s}" -le 12 ] || return 1
  [ "$_s" -ge "$E2_FLOOR_SECONDS" ] || _s=86400   # below the floor: the default (the deny keeps its bound)
  E2_SECONDS="$_s"; _m=$(( (_s + 59) / 60 ))
  if [ -e "$_seed" ]; then
    [ -f "$_seed" ] && [ -r "$_seed" ] || return 1
    _sa="$(sed -nE 's/^started_at=//p' "$_seed" 2>/dev/null | head -1)"
    case "$_sa" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) ;; *) return 1 ;; esac
  fi
  _f=/dev/null; [ -f "$_log" ] && _f="$_log"
  _v="$(jq -n -R -r --arg seed "$_sa" --argjson s "$_s" '
      ([inputs | fromjson? | objects | select(has("ts")) | .ts] + (if $seed == "" then [] else [$seed] end)) as $t
      | if ($t | length) == 0 then "none"
        elif ($t | all(type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")) | not) then "unparsed"
        elif (now - ($t | map(fromdateiso8601) | max)) > $s then "old"
        else "fresh" end' "$_f" 2>/dev/null)"
  case "$_v" in old|none) ;; *) return 1 ;; esac
  set -- "$LIVE_STATE_MD"
  [ "$REPO_STATE_MD" != "$LIVE_STATE_MD" ] && [ -f "$REPO_STATE_MD" ] && set -- "$@" "$REPO_STATE_MD"
  [ "$GATE_STATE_MD" != "$LIVE_STATE_MD" ] && [ "$GATE_STATE_MD" != "$REPO_STATE_MD" ] && [ -f "$GATE_STATE_MD" ] \
    && set -- "$@" "$GATE_STATE_MD"
  [ -f "$_log" ] && set -- "$@" "$_log"
  _got="$(find "$@" -prune -mmin "+$_m" 2>/dev/null)" || return 1
  while IFS= read -r _l; do [ -n "$_l" ] && _n=$((_n + 1)); done <<EOF
$_got
EOF
  [ "$_n" = "$#" ]
}
# stale_signal <root> — run in a subshell after `resolve_root "" <root>` and read_live_session found
# <root> live: prints the end signal and returns 0 when <root> is STALE; returns 1 (LIVE) otherwise.
stale_signal() {
  local _log _ev
  root_spawn_pending "$1" && return 1                                   # (1) an /automate spawn pends
  if [ "$HOST_ON" = 1 ]; then
    [ "$HOST_HELPER_OK" = 1 ] && [ "$GATE_UNRESOLVED" != 1 ] && [ "$GATE_ABSENT" != 1 ] || return 1
  fi
  [ -n "$LOG_DIR" ] && [ -n "$SESSION_ID" ] && [ -n "$LIVE_STATE_MD" ] || return 1
  command -v jq >/dev/null 2>&1 || return 1
  lock_not_live "$1" || return 1                                        # (2) no live run.lock holder
  _log="$LOG_DIR/$SESSION_ID.jsonl"
  if [ -e "$_log" ]; then [ -f "$_log" ] && [ -r "$_log" ] || return 1; fi
  # (3) a positive end signal. E1 mirrors build-state.sh's LAST_RELEVANT_EVENT filter, `.event` only.
  if [ -f "$_log" ]; then
    # a jq that fails part-way could print an early `session_end` alone: a non-zero exit reads LIVE
    _ev="$(jq -R -r 'fromjson? | select(.event? == "session_end" or .event? == "subtask_complete") | .event' "$_log" 2>/dev/null)" \
      || return 1
    _ev="${_ev##*"$NL"}"
    [ "$_ev" = session_end ] && { printf 'session_end last'; return 0; }   # E1
  fi
  e2_inactive "$_log" && { printf 'inactive over %ss' "$E2_SECONDS"; return 0; }   # E2
  return 1
}
# root_is_stale <root> — STALE (0) or LIVE (1) for a live walk-only root, judged once per invocation;
# a STALE root prints its one stderr line here (stdout stays empty: the allow is exit 0, no output).
root_is_stale() {
  local _r="$1" _sig
  case "$STALE_YES" in *"$NL$_r$NL"*) return 0 ;; esac
  case "$STALE_NO" in *"$NL$_r$NL"*) return 1 ;; esac
  _sig="$( resolve_root "" "$_r"; read_live_session || exit 1; stale_signal "$_r" )" || _sig=""
  case "$_sig" in "session_end last"|"inactive over "[0-9]*s) ;; *) _sig="" ;; esac
  if [ -n "$_sig" ]; then
    STALE_YES="$STALE_YES$_r$NL"
    printf 'finalize_publish_guard: stale run at %s (%s) not gating\n' "$_r" "$_sig" >&2
    return 0
  fi
  STALE_NO="$STALE_NO$_r$NL"
  return 1
}
# root_is_known_target <root> — 0 when <root> is the run root of a KNOWN publish dir (PUB_DIRS is final
# once STALE_ARMED is set), or when a known dir's run root cannot be told (a dangling link): such a
# root keeps its face-value read inside repo_gated too.
root_is_known_target() {
  local _pd _kr _krc
  if [ "$KNOWN_RR_DONE" = 0 ]; then
    KNOWN_RR_DONE=1
    for _pd in ${PUB_DIRS[@]+"${PUB_DIRS[@]}"}; do
      { [ "$_pd" = "$UNK" ] || [ ! -d "$_pd" ]; } && continue
      _krc=0; _kr="$(lw_run_root "$_pd" 2>/dev/null)" || _krc=$?
      [ "$_krc" = 3 ] && KNOWN_RR_ALL=1
      [ "$_krc" = 0 ] && [ -n "$_kr" ] && KNOWN_RR="$KNOWN_RR$_kr$NL"
    done
  fi
  [ "$KNOWN_RR_ALL" = 1 ] && return 0
  case "$KNOWN_RR" in *"$NL$1$NL"*) return 0 ;; esac
  return 1
}

# repo_gated — exit 0 when ANOTHER run root of the session's repo holds a live run or a pending spawn,
# or when the repo's worktrees cannot be listed (return 4: cannot tell). Each root is read in a
# subshell, so the session root's globals stay as resolve_root left them. Once STALE_ARMED, a live
# root that is no known target's run root and reads STALE does not gate (the walk goes on).
repo_gated() {
  local _list _rc=0 _r
  _list="$(lw_repo_run_roots "$SESSION_ROOT" 2>/dev/null)" || _rc=$?
  [ "$_rc" = 4 ] && return 0
  [ "$_rc" = 0 ] || return 1
  while IFS= read -r _r; do
    [ -n "$_r" ] && [ "$_r" != "$SESSION_ROOT" ] || continue
    root_spawn_pending "$_r" && return 0
    ( resolve_root "" "$_r"
      [ "$HOST_ON" = 1 ] && { [ "$HOST_HELPER_OK" != 1 ] || [ "$GATE_UNRESOLVED" = 1 ]; } && exit 0
      read_live_session ) || continue
    [ "$STALE_ARMED" = 1 ] && ! root_is_known_target "$_r" && root_is_stale "$_r" && continue
    return 0
  done <<EOF
$_list
EOF
  return 1
}
# GATED=0: no live run and no pending spawn at the session root, nor (the project dir being a checkout)
# at any other run root of its repo — a superset of the old single main-worktree read. A project dir
# outside any repo reads only its own `.supervisor/`. The FINALIZE gates below do not apply, but the
# walk still runs so step (iv-a)'s permission-file check sees every publish; GATED=0 then allows
# after it. run-root.sh missing, or a dangling session link (SESSION_RC 3), cannot tell where the run
# lives: gated, and every publish is denied after publish detection — never a non-publish.
# GATED=2: the session root is not live and the rest of the repo is not read yet. repo_gated forks
# `git worktree list` plus a few rev-parses per worktree, so it runs only once a publish was found
# (gated_resolve, just before `GATED = 1 or allow`) or when step (iii) is about to choose between its
# deny and perm_fallback — both read GATED exactly as before the deferral.
GATED=1
if [ "$HOST_ON" = 1 ] && { [ "$HOST_HELPER_OK" != 1 ] || [ "$GATE_UNRESOLVED" = 1 ]; }; then HOST_UNRESOLVED=1
elif [ "$RR_OK" != 1 ]; then :
elif [ "$SESSION_RC" = 3 ]; then :
elif read_live_session; then :
elif [ "$SPAWN_PENDING" = 1 ]; then :
elif [ "$SESSION_RC" = 0 ]; then GATED=2
else GATED=0; fi
# gated_resolve — settle a deferred GATED=2 to 1 (another run root is live, holds a pending spawn, or
# the worktrees cannot be listed) or 0. A no-op for GATED 0 or 1.
gated_resolve() {
  [ "$GATED" = 2 ] || return 0
  if repo_gated; then GATED=1; else GATED=0; fi
}

# ---- (iv-a) PERMISSION FILES: every publish, live run or not, every session ---------------------
# check-permission-files.sh refuses an outgoing commit (or a staged change) that adds
# `.claude/settings.local.json` or a `.claude/settings.json` holding a secret-shaped value (its header).
# The checker missing or unable to tell (exit 3) denies (fail CLOSED): this is a correctness gate, and
# there is no opt-out. It needs no jq, so step (iii) runs it even when jq or the payload is unusable.
# A command that ALSO makes a commit (`git add -f x && git commit -m y && git push`) runs this hook
# before that commit exists, so the checker is told to judge the files on disk too (`--pending`):
# `force` when the command force-adds. Read from the raw command text, deny-leaning — a commit word
# inside a quoted message counts too; the price is only a look at two files.
RE_PERM_COMMIT='(^|[^A-Za-z0-9_.-])git([[:space:]]+[^;&|]*)?[[:space:]](commit|am|cherry-pick|merge|pull|rebase|revert|stash)([[:space:]]|$)'
RE_PERM_FORCE='(^|[^A-Za-z0-9_.-])git([[:space:]]+[^;&|]*)?[[:space:]]add[[:space:]]([^;&|]*[[:space:]])?(-f|--force|-[A-Za-z]*f[A-Za-z]*)([[:space:]]|$)'
PERM_PENDING=()
perm_set_pending() {
  PERM_PENDING=()
  if [[ "$1" =~ $RE_PERM_COMMIT ]]; then
    if [[ "$1" =~ $RE_PERM_FORCE ]]; then PERM_PENDING=(--pending force); else PERM_PENDING=(--pending plain); fi
  fi
}
perm_check_dir() {
  local d="$1" perm_out perm_rc
  [ -f "$HERE/check-permission-files.sh" ] || deny "guard_unavailable: check-permission-files.sh missing"
  perm_out="$("${BASH:-bash}" "$HERE/check-permission-files.sh" outgoing "$d" ${PERM_PENDING[@]+"${PERM_PENDING[@]}"} 2>/dev/null)"; perm_rc=$?
  case "$perm_rc" in
    0) ;;
    1) deny "${perm_out:-permission_file: an outgoing commit carries a Claude Code permission file} (in $d). Take it out of every unpushed commit (\`git rm --cached <path>\`, then amend or rebase), add \`.claude/settings.local.json\` to .gitignore, and rotate any secret it held" ;;
    *) deny "guard_unavailable: check-permission-files.sh could not read the outgoing commits in $d (exit $perm_rc)" ;;
  esac
}
# perm_fallback — the UNGATED path when jq is missing or the payload is unusable: the command and its
# directory cannot be read, so the checker runs on the session's project dir, with --pending read from
# the raw payload text (deny-leaning: any payload that passed step (i) is judged as a possible publish).
perm_fallback() { perm_set_pending "$PAYLOAD"; perm_check_dir "$PROJ"; allow; }

# (iii) — with GATED=0 a missing jq or an unparseable payload does not deny for the guard's own
# unavailability (outside a run it never did); it runs the permission-file check on the project dir
# instead (perm_fallback), then allows.
command -v jq >/dev/null 2>&1 || { gated_resolve; [ "$GATED" = 0 ] && perm_fallback; deny "guard_unavailable: jq missing"; }
printf '%s' "$PAYLOAD" | jq -e 'type == "object"' >/dev/null 2>&1 \
  || { gated_resolve; [ "$GATED" = 0 ] && perm_fallback; deny "guard_unavailable: payload unparseable"; }
CMD="$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // empty' 2>/dev/null)"

# (iv) is any simple command a publish?
# A token walk, not a fixed regex: git and gh both accept GLOBAL options between the program and its
# subcommand (`git --no-pager push`, `gh -R o/r pr create`), commands take prefix words (`env`,
# `sudo`, `xargs` …), and shells nest (`bash -c "git push"`, `$(git push)`); a regex that tolerates
# only a named few silently allows the rest. Mirrors guard-test-integrity.sh's git-subcommand walk.

# AMP stands in for an `&` that belongs to a redirection operator (`2>&1`, `>&2`, `<&3`, `&>f`,
# `&>>f`, `>&-`): cmd_has_publish swaps it in BEFORE the segment split, so only a control-operator
# `&` (background) cuts a segment, and tokenize below reads it back as part of the redirection.
AMP=$'\001'
RE_FD='^([0-9]+|[{][A-Za-z_][A-Za-z0-9_]*[}])$'

# tokenize <segment> -> TOK: shell-ish words with quotes removed and quoted spaces kept, so
# `"git"` -> git, `-C "my dir"` -> -C + `my dir`, `X="a b"` -> one assignment word. The quote-aware
# split (scan_cmd, below) keeps every quoted word whole inside one segment and carries a quoted
# newline as QNL, which is turned back into a newline here. Only the quote-blind fallback can hand
# over a cut quote; an unterminated quote then just ends at the segment end.
# UNQUOTED redirections are dropped whole, wherever they sit and whether or not they are spaced:
# the operator (`>` `>>` `<` `<<` `<<<` `<>` `>&` `<&` `&>` `&>>`), an fd word glued in front of it
# (`2>`, `{fd}>`), and its target (`/dev/null`, `err.log`, the `1` of `2>&1`, the `-` of `>&-`).
# So `git 2>&1 push`, `git >/dev/null push` and `git push>/dev/null` all read as `git push`.
TOK=()
tokenize() {
  local s="$1" i=0 n="${#1}" c q="" w="" have=0 wq=0 drop=0 op nx b0=-1000 blk=""
  TOK=()
  while [ "$i" -lt "$n" ]; do
    # the per-character reads go through a short window (scan_cmd's note: `${s:$i:1}` is O(length of
    # s)), since a quoted PR body is one long word here; the rare reads further ahead use s itself
    if [ $((i - b0)) -ge 256 ]; then b0="$i"; blk="${s:$i:264}"; fi
    c="${blk:$((i - b0)):1}"
    if [ -n "$q" ]; then
      if [ "$c" = "$q" ]; then q=""
      elif [ "$q" = '"' ] && [ "$c" = '\' ]; then i=$((i + 1)); w="$w${s:$i:1}"
      elif [ "$c" = "$AMP" ]; then w="$w&"
      elif [ "$c" = "$QNL" ]; then w="$w$NL"
      else w="$w$c"; fi
    else
      nx="${blk:$((i - b0 + 1)):1}"
      case "$c" in
        "'"|'"') q="$c"; have=1; wq=1 ;;
        '\') i=$((i + 1)); w="$w${s:$i:1}"; have=1; wq=1 ;;
        ' '|'	')
          if [ "$have" = 1 ]; then
            if [ "$drop" = 1 ]; then drop=0; else TOK[${#TOK[@]}]="$w"; fi
          fi
          w=""; have=0; wq=0 ;;
        '>'|'<'|"$AMP")
          if [ "$c" = "$AMP" ] && [ "$nx" != '>' ]; then
            w="$w&"; have=1             # an AMP not opening `&>`: keep it as a literal `&`
          else
            # a redirection: an unquoted fd word glued in front (`2`, `{fd}`) is dropped with it
            if [ "$have" = 1 ] && [ "$wq" = 0 ] && [[ "$w" =~ $RE_FD ]] && [ "$drop" = 0 ]; then have=0; fi
            if [ "$have" = 1 ]; then
              if [ "$drop" = 1 ]; then drop=0; else TOK[${#TOK[@]}]="$w"; fi
            fi
            w=""; have=0; wq=0
            # read the whole operator: any run of `<` `>` AMP (`>>`, `<<<`, `<>`, `>&`, `&>>` …)
            op="$c"
            while :; do
              nx="${s:$((i + 1)):1}"
              case "$nx" in
                '>'|'<'|"$AMP") op="$op$nx"; i=$((i + 1)) ;;
                *) break ;;
              esac
            done
            drop=1                      # the next word is the redirection's target
            if [ "${op%"$AMP"}" != "$op" ]; then
              # dup/close (`>&1`, `<&3`, `>&-`, `>&3-`): an fd target is glued on; `>&file` (no
              # digits) falls through to the next-word target like `&>file`
              nx="${s:$((i + 1)):1}"
              if [ "$nx" = '-' ]; then i=$((i + 1)); drop=0
              else
                while :; do
                  nx="${s:$((i + 1)):1}"
                  case "$nx" in [0-9]) i=$((i + 1)); drop=0 ;; *) break ;; esac
                done
                if [ "$drop" = 0 ] && [ "${s:$((i + 1)):1}" = '-' ]; then i=$((i + 1)); fi
              fi
            fi
          fi ;;
        # an ANSI-C $'…' is read as '…' (`bash -c $'git push'` names a publish); it only reaches here
        # through the fallback, which has already made the target unknown
        '$') [ "$nx" = "'" ] || w="$w$c"; have=1 ;;
        *) w="$w$c"; have=1 ;;
      esac
    fi
    i=$((i + 1))
  done
  [ "$have" = 1 ] && [ "$drop" = 0 ] && TOK[${#TOK[@]}]="$w"
  return 0
}

# skip_opts <key> <start idx> — echoes the index of the first non-option word in $words, consuming
# the following value for the value-taking options named per program. `--` ends options. Never past
# the end: a value-taking option with no value (`env -u`, `exec -a` ending a segment) echoes the word
# count, so a caller's `words[k]` / `j < k` walk under `set -u` never reads a word that is not there.
skip_opts() {
  local key="$1" i="$2"
  while [ "$i" -lt "${#words[@]}" ]; do
    case "$key:${words[$i]}" in
      git:-C|git:-c|git:--git-dir|git:--work-tree|git:--namespace|git:--exec-path|git:--config-env|git:--super-prefix|git:--attr-source)
        i=$((i + 2)) ;;
      gh:-R|gh:--repo|gh:--hostname)
        i=$((i + 2)) ;;
      sudo:-u|sudo:-g|sudo:-h|sudo:-p|sudo:-C|sudo:-D|sudo:-r|sudo:-t|sudo:-U|sudo:-T|sudo:-R|doas:-u|doas:-C)
        i=$((i + 2)) ;;
      env:-u|env:-C|env:--unset|env:--chdir|nice:-n|time:-f|time:-o|exec:-a|timeout:-s|timeout:-k|gtimeout:-s|gtimeout:-k)
        i=$((i + 2)) ;;
      xargs:-I|xargs:-L|xargs:-n|xargs:-P|xargs:-s|xargs:-E|xargs:-d|xargs:-a|xargs:-J|xargs:-R|xargs:-S)
        i=$((i + 2)) ;;
      *:--) i=$((i + 1)); break ;;
      *:--*=*|*:-*)
        i=$((i + 1)) ;;
      *) break ;;
    esac
  done
  [ "$i" -gt "${#words[@]}" ] && i="${#words[@]}"
  printf '%s' "$i"
}

# ---- where each publish runs (scope, step (v)) ----------------------------------------------------
# The checkout a publish targets is NOT the session's project dir: `cd <wt> && git push`, `git -C <wt>
# push` and a shell whose cwd is a linked worktree all publish from somewhere else. The walk below
# tracks the directory each simple command runs in, starting at the payload's `cwd` (the Bash tool's
# working directory; $PROJ when the payload carries none), and records one entry in PUB_DIRS per
# publish found. UNKNOWN is `?` and is IN scope (fail CLOSED): a `cd` / `-C` target behind a variable,
# substitution, glob or `~user`, `cd -`, `popd`, `--git-dir` / `--work-tree` / `GIT_DIR=` /
# `GIT_WORK_TREE=`, `env -C`, a relative path from an unknown dir, and a target that does not exist.
# `(` … `)` (a subshell or `$(…)`) restores the directory on close — a `cd` inside it never leaks out.
# Only UNQUOTED parens drive that; a quoted plain `(` / `)` is text and moves nothing. A backslash-
# escaped `\(` / `\)`, any backtick, a `$( … )` inside double quotes and the other untrusted
# constructs (cmd_has_publish's header) make the target unknown.
# KNOWN LIMIT: a `cd` in a pipeline element or behind a background `&` is read as leaking (the shell
# runs it in a subshell); `pushd <dir>` is read as `cd <dir>`, a bare `pushd` and `popd` as unknown.
UNK='?'
BASE_DIR=""; CUR_DIR=""
PUB_DIRS=()
OPEN=$'\003'; CLOSE=$'\004'; STK_SEP=$'\002'; QNL=$'\005'

# resolve_dir <from> <arg> -> RES_DIR: <arg> resolved against <from>, or $UNK
resolve_dir() {
  local b="$1" a="$2"
  RES_DIR="$UNK"
  case "$a" in
    ""|-|*'$'*|*'`'*|*'*'*|*'?'*|*'['*) return 0 ;;
    "~") a="$HOME" ;;
    "~/"*) a="$HOME/${a#\~/}" ;;
    "~"*) return 0 ;;
  esac
  case "$a" in
    /*) RES_DIR="$a" ;;
    *) [ "$b" = "$UNK" ] || RES_DIR="$b/$a" ;;
  esac
  return 0
}

# seg_feeds_code <raw segment> — sets STDIN_SH when the segment ends where a substitution was cut out of
# it: a `$` (`$( … )`, its output a word), a `<` (`<( … )`, a pipe path) or a `=` (zsh `=( … )`), a
# closing `"` ignored (`"$( … )"`). For eval, source / . and a shell, that output or that pipe is code
# the scanner read as text (quoted, inside the substitution), so cmd_has_publish re-reads the whole
# command with every quote a cut, target unknown. Deny-leaning: a literal trailing `$` counts too.
seg_feeds_code() {
  local t="$1"
  t="${t%"${t##*[![:space:]]}"}"; t="${t%\"}"
  case "$t" in *'$'|*'<'|*'=') STDIN_SH=1 ;; esac
  return 0
}
# code_expands <raw segment> <code word> — sets STDIN_SH when the code word an eval, a shell `-c`, an
# alias or a trap is handed holds a `$` and the segment has a `$` the OUTER shell expands (outside
# single quotes): the code then comes from a variable (`eval "$X"`, `bash -c "${X}"`, `alias p="$X"`)
# whose value was read elsewhere as quoted text (`X='x; git push'`), so the quote-cut re-read must find
# it. A `$` only inside single quotes (`bash -c 'echo $HOME'`) belongs to the code itself, which this
# walk unwraps: no stdin shell, so no unknown target for a later publish. Deny-leaning: any outer `$`
# in the segment counts.
code_expands() {
  case "$2" in *'$'*) ;; *) return 0 ;; esac
  local s="$1" i=0 n="${#1}" c q="" b0=-1000 blk=""
  while [ "$i" -lt "$n" ]; do
    if [ $((i - b0)) -ge 256 ]; then b0="$i"; blk="${s:$i:258}"; fi
    c="${blk:$((i - b0)):1}"
    if [ "$q" = "'" ]; then [ "$c" = "'" ] && q=""
    else
      case "$c" in
        '\') i=$((i + 1)) ;;
        "'") [ -z "$q" ] && q="'" ;;
        '"') if [ -z "$q" ]; then q='"'; else q=""; fi ;;
        '$') STDIN_SH=1; return 0 ;;
      esac
    fi
    i=$((i + 1))
  done
  return 0
}
# operand_is_stdin <word> — exit 0 when a source / shell operand names a pipe or fd rather than a file:
# empty (a `<( … )` dropped as a redirect), zsh `=( … )` (cut to `=`), /dev/stdin, `-`, /dev/fd/<n> and
# /proc/<pid>/fd/<n> (an fd here-string `3<<<'…'` or an `exec 3<…` feed code through it).
operand_is_stdin() {
  case "$1" in ""|=*|-|/dev/stdin|/dev/fd/*|/proc/*/fd/*) return 0 ;; esac
  return 1
}

# seg_is_publish <segment> <depth> — exit 0 when the segment is (or wraps) a publish; each publish
# appends the directory it runs in to PUB_DIRS. A `cd` segment moves CUR_DIR.
seg_is_publish() {
  local depth="$2" i=0 j k w prog rest seg_dir="$CUR_DIR" save_dir found=1 via_xargs=0 sin
  tokenize "$1"
  [ "${#TOK[@]}" -gt 0 ] || return 1
  local words=("${TOK[@]}")
  # prefix words: VAR=x assignments, redirections, shell keywords, and wrapper commands
  while [ "$i" -lt "${#words[@]}" ]; do
    w="${words[$i]}"
    case "$w" in
      # (unquoted redirections never reach here — tokenize drops them, operator + target)
      '{'|'!'|if|then|else|elif|do|while|until|nohup|builtin) i=$((i + 1)); continue ;;
      command|exec|time|env|sudo|doas|xargs|nice)
        [ "$w" = xargs ] && via_xargs=1   # a shell behind xargs takes its words from stdin (below)
        k="$(skip_opts "$w" $((i + 1)))"
        # a wrapper that changes directory (`env -C d`, `sudo -D d`): the target is unknown
        j=$((i + 1))
        while [ "$j" -lt "$k" ]; do
          case "${words[$j]}" in -C|-D|--chdir|--chdir=*) seg_dir="$UNK" ;; esac
          j=$((j + 1))
        done
        i="$k"; continue ;;
      timeout|gtimeout)
        i="$(skip_opts "$w" $((i + 1)))"; i=$((i + 1)); continue ;;
      eval)
        # eval runs in THIS shell: its `cd` moves CUR_DIR for the segments after it. A substitution
        # argument (`eval $( … )`) is code too: seg_feeds_code
        seg_feeds_code "$1"
        rest="${words[*]:$((i + 1))}"
        # a `$` expansion in the string (`eval "$X"`): the code it holds was read elsewhere as quoted
        # text (`X='x; git push'`), so it is a stdin shell — the quote-cut re-read finds it
        code_expands "$1" "$rest"
        [ "$depth" -lt 3 ] && cmd_has_publish "$rest" $((depth + 1)) && return 0
        return 1 ;;
    esac
    if [[ "$w" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
      case "$w" in GIT_DIR=*|GIT_WORK_TREE=*) seg_dir="$UNK" ;; esac
      i=$((i + 1)); continue
    fi
    break
  done
  prog="${words[$i]:-}"
  prog="${prog##*/}"            # `/usr/bin/git` -> git
  case "$prog" in
    cd|pushd)
      j=$((i + 1))
      while [ "$j" -lt "${#words[@]}" ]; do
        case "${words[$j]}" in --) j=$((j + 1)); break ;; -?*) j=$((j + 1)) ;; *) break ;; esac
      done
      if [ "$j" -lt "${#words[@]}" ]; then resolve_dir "$seg_dir" "${words[$j]}"; CUR_DIR="$RES_DIR"
      elif [ "$prog" = cd ]; then CUR_DIR="$HOME"
      else CUR_DIR="$UNK"; fi   # bare `pushd` swaps the dir stack (or fails and stays): unknown
      return 1 ;;
    popd) CUR_DIR="$UNK"; return 1 ;;
    git)
      k="$(skip_opts git $((i + 1)))"
      [ "${words[$k]:-}" = "push" ] || return 1
      # git's own directory options between `git` and `push` (`-C` stacks, as git applies it)
      j=$((i + 1))
      while [ "$j" -lt "$k" ]; do
        case "${words[$j]}" in
          -C) resolve_dir "$seg_dir" "${words[$((j + 1))]:-}"; seg_dir="$RES_DIR"; j=$((j + 2)) ;;
          --git-dir|--work-tree) seg_dir="$UNK"; j=$((j + 2)) ;;
          --git-dir=*|--work-tree=*) seg_dir="$UNK"; j=$((j + 1)) ;;
          -c|--namespace|--exec-path|--config-env|--super-prefix|--attr-source) j=$((j + 2)) ;;
          *) j=$((j + 1)) ;;
        esac
      done
      PUB_DIRS[${#PUB_DIRS[@]}]="$seg_dir"; return 0 ;;
    gh)
      i="$(skip_opts gh $((i + 1)))"
      [ "${words[$i]:-}" = "pr" ] || return 1
      # gh's persistent flags (-R/--repo) are also accepted between `pr` and `create`
      i="$(skip_opts gh $((i + 1)))"
      [ "${words[$i]:-}" = "create" ] || return 1
      PUB_DIRS[${#PUB_DIRS[@]}]="$seg_dir"; return 0 ;;
    alias|trap|mapfile|readarray|compgen|complete)
      # an alias value or a trap string is code the shell runs LATER (the alias's next use, the
      # signal), where this pass cannot tell the directory: each argument (an alias's value after its
      # `=`) is unwrapped as a command line with the directory unknown. So is every argument of the
      # builtins that take a command string as an option value (`mapfile` / `readarray -C`,
      # `compgen` / `complete -C`) — deny-leaning: an option or plain word names no publish. A `$` expansion in one
      # (`alias p="$X"`, `trap "$X" EXIT`) is a stdin shell, as for eval (seg_feeds_code too)
      seg_feeds_code "$1"
      j=$((i + 1))
      while [ "$j" -lt "${#words[@]}" ]; do
        w="${words[$j]}"; [ "$prog" = alias ] && w="${w#*=}"
        code_expands "$1" "$w"
        if [ "$depth" -lt 3 ]; then
          save_dir="$CUR_DIR"; CUR_DIR="$UNK"
          cmd_has_publish "$w" $((depth + 1)) && found=0
          CUR_DIR="$save_dir"
        fi
        j=$((j + 1))
      done
      return "$found" ;;
    source|.)
      # `source /dev/stdin` / `. /dev/stdin` runs the commands piped in: a stdin shell (below); so do
      # `source <( … )`, zsh `source =( … )` and `. /dev/fd/3 3<<<'…'` (operand_is_stdin), and a
      # substitution argument (seg_feeds_code)
      operand_is_stdin "${words[$((i + 1))]:-}" && STDIN_SH=1
      seg_feeds_code "$1"
      return 1 ;;
    bash|sh|zsh|dash|ksh)
      # unwrap `<shell> [opts] -c <string>` (also -lc / -ec …): the string is a command line, run in a
      # CHILD shell — it starts in this segment's directory and its own `cd` never leaks back out.
      # A STDIN SHELL — no `-c` string and no script operand (`… | sh`, `bash <<<"…"`), `-s` (its
      # operands are arguments: `bash -s a`), an operand naming stdin (`bash /dev/stdin`, `bash -`),
      # or any shell behind `xargs` (its words come from stdin) — sets STDIN_SH: the text fed to it is
      # code, so cmd_has_publish reads the whole command again quote-blind, target unknown. So does an
      # operand naming a pipe or fd (operand_is_stdin: `bash <( … )`, `bash /dev/fd/3 3<<<'…'`), and a
      # substitution argument (`bash -c "$( … )"`, seg_feeds_code)
      seg_feeds_code "$1"
      j=$((i + 1)); sin=0
      while [ "$j" -lt "${#words[@]}" ]; do
        case "${words[$j]}" in
          --rcfile|--init-file|-o|+o|-O|+O) j=$((j + 2)) ;;
          --) j=$((j + 1)); break ;;
          --*) j=$((j + 1)) ;;
          -*c*)
            [ "$via_xargs" = 1 ] && STDIN_SH=1
            # a `$` expansion in the -c string (`bash -c "$X"`): a stdin shell, as for eval
            code_expands "$1" "${words[$((j + 1))]:-}"
            [ "$depth" -lt 3 ] || return 1
            save_dir="$CUR_DIR"; CUR_DIR="$seg_dir"
            cmd_has_publish "${words[$((j + 1))]:-}" $((depth + 1)) && found=0
            CUR_DIR="$save_dir"
            return "$found" ;;
          -) break ;;
          -*s*|+*s*) sin=1; j=$((j + 1)) ;;   # -s: the commands come from stdin
          -*|+*) j=$((j + 1)) ;;
          *) break ;;
        esac
      done
      [ "$j" -lt "${#words[@]}" ] || sin=1   # no operand: the commands come from stdin
      operand_is_stdin "${words[$j]:-}" && sin=1   # the operand names stdin, a pipe or an fd
      [ "$via_xargs" = 1 ] && sin=1
      [ "$sin" = 1 ] && STDIN_SH=1
      return 1 ;;          # otherwise a script file: not unwrapped (KNOWN LIMIT)
  esac
  return 1
}

# cmd_has_publish <command string> <depth> [fall] — split into simple-command segments and walk EVERY
# one (a later publish may run somewhere an earlier one does not); exit 0 when any is a publish.
# `>|` (noclobber override) is folded to `>` first, and an `&` that belongs to a redirection operator
# (`>&` `<&` `&>`) is swapped for AMP so it never cuts (splitting `git 2>&1 push` there would shear
# the program from its subcommand). A backslash-newline is removed, as the shell does — never made a
# space, which would turn `a\<newline>#b` (the one word `a#b`) into a comment hiding what follows.
# THE SPLIT IS QUOTE-AWARE (scan_cmd, below): ONE reading of the command decides both the segment
# cuts and the parenthesis stack, following the shell's quoting (single quotes literal; inside double
# quotes `\` escapes only `$` `` ` `` `"` `\` and newline). Outside quotes it cuts on && || ; | & and
# newlines, and each `(` / `)` leaves an OPEN / CLOSE line that saves and restores CUR_DIR (an
# unbalanced `)` leaves it unknown). Text inside quotes is an argument: never cut, never a `cd` /
# `pushd` / `popd` / `git -C`, and a quoted plain `(` / `)` neither moves the stack nor sets
# PAREN_UNSURE, so `git commit -m "x; cd /tmp"; git push` is judged where it runs and
# `--title "fix (PRs #324)"` adds no unknown target. The shell's own non-quotes are followed too: a
# word-initial unquoted `#` comment is skipped to its newline (no quote is read in it, and it never
# continues across a backslash-newline), and an escaped character outside quotes (`\'`, `\"`) is text.
# UNTRUSTED CONSTRUCTS — code inside or around quotes that one pass cannot scope: a `$( … )` /
# `$(( … ))` inside double quotes, a quoted code opener (scan_cmd's header: a `$(` / `<(` / `>(` with
# a quoted character, or a `() {` with a quoted space — text bash evaluates later), any backtick (quoted or not), a backslash-escaped `\(` / `\)`
# (quoted or not), an ANSI-C `$'…'`, an unterminated quote, a literal byte of the walk's own markers
# (AMP, OPEN, CLOSE, STK_SEP, QNL), a complex `${…}` (brace_complex), unquoted or in double quotes,
# a `#` right after `)` or a redirect operator (a comment after `( … )`, a word after `$( … )`), and a
# word-initial `#` anywhere but top level. THE COMMENT RULE is fail closed by construction: a `#` is a
# comment only when it starts a word with nothing open — no quote, no unclosed `(` (a subshell, `$( … )`,
# `(( … ))`, `$(( … ))`), no unclosed `[` of an assignment subscript or `$[ … ]` (`m[ #k]=1`), and no
# `${…}`, whose body can only hold a word-initial `#` when it is complex anyway (a space, tab, newline,
# quote or cut character in an unquoted body: `${x:- #}`). Inside anything open it is untrusted.
# Each falls back to the old quote-blind split (mark_parens, then a cut on every separator
# character, quoted or not) AND sets PAREN_UNSURE, which puts an unknown (in-scope) target on PUB_DIRS
# — so `echo "$(git push)"` is still found as a publish, and its directory is not trusted.
# A STDIN SHELL (seg_is_publish: `… | sh`, `bash <<<"…"`, `bash -s a`, `source /dev/stdin`, a shell
# behind `xargs`, a source / shell operand naming a pipe or fd — `source <( … )`, `. /dev/fd/3
# 3<<<'…'` — and an eval / source / shell argument that is a substitution, `eval $( … )`) sets
# STDIN_SH: quoted text fed to it is code, so the whole command is read again by the fallback with
# every quote character made a cut too (each quoted region a command line of its own), target
# unknown — also when the command already fell back. An unquoted `<<` HERE-DOC (not a `<<<` here-string) falls back to the
# quote-blind split with the old PAREN_UNSURE rules (mark_parens) and adds no unknown target of its
# own: here-doc commands read exactly as before (KNOWN LIMIT, header). The fallback is fail CLOSED by
# construction: it can only add cuts (more segments, more publishes found) and unknown targets.
# mark_parens <string> -> MARKED: THE FALLBACK'S paren marking (the old rule, kept whole). <string>
# with each UNQUOTED `(` / `)` replaced by an OPEN / CLOSE line. Quote state follows the shell's
# (single quotes literal; `\` escapes outside single quotes); a paren inside quotes, or an escaped one
# (`\(` quoted or not), is left as text and sets PAREN_UNSURE=1 (fail CLOSED): the fallback's split
# still cuts on it, so a literal `\(cd /tmp\)` would otherwise read as a real `cd`. Any backtick sets
# it too (a `` `cd x` `` substitution).
PAREN_UNSURE=0; STDIN_SH=0
mark_parens() {
  local s="$1" i=0 n="${#1}" c q="" out=""
  # a backtick substitution runs in a subshell like `$( … )`, but its open and close are the same
  # character, so its `cd` cannot be scoped here: any backtick, quoted or not, is untrusted
  case "$s" in *'`'*) PAREN_UNSURE=1 ;; esac
  while [ "$i" -lt "$n" ]; do
    c="${s:$i:1}"
    if [ "$q" = "'" ]; then
      case "$c" in "'") q="" ;; '('|')') PAREN_UNSURE=1 ;; esac
      out="$out$c"
    elif [ "$q" = '"' ]; then
      case "$c" in
        '"') q="" ;;
        '\') out="$out$c"; i=$((i + 1)); c="${s:$i:1}"
             case "$c" in '('|')') PAREN_UNSURE=1 ;; esac ;;
        '('|')') PAREN_UNSURE=1 ;;
      esac
      out="$out$c"
    else
      case "$c" in
        "'"|'"') q="$c"; out="$out$c" ;;
        '\') out="$out$c"; i=$((i + 1)); out="$out${s:$i:1}"
             case "${s:$i:1}" in '('|')') PAREN_UNSURE=1 ;; esac ;;
        '(') out="$out$NL$OPEN$NL" ;;
        ')') out="$out$NL$CLOSE$NL" ;;
        *) out="$out$c" ;;
      esac
    fi
    i=$((i + 1))
  done
  MARKED="$out"
}
# brace_complex <string> <index of the `$` of a `${`> — exit 0 when that `${…}` is COMPLEX (an
# untrusted construct, cmd_has_publish's header): its body, up to the matching `}` (nested `${`
# counted), holds a quote, a backtick, a backslash, a bare `{`, AMP or a character the split cuts on
# (`;` `&` `|` `(` `)` newline), or it has no matching `}`. Inside `${…}` the shell reads nested quotes
# and separators as part of ONE word (`echo "${x:-"; cd /tmp; "}"` prints `; cd /tmp; ` and stays put),
# which a scanner that toggles on quotes would misread as a cut. A plain `${NAME}`, `${NAME:-main}` or
# `${#NAME}` is not complex. A lookahead only: the caller still scans the characters itself, and hands
# over a bounded copy (`${s:$i:2048}`), so a body with no `}` inside that read counts as unmatched.
# <unquoted> = u (a `${` outside quotes): a space or tab in the body is complex too — the scanner would
# read a `#` after it as a comment start, but inside `${…}` the shell does not (`echo ${x:- #}; git push`
# runs the push). A `#` itself needs no rule: in a body it can only start a word after a space, a tab or
# a cut character, all complex (`${#x}`, `${x#y}` stay trusted).
brace_complex() {
  local s="$1" j=$(($2 + 2)) n="${#1}" c d=1 u="${3:-}"
  while [ "$j" -lt "$n" ]; do
    c="${s:$j:1}"
    case "$c" in
      '}') d=$((d - 1)); [ "$d" = 0 ] && return 1 ;;
      '$') [ "${s:$((j + 1)):1}" = '{' ] && { d=$((d + 1)); j=$((j + 1)); } ;;
      "'"|'"'|'`'|'\'|'{'|';'|'&'|'|'|'('|')'|"$NL"|"$AMP") return 0 ;;
      ' '|'	') [ "$u" = u ] && return 0 ;;   # unquoted: a space or tab can start a `#` word
    esac
    j=$((j + 1))
  done
  return 0
}
# scan_cmd <string> -> SCANNED: the quote-aware split (cmd_has_publish's header) — the segments one
# per line, each unquoted `(` / `)` as an OPEN / CLOSE line, a quoted newline carried as QNL.
# SCAN_FALL=1: an untrusted construct was seen (fall back, target unknown). SCAN_HEREDOC=1: an
# unquoted `<<` here-doc (fall back, old PAREN_UNSURE rules); the scan stops there, so the here-doc
# body is never read quote-aware. One pass, `${s:$i:1}` per character, as tokenize.
# QUOTED TEXT IS TRUSTED AS PLAIN TEXT ONLY WHEN IT HOLDS NO CODE OPENER: bash evaluates quoted text
# later in many places (an array subscript in `declare` / `let` / `printf -v` / `$((x))` / `[[ -eq ]]`
# / `${!x}`, `${x@P}`, `PS4` under `set -x`, an exported `BASH_FUNC_f%%='() { … }'`), so a `$(`, `<(`
# or `>(` with either character quoted (single or double quotes, or a backslash), and a `() {` whose
# space is quoted, set SCAN_FALL. The check reads the word's literal characters ACROSS quotes
# (`'$''(…)'` is the word `$(…)`): lc / lf are this character's literal and whether it was quoted,
# p1..p3 / pf the word's previous literals; an unquoted blank or separator ends the word (lr). A plain
# quoted `(` / `)` (`--title "fix (PRs #324)"`) holds no opener and stays trusted (#1030).
SCANNED=""; SCAN_FALL=0; SCAN_HEREDOC=0
scan_cmd() {
  local s="$1" i=0 n="${#1}" c nx q="" out="" acc="" ws=1 b0=-1000 blk="" pd=0 bd=0 wn=0 pwn=0
  local lc lf lr p1="" p2="" p3="" pf=u
  SCAN_FALL=0; SCAN_HEREDOC=0
  while [ "$i" -lt "$n" ]; do
    # a short window: `${s:$i:1}` costs O(length of s) in bash (every locale), so a long command
    # (a PR body) is read through a 264-character copy, refreshed every 256, with the output flushed
    # at each refresh — the pass stays linear. One iteration advances at most 3 (`<<<`), so every
    # read below stays inside the window.
    if [ $((i - b0)) -ge 256 ]; then b0="$i"; blk="${s:$i:264}"; acc="$acc$out"; out=""; fi
    c="${blk:$((i - b0)):1}"; nx="${blk:$((i - b0 + 1)):1}"
    # this character's literal in the word (lc, empty for a quote mark or a removed continuation)
    lc="$c"; lf=q; lr=0
    if [ -n "$q" ]; then
      [ "$c" = "$q" ] && lc=""
      [ "$q" = '"' ] && [ "$c" = '\' ] && case "$nx" in '$'|'`'|'"'|'\') lc="$nx" ;; "$NL") lc="" ;; esac
    else
      lf=u
      case "$c" in
        "'"|'"') lc="" ;;
        ' '|'	'|';'|'|'|'&'|"$NL") lc=""; lr=1 ;;
        '\') if [ "$nx" = "$NL" ]; then lc=""; else lc="$nx"; lf=q; fi ;;
      esac
    fi
    [ "$c" = '`' ] && SCAN_FALL=1   # any backtick, quoted or not: a substitution this pass cannot scope
    [ "$c" = '\' ] && { [ "$nx" = '(' ] || [ "$nx" = ')' ]; } && SCAN_FALL=1   # `\(` / `\)`, quoted or not
    if [ -n "$q" ]; then
      # QUOTED TEXT stays in its segment: never a cut, never a cd, and a plain paren sets no PAREN_UNSURE
      if [ "$c" = "$q" ]; then q=""; ws=0
      elif [ "$c" = "$NL" ]; then c="$QNL"
      elif [ "$c" = ')' ] || [ "$c" = '(' ]; then :   # a quoted plain paren is text (#1030)
      elif [ "$q" = '"' ]; then
        case "$c" in
          '\') case "$nx" in
                 '$'|'`'|'"'|'\') c="$c$nx"; i=$((i + 1)) ;;   # an escape: \" never closes
                 "$NL") c=""; i=$((i + 1)) ;;                    # a line continuation: removed
               esac ;;
          '$') case "$nx" in
                 '(') SCAN_FALL=1 ;;   # a $( or $(( inside double quotes: code in a quote
                 '{') brace_complex "${s:$i:2048}" 0 && SCAN_FALL=1 ;;
               esac ;;
        esac
      fi
      out="$out$c"
    else
      # wn: the current word so far is a word-initial NAME (`m` of `m[ #k]=1`); pwn: before this
      # character. A line continuation is removed from the word, so it keeps wn (`m\<newline>[ #k]=1`)
      pwn="$wn"; [ "$c$nx" = "\\$NL" ] || wn=0
      case "$c" in
        "'"|'"') q="$c"; out="$out$c"; ws=0 ;;
        '\') if [ "$nx" = "$NL" ]; then i=$((i + 1))   # a line continuation: removed, as the shell does
             else out="$out$c$nx"; i=$((i + 1)); ws=0; fi ;;   # an escaped character outside quotes is text
        '#') if [ "$ws" = 2 ]; then
               # right after `)` or a redirect operator: a comment after `( … )` (or a parse error after
               # `>`), but part of the word after `$( … )` — one pass cannot tell, so untrusted
               SCAN_FALL=1
             elif [ "$ws" = 1 ]; then
               # a word-initial `#` is a comment ONLY AT TOP LEVEL — nothing open (cmd_has_publish's
               # header, "the comment rule"): skipped to its newline, no quote read in it. Inside any
               # open construct the shell may read it as text, so one pass cannot tell: untrusted.
               # Open is an unclosed `(` (`(( … ))`, `$(( … ))`, `$( … )`, a subshell) or an unclosed
               # `[` of an assignment subscript or `$[ … ]` (`m[ #k]=1`). A `${…}` needs no rule here:
               # one whose body could hold a word-initial `#` is already complex (brace_complex).
               [ "$pd" -gt 0 ] && SCAN_FALL=1
               [ "$bd" -gt 0 ] && SCAN_FALL=1
               while [ "$i" -lt "$n" ]; do
                 if [ $((i - b0)) -ge 256 ]; then b0="$i"; blk="${s:$i:264}"; acc="$acc$out"; out=""; fi
                 [ "${blk:$((i - b0)):1}" = "$NL" ] && break
                 i=$((i + 1))
               done
               continue
             fi
             out="$out$c"; ws=0 ;;
        '$') case "$nx" in
               "'") SCAN_FALL=1 ;;   # an ANSI-C $'…': its \' does not end it
               '{') brace_complex "${s:$i:2048}" 0 u && SCAN_FALL=1 ;;
               '[') c='$['; i=$((i + 1)); bd=$((bd + 1)) ;;   # a `$[ … ]` arithmetic opens a `[`
             esac
             out="$out$c"; ws=0 ;;
        # an unquoted `[` right after a word-initial NAME (an assignment subscript, `m[ #k]=1`, which
        # the shell reads to its `]` as one word, spaces and `#` included), or inside one already
        # open, opens a `[`; its `]` closes it. Any other `[` (a test `[ … ]`, a glob) opens nothing.
        '[') { [ "$pwn" = 1 ] || [ "$bd" -gt 0 ]; } && bd=$((bd + 1))
             out="$out$c"; ws=0 ;;
        ']') [ "$bd" -gt 0 ] && bd=$((bd - 1))
             out="$out$c"; ws=0 ;;
        '<') case "${blk:$((i - b0)):3}" in
               '<<<') out="$out<<<"; i=$((i + 2)) ;;   # a here-string: its word is read quote-aware
               '<<'*) SCAN_HEREDOC=1; break ;;          # a here-doc: the whole command falls back
               *) out="$out$c" ;;
             esac
             ws=2 ;;
        ';'|'|'|'&'|"$NL") out="$out$NL"; ws=1 ;;   # an unquoted separator cuts
        '(') out="$out$NL$OPEN$NL"; ws=1; pd=$((pd + 1)) ;;
        ')') out="$out$NL$CLOSE$NL"; ws=2; [ "$pd" -gt 0 ] && pd=$((pd - 1)) ;;   # ws 2: a `#` right after it is untrusted (above)
        '>'|"$AMP") out="$out$c"; ws=2 ;;
        ' '|'	') out="$out$c"; ws=1 ;;
        *) case "$c" in
             [A-Za-z_]) { [ "$ws" = 1 ] || [ "$pwn" = 1 ]; } && wn=1 ;;
             [0-9]) wn="$pwn" ;;
           esac
           out="$out$c"; ws=0 ;;
      esac
    fi
    # a code opener spelled with a quoted character (the header above): untrusted
    if [ -n "$lc" ]; then
      case "$lc" in
        '(') case "$p1" in '$'|'<'|'>') { [ "$lf" = q ] || [ "$pf" = q ]; } && SCAN_FALL=1 ;; esac ;;
        '{') [ "$p3$p2$p1" = '() ' ] && SCAN_FALL=1 ;;
      esac
      p3="$p2"; p2="$p1"; p1="$lc"; pf="$lf"
    elif [ "$lr" = 1 ]; then p1=""; p2=""; p3=""; fi
    i=$((i + 1))
  done
  [ -n "$q" ] && SCAN_FALL=1   # an unterminated quote
  SCANNED="$acc$out"
}
cmd_has_publish() {
  local s="$1" depth="${2:-0}" fall="${3:-0}" reread="${4:-0}" sep seg GT='>' LT='<' stk="" any=1 d0="$CUR_DIR"
  # the walk's own marker bytes (AMP, OPEN, CLOSE, STK_SEP, QNL) must never come from the command
  # itself: a literal one could forge a subshell open/close or a quoted newline and move CUR_DIR ->
  # untrusted (fall back), target unknown
  case "$s" in *"$AMP"*|*"$OPEN"*|*"$CLOSE"*|*"$STK_SEP"*|*"$QNL"*) PAREN_UNSURE=1; fall=1 ;; esac
  # replacements are plain variable expansions: bash 3.2 keeps literal quotes in a quoted replacement
  s="${s//">|"/$GT}"
  s="${s//">&"/$GT$AMP}"; s="${s//"<&"/$LT$AMP}"; s="${s//"&>"/$AMP$GT}"
  if [ "$fall" = 0 ]; then
    scan_cmd "$s"
    [ "$SCAN_FALL" = 1 ] && { fall=1; PAREN_UNSURE=1; }
    [ "$SCAN_HEREDOC" = 1 ] && fall=1
  fi
  if [ "$fall" = 1 ]; then
    # THE FALLBACK: the old quote-blind split — backslash-newlines removed (as the shell does: never a
    # space, which would make `a\<newline>#b` a comment), mark_parens, then a cut on every separator
    # character. (scan_cmd reads a backslash-newline itself: a comment does not continue across one.)
    s="${s//\\$NL/}"
    mark_parens "$s"; s="$MARKED"
    for sep in '&&' '||' ';' '|' '&' '(' ')' '`'; do s="${s//"$sep"/$NL}"; done
  else
    s="$SCANNED"
  fi
  while IFS= read -r seg; do
    seg="${seg#"${seg%%[![:space:]]*}"}"
    [ -n "$seg" ] || continue
    if [ "$seg" = "$OPEN" ]; then stk="$CUR_DIR$STK_SEP$stk"; continue; fi
    if [ "$seg" = "$CLOSE" ]; then
      if [ -n "$stk" ]; then CUR_DIR="${stk%%"$STK_SEP"*}"; stk="${stk#*"$STK_SEP"}"; else CUR_DIR="$UNK"; fi
      continue
    fi
    seg_is_publish "$seg" "$depth" && any=0
  done <<EOF
$s
EOF
  # a stdin shell read the quoted text as code: the whole command again, quote-blind, target unknown.
  # For that re-read every quote character is a cut too, so each quoted region is a command line of
  # its own: the quote-blind cut alone leaves `echo "x; git push" | sh` with the word `push" ` (its
  # stray quote swallows the space) and `echo "git push" | sh` with no cut at all, naming no publish.
  # The re-read can only add cuts, segments and publishes, and the target is unknown (fail CLOSED).
  # It runs whenever a stdin shell was seen, in fallback mode too (a backtick, `$'…'`, `\(` or `<<`
  # elsewhere in the command already fell back, and the quote-blind cut alone misses `"x; git push" |
  # sh`); <reread> (the 4th argument) marks the re-read itself, so it never re-reads its own string.
  if [ "$STDIN_SH" = 1 ] && [ "$reread" = 0 ]; then
    PAREN_UNSURE=1; CUR_DIR="$d0"
    seg="$1"; seg="${seg//\"/$NL}"; seg="${seg//\'/$NL}"
    cmd_has_publish "$seg" "$depth" 1 1 && any=0
  fi
  return "$any"
}
BASE_DIR="$(printf '%s' "$PAYLOAD" | jq -r '.cwd // empty' 2>/dev/null)"
case "$BASE_DIR" in /*) [ -d "$BASE_DIR" ] || BASE_DIR="" ;; *) BASE_DIR="" ;; esac
[ -n "$BASE_DIR" ] || BASE_DIR="$PROJ"
CUR_DIR="$BASE_DIR"
cmd_has_publish "$CMD" 0 || allow
# a publish that recorded no directory (a detector that only answers yes/no) is unknown -> in scope
[ "${#PUB_DIRS[@]}" -gt 0 ] || PUB_DIRS[0]="$UNK"
# a quoted `(` / `)` anywhere: the directory walk is not trusted -> an unknown target, in scope
[ "$PAREN_UNSURE" = 1 ] && PUB_DIRS[${#PUB_DIRS[@]}]="$UNK"
# PUB_DIRS is final: from here on the stale rule may judge walk-only roots (header STALE WALK-ONLY ROOTS)
STALE_ARMED=1
[ "$HOST_UNRESOLVED" = 1 ] && deny "guard_unavailable: host-mode.sh missing or gate state dir unresolvable (host mode cannot locate the run's state)"
[ "$RR_OK" = 1 ] || deny "guard_unavailable: run-root.sh missing (the guard cannot tell which checkout holds the run)"
[ "$SESSION_RC" = 3 ] && deny "guard_unavailable: run_root_link_dangling (the project dir $PROJ is a worktree linked to a run root that no longer exists; remove the worktree or re-mark it with run-root.sh mark)"

# (iv-a) PERMISSION FILES — perm_check_dir (defined before step (iii)) on each publish's own checkout;
# an unknown target is checked at BASE_DIR, and a directory that is not a checkout has nothing to publish.
perm_set_pending "$CMD"
perm_checked="$NL"
for pd in "${PUB_DIRS[@]}"; do
  d="$pd"; { [ "$d" = "$UNK" ] || [ ! -d "$d" ]; } && d="$BASE_DIR"
  [ -n "$d" ] && [ -d "$d" ] || continue
  case "$perm_checked" in *"$NL$d$NL"*) continue ;; esac
  perm_checked="$perm_checked$d$NL"
  perm_check_dir "$d"
done
gated_resolve
[ "$GATED" = 1 ] || allow

# ---- which run roots this publish touches (CHECK_ROOTS, header WHERE) ------------------------------
# SESSION_ROOT (or the project dir outside any repo), then the run root of every KNOWN publish dir that
# is inside a checkout — never the repo's first listed worktree — then, when ANY publish dir is
# UNKNOWN, every run root in the repo (lw_repo_run_roots of BASE_DIR, else of the project dir): an
# unknown target is in scope of every live run (owner rule 2026-11-29) — a walk-only root that reads
# STALE excepted (WALK_ROOTS below; header STALE WALK-ONLY ROOTS). A known dir whose link dangles,
# or a repo whose worktrees cannot be listed for an unknown target, denies (fail CLOSED).
CHECK_ROOTS=("$ROOT"); ANY_UNK=0
add_check_root() {
  local _x
  for _x in "${CHECK_ROOTS[@]}"; do [ "$_x" = "$1" ] && return 0; done
  CHECK_ROOTS[${#CHECK_ROOTS[@]}]="$1"
}
for pd in "${PUB_DIRS[@]}"; do
  if [ "$pd" = "$UNK" ] || [ ! -d "$pd" ]; then ANY_UNK=1; continue; fi
  _r="$(lw_run_root "$pd" 2>/dev/null)"; _rc=$?
  case "$_rc" in
    0) add_check_root "$_r" ;;
    3) deny "guard_unavailable: run_root_link_dangling (the publish target $pd is a worktree linked to a run root that no longer exists)" ;;
  esac
done
# WALK_ROOTS: the roots add_unknown_roots adds that were not already in CHECK_ROOTS (not the session's
# root, not a known target's) — the only roots the loop below may pass as STALE.
WALK_ROOTS="$NL"
add_unknown_roots() {
  local _d="$BASE_DIR" _list _rc=0 _r _x _new
  git -C "$_d" rev-parse --git-dir >/dev/null 2>&1 || _d="$PROJ"
  _list="$(lw_repo_run_roots "$_d" 2>/dev/null)" || _rc=$?
  [ "$_rc" = 4 ] && deny "guard_unavailable: cannot list the repo's worktrees for an unknown publish target (git worktree list failed in $_d)"
  while IFS= read -r _r; do
    [ -n "$_r" ] || continue
    _new=1; for _x in "${CHECK_ROOTS[@]}"; do [ "$_x" = "$_r" ] && _new=0; done
    [ "$_new" = 1 ] && WALK_ROOTS="$WALK_ROOTS$_r$NL"
    add_check_root "$_r"
  done <<EOF
$_list
EOF
  return 0
}
[ "$ANY_UNK" = 1 ] && add_unknown_roots

# (iv-b) THE RUN-SPAWN GATE (#937). While an `/automate` driver waits on the report of its
# `/autonomous run` spawn (its sidecar's `next` is `run-result`), a publish in that run's checkout must
# come from the Supervisor the spawn starts: a session OTHER than the one state.md named when the spawn
# was printed (the sidecar's `run_spawn_state_sid`, the floor) that names the publish's branch. Anything
# else — the main thread making the item itself on a new branch, a stale attempt's branch, a closed or
# absent state.md — is refused `automate_run_unrun`, whichever session issues it. A --continue spawn
# records an empty floor (it resumes the session already there), so its own branch passes. The
# spawn's live Supervisor then meets the FINALIZE gate below exactly as before; a finished one (the
# inner /autonomous EVALUATE drain) is allowed.
# Where (per run root $ROOT of the loop below): each publish's own checkout (its toplevel), plus $ROOT
# when that checkout is a worktree of $ROOT's repository — never the repo's first listed worktree, so
# a foreign worktree's own session pushing its own branch is not held by a spawn pending in another
# run root it never touches (that root is in CHECK_ROOTS only when the publish or the session is
# there). A publish outside any checkout, or into another repository with no pending spawn, is not
# this gate's. An unknown target is judged at BASE_DIR (plus $ROOT) and has no branch to match: denied
# (fail CLOSED). When BASE_DIR is not a checkout either, the unknown target is judged at $ROOT and the
# project dir: any spawn pending there denies it. Only a KNOWN directory outside any checkout is
# skipped (nothing to publish there).
# KNOWN LIMITS: the same tripwire limits as the header's (a publish the walk cannot see); state.md is
# agent-written, so a session that rewrites it by hand with a new id and its own branch passes — this
# gate catches skipping the spawn, not forging its evidence; a commit is not gated (it publishes nothing).
run_spawn_gate() {
  local pd d unk top rcommon dcommon roots r sc floor sid sbr br item rid ks ki kst kb st_files sf ok
  rcommon="$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
  for pd in "${PUB_DIRS[@]}"; do
    d="$pd"; unk=0
    if [ "$d" = "$UNK" ] || [ ! -d "$d" ]; then d="$BASE_DIR"; unk=1; fi
    top="$(git -C "$d" rev-parse --path-format=absolute --show-toplevel 2>/dev/null)"
    if [ -z "$top" ]; then
      # an unknown target with no checkout to judge it at falls back to this run root's (and the
      # project dir's) pending spawn: denied, never skipped. A KNOWN directory outside any checkout
      # has nothing to publish: not this gate's.
      [ "$unk" = 1 ] && { root_spawn_pending "$ROOT" || root_spawn_pending "$PROJ"; } && deny "automate_run_unrun: an /automate run spawn is pending in this project ($ROOT / $PROJ) and this publish's target is unknown (the session's directory '${BASE_DIR:-none}' is not a git checkout and the command's directory cannot be resolved). Run the spawn's invocation — Launch Pad, then the Supervisor publishes through FINALIZE — or answer the driver with --result; never publish the item by hand"
      continue
    fi
    roots="$top"
    if [ "$top" != "$ROOT" ]; then
      if [ "$unk" = 1 ]; then roots="$roots$NL$ROOT"
      else
        dcommon="$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
        [ -n "$rcommon" ] && [ "$dcommon" = "$rcommon" ] && roots="$roots$NL$ROOT"
      fi
    fi
    br="$(git -C "$d" branch --show-current 2>/dev/null)"
    while IFS= read -r r; do
      [ -n "$r" ] || continue
      for sc in "$r"/.supervisor/automate/*.next-step.json; do
        [ -f "$sc" ] || continue
        [ "$(jq -r '.next // empty' "$sc" 2>/dev/null)" = "run-result" ] || continue
        floor="$(jq -r '.run_spawn_state_sid // empty' "$sc" 2>/dev/null | tr -cd 'A-Za-z0-9_-')"
        item="$(jq -r '.item // empty' "$sc" 2>/dev/null)"
        rid="${sc##*/}"; rid="${rid%.next-step.json}"
        # the spawn's Supervisor may have written the repo seed or (host mode) the gate-dir copy
        st_files="$r/.supervisor/state.md"
        if [ "$HOST_ON" = 1 ] && [ "$HOST_HELPER_OK" = 1 ]; then
          sf="$(lw_state_md_read "$r" 2>/dev/null)"
          [ -n "$sf" ] && [ "$sf" != "$st_files" ] && st_files="$st_files$NL$sf"
        fi
        ok=0; sid=""; sbr=""
        ks="$STATE_MD"; ki="$SESSION_ID"; kst="$SESSION_STATUS"; kb="$SESSION_BRANCH"
        while IFS= read -r sf; do
          [ -n "$sf" ] && [ -f "$sf" ] || continue
          STATE_MD="$sf"; SESSION_ID=""; SESSION_STATUS=""; SESSION_BRANCH=""
          read_session_block >/dev/null 2>&1 || true
          sid="$SESSION_ID"; sbr="$SESSION_BRANCH"
          [ "$unk" = 0 ] && [ -n "$sid" ] && [ "$sid" != "$floor" ] && [ -n "$br" ] && [ "$br" = "$sbr" ] && { ok=1; break; }
        done <<EOF
$st_files
EOF
        STATE_MD="$ks"; SESSION_ID="$ki"; SESSION_STATUS="$kst"; SESSION_BRANCH="$kb"
        [ "$ok" = 1 ] && continue
        deny "automate_run_unrun: run $rid is waiting on its /autonomous run spawn${item:+ for $item}, and this publish is not that spawn's Supervisor's (publish branch '${br:-unknown}'; state.md names session '${sid:-none}' on '${sbr:-none}'; the session seen at the spawn was '${floor:-none}'). Run the spawn's invocation — Launch Pad, then the Supervisor publishes through FINALIZE — or answer the driver with --result; never publish the item by hand"
      done
    done <<EOF
$roots
EOF
  done
  return 0
}

# (v) session join — names WHO is publishing, for the deny reason only; it never allows (owner
# decision 2026-11-12: a publish that runs in the run's own checkout on the run's own branch is the
# run's publish whichever session issues it). The owner is the run-creation seed `<id>.owner`
# (seed-run-owner.sh) FIRST, the log's first line second (loom_log_owner — reused, never restated);
# where they disagree the seed wins, because the disagreement is a foreign append
# (close-stranded-run.sh's precedence).
# KEPT BYTE-IDENTICAL to the copies in close-stranded-run.sh and build-state.sh
# (`scripts/test-seed-run-owner.sh` asserts all three bodies match).
loom_run_owner_seed() {
  # Echo the `cc_session_id` recorded at run creation, or NOTHING when no seed
  # exists / it carries no owner. Always returns 0 — "no seed" and "cannot
  # tell" are the same answer, and both mean "fall back to the log".
  local _seed="${1:-}"
  [ -n "$_seed" ] && [ -f "$_seed" ] && [ -r "$_seed" ] || return 0
  sed -nE 's/^cc_session_id=//p' "$_seed" 2>/dev/null | head -1 || true
  return 0
}
payload_sid="$(printf '%s' "$PAYLOAD" | jq -r '.session_id // empty' 2>/dev/null | tr -cd 'A-Za-z0-9_-')"

# (vi) scope: only a publish that runs IN this root's own feature-branch run is this run's publish
# (each entry of PUB_DIRS, step (iv)'s walk; any one in scope gates the command). Out of scope -> next
# root: a directory that is not a git checkout (nothing of this repo to publish); a checkout whose run
# root is not $ROOT (ANOTHER repository, or another worktree that is its own run root); a DETACHED
# LINKED worktree (the dispatcher's review-drain sibling, `git push origin HEAD:<ref>`); a checkout on
# a branch other than the `## Session` block's `- branch:` (a drain fix push, or another worktree's own
# branch). HEAD_DIRS collects the in-scope checkouts whose HEAD the marker must match; an unknown
# target is in scope and checked against BASE_DIR.
HEAD_DIRS=()
publish_in_scope() {
  local d="$1" top rr br
  if [ "$d" = "$UNK" ] || [ ! -d "$d" ]; then HEAD_DIRS[${#HEAD_DIRS[@]}]="$BASE_DIR"; return 0; fi
  top="$(git -C "$d" rev-parse --path-format=absolute --show-toplevel 2>/dev/null)"
  [ -n "$top" ] || return 1
  rr="$(lw_run_root "$d" 2>/dev/null)" || return 1
  [ "$rr" = "$ROOT" ] || return 1
  br="$(git -C "$d" branch --show-current 2>/dev/null)"
  [ -z "$br" ] && [ "$top" != "$ROOT" ] && return 1
  [ -n "$SESSION_BRANCH" ] && [ -n "$br" ] && [ "$br" != "$SESSION_BRANCH" ] && return 1
  HEAD_DIRS[${#HEAD_DIRS[@]}]="$d"; return 0
}

# Steps (iv-b)-(vi) for each run root, in order (header WHERE): a root with no live run (after its
# spawn gate) or with no publish in its scope is passed; every root passing allows.
for CR in "${CHECK_ROOTS[@]}"; do
  resolve_root "" "$CR"
  [ "$HOST_ON" = 1 ] && { [ "$HOST_HELPER_OK" != 1 ] || [ "$GATE_UNRESOLVED" = 1 ]; } \
    && deny "guard_unavailable: host-mode.sh missing or gate state dir unresolvable (host mode cannot locate the run's state for $CR)"
  run_spawn_gate
  read_live_session || continue
  # a root reached only by the repo-wide walk that reads STALE is not a live run (header STALE WALK-ONLY ROOTS)
  case "$WALK_ROOTS" in *"$NL$CR$NL"*) [ "$STALE_ARMED" = 1 ] && root_is_stale "$CR" && continue ;; esac

  [ "$HELPER_OK" = 1 ] || deny "guard_unavailable: loom-log-owner.sh missing"
  owner=""
  if [ "$GATE_ABSENT" != 1 ]; then
    owner="$(loom_run_owner_seed "$LOG_DIR/$SESSION_ID.owner" | tr -cd 'A-Za-z0-9_-')"
    [ -n "$owner" ] || owner="$(loom_log_owner "$LOG_DIR/$SESSION_ID.jsonl" | tr -cd 'A-Za-z0-9_-')"
  fi
  if [ -z "$owner" ]; then join="owner unknown"
  elif [ "$owner" = "$payload_sid" ]; then join="this session"
  else join="another session — a publish from the run's checkout on the run's branch is gated for every session"; fi

  HEAD_DIRS=()
  scoped=1
  for pd in "${PUB_DIRS[@]}"; do publish_in_scope "$pd" && scoped=0; done
  [ "$scoped" = 0 ] || continue

  MARKER="$LOG_DIR/$SESSION_ID.finalize-gate"
  [ "$GATE_ABSENT" = 1 ] && MARKER=""   # host mode, no gate dir yet: there is no marker (never `/<id>…`)
  [ -f "$MARKER" ] || deny "$REASON_FIRST (no finalize-gate marker for plugin session $SESSION_ID at run root $ROOT, $join; run: bash \${CLAUDE_PLUGIN_ROOT}/scripts/guard-finalize-publish.sh write-marker)"
  m_check="$(jq -r '.children_check // empty' "$MARKER" 2>/dev/null)"
  m_head="$(jq -r '.head_sha // empty' "$MARKER" 2>/dev/null)"
  case "$m_check" in
    settled|no_identity_rows|skipped) ;;
    *) deny "$REASON_FIRST (finalize-gate marker unreadable or children_check='$m_check')" ;;
  esac
  for hd in "${HEAD_DIRS[@]}"; do
    cur_head="$(git -C "$hd" rev-parse HEAD 2>/dev/null)"
    [ -n "$cur_head" ] && [ "$m_head" = "$cur_head" ] \
      || deny "$REASON_FIRST (HEAD moved since the check: marker ${m_head:-none} != HEAD ${cur_head:-unknown}; re-run write-marker)"
  done
done
allow
