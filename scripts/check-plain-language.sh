#!/usr/bin/env bash
# check-plain-language.sh — CI gate (ratchet): unexplained internal terms in the fixed messages
# the plugin prints for the owner may only go down.
#
# WHY: the plain-language rule and its glossary (loomwright/skills/plain-language/) say how to
# word owner-facing text, and the start-of-session notices were rewritten to follow them, but
# nothing stopped the next change from adding "drain", "park" or "READY" to a hook message with no
# explanation. This gate counts glossary terms used without an explanation in the fixed text of
# the surface files below, per file, against a committed baseline that may only go down.
#
# THE METHOD — the one definition of owner text vs machine-read text (the self-test drives the
# gate and never restates it):
#   1. SURFACES (which files).
#      (a) every script the plugin's hook file runs: loomwright/hooks/hooks.json is read LIVE with
#          jq on every run; every `…/scripts/<name>` named in any `.command` string maps to
#          loomwright/scripts/<name>. A new hook script is counted with no list edit here.
#      (b) the start-of-session relay table, SESSION_START_CALLS below: ONE row for every sibling
#          loomwright/scripts/<name>.sh named on a non-comment line of
#          loomwright/scripts/session-resume.sh, classed as `surface:<file>` (its printed line is
#          passed to the owner as is; <file> is the file that prints it) or `out-of-scope:<reason>`.
#          The `surface:` files join the scanned set. The self-test fails when session-resume.sh
#          names a sibling with no row, so a newly called helper must be classified.
#      Agent, command and skill prompts are never surfaces.
#   2. OWNER TEXT (which part of a line). In a `.sh` file: (a) double-quoted literals, and (b)
#      single-quoted literals that are PRINTED text — the format argument of `printf` and the
#      arguments of `echo` (the repo's main idiom for owner notices). Any other single-quoted
#      shell text (jq / awk / sed / grep / `python3 -c` program text) is not examined. In a `.py`
#      file: single- or double-quoted literals. A literal must open and close on one line, and it
#      counts only when it contains a space (prose, not a value), so a comparison value such as
#      `"READY"` or a state name never counts. Quoted segments that touch with no character
#      between them (the `'…'"'"'…'` apostrophe splice) are joined into ONE literal before any
#      matching. A shell expansion inside a double-quoted literal is a value, not text: `$name`
#      and `${…}` leave a `$` / `${}` placeholder, and a `$(…)` is a separate command whose own
#      literals are examined on their own (the outer literal keeps a `$()` placeholder).
#   3. MACHINE-READ TEXT (excluded even inside a surface). Comments (a `#` that starts a word, so
#      every comment line and the shebang), heredoc bodies and arithmetic (`$(( … ))`, `(( … ))`)
#      are never scanned. `<<<` is a here-string, never a heredoc; a `<<` inside arithmetic is a
#      shift. A heredoc delimiter is the next shell word with its quotes and backslashes removed,
#      and its body is skipped only up to its own closing line, after the logical (continued)
#      line ends. FAIL CLOSED on a lost file shape: a heredoc whose delimiter never appears, a
#      delimiter quote that does not close, a `<<` with no word, or a quote / `$(` / backtick /
#      `((` still open at the end of the file is a scan ERROR — the gate never silently skips
#      the rest of a file. A literal
#      matching MACHINE_READ_ERE is excluded: it contains `PARK:`, or a `*_RESULT` token, or it
#      begins with `{` or `[` (a JSON or log record), or it has the run-file key form `- <key>: `
#      or `<key>=` with an `_` in the key. In a `.sh` file, every literal of a COMMAND whose
#      standard output is redirected to a file or discarded (`>` / `>>` / `&>` to anything other
#      than `&1`, `&2`, `/dev/stdout` or `/dev/stderr`) is excluded, and so is every literal of a
#      `$( )` / backtick command nested in it; a command ends at `;`, `&`, `|`, `(`, `)` and an
#      unescaped line end, so `cmd >/dev/null || echo "…"` still counts the echo. A `2>` redirect
#      does not move the output. These rules apply to every quote style.
#   4. TERM MATCHING. Each `.terms[].term` of the glossary, case-insensitive unless the entry has
#      `"case_sensitive": true`, as a whole word: `-` and `_` count as word characters and an
#      optional plural `s` is matched (`(^|[^[:alnum:]_-])<term>s?([^[:alnum:]_-]|$)`).
#   5. EXPLAINED USE (does not count). A use is explained when the same literal also carries the
#      term's glossary `plain` phrase (case-insensitive, fixed string) or a parenthetical of two or
#      more words. This MIRRORS `term_explained` and the term ERE in
#      loomwright/evals/plain-language-reports/lib/score.sh (and skills/plain-language/SKILL.md
#      §"Internal terms"), with the literal (one printed message) as the unit in place of the
#      report's first-occurrence line. is_explained below is the one helper; score.sh cannot be
#      sourced (it scores as it loads), so the self-test asserts the two copies' EREs are equal.
#   One use = one (literal, term) pair: a term twice in one literal counts once.
#
# HONEST LIMITS: a literal spanning lines (a multi-line string, a heredoc body, a Python
# docstring) is not examined; nor is single-quoted text that is not a `printf` format or an `echo`
# argument, nor a `printf` argument printed through `%s`. A redirect on a block (`{ …; } > file`,
# `while …; done > file`) is not seen; `[[ a > b ]]` reads as a redirect of its own command. A
# `case` pattern's `)` inside `$( … )` ends the substitution early. Quotes inside
# arithmetic are not tracked (a `)` in a quoted string there ends it early).
# Inflected forms (`parked`, `healing`) are not matched, exactly as in score.sh. ADDING A GLOSSARY
# TERM counts its existing unexplained uses at once, and the raise check refuses to absorb that
# rise into the baseline, so a new term lands together with the plain wording of its existing
# uses (a new term is new jargon to clean up).
#
# BASELINE — loomwright/docs/plain-language-baseline.json:
#   {"_comment": "<one line>", "files": {"<repo-relative path>": <non-negative integer>, …}}
# one entry per surface file, zero-count files included. `--write-baseline` writes it from the
# live counts: used to create it and by a later PR that LOWERS counts, never by CI.
#
# VERDICTS (exit 0 / 1)
#   * count > entry ⇒ exit 1. The file is named and each use printed as
#     `  <path>:<line>: <term> — plain: "<plain phrase>"`. When the base copy of the file can be
#     read (the base ref resolves), only the uses the base copy lacks are printed (a file absent
#     at base lacks them all).
#   * count < entry ⇒ exit 0, prints `lower the baseline: <path> <entry> -> <count>`.
#   * raise_check — the baseline itself may only go down. Base ref = $PLAIN_LANGUAGE_BASE when
#     set, else `git merge-base origin/main HEAD`, else `origin/main`; the base baseline is read
#     with `git show <base>:<baseline path>` (the object store, never the work tree). An entry
#     higher than the same entry at base ⇒ exit 1 (`baseline rose: <path> <base> -> <now>`). A
#     new entry is allowed only while the baseline TOTAL does not rise above the base total
#     (`baseline total rose: <base> -> <now>`). Three base cases, kept apart here and in the code:
#       (a) the base REF does not resolve (no origin/main, a failed fetch, not a git work tree,
#           a baseline outside the work tree) ⇒ `raise_check: skipped (<reason>)`, no failure;
#           PLAIN_LANGUAGE_REQUIRE_BASE=1 makes it an ERROR (CI sets it).
#       (b) the base ref resolves but holds NO baseline file (bootstrap: the PR that creates the
#           file) ⇒ `raise_check: skipped (no baseline at base — bootstrap)` and exit 0 EVEN under
#           PLAIN_LANGUAGE_REQUIRE_BASE=1, or the creating PR's own CI could never go green.
#       (c) the base baseline is malformed JSON, not {files:{…}}, or holds a non-integer entry ⇒
#           ERROR, exit 1 (fail CLOSED — an unreadable base never certifies a baseline).
#     HONEST LIMIT: CI's shallow checkout compares with main's TIP, not the true merge base, so a
#     branch whose baseline predates a later lowering on main reads as `baseline rose`; a rebase
#     clears it. Locally the default base is the merge base.
#   * fail-CLOSED ERRORs (exit 1, a `check-plain-language: ERROR — …` line each): jq missing; the
#     glossary missing, unreadable, not JSON, `.terms` not a non-empty array, or an entry without
#     a non-empty string `term` and `plain`; hooks.json missing, malformed or naming no script; a
#     surface file (hook-derived or a `surface:` row) that does not exist or is not `.sh`/`.py`; a
#     surface file whose shape the scanner loses (step 3); a malformed or duplicate relay-table row; zero surface files; the baseline missing,
#     malformed or not {files:{…}}; a non-integer or negative entry; a surface file with no
#     entry; an entry naming a file that is not a surface (orphan).
#   There is no third state and no `|| true`: a correctness gate (CLAUDE.md §"Failure-Mode
#   Invariants").
#
# USAGE
#   bash scripts/check-plain-language.sh [--root <dir>] [--baseline <file>] [--glossary <file>]
#                                        [--write-baseline] | --relay-table
#     --root <dir>       tree to scan (default: this repo's root); fixtures for the self-test
#     --baseline <file>  baseline JSON (default: <root>/loomwright/docs/plain-language-baseline.json)
#     --glossary <file>  glossary JSON (default: <root>/loomwright/skills/plain-language/glossary.json)
#     --write-baseline   write the live counts to the baseline and exit (lowering PRs only)
#     --relay-table      print the SESSION_START_CALLS rows (`<name>|<class>`) and exit 0
# Env: PLAIN_LANGUAGE_BASE (base ref), PLAIN_LANGUAGE_REQUIRE_BASE (`1` = a skipped raise_check
# of case (a) is an ERROR).
# Self-test: scripts/test-check-plain-language.sh (offline fixture repos).
#
# Portability: bash 3.2 / BSD userland safe (macOS dev, GNU CI; BSD awk and mawk). No `timeout`,
# no GNU-only flags. Matching is LC_ALL=C (bytes). Deterministic and fully offline.

set -uo pipefail
export LC_ALL=C

script_dir="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$script_dir/.." && pwd)"

# The start-of-session relay table: `<sibling name>|surface:<file that prints the relayed line>`
# or `<sibling name>|out-of-scope:<reason>`, one row per sibling session-resume.sh names on a
# non-comment line (the self-test holds the two in sync).
SESSION_START_CALLS='automate-helpers.sh|surface:loomwright/scripts/automate-helpers.d/followup.sh
automate-merge-watch.sh|out-of-scope:only matched in ps output to recognise a live watcher, never run
config-integrity.sh|surface:loomwright/scripts/config-integrity.sh
curation-status.sh|surface:loomwright/scripts/curation-status.sh
guard-backstop.sh|out-of-scope:already a hooks.json surface (sourced here only for its session-id check, no owner line relayed)
host-mode.sh|out-of-scope:already a hooks.json surface (sourced library, no owner line relayed)
meta-sync.sh|out-of-scope:only named in a command hint, never run
notify-desktop.sh|out-of-scope:already a hooks.json surface (its output is discarded here)
proc-registry.sh|out-of-scope:session-resume greps its summary line and writes the owner notice itself, so that line is machine-read
read-rules.sh|out-of-scope:only whether its output is empty is used, nothing is relayed
read-system-contract.sh|out-of-scope:its twin_store_status line is grepped and shown as a value, session-resume writes the notice
reconcile-jobs.sh|out-of-scope:its porcelain rows are machine-read, session-resume writes the notices
reprovenance-twin-contracts.sh|out-of-scope:only named in a command hint, never run here
run-lock.sh|out-of-scope:only its liveness word is read, no owner text
run-root.sh|out-of-scope:sourced library, no owner text
setup-memory.sh|out-of-scope:only its mode value is read, no owner text
worktree-audit.sh|out-of-scope:already a hooks.json surface (its report rows are machine-read here)
worktree-salvage.sh|out-of-scope:only named in a command hint, never run
write-system-contract.sh|out-of-scope:only named in an owner sentence, never run'

# Machine-read literal patterns (step 3), one alternative per line, joined with `|` below.
_mr_alts=(
  'PARK:'
  '[A-Z][A-Z0-9_]*_RESULT'
  '^[{[]'
  '^(- [A-Za-z][A-Za-z0-9]*_[A-Za-z0-9_]*: |[A-Za-z][A-Za-z0-9]*_[A-Za-z0-9_]*=)'
)
MACHINE_READ_ERE="$(IFS='|'; printf '%s' "${_mr_alts[*]}")"

ROOT="$repo_root"
BASELINE=""
GLOSSARY=""
MODE="check"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --root)     [ "$#" -ge 2 ] || { echo "check-plain-language: ERROR — --root needs a directory"; exit 1; }
                ROOT="$2"; shift 2 ;;
    --baseline) [ "$#" -ge 2 ] || { echo "check-plain-language: ERROR — --baseline needs a file"; exit 1; }
                BASELINE="$2"; shift 2 ;;
    --glossary) [ "$#" -ge 2 ] || { echo "check-plain-language: ERROR — --glossary needs a file"; exit 1; }
                GLOSSARY="$2"; shift 2 ;;
    --write-baseline) MODE="write"; shift ;;
    --relay-table) printf '%s\n' "$SESSION_START_CALLS"; exit 0 ;;
    *) echo "check-plain-language: ERROR — unknown argument '$1' (expected --root <dir>, --baseline <file>, --glossary <file>, --write-baseline, --relay-table)"; exit 1 ;;
  esac
done

command -v jq >/dev/null 2>&1 || { echo "check-plain-language: ERROR — jq is required"; exit 1; }
[ -d "$ROOT" ] || { echo "check-plain-language: ERROR — root is not a directory: $ROOT"; exit 1; }
ROOT="$(cd "$ROOT" && pwd -P)"
[ -n "$BASELINE" ] || BASELINE="$ROOT/loomwright/docs/plain-language-baseline.json"
case "$BASELINE" in /*) ;; *) BASELINE="$(pwd -P)/$BASELINE" ;; esac
[ -n "$GLOSSARY" ] || GLOSSARY="$ROOT/loomwright/skills/plain-language/glossary.json"
HOOKS_JSON="$ROOT/loomwright/hooks/hooks.json"
REQUIRE_BASE="${PLAIN_LANGUAGE_REQUIRE_BASE:-}"
TAB="$(printf '\t')"

TMPD="$(mktemp -d "${TMPDIR:-/tmp}/plain-language.XXXXXX")" || { echo "check-plain-language: ERROR — mktemp failed"; exit 1; }
trap 'rm -rf "$TMPD"' EXIT

SCAN_ERR="$TMPD/scan.err"   # "<file>\t<reason>" per file the scanner could not read
errors=0
violations=0
err() { echo "check-plain-language: ERROR — $*"; errors=$((errors + 1)); }

# --- the scanner: one surface file -> "<line>\t<owner-text literal>" (steps 2 and 3) ----------
# A character-level scan of the whole file with a frame stack: C = shell code, P = `$( … )`,
# B = backticks, D = double quotes, S = single quotes, A = `$'…'`; Y = Python code, YS = a Python
# string. Program text, so it may not hold a single quote (it is built with sprintf("%c", 39)).
SCAN_AWK='
function push(t,   k) {
  d++; ft[d] = t; nw[d] = 0; inw[d] = 0; rpend[d] = 0; rbuf[d] = ""; rmulti[d] = 0; rlast[d] = -9; pd[d] = 0; sbuf[d] = ""; sline[d] = ln; sinc[d] = 0; cm[d] = 0; pcm[d] = 0
  # A shell code frame gets a command id; its parent is the command of the nearest code frame
  # below, so a `$( )` inside a redirected command is covered by that redirect too.
  if (t == "C" || t == "P" || t == "B") {
    for (k = d - 1; k >= 1; k--) if (ft[k] == "C" || ft[k] == "P" || ft[k] == "B") { pcm[d] = cm[k]; break }
    newcmd(d)
  }
}
# newcmd(c) — a new simple command starts in code frame c (at its start and at every boundary).
function newcmd(c) { cm[c] = ++cmdn; par[cmdn] = pcm[c] }
function emit(l, t, cmd) { nl++; LL[nl] = l; LT[nl] = t; LC[nl] = cmd }
# redirected(x) — 1 when command x, or a command it is nested in, sends standard output elsewhere.
function redirected(x) { while (x) { if (x in rdc) return 1; x = par[x] } return 0 }
# scanerr(msg) — the file shape could not be read; one line per file to ef (the caller fails).
function scanerr(msg) { if (!serr) print curf "\t" msg > ef; serr = 1 }
function kind(t) {
  if (t == "S") return "a single-quoted string"; if (t == "D") return "a double-quoted string"
  if (t == "A") return "a $" SQ "..." SQ " string"; if (t == "P") return "a $( ) substitution"
  if (t == "B") return "a backtick substitution"; if (t == "R") return "an arithmetic (( ))"
  return "a Python string"
}
function flush(c) { if (rpend[c]) { if (!rmulti[c]) emit(rline[c], rbuf[c], rcmd[c]); rpend[c] = 0; rbuf[c] = ""; rmulti[c] = 0 } }
function wordpart(c, x) { if (!inw[c]) { inw[c] = 1; w[c, nw[c]] = "" } w[c, nw[c]] = w[c, nw[c]] x }
function endword(c) { if (inw[c]) { inw[c] = 0; nw[c]++ } }
function boundary(c) { endword(c); nw[c] = 0; newcmd(c) }
# printed(c, idx) — 1 when word idx of the command in frame c is printed text: the format
# argument of printf (after -v NAME and --) or any argument of echo.
function printed(c, idx,   k, j, cmd) {
  k = 0
  while (k < idx && (w[c, k] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || (w[c, k] in KW))) k++
  if (k >= idx) return 0
  cmd = w[c, k]
  if (cmd == "echo") return 1
  if (cmd == "printf") {
    j = k + 1
    while (j < idx) { if (w[c, j] == "-v") j += 2; else if (w[c, j] == "--") j++; else break }
    return (j == idx)
  }
  return 0
}
# seg_open(t, inc, at) — a quoted segment of type t opens at position at in code frame d.
function seg_open(t, inc, at,   c, touch) {
  c = d
  touch = (rpend[c] && rlast[c] == at - 1)
  if (!touch) flush(c)
  if (!rpend[c]) { rpend[c] = 1; rline[c] = ln; rbuf[c] = ""; rmulti[c] = 0; rcmd[c] = cm[c] }
  wordpart(c, "Q")
  push(t); sinc[d] = inc; sline[d] = ln
}
function seg_close(   c) {
  c = d - 1
  if (sinc[d]) rbuf[c] = rbuf[c] sbuf[d]
  if (ln != sline[d]) rmulti[c] = 1
  rlast[c] = pos
  d--
}
# brace_end(s, k) — k is at the `{` of a `${`; returns the index of its closing `}`. Matches bash:
# only a nested `${` opens a level (`${x:-{a}b}` closes at the first `}`), and quoted segments
# (`${x:-'{'}`, `${x:-"}"}`) and backslash escapes (`${x:-{\}}`) are skipped.
function brace_end(s, k,   n, depth, x, q) {
  n = length(s); depth = 1
  for (k++; k <= n; k++) {
    x = substr(s, k, 1)
    if (x == BS) { k++; continue }
    if (x == SQ) { q = index(substr(s, k + 1), SQ); if (q == 0) return n; k += q; continue }
    if (x == DQ) {
      for (k++; k <= n; k++) { x = substr(s, k, 1); if (x == BS) k++; else if (x == DQ) break }
      if (k > n) return n
      continue
    }
    if (x == "$" && substr(s, k + 1, 1) == "{") { depth++; k++ }
    else if (x == "}") { depth--; if (depth == 0) return k }
  }
  return n
}
# redirect(s, i, amp) — i is at `>`; marks the current command (cm[d]) when standard output goes
# to a file or is discarded; returns the index of the last character of the operator. It reads
# the word in progress of the scanner in frame d, as bash does: the digits before `>` are an fd
# number only when that word is ONLY those digits (`21>` is fd 21, not 1; `2>` after a `;` or a
# subshell or case `)` is fd 2). Digits glued to a word, a quote or a `$( )` (`foo2>f`,
# `"x"2>f`, `$(true)2>f`) leave a plain stdout redirect.
function redirect(s, i, amp,   out, j, tgt, k, rest) {
  out = 1
  if (!amp && inw[d] && w[d, nw[d]] ~ /^[0-9]+$/ && w[d, nw[d]] + 0 != 1) out = 0
  j = i
  if (substr(s, j + 1, 1) == ">" || substr(s, j + 1, 1) == "|") j++
  if (substr(s, j + 1, 1) == "&") {
    j++; tgt = ""
    while (substr(s, j + 1, 1) ~ /[0-9-]/) { j++; tgt = tgt substr(s, j, 1) }
    if (out && tgt != "1" && tgt != "2") rdc[cm[d]] = 1
    return j
  }
  if (out) {
    k = j + 1
    while (substr(s, k, 1) == " " || substr(s, k, 1) == "\t") k++
    rest = substr(s, k)
    if (substr(rest, 1, 1) == DQ || substr(rest, 1, 1) == SQ) rest = substr(rest, 2)
    if (index(rest, "/dev/stderr") != 1 && index(rest, "/dev/stdout") != 1) rdc[cm[d]] = 1
  }
  return j
}
BEGIN {
  SQ = sprintf("%c", 39); DQ = sprintf("%c", 34); BS = "\\"; BT = "`"
  split("if then else elif do while until ! { } time command builtin exec", kwl, " ")
  for (k in kwl) KW[kwl[k]] = 1
  n = 0; cur = ""
}
FNR == 1 { if (cur != "") scan(cur); cur = FILENAME; n = 0 }
{ L[++n] = $0 }
END { if (cur != "") scan(cur) }
function scan(fname,   mode, s, len, cont, i, ch, t, c, j, nx, tr, dash, q, h, x, k, any, ok) {
  mode = (fname ~ /\.py$/) ? "py" : "sh"
  d = 0; ln = 1; pos = 0; nl = 0; nh = 0; split("", rdc); split("", par); curf = fname; serr = 0
  push(mode == "py" ? "Y" : "C")
  for (ln = 1; ln <= n; ln++) {
    s = L[ln]; len = length(s); cont = 0
    for (i = 1; i <= len; i++) {
      pos++
      ch = substr(s, i, 1); t = ft[d]
      if (t == "S") { if (ch == SQ) seg_close(); else sbuf[d] = sbuf[d] ch; continue }
      if (t == "A") {
        if (ch == BS) { sbuf[d] = sbuf[d] ch substr(s, i + 1, 1); i++; pos++; continue }
        if (ch == SQ) seg_close(); else sbuf[d] = sbuf[d] ch
        continue
      }
      if (t == "D") {
        if (ch == BS) { sbuf[d] = sbuf[d] ch substr(s, i + 1, 1); i++; pos++; continue }
        if (ch == DQ) { seg_close(); continue }
        if (ch == "$" && substr(s, i + 1, 2) == "((") { sbuf[d] = sbuf[d] "$()"; i += 2; pos += 2; push("R"); pd[d] = 2; continue }
        if (ch == "$" && substr(s, i + 1, 1) == "(") { sbuf[d] = sbuf[d] "$()"; i++; pos++; push("P"); pd[d] = 1; continue }
        if (ch == "$" && substr(s, i + 1, 1) == "{") { j = brace_end(s, i + 1); sbuf[d] = sbuf[d] "${}"; pos += j - i; i = j; continue }
        if (ch == "$" && match(substr(s, i + 1), /^([A-Za-z_][A-Za-z0-9_]*|[0-9@*#?$!-])/)) { sbuf[d] = sbuf[d] "$"; pos += RLENGTH; i += RLENGTH; continue }
        if (ch == BT) { sbuf[d] = sbuf[d] "``"; push("B"); continue }
        sbuf[d] = sbuf[d] ch
        continue
      }
      if (t == "YS") {
        if (ch == BS) { sbuf[d] = sbuf[d] ch substr(s, i + 1, 1); i++; pos++; continue }
        if (ch == qc[d]) {
          if (!tq[d]) { seg_close(); continue }
          if (substr(s, i, 3) == ch ch ch) { i += 2; pos += 2; seg_close(); continue }
        }
        sbuf[d] = sbuf[d] ch
        continue
      }
      if (t == "R") {
        if (ch == "(") pd[d]++
        else if (ch == ")") { pd[d]--; if (pd[d] == 0) d-- }
        continue
      }
      if (t == "Y") {
        if (ch == "#") { pos += len - i; i = len; continue }
        if (ch == SQ || ch == DQ) {
          tr = (substr(s, i, 3) == ch ch ch)
          seg_open("YS", 1, pos); qc[d] = ch; tq[d] = tr
          if (tr) { i += 2; pos += 2 }
        }
        continue
      }
      # shell code frames: C, P, B
      c = d
      if (ch == BS) { if (i == len) { cont = 1; continue } wordpart(c, substr(s, i + 1, 1)); i++; pos++; continue }
      if (ch == " " || ch == "\t") { endword(c); continue }
      if (ch == "#" && !inw[c]) { pos += len - i; i = len; continue }
      if (ch == SQ) { seg_open("S", printed(c, nw[c]), pos); continue }
      if (ch == DQ) { seg_open("D", 1, pos); continue }
      if (ch == "$") {
        nx = substr(s, i + 1, 1)
        if (nx == SQ) { seg_open("A", printed(c, nw[c]), pos); i++; pos++; continue }
        if (nx == DQ) { seg_open("D", 1, pos); i++; pos++; continue }
        if (nx == "(" && substr(s, i + 2, 1) == "(") { wordpart(c, "$"); i += 2; pos += 2; push("R"); pd[d] = 2; continue }
        if (nx == "(") { wordpart(c, "$"); i++; pos++; push("P"); pd[d] = 1; continue }
        if (nx == "{") { j = brace_end(s, i + 1); wordpart(c, substr(s, i, j - i + 1)); pos += j - i; i = j; continue }
        wordpart(c, ch)
        continue
      }
      if (ch == BT) { if (t == "B") { flush(d); d--; continue } wordpart(c, BT); push("B"); continue }
      if (ch == "(" && substr(s, i + 1, 1) == "(" && !inw[c]) { boundary(c); i++; pos++; push("R"); pd[d] = 2; continue }
      if (ch == "(") { if (t == "P") pd[d]++; boundary(c); continue }
      if (ch == ")") {
        if (t == "P") { pd[d]--; if (pd[d] == 0) { flush(d); d--; continue } }
        boundary(c)
        continue
      }
      if (ch == ";" || ch == "|") { boundary(c); continue }
      if (ch == "&") {
        if (substr(s, i + 1, 1) == ">") { i++; pos++; j = redirect(s, i, 1); pos += j - i; i = j; endword(c); continue }
        boundary(c)
        continue
      }
      if (ch == ">") { j = redirect(s, i, 0); pos += j - i; i = j; endword(c); continue }
      if (ch == "<") {
        # `<<<` is a here-string: one operator, never a heredoc start.
        if (substr(s, i, 3) == "<<<") { i += 2; pos += 2; endword(c); continue }
        if (substr(s, i + 1, 1) == "<") {
          # A heredoc: the delimiter is the next shell word with its quotes and backslashes
          # removed (`EOF`, `-EOF`, `\EOF`, `"EOF"`, `E"O"F`, `__END__`, `JSON-END`).
          j = i + 2; dash = 0; q = ""; any = 0; ok = 1
          if (substr(s, j, 1) == "-") { dash = 1; j++ }
          while (substr(s, j, 1) == " " || substr(s, j, 1) == "\t") j++
          while (j <= len) {
            x = substr(s, j, 1)
            if (x == SQ || x == DQ) {
              k = index(substr(s, j + 1), x)
              if (k == 0) { ok = 0; break }
              q = q substr(s, j + 1, k - 1); j += k + 1; any = 1; continue
            }
            if (x == BS) { q = q substr(s, j + 1, 1); j += 2; any = 1; continue }
            if (x == " " || x == "\t" || x ~ /[;|&<>()]/) break
            q = q x; j++; any = 1
          }
          if (!ok) { scanerr("line " ln ": the quote of a heredoc delimiter does not close on its line"); j = len + 1 }
          else if (!any) scanerr("line " ln ": a heredoc operator has no delimiter word")
          else { nh++; hdq[nh] = q; hdash[nh] = dash; hline[nh] = ln }
          pos += (j - 1) - i; i = j - 1
          endword(c)
          continue
        }
        endword(c)
        continue
      }
      wordpart(c, ch)
    }
    # end of line
    pos++
    t = ft[d]
    if (t == "S" || t == "A" || t == "D" || t == "YS") { sbuf[d] = sbuf[d] "\n"; continue }
    if (t == "Y" || t == "R") continue
    if (cont) continue
    boundary(d)
    # Pending heredoc bodies follow this logical line, in order. A body is skipped only up to
    # its closing line; a delimiter that never appears is a scan ERROR (fail closed), never a
    # silent skip of the rest of the file.
    for (h = 1; h <= nh; h++) {
      k = ln
      while (k < n) { k++; x = L[k]; if (hdash[h]) sub(/^\t+/, "", x); if (x == hdq[h]) break }
      if (x != hdq[h] || k == ln) { scanerr("line " hline[h] ": the heredoc delimiter " hdq[h] " never appears on a line of its own"); break }
      ln = k
    }
    if (nh > 0) pos += 2
    nh = 0
  }
  # A frame still open at the end of the file (an unbalanced quote, `$(`, backtick or `((`)
  # means the scanner lost the file shape: a scan ERROR (fail closed).
  if (d > 1) scanerr("line " sline[2] ": " kind(ft[2]) " never closes")
  for (k = d; k >= 1; k--) if (ft[k] != "S" && ft[k] != "A" && ft[k] != "D" && ft[k] != "YS" && ft[k] != "R") flush(k)
  for (k = 1; k <= nl; k++) {
    if (redirected(LC[k])) continue
    t = LT[k]
    # A tab separates words like a space does, so it is a space before the prose test.
    gsub(/\t/, " ", t)
    if (index(t, " ") == 0) continue
    if (t ~ mre) continue
    print fname "\t" LL[k] "\t" t
  }
}
'

# ere_quote <text> — the text as an ERE that matches it literally (score.sh's own helper).
ere_quote() { printf '%s' "$1" | sed 's/[][\.*^$+?(){}|]/\\&/g'; }

# is_explained <literal> <plain> — 0 when the literal also carries the term's plain phrase or a
# parenthetical of two or more words: score.sh's term_explained, applied to one literal.
is_explained() {
  grep -q -i -F -e "$2" <<<"$1" && return 0
  grep -q -E '\([^()]*[[:alpha:]]+[[:space:]]+[[:alpha:]]+[^()]*\)' <<<"$1" && return 0
  return 1
}

# uses_of <out> <file>... -> "<file>\t<line>\t<term>\t<plain>\t<literal>" per unexplained use,
# sorted by file and line. One scanner process for every file, one grep per term over the
# literal text only (never the path). Returns 1 when a file cannot be read or a grep fails
# (exit 2) — never a silent 0.
uses_of() {
  local out="$1" lit="$TMPD/lit.tsv" txt="$TMPD/lit.txt" hits="$TMPD/hits.txt" raw="$TMPD/uses.raw"
  local f t_term t_plain t_cs ci pat rc hit idx text
  shift
  : > "$SCAN_ERR"
  for f in "$@"; do [ -r "$f" ] || return 1; done
  awk -v mre="$MACHINE_READ_ERE" -v ef="$SCAN_ERR" "$SCAN_AWK" "$@" > "$lit" 2>/dev/null || return 1
  # A file whose shape the scanner lost is never counted as clean (fail CLOSED).
  [ -s "$SCAN_ERR" ] && return 1
  cut -f3- "$lit" > "$txt"
  : > "$raw"
  while IFS="$TAB" read -r t_term t_plain t_cs; do
    [ -n "$t_term" ] || continue
    ci=""
    [ "$t_cs" = 1 ] || ci="-i"
    pat="(^|[^[:alnum:]_-])$(ere_quote "$t_term")s?([^[:alnum:]_-]|\$)"
    grep -n -E $ci -e "$pat" "$txt" > "$hits"; rc=$?
    [ "$rc" -le 1 ] || return 1
    while IFS= read -r hit; do
      idx="${hit%%:*}"; text="${hit#*:}"
      is_explained "$text" "$t_plain" && continue
      printf '%s\t%s\t%s\n' "$idx" "$t_term" "$t_plain" >> "$raw"
    done < "$hits"
  done < "$TERMS"
  # idx (the literal's row) -> its file and source line; the literal text joins back from lit.tsv
  awk -F'\t' -v lf="$lit" '
    BEGIN { r = 0
            while ((getline l < lf) > 0) { r++; p = index(l, "\t"); fn[r] = substr(l, 1, p - 1); l = substr(l, p + 1)
                                           p = index(l, "\t"); ln[r] = substr(l, 1, p - 1); tx[r] = substr(l, p + 1) } }
    { print fn[$1] "\t" ln[$1] "\t" $2 "\t" $3 "\t" tx[$1] }' "$raw" | sort -t "$TAB" -k1,1 -k2,2n -k3,3 > "$out"
}

# valid_baseline <file> -> exit 0 when it is JSON {files: {…}} (jq -e, before any value is read).
valid_baseline() {
  jq -e 'type == "object" and (.files | type) == "object"' "$1" >/dev/null 2>&1
}

# bad_entries <file> -> the keys whose value is not a JSON integer in 0..999999999 (a string, a
# float, a negative, -0 and a huge value are all refused; the cap keeps shell arithmetic exact).
bad_entries() {
  jq -r '.files | to_entries[]
    | select((.value | type) != "number" or .value < 0 or .value != (.value | floor)
             or .value > 999999999 or (.value | tojson | startswith("-")))
    | .key' "$1"
}

# --- the glossary (fail CLOSED) ----------------------------------------------------------------
TERMS="$TMPD/terms.tsv"
: > "$TERMS"
if [ ! -f "$GLOSSARY" ] || [ ! -r "$GLOSSARY" ]; then
  err "glossary missing or unreadable: $GLOSSARY"
elif ! jq -e '(.terms | type == "array" and length > 0)
             and all(.terms[]; type == "object" and (.term | type == "string" and length > 0) and (.plain | type == "string" and length > 0))' \
       "$GLOSSARY" >/dev/null 2>&1; then
  err "glossary is malformed: not JSON, .terms not a non-empty array, or an entry without a string term and plain: $GLOSSARY"
else
  jq -r '.terms[] | [.term, .plain, (if .case_sensitive == true then "1" else "0" end)] | @tsv' "$GLOSSARY" > "$TERMS"
fi

# --- enumerate the surfaces (step 1) -----------------------------------------------------------
SURF_RAW="$TMPD/surf.raw"
: > "$SURF_RAW"
# (a) every script hooks.json runs, derived live by path shape
if [ ! -f "$HOOKS_JSON" ]; then
  err "hooks.json missing: $HOOKS_JSON"
elif ! jq -e '(.hooks | type) == "object"' "$HOOKS_JSON" >/dev/null 2>&1; then
  err "hooks.json is malformed JSON or has no .hooks object: $HOOKS_JSON"
else
  hook_names="$(jq -r '[.hooks | .. | objects | select(has("command")) | .command | strings] | .[]' "$HOOKS_JSON" \
    | grep -oE '/scripts/[A-Za-z0-9_.-]+' | sed 's|^/scripts/||' | sort -u)"
  if [ -z "$hook_names" ]; then
    err "hooks.json names no script under …/scripts/: $HOOKS_JSON"
  else
    while IFS= read -r nm; do
      [ -n "$nm" ] || continue
      printf 'loomwright/scripts/%s\n' "$nm" >> "$SURF_RAW"
    done <<EOF
$hook_names
EOF
  fi
fi
# (b) the start-of-session relay table
seen_rows="|"
while IFS= read -r row; do
  [ -n "$row" ] || continue
  nm="${row%%|*}"; cls="${row#*|}"
  case "$seen_rows" in *"|$nm|"*) err "relay table row repeated: $nm"; continue ;; esac
  seen_rows="$seen_rows$nm|"
  case "$cls" in
    surface:?*) printf '%s\n' "${cls#surface:}" >> "$SURF_RAW" ;;
    out-of-scope:?*) ;;
    *) err "relay table row is not <name>|surface:<file> or <name>|out-of-scope:<reason>: $row" ;;
  esac
done <<EOF
$SESSION_START_CALLS
EOF
SURF_LIST="$TMPD/surf.lst"
sort -u "$SURF_RAW" > "$SURF_LIST"
: > "$SURF_LIST.ok"
while IFS= read -r p; do
  [ -n "$p" ] || continue
  if [ ! -f "$ROOT/$p" ]; then err "surface file does not exist: $p"; continue; fi
  case "$p" in *.sh|*.py) ;; *) err "surface file is neither .sh nor .py, so it cannot be read: $p"; continue ;; esac
  printf '%s\n' "$p" >> "$SURF_LIST.ok"
done < "$SURF_LIST"
[ -s "$SURF_LIST" ] || err "zero surface files (zero scanned files is never green)"

# --- count every surface file ------------------------------------------------------------------
COUNTS="$TMPD/counts.tsv"   # path \t count \t uses-file
: > "$COUNTS"
mkdir -p "$TMPD/uses"
MAP="$TMPD/map.tsv"         # absolute path \t repo path \t uses-file
: > "$MAP"
total_now=0
if [ -s "$TERMS" ]; then
  i=0
  nread=0
  scan_files=()
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ ! -r "$ROOT/$p" ]; then err "could not read surface file: $p"; continue; fi
    i=$((i + 1))
    printf '%s\t%s\t%s\n' "$ROOT/$p" "$p" "$TMPD/uses/$i.tsv" >> "$MAP"
    scan_files[nread]="$ROOT/$p"
    nread=$((nread + 1))
  done < "$SURF_LIST.ok"
  if [ "$nread" -gt 0 ]; then
    if uses_of "$TMPD/all-uses.tsv" "${scan_files[@]}"; then
      # split the uses per file (every mapped file gets one, empty when it has none) + counts
      awk -F'\t' -v mf="$MAP" '
        BEGIN { while ((getline l < mf) > 0) { split(l, f, "\t"); uf[f[1]] = f[3]; rel[f[1]] = f[2]; cnt[f[1]] = 0; order[++no] = f[1]; printf "" > f[3] } }
        { cnt[$1]++; print $2 "\t" $3 "\t" $4 "\t" $5 > uf[$1] }
        END { for (k = 1; k <= no; k++) { close(uf[order[k]]); print rel[order[k]] "\t" cnt[order[k]] "\t" uf[order[k]] } }
      ' "$TMPD/all-uses.tsv" > "$COUNTS"
      total_now="$(awk -F'\t' '{ t += $2 } END { print t + 0 }' "$COUNTS")"
    elif [ -s "$SCAN_ERR" ]; then
      while IFS="$TAB" read -r sf smsg; do
        [ -n "$sf" ] || continue
        err "could not read the shell/Python structure of ${sf#"$ROOT"/} ($smsg) — fix the file or the scanner; the gate never skips the rest of a file"
      done < "$SCAN_ERR"
    else
      err "could not scan the surface files (a file became unreadable, or a grep failed)"
    fi
  fi
fi
nfiles="$(wc -l < "$COUNTS" | tr -d ' ')"

if [ "$MODE" = "write" ]; then
  if [ "$errors" -gt 0 ]; then
    echo "check-plain-language: FAILED — $errors error(s); baseline NOT written"
    exit 1
  fi
  mkdir -p "$(dirname "$BASELINE")" || exit 1
  cut -f1,2 "$COUNTS" | jq -Rn '
    {"_comment": "Unexplained glossary-term uses per owner-facing surface file, counted by scripts/check-plain-language.sh. Counts may only go down; regenerate with --write-baseline only to lower them.",
     "files": (reduce (inputs | split("\t")) as $r ({}; .[$r[0]] = ($r[1] | tonumber)))}' > "$BASELINE.tmp" \
    && mv "$BASELINE.tmp" "$BASELINE" || { echo "check-plain-language: ERROR — could not write $BASELINE"; exit 1; }
  echo "check-plain-language: wrote $BASELINE — surface files: $nfiles | unexplained uses: $total_now"
  exit 0
fi

# --- read the baseline (fail CLOSED) -----------------------------------------------------------
ENTRIES="$TMPD/entries.tsv"
: > "$ENTRIES"
baseline_ok=0
if [ ! -f "$BASELINE" ]; then
  err "baseline file missing: $BASELINE (create it with --write-baseline)"
elif ! valid_baseline "$BASELINE"; then
  err "baseline is malformed JSON or not {\"files\": {…}}: $BASELINE"
else
  bad="$(bad_entries "$BASELINE")"
  if [ -n "$bad" ]; then
    while IFS= read -r k; do err "non-integer or negative baseline entry: $k (must be a JSON integer >= 0)"; done <<EOF
$bad
EOF
  else
    jq -r '.files | to_entries[] | "\(.key)\t\(.value)"' "$BASELINE" > "$ENTRIES"
    baseline_ok=1
  fi
fi

# --- resolve the base (for the per-file new-use filter and the raise check) --------------------
BASE_STATE="unresolved"   # unresolved | resolved
BASE_WHY=""
BASE_DESC=""
base_sha=""
show_prefix=""
bl_rel=""
if ! git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  BASE_WHY="root is not inside a git work tree"
else
  top="$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null)"
  toplp="$(cd "$top" 2>/dev/null && pwd -P)" || toplp=""
  show_prefix="$(git -C "$ROOT" rev-parse --show-prefix 2>/dev/null)"
  bl_dir="$(cd "$(dirname "$BASELINE")" 2>/dev/null && pwd -P)" || bl_dir=""
  bl_abs="$bl_dir/$(basename "$BASELINE")"
  if [ -n "${PLAIN_LANGUAGE_BASE:-}" ]; then
    BASE_DESC="$PLAIN_LANGUAGE_BASE"
    base_sha="$(git -C "$ROOT" rev-parse --verify -q "$PLAIN_LANGUAGE_BASE^{commit}" 2>/dev/null)" || base_sha=""
  else
    base_sha="$(git -C "$ROOT" merge-base origin/main HEAD 2>/dev/null)" || base_sha=""
    BASE_DESC="merge-base origin/main HEAD"
    if [ -z "$base_sha" ]; then
      base_sha="$(git -C "$ROOT" rev-parse --verify -q "origin/main^{commit}" 2>/dev/null)" || base_sha=""
      BASE_DESC="origin/main"
    fi
  fi
  if [ -z "$base_sha" ]; then
    BASE_WHY="no base: '$BASE_DESC' does not resolve to a commit here (shallow clone, no remote, or a failed fetch — set PLAIN_LANGUAGE_BASE or fetch it)"
  else
    BASE_STATE="resolved"
    case "$bl_abs" in
      "$toplp/"*) bl_rel="${bl_abs#"$toplp"/}" ;;
      *) bl_rel="" ;;
    esac
  fi
fi

# --- per-file verdicts -------------------------------------------------------------------------
if [ "$baseline_ok" -eq 1 ]; then
  while IFS="$TAB" read -r p n uf; do
    [ -n "$p" ] || continue
    entry="$(awk -F'\t' -v k="$p" '$1 == k { print $2; exit }' "$ENTRIES")"
    if [ -z "$entry" ]; then
      err "no baseline entry for surface file $p (count $n) — a new surface needs one; the raise check caps the total"
      continue
    fi
    if [ "$n" -gt "$entry" ]; then
      violations=$((violations + 1))
      echo "ABOVE BASELINE: $p has $n unexplained glossary term use(s), baseline $entry — write the plain phrase instead, or explain the term in a few words in parentheses on the same line"
      if [ "$BASE_STATE" = "resolved" ]; then
        bt="$TMPD/base-uses.tsv"
        case "$p" in *.py) bc="$TMPD/base-copy.py" ;; *) bc="$TMPD/base-copy.sh" ;; esac
        if git -C "$ROOT" cat-file -e "$base_sha:$show_prefix$p" 2>/dev/null; then
          git -C "$ROOT" show "$base_sha:$show_prefix$p" > "$bc" 2>/dev/null || : > "$bc"
          echo "  uses the base copy ($BASE_DESC) lacks:"
        else
          : > "$bc"
          echo "  uses the base copy lacks (the file is new since $BASE_DESC):"
        fi
        if uses_of "$bt.all" "$bc"; then cut -f2- "$bt.all" > "$bt"; else : > "$bt"; fi
        # The base uses are loaded with getline, never `NR == FNR`: an EMPTY base file would
        # make that test true for every line of the head file and print nothing.
        awk -F'\t' -v p="$p" -v bf="$bt" '
          BEGIN { while ((getline l < bf) > 0) { split(l, f, "\t"); have[f[2] "\t" f[4]]++ } }
          { k = $2 "\t" $4
            if (have[k] > 0) { have[k]--; next }
            print "  " p ":" $1 ": " $2 " — plain: \"" $3 "\"" }
        ' "$uf"
      else
        echo "  base unavailable — showing every use, not only the added ones:"
        awk -F'\t' -v p="$p" '{ print "  " p ":" $1 ": " $2 " — plain: \"" $3 "\"" }' "$uf"
      fi
    elif [ "$n" -lt "$entry" ]; then
      echo "lower the baseline: $p $entry -> $n"
    fi
  done < "$COUNTS"

  # Orphan entries: a key naming a file that is not a surface.
  while IFS="$TAB" read -r k v; do
    [ -n "$k" ] || continue
    if ! awk -v k="$k" '$0 == k { f = 1; exit } END { exit !f }' "$SURF_LIST"; then
      err "orphan baseline entry: $k is not a surface file (remove the stale entry)"
    fi
  done < "$ENTRIES"
fi

# --- raise_check: the baseline may only go down ------------------------------------------------
raise_skip() { # raise_skip <reason> — case (a)
  echo "raise_check: skipped ($1)"
  if [ "$REQUIRE_BASE" = "1" ]; then
    err "raise_check — PLAIN_LANGUAGE_REQUIRE_BASE=1 demands the raise check run here, and it was skipped ($1)"
  fi
}

raise_check() {
  local bb="$TMPD/base-baseline.json" bad_base base_total now_total nraised=0 k v bv
  if [ "$BASE_STATE" != "resolved" ]; then raise_skip "$BASE_WHY"; return; fi
  if [ -z "$bl_rel" ]; then raise_skip "baseline is outside the root's git work tree"; return; fi
  # (b) bootstrap: the base resolves but holds no baseline file — never an error.
  if ! git -C "$ROOT" cat-file -e "$base_sha:$bl_rel" 2>/dev/null; then
    echo "raise_check: skipped (no baseline at base — bootstrap)"
    return
  fi
  # (c) the base baseline must be well-formed, exactly like the head's.
  git -C "$ROOT" show "$base_sha:$bl_rel" > "$bb" 2>/dev/null || : > "$bb"
  if ! valid_baseline "$bb"; then
    err "raise_check — the base baseline ($BASE_DESC:$bl_rel) could not be read as JSON {\"files\": {…}} (fail CLOSED — an unreadable base never certifies a baseline)"
    return
  fi
  bad_base="$(bad_entries "$bb")"
  if [ -n "$bad_base" ]; then
    err "raise_check — the base baseline ($BASE_DESC:$bl_rel) holds a non-integer or negative entry: $(printf '%s' "$bad_base" | tr '\n' ' ')"
    return
  fi
  jq -r '.files | to_entries[] | "\(.key)\t\(.value)"' "$bb" > "$TMPD/base-entries.tsv"
  while IFS="$TAB" read -r k v; do
    [ -n "$k" ] || continue
    bv="$(awk -F'\t' -v k="$k" '$1 == k { print $2; exit }' "$TMPD/base-entries.tsv")"
    if [ -n "$bv" ] && [ "$v" -gt "$bv" ]; then echo "baseline rose: $k $bv -> $v"; nraised=$((nraised + 1)); fi
  done < "$ENTRIES"
  violations=$((violations + nraised))
  base_total="$(awk -F'\t' '{ t += $2 } END { print t + 0 }' "$TMPD/base-entries.tsv")"
  now_total="$(awk -F'\t' '{ t += $2 } END { print t + 0 }' "$ENTRIES")"
  if [ "$now_total" -gt "$base_total" ]; then
    echo "baseline total rose: $base_total -> $now_total (new entries may only redistribute uses, never add them)"
    violations=$((violations + 1))
  fi
  echo "raise_check: executed against $BASE_DESC ($(printf '%.12s' "$base_sha")) — entries raised: $nraised | baseline total $base_total -> $now_total"
}

if [ "$baseline_ok" -eq 1 ]; then
  raise_check
fi

echo "check-plain-language: surface files: $nfiles | unexplained uses: $total_now | violations: $violations | errors: $errors"
if [ "$violations" -gt 0 ] || [ "$errors" -gt 0 ]; then
  echo "check-plain-language: FAILED — unexplained internal terms in fixed owner-facing messages may only go down (use the glossary's plain phrase, or explain the term in parentheses)."
  exit 1
fi
echo "check-plain-language: OK — no surface file above its baseline, and the baseline did not rise."
exit 0
