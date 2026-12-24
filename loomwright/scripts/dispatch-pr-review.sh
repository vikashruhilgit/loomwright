#!/usr/bin/env bash
# dispatch-pr-review.sh — POST-/supervisor REVIEW-DRAIN DISPATCHER (review-heal)
#
# Canonical names are coined in skills/review-heal/SKILL.md — consumed VERBATIM here:
#   legacy enable : auto_review: true   in .supervisor/config.json (legacy
#                   .supervisor/notify-config.json still read as a fallback) (or --auto-review)
#   opt-out flag  : --no-auto-review    (suppresses the dispatch entirely)
#   runner agent  : loomwright:review-pr-runner
#   until-mergeable signal (S2-pinned env-var contract — §"Until-Mergeable Dispatch Signal"):
#     LOOMWRIGHT_UNTIL_MERGEABLE     — export "1" by default (opt-out)
#     LOOMWRIGHT_CHECK_WAIT_TIMEOUT  — optional; export when --check-wait-timeout / config set
#     LOOMWRIGHT_REVIEW_CHECK_PATTERN — optional; export when --review-check-pattern / config set
#   until-mergeable opt-out: --no-until-mergeable (or auto_until_mergeable: false; DEFAULT true)
#
# CONTRACT
# --------
#   INVARIANT: ALWAYS exits 0. Called from Supervisor Phase 4.5's completion tail
#   (a LOAD-BEARING path) — it must NEVER hard-fail the tail. Every failure mode
#   (missing claude/jq/config, malformed config, already-dispatched, disabled) is
#   absorbed: log exactly ONE line to stderr and exit 0. Fire-and-forget.
#
#   DISPATCH GATING (config-file-driven, NOT env-var inheritance — AC5). The review
#   drain now dispatches BY DEFAULT after PR creation (AC7) — there is exactly ONE
#   dispatch per PR. It is dispatched UNLESS suppressed:
#     1. SUPPRESSED when --no-auto-review is passed, OR config `.auto_review == false`.
#     2. Otherwise ENABLED (default ON; --auto-review / `.auto_review == true` are the
#        legacy explicit-enable signals, now redundant with the default but still honored).
#   Reading config from a repo-local JSON file (via jq) — rather than an exported
#   env var — sidesteps the known ~/.zshrc env-propagation failure class where a
#   var exported only in an interactive rc never reaches a non-interactive
#   subprocess (same rationale as send-webhook.sh's webhook_url resolution).
#
#   UNTIL-MERGEABLE SIGNAL (AC7 — DEFAULT ON, opt-out). When a dispatch fires, the
#   detached runner is launched with LOOMWRIGHT_UNTIL_MERGEABLE=1 EXPORTED by
#   default, so the runner forwards `--until-mergeable` to its inline /review-pr (the
#   external-channel drain). This is opt-out via --no-until-mergeable OR config
#   `.auto_until_mergeable == false` — when opted out the env var is NOT exported and
#   the runner runs the plain diff-only /review-pr loop. The signal is threaded via
#   ENV VARS (NOT a /review-pr slash string, NOT a new positional) — the --agent
#   runner form has no flag surface, which deliberately avoids the 11.1.1 spawn-depth
#   auto-delegation trap (see skills/review-heal/SKILL.md §"Until-Mergeable Dispatch
#   Signal"). --check-wait-timeout / --review-check-pattern (or their config keys
#   check_wait_timeout / review_check_pattern) are forwarded ONLY when set, via
#   LOOMWRIGHT_CHECK_WAIT_TIMEOUT / LOOMWRIGHT_REVIEW_CHECK_PATTERN.
#
#   COST / RUNAWAY GUARD + ISOLATION LIFECYCLE (AC4a, PINNED ORDER). Two distinct
#   guards key the dispatch off .supervisor/review-dispatch/:
#     - an ATOMIC per-PR LOCK (O_EXCL <pr_hash>.lock/meta) = "someone is dispatching",
#       taken BEFORE the worktree so a concurrent dispatch (step 5.5 vs the
#       PostToolUse hook) loses the race and exits 0. Stale-lock reclaim (pid-dead
#       + no-marker + past-TTL) closes the crash-between-lock-and-marker wedge.
#     - a durable per-PR MARKER (<pr_hash>) = "a dispatch genuinely started",
#       written ONLY AFTER the worktree + RUN_LOG header succeed (never before), so
#       the marker NEVER lies: marker present <=> a dispatch genuinely started, OR
#       step (3b) refused the PR — a REFUSAL MARKER, whose `regime=` field is
#       `trusted_root_refused` or `trusted_root_unreadable` (never `pinned` /
#       `permissive_refused`, the two regimes of a started dispatch). A refusal
#       marker has no `.died` beside it (no runner ever ran, so no reader reports a
#       dead drain) and, like any marker, blocks a re-dispatch of the PR until a
#       human deletes it.
#   PINNED fail-safe order (do NOT reorder): (1) existing-marker-wins exit 0 ->
#   (1b) the usage-budget start check (BUDGET below; a deferral exits 0, NO marker) ->
#   (1c) require the isolation flags (else exit 0, NO marker, `ISOLATION_UNRESOLVED`) ->
#   (2) verify claude launchable (else exit 0, NO marker) -> (2b) verify a headless
#   allowlist-honouring permission regime is pinnable (else exit 0, NO marker,
#   `PERMISSION_REGIME_UNPINNABLE`) -> (2c) verify the folder above the allowlisted
#   scripts is a loomwright plugin root, the one `--plugin-dir` pins (else exit 0, NO
#   marker, `PLUGIN_ROOT_UNRESOLVED`) -> (3) atomic lock -> (3b) the trusted-root
#   refusal (TRUSTED ROOT below: a PR whose diff changes a trusted-root file ⇒
#   `refused: trusted_root_refused`, an unreadable answer ⇒ `trusted_root_unreadable`;
#   either writes its refusal marker, releases the lock, notifies, and exits 0 with NO
#   worktree, NO claude and NO `.died`; a head not present locally releases the lock and
#   exits 0 with NO marker) -> (4) sibling worktree ->
#   (5) RUN_LOG header -> (5b) guard pre-arm (a failed arm ⇒ `refused: test_guard_unarmed`,
#   worktree + lock torn down, NO marker, exit 0 — except host mode's not_applicable reading,
#   which launches) -> (6) marker -> (7) launch wrapper.
#   A given PR is dispatched AT MOST ONCE (re-dispatch on a --continue re-run is
#   blocked by guard (1)). /review-pr NEVER creates a PR, so no review->review
#   recursion.
#
#   TRUSTED ROOT (step 3b — the drain never runs under instructions the PR supplies).
#   After `gh pr view` resolves the head SHA and the base branch (`baseRefName`) and the
#   head is fetched, the dispatcher fetches `origin <base>` and asks
#   `classify-risk.sh --trusted-root origin/<base> <head-sha>` (the ONE trusted-root
#   list and matcher; this file holds no copy). The answer must be a positive "clean":
#   `{"trusted_root": []}`. A non-empty list ⇒ `trusted_root_refused` (the paths, capped,
#   on the log line and in the notification); an unresolved base, a failed base fetch,
#   a missing classifier, empty or unparseable output, or `trusted_root: null`
#   (`unclassifiable: <reason>`) ⇒ `trusted_root_unreadable` (fail CLOSED). Both happen
#   BEFORE the sibling worktree exists, so no file of the head is ever checked out: one
#   stderr `refused:` line (no RUN_LOG exists yet), the refusal marker, the lock
#   released, the best-effort desktop + webhook notification (`drain_refused`), NO PR
#   comment, exit 0. A head SHA not present locally has no answer at all, so it never
#   reaches the worktree either: one stderr `head not present locally` line, the lock
#   released, NO marker (nothing was judged, so a later dispatch may still run), exit 0.
#   Every path to `git worktree add` therefore passes through a clean answer.
#
#   ISOLATION FLAGS (one shared constant, ISOLATION_FLAGS, taken from
#   session-isolation-lib.sh's LW_ISOLATION_FLAGS — the one definition every isolated
#   launcher sources, never written here). Both `claude` invocation sites also carry
#   `--setting-sources user --strict-mcp-config` and never `--mcp-config`: the runner
#   loads the user's settings only (never the worktree's project settings files, which
#   come from the PR head) and no MCP server from the worktree's MCP config.
#   `--plugin-dir` still loads this plugin, which the project settings would otherwise
#   have enabled. With that library missing or empty nothing launches (step (1c):
#   `ISOLATION_UNRESOLVED`, exit 0, NO marker, DRY_RUN included).
#
#   ISOLATED SIBLING WORKTREE (AC1/AC2/AC2b). The detached drain runs in its OWN
#   git worktree — a plugin-owned SIBLING of the primary checkout, OUTSIDE the
#   tracked tree (../{project}-review-{pr_hash_short}), created detached-HEAD at the
#   PR head SHA (`git worktree add --detach <path> <sha>`). This means the drain
#   NEVER shares a working tree/index with the inline Phase 4.5 self-heal — it
#   cannot be swept by an inline `git add -A` and pollutes nothing in `git status`.
#   Detached-HEAD avoids "branch already checked out" when the PR head == the inline
#   session's current branch (the same-branch case). A sibling path (never nested)
#   is what makes the collision the prior 4 PRs kept re-exposing structurally
#   impossible. See skills/review-heal/SKILL.md and agents/supervisor.md step 5.5.
#
#   FRESH DETACHED PROCESS + TRAP-OWNED CLEANUP (AC3). The launch is a brand-new
#   detached HEADLESS `claude -p --plugin-dir <this plugin root> --agent
#   loomwright:review-pr-runner <pr-url>` OS process (`--plugin-dir`: the runner loads
#   THIS copy, the one whose scripts the allowlist admits; see DRAIN_PLUGIN_ROOT), wrapped in a small `bash -c` process that OWNS
#   `trap cleanup EXIT`. On EXIT (normal, error, OR crash) the trap removes ONLY
#   this hash-keyed worktree + lock dir (executable cleanup, NOT a prompt
#   instruction the agent can skip — the exact reliability failure this saga is
#   about). The trap cd's OUT of the worktree and uses `git -C <main-gitdir>` so it
#   never runs from inside the dir being deleted. A fresh OS process means the
#   runner is the MAIN agent of its own session and can spawn child agents
#   (code-reviewer / fix worker) — see skills/review-heal/SKILL.md "Two entry
#   senses of fresh" (a). `-p` does NOT make the runner a subagent.
#
#   `-p`/--print is REQUIRED (mirrors dispatch-pr-postmortem.sh's fix in PR #63).
#   `--agent` ONLY selects which agent — it does NOT switch to headless mode; the
#   session is interactive by default (`claude --help`: "starts an interactive
#   session by default, use -p/--print for non-interactive output"). Detached with
#   stdin from /dev/null and no TTY, the no-`-p` form is fragile: depending on the
#   Claude Code version it can hang on the first permission prompt (no TTY to answer
#   it) rather than exit. `-p` runs the prompt non-interactively, makes permission
#   handling deterministic (auto-deny instead of a blocking prompt), and exits.
#
#   PERMISSIONS — pinned, never inherited (red-team-hardening item 01, decisions R1/R2).
#   Both `claude` invocation sites (the DRY_RUN_DISPATCH diagnostic printf below, and
#   the real launch inside the WRAPPER heredoc) read the SAME shared constant/functions
#   — `PERMISSION_MODE` ("dontAsk" — verified against a real `claude --help` run this
#   session, CLI 2.1.278: "dontAsk - Don't prompt for permissions, deny if not
#   pre-approved" — the one headless mode that honours an explicit --allowedTools
#   allowlist without ever auto-approving beyond it, unlike `auto`/`acceptEdits`/
#   `bypassPermissions`),
#   `build_disallowed_tools()` (the `DISALLOWED_TOOLS` base: WebFetch, WebSearch, and
#   edits to the worktree's git pointer, its host-tool settings dir and its MCP config;
#   a REVIEW-ONLY drain — a fork PR, or `regime=permissive_refused` — adds
#   `Bash(git push:*)`), and `build_allowed_tools()` (Read, Grep, Glob, Task,
#   `Edit(./**)` scoped to the drain worktree, `Bash(git fetch|checkout|add|commit:*)`,
#   the EXACT read-only `Bash(git rev-parse HEAD)` (a routed fix worker's pre-launch commit),
#   — path-scoped file rules are `Edit(<path>)` ONLY: the CLI matches file permission
#   checks against Edit rules for every file-editing tool (Write included) and ignores
#   a path-scoped `Write(<path>)` rule with a startup warning, so a `Write(...)` entry
#   in either list protects or grants nothing (probe: fixtures/drain-allowlist-probe.json
#   `edit_rules_cover_write`),
#   the EXACT `Bash(git push origin HEAD:<head-ref>)` — NEVER a bare or wildcarded
#   `git push` — `Bash(gh pr view|diff|comment:*)`, the two read-only CI reads
#   (`DRAIN_CI_READS`: `gh run view` and `gh pr checks`, each a `:*` prefix rule, in every drain;
#   no other `gh run` subcommand), the default test entry points (`DRAIN_TEST_COMMANDS`: the
#   checkout's `bash scripts/ci-local.sh --affected` prefix rule and `bash loomwright/scripts/test-<name>.sh`
#   with or without arguments; normal drains only), `Bash(jq *)`, one absolute-path
#   `Bash(bash <scripts>/<name> *)` per drain script (GitHub API reads via the
#   read-only `drain-gh-read.sh`; NO raw `gh api` entry, which would admit a merge; the claim entries: exactly seven
#   `<scripts>/pr-claim.sh <sub> *` — assert, scope, holder, session-check, take, renew-if-due, release;
#   the routed seats' launchers `adapters/providers/write-run.sh` and `lens-run.sh` and the
#   read-only `resolve-routing.sh` are drain scripts like the rest), one absolute-path
#   `Edit(/<dir>/**)` for the per-dispatch seat scratch dir (step ⑥b:
#   `LOOMWRIGHT_DRAIN_SEAT_DIR`, where a routed fix worker writes its write-run.sh prompt and
#   --out files outside the checkout; real launch only, removed by the trap),
#   plus any test/lint runner double-declared in BOTH
#   `.supervisor/config.json .drain_allowed_commands[]` (repo scope) AND the user-scope
#   `~/.claude/loomwright/drain-allowlist.json` for this repo slug — a repo-only entry
#   is ignored with one log line, decision R2: an opt-in never lives in a file the repo
#   alone can write). A REVIEW-ONLY drain (the same predicate that exports
#   `LOOMWRIGHT_PR_IS_FORK=1`, `drain_review_only`) gets no write rule at all: no
#   `Edit(./**)`, no `git add` / `git commit` / `git push`, no write-run.sh, no
#   release-refold.sh (it commits and runs the checkout's bump-version.sh), no
#   default test entry point and no double-declared test/lint runner (each runs the
#   checkout's code) and no seat scratch dir; the two CI reads stay — its push is
#   denied by the tool list, not only by the driver's step
#   choice. If this `claude` build's `--help` no longer advertises a headless
#   allowlist-honouring mode (`--permission-mode` / `dontAsk` / `--allowedTools` /
#   `--disallowedTools` all present), the dispatcher exits 0 printing
#   `PERMISSION_REGIME_UNPINNABLE` and does NOT dispatch (decision R1 — refuse, don't
#   guess; checked only on the real, claude-present path — DRY_RUN stays
#   claude-independent by design).
#
#   REGIME PROBE (decision R1/R2 — refuse under a permissive AMBIENT default, in
#   addition to the pin above). Before dispatch, resolve the effective
#   `permissions.defaultMode` the way Claude Code does: project LOCAL settings
#   (`.claude/settings.local.json`) > project SHARED settings (`.claude/settings.json`)
#   > user settings (`~/.claude/settings.json`) — the first tier that DEFINES a
#   non-null `defaultMode` wins. If it resolves to a bypass/auto-approve mode (`auto`,
#   `acceptEdits`, `bypassPermissions`) — or ANY tier's file exists but is unreadable (permission
#   denied) or malformed JSON, which is ALWAYS treated as permissive, fail CLOSED,
#   never assumed safe — the dispatcher still dispatches (fail-and-forget invariant is
#   preserved) but degrades to review-only via the SAME `LOOMWRIGHT_PR_IS_FORK=1`
#   semantics a fork PR gets, and records `regime=permissive_refused` in the durable
#   marker. The one opt-out, `LOOMWRIGHT_DRAIN_ALLOW_PERMISSIVE=1`, must be set in the
#   DISPATCHER'S OWN process env — it is documented in HOOKS.md and
#   ARCHITECTURE_CONTRACTS.md but is NEVER written into any prompt file, any log line
#   the model reads, or any `.supervisor/` file (decision R2), so the model itself can
#   never discover or recommend the escape hatch. No settings file at any tier (a
#   fresh sandbox) resolves to "unset", which is NOT permissive — the built-in
#   interactive default is a prompt mode, not an auto-approve one.
#
#   BUDGET (step 1b, usage budget B). A detached drain is a unit Loomwright starts
#   outside /automate, so it is checked once, before the lock: `automate-budget.sh
#   check --kind drain-round --pr <url> --cant-ask` (a dispatch can never ask). Its
#   `line=` values are logged. `decision=defer` (does not fit) ⇒ the deferral file
#   .supervisor/review-dispatch-deferred/<pr_hash> (`pr_url=`, `resume_at=`,
#   `binding=`, `ts=` lines), one `REVIEW_HEAL_RESULT` block on stdout with
#   `decision: budget_deferred` (the PR untouched, the hint `/review-pr <url>` after
#   the resume time), nothing spawned, NO marker, exit 0. The deferral lives in its
#   OWN directory: every whole-directory reader of .supervisor/review-dispatch/
#   (Supervisor's until_mergeable_dispatched awk, the completion tail's, and
#   build-insights.sh's missing-drain reconciliation) must never read the PR as
#   dispatched, and a later dispatch is never blocked by existing-marker-wins. Any
#   other answer dispatches as before (fail-open). No check at all when
#   LOOMWRIGHT_RUN_ID is set (a dispatch inside /automate is a running step; the
#   check itself also answers start, no call, under a live /automate run lock of
#   the caller's own session — automate-budget.sh RUNNING STEP); with
#   no budget source or the kill switch the check makes no call (no `fit`, no
#   `gh pr view`), so the PR-create hook waits on nothing new.
#
# USAGE
#   dispatch-pr-review.sh <pr-url> [--no-auto-review|--auto-review] \
#       [--no-until-mergeable] [--check-wait-timeout N] [--review-check-pattern <glob>]
#   dispatch-pr-review.sh --pr-url <pr-url> [--no-auto-review|--auto-review] \
#       [--no-until-mergeable] [--check-wait-timeout N] [--review-check-pattern <glob>]
#
# ENV (test/escape hatches — all optional)
#   LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN=1
#     When set non-empty, the gating decision runs to completion but the real
#     `claude` process is NOT launched; instead the would-be command is printed
#     to stdout as `DRY_RUN_DISPATCH: <cmd>` and the marker is still written.
#     Used by test-dispatch-pr-review.sh so the self-test never spawns claude.
#   LOOMWRIGHT_CLAUDE_BIN
#     Override the claude binary name (default `claude`). Lets a test point at a
#     stub on PATH if it ever wants to exercise the launch path.
#
# Style/structure mirrors send-webhook.sh (sibling fire-and-forget wrapper).

set -u
# Intentionally NO `set -e` / pipefail — wrapper must absorb every child failure.

log() { printf 'dispatch-pr-review: %s\n' "$1" >&2; }

# Back-compatible config path: prefer the new .supervisor/config.json, fall back
# to the legacy .supervisor/notify-config.json (new path wins when both exist).
# Resolution is file-level, not a key merge: a partial config.json shadows the legacy file entirely, so migrate the whole file.
CONFIG_FILE=".supervisor/config.json"
[ -r "$CONFIG_FILE" ] || CONFIG_FILE=".supervisor/notify-config.json"
DISPATCH_DIR=".supervisor/review-dispatch"
LOG_DIR=".supervisor/logs"
CLAUDE_BIN="${LOOMWRIGHT_CLAUDE_BIN:-claude}"
RUNNER="loomwright:review-pr-runner"
DRY_RUN="${LOOMWRIGHT_REVIEW_DISPATCH_DRY_RUN:-}"

# ---- Parse args -------------------------------------------------------------
# First bare (non-flag) argument is treated as the PR URL. --pr-url <url> also
# supported. --no-auto-review / --auto-review set the suppress/force signals.
# --no-until-mergeable opts out of the default until-mergeable signal;
# --check-wait-timeout / --review-check-pattern thread the optional tuning vars.
PR_URL=""
SUPPRESS=0            # --no-auto-review seen
FORCE=0               # --auto-review seen
NO_UNTIL_MERGEABLE=0  # --no-until-mergeable seen
CHECK_WAIT_TIMEOUT="" # --check-wait-timeout value (CLI overrides config)
REVIEW_CHECK_PATTERN="" # --review-check-pattern value (CLI overrides config)

while [ $# -gt 0 ]; do
  case "$1" in
    --pr-url)
      PR_URL="${2:-}"
      shift; [ $# -gt 0 ] && shift
      ;;
    --pr-url=*)
      PR_URL="${1#--pr-url=}"
      shift
      ;;
    --no-auto-review)
      SUPPRESS=1
      shift
      ;;
    --auto-review)
      FORCE=1
      shift
      ;;
    --no-until-mergeable)
      NO_UNTIL_MERGEABLE=1
      shift
      ;;
    --check-wait-timeout)
      CHECK_WAIT_TIMEOUT="${2:-}"
      shift; [ $# -gt 0 ] && shift
      ;;
    --check-wait-timeout=*)
      CHECK_WAIT_TIMEOUT="${1#--check-wait-timeout=}"
      shift
      ;;
    --review-check-pattern)
      REVIEW_CHECK_PATTERN="${2:-}"
      shift; [ $# -gt 0 ] && shift
      ;;
    --review-check-pattern=*)
      REVIEW_CHECK_PATTERN="${1#--review-check-pattern=}"
      shift
      ;;
    --*)
      # Unknown flag — ignore (forward compat).
      shift
      ;;
    *)
      # First bare argument is the PR URL; later bare args ignored.
      [ -z "$PR_URL" ] && PR_URL="$1"
      shift
      ;;
  esac
done

# ---- Opt-out short-circuit --------------------------------------------------
if [ "$SUPPRESS" -eq 1 ]; then
  log "--no-auto-review passed — review-drain dispatch suppressed"
  exit 0
fi

# ---- Require a PR URL -------------------------------------------------------
if [ -z "$PR_URL" ]; then
  log "no PR URL supplied — nothing to dispatch"
  exit 0
fi

# ---- Pinned permission regime (red-team-hardening item 01, decisions R1/R2) --
# PERMISSION_MODE / DISALLOWED_TOOLS are STATIC constants (DISALLOWED_TOOLS is the
# deny list's base); the allow and deny lists are built by ONE shared function each
# (build_allowed_tools, build_disallowed_tools) so BOTH invocation sites — the
# DRY_RUN_DISPATCH diagnostic printf below and the real launch inside the WRAPPER
# heredoc further down — read the identical construction, review-only narrowing
# included. Never two independently-typed strings (see header PERMISSIONS section).
PERMISSION_MODE="dontAsk"
# ISOLATION_FLAGS (header ISOLATION FLAGS): word-split on purpose at both sites; no value holds a space or a glob.
# The value comes from session-isolation-lib.sh, the one definition every isolated launcher sources; a missing
# or empty library launches nothing (step ①c below — fail CLOSED: never an unisolated session).
ISOLATION_FLAGS=""
# shellcheck source=session-isolation-lib.sh disable=SC1091
. "$(dirname "$0")/session-isolation-lib.sh" 2>/dev/null && ISOLATION_FLAGS="${LW_ISOLATION_FLAGS:-}"
DISALLOWED_TOOLS="WebFetch,WebSearch,Edit(./.git),Edit(./.git/**),Edit(./.claude/**),Edit(./.mcp.json)"
# IS_FORK (step ④) and SEAT_DIR (step ⑥b) are read by drain_review_only / build_allowed_tools,
# which the DRY_RUN preview calls BEFORE either step runs. Both are blanked here, so an ambient
# IS_FORK / SEAT_DIR in the caller's environment can neither narrow the preview nor add an
# Edit rule to it: the preview builds the lists from this script's own state only.
IS_FORK=""; SEAT_DIR=""

# drain_allowed_commands_extra — doubly-declared test/lint runners (decision R2).
# Repo-scope `.drain_allowed_commands[]` in $CONFIG_FILE is honored ONLY for the
# commands that ALSO appear in the user-scope allowlist
# ~/.claude/loomwright/drain-allowlist.json under this repo's "<owner>/<repo>"
# slug (parsed from $PR_URL). A repo-only command is ignored with one log line —
# an opt-in never lives in a file the repo alone can write. Prints a leading
# comma-prefixed ",Bash(cmd:*),..." fragment, or nothing.
drain_allowed_commands_extra() {
  command -v jq >/dev/null 2>&1 || { printf ''; return 0; }
  [ -r "$CONFIG_FILE" ] || { printf ''; return 0; }
  local repo_cmds
  repo_cmds="$(jq -c '.drain_allowed_commands // []' "$CONFIG_FILE" 2>/dev/null || echo '[]')"
  case "$repo_cmds" in ''|'[]'|'null') printf ''; return 0 ;; esac
  local user_file="${HOME:-}/.claude/loomwright/drain-allowlist.json"
  if [ ! -r "$user_file" ]; then
    log "drain_allowed_commands present in $CONFIG_FILE but no readable user-scope $user_file — ignoring repo-only entries"
    printf ''
    return 0
  fi
  local slug user_cmds allowed ignored
  slug="$(printf '%s' "$PR_URL" | sed -n 's#.*github\.com/\([^/]*/[^/]*\)/pull/.*#\1#p')"
  user_cmds="$(jq -c --arg slug "$slug" '(.[$slug] // [])' "$user_file" 2>/dev/null || echo '[]')"
  allowed="$(jq -r -n --argjson repo "$repo_cmds" --argjson user "$user_cmds" \
    '($repo - ($repo - $user)) | map("Bash(" + . + ":*)") | join(",")' 2>/dev/null || true)"
  ignored="$(jq -c -n --argjson repo "$repo_cmds" --argjson user "$user_cmds" \
    '($repo - ($repo - $user)) as $ok | [ $repo[] | select( ([.] | inside($ok)) | not ) ]' 2>/dev/null || echo '[]')"
  if [ "$ignored" != "[]" ] && [ -n "$ignored" ]; then
    log "repo-only drain_allowed_commands ignored (not in user-scope drain-allowlist.json for $slug): $ignored"
  fi
  [ -n "$allowed" ] && printf ',%s' "$allowed"
  return 0
}

# DRAIN_SCRIPTS — the plugin scripts the drain runs (review-heal invokes each as
# `bash "<plugin-root variable>/scripts/<name>"`). The runner's prompt reaches the
# model with that variable already expanded, so the command text carries
# an ABSOLUTE path, and a rule must name that path: a rule containing a literal
# `${...}` never matches (probed, scripts/fixtures/drain-allowlist-probe.json).
# Each script gets its own rule — a `scripts/*` glob would also admit
# `scripts/../<anything>`. automate-helpers.sh is listed separately because it
# also holds `gate-eval`, the sanctioned merge executor: only its
# `escalation-cause` subcommand is admitted. Adding a script call to the drain
# prose without adding it here fails test-dispatch-pr-review.sh (drift guard).
# review-heal-next-step.sh is the drain loop's driver (automate-speed/12): the
# runner calls it, and it runs the other drain scripts itself as subprocesses.
# The routed seats (docs/PROVIDER_ROUTING.md): the runner resolves its reviewer seats
# with resolve-routing.sh (read-only), a routed reviewer runs lens-run.sh, a routed
# fix worker runs write-run.sh. The drift guard's `scripts/<name>` grep cannot see a
# nested `adapters/providers/` path, so test-dispatch-pr-review.sh pins these by name.
# DRAIN_WRITE_SCRIPTS is the subset a review-only drain drops (build_allowed_tools).
DRAIN_SCRIPTS="drain-gh-read.sh drain-rounds.sh drain-subfloor-decision.sh fix-floor.sh wait-for-checks.sh ci-run-probe.sh classify-bot-review.sh wrap-external-text.sh rules-gate-verdict.sh release-refold.sh guard-arm.sh notify-desktop.sh send-webhook.sh dispatch-pr-postmortem.sh review-heal-next-step.sh checks-rollup.sh resolve-routing.sh adapters/providers/lens-run.sh adapters/providers/write-run.sh"
# release-refold.sh is a write script too: it runs `git add` + `git commit` and executes the
# CHECKOUT's own scripts/bump-version.sh --refold (on a fork PR, code the PR author wrote, run
# with the operator's credentials — a child process the push deny rule cannot see).
# Its one caller is the fix worker's same-repo push step, which a review-only drain never runs.
DRAIN_WRITE_SCRIPTS="adapters/providers/write-run.sh release-refold.sh"
DRAIN_SCRIPT_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
# DRAIN_PLUGIN_ROOT — the plugin copy the runner LOADS, pinned with --plugin-dir at
# both invocation sites. Every allowlisted script rule names DRAIN_SCRIPT_DIR, while
# the runner's prompt names `<plugin root>/scripts/...` with the root of whichever
# copy it loaded. Without --plugin-dir that was the INSTALLED copy, so a dispatch from
# a repo checkout ran installed-version prompts whose script calls named a folder the
# allowlist did not admit (every call refused until the model guessed the checkout
# path). --plugin-dir REPLACES the installed copy of the same name (source
# `loomwright@inline`) and `--agent loomwright:review-pr-runner` still resolves
# (probed: fixtures/drain-plugin-dir-probe.json), so prompts, scripts and allowlist
# are one copy. Never widen the allowlist to a second folder instead. The real launch
# refuses (PLUGIN_ROOT_UNRESOLVED, step ②c) when this is not a loomwright plugin root.
DRAIN_PLUGIN_ROOT="$(cd "$DRAIN_SCRIPT_DIR/.." 2>/dev/null && pwd)"
# DRAIN_CI_READS — the two read-only CI reads, in EVERY drain (review-only included: a drain that cannot fix
# needs them most, to say why a check is red). Only `view` of `gh run`: rerun, cancel and delete stay refused,
# and there is still no raw `gh api` (drain-gh-read.sh is the API read path). Probed under dontAsk:
# drain-allowlist-probe.json `default_ci_reads_and_tests`.
DRAIN_CI_READS="Bash(gh run view:*),Bash(gh pr checks:*)"
# DRAIN_TEST_COMMANDS — the default test entry points, NORMAL drains only (each runs the checkout's code,
# which on a fork PR is the author's). Plugin code, not a repo file, so decision R2 holds: a repo alone still
# cannot widen the list. The affected plan only, never the full ci-local.sh pool; the suite rule needs both
# forms, because a `*` inside the path makes the trailing ` *` need at least one argument (probed, same arm).
# A rule naming a path another repo does not have grants nothing there.
DRAIN_TEST_COMMANDS="Bash(bash scripts/ci-local.sh --affected:*),Bash(bash loomwright/scripts/test-*.sh),Bash(bash loomwright/scripts/test-*.sh *)"

# build_allowed_tools <head_ref> — the single shared construction for the
# heal loop's exact tool needs. $1 is the resolved PR head ref for the scoped
# push entry, or the literal placeholder token "HEAD_REF" when not yet resolved
# (the DRY_RUN preview runs BEFORE step ④ resolves it — never a bare `git push`
# either way, only a not-yet-substituted token in the preview).
#
# Every rule shape here is one the real CLI was probed to honour (fixture above):
#   - NO raw `gh api` entry of any kind. `Bash(gh api graphql:*)` admits a
#     mergePullRequest mutation and `gh api repos/...` admits `-X PUT .../merge`;
#     GitHub API reads go through drain-gh-read.sh, read-only by construction.
#   - Write/Edit are scoped to the drain worktree (`./**`, the launch cwd). The
#     runner itself still cannot edit (its frontmatter disallows Write/Edit);
#     these reach the `general-purpose` fix worker it spawns, which inherits this
#     allowlist. DISALLOWED_TOOLS fences off the files that would re-point git or
#     re-grant permissions mid-session (the git pointer, the settings dir, the
#     MCP config).
#   - The push entry is EXACT: `git push origin HEAD:<head_ref>` is the one shape
#     review-heal §"Fork-aware push" prescribes. No trailing wildcard, so no
#     extra refspec (`... main`) and no `--force` can ride along.
#   - No `*` before a trailing `:*`: the legacy prefix form treats it as a
#     literal character, so `Bash(gh api repos/*:*)` matched nothing.
#   - The seat scratch dir (SEAT_DIR, step ⑥b) is one absolute-path rule,
#     `Edit(/<abs dir>/**)` — a leading `//` is the CLI's absolute-path form (a single
#     `/` is relative to the project root); probed, drain-allowlist-probe.json
#     `absolute_path_edit_rule`. Present only when the dir exists (real launch).
#   - `Bash(git rev-parse HEAD)` is EXACT (no wildcard) and read-only: a routed fix worker
#     records the pre-launch commit with it (docs/PROVIDER_ROUTING.md §"Edit-step procedure"
#     step 2) so a failed post-edit step can run `write-run.sh --restore <sha>` (step 5).
#     Normal drains only: a review-only drain runs no write seat. Its admission under
#     dontAsk is pinned by test 57's list shape only, not by a live probe.
#   - REVIEW-ONLY (drain_review_only): no Edit(./**), no git add/commit/push, no
#     DRAIN_WRITE_SCRIPTS entry (write-run.sh, release-refold.sh), no seat dir rule, no
#     DRAIN_TEST_COMMANDS entry and no drain_allowed_commands_extra runner (a test/lint
#     runner executes the checkout's code — on a fork PR, the PR author's); reads (the
#     DRAIN_CI_READS pair included), PR comments and the other plugin scripts stay.
#     build_disallowed_tools adds the push deny.
# drain_review_only — the ONE review-only predicate: a fork PR (IS_FORK, read at step ④)
# or a refused permission regime. On the DRY_RUN path IS_FORK is still the blank set beside
# DISALLOWED_TOOLS (step ④ has not run), so the preview narrows on REGIME_REFUSED alone (the
# same as its LOOMWRIGHT_PR_IS_FORK=1).
drain_review_only() { [ "${IS_FORK:-}" = "true" ] || [ "$REGIME_REFUSED" -eq 1 ]; }
build_disallowed_tools() {
  if drain_review_only; then printf '%s,Bash(git push:*)' "$DISALLOWED_TOOLS"; else printf '%s' "$DISALLOWED_TOOLS"; fi
}
build_allowed_tools() {
  local href="${1:-HEAD_REF}" s scripts="" ro=0
  drain_review_only && ro=1
  for s in $DRAIN_SCRIPTS; do
    if [ "$ro" -eq 1 ]; then case " $DRAIN_WRITE_SCRIPTS " in *" $s "*) continue ;; esac; fi
    scripts="${scripts},Bash(bash ${DRAIN_SCRIPT_DIR}/${s} *)"
  done
  scripts="${scripts},Bash(bash ${DRAIN_SCRIPT_DIR}/automate-helpers.sh escalation-cause *)"
  # the test-integrity backstop's escape hatch: only its `restore` subcommand (it writes back
  # arm-time bytes, never re-baselines), so a latched drain can run the exact command its
  # block reason names — guard-backstop.sh prints that command with bare path words when they
  # are path-safe, so this prefix rule matches it.
  scripts="${scripts},Bash(bash ${DRAIN_SCRIPT_DIR}/guard-backstop.sh restore *)"
  # the PR claim: exactly SEVEN pr-claim.sh subcommands, each anchored to the
  # plugin's own absolute path (never a bare name a repo could shadow) — the
  # driver's claim prelude (scope, holder, session-check, take), the per-round
  # renew-if-due, the exit release, and the fix worker's pre-push assert. No
  # other subcommand (no plain renew) and no raw `gh api`; test 49 proves the
  # match rule denies an eighth subcommand and a same-named script elsewhere.
  for s in assert scope holder session-check take renew-if-due release; do
    scripts="${scripts},Bash(bash ${DRAIN_SCRIPT_DIR}/pr-claim.sh ${s} *)"
  done
  if [ "$ro" -eq 1 ]; then
    printf 'Read,Grep,Glob,Task,Bash(git fetch:*),Bash(git checkout:*),Bash(gh pr view:*),Bash(gh pr diff:*),Bash(gh pr comment:*),%s,Bash(jq *)%s' \
      "$DRAIN_CI_READS" "$scripts"
    return 0
  fi
  [ -z "${SEAT_DIR:-}" ] || scripts="${scripts},Edit(/${SEAT_DIR}/**)"
  printf 'Read,Grep,Glob,Task,Edit(./**),Bash(git fetch:*),Bash(git checkout:*),Bash(git add:*),Bash(git commit:*),Bash(git rev-parse HEAD),Bash(git push origin HEAD:%s),Bash(gh pr view:*),Bash(gh pr diff:*),Bash(gh pr comment:*),%s,%s,Bash(jq *)%s%s' \
    "$href" "$DRAIN_CI_READS" "$DRAIN_TEST_COMMANDS" "$scripts" "$(drain_allowed_commands_extra)"
}

# ---- Regime probe (decision R1 — refuse under a permissive ambient default) --
# Resolve permissions.defaultMode the way Claude Code does: project LOCAL
# settings > project SHARED settings > user settings — first tier that DEFINES
# a non-null defaultMode wins; a tier that exists but sets no defaultMode falls
# through. Missing jq, or a tier whose file exists but is unreadable/malformed,
# is treated as unreadable => permissive => refused (fail CLOSED).
REGIME_MODE=""
REGIME_UNREADABLE=0
if ! command -v jq >/dev/null 2>&1; then
  REGIME_UNREADABLE=1
else
  for _settings_f in ".claude/settings.local.json" ".claude/settings.json" "${HOME:-}/.claude/settings.json"; do
    [ -n "$_settings_f" ] || continue
    if [ -e "$_settings_f" ]; then
      if [ ! -r "$_settings_f" ]; then
        REGIME_UNREADABLE=1
        break
      fi
      _settings_raw="$(cat "$_settings_f" 2>/dev/null || true)"
      if ! printf '%s' "$_settings_raw" | jq -e . >/dev/null 2>&1; then
        REGIME_UNREADABLE=1
        break
      fi
      _mode="$(printf '%s' "$_settings_raw" | jq -r '.permissions.defaultMode // empty' 2>/dev/null || true)"
      if [ -n "$_mode" ]; then
        REGIME_MODE="$_mode"
        break
      fi
    fi
  done
fi

PERMISSIVE=0
case "$REGIME_MODE" in
  auto|acceptEdits|bypassPermissions) PERMISSIVE=1 ;;
esac
[ "$REGIME_UNREADABLE" -eq 1 ] && PERMISSIVE=1

REGIME_REFUSED=0
REGIME_LABEL="pinned"
if [ "$PERMISSIVE" -eq 1 ] && [ "${LOOMWRIGHT_DRAIN_ALLOW_PERMISSIVE:-}" != "1" ]; then
  REGIME_REFUSED=1
  REGIME_LABEL="permissive_refused"
  log "permission regime resolved permissive (mode='${REGIME_MODE:-<unreadable>}') — degrading to review-only (LOOMWRIGHT_PR_IS_FORK=1)"
fi

# Timestamp/pid resolved early (needed by both the DRY_RUN marker write below
# and the real RUN_LOG/marker writes further down).
DISPATCH_PID="$$"
NOW_EPOCH="$(date -u +%s 2>/dev/null || echo 0)"
TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ 2>/dev/null || echo unknown)"

# ---- Resolve enable signal (DEFAULT ON — AC7) -------------------------------
# The review drain now dispatches BY DEFAULT after PR creation. It is suppressed
# ONLY by --no-auto-review (handled above) OR config `.auto_review == false`.
# --auto-review / `.auto_review == true` are the legacy explicit-enable signals —
# now redundant with the default-ON behavior but still honored (they never DISABLE).
# Config is read via jq (NOT env var) — see header AC5 rationale.
ENABLED=1
if [ "$FORCE" -ne 1 ] && [ -r "$CONFIG_FILE" ] && command -v jq >/dev/null 2>&1; then
  # Read the RAW value (NOT `// empty`) — `.auto_review // empty` coerces the falsy
  # boolean `false` to empty, which would silently FAIL to suppress (the very case
  # this gate must honor). Test against the literal "false".
  AUTO_REVIEW="$(jq -r '.auto_review' "$CONFIG_FILE" 2>/dev/null || true)"
  if [ "$AUTO_REVIEW" = "false" ]; then
    ENABLED=0
  fi
fi

if [ "$ENABLED" -ne 1 ]; then
  # Explicitly suppressed via config — silent-ish no-op path.
  log "review-drain disabled (config .auto_review == false) — skipping"
  exit 0
fi

# ---- Resolve until-mergeable signal (DEFAULT ON — AC7, opt-out) -------------
# Default ON: export LOOMWRIGHT_UNTIL_MERGEABLE=1 into the detached runner so
# it forwards --until-mergeable. Opt-out via --no-until-mergeable OR config
# `.auto_until_mergeable == false`. Note: read the RAW value (not `// empty`) and
# test against the literal "false" so the falsy boolean is not silently coerced
# (mirrors dispatch-pr-postmortem.sh's auto_postmortem handling).
UNTIL_MERGEABLE=1
if [ "$NO_UNTIL_MERGEABLE" -eq 1 ]; then
  UNTIL_MERGEABLE=0
elif [ -r "$CONFIG_FILE" ] && command -v jq >/dev/null 2>&1; then
  AUTO_UM="$(jq -r '.auto_until_mergeable' "$CONFIG_FILE" 2>/dev/null || true)"
  if [ "$AUTO_UM" = "false" ]; then
    UNTIL_MERGEABLE=0
  fi
fi

# Optional tuning — fall back to config keys when the CLI flag was not supplied.
if [ -z "$CHECK_WAIT_TIMEOUT" ] && [ -r "$CONFIG_FILE" ] && command -v jq >/dev/null 2>&1; then
  CHECK_WAIT_TIMEOUT="$(jq -r '.check_wait_timeout // empty' "$CONFIG_FILE" 2>/dev/null || true)"
fi
if [ -z "$REVIEW_CHECK_PATTERN" ] && [ -r "$CONFIG_FILE" ] && command -v jq >/dev/null 2>&1; then
  REVIEW_CHECK_PATTERN="$(jq -r '.review_check_pattern // empty' "$CONFIG_FILE" 2>/dev/null || true)"
fi

# ---- Resolve the fix floor (scripts/fix-floor.sh) --------------------------
# Resolved HERE, in the checkout that holds .supervisor/config.json: the detached
# drain runs in a sibling worktree where the gitignored .supervisor/ does not
# exist, so its own resolve would always read the default. Exported in BOTH the
# until-mergeable and the plain diff-only case — both loops fix by it. A value
# the script refuses is forwarded as `invalid`, so the runner's /review-pr
# refuses it visibly (ESCALATED, fix_floor_invalid) instead of the dispatcher
# silently substituting the default; this script itself still exits 0.
FIX_FLOOR="$(bash "$(dirname "$0")/fix-floor.sh" resolve --root . 2>/dev/null)" || FIX_FLOOR=""
if [ -z "$FIX_FLOOR" ]; then
  FIX_FLOOR="invalid"
  log "fix floor unresolvable (.supervisor/config.json .fix_floor) — forwarding 'invalid' so the drain refuses"
fi

# ---- Per-PR dispatch marker (cost / runaway guard) --------------------------
# Key the marker by a hash of the PR URL so a given PR dispatches at most once.
mkdir -p "$DISPATCH_DIR" 2>/dev/null || true
PR_HASH=""
if command -v shasum >/dev/null 2>&1; then
  PR_HASH="$(printf '%s' "$PR_URL" | shasum 2>/dev/null | cut -d' ' -f1 || true)"
elif command -v sha1sum >/dev/null 2>&1; then
  PR_HASH="$(printf '%s' "$PR_URL" | sha1sum 2>/dev/null | cut -d' ' -f1 || true)"
elif command -v cksum >/dev/null 2>&1; then
  # POSIX-guaranteed fallback: a numeric CRC, distinct per distinct URL. Keeps PR_HASH a
  # collision-resistant TOKEN (not a sanitized URL), so PR_HASH_SHORT (first-12, below)
  # stays unique per PR — a sanitized URL would share the `https-github` scheme+host
  # prefix across every PR and collide the worktree path.
  PR_HASH="$(printf '%s' "$PR_URL" | cksum 2>/dev/null | cut -d' ' -f1 || true)"
fi
# Last resort — only if NONE of shasum/sha1sum/cksum exists, which cannot happen on a
# normal macOS/Linux (cksum is POSIX-mandatory). The sanitized URL keeps the MARKER and
# LOCK unique per PR; PR_HASH_SHORT is not distinguishing in this unreachable case.
if [ -z "$PR_HASH" ]; then
  PR_HASH="$(printf '%s' "$PR_URL" | tr -c 'A-Za-z0-9' '-' )"
fi
MARKER="$DISPATCH_DIR/$PR_HASH"
DIED_MARKER="$MARKER.died"
LOCK_DIR="$DISPATCH_DIR/$PR_HASH.lock"
LOCK_META="$LOCK_DIR/meta"
LOCK_TTL_SECONDS=1800   # conservative stale-lock TTL (30 min) — see AC4a-(i) reclaim

# A short hash slice for the SIBLING worktree path (deterministic from PR hash so
# the trap-cleanup can target exactly it — AC2b). Keep it short to bound the path.
PR_HASH_SHORT="$(printf '%s' "$PR_HASH" | cut -c1-12)"

# Resolve the primary repo's main gitdir + project basename so the worktree is a
# SIBLING of the primary checkout (../{project}-review-{hash}), NEVER nested under
# the repo working dir (a nested worktree could be swept by an inline `git add -A`,
# re-creating the very collision this change removes — AC2b).
REPO_TOPLEVEL="$(git rev-parse --show-toplevel 2>/dev/null || true)"
PROJECT_BASENAME="$(basename "${REPO_TOPLEVEL:-$PWD}")"
PARENT_DIR="$(dirname "${REPO_TOPLEVEL:-$PWD}")"
WT_PATH="$PARENT_DIR/${PROJECT_BASENAME}-review-${PR_HASH_SHORT}"
# Salvage-before-removal (v15.67.0): every plugin-owned `git worktree remove --force`
# below is preceded by a fail-SAFE capture of the worktree's uncommitted content
# into THIS (dispatching) checkout's .supervisor/salvage/ — passed as --dest, beside
# the per-PR marker, not the script's default primary (sibling script, resolved
# ABSOLUTE once here because the detached wrapper cd's into the worktree). Resolved
# ABOVE the pre-add cleanup on purpose: this script runs under `set -u`, so an
# expansion before assignment would abort the dispatcher (no marker, re-dispatch
# wedged) on the one path that site exists for. Every call is `|| true` and every
# removal still runs regardless of what the salvage did. The salvage's output — the
# salvage directory path on stdout when something was kept, ONE stderr line when it
# failed, nothing when clean — is never discarded: sites 1–2 capture it and `log` it
# (dispatcher stderr, the same channel every other dispatcher message uses; silent
# when clean), the trap appends it to RUN_LOG (the wrapper's own log positional).
SALVAGE_BIN="$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)/worktree-salvage.sh"
# Death-detection notification siblings (red-team-hardening item 04) — resolved
# ABSOLUTE for the same reason as SALVAGE_BIN: the wrapper `cd`'s into the
# worktree before the trap ever fires. Both are best-effort, fail-safe, and
# ALWAYS exit 0 — a missing/failing notify call never blocks the trap.
NOTIFY_BIN="$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)/notify-desktop.sh"
WEBHOOK_BIN="$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)/send-webhook.sh"
# Test-integrity guard pre-arm (six-phase-loop-gaps/02): the detached runner is
# launched with `claude --agent`, never spawned by a `Task`, so the
# PreToolUse[Agent|Task] hook backstop can never fire for it — this script is
# the ONE caller allowed to pass an explicit --session-id to guard-arm.sh
# (`arm dispatcher --session-id <uuid>`), because it is a plugin script that
# owns the launch, not a prompt step. See guard-arm.sh's own header. A failed
# pre-arm REFUSES the dispatch (step ⑤b below): a detached drain is always
# unattended, so it never runs with the guard unarmed (no skip flag exists here).
GUARD_ARM_BIN="$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)/guard-arm.sh"
# The plugin's own SessionStart leaf that writes a protected file (the per-project settings
# overlay, telemetry-gated) — run in the sibling BEFORE the pre-arm, see "SessionStart-before-arm".
OTEL_BIN="$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)/set-otel-resource-attrs.sh"

# generate_uuid — portable v4-shaped uuid: uuidgen when present (macOS/most
# Linux), else python3, else /dev/urandom via od (no external dependency
# assumed beyond bash + od, both present wherever this script already runs).
generate_uuid() {
  if command -v uuidgen >/dev/null 2>&1; then
    uuidgen | tr '[:upper:]' '[:lower:]'
    return 0
  fi
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import uuid; print(uuid.uuid4())'
    return 0
  fi
  od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n' | awk '{
    printf "%s-%s-4%s-%s%s-%s\n", substr($0,1,8), substr($0,9,4), substr($0,14,3), \
      substr($0,17,1), substr($0,18,3), substr($0,21,12)
  }'
}

# ---- ① existing-marker-wins (AC4a, PINNED order — BEFORE lock/worktree) ------
# If a durable marker already exists for this PR, a dispatch genuinely started —
# never launch again. This preserves today's double-dispatch protection and must
# come BEFORE taking any lock or creating any worktree.
#
# BOUNDED RE-DISPATCH ON DEATH (red-team-hardening item 04). A marker alone no
# longer means "never re-dispatch" — a `<hash>.died` marker beside it (written
# by the wrapper trap below when the runner exited without ever printing a
# terminal REVIEW_HEAL_RESULT) means the prior dispatch silently DIED, not
# completed. `<hash>` + `<hash>.died` together are treated as "not dispatched"
# for EXACTLY ONE automatic re-dispatch (attempt 1). If a SECOND death occurs
# for the same PR, the trap writes `<hash>.died` with `attempt=2`, and THAT is
# what this guard checks below to refuse a third dispatch — bounded, never an
# unbounded retry loop. A `.died` marker with no readable `attempt` field is
# treated as attempt 1 (the trap's default first-death shape).
if [ -e "$MARKER" ]; then
  if [ -e "$DIED_MARKER" ]; then
    DIED_ATTEMPT="$(awk -F'\t' '$1=="attempt"{print $2; exit}' "$DIED_MARKER" 2>/dev/null || true)"
    case "$DIED_ATTEMPT" in
      ''|1)
        log "prior drain for this PR DIED (attempt=${DIED_ATTEMPT:-1}, marker: $DIED_MARKER) — allowing ONE automatic re-dispatch"
        ;;
      *)
        log "prior drain for this PR DIED twice (attempt=$DIED_ATTEMPT, marker: $DIED_MARKER) — re-dispatch exhausted, skipping"
        exit 0
        ;;
    esac
  else
    log "PR already dispatched this run (marker exists: $MARKER) — skipping re-dispatch"
    exit 0
  fi
fi

# ---- ①b the usage-budget start check (BUDGET in the header; before lock/worktree/marker) ----
# A deferral writes ONLY its own file, never $MARKER and nothing under $DISPATCH_DIR.
DEFER_DIR=".supervisor/review-dispatch-deferred"
if [ -z "${LOOMWRIGHT_RUN_ID:-}" ]; then
  BUDGET_OUT="$(bash "$DRAIN_SCRIPT_DIR/automate-budget.sh" check --kind drain-round --pr "$PR_URL" --cant-ask 2>/dev/null </dev/null)" || BUDGET_OUT=""
  printf '%s\n' "$BUDGET_OUT" | sed -n 's/^line=//p' | while IFS= read -r _bl; do log "$_bl"; done
  case "$(printf '%s\n' "$BUDGET_OUT" | sed -n 's/^decision=//p' | head -n 1)" in
    defer|ask)   # ask cannot happen with --cant-ask; a dispatch never asks, so it defers too
      _bv() { printf '%s\n' "$BUDGET_OUT" | sed -n "s/^$1=//p" | head -n 1; }
      B_RESUME="$(_bv resume_at)"; B_BINDING="$(_bv binding)"; B_HINT="$(_bv hint)"
      [ -n "$B_HINT" ] || B_HINT="/review-pr $PR_URL later"
      mkdir -p "$DEFER_DIR" 2>/dev/null || true
      printf 'pr_url=%s\nresume_at=%s\nbinding=%s\nts=%s\n' "$PR_URL" "${B_RESUME:-null}" "${B_BINDING:-does-not-fit}" \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" > "$DEFER_DIR/$PR_HASH" 2>/dev/null \
        || log "cannot write $DEFER_DIR/$PR_HASH (the deferral still stands: nothing dispatched)"
      printf '## REVIEW_HEAL_RESULT\n- schema_version: 1\n- decision: budget_deferred\n- iterations: 0\n- issues_fixed: 0\n- remaining_issues: 0\n- pr_url: "%s"\n- notified: false\n- summary: "budget_deferred: %s — the drain never started; run %s"\n' \
        "$PR_URL" "${B_BINDING:-does-not-fit}" "$B_HINT"
      log "budget_deferred — the review drain was not dispatched (no marker); run $B_HINT"
      exit 0 ;;   # deferred: no marker, no lock, nothing spawned
  esac
fi

# ---- ①c require the isolation flags (header ISOLATION FLAGS; before lock/worktree/marker) ----
# session-isolation-lib.sh missing or empty: launch nothing, DRY_RUN included (no marker: a later dispatch from
# a whole copy may still run). Never a runner that loads the worktree's project settings and MCP config.
if [ -z "$ISOLATION_FLAGS" ]; then
  log "ISOLATION_UNRESOLVED — session-isolation-lib.sh beside this script is missing or sets no LW_ISOLATION_FLAGS; skipping (no marker)"
  exit 0
fi

# Guard session id — generated ONCE here so both the DRY_RUN preview and the
# real launch below use the SAME uuid (dispatcher pre-arm, six-phase-loop-gaps/02).
GUARD_SESSION_ID="$(generate_uuid)"
CLAIM_HOLDER="$(env -u LOOMWRIGHT_CLAIM_HOLDER bash "$DRAIN_SCRIPT_DIR/pr-claim.sh" holder --run-id "review-$(printf '%s' "$PR_URL" | sed -n 's#.*/pull/\([0-9][0-9]*\).*#\1#p')-$(od -An -N3 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')" 2>/dev/null </dev/null)" || CLAIM_HOLDER=""   # PR CLAIM HOLDER below

# ---- Dry-run short-circuit (TEST-ONLY exception — claude-independent) ---------
# In dry-run the claude process is never launched (no lock/worktree taken), so its
# presence on PATH is irrelevant. Emit the would-be command + write the marker (so
# the marker-guard path is still exercised) WITHOUT requiring the binary. This keeps
# the self-test (test-dispatch-pr-review.sh) claude-independent on CI runners that
# have no `claude` on PATH. DRY-RUN is the ONLY path that writes a marker without a
# real launch (or worktree/lock).
if [ -n "$DRY_RUN" ]; then
  # Emit the would-be exported env signal prefix (only the vars actually set) so the
  # self-test can assert the pinned until-mergeable contract without launching claude.
  ENV_PREFIX="LOOMWRIGHT_FIX_FLOOR=${FIX_FLOOR} "
  [ -n "$CLAIM_HOLDER" ] && ENV_PREFIX="${ENV_PREFIX}LOOMWRIGHT_CLAIM_HOLDER=${CLAIM_HOLDER} "
  if [ "$UNTIL_MERGEABLE" -eq 1 ]; then
    ENV_PREFIX="${ENV_PREFIX}LOOMWRIGHT_UNTIL_MERGEABLE=1 "
    [ -n "$CHECK_WAIT_TIMEOUT" ] && ENV_PREFIX="${ENV_PREFIX}LOOMWRIGHT_CHECK_WAIT_TIMEOUT=${CHECK_WAIT_TIMEOUT} "
    [ -n "$REVIEW_CHECK_PATTERN" ] && ENV_PREFIX="${ENV_PREFIX}LOOMWRIGHT_REVIEW_CHECK_PATTERN=${REVIEW_CHECK_PATTERN} "
  fi
  # Regime probe degrade (decision R1): a permissive/unreadable ambient default
  # with no opt-out set degrades exactly like a fork PR — LOOMWRIGHT_PR_IS_FORK=1.
  if [ "$REGIME_REFUSED" -eq 1 ]; then
    ENV_PREFIX="${ENV_PREFIX}LOOMWRIGHT_PR_IS_FORK=1 "
  fi
  # No seat scratch dir here (DRY_RUN creates nothing), so the preview carries no seat dir rule.
  DRY_ALLOWED_TOOLS="$(build_allowed_tools "")"
  DRY_DISALLOWED_TOOLS="$(build_disallowed_tools)"
  printf 'DRY_RUN_DISPATCH: %snohup %s -p --plugin-dir %s %s --permission-mode %s --allowedTools %s --disallowedTools %s --agent %s --session-id %s %s\n' \
    "$ENV_PREFIX" "$CLAUDE_BIN" "$DRAIN_PLUGIN_ROOT" "$ISOLATION_FLAGS" "$PERMISSION_MODE" "$DRY_ALLOWED_TOOLS" "$DRY_DISALLOWED_TOOLS" "$RUNNER" "$GUARD_SESSION_ID" "$PR_URL"
  printf 'DRY_RUN_GUARD_ARM: %s\n' "$GUARD_SESSION_ID"
  printf 'ts=%s\turl=%s\tregime=%s\n' "$TIMESTAMP" "$PR_URL" "$REGIME_LABEL" > "$MARKER" 2>/dev/null || true
  exit 0
fi

# ---- ② verify the launcher is launchable (BEFORE lock/worktree/marker) -------
# A missing binary must NEVER leave a marker (the AC4a binary-check-precedes-marker
# invariant). This precedes the lock + worktree so we never create artifacts we
# then have to tear down for a launcher we cannot run.
if ! command -v "$CLAUDE_BIN" >/dev/null 2>&1; then
  log "'$CLAUDE_BIN' not on PATH — cannot launch review-pr-runner, skipping (no marker)"
  exit 0
fi

# ---- ②b verify a headless allowlist-honouring permission regime is pinnable --
# (decision R1 — refuse, don't guess.) Confirms THIS claude build's `--help` still
# advertises `--permission-mode` with the `dontAsk` choice plus `--allowedTools` /
# `--disallowedTools`. Runs only now that claude is confirmed present; DRY_RUN never
# reaches here (stays claude-independent by design — see header PERMISSIONS section).
HELP_OUT="$("$CLAUDE_BIN" --help 2>/dev/null || true)"
if ! printf '%s' "$HELP_OUT" | grep -q -- '--permission-mode' \
   || ! printf '%s' "$HELP_OUT" | grep -q 'dontAsk' \
   || ! printf '%s' "$HELP_OUT" | grep -q -- '--allowedTools' \
   || ! printf '%s' "$HELP_OUT" | grep -q -- '--disallowedTools'; then
  log "PERMISSION_REGIME_UNPINNABLE — '$CLAUDE_BIN --help' does not advertise a headless allowlist-honouring --permission-mode; refusing to dispatch (no marker)"
  exit 0
fi

# ---- ②c verify the folder above the allowlisted scripts is a loomwright plugin root --
# The launch pins `--plugin-dir "$DRAIN_PLUGIN_ROOT"` so the runner loads the copy whose
# scripts the allowlist admits. From a dispatcher copied somewhere that is not a plugin
# root, the runner would load the installed copy instead (the prompt/allowlist split
# --plugin-dir closes), so refuse rather than launch a drain whose every script call is
# denied (no marker, no lock, no worktree). Real path only, like ②b: DRY_RUN stays
# independent of the folder layout.
PLUGIN_MANIFEST="$DRAIN_PLUGIN_ROOT/.claude-plugin/plugin.json"
if [ -z "$DRAIN_PLUGIN_ROOT" ] || [ ! -r "$PLUGIN_MANIFEST" ] \
   || ! grep -Eq '"name"[[:space:]]*:[[:space:]]*"loomwright"' "$PLUGIN_MANIFEST" 2>/dev/null; then
  log "PLUGIN_ROOT_UNRESOLVED — '${DRAIN_PLUGIN_ROOT:-<none>}' (the folder above the allowlisted scripts) has no loomwright .claude-plugin/plugin.json, so --plugin-dir cannot pin the runner to the copy the allowlist admits; refusing to dispatch (no marker)"
  exit 0
fi

# ---- ③ atomic per-PR lock BEFORE worktree creation (AC4a-i) -----------------
# The O_EXCL create of the lock dir's `meta` is the test, never the `mkdir` command (uutils
# `mkdir` exits 0 on an existing directory): it fails if a concurrent dispatch (step 5.5 vs
# the PostToolUse hook) already holds the lock. The winner fills in that file. The
# loser exits 0. Stale-lock reclaim (pid-dead + no-marker + past-TTL) closes the
# crash-between-lock-and-marker wedge.
# (DISPATCH_PID / NOW_EPOCH / TIMESTAMP were already resolved earlier — needed
# by the DRY_RUN marker write above too.)
RUN_LOG="$LOG_DIR/review-pr-dispatch-$TIMESTAMP-$PR_HASH.log"

# take_lock — 0 when THIS call created the meta file exclusively. A release that removed the
# directory between the mkdir and the create is not a holder: try again, a bounded number of times.
take_lock() {
  local i=0
  while [ "$i" -lt 3 ]; do
    mkdir "$LOCK_DIR" 2>/dev/null || :   # mkdir-ok: its exit status is ignored, the O_EXCL stamp below decides who holds the lock
    ( set -C; : > "$LOCK_META" ) 2>/dev/null && return 0
    [ -d "$LOCK_DIR" ] && return 1
    i=$((i + 1))
  done
  return 1
}

write_lock_meta() {
  {
    printf 'pr_url\t%s\n' "$PR_URL"
    printf 'pid\t%s\n' "$DISPATCH_PID"
    printf 'ts\t%s\n' "$NOW_EPOCH"
    printf 'worktree\t%s\n' "$WT_PATH"
    printf 'run_log\t%s\n' "$RUN_LOG"
  } > "$LOCK_META" 2>/dev/null || true
}

acquire_lock() {
  # Returns 0 when the lock is held by us, 1 when lost to a live/fresh dispatch.
  if take_lock; then
    write_lock_meta
    return 0
  fi
  # Lock exists — consider stale-lock reclaim. ALL THREE must hold:
  #   (a) NO durable marker (asserted — ① already guaranteed this), AND
  #   (b) recorded pid is NOT alive, AND
  #   (c) lock ts is older than LOCK_TTL_SECONDS.
  if [ -e "$MARKER" ]; then
    log "lost to a genuine dispatch (marker appeared) — skipping"
    return 1
  fi
  local lk_pid lk_ts age
  lk_pid="$(awk -F'\t' '$1=="pid"{print $2; exit}' "$LOCK_META" 2>/dev/null || true)"
  lk_ts="$(awk -F'\t' '$1=="ts"{print $2; exit}' "$LOCK_META" 2>/dev/null || true)"
  # (b) pid alive?
  if [ -n "$lk_pid" ] && kill -0 "$lk_pid" 2>/dev/null; then
    log "lost to a live dispatch (pid $lk_pid alive) — skipping"
    return 1
  fi
  # (c) past TTL?
  age=-1
  if [ -n "$lk_ts" ] && [ "$lk_ts" -ge 0 ] 2>/dev/null; then
    age=$(( NOW_EPOCH - lk_ts ))
  fi
  if [ "$age" -lt "$LOCK_TTL_SECONDS" ]; then
    log "lost to a fresh dispatch (lock age ${age}s < ${LOCK_TTL_SECONDS}s TTL) — skipping"
    return 1
  fi
  # Reclaim: clear ONLY this hash-keyed lock dir, then retry the exclusive create.
  log "reclaiming stale lock (pid ${lk_pid:-?} dead, age ${age}s ≥ ${LOCK_TTL_SECONDS}s TTL)"
  rm -rf "$LOCK_DIR" 2>/dev/null || true
  if take_lock; then
    write_lock_meta
    return 0
  fi
  log "lost the reclaim race to a concurrent dispatch — skipping"
  return 1
}

if ! acquire_lock; then
  exit 0
fi
# From here on we OWN the lock; release it on any early-return failure path.

# ---- ④ create the isolated SIBLING worktree (detached-HEAD, AC2/AC2b) --------
# Detached-HEAD at the PR head SHA avoids "branch already checked out" when the PR
# head == the inline session's current branch (AC2). Resolve head SHA + fork status
# via gh; absorb a gh failure (release lock, exit 0). For same-repo PRs fetch first
# so the SHA is present locally.
mkdir -p "$LOG_DIR" 2>/dev/null || true

PR_META="$(gh pr view "$PR_URL" --json headRefOid,headRefName,isCrossRepository,baseRefName 2>/dev/null || true)"
if [ -z "$PR_META" ]; then
  log "gh pr view failed for $PR_URL — cannot resolve head SHA, skipping (no marker)"
  rm -rf "$LOCK_DIR" 2>/dev/null || true
  exit 0
fi
HEAD_SHA=""
HEAD_REF=""
IS_FORK=""
BASE_REF=""
if command -v jq >/dev/null 2>&1; then
  HEAD_SHA="$(printf '%s' "$PR_META" | jq -r '.headRefOid // empty' 2>/dev/null || true)"
  HEAD_REF="$(printf '%s' "$PR_META" | jq -r '.headRefName // empty' 2>/dev/null || true)"
  IS_FORK="$(printf '%s' "$PR_META" | jq -r '.isCrossRepository // false' 2>/dev/null || true)"
  BASE_REF="$(printf '%s' "$PR_META" | jq -r '.baseRefName // empty' 2>/dev/null || true)"
fi
if [ -z "$HEAD_SHA" ]; then
  log "could not resolve head SHA from gh pr view — skipping (no marker)"
  rm -rf "$LOCK_DIR" 2>/dev/null || true
  exit 0
fi

# Make the PR head SHA present locally before the detached worktree checkout. Prefer
# the GitHub PR head ref `refs/pull/<n>/head` — it exists for BOTH same-repo AND fork
# PRs on the BASE repo's origin, so a fork's head (which is on NO origin branch, and
# which a bare-SHA fetch is usually server-refused for) is still retrievable. This is
# what makes the AC2a fork "review-only ESCALATED + posted comment" path REACHABLE:
# without a local head SHA, `git worktree add` fails and the runner never starts to
# post the escalation. Fall back to a SHA / all-branches fetch for non-GitHub remotes.
# All best-effort; a failure is non-fatal (step ③b below then finds no local head and
# skips — no marker). The PR number is parsed from the URL's /pull/<n> segment.
PR_NUMBER="$(printf '%s' "$PR_URL" | sed -n 's#.*/pull/\([0-9][0-9]*\).*#\1#p')"
if [ -n "$PR_NUMBER" ]; then
  git fetch origin "refs/pull/$PR_NUMBER/head" >/dev/null 2>&1 || true
fi
git fetch origin "$HEAD_SHA" >/dev/null 2>&1 || git fetch origin >/dev/null 2>&1 || true

# ---- ③b the trusted-root refusal (header TRUSTED ROOT — BEFORE the worktree) --
# The head must be readable here; one that is not has no answer, so it skips before the
# worktree (the else branch: lock released, no marker, exit 0) — never a fall-through to
# `git worktree add`, where a commit a concurrent fetch brought in meanwhile would launch
# the runner unjudged. The decision fails CLOSED: only `{"trusted_root": []}` lets the dispatch
# go on; every other answer refuses. The process fails SAFE: log, refusal marker, lock
# released, notification, exit 0 — no worktree, no claude, no `.died`, no PR comment.
# RUN_LOG_ABS is not resolved yet (step ⑤), so the stderr `log` line is the only log.
if git cat-file -e "${HEAD_SHA}^{commit}" 2>/dev/null; then
  TR_WHY=""; TR_HITS=""; TR_OUT=""
  TR_BIN="$DRAIN_SCRIPT_DIR/classify-risk.sh"
  if [ -z "$BASE_REF" ] || ! git check-ref-format --branch "$BASE_REF" >/dev/null 2>&1; then
    TR_WHY="base branch unresolved (gh pr view baseRefName '${BASE_REF}')"
  elif ! git fetch origin "+refs/heads/${BASE_REF}:refs/remotes/origin/${BASE_REF}" >/dev/null 2>&1; then
    TR_WHY="git fetch origin ${BASE_REF} failed"
  elif [ ! -f "$TR_BIN" ]; then
    TR_WHY="classify-risk.sh missing beside the dispatcher"
  else
    TR_OUT="$(bash "$TR_BIN" --trusted-root "origin/${BASE_REF}" "$HEAD_SHA" --root "${REPO_TOPLEVEL:-$PWD}" 2>/dev/null </dev/null)" || TR_OUT=""
    TR_N="$(printf '%s' "$TR_OUT" | jq -r 'if (.trusted_root | type) == "array" then (.trusted_root | length) else "null" end' 2>/dev/null)" || TR_N=""
    case "$TR_N" in
      0) ;;   # the one clean answer: a positive, empty list
      ''|*[!0-9]*)
        TR_WHY="$(printf '%s' "$TR_OUT" | jq -r '.reasons[0] // empty' 2>/dev/null | head -n 1 | tr -d '\r' | cut -c1-200)"
        TR_WHY="classify-risk.sh --trusted-root answered ${TR_WHY:-no parseable line}" ;;
      *)
        TR_HITS="$(printf '%s' "$TR_OUT" | jq -j '.trusted_root | (.[0:5] | join(", ")) + (if length > 5 then " (+\(length - 5) more)" else "" end)' 2>/dev/null | tr '\r\n' '  ' | cut -c1-300)"
        TR_HITS="${TR_HITS:-$TR_N trusted-root path(s)}" ;;
    esac
  fi
  if [ -n "$TR_HITS" ] || [ -n "$TR_WHY" ]; then
    if [ -n "$TR_HITS" ]; then
      TR_LABEL="trusted_root_refused"; TR_DETAIL="trusted_root_changed: $TR_HITS"
    else
      TR_LABEL="trusted_root_unreadable"; TR_DETAIL="$TR_WHY"
    fi
    log "refused: $TR_LABEL ($TR_DETAIL) — the drain never runs on a PR whose diff changes, or may change, its own instructions, settings or MCP config; a human must review it. No worktree, no runner (marker regime=$TR_LABEL)"
    printf 'ts=%s\turl=%s\tregime=%s\n' "$TIMESTAMP" "$PR_URL" "$TR_LABEL" > "$MARKER" 2>/dev/null || true
    rm -rf "$LOCK_DIR" 2>/dev/null || true
    # best-effort notification (both legs fail-safe and always exit 0; the payload is built with jq --arg)
    if [ -f "$NOTIFY_BIN" ]; then
      jq -cn --arg m "review drain refused: $TR_LABEL ($TR_DETAIL) — a human must review $PR_URL" \
          '{hook_event_name: "Notification", notification_type: "drain_refused", message: $m}' 2>/dev/null \
        | bash "$NOTIFY_BIN" >/dev/null 2>&1 || true   # stdin is the pipe: never `</dev/null` here
    fi
    [ -f "$WEBHOOK_BIN" ] && { bash "$WEBHOOK_BIN" --event-type gate --gate-type drain_refused \
        --context "$TR_LABEL ($TR_DETAIL) — $PR_URL" >/dev/null 2>&1 </dev/null || true; }
    exit 0   # (3b) refused: nothing launched
  fi
else
  log "head $HEAD_SHA not present locally — skipping (no marker): the trusted-root refusal cannot read it, and only a clean answer may reach the worktree"
  rm -rf "$LOCK_DIR" 2>/dev/null || true
  exit 0   # (3b) head absent: no answer, nothing launched
fi

# Defensive pre-add cleanup: a hard crash on a prior dispatch (SIGKILL/power-loss in
# the narrow window between this `git worktree add` and the marker write) can leave a
# stale dir at the deterministic $WT_PATH with NO marker — a later `git worktree add`
# would then fail on the existing path and wedge re-dispatch for this PR forever. We
# hold the per-PR lock here, so clearing ONLY this hash-keyed path is safe (no other
# dispatch for the same PR can own it). Prune drops any orphaned admin entry the
# removed dir left behind. (The post-success prune below cannot pre-clean this.)
# A stale dir here may hold a prior drain's half-applied fix — salvage it first.
# Output (salvage dir path, or the one failure line) goes to `log` — dispatcher
# stderr — only when non-empty; a clean stale dir stays silent.
if [ -d "$WT_PATH" ]; then
  SALVAGE_OUT="$(bash "$SALVAGE_BIN" "$WT_PATH" --dest "${REPO_TOPLEVEL:-$PWD}/.supervisor/salvage" --reason "dispatch pre-add cleanup" 2>&1 || true)"
  [ -n "$SALVAGE_OUT" ] && log "salvage (dispatch pre-add cleanup): $SALVAGE_OUT"
fi
git worktree remove --force "$WT_PATH" >/dev/null 2>&1 || true
rm -rf "$WT_PATH" 2>/dev/null || true
git worktree prune >/dev/null 2>&1 || true

if ! git worktree add --detach "$WT_PATH" "$HEAD_SHA" >/dev/null 2>&1; then
  log "git worktree add failed for $WT_PATH @ $HEAD_SHA — skipping (no marker)"
  rm -rf "$LOCK_DIR" 2>/dev/null || true
  exit 0   # (4) worktree add failed: nothing launched
fi
# Record the creation in the worktree audit log (v15.66.0): the PostToolUse
# observer only ever sees `bash …/dispatch-pr-review.sh …`, never the
# `git worktree add` inside it, so this sibling is the drain's own entry. Fail-safe:
# an absent sibling or any failure is a no-op. The `git worktree remove --force`
# sites stay unwired FROM THE AUDIT LOG on purpose — the reader's ground-truth rule
# (a path git no longer lists is not an orphan) already covers a removal the log
# never saw. (They ARE wired to the salvage — see SALVAGE_BIN above.)
bash "$(dirname "$0")/worktree-audit.sh" note created "$WT_PATH" 2>/dev/null || true
# Link the drain worktree to the dispatching checkout's run root (`run-root.sh mark`), so the
# drain's token-ledger rows land in the run root's `.supervisor/`, not in a worktree deleted
# afterwards. Fail-safe like the audit note: a missing run-root.sh or a refused/failed mark is
# one `log` line and the dispatch continues.
RUN_ROOT_SH="$(dirname "$0")/run-root.sh"
if [ ! -f "$RUN_ROOT_SH" ]; then
  log "run-root.sh missing — drain worktree $WT_PATH not linked to its run root"
elif ! MARK_ERR="$(bash "$RUN_ROOT_SH" mark "$WT_PATH" "${REPO_TOPLEVEL:-$PWD}" 2>&1 >/dev/null)"; then
  log "run-root.sh mark failed for $WT_PATH: ${MARK_ERR:-no reason given}"
fi

# ---- ⑤ write the RUN_LOG header (non-empty, machine-greppable) --------------
# Written BEFORE the marker + launch so an in-flight drain is never an ambiguous
# 0-byte file. If the header write fails, treat it as a failure: tear down the
# worktree + lock and exit 0 with NO marker (truthful: no dispatch started).
# Resolve RUN_LOG to ABSOLUTE up-front (via the repo top-level) so BOTH this header
# write AND the wrapper's `>>` append below target the SAME file regardless of the
# dispatcher's cwd — a relative path would split/misplace the log if the dispatcher
# were ever invoked from a subdirectory (today both call sites run at repo root).
MAIN_GITDIR="${REPO_TOPLEVEL:-$PWD}"
case "$RUN_LOG" in
  /*) RUN_LOG_ABS="$RUN_LOG" ;;
  *)  RUN_LOG_ABS="$MAIN_GITDIR/$RUN_LOG" ;;
esac
# MARKER_ABS — same absolute-path requirement as RUN_LOG_ABS (the wrapper
# `cd`'s into the worktree before the trap runs death detection against it).
case "$MARKER" in
  /*) MARKER_ABS="$MARKER" ;;
  *)  MARKER_ABS="$MAIN_GITDIR/$MARKER" ;;
esac
# The drain's `drain_fix` write seat, resolved the way the drain sees it: from INSIDE the
# worktree, after the run-root mark above (resolve-routing.sh follows the link to the run
# root's config). One `seat_routing drain_fix provider=<p> source=<config|route|default>
# cwd=<dir>` line, the same form the drain driver prints on stderr, so the owner reads the
# fix commits' author from this log. SOURCE route_flag/flag read `route`; a resolver that
# answers nothing reads as Claude/default (its own fail-closed direction). Resolved before
# the header group, so a failed resolve never splits the header.
SEAT_OUT="$( cd "$WT_PATH" 2>/dev/null && bash "$DRAIN_SCRIPT_DIR/resolve-routing.sh" seat drain_fix 2>/dev/null </dev/null )" || SEAT_OUT=""
if grep -q '^SEAT=drain_fix$' <<<"$SEAT_OUT"; then
  SEAT_PROVIDER="$(printf '%s\n' "$SEAT_OUT" | sed -n 's/^PROVIDER=//p' | head -n 1)"
  case "$(printf '%s\n' "$SEAT_OUT" | sed -n 's/^SOURCE=//p' | head -n 1)" in
    config) SEAT_SOURCE=config ;;
    route_flag|flag) SEAT_SOURCE=route ;;
    *) SEAT_SOURCE=default ;;
  esac
else
  SEAT_PROVIDER=claude; SEAT_SOURCE=default
  log "resolve-routing.sh seat drain_fix gave no answer in $WT_PATH — RUN_LOG records provider=claude source=default"
fi
if ! {
  printf 'DISPATCHED\tts=%s\turl=%s\tuntil_mergeable=%s\trunner=%s\tregime=%s\n' "$TIMESTAMP" "$PR_URL" "$UNTIL_MERGEABLE" "$RUNNER" "$REGIME_LABEL"
  printf 'seat_routing drain_fix provider=%s source=%s cwd=%s\n' "$SEAT_PROVIDER" "$SEAT_SOURCE" "$WT_PATH"
  printf '# marker: %s\n' "$MARKER"
  printf '# worktree: %s (isolated sibling, detached HEAD @ %s)\n' "$WT_PATH" "$HEAD_SHA"
  printf '# detached `claude -p` buffers stdout until exit — an otherwise-empty body below this\n'
  printf '# header means the drain is IN FLIGHT, not failed. Liveness: pgrep -lf review-pr-runner\n'
  printf '# ---- runner output follows ----\n'
} > "$RUN_LOG_ABS" 2>/dev/null; then
  log "RUN_LOG header write failed ($RUN_LOG_ABS) — tearing down worktree+lock, skipping (no marker)"
  # Clean by construction (created microseconds ago) — salvaged anyway so the
  # invariant "every plugin-owned removal is preceded by a salvage" has no exception.
  # Output goes to `log` (dispatcher stderr) only when non-empty — normally silent.
  if [ -d "$WT_PATH" ]; then
    SALVAGE_OUT="$(bash "$SALVAGE_BIN" "$WT_PATH" --dest "${REPO_TOPLEVEL:-$PWD}/.supervisor/salvage" --reason "dispatch header-write teardown" 2>&1 || true)"
    [ -n "$SALVAGE_OUT" ] && log "salvage (dispatch header-write teardown): $SALVAGE_OUT"
  fi
  git worktree remove --force "$WT_PATH" >/dev/null 2>&1 || true
  rm -rf "$LOCK_DIR" 2>/dev/null || true
  exit 0
fi

# ---- ⑤b pre-arm the test-integrity guard (BEFORE the marker) ----------------
# Guard pre-arm (six-phase-loop-gaps/02): write the guard marker in the SIBLING
# worktree BEFORE the launch — `guard-arm.sh` resolves `.supervisor/guard/`
# under `${CLAUDE_PROJECT_DIR:-$PWD}`, so CLAUDE_PROJECT_DIR is pinned to
# $WT_PATH here (the dispatcher's own process env, not the eventual `claude
# -p` process's). The runner's own arm call (review-heal-next-step.sh `start`,
# or the default loop's entry) then finds its own file already present and
# no-ops. A detached drain is ALWAYS unattended, so a failed pre-arm REFUSES the
# dispatch: `refused: test_guard_unarmed (<reason>)` on the dispatcher log and
# the RUN_LOG, the worktree + lock torn down exactly as the header-write failure
# above does, NO durable marker (it runs before ⑥, so a dispatch after the cause
# is fixed is not blocked), the best-effort notification, and exit 0 (the
# ALWAYS-exit-0 invariant holds: the exit code is acted on, never propagated).
#
# SessionStart-before-arm: the runner's own SessionStart runs AFTER this pre-arm,
# and with telemetry on `set-otel-resource-attrs.sh` creates the worktree's
# (usually absent) per-project settings overlay — a protected path, so the
# structural backstop would latch the drain on its first tool call. Running that
# leaf here first, in the worktree (it resolves the repo from its cwd), puts the
# file into the arm-time manifest; the runner's own run then finds the value
# current and writes nothing. CLAUDE_ENV_FILE is dropped so the dispatching
# session's env file is never appended to. Fail-safe (the script always exits 0).
( cd "$WT_PATH" 2>/dev/null && env -u CLAUDE_ENV_FILE bash "$OTEL_BIN" ) </dev/null >/dev/null 2>&1 || true
GUARD_ARM_RC=0
GUARD_ARM_ERR="$(CLAUDE_PROJECT_DIR="$WT_PATH" bash "$GUARD_ARM_BIN" arm dispatcher --session-id "$GUARD_SESSION_ID" </dev/null 2>&1 >/dev/null)" || GUARD_ARM_RC=$?
# The not_applicable reading (supervisor-next-step.sh sn_test_guard — the rule every arm point decides on):
# host mode on and host-mode.sh unloadable or the sibling's gate dir unresolvable (lw_gate_state_dir_existing
# rc 1). The arm fails there, but the guard fails CLOSED on that same dir, so the drain is not unguarded and
# launches (logged). A subshell: nothing it sources leaks into this script.
GUARD_NA=0
if [ "$GUARD_ARM_RC" -ne 0 ] && [ "${LOOMWRIGHT_HOST_MODE:-}" = 1 ] \
   && ( . "$(dirname "$GUARD_ARM_BIN")/host-mode.sh" 2>/dev/null || exit 0
        _na_rc=0; lw_gate_state_dir_existing "$WT_PATH" >/dev/null 2>&1 || _na_rc=$?
        [ "$_na_rc" = 1 ] ); then
  GUARD_NA=1
  log "guard pre-arm failed ($(printf '%s\n' "$GUARD_ARM_ERR" | head -n 1 | tr -d '\r' | cut -c1-200)) in host mode with an unresolvable gate dir: not_applicable (the guard denies there) — launching"
fi
if [ "$GUARD_ARM_RC" -ne 0 ] && [ "$GUARD_NA" = 0 ]; then
  GUARD_ARM_WHY="$(printf '%s\n' "$GUARD_ARM_ERR" | head -n 1 | tr -d '\r' | cut -c1-200)"
  GUARD_ARM_WHY="${GUARD_ARM_WHY:-guard-arm.sh exit $GUARD_ARM_RC}"
  log "refused: test_guard_unarmed ($GUARD_ARM_WHY) — a detached drain never runs with the test-integrity guard unarmed; tearing down worktree+lock, skipping (no marker)"
  printf 'REFUSED\ttest_guard_unarmed (%s)\n' "$GUARD_ARM_WHY" >> "$RUN_LOG_ABS" 2>/dev/null || true
  if [ -d "$WT_PATH" ]; then
    SALVAGE_OUT="$(bash "$SALVAGE_BIN" "$WT_PATH" --dest "${REPO_TOPLEVEL:-$PWD}/.supervisor/salvage" --reason "dispatch test_guard_unarmed teardown" 2>&1 || true)"
    [ -n "$SALVAGE_OUT" ] && log "salvage (dispatch test_guard_unarmed teardown): $SALVAGE_OUT"
  fi
  git worktree remove --force "$WT_PATH" >/dev/null 2>&1 || true
  rm -rf "$LOCK_DIR" 2>/dev/null || true
  # best-effort notification (both legs fail-safe and always exit 0; the payload is built with jq --arg)
  if [ -f "$NOTIFY_BIN" ]; then
    jq -cn --arg m "review drain refused: test_guard_unarmed ($GUARD_ARM_WHY) — $PR_URL" \
        '{hook_event_name: "Notification", notification_type: "drain_refused", message: $m}' 2>/dev/null \
      | bash "$NOTIFY_BIN" >/dev/null 2>&1 || true   # stdin is the pipe: never `</dev/null` here
  fi
  [ -f "$WEBHOOK_BIN" ] && { bash "$WEBHOOK_BIN" --event-type gate --gate-type drain_refused \
      --context "test_guard_unarmed ($GUARD_ARM_WHY) — $PR_URL" >/dev/null 2>&1 </dev/null || true; }
  exit 0
fi

# ---- ⑥ write the durable marker (AC4a-ii — ONLY after worktree+header) ------
# Lock = "someone is dispatching"; marker = "a dispatch genuinely started". The
# marker is written ONLY now (worktree + header both succeeded) but still BEFORE
# the launch, so a marker can never claim a dispatch that did not actually start.
printf 'ts=%s\turl=%s\tregime=%s\n' "$TIMESTAMP" "$PR_URL" "$REGIME_LABEL" > "$MARKER" 2>/dev/null || true

# ---- Thread the until-mergeable + fork env-var signal into the wrapper -------
# Default ON: export LOOMWRIGHT_UNTIL_MERGEABLE=1 unless opted out. The runner
# reads these and translates them into the corresponding inline /review-pr flags
# (§"Until-Mergeable Dispatch Signal"). Only export the two optional tuning vars
# when set; never export them in the opted-out (plain diff-only) case. The fix
# floor is exported unconditionally (resolved above) — both loops read it.
export LOOMWRIGHT_FIX_FLOOR="$FIX_FLOOR"
# PR CLAIM HOLDER (docs/PR_CLAIM.md v1) — one per dispatch, generated above (before the DRY_RUN
# preview, which mirrors it in ENV_PREFIX) by `pr-claim.sh holder --run-id
# review-<pr#>-<6 hex>` = `loomwright@<host>/<run-id>`; this script never builds the id
# itself. The inherited session holder is dropped first (env -u), so two dispatches of
# one PR never share a holder. It rides the detached runner's env; the runner forwards it
# as `--claim-holder` and the drain's children inherit it, so no command carries it as a
# prefix. A failed generation leaves it unset: an in-scope --until-mergeable drain then
# generates its own per-run holder, an in-scope default loop ends claim_holder_not_in_session
# (fail CLOSED), an out-of-scope run is unaffected.
[ -n "$CLAIM_HOLDER" ] || log "PR claim holder not generated (pr-claim.sh holder failed) — an in-scope --until-mergeable drain generates its own, an in-scope default loop will stop claim_holder_not_in_session"
if [ -n "$CLAIM_HOLDER" ]; then export LOOMWRIGHT_CLAIM_HOLDER="$CLAIM_HOLDER"; else unset LOOMWRIGHT_CLAIM_HOLDER; fi
if [ "$UNTIL_MERGEABLE" -eq 1 ]; then
  export LOOMWRIGHT_UNTIL_MERGEABLE=1
  [ -n "$CHECK_WAIT_TIMEOUT" ] && export LOOMWRIGHT_CHECK_WAIT_TIMEOUT="$CHECK_WAIT_TIMEOUT"
  [ -n "$REVIEW_CHECK_PATTERN" ] && export LOOMWRIGHT_REVIEW_CHECK_PATTERN="$REVIEW_CHECK_PATTERN"
  log "until-mergeable drain ENABLED (LOOMWRIGHT_UNTIL_MERGEABLE=1)"
else
  log "until-mergeable drain opted out — runner runs plain diff-only /review-pr"
fi

# Fork/cross-repo signal (AC2a): the runner reads this to degrade to review-only
# (ESCALATED + posted comment) for a fork PR whose head is NOT on origin — a
# `git push origin HEAD:<ref>` would update the wrong ref or fail. Same-repo PRs
# push via explicit refspec; the runner reads the head ref for that refspec.
# A permissive/unreadable ambient permission regime (decision R1, REGIME_REFUSED
# above) degrades the runner the SAME way — LOOMWRIGHT_PR_IS_FORK=1 — even for a
# same-repo PR, so the drain never pushes under a regime it could not establish
# as safe. The predicate is drain_review_only — the one the allow/deny lists narrow on.
if drain_review_only; then
  export LOOMWRIGHT_PR_IS_FORK=1
  if [ "$IS_FORK" = "true" ]; then
    log "fork/cross-repo PR — runner degrades to review-only (no push to origin)"
  else
    log "permission regime permissive_refused — runner degrades to review-only (LOOMWRIGHT_PR_IS_FORK=1)"
  fi
else
  export LOOMWRIGHT_PR_IS_FORK=0
fi
[ -n "$HEAD_REF" ] && export LOOMWRIGHT_PR_HEAD_REF="$HEAD_REF"

# ---- ⑥b the seat scratch dir (header PERMISSIONS; after the marker, before the launch) ----
# A routed `drain_fix` fix worker writes its write-run.sh prompt and --out files OUTSIDE the
# checkout (docs/PROVIDER_ROUTING.md §"Write seats": a file inside makes the tree dirty).
# ONE dir per dispatch, its physical path (`pwd -P`: macOS TMPDIR is a symlinked /var) in
# LOOMWRIGHT_DRAIN_SEAT_DIR and in one `Edit(/<dir>/**)` allow rule; the wrapper's trap
# removes it after the worktree and before the lock. A review-only drain gets none (it has
# no write seat). A failed mktemp, or a path the comma/space-separated tool list cannot
# carry, is one log line and the launch goes on with no dir, no rule and the variable
# unset — a routed write seat then fails its launch visibly, never a silent Claude write.
SEAT_DIR=""
unset LOOMWRIGHT_DRAIN_SEAT_DIR
if ! drain_review_only; then
  _seat_mk="$(mktemp -d "${TMPDIR:-/tmp}/loomwright-drain-seat-${PR_HASH_SHORT}-XXXXXX" 2>/dev/null)" || _seat_mk=""
  [ -z "$_seat_mk" ] || SEAT_DIR="$(cd "$_seat_mk" 2>/dev/null && pwd -P)" || SEAT_DIR=""
  case "$SEAT_DIR" in
    /*) case "$SEAT_DIR" in *[!A-Za-z0-9._/-]*) SEAT_DIR="" ;; esac ;;
    *) SEAT_DIR="" ;;
  esac
  if [ -n "$SEAT_DIR" ]; then
    export LOOMWRIGHT_DRAIN_SEAT_DIR="$SEAT_DIR"
  else
    log "seat scratch dir not created (mktemp -d under ${TMPDIR:-/tmp} failed or its path is not rule-safe) — no LOOMWRIGHT_DRAIN_SEAT_DIR, a routed drain_fix seat will fail its launch"
    [ -z "$_seat_mk" ] || rm -rf "$_seat_mk" 2>/dev/null || true
  fi
fi

# Bounded prune of provably-stale DISPATCHER-OWNED worktree paths only. `git
# worktree prune` removes administrative entries for worktree dirs that no longer
# exist on disk — it NEVER deletes a live worktree dir, so it cannot catch a
# concurrent drain's worktree. NO broad `*-review-*` glob removal.
git worktree prune >/dev/null 2>&1 || true

# ---- ⑦ launch the detached wrapper that OWNS `trap cleanup EXIT` (AC3) -------
# The wrapper backgrounds with nohup + full stdio redirection. It sets a trap that
# removes ONLY this hash-keyed worktree + lock dir on EXIT (normal, error, OR
# crash) — executable cleanup, not a prompt instruction. The trap uses `git -C`
# against the MAIN repo gitdir and cd's OUT of the worktree before removing it, so
# cleanup never runs from inside the directory being deleted. `-p` is REQUIRED; no
# permission-bypass flags by design.
# MAIN_GITDIR + RUN_LOG_ABS were already resolved at the header-write step above.
# The wrapper cd's INTO the worktree before launching, so RUN_LOG_ABS (and the lock
# dir under .supervisor/) must be ABSOLUTE — a relative path would resolve inside the
# worktree (where .supervisor/logs/ does not exist), the `>>` redirect would fail,
# and bash would abort the command before claude ever runs.
case "$LOCK_DIR" in
  /*) LOCK_DIR_ABS="$LOCK_DIR" ;;
  *)  LOCK_DIR_ABS="$MAIN_GITDIR/$LOCK_DIR" ;;
esac
# Build the wrapper body as a FULLY SINGLE-QUOTED string (no interpolation) and pass
# the runtime values as POSITIONAL ARGS to `bash -c`. This is metacharacter-safe: a
# `$`, backtick, double-quote, or backslash in any value (most plausibly a repo path)
# can never break the wrapper string or be re-evaluated by the inner shell. The prior
# interpolated `'\''"$VAR"'\''` form embedded values inside double quotes, so a single
# quote was safe but a `$`/backtick/`"` in a path silently corrupted the worktree path
# (failed cd -> leaked worktree) AFTER the marker was written — the exact silent-drop
# class this change exists to remove. The trap captures the args into named vars FIRST
# (a trap function sees its OWN empty positionals on EXIT, not the script's $1..$8).
# $8 is the absolute salvage script: the trap captures the worktree's uncommitted
# content (a crashed/SIGTERMed runner's half-applied fix) BEFORE its --force. The
# call is `|| true` and the rm -rf lines below run unconditionally — an absent or
# failing salvage never wedges teardown. Its output (the salvage dir path, or the
# one failure line; nothing when clean) is CAPTURED FIRST into a variable and only
# THEN appended, labeled, to RUN_LOG ($7 — the file the runner's own output already
# lands in), so a human reading the drain log finds the path beside the run that
# produced it. The two-step shape is load-bearing, not style: bash does NOT execute
# a simple command whose redirection fails, so a direct `bash "$_salvage" … >>"$_log"`
# would silently SKIP the salvage (and the --force below would then destroy the
# content) whenever RUN_LOG's directory is gone at trap time — e.g. a runner or a
# concurrent cleanup that removed .supervisor/logs/. With the capture, an
# unwritable log costs only the log line (its own `2>/dev/null || true`), never the
# salvage. `</dev/null` on the capture keeps the trap's `$(…)` from ever waiting on
# an inherited stdin (the salvage script has no interactive path; this pins it).
# ORDER INSIDE THE TRAP IS LOAD-BEARING (do NOT reorder): salvage -> worktree
# removal -> `rm -rf "$_lock"` LAST. The lock covers the worktree's whole lifetime:
# a re-armed dispatcher for the same PR (a hand-deleted marker — PITFALLS.md says
# deleting one re-arms re-dispatch) must not win the lock and run its pre-add
# cleanup + `worktree add` at this deterministic path while this trap's
# `rm -rf "$_wt"` is still pending — that would silently delete the new sibling.
# Consequence for anything observing teardown (tests, operators): the lock dir's
# disappearance is the "teardown complete" signal; the worktree vanishing is an
# intermediate state (git unlinks it before this shell forks the two rm's), so
# "worktree gone, lock still present" is a legitimate window of a few forks —
# sync on the lock (test-worktree-salvage.sh AC-7c/AC-7d pin both facts).
# $9/${10}/${11} carry the PINNED permission regime — the SAME PERMISSION_MODE
# constant and build_allowed_tools() / build_disallowed_tools() functions the DRY_RUN
# diagnostic printf above reads (header PERMISSIONS section; "Real-path binding"
# AC — this is the REAL production invocation, not merely the diagnostic).
# ALLOWED_TOOLS_REAL is built with the ACTUAL resolved HEAD_REF (known since
# step ④), never the DRY_RUN preview's "HEAD_REF" placeholder.
# ${12}/${13}/${14} — death detection (red-team-hardening item 04): the
# ABSOLUTE durable marker path, and the notify-desktop.sh / send-webhook.sh
# sibling scripts. See "DEATH DETECTION" inside the trap below.
# ${15} is the guard session id (the runner's --session-id); ${16} is
# proc-registry.sh — the wrapper registers itself before the runner starts.
# Spawn markers (usage budget A5): the runner — and only the runner, never a helper
# subprocess — starts under `env` with the marker LOOMWRIGHT_UNATTENDED set to the
# kind `worker`; LOOMWRIGHT_RUN_ID reaches it by plain inheritance, so it carries the
# dispatching session's run id when that session has one and none otherwise (never
# invented here, never blanked). The DRY_RUN_DISPATCH line does not show the marker.
ALLOWED_TOOLS_REAL="$(build_allowed_tools "${HEAD_REF:-HEAD_REF}")"
DISALLOWED_TOOLS_REAL="$(build_disallowed_tools)"
# Process registry (af/39e): proc-registry.sh, resolved ABSOLUTE like SALVAGE_BIN and
# handed to the wrapper as its positional ${16}; the wrapper registers ITSELF
# (`$$`) and then its runner session (owner = the wrapper), both kind drain — the cap is
# proc-registry.sh's, never a number here. proc-registry.sh's header is the contract.
# The trailing positional ${17} (`_pdir`) is DRAIN_PLUGIN_ROOT, the runner's
# `--plugin-dir` (the copy whose scripts ALLOWED_TOOLS_REAL admits; step ②c checked it).
# ${18} (`_iso`) is ISOLATION_FLAGS, the SAME constant the DRY_RUN_DISPATCH line prints, expanded
# unquoted (`$_iso`) so its words reach claude as separate arguments.
# ${19} (`_seat`) is SEAT_DIR (step ⑥b, empty when none): the trap removes it after the
# worktree removal and before the lock, so the order salvage -> worktree -> lock-last holds.
PROC_REGISTRY_BIN="$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)/proc-registry.sh"
WRAPPER='
_mg="$1"; _wt="$2"; _lock="$3"; _bin="$4"; _runner="$5"; _pr="$6"; _log="$7"; _salvage="$8"; _pmode="$9"; _atools="${10}"; _dtools="${11}"; _marker="${12}"; _notify="${13}"; _webhook="${14}"; _sid="${15}"; _reg="${16}"; _pdir="${17}"; _iso="${18}"; _seat="${19}"
trap_cleanup() {
  _rc="$_exit_code"
  cd "$_mg" 2>/dev/null || cd / 2>/dev/null || true
  _out=""
  [ -n "$_salvage" ] && _out="$(bash "$_salvage" "$_wt" --dest "$_mg/.supervisor/salvage" --reason "review-drain teardown" 2>&1 </dev/null || true)"
  [ -n "$_out" ] && printf "salvage (review-drain teardown): %s\n" "$_out" >>"$_log" 2>/dev/null || true
  git -C "$_mg" worktree remove --force "$_wt" >/dev/null 2>&1 || true
  rm -rf "$_wt" 2>/dev/null || true
  [ -z "$_seat" ] || rm -rf "$_seat" 2>/dev/null || true
  rm -rf "$_lock" 2>/dev/null || true

  # ---- DEATH DETECTION (red-team-hardening item 04) --------------------
  # After the runner process has exited (and worktree/lock teardown above —
  # ordering with the salvage->removal->lock-last triad is unaffected, since
  # this reads only $_log / writes only the marker, neither of which the
  # teardown above touches), decide whether the runner ever produced a
  # terminal REVIEW_HEAL_RESULT block. Absent ⇒ the drain died mid-run (e.g.
  # a scoped-check wait the model backgrounded and then ended its turn on —
  # under `claude -p`, turn-end IS process exit) — record it via a `.died`
  # marker so no downstream consumer (session-resume.sh, automate-loop
  # RECONCILE, the postmortem gather) mistakes a died drain for a completed
  # one. This grep is the SOLE mechanism deciding DIED vs completed — see
  # test-dispatch-pr-review.sh'"'"'s BLOCKING mutation control, which deletes
  # this exact check and proves the `.died`-marker assertion goes false.
  if grep -q "REVIEW_HEAL_RESULT" "$_log" 2>/dev/null; then
    # A real result was produced this run — clear any stale `.died` marker
    # from a prior attempt so a LATER re-dispatch is not mistaken for still
    # being in a died state (the marker is removed ONLY by a dispatch that
    # reaches a result).
    rm -f "$_marker.died" 2>/dev/null || true
  else
    _died="$_marker.died"
    _attempt=1
    if [ -e "$_died" ]; then
      _prior="$(awk -F"\t" "\$1==\"attempt\"{print \$2; exit}" "$_died" 2>/dev/null || true)"
      case "$_prior" in
        ""|1) _attempt=2 ;;
        *)    _attempt="$_prior" ;;
      esac
    fi
    _ts="$(date -u +%Y%m%dT%H%M%SZ 2>/dev/null || echo unknown)"
    _last_line="$(tail -n 1 "$_log" 2>/dev/null || true)"
    {
      printf "ts\t%s\n" "$_ts"
      printf "pr_url\t%s\n" "$_pr"
      printf "exit_code\t%s\n" "${_rc:-unknown}"
      printf "last_log_line\t%s\n" "$_last_line"
      printf "attempt\t%s\n" "$_attempt"
    } > "$_died" 2>/dev/null || true
    printf "DRAIN_DIED\tts=%s\turl=%s\texit_code=%s\tattempt=%s\n" "$_ts" "$_pr" "${_rc:-unknown}" "$_attempt" >>"$_log" 2>/dev/null || true
    # Best-effort notifications — fail-safe, NEVER block or fail the trap.
    if [ -n "$_notify" ] && [ -x "$_notify" ]; then
      printf "{\"hook_event_name\":\"Notification\",\"notification_type\":\"drain_died\",\"message\":\"review drain died without a result: %s\"}" "$_pr" \
        | bash "$_notify" >/dev/null 2>&1 </dev/null || true
    fi
    if [ -n "$_webhook" ] && [ -x "$_webhook" ]; then
      bash "$_webhook" --event-type gate --gate-type drain_died --context "$_pr" >/dev/null 2>&1 </dev/null || true
    fi
  fi
}
trap trap_cleanup EXIT
# WRAPPER KIND (proc-registry.sh header): the runner runs in the BACKGROUND and a TERM/INT/HUP to
# this wrapper (a reap, or the stop hint below) is passed on to it; the wrapper then keeps waiting
# while the runner lives, so trap_cleanup (salvage, worktree removal, lock release LAST) never runs
# under a live runner. A signal that lands before the runner exists is remembered (_term) and the
# runner is then never started, or is TERMed the moment its pid is known. A normal run is
# unchanged: wait returns the runner exit status, exactly what the foreground call returned.
_cp=""; _term=""
_fwd() { _term=1; [ -z "$_cp" ] || kill -TERM "$_cp" 2>/dev/null; }
trap _fwd TERM INT HUP
# Process registry (af/39e): _dreg holds the ONE proc-registry.sh call line of this launcher, fail-safe and fully
# redirected (a registry failure changes nothing about the drain). The wrapper registers its own pid through it
# BEFORE the runner launches and never inside trap_cleanup. No --grace: the teardown grace of the wrapper entry is
# the GRACE table of proc-registry.sh, never a number here.
_dreg() {
  [ -z "$_reg" ] || bash "$_reg" register --kind drain --repo "$_mg" --session-id "$_sid" "$@" </dev/null >/dev/null 2>&1
  return 0
}
_dreg --pid "$$" --purpose "review-drain wrapper for $_pr" --stop-hint "kill -TERM $$ (the review-drain wrapper of $_pr; worktree $_wt, lock $_lock)"
cd "$_wt" || exit 0
[ -z "$_term" ] || { _exit_code=143; exit 143; }
env LOOMWRIGHT_UNATTENDED=worker "$_bin" -p --plugin-dir "$_pdir" $_iso --permission-mode "$_pmode" --allowedTools "$_atools" --disallowedTools "$_dtools" --agent "$_runner" --session-id "$_sid" "$_pr" >>"$_log" 2>&1 </dev/null &
_cp=$!
# ... and the runner session as its OWN entry (owner = this wrapper, so a reap reaches it only through
# that entry); backgrounded, so its bounded --expect wait never delays the wait below.
{ _dreg --pid "$_cp" --owner-pid "$$" --purpose "review-drain session (runner) of wrapper $$ for $_pr" --expect "--agent $_runner" --stop-hint "kill -TERM $$ (its wrapper passes the TERM on)" & }
[ -z "$_term" ] || kill -TERM "$_cp" 2>/dev/null
wait "$_cp"; _exit_code=$?
while kill -0 "$_cp" 2>/dev/null; do wait "$_cp"; _exit_code=$?; done
exit "$_exit_code"
'
( nohup bash -c "$WRAPPER" _ "$MAIN_GITDIR" "$WT_PATH" "$LOCK_DIR_ABS" "$CLAUDE_BIN" "$RUNNER" "$PR_URL" "$RUN_LOG_ABS" "$SALVAGE_BIN" "$PERMISSION_MODE" "$ALLOWED_TOOLS_REAL" "$DISALLOWED_TOOLS_REAL" "$MARKER_ABS" "$NOTIFY_BIN" "$WEBHOOK_BIN" "$GUARD_SESSION_ID" "$PROC_REGISTRY_BIN" "$DRAIN_PLUGIN_ROOT" "$ISOLATION_FLAGS" "$SEAT_DIR" >/dev/null 2>&1 & ) >/dev/null 2>&1 || true

log "dispatched review-pr-runner for $PR_URL (worktree: $WT_PATH, log: $RUN_LOG)"
exit 0
