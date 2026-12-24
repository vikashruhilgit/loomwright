#!/usr/bin/env bash
# write-run.sh — ADAPTER (loomwright/scripts/adapters/providers/). Runs the EDIT
# STEP of a routed write seat (`scripts/resolve-routing.sh write-seats` prints
# the seat ids; this header does not restate them) on a granted non-Claude
# provider CLI, in a caller's own checkout. The calling Claude task still runs
# every post-edit step itself (tests/lint, outputs_verified, the local commit,
# its result block): the provider never commits or pushes, and nothing it says
# decides anything here.
#
# USAGE
#   write-run.sh --provider <name>[:<model>] --seat <write-seat> \
#       --worktree <dir> --prompt <file> --out <json>
#   write-run.sh --start --provider … --seat … --worktree … --prompt … --out <json>
#   write-run.sh --wait --out <json> [--max-wait <s>]
#   write-run.sh --restore <sha> --worktree <dir>
#   write-run.sh --check-repo --worktree <dir>
#
#   The first form is the BLOCKING form: launch, wait, kill and restore in this
#   one call. `--start` / `--wait` are the DETACHED form (§"DETACHED MODE").
#
#   --provider  A provider-table entry (`provider-<name>.sh` beside this file),
#               optionally `:<model>`. NAME is allowlisted to [A-Za-z0-9_-]
#               before it is spliced into a sourced path.
#   --seat      A write seat id (checked against `resolve-routing.sh
#               write-seats`; anything else is a usage error).
#   --worktree  The TOP LEVEL of the checkout the provider edits (a linked
#               worktree, or the project root). The CLI runs with this cwd.
#   --prompt    File holding the edit instructions (folded verbatim, after a
#               fixed preamble, into the prompt sent to the provider).
#   --out       Where the one JSON result object is written.
#   There is no home-mode argument: the CLI is ONLY ever started through
#   `launch_provider_cli isolated` (launch-provider-cli.sh beside this file), so
#   the real HOME — and with it the harness's user settings file, whose
#   `permissions.defaultMode` would override the provider's pin — never reaches
#   the CLI. That launcher also refuses to copy anything under `.claude` in.
#
# ENV (optional)
#   LOOMWRIGHT_WRITE_CLI_TIMEOUT  Positive integer seconds bounding the CLI
#                                 (default 420). Empty / non-numeric / zero falls
#                                 back to 420; anything above 480 is clamped to
#                                 480, so the launch, its TERM->KILL chain and the
#                                 restore all end inside a 600-second caller-side
#                                 bound (a Bash tool call made with timeout
#                                 600000). A kill at that outer bound would leave
#                                 the provider's partial edits with no restore.
#                                 That is the BLOCKING form. On the DETACHED path
#                                 (--start) the runner, not a Bash call, holds the
#                                 bound, so the 480 clamp does not apply there: the
#                                 bound is this env var when it is set (non-empty),
#                                 else the `.supervisor/config.json` key
#                                 `write_cli_timeout_seconds` (a positive JSON
#                                 integer), read from the checkout's run root
#                                 (run-root.sh's lw_run_root, as resolve-routing.sh
#                                 resolves it; the checkout itself when it has no
#                                 link). Default 1800; above 3600 is clamped to 3600;
#                                 an invalid value (empty, non-numeric, zero, an
#                                 unparsable config, jq missing) is the default.
#
# OUTPUT (written to --out; exit 0 on EVERY outcome, 2 on a usage error only;
# --wait also exits 3 while the run is still `running`)
#   {
#     "write_status": <one of the closed list below>,
#     "provider": "<name>", "model": "<model>" | null,
#     "changed_files": [ "<path>", ... ],   # always an array: the paths the
#                       # provider changed (tracked edits + every untracked
#                       # file absent from the pre-launch untracked snapshot,
#                       # IGNORED OR NOT — a .gitignore it wrote hides nothing
#                       # here; a new file inside an already-ignored dir counts
#                       # too), measured BEFORE the tree restore
#                       # (and after the git dirs and config are verified back);
#                       # [] on a pre-launch refusal, and when the git dirs or
#                       # config could not be put back (then no index or tree
#                       # command runs at all)
#     "tree_restored": true | false,        # present only on a post-launch
#                       # status: true when the tree is verified back at the
#                       # pre-launch commit and git state (the restore below ran
#                       # and was verified, or a launch-setup failure meant no CLI
#                       # ever started); false on `ok` (nothing restored, the
#                       # edits stay for the caller) and when a restore could not
#                       # be completed
#     "cost": "unknown",                    # Loomwright meters no routed provider's spend
#     "usage": "unknown" | {…},             # the provider CLI's OWN usage report
#                       # (usage-lib.sh, when the entry declares
#                       # PROVIDER_USAGE_SHAPE); "unknown" on a pre-launch
#                       # refusal and whenever the answer doesn't carry it
#     "notes": "<short string>"             # present only when not `ok`
#   }
#
# write_status — a CLOSED enum owned by this header:
#   Pre-launch refusals (no CLI started, the tree is not touched), checked in
#   this order:
#     provider_unavailable        NAME fails the allowlist, no provider-<name>.sh,
#                                 or its CLI is not on PATH
#     write_claude_is_task_path   NAME is `claude`: a Claude edit is the calling
#                                 task's own path, never a launched CLI
#     provider_not_granted        the worktree repo's user-scope grant
#                                 (resolve-egress-config.sh PROVIDER_GRANTS) does
#                                 not name the provider
#     write_not_granted           PROVIDER_WRITE_GRANTS does not hold
#                                 `<seat>:<provider>`
#     write_unpinnable            the provider file defines no provider_write_argv
#     write_launch_in_progress    a detached run holds this worktree's launch lock
#                                 and is live, or died with no result that a
#                                 --wait has not yet recovered (run --wait on its
#                                 --out first). Checked BEFORE write_tree_dirty, so
#                                 a live provider's edits never read as a dirty
#                                 tree to clean; checked by --start, its runner and
#                                 the blocking form. Checked again LAST, where
#                                 --start alone takes the lock (and refuses here if
#                                 another --start took it in between). `notes`
#                                 name the holding run's --out when its lock
#                                 records one. Unlike every other refusal, the
#                                 tree is NOT the caller's: a live provider may be
#                                 editing it, so the caller runs --wait on that
#                                 --out, never a fix or a retry there
#     write_tree_dirty            the worktree had uncommitted or untracked
#                                 non-ignored changes (so a restore could not tell
#                                 the provider's files from the caller's)
#     write_repo_settings_present the worktree root holds a
#                                 `.claude/settings.local.json` (even gitignored)
#                                 that is not the label-only file, or a
#                                 `.claude/settings.json` with a `permissions` key
#                                 (or one that cannot be parsed): a repo-side file
#                                 that could widen the pin, which the eligibility
#                                 probe never tested. The label-only file is
#                                 ACCEPTED: one JSON object whose only key is
#                                 `env`, whose `env` holds only a string
#                                 `OTEL_RESOURCE_ATTRIBUTES` — what the telemetry
#                                 hook set-otel-resource-attrs.sh writes in every
#                                 telemetry-on repo. It holds no permission, hook
#                                 or launch setting, so it cannot widen the pin.
#                                 Any other shape, a symlink, a file jq cannot
#                                 parse, or jq missing still refuses. The rule's
#                                 one home is repo_settings_check below, shared
#                                 with --check-repo MODE.
#     write_prompt_carries_code   --seat worker only: the prompt file holds a
#                                 fenced code block (a line starting ``` or ~~~,
#                                 after optional blanks), a `diff --git` line, or
#                                 a `--- ` line, then a `+++ ` line, then an
#                                 `@@ … @@` hunk line. A routed worker describes
#                                 the task; the provider writes the code. The fix
#                                 seats' prompts are not checked (they may quote
#                                 reviewer findings). A pattern check only: code
#                                 pasted unfenced as prose is not caught
#   Before any of them, an --out whose `<out>.run/` is a detached run's that is
#   live, being set up, or died with no result no --wait has recovered is never
#   written: --start says so on stderr and exits 0 (--out still holds that run's
#   `running` or result: --wait on it), the blocking form exits 2. A refusal
#   --start would write over such an --out (another --start raced it) is the
#   same stderr-and-exit.
#   Not final:
#     running             written by --start only, with "run_id"; a --wait that
#                         exits 3 leaves it in place. NEVER a final status: the
#                         result is what --out holds after a --wait exits 0.
#   Post-launch:
#     ok                  the CLI ended inside the bound with exit 0 and the git
#                         fingerprint is unchanged. The edits stay.
#     write_timeout       the bound fired (process group killed)
#     write_failed        the CLI exited non-zero, could not be launched, or this
#                         script was interrupted mid-launch
#     write_protected_path
#                         the CLI ended `ok` with an unchanged fingerprint, but
#                         changed_files holds a path the test-integrity guard
#                         protects, or a `.gitignore` / `.gitattributes` at any
#                         depth (provider-authored ignore or attribute rules are
#                         never kept), or the guard could not be run on them, or
#                         the changed or untracked files could not be listed —
#                         a path holding a newline included, which is never
#                         split into lines (fail closed). The judge is guard-test-integrity.sh itself
#                         (its Write|Edit matcher, fed one synthetic Write
#                         payload per changed path: the ONE home of the
#                         protected list, never a copy here). Checked whether or
#                         not a session is armed (every write seat's caller arms
#                         one), and the guard's opt-out env is NOT honoured (a
#                         caller can set this script's env inline, never the
#                         hook's). `notes` names the paths. The tree is restored.
#     write_git_tampered  the worktree's own HEAD or branch ref moved, or the
#                         remotes, local/common config (included files too),
#                         worktree config, info/exclude, info/attributes, the
#                         checkout's `.git` gitfile or `commondir` file (or where
#                         git resolves the git dir / common dir), or non-sample
#                         hooks (common dir and a core.hooksPath dir included)
#                         changed: the provider committed or rewired git. `notes`
#                         names every changed fingerprint section and path
#                         (config keys, never values). ALSO the status of any
#                         restore that could not be completed and verified (then
#                         tree_restored: false), never a softer one — the one
#                         exception: a detached run whose checkout was REMOVED
#                         while the CLI ran reads write_failed, tree_restored
#                         false (no checkout is left to restore; no git runs).
#   The provider's reply text is never read for the status.
#
# UNTRACKED SNAPSHOT — just before launch, every untracked file is listed with
# `git ls-files --others` WITHOUT --exclude-standard (file granularity, no ignore
# rules consulted). The tree is clean then, so that list is the ignored content
# that already exists. After launch, an untracked path absent from it is the
# provider's whatever the ignore rules then say: it is in changed_files, put to
# the guard, and removed by the restore. A file another process creates in the
# checkout while the CLI runs counts the same way (the checkout is the
# provider's for the launch).
#
# RESTORE — on every non-`ok` post-launch status: first every new untracked
# FILE (absent from the untracked snapshot, ignored or not) is removed — so a
# planted .gitignore / .gitattributes is gone before git reads rules again —
# then the tracked tree goes back to the pre-launch HEAD (`git reset --hard`)
# and untracked non-ignored files are removed (`git clean -ffd`, no -x). Only
# paths absent from the snapshot are ever removed: content that existed before
# the launch, ignored or not, is never touched. A new nested repository (one
# `dir/` entry) is never removed (it may be another process's worktree): it is
# left, named in notes, and the restore reads incomplete. Nothing is removed
# when the untracked listing fails (a path holding a newline fails it rather
# than forge lines), and only a regular file or symlink reached through real,
# non-repository directories is ever removed (never through a symlink). Verified
# afterwards too: the listing works and no new untracked path remains. On write_git_tampered the git state goes
# back FIRST, in this order: (1) the checkout's own pointers — the `.git`
# gitfile and the git dir's `commondir` file — from their byte snapshots, then
# git must resolve the pre-launch git dir and common dir again; (2) the
# worktree's config.worktree; (3) the SHARED common-dir files (common config,
# info/exclude, info/attributes, the hooks dir; hook files the provider added are
# removed) from the shared baseline below; (4) HEAD and the worktree's own branch
# ref. Before ANY index or tree command (changed_files, reset, clean, status)
# the git dirs must resolve to the pre-launch paths and the config git loads
# (included files too) must equal the baseline's; otherwise none runs, the tree
# is left as it is, and the result is write_git_tampered with tree_restored
# false — so neither a redirected commondir nor a planted filter/process driver
# ever executes under the real HOME. Every restore and post-launch git command
# pins GIT_DIR / GIT_COMMON_DIR / GIT_WORK_TREE to the pre-launch paths and
# overrides core.fsmonitor and core.hooksPath. Verified afterwards: HEAD is the
# pre-launch commit, the tree is clean, and the git state matches.
#
# SHARED BASELINE — parallel siblings share the common dir, so a launch snapshot
# taken while another write-run was active may already hold that run's planted
# hook or config, and writing it back would re-plant what the sibling's restore
# removed. So each run registers in `<common dir>/loomwright-write-runs/` (a
# O_EXCL lock file; dead pids are pruned). A run that finds no other live run takes
# the shared snapshot and publishes it as the baseline; a run that finds one
# uses the published baseline instead of its own snapshot. The shared files are
# only ever restored to (and verified against) that baseline, taken when no
# provider was running. The registry is removed by the last run out.
#
# --restore MODE — `write-run.sh --restore <sha> --worktree <dir>`: the tree
# restore's reset and clean on their own (no untracked snapshot exists here, so
# no new-file step — see HONEST LIMITS), for a caller whose write-run returned `ok` but whose
# post-edit gate then failed. Starts no CLI. Refuses, changing nothing, when
# HEAD is not <sha>. Prints ONE line of JSON to stdout and exits 0:
#   {"restore_status": "ok" | "restore_head_moved" | "restore_failed",
#    "sha": "<sha>", "tree_restored": true | false, "notes": "..."?}
#
# --check-repo MODE — `write-run.sh --check-repo --worktree <dir>`: the repo-
# settings checks of write mode (repo_settings_check, the ONE home of that rule)
# on their own, for `setup-providers.sh check` and `setup-routing.sh apply`, so a
# repo that would refuse every routed edit says so at setup time. Starts no CLI,
# reads no grant, writes nothing, and never reports write_tree_dirty (a dirty
# tree is a launch-time state, not a repo blocker). Prints ONE line of JSON to
# stdout and exits 0 (2 on a usage error only):
#   {"repo_check": "ok"}
#   {"repo_check": "<write_status>", "notes": "..."}
#
# DETACHED MODE — so a routed edit can run longer than one Bash tool call.
#   `--start` (write mode's flags plus --start) runs the same pre-launch refusals
#   in the same order, in this process, so a refusal still answers at once in
#   --out with no CLI started. Otherwise it takes the worktree's launch lock
#   (`loomwright-write-launch`, an O_EXCL file in the checkout's own git dir,
#   never in the tree), saves the run's state in `<out>.run/` beside --out
#   (meta, a copy of the prompt, the runner's pid; later the runner's snapshot,
#   its saved pre-launch state and the provider's process group id), writes
#   {"write_status":"running","run_id":"…",…} to --out and starts this script's
#   own blocking mode again as the RUNNER: in its own process group (the
#   launcher's `_lpc_exec`), its stdin/stdout/stderr off the caller's, SIGHUP
#   ignored, so it outlives the caller's Bash call and the caller itself. Then
#   --start exits 0. The runner repeats the refusals (the lock is its own), runs
#   the launch with the detached bound (§"ENV") and owns the whole post-launch
#   path: the bound, the TERM->KILL of the provider's group, the fingerprint,
#   the protected-path judge and the restore. It writes the result to --out
#   atomically (temp file in the same dir, then mv), releases the lock and
#   removes `<out>.run/`. The caller never restores a running launch.
#   `--wait --out <json> [--max-wait <s>]` blocks up to <s> seconds (default
#   540, never above 570; empty / non-numeric / zero is 540) and exits 0 once
#   --out holds a final status, or prints STILL-RUNNING and exits 3 with
#   `running` still there: call --wait again (the `scripts/ci-local.sh --wait`
#   contract). Exit 2 is a usage error (including an --out no --start wrote).
#   Every wait inside one --wait is under that deadline (the wait for a finished
#   runner to release its lock too), and a recovery (below) starts only at its
#   first check or with WRITE_WAIT_RECOVER_HEADROOM (25) seconds of it left —
#   otherwise STILL-RUNNING, and the next --wait recovers at its first check — so
#   a --wait ends by --max-wait plus a recovery's group stop (about 2 s) and
#   restore, inside the caller's 600-second Bash bound unless that restore alone
#   takes more than 25 s.
#   A runner that exits before it launched with no result written (a usage
#   error, any other pre-launch exit) writes write_failed, tree_restored true
#   ("no CLI was started") to --out on its way out.
#   A runner that died with no result (its pid gone, re-read after): --wait
#   stops the provider's and the runner's process groups it recorded (each id
#   with its start time, so a reused id is never signalled), then runs
#   the same evaluate-and-restore (finish_post_launch) from the runner's saved
#   pre-launch state and reports write_failed with tree_restored true, or
#   write_git_tampered with tree_restored false when the restore cannot be
#   verified (or the saved state is incomplete); exit 0. One --wait recovers at
#   a time (an O_EXCL lock in `<out>.run/`). A runner that died before it
#   launched reads write_failed, tree_restored true (no CLI was started).
#
# CONSENT —the grant is read from the worktree's OWN repo through
# resolve-egress-config.sh (user scope, keyed by that repo's slug), exactly like
# lens-run.sh. There is no flag or environment bypass.
#
# HONEST LIMITS — the launcher is blast-radius reduction, not a sandbox: the CLI
# can still write outside the worktree and reach the network. PRE-EXISTING
# gitignored content (e.g. `.supervisor/`) is not checked by write_tree_dirty,
# and an edit to or deletion of it during the launch is neither detected nor
# undone (only NEW untracked paths are, ignored or not). The untracked snapshot
# lists every ignored file, so a huge ignored tree (node_modules) costs two
# listings. --restore MODE has no snapshot: it removes untracked non-ignored
# files only, so a new ignored file an `ok` launch left (named in that launch's
# changed_files) stays. Ignore rules outside the checkout (the real HOME's
# global excludes file) are trusted by the final `git clean`. The `own` fingerprint scope (git-integrity-lib.sh) does not see a NEW
# branch or tag. A SIGKILL of the blocking form skips the restore (hence the
# clamp) and leaves its registry entry, which the next run prunes as a dead
# pid. A SIGKILL of the detached runner is recovered by the next --wait from
# `<out>.run/`, which the provider could also write; it stops the provider's
# group only when the runner had recorded it (pgrep and ps find it) and the group
# is still the recorded one (its leader's `ps -o lstart=` start time, read in UTC
# and the C locale, or with the leader gone a member running write-run.sh or the
# provider CLI). A group that
# is not is left alone and named in notes, so with no start time recorded (ps
# could not read it) a provider still running is not stopped; on Linux lstart is
# boot time plus start ticks, so a wall-clock step (NTP, VM resume) between the
# record and the --wait makes a live recorded group read as not recorded, and
# it is likewise left alone and named. A pid that
# another write-run.sh has reused reads as a live runner. With neither
# perl nor python3 the runner shares the caller's process group, so a kill of
# that group stops it, unrestored until a --wait recovers it. The runner is not
# registered in proc-registry.sh, so /janitor and the SessionStart summary do
# not show it as the plugin's; its own bound and TERM->KILL still end it. A
# caller that removes the checkout while a runner runs (a drain's worktree, a
# worker's at cleanup) leaves nothing to restore: write_failed, restored false.
# While
# a provider runs, anything it plants in shared git state is live for every
# sibling's own (unpinned) git commands until its restore returns. The snapshots
# and the baseline are files the provider could also write. A legitimate change
# to the shared files made while runs overlap (say, branch tracking config) is
# reverted by a tampered run's restore to the baseline.
#
# PROVIDER FILE CONTRACT ADDITION (beyond lens-run.sh's header):
#   provider_write_argv()  — OPTIONAL. Reads MODEL / PROMPT_CONTENT /
#                            WORKSPACE_DIR, sets PROVIDER_ARGV, prompt LAST: the
#                            provider's pin mode plus explicit allow rules for
#                            file read/edit tools only. Absent => write_unpinnable.
#
# TEST-ONLY INTROSPECTION HATCH (never read by a decision): when
# LOOMWRIGHT_WRITE_DEBUG_TIMEOUT_FILE is set, the effective CLI timeout is written
# there so test-write-run.sh can pin the default and the clamp (the detached
# runner's too); when LOOMWRIGHT_WRITE_DEBUG_WAIT_FILE is set, --wait writes its
# effective --max-wait there.
#
# Bash 3.2 compatible; no jq needed (the JSON is built here). The detached
# path's one config read uses WRITE_JQ and is the default without it.

set +e   # FAIL-SAFE beyond usage errors — see the exit contract above.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The jq this script parses with: LOOMWRIGHT_JQ_BIN's when set, as lens-run.sh resolves it.
WRITE_JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
WRITE_CLI_TIMEOUT_DEFAULT=420
WRITE_CLI_TIMEOUT_MAX=480
# The detached form (header §"DETACHED MODE"): the runner's bound, and one --wait's block.
WRITE_BG_TIMEOUT_DEFAULT=1800
WRITE_BG_TIMEOUT_MAX=3600
WRITE_WAIT_DEFAULT=540
WRITE_WAIT_MAX=570
# Budget a --wait keeps for a dead runner's recovery (header §"DETACHED MODE").
WRITE_WAIT_RECOVER_HEADROOM=25

USAGE_WHY=""
usage_error() {
  USAGE_WHY="$1"   # a detached runner's EXIT path names it in --out (detached_release)
  printf 'write-run.sh: %s\n' "$1" >&2
  printf 'usage: write-run.sh [--start] --provider <name>[:<model>] --seat <write-seat> --worktree <dir> --prompt <file> --out <json>\n' >&2
  printf '       write-run.sh --wait --out <json> [--max-wait <s>]\n' >&2
  printf '       write-run.sh --restore <sha> --worktree <dir>\n' >&2
  printf '       write-run.sh --check-repo --worktree <dir>\n' >&2
  exit 2
}

# clamp_secs <raw> <default> <max> — <raw> as whole seconds: empty, non-numeric
# or zero is <default>, above <max> is <max>; leading zeros are stripped so the
# value is never read as octal, and a long one is kept short.
clamp_secs() {
  local v="$1"
  case "$v" in
    ''|*[!0-9]*) v="$2" ;;
  esac
  v="$(printf '%s' "$v" | sed 's/^0*//')"
  [ -n "$v" ] || v="$2"
  if [ "${#v}" -gt 6 ] || [ "$v" -gt "$3" ]; then
    v="$3"
  fi
  printf '%s' "$v"
}

# json_str <s> — <s> as a JSON string literal (control characters other than
# tab / newline / CR are dropped).
json_str() {
  local s
  s="$(printf '%s' "$1" | env LC_ALL=C tr -d '\000-\010\013\014\016-\037')"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\t'/\\t}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  printf '"%s"' "$s"
}

# id_lstart <pid> — <pid>'s start time (`ps -o lstart=`, read in UTC and the C
# locale, trimmed), or nothing (no such process, or ps cannot read it). ps
# renders lstart in the caller's zone and locale, and the runner that records it
# and the --wait that compares it may run under different ones, so both are pinned.
id_lstart() {
  env TZ=UTC0 LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | sed 's/^ *//; s/ *$//'
}

# record_id <file> <pid> — <pid> to <file> atomically: line 1 the id (what every
# reader takes with `head -n 1`), line 2 `lstart=<its start time>`, which
# detached_stop_groups matches before it signals that group.
record_id() {
  printf '%s\nlstart=%s\n' "$2" "$(id_lstart "$2")" > "$1.tmp.$$" 2>/dev/null \
    && mv -f "$1.tmp.$$" "$1" 2>/dev/null
}

# ---- parse args ---------------------------------------------------------------
PROVIDER_ARG=""; SEAT=""; WORKTREE=""; PROMPT_FILE=""; OUT_FILE=""; RESTORE_SHA=""; RESTORE_MODE=0; CHECK_MODE=0
START_MODE=0; WAIT_MODE=0; MAX_WAIT_ARG=""; MAX_WAIT_SET=0; RUNNER_ID=""
while [ $# -gt 0 ]; do
  case "$1" in
    --check-repo) CHECK_MODE=1; shift ;;
    --start) START_MODE=1; shift ;;
    --wait) WAIT_MODE=1; shift ;;
    --provider|--seat|--worktree|--prompt|--out|--restore|--max-wait|--runner)
      [ $# -ge 2 ] || usage_error "$1 needs a value"
      case "$1" in
        --provider) PROVIDER_ARG="$2" ;;
        --seat) SEAT="$2" ;;
        --worktree) WORKTREE="$2" ;;
        --prompt) PROMPT_FILE="$2" ;;
        --out) OUT_FILE="$2" ;;
        --restore) RESTORE_SHA="$2"; RESTORE_MODE=1 ;;
        --max-wait) MAX_WAIT_ARG="$2"; MAX_WAIT_SET=1 ;;
        --runner) RUNNER_ID="$2" ;;   # internal: --start's re-entry as the detached runner
      esac
      shift 2 ;;
    *) usage_error "unrecognized argument: $1" ;;
  esac
done

# DETACHED: "" (the blocking form), start, runner, wait, or recover (a --wait
# restoring for a runner that died with no result).
DETACHED=""; RUN_ID=""; STATE_DIR=""; RECOVER=0
if [ "$START_MODE" = "1" ] || [ "$WAIT_MODE" = "1" ] || [ -n "$RUNNER_ID" ]; then
  [ "$CHECK_MODE$RESTORE_MODE" = "00" ] || usage_error "--start / --wait do not combine with --restore or --check-repo"
  [ "$START_MODE$WAIT_MODE" != "11" ] || usage_error "--start and --wait are separate calls"
  [ -z "$RUNNER_ID" ] || [ "$START_MODE$WAIT_MODE" = "00" ] || usage_error "--runner is internal to --start"
  [ -n "$OUT_FILE" ] || usage_error "--out is required"
  # Absolute, so the runner and every later --wait name the same file and state dir.
  case "$OUT_FILE" in /*) ;; *) OUT_FILE="$(pwd -P)/$OUT_FILE" ;; esac
  STATE_DIR="$OUT_FILE.run"
fi
[ "$MAX_WAIT_SET" = "0" ] || [ "$WAIT_MODE" = "1" ] || usage_error "--max-wait needs --wait"
if [ "$START_MODE" = "1" ]; then
  DETACHED="start"; RUN_ID="wr-$(date +%Y%m%d%H%M%S 2>/dev/null)-$$"
elif [ -n "$RUNNER_ID" ]; then
  case "$RUNNER_ID" in ""|*[!A-Za-z0-9-]*) usage_error "--runner needs a run id" ;; esac
  DETACHED="runner"; RUN_ID="$RUNNER_ID"
  # Detached from the caller: a hangup of its terminal or session never stops the runner.
  trap '' HUP
  record_id "$STATE_DIR/runner.pid" "$$"
elif [ "$WAIT_MODE" = "1" ]; then
  DETACHED="wait"
fi

LAUNCHED=0
RESULT_WRITTEN=0
SNAP=""; RAW_OUT=""; RAW_ERR=""; FP_BEFORE=""
USAGE_JSON='"unknown"'
NAME=""; MODEL=""

# write_json <status> <changed_json_array> <tree_restored:true|false|""> [notes]
# The ONE writer of the --out object. Every detached form writes it atomically
# (a temp file in the same dir, then mv), so a --wait never reads half of it.
write_json() {
  local status="$1" changed="$2" restored="$3" notes="${4:-}" model_json dst="$OUT_FILE"
  # A recovery's result names every recorded group it left alone (detached_stop_groups).
  [ "$RECOVER" = "1" ] && [ -n "$STOP_NOTES" ] && notes="${notes:-$status}; $STOP_NOTES"
  if [ -n "$MODEL" ]; then model_json="$(json_str "$MODEL")"; else model_json="null"; fi
  [ -n "$DETACHED" ] && dst="$OUT_FILE.tmp.$$"
  {
    printf '{"write_status":%s,"provider":%s,"model":%s,"changed_files":%s' \
      "$(json_str "$status")" "$(json_str "$NAME")" "$model_json" "$changed"
    [ -n "$restored" ] && printf ',"tree_restored":%s' "$restored"
    [ "$status" = "running" ] && printf ',"run_id":%s' "$(json_str "$RUN_ID")"
    printf ',"cost":"unknown","usage":%s' "$USAGE_JSON"
    [ "$status" != "ok" ] && printf ',"notes":%s' "$(json_str "${notes:-$status}")"
    printf '}\n'
  } 2>/dev/null > "$dst"
  [ "$dst" = "$OUT_FILE" ] || mv -f "$dst" "$OUT_FILE" 2>/dev/null
  RESULT_WRITTEN=1
}

# st_get <key> <file> — the value of the first `<key>=` line of a state file.
st_get() { sed -n "s/^$1=//p" "$2" 2>/dev/null | head -n 1; }

# out_status — the write_status --out holds, or "" (no file, or not an object
# write_json wrote).
out_status() {
  [ -f "$OUT_FILE" ] || return 0
  sed -n '1s/^{"write_status":"\([a-z_]*\)".*/\1/p' "$OUT_FILE" 2>/dev/null
}

# pid_is_write_run <pid> — 0 when <pid> is a live process running this script
# (ps unavailable: alive is enough). `-ww`: the command is never cut to a
# COLUMNS width the caller's environment sets.
pid_is_write_run() {
  local cmd
  case "$1" in ""|*[!0-9]*) return 1 ;; esac
  kill -0 "$1" 2>/dev/null || return 1
  cmd="$(ps -ww -o command= -p "$1" 2>/dev/null)"
  case "$cmd" in ""|*write-run.sh*) return 0 ;; esac
  return 1
}

# run_unfinished <out> — 0 when <out>.run/ is a detached run's state whose
# runner is live, that a live --start is still setting up (no runner.pid yet,
# its meta's start_pid live: --out may still hold an older run's final status),
# or whose --out holds no final status (a dead runner that no --wait has
# recovered yet).
run_unfinished() {
  local st
  [ -d "$1.run" ] || return 1
  if [ ! -f "$1.run/runner.pid" ]; then
    pid_is_write_run "$(st_get start_pid "$1.run/meta")" && return 0
  fi
  pid_is_write_run "$(head -n 1 "$1.run/runner.pid" 2>/dev/null)" && return 0
  st="$(sed -n '1s/^{"write_status":"\([a-z_]*\)".*/\1/p' "$1" 2>/dev/null)"
  [ -z "$st" ] || [ "$st" = "running" ]
}

# group_is_recorded <pgid> <id-file> — 0 when process group <pgid> is still the
# one <id-file> recorded (record_id): its leader is live with the recorded start
# time, or, the leader gone, a member still runs write-run.sh or the provider
# CLI named in meta. A recovery runs exactly when the recorded runner is gone,
# so the id may since have been reused by another program's group leader.
group_is_recorded() {
  local rec now cli
  rec="$(st_get lstart "$2")"
  now="$(id_lstart "$1")"
  if [ -n "$now" ]; then
    [ -n "$rec" ] && [ "$now" = "$rec" ]
    return
  fi
  cli="$(st_get cli "$STATE_DIR/meta")"
  case "$cli" in *[!A-Za-z0-9._-]*) cli="" ;; esac
  ps -A -ww -o pgid=,command= 2>/dev/null | awk -v g="$1" -v c="$cli" '
    $1 == g && (index($0, "write-run.sh") || (c != "" && index($0, c))) { f = 1 }
    END { exit (f ? 0 : 1) }'
}

# detached_stop_groups — a dead runner's leftovers: the provider's process group
# and the runner's own, as recorded in the state dir. A group is signalled only
# when it is still alive, is not this process's group, is not 0 or 1, and is
# still the recorded one (group_is_recorded); a group that is not is left alone
# and named in STOP_NOTES, which a recovery's result carries. The KILL goes to a
# group verified at the TERM that still has a member: a group id is not reused
# while any member lives.
STOP_NOTES=""
detached_stop_groups() {
  local self f g e live="" i=0
  self="$(ps -o pgid= -p $$ 2>/dev/null | tr -d ' ')"
  for f in provider.pgid runner.pid; do
    g="$(head -n 1 "$STATE_DIR/$f" 2>/dev/null)"
    case "$g" in ""|*[!0-9]*|0|1) continue ;; esac
    [ "$g" = "$self" ] && continue
    kill -0 -- -"$g" 2>/dev/null || continue
    if ! group_is_recorded "$g" "$STATE_DIR/$f"; then
      STOP_NOTES="${STOP_NOTES:+$STOP_NOTES; }process group $g (from $f) was not signalled: it is not the group that was recorded (start time differs or was never recorded), so it may be another program's, and a provider still running under it was not stopped"
      continue
    fi
    kill -s TERM -- -"$g" 2>/dev/null
    live="$live $g"
  done
  [ -n "$live" ] || return 0
  while [ "$i" -lt 10 ]; do
    e=""
    for g in $live; do kill -0 -- -"$g" 2>/dev/null && { e="$g"; break; }; done
    [ -z "$e" ] && return 0
    sleep 0.2; i=$((i + 1))
  done
  for g in $live; do kill -s KILL -- -"$g" 2>/dev/null; done
  return 0
}

# detached_release — a runner's or a recovery's way out: stop the pgid side-car,
# drop the worktree's launch lock when it is this run's, remove `<out>.run/`.
# A runner leaving before it launched with no result written (a usage error —
# say `resolve-routing.sh write-seats` failing — or any other pre-launch exit)
# writes write_failed, tree_restored true, first: `<out>.run/` goes next, and a
# `running` --out with no state dir would read write_git_tampered at the next --wait.
DETACHED_SIDECAR=""; LAUNCH_LOCK=""
detached_release() {
  [ -n "$DETACHED_SIDECAR" ] && kill "$DETACHED_SIDECAR" 2>/dev/null
  DETACHED_SIDECAR=""
  if [ "$DETACHED" = "runner" ] && [ "$RESULT_WRITTEN" = "0" ] && [ "$LAUNCHED" = "0" ]; then
    [ -n "$NAME" ] || NAME="${PROVIDER_ARG%%:*}"
    case "$NAME" in *[!a-zA-Z0-9_-]*) NAME="" ;; esac
    write_json "write_failed" "[]" "true" "the detached runner stopped before it launched the CLI${USAGE_WHY:+ ($USAGE_WHY)}; no CLI was started"
  fi
  case "$DETACHED" in runner|recover) ;; *) return 0 ;; esac
  if [ -n "$LAUNCH_LOCK" ] && [ "$(st_get run_id "$LAUNCH_LOCK")" = "$RUN_ID" ]; then
    rm -f "$LAUNCH_LOCK" 2>/dev/null
  fi
  if [ -d "$STATE_DIR" ]; then
    chmod -R u+rwx "$STATE_DIR" 2>/dev/null
    rm -rf "$STATE_DIR" 2>/dev/null
  fi
  return 0
}
[ "$DETACHED" = "runner" ] && trap detached_release EXIT

# ---- --wait mode (header §"DETACHED MODE") ---------------------------------------
if [ "$DETACHED" = "wait" ]; then
  [ -z "$PROVIDER_ARG$SEAT$WORKTREE$PROMPT_FILE" ] || usage_error "--wait takes only --out and --max-wait"
  WAIT_SECS="$(clamp_secs "$MAX_WAIT_ARG" "$WRITE_WAIT_DEFAULT" "$WRITE_WAIT_MAX")"
  if [ -n "${LOOMWRIGHT_WRITE_DEBUG_WAIT_FILE:-}" ]; then
    printf '%s\n' "$WAIT_SECS" > "$LOOMWRIGHT_WRITE_DEBUG_WAIT_FILE" 2>/dev/null
  fi
  # A run exists only as its state dir or a write-run object in --out; anything
  # else (no file, a foreign file) is the caller's mistake and is left untouched.
  [ -d "$STATE_DIR" ] || [ -n "$(out_status)" ] || usage_error "--wait: no run was started with --out $OUT_FILE"
  wait_from=$SECONDS; first_check=1
  while :; do
    W_ST="$(out_status)"
    if [ -n "$W_ST" ] && [ "$W_ST" != "running" ]; then
      # Final. The runner writes its result, then releases the lock and removes
      # its state dir: let it finish, within what is left of --max-wait, so a
      # --start right after this exit is not refused write_launch_in_progress.
      # (A leftover state dir of a finished run is cleared by the next --start.)
      i=0
      while pid_is_write_run "$(head -n 1 "$STATE_DIR/runner.pid" 2>/dev/null)" && [ "$i" -lt 60 ] \
            && [ $((SECONDS - wait_from)) -lt "$WAIT_SECS" ]; do
        sleep 0.5; i=$((i + 1))
      done
      printf 'write-run.sh --wait: %s — the result is in %s\n' "$W_ST" "$OUT_FILE"
      exit 0
    fi
    if ! pid_is_write_run "$(head -n 1 "$STATE_DIR/runner.pid" 2>/dev/null)"; then
      # Re-read: the runner may have written its result and gone in between.
      W_ST="$(out_status)"
      [ -n "$W_ST" ] && [ "$W_ST" != "running" ] && continue
      if [ ! -d "$STATE_DIR" ]; then
        write_json "write_git_tampered" "[]" "false" "the detached run left no saved state beside --out, so the checkout was neither checked nor restored; restored: false"
        printf 'write-run.sh --wait: write_git_tampered — the result is in %s\n' "$OUT_FILE"
        exit 0
      fi
      # A recovery (stop the groups, then the restore) starts only at this
      # --wait's first check or with WRITE_WAIT_RECOVER_HEADROOM seconds of the
      # budget left, so it ends inside the caller's 600-second Bash bound; else
      # STILL-RUNNING, and the next --wait recovers at its first check.
      if [ "$first_check" = "1" ] || [ $((SECONDS - wait_from + WRITE_WAIT_RECOVER_HEADROOM)) -le "$WAIT_SECS" ]; then
        # One --wait recovers at a time; a dead recoverer's lock is broken once.
        if ( set -C; printf '%s\n' "$$" > "$STATE_DIR/recover.lock" ) 2>/dev/null; then break; fi
        if ! pid_is_write_run "$(head -n 1 "$STATE_DIR/recover.lock" 2>/dev/null)"; then
          rm -f "$STATE_DIR/recover.lock" 2>/dev/null
          if ( set -C; printf '%s\n' "$$" > "$STATE_DIR/recover.lock" ) 2>/dev/null; then break; fi
        fi
      fi
    fi
    first_check=0
    if [ $((SECONDS - wait_from)) -ge "$WAIT_SECS" ]; then
      printf 'write-run.sh --wait: STILL-RUNNING after %ss — call --wait again (--out %s)\n' "$WAIT_SECS" "$OUT_FILE"
      exit 3
    fi
    sleep 0.5
  done
  # Recovery: the runner died with no result. Stop what it left running first.
  DETACHED="recover"; RECOVER=1
  RUN_ID="$(st_get run_id "$STATE_DIR/meta")"
  NAME="$(st_get name "$STATE_DIR/meta")"; MODEL="$(st_get model "$STATE_DIR/meta")"
  case "$NAME" in *[!a-zA-Z0-9_-]*) NAME="" ;; esac
  R_RUNNER_PID="$(head -n 1 "$STATE_DIR/runner.pid" 2>/dev/null)"
  detached_stop_groups
  trap detached_release EXIT
  if [ ! -f "$STATE_DIR/env" ]; then
    write_json "write_failed" "[]" "true" "the detached runner ended before it launched the CLI; no CLI was started"
    exit 0
  fi
  R_WT="$(st_get wt "$STATE_DIR/env")"
  R_GITDIR="$(st_get gitdir "$STATE_DIR/env")"; R_COMMONDIR="$(st_get commondir "$STATE_DIR/env")"
  R_PRE_SHA="$(st_get pre_sha "$STATE_DIR/env")"; R_PRE_REF="$(st_get pre_ref "$STATE_DIR/env")"
  R_SHARED="$(st_get shared_at_launch "$STATE_DIR/env")"
  LAUNCH_LOCK="$R_GITDIR/loomwright-write-launch"
  if [ -z "$R_WT" ] || [ ! -d "$R_WT" ]; then
    write_json "write_failed" "[]" "false" "the detached runner died and its checkout ${R_WT:-(unknown)} is gone; nothing was measured or restored"
    exit 0
  fi
  case "$R_PRE_SHA" in ""|*[!0-9a-f]*) R_PRE_SHA="" ;; esac
  case "$R_SHARED" in 0|1) ;; *) R_PRE_SHA="" ;; esac
  case "$R_GITDIR" in /*) ;; *) R_PRE_SHA="" ;; esac
  case "$R_COMMONDIR" in /*) ;; *) R_PRE_SHA="" ;; esac
  if [ -z "$R_PRE_SHA" ]; then
    write_json "write_git_tampered" "[]" "false" "the detached runner died and its saved pre-launch state is incomplete or malformed, so the checkout was neither checked nor restored; restored: false"
    exit 0
  fi
  WORKTREE="$R_WT"; SEAT="$(st_get seat "$STATE_DIR/meta")"
  PROVIDER_ARG="$NAME${MODEL:+:$MODEL}"; PROMPT_FILE="$STATE_DIR/prompt"
fi

[ -n "$WORKTREE" ] || usage_error "--worktree is required"
[ -d "$WORKTREE" ] || usage_error "--worktree is not a directory: $WORKTREE"
WT="$(cd "$WORKTREE" 2>/dev/null && pwd -P)"
if [ "$RECOVER" = "0" ]; then
  WT_TOP="$(git -C "$WT" rev-parse --show-toplevel 2>/dev/null)"
  [ -n "$WT_TOP" ] && WT_TOP="$(cd "$WT_TOP" 2>/dev/null && pwd -P)"
  [ -n "$WT_TOP" ] && [ "$WT_TOP" = "$WT" ] || usage_error "--worktree must be the top level of a git work tree: $WORKTREE"
fi

# wgit <args...> — git in the worktree with no fsmonitor and no hooks executing.
# Filter / process drivers come from config, so a restore keeps them out by
# putting the config back (and checking it) before any index or tree command.
wgit() {
  git -c core.fsmonitor=false -c core.hooksPath=/dev/null -C "$WT" "$@"
}

# rgit <args...> — wgit with GIT_DIR / GIT_COMMON_DIR / GIT_WORK_TREE pinned to
# the pre-launch paths once they are known (PIN_GITDIR set at launch setup), so
# a rewritten `.git` gitfile or `commondir` file cannot point a restore or
# post-launch command at a git dir and config the provider wrote.
PIN_GITDIR=""; PIN_COMMONDIR=""
rgit() {
  if [ -n "$PIN_GITDIR" ]; then
    GIT_DIR="$PIN_GITDIR" GIT_COMMON_DIR="$PIN_COMMONDIR" GIT_WORK_TREE="$WT" wgit "$@"
  else
    wgit "$@"
  fi
}

# settings_local_is_label_only <file> — 0 ONLY when <file> is a regular file
# (never a symlink) that jq parses as exactly one JSON object whose only key is
# `env`, whose `env` is an object holding only `OTEL_RESOURCE_ATTRIBUTES`, a
# string: the label-only file the telemetry hook writes. jq missing, a parse
# failure or any other shape is 1 (header §"write_status").
settings_local_is_label_only() {
  [ -L "$1" ] && return 1
  [ -f "$1" ] || return 1
  command -v "$WRITE_JQ" >/dev/null 2>&1 || return 1
  "$WRITE_JQ" -se 'length == 1 and (.[0]
      | type == "object"
      and (keys == ["env"])
      and (.env | type == "object")
      and (.env | keys == ["OTEL_RESOURCE_ATTRIBUTES"])
      and (.env.OTEL_RESOURCE_ATTRIBUTES | type == "string"))' "$1" >/dev/null 2>&1
  case "$?" in
    0) return 0 ;;   # the label-only shape
    1) return 1 ;;   # parsed, another shape
    *) return 1 ;;   # not parsed (or jq failed): never accepted
  esac
}

# repo_settings_check — the ONE home of the repo-settings rule, used by write
# mode's pre-launch refusals and by --check-repo MODE. Reads $WT/.claude only.
# Sets RS_STATUS ("" when nothing blocks, else write_repo_settings_present) and
# RS_NOTES.
repo_settings_check() {
  local d="$WT/.claude"
  RS_STATUS=""; RS_NOTES=""
  if [ -e "$d/settings.local.json" ] || [ -L "$d/settings.local.json" ]; then
    if ! settings_local_is_label_only "$d/settings.local.json"; then
      RS_STATUS="write_repo_settings_present"
      RS_NOTES="the worktree root holds .claude/settings.local.json with more than the telemetry label (only env.OTEL_RESOURCE_ATTRIBUTES is accepted), or one that is a symlink or could not be read; it could widen the provider's pin"
      return 0
    fi
  fi
  if [ -e "$d/settings.json" ] || [ -L "$d/settings.json" ]; then
    if ! command -v "$WRITE_JQ" >/dev/null 2>&1 \
       || ! "$WRITE_JQ" -e 'type == "object" and (has("permissions") | not)' "$d/settings.json" >/dev/null 2>&1; then
      RS_STATUS="write_repo_settings_present"
      RS_NOTES="the worktree root holds .claude/settings.json with a permissions key (or one that could not be read), which could widen the provider's pin"
      return 0
    fi
  fi
  return 0
}

# untracked_all <out> — every untracked file in the worktree, one path per line,
# sorted, IGNORE RULES NOT CONSULTED (`ls-files --others` without
# --exclude-standard: a .gitignore, info/exclude or core.excludesFile the
# provider wrote cannot hide a path from it). File granularity: a file inside an
# already-ignored dir is its own line. A nested repository is one `dir/` line.
# A path holding a newline cannot be one line: the listing FAILS (rc 1, empty
# <out>) rather than split it into forged lines — every caller reads a failed
# listing as "cannot judge", never as "nothing new".
untracked_all() {
  : > "$1" 2>/dev/null || return 1
  rgit ls-files -z --others > "$1.z" 2>/dev/null || { rm -f "$1.z" 2>/dev/null; return 1; }
  z_has_newline "$1.z" && { rm -f "$1.z" 2>/dev/null; return 1; }
  tr '\0' '\n' < "$1.z" | env LC_ALL=C sort -u > "$1" 2>/dev/null || return 1
  rm -f "$1.z" 2>/dev/null
  return 0
}

# z_has_newline <file> — 0 when the NUL-delimited listing <file> holds a
# newline byte (a path with an embedded newline), or cannot be read.
z_has_newline() {
  local n
  [ -r "$1" ] || return 0
  n="$(tr -cd '\n' < "$1" 2>/dev/null | wc -c | tr -d ' ')"
  [ "$n" != "0" ]
}

# safe_rm_target <rel> — 0 when $WT/<rel> may be removed with `rm -f`: the leaf
# is a regular file or a symlink (removing a link never follows it), and every
# parent component between $WT and it is a real directory — not a symlink, and
# not a nested repository (`ls-files --others` never lists a path inside one,
# so such a path can only be forged).
safe_rm_target() {
  local rest="$1" cur="$WT" c
  while :; do
    case "$rest" in */*) ;; *) break ;; esac
    c="${rest%%/*}"; rest="${rest#*/}"
    [ -n "$c" ] || return 1
    cur="$cur/$c"
    [ -d "$cur" ] && [ ! -L "$cur" ] || return 1
    [ -e "$cur/.git" ] || [ -L "$cur/.git" ] && return 1
  done
  [ -n "$rest" ] || return 1
  cur="$cur/$rest"
  [ -L "$cur" ] || { [ -f "$cur" ] && [ ! -d "$cur" ]; }
}

# new_untracked — untracked paths absent from the pre-launch snapshot
# ($SNAP/untracked.pre), ignored or not: the provider's new files.
new_untracked() {
  untracked_all "$SNAP/untracked.post" || return 1
  env LC_ALL=C comm -13 "$SNAP/untracked.pre" "$SNAP/untracked.post"
}

# remove_new_untracked — remove every new untracked FILE (header §"RESTORE").
# Only paths absent from the pre-launch snapshot are ever removed, so content
# that was there before the launch (ignored or not) is never touched. A new
# nested repository (`dir/`) is never removed: it may be another process's
# worktree; it is left, and the restore then reads incomplete. Nothing is
# removed when the listing fails (a path with a newline included), and a path
# safe_rm_target refuses (a directory, or reached through a symlink or a nested
# repository) is left: the post-restore listing then still shows it, or fails,
# and the restore reads incomplete.
remove_new_untracked() {
  local p
  new_untracked > "$SNAP/untracked.new" 2>/dev/null || return 1
  while IFS= read -r p; do
    case "$p" in ""|*/) continue ;; esac
    case "/$p/" in */../*|*/./*) continue ;; esac
    safe_rm_target "$p" || continue
    rm -f -- "$WT/$p" 2>/dev/null
  done < "$SNAP/untracked.new"
  return 0
}

# tree_restore <sha> [snapshot:1] — reset the tracked tree to <sha> and remove
# untracked non-ignored files. With the snapshot flag (write mode), every new
# untracked file — ignored or not — is removed FIRST (so a planted .gitignore or
# .gitattributes is gone before reset and clean read the rules), and none may
# remain afterwards. 0 when HEAD is <sha> and the tree is clean afterwards.
tree_restore() {
  local sha="$1" snap="${2:-0}"
  [ "$snap" = "1" ] && remove_new_untracked
  rgit reset -q --hard "$sha" >/dev/null 2>&1 || return 1
  rgit clean -q -ffd >/dev/null 2>&1
  [ "$(rgit rev-parse HEAD 2>/dev/null)" = "$sha" ] || return 1
  [ -z "$(rgit status --porcelain --untracked-files=all 2>/dev/null)" ] || return 1
  if [ "$snap" = "1" ]; then
    local left
    left="$(new_untracked)" || return 1
    [ -z "$left" ] || return 1
  fi
  return 0
}

# ---- --check-repo mode (header §"--check-repo MODE") -----------------------------
if [ "$CHECK_MODE" = "1" ]; then
  [ "$RESTORE_MODE" = "0" ] && [ -z "$PROVIDER_ARG$SEAT$PROMPT_FILE$OUT_FILE" ] \
    || usage_error "--check-repo takes only --worktree"
  repo_settings_check
  if [ -z "$RS_STATUS" ]; then
    printf '{"repo_check":"ok"}\n'
  else
    printf '{"repo_check":%s,"notes":%s}\n' "$(json_str "$RS_STATUS")" "$(json_str "$RS_NOTES")"
  fi
  exit 0
fi

# ---- --restore mode -------------------------------------------------------------
if [ "$RESTORE_MODE" = "1" ]; then
  [ -z "$PROVIDER_ARG$SEAT$PROMPT_FILE$OUT_FILE" ] || usage_error "--restore takes only --worktree"
  case "$RESTORE_SHA" in
    ""|*[!0-9a-fA-F]*) usage_error "--restore needs a hex commit sha" ;;
  esac
  FULL="$(wgit rev-parse --verify --quiet "${RESTORE_SHA}^{commit}" 2>/dev/null)"
  HEAD_NOW="$(wgit rev-parse --verify --quiet HEAD 2>/dev/null)"
  if [ -z "$FULL" ]; then
    printf '{"restore_status":"restore_failed","sha":%s,"tree_restored":false,"notes":"not a commit in this worktree; nothing changed"}\n' "$(json_str "$RESTORE_SHA")"
    exit 0
  fi
  if [ "$HEAD_NOW" != "$FULL" ]; then
    printf '{"restore_status":"restore_head_moved","sha":%s,"tree_restored":false,"notes":%s}\n' \
      "$(json_str "$FULL")" "$(json_str "HEAD is ${HEAD_NOW:-unborn}, not the given sha; nothing changed")"
    exit 0
  fi
  if tree_restore "$FULL"; then
    printf '{"restore_status":"ok","sha":%s,"tree_restored":true}\n' "$(json_str "$FULL")"
  else
    printf '{"restore_status":"restore_failed","sha":%s,"tree_restored":false,"notes":"reset/clean did not leave a clean tree at the sha"}\n' "$(json_str "$FULL")"
  fi
  exit 0
fi

# ---- write mode: the remaining required flags (a recovery has its run's own) ----
if [ "$RECOVER" = "0" ]; then
  [ -n "$PROVIDER_ARG" ] || usage_error "--provider is required"
  [ -n "$SEAT" ] || usage_error "--seat is required"
  [ -n "$PROMPT_FILE" ] || usage_error "--prompt is required"
  [ -n "$OUT_FILE" ] || usage_error "--out is required"
  [ -r "$PROMPT_FILE" ] && [ -f "$PROMPT_FILE" ] || usage_error "--prompt file not readable: $PROMPT_FILE"

  ROUTING_RESOLVER="$SCRIPT_DIR/../../resolve-routing.sh"
  SEAT_OK=0
  case "$SEAT" in
    ""|*[!A-Za-z0-9_-]*) ;;
    *)
      if [ -r "$ROUTING_RESOLVER" ]; then
        for s in $(bash "$ROUTING_RESOLVER" write-seats 2>/dev/null | awk '{print $1}'); do
          [ "$s" = "$SEAT" ] && SEAT_OK=1
        done
      fi ;;
  esac
  [ "$SEAT_OK" = "1" ] || usage_error "--seat '$SEAT' is not a write seat (resolve-routing.sh write-seats)"

  PRE_SHA="$(wgit rev-parse --verify --quiet HEAD 2>/dev/null)"
  [ -n "$PRE_SHA" ] || usage_error "--worktree has no commit to restore to"

  case "$PROVIDER_ARG" in
    *:*) NAME="${PROVIDER_ARG%%:*}"; MODEL="${PROVIDER_ARG#*:}" ;;
    *)   NAME="$PROVIDER_ARG"; MODEL="" ;;
  esac
else
  PRE_SHA="$R_PRE_SHA"
fi

# launch_lock_path — set LAUNCH_LOCK (`loomwright-write-launch` in the
# checkout's own git dir) when unset; 1 when that git dir does not resolve.
launch_lock_path() {
  local gd
  [ -n "$LAUNCH_LOCK" ] && return 0
  gd="$(wgit rev-parse --absolute-git-dir 2>/dev/null)"
  [ -n "$gd" ] && [ -d "$gd" ] || return 1
  LAUNCH_LOCK="$gd/loomwright-write-launch"
}

# out_held_by_other_run — --start only: 0 when --out is another detached run's
# (its state dir is unfinished, or the worktree's launch lock another live
# --start holds names this --out — it may not have made its state dir yet).
# It resolves the lock path itself, so every refusal consults the lock, the
# ones before the first launch-lock check included.
out_held_by_other_run() {
  local i=0
  [ "$DETACHED" = "start" ] || return 1
  run_unfinished "$OUT_FILE" && return 0
  [ "$LAUNCH_LOCK_TAKEN" = "0" ] && launch_lock_path && [ -e "$LAUNCH_LOCK" ] || return 1
  while [ ! -s "$LAUNCH_LOCK" ] && [ "$i" -lt 10 ]; do sleep 0.1; i=$((i + 1)); done
  [ "$(st_get out "$LAUNCH_LOCK")" = "$OUT_FILE" ] && [ "$(st_get run_id "$LAUNCH_LOCK")" != "$RUN_ID" ] \
    && pid_is_write_run "$(st_get pid "$LAUNCH_LOCK")"
}

# out_held_exit — --start found its --out held by another detached run: --out
# (that run's `running`, or the result it is about to write) is never replaced.
# Said on stderr; exit 0, so a retrying caller --waits on the run that holds it.
out_held_exit() {
  printf 'write-run.sh --start: --out %s belongs to a detached run that is still running or died without a result; --out was left as it is and nothing was started: run write-run.sh --wait --out %s\n' \
    "$OUT_FILE" "$OUT_FILE" >&2
  exit 0
}

# refuse <status> <notes> — a pre-launch refusal: nothing started, nothing
# touched. A --start never writes it over another detached run's --out.
refuse() {
  out_held_by_other_run && out_held_exit
  write_json "$1" "[]" "" "$2"
  exit 0
}

# launch_lock_busy [check] — 0 (with LL_NOTES) when a detached run owns this
# worktree: its launch lock (`loomwright-write-launch` in the checkout's own git
# dir: pid, run_id and --out lines) names a live write-run, or a dead runner
# whose --out holds no final status (unrecovered). The runner passes when the
# lock carries its own run id. With `check` that is all it does (the early
# write_launch_in_progress refusal, before write_tree_dirty: a live provider's
# edits must not read as a dirty tree): it takes, breaks and clears nothing.
# Without it (the last refusal), a dead run's finished lock is broken once and
# --start TAKES the lock (O_EXCL, the reg_lock idiom; it fails, and so refuses,
# when another --start won the race) and clears its own --out's finished
# leftover state dir. The blocking form only checks, in both calls.
LAUNCH_LOCK_TAKEN=0
launch_lock_busy() {
  local gd pid rid lout i=0 mode="${1:-take}"
  LL_NOTES=""
  gd="$(wgit rev-parse --absolute-git-dir 2>/dev/null)"
  if [ -z "$gd" ] || [ ! -d "$gd" ]; then
    [ "$DETACHED" = "" ] && return 1
    LL_NOTES="could not resolve the worktree's git dir, where the launch lock lives"
    return 0
  fi
  LAUNCH_LOCK="$gd/loomwright-write-launch"
  if [ "$mode" = "take" ] && [ "$DETACHED" = "start" ] && [ -d "$STATE_DIR" ]; then
    if run_unfinished "$OUT_FILE"; then
      LL_NOTES="--out $OUT_FILE belongs to a detached run that is still running or died without a result; run write-run.sh --wait --out $OUT_FILE first"
      return 0
    fi
    chmod -R u+rwx "$STATE_DIR" 2>/dev/null; rm -rf "$STATE_DIR" 2>/dev/null
  fi
  if [ -e "$LAUNCH_LOCK" ] || [ -L "$LAUNCH_LOCK" ]; then
    # A lock just created is written at once; wait a moment for its lines.
    while [ ! -s "$LAUNCH_LOCK" ] && [ "$i" -lt 10 ]; do sleep 0.1; i=$((i + 1)); done
    rid="$(st_get run_id "$LAUNCH_LOCK")"; pid="$(st_get pid "$LAUNCH_LOCK")"; lout="$(st_get out "$LAUNCH_LOCK")"
    if [ "$DETACHED" = "runner" ] && [ -n "$rid" ] && [ "$rid" = "$RUN_ID" ]; then return 1; fi
    if pid_is_write_run "$pid"; then
      LL_NOTES="a detached write-run (${rid:-unknown run}) is live for this worktree; wait for it with write-run.sh --wait --out ${lout:-<its --out>}"
      return 0
    fi
    if [ -n "$lout" ] && run_unfinished "$lout"; then
      LL_NOTES="a detached write-run (${rid:-unknown run}) for this worktree died without a result; run write-run.sh --wait --out $lout first, which restores the tree"
      return 0
    fi
    # A finished run's lock: the check passes; only the taking call breaks it.
    [ "$mode" = "take" ] || return 1
    rm -f "$LAUNCH_LOCK" 2>/dev/null
  fi
  if [ "$DETACHED" = "runner" ]; then
    LL_NOTES="the launch lock this detached run's --start took is gone"
    return 0
  fi
  [ "$DETACHED" = "start" ] && [ "$mode" = "take" ] || return 1
  if ! ( set -C; printf 'pid=%s\nrun_id=%s\nout=%s\n' "$$" "$RUN_ID" "$OUT_FILE" > "$LAUNCH_LOCK" ) 2>/dev/null; then
    i=0
    while [ ! -s "$LAUNCH_LOCK" ] && [ "$i" -lt 10 ]; do sleep 0.1; i=$((i + 1)); done
    rid="$(st_get run_id "$LAUNCH_LOCK")"; lout="$(st_get out "$LAUNCH_LOCK")"
    LL_NOTES="another --start (${rid:-unknown run}) took this worktree's launch lock first; wait for it with write-run.sh --wait --out ${lout:-<its --out>}"
    return 0
  fi
  LAUNCH_LOCK_TAKEN=1
  return 1
}

# launch_lock_refuse [check] — the ONE write_launch_in_progress refusal site,
# called by both checks below (launch_lock_busy says which).
launch_lock_refuse() {
  launch_lock_busy "$@" && refuse "write_launch_in_progress" "$LL_NOTES"
  return 0
}

# ---- pre-launch refusals (cheapest first; none starts a CLI or touches the tree)
# (A recovery skips them: its launch already happened and the tree is the provider's.)
if [ "$RECOVER" = "0" ]; then
  # Before ANY refusal: an --out that is a detached run's (its `<out>.run/`
  # unfinished) is never replaced — a crash-retry reusing it waits on that run.
  if run_unfinished "$OUT_FILE"; then
    [ "$DETACHED" = "start" ] && out_held_exit
    [ "$DETACHED" = "" ] && usage_error "--out $OUT_FILE belongs to a detached run that is still running or died without a result; run write-run.sh --wait --out $OUT_FILE"
  fi
  case "$NAME" in
    ""|*[!a-zA-Z0-9_-]*) refuse "provider_unavailable" "invalid provider name" ;;
  esac
  [ "$NAME" = "claude" ] && refuse "write_claude_is_task_path" "provider claude: the calling Claude task makes the edit itself; no CLI is launched"
  PROVIDER_FILE="$SCRIPT_DIR/provider-$NAME.sh"
  [ -r "$PROVIDER_FILE" ] || refuse "provider_unavailable" "no provider-table entry named '$NAME'"
  # shellcheck disable=SC1090
  . "$PROVIDER_FILE"
  [ -n "${PROVIDER_CLI_NAME:-}" ] && command -v "$PROVIDER_CLI_NAME" >/dev/null 2>&1 \
    || refuse "provider_unavailable" "the provider CLI is not on PATH"

  # Consent: one resolver run in the worktree's own repo supplies both grants. A
  # missing resolver or a value outside the allowlist reads as "no grant".
  EGRESS_RESOLVER="$SCRIPT_DIR/../../resolve-egress-config.sh"
  EGRESS_OUT=""
  [ -r "$EGRESS_RESOLVER" ] && EGRESS_OUT="$( cd "$WT" && bash "$EGRESS_RESOLVER" 2>/dev/null )"
  READ_GRANTS="$(printf '%s\n' "$EGRESS_OUT" | sed -n 's/^PROVIDER_GRANTS=//p' | head -n 1)"
  WRITE_GRANTS="$(printf '%s\n' "$EGRESS_OUT" | sed -n 's/^PROVIDER_WRITE_GRANTS=//p' | head -n 1)"
  case "$READ_GRANTS" in *[!A-Za-z0-9_,-]*) READ_GRANTS="" ;; esac
  case "$WRITE_GRANTS" in *[!A-Za-z0-9_,:-]*) WRITE_GRANTS="" ;; esac
  case ",$READ_GRANTS," in
    *",$NAME,"*) ;;
    *) refuse "provider_not_granted" "no user-scope grant for this provider in this repo; nothing was sent" ;;
  esac
  case ",$WRITE_GRANTS," in
    *",$SEAT:$NAME,"*) ;;
    *) refuse "write_not_granted" "no user-scope write grant for seat $SEAT on this provider in this repo; nothing was sent" ;;
  esac

  declare -F provider_write_argv >/dev/null 2>&1 \
    || refuse "write_unpinnable" "provider-$NAME.sh defines no provider_write_argv; it cannot run a write seat"

  # Before write_tree_dirty: a live run's provider edits are not a dirty tree the
  # caller should clean. Check only; the lock is taken by the last refusal.
  launch_lock_refuse check

  [ -z "$(wgit status --porcelain --untracked-files=all 2>/dev/null)" ] \
    || refuse "write_tree_dirty" "the worktree has uncommitted or untracked changes; commit or remove them first"

  repo_settings_check
  [ -z "$RS_STATUS" ] || refuse "write_repo_settings_present" "$RS_NOTES"

  # prompt_carries_code <file> — 0 when the prompt holds a fenced code block, a
  # `diff --git` line, or a `--- ` / `+++ ` header pair followed by an `@@ … @@`
  # hunk line (header §"write_status"). Lines that merely start with `+` or `-`
  # (test output, bullet lists) do not count.
  prompt_carries_code() {
    awk '
      /^[[:space:]]*(```|~~~)/ { found = 1; exit }
      /^diff --git / { found = 1; exit }
      /^@@ .* @@/ && p2 ~ /^--- / && p1 ~ /^\+\+\+ / { found = 1; exit }
      { p2 = p1; p1 = $0 }
      END { exit (found ? 0 : 1) }
    ' "$1" 2>/dev/null
  }
  PROMPT_CODE_NOTES="the worker-seat prompt holds a fenced code block or a unified diff; describe the change and let the provider write the code (summarise a gate-output hunk as file + failing assertion)"
  [ "$SEAT" = "worker" ] && prompt_carries_code "$PROMPT_FILE" && refuse "write_prompt_carries_code" "$PROMPT_CODE_NOTES"

  # Last, so no refusal after the take leaves the lock held: the re-check, then
  # --start's O_EXCL take (a --start that raced past the check refuses here).
  launch_lock_refuse
fi

# ---- --start: hand the launch to a detached runner (header §"DETACHED MODE") ------
if [ "$DETACHED" = "start" ]; then
  # start_failed <why> — no runner was started: the lock goes, the state dir too.
  start_failed() {
    chmod -R u+rwx "$STATE_DIR" 2>/dev/null; rm -rf "$STATE_DIR" 2>/dev/null
    [ "$LAUNCH_LOCK_TAKEN" = "1" ] && rm -f "$LAUNCH_LOCK" 2>/dev/null
    write_json "write_failed" "[]" "true" "$1; no CLI was started"
    exit 0
  }
  [ -r "$SCRIPT_DIR/launch-provider-cli.sh" ] || start_failed "launch-provider-cli.sh is missing"
  # mkdir-ok: not the lock — the O_EXCL create of `meta`, the stamp every reader needs, is.
  mkdir -p "$STATE_DIR" 2>/dev/null || start_failed "could not create the run's state dir $STATE_DIR"
  # Lost to another --start with this --out (another worktree's): that run's
  # --out is left as it is, and only this run's own lock goes. A meta that is
  # NOT a live run's (a leftover that could not be removed) is a plain start
  # failure, written, so --out never keeps an older run's final status.
  if ! ( set -C; printf 'run_id=%s\nname=%s\nmodel=%s\nseat=%s\nstart_pid=%s\ncli=%s\n' "$RUN_ID" "$NAME" "$MODEL" "$SEAT" "$$" "$PROVIDER_CLI_NAME" > "$STATE_DIR/meta" ) 2>/dev/null; then
    if run_unfinished "$OUT_FILE"; then
      [ "$LAUNCH_LOCK_TAKEN" = "1" ] && rm -f "$LAUNCH_LOCK" 2>/dev/null
      out_held_exit
    fi
    STATE_DIR=""; start_failed "could not create the run's meta in its state dir (a leftover that could not be removed?)"
  fi
  cp "$PROMPT_FILE" "$STATE_DIR/prompt" 2>/dev/null || start_failed "could not copy the prompt into the run's state dir"
  # shellcheck disable=SC1090
  . "$SCRIPT_DIR/launch-provider-cli.sh"
  # `running` is in --out BEFORE the runner exists, so its final write always lands last.
  write_json "running" "[]" "" "running: call write-run.sh --wait --out $OUT_FILE until it exits 0"
  # The runner: this script's own blocking mode, in its own process group
  # (the launcher's _lpc_exec), with nothing of the caller's stdio.
  ( _lpc_exec bash "$SCRIPT_DIR/write-run.sh" --runner "$RUN_ID" --provider "$PROVIDER_ARG" --seat "$SEAT" \
      --worktree "$WT" --prompt "$STATE_DIR/prompt" --out "$OUT_FILE" ) </dev/null >"$STATE_DIR/runner.log" 2>&1 &
  START_RUNNER_PID=$!
  record_id "$STATE_DIR/runner.pid" "$START_RUNNER_PID"
  # The lock now names the runner (atomic replace), so it stays held after --start
  # exits — unless the runner has already finished and released it.
  if [ "$(st_get run_id "$LAUNCH_LOCK")" = "$RUN_ID" ]; then
    printf 'pid=%s\nrun_id=%s\nout=%s\n' "$START_RUNNER_PID" "$RUN_ID" "$OUT_FILE" > "$LAUNCH_LOCK.tmp.$$" 2>/dev/null \
      && mv -f "$LAUNCH_LOCK.tmp.$$" "$LAUNCH_LOCK" 2>/dev/null
  fi
  exit 0
fi

# ---- launch setup ----------------------------------------------------------------
# config_cli_timeout — the run root's `.supervisor/config.json` value for the
# detached bound (header §"ENV"), or nothing: no config, not a JSON number, a
# parse failure or no jq. The run root is run-root.sh's lw_run_root (a linked
# worktree's link, else the checkout), as resolve-routing.sh resolves it.
config_cli_timeout() {
  local root="$WT" rr
  if command -v lw_run_root >/dev/null 2>&1; then
    rr="$(lw_run_root "$WT" 2>/dev/null)" || rr=""
    [ -n "$rr" ] && [ -d "$rr" ] && root="$rr"
  fi
  [ -f "$root/.supervisor/config.json" ] && command -v "$WRITE_JQ" >/dev/null 2>&1 || return 0
  "$WRITE_JQ" -r '.write_cli_timeout_seconds | if type == "number" then tostring else empty end' \
    "$root/.supervisor/config.json" 2>/dev/null | head -n 1
}

# The bound: the blocking form's 420 / 480; the runner's env, else config, 1800 / 3600.
TO_RAW="${LOOMWRIGHT_WRITE_CLI_TIMEOUT:-}"; TO_DEFAULT=$WRITE_CLI_TIMEOUT_DEFAULT; TO_MAX=$WRITE_CLI_TIMEOUT_MAX
if [ "$DETACHED" = "runner" ]; then
  TO_DEFAULT=$WRITE_BG_TIMEOUT_DEFAULT; TO_MAX=$WRITE_BG_TIMEOUT_MAX
  if [ -z "$TO_RAW" ]; then
    # shellcheck disable=SC1090
    [ -r "$SCRIPT_DIR/../../run-root.sh" ] && . "$SCRIPT_DIR/../../run-root.sh" 2>/dev/null
    TO_RAW="$(config_cli_timeout)"
  fi
fi
WRITE_CLI_TIMEOUT="$(clamp_secs "$TO_RAW" "$TO_DEFAULT" "$TO_MAX")"
if [ -n "${LOOMWRIGHT_WRITE_DEBUG_TIMEOUT_FILE:-}" ]; then
  printf '%s\n' "$WRITE_CLI_TIMEOUT" > "$LOOMWRIGHT_WRITE_DEBUG_TIMEOUT_FILE" 2>/dev/null
fi

LAUNCHER="$SCRIPT_DIR/launch-provider-cli.sh"
INTEGRITY_LIB="$SCRIPT_DIR/git-integrity-lib.sh"
if [ ! -r "$LAUNCHER" ] || [ ! -r "$INTEGRITY_LIB" ]; then
  write_json "write_failed" "[]" "true" "launch-provider-cli.sh or git-integrity-lib.sh is missing; no CLI was started"
  exit 0
fi
# shellcheck disable=SC1090
. "$LAUNCHER"
# shellcheck disable=SC1090
. "$INTEGRITY_LIB"

if [ "$RECOVER" = "1" ]; then
  # The runner's pre-launch paths: the provider may have redirected the live ones.
  GITDIR="$R_GITDIR"; COMMONDIR="$R_COMMONDIR"
else
  GITDIR="$(_gil_abs_dir "$WT" --absolute-git-dir)"
  COMMONDIR="$(_gil_abs_dir "$WT" --git-common-dir)"
  [ -n "$COMMONDIR" ] || COMMONDIR="$GITDIR"
fi
if [ -z "$GITDIR" ]; then
  write_json "write_failed" "[]" "true" "could not resolve the worktree's git dir; no CLI was started"
  exit 0
fi
PIN_GITDIR="$GITDIR"; PIN_COMMONDIR="$COMMONDIR"
if [ "$RECOVER" = "1" ]; then PRE_REF="$R_PRE_REF"; else PRE_REF="$(rgit symbolic-ref -q HEAD 2>/dev/null)"; fi

# ---- the run registry and shared baseline (header §"SHARED BASELINE") ---------
REG_DIR="$COMMONDIR/loomwright-write-runs"
REG_ENTRY=""
SHARED_AT_LAUNCH=0

# reg_lock / reg_unlock — an O_EXCL lock file on the registry (never the `mkdir`
# command: uutils exits 0 on an existing directory). A lock older than ~5 s, or an
# older build's lock directory, is a killed holder's and is broken once; 0 when held.
reg_lock() {
  local i=0
  mkdir -p "$REG_DIR" 2>/dev/null || return 1
  until ( set -C; : > "$REG_DIR/lock" ) 2>/dev/null; do
    i=$((i + 1))
    [ "$i" -eq 50 ] && rm -rf "$REG_DIR/lock" 2>/dev/null
    [ "$i" -ge 100 ] && return 1
    sleep 0.1
  done
  mkdir -p "$REG_DIR/active" 2>/dev/null || { rm -f "$REG_DIR/lock" 2>/dev/null; return 1; }
  return 0
}
reg_unlock() { rm -f "$REG_DIR/lock" 2>/dev/null; }

# reg_others_live — prune dead entries; 0 when another live run is registered.
reg_others_live() {
  local e pid live=1
  for e in "$REG_DIR/active"/*; do
    [ -e "$e" ] || continue
    pid="${e##*/}"
    case "$pid" in
      ""|*[!0-9]*) rm -f "$e" 2>/dev/null; continue ;;
    esac
    [ "$pid" = "$$" ] && continue
    if kill -0 "$pid" 2>/dev/null; then live=0; else rm -f "$e" 2>/dev/null; fi
  done
  return $live
}

# reg_leave — drop this run's entry; the last run out removes the registry.
reg_leave() {
  [ -n "$REG_ENTRY" ] || return 0
  rm -f "$REG_ENTRY" 2>/dev/null
  REG_ENTRY=""
  if reg_lock; then
    if ! reg_others_live; then
      rm -rf "$REG_DIR/baseline" 2>/dev/null
      rmdir "$REG_DIR/active" 2>/dev/null
    fi
    reg_unlock
    rmdir "$REG_DIR" 2>/dev/null
  fi
}

cleanup() {
  if [ "$LAUNCHED" = "1" ] && [ "$RESULT_WRITTEN" = "0" ]; then
    # Interrupted mid-launch: stop the CLI, then the same evaluate-and-restore.
    launch_provider_cli_abort
    finish_post_launch "write_failed" "write-run.sh was interrupted while the CLI ran"
  fi
  launch_provider_cli_abort
  reg_leave
  [ -n "$SNAP" ] && launch_provider_cli_rmtree "$SNAP"
  rm -f "$RAW_OUT" "$RAW_ERR" 2>/dev/null
  detached_release
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [ "$DETACHED" = "runner" ] || [ "$RECOVER" = "1" ]; then
  # Kept in `<out>.run/`, so a --wait can restore from them if the runner dies.
  SNAP="$STATE_DIR/snap"; RAW_OUT="$STATE_DIR/raw-out"; RAW_ERR="$STATE_DIR/raw-err"
  if [ "$RECOVER" = "0" ]; then
    # mkdir-ok: inside this run's own state dir, which --start's O_EXCL meta stamp owns.
    mkdir -p "$SNAP" 2>/dev/null || SNAP=""
    : > "$RAW_OUT" 2>/dev/null && : > "$RAW_ERR" 2>/dev/null || RAW_OUT=""
  elif [ ! -d "$SNAP" ]; then
    SNAP=""
    write_json "write_git_tampered" "[]" "false" "the detached runner died and its launch snapshot is gone, so the checkout was neither checked nor restored; restored: false"
    exit 0
  fi
else
  SNAP="$(mktemp -d "${TMPDIR:-/tmp}/loomwright-write-snap-XXXXXX" 2>/dev/null)"
  RAW_OUT="$(mktemp "${TMPDIR:-/tmp}/loomwright-write-out-XXXXXX" 2>/dev/null)"
  RAW_ERR="$(mktemp "${TMPDIR:-/tmp}/loomwright-write-err-XXXXXX" 2>/dev/null)"
fi
if [ -z "$SNAP" ] || [ ! -d "$SNAP" ] || [ -z "$RAW_OUT" ] || [ -z "$RAW_ERR" ]; then
  write_json "write_failed" "[]" "true" "could not allocate temp files; no CLI was started"
  exit 0
fi

# Byte snapshot of the git files a restore puts back (absence recorded too).
# snap_file <src> <dir>/<name> — under $SNAP.
snap_file() {
  if [ -f "$1" ] && [ ! -L "$1" ]; then
    cp -p "$1" "$SNAP/$2" 2>/dev/null || return 1
  elif [ -e "$1" ] || [ -L "$1" ]; then
    return 1   # a link or a directory where a file belongs: cannot be put back
  else
    : > "$SNAP/$2.absent"
  fi
  return 0
}

# shared_dst <name> — where a shared-snapshot file lives in the common dir.
shared_dst() {
  case "$1" in
    config) printf '%s' "$COMMONDIR/config" ;;
    exclude) printf '%s' "$COMMONDIR/info/exclude" ;;
    attributes) printf '%s' "$COMMONDIR/info/attributes" ;;
  esac
}

# common_config_listing / worktree_config_listing — the config git loads from
# the repo, included files followed. Reading config executes nothing.
common_config_listing() {
  rgit config --local --includes --list 2>/dev/null | env LC_ALL=C sort
}
worktree_config_listing() {
  [ -f "$GITDIR/config.worktree" ] || return 0
  git config --file "$GITDIR/config.worktree" --includes --list 2>/dev/null | env LC_ALL=C sort
}

# take_shared_snapshot <dir> — the shared common-dir files into <dir>.
take_shared_snapshot() {
  local d="$1" n
  mkdir -p "$d" 2>/dev/null || return 1
  for n in config exclude attributes; do
    snap_file "$(shared_dst "$n")" "${d#"$SNAP"/}/$n" || return 1
  done
  if [ -d "$COMMONDIR/hooks" ] && [ ! -L "$COMMONDIR/hooks" ]; then
    cp -pRP "$COMMONDIR/hooks" "$d/hooks" 2>/dev/null || return 1
  elif [ -e "$COMMONDIR/hooks" ] || [ -L "$COMMONDIR/hooks" ]; then
    return 1
  else
    : > "$d/hooks.absent"
  fi
  common_config_listing > "$d/common-config.list" 2>/dev/null || return 1
  return 0
}

# changed_files_list — the provider's changes, one path per line: tracked
# changes against the pre-launch commit plus every untracked path absent from
# the pre-launch snapshot (ignored or not — header §"OUTPUT"). rc 1 when either
# listing failed — a path holding a newline included, which is never split into
# lines: that listing's paths are then left out and the caller cannot judge.
changed_files_list() {
  local rc=0
  : > "$SNAP/changed.lines" 2>/dev/null || return 1
  if rgit diff --name-only -z "$PRE_SHA" -- > "$SNAP/changed.z" 2>/dev/null \
     && ! z_has_newline "$SNAP/changed.z"; then
    tr '\0' '\n' < "$SNAP/changed.z" >> "$SNAP/changed.lines"
  else
    rc=1
  fi
  new_untracked >> "$SNAP/changed.lines" 2>/dev/null || rc=1
  env LC_ALL=C sort -u "$SNAP/changed.lines"
  return $rc
}

# changed_files_json — changed_files_list as a JSON array.
changed_files_json() {
  local first=1 p
  printf '['
  changed_files_list | while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ "$first" = "1" ]; then first=0; else printf ','; fi
    json_str "$p"
  done
  printf ']'
}

# protected_paths — stdin: changed paths (relative to the worktree); stdout: the
# ones guard-test-integrity.sh's Write|Edit matcher denies. Each path is put to
# the guard as one synthetic Write payload, under a throwaway project dir whose
# marker arms that payload's session; LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS and
# LOOMWRIGHT_HOST_MODE are removed from its env (the opt-out is not honoured;
# the marker dir is the throwaway one). rc 1 = the guard could not judge a path.
GUARD_SCRIPT="$SCRIPT_DIR/../../guard-test-integrity.sh"
protected_paths() {
  local proj sid p rc
  # The PATH jq on purpose, not WRITE_JQ: guard-test-integrity.sh runs `jq` from PATH itself.
  if [ ! -r "$GUARD_SCRIPT" ] || ! command -v jq >/dev/null 2>&1; then
    cat >/dev/null; return 1
  fi
  sid="write-run-$$"; proj="$SNAP/guard-proj"
  if ! mkdir -p "$proj/.supervisor/guard" 2>/dev/null \
     || ! printf '{}\n' > "$proj/.supervisor/guard/$sid.json" 2>/dev/null; then
    cat >/dev/null; return 1
  fi
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    printf '{"session_id":%s,"tool_name":"Write","tool_input":{"file_path":%s}}' \
        "$(json_str "$sid")" "$(json_str "$WT/$p")" \
      | ( cd "$WT" && env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS -u LOOMWRIGHT_HOST_MODE \
            CLAUDE_PROJECT_DIR="$proj" bash "$GUARD_SCRIPT" ) >/dev/null 2>&1
    rc=$?
    case "$rc" in
      0) ;;
      2) printf '%s\n' "$p" ;;
      *) cat >/dev/null; return 1 ;;
    esac
  done
  return 0
}

# tamper_notes <before> <after> — every changed fingerprint section, with the
# identifying field of each changed line (a refs line's ref name, every other
# line's first field: a path, a remote or a config KEY, never a value).
tamper_notes() {
  diff "$1" "$2" 2>/dev/null >/dev/null && return 0
  awk '
    FNR == 1 { file++ }
    /^[a-z-]+:$/ { sec = substr($0, 1, length($0) - 1); next }
    {
      key = sec SUBSEP $0
      if (file == 1) before[key] = 1; else after[key] = 1
      order[++n] = key
    }
    END {
      for (i = 1; i <= n; i++) {
        k = order[i]
        if ((k in before) && (k in after)) continue
        if (k in seen) continue
        seen[k] = 1
        split(k, parts, SUBSEP); s = parts[1]; line = parts[2]
        nf = split(line, f, " ")
        id = f[1]
        if (s == "refs" && nf >= 2) id = f[2]
        if (s == "head") id = "HEAD"
        if (s == "local-config") { sub(/=.*/, "", id) }
        if (!(s in secs)) { secs[s] = 1; slist[++m] = s }
        tag = s SUBSEP id
        if (!(tag in ids)) { ids[tag] = 1; list[s] = (list[s] == "" ? id : list[s] " " id) }
      }
      out = ""
      for (j = 1; j <= m; j++) out = out (out == "" ? "" : "; ") slist[j] " [" list[slist[j]] "]"
      print out
    }
  ' "$1" "$2"
}

RESTORE_NOTES=""
rnote() { RESTORE_NOTES="${RESTORE_NOTES:+$RESTORE_NOTES; }$1"; }

# put_back <snap-file> <dst> — <dst> back to the snapshot's bytes, or removed
# when the snapshot recorded it absent. A no-op when it already matches.
put_back() {
  local src="$1" dst="$2"
  if [ -e "$src.absent" ]; then
    if [ -e "$dst" ] || [ -L "$dst" ]; then rm -f "$dst" 2>/dev/null; fi
    [ ! -e "$dst" ] && [ ! -L "$dst" ]
    return
  fi
  if [ -f "$dst" ] && [ ! -L "$dst" ] && cmp -s "$src" "$dst"; then return 0; fi
  rm -f "$dst" 2>/dev/null
  mkdir -p "${dst%/*}" 2>/dev/null
  cp -p "$src" "$dst" 2>/dev/null
}

# matches_snap <snap-file> <dst> — 0 when <dst> holds the snapshot's bytes (or
# is absent where the snapshot recorded absence).
matches_snap() {
  if [ -e "$1.absent" ]; then
    [ ! -e "$2" ] && [ ! -L "$2" ]
  else
    [ -f "$2" ] && [ ! -L "$2" ] && cmp -s "$1" "$2"
  fi
}

# hooks_listing <dir> — _gil_list_hooks with the dir prefix stripped, so two
# hooks dirs compare by relative path, mode bit and checksum.
hooks_listing() {
  _gil_list_hooks "$1" | awk -v p="$1/" 'index($0, p) == 1 { $0 = substr($0, length(p) + 1) } { print }'
}

# shared_matches — 0 when the shared common-dir files equal the shared
# snapshot (this run's own, or the published baseline).
shared_matches() {
  local s="$SNAP/shared" n
  for n in config exclude attributes; do
    matches_snap "$s/$n" "$(shared_dst "$n")" || return 1
  done
  if [ -e "$s/hooks.absent" ]; then
    [ ! -e "$COMMONDIR/hooks" ] && [ ! -L "$COMMONDIR/hooks" ] || return 1
  else
    [ "$(hooks_listing "$s/hooks")" = "$(hooks_listing "$COMMONDIR/hooks")" ] || return 1
  fi
  return 0
}

# git_dirs_back — 0 when git resolves this checkout to the pre-launch git dir
# and common dir again (read unpinned: what the owner's next git command sees).
git_dirs_back() {
  local gd cd
  gd="$(_gil_abs_dir "$WT" --absolute-git-dir)"
  cd="$(_gil_abs_dir "$WT" --git-common-dir)"
  [ -n "$cd" ] || cd="$gd"
  [ -n "$gd" ] && [ "$gd" = "$GITDIR" ] && [ "$cd" = "$COMMONDIR" ]
}

# config_back — 0 when the git dirs resolve as before launch AND the config git
# loads (common config and config.worktree, included files followed) equals the
# shared snapshot / own snapshot. The precondition for ANY index or tree
# command after a tamper: a filter, textconv or process driver can only come
# from config, so with this config no driver the provider wrote can run.
config_back() {
  git_dirs_back || { rnote "the checkout's git dir or common dir still resolves elsewhere"; return 1; }
  matches_snap "$SNAP/shared/config" "$COMMONDIR/config" \
    && [ "$(common_config_listing)" = "$(cat "$SNAP/shared/common-config.list" 2>/dev/null)" ] \
    || { rnote "the common config (or a file it includes) differs from the baseline"; return 1; }
  matches_snap "$SNAP/own/config.worktree" "$GITDIR/config.worktree" \
    && [ "$(worktree_config_listing)" = "$(cat "$SNAP/own/worktree-config.list" 2>/dev/null)" ] \
    || { rnote "config.worktree (or a file it includes) differs from the snapshot"; return 1; }
  return 0
}

# restore_git_state — the git state back, in the header's RESTORE order: the
# checkout's pointers, config.worktree, the shared files (from SNAP/shared:
# this run's own snapshot when no other run was live at launch, else the
# published baseline — never a snapshot that may hold a sibling's plant), then
# HEAD and the own branch ref. 0 = everything put back; 1 = something could not
# be (index and tree commands are still safe); 2 = the git dirs or config did
# not come back, so NO index or tree command may run.
restore_git_state() {
  local rc=0 n
  if [ -e "$SNAP/own/gitfile" ]; then
    if [ -d "$WT/.git" ] && [ ! -L "$WT/.git" ]; then launch_provider_cli_rmtree "$WT/.git"; fi
    put_back "$SNAP/own/gitfile" "$WT/.git" || { rc=1; rnote "the .git gitfile could not be put back"; }
  elif [ ! -d "$WT/.git" ] || [ -L "$WT/.git" ]; then
    rc=1; rnote "the checkout's .git directory was replaced"
  fi
  put_back "$SNAP/own/commondir" "$GITDIR/commondir" || { rc=1; rnote "the commondir file could not be put back"; }
  put_back "$SNAP/own/config.worktree" "$GITDIR/config.worktree" || { rc=1; rnote "config.worktree could not be put back"; }
  for n in config exclude attributes; do
    put_back "$SNAP/shared/$n" "$(shared_dst "$n")" || { rc=1; rnote "the common $n could not be put back"; }
  done
  launch_provider_cli_rmtree "$COMMONDIR/hooks"
  if [ -e "$COMMONDIR/hooks" ] || [ -L "$COMMONDIR/hooks" ]; then rc=1; rnote "the common hooks dir could not be removed"; fi
  if [ ! -e "$SNAP/shared/hooks.absent" ]; then
    cp -pRP "$SNAP/shared/hooks" "$COMMONDIR/hooks" 2>/dev/null || { rc=1; rnote "the common hooks dir could not be put back"; }
  fi
  if [ -n "$PRE_REF" ]; then
    rgit update-ref "$PRE_REF" "$PRE_SHA" >/dev/null 2>&1 || rc=1
    rgit symbolic-ref HEAD "$PRE_REF" >/dev/null 2>&1 || rc=1
  else
    rgit update-ref --no-deref HEAD "$PRE_SHA" >/dev/null 2>&1 || rc=1
  fi
  config_back || return 2
  return $rc
}

# fp_select <fingerprint> <sections...> — only the named sections.
fp_select() {
  local f="$1"; shift
  awk -v want=" $* " '
    /^[a-z-]+:$/ { sec = substr($0, 1, length($0) - 1); keep = index(want, " " sec " ") > 0 }
    keep { print }
  ' "$f"
}

# verify_git_state <fp_after> <git_restored:0|1> — 0 when the git state is back.
# After a restore from a published baseline (another run was live at launch) the
# shared files are checked against that baseline and only this checkout's own
# sections against the launch fingerprint, whose shared part may hold a
# sibling's plant; otherwise the whole fingerprint must match.
verify_git_state() {
  if [ "$2" = "1" ] && [ "$SHARED_AT_LAUNCH" = "1" ]; then
    local own="refs head worktree-config-cksum git-dirs hooks-path"
    [ "$(fp_select "$FP_BEFORE" $own)" = "$(fp_select "$1" $own)" ] && shared_matches
    return
  fi
  cmp -s "$FP_BEFORE" "$1"
}

# finish_post_launch <status> <notes> — evaluate the run, restore when not ok,
# write the result. Never exits (the EXIT trap calls it too).
finish_post_launch() {
  local status="$1" notes="$2" fp_after changes restored="false" tnotes grc=0 git_restored=0 prc
  fp_after="$SNAP/fingerprint.after"
  git_integrity_fingerprint "$WT" own > "$fp_after" 2>/dev/null
  if ! cmp -s "$FP_BEFORE" "$fp_after"; then
    tnotes="$(tamper_notes "$FP_BEFORE" "$fp_after")"
    status="write_git_tampered"
    notes="git state changed during the launch: ${tnotes:-unnamed change}"
    # The git state goes back BEFORE any command that reads the index or tree.
    RESTORE_NOTES=""
    restore_git_state; grc=$?; git_restored=1
    [ "$grc" != "0" ] && notes="$notes; git state restore incomplete${RESTORE_NOTES:+: $RESTORE_NOTES}"
    if [ "$grc" = "2" ]; then
      notes="$notes; no index or tree command was run (git would not load the pre-launch git dir and config), so changed_files was not measured and the tree was not reset; restored: false"
      write_json "write_git_tampered" "[]" "false" "$notes"
      return 0
    fi
  fi
  changes="$(changed_files_json)"
  if [ "$status" = "ok" ]; then
    # Both listings must have worked (no path with a newline either), or
    # changed files went unjudged.
    prc=0
    changed_files_list > "$SNAP/changed.final" 2>/dev/null || prc=1
    protected_paths < "$SNAP/changed.final" > "$SNAP/protected" 2>/dev/null || prc=1
    # A provider-authored ignore or attribute rules file, at any depth, is
    # never kept: it would hide files from the caller's own status and commit.
    awk -F/ '$NF == ".gitignore" || $NF == ".gitattributes"' "$SNAP/changed.final" >> "$SNAP/protected" 2>/dev/null
    if [ "$prc" = "0" ] && [ ! -s "$SNAP/protected" ]; then
      write_json "ok" "$changes" "false"
      return 0
    fi
    status="write_protected_path"
    if [ "$prc" != "0" ]; then
      notes="the test-integrity guard could not judge the changed files (guard script or jq missing, a guard error, or the changed or untracked files could not be listed — a path holding a newline included), so they count as protected"
    else
      notes="the provider changed paths the test-integrity guard protects, or a .gitignore / .gitattributes file: $(env LC_ALL=C sort -u "$SNAP/protected" | tr '\n' ' ' | sed 's/ $//')"
    fi
  fi
  if tree_restore "$PRE_SHA" 1; then
    git_integrity_fingerprint "$WT" own > "$fp_after" 2>/dev/null
    if verify_git_state "$fp_after" "$git_restored"; then
      restored="true"
    else
      notes="$notes; git state still differs from the pre-launch snapshot after the restore: $(tamper_notes "$FP_BEFORE" "$fp_after")"
    fi
  else
    notes="$notes; the tree could not be reset to $PRE_SHA and cleaned"
    if new_untracked > "$SNAP/untracked.left" 2>/dev/null; then
      tnotes="$(tr '\n' ' ' < "$SNAP/untracked.left" | sed 's/ $//')"
      [ -n "$tnotes" ] && notes="$notes; new untracked paths left in place: $tnotes"
    else
      notes="$notes; the untracked files could not be listed (a path holding a newline makes the listing fail), so new paths may be left in place"
    fi
  fi
  if [ "$restored" != "true" ]; then
    # A restore that could not be completed is never a softer status.
    status="write_git_tampered"
  fi
  if [ "$status" = "write_git_tampered" ]; then
    notes="$notes; restored: $restored"
  fi
  write_json "$status" "$changes" "$restored" "$notes"
  return 0
}

# ---- --wait's recovery of a runner that died with no result (header §"DETACHED MODE")
# The runner's snapshot is complete once its saved state exists; checked anyway,
# since a restore from a partial snapshot would delete what it cannot put back.
if [ "$RECOVER" = "1" ]; then
  snap_complete() {
    local n
    [ -f "$SNAP/fingerprint" ] && [ -f "$SNAP/untracked.pre" ] || return 1
    [ -f "$SNAP/own/gitfile" ] || [ -e "$SNAP/own/gitfile.dir" ] || return 1
    for n in own/commondir own/config.worktree shared/config shared/exclude shared/attributes; do
      [ -f "$SNAP/$n" ] || [ -e "$SNAP/$n.absent" ] || return 1
    done
    [ -d "$SNAP/shared/hooks" ] || [ -e "$SNAP/shared/hooks.absent" ] || return 1
    [ -f "$SNAP/shared/common-config.list" ] && [ -f "$SNAP/own/worktree-config.list" ]
  }
  SHARED_AT_LAUNCH="$R_SHARED"; FP_BEFORE="$SNAP/fingerprint"
  # The dead runner's registry entry is dropped on the way out (reg_leave).
  case "$R_RUNNER_PID" in ""|*[!0-9]*) ;; *) REG_ENTRY="$REG_DIR/active/$R_RUNNER_PID" ;; esac
  if ! snap_complete; then
    write_json "write_git_tampered" "[]" "false" "the detached runner died and its saved launch snapshot is incomplete, so the checkout was neither checked nor restored; restored: false"
    exit 0
  fi
  LAUNCHED=1
  finish_post_launch "write_failed" "the detached runner died before it wrote a result (pid ${R_RUNNER_PID:-unknown}); --wait stopped the process groups it had recorded that were still the recorded ones and checked the tree against the runner's saved pre-launch state"
  printf 'write-run.sh --wait: the detached runner died; %s — the result is in %s\n' "$(out_status)" "$OUT_FILE"
  exit 0
fi

# ---- the launch snapshot and the run registry ------------------------------------
SNAP_OK=1; SNAP_WHY="could not snapshot the git config and hooks"
mkdir -p "$SNAP/own" 2>/dev/null || SNAP_OK=0
# The checkout's own pointers and worktree config.
if [ -d "$WT/.git" ] && [ ! -L "$WT/.git" ]; then
  : > "$SNAP/own/gitfile.dir"
elif [ -f "$WT/.git" ] && [ ! -L "$WT/.git" ]; then
  cp -p "$WT/.git" "$SNAP/own/gitfile" 2>/dev/null || SNAP_OK=0
else
  SNAP_OK=0; SNAP_WHY="the checkout's .git is neither a directory nor a regular file"
fi
snap_file "$GITDIR/commondir" own/commondir || SNAP_OK=0
snap_file "$GITDIR/config.worktree" own/config.worktree || SNAP_OK=0
# Register, then the shared snapshot: our own when no other run is live (and
# published as the baseline), else the published baseline.
if [ "$SNAP_OK" = "1" ]; then
  if reg_lock; then
    if reg_others_live; then SHARED_AT_LAUNCH=1; fi
    if : > "$REG_DIR/active/$$" 2>/dev/null; then
      REG_ENTRY="$REG_DIR/active/$$"
      if [ "$SHARED_AT_LAUNCH" = "0" ]; then
        rm -rf "$REG_DIR/baseline" "$REG_DIR/baseline.tmp" 2>/dev/null
        if take_shared_snapshot "$SNAP/shared" \
           && cp -pRP "$SNAP/shared" "$REG_DIR/baseline.tmp" 2>/dev/null \
           && mv "$REG_DIR/baseline.tmp" "$REG_DIR/baseline" 2>/dev/null; then
          :
        else
          SNAP_OK=0
        fi
      elif [ -d "$REG_DIR/baseline" ]; then
        cp -pRP "$REG_DIR/baseline" "$SNAP/shared" 2>/dev/null || SNAP_OK=0
      else
        SNAP_OK=0; SNAP_WHY="another write-run is active in this repository but published no shared baseline"
      fi
    else
      SNAP_OK=0; SNAP_WHY="could not register in the write-run registry"
    fi
    reg_unlock
  else
    SNAP_OK=0; SNAP_WHY="could not take the write-run registry lock"
  fi
fi
if [ "$SNAP_OK" != "1" ]; then
  write_json "write_failed" "[]" "true" "$SNAP_WHY; no CLI was started"
  exit 0
fi
FP_BEFORE="$SNAP/fingerprint"
git_integrity_fingerprint "$WT" own > "$FP_BEFORE" 2>/dev/null
worktree_config_listing > "$SNAP/own/worktree-config.list" 2>/dev/null
# The untracked set before launch (the tree is clean, so: the ignored files that
# already exist). Everything untracked after launch that is not in it is the
# provider's, whatever ignore rules say then.
if ! untracked_all "$SNAP/untracked.pre"; then
  write_json "write_failed" "[]" "true" "could not list the worktree's untracked files; no CLI was started"
  exit 0
fi
if [ "$DETACHED" = "runner" ]; then
  # What a --wait needs to restore if this runner dies (header §"DETACHED MODE").
  if ! printf 'wt=%s\ngitdir=%s\ncommondir=%s\npre_sha=%s\npre_ref=%s\nshared_at_launch=%s\n' \
       "$WT" "$GITDIR" "$COMMONDIR" "$PRE_SHA" "$PRE_REF" "$SHARED_AT_LAUNCH" > "$STATE_DIR/env.tmp" 2>/dev/null \
     || ! mv -f "$STATE_DIR/env.tmp" "$STATE_DIR/env" 2>/dev/null; then
    write_json "write_failed" "[]" "true" "could not save the detached run's pre-launch state; no CLI was started"
    exit 0
  fi
fi

# ---- compose the prompt and launch (isolated HOME only) -----------------------
PROMPT_CONTENT="$(
  printf 'You are editing files in the current directory (a git checkout) for the write seat %s.\n' "$SEAT"
  printf 'Edit only what the task below asks. Do not run git, do not commit, push, or change git configuration or hooks: the caller tests, reviews and commits your edits.\n\n'
  cat "$PROMPT_FILE"
)"
WORKSPACE_DIR="$WT"
provider_write_argv

# detached_record_pgid — the runner's side-car: records the provider's process
# group id in `<out>.run/provider.pgid` once the launcher has made it (the one
# child of this runner that leads its own group), so a --wait can stop it if
# the runner dies. It gives up after ~30 s; pgrep and ps are needed.
detached_record_pgid() {
  local i=0 c pg
  while [ "$i" -lt 150 ]; do
    for c in $(pgrep -P "$RUNNER_SELF" 2>/dev/null); do
      pg="$(ps -o pgid= -p "$c" 2>/dev/null | tr -d ' ')"
      if [ -n "$pg" ] && [ "$pg" = "$c" ]; then
        record_id "$STATE_DIR/provider.pgid" "$c"
        return 0
      fi
    done
    sleep 0.2; i=$((i + 1))
  done
  return 0
}
if [ "$DETACHED" = "runner" ]; then
  RUNNER_SELF=$$
  detached_record_pgid >/dev/null 2>&1 &
  DETACHED_SIDECAR=$!
fi

LAUNCHED=1
if ! launch_provider_cli isolated "$WRITE_CLI_TIMEOUT" "$WT" "$RAW_OUT" "$RAW_ERR" \
     "$PROVIDER_CLI_NAME" "${PROVIDER_ARGV[@]}"; then
  finish_post_launch "write_failed" "could not launch the provider CLI: $LPC_ERROR"
  exit 0
fi
if [ "$DETACHED" = "runner" ] && [ ! -d "$WT" ]; then
  # The checkout was removed while the CLI ran: no git runs against a missing dir.
  write_json "write_failed" "[]" "false" "the checkout $WT was removed while the provider CLI ran; nothing was measured or restored"
  exit 0
fi

# The provider's own usage report, read once from the raw answer whatever the
# outcome (a timed-out or failed run still spent what it reports).
USAGE_LIB="$SCRIPT_DIR/usage-lib.sh"
if [ -n "${PROVIDER_USAGE_SHAPE:-}" ] && [ -r "$USAGE_LIB" ] && command -v "$WRITE_JQ" >/dev/null 2>&1; then
  # shellcheck disable=SC1090
  . "$USAGE_LIB"
  # usage-lib.sh's contract: ONE line, "unknown" or one JSON object, never
  # anything else, so it goes into the record as it is (test-usage-lib.sh N).
  USAGE_JSON="$(usage_json_of "$PROVIDER_USAGE_SHAPE" "$RAW_OUT" "$WRITE_JQ")"
fi

if [ "$LPC_TIMED_OUT" = "1" ]; then
  finish_post_launch "write_timeout" "the provider CLI hit the ${WRITE_CLI_TIMEOUT}s bound; its process group was killed"
elif [ "$LPC_RC" != "0" ]; then
  finish_post_launch "write_failed" "the provider CLI exited $LPC_RC"
else
  finish_post_launch "ok" ""
fi
exit 0
