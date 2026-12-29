#!/usr/bin/env bash
# read-token-ledger.sh — fail-SAFE reader/summer for the `token_ledger` JSONL
# events emit-token-ledger.sh writes to `.supervisor/logs/<session_id>.jsonl`.
# NEVER blocks a caller and NEVER hard-errors: an unreadable/missing input
# always prints all-zero sums plus LEDGER_UNREADABLE=1 and exits 0.
#
# Usage:
#   read-token-ledger.sh --session <id>  [--root <checkout>]...
#   read-token-ledger.sh --run-id  <run_id | run-file path> [--root <checkout>]...
#   read-token-ledger.sh --per-item <run-file path | run_id> [--projects-dir <dir>] [--root <checkout>]... [--call-mix | --json]
#
# --session / --run-id print exactly ONE line to stdout (--per-item is a
# separate report, described at the end of this header):
#   INPUT=<n> OUTPUT=<n> CACHE_READ=<n> CACHE_CREATE=<n> TOTAL=<n> EVENTS=<n> [LEDGER_UNREADABLE=1]
# where TOTAL = INPUT + OUTPUT + CACHE_READ + CACHE_CREATE.
#
# --session <id>
#   Sums every `token_ledger` event in <root>/.supervisor/logs/<id>.jsonl.
#   A malformed (non-JSON) line is silently skipped, never a hard failure —
#   this reader never trusts the ledger file to be perfectly well-formed.
#
# --run-id <run_id>
#   An `/automate` run id (or a literal path to its run file). Resolves the
#   SET of session ids recorded in the run file's `## Progress` lines — see
#   `automate-loop/SKILL.md` §6 step 2, which appends a
#   `- <ts> session_id <id> (<item>)` line after each item's `/autonomous`
#   run — and sums across the UNION of those sessions' ledgers (i.e. this is
#   the `--session` sum, repeated per resolved id and added together).
#   `<run_id>` may be given bare (resolved to
#   `<root>/.supervisor/automate/<run_id>.md`) or as an existing path.
#
# --root <checkout>   (repeatable — parallel-automate/05, Scope 8)
#   Given more than once, every root is read and the sums are ADDED into the
#   same one line (a root named twice is read once). `--session` reads
#   `<root>/.supervisor/logs/<id>.jsonl` under each root; `--run-id` resolves
#   the run file under each root (a bare id: `<root>/.supervisor/automate/<id>.md`,
#   else — when that root is a lane clone whose `.supervisor/lane.json` names
#   `parent_run_id` = <id> — the lane's own `<lane run_id>.md`; a literal path
#   is one file whose sessions are read under every root) and sums that root's
#   sessions from that root's logs. So the parent total of a `--parallel` run is
#   `--run-id <parent> --root <primary> --root <lane1> …`. A root with nothing
#   readable contributes 0; LEDGER_UNREADABLE=1 only when NO root yielded a
#   readable ledger. With one (or no) --root the behavior is unchanged.
#   Overrides the checkout root `.supervisor/` is resolved under (mirrors
#   `automate-helpers.sh gate-eval`'s `--root`). Default: resolve the RUN
#   ROOT the same way `emit-token-ledger.sh` does (run-root.sh's
#   `lw_run_root`), falling back to `$PWD` when git resolution (or
#   run-root.sh) is unavailable — so this reader and the emitter always agree
#   on where `.supervisor/logs/` lives.
#
# HONEST LIMITS (documented, not silently "fixed" by inventing a number):
#   - A `token_ledger` line written when neither the SubagentStop payload nor
#     the agent transcript yielded real usage is a PROXY line (`"proxy":true`, see
#     `emit-token-ledger.sh`'s `usage_present()`), carrying a
#     transcript-byte count instead of `input_tokens`/etc. This reader counts
#     a proxy line in EVENTS but its MISSING usage fields contribute exactly
#     0 to INPUT/OUTPUT/CACHE_READ/CACHE_CREATE/TOTAL — this is "no real
#     usage was ever recorded for that firing", NOT "0 tokens were spent".
#     There is no dollar or token estimate derived from transcript bytes
#     here — the plugin has no price table (see docs/PITFALLS.md).
#   - The ledger only knows what a SubagentStop hook actually saw. It does
#     NOT include the main thread's own tokens, any CI-side (GitHub Actions
#     `claude-review`) spend, or a `--parallel` coordinator's own run; output
#     tokens of a message whose final transcript line is absent are
#     under-counted (see read_transcript's docstring in emit-token-ledger.sh).
#     TOTAL includes cache-read tokens.
#   - `--run-id` sums only the sessions the run file NAMED. A session whose
#     `session_id <id>` line was written but whose log file is missing is
#     silently skipped (contributes 0, does not itself set
#     LEDGER_UNREADABLE) — this is a genuine under-count risk if that
#     session legitimately spent tokens; LEDGER_UNREADABLE=1 is reserved for
#     "nothing at all could be read" (missing run file, zero resolved
#     session ids, or every resolved session's log file unreadable).
#
# --per-item <run file>   (automate-speed/03 — a SEPARATE report; the proxy
#   ledger above is never read or mixed in)
#   Prints a markdown table to stdout: one row per item of the run (every
#   `## Queue` item, plus any picked item the Queue does not list), then one
#   `↳` row per phase under it. Every token figure is REAL USAGE read from the
#   Claude Code transcripts' per-message `message.usage`; no dollar figures.
#   * Item scope + wall time: `phase-timing.sh --run <rf> --item <item>
#     --logs-dir <root>/.supervisor/logs` (the sibling script) — its `.item.pick`,
#     `.item.park`, `.item.pick_to_park.seconds`, `.item.autonomous.end` (the
#     `ran /autonomous` line), `.item.owned_drains[]` and `.session_id` are read
#     as-is; the segment rule is NOT re-derived here.
#   * Session resolution (run file -> sessions -> transcripts): run_sessions.py
#     (the sibling lookup; its header is the spec), given phase-timing's record
#     and `<root>/.supervisor/logs`. A run file's `phase=driver` line names the
#     /automate coordinator session, so its own transcript counts too. The
#     projects directory is --projects-dir, else $LOOMWRIGHT_CC_PROJECTS_DIR, else
#     the Claude Code projects directory under $HOME (PROJECTS_DEFAULT below).
#   * De-duplication: a transcript writes one message several times (and a
#     forked/resumed session copies earlier messages), so usage is counted ONCE
#     per `message.id` across every file read: the line with a non-null
#     `stop_reason` when present, else the per-field MAX — the same rule
#     emit-token-ledger.sh applies.
#   * Figures: context = input + cache_creation + cache_read; output =
#     output_tokens; both shown as total (main thread + subagents) with the
#     main-thread part in brackets; turns = distinct main-thread message ids;
#     peak context = the largest single main-thread message context; subagent
#     tokens are summed by agent type (context/output).
#   * Model calls (three columns appended AFTER those eight, per item and phase
#     row): one call = one de-duplicated message (the message.id rule above, so
#     a message written several times is ONE call). `Model calls` = total (main
#     part in brackets); `Avg context per call` = `<main> / <agents>`;
#     `First-call context` = `<main> / <agents>`, where main is the context of
#     the first main-thread call in the window and agents is the mean of each
#     agent instance's first call in the window. An instance is one transcript
#     (a main session `<cc id>.jsonl`, or one `agent-<id>.jsonl`). `—` = that
#     side made no call in the window. A row with no number keeps its sentinel
#     (`not recorded`, `not picked`, `see lane run …`); the `no transcripts`
#     row and a phase with no usage in its window read `—` in these cells.
#   * --call-mix (only with --per-item; with --session / --run-id it is a usage
#     error): after the table and the session notes, a call-mix table — one row
#     per item per agent type (the main thread as `main`) over the item window:
#     instances, calls, calls per instance, mean first-call context, and the
#     share of that agent type's context spent on each call kind. The kinds and
#     how a tool use maps to one live ONLY in token-ledger-call-kinds.sh's header
#     (a heuristic); a call with no tool_use block is `no tool`, and a call with
#     several tool uses splits its context evenly across their kinds. A message
#     written as several lines carries the UNION of its lines' tool_use blocks,
#     de-duplicated by tool_use id (records keep each tool use's id and kind,
#     never the command text). Under it, one line per item: the share of calls
#     that used exactly one tool, and the context spent on a single-tool look-up
#     call that directly followed another single-tool look-up call in the same
#     instance (ordered by timestamp), with its % of the item's context. An item
#     with no number in the table gets one call-mix row with its reason and `—`.
#     Classifier unreadable ⇒ stderr `call_kinds_unreadable`, the tables still
#     print, and no call-kind share is shown (never a guessed one).
#   * --json (only with --per-item, never with --call-mix): the same report as ONE
#     JSON object instead of the table (docs/result-schemas/per-item-tokens-json.md):
#     same windows, same numbers, and a word (`not_recorded`, `no_usage`,
#     `no_transcripts`, …) with null numbers where the table prints a sentinel. One
#     deliberate difference: when the item's session logs are not under the root
#     (the run worked in another checkout or a parallel lane), --json reads them from
#     where run_sessions.py finds them and says so in `logs`, so it can fill a Build
#     or Phase 4.5 row the table prints as `not recorded`.
#   * Phases (by message timestamp, half-open windows): `picked` -> `launch-pad
#     saved` (Launch Pad) -> `FINALIZE:` (Build) -> `ran /autonomous`
#     (Phase 4.5, with one sub-row per `Phase 4.5 iter <n>` line, each the END
#     of iteration n) -> one Drain row per `.item.owned_drains[]` entry (a
#     fix-now re-drain is marked) -> `parked` (Decide, from the last drain's
#     end). The model-written lines are matched case-insensitively as a prefix.
#     Build's end and the iterations come from hook-written rows first:
#     phase-timing's `.supervisor.pr_created` (the `gh pr create` PostToolUse
#     hook) ends Build, and its `.supervisor.phase45_iterations[]` (one
#     code-reviewer lifecycle span each) give iteration n = from the previous
#     boundary to the next reviewer's start, the last one to its reviewer's end,
#     then `after iter <n> review (last fix + wrap-up)` to `ran /autonomous`. A
#     fresh Supervisor phase runs in its own session and never writes the
#     `FINALIZE:` / `Phase 4.5 iter <n>` Progress lines, so each is read only
#     when its own hook row is missing (older inline runs): Build's end falls
#     back without `pr_created`, the iterations without a finished reviewer span.
#     A span with a missing boundary prints `not recorded`, never 0; no
#     `parked` line ⇒ the item's wall time and Decide print `not recorded` and
#     the item total runs to the last recorded boundary (named in the Window
#     cell). An item parked and then resumed in the same run (a work boundary —
#     launch-pad saved, FINALIZE, iter, `ran /autonomous`, drain end, or the LAST
#     item line of a work kind: a resume `picked`, `session_id`, `ran /autonomous`,
#     `owned drain started` (fix-now re-drains too) — later than
#     phase-timing's `.item.park`, which is the FIRST parked line) runs its token
#     window to the first `parked` line at or after that latest boundary (else to
#     the boundary), named in the Window cell; Wall stays phase-timing's
#     pick_to_park and stderr names `work_after_park`. So every phase window lies
#     inside the item window and no phase row exceeds the item row. A span whose
#     end precedes its start prints `not recorded`; a span holding no usage record
#     prints `no usage in window` in its token cells. Gaps between boundaries
#     belong to no phase, so phase rows need not add up to the item row.
#   * Lanes: with repeated --root, a root whose `.supervisor/lane.json` names
#     this run as `parent_run_id` contributes its lane run file's items (shown
#     as `[L<n>] <item>`), resolved against that lane's own logs. The given run
#     file is read against the first root that is not such a lane. Without the
#     lane root, a Queue item the run did not pick but a sibling lane run file
#     (`<run_id>-L<n>.md` next to the given one) has a `picked` line for prints
#     `picked in lane <run_id>-L<n>` (cost that lane file), never `not picked`.
#   * Fail SAFE: always exits 0. An item whose sessions resolve to no
#     transcript prints a named `no_transcripts` reason on stderr and ONE row
#     with `no transcripts` in every cell and `—` in its model-call cells (no
#     number, no phase rows) — never a 0 that reads as cheap. Likewise
#     `no_usage_in_window`: transcripts were read but none holds a usage record
#     between pick and the item end — ONE row with `no usage in window` in every
#     cell and `—` in its model-call cells. Other stderr reasons:
#     `run_file_unreadable`, `jq_unavailable`, `phase_timing_unavailable`,
#     `session_lookup_unavailable` (run_sessions.py missing or not runnable),
#     `not_picked`, `picked_in_lane`, `tmpdir_unavailable`, `work_after_park`
#     (informational — the row still prints), `call_kinds_unreadable` (--call-mix
#     only; the tables still print, without call-kind shares).
#   * Honest limits: the /automate engine's own main-thread tokens count only
#     when its Claude Code session id is resolvable through the chain above (a
#     fresh-phase run's `phase=driver` line; run files written before that line
#     existed name no driver, and those items under-count by its share); a
#     Claude Code session that wrote into a plugin session log for unrelated
#     work is counted too (the log names it); CI-side spend is never seen.
#
# Authoritative spec: docs/PITFALLS.md "Token ceiling" entry,
# docs/ARCHITECTURE_CONTRACTS.md §"Token ceiling".

set -u

JQ="${LOOMWRIGHT_JQ_BIN:-jq}"

die_usage() {
  echo "usage: read-token-ledger.sh --session <id> | --run-id <run_id> | --per-item <run file> [--projects-dir <dir>] [--call-mix | --json] [--root <checkout>]..." >&2
  exit 1
}

MODE=""
ID=""
CALL_MIX=0
JSON=0
NL='
'
ROOT=""
ROOTS=""
PROJECTS_DIR=""

# One idiom for every value-taking flag: `need_value "$@"` dies (usage, exit 1)
# when the flag is the last argument, so the `shift 2` after it always has two
# arguments to drop. A bare `shift 2` on a lone trailing flag fails WITHOUT
# shifting, and the loop then re-reads the same flag forever (a hang, not an error).
need_value() { [ $# -ge 2 ] || die_usage; }

while [ $# -gt 0 ]; do
  case "$1" in
    --session) need_value "$@"; MODE="session"; ID="$2"; shift 2 ;;
    --run-id)  need_value "$@"; MODE="run-id"; ID="$2"; shift 2 ;;
    --per-item) need_value "$@"; MODE="per-item"; ID="$2"; shift 2 ;;
    --projects-dir) need_value "$@"; PROJECTS_DIR="$2"; shift 2 ;;
    --call-mix) CALL_MIX=1; shift ;;
    --json) JSON=1; shift ;;
    --root)    need_value "$@"; ROOT="$2"
               case "$NL$ROOTS$NL" in *"$NL$ROOT$NL"*) ;; *) ROOTS="${ROOTS:+$ROOTS$NL}$ROOT" ;; esac
               shift 2 ;;
    -h|--help) die_usage ;;
    *) die_usage ;;
  esac
done

[ -n "$MODE" ] && [ -n "$ID" ] || die_usage
# --call-mix belongs to the per-item report: --session / --run-id output never changes
[ "$CALL_MIX" -eq 0 ] || [ "$MODE" = "per-item" ] || die_usage
[ "$JSON" -eq 0 ] || { [ "$MODE" = "per-item" ] && [ "$CALL_MIX" -eq 0 ]; } || die_usage

# pi_json_error <reason> — the whole --json document when there is no report (needs no jq)
pi_json_error() {
  printf '{"schema_version":1,"status":"error","error":"%s","run_id":null,"items":[]}\n' "$1"
}

# ---- resolve root (mirrors emit-token-ledger.sh's run-root anchoring) -------
# No --root: run-root.sh's `lw_run_root` (the run's own checkout, or the one a
# marked worker worktree was created by); not a repo, or run-root.sh absent
# (a standalone copy): `$PWD`. A dangling link (its one stderr line) reads
# nothing — the fail-SAFE all-zero line, or no --per-item report.
if [ -z "$ROOTS" ]; then
  main_root=""
  if . "$(dirname "${BASH_SOURCE[0]:-$0}")/run-root.sh" 2>/dev/null; then
    main_root="$(lw_run_root)"; _rr_rc=$?
    if [ "$_rr_rc" -eq 3 ]; then
      [ "$JSON" -eq 0 ] || pi_json_error run_root_unreadable
      [ "$MODE" = "per-item" ] || echo "INPUT=0 OUTPUT=0 CACHE_READ=0 CACHE_CREATE=0 TOTAL=0 EVENTS=0 LEDGER_UNREADABLE=1"
      exit 0
    fi
    [ "$_rr_rc" -eq 0 ] || main_root=""
  fi
  [ -n "$main_root" ] || main_root="$PWD"
  ROOT="$main_root"
  ROOTS="$ROOT"
fi

LOG_DIR="${ROOT}/.supervisor/logs"

emit_zero() {
  # --per-item has no one-line sum: its fail-SAFE form is a named stderr reason.
  if [ "$MODE" = "per-item" ]; then
    echo "read-token-ledger: per-item: jq_unavailable — no report" >&2
    [ "$JSON" -eq 0 ] || pi_json_error jq_unavailable
    exit 0
  fi
  echo "INPUT=0 OUTPUT=0 CACHE_READ=0 CACHE_CREATE=0 TOTAL=0 EVENTS=0 LEDGER_UNREADABLE=1"
  exit 0
}

# jq must be present AND functional (a jq on PATH that cannot execute would
# otherwise fall through to a hard failure — probe functionally, not with
# `command -v` alone, same discipline as emit-token-ledger.sh's log-owner probe).
command -v "$JQ" >/dev/null 2>&1 || emit_zero
printf '{}' | "$JQ" -e . >/dev/null 2>&1 || emit_zero

TOTAL_INPUT=0
TOTAL_OUTPUT=0
TOTAL_CACHE_READ=0
TOTAL_CACHE_CREATE=0
TOTAL_EVENTS=0
ANY_READABLE=0

# sum_session_file <path> — on success, adds that file's sums into the
# TOTAL_* accumulators and sets ANY_READABLE=1; returns 1 (no accumulation)
# when the file is missing/unreadable or jq fails to produce a line.
sum_session_file() {
  local f="$1" line
  [ -f "$f" ] && [ -r "$f" ] || return 1
  line="$("$JQ" -R -r -s '
    def numf(x): if (x|type)=="number" then x else 0 end;
    (split("\n")
      | map(select(length>0))
      | map(try fromjson catch empty)
      | map(select(type=="object" and .event=="token_ledger"))
    ) as $ev
    | [ ($ev | map(numf(.input_tokens)) | add // 0),
        ($ev | map(numf(.output_tokens)) | add // 0),
        ($ev | map(numf(.cache_read_input_tokens)) | add // 0),
        ($ev | map(numf(.cache_creation_input_tokens)) | add // 0),
        ($ev | length)
      ]
    | @tsv
  ' "$f" 2>/dev/null)"
  [ -n "$line" ] || return 1
  local i o cr cc ev
  IFS=$'\t' read -r i o cr cc ev <<< "$line"
  case "$i$o$cr$cc$ev" in
    *[!0-9]*) return 1 ;;   # any non-numeric field ⇒ treat the file as unreadable, never miscount
  esac
  TOTAL_INPUT=$((TOTAL_INPUT + i))
  TOTAL_OUTPUT=$((TOTAL_OUTPUT + o))
  TOTAL_CACHE_READ=$((TOTAL_CACHE_READ + cr))
  TOTAL_CACHE_CREATE=$((TOTAL_CACHE_CREATE + cc))
  TOTAL_EVENTS=$((TOTAL_EVENTS + ev))
  ANY_READABLE=1
  return 0
}

print_result() {
  local total=$((TOTAL_INPUT + TOTAL_OUTPUT + TOTAL_CACHE_READ + TOTAL_CACHE_CREATE))
  echo "INPUT=$TOTAL_INPUT OUTPUT=$TOTAL_OUTPUT CACHE_READ=$TOTAL_CACHE_READ CACHE_CREATE=$TOTAL_CACHE_CREATE TOTAL=$total EVENTS=$TOTAL_EVENTS"
}

# lane_run_file <root> <id> — parallel-automate/05: when <root> is a lane clone
# whose lane.json names parent_run_id = <id>, print the lane's own run file path.
lane_run_file() {
  local lj="$1/.supervisor/lane.json" par rid
  [ -f "$lj" ] || return 0
  par="$("$JQ" -r '.parent_run_id // empty | strings' "$lj" 2>/dev/null)"
  rid="$("$JQ" -r '.run_id // empty | strings' "$lj" 2>/dev/null)"
  [ -n "$par" ] && [ "$par" = "$2" ] && [ -n "$rid" ] || return 0
  case "$rid" in */*|.*) return 0 ;; esac
  printf '%s\n' "$1/.supervisor/automate/$rid.md"
}

# ---- --per-item (automate-speed/03) — header "--per-item" block is the spec --
PROJECTS_DEFAULT="$HOME/.claude/projects"

pi_note() { echo "read-token-ledger: per-item: $*" >&2; }

# pi_items <run file> — every Queue item, then any picked item the Queue lacks
# (first-appearance order, a leading ./ dropped).
pi_items() {
  {
    awk '/^## Queue/{q=1;next} /^## /{q=0} q && /^- \[.\] /{sub(/^- \[.\] /,""); print $1}' "$1" 2>/dev/null
    grep -oE '^- [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z picked [^ ]+' "$1" 2>/dev/null | awk '{print $4}'
  } | sed 's#^\./##' | awk 'NF && !seen[$0]++'
}

# pi_lane_of <run file> <item> — the lane run id (<run_id>-L<n>, lowest n first)
# whose run file, next to <run file>, has a `picked <item>` Progress line.
pi_lane_of() {
  local dir rid f b
  dir="$(dirname "$1")"; rid="$(basename "$1" .md)"
  for f in "$dir/$rid"-L*.md; do
    b="$(basename "$f" .md)"
    case "${b#"$rid"-L}" in ''|*[!0-9]*) continue ;; esac
    [ -f "$f" ] && [ -r "$f" ] || continue
    if pi_items_picked "$f" | grep -qxF "$2"; then printf '%s\t%s\n' "${b#"$rid"-L}" "$b"; fi
  done | sort -n | head -1 | cut -f2
}

pi_items_picked() {
  grep -oE '^- [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z picked [^ ]+' "$1" 2>/dev/null | awk '{print $4}' | sed 's#^\./##'
}

# pi_lookup <logs dir> <run file> <item> <phase-timing json> <projects dir> — the item's
# sessions and transcripts, as run_sessions.py prints them; non-zero when it cannot run.
pi_lookup() {
  [ -f "$SESSIONS_PY" ] || return 1
  printf '%s' "$4" | python3 "$SESSIONS_PY" lookup --run "$2" --item "$3" --logs-dir "$1" --projects-dir "$5" 2>/dev/null
}

# pi_extract <pi_lookup output> <out file> — append one compact usage record
# per transcript line carrying message.usage; prints the transcript-file count.
# Each record names its instance (the transcript: a main session's cc id, or the
# agent file's `agent-<id>`) and its tool uses as {id, k} — the tool_use id and
# its call kind (PI_KIND_DEFS; null when --call-mix is off), never the command text.
pi_extract() {
  local out="$2" tag kind inst at f n=0
  # fields are split on 0x1f, not on the tab: read folds an empty tab-separated field away
  while IFS=$'\037' read -r tag kind inst at f; do
    [ "$tag" = "transcript" ] || continue
    n=$((n + 1))
    "$JQ" -R -c --arg kind "$kind" --arg at "$at" --arg inst "$inst" "$PI_KIND_DEFS"'
      def n(x): if (x|type) == "number" then x else 0 end;
      fromjson? | objects | select(.type == "assistant") | .message as $m
      | select(($m|type) == "object" and ($m.id|type) == "string" and ($m.usage|type) == "object")
      | {id: $m.id, ts: ((.timestamp // "") | tostring | sub("\\.[0-9]+Z$"; "Z")), kind: $kind, at: $at,
         inst: $inst, final: ($m.stop_reason != null),
         in: n($m.usage.input_tokens), cc: n($m.usage.cache_creation_input_tokens),
         cr: n($m.usage.cache_read_input_tokens), out: n($m.usage.output_tokens),
         tools: [($m.content // []) | arrays | .[] | objects | select(.type == "tool_use")
                 | {id: (if (.id | type) == "string" then .id else "noid:\(.name // "")" end),
                    k: (try call_kind catch "other")}]}
    ' "$f" >> "$out" 2>/dev/null || true
  done < <(printf '%s\n' "$1" | tr '\t' '\037')
  printf '%s' "$n"
}

# The per-item renderer. ONE jq program: de-dup by message.id, build the item and
# phase windows from the phase-timing record + Progress lines, sum each window.
PI_JQ='
def ep: if . == null then null else (try (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) catch null) end;
def secs(a; b): if a == null or b == null then null
  else (a|ep) as $x | (b|ep) as $y | if $x == null or $y == null or $y < $x then null else $y - $x end end;
def fmt(s): if s == null then "not recorded"
  else (s|floor) as $s
  | if $s >= 3600 then "\($s / 3600 | floor)h \(($s % 3600) / 60 | floor)m \($s % 60)s"
    else "\($s / 60 | floor)m \($s % 60)s" end end;
def win(s; e): if s == null or e == null then "not recorded"
  else "\(s[5:10]) \(s[11:19]) → \(if e[0:10] == s[0:10] then e[11:19] else "\(e[5:10]) \(e[11:19])" end)" end;
def ctxof: .in + .cc + .cr;
# (a forked session copies subagent transcripts without their meta.json, so the
# agent type is taken from any copy that has one). One message = ONE call: its tool
# uses are the union of the tool_use blocks on its lines, de-duplicated by tool_use id
# (each streamed content block is its own line), and its instance is the first copy read.
def dedup_by_msg_id: group_by(.id) | map((map(select(.final)) | last) as $f | (map(.ts | select(. != "")) | min) as $t | ((map(.at | select(. != "(unknown)")) | first) // .[0].at) as $a | (map(.tools // []) | add // [] | unique_by(.id)) as $tu | .[0].inst as $in | if $f != null then $f + {ts: $t, at: $a, inst: $in, tools: $tu} else .[0] + {ts: $t, at: $a, inst: $in, tools: $tu, in: (map(.in) | max), cc: (map(.cc) | max), cr: (map(.cr) | max), out: (map(.out) | max)} end);
def rnd: if . == null then "—" else (. + 0.5 | floor) end;
def avg(a; b): if b == 0 then "—" else (a / b + 0.5 | floor) end;
def dec1(x): ((x * 10 + 0.5) | floor) as $t | "\(($t - ($t % 10)) / 10).\($t % 10)";
def pct(a; b): if b == 0 then "—" else "\(dec1(a * 100 / b))%" end;
def first_by_inst: group_by(.inst) | map(sort_by(.ts, .id) | first | ctxof);
($recs | dedup_by_msg_id | map(select((.ts | type) == "string" and .ts != ""))) as $M
| def stats($s; $e):
    [$M[] | select(.ts >= $s and .ts < $e)] as $w
    | ($w | map(select(.kind == "main"))) as $m
    | ($w | map(select(.kind != "main"))) as $a
    | {n: ($w | length), ctx: ($w | map(ctxof) | add // 0), out: ($w | map(.out) | add // 0),
       mctx: ($m | map(ctxof) | add // 0), mout: ($m | map(.out) | add // 0),
       turns: ($m | map(.id) | unique | length),
       peak: ($m | map(ctxof) | max),
       subs: ($a | group_by(.at)
              | map({at: .[0].at, ctx: (map(ctxof) | add), out: (map(.out) | add)}) | sort_by(-.ctx, .at)),
       # model calls: one de-duplicated message each; first call = earliest by timestamp
       mn: ($m | length), an: ($a | length), actx: ($a | map(ctxof) | add // 0),
       mfirst: ($m | sort_by(.ts, .id) | first | if . == null then null else ctxof end),
       afirst: ($a | first_by_inst | if length == 0 then null else add / length end)};
  # a window with a missing or inverted boundary is "not recorded"; one that holds no
  # usage record prints "no usage in window" (never a 0 that reads as a cheap phase).
  # The three model-call cells are appended after the original eight.
  # --json prints the same row as `JSON<TAB>{…}`: $id names the row (step, and n / result /
  # fix_now where the label carries them), a sentinel becomes a status word with null numbers.
  def jrow($id; $s; $e; $wall):
    (if $s == null or $e == null or $e < $s then null else stats($s; $e) end) as $x
    | "JSON\t" + ($id + {status: (if $x == null then "not_recorded" elif $x.n == 0 then "no_usage" else "recorded" end),
        start: (if $x == null then null else $s end), end: (if $x == null then null else $e end),
        wall_seconds: (if $x == null then null else $wall end),
        tokens: (if $x == null or $x.n == 0 then null else
          {context: $x.ctx, context_main: $x.mctx, output: $x.out, output_main: $x.mout,
           turns_main: $x.turns, peak_context_main: $x.peak, calls: $x.n, calls_main: $x.mn,
           by_agent_type: ($x.subs | map({agent_type: .at, context: .ctx, output: .out}))} end)} | tojson);
  def row($id; $label; $s; $e; $wall; $wincell):
    if $json == "1" then jrow($id; $s; $e; $wall)
    elif $s == null or $e == null or $e < $s then
      "| \($label) | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded |"
    else stats($s; $e) as $x
      | if $x.n == 0 then
          "| \($label) | \($wincell) | \(fmt($wall)) | no usage in window | no usage in window | no usage in window | — | — | — | — | — |"
        else "| \($label) | \($wincell) | \(fmt($wall)) | \($x.ctx) (main \($x.mctx)) | \($x.out) (main \($x.mout)) | \($x.turns) | \($x.peak // "—") | \(if ($x.subs | length) == 0 then "—" else ($x.subs | map("\(.at) \(.ctx)/\(.out)") | join("; ")) end) | \($x.n) (main \($x.mn)) | \(avg($x.mctx; $x.mn)) / \(avg($x.actx; $x.an)) | \($x.mfirst | rnd) / \($x.afirst | rnd) |"
        end
    end;
  # --call-mix: one row per agent type over the item window, then one summary line.
  # A call with no tool use is "no tool"; several tool uses split its context evenly.
  def parts: (.tools // []) as $t | ctxof as $c
    | if ($t | length) == 0 then [{k: "no tool", c: $c}] else [$t[] | {k: (.k // "other"), c: ($c / ($t | length))}] end;
  def mixrows($s; $e):
    (call_kinds | length > 0) as $ok
    | [$M[] | select(.ts >= $s and .ts < $e) | . + {grp: (if .kind == "main" then "main" else .at end)}]
    | group_by(.grp)
    | map({grp: .[0].grp, main: (.[0].kind == "main"), ctx: (map(ctxof) | add), n: length,
           inst: (map(.inst) | unique | length), first: (first_by_inst | add / length),
           by: (map(parts[]) | group_by(.k) | map({key: .[0].k, value: (map(.c) | add)}) | from_entries)})
    | sort_by((if .main then 0 else 1 end), -.ctx, .grp)
    | .[]
    | "MIXROW\t| **\($label)** | \(.grp) | \(.inst) | \(.n) | \(dec1(.n / .inst)) | \(.first | rnd) | \(if $ok then (.by as $b | .ctx as $c | [call_kinds[] | pct($b[.] // 0; $c)] | join(" | ")) else "not shown (call_kinds_unreadable)" end) |";
  def mixnote($s; $e):
    (call_kinds | length > 0) as $ok
    | [$M[] | select(.ts >= $s and .ts < $e)] as $w
    | ($w | length) as $n
    | ($w | map(select((.tools // []) | length == 1)) | length) as $one
    | ($w | map(ctxof) | add // 0) as $tot
    | ($w | group_by(.inst)
         | map(sort_by(.ts, .id) | . as $q
               | [range(1; length) | select(($q[.].tools | length) == 1 and ($q[. - 1].tools | length) == 1
                                          and $q[.].tools[0].k == "look-up" and $q[. - 1].tools[0].k == "look-up")
                  | $q[.] | ctxof] | add // 0)
         | add // 0) as $ll
    | "MIXNOTE\t- **\($label)**: single-tool calls \($one) of \($n) (\(pct($one; $n))); a single-tool look-up directly after another single-tool look-up (same transcript): \(if $ok then "\($ll) context tokens (\(pct($ll; $tot)) of the item total \($tot))" else "not shown (call_kinds_unreadable)" end)";
  ($pt.item // {}) as $I
  | $I.pick as $pick | $I.park as $park | $I.autonomous.end as $ra
  | ($prog | map(select(.ts >= $pick))) as $after
  | ([$after[] | select(.text | test("^picked ")) | select((.text | capture("^picked (?<p>\\S+)").p | sub("^\\./"; "")) != $item)] | first | .ts // "9999") as $bound
  | ($after | map(select(.ts < $bound))) as $seg
  | ([$seg[] | select(.text | plan_end)] | first | .ts) as $lp
  # Build end / Phase 4.5 iterations: the hook-written rows phase-timing.sh joins from
  # the item Supervisor session log first (`pr_created`; one code-reviewer span per
  # iteration, ending where the next one starts), the prompt-written Progress lines
  # only when that log has none — a fresh Supervisor phase never writes those lines
  # (pr_created and each span .start/.end are bare ts strings, by construction of the
  # first()/span() helpers in phase-timing.sh; a row object there would read as absent)
  | (def inwin($lo): select(type == "string") | select(. >= $lo) | select($ra == null or . <= $ra);
     ($pt.supervisor // {}) as $S
     | {fin: ([$S.pr_created | inwin($lp // $pick)] | first),
        rev: [($S.phase45_iterations // [])[] | select(.end != null) | select([.start | inwin($lp // $pick)] | length > 0)]}) as $H
  | ($H.fin // ([$seg[] | select(.text | ascii_downcase | test("^finalize:")) | select(.ts >= ($lp // $pick)) | select($ra == null or .ts <= $ra)] | first | .ts)) as $fin
  | (if $H.fin != null and ($H.rev | length) > 0 then
       [$H.rev | range(0; length) as $k | {ts: (if $k + 1 < length then .[$k + 1].start else .[$k].end end), n: "\($k + 1)", hook: true}]
     else
       [$seg[] | select(.text | ascii_downcase | test("^phase 4\\.5 iter [0-9]+")) | select(.ts >= ($fin // $pick)) | select($ra == null or .ts <= $ra)
        | {ts, n: (.text | ascii_downcase | capture("^phase 4\\.5 iter (?<n>[0-9]+)").n)}]
     end) as $iters
  | ($I.owned_drains // []) as $drains
  | (if ($drains | length) > 0 then ($drains | last | .end) else null end) as $decide_s
  # the latest work boundary the item recorded (every phase row ends at or before it).
  # $lp/$fin/$iters/$ra are each the FIRST such line, so the LAST item line of every
  # work kind in the segment is a boundary too — a resume re-pick, its session_id
  # line, a second `ran /autonomous`, a drain or fix-now re-drain start (with or
  # without a recorded end): any of them after the first park means the item worked
  # past it, and none may leave that usage outside the item window silently
  | ([[$lp, "launch-pad saved"], [$fin, "FINALIZE"], ($iters | last | if . == null then [null, ""] else [.ts, "Phase 4.5 iter \(.n)"] end), [$ra, "ran /autonomous"], ($drains | map([.end, "drain \(.result // "end")"]) | .[]),
      ([$seg[] | select(.ts > $pick) | (.text | ascii_downcase) as $t
        | (if ($t | test("^picked ")) then "resume pick"
           elif ($t | test("^session_id ")) then "session_id line"
           elif ($t | test("^ran /autonomous")) then "ran /autonomous"
           elif ($t | test("^owned drain started")) then "drain start"
           elif ($t | plan_end) then "launch-pad saved"
           elif ($t | test("^finalize:")) then "FINALIZE"
           elif ($t | test("^phase 4\\.5 iter [0-9]+")) then "Phase 4.5 iter"
           else null end) as $k
        | select($k != null) | [.ts, $k]] | last // [null, ""])]
     | map(select(.[0] != null)) | sort_by(.[0]) | last) as $l
  # phase-timing.sh `.item.park` is the FIRST parked line; an item parked and then
  # resumed in the same run did work after it, so its token window runs past that park
  # to the first parked line at or after the latest work boundary (else to that boundary)
  | ($park != null and $l != null and $l[0] > $park) as $resumed
  | (if $resumed then ([$seg[] | select(.text | ascii_downcase | test("^parked( |$)")) | select(.ts >= $l[0])] | first | .ts) else $park end) as $park_eff
  | (if $park == null then
       (if $l == null then {e: null, note: ""} else {e: $l[0], note: " (no parked line — to \($l[1]))"} end)
     elif $resumed then
       (if $park_eff != null then {e: $park_eff, note: " (resumed after park — to the later parked line; wall is pick → first park)"}
        else {e: $l[0], note: " (resumed after park — to \($l[1]); wall is pick → first park)"} end)
     else {e: $park, note: ""} end) as $iend
  # transcripts were read but none holds a usage record inside the item window: ONE
  # sentinel line (the caller prints the named reason and a no-number row)
  | if $pick != null and $iend.e != null and $iend.e >= $pick and stats($pick; $iend.e).n == 0 then
      "NO_USAGE_IN_WINDOW\t\($pick)\t\($iend.e)"
    else
    # (the caller turns this sentinel into the named work_after_park stderr reason)
    (if $resumed then "WORK_AFTER_PARK\t\($park)\t\($iend.e)" else empty end),
    row({step: "item", window_note: ($iend.note | if . == "" then null else (sub("^ \\("; "") | sub("\\)$"; "")) end)}; "**\($label)**"; $pick; $iend.e; $I.pick_to_park.seconds; (win($pick; $iend.e) + $iend.note)),
    row({step: "launch_pad"}; "↳ Launch Pad"; $pick; $lp; secs($pick; $lp); win($pick; $lp)),
    row({step: "build"}; "↳ Build"; $lp; $fin; secs($lp; $fin); win($lp; $fin)),
    row({step: "phase_4_5"}; "↳ Phase 4.5"; $fin; $ra; secs($fin; $ra); win($fin; $ra)),
    (range(0; $iters | length) as $k
      | (if $k == 0 then $fin else $iters[$k - 1].ts end) as $s
      | row({step: "phase_4_5_iteration", n: ($iters[$k].n | tonumber)}; "↳ ↳ iter \($iters[$k].n)"; $s; $iters[$k].ts; secs($s; $iters[$k].ts); win($s; $iters[$k].ts))),
    (if ($iters | length) > 0 and $ra != null and ($ra > ($iters | last | .ts)) then
       ($iters | last | .ts) as $s
       | row({step: "phase_4_5_wrap_up"}; "↳ ↳ after iter \($iters | last | .n) \(if ($iters | last | .hook) then "review (last fix + wrap-up)" else "(no iter line)" end)"; $s; $ra; secs($s; $ra); win($s; $ra))
     else empty end),
    (range(0; $drains | length) as $k | $drains[$k] as $d
      | row({step: "drain", n: ($k + 1), result: $d.result, fix_now: ($d.fix_now == true)}; "↳ Drain \($k + 1)\(if $d.fix_now then " (fix-now re-drain)" else "" end)\(if $d.result then " — \($d.result)" else "" end)"; $d.start; $d.end; $d.seconds; win($d.start; $d.end))),
    row({step: "decide"}; "↳ Decide"; $decide_s; $park_eff; secs($decide_s; $park_eff); win($decide_s; $park_eff)),
    # (the caller moves MIXROW / MIXNOTE lines into the call-mix table below the report)
    (if $mix != "1" then empty
     elif $pick == null or $iend.e == null or $iend.e < $pick then "MIXNONE\tnot recorded"
     else mixrows($pick; $iend.e), mixnote($pick; $iend.e) end)
    end
'

per_item_report() {
  local rf="$ID" run_id pt projects tmp pairs="" first_plain="" r lrf lane lane_items="" line
  pt="$(dirname "$0")/phase-timing.sh"
  SESSIONS_PY="$(dirname "$0")/run_sessions.py"
  # the one plan-end matcher (progress-line-match.sh); unreadable ⇒ no Launch Pad boundary, named
  PROGRESS_PLAN_END_JQ=""; . "$(dirname "$0")/progress-line-match.sh" 2>/dev/null
  [ -n "$PROGRESS_PLAN_END_JQ" ] || { PROGRESS_PLAN_END_JQ='def plan_end: false;'
    pi_note "progress_matcher_unreadable — $(dirname "$0")/progress-line-match.sh (Launch Pad and Build spans not recorded)"; }
  # the one call-kind classifier (token-ledger-call-kinds.sh), --call-mix only; unreadable or not
  # functional ⇒ named, and the call mix shows no call-kind share (never a guessed one)
  PI_KIND_DEFS='def call_kind: null; def call_kinds: [];'
  if [ "$CALL_MIX" -eq 1 ]; then
    CALL_KIND_JQ=""
    . "$(dirname "$0")/token-ledger-call-kinds.sh" 2>/dev/null
    if [ -n "$CALL_KIND_JQ" ] && "$JQ" -n -e "$CALL_KIND_JQ"' ({name: "Read"} | call_kind | type == "string") and (call_kinds | type == "array" and length > 0)' >/dev/null 2>&1; then
      PI_KIND_DEFS="$CALL_KIND_JQ"
    else
      pi_note "call_kinds_unreadable — $(dirname "$0")/token-ledger-call-kinds.sh (call-kind shares not shown)"
    fi
  fi
  projects="${PROJECTS_DIR:-${LOOMWRIGHT_CC_PROJECTS_DIR:-$PROJECTS_DEFAULT}}"
  if [ ! -f "$rf" ]; then
    r="$(printf '%s\n' "$ROOTS" | head -1)"
    [ -f "$r/.supervisor/automate/$ID.md" ] && rf="$r/.supervisor/automate/$ID.md"
  fi
  if [ ! -f "$rf" ] || [ ! -r "$rf" ]; then
    pi_note "run_file_unreadable — $ID"
    [ "$JSON" -eq 0 ] || pi_json_error run_file_unreadable
    return 0
  fi
  run_id="$(basename "$rf" .md)"
  tmp="$(mktemp -d 2>/dev/null)" || { pi_note "tmpdir_unavailable — no report"; [ "$JSON" -eq 0 ] || pi_json_error tmpdir_unavailable; return 0; }

  # (root, run file, lane label) pairs: the given run file against the first
  # root that is not a lane of this run; each lane root's own lane run file.
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    lrf="$(lane_run_file "$r" "$run_id")"
    if [ -n "$lrf" ]; then
      [ -f "$lrf" ] || continue
      lane="$("$JQ" -r '.lane // empty | strings' "$r/.supervisor/lane.json" 2>/dev/null)"
      pairs="${pairs}${r}	${lrf}	${lane:-lane}${NL}"
      lane_items="${lane_items}$(pi_items "$lrf")${NL}"
    elif [ -z "$first_plain" ]; then
      first_plain="$r"
    fi
  done <<< "$ROOTS"
  [ -n "$first_plain" ] || first_plain="$(printf '%s\n' "$ROOTS" | head -1)"
  pairs="${first_plain}	${rf}	${NL}${pairs}"

  # --json: the table's lines go nowhere, one object per item goes to items.jsonl (pi_json_item)
  if [ "$JSON" -eq 1 ]; then : > "$tmp/items.jsonl"; exec 3>&1 1>/dev/null; fi
  # pi_json_item <status> [<rows: JSON lines>] — the item's object; reads the loop's locals
  pi_json_item() {
    [ "$JSON" -eq 1 ] || return 0
    printf '%s\n' "${2:-}" | sed -n 's/^JSON	//p' > "$tmp/rows.jsonl"
    "$JQ" -n -c --arg item "$item" --arg lane "$lane" --arg st "$1" --arg inlane "$inlane" --arg logs "$logs_src" \
      --arg ids "$ccids" --argjson n "${nfiles:-0}" --slurpfile rows "$tmp/rows.jsonl" '
      ($rows | map(select(.step == "item")) | first) as $i
      | {item: $item, lane: (if $lane == "" then null else $lane end),
         status: (if $st == "recorded" and $i.status != "recorded" then ($i.status // "not_recorded") else $st end),
         picked_in_lane: (if $inlane == "" then null else $inlane end),
         start: $i.start, end: $i.end, window_note: $i.window_note, wall_seconds: $i.wall_seconds, tokens: $i.tokens,
         phases: ($rows | map(select(.step != "item"))),
         sessions: ($ids | split("\n") | map(select(. != ""))), transcripts: $n,
         logs: (if $logs == "" then null else $logs end)}' >> "$tmp/items.jsonl" 2>/dev/null
  }
  echo "**Run \`$run_id\`** — per-item cost. Every token figure is **real usage** (\`message.usage\` from Claude Code transcripts, each message counted once by \`message.id\`); context = input + cache_creation + cache_read; no dollar figures; the proxy ledger is not mixed in. Phase rows need not add up to their item row: time and tokens in the gaps between phase boundaries belong to no phase."
  echo
  echo "| Item / phase | Window (UTC) | Wall | Context tokens (real usage) | Output tokens (real usage) | Turns (main) | Peak context (real usage, main) | Subagent tokens by type (real usage, context/output) | Model calls (main) | Avg context per call (main / agents) | First-call context (main / agents) |"
  echo "|---|---|---|---|---|---|---|---|---|---|---|"
  local sess_notes="" root prf label item ptj lk logs logs_src ccids nfiles prog recs disp rendered nu_s nu_e inlane
  local mix_rows="" mix_notes="" mix_head mix_dash="" mix_n k
  # call-mix columns come from the classifier's own kind list (one column when it is unreadable)
  if [ "$CALL_MIX" -eq 1 ]; then
    mix_head="$("$JQ" -rn "$PI_KIND_DEFS"' call_kinds | if length == 0 then "Call-kind shares" else join(" | ") end' 2>/dev/null)"
    [ -n "$mix_head" ] || mix_head="Call-kind shares"
    mix_n="$("$JQ" -rn "$PI_KIND_DEFS"' call_kinds | length' 2>/dev/null)"
    case "$mix_n" in ''|*[!0-9]*|0) mix_n=1 ;; esac
    k=0; while [ "$k" -lt $((mix_n + 4)) ]; do mix_dash="$mix_dash — |"; k=$((k + 1)); done
  fi
  # pi_mix_none <label> <reason> — an item with no number in the table: one call-mix row, no number
  pi_mix_none() { [ "$CALL_MIX" -eq 1 ] || return 0; mix_rows="${mix_rows}| **$1** | $2 |${mix_dash}${NL}"; }
  while IFS='	' read -r root prf lane; do
    [ -n "$root" ] && [ -n "$prf" ] || continue
    prog="$tmp/prog.json"
    "$JQ" -R -c 'capture("^- (?<ts>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z) (?<text>.*)$")?' "$prf" 2>/dev/null > "$prog" || : > "$prog"
    while IFS= read -r item; do
      [ -n "$item" ] || continue
      if [ -n "$lane" ]; then disp="[$lane] $item"; else disp="$item"; fi
      ptj=""; inlane=""; ccids=""; nfiles=0; logs="$root/.supervisor/logs"; logs_src=""
      if [ "$JSON" -eq 1 ] && [ -f "$SESSIONS_PY" ]; then
        # the table reads the root's own logs only; --json follows them to where they are
        lk="$(python3 "$SESSIONS_PY" logs-dir --run "$prf" --item "$item" --root "$root" --projects-dir "$projects" 2>/dev/null)"
        case "$lk" in *"	"*) logs_src="${lk%%	*}"; logs="${lk#*	}" ;; esac
      fi
      [ -f "$pt" ] && ptj="$(bash "$pt" --run "$prf" --item "$item" --logs-dir "$logs" 2>/dev/null)"
      if ! printf '%s' "$ptj" | "$JQ" -e '.kind == "item"' >/dev/null 2>&1; then
        pi_note "phase_timing_unavailable — $disp"
        echo "| **$disp** | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded |"
        pi_mix_none "$disp" "not recorded"
        pi_json_item phase_timing_unavailable
        continue
      fi
      if [ "$(printf '%s' "$ptj" | "$JQ" -r '.item.pick // empty')" = "" ]; then
        # an unpicked Queue item the lanes picked is reported under its lane row only
        if [ -z "$lane" ] && grep -qxF "$item" <<<"$lane_items"; then continue; fi
        # a parallel wave's parent: the item was picked by a lane whose run file sits
        # next to this one as <run_id>-L<n>.md (costed there, never "not picked" here)
        [ -z "$lane" ] && inlane="$(pi_lane_of "$prf" "$item")"
        if [ -n "$inlane" ]; then
          pi_note "picked_in_lane — $disp ($inlane)"
          echo "| **$disp** | picked in lane $inlane | not recorded | see lane run $inlane | see lane run $inlane | see lane run $inlane | see lane run $inlane | see lane run $inlane | see lane run $inlane | see lane run $inlane | see lane run $inlane |"
          pi_mix_none "$disp" "see lane run $inlane"
          pi_json_item picked_in_lane
          continue
        fi
        pi_note "not_picked — $disp"
        echo "| **$disp** | not picked | not recorded | not picked | not picked | not picked | not picked | not picked | not picked | not picked | not picked |"
        pi_mix_none "$disp" "not picked"
        pi_json_item not_picked
        continue
      fi
      lk="$(pi_lookup "$logs" "$prf" "$item" "$ptj" "$projects")" \
        || pi_note "session_lookup_unavailable — $SESSIONS_PY (no session or transcript can be named)"
      ccids="$(printf '%s\n' "$lk" | sed -n 's/^id	//p')"
      recs="$tmp/recs.jsonl"; : > "$recs"
      nfiles="$(pi_extract "$lk" "$recs")"
      if [ "${nfiles:-0}" -eq 0 ]; then
        # no transcript at all: a named reason and a row with NO number (a 0
        # would read as a cheap item, a wall time as a costed one)
        if [ -n "$ccids" ]; then
          pi_note "no_transcripts — $disp (session ids tried: $(printf '%s' "$ccids" | tr '\n' ' ' | sed 's/ $//'); none has a transcript under $projects)"
        else
          pi_note "no_transcripts — $disp (no session id recorded for the item: no session_id line, owner file or run-created session)"
        fi
        echo "| **$disp** | no transcripts | no transcripts | no transcripts | no transcripts | no transcripts | no transcripts | no transcripts | — | — | — |"
        pi_mix_none "$disp" "no transcripts"
        pi_json_item no_transcripts
      else
        rendered="$("$JQ" -r -n --argjson pt "$ptj" --slurpfile prog "$prog" --slurpfile recs "$recs" \
          --arg item "$item" --arg label "$disp" --arg mix "$CALL_MIX" --arg json "$JSON" "$PROGRESS_PLAN_END_JQ$PI_KIND_DEFS$PI_JQ" 2>/dev/null)" \
          || rendered="| **$disp** | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded | not recorded |
MIXNONE	not recorded"
        # the call-mix lines leave the table for the call-mix section below it
        mix_rows="${mix_rows}$(printf '%s\n' "$rendered" | sed -n 's/^MIXROW	//p')"
        [ -z "$(printf '%s\n' "$rendered" | sed -n '/^MIXROW	/p')" ] || mix_rows="${mix_rows}${NL}"
        mix_notes="${mix_notes}$(printf '%s\n' "$rendered" | sed -n 's/^MIXNOTE	//p')"
        [ -z "$(printf '%s\n' "$rendered" | sed -n '/^MIXNOTE	/p')" ] || mix_notes="${mix_notes}${NL}"
        if [ -n "$(printf '%s\n' "$rendered" | sed -n '/^MIXNONE	/p')" ]; then pi_mix_none "$disp" "not recorded"; fi
        rendered="$(printf '%s\n' "$rendered" | sed '/^MIX[A-Z]*	/d')"
        case "$rendered" in
          NO_USAGE_IN_WINDOW*)
            # transcripts exist but hold no usage record inside pick -> end: the same
            # no-number treatment as no_transcripts (a 0 would read as a cheap item)
            IFS='	' read -r _ nu_s nu_e <<< "$rendered"
            pi_note "no_usage_in_window — $disp (${nfiles} transcript file(s) read; no assistant message.usage between $nu_s and $nu_e)"
            echo "| **$disp** | no usage in window | no usage in window | no usage in window | no usage in window | no usage in window | no usage in window | no usage in window | — | — | — |"
            pi_mix_none "$disp" "no usage in window"
            pi_json_item no_usage_in_window ;;
          WORK_AFTER_PARK*)
            IFS='	' read -r _ nu_s nu_e <<< "${rendered%%"$NL"*}"
            pi_note "work_after_park — $disp (worked after its first parked line $nu_s; token window runs to $nu_e)"
            printf '%s\n' "${rendered#*"$NL"}"
            pi_json_item recorded "$rendered" ;;
          JSON*) pi_json_item recorded "$rendered" ;;
          *) [ -z "$rendered" ] || printf '%s\n' "$rendered"
             pi_json_item not_recorded ;;
        esac
      fi
      sess_notes="${sess_notes}- \`$disp\`: session ids tried $(printf '%s' "$ccids" | awk 'NF{printf "%s%s", (n++ ? ", " : ""), $0}') — ${nfiles:-0} transcript file(s)${NL}"
    done < <(pi_items "$prf")
  done <<< "$pairs"
  if [ "$JSON" -eq 1 ]; then
    exec 1>&3 3>&-
    "$JQ" -n -c --arg run "$run_id" --slurpfile items "$tmp/items.jsonl" \
      '{schema_version: 1, status: "ok", error: null, run_id: $run, items: $items}' 2>/dev/null || pi_json_error report_failed
    rm -rf "$tmp" 2>/dev/null
    return 0
  fi
  if [ -n "$sess_notes" ]; then
    echo
    printf '%s' "$sess_notes"
  fi
  if [ "$CALL_MIX" -eq 1 ]; then
    echo
    echo "**Call mix** (\`--call-mix\`) — per item and agent type over the item window (\`main\` = the main thread). One call = one model message, counted once by \`message.id\`; an instance is one transcript. Each kind cell is that agent type's share of context tokens; a call with several tool uses splits its context evenly across their kinds, a call with none is \`no tool\`. Kinds and their matching rules: \`token-ledger-call-kinds.sh\` (a heuristic, by tool name and Bash command text)."
    echo
    echo "| Item | Agent type | Instances | Calls | Calls per instance | First-call context (mean) | $mix_head |"
    printf '|---|---|---|---|---|---|'; k=0; while [ "$k" -lt "$mix_n" ]; do printf -- '---|'; k=$((k + 1)); done; echo
    printf '%s' "$mix_rows"
    if [ -n "$mix_notes" ]; then
      echo
      printf '%s' "$mix_notes"
    fi
  fi
  rm -rf "$tmp" 2>/dev/null
  return 0
}

if [ "$MODE" = "per-item" ]; then
  per_item_report
  exit 0
fi

while IFS= read -r ROOT; do
  [ -n "$ROOT" ] || continue
  LOG_DIR="${ROOT}/.supervisor/logs"
  case "$MODE" in
    session)
      sum_session_file "${LOG_DIR}/${ID}.jsonl" || true
      ;;
    run-id)
      RUNFILE=""
      if [ -f "$ID" ]; then
        RUNFILE="$ID"
      elif [ -f "${ROOT}/.supervisor/automate/${ID}.md" ]; then
        RUNFILE="${ROOT}/.supervisor/automate/${ID}.md"
      else
        RUNFILE="$(lane_run_file "$ROOT" "$ID")"
        [ -f "$RUNFILE" ] || RUNFILE=""
      fi
      [ -n "$RUNFILE" ] && [ -r "$RUNFILE" ] || continue
      SESSIONS="$(grep -oE 'session_id [A-Za-z0-9_-]+' "$RUNFILE" 2>/dev/null | awk '{print $2}' | env LC_ALL=C sort -u || true)"
      [ -n "$SESSIONS" ] || continue
      while IFS= read -r sid; do
        [ -n "$sid" ] || continue
        sum_session_file "${LOG_DIR}/${sid}.jsonl" || true
      done <<< "$SESSIONS"
      ;;
  esac
done <<< "$ROOTS"

if [ "$ANY_READABLE" -eq 1 ]; then
  print_result
else
  emit_zero
fi

exit 0
