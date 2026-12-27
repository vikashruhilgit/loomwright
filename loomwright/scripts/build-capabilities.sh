#!/usr/bin/env bash
# build-capabilities.sh — generate loomwright/capabilities.json, the published, versioned
# capability contract a host reads instead of parsing Loomwright's internal files.
#
# WHY: a host (Loomwright Studio is the first) needs to know which agents (with the exact runtime
# agent_type), commands, skills, result schemas and hooks the installed plugin offers, and what each
# hook writes into the session's working directory. Those facts live in plugin.json, frontmatter,
# hooks.json and the result-schema docs — shapes that are Loomwright's to change between releases.
# This script derives ONE stable document from them. Schema + compatibility policy:
# docs/CAPABILITIES_CONTRACT.md. It is a different file from docs/CAPABILITY_BASELINE.json, which is
# INBOUND (the harness features Loomwright uses); this one is OUTWARD (what Loomwright offers).
#
# usage: build-capabilities.sh [--root <plugin-root>] [--out <file>] [--check]
#        build-capabilities.sh --host-limit <token>...  |  --host-limit-rule
#   (default)   write <plugin-root>/capabilities.json
#   --out FILE  write FILE instead (the self-test uses it to build a mutant without touching a tree)
#   --check     regenerate to a temp file and compare byte-for-byte with <plugin-root>/capabilities.json
#               (or with FILE when --out FILE is also given — the flags compose); exit 1 with ONE line
#               when they differ (the CI / ci-local staleness gate). --check NEVER writes any file.
#   --root DIR  the plugin root to read (default: this script's parent dir) — lets the test run on a
#               fixture copy of the plugin tree
#   --host-limit TOKEN...  read-only probe: every argument after it is one token of an invocation; print
#               the HOST LIMITS rule's verdict for it (never_from_host, manual_only or null), ONE line.
#               Zero tokens is a usage error. Writes nothing, runs no generation.
#   --host-limit-rule      read-only probe: print HOST_LIMIT_RULE as ONE JSON value. Writes nothing, runs
#               no generation.
# exit: 0 ok (a probe included) · 1 stale (--check) or a fail-CLOSED source inconsistency · 2 usage
#
# DETERMINISM: every list is sorted (jq sort / sort_by, codepoint order, locale-independent), keys are
# sorted (jq -S), there are no timestamps, and no path in the output is absolute or depends on --root.
# hooks[].scripts[] is the one list kept in INVOCATION order, because order is its meaning.
#
# Bash 3.2 / BSD-safe: no GNU-only flags, no `stat`/`date`, `env LC_ALL=C sort` for file order.
set -uo pipefail

ROOT=""; OUT=""; CHECK=0; PROBE=""
# Every argument after --host-limit is a token of the invocation, so the loop stops there and "$@" is them.
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "build-capabilities: --root needs a directory" >&2; exit 2; }; ROOT="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || { echo "build-capabilities: --out needs a file" >&2; exit 2; }; OUT="$2"; shift 2 ;;
    --check) CHECK=1; shift ;;
    --host-limit-rule) PROBE=rule; shift ;;
    --host-limit) shift; [ $# -gt 0 ] || { echo "build-capabilities: --host-limit needs at least one token" >&2; exit 2; }
      PROBE=limit; break ;;
    -h|--help) sed -n '2,31p' "$0"; exit 0 ;;
    *) echo "build-capabilities: unknown argument '$1' (usage: [--root DIR] [--out FILE] [--check] | --host-limit TOKEN... | --host-limit-rule)" >&2; exit 2 ;;
  esac
done
command -v jq >/dev/null 2>&1 || { echo "build-capabilities: jq is required" >&2; exit 1; }

# ---------------------------------------------------------------------------------------------------
# HOST LIMITS — the ONE pin rule a host (Loomwright Studio's Manual / Ask / Auto action area) reads to
# decide whether it may offer an invocation as a button at all:
#   never_from_host   a host never offers it (it can merge, or drive the run that merges)
#   manual_only       a host only shows it for the owner to run by hand (it can break a lock or a guard)
#   null              no limit from this rule
# The rule pins ENTRY POINTS — a whole command, a whole script, one subcommand word, one flag — and the
# only exemptions are read-only ALLOWLISTS of a script's first argument. It never lists dangerous tokens:
# a denylist misses the variant nobody thought of (`/automate --resume` without `--auto-merge`;
# `run-lock.sh release` without `--force-unlock`). One table line per pinned entry point:
#   hl command    /<name>   <limit>            the slash command, whatever follows it
#   hl script     <file>    <limit> [word...]  the script (matched by basename, any path prefix), unless its
#                                              FIRST argument is one of the read-only words; none = every call.
#                                              A word is [a-z0-9_-], or a flag of them (`--json`) — the self-test
#                                              allows a flag only for a script dispatching on its first argument
#   hl subcommand <word>    <limit> <script>   the word anywhere in the invocation; <script> is the script
#                                              whose `case` label it is (the self-test checks that)
#   hl flag       --<name>  <limit>            the flag anywhere, bare or as --<name>=<value>
# Every token is lower-case. HOST_LIMIT_RULE is the table as ONE JSON value; HOST_LIMIT_DEF holds the one
# evaluator, `def host_limit_of($rule)`: input = the invocation's token list, output = the STRICTEST
# limit any pin matches (never_from_host > manual_only > null). Matching is case-insensitive, a token
# holding whitespace or a shell separator is split into words, quotes are dropped, `/<plugin>:<name>` is `/<name>`. Every jq
# program that publishes a host limit prefixes HOST_LIMIT_DEF and passes HOST_LIMIT_RULE — no surface
# keeps its own token list. Fail-CLOSED here on FORM only (kind, limit, token shape, a repeated
# entry); whether each pin names a real command, script, case label or declared flag is checked by
# test-build-capabilities.sh (HF) against the real tree, never here: generation must keep running on a
# plugin tree that has none of these entry points. A HAND reading: any route to a pinned entry point
# under another name (a script that runs one, a skill, sourcing a script and calling its functions) reads
# by its own name, so it must be added here by hand (docs/CAPABILITIES_CONTRACT.md §"Host limits").
# ---------------------------------------------------------------------------------------------------
HL=""
hl() { HL="$HL$*
"; }
hl command    /automate              never_from_host
hl command    /janitor               manual_only
hl script     run-lock.sh            manual_only      status liveness probe
hl script     guard-backstop.sh      manual_only
hl script     janitor-report.sh      manual_only      --json --root
hl script     guard-arm.sh           manual_only
hl script     config-integrity.sh    manual_only      check diff review
hl script     automate-next-step.sh  never_from_host
hl subcommand gate-eval              never_from_host  automate-helpers.sh
hl flag       --auto-merge           never_from_host
hl flag       --merge-parked         never_from_host
HOST_LIMIT_RULE="$(printf '%s' "$HL" | jq -R -s -c '
  def fail($m): error("HOST_LIMIT_RULE: " + $m);
  [split("\n")[] | [splits(" +")] | map(select(length > 0)) | select(length > 0)]
  | reduce .[] as $e ({commands: {}, scripts: {}, subcommands: {}, flags: {}};
      ($e | join(" ")) as $l | $e[0] as $k | ($e[1] // "") as $t | ($e[2] // "") as $lim | $e[3:] as $x
      | if ($e | all(. == ascii_downcase) | not) then fail("not lower-case: \($l)")
        elif ($k | IN("command", "script", "subcommand", "flag") | not) then fail("unknown kind: \($l)")
        elif ($lim | IN("never_from_host", "manual_only") | not) then fail("limit is not never_from_host or manual_only: \($l)")
        elif (.[$k + "s"] | has($t)) then fail("entry repeated: \($l)")
        elif $k == "command" and (($t | test("^/[a-z0-9][a-z0-9_-]*$") | not) or ($x | length) > 0) then fail("a command is /<name> and nothing else: \($l)")
        elif $k == "script" and (($t | test("^[a-z0-9][a-z0-9_.-]*[.](sh|py)$") | not) or ($x | all(test("^(--?)?[a-z0-9][a-z0-9_-]*$")) | not))
          then fail("a script is <file>.sh|.py then read-only words: \($l)")
        elif $k == "subcommand" and (($t | test("^[a-z0-9][a-z0-9_-]*$") | not) or ($x | length) != 1 or ($x[0] | test("^[a-z0-9][a-z0-9_.-]*[.](sh|py)$") | not))
          then fail("a subcommand is <word> then its one script: \($l)")
        elif $k == "flag" and (($t | test("^--?[a-z0-9][a-z0-9-]*$") | not) or ($x | length) > 0) then fail("a flag is --<name> and nothing else: \($l)")
        elif $k == "script" then .scripts[$t] = {limit: $lim, read_only: ($x | unique)}
        elif $k == "subcommand" then .subcommands[$t] = {limit: $lim, script: $x[0]}
        else .[$k + "s"][$t] = $lim end)' 2>&1)" \
  || { echo "build-capabilities: $(printf '%s' "$HOST_LIMIT_RULE" | sed -n '1{s/^jq: error (at [^)]*): //;p;}')" >&2; exit 1; }
# host_limit_of($rule) — the ONE evaluator of HOST_LIMIT_RULE (see HOST LIMITS above). Per token: lower-case
# it, drop the quoting characters " ' ` and backslash, turn a newline into `;`, and split it into words at
# whitespace with each run of the shell operators ; & | ( ) < > KEPT as a word of its own (so `gate-eval;` or
# `$(run-lock.sh release)` in one string still match, and `>status` is an operator then its target); then a `/x`
# or `/<plugin>:x` word is looked up as command /x, a dashed word up to any `=` as a flag, the word itself as a
# subcommand, and its basename as a script — a pinned script with a read-only allowlist is exempt only when the
# very next word is in that list (a dashed word read up to any `=`, so `--root=<dir>` is `--root`; an
# undashed `status=x` is not `status`), so an operator, a redirect, or a separator right after the script fails closed
# (allowlist words are [a-z0-9_-] with an optional leading -- only, so an operator word is never one). Shell expansion is NOT resolved: a
# glob, a brace list or a $VAR is read as the literal word (docs/CAPABILITIES_CONTRACT.md §"Host limits").
HOST_LIMIT_DEF='
def host_limit_rank: if . == "never_from_host" then 2 elif . == "manual_only" then 1 else 0 end;
def host_limit_of($rule):
  ("[" + ([34, 39, 96, 92, 92] | implode) + "]") as $quotes
  | [.[] | tostring | ascii_downcase | gsub($quotes; "") | gsub("[\\n\\r]"; " ; ")
     | gsub("(?<op>[;&|()<>]+)"; " \(.op) ") | splits("\\s+") | select(length > 0)] as $t
  | [range(0; $t | length) as $i | $t[$i] as $w | ($w | sub("^.*/"; "")) as $base
     | (if ($w | test("^/[^/]+$")) then $rule.commands["/" + ($w | sub("^/(.*:)?"; ""))] else null end),
       (if ($w | startswith("-")) then $rule.flags[$w | sub("=.*$"; "")] else null end),
       ($rule.subcommands[$w].limit // null),
       (($rule.scripts[$base] // null) as $s
        | if $s == null then null
          elif (($t[$i + 1] // null) as $a | $a != null
                and (($a | if test("^-[^=]*=") then sub("=.*$"; "") else . end) as $f | any($s.read_only[]; . == $f)))
            then null
          else $s.limit end)]
  | map(select(. != null)) | max_by(host_limit_rank) // null;'
case "$PROBE" in
  rule) printf '%s\n' "$HOST_LIMIT_RULE"; exit 0 ;;
  limit) jq -n -r --argjson rule "$HOST_LIMIT_RULE" "$HOST_LIMIT_DEF"' $ARGS.positional | host_limit_of($rule)' --args -- "$@" \
           || { echo "build-capabilities: --host-limit could not evaluate the invocation" >&2; exit 1; }
         exit 0 ;;
esac

[ -n "$ROOT" ] || ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ -d "$ROOT" ] || { echo "build-capabilities: plugin root '$ROOT' is not a directory" >&2; exit 2; }

CONTRACT_SCHEMA_VERSION=1
MANIFEST="$ROOT/.claude-plugin/plugin.json"
HOOKS="$ROOT/hooks/hooks.json"
SCHEMA_INDEX="$ROOT/docs/RESULT_SCHEMAS.md"
for f in "$MANIFEST" "$HOOKS" "$SCHEMA_INDEX"; do
  [ -f "$f" ] || { echo "build-capabilities: required source missing: ${f#"$ROOT"/}" >&2; exit 1; }
done

tmpd="$(mktemp -d "${TMPDIR:-/tmp}/build-capabilities.XXXXXX")" || { echo "build-capabilities: mktemp failed" >&2; exit 1; }
trap 'rm -rf "$tmpd"' EXIT
US="$(printf '\037')"   # field separator for the per-file records (no source field carries it)

# ---------------------------------------------------------------------------------------------------
# writes[] AUDIT — script basename -> what it may create, modify or delete in the session's working
# directory (the user project; for scripts that resolve the MAIN checkout via `git worktree list`,
# that checkout). Out of scope: anything under ~/ or $TMPDIR, the harness's own env file, network
# egress, and desktop notifications. Directories (mkdir) are not writes; a same-dir temp file or
# lock file that is renamed onto a listed path or removed before exit is not listed separately.
# A path is repo-relative with <placeholders>; a settings key is `<file>#<json.path>`.
#   w <script> <path>     — the script (or a script it runs) may write <path>
#   w <script> -          — audited: writes nothing in scope
#   w <script> unknown    — audited, but the writes cannot be determined statically
# A hook script with NO entry here is emitted as writes: ["unknown"] — never a silent [].
# This table is a HAND audit: the staleness gate re-runs this generator, it does not re-read the
# scripts. Each entry names the construct it was read from so a reviewer can re-check it.
# ---------------------------------------------------------------------------------------------------
AUDIT=""
w() { AUDIT="$AUDIT$1$US$2
"; }

# validate-*-result.py — read the payload/transcript, print a decision on stdout; no open(..., 'w'),
# no os.replace / rename, no subprocess (result_block_parser.py opens files read-only).
w validate-code-review-result.py -
w validate-execute-result.py -
w validate-launch-pad-result.py -
w validate-plan-review-result.py -
w validate-supervisor-result.py -
w validate-worker-result.py -
# validate-fix-worker-stop.py — reads the payload, the transcript and the worker checkout through read-only
# git subprocesses (status --porcelain, rev-parse, merge-base --is-ancestor); prints a decision, writes nothing.
w validate-fix-worker-stop.py -
# set-otel-resource-attrs.sh — `jq '.env = (... {OTEL_RESOURCE_ATTRIBUTES:$a})' "$SL" > "$tmp"; mv "$tmp" "$SL"`
# (or `jq -n ... > "$SL"` when absent), SL="$ROOT/.claude/settings.local.json". Its CLAUDE_ENV_FILE
# append is the harness's env file, outside the working directory.
w set-otel-resource-attrs.sh '.claude/settings.local.json#env.OTEL_RESOURCE_ATTRIBUTES'
# emit-lifecycle.sh — `printf '%s\n' "$LINE" >> "$LOG_FILE"`, LOG_FILE="$LOG_DIR/${SESSION_ID}.jsonl",
# LOG_DIR="$main_root/.supervisor/logs"; heartbeat debounce `printf ... > "$DEBOUNCE_FILE"`
# ($LOG_DIR/.lifecycle-heartbeat-debounce-<agent>); ask ledger `>> "$ASK_IDS_FILE"` + tail/mv;
# answer ledger `>> "$ANSWERED_IDS_FILE"` + tail/mv. Writes are registered per SCRIPT, not per
# subcommand, so every leaf running this script lists the union.
w emit-lifecycle.sh '.supervisor/logs/<session>.jsonl'
w emit-lifecycle.sh '.supervisor/logs/.lifecycle-heartbeat-debounce-<agent>'
w emit-lifecycle.sh '.supervisor/logs/.lifecycle-asked-ids'
w emit-lifecycle.sh '.supervisor/logs/.lifecycle-answered-ids'
# emit-token-ledger.sh — `printf '%s\n' "$LINE" >> "$LOG_FILE"` ($LOG_DIR/${SESSION_ID}.jsonl under
# the main checkout); one-time `: > "$_flag"` when python3 is missing. `"$_lock"` is an O_EXCL lock file, removed before exit.
w emit-token-ledger.sh '.supervisor/logs/<session>.jsonl'
w emit-token-ledger.sh '.supervisor/logs/token-ledger-python3-missing.flag'
# stamp-requirement-status.sh — `{ printf '\n## Status: brief-shipped\n' ...; } >> "$req"`, req = the
# brief's contained `Source requirement` pointer under .supervisor/requirements/. LOCK is a dir.
w stamp-requirement-status.sh '.supervisor/requirements/<requirement>.md'
# automate-auto-resume.sh — `scan --detach` (the SessionStart leaf) backgrounds `scan`, whose fires append
# `## Progress` through `automate-helpers.sh progress-append` (temp file + mv onto the run file), create the
# O_EXCL claim `<run_id>.auto-resume.claim` (and its `.reclaim` guard, removed before exit), append the notify
# latch `<run_id>.auto-resume-notified`, and append `>>` the coordinator log `<run_id>.auto-resume.log`. Its lane
# actions run lane-launch / lane-answer (lane-side writes live in the lane clones, outside the session's tree).
w automate-auto-resume.sh '.supervisor/automate/<run_id>.md'
w automate-auto-resume.sh '.supervisor/automate/<run_id>.auto-resume.claim'
w automate-auto-resume.sh '.supervisor/automate/<run_id>.auto-resume-notified'
w automate-auto-resume.sh '.supervisor/automate/<run_id>.auto-resume.log'
# send-telemetry.sh — `>> "$LOG_FILE"` ($PWD/.supervisor/logs/telemetry.log); `: > "$FLAG"` and
# `: > "$REPO_UNSET_FLAG"` (telemetry-*-shown-<session or nosession-hour>.flag); it pipes into
# send-telemetry-core.sh, which appends `>> "$SENT_LOG"` (.supervisor/logs/telemetry-sent.log).
# (The core's user-scope thread map, telemetry-threads.json under the home directory, is outside the
# working directory, so out of scope here — #508.)
w send-telemetry.sh '.supervisor/logs/telemetry.log'
w send-telemetry.sh '.supervisor/logs/telemetry-pending-shown-<key>.flag'
w send-telemetry.sh '.supervisor/logs/telemetry-repo-unset-shown-<key>.flag'
w send-telemetry.sh '.supervisor/logs/telemetry-sent.log'
# emit-progress-event.sh — `printf '%s\n' "$LINE" >> "$LOG_FILE"` ($main_root/.supervisor/logs/<session>.jsonl),
# then `bash "$SCRIPT_DIR/build-state.sh"`, which `mv -f "$TMP" "$STATE_MD"` (.supervisor/state.md).
w emit-progress-event.sh '.supervisor/logs/<session>.jsonl'
w emit-progress-event.sh '.supervisor/state.md'
# reproject-state-on-terminal.sh — only `bash "$SCRIPT_DIR/build-state.sh"` (-> .supervisor/state.md).
w reproject-state-on-terminal.sh '.supervisor/state.md'
# send-webhook.sh — curl POSTs only; its resolver resolve-egress-config.sh reads config, writes nothing.
w send-webhook.sh -
# hook-dispatch-on-pr-create.sh — `bash "$DISPATCHER"` (dispatch-pr-review.sh), which starts a
# DETACHED `claude -p --agent review-pr-runner` heal loop; what that agent edits and commits is
# decided at run time, so the writes cannot be listed statically.
w hook-dispatch-on-pr-create.sh unknown
# worktree-audit.sh (record) — `printf '%s\n' "$line" >> "$dir/worktrees.log"`, dir="$root/.supervisor/logs".
w worktree-audit.sh '.supervisor/logs/worktrees.log'
# seed-run-owner.sh — `printf ... > "$OWNER_FILE"`, OWNER_FILE="$LOG_DIR/${PLUGIN_SESSION_ID}.owner".
w seed-run-owner.sh '.supervisor/logs/<session>.owner'
# emit-agent-identity.sh — `printf '%s\n' "$LINE" >> "$LOG_FILE"` ($LOG_DIR/${CC_SESSION_ID}.jsonl).
w emit-agent-identity.sh '.supervisor/logs/<session>.jsonl'
# notify-desktop.sh — `>> "$NOTIFY_LOG"` (.supervisor/logs/notifications.log), `>> "$NOTIFIED_IDS_FILE"`
# + tail/mv (.supervisor/logs/.notified-ids), `> "$DEBOUNCE_FILE"` (.supervisor/logs/.notify-debounce).
w notify-desktop.sh '.supervisor/logs/notifications.log'
w notify-desktop.sh '.supervisor/logs/.notified-ids'
w notify-desktop.sh '.supervisor/logs/.notify-debounce'
# guard-test-integrity.sh — a PreToolUse gate: reads the .supervisor/guard/ markers and prints a
# decision; its `>`/`>>` tokens are the command TOKENISER's literals, not redirections. It sources
# guard-backstop.sh, whose `bs_baseline_cwd` records a git toplevel the armed session has not run in yet
# before the call runs there: `bs_snapshot` (`cp -p` + `mv -f` into "$1/$2.snapshot/<hash>") and
# `bs_manifest_write` (`mv -f "$tmp" "$m"` onto <session>.manifest, then the marker's
# `manifest_digest` via `mv -f … "$mk"`). Its `<session>.lock` is removed before exit. `bs_optout_record`
# creates `<session>.optout` (`: > "$o"`) when the launch env carries the opt-out, and removes it
# (`rm -f "$o"`) when it does not.
w guard-test-integrity.sh '.supervisor/guard/<session>.json'
w guard-test-integrity.sh '.supervisor/guard/<session>.manifest'
w guard-test-integrity.sh '.supervisor/guard/<session>.optout'
w guard-test-integrity.sh '.supervisor/guard/<session>.snapshot/<hash>'
# guard-backstop.sh — the PostToolUse leaf (no argument). Unarmed: writes nothing. Armed: on a change it
# rewrites the latch (`printf '%s' "$out" > "$t" && mv -f "$t" "$l"`, l=<session>.latch; `rm -f "$l"` when
# it empties — the self-clear); for a new toplevel, or the opt-out's re-baseline, the same snapshot /
# manifest / marker-digest writes as above. `<session>.lock` is removed before exit. Its `restore`
# subcommand (which writes protected files back from the snapshot) is reached ONLY by the command a
# block reason names, run as a Bash tool call — never by the hook.
w guard-backstop.sh '.supervisor/guard/<session>.json'
w guard-backstop.sh '.supervisor/guard/<session>.latch'
w guard-backstop.sh '.supervisor/guard/<session>.manifest'
w guard-backstop.sh '.supervisor/guard/<session>.snapshot/<hash>'
# guard-finalize-publish.sh — the hook leaf runs it with NO argument (PreToolUse[Bash] guard mode): it reads
# .supervisor/state.md, the session log and the finalize-gate marker and prints a decision; no write construct
# after the write-marker block. Its marker write (`> "$tmp"; mv -f "$tmp" "$MARKER"`, `rm -f "$MARKER"`) is
# reached ONLY through `write-marker`, which FINALIZE / self-heal invoke explicitly, never the hook.
w guard-finalize-publish.sh -
# guard-merge-overlap.sh — the PreToolUse[Bash] merge guard: runs `automate-lanes.sh merge-overlap` (read-only)
# and prints a decision. Its one repo write: when it consumes the owner's accept file (under ~/, out of scope) it
# appends `merge-overlap: owner accepted …` to each overlapping wave's run file through `automate-helpers.sh
# progress-append`; skipped under host mode.
w guard-merge-overlap.sh '.supervisor/automate/<run_id>.md'
# guard-path-containment.sh — the PreToolUse[Write|Edit|MultiEdit|NotebookEdit] containment guard: reads the
# guard markers, the payload and `git worktree list`, resolves the write path (contained-path-lib.sh) and prints
# a decision; no write construct.
w guard-path-containment.sh -
# guard-lane-wait-armed.sh — a Stop reminder: reads the run lock, the lane table, the lane-wait marker /
# seen ledger and each lane's inbox (sourcing automate-lanes.sh for its readers only), prints a decision.
w guard-lane-wait-armed.sh -
# machine-care-rule.sh — prints the test-run rule for a starting session or subagent; no write construct.
w machine-care-rule.sh -
# leftover-check.sh — appends the processes it has named to <machine state dir>/leftovers/<session> (under ~/, out of
# scope) and removes files there older than 7 days; no repo write.
w leftover-check.sh -
# guard-arm.sh — arm: `printf ... > "$tmp"; mv -f "$tmp" "$marker"`, marker="$GUARD_DIR/$sid.json",
# preceded by guard-backstop.sh's `bs_arm_manifest` (<session>.manifest + <session>.snapshot/<hash>, as in
# the guard-backstop.sh row above); disarm-session / stale sweep: `rm -f "$GUARD_DIR/$sid.json"` and
# `remove_backstop_state` (`rm -rf` of <session>.manifest, .snapshot, .latch, .lock, .optout). GUARD_DIR=<project>/.supervisor/guard.
w guard-arm.sh '.supervisor/guard/<session>.json'
w guard-arm.sh '.supervisor/guard/<session>.latch'
w guard-arm.sh '.supervisor/guard/<session>.manifest'
w guard-arm.sh '.supervisor/guard/<session>.optout'
w guard-arm.sh '.supervisor/guard/<session>.snapshot/<hash>'
# close-stranded-run.sh — `>> "$LOG_FILE"` ($LOG_DIR/<session>.jsonl), `bash build-state.sh`
# (.supervisor/state.md), `bash run-lock.sh release`, which `rm -rf "$LOCK_DIR"` (.supervisor/run.lock/meta).
w close-stranded-run.sh '.supervisor/logs/<session>.jsonl'
w close-stranded-run.sh '.supervisor/state.md'
w close-stranded-run.sh '.supervisor/run.lock/meta'
# session-resume.sh — nudge markers `: > "$marker"` (.supervisor/.curation-nudge-shown,
# .supervisor/.stranded-nudge-shown, .supervisor/.rules-nudge-shown); `reconcile-jobs.sh
# --repair-merged` moves a stranded_merged brief (`mv "$tmp" "$dest"`, dest=.supervisor/jobs/done/,
# then `rm -f "$brief"` from .supervisor/jobs/in-progress/); read-rules.sh appends `>> "$LOG"`
# (.supervisor/logs/memory.log); read-system-contract.sh appends `>> "$LOG"` (.supervisor/logs/twin.log);
# the observability warning pipes into notify-desktop.sh (its three files). Its own
# ~/.claude/loomwright/observability marker is under ~/, out of scope. Its FIRST write, on every source,
# is the hooks-live marker `touch "$SR_LIVE/$SR_SID"` (SR_LIVE = run-root.sh lw_hooks_live_dir: the
# repo's git COMMON dir, i.e. the main checkout's `.git/`, shared by every linked worktree) plus the
# advisory's once-per-session `touch "$adv/$SR_SID"` (config_advisory_line, adv = its hooks-advised
# sibling); both prune their own dir (`find … -mtime +7 … -delete`). They sit in git's own dir, in no
# worktree's file set, and are written in host mode too. `config-integrity.sh check --report` (the
# advisory's call) writes nothing in the repo.
w session-resume.sh '.git/loomwright/hooks-live/<session>'
w session-resume.sh '.git/loomwright/hooks-advised/<session>'
w session-resume.sh '.supervisor/.curation-nudge-shown'
w session-resume.sh '.supervisor/.stranded-nudge-shown'
w session-resume.sh '.supervisor/.rules-nudge-shown'
w session-resume.sh '.supervisor/jobs/done/<brief>.md'
w session-resume.sh '.supervisor/jobs/in-progress/<brief>.md'
w session-resume.sh '.supervisor/logs/memory.log'
w session-resume.sh '.supervisor/logs/twin.log'
w session-resume.sh '.supervisor/logs/notifications.log'
w session-resume.sh '.supervisor/logs/.notified-ids'
w session-resume.sh '.supervisor/logs/.notify-debounce'

printf '%s' "$AUDIT" > "$tmpd/audit.tsv"
jq -R -s --arg us "$US" '
  split("\n") | map(select(length > 0) | split($us)) | group_by(.[0])
  | map({key: .[0][0], value: (map(.[1]) | map(select(. != "-")) | unique
                               | if index("unknown") then ["unknown"] else . end)})
  | from_entries' "$tmpd/audit.tsv" > "$tmpd/audit.json" || { echo "build-capabilities: audit table did not parse" >&2; exit 1; }

# ---------------------------------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------------------------------
# frontmatter FILE — the block between a line-1 `---` and the next `---` (nothing when line 1 is not `---`).
frontmatter() { awk 'NR == 1 { if ($0 != "---") exit; f = 1; next } f && $0 == "---" { exit } f { print }' "$1"; }
# FM_AWK — the ONE frontmatter value reader, an awk library shared by fmval and cmd_read (so a fix here
# reaches every consumer). Set FMK[key] = 1 for each wanted key, then call fm_scan(line) on every
# frontmatter line in order. A key's value is its FIRST top-level `key:` line, trimmed, one layer of
# surrounding quotes stripped; for a `|`/`>` block scalar, the first non-blank line of the block, trimmed
# (a block whose next non-blank line is not indented has no value). Results: FMGOT[k] = the key's line
# was seen; FMOK[k] = a value was read, in FMV[k]; FMBK = the key whose block is still open ("" = none).
FM_AWK='
  function fm_trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
  function fm_scan(line,   k, v, q) {
    if (FMBK != "") {
      if (line ~ /^[ \t]+[^ \t]/) { FMV[FMBK] = fm_trim(line); FMOK[FMBK] = 1; FMBK = ""; return }
      if (line ~ /^[ \t]*$/) return
      FMBK = ""
    }
    for (k in FMK) {
      if ((k in FMGOT) || index(line, k ":") != 1) continue
      FMGOT[k] = 1; v = fm_trim(substr(line, length(k) + 2)); q = "\047"
      if (v == "|" || v == ">" || v == "|-" || v == ">-") { FMBK = k; return }
      if (length(v) >= 2 && ((substr(v, 1, 1) == "\"" && substr(v, length(v), 1) == "\"") || (substr(v, 1, 1) == q && substr(v, length(v), 1) == q)))
        v = substr(v, 2, length(v) - 2)
      FMV[k] = v; FMOK[k] = 1; return
    }
  }'
# fmval FILE KEY — a top-level frontmatter scalar, read by FM_AWK.
fmval() {
  frontmatter "$1" | awk -v k="$2" "$FM_AWK"'
    BEGIN { FMK[k] = 1 }
    { fm_scan($0); if (k in FMOK) { print FMV[k]; exit } if ((k in FMGOT) && FMBK == "") exit }'
}
sorted_glob() { # sorted_glob DIR PATTERN — one path per line, locale-independent order
  ( cd "$1" 2>/dev/null && for p in $2; do [ -e "$p" ] && printf '%s\n' "$p"; done ) | env LC_ALL=C sort
}

# ---------------------------------------------------------------------------------------------------
# result_schemas[] — the RESULT_SCHEMAS.md index headings whose first non-blank body line is
# `See [result-schemas/<x>.md](result-schemas/<x>.md).`; name = leading identifier token of the
# heading after stripping backticks and a trailing parenthetical; schema_version = the HIGHEST
# `schema_version: N` in the linked file (null when it records none).
# Explicit exclusions — index sections that link a split file but are not schemas:
EXCLUDED_SCHEMA_HEADINGS="Schema Versioning|Validation Location"
# ---------------------------------------------------------------------------------------------------
awk -v us="$US" '
  /^## / { h = substr($0, 4); pending = 1; next }
  pending && /^[ \t]*$/ { next }
  pending {
    pending = 0
    if (match($0, /^See \[result-schemas\/[^]]+\.md\]\(result-schemas\/[^)]+\.md\)\.$/)) {
      s = $0; sub(/^See \[result-schemas\//, "", s); a = s; sub(/\].*$/, "", a)
      b = s; sub(/^[^(]*\(result-schemas\//, "", b); sub(/\)\.$/, "", b)
      if (a == b) print h us a
    }
  }' "$SCHEMA_INDEX" > "$tmpd/schema-headings.tsv"
: > "$tmpd/schemas.tsv"
while IFS="$US" read -r heading file; do
  [ -n "$heading" ] || continue
  case "|$EXCLUDED_SCHEMA_HEADINGS|" in *"|$heading|"*) continue ;; esac
  name="$(printf '%s' "$heading" | tr -d '`' | sed -E 's/[[:space:]]*\([^()]*\)[[:space:]]*$//' | grep -oE '^[A-Za-z_][A-Za-z0-9_]*' | head -n1)"
  [ -n "$name" ] || { echo "build-capabilities: RESULT_SCHEMAS.md heading '$heading' has no identifier" >&2; exit 1; }
  linked="$ROOT/docs/result-schemas/$file"
  [ -f "$linked" ] || { echo "build-capabilities: RESULT_SCHEMAS.md §$name links result-schemas/$file, which does not exist" >&2; exit 1; }
  ver="$(grep -oE 'schema_version"?:[[:space:]]*`?[0-9]+' "$linked" | grep -oE '[0-9]+$' | env LC_ALL=C sort -n | tail -n1)"
  # Fail-CLOSED: a looser read (`schema_version` then up to 8 non-alphanumerics then digits) must find
  # the same highest version. A version recorded in a form the strict pattern misses (e.g.
  # `schema_version = 3`, `"schema_version": "3"`) would otherwise publish null ("none recorded").
  loose="$(grep -oE 'schema_version[^A-Za-z0-9]{0,8}[0-9]+' "$linked" | grep -oE '[0-9]+$' | env LC_ALL=C sort -n | tail -n1)"
  [ "$loose" = "$ver" ] || { echo "build-capabilities: result-schemas/$file records schema_version in a form the generator does not parse (strict '${ver:-none}', loose '${loose:-none}') — write it as \`schema_version: N\`" >&2; exit 1; }
  printf '%s%s%s\n' "$name" "$US" "${ver:-null}" >> "$tmpd/schemas.tsv"
done < "$tmpd/schema-headings.tsv"
[ -s "$tmpd/schemas.tsv" ] || { echo "build-capabilities: no result schemas parsed from RESULT_SCHEMAS.md" >&2; exit 1; }
dups="$(cut -d "$US" -f1 "$tmpd/schemas.tsv" | env LC_ALL=C sort | uniq -d)"
[ -z "$dups" ] || { echo "build-capabilities: duplicate result-schema name(s): $dups" >&2; exit 1; }

# Fail-CLOSED cross-check: every schema the index's opening paragraph names explicitly as
# `NAME at \`schema_version: N\`` must match the linked file's current version. The paragraph's
# "all others at schema_version: 1" catch-all is NOT checked (it names no schema).
awk '/^## /{exit} {print}' "$SCHEMA_INDEX" | grep -oE '[A-Z][A-Z0-9_]+ at `schema_version: [0-9]+`' \
  | sed -E 's/ at `schema_version: ([0-9]+)`/ \1/' > "$tmpd/index-claims.txt" || true
while read -r cname cver; do
  [ -n "$cname" ] || continue
  got="$(awk -F "$US" -v n="$cname" '$1 == n { print $2 }' "$tmpd/schemas.tsv")"
  if [ "$got" != "$cver" ]; then
    echo "build-capabilities: RESULT_SCHEMAS.md says $cname is at schema_version $cver but result-schemas/ records '${got:-<no such schema>}' — fix the doc or the schema file" >&2
    exit 1
  fi
done < "$tmpd/index-claims.txt"

jq -R -s --arg us "$US" 'split("\n") | map(select(length > 0) | split($us)
  | {name: .[0], schema_version: (if .[1] == "null" then null else (.[1] | tonumber) end)}) | sort_by(.name)' \
  "$tmpd/schemas.tsv" > "$tmpd/schemas.json" || exit 1
SCHEMA_NAMES="$(cut -d "$US" -f1 "$tmpd/schemas.tsv" | tr '\n' ' ')"

# ---------------------------------------------------------------------------------------------------
# agents[] — frontmatter name/model/tools/disallowedTools; runtime_agent_type = <plugin name>:<name>
# (the frontmatter name already carries the plugin prefix, so the runtime reports it doubled).
# result_blocks[] = every result-schema name the body EMITS, by either of two rules:
#   (template) a line that is exactly the block name, optionally as a `#` heading and/or with a
#              trailing `:` (an emission template);
#   (verb)     an emission instruction: EMIT / emit / emits / emitting / OUTPUT / Output / output /
#              outputs, optionally followed by a/an/the/one/its/exactly one and a backtick, then the
#              block name ("emit a CODE_REVIEW_RESULT", "emits `REVIEW_HEAL_RESULT`",
#              "Output a WORKER_RESULT ..."). Past-tense `emitted` describes, it does not instruct.
# A verb hit is NOT always the agent's own emission: a spawn prompt the agent writes for a CHILD, or a
# session-log event, uses the same words. Each such hit is hand-audited in the NOT_EMITTED table below
# (agent file stem + block name + where it was read) — the agent CONSUMES that block or writes it
# elsewhere. Fail-CLOSED both ways: a verb or template hit naming an unindexed *_RESULT exits 1, and a
# NOT_EMITTED entry whose hit no longer exists exits 1 (a stale exception would mask a real emission).
# Other prose mentions ("parse the X block", "read X", "Report in X") are consumption, not emission.
# result_block = the only block, or — for several — the one the documented precedence below picks
# (keyed by the block SET, never by agent name); several with no rule => null.
# ---------------------------------------------------------------------------------------------------
NOT_EMITTED=""
ne() { NOT_EMITTED="$NOT_EMITTED$1 $2
"; }
# (retired: launch-pad PLAN_REVIEW_RESULT — "Output a PLAN_REVIEW_RESULT block." ends the prompt Launch
# Pad hands the spawned Plan Reviewer; it moved to skills/supervisor-readiness/launch-pad/plan-review.md,
# which this agents/ scan does not read, so the hit and its exception are gone together.)
# supervisor.md — "Phase 4.5's completion tail MUST emit a `session_end` event": a JSONL event written to
# the session log (.supervisor/logs/<session>.jsonl), not a block in the agent's output.
ne supervisor session_end
PRIMARY_RULES='{
  "EXECUTE_CHECKPOINT,EXECUTE_RESULT": "EXECUTE_RESULT"
}'
# EXECUTE_RESULT: the Execute Manager's FINAL block; EXECUTE_CHECKPOINT is the mid-run resume handoff
#   (both validated by validate-execute-result.py — docs/result-schemas/execute-checkpoint.md).
PLUGIN_NAME="$(jq -r '.name // empty' "$MANIFEST")"
PLUGIN_VERSION="$(jq -r '.version // empty' "$MANIFEST")"
[ -n "$PLUGIN_NAME" ] && [ -n "$PLUGIN_VERSION" ] || { echo "build-capabilities: plugin.json lacks .name or .version" >&2; exit 1; }

: > "$tmpd/agents.tsv"
while IFS= read -r rel; do
  f="$ROOT/agents/$rel"
  name="$(fmval "$f" name)"
  [ -n "$name" ] || { echo "build-capabilities: agents/$rel has no frontmatter name" >&2; exit 1; }
  # A template or verb hit naming a *_RESULT block the index does not know is printed with a `?`
  # prefix and fails the run closed — a silent drop would publish "emits no block". A verb hit the
  # NOT_EMITTED audit covers is printed with a `!` prefix (consumed, not emitted).
  stem="${rel%.md}"
  notemit="$(printf '%s' "$NOT_EMITTED" | awk -v a="$stem" '$1 == a { printf " %s", $2 } END { printf " " }')"
  hits="$(awk -v names=" $SCHEMA_NAMES " -v notemit="$notemit" '
    function classify(n, verb) {
      if (index(names, " " n " ")) { if (verb && index(notemit, " " n " ")) print "!" n; else print n }
      else if (n ~ /_RESULT$/) print "?" n
    }
    NR == 1 && $0 == "---" { fm = 1; next }
    fm { if ($0 == "---") fm = 0; next }
    { l = $0; sub(/^[ \t]+/, "", l); sub(/^#+[ \t]*/, "", l); sub(/[ \t]+$/, "", l); sub(/:$/, "", l)
      if (l ~ /^[A-Z][A-Z0-9_]*$/) classify(l, 0)
      s = $0
      while (match(s, /(EMIT|[Ee]mit|[Ee]mits|[Ee]mitting|OUTPUT|[Oo]utput|[Oo]utputs)[ \t]+((a|an|the|one|its|exactly one)[ \t]+)?`?[A-Za-z_][A-Za-z0-9_]*/)) {
        m = substr(s, RSTART, RLENGTH); pre = (RSTART > 1) ? substr(s, RSTART - 1, 1) : ""
        s = substr(s, RSTART + RLENGTH)
        if (pre ~ /[A-Za-z0-9_]/) continue        # inside a longer word, e.g. "remit"
        n = m; sub(/^.*[ \t`]/, "", n); classify(n, 1)
      } }' "$f" | env LC_ALL=C sort -u)"
  blocks="$(printf '%s\n' "$hits" | grep -v '^!' | grep -v '^$' | paste -s -d, -)"
  case ",$blocks" in *",?"*)
    echo "build-capabilities: agents/$rel emits result block(s) RESULT_SCHEMAS.md does not index: $(printf '%s' "$blocks" | tr ',' '\n' | grep '^?' | tr -d '?' | paste -s -d, -)" >&2; exit 1 ;;
  esac
  for n in $notemit; do
    grep -qx "!$n" <<<"$hits" || { echo "build-capabilities: NOT_EMITTED audit entry '$stem $n' matches no emission-verb mention in agents/$rel — remove or re-audit it" >&2; exit 1; }
  done
  # tools: a key that is ABSENT means the agent inherits every tool (published as null, never []);
  # a key that is PRESENT but has no inline comma list (e.g. a YAML block list) is not parsed => fail closed.
  for k in tools disallowedTools; do
    if grep -qE "^$k:" < <(frontmatter "$f"); then
      [ -n "$(fmval "$f" "$k")" ] || { echo "build-capabilities: agents/$rel has a '$k:' key the generator cannot parse (write it as an inline comma-separated list)" >&2; exit 1; }
    fi
  done
  tools_v="$(fmval "$f" tools)"
  grep -qE '^tools:' < <(frontmatter "$f") || tools_v="$(printf '\002')"   # sentinel: key absent
  printf '%s%s%s%s%s%s%s%s%s%s%s\n' "$name" "$US" "$(fmval "$f" model)" "$US" "$tools_v" "$US" \
    "$(fmval "$f" disallowedTools)" "$US" "$blocks" "$US" "$rel" >> "$tmpd/agents.tsv"
done < <(sorted_glob "$ROOT/agents" '*.md')

jq -R -s --arg us "$US" --arg plugin "$PLUGIN_NAME" --argjson rules "$PRIMARY_RULES" '
  def csv: split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 0));
  split("\n") | map(select(length > 0) | split($us)
    | (if .[2] == "\u0002" then null else (.[2] | csv) end) as $tools | (.[3] | csv) as $deny | (.[4] | csv) as $blocks
    | {name: .[0],
       runtime_agent_type: ($plugin + ":" + .[0]),
       model: (if .[1] == "" then null else .[1] end),
       tools: (if $tools == null then null else ($tools - $deny | unique) end),
       result_blocks: $blocks,
       result_block: (if ($blocks | length) == 0 then null
                      elif ($blocks | length) == 1 then $blocks[0]
                      else ($rules[$blocks | join(",")] // null) end)})
  | sort_by(.name)' "$tmpd/agents.tsv" > "$tmpd/agents.json" || exit 1

# ---------------------------------------------------------------------------------------------------
# commands[] — file stem + first line of the frontmatter description, plus the detail every command
# declares in its own frontmatter, each key on ONE line:
#   effect: read | local-write | outward   the most consequential class of any mode of the command
#   needs: [a, b]                          tool names (lower-case) or env names (UPPER_CASE); [] = none
#   exclusive: true | false                true = the command takes the per-checkout run lock
#   subcommands: [a, b]   flags: [--a]     the declared surface; [] = none
#   effect_by: {key: class, ...}           OPTIONAL — per-mode class; key = a declared subcommand, a
#                                          declared flag or `default` (the bare invocation); a class is
#                                          never above `effect`
# Lists and the map are YAML flow style on one line; an item / key / class is one plain token
# ([A-Za-z0-9_.-]). The doc body = the file after its frontmatter plus every split part it names with a
# `<!-- split:begin <path> -->` marker (path relative to commands/). A subcommand is "mentioned" when it
# occurs in that body as a whole word; a flag when it occurs bounded by characters outside [A-Za-z0-9-].
# FAIL-CLOSED, one `build-capabilities: commands/<file>: <reason>` line and exit 1, no output written:
# a missing key (effect_by excepted); an effect / effect_by class off the enum, or exclusive not a
# boolean; a list or map in any other form; a split part that does not exist; a declared subcommand or
# flag the body never mentions; an effect_by key that is not declared; an effect_by class above effect.
# A HAND reading of each doc: checked here for form (and flags/subcommands for being mentioned), not
# for truth. Published: effect string, exclusive boolean, needs/subcommands/flags sorted + de-duplicated
# string arrays, effect_by an object ({} when absent), and host_limit / host_limits from HOST LIMITS above.
# ---------------------------------------------------------------------------------------------------
# eff_rank CLASS — the ONE enum check for effect and effect_by classes, as its exit status (no
# subshell): 0 read, 1 local-write, 2 outward, 3 off the enum.
eff_rank() { case "$1" in read) return 0 ;; local-write) return 1 ;; outward) return 2 ;; *) return 3 ;; esac; }
# cmd_read FILE — ONE awk pass over a command doc (the per-key fmval/frontmatter calls cost ~25 forks a
# command). Each frontmatter key is read by the same FM_AWK reader fmval uses. Prints
# `has=<key>` per key present, `effect=` / `exclusive=` / `description=` per value read, and `bad=<key>`
# per list (needs, subcommands, flags) not a one-line `[a, b]` of plain tokens and for an effect_by
# present but not a one-line `{k: v, ...}` of plain `key: class` pairs with no key repeated. Writes
# $T/cmd.<list> (items, one per line), $T/cmd.effect_by (`k=v` lines), $T/cmd.body (the file after its
# frontmatter) and $T/cmd.parts (the `<!-- split:begin <path> -->` paths of that body, in order).
cmd_read() {
  T="$tmpd" awk "$FM_AWK"'
    function flow(k,   v, n, j, t, f) {
      f = ENVIRON["T"] "/cmd." k; printf "" > f
      v = FMV[k]
      if (!(k in FMOK) || v !~ /^\[.*\]$/) { close(f); return 0 }
      n = split(substr(v, 2, length(v) - 2), it, ",")
      for (j = 1; j <= n; j++) { t = fm_trim(it[j]); if (t == "") continue
        if (t !~ /^[A-Za-z0-9_.-]+$/) { close(f); return 0 }; print t > f }
      close(f); return 1
    }
    function flowmap(   v, n, j, t, i, mk, c, f) {
      f = ENVIRON["T"] "/cmd.effect_by"; printf "" > f
      if (!("effect_by" in FMGOT)) { close(f); return 1 }
      v = FMV["effect_by"]
      if (!("effect_by" in FMOK) || v !~ /^\{.*\}$/) { close(f); return 0 }
      n = split(substr(v, 2, length(v) - 2), it, ",")
      for (j = 1; j <= n; j++) { t = fm_trim(it[j]); if (t == "") continue
        i = index(t, ": "); mk = substr(t, 1, i - 1); c = substr(t, i + 2); sub(/^[ \t]+/, "", c)
        if (i == 0 || mk !~ /^[A-Za-z0-9_.-]+$/ || c !~ /^[A-Za-z0-9_.-]+$/ || (mk in seen)) { close(f); return 0 }
        seen[mk] = 1; print mk "=" c > f }
      close(f); return 1
    }
    BEGIN { nk = split("description effect needs exclusive subcommands flags effect_by", keys, " ")
      for (j = 1; j <= nk; j++) FMK[keys[j]] = 1
      body = ENVIRON["T"] "/cmd.body"; parts = ENVIRON["T"] "/cmd.parts"; printf "" > body; printf "" > parts }
    NR == 1 && $0 == "---" { infm = 1; next }
    infm && $0 == "---" { infm = 0; next }
    infm { fm_scan($0); next }
    { print > body
      if ($0 ~ /^<!-- split:begin [^ ]+ -->$/) print substr($0, 18, length($0) - 21) > parts }
    END { close(body); close(parts)
      for (j = 1; j <= nk; j++) if (keys[j] in FMGOT) print "has=" keys[j]
      print "effect=" FMV["effect"]; print "exclusive=" FMV["exclusive"]; print "description=" FMV["description"]
      if (!flow("needs")) print "bad=needs"; if (!flow("subcommands")) print "bad=subcommands"
      if (!flow("flags")) print "bad=flags"; if (!flowmap()) print "bad=effect_by" }' "$1"
}
# unmentioned — `s=<tok>` for the first $tmpd/cmd.subcommands token and `f=<tok>` for the first
# $tmpd/cmd.flags token that never occurs literally in $tmpd/cmd.body with neither neighbour in its
# class (a subcommand: [A-Za-z0-9_], a whole word; a flag: [A-Za-z0-9-]); nothing when every token does.
# A fixed-string scan (index()), never a regex built from a token; one awk for both lists.
unmentioned() {
  awk 'FILENAME == ARGV[1] { if ($0 != "") { tok[++n] = $0; cls[n] = "[A-Za-z0-9_]"; kind[n] = "s" } next }
    FILENAME == ARGV[2] { if ($0 != "") { tok[++n] = $0; cls[n] = "[A-Za-z0-9-]"; kind[n] = "f" } next }
    { for (j = 1; j <= n; j++) {
        if (j in seen) continue
        t = tok[j]; off = 0
        while ((i = index(substr($0, off + 1), t)) > 0) {
          p = off + i; b = (p > 1) ? substr($0, p - 1, 1) : ""; a = substr($0, p + length(t), 1)
          if (b !~ cls[j] && a !~ cls[j]) { seen[j] = 1; break }
          off = p } } }
    END { for (j = 1; j <= n; j++) if (!(j in seen) && !(kind[j] in done)) { print kind[j] "=" tok[j]; done[kind[j]] = 1 } }' \
    "$tmpd/cmd.subcommands" "$tmpd/cmd.flags" "$tmpd/cmd.body"
}
# joinf FILE — sets J to FILE's lines joined as `a,b,` (builtins only; no item carries a comma).
joinf() { J=""; while IFS= read -r x; do J="$J$x,"; done < "$1"; }
cmd_fail() { echo "build-capabilities: commands/$1: $2" >&2; exit 1; }
NL='
'
: > "$tmpd/commands.tsv"
: > "$tmpd/cmd-named.tsv"
# named_scripts FILE — every plugin script the text names, one per line, sorted, as a path relative to scripts/:
# a token ending in .sh or .py, with or without a leading `.../scripts/`, that is a file under scripts/ (a bare
# name resolves to scripts/<name>). test-*.sh files are references to tests, never run by a command, so skipped.
# A bare name that is not directly under scripts/ resolves to the ONE script anywhere under scripts/ with that
# file name (fixtures and sourced `*.d/` parts excluded), e.g. `lens-run.sh` => adapters/providers/lens-run.sh; two candidates resolve to none.
# A token with a `..` segment names nothing.
( cd "$ROOT/scripts" 2>/dev/null && find . -type f \( -name '*.sh' -o -name '*.py' \) ! -path '*/fixtures/*' ! -path '*.d/*' \
    | sed 's#^\./##' | awk -F/ '{ n[$NF]++; p[$NF] = $0 } END { for (b in n) if (n[b] == 1) print b "\t" p[b] }' \
    | env LC_ALL=C sort ) > "$tmpd/script-index.tsv"
named_scripts() {
  grep -oE '[A-Za-z0-9_./-]*[A-Za-z0-9_-]+\.(sh|py)' "$1" 2>/dev/null | grep -vE '(^|/)\.\.(/|$)' | sed 's#^.*scripts/##' \
    | while IFS= read -r t; do
        if [ -f "$ROOT/scripts/$t" ]; then printf '%s\n' "$t"
        elif [ -f "$ROOT/scripts/${t##*/}" ]; then printf '%s\n' "${t##*/}"
        else awk -F'\t' -v b="${t##*/}" '$1 == b { print $2 }' "$tmpd/script-index.tsv"; fi
      done | grep -vE '(^|/)test-' | env LC_ALL=C sort -u
}
while IFS= read -r rel; do
  f="$ROOT/commands/$rel"
  have=" "; bad=" "; eff=""; excl=""; desc=""
  while IFS= read -r l; do
    case "$l" in
      has=*) have="$have${l#has=} " ;; bad=*) bad="$bad${l#bad=} " ;;
      effect=*) eff="${l#effect=}" ;; exclusive=*) excl="${l#exclusive=}" ;; description=*) desc="${l#description=}" ;;
    esac
  done < <(cmd_read "$f")
  for k in effect needs exclusive subcommands flags; do case "$have" in *" $k "*) ;; *) cmd_fail "$rel" "missing required frontmatter key '$k'" ;; esac; done
  eff_rank "$eff"; erank=$?
  [ "$erank" -le 2 ] || cmd_fail "$rel" "effect is not one of read|local-write|outward (got '$eff')"
  case "$excl" in true|false) ;; *) cmd_fail "$rel" "exclusive is not true|false (got '$excl')" ;; esac
  for k in needs subcommands flags; do case "$bad" in *" $k "*) cmd_fail "$rel" "$k is not a one-line [a, b] list" ;; esac; done
  case "$bad" in *" effect_by "*) cmd_fail "$rel" "effect_by is not a one-line {key: class} map" ;; esac
  while IFS= read -r part; do
    [ -f "$ROOT/commands/$part" ] || cmd_fail "$rel" "split part does not exist: $part"
    { cat "$ROOT/commands/$part"; echo; } >> "$tmpd/cmd.body"
  done < "$tmpd/cmd.parts"
  named_scripts "$tmpd/cmd.body" | while IFS= read -r ns; do printf '%s%s%s\n' "${rel%.md}" "$US" "$ns"; done >> "$tmpd/cmd-named.tsv"
  um_s=""; um_f=""
  while IFS= read -r l; do case "$l" in s=*) um_s="${l#s=}" ;; f=*) um_f="${l#f=}" ;; esac; done < <(unmentioned)
  [ -z "$um_s" ] || cmd_fail "$rel" "subcommand is not mentioned in the doc or its split parts: $um_s"
  [ -z "$um_f" ] || cmd_fail "$rel" "flag is not mentioned in the doc or its split parts: $um_f"
  joinf "$tmpd/cmd.needs"; j_needs="$J"; joinf "$tmpd/cmd.subcommands"; j_subs="$J"
  joinf "$tmpd/cmd.flags"; j_flags="$J"; joinf "$tmpd/cmd.effect_by"; j_eby="$J"
  decl="$NL${j_subs//,/$NL}${j_flags//,/$NL}default$NL"
  while IFS='=' read -r k c; do
    case "$decl" in *"$NL$k$NL"*) ;; *) cmd_fail "$rel" "effect_by key is not a declared subcommand, flag or default: $k" ;; esac
    eff_rank "$c"; crank=$?
    [ "$crank" -le 2 ] || cmd_fail "$rel" "effect_by class is not one of the effect classes: $k: $c"
    [ "$crank" -le "$erank" ] || cmd_fail "$rel" "effect_by $k: $c is above the command's effect ($eff)"
  done < "$tmpd/cmd.effect_by"
  printf '%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s\n' "${rel%.md}" "$US" "$desc" "$US" "$eff" "$US" \
    "$j_needs" "$US" "$excl" "$US" "$j_subs" "$US" "$j_flags" "$US" "$j_eby" >> "$tmpd/commands.tsv"
done < <(sorted_glob "$ROOT/commands" '*.md')
# host_limit / host_limits: the HOST LIMITS rule (host_limit_of, the one def) applied to `/<name>`, and to each
# declared subcommand and flag on its own — {token: limit} for every one it pins, {} when none.
jq -R -s --arg us "$US" --argjson hlr "$HOST_LIMIT_RULE" "$HOST_LIMIT_DEF"'
  def csv: split(",") | map(select(length > 0));
  split("\n") | map(select(length > 0) | split($us)
  | {name: .[0], description: (if (.[1] // "") == "" then null else .[1] end),
     effect: .[2], needs: (.[3] | csv | unique), exclusive: (.[4] == "true"),
     subcommands: (.[5] | csv | unique), flags: (.[6] | csv | unique),
     effect_by: (.[7] | csv | map(capture("^(?<key>[^=]+)=(?<value>.*)$")) | if length == 0 then {} else from_entries end)}
  | . + {host_limit: (["/" + .name] | host_limit_of($hlr)),
         host_limits: ([(.subcommands + .flags)[] as $k | ([$k] | host_limit_of($hlr)) as $l
                        | select($l != null) | {key: $k, value: $l}] | from_entries)})
  | sort_by(.name)' \
  "$tmpd/commands.tsv" > "$tmpd/commands.json" || exit 1

# skills[] — frontmatter name, else the directory name.
: > "$tmpd/skills.tsv"
while IFS= read -r rel; do
  d="${rel%/SKILL.md}"
  n="$(fmval "$ROOT/skills/$rel" name)"
  printf '%s%s%s\n' "${n:-$d}" "$US" "$d" >> "$tmpd/skills.tsv"
done < <(sorted_glob "$ROOT/skills" '*/SKILL.md')
jq -R -s --arg us "$US" 'split("\n") | map(select(length > 0) | split($us) | {name: .[0]}) | sort_by(.name)' \
  "$tmpd/skills.tsv" > "$tmpd/skills.json" || exit 1

# ---------------------------------------------------------------------------------------------------
# hooks[] — one entry per hooks.json leaf (.hooks.<Event>[g].hooks[l]).
#   script    first plugin script the command references (scripts/<x>), null when none
#   scripts   every plugin script referenced, in invocation order — matched, with ROOT_VAR the
#             install-root variable below, as `$ROOT_VAR/scripts/<x>`, `${ROOT_VAR}/scripts/<x>` or
#             `"${ROOT_VAR}"/scripts/<x>`
#   blocking  false only for a `type: command` leaf whose command ENDS in `|| true` (a `|| true`
#             earlier in the command does not make the last command's exit status fail-safe)
#   writes    sorted union of the leaf's inline redirect targets and each script's audited writes;
#             ["unknown"] when ANY part is unaudited or unparseable (unknown wins). /dev/null and fd
#             duplications (2>&1) are not writes; `mkdir -p <dir>` is a directory, not a write.
#             FAIL-CLOSED PARSER: the leaf is ["unknown"] whenever the parser meets something it does
#             not model — an install-root-variable mention that is not a parsed script path; a redirect
#             whose target is empty or not a literal path (`&>`, `>|`, `N>` and `>&<word>` are parsed as
#             writes — only `>&<fd number>` / `>&-` is a duplication); `>>&`; a `<>` read-write open; a
#             backtick command substitution (never split into simple commands); a `>(...)` process
#             substitution; or a simple command whose first word is not on the
#             non-writing allowlist below (so tee, cp, mv, rm, touch, sed -i, eval, `bash -c`, … are
#             unknown), or an interpreter not followed by a plugin script path.
#   host_mode what the leaf does with host mode ON: redirects | skips | unaffected | unknown, read
#             from docs/HOOKS.md §"Host mode" (HOST-MODE TABLE below) — never written by hand here.
#   HOST-MODE SPLIT — the one construct read as LESS than its full text. writes[] publishes what a
#             leaf does with host mode OFF (the host-mode behaviour is declared by the top-level
#             host_switch and each leaf's host_mode). A leaf whose command spells its host-mode
#             split inline as EXACTLY
#             `if [ "${HOST_VAR:-}" = "1" ]; then <host>; else <off>; fi` is parsed as if `<off>`
#             stood there alone: under the switch host-mode.sh keeps every hook write out of the
#             working directory (pinned by test-host-mode.sh, not by this static parse). Any other
#             spelling — a different test, no `else`, a nested `fi` — is parsed in full and so fails
#             closed exactly as above.
NONWRITING_CMDS='cat printf echo mkdir date true false : test ['
INTERPRETERS='bash sh python3 python'
ROOT_VAR='CLAUDE_PLUGIN_ROOT'   # the one place the generator names the install-root variable
HOST_VAR='LOOMWRIGHT_HOST_MODE' # the one place the generator names the host-mode switch
HOST_STATE_VAR='LOOMWRIGHT_HOST_STATE_DIR' # the one place it names the host-mode state-dir variable
# host_switch.effect — one sentence; scripts/host-mode.sh's header is the behavioural authority.
HOST_EFFECT="Host mode is on only when env is exactly 1; then no hook writes the session's working tree: gate and redirects-class hook state goes to the state_dir_env directory when it is valid, otherwise gate state goes to a per-user temp root; a skips-class hook never writes, whatever the state dir."

# HOST-MODE TABLE — hooks[].host_mode is parsed from docs/HOOKS.md §"Host mode", the
# `| Script / leaf | Class | Under host mode |` table (that doc owns the classification; editing a row
# there requires a regeneration). Row key: a first cell starting `StopFailure inline leaf` is the
# inline-leaf row; a first cell that is exactly `TaskCompleted` (backticked) is the prompt row; any other
# row is keyed by the FIRST backticked token of its first cell — a script file name or a glob of `*`
# and `?` only, matched against a script's basename (any other character, `[...]` included, is literal;
# an unmatched basename fails safe to unknown). The class is the Class cell's first word.
#   prompt leaf   -> the prompt row's class
#   command leaf  -> every script's class (a basename matching no row, or rows that disagree, is
#                    unknown), plus the inline-leaf row's class for a StopFailure leaf whose only
#                    inline redirects are the failures.log append; combined redirects > skips > unaffected
#   unknown WINS (like writes[]): a script with no row, a command leaf with no script and no inline-leaf
#   match, any other inline redirect, an unmodelled construct (writes[]'s parser), or another leaf type.
# FAIL-CLOSED: with >= 1 hooks.json leaf, a missing doc / section / table, a row with no key, a
# duplicate key, or a class word that is not one of the three exits 1. Zero leaves read no table.
HOOKS_DOC="$ROOT/docs/HOOKS.md"
HOST_TABLE_HEADER='| Script / leaf | Class | Under host mode |'
n_hook_leaves="$(jq '[.hooks[][] | .hooks[]] | length' "$HOOKS" 2>/dev/null)" \
  || { echo "build-capabilities: hooks.json did not parse" >&2; exit 1; }
: > "$tmpd/host-rows.tsv"
if [ "$n_hook_leaves" -gt 0 ]; then
  [ -f "$HOOKS_DOC" ] || { echo "build-capabilities: docs/HOOKS.md is missing — hooks[].host_mode is derived from its §\"Host mode\" table" >&2; exit 1; }
  awk -v hdr="$HOST_TABLE_HEADER" -v us="$US" '
    /^## / { if (tab) exit; sec = ($0 == "## Host mode"); next }
    tab == 1 { if ($0 !~ /^\|[ \t:|-]+$/) { bad = 1; exit } tab = 2; next }
    tab == 2 { if ($0 !~ /^\|/) exit
               split($0, c, "|"); a = c[2]; b = c[3]
               gsub(/^[ \t]+|[ \t]+$/, "", a); gsub(/^[ \t]+|[ \t]+$/, "", b)
               print a us b; next }
    sec && $0 == hdr { tab = 1 }
    END { if (tab != 2 || bad) exit 3 }' "$HOOKS_DOC" > "$tmpd/host-cells.tsv" \
    || { echo "build-capabilities: docs/HOOKS.md has no §\"Host mode\" table headed '$HOST_TABLE_HEADER' — hooks[].host_mode cannot be derived" >&2; exit 1; }
  [ -s "$tmpd/host-cells.tsv" ] || { echo "build-capabilities: docs/HOOKS.md §\"Host mode\" table has no rows" >&2; exit 1; }
  while IFS="$US" read -r cell cls; do
    case "$cell" in
      'StopFailure inline leaf'*) key='@inline' ;;
      '`TaskCompleted`') key='@prompt' ;;
      *) key="$(printf '%s' "$cell" | sed -n 's/^[^`]*`\([^`]*\)`.*$/\1/p')" ;;
    esac
    [ -n "$key" ] || { echo "build-capabilities: docs/HOOKS.md §\"Host mode\" row '$cell' has no backticked key" >&2; exit 1; }
    word="${cls%%[ (]*}"
    case "$word" in redirects|skips|unaffected) ;;
      *) echo "build-capabilities: docs/HOOKS.md §\"Host mode\" row '$cell' has class '$cls' — the first word must be redirects, skips or unaffected" >&2; exit 1 ;;
    esac
    if grep -qxF -- "$key" < <(cut -d "$US" -f1 "$tmpd/host-rows.tsv"); then
      echo "build-capabilities: docs/HOOKS.md §\"Host mode\" has two rows keyed '$key'" >&2; exit 1
    fi
    printf '%s%s%s\n' "$key" "$US" "$word" >> "$tmpd/host-rows.tsv"
  done < "$tmpd/host-cells.tsv"
fi
# rows -> [{key, class, re}]; re is the key as an anchored glob (`*` any run, `?` one char, both
# within a basename; every other non-alphanumeric character literal).
jq -R -s --arg us "$US" 'split("\n") | map(select(length > 0) | split($us)
  | {key: .[0], class: .[1],
     re: ("^" + ([.[0] | explode[] | [.] | implode
                  | if . == "*" then "[^/]*" elif . == "?" then "[^/]" elif test("^[A-Za-z0-9_-]$") then . else "\\" + . end]
                 | join("")) + "$")})' "$tmpd/host-rows.tsv" > "$tmpd/host-rows.json" \
  || { echo "build-capabilities: docs/HOOKS.md §\"Host mode\" table did not parse" >&2; exit 1; }

# Sorted by (event, matcher with null as "", group position, leaf position); `source` records the
# position so an entry can be traced back to hooks.json.
# ---------------------------------------------------------------------------------------------------
jq -S --slurpfile audit "$tmpd/audit.json" --slurpfile hostrows "$tmpd/host-rows.json" \
  --arg nonwriting "$NONWRITING_CMDS" --arg interp "$INTERPRETERS" --arg rv "$ROOT_VAR" --arg hv "$HOST_VAR" '
  ($audit[0]) as $a
  | ($hostrows[0]) as $rows
  | ([$rows[] | select(.key == "@prompt") | .class][0] // "unknown") as $prompt_cls
  | ([$rows[] | select(.key == "@inline") | .class][0] // "unknown") as $inline_cls
  | ("\\$\\{?" + $rv + "\\}?\"?/scripts/([A-Za-z0-9_.-]+)") as $script_re
  | ("if \\[ \"\\$\\{" + $hv + ":-\\}\" = \"1\" \\]; then (?<host>[^\n]*?); else (?<off>[^\n]*?); fi(?=$|[ \\t;|&)])") as $host_split_re
  | ($nonwriting | split(" ")) as $okcmds | ($interp | split(" ")) as $interps
  # simple_cmds: the command text split into simple commands. `$(` opens one, and the operators
  # ; & && || | ( and newline separate them. Only REAL fd duplications (`N>&M`, `>&-`, `N>&M-`, the
  # target ending at a word boundary) are blanked; every other `>&word` is a redirect to a FILE in bash
  # (like `&>`), so it is normalised to `>` along with &> / >| — first, so their `&` / `|` does not split.
  # Leading VAR=value assignments and `!` are dropped. Over-splitting inside a quoted string can only
  # yield an unrecognised first word, i.e. unknown — never a false [].
  | ("[0-9]*>&[ \\t]*([0-9]+-?|-)(?=$|[ \\t;|&)<>\n])") as $fd_dup_re
  | def simple_cmds: gsub($fd_dup_re; " ") | gsub(">&"; ">") | gsub("&>"; ">") | gsub(">\\|"; ">") | gsub("\\$\\("; ";")
      | [splits("&&|\\|\\||[;&|(\n]")]
      | map(sub("^[ \t]+"; "") | sub("^!+[ \t]*"; "")
            | until(test("^[A-Za-z_][A-Za-z0-9_]*=[^ \t]*([ \t]+|$)") | not;
                    sub("^[A-Za-z_][A-Za-z0-9_]*=[^ \t]*[ \t]*"; "")))
      | map(select(length > 0));
    # a simple command is understood iff its first word is a non-writing builtin/utility, or an
    # interpreter whose next word is a plugin script path (whose writes come from the audit).
    def understood: ([splits("[ \t]+")] | map(select(length > 0))) as $w
      | ($w[0] | sub("\\)+$"; "")) as $c
      | if ($okcmds | index([$c])) then true
        elif ($interps | index([$c])) then (($w[1] // "") | test($script_re))
        else false end;
    # script_cls: a basename -> the class of the row(s) it matches; none, or rows that disagree => unknown.
    def script_cls($b): [$rows[] | select(.key | startswith("@") | not) | .re as $re | .class as $c
                         | select($b | test($re)) | $c] | unique
                        | if length == 1 then .[0] else "unknown" end;
  [ .hooks | to_entries[] | .key as $ev | .value | to_entries[] | .key as $g | .value as $grp
      | $grp.hooks | to_entries[] | .key as $l | .value as $h
      | ($h.command // "" | sub($host_split_re; "\(.off)")) as $cmd
      | [ $cmd | scan($script_re) | .[0] ] as $s
      | ([ $cmd | scan($rv) ] | length) as $mentions
      # inline redirects as [operator, target]. `>&` followed by an fd number / `-` is a duplication
      # (not a write); `>&word` writes <word>; `>>&` is a bash syntax error (unmodelled => unknown).
      # The duplications are blanked first, so a redirect written right after one (`2>&1>f`) is still
      # read; a newline ends a target (a multi-line command never glues the next line onto a path).
      | [ $cmd | gsub($fd_dup_re; " ") | scan("(?<![<>&0-9])(?:[0-9]*|&)(>\\||>>?&?)[ \\t]*([^ \\t\\n;|&)<>]*)")
          | select((.[0] | endswith("&") and . != ">>&") and (.[1] | test("^([0-9]+-?|-)$")) | not)
          | if .[0] == ">>&" then "" else .[1] end
          | select(. != "/dev/null" and . != "\"/dev/null\"") ] as $inline
      | ($inline | map(if (length == 0) or test("[$\"\u0027`(){}*?~\\\\]") then "unknown" else . end)) as $iw
      | ($s | map($a[.] // ["unknown"]) | add // []) as $sw
      | (if ($h.type == "command")
           and (($mentions != ($s | length))
                or ($cmd | test("<>|`|>\\("))
                or ([$cmd | simple_cmds[] | understood] | all | not))
         then ["unknown"] else [] end) as $uw
      | (($iw + $sw + $uw) | unique) as $all
      # host_mode — computed from the SAME post-split $s, so the StopFailure leaf host branch (which
      # sources host-mode.sh) is not read; its off-branch failures.log append is the inline-leaf row.
      | ($ev == "StopFailure" and ($inline | length) > 0
         and ($inline | all(endswith("/failures.log") or . == "failures.log"))) as $il
      | (if $h.type == "prompt" then [$prompt_cls]
         elif $h.type == "command" then
           ($s | map(script_cls(.))) as $sc
           | (if ($sc | length) == 0 and ($il | not) then ["unknown"] else $sc end)
             + (if $il then [$inline_cls] elif ($inline | length) > 0 then ["unknown"] else [] end)
             + ($iw | map(select(. == "unknown")))
             + $uw
         else ["unknown"] end) as $hc
      | {event: $ev,
         host_mode: (if ($hc | index("unknown")) then "unknown"
                     elif ($hc | index("redirects")) then "redirects"
                     elif ($hc | index("skips")) then "skips"
                     else "unaffected" end),
         matcher: ($grp.matcher // null),
         type: $h.type,
         source: ("hooks." + $ev + "[" + ($g | tostring) + "].hooks[" + ($l | tostring) + "]"),
         _g: $g, _l: $l,
         script: (if ($s | length) > 0 then ("scripts/" + $s[0]) else null end),
         scripts: ($s | map("scripts/" + .)),
         blocking: ($h.type == "command" and ($cmd | test("\\|\\|[ \\t]*true[ \\t]*$") | not)),
         writes: (if ($all | index("unknown")) then ["unknown"] else $all end)} ]
  | sort_by(.event, (.matcher // ""), ._g, ._l) | map(del(._g, ._l))' "$HOOKS" > "$tmpd/hooks.json" \
  || { echo "build-capabilities: hooks.json did not parse" >&2; exit 1; }

# ---------------------------------------------------------------------------------------------------
# COCKPIT — reports / actions / signals, the sections Loomwright Studio's Backlog, Cleanup and Insights
# tabs read (docs/CAPABILITIES_CONTRACT.md §"Cockpit"). ONE source, docs/cockpit.json, checked here and
# published minus its source-only keys (`check` on a report, `command` on an action). Fail-CLOSED: any
# inconsistency exits 1 with ONE `build-capabilities: docs/cockpit.json: <where>: <reason>` line. The
# checks are of FORM and cross-reference (a script exists, an action is no stronger than its command, a
# signal names a declared report and a declared target, a resolve flag is declared) plus the host-surface
# rules: allowlisted token, script-path and action-argv shapes, and the ONE pin rule (host_limit_of, prefixed
# from HOST_LIMIT_DEF) applied to every action, report and signal; whether each report
# really prints what its `check` says is test-cockpit-reports.sh's job, which runs every one.
# ---------------------------------------------------------------------------------------------------
COCKPIT="$ROOT/docs/cockpit.json"
[ -f "$COCKPIT" ] || { echo "build-capabilities: required source missing: docs/cockpit.json" >&2; exit 1; }
jq -e 'type == "object"' "$COCKPIT" >/dev/null 2>&1 || { echo "build-capabilities: docs/cockpit.json: not a JSON object" >&2; exit 1; }
# Which scripts exist, as plugin-relative paths: the jq program below cannot stat. EXACT CASE: each segment must be
# a directory entry byte-for-byte (`ls -a` output compared with grep -Fx), never `[ -f "$ROOT/$s" ]` alone, which
# is true for a case variant (`scripts/Run-Lock.sh`) on a case-insensitive filesystem (macOS) and false on Linux.
exact_case_file() {  # exact_case_file <plugin-relative path> — 0 when every segment exists in exactly this case
  local rest="$1" dir="$ROOT" seg
  while [ -n "$rest" ]; do
    case "$rest" in */*) seg="${rest%%/*}"; rest="${rest#*/}" ;; *) seg="$rest"; rest="" ;; esac
    [ -n "$seg" ] || return 1
    # Never `ls | grep -q` under pipefail: grep's first-match exit EPIPEs ls and the pipeline reads a present file as absent.
    grep -Fxq -- "$seg" < <(ls -1a "$dir/" 2>/dev/null) || return 1   # trailing /: follow a symlinked dir (bump's shadow root)
    dir="$dir/$seg"
  done
  [ -f "$dir" ]
}
jq -r '[(.reports // [])[]?, (.actions // [])[]?] | map(.script? | select(type == "string")) | unique[]' "$COCKPIT" 2>/dev/null \
  | while IFS= read -r s; do
      case "$s" in /*|'') continue ;; esac
      case "/$s/" in */../*) continue ;; esac
      exact_case_file "$s" && printf '%s\n' "$s"
    done | jq -R . | jq -s . > "$tmpd/cockpit-scripts.json"
ck_err="$(jq -r --argjson hlr "$HOST_LIMIT_RULE" --slurpfile commands "$tmpd/commands.json" --slurpfile have "$tmpd/cockpit-scripts.json" "$HOST_LIMIT_DEF"'
  def ptr: type == "string" and test("^(/([^~/]|~[01])*)*$");
  def strs: type == "array" and all(type == "string");
  # isin(LIST): exact membership. Never `LIST | index($x)`: with an array $x that is a subsequence search,
  # so ["json"] would pass as "json".
  def isin($l): . as $x | any($l[]; . == $x);
  def str: type == "string" and length > 0;
  def oneline: type == "string" and (explode | all(. >= 32 and . != 127));
  def eff_rank: {"read": 0, "local-write": 1, "outward": 2}[.];
  # Token allowlists, anchored \A…\z (never ^…$, which a trailing newline passes). A plain word holds no space,
  # tab, comma, =, quote, slash, backslash, newline or control character; a placeholder is <lower_word>.
  def plainword: type == "string" and test("\\A-{0,2}[A-Za-z0-9][A-Za-z0-9_.-]*\\z");
  def placeholder: type == "string" and test("\\A<[a-z][a-z0-9_]*>\\z");
  # Every runnable token with where it sits and whether a placeholder may stand there (action args only).
  def tok_sites:
    ( (.reports | to_entries[] | select((.value | type) == "object" and (.value.args | strs))
       | ({w: "reports[\(.key)]: needs_input", t: ((.value.needs_input // []) | if strs then .[] else empty end), ph: false},
          {w: "reports[\(.key)]: args", t: .value.args[], ph: ((.value.needs_input // []) | strs and length > 0)})),
      (.actions | to_entries[] | select((.value | type) == "object" and (.value.args | strs) and (.value.needs_input | strs))
       | ({w: "actions[\(.key)]: needs_input", t: .value.needs_input[], ph: false}, {w: "actions[\(.key)]: args", t: .value.args[], ph: true})),
      (.signals | to_entries[] | select((.value | type) == "object" and (.value.resolve | type) == "object" and (.value.resolve.args | strs))
       | {w: "signals[\(.key)]: resolve.args", t: .value.resolve.args[], ph: false}) );
  def keys_ok($where; $req; $opt):
    ( [$req[] as $k | select(has($k) | not) | "\($where): missing required key \($k)"]
    + [keys[] as $k | select($k | isin($req + $opt) | not) | "\($where): unknown key \($k)"] );
  def script_ok($where):
    if (.script | type) != "string" or (.script | length) == 0 then ["\($where): script must be a string"]
    elif (.script | startswith("/")) or (.script | split("/") | any(. == "..")) or (.script | explode | any(. < 32 or . == 127))
      then ["\($where): script must be plugin-relative (no leading /, no .. segment, no control character)"]
    elif (.script | test("\\Ascripts/([a-z0-9][a-z0-9_-]*/)*[a-z0-9][a-z0-9_-]*\\.(sh|py)\\z") | not) then ["\($where): script must be scripts/ plus lowercase plain segments: \(.script)"]
    elif (.script | isin($have[0]) | not) then ["\($where): script does not exist: \(.script)"]
    else [] end;
  def dup($what; $key): [group_by(.[$key])[] | select(length > 1) | "\($what): duplicate \($key) \(.[0][$key])"];
  ($commands[0] | map({key: .name, value: .}) | from_entries) as $cmds
  | . as $src
  | if ([.reports, .actions, .signals] | all(type == "array") | not)
      then ["top level: reports, actions and signals must each be an array"]
    else
      ([.reports[] | objects | .name | select(str)]) as $rn | ([.actions[] | objects | .name | select(str)]) as $an
      | [ (keys[] as $k | select($k | isin(["_about", "reports", "actions", "signals", "commands", "approvals"]) | not) | "top level: unknown key \($k)") ]
      # reports
      + [ .reports | to_entries[] | .key as $i | .value as $r | "reports[\($i)]" as $w
          | if ($r | type) != "object" then "\($w): not an object" else
            ( ($r | keys_ok($w; ["name", "script", "args", "schema_version", "host_mode_safe", "scope", "check"]; ["typical_seconds", "needs_input"]))
            + (if ($r.name | type) == "string" and ($r.name | length) > 0 then [] else ["\($w): name must be a non-empty string"] end)
            + ($r | script_ok($w))
            + (if ($r.args | strs) then [] else ["\($w): args must be an array of strings"] end)
            + (if $r.schema_version == null or (($r.schema_version | type) == "number" and $r.schema_version >= 0 and ($r.schema_version | floor) == $r.schema_version) then [] else ["\($w): schema_version must be a non-negative integer or null"] end)
            + (if ($r | has("typical_seconds") | not) or $r.typical_seconds == null or (($r.typical_seconds | type) == "number" and $r.typical_seconds >= 0 and ($r.typical_seconds | floor) == $r.typical_seconds) then [] else ["\($w): typical_seconds must be a non-negative integer or null"] end)
            + (if $r.host_mode_safe | isin([true, false, "unknown"]) then [] else ["\($w): host_mode_safe must be true, false or \"unknown\""] end)
            + (if $r.scope == null or ($r.scope | isin(["checkout", "machine"])) then [] else ["\($w): scope must be checkout, machine or null"] end)
            + (if ($r.check | type) != "object" then ["\($w): check must be an object"] else
                ( (if $r.check.format | isin(["json", "jsonl"]) then [] else ["\($w): check.format must be json or jsonl"] end)
                + (if ($r.check.fields | type) != "object" then ["\($w): check.fields must be an object"] else
                    [ $r.check.fields | to_entries[]
                      | (if (.key | ptr) and .key != "" then empty else "\($w): check.fields key is not a JSON pointer: \(.key)" end),
                        (if (.value | type) == "string" and (.value | split("|") | length > 0 and all(isin(["number", "string", "boolean", "array", "object", "null"])))
                         then empty else "\($w): check.fields type must be number|string|boolean|array|object|null (a|b = either): \(.key)" end) ] end) ) end)
            + (if ($r.check | type) == "object" then [ $r.check | keys[] | select(isin(["format", "fields"]) | not) | "\($w): check: unknown key \(.)" ] else [] end)
            # needs_input (optional): the values a host fills in before it runs the report, the same placeholder rule as for an
            # action (each <name> in needs_input and used; never <ids>, a report picks no rows), at args[1] or after a --flag.
            + (if ($r | has("needs_input") | not) then []
               elif ($r.needs_input | strs | not) or ($r.needs_input | length) == 0 then ["\($w): needs_input must be a non-empty array of strings when present"]
               elif ($r.args | strs | not) then []
               else
                 ( [$r.args[] | select(test("^<[^<>]+>$")) | .[1:-1]] as $ph
                 | [ $ph[] | select(. as $p | $r.needs_input | index($p) | not) | "\($w): placeholder <\(.)> is not in needs_input" ]
                 + [ $r.needs_input[] | select(. as $n | $ph | index($n) | not) | "\($w): needs_input \(.) is not used in args" ]
                 + (if ($ph | index("ids")) then ["\($w): a report takes no <ids> (it picks no rows)"] else [] end)
                 + (if ($r.args | length) == 0 or ($r.args[0] | startswith("<")) then ["\($w): args[0] must be a literal word when the report takes input"] else [] end)
                 + [ range(1; $r.args | length) as $k | select(($r.args[$k] | placeholder) and $k != 1 and ($r.args[$k - 1] | startswith("--") | not)) | "\($w): a placeholder must sit at args[1] or follow a value-taking flag: \($r.args[$k])" ] )
               end)
            # A report only reads: its whole invocation carries no host limit, and it never passes --confirm.
            + (if ($r.script | type) == "string" and ($r.args | strs) then (([$r.script] + $r.args | host_limit_of($hlr)) as $l | if $l != null then ["\($w): report invocation carries a host limit (\($l))"] else [] end) else [] end)
            + (if ($r.args | strs) and any($r.args[]; . == "--confirm" or startswith("--confirm=")) then ["\($w): report passes --confirm"] else [] end)
            )[] end ]
      + ([.reports[] | select(type == "object")] | dup("reports"; "name"))
      # actions
      + [ .actions | to_entries[] | .key as $i | .value as $a | "actions[\($i)]" as $w
          | if ($a | type) != "object" then "\($w): not an object" else
            ( ($a | keys_ok($w; ["name", "command", "report", "script", "args", "effect", "manual_only", "never_from_host", "needs_input", "refuses"]; ["owner_tap_only"]))
            + (if ($a.name | type) == "string" and ($a.name | length) > 0 then [] else ["\($w): name must be a non-empty string"] end)
            + ($a | script_ok($w))
            + (if $a.report == null or ($a.report | isin($rn)) then [] else ["\($w): report is not a declared report: \($a.report)"] end)
            + (if $a.effect | isin(["read", "local-write", "outward"]) then [] else ["\($w): effect must be read, local-write or outward"] end)
            + (if ($a.command | str | not) or $cmds[$a.command] == null then ["\($w): command is not a declared command: \($a.command)"]
               elif ($a.effect | isin(["read", "local-write", "outward"])) and (($a.effect | eff_rank) > ($cmds[$a.command].effect | eff_rank))
                 then ["\($w): effect is above its command'"'"'s effect (\($a.effect) > \($a.command): \($cmds[$a.command].effect))"]
               else [] end)
            + (if ($a.manual_only | type) == "boolean" and ($a.never_from_host | type) == "boolean" then [] else ["\($w): manual_only and never_from_host must be booleans"] end)
            + (if $a.refuses == null or ($a.refuses | oneline) then [] else ["\($w): refuses must be one line of text or null"] end)
            + (if ($a.args | strs) and ($a.needs_input | strs) then
                ( [$a.args[] | select(test("^<[^<>]+>$")) | .[1:-1]] as $ph
                | [ $ph[] | select(. != "ids") | select(. as $p | $a.needs_input | index($p) | not) | "\($w): placeholder <\(.)> is not in needs_input" ]
                + [ $a.needs_input[] | select(. as $n | $ph | index($n) | not) | "\($w): needs_input \(.) is not used in args" ]
                + (if ($ph | index("ids")) and $a.report == null then ["\($w): <ids> needs a report (the rows it picks from)"] else [] end)
                + (if $a.report != null and (any($a.args[]; . == "<ids>") | not) then ["\($w): a report is declared but args has no <ids>"] else [] end)
                # argv shape: args[0] is the literal subcommand (a case label of the script: the shell loop below); a
                # free-text placeholder (any but <ids>) sits at index 1 (the one positional slot) or right after a --flag.
                + (if ($a.args | length) == 0 or ($a.args[0] | startswith("<") or startswith("-")) then ["\($w): args[0] must be a literal subcommand word"] else [] end)
                + [ range(1; $a.args | length) as $k | select(($a.args[$k] | placeholder) and $a.args[$k] != "<ids>" and $k != 1 and ($a.args[$k - 1] | startswith("--") | not)) | "\($w): free-text placeholder must follow a value-taking flag: \($a.args[$k])" ]
                # the ONE pin rule (host_limit_of) over the whole invocation: an action may be stricter, never weaker
                + (if ($a.script | type) == "string" then (([$a.script] + $a.args | host_limit_of($hlr)) as $l | if ($l == "never_from_host" and $a.never_from_host != true) or ($l == "manual_only" and $a.manual_only != true) then ["\($w): action is weaker than the host-limit rule (\($l))"] else [] end) else [] end)
                )
               else ["\($w): args and needs_input must be arrays of strings"] end)
            # owner_tap_only (optional, only ever true) lifts never_from_host for one press of the owner alone, so a host that
            # does not know the key still never runs the action by itself.
            + (if ($a | has("owner_tap_only") | not) or ($a.owner_tap_only == true and $a.never_from_host == true) then [] else ["\($w): owner_tap_only must be true and requires never_from_host"] end)
            + (if $a.never_from_host == true and $a.manual_only != true then ["\($w): never_from_host requires manual_only"] else [] end)
            + (if $a.effect == "outward" and $a.manual_only != true then ["\($w): effect outward requires manual_only"] else [] end)
            + (if ($a | has("refuses")) and $a.refuses == null and $a.manual_only != true then ["\($w): refuses null requires manual_only"] else [] end)
            )[] end ]
      + ([.actions[] | select(type == "object")] | dup("actions"; "name"))
      # signals
      + [ .signals | to_entries[] | .key as $i | .value as $s | "signals[\($i)]" as $w
          | if ($s | type) != "object" then "\($w): not an object" else
            ( ($s | keys_ok($w; ["id", "report", "field", "op", "value", "severity", "resolve", "explain"]; []))
            + (if ($s.id | type) == "string" and ($s.id | length) > 0 then [] else ["\($w): id must be a non-empty string"] end)
            + (if $s.report | isin($rn) then [] else ["\($w): report is not a declared report: \($s.report)"] end)
            + (if $s.field | ptr then [] else ["\($w): field is not a JSON pointer: \($s.field)"] end)
            + (if $s.op | isin(["eq", "ne", "gt", "gte", "lt", "lte", "empty", "non_empty"]) | not then ["\($w): op must be one of eq ne gt gte lt lte empty non_empty"]
               elif ($s.op | isin(["gt", "gte", "lt", "lte"])) and (($s.value | type) != "number") then ["\($w): value must be a number for \($s.op)"]
               elif ($s.op | isin(["empty", "non_empty"])) and $s.value != null then ["\($w): value must be null for \($s.op)"]
               elif ($s.op | isin(["eq", "ne"])) and ($s.value | type | isin(["string", "number", "boolean"]) | not) then ["\($w): value must be a string, number or boolean for \($s.op)"]
               else [] end)
            + (if $s.severity | isin(["info", "attention", "blocked"]) then [] else ["\($w): severity must be info, attention or blocked"] end)
            + (if $s.explain == null or ($s.explain | oneline) then [] else ["\($w): explain must be one line of text or null"] end)
            + (if ($s.resolve | type) != "object" then ["\($w): resolve must be an object"]
               elif (($s.resolve | has("action")) == ($s.resolve | has("command"))) then ["\($w): resolve must name exactly one of action or command"]
               elif (($s.resolve | keys) - ["action", "command", "args"]) | length > 0 then ["\($w): resolve: unknown key \((($s.resolve | keys) - ["action", "command", "args"])[0])"]
               elif ($s.resolve | has("args")) and (($s.resolve.args | strs) | not) then ["\($w): resolve.args must be an array of strings"]
               elif ($s.resolve | has("action")) and ($s.resolve.action | isin($an) | not) then ["\($w): resolve.action is not a declared action: \($s.resolve.action)"]
               # A signal is offered as a one-click fix: it never resolves to an owner-only target (an action, a
               # command or a flag the ONE pin rule limits). Command facts: the generated commands.json.
               elif ($s.resolve | has("action")) and any($src.actions[] | objects; .name == $s.resolve.action and (.manual_only == true or .never_from_host == true)) then ["\($w): signal resolves to a manual_only or never_from_host action"]
               elif ($s.resolve | has("action")) then []
               elif ($s.resolve.command | str | not) or $cmds[$s.resolve.command] == null then ["\($w): resolve.command is not a declared command: \($s.resolve.command)"]
               else [ ($s.resolve.args // [])[] | select(startswith("-")) | select(isin($cmds[$s.resolve.command].flags) | not)
                      | "\($w): resolve arg \(.) is not a declared flag of \($s.resolve.command)" ]
                 + (if $cmds[$s.resolve.command].exclusive == true then ["\($w): signal resolves to an exclusive command"] else [] end)
                 + (if $cmds[$s.resolve.command].exclusive != true and $cmds[$s.resolve.command].host_limit != null then ["\($w): signal resolves to a host-limited command"] else [] end)
                 + (if $cmds[$s.resolve.command].exclusive != true and $cmds[$s.resolve.command].host_limit == null and any(($s.resolve.args // [])[]; . as $t | ($cmds[$s.resolve.command].host_limits | has($t)) or (([$t] | host_limit_of($hlr)) != null)) then ["\($w): signal passes a host-limited flag"] else [] end)
               end)
            )[] end ]
      + ([.signals[] | select(type == "object")] | dup("signals"; "id"))
      # every runnable token: a plain word, or exactly a placeholder where one may stand (action args)
      + [ $src | tok_sites | select((.t | plainword) or (.ph and (.t | placeholder)) | not) | "\(.w): token is not a plain word or placeholder: \(.t | tojson)" ]
    end
  | .[0] // empty' "$COCKPIT" 2>&1)" || { echo "build-capabilities: docs/cockpit.json: could not be read: $(printf '%s' "$ck_err" | head -1)" >&2; exit 1; }
if [ -n "$ck_err" ]; then echo "build-capabilities: docs/cockpit.json: $ck_err" >&2; exit 1; fi
# COCKPIT — action argv against the script's text (jq cannot read a file): args[0] is a `case` label of the script (the
# approvals `except` idiom below), and each --flag right before a free-text placeholder appears in the script as a
# WHOLE token (never a substring: `--own` is not in a script that has only `--owner`). Both read text, so a word in
# a comment satisfies them (docs/CAPABILITIES_CONTRACT.md §"Cockpit" honest limit). The loop is a function and its
# regexes variables, never inline in $(...): bash 3.2 (/bin/bash on macOS) mis-parses a `(` in a pattern there.
ck_argv_check() {  # stdin: "<i>US<script>USlabel|flagUS<word>" records; prints the first refusal, if any
  local i s kind v f v_re
  local label_pre='(^|[[:space:](|])' label_post='[|)]' edge='[^A-Za-z0-9_-]'
  while IFS="$US" read -r i s kind v; do
    f="$ROOT/$s"; v_re="$(printf '%s' "$v" | sed 's/[.]/[.]/g')"   # tokens are plain words: `.` is the only metachar
    if [ "$kind" = label ]; then
      grep -qE -- "${label_pre}${v_re}${label_post}" "$f" 2>/dev/null || { echo "actions[$i]: args[0] is not a case label of the script: $v"; return 0; }
    else
      grep -qE -- "(^|${edge})${v_re}(${edge}|\$)" "$f" 2>/dev/null || { echo "actions[$i]: flag before a placeholder does not appear in the script: $v"; return 0; }
    fi
  done
}
ck_err="$(jq -r --arg us "$US" '.actions | to_entries[] | .key as $i | .value as $a
  | "\($i)\($us)\($a.script)\($us)label\($us)\($a.args[0])",
    (range(1; $a.args | length) as $k | select(($a.args[$k] | test("\\A<[a-z][a-z0-9_]*>\\z")) and $a.args[$k] != "<ids>" and ($a.args[$k - 1] | startswith("--")))
     | "\($i)\($us)\($a.script)\($us)flag\($us)\($a.args[$k - 1])")' "$COCKPIT" \
  | ck_argv_check)" || { echo "build-capabilities: docs/cockpit.json: could not be read: action argv check failed" >&2; exit 1; }
if [ -n "$ck_err" ]; then echo "build-capabilities: docs/cockpit.json: $ck_err" >&2; exit 1; fi
# COCKPIT — commands: per command, the plugin scripts its session runs (`runs`, published as commands[].scripts),
# the ones its text only names (`mentions`, source-only), the steps of a run script that need the owner's
# and for a module-taking command the scripts of each module (published as commands[].scripts_by).
# Fail-CLOSED, keyed to what the command's text names (named_scripts over the doc and its split parts): a
# named script declared in neither list, a declared script the text does not name, or a command with no entry.
jq -R -s --arg us "$US" 'split("\n") | map(select(length > 0) | split($us)) | group_by(.[0])
  | map({key: .[0][0], value: map(.[1])}) | from_entries' "$tmpd/cmd-named.tsv" > "$tmpd/cmd-named.json" \
  || { echo "build-capabilities: could not collect the scripts commands name" >&2; exit 1; }
# A run entry's `via`: the plugin-relative doc the command follows that tells the session to run the script — a
# protocol (docs/PROVIDER_ROUTING.md's routed-seat steps) or a command doc it runs inline (/autonomous runs
# commands/launch-pad.md and commands/supervisor.md). Checked: the doc is a .md file under commands/, docs/ or
# skills/ that exists and names the script. That the command
# follows the doc is a hand reading. What each via doc names:
jq -r '[(.commands // {})[]?.runs[]?.via? | select(type == "string")] | unique[]' "$COCKPIT" 2>/dev/null \
  | while IFS= read -r v; do
      case "/$v/" in */../*|//*) continue ;; esac
      case "$v" in commands/*.md|docs/*.md|skills/*.md) ;; *) continue ;; esac
      [ -f "$ROOT/$v" ] || continue
      named_scripts "$ROOT/$v" | while IFS= read -r ns; do printf '%s%s%s\n' "$v" "$US" "$ns"; done
      printf '%s%s\n' "$v" "$US"
    done > "$tmpd/via.tsv"
jq -R -s --arg us "$US" 'split("\n") | map(select(length > 0) | split($us)) | group_by(.[0])
  | map({key: .[0][0], value: map(.[1] // "" | select(length > 0))}) | from_entries' "$tmpd/via.tsv" > "$tmpd/via.json" || exit 1
cmd_err="$(jq -r --slurpfile commands "$tmpd/commands.json" --slurpfile named "$tmpd/cmd-named.json" \
  --slurpfile via "$tmpd/via.json" '
  def isin($l): . as $x | any($l[]; . == $x);
  def strs: type == "array" and all(type == "string");
  ($commands[0] | map({key: .name, value: .}) | from_entries) as $cmds
  | ($named[0]) as $nm
  | if (.commands | type) != "object" then ["commands: must be an object keyed by command name"] else
    (.commands) as $dc
    | [ ($cmds | keys[] | select(. as $c | $dc | has($c) | not) | "commands.\(.): missing (every command declares runs and mentions)"),
        ($dc | keys[] | select(isin($cmds | keys) | not) | "commands.\(.): not a command"),
        ($dc | to_entries[] | select(.key | isin($cmds | keys)) | .key as $c | .value as $e | "commands.\($c)" as $w
         | if ($e | type) != "object" then "\($w): not an object" else
           ( ([$e | keys[] | select(isin(["runs", "mentions", "modules"]) | not) | "\($w): unknown key \(.)"])
           + (if ($e.runs | type) != "array" or ($e.runs | all(type == "object" and (.script | type) == "string") | not)
                then ["\($w): runs must be an array of {script, via?} objects"] else [] end)
           + (if ($e.mentions | strs) | not then ["\($w): mentions must be an array of script names"] else [] end)
           )[] end ) ]
    | if length > 0 then . else
      [ $dc | to_entries[] | .key as $c | .value as $e | "commands.\($c)" as $w
        | ([$e.runs[].script]) as $rs | ($e.mentions) as $ms | ($nm[$c] // []) as $n
        | ( [ $e.runs[] | keys[] | select(isin(["script", "via"]) | not) | "\($w): runs entry: unknown key \(.)" ]
          + [ $e.runs[] | select(has("via")) | .script as $s | .via as $v
              | if ($v | type) != "string" or ($via[0] | has($v) | not) then "\($w): runs \($s): via is not a doc under commands/, docs/ or skills/ that exists: \($v)"
                elif ($s | isin($via[0][$v]) | not) then "\($w): runs \($s): the via doc \($v) does not name it"
                else empty end ]
          + [ ($rs + $ms) | group_by(.)[] | select(length > 1) | "\($w): script declared twice: \(.[0])" ]
          + [ $n[] | select(isin($rs + $ms) | not) | "\($w): its text names scripts/\(.) but declares it in neither runs nor mentions" ]
          + [ ([$e.runs[] | select(has("via") | not) | .script] + $ms)[] | select(isin($n) | not) | "\($w): declares \(.) but its text does not name it" ]
          + (if ($e | has("modules") | not) then [] else
              ($cmds[$c].subcommands) as $subs
              | if ($e.modules | type) != "object" then ["\($w): modules must be an object"]
                else ( [ $e.modules | keys[] | select(isin($subs) | not) | "\($w): module \(.) is not a declared subcommand" ]
                     + [ $subs[] | select(. as $m | $e.modules | has($m) | not) | "\($w): module \(.) is missing (declare [] when it runs none)" ]
                     + [ $e.modules | to_entries[] | .key as $m
                         | if (.value | strs) | not then "\($w): module \($m): must be an array of script names"
                           else (.value[] | select(isin($rs) | not) | "\($w): module \($m): \(.) is not in runs") end ] ) end end) )[] ]
      end
  end | .[0] // empty' "$COCKPIT" 2>&1)" || { echo "build-capabilities: docs/cockpit.json: could not be read: $(printf '%s' "$cmd_err" | head -1)" >&2; exit 1; }
if [ -n "$cmd_err" ]; then echo "build-capabilities: docs/cockpit.json: $cmd_err" >&2; exit 1; fi
# COCKPIT — approvals: {script: {why, except?}}, one entry per run script that can reach outside the machine or
# the owner's settings. Declared per SCRIPT, never per command, because the host admits a whole script: every
# command that runs the script publishes the same steps. Every call needs the owner's approval except one whose
# FIRST argument is in `except` (read-only entry points, e.g. janitor-report.sh's report). Fail-CLOSED: the key is
# a script some command runs; why is a non-empty, duplicate-free list of the four reasons; each except value is a
# word or flag the script has as a `case` label (a typo cannot publish an exemption that matches nothing), and a
# flag (`-x`/`--x`) is allowed only when the script's top level dispatches on its first argument
# (`case "${1:-}" in` / `case "$1" in` at column 0) — a script that reads flags in any order could see the
# dangerous flag after an exempt one.
ap_err="$(jq -r '
  def isin($l): . as $x | any($l[]; . == $x);
  ([.commands[]?.runs[]?.script?] | unique) as $rs
  | if (.approvals | type) != "object" then ["approvals: must be an object keyed by script"] else
    [ .approvals | to_entries[] | .key as $s | .value as $a | "approvals.\($s)" as $w
      | if ($s | isin($rs) | not) then "\($w): not a script any command runs"
        elif ($a | type) != "object" then "\($w): must be {why, except?}"
        elif (($a | keys) - ["why", "except"] | length) > 0 then "\($w): unknown key \((($a | keys) - ["why", "except"])[0])"
        elif ($a.why | type) != "array" or ($a.why | length) == 0
             or ($a.why | all(isin(["user_settings", "memory_branch", "egress", "file_borne_commands"])) | not)
          then "\($w): why must be a non-empty array of user_settings, memory_branch, egress or file_borne_commands"
        elif ($a.why | length) != ($a.why | unique | length) then "\($w): why lists a reason twice"
        elif ($a | has("except")) and (($a.except | type) != "array" or ($a.except | length) == 0
             or ($a.except | all(type == "string" and test("^(--?)?[A-Za-z0-9][A-Za-z0-9_-]*$")) | not))
          then "\($w): except must be a non-empty array of words or flags"
        elif ($a | has("except")) and ($a.except | length) != ($a.except | unique | length) then "\($w): except lists a value twice"
        else empty end ] end
  | .[0] // empty' "$COCKPIT" 2>&1)" || { echo "build-capabilities: docs/cockpit.json: could not be read: $(printf '%s' "$ap_err" | head -1)" >&2; exit 1; }
if [ -z "$ap_err" ]; then
  ap_err="$(jq -r --arg us "$US" '.approvals | to_entries[] | .key as $s | (.value.except // [])[] | "\($s)\($us)\(.)"' "$COCKPIT" \
    | while IFS="$US" read -r s v; do
        f="$ROOT/scripts/$s"
        if ! grep -qE "(^|[[:space:](|])${v}[|)]" "$f" 2>/dev/null; then
          echo "approvals.$s: except $v is not a case label of scripts/$s"; break
        fi
        case "$v" in -*)
          grep -qE '^case "\$(\{1:-\}|1)" in' "$f" \
            || { echo "approvals.$s: except $v is a flag, allowed only for a script whose top level dispatches on its first argument"; break; } ;;
        esac
      done)"
fi
if [ -n "$ap_err" ]; then echo "build-capabilities: docs/cockpit.json: $ap_err" >&2; exit 1; fi
# Published on each commands[] entry, in the shape Studio's command policy reads:
#   scripts         the run scripts no module claims (every start may run them), plugin-relative, sorted
#   scripts_by      {module: [scripts]} for a module-taking command, keyed like effect_by; a start naming a module
#                   runs scripts + scripts_by[module], one naming none (the dashboard) may run all of them; {} otherwise
#   approval_steps  [{script, why, except?}], one per (run script, reason) from approvals: a call of script needs
#                   the owner's approval unless its first argument is in except. Sorted by script, then why.
jq --slurpfile src "$COCKPIT" '
  ($src[0].commands) as $dc | ($src[0].approvals) as $ap
  | map(. as $cmd | $dc[$cmd.name] as $e
    | ([($e.modules // {})[][]] | unique) as $claimed
    | . + {scripts: ([$e.runs[].script | select(. as $x | $claimed | index([$x]) | not)] | map("scripts/" + .) | sort),
           scripts_by: (($e.modules // {}) | map_values(map("scripts/" + .) | sort)),
           approval_steps: ([$e.runs[].script as $x | ($ap[$x] // empty) as $a | $a.why[]
                             | {script: ("scripts/" + $x), why: .} + (if $a | has("except") then {except: $a.except} else {} end)]
                            | sort_by(.script, .why))})' \
  "$tmpd/commands.json" > "$tmpd/commands.cockpit.json" && mv "$tmpd/commands.cockpit.json" "$tmpd/commands.json" \
  || { echo "build-capabilities: docs/cockpit.json: commands could not be published" >&2; exit 1; }

# Published: in the source's order (display order), each signal's resolve with its args defaulted to [].
jq '{reports: [.reports[] | del(.check)],
     actions: [.actions[] | del(.command)],
     signals: [.signals[] | .resolve.args = (.resolve.args // [])]}' "$COCKPIT" > "$tmpd/cockpit.json" \
  || { echo "build-capabilities: docs/cockpit.json: could not be published" >&2; exit 1; }

jq -n -S \
  --argjson v "$CONTRACT_SCHEMA_VERSION" --arg pn "$PLUGIN_NAME" --arg pv "$PLUGIN_VERSION" \
  --slurpfile agents "$tmpd/agents.json" --slurpfile commands "$tmpd/commands.json" \
  --slurpfile skills "$tmpd/skills.json" --slurpfile schemas "$tmpd/schemas.json" \
  --slurpfile hooks "$tmpd/hooks.json" --slurpfile cockpit "$tmpd/cockpit.json" \
  --arg hsenv "$HOST_VAR" --arg hssd "$HOST_STATE_VAR" --arg hseff "$HOST_EFFECT" '
  {contract_schema_version: $v,
   generated_by: "loomwright/scripts/build-capabilities.sh",
   plugin_name: $pn,
   plugin_version: $pv,
   agents: $agents[0], commands: $commands[0], skills: $skills[0],
   result_schemas: $schemas[0], hooks: $hooks[0],
   reports: $cockpit[0].reports, actions: $cockpit[0].actions, signals: $cockpit[0].signals,
   host_switch: {env: $hsenv, state_dir_env: $hssd, effect: $hseff}}' > "$tmpd/capabilities.json" || { echo "build-capabilities: assembly failed" >&2; exit 1; }

if [ "$CHECK" -eq 1 ]; then
  # Compare-only: the target is --out FILE when given, else <plugin-root>/capabilities.json.
  target="${OUT:-$ROOT/capabilities.json}"
  if [ -f "$target" ] && cmp -s "$tmpd/capabilities.json" "$target"; then
    exit 0
  fi
  if [ -n "$OUT" ]; then
    echo "$OUT is stale — run: bash loomwright/scripts/build-capabilities.sh --out $OUT" >&2
  else
    echo "capabilities.json is stale — run: bash loomwright/scripts/build-capabilities.sh and commit" >&2
  fi
  exit 1
fi
dest="${OUT:-$ROOT/capabilities.json}"
cp "$tmpd/capabilities.json" "$dest" || { echo "build-capabilities: could not write $dest" >&2; exit 1; }
exit 0
