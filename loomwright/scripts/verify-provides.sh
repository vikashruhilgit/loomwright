#!/usr/bin/env bash
# verify-provides.sh — the ONE deterministic implementation of the three `provides:` checks
# (`file` / `symbol` / `type`) that every consumer of a WORKER_RESULT runs against the tree the
# worker wrote to. Disk is authoritative: the worker's self-reported `outputs_verified` /
# `outputs_gap` is an INPUT it cross-checks (and records a `provides_mismatch` on), never the
# thing that decides the gate.
#
# Usage:
#   verify-provides.sh <brief> <subtask-id> [--root <dir>]     # default --root .; ONE summary line
#   verify-provides.sh --verbose <brief> <subtask-id> [--root <dir>]   # the JSON object (consumers)
#   verify-provides.sh <brief> <subtask-id> --parse-only        # anchor/contract parse only, no disk checks
#   verify-provides.sh --kind-table                            # print the 3-row markdown check table
#
# <subtask-id> is the bare token the brief's contract anchor names — the `N` in `# Subtask N …` /
# `### Subtask N …` / `subtask_N:` (`1`, `12`; on the Single-Agent Path the brief's single anchor,
# `1`). It is NOT the state.md task_id, a Beads id or a slug: those return `subtask_not_found`,
# which every consumer routes to a checkpoint (D1) — so the stderr line for that reason lists the
# anchors the brief actually carries.
#
# `--parse-only` (Launch Pad's pre-review anchor check — skills/supervisor-readiness/launch-pad/plan-review.md): runs the
# SAME parser but no disk check, printing {"subtask_id":"<id>","status":"parsed","provides_count":N,
# "source":"verify-provides.sh"} or the usual `unverifiable` object. It answers "can the gate find
# this subtask's contract?" before any file exists — the question Plan Reviewer (no Bash) cannot run.
# When an entry's `kind`, `path` or `name` cannot be read faithfully (an unterminated quote, or
# non-space text between the closing quote and the next `,`/`}`), the object gains an additive
# `parse_warnings` array of strings, one per affected field, in kind/path/name order:
# "<path>: <field> checked as `<reading>` (<why>)" — Plan Reviewer Criterion 12 blocks on it. With
# no such field the key is absent and the object is unchanged.
#
# Default output (ONE line on stdout, always exit 0) — for a reader that needs only status, gap, reason:
#   verify-provides: subtask <id> <verified|gap|unverifiable> — present <P>/<T>[, gap <outputs_gap>][, reason <reason>]
# --verbose output (ONE JSON object on stdout, always exit 0) — what every consumer that reads the
# records, `check_run`, `reason` or `source` passes (agents/execute-manager.md, supervisor.md, worker.md):
#   {"subtask_id":"<id>",
#    "outputs_verified":[{"kind":..,"path":..,"name"?:..,"status":"present"|"missing","check_run":"<command> (exit N)"}],
#    "outputs_gap":"<path or path:name, comma-separated, or \"\">",
#    "source":"verify-provides.sh"}
#   — `outputs_gap` is byte-identical to the worker's own format (agents/worker.md Step 5.5 item 4:
#   "src/foo.ts:Bar, src/baz.ts"). When the brief cannot be read, the subtask is not in it, or it has
#   no contract block at all:
#   {"subtask_id":"<id>","status":"unverifiable","reason":"brief_unreadable"|"subtask_not_found"|"no_contracts","source":"verify-provides.sh"}
#   plus the reason on stderr. A missing `jq` is a fourth reason, `jq_missing`, and a malformed
#   invocation (`--root` with no value, or an empty `--root`) is a fifth, `bad_args` — the arg
#   parser's own early exit keeps the contract rather than printing nothing. Both may be emitted
#   before jq is known, so they share the ONE shell-templated object shape in this file (`bad_args`
#   uses `jq --arg` when jq is present); it carries `subtask_id` only when the id matches
#   ^[[:alnum:]_-]+$, otherwise the key is omitted (argv is caller text and must never reach the
#   JSON unescaped). Every other object is built with `jq --arg`. `--kind-table` and `--help` are
#   the two documented non-JSON modes besides the default line (a human asked for text; no consumer
#   passes them). `--parse-only` / `--kind-table` print the same bytes with or without `--verbose`.
#
# Failure-mode split (CLAUDE.md §"Failure-Mode Invariants"): this script is a fail-SAFE EMITTER —
# it always exits 0, never writes, never `cd`s into --root, never executes brief content (no eval /
# source). Its CONSUMERS fail CLOSED: a `missing` item, or an `unverifiable` result the consumer
# cannot route, reaches the existing adjudication EXECUTE_CHECKPOINT (agents/execute-manager.md
# §"v12 outputs_verified gate"; agents/supervisor.md Single-Agent / Sequential gates). Decision D1
# (brief 2026-09-13-manager-reverifies-provides): `brief_unreadable` / `subtask_not_found` /
# `jq_missing` / `bad_args` ⇒ checkpoint on every path; `no_contracts` ⇒ checkpoint on the `job:` path unless the
# brief's `## Environment` declares `legacy_brief: true`, and on legacy / no-brief runs the consumer
# records `provides_unverifiable` and falls through to the worker's self-report (Plan Reviewer
# Criterion 12's own opt-out, reused — not a new flag).
#
# Brief parser tolerance (measured over real Launch Pad briefs): the contracts heading is matched
# case-insensitively at ANY `#` depth, the YAML may sit in a ```yaml fence or be raw, and a
# subtask is anchored by a `# Subtask N …` YAML comment, a `### Subtask N …` markdown heading, or a
# `subtask_N:` key. A key-form anchor needs a DIGIT after `subtask` — `subtask_id:` / `subtask_title:`
# / `subtasks:` are ordinary keys, never anchors (a `subtask_id: <slug>` line under `# Subtask 1` used
# to register as an anchor for subtask "id" and end the real block — 2026-09-26, six briefs). Legacy
# fallback: a brief with NO anchor at all and exactly ONE `subtask_id:` key anchors that block as
# subtask `1` (the Single-Agent Path's id — unambiguous); two or more such keys with no anchors is
# ambiguous and stays `subtask_not_found`. An anchor with no `provides:` key under it is
# `no_contracts`, never an empty list (that was a vacuous `outputs_verified: []` pass). Entries are `- {kind: "file", path: "x", name: "y"}` (quotes optional, trailing
# `# comment` after the closing `}` stripped). Inside double quotes `\"` is a literal `"` and `\\` one
# `\` (every other backslash is kept as written); single quotes have no escapes. The `provides:` list ends at the next top-level key
# (`requires:` / `lanes:` / `external_requires:`), the next anchor, a heading, or the fence end.
# `provides: []` — or a `provides:` with no parsable entries — yields `[]` + `""` (logged to stderr).
# When the same anchor appears twice (a prose `### Subtask 1` section and a `# Subtask 1` contract
# comment), the first occurrence that carries a `provides:` key wins.
#
# HONEST LIMITS: the `symbol` check is `grep -nE -- '<escaped name>'` over the whole file — any line
# containing the name passes, including a comment or a prose mention; there is no semantic check
# and no "is it exported / is it the right kind" check. `type` is the same grep with a keyword
# prefix. Portable ERE only (no `\s` / `\b`); bash 3.2 / BSD userland safe.
#
# Co-located static suite: test-verify-provides.sh.

set -uo pipefail

SELF="verify-provides.sh"

# ---------------------------------------------------------------------------
# --kind-table — the single source of the three check rows. docs/RESULT_SCHEMAS.md carries the ONE
# committed copy between <!-- kind-table:begin --> / <!-- kind-table:end --> (byte-for-byte, gated by
# the test suite); agents/worker.md and agents/execute-manager.md point here instead of restating.
# Builtins only (printf) so it also works on a jq-less / PATH-less host.
# ---------------------------------------------------------------------------
print_kind_table() {
  printf '%s\n' \
    '| `kind` | Verification command | PRESENT condition |' \
    '|--------|----------------------|-------------------|' \
    '| `file` | `test -f <root>/<path>` | exit 0 |' \
    '| `symbol` | `grep -nE -- '"'"'<escaped name>'"'"' <root>/<path>` | any match (exit 0) |' \
    '| `type` | `grep -nE -- '"'"'(type\|interface\|class\|enum)[[:space:]]+<escaped name>([^[:alnum:]_]\|$)'"'"' <root>/<path>` | any match (exit 0) |'
}

# ---------------------------------------------------------------------------
# Arg parse
# ---------------------------------------------------------------------------
brief=""
id=""
root="."
have_brief=0
have_id=0
parse_only=0
verbose=0
bad_args=""
while [ $# -gt 0 ]; do
  case "$1" in
    --kind-table) print_kind_table; exit 0 ;;
    --root)
      if [ $# -lt 2 ]; then bad_args="--root needs a directory argument"; break; fi
      root="$2"; shift 2 ;;
    --root=*) root="${1#--root=}"; shift ;;
    --parse-only) parse_only=1; shift ;;
    --verbose) verbose=1; shift ;;   # before `*)`, which would read it as the brief path
    -h|--help)
      printf 'usage: %s [--verbose] <brief> <subtask-id> [--root <dir>] [--parse-only] | --kind-table\n' "$SELF" >&2
      exit 0 ;;
    *)
      if [ "$have_brief" -eq 0 ]; then brief="$1"; have_brief=1
      elif [ "$have_id" -eq 0 ]; then id="$1"; have_id=1
      else printf '%s: unexpected argument %s (ignored)\n' "$SELF" "$1" >&2
      fi
      shift ;;
  esac
done
# An EMPTY --root ("" or --root=) is bad_args, not "/" — silently rooting every check at the
# filesystem root would mint `missing` (or a false `present` for absolute paths) with no signal.
[ -z "$bad_args" ] && [ -z "$root" ] && bad_args="--root must not be empty"
root="${root%/}"
[ -z "$root" ] && root="/"

# ---------------------------------------------------------------------------
# The terse default line (no --verbose, no --parse-only). Builtins only, so the jq-less path has it.
# $1 = verified|gap|unverifiable, $2 = present, $3 = total, $4 = outputs_gap, $5 = reason.
# ---------------------------------------------------------------------------
emit_summary() {
  sline="verify-provides: subtask ${id:-?} $1 — present $2/$3"
  [ -n "$4" ] && sline="$sline, gap $4"
  [ -n "$5" ] && sline="$sline, reason $5"
  printf '%s\n' "${sline//[$'\n\r']/ }"   # argv-borne id: still ONE line
  exit 0
}
json_out() { [ "$verbose" -eq 1 ] || [ "$parse_only" -eq 1 ]; }

# ---------------------------------------------------------------------------
# The ONE shell-templated object shape (used only when jq may be absent). Builtins only.
# ---------------------------------------------------------------------------
emit_templated() {
  # $1 = reason (a fixed literal from this file, never caller text). subtask_id is carried only when
  # the id matches the allowlist — argv is caller text and must never reach the JSON unescaped.
  json_out || emit_summary unverifiable 0 0 "" "$1"
  case "$id" in
    ''|*[![:alnum:]_-]*)
      printf '{"status":"unverifiable","reason":"%s","source":"%s"}\n' "$1" "$SELF" ;;
    *)
      printf '{"subtask_id":"%s","status":"unverifiable","reason":"%s","source":"%s"}\n' "$id" "$1" "$SELF" ;;
  esac
  exit 0
}

# ---------------------------------------------------------------------------
# bad_args — the arg parser's own early exit keeps the contract (ONE JSON object, exit 0).
# ---------------------------------------------------------------------------
if [ -n "$bad_args" ]; then
  printf '%s: unverifiable — bad_args (%s)\n' "$SELF" "$bad_args" >&2
  json_out || emit_summary unverifiable 0 0 "" "bad_args"
  if command -v jq >/dev/null 2>&1; then
    jq -n -c --arg id "$id" --arg s "$SELF" \
      '{status: "unverifiable", reason: "bad_args", source: $s} + (if $id == "" then {} else {subtask_id: $id} end)'
    exit 0
  fi
  emit_templated "bad_args"
fi

# ---------------------------------------------------------------------------
# jq presence
# ---------------------------------------------------------------------------
if ! command -v jq >/dev/null 2>&1; then
  printf '%s: unverifiable — jq_missing (jq is required to build the result object)\n' "$SELF" >&2
  emit_templated "jq_missing"
fi

emit_unverifiable() {
  # $1 = reason
  printf '%s: unverifiable — %s (brief=%s subtask=%s)\n' "$SELF" "$1" "$brief" "$id" >&2
  json_out || emit_summary unverifiable 0 0 "" "$1"
  jq -n -c --arg id "$id" --arg r "$1" --arg s "$SELF" \
    '{subtask_id: $id, status: "unverifiable", reason: $r, source: $s}'
  exit 0
}

# ---------------------------------------------------------------------------
# Brief readable?
# ---------------------------------------------------------------------------
if [ "$have_brief" -eq 0 ] || [ "$have_id" -eq 0 ]; then
  printf 'usage: %s [--verbose] <brief> <subtask-id> [--root <dir>] [--parse-only] | --kind-table\n' "$SELF" >&2
  emit_unverifiable "brief_unreadable"
fi
if [ ! -f "$brief" ] || [ ! -r "$brief" ]; then
  emit_unverifiable "brief_unreadable"
fi

# ---------------------------------------------------------------------------
# ONE awk pass over the brief. Prints a first status line — FOUND / EMPTY / NOT_FOUND<TAB><anchors
# seen> / NO_CONTRACTS — then, for FOUND, one `kind<TAB>path<TAB>name<TAB>kind-warn<TAB>path-warn<TAB>
# name-warn` line per provides entry (a warning column is empty unless field() could not read that
# field faithfully; warnings are fixed texts, never containing a TAB).
# The id is passed as DATA (-v) and matched with index()/substr(), never interpolated into a regex.
# ---------------------------------------------------------------------------
parse_brief() {
  # $1 = wanted id, $2 = sidmode (1 = the lone-`subtask_id:` legacy fallback: that key IS the anchor)
  awk -v want="$1" -v sidmode="${2:-0}" '
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    # id_here(rest): rest (lowercased) starts with the wanted id, followed by a non-alnum or end.
    function id_here(rest,   c) {
      if (index(rest, lwant) != 1) return 0
      c = substr(rest, length(lwant) + 1, 1)
      if (c ~ /[[:alnum:]]/) return 0
      return 1
    }
    # note_anchor(line, pos): remember the ORIGINAL-case token an anchor names (for the
    # subtask_not_found stderr line); the umbrella headings are not subtask anchors.
    function note_anchor(line, pos,   o, l) {
      o = substr(line, pos)
      if (!match(o, /^[[:alnum:]_-]+/)) return
      o = substr(o, RSTART, RLENGTH); l = tolower(o)
      if (l == "contracts" || l == "structure" || (o in seen)) return
      seen[o] = 1; anchors = (anchors == "" ? o : anchors ", " o)
    }
    # anchor_kind(line): 0 = not an anchor; 1 = anchor for SOME subtask; 2 = anchor for OURS.
    # Forms: `# Subtask N …` (YAML comment) / `### Subtask N …` (heading) / `subtask_N:` (key).
    # `subtask_<non-digit>` (`subtask_id:`, `# subtask_title`) is never an anchor in any form; the
    # key form additionally needs a digit, so `subtasks:` / `subtask id:` are plain keys too.
    function anchor_kind(line,   t, rest, pos) {
      t = tolower(line)
      if (sidmode && t ~ /^[[:space:]]*subtask_id[[:space:]]*:/) return 2
      if (t ~ /^[[:space:]]*(#+[[:space:]]*)?subtask_[^0-9]/) return 0
      if (match(t, /^[[:space:]]*#+[[:space:]]*subtask[[:space:]_-]*[[:alnum:]]/)) {
        pos = RSTART + RLENGTH - 1; rest = substr(t, pos)
        note_anchor(line, pos)
        return id_here(rest) ? 2 : 1
      }
      if (match(t, /^[[:space:]]*subtask[[:space:]_-]*[0-9]/)) {
        pos = RSTART + RLENGTH - 1; rest = substr(t, pos)
        if (rest !~ /^[^:]*:/) return 0
        note_anchor(line, pos)
        return id_here(rest) ? 2 : 1
      }
      return 0
    }
    # field(entry, key): value of `key: value` inside a flow mapping; quotes optional. Double quotes:
    # `\"` reads as `"`, `\\` as ONE `\`, any other `\x` is kept as both characters, and the value ends
    # at the first UNESCAPED `"`. Single quotes: no escapes, the value ends at the next `\047`. No
    # closing quote ⇒ the rest, trimmed. Sets fwarn to "unterminated quote" / "text after the closing
    # quote" (non-space text before the next `,`/`}`) when the reading may not be what the author meant.
    function field(entry, key,   rest, q, v, i, L, c, d, tail) {
      fwarn = ""
      if (!match(entry, "(^|[{,])[[:space:]]*" key "[[:space:]]*:[[:space:]]*")) return ""
      rest = substr(entry, RSTART + RLENGTH)
      q = substr(rest, 1, 1)
      if (q == "\"" || q == "\047") {
        v = ""; L = length(rest)
        for (i = 2; i <= L; i++) {
          c = substr(rest, i, 1)
          if (c == q) {
            tail = substr(rest, i + 1)
            if (match(tail, /[,}]/)) tail = substr(tail, 1, RSTART - 1)
            if (tail ~ /[^[:space:]]/) fwarn = "text after the closing quote"
            return v
          }
          if (q == "\"" && c == "\\" && i < L) {
            d = substr(rest, i + 1, 1)
            if (d == "\"" || d == "\\") { v = v d; i++; continue }   # escape-pair (mutation-control anchor)
          }
          v = v c
        }
        fwarn = "unterminated quote"
        return trim(substr(rest, 2))
      }
      v = rest
      if (match(v, /[,}]/)) v = substr(v, 1, RSTART - 1)
      return trim(v)
    }
    BEGIN { lwant = tolower(want); infence = 0; inside = 0; inprov = 0; found = 0; sawprov = 0; any = 0; n = 0; empty = 0; anchors = ""; sidn = 0; sids = "" }
    {
      line = $0
      # Fence toggle. Closing the fence while inside our block ends the provides list.
      if (line ~ /^[[:space:]]*(```|~~~)/) {
        if (infence) { infence = 0; if (inside) { inside = 0; inprov = 0 } }
        else { infence = 1 }
        next
      }
      t = tolower(line)
      if (!infence && t ~ /^#+[[:space:]]*subtask[[:space:]]+contracts/) { any = 1 }
      if (t ~ /^[[:space:]]*provides[[:space:]]*:/) any = 1
      if (t ~ /^[[:space:]]*subtask_id[[:space:]]*:/) {
        sidn++; v = line; sub(/^[^:]*:[[:space:]]*/, "", v); v = trim(v); gsub(/\t/, " ", v)
        sids = (sids == "" ? v : sids ", " v)
      }
      ak = anchor_kind(line)
      if (!infence && line ~ /^#+[[:space:]]/ && ak == 0) {
        # a markdown heading outside a fence ends our block
        if (inside) { inside = 0; inprov = 0 }
        next
      }
      if (ak == 2 && !sawprov) { found = 1; inside = 1; inprov = 0; next }
      if (ak >= 1 && inside) { inside = 0; inprov = 0; next }
      if (!inside) next
      if (!inprov) {
        if (t ~ /^[[:space:]]*provides[[:space:]]*:/) {
          inprov = 1; sawprov = 1
          rest = line; sub(/^[[:space:]]*[Pp][Rr][Oo][Vv][Ii][Dd][Ee][Ss][[:space:]]*:[[:space:]]*/, "", rest)
          if (rest ~ /^\[[[:space:]]*\]/) { empty = 1; inside = 0; inprov = 0 }
        }
        next
      }
      # inside provides:
      if (line ~ /^[[:space:]]*-[[:space:]]*\{/) {
        entry = line
        sub(/^[[:space:]]*-[[:space:]]*/, "", entry)
        if (match(entry, /\}[[:space:]]*#/)) entry = substr(entry, 1, RSTART)
        else if (match(entry, /\}[^}]*$/)) entry = substr(entry, 1, RSTART)
        # every field() call resets fwarn, so read it after EACH call
        k = field(entry, "kind"); kw = fwarn; p = field(entry, "path"); pw = fwarn; nm = field(entry, "name"); nw = fwarn
        gsub(/\t/, " ", k); gsub(/\t/, " ", p); gsub(/\t/, " ", nm)
        if (k != "" || p != "") { n++; out[n] = k "\t" p "\t" nm "\t" kw "\t" pw "\t" nw }
        next
      }
      if (line ~ /^[[:space:]]*#/ || line ~ /^[[:space:]]*$/) next   # comment / blank inside the list
      if (line ~ /^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*[[:space:]]*:/) { inside = 0; inprov = 0; next }  # next top-level key
      next
    }
    END {
      if (!found) { print (any ? "NOT_FOUND\t" anchors "\t" sidn "\t" sids : "NO_CONTRACTS"); exit 0 }
      if (!sawprov) { print "NO_PROVIDES"; exit 0 }
      if (n == 0) { print "EMPTY"; exit 0 }
      print "FOUND"
      for (i = 1; i <= n; i++) print out[i]
    }
  ' "$brief"
}

# ere_escape — make a literal name safe for `grep -E`. bash 3.2 / BSD sed safe: backslashes doubled
# first, then every other ERE special escaped via a bracket expression with `]` first. `.` must NOT
# directly follow `[` — BSD sed reads `[.` as the start of a collating symbol and errors out.
ere_escape() {
  printf '%s\n' "$1" | sed -e 's/\\/\\\\/g' -e 's/[][*.^$+?(){}|]/\\&/g'
}

# grep_literal <pattern> <file> — sets rc; an EMPTY pattern is refused (grep -E '' matches every
# line, which would turn an escaping failure or an empty name into a silent false `present`).
grep_literal() {
  if [ -z "$1" ]; then rc=1; return; fi
  grep -nE -- "$1" "$2" >/dev/null 2>&1; rc=$?
}

TAB="$(printf '\t')"
# take_col — pop the first TAB-separated column of $cols into $col. Parameter expansion, not
# `IFS=$TAB read` (tab is IFS-whitespace: read collapses empty columns); a missing column reads empty.
take_col() {
  col="${cols%%"$TAB"*}"
  if [ "$col" = "$cols" ]; then cols=""; else cols="${cols#*"$TAB"}"; fi
}
status=""
anchors=""
sid_n=0
sid_list=""
count=0
entries='[]'
warns='[]'
gap=""
line_no=0
parse_ok=1
total=0
present=0

parsed="$(parse_brief "$id" 0)"
first="${parsed%%$'\n'*}"
case "$first" in
  NOT_FOUND*)
    # parameter expansion, not `IFS=$TAB read`: tab is IFS-whitespace, so read collapses an EMPTY
    # anchors field and shifts sid_n into it
    rest="${first#*"$TAB"}"; anchors="${rest%%"$TAB"*}"
    rest="${rest#*"$TAB"}"; sid_n="${rest%%"$TAB"*}"; sid_list="${rest#*"$TAB"}"
    case "$sid_n" in ''|*[!0-9]*) sid_n=0 ;; esac
    # Legacy fallback (header above): no anchor at all + exactly ONE `subtask_id:` key ⇒ that block
    # is subtask 1. Anything else stays not-found — never guess among several blocks.
    if [ -z "$anchors" ] && [ "$sid_n" -eq 1 ] && [ "$id" = "1" ]; then
      printf '%s: no `# Subtask N` anchor; lone `subtask_id: %s` block anchored as subtask 1 (add `# Subtask 1` to the brief)\n' "$SELF" "$sid_list" >&2
      parsed="$(parse_brief "$id" 1)"
    fi
    ;;
esac

while IFS= read -r line; do
  line_no=$((line_no + 1))
  if [ "$line_no" -eq 1 ]; then
    status="${line%%"$TAB"*}"
    continue
  fi
  cols="$line"
  take_col; kind="$col"; take_col; path="$col"; take_col; name="$col"
  take_col; kwarn="$col"; take_col; pwarn="$col"; take_col; nwarn="$col"
  if [ "$parse_only" -eq 1 ]; then count=$((count + 1)); fi
  # one stderr note (and, --parse-only, one parse_warnings item) per field read unfaithfully
  for fld in kind path name; do
    case "$fld" in
      kind) fval="$kind"; fwarn="$kwarn" ;;
      path) fval="$path"; fwarn="$pwarn" ;;
      *)    fval="$name"; fwarn="$nwarn" ;;
    esac
    [ -n "$fwarn" ] || continue
    printf '%s: entry %s (%s) %s read as `%s` (%s) — check the quoting\n' "$SELF" "$path" "$kind" "$fld" "$fval" "$fwarn" >&2
    if [ "$parse_only" -eq 1 ]; then
      warns="$(jq -c --arg w "$path: $fld checked as \`$fval\` ($fwarn)" '. + [$w]' <<<"$warns")" || parse_ok=0
    fi
  done
  if [ "$parse_only" -eq 1 ]; then continue; fi

  case "$path" in
    /*) full="$path" ;;
    *)  full="$root/$path" ;;
  esac

  rc=0
  check_run=""
  case "$kind" in
    file)
      test -f "$full"; rc=$?
      check_run="test -f $full (exit $rc)"
      ;;
    symbol|type)
      esc="$(ere_escape "$name")"
      if [ -z "$name" ] || [ -z "$esc" ]; then
        rc=1
        check_run="grep -nE -- '' $full refused: empty name or escape failure (exit 1)"
        printf '%s: entry %s (%s) has an empty/unescapable name — reported missing\n' "$SELF" "$path" "$kind" >&2
      else
        if [ "$kind" = "symbol" ]; then pat="$esc"
        else pat="(type|interface|class|enum)[[:space:]]+${esc}([^[:alnum:]_]|\$)"
        fi
        grep_literal "$pat" "$full"
        check_run="grep -nE -- '$pat' $full (exit $rc)"
      fi
      ;;
    *)
      rc=1
      check_run="unsupported kind '$kind' (exit 1)"
      printf '%s: entry %s has unsupported kind %s — reported missing\n' "$SELF" "$path" "$kind" >&2
      ;;
  esac

  if [ "$rc" -eq 0 ]; then st="present"; present=$((present + 1)); else st="missing"; fi
  total=$((total + 1))

  entries="$(jq -c --arg k "$kind" --arg p "$path" --arg n "$name" --arg s "$st" --arg c "$check_run" \
    '. + [ ({kind: $k, path: $p} + (if $k == "file" then {} else {name: $n} end) + {status: $s, check_run: $c}) ]' \
    <<<"$entries")" || parse_ok=0

  if [ "$st" = "missing" ]; then
    if [ "$kind" = "file" ]; then item="$path"; else item="$path:$name"; fi
    gap="${gap:+$gap, }$item"
  fi
done <<<"$parsed"

case "$status" in
  NO_CONTRACTS) emit_unverifiable "no_contracts" ;;
  NO_PROVIDES)
    printf '%s: subtask %s anchor found but no provides: key under it (not an empty list)\n' "$SELF" "$id" >&2
    emit_unverifiable "no_contracts"
    ;;
  NOT_FOUND)
    printf '%s: subtask %s not in brief — anchors found: %s\n' "$SELF" "$id" "${anchors:-(none)}" >&2
    if [ "$sid_n" -gt 0 ]; then
      printf '%s: the brief carries %s `subtask_id:` key(s) (%s) — a slug key is not an anchor; anchor each contract block with `# Subtask N`\n' "$SELF" "$sid_n" "$sid_list" >&2
    fi
    emit_unverifiable "subtask_not_found"
    ;;
  EMPTY)
    printf '%s: subtask %s has an empty provides: list (nothing to verify)\n' "$SELF" "$id" >&2
    entries='[]'; gap=""
    ;;
  FOUND) ;;
  *)            emit_unverifiable "brief_unreadable" ;;
esac

if [ "$parse_only" -eq 1 ]; then
  if [ "$parse_ok" -ne 1 ]; then
    printf '%s: internal jq error while building parse_warnings\n' "$SELF" >&2
    emit_unverifiable "brief_unreadable"
  fi
  # parse_warnings is additive and present ONLY when a field could not be read faithfully, so a clean
  # brief prints the same object byte-for-byte as before the key existed.
  jq -n -c --arg id "$id" --argjson c "$count" --arg s "$SELF" --argjson pw "$warns" \
    '{subtask_id: $id, status: "parsed", provides_count: $c, source: $s}
     + (if ($pw | length) > 0 then {parse_warnings: $pw} else {} end)'
  exit 0
fi

if [ "$parse_ok" -ne 1 ]; then
  printf '%s: internal jq error while building outputs_verified\n' "$SELF" >&2
  emit_unverifiable "brief_unreadable"
fi

if [ "$verbose" -ne 1 ]; then
  if [ -z "$gap" ]; then emit_summary verified "$present" "$total" "" ""; fi
  emit_summary gap "$present" "$total" "$gap" ""
fi
jq -n -c --arg id "$id" --argjson ov "$entries" --arg gap "$gap" --arg s "$SELF" \
  '{subtask_id: $id, outputs_verified: $ov, outputs_gap: $gap, source: $s}'
exit 0
