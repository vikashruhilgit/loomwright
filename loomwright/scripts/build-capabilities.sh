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
#   (default)   write <plugin-root>/capabilities.json
#   --out FILE  write FILE instead (the self-test uses it to build a mutant without touching a tree)
#   --check     regenerate to a temp file and compare byte-for-byte with <plugin-root>/capabilities.json
#               (or with FILE when --out FILE is also given — the flags compose); exit 1 with ONE line
#               when they differ (the CI / ci-local staleness gate). --check NEVER writes any file.
#   --root DIR  the plugin root to read (default: this script's parent dir) — lets the test run on a
#               fixture copy of the plugin tree
# exit: 0 ok · 1 stale (--check) or a fail-CLOSED source inconsistency · 2 usage
#
# DETERMINISM: every list is sorted (jq sort / sort_by, codepoint order, locale-independent), keys are
# sorted (jq -S), there are no timestamps, and no path in the output is absolute or depends on --root.
# hooks[].scripts[] is the one list kept in INVOCATION order, because order is its meaning.
#
# Bash 3.2 / BSD-safe: no GNU-only flags, no `stat`/`date`, `env LC_ALL=C sort` for file order.
set -uo pipefail

ROOT=""; OUT=""; CHECK=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || { echo "build-capabilities: --root needs a directory" >&2; exit 2; }; ROOT="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || { echo "build-capabilities: --out needs a file" >&2; exit 2; }; OUT="$2"; shift 2 ;;
    --check) CHECK=1; shift ;;
    -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
    *) echo "build-capabilities: unknown argument '$1' (usage: [--root DIR] [--out FILE] [--check])" >&2; exit 2 ;;
  esac
done
[ -n "$ROOT" ] || ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ -d "$ROOT" ] || { echo "build-capabilities: plugin root '$ROOT' is not a directory" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "build-capabilities: jq is required" >&2; exit 1; }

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
# guard-lane-wait-armed.sh — a Stop reminder: reads the run lock, the lane table, the lane-wait marker /
# seen ledger and each lane's inbox (sourcing automate-lanes.sh for its readers only), prints a decision.
w guard-lane-wait-armed.sh -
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
# ~/.claude/loomwright/observability marker is under ~/, out of scope.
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
# fmval FILE KEY — a top-level frontmatter scalar: surrounding quotes stripped; for a `|`/`>` block
# scalar, the first line of the block.
fmval() {
  frontmatter "$1" | awk -v k="$2" -v q="'" '
    blk { if ($0 ~ /^[ \t]+[^ \t]/) { sub(/^[ \t]+/, ""); sub(/[ \t]+$/, ""); print; exit } if ($0 !~ /^[ \t]*$/) exit; next }
    index($0, k ":") == 1 {
      v = substr($0, length(k) + 2); sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
      if (v == "|" || v == ">" || v == "|-" || v == ">-") { blk = 1; next }
      if (length(v) >= 2 && ((substr(v, 1, 1) == "\"" && substr(v, length(v), 1) == "\"") || (substr(v, 1, 1) == q && substr(v, length(v), 1) == q)))
        v = substr(v, 2, length(v) - 2)
      print v; exit
    }'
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
# launch-pad.md Phase 5 — "Output a PLAN_REVIEW_RESULT block." is the last line of the prompt it hands
# the spawned Plan Reviewer; launch-pad parses the child's block, the Plan Reviewer emits it.
ne launch-pad PLAN_REVIEW_RESULT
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
# PINS_JQ — the ONE kernel-limit rule, as jq defs prepended to every jq program that applies it
# (commands[] host_limit / host_limits below, the registry shape check further down). No surface
# restates a token list of its own. pins($script) over the token array `.`: the [flag, reason] pairs
# this invocation needs; $script "" means a bare token with no script (a command's flag or subcommand),
# and "command:<name>" the whole command as an entry point (with no tokens).
# The rule pins ENTRY POINTS where it can, not tokens: a run-lock.sh run is manual_only unless its
# first argument is on the read-only allowlist (status, liveness, probe — none of them writes), and
# /automate, the one command that executes the merge gate, is never_from_host in every mode (a bare or
# --resume run reloads a run's mode from its sidecar, so a token pin cannot see an --auto-merge run).
# ---------------------------------------------------------------------------------------------------
PINS_JQ='
  def base: (split("/") | last // "") | ascii_downcase;
  def has_tok($t): any(.[]; ascii_downcase == $t);
  def pins($script):
    [ (if $script == "command:automate" then ["never_from_host", "executes the merge gate (/automate)"] else empty end),
      (if has_tok("--force-unlock") then ["manual_only", "passes --force-unlock"] else empty end),
      (if ($script | base) == "run-lock.sh" and ((.[0] // "" | ascii_downcase) | IN("status", "liveness", "probe") | not)
       then ["manual_only", "changes the run lock (run-lock.sh \(.[0] // ""))"] else empty end),
      (if ($script | base) == "guard-backstop.sh" or has_tok("guard-backstop.sh")
       then ["manual_only", "restores protected files (guard-backstop.sh)"] else empty end),
      (if ($script | base) == "guard-arm.sh" or has_tok("guard-arm.sh")
       then ["manual_only", "disarms the test-integrity guard (guard-arm.sh)"] else empty end),
      (if has_tok("gate-eval") then ["never_from_host", "invokes the merge (gate-eval)"] else empty end),
      (if has_tok("--merge-parked") then ["never_from_host", "invokes the merge (--merge-parked)"] else empty end),
      (if has_tok("--auto-merge") then ["never_from_host", "starts the trusted merge (--auto-merge)"] else empty end),
      (if ($script | base) == "automate-next-step.sh" or has_tok("automate-next-step.sh")
       then ["never_from_host", "drives the merge gate (automate-next-step.sh)"] else empty end) ];
'

# ---------------------------------------------------------------------------------------------------
# commands[] — file stem + first line of the frontmatter description, plus the host-facing detail
# every command declares in its own frontmatter (all REQUIRED except subcommands/flags/effect_by):
#   effect: read | local-write | outward   the MOST consequential class any mode of the command has
#   needs: [a, b]                          hard requirements: tool names (lower-case) or env names
#                                          (UPPER_CASE); `[]` = none beyond the host
#   exclusive: true | false                true = one run per checkout (takes the run lock)
#   subcommands: [a, b]  flags: [--a]      declared surface; each token must appear in the doc body
#   effect_by: {key: class, ...}           per-mode class; key = a declared subcommand or flag, or
#                                          `default` (the bare invocation); never above `effect`
# Published, not declared: host_limit never_from_host | manual_only | null — the one kernel-limit rule
# (PINS_JQ) run over the whole command as an entry point (`command:<name>`, no tokens); and
# host_limits {token: never_from_host | manual_only} — each declared flag or subcommand the same rule
# pins, run per single token with no script, {} when none. never_from_host wins when both apply.
# Lists and the map are YAML flow style on ONE line. Fail-CLOSED: a missing required key, an off-enum
# value, a value in another form, an undeclared effect_by key, an effect_by class above `effect`, or a
# declared subcommand/flag the command's doc never mentions exits 1 naming the file.
# ---------------------------------------------------------------------------------------------------
eff_rank() { case "$1" in read) echo 0 ;; local-write) echo 1 ;; outward) echo 2 ;; *) echo -1 ;; esac; }
# flow_list FILE KEY — prints the items of a one-line `[a, b]` value, one per line; returns 3 when the
# key is present in another form (never parsed as a guess).
flow_list() {
  local v; v="$(fmval "$1" "$2")"
  case "$v" in \[*\]) ;; *) return 3 ;; esac
  v="${v#\[}"; v="${v%\]}"
  printf '%s\n' "$v" | tr ',' '\n' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//' | grep -v '^$' || true
}
cmd_fail() { echo "build-capabilities: commands/$1: $2" >&2; exit 1; }
: > "$tmpd/commands.tsv"
while IFS= read -r rel; do
  f="$ROOT/commands/$rel"
  fm="$(frontmatter "$f")"
  has() { grep -qE "^$1:" <<<"$fm"; }
  for k in effect needs exclusive; do has "$k" || cmd_fail "$rel" "missing required frontmatter key '$k'"; done
  eff="$(fmval "$f" effect)"
  [ "$(eff_rank "$eff")" -ge 0 ] || cmd_fail "$rel" "effect '$eff' is not one of read|local-write|outward"
  excl="$(fmval "$f" exclusive)"
  case "$excl" in true|false) ;; *) cmd_fail "$rel" "exclusive '$excl' is not true|false" ;; esac
  needs="$(flow_list "$f" needs)" || cmd_fail "$rel" "needs is not a one-line [a, b] list"
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    grep -qE '^([a-z][a-z0-9._-]*|[A-Z][A-Z0-9_]*)$' <<<"$n" || cmd_fail "$rel" "needs entry '$n' is neither a tool name nor an ENV_NAME"
  done <<<"$needs"
  # The doc body = the file after its frontmatter, plus every split part it points at with a
  # `<!-- split:begin <path> -->` marker (a part's text IS the command's doc; a missing part fails closed).
  body="$(awk 'NR == 1 && $0 == "---" { fm = 1; next } fm { if ($0 == "---") fm = 0; next } { print }' "$f")"
  while IFS= read -r part; do
    [ -n "$part" ] || continue
    [ -f "$ROOT/commands/$part" ] || cmd_fail "$rel" "split part '$part' does not exist"
    body="$body
$(cat "$ROOT/commands/$part")"
  done < <(printf '%s\n' "$body" | sed -nE 's/^<!-- split:begin ([^ ]+) -->$/\1/p')
  subs=""; flags=""
  if has subcommands; then subs="$(flow_list "$f" subcommands)" || cmd_fail "$rel" "subcommands is not a one-line [a, b] list"; fi
  if has flags; then flags="$(flow_list "$f" flags)" || cmd_fail "$rel" "flags is not a one-line [a, b] list"; fi
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    grep -qE '^[a-z][a-z0-9-]*$' <<<"$s" || cmd_fail "$rel" "subcommand '$s' is not a bare lower-case word"
    grep -qwF -- "$s" <<<"$body" || cmd_fail "$rel" "declared subcommand '$s' never appears in the command doc"
  done <<<"$subs"
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    grep -qE '^--?[a-z][a-z0-9-]*$' <<<"$s" || cmd_fail "$rel" "flag '$s' is not a -/-- option"
    grep -qE -- "(^|[^a-z0-9-])$s([^a-z0-9-]|\$)" <<<"$body" || cmd_fail "$rel" "declared flag '$s' never appears in the command doc"
  done <<<"$flags"
  eby=""
  if has effect_by; then
    v="$(fmval "$f" effect_by)"
    case "$v" in \{*\}) ;; *) cmd_fail "$rel" "effect_by is not a one-line {key: class, ...} map" ;; esac
    v="${v#\{}"; v="${v%\}}"
    while IFS= read -r pair; do
      pair="$(printf '%s' "$pair" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
      [ -n "$pair" ] || continue
      case "$pair" in *": "*) ;; *) cmd_fail "$rel" "effect_by entry '$pair' is not 'key: class'" ;; esac
      k="${pair%%: *}"; c="${pair#*: }"
      { [ "$k" = default ] || grep -qxF -- "$k" <<<"$subs
$flags"; } \
        || cmd_fail "$rel" "effect_by key '$k' is not a declared subcommand or flag (or default)"
      [ "$(eff_rank "$c")" -ge 0 ] || cmd_fail "$rel" "effect_by '$k' class '$c' is not one of read|local-write|outward"
      [ "$(eff_rank "$c")" -le "$(eff_rank "$eff")" ] || cmd_fail "$rel" "effect_by '$k' is '$c', above the command's effect '$eff'"
      eby="$eby$k=$c,"
    done < <(printf '%s\n' "$v" | tr ',' '\n')
  fi
  join() { printf '%s\n' "$1" | grep -v '^$' | paste -s -d, -; }
  printf '%s%s%s%s%s%s%s%s%s%s%s%s%s%s%s\n' "${rel%.md}" "$US" "$(fmval "$f" description)" "$US" "$eff" "$US" \
    "$(join "$needs")" "$US" "$excl" "$US" "$(join "$subs")" "$US" "$(join "$flags")" "$US" "$eby" >> "$tmpd/commands.tsv"
done < <(sorted_glob "$ROOT/commands" '*.md')
jq -R -s --arg us "$US" "$PINS_JQ"'
  def csv: split(",") | map(select(length > 0));
  def limit: map(.[0]) | if index("never_from_host") then "never_from_host"
                           elif index("manual_only") then "manual_only" else null end;
  def host_limits: reduce (.subcommands + .flags)[] as $t ({};
    ([$t] | pins("") | limit) as $l | if $l == null then . else .[$t] = $l end);
  split("\n") | map(select(length > 0) | split($us)
  | {name: .[0], description: (if (.[1] // "") == "" then null else .[1] end),
     effect: .[2], needs: (.[3] | csv | unique), exclusive: (.[4] == "true"),
     subcommands: (.[5] | csv | unique), flags: (.[6] | csv | unique),
     effect_by: (.[7] | csv | map(capture("^(?<k>[^=]+)=(?<v>.*)$") | {key: .k, value: .v}) | from_entries)}
  | .name as $n | .host_limit = ([] | pins("command:" + $n) | limit)
  | .host_limits = host_limits)
  | sort_by(.name)' \
  "$tmpd/commands.tsv" > "$tmpd/commands.json" || exit 1

# ---------------------------------------------------------------------------------------------------
# reports[] / actions[] / signals[] — copied from the hand-written registry docs/host-surfaces.json
# after a fail-CLOSED validation (contract: docs/CAPABILITIES_CONTRACT.md §"reports[] / actions[] /
# signals[]"). A literal token is "in a script" when it occurs, bounded by characters outside
# [A-Za-z0-9_-] (so `--js` is not found inside `--json`), in the script or in any file of its sibling
# `<stem>.d/` directory (where automate-helpers.sh keeps its subcommands).
# ACTION ARGS are the whole invocation: `{row}` stands where the `takes` value goes and `{answer}`
# where the owner's answer goes (one of `answer.values`, or one argument of `answer.text`); each
# appears iff its source is declared, at most once. A flag is VALUE-TAKING when its script documents
# it as `<flag> <…>` (the usage text); one in `args` must be followed by a value, never be last or be
# followed by another option. `answer.requires[<value>]` names the value-taking flags the chosen value
# needs; the host appends each with one owner-supplied value.
# FIELD PATHS are dotted; `[]` marks an array. A path is checked against the report's committed sample
# output docs/host-surfaces-samples/<report>.json (`.output`: a real run, every string blanked and
# every number zeroed, duplicate array elements dropped): the path must be one of the sample's paths
# (array indices read as `[]`), and a signal's declared `type` must be the JSON type every sample
# value at that path has. Each segment must also be a whole word in the report's `emitter`.
# SHAPES are allowlisted, not scanned for bad words. Every token anything here can run — report args,
# action args, answer values, answer.requires flags, signal args — is one plain word: `{row}`,
# `{answer}`, or `-`/`--` then [A-Za-z0-9][A-Za-z0-9_.-]* (no space, comma, `=`, quote or `/`, so a
# token cannot hide a second word, a `--flag=value` form, or a path). An action's args[0] is a literal
# word naming what runs (never a placeholder, never an option), so data or typed text cannot choose
# the subcommand; a free-text `{answer}` sits only right after a value-taking flag, as that flag's
# value. A script path is `scripts/` plus plain path segments (no `.` or `..` segment).
# Kernel limits are pinned here by ONE rule (`pins`, PINS_JQ above) applied to every invocation the
# registry can describe, over its script and EVERY token it can carry: passing --force-unlock, running
# guard-backstop.sh or guard-arm.sh, or running run-lock.sh with a first argument outside its read-only
# allowlist (status, liveness, probe) needs manual_only; running gate-eval, --merge-parked, --auto-merge
# or automate-next-step.sh (the step driver that reaches the merge gate) needs never_from_host. An action
# must carry the flag its pins name; a report or a signal has no such flag, so ANY pin on it — or a
# report passing --confirm — is refused outright. A signal resolves to a command or an action, never to
# a script, and never to an action that is never_from_host or manual_only (only the owner runs those).
# Any `effect: outward` action must be manual_only; only a manual_only action may declare no refusal.
# ---------------------------------------------------------------------------------------------------
REGISTRY="$ROOT/docs/host-surfaces.json"
SAMPLES="$ROOT/docs/host-surfaces-samples"
reg_fail() { echo "build-capabilities: docs/host-surfaces.json: $1" >&2; exit 1; }
[ -f "$REGISTRY" ] || reg_fail "required source missing"
jq -e 'type == "object"' "$REGISTRY" >/dev/null 2>&1 || reg_fail "does not parse as a JSON object"
shape="$(jq -r "$PINS_JQ"'
  def str: type == "string" and length > 0;
  def strs: type == "array" and all(.[]; type == "string" and length > 0);
  def eff: . == "read" or . == "local-write" or . == "outward";
  def path: str and test("\\A[A-Za-z_][A-Za-z0-9_]*(\\[\\])?(\\.[A-Za-z_][A-Za-z0-9_]*(\\[\\])?)*\\z");
  def dup($xs): ($xs | group_by(.) | map(select(length > 1) | .[0]));
  def answer_ok: . == null or ((type == "object") and (
       ((keys - ["values", "requires"]) == [] and (.values | strs) and (.values | length > 0)
        and (.requires == null or ((.requires | type == "object")
             and ((.requires | keys) - .values == []) and all(.requires[]; strs))))
       or (keys == ["text"] and (.text | str))));
  def holes: [.args[] | select(test("[{}]"))];
  # word: one plain token; tok: a word or a placeholder; spath: scripts/ plus plain segments.
  def word: type == "string" and test("\\A-{0,2}[A-Za-z0-9][A-Za-z0-9_.-]*\\z");
  def tok: . == "{row}" or . == "{answer}" or word;
  def flagword: type == "string" and test("\\A--?[A-Za-z0-9][A-Za-z0-9_-]*\\z");
  def spath: type == "string" and test("\\Ascripts(/[a-z0-9_][a-z0-9_.-]*)+\\z");
  # atoks: every token the invocation of an action can carry — args, each answer value, each requires flag.
  def atoks: [.args[], (.answer.values // [])[], ((.answer.requires // {}) | .[][])];
  [ (["reports", "actions", "signals"][] as $k | select((.[$k] | type) != "array") | "\($k) is not an array"),
    ((.reports // [])[] | select(
       ((.id | str) and (.id | test("\\A[a-z0-9-]+\\z")) and (.script | str) and (.emitter | str) and (.args | strs)
        and (.schema_version == null or (.schema_version | type == "number" and . == floor))
        and (.approx_runtime_s | type == "number" and . >= 0) and (.background | type == "boolean")) | not)
     | "report \(.id // "?") has a missing or ill-typed field"),
    ((.actions // [])[] | select(
       ((.id | str) and (.id | test("\\A[a-z0-9-]+\\z")) and (.script | str) and (.args | strs)
        and has("takes") and (.takes == null or ((.takes | type == "object") and (.takes.report | str) and (.takes.field | path)))
        and has("answer") and (.answer | answer_ok)
        and (.refuses | type == "array") and (.refuses | strs) and (.effect | eff)
        and ([.owner_answer_required, .manual_only, .never_from_host] | all(type == "boolean"))) | not)
     | "action \(.id // "?") has a missing or ill-typed field"),
    ((.actions // [])[] | select(.args | strs) | . as $a | holes
     | (map(select(. != "{row}" and . != "{answer}")) | .[] | "action \($a.id): args token \(.) is not {row} or {answer}"),
       (if (map(select(. == "{row}")) | length) != (if $a.takes == null then 0 else 1 end)
        then "action \($a.id): args must hold {row} exactly once when takes is set, and never otherwise" else empty end),
       (if (map(select(. == "{answer}")) | length) != (if $a.answer == null then 0 else 1 end)
        then "action \($a.id): args must hold {answer} exactly once when answer is set, and never otherwise" else empty end)),
    # keys: only the documented ones (an unknown key would be copied into the contract unchecked)
    (keys - ["_comment", "reports", "actions", "signals"] | .[] | "unknown top-level key \(tojson)"),
    ((.reports // [])[] | select(type == "object") | . as $r
     | keys - ["id", "script", "args", "emitter", "schema_version", "approx_runtime_s", "background"] | .[] | "report \($r.id // "?"): unknown key \(tojson)"),
    ((.actions // [])[] | select(type == "object") | . as $a
     | keys - ["id", "script", "args", "takes", "answer", "refuses", "effect", "owner_answer_required", "manual_only", "never_from_host"]
     | .[] | "action \($a.id // "?"): unknown key \(tojson)"),
    ((.actions // [])[] | select(type == "object" and (.takes | type) == "object") | . as $a
     | .takes | keys - ["report", "field"] | .[] | "action \($a.id // "?"): unknown takes key \(tojson)"),
    ((.signals // [])[] | select(type == "object") | . as $s
     | (keys - ["id", "report", "field", "type", "condition", "resolved_by"] | .[] | "signal \($s.id // "?"): unknown key \(tojson)"),
       (if (.resolved_by | type) == "object" then .resolved_by | keys - ["kind", "ref", "args"] | .[] | "signal \($s.id // "?"): unknown resolved_by key \(tojson)" else empty end),
       (if (.condition | type) == "object" then .condition | keys - ["op", "value"] | .[] | "signal \($s.id // "?"): unknown condition key \(tojson)" else empty end)),
    ((.signals // [])[] | select((.resolved_by | type) == "object" and .resolved_by.kind == "action" and ((.resolved_by.args // []) | length) > 0)
     | "signal \(.id): resolves to an action, so it carries no args (the action holds its whole invocation)"),
    # shapes: plain-word tokens everywhere, plain script paths, a literal non-option args[0]
    ((.reports // [])[] | select(.args | strs) | . as $r | .args[] | select(word | not)
     | "report \($r.id): args token \(tojson) is not one plain word"),
    ((.actions // [])[] | select(.args | strs) | . as $a | .args[] | select(tok | not)
     | "action \($a.id): args token \(tojson) is not one plain word, {row} or {answer}"),
    ((.actions // [])[] | select(.answer | answer_ok) | . as $a | (.answer.values // [])[] | select(word | not)
     | "action \($a.id): answer value \(tojson) is not one plain word"),
    ((.actions // [])[] | select(.answer | answer_ok) | . as $a | ((.answer.requires // {}) | .[][]) | select(flagword | not)
     | "action \($a.id): answer.requires entry \(tojson) is not a flag"),
    ((.signals // [])[] | select(((.resolved_by | type) == "object") and ((.resolved_by.args // []) | strs)) | . as $s
     | (.resolved_by.args // [])[] | select(word | not) | "signal \($s.id): resolving arg \(tojson) is not one plain word"),
    ((.reports // [])[], (.actions // [])[] | select(.script | str) | select(.script | spath | not)
     | "\(if has("emitter") then "report" else "action" end) \(.id): script \(.script | tojson) is not a plain path under scripts/"),
    ((.actions // [])[] | select(.args | strs) | select((.args | length) == 0 or (.args[0] | word | not) or (.args[0] | startswith("-")))
     | "action \(.id): args[0] must be a literal word naming what runs (not a placeholder, not an option)"),
    # kernel pins — one rule over every surface
    ((.actions // [])[] | select((.id | str) and (.script | str) and (.args | strs) and (.answer | answer_ok)
        and ([.manual_only, .never_from_host] | all(type == "boolean"))) | . as $a
     | (atoks | pins($a.script))[] | select($a[.[0]] != true) | "action \($a.id): \(.[1]), so it must be \(.[0])"),
    ((.reports // [])[] | select((.id | str) and (.script | str) and (.args | strs)) | . as $r
     | ((.args | pins($r.script))[] | "report \($r.id): \(.[1]); a report has no \(.[0]) flag, so it may not"),
       (if (.args | has_tok("--confirm")) then "report \($r.id): passes --confirm (a confirmed write); a report only reads" else empty end)),
    ((.signals // [])[] | select((.id | str) and (.resolved_by | type) == "object" and (.resolved_by.ref | str)
        and ((.resolved_by.args // []) | strs)) | . as $s | (.resolved_by.args // [])
     | (pins($s.resolved_by.ref))[] | "signal \($s.id): its resolution \(.[1]); a signal has no \(.[0]) flag, so it may not"),
    ((.signals // [])[] | select((.resolved_by | type) == "object" and .resolved_by.kind == "script")
     | "signal \(.id): resolves to a script; a signal resolves to a command or an action (script work goes through actions[], which carry the kernel pins)"),
    ((.actions // [])[] | select(.never_from_host == true and (.manual_only | not)) | "action \(.id) is never_from_host but not manual_only"),
    ((.actions // [])[] | select(.effect == "outward" and (.manual_only | not)) | "action \(.id) has effect outward, so it must be manual_only"),
    ((.actions // [])[] | select((.refuses | type) == "array" and (.refuses | length) == 0 and (.manual_only | not))
     | "action \(.id) names no refusal, so it must be manual_only"),
    ((.signals // [])[] | select(
       ((.id | str) and (.report | str) and (.field | path)
        and (.type | IN("number", "string", "boolean"))
        and (.condition | type == "object") and (.condition.op | IN(">", ">=", "==", "!=", "startswith"))
        and (.condition.value | type | IN("number", "string", "boolean"))
        and (.resolved_by | type == "object") and (.resolved_by.kind | IN("command", "action"))
        and (.resolved_by.ref | str) and ((.resolved_by.args // []) | strs)) | not)
     | "signal \(.id // "?") has a missing or ill-typed field"),
    ((.signals // [])[] | select((.type | type) == "string" and (.condition | type) == "object")
     | select((.condition.value | type) != .type
              or (.condition.op | IN(">", ">=")) and .type != "number"
              or .condition.op == "startswith" and .type != "string")
     | "signal \(.id): condition \(.condition.op) \(.condition.value | tojson) does not fit its type \(.type)"),
    (dup([(.reports // [])[].id]) | .[] | "duplicate report id \(.)"),
    (dup([(.actions // [])[].id]) | .[] | "duplicate action id \(.)"),
    (dup([(.signals // [])[].id]) | .[] | "duplicate signal id \(.)"),
    ((.reports // [])[] | select((.approx_runtime_s | type) == "number" and .approx_runtime_s >= 5 and .background != true)
     | "report \(.id) runs ~\(.approx_runtime_s) s, so it must be background")
  ] | .[]' "$REGISTRY" 2>/dev/null)" || reg_fail "shape check did not run"
[ -z "$shape" ] || reg_fail "$(printf '%s' "$shape" | head -n1)"
# tok_esc TOKEN — TOKEN with ERE metacharacters escaped; tok_re TOKEN — it bounded by characters
# outside [A-Za-z0-9_-] on both sides.
tok_esc() { printf '%s' "$1" | sed 's/[][\.*^$+?(){}|/]/\\&/g'; }
tok_re() { printf '(^|[^A-Za-z0-9_-])%s([^A-Za-z0-9_-]|$)' "$(tok_esc "$1")"; }
# in_script SCRIPT ERE — the ERE matches SCRIPT or a file of its `<stem>.d/` directory.
in_script() {
  local d="${1%.*}.d"
  grep -qE -- "$2" "$1" && return 0
  [ -d "$d" ] && grep -rqE -- "$2" "$d" 2>/dev/null
}
# usage_text SCRIPT — the usage text of SCRIPT and of its `<stem>.d/` files: every `usage:` line, every
# `#:` usage-block line, and the body of every function whose name holds `usage`. Prose comments are
# not usage text: a header sentence quoting `--flag <id>` must not make a boolean flag value-taking.
usage_text() {
  local d="${1%.*}.d" f
  for f in "$1" $( [ -d "$d" ] && find "$d" -type f -name '*.sh' | env LC_ALL=C sort ); do
    awk 'tolower($0) ~ /usage:/ { print; next }
         /^#:/ { print; next }
         /^[A-Za-z_][A-Za-z0-9_]*usage[A-Za-z0-9_]*[[:space:]]*\(\)/ { inf = 1 }
         inf { print; if ($0 ~ /^}/) inf = 0 }' "$f"
  done
}
# value_flag SCRIPT FLAG — the script documents FLAG as taking a value (`FLAG <…>` in its usage text).
value_flag() { grep -qE -- "(^|[^A-Za-z0-9_-])$(tok_esc "$2") <" < <(usage_text "$1"); }
# sample_paths REPORT — the report's committed sample paths, one per line (`a.b[].c`); exit 1 if none.
sample_paths() {
  local f="$SAMPLES/$1.json"
  [ -f "$f" ] || return 1
  jq -r '.output | [paths | map(if type == "number" then "[]" else . end) | join(".")] | unique | .[]' "$f" 2>/dev/null \
    | sed 's/\.\[\]/[]/g'
}
# sample_types REPORT FIELD — the distinct JSON types of the sample's values at FIELD.
sample_types() {
  jq -r --arg p "$2" '.output | [paths(true) as $q | select(($q | map(if type == "number" then "[]" else . end) | join(".")
       | gsub("\\.\\[\\]"; "[]")) == $p) | getpath($q) | type] | unique | join(",")' "$SAMPLES/$1.json"
}
# field_ok KIND ID REPORT FIELD — FIELD is in REPORT's sample and its words are in the emitter.
field_ok() {
  local em seg sp
  em="$(jq -r --arg r "$3" '.reports[] | select(.id == $r) | .emitter' "$REGISTRY")"
  [ -n "$em" ] || reg_fail "$1 $2: unknown report '$3'"
  sp="$(sample_paths "$3")" || reg_fail "$1 $2: report $3 has no sample output docs/host-surfaces-samples/$3.json"
  grep -qxF -- "$4" <<<"$sp" || reg_fail "$1 $2: field '$4' is not a path of report $3's sample output (docs/host-surfaces-samples/$3.json)"
  for seg in $(printf '%s' "$4" | tr '.' ' ' | sed 's/\[\]//g'); do
    grep -qwF -- "$seg" "$ROOT/$em" || reg_fail "$1 $2: field '$4' is not in report $3's documented output ($em)"
  done
}
check_script() { # check_script KIND ID SCRIPT ARGS(newline-separated)
  case "$3" in scripts/*) ;; *) reg_fail "$1 $2: script '$3' is not under scripts/" ;; esac
  [ -f "$ROOT/$3" ] || reg_fail "$1 $2: script '$3' does not exist"
  while IFS= read -r a; do
    case "$a" in ''|'{row}'|'{answer}') continue ;; esac
    in_script "$ROOT/$3" "$(tok_re "$a")" || reg_fail "$1 $2: argument '$a' does not appear in $3"
  done <<<"$4"
}
while IFS="$US" read -r id script emitter sv args; do
  check_script report "$id" "$script" "$(printf '%s' "$args" | tr ',' '\n')"
  [ -f "$ROOT/$emitter" ] || reg_fail "report $id: emitter '$emitter' does not exist"
  found="$(grep -oE 'schema_version"?[[:space:]]*:[[:space:]]*[0-9]+' "$ROOT/$emitter" | grep -oE '[0-9]+$' | env LC_ALL=C sort -u | paste -s -d, -)"
  [ "$found" = "$sv" ] || { [ "$sv" = null ] && [ -z "$found" ]; } \
    || reg_fail "report $id: declares schema_version $sv but $emitter emits '${found:-none}'"
done < <(jq -r --arg us "$US" '.reports[] | [.id, .script, .emitter, (.schema_version // "null" | tostring), (.args | join(","))] | join($us)' "$REGISTRY")
while IFS="$US" read -r id script args treport tfield atext avals areq; do
  check_script action "$id" "$script" "$(printf '%s' "$args" | tr ',' '\n')"
  # (The kernel pins ran in the shape check above, over every token. Tokens are plain words by then —
  # no comma, space or `=` — so the comma-joined fields below split back exactly.)
  # a value-taking flag is followed by its value: never last, never followed by another option; a
  # free-text {answer} is only ever such a value (it never stands where a subcommand or flag goes)
  prev=""; last=""
  while IFS= read -r a; do
    if [ "$a" = '{answer}' ] && [ "$atext" = true ] && [ -z "$prev" ]; then
      reg_fail "action $id: a free-text {answer} must directly follow a value-taking flag of $script (it follows '$last')"
    fi
    if [ -n "$prev" ]; then
      case "$a" in -*) reg_fail "action $id: '$prev' takes a value, but '$a' follows it" ;; esac
      prev=""
    else
      case "$a" in -*) value_flag "$ROOT/$script" "$a" && prev="$a" ;; esac
    fi
    last="$a"
  done < <(printf '%s\n' "$args" | tr ',' '\n')
  [ -z "$prev" ] || reg_fail "action $id: args end with '$prev', which takes a value"
  for v in $(printf '%s' "$avals" | tr ',' ' '); do
    in_script "$ROOT/$script" "$(tok_re "$v")" || reg_fail "action $id: answer value '$v' does not appear in $script"
  done
  for f in $(printf '%s' "$areq" | tr ',' ' '); do
    value_flag "$ROOT/$script" "$f" || reg_fail "action $id: answer.requires flag '$f' is not a value-taking flag of $script"
  done
  [ -z "$treport" ] || field_ok action "$id" "$treport" "$tfield"
done < <(jq -r --arg us "$US" '.actions[] | [.id, .script, (.args | join(",")), (.takes.report // ""), (.takes.field // ""),
          (.answer | type == "object" and has("text") | tostring), ((.answer.values // []) | join(",")),
          ([(.answer.requires // {})[][]] | unique | join(","))] | join($us)' "$REGISTRY")
while IFS="$US" read -r id report field ftype kind ref args; do
  field_ok signal "$id" "$report" "$field"
  st="$(sample_types "$report" "$field")"
  [ "$st" = "$ftype" ] || reg_fail "signal $id: declares type $ftype but report $report's sample holds '$st' at $field"
  case "$kind" in
    command)
      cj="$(jq -c --arg n "$ref" '.[] | select(.name == $n)' "$tmpd/commands.json")"
      [ -n "$cj" ] || reg_fail "signal $id: resolving command '/$ref' does not exist"
      # an exclusive command owns the checkout for a whole run (/automate, /autonomous, /supervisor), and
      # /automate reaches the merge gate (a resumed --auto-merge run re-enters it): never a signal's to start
      [ "$(jq -r '.exclusive' <<<"$cj")" != true ] \
        || reg_fail "signal $id: resolves to /$ref, an exclusive run (it owns the checkout and may reach the merge gate); only the owner starts it"
      # a command the pin rule limits — as a whole (host_limit) or in a flag/subcommand the signal
      # passes (host_limits) — is the owner's to start, whatever its exclusive flag says
      lim="$(jq -r '.host_limit // ""' <<<"$cj")"
      [ -z "$lim" ] || reg_fail "signal $id: resolves to /$ref, which is $lim; only the owner starts it"
      for a in $(printf '%s' "$args" | tr ',' ' '); do
        lim="$(jq -r --arg a "$a" '.host_limits[$a] // ""' <<<"$cj")"
        [ -z "$lim" ] || reg_fail "signal $id: resolves to /$ref $a, which is $lim; only the owner starts it"
      done
      for a in $(printf '%s' "$args" | tr ',' ' '); do
        jq -e --arg a "$a" '(.flags + .subcommands) | index($a)' <<<"$cj" >/dev/null \
          || reg_fail "signal $id: '$a' is not a declared flag or subcommand of /$ref"
      done ;;
    action)
      jq -e --arg a "$ref" '.actions | any(.id == $a)' "$REGISTRY" >/dev/null || reg_fail "signal $id: resolving action '$ref' does not exist"
      # an owner-only action is never a signal's to resolve to: the signal would put it one press away
      lim="$(jq -r --arg a "$ref" '.actions[] | select(.id == $a)
             | if .never_from_host == true then "never_from_host" elif .manual_only == true then "manual_only" else "" end' "$REGISTRY")"
      [ -z "$lim" ] || reg_fail "signal $id: resolves to action $ref, which is $lim; only the owner runs it" ;;
    *) reg_fail "signal $id: resolving kind '$kind' is not command or action" ;;
  esac
done < <(jq -r --arg us "$US" '.signals[] | [.id, .report, .field, .type, .resolved_by.kind, .resolved_by.ref, ((.resolved_by.args // []) | join(","))] | join($us)' "$REGISTRY")
jq -S '{reports: (.reports | sort_by(.id)), actions: (.actions | sort_by(.id)),
        signals: (.signals | sort_by(.id) | map(.resolved_by.args //= []))}' "$REGISTRY" > "$tmpd/surfaces.json" \
  || reg_fail "copy failed"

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

jq -n -S \
  --argjson v "$CONTRACT_SCHEMA_VERSION" --arg pn "$PLUGIN_NAME" --arg pv "$PLUGIN_VERSION" \
  --slurpfile agents "$tmpd/agents.json" --slurpfile commands "$tmpd/commands.json" \
  --slurpfile skills "$tmpd/skills.json" --slurpfile schemas "$tmpd/schemas.json" \
  --slurpfile hooks "$tmpd/hooks.json" --slurpfile surfaces "$tmpd/surfaces.json" \
  --arg hsenv "$HOST_VAR" --arg hssd "$HOST_STATE_VAR" --arg hseff "$HOST_EFFECT" '
  {contract_schema_version: $v,
   generated_by: "loomwright/scripts/build-capabilities.sh",
   plugin_name: $pn,
   plugin_version: $pv,
   agents: $agents[0], commands: $commands[0], skills: $skills[0],
   result_schemas: $schemas[0], hooks: $hooks[0],
   reports: $surfaces[0].reports, actions: $surfaces[0].actions, signals: $surfaces[0].signals,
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
