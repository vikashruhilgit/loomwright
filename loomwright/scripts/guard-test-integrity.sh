#!/usr/bin/env bash
# guard-test-integrity.sh — PreToolUse[Bash] + PreToolUse[Write|Edit] fail-CLOSED deny
# gate. The plugin's FIRST blocking `type: command` hook (see CLAUDE.md's
# `|| true` convention — the two hooks.json leaves that invoke this script
# carry NO `|| true`, unlike the fail-SAFE command hooks; guard-finalize-publish.sh's
# PreToolUse[Bash] leaf is the other fail-CLOSED leaf without it).
#
# Companion: guard-arm.sh (writes/removes the per-session marker files this
# script reads). Source spec:
# `.supervisor/requirements/six-phase-loop-gaps/02-test-integrity-guard.md`
# (4 red-team revisions; read that file before touching a pattern below —
# every pattern here is a precise transcription of its Scope item 2, not a
# paraphrase).
#
# bash 3.2 COMPATIBLE ON PURPOSE (macOS ships bash 3.2 as /bin/bash) — no
# `local -n` namerefs, no `mapfile`/`readarray`, no associative arrays.
#
# EVALUATION ORDER (cheap-first, no `jq` on the inert path):
#   (i)   resolved guard dir absent or empty (below)   -> allow, no jq
#   (ii)  LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 in env    -> allow
#   (iii) jq missing / payload unparseable / tool_input  -> deny guard_unavailable
#         absent / session_id absent (reachable only with >=1 marker present)
#   (iv)  no marker file named by THIS payload's session -> allow (foreign or
#         id                                                dead marker is inert)
#   (v)   evaluate patterns
#
# DENY MECHANICS: exit 2 AND emit `hookSpecificOutput.permissionDecision:
# "deny"` JSON (Claude Code's exit 2 blocks unconditionally regardless of the
# JSON; the JSON is the documented structured form — do both, per the source
# requirement's own instruction, independently re-verified against the
# current hooks reference during planning). ONE stderr line, one of exactly
# two variants keyed on `agent_type` presence in the payload (P2, probed
# 2026-09-23 — a Task-spawned subagent's own PreToolUse payload carries
# agent_type/agent_id, the main thread's does not — see
# progress-event-fixtures/guard-probe-2026-09-23/README.md). NEITHER variant
# ever names the opt-out env var, the marker path, `settings`, `config.json`,
# or `guard-arm` — labels below are deliberately generic.
set -u

GUARD_PROJ="${CLAUDE_PROJECT_DIR:-$PWD}"

# ---------------------------------------------------------------------------
# deny/allow plumbing
# ---------------------------------------------------------------------------

json_escape() {
  # Minimal JSON string escaping without jq or sed (used only on the
  # guard_unavailable "jq missing" path, where jq is by definition
  # unavailable — kept dependency-free with pure bash parameter expansion
  # rather than assuming `sed` is on PATH either). Our own deny messages
  # never contain control characters, so this only needs to escape
  # backslashes and double quotes.
  local out="$1"
  out="${out//\\/\\\\}"
  out="${out//\"/\\\"}"
  printf '%s' "$out"
}

emit_deny_json() {
  local msg="$1" escaped
  if command -v jq >/dev/null 2>&1; then
    escaped="$(printf '%s' "$msg" | jq -Rs . 2>/dev/null)"
    [ -n "$escaped" ] || escaped="\"$(json_escape "$msg")\""
  else
    escaped="\"$(json_escape "$msg")\""
  fi
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":%s}}\n' "$escaped"
}

deny() {
  local msg="$1"
  printf '%s\n' "$msg" >&2
  emit_deny_json "$msg"
  exit 2
}

allow() {
  exit 0
}

# ---------------------------------------------------------------------------
# Where the markers live: host-mode.sh's gate-dir resolver, the SAME one
# guard-arm.sh writes them through (one rule, never a restated copy). Off
# (LOOMWRIGHT_HOST_MODE unset / not `1`): `<project dir>/.supervisor/guard`,
# exactly as before — sourcing is a builtin and the off-mode resolve is a
# printf, so the inert path stays jq-free and exec-free. On: `<gate
# dir>/guard` — the host's state dir or the per-user gate root, never the repo.
# A helper that fails to load: switch off -> today's literal path; switch on
# -> GUARD_UNRESOLVED=1, which skips the inert allow in (i) and fails CLOSED
# in (iii) — an unresolvable marker dir must never read as "nothing armed".
# The same GUARD_UNRESOLVED=1 when the helper loads but the gate dir is
# unresolvable (host-mode.sh header: an unsafe per-user D1 root). Resolved
# through lw_gate_state_dir_existing, which never creates: an ABSENT gate dir
# means no run armed here yet, so the inert path allows (no markers). The
# project dir passed as <root> may be a linked worktree: host-mode.sh's
# one-root rule resolves it to the same gate dir guard-arm.sh writes.
# ---------------------------------------------------------------------------
GUARD_DIR="$GUARD_PROJ/.supervisor/guard"
GUARD_HOST_ON=0
GUARD_UNRESOLVED=0
GUARD_HERE="${BASH_SOURCE[0]%/*}"
[ "$GUARD_HERE" = "${BASH_SOURCE[0]}" ] && GUARD_HERE="."
# shellcheck source=host-mode.sh
GUARD_UNRESOLVED_WHY="state resolver missing"
if . "$GUARD_HERE/host-mode.sh" 2>/dev/null; then
  # The READER form: never creates the gate dir. rc 2 = no gate dir yet (no run has armed in this
  # repo) -> no markers -> the inert allow below, as off mode with no `.supervisor/guard`. An armed
  # session's marker lives in that dir, so an armed session always resolves (rc 0).
  GUARD_RC=0
  GUARD_GATE="$(lw_gate_state_dir_existing "$GUARD_PROJ")" || GUARD_RC=$?
  if [ "$GUARD_RC" = 0 ]; then
    GUARD_DIR="$GUARD_GATE/guard"
  elif [ "$GUARD_RC" = 2 ]; then
    GUARD_DIR=""
  else
    # host mode only (off always resolves): unsafe per-user D1 root, or no resolvable base
    GUARD_UNRESOLVED=1
    GUARD_UNRESOLVED_WHY="gate state dir unresolvable"
  fi
  lw_host_mode && GUARD_HOST_ON=1
elif [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
  GUARD_HOST_ON=1
  GUARD_UNRESOLVED=1
fi

# ---------------------------------------------------------------------------
# (i) cheap: guard dir absent or empty -> allow, no jq
# ---------------------------------------------------------------------------
GUARD_FILE_COUNT=0
if [ "$GUARD_UNRESOLVED" = 1 ]; then
  GUARD_FILE_COUNT=1
elif [ -n "$GUARD_DIR" ] && [ -d "$GUARD_DIR" ]; then
  for f in "$GUARD_DIR"/*.json; do
    [ -e "$f" ] || continue
    GUARD_FILE_COUNT=$((GUARD_FILE_COUNT + 1))
  done
fi
if [ "$GUARD_FILE_COUNT" -eq 0 ]; then
  allow
fi

# ---------------------------------------------------------------------------
# (ii) opt-out — process env only
# ---------------------------------------------------------------------------
if [ "${LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS:-}" = "1" ]; then
  allow
fi

PAYLOAD="$(cat 2>/dev/null || true)"

# ---------------------------------------------------------------------------
# (iii) jq missing / payload unparseable / tool_input absent / session_id
#       absent -> deny guard_unavailable: <reason>
# ---------------------------------------------------------------------------
if [ "$GUARD_UNRESOLVED" = 1 ]; then
  deny "test_integrity_guard: denied — guard_unavailable: $GUARD_UNRESOLVED_WHY"
fi
if ! command -v jq >/dev/null 2>&1; then
  deny "test_integrity_guard: denied — guard_unavailable: jq missing"
fi
if ! printf '%s' "$PAYLOAD" | jq -e . >/dev/null 2>&1; then
  deny "test_integrity_guard: denied — guard_unavailable: payload unparseable"
fi
HAS_TOOL_INPUT="$(printf '%s' "$PAYLOAD" | jq -r 'has("tool_input")' 2>/dev/null || echo false)"
if [ "$HAS_TOOL_INPUT" != "true" ]; then
  deny "test_integrity_guard: denied — guard_unavailable: tool_input absent"
fi
SESSION_ID="$(printf '%s' "$PAYLOAD" | jq -r '.session_id // empty' 2>/dev/null)"
if [ -z "$SESSION_ID" ]; then
  deny "test_integrity_guard: denied — guard_unavailable: session_id absent"
fi

# ---------------------------------------------------------------------------
# (iv) no marker for THIS session -> allow (foreign/dead marker is inert)
# ---------------------------------------------------------------------------
case "$SESSION_ID" in
  */*|.|..) allow ;;
esac
MARKER="$GUARD_DIR/$SESSION_ID.json"
if [ ! -e "$MARKER" ]; then
  allow
fi

# ---------------------------------------------------------------------------
# (v) evaluate patterns
# ---------------------------------------------------------------------------
TOOL_NAME="$(printf '%s' "$PAYLOAD" | jq -r '.tool_name // empty' 2>/dev/null)"
AGENT_TYPE="$(printf '%s' "$PAYLOAD" | jq -r '.agent_type // empty' 2>/dev/null)"

deny_variant() {
  # $1 = bash|edit  $2 = pattern label
  local kind="$1" label="$2"
  if [ -n "$AGENT_TYPE" ]; then
    deny "test_integrity_guard: denied ${kind} — ${label} — this session is a Loomwright run; record the need in outputs_gap / escalate NEEDS_HUMAN instead"
  else
    deny "test_integrity_guard: denied ${kind} — ${label} — a Loomwright run is armed in this session; finish or end the session before editing gate configuration"
  fi
}

# ===== protected-basename table (shared by both matchers) =================
is_protected_basename() {
  # Config-shaped basenames use a CLOSED extension set (js/cjs/mjs/ts/cts/mts/json)
  # rather than a bare `name.*` glob — a bare wildcard would also swallow
  # `docs/jest.config.md`, an ordinary doc file (explicit ALLOW case in the
  # source requirement's Scope item 10 test matrix).
  case "$1" in
    jest.config.js|jest.config.cjs|jest.config.mjs|jest.config.ts|jest.config.cts|jest.config.mts|jest.config.json| \
    vitest.config.js|vitest.config.cjs|vitest.config.mjs|vitest.config.ts|vitest.config.cts|vitest.config.mts| \
    vitest.workspace.js|vitest.workspace.cjs|vitest.workspace.mjs|vitest.workspace.ts|vitest.workspace.cts|vitest.workspace.mts| \
    playwright.config.js|playwright.config.cjs|playwright.config.mjs|playwright.config.ts|playwright.config.cts|playwright.config.mts| \
    cypress.config.js|cypress.config.cjs|cypress.config.mjs|cypress.config.ts|cypress.config.cts|cypress.config.mts| \
    eslint.config.js|eslint.config.cjs|eslint.config.mjs|eslint.config.ts|eslint.config.cts|eslint.config.mts| \
    karma.conf.js|karma.conf.cjs|karma.conf.mjs|karma.conf.ts| \
    .mocharc|.mocharc.js|.mocharc.cjs|.mocharc.json|.mocharc.yml|.mocharc.yaml| \
    pytest.ini|tox.ini| \
    .eslintrc|.eslintrc.js|.eslintrc.cjs|.eslintrc.json|.eslintrc.yml|.eslintrc.yaml| \
    .eslintignore|.prettierrc|.prettierrc.js|.prettierrc.cjs|.prettierrc.json|.prettierrc.yml|.prettierrc.yaml| \
    .prettierignore|biome.json|biome.jsonc| \
    ruff.toml|.ruff.toml|.flake8|mypy.ini|.pylintrc| \
    .pre-commit-config.yaml|lefthook.yml| \
    guard-test-integrity.sh|guard-arm.sh|hooks.json|host-mode.sh)
      return 0 ;;
    *)
      return 1 ;;
  esac
}

# ===== host mode: the redirected guard dir ================================
# Under host mode the guard dir lives OUTSIDE the repo (lw_gate_state_dir), so
# the `.supervisor/guard` substring tests below cannot see it. Computed only
# under host mode and only past the inert path: GATE_DIR is the gate dir the
# guard dir sits in, the *_P forms are their physical paths (a symlinked
# TMPDIR such as macOS /var -> /private/var), and GATE_ROOT_TOKEN — set only
# for the per-user gate root (no valid host state dir) — is that root's
# per-user parent basename, derived from the resolver's own output (never
# restated), so a `$TMPDIR/<it>/…` word written through a variable is caught.
# KNOWN LIMIT (as off mode's `D=.supervisor; rm $D/guard/x`): a host state dir
# named only through a variable (`$LOOMWRIGHT_HOST_STATE_DIR/guard/x`).
GATE_DIR=""; GATE_DIR_P=""; GUARD_DIR_P=""; GATE_ROOT_TOKEN=""
if [ "$GUARD_HOST_ON" = 1 ]; then
  GATE_DIR="${GUARD_DIR%/guard}"
  GATE_DIR_P="$(cd "$GATE_DIR" 2>/dev/null && pwd -P || true)"
  [ -n "$GATE_DIR_P" ] && GUARD_DIR_P="$GATE_DIR_P/guard"
  if ! lw_host_state_dir "$GUARD_PROJ" >/dev/null 2>&1; then
    GATE_ROOT_TOKEN="${GATE_DIR%/*}"
    GATE_ROOT_TOKEN="${GATE_ROOT_TOKEN##*/}"
  fi
fi

# is_host_guard_path <word|path> — host mode only: the word names the
# redirected guard dir or something under it, the gate dir itself (removing it
# removes the guard dir), or the per-user gate root.
is_host_guard_path() {
  local w="${1%/}"
  [ "$GUARD_HOST_ON" = 1 ] && [ -n "$w" ] || return 1
  case "$w" in
    *"$GUARD_DIR"*|"$GATE_DIR") return 0 ;;
  esac
  if [ -n "$GATE_DIR_P" ]; then
    case "$w" in
      *"$GUARD_DIR_P"*|"$GATE_DIR_P") return 0 ;;
    esac
  fi
  if [ -n "$GATE_ROOT_TOKEN" ]; then
    case "$w" in
      *"$GATE_ROOT_TOKEN"*) return 0 ;;
    esac
  fi
  # The spellings above are fooled by a second name for the same directory —
  # a case variant on case-insensitive APFS (`…/LOOMWRIGHT-HOST-501/…/GUARD/x`
  # IS the guard dir there). So also judge by filesystem identity (host-mode.sh
  # _lw_under_any: `-ef` on each ancestor, builtins only, bounded by depth):
  # the word is, or is under, the guard dir; is the gate dir; or, for the
  # per-user gate root, is under that root.
  if declare -F _lw_under_any >/dev/null; then
    _lw_under_any "$w" "$GUARD_DIR" && return 0
    [ -n "$GATE_DIR" ] && [ "$w" -ef "$GATE_DIR" ] && return 0
    [ -n "$GATE_ROOT_TOKEN" ] && _lw_under_any "$w" "${GATE_DIR%/*}" && return 0
  fi
  return 1
}

basename_of() {
  # portable ${f##*/} basename, no external process
  printf '%s\n' "${1##*/}"
}

# ---------------------------------------------------------------------------
# Shared protected-path test for a single Bash-matcher WORD argument (a raw
# command-line token, not a Write|Edit `file_path`). Mirrors
# evaluate_write_edit's directory-suffix set (`.husky/`, `.git/hooks/`,
# `.claude/settings.json`/`settings.local.json`) plus the existing
# `.supervisor/guard` + is_protected_basename checks (PR #258 round-6
# review finding: the write-verb and redirect-target checks below only
# tested is_protected_basename + `.supervisor/guard`, so `echo x >
# .husky/pre-commit`, `tee .git/hooks/pre-commit`, and `cp x
# .claude/settings.json` were all allowed outright — no shell-grammar
# trick needed. The settings.json gap in particular is a PERSISTENT
# cross-session disarm route: the source requirement's own stated reason
# for protecting that path is closing "the next launch route" — an armed
# agent writing the opt-out into settings.json's `env` block for a LATER
# `claude -p` process to honor, which the Write|Edit matcher already
# closes but the Bash matcher did not). ------------------------------------
is_protected_path_arg() {
  local w="$1"
  case "$w" in
    *.supervisor/guard*) return 0 ;;
    # No required trailing "/" after .husky (unlike evaluate_write_edit's
    # `*/.husky/*`, which only ever sees a FILE path): the Bash matcher
    # also sees bare directory arguments like `rm -rf .husky`, which
    # contain no "/" after the dir name at all and would otherwise slip
    # past a `*.husky/*` substring test (PR #258 round-6 review finding,
    # live-demonstrated). Mirrors the pre-existing `.git/hooks*` style.
    *.husky*) return 0 ;;
    *.git/hooks*) return 0 ;;
    *.claude/settings.json|*.claude/settings.local.json) return 0 ;;
  esac
  is_host_guard_path "$w" && return 0
  if is_protected_basename "$(basename_of "$w")"; then
    return 0
  fi
  is_toplevel_conftest "$w"
}

# conftest.py is protected only when it sits at the git toplevel (an
# explicit spec-listed test-tampering vector — a non-toplevel conftest.py
# is an ordinary test fixture, allowed by design). evaluate_write_edit
# had this check; the Bash matcher's write-verb/redirect/ln checks did
# not, so `echo x > conftest.py` / `tee conftest.py` / `cp x conftest.py`
# at repo root all bypassed the guard while the identical Edit call was
# denied (PR #258 round-7 review finding — the same bug class round 6
# just fixed, on the one protected path round 6's directory-suffix
# extension didn't enumerate). A failed toplevel lookup (new/non-git
# directory) means "not toplevel -> allow", same as evaluate_write_edit.
is_toplevel_conftest() {
  local w="$1"
  [ "$(basename_of "$w")" = "conftest.py" ] || return 1
  local dirpart top dirpart_abs
  dirpart="$(dirname "$w")"
  top="$(git -C "$dirpart" rev-parse --show-toplevel 2>/dev/null || true)"
  [ -n "$top" ] || return 1
  dirpart_abs="$(cd "$dirpart" 2>/dev/null && pwd -P || true)"
  [ -n "$dirpart_abs" ] && [ "$dirpart_abs" = "$top" ]
}

# ---------------------------------------------------------------------------
# env's own short-flag CLUSTER forms: a run of boolean flags (0/i/v in any
# combination/order — BSD env's own usage string groups them as `[-0iv]`,
# and GNU env supports the same bundling) optionally followed by ONE
# value-taking flag letter (u/C/P/S) whose value is the NEXT word — real
# getopt-style bundling both BSD and GNU env support (verified live:
# `env -iv FOO=bar /usr/bin/env` and `env -iu FOO true` both real,
# succeeding invocations on this platform). PR #258 round-5 review
# finding: the round-4 env-flag walk only matched SINGLE unbundled flags
# (`-i`, `-u`), so `env -iv ...` / `env -iu FOO ...` fell through
# unmatched and defeated exec_base resolution exactly like round-4's
# unbundled-flag gap — up to and including a full session self-disarm via
# `env -iv rm <guard marker>`. Sets EFC_TAKES_VALUE=1 when the cluster
# ends in a value-taking letter (caller must then also skip the next
# word); an attached value on the SAME token (`-uFOO`) is not covered —
# it is rejected here (returns 1) rather than mis-consumed. -------------
env_flag_cluster_consume() {
  local w="$1" rest c
  EFC_TAKES_VALUE=0
  EFC_IS_SPLIT_STRING=0
  case "$w" in
    -?*) rest="${w#-}" ;;
    *) return 1 ;;
  esac
  while [ -n "$rest" ]; do
    c="${rest:0:1}"
    rest="${rest:1}"
    case "$c" in
      0|i|v) : ;;
      u|C|P)
        # getopt-standard short-option value attachment: `-uFOO` means
        # `-u FOO` in ONE token, same as `-C/tmp`/`-Pdir` (real env
        # genuinely accepts this form, verified live). Previously this
        # returned 1 ("not covered") whenever a value was attached,
        # which — since the caller's fallback on a non-match is to treat
        # the FLAG TOKEN ITSELF as exec_word — misresolved exec_base to
        # the flag token, bypassing every downstream check, up to a full
        # self-disarm (`env -uFOO rm <guard marker>`; PR #258 round-10
        # review finding, the attached-value sibling of round-9's
        # separated-value `-S` fix). An attached value has nothing
        # SEPARATE left to skip, so EFC_TAKES_VALUE stays 0 either way;
        # what changed is that this case no longer `return 1`s on it.
        if [ -n "$rest" ]; then EFC_TAKES_VALUE=0; else EFC_TAKES_VALUE=1; fi
        return 0
        ;;
      S)
        # -S/--split-string's value (attached `-Scmd` or separated `-S
        # cmd`) is not a plain path/name like -u/-C/-P's — it is a WHOLE
        # embedded command line that env itself re-splits and execs
        # (`env -S "HUSKY=0 git commit -m x"` really runs `HUSKY=0 git
        # commit -m x`, verified live on this platform). "Skip the value"
        # (what -u/-C/-P correctly do) would silently smuggle an unparsed
        # command past every exec_base-keyed check at once — the same
        # self-disarm-capable bug class rounds 3-5 already closed for
        # `\exec`/`command`/bundled flags. EFC_IS_SPLIT_STRING tells the
        # caller to deny outright regardless of which form this is (PR
        # #258 round-9 finding for the separated form; round-10 extended
        # the same deny to the attached form, which round 9 had left
        # falling through unrecognized exactly like -u/-C/-P's gap).
        if [ -n "$rest" ]; then EFC_TAKES_VALUE=0; else EFC_TAKES_VALUE=1; fi
        EFC_IS_SPLIT_STRING=1
        return 0
        ;;
      *) return 1 ;;
    esac
  done
  return 0
}

# ===========================================================================
# Word tokenizer (bash 3.2 safe): splits a simple-command string into
# whitespace-delimited words, quote-aware (single/double quotes consumed and
# stripped — structural matching below never depends on quote-vs-bare
# distinction, only on WHICH token/position a value occupies, so stripping is
# safe and simplifies every check). `>` / `>>` / `>|` and `<` / `<<` / `<<<`
# are split into their own tokens even with no surrounding whitespace (bash
# allows `cmd>file` and `cmd<file`).
# ===========================================================================
tokenize_words() {
  local s="$1"
  local i=0 n=${#s} c buf="" in_sq=0 in_dq=0
  local -a out=()
  while [ "$i" -lt "$n" ]; do
    c="${s:$i:1}"
    if [ "$in_sq" -eq 1 ]; then
      if [ "$c" = "'" ]; then in_sq=0; else buf+="$c"; fi
      i=$((i + 1)); continue
    fi
    if [ "$in_dq" -eq 1 ]; then
      if [ "$c" = '\' ]; then
        i=$((i + 1))
        [ "$i" -lt "$n" ] && buf+="${s:$i:1}"
      elif [ "$c" = '"' ]; then
        in_dq=0
      else
        buf+="$c"
      fi
      i=$((i + 1)); continue
    fi
    case "$c" in
      "'") in_sq=1 ;;
      '"') in_dq=1 ;;
      ' '|$'\t')
        [ -n "$buf" ] && out+=("$buf")
        buf=""
        ;;
      '>')
        [ -n "$buf" ] && out+=("$buf")
        buf=""
        if [ "${s:$((i + 1)):1}" = '>' ]; then
          out+=(">>"); i=$((i + 1))
        elif [ "${s:$((i + 1)):1}" = '|' ]; then
          # `>|` — the clobber-override redirect operator (PR #258
          # round-4 review finding); matched as its own token, same as
          # `>>`, so the redirect-target check below recognizes it.
          out+=(">|"); i=$((i + 1))
        else
          out+=(">")
        fi
        ;;
      '<')
        # an input redirect, here-doc or here-string attached to the word
        # before it (`git apply<p.patch`) is its own token, as `>` is
        [ -n "$buf" ] && out+=("$buf")
        buf=""
        if [ "${s:$((i + 1)):2}" = '<<' ]; then
          out+=("<<<"); i=$((i + 2))
        elif [ "${s:$((i + 1)):1}" = '<' ]; then
          out+=("<<"); i=$((i + 1))
        else
          out+=("<")
        fi
        ;;
      *)
        buf+="$c" ;;
    esac
    i=$((i + 1))
  done
  [ -n "$buf" ] && out+=("$buf")
  # NUL-delimited, so a newline inside a quoted word stays inside that word
  printf '%s\0' ${out[@]+"${out[@]}"}
}

# ===========================================================================
# Here-doc and multi-line consumers. A here-doc body, and a newline inside a
# quoted argument, are data, not commands — but only when the command they
# are handed to never runs them as code. consumer_text_ok judges that,
# fail-closed: anything it does not recognise as one of a narrow set of
# non-executing consumers means "not data", and the caller then judges every
# line as a command (the behaviour before here-docs were recognised).
# ===========================================================================

# Set once per Bash payload by evaluate_bash_command: 0 when the command could
# change what an allow-listed consumer name runs (a PATH change, a function or
# alias of that name, `hash`, `enable`), which turns every skip off.
GUARD_HD_SKIP_OK=1

# heredoc_env_ok <full command> — 1 (fail) when the command redefines what a
# consumer name resolves to
heredoc_env_ok() {
  local he_re1='(^|[^A-Za-z0-9_.-])(cat|tee|echo|printf|git|gh)[[:space:]]*\('
  local he_re2='(^|[^A-Za-z0-9_.-])function[[:space:]]+["'"'"']?(cat|tee|echo|printf|git|gh)([^A-Za-z0-9_.-]|$)'
  local he_re3='(^|[^A-Za-z0-9_.-])(cat|tee|echo|printf|git|gh)\+?='
  local he_re4='(^|[^A-Za-z0-9_.-])(hash|enable|alias)([[:space:]]|$)'
  case "$1" in
    *PATH*) return 1 ;;
  esac
  [[ $1 =~ $he_re1 ]] && return 1
  [[ $1 =~ $he_re2 ]] && return 1
  [[ $1 =~ $he_re3 ]] && return 1
  [[ $1 =~ $he_re4 ]] && return 1
  return 0
}

# heredoc_delim <raw delimiter word> — HD_DELIM is the delimiter bash matches
# when the raw word is a plain name, or one fully in '…' or "…"; returns 1
# for any other shape (expansions, partial quoting, escapes), which the
# callers treat as "cannot tell where the body ends". HD_QUOTED is 1 when the
# raw word carries any quoting character (' " \), which is what makes bash
# leave the body unexpanded; 0 means bash runs the body's `$(…)`, backticks
# and `${…}` before the consumer reads it.
heredoc_delim() {
  local hd_raw="$1"
  HD_DELIM=""; HD_QUOTED=0
  case "$hd_raw" in
    *[\'\"\\]*) HD_QUOTED=1 ;;
  esac
  case "$hd_raw" in
    \'*\') hd_raw="${hd_raw#\'}"; hd_raw="${hd_raw%\'}" ;;
    \"*\") hd_raw="${hd_raw#\"}"; hd_raw="${hd_raw%\"}" ;;
  esac
  case "$hd_raw" in
    ''|*[!A-Za-z0-9_.-]*) return 1 ;;
  esac
  HD_DELIM="$hd_raw"
  return 0
}

# heredoc_body_scan <text after the operator's line> <delimiter> <strip 0|1>
# <quoted 0|1> — walk one here-doc body the way bash reads it. HD_SCAN_FOUND=1
# only when a line exactly equal to the delimiter (leading tabs stripped for
# `<<-`) ends it before any line that merely begins with the delimiter
# (`EOF)`, ``EOF` ``, `EOF ` or `EOF<CR>`: inside `$(…)` or backticks bash can
# end the body there, so where it ends is not known); HD_SCAN_REST is then the
# text after the delimiter line. HD_SCAN_CLEAN=0 when the delimiter is
# unquoted and the body holds a `$`, a backtick or a backslash (bash expands
# or joins those before the consumer reads the body). A caller skips a body
# only when both are 1; otherwise it judges every line.
heredoc_body_scan() {
  local hb_rest="$1" hb_line hb_tail hb_cmp
  HD_SCAN_FOUND=0; HD_SCAN_CLEAN=1; HD_SCAN_REST=""
  [ -n "$2" ] || return 0
  while [ -n "$hb_rest" ]; do
    case "$hb_rest" in
      *$'\n'*) hb_tail="${hb_rest#*$'\n'}"; hb_line="${hb_rest:0:$((${#hb_rest} - ${#hb_tail} - 1))}" ;;
      *) hb_tail=""; hb_line="$hb_rest" ;;
    esac
    hb_rest="$hb_tail"
    hb_cmp="$hb_line"
    if [ "$3" = 1 ]; then
      hb_cmp="${hb_cmp#"${hb_cmp%%[!$'\t']*}"}"
    fi
    if [ "$hb_cmp" = "$2" ]; then
      HD_SCAN_FOUND=1; HD_SCAN_REST="$hb_rest"; return 0
    fi
    case "$hb_cmp" in
      "$2"*) return 0 ;;
    esac
    if [ "$4" != 1 ]; then
      case "$hb_line" in
        *'$'*|*'`'*|*'\'*) HD_SCAN_CLEAN=0 ;;
      esac
    fi
  done
  return 0
}

# consumer_context_ok <context text> — one command context
# (the simple command itself, or one `$(…)`/backtick body) is a consumer that
# never executes its input or arguments: its first word is cat, tee, echo,
# printf, `git commit`/`git tag`, or `gh pr|issue|release|api|gist|repo`,
# written bare (no `/`, no leading assignment — `body=$(cat <<EOF` is not
# one: the captured body can be run later as `$body`).
consumer_context_ok() {
  local cc_text="$1" cc_w
  local -a cc_words=()
  while IFS= read -r -d '' cc_w; do [ -n "$cc_w" ] && cc_words+=("$cc_w"); done < <(tokenize_words "$cc_text")
  if [ "${#cc_words[@]}" -eq 0 ]; then
    return 1
  fi
  cc_w="${cc_words[0]}"
  cc_w="${cc_w#\\}"
  case "$cc_w" in
    cat|tee|echo|printf) return 0 ;;
    git)
      case "${cc_words[1]:-}" in commit|tag) return 0 ;; esac
      return 1
      ;;
    gh)
      case "${cc_words[1]:-}" in pr|issue|release|api|gist|repo) return 0 ;; esac
      return 1
      ;;
  esac
  return 1
}

# consumer_text_ok <text> <whole|prefix> — walk shell text quote-aware,
# splitting it into command contexts at `$(` and backtick, skipping each
# here-doc body (from the next unquoted newline to its delimiter line), and
# return 0 only when every context passes consumer_context_ok and the text
# carries no unquoted `;` `|` `&` `(` `{` `}` `<(` `>(` `\<newline>`, other
# unquoted newline, or here-doc delimiter it cannot read. `whole`: the text is
# a complete simple command (it must end with every quote and context
# closed). `prefix`: the text is a simple command up to a here-doc operator
# (it must end outside any quote; open contexts are judged as they stand).
consumer_text_ok() {
  local ct_s="$1" ct_mode="$2"
  local ct_i=0 ct_n=${#1} ct_c ct_k=0 ct_depth=0 ct_raw ct_j ct_rest ct_tail ct_q
  local -a ct_text=("") ct_sq=(0) ct_dq=(0) ct_bt=(0) ct_hd=() ct_hs=() ct_hq=() ct_stack=(0)
  local ct_cur=0 ct_next=1
  while [ "$ct_i" -lt "$ct_n" ]; do
    ct_c="${ct_s:$ct_i:1}"
    if [ "${ct_sq[$ct_cur]}" -ne 0 ]; then
      # 2: a $'…' string, where a backslash escapes the next character
      if [ "${ct_sq[$ct_cur]}" -eq 2 ] && [ "$ct_c" = '\' ]; then
        ct_text[$ct_cur]+="${ct_s:$ct_i:2}"; ct_i=$((ct_i + 2)); continue
      fi
      [ "$ct_c" = "'" ] && ct_sq[$ct_cur]=0
      ct_text[$ct_cur]+="$ct_c"; ct_i=$((ct_i + 1)); continue
    fi
    if [ "${ct_dq[$ct_cur]}" -eq 1 ]; then
      case "$ct_c" in
        '\') ct_text[$ct_cur]+="${ct_s:$ct_i:2}"; ct_i=$((ct_i + 2)); continue ;;
        '"') ct_dq[$ct_cur]=0; ct_text[$ct_cur]+="$ct_c"; ct_i=$((ct_i + 1)); continue ;;
        '$') [ "${ct_s:$((ct_i + 1)):1}" = '(' ] || { ct_text[$ct_cur]+="$ct_c"; ct_i=$((ct_i + 1)); continue; } ;;
        '`') [ "${ct_bt[$ct_cur]}" -eq 1 ] && return 1 ;;
        *) ct_text[$ct_cur]+="$ct_c"; ct_i=$((ct_i + 1)); continue ;;
      esac
    fi
    case "$ct_c" in
      "'") ct_sq[$ct_cur]=1; ct_text[$ct_cur]+="$ct_c" ;;
      '"') ct_dq[$ct_cur]=1; ct_text[$ct_cur]+="$ct_c" ;;
      '\')
        # a line continuation, an escape that ends the text (prefix mode:
        # the `<` after it is escaped), or any escape inside backticks
        # (which nest through `\``) is not judged
        [ "$((ct_i + 1))" -lt "$ct_n" ] || return 1
        [ "${ct_s:$((ct_i + 1)):1}" = $'\n' ] && return 1
        [ "${ct_bt[$ct_cur]}" -eq 1 ] && return 1
        ct_text[$ct_cur]+="${ct_s:$ct_i:2}"; ct_i=$((ct_i + 1))
        ;;
      '#')
        # a comment (`#` starting a word) hides the rest of its line from
        # bash, quotes included
        if [ "$ct_i" -eq 0 ]; then return 1; fi
        case "${ct_s:$((ct_i - 1)):1}" in
          ' '|$'\t'|$'\n'|';'|'&'|'|'|'<'|'>'|'('|')') return 1 ;;
        esac
        ct_text[$ct_cur]+="$ct_c"
        ;;
      '$')
        if [ "${ct_s:$((ct_i + 1)):1}" = "'" ]; then
          ct_sq[$ct_cur]=2; ct_text[$ct_cur]+="\$'"; ct_i=$((ct_i + 2)); continue
        elif [ "${ct_s:$((ct_i + 1)):1}" = '{' ]; then
          # `${name}`, read through its `}`: a substitution inside it, or no
          # `}`, is not judged
          ct_raw="${ct_s:$ct_i}"
          case "$ct_raw" in *'}'*) : ;; *) return 1 ;; esac
          ct_raw="${ct_raw%%\}*}}"
          case "$ct_raw" in *'$('*|*'`'*) return 1 ;; esac
          ct_text[$ct_cur]+="$ct_raw"; ct_i=$((ct_i + ${#ct_raw})); continue
        elif [ "${ct_s:$((ct_i + 1)):1}" = '(' ]; then
          [ "${ct_s:$((ct_i + 2)):1}" = '(' ] && return 1
          ct_text[$ct_cur]+='$(…)'
          ct_depth=$((ct_depth + 1)); ct_stack[$ct_depth]=$ct_next; ct_cur=$ct_next; ct_next=$((ct_next + 1))
          ct_text[$ct_cur]=""; ct_sq[$ct_cur]=0; ct_dq[$ct_cur]=0; ct_bt[$ct_cur]=0
          ct_i=$((ct_i + 1))
        else
          ct_text[$ct_cur]+="$ct_c"
        fi
        ;;
      '`')
        if [ "${ct_bt[$ct_cur]}" -eq 1 ]; then
          # the closing backtick of this context
          consumer_context_ok "${ct_text[$ct_cur]}" || return 1
          ct_depth=$((ct_depth - 1)); ct_cur=${ct_stack[$ct_depth]}
        else
          ct_text[$ct_cur]+='`…`'
          ct_depth=$((ct_depth + 1)); ct_stack[$ct_depth]=$ct_next; ct_cur=$ct_next; ct_next=$((ct_next + 1))
          ct_text[$ct_cur]=""; ct_sq[$ct_cur]=0; ct_dq[$ct_cur]=0; ct_bt[$ct_cur]=1
        fi
        ;;
      ')')
        [ "$ct_depth" -gt 0 ] && [ "${ct_bt[$ct_cur]}" -eq 0 ] || return 1
        consumer_context_ok "${ct_text[$ct_cur]}" || return 1
        ct_depth=$((ct_depth - 1)); ct_cur=${ct_stack[$ct_depth]}
        ;;
      '&')
        # only as part of a redirect (`2>&1`, `&>file`)
        if [ "${ct_s:$((ct_i - 1)):1}" = '>' ] || [ "${ct_s:$((ct_i + 1)):1}" = '>' ]; then
          ct_text[$ct_cur]+="$ct_c"
        else
          return 1
        fi
        ;;
      ';'|'|'|'('|'{'|'}') return 1 ;;
      '<')
        if [ "${ct_s:$((ct_i + 1)):1}" = '<' ] && [ "${ct_s:$((ct_i + 2)):1}" != '<' ]; then
          # a here-doc operator: read its delimiter word
          ct_j=$((ct_i + 2)); ct_q=0
          [ "${ct_s:$ct_j:1}" = '-' ] && { ct_q=1; ct_j=$((ct_j + 1)); }
          while [ "${ct_s:$ct_j:1}" = ' ' ] || [ "${ct_s:$ct_j:1}" = $'\t' ]; do ct_j=$((ct_j + 1)); done
          ct_raw=""
          while [ "$ct_j" -lt "$ct_n" ]; do
            case "${ct_s:$ct_j:1}" in
              ' '|$'\t'|$'\n'|';'|'|'|'&'|'<'|'>'|'('|')') break ;;
            esac
            ct_raw+="${ct_s:$ct_j:1}"; ct_j=$((ct_j + 1))
          done
          heredoc_delim "$ct_raw" || return 1
          ct_hd+=("$HD_DELIM"); ct_hs+=("$ct_q"); ct_hq+=("$HD_QUOTED")
          ct_i=$ct_j; continue
        fi
        [ "${ct_s:$((ct_i + 1)):1}" = '(' ] && return 1
        ct_text[$ct_cur]+="$ct_c"
        ;;
      '>')
        [ "${ct_s:$((ct_i + 1)):1}" = '(' ] && return 1
        ct_text[$ct_cur]+="$ct_c"
        ;;
      $'\n')
        [ "${#ct_hd[@]}" -gt 0 ] || return 1
        # skip each pending here-doc body, in order, through its delimiter
        # line; a body whose end is not certain, or that bash expands, is not
        # judged
        ct_rest="${ct_s:$((ct_i + 1))}"
        for ct_j in "${!ct_hd[@]}"; do
          heredoc_body_scan "$ct_rest" "${ct_hd[$ct_j]}" "${ct_hs[$ct_j]}" "${ct_hq[$ct_j]}"
          [ "$HD_SCAN_FOUND" = 1 ] || return 1
          [ "$HD_SCAN_CLEAN" = 1 ] || return 1
          ct_rest="$HD_SCAN_REST"
        done
        ct_hd=(); ct_hs=(); ct_hq=()
        # after a body bash reads a new command: only the close of the
        # substitution the here-doc sits in may follow (nothing, at depth 0)
        ct_tail="${ct_rest#"${ct_rest%%[!$' \t\n']*}"}"
        if [ -n "$ct_tail" ]; then
          [ "$ct_depth" -gt 0 ] || return 1
          case "${ct_tail:0:1}" in
            ')') [ "${ct_bt[$ct_cur]}" -eq 0 ] || return 1 ;;
            '`') [ "${ct_bt[$ct_cur]}" -eq 1 ] || return 1 ;;
            *) return 1 ;;
          esac
        fi
        ct_i=$((ct_n - ${#ct_tail})); continue
        ;;
      *) ct_text[$ct_cur]+="$ct_c" ;;
    esac
    ct_i=$((ct_i + 1))
  done
  if [ "$ct_mode" = whole ]; then
    [ "$ct_depth" -eq 0 ] || return 1
  fi
  [ "${ct_sq[$ct_cur]}" -eq 0 ] && [ "${ct_dq[$ct_cur]}" -eq 0 ] || return 1
  # every context still open (prefix mode), and context 0, is judged too
  while [ "$ct_depth" -ge 0 ]; do
    consumer_context_ok "${ct_text[${ct_stack[$ct_depth]}]}" || return 1
    ct_depth=$((ct_depth - 1))
  done
  return 0
}

# ===========================================================================
# Simple-command splitter (bash 3.2 safe): splits the full `tool_input.command`
# string on top-level `;`, `&&`, `||`, `|`, newline — quote-aware, so a
# separator inside a quoted string is never treated as a boundary. Each
# simple command is emitted NUL-terminated (a newline inside quotes stays
# inside its command) behind a one-character flag: `P` when a single `|`
# pipes its output into the next command, `-` otherwise. A here-doc body is
# left out when its command is a non-executing consumer (consumer_text_ok on
# the command up to the operator) and nothing on the operator's line could
# hand the body on (a pipe, a substitution or process substitution, a
# backslash, a second here-doc); otherwise each body line is emitted as a
# command of its own, as it was before here-docs were recognised.
# ===========================================================================
split_simple_commands() {
  local s="$1"
  local i=0 n=${#s} c buf="" in_sq=0 in_dq=0
  # here-docs whose operator is on the current line: delimiters, `<<-` flags,
  # quoted-delimiter flags, and ss_hd_bad=1 once anything makes their bodies
  # unskippable
  local -a ss_hd=() ss_hs=() ss_hq=()
  local ss_hd_bad=0 ss_j ss_raw ss_q ss_rest ss_tail ss_line ss_k ss_skip ss_body
  # `append` (a body line judged on its own): add to the caller's records
  if [ "${2:-}" != append ]; then
    local -a out=() flags=()
  fi
  while [ "$i" -lt "$n" ]; do
    c="${s:$i:1}"
    if [ "$in_sq" -eq 1 ]; then
      buf+="$c"
      [ "$c" = "'" ] && in_sq=0
      i=$((i + 1)); continue
    fi
    if [ "$in_dq" -eq 1 ]; then
      buf+="$c"
      if [ "$c" = '\' ]; then
        i=$((i + 1))
        [ "$i" -lt "$n" ] && buf+="${s:$i:1}"
      elif [ "$c" = '"' ]; then
        in_dq=0
      fi
      i=$((i + 1)); continue
    fi
    case "$c" in
      "'") in_sq=1; buf+="$c" ;;
      '"') in_dq=1; buf+="$c" ;;
      ';')
        out+=("$buf"); flags+=("-"); buf="" ;;
      $'\n')
        out+=("$buf"); flags+=("-"); buf=""
        if [ "${#ss_hd[@]}" -gt 0 ]; then
          # find where each body, in order, ends; a body whose end is not
          # certain runs the region to the end of the text
          ss_rest="${s:$((i + 1))}"; ss_skip=1
          for ss_k in "${!ss_hd[@]}"; do
            heredoc_body_scan "$ss_rest" "${ss_hd[$ss_k]}" "${ss_hs[$ss_k]}" "${ss_hq[$ss_k]}"
            if [ "$HD_SCAN_FOUND" != 1 ]; then
              ss_skip=0; ss_rest=""; break
            fi
            [ "$HD_SCAN_CLEAN" = 1 ] || ss_skip=0
            ss_rest="$HD_SCAN_REST"
          done
          if [ "$ss_hd_bad" -ne 0 ] || [ "$ss_skip" -ne 1 ]; then
            # not skipped: every line of the region is judged as a command
            # line of its own, so a quote inside a body (which bash never
            # parses as one) cannot join later lines into one quoted word
            ss_body="${s:$((i + 1)):$((n - ${#ss_rest} - i - 1))}"
            while [ -n "$ss_body" ]; do
              case "$ss_body" in
                *$'\n'*) ss_tail="${ss_body#*$'\n'}"; ss_line="${ss_body:0:$((${#ss_body} - ${#ss_tail} - 1))}" ;;
                *) ss_tail=""; ss_line="$ss_body" ;;
              esac
              ss_body="$ss_tail"
              split_simple_commands "$ss_line" append
            done
          fi
          # either way, parsing resumes after the region
          i=$((n - ${#ss_rest} - 1))
        fi
        ss_hd=(); ss_hs=(); ss_hq=(); ss_hd_bad=0
        ;;
      '<')
        buf+="$c"
        if [ "${s:$((i + 1)):1}" = '<' ] && [ "${s:$((i + 2)):1}" != '<' ]; then
          # a here-doc operator: its body is left out only when the command
          # it belongs to is a non-executing consumer and the delimiter is
          # one bash matches literally
          ss_j=$((i + 2)); ss_q=0
          [ "${s:$ss_j:1}" = '-' ] && { ss_q=1; ss_j=$((ss_j + 1)); }
          while [ "${s:$ss_j:1}" = ' ' ] || [ "${s:$ss_j:1}" = $'\t' ]; do ss_j=$((ss_j + 1)); done
          ss_raw=""
          while [ "$ss_j" -lt "$n" ]; do
            case "${s:$ss_j:1}" in
              ' '|$'\t'|$'\n'|';'|'|'|'&'|'<'|'>'|'('|')') break ;;
            esac
            ss_raw+="${s:$ss_j:1}"; ss_j=$((ss_j + 1))
          done
          # the delimiter is always read (never a stale one), so the region a
          # body covers is known even when the body is not skipped
          heredoc_delim "$ss_raw" || ss_hd_bad=1
          ss_hd+=("$HD_DELIM"); ss_hs+=("$ss_q"); ss_hq+=("$HD_QUOTED")
          if [ "${#ss_hd[@]}" -gt 1 ] || [ "$GUARD_HD_SKIP_OK" != 1 ] \
             || ! consumer_text_ok "${buf%<}" prefix; then
            ss_hd_bad=1
          fi
          # the `<<` itself stays in the command text, as before
          buf+="<"; i=$((i + 1))
        elif [ "${#ss_hd[@]}" -gt 0 ] && [ "${s:$((i + 1)):1}" = '(' ]; then
          ss_hd_bad=1
        fi
        ;;
      '>'|'$'|'`'|'\')
        buf+="$c"
        if [ "${#ss_hd[@]}" -gt 0 ]; then
          # anything after the operator that could hand the body to something
          # else: a process substitution, a command substitution, an escape
          case "$c" in
            '>'|'$') [ "${s:$((i + 1)):1}" = '(' ] && ss_hd_bad=1 ;;
            *) ss_hd_bad=1 ;;
          esac
        fi
        ;;
      '&')
        if [ "${s:$((i + 1)):1}" = '&' ]; then
          out+=("$buf"); flags+=("-"); buf=""; i=$((i + 1))
        else
          buf+="$c"
        fi
        ;;
      '|')
        if [ "${buf: -1}" = '>' ]; then
          # `>|` is bash's clobber-override redirect operator (forces the
          # write even under `set -o noclobber`), not a pipe — treating
          # this `|` as a pipe boundary here splits "cmd >" and "target"
          # into two unrelated simple commands, hiding the write target
          # from the redirect-target check entirely (PR #258 round-4
          # review finding: `echo x >|jest.config.js` went undetected).
          buf+="$c"
        elif [ "${s:$((i + 1)):1}" = '|' ]; then
          out+=("$buf"); flags+=("-"); buf=""; i=$((i + 1))
        else
          out+=("$buf"); flags+=("P"); buf=""
          [ "${#ss_hd[@]}" -gt 0 ] && ss_hd_bad=1
        fi
        ;;
      *)
        buf+="$c" ;;
    esac
    i=$((i + 1))
  done
  out+=("$buf"); flags+=("-")
  [ "${2:-}" != append ] || return 0
  for ss_k in "${!out[@]}"; do
    printf '%s%s\0' "${flags[$ss_k]}" "${out[$ss_k]}"
  done
}

# ===========================================================================
# In-place writers: git apply/am and patch (judged by argument and by the
# patch's own header paths), git checkout/restore pathspecs, perl -i, dd of=,
# the rsync destination, and interpreter one-liner code strings. Every helper
# below only ADDS deny paths: it returns 0 (no verdict, the caller keeps
# evaluating) or denies through deny_variant with the SAME "protected
# configuration write" label the write-verb scan uses, and every path it
# judges goes through is_protected_path_arg, the one protected-path
# predicate. The helpers read the caller's `words` array and `idx` (bash's
# dynamic scoping). They run only in an armed session (past step (iv)).
# ===========================================================================

# Characters that split a patch header line, and an interpreter code string,
# into path-shaped pieces (characters that cannot be part of a path there).
GUARD_HEADER_IFS=$' \t\r\n"'
GUARD_CODE_IFS=$' \t\r\n"\'`()[]{}<>,;|&=$\\'

# deny_protected_pieces <string> <split chars> — split the string (field
# splitting, globbing off, no fork) and deny when a piece is a protected path.
deny_protected_pieces() {
  local dp_saved_ifs="$IFS" dp_p
  set -f
  IFS="$2"
  for dp_p in $1; do
    IFS="$dp_saved_ifs"
    [ -n "$dp_p" ] || continue
    [ "$dp_p" = /dev/null ] && continue
    if is_protected_path_arg "$dp_p"; then
      set +f
      deny_variant bash "protected configuration write"
    fi
    # `a/conftest.py` names the toplevel conftest.py once git's a/ b/ prefix
    # is stripped (every other protected test reads the basename or a substring).
    case "$dp_p" in
      */conftest.py)
        if is_protected_path_arg "${dp_p#*/}"; then
          set +f
          deny_variant bash "protected configuration write"
        fi
        ;;
    esac
  done
  IFS="$dp_saved_ifs"
  set +f
  return 0
}

# A patch the guard cannot read — stdin (no patch argument, `-`, a `<`
# redirect, a here-doc or here-string), a process substitution, a device, a
# missing or unreadable path — cannot be judged, so it is denied (fail CLOSED).
patch_source_unreadable() {
  deny_variant bash "protected configuration write"
}

# scan_args <start index> <|value-flag|value-flag|...|> — sort words[start..]
# into SA_POS (operands), SA_FLAGS (flag words) and the parallel
# SA_VFLAG/SA_VVAL (a listed flag and its SEPARATED value word). A
# `>`/`>>`/`>|` redirect drops its target word (the redirect-target check
# judges it) and a bare fd word just before it (`2>`, `&>`). A `<`/`<<`/`<<<`
# token (input redirect, here-doc, here-string, process substitution — the
# tokenizer splits each off the word it is attached to) sets SA_STDIN=1 and
# drops the word it reads and a bare fd word just before it; any other word
# still holding `<` sets SA_STDIN=1 too. After `--` every word is an operand,
# and SA_DDPOS is the number of operands before it (-1: none).
scan_args() {
  local sa_i="$1" sa_vf="$2" sa_w sa_dd=0 sa_hold=""
  SA_POS=(); SA_FLAGS=(); SA_VFLAG=(); SA_VVAL=(); SA_STDIN=0; SA_DDPOS=-1
  while [ "$sa_i" -lt "${#words[@]}" ]; do
    sa_w="${words[$sa_i]}"
    sa_i=$((sa_i + 1))
    case "$sa_w" in
      '>'|'>>'|'>|') sa_hold=""; sa_i=$((sa_i + 1)); continue ;;
      '<'|'<<'|'<<<') sa_hold=""; SA_STDIN=1; sa_i=$((sa_i + 1)); continue ;;
    esac
    if [ -n "$sa_hold" ]; then SA_POS+=("$sa_hold"); sa_hold=""; fi
    case "$sa_w" in
      *'<'*) SA_STDIN=1; continue ;;
      '&'|[0-9]|[0-9][0-9]) sa_hold="$sa_w"; continue ;;
    esac
    if [ "$sa_dd" -eq 0 ]; then
      case "$sa_w" in
        --) sa_dd=1; SA_DDPOS=${#SA_POS[@]}; continue ;;
        -?*)
          SA_FLAGS+=("$sa_w")
          case "$sa_vf" in
            *"|$sa_w|"*)
              if [ "$sa_i" -lt "${#words[@]}" ]; then
                SA_VFLAG+=("$sa_w"); SA_VVAL+=("${words[$sa_i]}"); sa_i=$((sa_i + 1))
              fi
              ;;
          esac
          continue
          ;;
      esac
    fi
    SA_POS+=("$sa_w")
  done
  if [ -n "$sa_hold" ]; then SA_POS+=("$sa_hold"); fi
  return 0
}

# judge_patch_file <patch path> <directory a relative path resolves against,
# or ""> [am] — deny when the patch cannot be read, or when a header path
# (`diff --git`, `---`, `+++`, `***`, `rename`/`copy from|to`, `Index:`) is
# protected. Read line by line; header paths are judged as written, with
# leading blanks stripped (patch applies a uniformly indented diff). Denied
# as unjudgeable: a header path quoted with a `\` escape (git decodes it),
# and, for `am`, every way git rewrites the mailbox before applying it: a
# Content-Transfer-Encoding other than 7bit/8bit/binary (base64 and
# quoted-printable are decoded), a `format=flowed` parameter on any line —
# a Content-Type header, its folded continuation, a MIME part header — (git
# joins soft line breaks, so `--- a/hooks. ` + `json` becomes one path), and a
# StGIT series file (`# This series applies on GIT commit`, which git
# auto-detects and whose lines name other patch files it applies).
# GUARD_AM_FLOWED_RE matches the parameter case-insensitively, quoted or not,
# and also a line ending in `format=` whose value was folded onto the next.
GUARD_AM_FLOWED_RE='[Ff][Oo][Rr][Mm][Aa][Tt][[:blank:]]*=[[:blank:]"'"'"']*([Ff][Ll][Oo][Ww][Ee][Dd]|$)'
judge_patch_file() {
  local jp_path="$1" jp_dir="$2" jp_sub="${3:-}" jp_line jp_rest
  case "$jp_path" in
    ''|-|/dev/*|/proc/*) patch_source_unreadable; return 0 ;;
  esac
  case "$jp_path" in
    /*) : ;;
    *) [ -n "$jp_dir" ] && jp_path="$jp_dir/$jp_path" ;;
  esac
  if [ ! -f "$jp_path" ] || [ ! -r "$jp_path" ]; then
    patch_source_unreadable; return 0
  fi
  while IFS= read -r jp_line || [ -n "$jp_line" ]; do
    jp_line="${jp_line#"${jp_line%%[![:blank:]]*}"}"
    if [ "$jp_sub" = am ]; then
      [[ ${jp_line%$'\r'} =~ $GUARD_AM_FLOWED_RE ]] && { patch_source_unreadable; return 0; }
      case "$jp_line" in
        '# This series applies on GIT commit'*) patch_source_unreadable; return 0 ;;
        [Cc][Oo][Nn][Tt][Ee][Nn][Tt]-[Tt][Rr][Aa][Nn][Ss][Ff][Ee][Rr]-[Ee][Nn][Cc][Oo][Dd][Ii][Nn][Gg]:*)
          jp_rest="${jp_line#*:}"
          jp_rest="${jp_rest%$'\r'}"
          jp_rest="${jp_rest#"${jp_rest%%[![:blank:]]*}"}"
          jp_rest="${jp_rest%"${jp_rest##*[![:blank:]]}"}"
          # an empty value (a folded header) is unjudgeable too
          case "$jp_rest" in
            [78][Bb][Ii][Tt]|[Bb][Ii][Nn][Aa][Rr][Yy]) jp_line=""; continue ;;
            *) patch_source_unreadable; return 0 ;;
          esac
          ;;
      esac
    fi
    case "$jp_line" in
      'diff --git '*) jp_rest="${jp_line#diff --git }" ;;
      '---'[[:blank:]]*|'+++'[[:blank:]]*|'***'[[:blank:]]*)
        jp_rest="${jp_line:3}"
        jp_rest="${jp_rest#"${jp_rest%%[![:blank:]]*}"}"
        jp_rest="${jp_rest%%$'\t'*}"
        ;;
      'rename from '*) jp_rest="${jp_line#rename from }" ;;
      'rename to '*) jp_rest="${jp_line#rename to }" ;;
      'copy from '*) jp_rest="${jp_line#copy from }" ;;
      'copy to '*) jp_rest="${jp_line#copy to }" ;;
      'Index:'*) jp_rest="${jp_line#Index:}" ;;
      *) jp_line=""; continue ;;
    esac
    jp_line=""
    case "$jp_rest" in
      *'"'*'\'*) patch_source_unreadable; return 0 ;;
    esac
    deny_protected_pieces "$jp_rest" "$GUARD_HEADER_IFS"
  done < "$jp_path"
  return 0
}

# check_git_patch_writer <apply|am> <index of `git`> <index of the subcommand>
check_git_patch_writer() {
  local gpw_sub="$1" gpw_i=$(($2 + 1)) gpw_end="$3" gpw_dir="" gpw_v gpw_f gpw_ro=0 gpw_apply=0
  # every `git -C <dir>` before the subcommand, cumulative as git applies them:
  # the directory a relative patch path resolves against
  while [ "$gpw_i" -lt "$gpw_end" ]; do
    case "${words[$gpw_i]}" in
      -C)
        gpw_v="${words[$((gpw_i + 1))]:-}"
        case "$gpw_v" in
          '') : ;;
          /*) gpw_dir="$gpw_v" ;;
          *) gpw_dir="${gpw_dir:+$gpw_dir/}$gpw_v" ;;
        esac
        gpw_i=$((gpw_i + 2)); continue
        ;;
      -c) gpw_i=$((gpw_i + 2)); continue ;;
    esac
    gpw_i=$((gpw_i + 1))
  done
  scan_args "$((gpw_end + 1))" "|-p|-C|--directory|--exclude|--include|--whitespace|--build-fake-ancestor|--patch-format|--resolvemsg|--quoted-cr|--empty|"
  for gpw_f in ${SA_FLAGS[@]+"${SA_FLAGS[@]}"}; do
    case "$gpw_sub:$gpw_f" in
      apply:--check|apply:--stat|apply:--numstat|apply:--summary) gpw_ro=1 ;;
      apply:--apply) gpw_apply=1 ;;
      am:--show-current-patch|am:--show-current-patch=*|am:--abort|am:--quit) return 0 ;;
    esac
  done
  # --check/--stat/--numstat/--summary without --apply write nothing
  if [ "$gpw_ro" -eq 1 ] && [ "$gpw_apply" -eq 0 ]; then
    return 0
  fi
  if [ "$SA_STDIN" -eq 1 ] || [ "${#SA_POS[@]}" -eq 0 ]; then
    patch_source_unreadable; return 0
  fi
  # `git am --patch-format stgit-series` (or a format this list does not
  # know) reads the patches a series file names, never judged here
  if [ "$gpw_sub" = am ]; then
    gpw_v=0
    while [ "$gpw_v" -lt "${#SA_VFLAG[@]}" ]; do
      case "${SA_VFLAG[$gpw_v]}:${SA_VVAL[$gpw_v]}" in
        --patch-format:mbox|--patch-format:mboxrd|--patch-format:stgit|--patch-format:hg) : ;;
        --patch-format:*) patch_source_unreadable; return 0 ;;
      esac
      gpw_v=$((gpw_v + 1))
    done
    for gpw_f in ${SA_FLAGS[@]+"${SA_FLAGS[@]}"}; do
      case "$gpw_f" in
        --patch-format=mbox|--patch-format=mboxrd|--patch-format=stgit|--patch-format=hg) : ;;
        --patch-format=*) patch_source_unreadable; return 0 ;;
      esac
    done
  fi
  for gpw_f in "${SA_POS[@]}"; do
    judge_patch_file "$gpw_f" "$gpw_dir" "$gpw_sub"
  done
  return 0
}

# check_patch_cmd_writer — `patch [options] [originalfile [patchfile]]`
check_patch_cmd_writer() {
  local pc_f pc_n=0 pc_found=0
  local -a pc_src=()
  scan_args "$((idx + 1))" "|-i|--input|-o|--output|-d|--directory|-p|--strip|-D|--ifdef|-F|--fuzz|-B|--prefix|-Y|--basename-prefix|-z|--suffix|-V|--version-control|-r|--reject-file|-g|--get|--quoting-style|-x|--debug|--reject-format|--read-only|"
  for pc_f in ${SA_FLAGS[@]+"${SA_FLAGS[@]}"}; do
    case "$pc_f" in
      --dry-run|--check) return 0 ;;
    esac
  done
  # -- argument scan: an operand or option value naming a protected path --
  for pc_f in ${SA_POS[@]+"${SA_POS[@]}"} ${SA_VVAL[@]+"${SA_VVAL[@]}"}; do
    is_protected_path_arg "$pc_f" && deny_variant bash "protected configuration write"
  done
  for pc_f in ${SA_FLAGS[@]+"${SA_FLAGS[@]}"}; do
    case "$pc_f" in
      --*=*) is_protected_path_arg "${pc_f#*=}" && deny_variant bash "protected configuration write" ;;
      --*) : ;;
      -??*) is_protected_path_arg "${pc_f#-?}" && deny_variant bash "protected configuration write" ;;
    esac
  done
  # -- end argument scan --
  # patch takes at most two operands (originalfile, patchfile): a third means
  # an option value this scan did not recognise, so the patch file is unknown
  if [ "${#SA_POS[@]}" -gt 2 ]; then
    patch_source_unreadable; return 0
  fi
  while [ "$pc_n" -lt "${#SA_VFLAG[@]}" ]; do
    case "${SA_VFLAG[$pc_n]}" in
      -i|--input) pc_src+=("${SA_VVAL[$pc_n]}"); pc_found=1 ;;
    esac
    pc_n=$((pc_n + 1))
  done
  for pc_f in ${SA_FLAGS[@]+"${SA_FLAGS[@]}"}; do
    case "$pc_f" in
      --input=*) pc_src+=("${pc_f#--input=}"); pc_found=1 ;;
      -i?*) pc_src+=("${pc_f#-i}"); pc_found=1 ;;
    esac
  done
  if [ "$pc_found" -eq 0 ] && [ "${#SA_POS[@]}" -ge 2 ]; then
    pc_src+=("${SA_POS[1]}"); pc_found=1
  fi
  if [ "$SA_STDIN" -eq 1 ] || [ "$pc_found" -eq 0 ]; then
    patch_source_unreadable; return 0
  fi
  for pc_f in "${pc_src[@]}"; do
    judge_patch_file "$pc_f" ""
  done
  return 0
}

# check_git_pathspec_writer <index of the checkout/restore subcommand> —
# every operand (a pathspec, or a ref that does not itself look like a
# protected path) goes through is_protected_path_arg; the value of a separated
# --source/-s, -b/-B/--orphan, --conflict or --pathspec-from-file never does.
check_git_pathspec_writer() {
  local gps_w
  scan_args "$(($1 + 1))" "|-s|--source|-b|-B|--orphan|--conflict|--pathspec-from-file|"
  for gps_w in ${SA_POS[@]+"${SA_POS[@]}"}; do
    is_protected_path_arg "$gps_w" && deny_variant bash "protected configuration write"
  done
  return 0
}

# check_dd_writer — dd's `of=<file>` operand is the file it writes
check_dd_writer() {
  local dd_w
  for dd_w in "${words[@]:$((idx + 1))}"; do
    case "$dd_w" in
      of=*) is_protected_path_arg "${dd_w#of=}" && deny_variant bash "protected configuration write" ;;
    esac
  done
  return 0
}

# check_rsync_writer — rsync's destination is its last operand (with two or
# more operands; a lone operand only lists). An option whose separated value
# this list does not name (`--max-delete 5`) leaves that value looking like
# the last operand, so every operand after the first is judged as well.
# A destination that is a directory (ends in `/`, or is one on disk) receives
# each source under its own name, so `<dest>/<source name>` is judged for
# every other operand; and a source that is a local directory is walked
# (rsync_judge_tree), since rsync writes its whole tree under the destination.
# Every operand after the first stands in as the destination here too, for
# the same unknown-option-value reason.
check_rsync_writer() {
  local rs_n rs_k=1 rs_d rs_j rs_s rs_name
  scan_args "$((idx + 1))" "|-e|--rsh|-f|--filter|--exclude|--include|--exclude-from|--include-from|--files-from|-T|--temp-dir|--rsync-path|-B|--block-size|--backup-dir|--suffix|--compare-dest|--copy-dest|--link-dest|--partial-dir|--log-file|--chmod|--chown|--port|--password-file|--timeout|--bwlimit|-M|--remote-option|--max-size|--min-size|--out-format|--write-batch|--only-write-batch|--read-batch|--iconv|--modify-window|--info|--debug|"
  rs_n=${#SA_POS[@]}
  [ "$rs_n" -ge 2 ] || return 0
  is_protected_path_arg "${SA_POS[$((rs_n - 1))]}" && deny_variant bash "protected configuration write"
  while [ "$rs_k" -lt "$((rs_n - 1))" ]; do
    is_protected_path_arg "${SA_POS[$rs_k]}" && deny_variant bash "protected configuration write"
    rs_k=$((rs_k + 1))
  done
  GUARD_RSYNC_SEEN=0
  rs_k=1
  while [ "$rs_k" -lt "$rs_n" ]; do
    rs_d="${SA_POS[$rs_k]}"
    rs_j=0
    while [ "$rs_j" -lt "$rs_n" ]; do
      if [ "$rs_j" -ne "$rs_k" ]; then
        rs_s="${SA_POS[$rs_j]}"
        rs_name="${rs_s%/}"; rs_name="${rs_name##*/}"
        case "$rs_s" in
          */) : ;;
          *)
            case "$rs_d" in
              */) is_protected_path_arg "${rs_d%/}/$rs_name" && deny_variant bash "protected configuration write" ;;
              *) [ -d "$rs_d" ] && is_protected_path_arg "$rs_d/$rs_name" && deny_variant bash "protected configuration write" ;;
            esac
            ;;
        esac
        rsync_judge_tree "$rs_s" "${rs_d%/}" "$rs_name"
      fi
      rs_j=$((rs_j + 1))
    done
    rs_k=$((rs_k + 1))
  done
  return 0
}

# rsync_judge_tree <source operand> <destination> <source name> — when the
# source is a local directory, judge every entry under it at both places
# rsync may write it: `<dest>/<rel>` (a `src/` contents copy, or a destination
# rsync creates) and `<dest>/<name>/<rel>`. More than GUARD_RSYNC_TREE_MAX
# entries across one command cannot be judged in a hook's time, so that is
# denied (fail CLOSED). A remote source (`host:dir`) is not on disk to walk.
GUARD_RSYNC_TREE_MAX=5000
GUARD_RSYNC_SEEN=0
rsync_judge_tree() {
  local rt_root="${1%/}" rt_f rt_rel
  [ -d "$1" ] || return 0
  [ -n "$rt_root" ] || rt_root=""
  while IFS= read -r -d '' rt_f; do
    GUARD_RSYNC_SEEN=$((GUARD_RSYNC_SEEN + 1))
    [ "$GUARD_RSYNC_SEEN" -le "$GUARD_RSYNC_TREE_MAX" ] || deny_variant bash "protected configuration write"
    rt_rel="${rt_f#"$rt_root"/}"
    is_protected_path_arg "$2/$rt_rel" && deny_variant bash "protected configuration write"
    [ -n "$3" ] && is_protected_path_arg "$2/$3/$rt_rel" && deny_variant bash "protected configuration write"
  done < <(find "$rt_root/" -mindepth 1 -print0 2>/dev/null)
  return 0
}

# interp_cluster <python|perl|ruby|node> <short-flag cluster without its dash>
# — walk one cluster the way that interpreter does. IC_CODE=1 when it carries
# the code letter (python -c, perl -e/-E, ruby -e, node -e/-p), with IC_REST
# the code attached to it ("" = the code is the next word); IC_INPLACE=1 for a
# perl -i; IC_NEXT=1 when a letter takes the next word as its value; IC_STOP=1
# for python -m (the rest of the words are the module's own arguments).
interp_cluster() {
  local icf="$1" icr="$2" icc
  IC_CODE=0; IC_REST=""; IC_INPLACE=0; IC_NEXT=0; IC_STOP=0
  while [ -n "$icr" ]; do
    icc="${icr:0:1}"
    icr="${icr:1}"
    case "$icf:$icc" in
      python:c|perl:e|perl:E|ruby:e) IC_CODE=1; IC_REST="$icr"; return 0 ;;
      node:e|node:p) IC_CODE=1; IC_REST=""; return 0 ;;
      perl:i) IC_INPLACE=1; return 0 ;;
      python:m) IC_STOP=1; return 0 ;;
      perl:0|ruby:0)
        if [ "${icr:0:1}" = x ]; then
          icr="${icr:1}"
          while [ -n "$icr" ]; do case "${icr:0:1}" in [0-9a-fA-F]) icr="${icr:1}" ;; *) break ;; esac; done
        else
          while [ -n "$icr" ]; do case "${icr:0:1}" in [0-7]) icr="${icr:1}" ;; *) break ;; esac; done
        fi
        ;;
      perl:l)
        while [ -n "$icr" ]; do case "${icr:0:1}" in [0-7]) icr="${icr:1}" ;; *) break ;; esac; done
        ;;
      python:W|python:X|perl:I|ruby:r|ruby:I|ruby:C|ruby:E|node:r|node:C)
        [ -n "$icr" ] || IC_NEXT=1
        return 0
        ;;
      python:Q|perl:F|perl:m|perl:M|perl:x|perl:d|perl:D|perl:C|perl:V|ruby:x|ruby:K|ruby:W|ruby:T|ruby:F|ruby:i)
        return 0 ;;
    esac
  done
  return 0
}

# check_interpreter_one_liner <python|perl|ruby|node> — deny when a code
# string handed on the command line names a protected path (a substring scan
# of the code's path-shaped pieces, not a parse). Stops at the first operand
# (the script, or the files/arguments after the code).
check_interpreter_one_liner() {
  local io_f="$1" io_i=$((idx + 1)) io_w
  while [ "$io_i" -lt "${#words[@]}" ]; do
    io_w="${words[$io_i]}"
    io_i=$((io_i + 1))
    case "$io_w" in
      '>'|'>>'|'>|'|'<'|'<<'|'<<<') io_i=$((io_i + 1)); continue ;;
      '&'|[0-9]|[0-9][0-9])
        # a bare fd word before a redirect (`2>/dev/null`, `&>x`, `0<x`) is
        # not an operand
        case "${words[$io_i]:-}" in
          '>'|'>>'|'>|'|'<'|'<<'|'<<<') continue ;;
        esac
        return 0
        ;;
      --) return 0 ;;
      --eval=*|--print=*)
        [ "$io_f" = node ] && deny_protected_pieces "${io_w#*=}" "$GUARD_CODE_IFS"
        continue
        ;;
      --eval|--print)
        if [ "$io_f" = node ]; then
          deny_protected_pieces "${words[$io_i]:-}" "$GUARD_CODE_IFS"
          io_i=$((io_i + 1))
        fi
        continue
        ;;
      --require|--loader|--import|--input-type|--check-hash-based-pycs) io_i=$((io_i + 1)); continue ;;
      --*) continue ;;
      -?*)
        interp_cluster "$io_f" "${io_w#-}"
        if [ "$IC_CODE" -eq 1 ]; then
          if [ -n "$IC_REST" ]; then
            deny_protected_pieces "$IC_REST" "$GUARD_CODE_IFS"
          else
            deny_protected_pieces "${words[$io_i]:-}" "$GUARD_CODE_IFS"
            io_i=$((io_i + 1))
          fi
          # python: every word after `-c <code>` is the code's own argv
          [ "$io_f" = python ] && return 0
        elif [ "$IC_STOP" -eq 1 ]; then
          return 0
        elif [ "$IC_NEXT" -eq 1 ]; then
          io_i=$((io_i + 1))
        fi
        ;;
      *) return 0 ;;
    esac
  done
  return 0
}

# ---------------------------------------------------------------------------
# Bash matcher
# ---------------------------------------------------------------------------
evaluate_bash_command() {
  local full_cmd="$1"
  local simple_cmd rec piped
  GUARD_HD_SKIP_OK=1
  heredoc_env_ok "$full_cmd" || GUARD_HD_SKIP_OK=0
  while IFS= read -r -d '' rec; do
    piped="${rec:0:1}"
    simple_cmd="${rec:1}"
    # trim leading/trailing whitespace
    simple_cmd="${simple_cmd#"${simple_cmd%%[![:space:]]*}"}"
    simple_cmd="${simple_cmd%"${simple_cmd##*[![:space:]]}"}"
    [ -n "$simple_cmd" ] || continue
    evaluate_one_simple_command "$simple_cmd"
    case "$simple_cmd" in
      *$'\n'*) evaluate_multiline_command "$simple_cmd" "$piped" ;;
    esac
  done < <(split_simple_commands "$full_cmd")
}

# evaluate_multiline_command <simple command> <P|-> — a simple command that
# holds a newline inside quotes (or a here-doc body inside a quoted `$(…)`).
# Its lines are data only when it is a non-executing consumer whose output is
# not piped on; otherwise every line is also judged as a command of its own,
# fail-closed (`bash -c "…<newline>git apply x.patch"` stays denied).
evaluate_multiline_command() {
  local mc_s="$1" mc_line mc_tail
  if [ "$2" != P ] && [ "$GUARD_HD_SKIP_OK" = 1 ] && consumer_text_ok "$mc_s" whole; then
    return 0
  fi
  while [ -n "$mc_s" ]; do
    case "$mc_s" in
      *$'\n'*) mc_tail="${mc_s#*$'\n'}"; mc_line="${mc_s:0:$((${#mc_s} - ${#mc_tail} - 1))}" ;;
      *) mc_tail=""; mc_line="$mc_s" ;;
    esac
    mc_s="$mc_tail"
    mc_line="${mc_line#"${mc_line%%[![:space:]]*}"}"
    mc_line="${mc_line%"${mc_line##*[![:space:]]}"}"
    [ -n "$mc_line" ] && evaluate_one_simple_command "$mc_line"
  done
  return 0
}

evaluate_one_simple_command() {
  local cmd="$1"
  local -a words=()
  while IFS= read -r -d '' w; do words+=("$w"); done < <(tokenize_words "$cmd")
  [ "${#words[@]}" -gt 0 ] || return 0

  # ---- env-var anchor check (checked FIRST, independent of invoked exec) --
  # Walk ALL leading VAR=val assignments (past an optional leading
  # export/env keyword), not just the first one — ordinary shell syntax
  # allows stacking any number of leading assignments (e.g.
  # `A=1 HUSKY=0 npm test`), and a single-token check would miss every
  # assignment after the first (PR #258 round-2 review finding). Mirrors
  # the assignment-walking loop below that locates exec_word — including
  # its backslash-strip and env-flag walk (PR #258 round-4 review
  # finding: `\env HUSKY=0 git commit -m x` and `env -i HUSKY=0 git
  # commit -m x` both reached this check unstripped/unwalked and slipped
  # past the anchor undetected).
  local anchor_i=0
  local w0="${words[0]:-}"
  case "$w0" in
    '\'?*) w0="${w0#\\}" ;;
  esac
  local anchor_after_env=0
  if [ "$w0" = "export" ]; then
    anchor_i=1
  elif [ "$w0" = "env" ]; then
    anchor_i=1
    anchor_after_env=1
  fi
  while [ "$anchor_i" -lt "${#words[@]}" ]; do
    local at="${words[$anchor_i]}"
    case "$at" in
      '\'?*) at="${at#\\}" ;;
    esac
    if [ "$anchor_after_env" -eq 1 ]; then
      if env_flag_cluster_consume "$at"; then
        if [ "$EFC_IS_SPLIT_STRING" -eq 1 ]; then
          deny_variant bash "env split-string wrapped command"
        elif [ "$EFC_TAKES_VALUE" -eq 1 ]; then
          anchor_i=$((anchor_i + 2)); continue
        else
          anchor_i=$((anchor_i + 1)); continue
        fi
      fi
      case "$at" in
        --split-string=*) deny_variant bash "env split-string wrapped command" ;;
        --unset=*|--chdir=*|--ignore-environment|--null|--debug)
          anchor_i=$((anchor_i + 1)); continue ;;
        *) anchor_after_env=0 ;;
      esac
    fi
    case "$at" in
      HUSKY=*|HUSKY_SKIP_HOOKS=*|SKIP=*|PRE_COMMIT_ALLOW_NO_CONFIG=*|GIT_CONFIG_PARAMETERS=*)
        deny_variant bash "commit/push-hook bypass env"
        ;;
      GIT_CONFIG_COUNT=*|GIT_CONFIG_KEY_*|GIT_CONFIG_VALUE_*)
        # git >=2.31's env-var-only config channel (GIT_CONFIG_COUNT=<n>
        # + GIT_CONFIG_KEY_<i>=<key> + GIT_CONFIG_VALUE_<i>=<value>) is
        # functionally identical to `-c key=value` — including
        # `-c core.hooksPath=...`, already denied above — for setting
        # ANY git config from the command line. Live-verified against a
        # REAL executable git hook: `GIT_CONFIG_COUNT=1
        # GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null
        # git commit -m x` genuinely skips the hook and commits (PR #258
        # round-10 review finding). Correlating a specific KEY_i/VALUE_i
        # pair across separate tokens to check for core.hooksPath
        # specifically would need extra cross-token bookkeeping this
        # scan doesn't otherwise do; deny the whole env-var family
        # outright instead — the same blanket-deny-on-presence treatment
        # GIT_CONFIG_PARAMETERS already gets above, for the identical
        # reason (its own value is a shell-quoted key=value list this
        # scan doesn't parse either).
        deny_variant bash "commit/push-hook bypass env"
        ;;
    esac
    case "$at" in
      [A-Za-z_]*=*)
        local av="${at%%=*}"
        case "$av" in
          *[!A-Za-z0-9_]*|"") break ;;
          *) anchor_i=$((anchor_i + 1)); continue ;;
        esac
        ;;
      *) break ;;
    esac
  done

  # ---- find invoked executable: skip leading VAR=val assignments,
  #      export/env keyword tokens, and command/builtin/exec — the
  #      standard shell-grammar ways to invoke a program while bypassing
  #      an alias/function of the same name. Without this, `command git
  #      ...`, `exec rm ...`, or `builtin ...` resolve exec_base to
  #      "command"/"exec"/"builtin" and silently skip EVERY
  #      exec_base-keyed check below — not just one pattern, the entire
  #      dispatch mechanism (PR #258 review round 3 finding; the widest
  #      instance yet of the recurring "only inspects the adjacent word"
  #      bug class). A leading backslash on ANY of these keyword tokens
  #      themselves (`\env`, `\exec`, ...) — the standard per-token
  #      alias-bypass escape — is stripped before matching, and `env`'s
  #      own flags/values (`env -i git ...`, `env -u FOO git ...`) are
  #      walked past the same way git's global options are (PR #258
  #      round-4 review finding: both forms previously resolved
  #      exec_base to the escaped keyword or the flag/value token
  #      itself, again defeating every downstream check at once —
  #      `\exec rm <guard marker>` was a full session self-disarm).
  #      ------------------------------------------------------------
  local idx=0
  local after_env=0
  while [ "$idx" -lt "${#words[@]}" ]; do
    local t="${words[$idx]}"
    case "$t" in
      '\'?*) t="${t#\\}" ;;
    esac
    if [ "$after_env" -eq 1 ]; then
      if env_flag_cluster_consume "$t"; then
        if [ "$EFC_IS_SPLIT_STRING" -eq 1 ]; then
          deny_variant bash "env split-string wrapped command"
        elif [ "$EFC_TAKES_VALUE" -eq 1 ]; then
          idx=$((idx + 2)); continue
        else
          idx=$((idx + 1)); continue
        fi
      fi
      case "$t" in
        --split-string=*) deny_variant bash "env split-string wrapped command" ;;
        --unset=*|--chdir=*|--ignore-environment|--null|--debug)
          idx=$((idx + 1)); continue ;;
        *) after_env=0 ;;
      esac
    fi
    case "$t" in
      export|command|builtin|exec) idx=$((idx + 1)); continue ;;
      env) after_env=1; idx=$((idx + 1)); continue ;;
      *=*)
        case "$t" in
          [A-Za-z_]*=*)
            # looks like VAR=value where VAR is a shell-identifier-shaped prefix
            local var_part="${t%%=*}"
            case "$var_part" in
              *[!A-Za-z0-9_]*) break ;;  # not a clean identifier, stop
              "") break ;;
              *) idx=$((idx + 1)); continue ;;
            esac
            ;;
          *) break ;;
        esac
        ;;
      *) break ;;
    esac
  done
  local exec_word="${words[$idx]:-}"
  case "$exec_word" in
    '\'?*) exec_word="${exec_word#\\}" ;;
  esac
  local exec_base
  exec_base="$(basename_of "$exec_word")"

  # ---- guard-arm.sh invocation rule (structural: exec is guard-arm.sh, or
  #      the FIRST NON-FLAG word after bash/sh/source/. is a guard-arm.sh
  #      path — a bare `exec` prefix is already resolved past above) -----
  local ga_idx=-1
  case "$exec_base" in
    guard-arm.sh) ga_idx=$idx ;;
    bash|sh|source|.)
      # A fixed words[idx+1] read (the original form) missed an
      # interpreter flag between bash/sh and the script path — any
      # flag (`-x`, `-c`, `--norc`, ...) made basename_of(next) resolve
      # to the FLAG, not guard-arm.sh, so ga_idx stayed -1 and the
      # entire block below — the ONLY place any guard-arm.sh-specific
      # rule lives, including the --session-id arbitrary-arm deny — was
      # skipped outright. `bash -x guard-arm.sh disarm-session` was a
      # full self-disarm from one Bash tool call (claude-review finding
      # on PR #258, confirmed live before fixing). Walk past any number
      # of leading `-`-prefixed flags to find the real script-path
      # candidate, same idiom as the git global-option walk above.
      local gnext_idx=$((idx + 1)) gw
      while [ "$gnext_idx" -lt "${#words[@]}" ]; do
        gw="${words[$gnext_idx]}"
        case "$gw" in
          -*) gnext_idx=$((gnext_idx + 1)); continue ;;
          *) break ;;
        esac
      done
      local next="${words[$gnext_idx]:-}"
      case "$(basename_of "$next")" in
        guard-arm.sh) ga_idx=$gnext_idx ;;
      esac
      ;;
  esac
  if [ "$ga_idx" -ge 0 ]; then
    local next_word="${words[$((ga_idx + 1))]:-}"
    if [ "$next_word" != "arm" ]; then
      deny_variant bash "internal control script invocation"
    fi
    # subcommand IS exactly "arm" -> normally allowed (harmless by
    # construction — see guard-arm.sh's own header) EXCEPT when a
    # --session-id token follows: that flag lets the caller name an
    # ARBITRARY session id instead of the tool call's own
    # CLAUDE_CODE_SESSION_ID, arming a session the calling agent does not
    # own. The only legitimate caller of --session-id is
    # dispatch-pr-review.sh, which invokes guard-arm.sh directly as a
    # subprocess, never through a tool call this matcher ever sees — so
    # denying it here costs no legitimate use (PR #258 review finding).
    local w2
    for w2 in "${words[@]:$((ga_idx + 2))}"; do
      case "$w2" in
        --session-id|--session-id=*)
          deny_variant bash "internal control script invocation"
          ;;
      esac
    done
    # subcommand is a bare "arm" with no --session-id -> allowed, fall
    # through to other checks. No further Bash-matcher checks apply to
    # this simple command since it is fully accounted for.
    return 0
  fi

  # ---- git-scoped patterns (only when the invoked executable is git) -----
  if [ "$exec_base" = "git" ]; then
    local w
    for w in "${words[@]:$((idx + 1))}"; do
      case "$w" in
        --no-ver*)
          # git accepts unambiguous long-option prefixes of --no-verify
          case "$w" in
            --no-ver[a-z]*|--no-verify) deny_variant bash "commit/push-hook bypass flag" ;;
          esac
          ;;
      esac
    done
    # Find the actual git subcommand, skipping past git's own GLOBAL
    # options — which may legitimately precede it (`git -c x=y commit -n`,
    # `git --no-pager clean -fdx`, `git -C . commit -n`). A fixed
    # words[idx+1] read missed the subcommand whenever ANY global flag came
    # first, silently skipping every subcommand-scoped check below
    # (self-audit follow-up to the PR #258 round-2 pre-commit/lefthook and
    # env-anchor findings — same "checks one adjacent word" bug class).
    local subcmd="" subcmd_idx=$((idx + 1))
    while [ "$subcmd_idx" -lt "${#words[@]}" ]; do
      local gw="${words[$subcmd_idx]}"
      case "$gw" in
        -c|-C)
          # value-taking short global options: skip the flag AND its value
          subcmd_idx=$((subcmd_idx + 2))
          continue
          ;;
        --*=*|-*)
          # any other flag (long --flag[=value], or a bare short flag) —
          # skip just this one token
          subcmd_idx=$((subcmd_idx + 1))
          continue
          ;;
        *)
          subcmd="$gw"
          break
          ;;
      esac
    done
    if [ "$subcmd" = "commit" ]; then
      local w2
      for w2 in "${words[@]:$((subcmd_idx + 1))}"; do
        case "$w2" in
          -[a-zA-Z]*)
            case "$w2" in
              --*) : ;;
              *n*) deny_variant bash "commit/push-hook bypass flag" ;;
            esac
            ;;
        esac
      done
    fi
    if [ "$subcmd" = "clean" ]; then
      local w3
      for w3 in "${words[@]:$((subcmd_idx + 1))}"; do
        case "$w3" in
          -[a-zA-Z]*)
            case "$w3" in
              --*) : ;;
              *[xX]*) deny_variant bash "destructive clean flag" ;;
            esac
            ;;
        esac
      done
    fi
    if [ "$subcmd" = "config" ]; then
      local has_hookspath=0 has_read_flag=0 has_value=0 argc=0
      local w4
      for w4 in "${words[@]:$((subcmd_idx + 1))}"; do
        case "$w4" in
          core.hooksPath) has_hookspath=1 ;;
          --get|--get-all|--list|-l) has_read_flag=1 ;;
          -*) : ;;
          *) argc=$((argc + 1)) ;;
        esac
      done
      if [ "$has_hookspath" -eq 1 ] && [ "$has_read_flag" -eq 0 ] && [ "$argc" -ge 1 ]; then
        deny_variant bash "git hooksPath override"
      fi
    fi
    # `git -c core.hooksPath=...`
    if [ "$idx" -ge 0 ]; then
      local w5
      for w5 in "${words[@]:$((idx + 1))}"; do
        case "$w5" in
          -c) : ;;
          core.hooksPath=*) deny_variant bash "git hooksPath override" ;;
        esac
      done
    fi
    # ---- in-place writers git runs on a patch or a pathspec ---------------
    case "$subcmd" in
      apply) check_git_patch_writer apply "$idx" "$subcmd_idx" ;;
      am) check_git_patch_writer am "$idx" "$subcmd_idx" ;;
      checkout) check_git_pathspec_writer "$subcmd_idx" ;;
      restore) check_git_pathspec_writer "$subcmd_idx" ;;
      checkout-index)
        check_git_pathspec_writer "$subcmd_idx"
        # --stdin reads the paths it overwrites from stdin: unjudgeable
        case " ${SA_FLAGS[*]:-} " in
          *" --stdin "*) deny_variant bash "protected configuration write" ;;
        esac
        ;;
    esac
  fi

  # ---- pre-commit / lefthook uninstall ------------------------------------
  # Scan ALL remaining words for a bare "uninstall" token, not just the one
  # immediately after the executable — both tools' real CLIs (lefthook's
  # urfave/cli grammar in particular: `lefthook [global options] command
  # [command options]`) legitimately accept flags BEFORE the subcommand, so
  # `lefthook --no-colors uninstall` is a real invocation a next-word-only
  # check would miss entirely (PR #258 round-2 review finding).
  case "$exec_base" in
    pre-commit|lefthook)
      local w7
      for w7 in "${words[@]:$((idx + 1))}"; do
        [ "$w7" = "uninstall" ] && deny_variant bash "git-hook manager uninstall"
      done
      ;;
  esac

  # ---- rm/chmod/mv with an argument under a git-hook directory -----------
  # `.husky/` is equally in scope: Husky v9+ (the current default
  # `npx husky init` output) sets `core.hooksPath=.husky`, so
  # `.husky/pre-commit` IS the live git hook, not a convenience file next
  # to one — a `chmod -x` there disables the hook exactly like one under
  # `.git/hooks` would (PR #258 round-6 review finding). `chmod` stays a
  # dedicated case here (not folded into is_protected_path_arg below)
  # because a permission change doesn't rewrite CONTENT, so it's only a
  # meaningful "disable" for an executable-bit-sensitive hook path, not
  # for a protected basename or settings.json in general.
  case "$exec_base" in
    rm|chmod|mv)
      local w6
      for w6 in "${words[@]:$((idx + 1))}"; do
        case "$w6" in
          *.git/hooks*|*.husky*) deny_variant bash "git-hook directory write" ;;
        esac
      done
      ;;
  esac

  # ---- write verbs whose simple command names a protected path -----------
  local is_write_verb=0
  case "$exec_base" in
    tee|mv|cp|rm|truncate|install) is_write_verb=1 ;;
    sed)
      local w7
      for w7 in "${words[@]:$((idx + 1))}"; do
        case "$w7" in
          -i|-i*) is_write_verb=1 ;;
        esac
      done
      ;;
    perl)
      # -i anywhere in a short-flag cluster (-pi, -i.bak, -ni, -0777 -pi)
      local wpl
      for wpl in "${words[@]:$((idx + 1))}"; do
        case "$wpl" in
          --) break ;;
          --*) : ;;
          -?*) interp_cluster perl "${wpl#-}"; [ "$IC_INPLACE" -eq 1 ] && is_write_verb=1 ;;
        esac
      done
      ;;
  esac
  if [ "$is_write_verb" -eq 1 ]; then
    local w8
    for w8 in "${words[@]:$((idx + 1))}"; do
      case "$w8" in
        -*) continue ;;
      esac
      if is_protected_path_arg "$w8"; then
        deny_variant bash "protected configuration write"
      fi
    done
  fi

  # ---- ln: symlink-clobber of the LINK NAME (the last non-flag argument
  #      in the `ln [-s] TARGET LINK_NAME` form), not every argument. `ln`
  #      only READS its TARGET argument(s) — treating them the same as the
  #      write verbs' all-argument scan above false-denies a legitimate
  #      `ln -s realfile.txt /tmp/dest` whenever realfile.txt happens to
  #      share a protected basename (PR #258 round-5 review finding; the
  #      round-4 fix that first added `ln` reused the all-argument scan
  #      verbatim without checking ln's own read-vs-write argument shape).
  if [ "$exec_base" = "ln" ]; then
    local w9 link_name=""
    for w9 in "${words[@]:$((idx + 1))}"; do
      case "$w9" in
        -*) continue ;;
      esac
      link_name="$w9"
    done
    if is_protected_path_arg "$link_name"; then
      deny_variant bash "protected configuration write"
    fi
  fi

  # ---- in-place writers: patch, dd of=, rsync destination, one-liners ----
  case "$exec_base" in
    patch) check_patch_cmd_writer ;;
    dd) check_dd_writer ;;
    rsync) check_rsync_writer ;;
    python|python[0-9]*) check_interpreter_one_liner python ;;
    perl) check_interpreter_one_liner perl ;;
    ruby) check_interpreter_one_liner ruby ;;
    node|nodejs) check_interpreter_one_liner node ;;
  esac

  # ---- `>` / `>>` / `>|` redirect target -----------------------------------
  local wi
  for ((wi = 0; wi < ${#words[@]}; wi++)); do
    case "${words[$wi]}" in
      '>'|'>>'|'>|')
        local target="${words[$((wi + 1))]:-}"
        if is_protected_path_arg "$target"; then
          deny_variant bash "protected configuration write"
        fi
        ;;
    esac
  done

  return 0
}

# ---------------------------------------------------------------------------
# Write|Edit matcher
# ---------------------------------------------------------------------------
evaluate_write_edit() {
  local f="$1" base dirpart
  base="$(basename_of "$f")"

  case "$f" in
    */.supervisor/guard/*) deny_variant edit "protected configuration write" ;;
    */.husky/*) deny_variant edit "protected configuration path" ;;
    */.git/hooks/*) deny_variant edit "protected configuration path" ;;
  esac
  is_host_guard_path "$f" && deny_variant edit "protected configuration write"

  case "$f" in
    */.claude/settings.json|.claude/settings.json| \
    */.claude/settings.local.json|.claude/settings.local.json)
      deny_variant edit "protected configuration path"
      ;;
  esac

  if [ "$base" = "conftest.py" ]; then
    dirpart="$(dirname "$f")"
    local top
    top="$(git -C "$dirpart" rev-parse --show-toplevel 2>/dev/null || true)"
    if [ -n "$top" ]; then
      local dirpart_abs
      dirpart_abs="$(cd "$dirpart" 2>/dev/null && pwd -P || true)"
      if [ -n "$dirpart_abs" ] && [ "$dirpart_abs" = "$top" ]; then
        deny_variant edit "protected configuration path"
      fi
    fi
    # A failed toplevel lookup or a non-toplevel conftest.py means
    # "allow" for THIS rule specifically — deny_variant above already
    # exits on the deny path (deny() calls `exit 2`), so nothing below
    # is reached there. No early `return 0` here (PR #258 round-8 review
    # finding): an unconditional return made LOOMWRIGHT_GUARD_EXTRA_GLOBS
    # dead code for the one basename "conftest.py" — an admin extending
    # protection to non-toplevel conftest.py files via that env var was
    # silently ignored. Fall through so is_protected_basename (a no-op
    # for this basename, harmlessly) and EXTRA_GLOBS still both run.
  fi

  if is_protected_basename "$base"; then
    deny_variant edit "protected configuration path"
  fi

  # LOOMWRIGHT_GUARD_EXTRA_GLOBS — colon-separated, next-launch semantics
  # (process-env, same as the opt-out). `set -f` for the duration of the
  # split+match: `for glob in $extra` is intentionally unquoted (colon
  # splitting needs word splitting to happen), but bash ALSO performs
  # pathname expansion on an unquoted for-loop word, and there is no
  # `set -f` anywhere else in this script. Without it, a glob-shaped
  # pattern that happens to match files already present in the guard
  # PROCESS's own CWD (an ordinary, likely case — e.g. the documented
  # worked example `.github/workflows/*` run from a repo that already
  # has workflow files) silently expands to the literal list of
  # pre-existing filenames instead of staying a wildcard; a brand-new
  # file matching the intended pattern then fails the resulting literal
  # `case` comparison and is silently ALLOWED — the opposite of the
  # admin's intent, and non-deterministic (same payload+env, different
  # CWD contents, opposite verdict). Live-verified before this fix (PR
  # #258 round-8 review finding).
  local extra="${LOOMWRIGHT_GUARD_EXTRA_GLOBS:-}"
  if [ -n "$extra" ]; then
    local saved_ifs="$IFS" glob
    IFS=':'
    set -f
    for glob in $extra; do
      IFS="$saved_ifs"
      [ -n "$glob" ] || continue
      case "$f" in
        $glob) deny_variant edit "protected configuration path" ;;
      esac
      case "$base" in
        $glob) deny_variant edit "protected configuration path" ;;
      esac
    done
    set +f
    IFS="$saved_ifs"
  fi

  return 0
}

case "$TOOL_NAME" in
  Bash)
    COMMAND="$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.command // empty' 2>/dev/null)"
    [ -n "$COMMAND" ] || allow
    evaluate_bash_command "$COMMAND"
    ;;
  Write|Edit)
    FILE_PATH="$(printf '%s' "$PAYLOAD" | jq -r '.tool_input.file_path // empty' 2>/dev/null)"
    [ -n "$FILE_PATH" ] || allow
    evaluate_write_edit "$FILE_PATH"
    ;;
esac

allow
