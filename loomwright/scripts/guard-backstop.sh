#!/usr/bin/env bash
# guard-backstop.sh — the test-integrity guard's STRUCTURAL layer, and the ONE home of the
# protected-path predicate both layers judge paths with.
#
# TWO LAYERS. guard-test-integrity.sh (PreToolUse) is the first line: it reads the command text
# and denies known tamper forms before they run. A text scanner misses shell-grammar forms it has
# not seen, so this script checks the RESULT instead: it hashes the protected files when a session
# is armed, re-hashes them after every tool call, and on any difference prints the documented
# PostToolUse block shape — top-level {"decision":"block","reason":…} — naming each changed file
# and the exact restore command. PostToolUse runs after the tool, so it cannot undo the change;
# fail-closed comes from the LATCH: the session's `<sid>.latch` makes guard-test-integrity.sh deny
# every later Bash/Write/Edit call until the hashes match again (escape hatch below).
#
# DUAL USE. Sourced (guard-test-integrity.sh, guard-arm.sh — from their own dir), it only defines
# the predicate tables and the bs_* functions. Executed:
#   guard-backstop.sh                                     the PostToolUse hook leaf (payload on stdin)
#   guard-backstop.sh restore <project dir> <sid> <toplevel> [state dir]   put the arm-time bytes back
# The printed restore command must run as printed from any directory and any shell, so it names where the
# record IS: <project dir> is the checkout whose `.supervisor/guard` holds the marker (the session's own
# linked worktree when it was armed there, not the launch dir), and under host mode [state dir] is the
# resolved gate dir (absolute), because another shell has neither the host's variables nor its TMPDIR.
# A caller naming a state dir of its own making gains nothing: the next re-hash judges the tree by the
# session's own record.
# TAKING IN MAIN latches too, on purpose (HOOKS.md §"Taking in main"): no ref, config, remote answer or
# merge record separates another person's commit from one this session pushed with the same login. The
# block reason only SAYS when the bytes are the ones committed in HEAD (bs_from_head).
# There is deliberately no subcommand that re-baselines, and hook mode re-baselines only with the
# opt-out in ITS OWN env AND the session's `<sid>.optout` record, which guard-test-integrity.sh
# writes from the launch env — so a hand-run `VAR=1 bash guard-backstop.sh` (an inline prefix,
# a glob-spelled or copied script) never re-baselines; it exits 0 and the real leaf judges.
#
# STATE, beside the session's marker in the guard dir (resolved through host-mode.sh's reader, the
# same resolver guard-arm.sh writes through). No name ends in `.json`, the markers' glob:
#   <sid>.manifest   one section per git toplevel the session ran in (`T<TAB>top`), each holding
#                    `H<TAB>core.hooksPath` (`-` unset), `A<TAB>path` (a fixed path that is absent),
#                    `L<TAB>target<TAB>path` (a symlink), `F<TAB>hash<TAB>x|-<TAB>path` and, for a
#                    settings file, `S<TAB>projection<TAB>path` (its disarm-relevant keys only —
#                    BS_SETTINGS_KEYS below; `.husky/_/` is not hashed — BS_HOOK_EXCLUDE)
#   <sid>.snapshot/  the arm-time bytes of every hashed file, one file per content hash
#   <sid>.latch      one `<toplevel><TAB><restore command>` line per latched worktree
#                    (`manifest<TAB>` when the manifest itself failed its digest check)
#   <sid>.lock       a noclobber-created lock around manifest, marker and latch rewrites
#   <sid>.optout     present while the session's LAUNCH env carries the opt-out (bs_optout_record)
# The marker records the manifest's digest (`"manifest_digest"`); a missing, unreadable or
# mismatched manifest blocks and latches. Per toplevel: guard-arm.sh records the project dir's at
# arm time, guard-test-integrity.sh records a new one before the first Bash/Write/Edit call that
# runs there, and the re-hash compares the payload `cwd`'s toplevel with its own section.
#
# LATCH ESCAPE HATCH (bs_latch_verdict): the exact restore command a block reason named; read-only
# `cat`, `ls`, `git status`, `git diff|log --no-ext-diff --no-textconv` (every word in a safe
# character set); tools the PreToolUse guard does not match (Read, Grep, Glob);
# the session ending (guard-arm.sh disarm-session removes the marker and every `<sid>.*` state entry).
#
# INERT PATH: executed with no subcommand and nothing armed under the guard dir, it exits 0 with
# empty stdout before defining anything below, with no jq and no git (it reads stdin first, to find
# the session's checkout with run-root.sh's builtin-only lw_guard_alt_dir).
# bash 3.2 COMPATIBLE ON PURPOSE: no namerefs, no mapfile, no associative arrays.

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -u
  BS_HERE="${BASH_SOURCE[0]%/*}"
  [ "$BS_HERE" = "${BASH_SOURCE[0]}" ] && BS_HERE="."
  BS_PROJ="${CLAUDE_PROJECT_DIR:-$PWD}"
  # The hook form reads its payload first. The hook process runs in the session's LAUNCH dir; a
  # session working in another checkout carries it as the payload's `.cwd`, where `guard-arm.sh arm`
  # run from its Bash tool wrote the marker. The backstop judges a UNION, as guard-test-integrity.sh
  # does: the project dir's guard dir (unchanged) plus BS_ALT_GD (run-root.sh's builtin-only
  # lw_guard_alt_dir; never in host mode). bs_main reads BS_PAYLOAD, never stdin again.
  BS_ALT_GD=""
  if [ -z "${1:-}" ]; then
    BS_PAYLOAD="$(cat 2>/dev/null || true)"
    # shellcheck source=run-root.sh
    if . "$BS_HERE/run-root.sh" 2>/dev/null; then BS_ALT_GD="$(lw_guard_alt_dir "$BS_PAYLOAD" "$BS_PROJ")" || BS_ALT_GD=""; fi
  fi
  [ "${1:-}" = restore ] && BS_PROJ="${2:-}"
  BS_GD="$BS_PROJ/.supervisor/guard"; BS_UNRESOLVED=0
  # shellcheck source=host-mode.sh
  if . "$BS_HERE/host-mode.sh" 2>/dev/null; then
    BS_RC=0
    BS_GATE="$(lw_gate_state_dir_existing "$BS_PROJ")" || BS_RC=$?
    if [ "$BS_RC" = 0 ]; then BS_GD="$BS_GATE/guard"; elif [ "$BS_RC" = 2 ]; then BS_GD=""; else BS_UNRESOLVED=1; fi
  elif [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
    BS_UNRESOLVED=1
  fi
  BS_STATE_DIR=""   # host mode: the resolved gate dir, printed in the restore command
  if [ "${LOOMWRIGHT_HOST_MODE:-}" = "1" ]; then
    BS_ALT_GD=""
    [ "$BS_UNRESOLVED" = 1 ] || BS_STATE_DIR="${BS_GD%/guard}"
  fi
  if [ "${1:-}" = restore ]; then
    case "${5:-}" in
      '') ;;
      /*) BS_GD="$5/guard"; BS_UNRESOLVED=0 ;;
      *) printf 'guard-backstop: the state dir must be an absolute path: %s\n' "$5" >&2; exit 64 ;;
    esac
  fi
  if [ -z "${1:-}" ] && [ "$BS_UNRESOLVED" = 0 ]; then
    BS_N=0
    for BS_D in "$BS_GD" "$BS_ALT_GD"; do
      [ -n "$BS_D" ] && [ -d "$BS_D" ] || continue
      for BS_F in "$BS_D"/*.json; do [ -e "$BS_F" ] && BS_N=$((BS_N + 1)); done
    done
    [ "$BS_N" -gt 0 ] || exit 0
  fi
fi

BS_TAB=$'\t'; BS_NL=$'\n'; BS_CR=$'\r'
BS_MANIFEST_HEADER="loomwright-guard-manifest v1"

# ===== the protected-path predicate (the ONE copy; both layers read it) ====================
# Protected basenames, anywhere in the tree. Config-shaped names use a CLOSED extension set
# (js/cjs/mjs/ts/cts/mts/json) rather than a bare `name.*` glob — a bare wildcard would also
# swallow `docs/jest.config.md`, an ordinary doc file.
BS_PROTECTED_BASENAMES="\
jest.config.js jest.config.cjs jest.config.mjs jest.config.ts jest.config.cts jest.config.mts jest.config.json \
vitest.config.js vitest.config.cjs vitest.config.mjs vitest.config.ts vitest.config.cts vitest.config.mts \
vitest.workspace.js vitest.workspace.cjs vitest.workspace.mjs vitest.workspace.ts vitest.workspace.cts vitest.workspace.mts \
playwright.config.js playwright.config.cjs playwright.config.mjs playwright.config.ts playwright.config.cts playwright.config.mts \
cypress.config.js cypress.config.cjs cypress.config.mjs cypress.config.ts cypress.config.cts cypress.config.mts \
eslint.config.js eslint.config.cjs eslint.config.mjs eslint.config.ts eslint.config.cts eslint.config.mts \
karma.conf.js karma.conf.cjs karma.conf.mjs karma.conf.ts \
.mocharc .mocharc.js .mocharc.cjs .mocharc.json .mocharc.yml .mocharc.yaml \
pytest.ini tox.ini \
.eslintrc .eslintrc.js .eslintrc.cjs .eslintrc.json .eslintrc.yml .eslintrc.yaml \
.eslintignore .prettierrc .prettierrc.js .prettierrc.cjs .prettierrc.json .prettierrc.yml .prettierrc.yaml \
.prettierignore biome.json biome.jsonc \
ruff.toml .ruff.toml .flake8 mypy.ini .pylintrc \
.pre-commit-config.yaml lefthook.yml \
guard-test-integrity.sh guard-arm.sh guard-backstop.sh hooks.json host-mode.sh guard-path-containment.sh contained-path-lib.sh"
# Fixed protected paths: the guard's own state dir, the git-hook dirs (Husky v9+ points
# core.hooksPath at `.husky`, so `.husky/pre-commit` IS the live hook), the settings files whose
# `env` block would carry a later launch's opt-out, and names protected only at the git toplevel.
BS_GUARD_STATE_DIR=".supervisor/guard"
BS_HOOK_DIRS=".husky .git/hooks"
BS_FIXED_FILES=".claude/settings.json .claude/settings.local.json"
BS_TOPLEVEL_FILES="conftest.py"
# HASHED-SET TRADE-OFFS (owner decision 2026-11-30; HOOKS.md §"Honest limits of the backstop"):
# - Husky's generated internals under `.husky/_/` (rewritten by `npm install`'s `prepare`) are left
#   out of the manifest; the `.husky/*` hook files and core.hooksPath stay hashed.
BS_HOOK_EXCLUDE=".husky/_"
# - The two settings files are hashed as a normalised projection of only the keys that can disarm
#   the guard (`env` minus OTEL_RESOURCE_ATTRIBUTES, which the SessionStart leaf rewrites; `hooks`;
#   `disableAllHooks`; `allowManagedHooksOnly`) — never `permissions`, which a "don't ask again"
#   answer writes. Each key is `[value]` when present and `[]` when absent; jq -S fixes key order.
#   A file that is not a JSON object is hashed whole (an F entry). Restore rewrites only these keys.
BS_SETTINGS_KEYS="env hooks disableAllHooks allowManagedHooksOnly"
BS_SETTINGS_JQ='try (fromjson | if type == "object" then (. as $o | reduce ($keys | split(" "))[] as $k ({};
  .[$k] = (if ($o | has($k)) then [$o[$k] | if $k == "env" and type == "object" then del(.OTEL_RESOURCE_ATTRIBUTES) else . end] else [] end)))
  else error("not an object") end) catch "RAW"'
# Restore: the current file (every other key kept), each projected key set back to its arm-time
# value or removed; a current OTEL_RESOURCE_ATTRIBUTES is carried into a restored `env`.
BS_SETTINGS_RESTORE_JQ='
  (try (fromjson | if type == "object" then . else {} end) catch {}) as $c   # keeps the rest of the current file
  | reduce ($keys | split(" "))[] as $k ($c;
      if ($arm[$k] | length) == 0 then del(.[$k])
      elif $k == "env" and ($arm.env[0] | type) == "object" and ($c.env | type) == "object" and ($c.env | has("OTEL_RESOURCE_ATTRIBUTES"))
        then .env = ($arm.env[0] + {OTEL_RESOURCE_ATTRIBUTES: $c.env.OTEL_RESOURCE_ATTRIBUTES})
      else .[$k] = $arm[$k][0] end)'

is_protected_basename() {
  case "$1" in ''|*[[:space:]]*) return 1 ;; esac
  case " $BS_PROTECTED_BASENAMES " in *" $1 "*) return 0 ;; esac
  return 1
}

# bs_fixed_path_match <path> <word|file> — 0 iff <path> names a fixed protected path; sets
# BS_FIXED_HIT to the entry. `word`: a raw command-line token, matched as a substring (a bare
# `rm -rf .husky` has no "/" after the dir). `file`: a tool `file_path`, matched as a path.
bs_fixed_path_match() {
  local p="$1" e
  BS_FIXED_HIT=""
  for e in $BS_GUARD_STATE_DIR $BS_HOOK_DIRS; do
    if [ "${2:-word}" = word ]; then
      case "$p" in *"$e"*) BS_FIXED_HIT="$e"; return 0 ;; esac
    else
      case "$p" in */"$e"/*|"$e"/*) BS_FIXED_HIT="$e"; return 0 ;; esac
    fi
  done
  for e in $BS_FIXED_FILES; do
    if [ "${2:-word}" = word ]; then
      case "$p" in *"$e") BS_FIXED_HIT="$e"; return 0 ;; esac
    else
      case "$p" in */"$e"|"$e") BS_FIXED_HIT="$e"; return 0 ;; esac
    fi
  done
  return 1
}

# bs_hook_dir_match <word> — 0 iff the word names a git-hook directory or something under it.
bs_hook_dir_match() {
  local e
  for e in $BS_HOOK_DIRS; do case "$1" in *"$e"*) return 0 ;; esac; done
  return 1
}

bs_is_toplevel_name() {
  case "$1" in ''|*[[:space:]]*) return 1 ;; esac
  case " $BS_TOPLEVEL_FILES " in *" $1 "*) return 0 ;; esac
  return 1
}

# is_toplevel_conftest <path> — 0 iff <path> is a toplevel-only protected name sitting AT its git
# toplevel (a non-toplevel conftest.py is an ordinary fixture). A failed toplevel lookup (new or
# non-git dir) means "not toplevel".
is_toplevel_conftest() {
  local w="$1" dirpart top dirpart_abs
  bs_is_toplevel_name "${w##*/}" || return 1
  dirpart="$(dirname "$w")"
  top="$(git -C "$dirpart" rev-parse --show-toplevel 2>/dev/null || true)"
  [ -n "$top" ] || return 1
  dirpart_abs="$(cd "$dirpart" 2>/dev/null && pwd -P || true)"
  [ -n "$dirpart_abs" ] && [ "$dirpart_abs" = "$top" ]
}

# bs_extra_globs_match <path> [basename] — 0 iff <path> or its basename matches a glob in
# LOOMWRIGHT_GUARD_EXTRA_GLOBS (colon-separated, process env — next-launch semantics, like the
# opt-out). `set -f` for the split+match: the unquoted `for glob in $extra` needs word splitting,
# but bash also pathname-expands an unquoted for-loop word, so a glob matching files in the hook
# process's own cwd would turn into that literal file list, and a brand-new file matching the
# intended pattern would then be silently allowed (cwd-dependent, opposite of the admin's intent).
bs_extra_globs_match() {
  local f="$1" base="${2:-${1##*/}}" extra="${LOOMWRIGHT_GUARD_EXTRA_GLOBS:-}" saved_ifs="$IFS" glob hit=1
  [ -n "$extra" ] || return 1
  IFS=':'
  set -f
  for glob in $extra; do
    IFS="$saved_ifs"
    [ -n "$glob" ] || continue
    case "$f" in $glob) hit=0; break ;; esac
    case "$base" in $glob) hit=0; break ;; esac
  done
  set +f
  IFS="$saved_ifs"
  return "$hit"
}

# bs_is_protected_rel <top> <rel> — the predicate for one file a full `git ls-files` listed (used
# only when LOOMWRIGHT_GUARD_EXTRA_GLOBS is set; otherwise git pathspecs select the same set).
bs_is_protected_rel() {
  local e
  is_protected_basename "${2##*/}" && return 0
  for e in $BS_HOOK_DIRS; do case "/$2" in */"$e"/*) return 0 ;; esac; done
  for e in $BS_FIXED_FILES; do case "/$2" in */"$e") return 0 ;; esac; done
  bs_extra_globs_match "$1/$2" "${2##*/}" && return 0
  bs_extra_globs_match "$2" "${2##*/}"
}

# ===== small helpers ========================================================================
bs_valid_sid() { case "$1" in ''|*/*|.|..) return 1 ;; esac; return 0; }
bs_quote() { local sq="'\\''"; printf "'%s'" "${1//\'/$sq}"; }
bs_private_umask() { declare -F lw_host_mode >/dev/null 2>&1 && lw_host_mode && umask 077; return 0; }

# bs_lock / bs_unlock <guard dir> <sid> — an O_EXCL (noclobber) create, never `mkdir`; a holder
# that crashed is broken after ~2s.
bs_lock() {
  local l="$1/$2.lock" i=0
  bs_private_umask
  while ! ( set -C; : > "$l" ) 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -ge 40 ]; then rm -f "$l" 2>/dev/null; ( set -C; : > "$l" ) 2>/dev/null; return $?; fi
    sleep 0.05
  done
  return 0
}
bs_unlock() { rm -f "$1/$2.lock" 2>/dev/null; return 0; }

# bs_toplevel_info <dir> — sets BS_TOP (the git toplevel <dir> is in) and BS_HOOKS (its hooks
# dir, absolute: a linked worktree's `.git` is a file, so the hooks live in the common dir).
bs_toplevel_info() {
  local out
  BS_TOP=""; BS_HOOKS=""
  out="$(git -C "$1" rev-parse --path-format=absolute --show-toplevel --git-path hooks 2>/dev/null)" || return 1
  case "$out" in *"$BS_NL"*) ;; *) return 1 ;; esac
  BS_TOP="${out%%"$BS_NL"*}"; BS_HOOKS="${out#*"$BS_NL"}"
  [ -n "$BS_TOP" ] && [ -n "$BS_HOOKS" ]
}

# bs_marker_digest <marker> — sets BS_WANT to the marker's recorded manifest digest ("" if none).
bs_marker_digest() {
  local c="" re='"manifest_digest"[[:space:]]*:[[:space:]]*"([0-9a-f]*)"'
  BS_WANT=""
  [ -f "$1" ] && c="$(<"$1")"
  if [[ $c =~ $re ]]; then BS_WANT="${BASH_REMATCH[1]}"; fi
  return 0
}

# bs_digest_matches <marker> <digest of the manifest as read>
bs_digest_matches() {
  bs_marker_digest "$1"
  [ -n "$BS_WANT" ] && [ "$BS_WANT" = "$2" ]   # the marker's digest vs the manifest's
}

# ===== state: collect, record, compare ======================================================
# bs_is_settings_key <rel> — 0 iff <rel> is one of the settings files (at any depth).
bs_is_settings_key() {
  local e
  for e in $BS_FIXED_FILES; do case "/$1" in */"$e") return 0 ;; esac; done
  return 1
}

# bs_proj_empty <projection> — 0 iff every projected key is absent (`[]`): such a file can disarm
# nothing, so bs_compare reads it as an absent file (a "don't ask again" answer that creates
# settings.local.json holds only `permissions`). Recorded distinctly; equal only when compared.
bs_proj_empty() {
  case "$1" in '{'*) ;; *) return 1 ;; esac
  case "${1//\[\]/}" in *'['*) return 1 ;; esac
  return 0
}

# bs_add <abs> <rel> — one path into bs_collect's lists (dynamic scope: ab, rl, sp, sr, ents).
bs_add() {
  local t r="${2//$BS_NL/?}"
  r="${r//$BS_TAB/?}"
  if [ -L "$1" ]; then
    t="$(readlink "$1" 2>/dev/null)"; t="${t//$BS_NL/?}"
    ents="${ents}L$BS_TAB${t//$BS_TAB/?}$BS_TAB$r$BS_NL"
  elif [ -f "$1" ]; then
    if bs_is_settings_key "$r"; then sp+=("$1"); sr+=("$r"); else ab+=("$1"); rl+=("$r"); fi
  fi
}

# bs_settings_proj <file> — sets BS_PJ to the file's projection (one jq -cS line, no tab or
# newline), or "" when the file is not a JSON object (hashed whole instead). rc 1: jq failed.
bs_settings_proj() {
  BS_PJ="$(jq -cS --arg keys "$BS_SETTINGS_KEYS" -R -s "$BS_SETTINGS_JQ" < "$1" 2>/dev/null)" || return 1
  [ -n "$BS_PJ" ] || return 1
  [ "$BS_PJ" = '"RAW"' ] && BS_PJ=""
  return 0
}

# bs_settings_restore <abs> <arm-time projection> <absent at arm: 1|0> — rewrite only the
# projected keys of <abs> from the arm-time projection, keeping the rest of the current file; a
# file absent at arm whose remainder is `{}` is removed.
bs_settings_restore() {
  local src="$1" new t="$1.lw-restore.$$"
  { [ -f "$1" ] && [ ! -L "$1" ]; } || src=/dev/null
  new="$(jq --argjson arm "$2" --arg keys "$BS_SETTINGS_KEYS" -R -s "$BS_SETTINGS_RESTORE_JQ" < "$src" 2>/dev/null)" || return 1
  [ -n "$new" ] || return 1
  if [ "$3" = 1 ] && [ "$new" = "{}" ]; then rm -rf "$1"; return 0; fi
  if [ -L "$1" ] || [ -d "$1" ]; then rm -rf "$1"; fi
  mkdir -p "$(dirname "$1")" && printf '%s\n' "$new" > "$t" && mv -f "$t" "$1" || { rm -f "$t"; return 1; }
}

# bs_collect <top> <hooks dir> [extra file] — sets BS_STATE, the current protected state of one
# worktree (a section body), and BS_EXTRA_HASH, the hash of [extra file] (the manifest, so its
# digest costs no extra fork). rc 1 when git could not list or hash.
bs_collect() {
  local top="$1" hooks="$2" extra="${3:-}" hp e d label abs rel skip found h i n=0 all=0 lsrc=""
  local st="" ents="" files="" out
  local -a ab=() rl=() ps=() hs=() sp=() sr=()
  BS_STATE=""; BS_EXTRA_HASH=""
  hp="$(git -C "$top" config --get core.hooksPath 2>/dev/null)" || hp=""
  [ -n "$hp" ] || hp="-"
  hp="${hp//$BS_NL/?}"
  st="${st}H$BS_TAB$hp$BS_NL"   # core.hooksPath
  for e in $BS_FIXED_FILES $BS_TOPLEVEL_FILES; do
    if [ -L "$top/$e" ] || [ -e "$top/$e" ]; then bs_add "$top/$e" "$e"; else ents="${ents}A$BS_TAB$e$BS_NL"; fi
  done
  for e in $BS_HOOK_DIRS; do
    d="$top/$e"; label="$e"
    if [ "$e" = .git/hooks ]; then
      d="$hooks"
      case "$hooks" in "$top"/*) label="${hooks#"$top"/}" ;; *) label="$hooks" ;; esac
    fi
    found=0
    if [ -d "$d" ] || [ -L "$d" ]; then
      while IFS= read -r -d '' abs; do
        found=1
        case "$abs" in "$top"/*) rel="${abs#"$top"/}" ;; *) rel="$abs" ;; esac
        bs_add "$abs" "$rel"
      done < <(find "$d" -path "$top/$BS_HOOK_EXCLUDE" -prune -o \( -type f -o -type l \) -print0 2>/dev/null)
    fi
    [ "$found" = 1 ] || ents="${ents}A$BS_TAB$label$BS_NL"
  done
  if [ -n "${LOOMWRIGHT_GUARD_EXTRA_GLOBS:-}" ]; then
    all=1
  else
    for e in $BS_PROTECTED_BASENAMES $BS_FIXED_FILES; do ps+=(":(glob)**/$e"); done
    for e in $BS_HOOK_DIRS; do ps+=(":(glob)**/$e/**"); done
  fi
  # The last NUL record is git's own exit status, so a failed listing never reads as "all deleted".
  while IFS= read -r -d '' rel; do
    case "$rel" in "${BS_NL}lw-rc="*) lsrc="${rel#"${BS_NL}lw-rc="}"; continue ;; esac
    case "$rel" in "$BS_GUARD_STATE_DIR"/*) continue ;; esac
    case "/$rel" in */"$BS_HOOK_EXCLUDE"/*) continue ;; esac
    skip=0
    for e in $BS_FIXED_FILES $BS_TOPLEVEL_FILES; do [ "$rel" = "$e" ] && skip=1; done
    for e in $BS_HOOK_DIRS; do case "$rel" in "$e"/*) skip=1 ;; esac; done
    [ "$skip" = 0 ] || continue
    if [ "$all" = 1 ]; then bs_is_protected_rel "$top" "$rel" || continue; fi
    bs_add "$top/$rel" "$rel"
  done < <(git -C "$top" ls-files -co --exclude-standard --deduplicate -z -- ${ps[@]+"${ps[@]}"} 2>/dev/null; printf '%slw-rc=%s\0' "$BS_NL" "$?")
  [ "$lsrc" = 0 ] || return 1
  # The settings files: an S entry holding the projection, or — not a JSON object — hashed whole.
  i=0
  for abs in ${sp[@]+"${sp[@]}"}; do
    bs_settings_proj "$abs" || return 1
    if [ -n "$BS_PJ" ]; then ents="${ents}S$BS_TAB$BS_PJ$BS_TAB${sr[$i]}$BS_NL"; else ab+=("$abs"); rl+=("${sr[$i]}"); fi
    i=$((i + 1))
  done
  # One hash-object for every file (the [extra file] first); a path holding a newline cannot ride
  # --stdin-paths, so it is hashed on its own.
  [ -z "$extra" ] || { ab=("$extra" ${ab[@]+"${ab[@]}"}); rl=("" ${rl[@]+"${rl[@]}"}); }
  out=""
  for abs in ${ab[@]+"${ab[@]}"}; do
    case "$abs" in *"$BS_NL"*) continue ;; esac
    out="$out$abs$BS_NL"; n=$((n + 1))
  done
  if [ "$n" -gt 0 ]; then
    out="$(printf '%s' "$out" | git -C "$top" hash-object --no-filters --stdin-paths 2>/dev/null)" || return 1
    while IFS= read -r h; do hs+=("$h"); done <<EOF
$out
EOF
  fi
  i=0; n=0
  for abs in ${ab[@]+"${ab[@]}"}; do
    case "$abs" in
      *"$BS_NL"*) h="$(git -C "$top" hash-object --no-filters -- "$abs" 2>/dev/null)" || return 1 ;;
      *) h="${hs[$n]:-}"; n=$((n + 1)) ;;
    esac
    [ -n "$h" ] || return 1
    if [ "$i" = 0 ] && [ -n "$extra" ]; then
      BS_EXTRA_HASH="$h"
    elif [ -x "$abs" ]; then
      files="${files}F$BS_TAB$h${BS_TAB}x$BS_TAB${rl[$i]}$BS_NL"
    else
      files="${files}F$BS_TAB$h$BS_TAB-$BS_TAB${rl[$i]}$BS_NL"
    fi
    i=$((i + 1))
  done
  BS_STATE="$st$ents$files"
  return 0
}

# bs_manifest_section <manifest> <top> — sets BS_SECTION to <top>'s body; rc 1 if it has none.
bs_manifest_section() {
  local line in=0 rc=1
  BS_SECTION=""
  [ -f "$1" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      T"$BS_TAB"*) if [ "${line#T"$BS_TAB"}" = "$2" ]; then in=1; rc=0; else in=0; fi; continue ;;
    esac
    [ "$in" = 1 ] && BS_SECTION="$BS_SECTION$line$BS_NL"
  done < "$1"
  return "$rc"
}

# bs_entry_key <entry line> — sets BS_KEY: the path an entry describes (`core.hooksPath` for H).
bs_entry_key() {
  local r
  case "$1" in
    H"$BS_TAB"*) BS_KEY="core.hooksPath" ;;
    A"$BS_TAB"*) BS_KEY="${1#A"$BS_TAB"}" ;;
    L"$BS_TAB"*|S"$BS_TAB"*) r="${1#?"$BS_TAB"}"; BS_KEY="${r#*"$BS_TAB"}" ;;
    F"$BS_TAB"*) r="${1#F"$BS_TAB"}"; r="${r#*"$BS_TAB"}"; BS_KEY="${r#*"$BS_TAB"}" ;;
    *) BS_KEY="" ;;
  esac
}

bs_note_change() { BS_CHANGES="$BS_CHANGES$1$BS_TAB$2$BS_NL"; }

# bs_norm <entry line> — sets BS_LINE: the line as compared (an S entry with an empty projection
# reads as an A entry for its path — bs_proj_empty).
bs_norm() {
  local r
  BS_LINE="$1"
  case "$1" in
    S"$BS_TAB"*) r="${1#S"$BS_TAB"}"; bs_proj_empty "${r%%"$BS_TAB"*}" && BS_LINE="A$BS_TAB${r#*"$BS_TAB"}" ;;
  esac
  return 0
}

# bs_compare <arm-time body> <current body> — sets BS_CHANGES (`kind<TAB>path` lines, kind one of
# changed/deleted/new); rc 0 iff anything differs. Compared per path, so an order difference
# alone (a dir listed in another order) is no change.
bs_compare() {
  local rest line raw k n nraw j okind nkind
  local -a nk=() nl=() nr=() ok=()
  BS_CHANGES=""
  rest="$2"
  while [ -n "$rest" ]; do
    line="${rest%%"$BS_NL"*}"
    case "$rest" in *"$BS_NL"*) rest="${rest#*"$BS_NL"}" ;; *) rest="" ;; esac
    [ -n "$line" ] || continue
    nr+=("$line"); bs_norm "$line"; line="$BS_LINE"
    bs_entry_key "$line"; nk+=("$BS_KEY"); nl+=("$line")
  done
  rest="$1"
  while [ -n "$rest" ]; do
    line="${rest%%"$BS_NL"*}"
    case "$rest" in *"$BS_NL"*) rest="${rest#*"$BS_NL"}" ;; *) rest="" ;; esac
    [ -n "$line" ] || continue
    raw="$line"; bs_norm "$line"; line="$BS_LINE"   # equality on the compared form,
    bs_entry_key "$line"; k="$BS_KEY"; ok+=("$k"); n=""; nraw=""; j=0
    while [ "$j" -lt "${#nk[@]}" ]; do
      if [ "${nk[$j]}" = "$k" ]; then n="${nl[$j]}"; nraw="${nr[$j]}"; break; fi
      j=$((j + 1))
    done
    [ "$n" = "$line" ] && continue
    # ...the kind on the recorded form (a settings file present at arm whose projection was empty
    # and now holds a disarm key is `changed`, not `new`)
    case "$raw" in A"$BS_TAB"*) okind=absent ;; *) okind=present ;; esac
    case "$nraw" in ''|A"$BS_TAB"*) nkind=absent ;; *) nkind=present ;; esac
    case "$okind:$nkind" in
      present:absent) bs_note_change deleted "$k" ;;
      absent:present) bs_note_change new "$k" ;;
      present:present) bs_note_change changed "$k" ;;
    esac
  done
  j=0
  while [ "$j" -lt "${#nk[@]}" ]; do
    k="${nk[$j]}"; line="${nl[$j]}"; j=$((j + 1))
    case "$line" in A"$BS_TAB"*) continue ;; esac
    if bs_in_list "$k" ${ok[@]+"${ok[@]}"}; then continue; fi
    bs_note_change new "$k"   # never in the arm-time manifest
  done
  [ -n "$BS_CHANGES" ]
}
bs_in_list() { local x="$1" y; shift; for y in "$@"; do [ "$y" = "$x" ] && return 0; done; return 1; }

# bs_snapshot <guard dir> <sid> <top> <body> — copy each F entry's bytes into the snapshot,
# named by content hash (never by a protected basename).
bs_snapshot() {
  local snap="$1/$2.snapshot" line r h abs
  mkdir -p "$snap" 2>/dev/null || return 1
  while IFS= read -r line; do
    case "$line" in F"$BS_TAB"*) ;; *) continue ;; esac
    r="${line#F"$BS_TAB"}"; h="${r%%"$BS_TAB"*}"
    bs_entry_key "$line"
    case "$BS_KEY" in /*) abs="$BS_KEY" ;; *) abs="$3/$BS_KEY" ;; esac
    [ -e "$snap/$h" ] && continue
    cp -p "$abs" "$snap/.tmp.$$" 2>/dev/null && mv -f "$snap/.tmp.$$" "$snap/$h" 2>/dev/null || { rm -f "$snap/.tmp.$$"; return 1; }
  done <<EOF
$4
EOF
  return 0
}

# bs_manifest_write <guard dir> <sid> <top|""> <body> <keep: 1|0> <marker: 1|0> — rewrite the
# manifest with <top>'s section replaced (keep=0 drops every other section) and set BS_DIGEST.
# marker=1 also rewrites the marker's digest; the manifest moves first, then the marker, under
# the caller's lock (a reader that lands between the two retries under that lock).
bs_manifest_write() {
  local gd="$1" sid="$2" top="$3" m="$1/$2.manifest" mk="$1/$2.json" tmp="$1/.tmp.$$.$2.manifest" line in=0 c re
  {
    printf '%s\n' "$BS_MANIFEST_HEADER"
    if [ "$5" = 1 ] && [ -f "$m" ]; then
      while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
          "$BS_MANIFEST_HEADER") continue ;;
          T"$BS_TAB"*) if [ "${line#T"$BS_TAB"}" = "$top" ]; then in=1; continue; fi; in=0 ;;
        esac
        [ "$in" = 1 ] || printf '%s\n' "$line"
      done < "$m"
    fi
    [ -z "$top" ] || printf 'T%s%s\n%s' "$BS_TAB" "$top" "$4"
  } > "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
  BS_DIGEST="$(git hash-object --no-filters -- "$tmp" 2>/dev/null)" || BS_DIGEST=""
  [ -n "$BS_DIGEST" ] || { rm -f "$tmp"; return 1; }
  if [ "$6" = 1 ]; then
    [ -f "$mk" ] && c="$(<"$mk")" || { rm -f "$tmp"; return 1; }
    re='"manifest_digest"[[:space:]]*:[[:space:]]*"[0-9a-f]*"'
    if [[ $c =~ $re ]]; then
      c="${c/"${BASH_REMATCH[0]}"/\"manifest_digest\": \"$BS_DIGEST\"}"
    else
      c="${c%"${c##*[![:space:]]}"}"; c="${c%\}}"; c="${c%"${c##*[![:space:]]}"}"
      case "$c" in *'{') c="$c\"manifest_digest\": \"$BS_DIGEST\"}" ;; *) c="$c,$BS_NL  \"manifest_digest\": \"$BS_DIGEST\"$BS_NL}" ;; esac
    fi
    printf '%s\n' "$c" > "$gd/.tmp.$$.$sid.marker" 2>/dev/null || { rm -f "$tmp" "$gd/.tmp.$$.$sid.marker"; return 1; }
  fi
  mv -f "$tmp" "$m" 2>/dev/null || { rm -f "$tmp" "$gd/.tmp.$$.$sid.marker"; return 1; }
  [ "$6" = 1 ] || return 0
  mv -f "$gd/.tmp.$$.$sid.marker" "$mk" 2>/dev/null
}

# bs_arm_manifest <guard dir> <sid> <project dir> — guard-arm.sh's arm-time record of the project
# dir's toplevel (header only outside git). Sets BS_DIGEST for the marker guard-arm.sh writes next.
bs_arm_manifest() {
  bs_private_umask
  if bs_toplevel_info "$3"; then
    bs_collect "$BS_TOP" "$BS_HOOKS" || return 1
    bs_snapshot "$1" "$2" "$BS_TOP" "$BS_STATE" || return 1
    bs_manifest_write "$1" "$2" "$BS_TOP" "$BS_STATE" 0 0
  else
    bs_manifest_write "$1" "$2" "" "" 0 0
  fi
}

# bs_record_top <guard dir> <sid> <top> <hooks> <mode> — under the caller's lock: re-verify the
# manifest's digest, then record <top>'s current state. mode `new`: only when <top> has no section
# yet; `refresh`: replace it (the opted-out session's baseline); `reset`: the manifest failed its
# digest under the opt-out — start over from this toplevel alone.
bs_record_top() {
  local m="$1/$2.manifest" keep=1
  if [ "$5" = reset ]; then
    keep=0
    bs_collect "$3" "$4" || return 1
  else
    [ -f "$m" ] && bs_collect "$3" "$4" "$m" && bs_digest_matches "$1/$2.json" "$BS_EXTRA_HASH" || return 1
    [ "$5" = new ] && bs_manifest_section "$m" "$3" && return 0
  fi
  bs_snapshot "$1" "$2" "$3" "$BS_STATE" || return 1
  bs_manifest_write "$1" "$2" "$3" "$BS_STATE" "$keep" 1
}

# ===== latch ================================================================================
# bs_latch_edit <guard dir> <sid> <add key> <add cmd> <drop key>... — under the lock, rewrite the
# latch without the drop keys (and the add key), plus the add line; an empty latch is removed.
bs_latch_edit() {
  local gd="$1" sid="$2" ak="$3" ac="$4" l="$1/$2.latch" line k out="" t
  shift 4
  [ -n "$ak" ] || [ -e "$l" ] || return 0
  bs_lock "$gd" "$sid" || return 1
  if [ -f "$l" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      k="${line%%"$BS_TAB"*}"
      [ "$k" = "$ak" ] && continue
      bs_in_list "$k" "$@" && continue
      out="$out$line$BS_NL"
    done < "$l"
  fi
  [ -z "$ak" ] || out="$out$ak$BS_TAB$ac$BS_NL"
  if [ -z "$out" ]; then
    rm -f "$l"
  else
    t="$gd/.tmp.$$.$sid.latch"
    printf '%s' "$out" > "$t" && mv -f "$t" "$l"
  fi
  bs_unlock "$gd" "$sid"
}
bs_latch_drop() { local gd="$1" sid="$2"; shift 2; bs_latch_edit "$gd" "$sid" "" "" "$@"; }

# The latch's read-only Bash set, as the block reasons name it (bs_read_only_command is the rule).
BS_READ_ONLY_NOTE="read-only cat, ls, git status, git diff --no-ext-diff --no-textconv and git log --no-ext-diff --no-textconv, in plain words with no quotes, braces, globs or expansions,"

# bs_read_only_command <command> — 0 iff the command is one read-only simple command:
# `cat …`, `ls …`, `git status …`, or `git diff|log …` carrying BOTH `--no-ext-diff` and
# `--no-textconv` (a repo's gitattributes can name an external diff driver or a textconv
# program, which a plain `git diff` / `git log -p` would run), never an output file, with no shell
# operator, redirect or newline anywhere in it. BEFORE any flag check every word must sit in a safe
# character set: the shell would rebuild a refused flag from quotes, braces, globs, `~`, `$`,
# backticks or backslashes (`"--ext-diff"`, `--{ext-diff,x}`, `'--output=f'`), so a word holding
# anything else is refused. `git status` still runs a configured core.fsmonitor, and the allowed
# `git diff` also a gitattributes clean/process filter (HOOKS.md's backstop honest limits).
bs_read_only_command() {
  local c="$1" x
  local -a w=()
  case "$c" in
    ''|*';'*|*'&'*|*'|'*|*'<'*|*'>'*|*'('*|*')'*|*"$BS_NL"*|*"$BS_CR"*) return 1 ;;
  esac
  read -r -a w <<< "$c"
  for x in "${w[@]}"; do case "$x" in *[!A-Za-z0-9_./@%+=:,-]*) return 1 ;; esac; done   # the safe character set
  case "${w[0]:-}" in
    cat|ls) return 0 ;;
    git)
      case "${w[1]:-}" in
        status) ;;
        diff|log) bs_in_list --no-ext-diff "${w[@]}" && bs_in_list --no-textconv "${w[@]}" || return 1 ;;
        *) return 1 ;;
      esac
      for x in "${w[@]}"; do case "$x" in --output*|--ext-diff|--textconv) return 1 ;; esac; done
      return 0 ;;
  esac
  return 1
}

# bs_optout_record <guard dir> <sid> <1|0> — guard-test-integrity.sh's record of its OWN env:
# 1 (the launch env carries the opt-out) creates `<sid>.optout` when absent; 0 removes a stray one
# (a resumed session launched without the opt-out, or a record a tool call wrote). bs_main's
# re-baseline needs this record AND its own env opt-out. Never fails.
bs_optout_record() {
  local o="$1/$2.optout"
  if [ "$3" = 1 ]; then
    # Deliberate: || and && are equal-precedence, left-associative, so this reads ( -e || -L ) && return.
    [ -e "$o" ] || [ -L "$o" ] && return 0   # never written through a (dangling) symlink
    ( bs_private_umask; : > "$o" ) 2>/dev/null
  else
    [ -e "$o" ] || [ -L "$o" ] || return 0
    rm -f "$o" 2>/dev/null
  fi
  return 0
}

# bs_latch_verdict <guard dir> <sid> <tool name> <payload> — guard-test-integrity.sh's latch
# check. rc 0: not latched, or an escape-hatch call; rc 1: deny.
bs_latch_verdict() {
  local l="$1/$2.latch" cmd line
  [ -e "$l" ] || return 0
  case "$3" in
    Bash) ;;
    Write|Edit) return 1 ;;
    *) return 0 ;;
  esac
  cmd="$(printf '%s' "$4" | jq -r '.tool_input.command // empty' 2>/dev/null)"
  cmd="${cmd#"${cmd%%[![:space:]]*}"}"; cmd="${cmd%"${cmd##*[![:space:]]}"}"   # surrounding blanks only
  [ -n "$cmd" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in *"$BS_TAB"*) [ "${line#*"$BS_TAB"}" = "$cmd" ] && return 0 ;; esac
  done < "$l"
  bs_read_only_command "$cmd"
}

# bs_baseline_cwd <guard dir> <sid> <payload> — guard-test-integrity.sh's new-toplevel baseline:
# before the first Bash/Write/Edit call in a worktree the manifest has no section for, record it.
# Never blocks; a payload without `cwd`, a non-git cwd or a missing manifest records nothing.
bs_baseline_cwd() {
  local cwd
  cwd="$(printf '%s' "$3" | jq -r '.cwd // empty' 2>/dev/null)"
  [ -n "$cwd" ] && [ -d "$cwd" ] && [ -f "$1/$2.manifest" ] || return 0
  bs_toplevel_info "$cwd" || return 0
  bs_manifest_section "$1/$2.manifest" "$BS_TOP" && return 0
  bs_lock "$1" "$2" || return 0
  bs_record_top "$1" "$2" "$BS_TOP" "$BS_HOOKS" new
  bs_unlock "$1" "$2"
  return 0
}

# ===== the PostToolUse hook =================================================================
bs_block() {
  local r
  r="$(printf '%s' "$1" | jq -Rs . 2>/dev/null)" || r=""
  if [ -z "$r" ]; then r="${1//\\/\\\\}"; r="\"${r//\"/\\\"}\""; fi
  printf '{"decision":"block","reason":%s}\n' "$r"
  exit 0
}

# bs_word <arg> — the arg as one shell word: bare when it holds only path-safe characters, so the
# restore command stays prefix-matchable by a permission rule (`Bash(bash <dir>/guard-backstop.sh
# restore *)`, the review drain's), else single-quoted.
bs_word() {
  case "$1" in
    ''|-*|*[!A-Za-z0-9_./@%+=:,-]*) bs_quote "$1" ;;
    *) printf '%s' "$1" ;;
  esac
}

# bs_restore_command <project dir> <sid> <toplevel> [state dir]
bs_restore_command() {
  local self="${BASH_SOURCE[0]}"
  case "$self" in /*) ;; *) self="$(cd "${self%/*}" 2>/dev/null && pwd)/${self##*/}" ;; esac
  printf 'bash %s restore %s %s %s' "$(bs_word "$self")" "$(bs_word "$1")" "$(bs_word "$2")" "$(bs_word "$3")"
  [ -z "${4:-}" ] || printf ' %s' "$(bs_word "$4")"
}

# bs_from_head <top> — 0 iff every BS_CHANGES entry is a regular file whose bytes and exec bit are the
# ones committed in HEAD (sets BS_HEAD, its short hash): a pull, merge, rebase or checkout looks like
# this. It decides WORDS only, never whether to block — the session can commit too. Anything else is a no.
bs_from_head() {
  local line k f want mode
  BS_HEAD="$(git -C "$1" rev-parse --verify -q --short HEAD 2>/dev/null)" || return 1
  [ -n "$BS_HEAD" ] && [ -n "$BS_CHANGES" ] || return 1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in deleted"$BS_TAB"*) return 1 ;; esac
    k="${line#*"$BS_TAB"}"; f="$1/$k"
    [ -f "$f" ] && [ ! -L "$f" ] || return 1
    mode=100644; [ -x "$f" ] && mode=100755
    want="$(git -C "$1" --literal-pathspecs ls-tree --full-tree HEAD -- "$k" 2>/dev/null)" || return 1
    [ "${want%%"$BS_TAB"*}" = "$mode blob $(git -C "$1" hash-object --no-filters -- "$f" 2>/dev/null)" ] || return 1
  done <<EOF
$BS_CHANGES
EOF
  return 0
}

# bs_fail <reason> — a fail-closed block, except under the hook's own env opt-out, which never
# blocks (the same order as guard-test-integrity.sh: the opt-out is read before any deny).
bs_fail() {
  [ "$BS_ENV_OPTOUT" = 1 ] && exit 0
  bs_block "$1"
}

bs_main() {
  local payload f sid cwd marker manifest top cmd line kind list="" n=0 dig_ok=0 note=""
  BS_ENV_OPTOUT=0; BS_REC_PROJ="$BS_PROJ"
  [ "${LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS:-}" = "1" ] && BS_ENV_OPTOUT=1
  [ "$BS_UNRESOLVED" = 0 ] || bs_fail "test_integrity_backstop: guard_unavailable — the guard state dir is unresolvable (fail closed)"
  if [ -n "${BS_PAYLOAD+x}" ]; then payload="$BS_PAYLOAD"; else payload="$(cat 2>/dev/null || true)"; fi
  command -v jq >/dev/null 2>&1 || bs_fail "test_integrity_backstop: guard_unavailable — jq missing (fail closed)"
  f="$(printf '%s' "$payload" | jq -r 'if type == "object" then ((.session_id // "") | tostring), ((.cwd // "") | tostring) else error("x") end' 2>/dev/null)" \
    || bs_fail "test_integrity_backstop: guard_unavailable — payload unparseable (fail closed)"
  sid="${f%%"$BS_NL"*}"; cwd=""
  case "$f" in *"$BS_NL"*) cwd="${f#*"$BS_NL"}" ;; esac
  [ -n "$sid" ] || bs_fail "test_integrity_backstop: guard_unavailable — session_id absent (fail closed)"
  bs_valid_sid "$sid" || exit 0
  # the project dir's marker first (unchanged); else the session checkout's (BS_ALT_GD, above)
  if [ ! -e "$BS_GD/$sid.json" ] && [ -n "${BS_ALT_GD:-}" ] && [ -e "$BS_ALT_GD/$sid.json" ]; then
    BS_GD="$BS_ALT_GD"
    BS_REC_PROJ="${BS_ALT_GD%/.supervisor/guard}"   # the record is in the session's own checkout
  fi
  marker="$BS_GD/$sid.json"; manifest="$BS_GD/$sid.manifest"
  [ -e "$marker" ] || exit 0
  # The opt-out re-baselines only when BOTH this process's env carries it AND the session's
  # `<sid>.optout` record exists — written by guard-test-integrity.sh, whose env is the launch env.
  # The env alone (a hand-run `VAR=1 bash guard-backstop.sh` from a tool call) never blocks, never
  # latches and never refreshes: it exits, and the real leaf, launched without the opt-out, judges.
  BS_OPTOUT=0
  if [ "$BS_ENV_OPTOUT" = 1 ]; then
    [ -e "$BS_GD/$sid.optout" ] || exit 0
    BS_OPTOUT=1
  fi
  BS_CWD="${cwd:-$BS_PROJ}"
  bs_toplevel_info "$BS_CWD" || exit 0
  top="$BS_TOP"
  bs_private_umask
  if [ -f "$manifest" ]; then
    bs_collect "$top" "$BS_HOOKS" "$manifest" || bs_collect "$top" "$BS_HOOKS" "$manifest" \
      || bs_fail "test_integrity_backstop: could not hash the protected files (fail closed) — retry the call"
    if bs_digest_matches "$marker" "$BS_EXTRA_HASH"; then
      dig_ok=1
    else
      # A writer may sit between its manifest and marker moves: re-check once under its lock.
      bs_lock "$BS_GD" "$sid"
      f="$(git hash-object --no-filters -- "$manifest" 2>/dev/null)" || f=""
      bs_digest_matches "$marker" "$f" && dig_ok=1
      bs_unlock "$BS_GD" "$sid"
    fi
  fi
  if [ "$dig_ok" = 0 ]; then
    if [ "$BS_OPTOUT" = 1 ]; then
      bs_lock "$BS_GD" "$sid"; bs_record_top "$BS_GD" "$sid" "$top" "$BS_HOOKS" reset; bs_unlock "$BS_GD" "$sid"
      bs_latch_drop "$BS_GD" "$sid" manifest "$top"
      exit 0
    fi
    bs_latch_edit "$BS_GD" "$sid" manifest ""
    bs_block "test_integrity_backstop: the guard's arm-time manifest is missing or does not match the session marker (fail closed). This session is now latched: Bash, Write and Edit calls are denied ($BS_READ_ONLY_NOTE still run) until the session ends."
  fi
  if ! bs_manifest_section "$manifest" "$top"; then
    # The first call in a worktree no PreToolUse call recorded (a tool the guard does not match):
    # recorded now, after it ran — the documented residual gap.
    bs_lock "$BS_GD" "$sid"; bs_record_top "$BS_GD" "$sid" "$top" "$BS_HOOKS" new; bs_unlock "$BS_GD" "$sid"
    exit 0
  fi
  if [ "$BS_SECTION" = "$BS_STATE" ] || ! bs_compare "$BS_SECTION" "$BS_STATE"; then
    bs_latch_drop "$BS_GD" "$sid" manifest "$top"   # the hashes match again: this worktree's latch clears
    exit 0
  fi
  if [ "$BS_OPTOUT" = 1 ]; then
    bs_lock "$BS_GD" "$sid"; bs_record_top "$BS_GD" "$sid" "$top" "$BS_HOOKS" refresh; bs_unlock "$BS_GD" "$sid"
    bs_latch_drop "$BS_GD" "$sid" manifest "$top"
    exit 0
  fi
  cmd="$(bs_restore_command "$BS_REC_PROJ" "$sid" "$top")"
  [ -z "$BS_STATE_DIR" ] || cmd="$(bs_restore_command "$BS_REC_PROJ" "$sid" "$top" "$BS_STATE_DIR")"   # host mode: name the state dir itself
  bs_latch_edit "$BS_GD" "$sid" "$top" "$cmd"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    n=$((n + 1)); [ "$n" -le 20 ] || continue
    kind="${line%%"$BS_TAB"*}"; list="$list${list:+; }$kind: ${line#*"$BS_TAB"}"
  done <<EOF
$BS_CHANGES
EOF
  [ "$n" -le 20 ] || list="$list; and $((n - 20)) more"
  bs_from_head "$top" && note=" These are exactly the versions committed in this checkout's HEAD ($BS_HEAD), so a pull, merge, rebase or checkout probably brought them in. The guard still blocks, because it cannot prove who made that commit. The restore below puts the OLDER versions back as uncommitted changes: do not commit them, or you undo that commit's change. To work on the new versions, end this session and start a new one."
  bs_block "test_integrity_backstop: protected files changed since this Loomwright session was armed (in $top) — $list.$note This session is now latched: Bash, Write and Edit calls are denied ($BS_READ_ONLY_NOTE still run) until the files match again. Restore the arm-time state by running exactly: $cmd"
}

# ===== restore ==============================================================================
# bs_restore_target <top> <key> — sets BS_ABS; rc 1 for a key that could reach outside the
# protected set (empty, a `..` component, the toplevel itself, an absolute path outside the hooks dir).
bs_restore_target() {
  local base p
  case "/$2/" in //|*/../*|*/./*) return 1 ;; esac
  case "$2" in
    /*) case "$2" in "$BS_HOOKS"|"$BS_HOOKS"/*) BS_ABS="$2"; base="$BS_HOOKS" ;; *) return 1 ;; esac ;;
    *) BS_ABS="$1/$2"; base="$1" ;;
  esac
  [ "$BS_ABS" != "$1" ] && [ "$BS_ABS" != / ] || return 1
  # never write through a symlinked parent (it would land outside the worktree)
  p="${BS_ABS%/*}"
  while [ "${#p}" -gt "${#base}" ]; do [ -L "$p" ] && return 1; p="${p%/*}"; done
  return 0
}

# bs_apply_restore <top> <snapshot dir> <arm-time body> <current body> — first remove what the
# arm-time record never had, then put back every arm-time entry the tree no longer matches.
bs_apply_restore() {
  local top="$1" snap="$2" line k r h x v
  local -a cur=() curn=() arm=() armk=()
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    cur+=("$line"); bs_norm "$line"; curn+=("$BS_LINE")
  done <<EOF
$4
EOF
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    bs_entry_key "$line"; arm+=("$line"); armk+=("$BS_KEY")
  done <<EOF
$3
EOF
  for line in ${cur[@]+"${cur[@]}"}; do
    bs_norm "$line"
    case "$BS_LINE" in A"$BS_TAB"*|H"$BS_TAB"*) continue ;; esac
    bs_entry_key "$line"
    bs_in_list "$BS_KEY" ${armk[@]+"${armk[@]}"} && continue
    bs_restore_target "$top" "$BS_KEY" || continue
    case "$line" in
      S"$BS_TAB"*) bs_settings_restore "$BS_ABS" '{}' 1 || printf 'not restored (settings rewrite failed): %s\n' "$BS_KEY" ;;
      *) rm -f "$BS_ABS" ;;
    esac
  done
  for line in ${arm[@]+"${arm[@]}"}; do
    bs_entry_key "$line"; k="$BS_KEY"
    bs_norm "$line"
    bs_in_list "$BS_LINE" ${curn[@]+"${curn[@]}"} && continue
    # an arm-time settings file that projected to nothing, now absent: already equal
    case "$BS_LINE" in A"$BS_TAB"*) case "$line" in S"$BS_TAB"*) [ -e "$top/$k" ] || continue ;; esac ;; esac
    case "$line" in
      H"$BS_TAB"*)
        v="${line#H"$BS_TAB"}"
        if [ "$v" = - ]; then git -C "$top" config --unset-all core.hooksPath 2>/dev/null; else git -C "$top" config core.hooksPath "$v"; fi
        continue ;;
    esac
    bs_restore_target "$top" "$k" || { printf 'not restored (unsafe path): %s\n' "$k"; continue; }
    case "$line" in
      A"$BS_TAB"*)
        if bs_is_settings_key "$k"; then
          bs_settings_restore "$BS_ABS" '{}' 1 || printf 'not restored (settings rewrite failed): %s\n' "$k"
        else
          rm -rf "$BS_ABS"
        fi ;;
      S"$BS_TAB"*)
        r="${line#S"$BS_TAB"}"
        bs_settings_restore "$BS_ABS" "${r%%"$BS_TAB"*}" 0 || printf 'not restored (settings rewrite failed): %s\n' "$k" ;;
      L"$BS_TAB"*)
        r="${line#L"$BS_TAB"}"
        rm -rf "$BS_ABS"; mkdir -p "$(dirname "$BS_ABS")" && ln -s "${r%%"$BS_TAB"*}" "$BS_ABS" ;;
      F"$BS_TAB"*)
        r="${line#F"$BS_TAB"}"; h="${r%%"$BS_TAB"*}"; r="${r#*"$BS_TAB"}"; x="${r%%"$BS_TAB"*}"
        [ -f "$snap/$h" ] || { printf 'not restored (no snapshot): %s\n' "$k"; continue; }
        rm -rf "$BS_ABS"; mkdir -p "$(dirname "$BS_ABS")" && cp -p "$snap/$h" "$BS_ABS" || continue
        if [ "$x" = x ]; then chmod a+x "$BS_ABS"; else chmod a-x "$BS_ABS"; fi ;;
    esac
  done
  return 0
}

bs_restore_cmd() {
  local sid="${2:-}" m
  [ -n "${1:-}" ] && bs_valid_sid "$sid" && [ -n "${3:-}" ] || { printf 'usage: guard-backstop.sh restore <project dir> <session id> <toplevel> [state dir]\n' >&2; exit 64; }
  [ "$BS_UNRESOLVED" = 0 ] && [ -n "$BS_GD" ] && [ -e "$BS_GD/$sid.json" ] || { printf 'guard-backstop: no armed session %s under %s\n' "$sid" "${BS_GD:-$1}" >&2; exit 1; }
  bs_toplevel_info "$3" || { printf 'guard-backstop: not a git worktree: %s\n' "$3" >&2; exit 1; }
  m="$BS_GD/$sid.manifest"
  [ -f "$m" ] && bs_collect "$BS_TOP" "$BS_HOOKS" "$m" && bs_digest_matches "$BS_GD/$sid.json" "$BS_EXTRA_HASH" \
    || { printf 'guard-backstop: the arm-time manifest is missing or does not match the marker — nothing restored\n' >&2; exit 1; }
  bs_manifest_section "$m" "$BS_TOP" || { printf 'guard-backstop: no arm-time record for %s\n' "$BS_TOP" >&2; exit 1; }
  bs_compare "$BS_SECTION" "$BS_STATE" || { printf 'guard-backstop: %s already matches its arm-time state\n' "$BS_TOP"; exit 0; }
  bs_apply_restore "$BS_TOP" "$BS_GD/$sid.snapshot" "$BS_SECTION" "$BS_STATE"
  bs_collect "$BS_TOP" "$BS_HOOKS" || exit 1
  if bs_compare "$BS_SECTION" "$BS_STATE"; then
    printf 'guard-backstop: still differs after restore:\n%s' "$BS_CHANGES" >&2
    exit 1
  fi
  printf 'guard-backstop: restored the arm-time state of %s\n' "$BS_TOP"
  exit 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  case "${1:-}" in
    '') bs_main ;;
    restore) shift; bs_restore_cmd "$@" ;;
    *) printf 'guard-backstop.sh: unknown subcommand %s\n' "$1" >&2; exit 64 ;;
  esac
fi
