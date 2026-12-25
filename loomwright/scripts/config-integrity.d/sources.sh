# config-integrity.d/sources.sh — the shared readers of config-integrity.sh's legs: the settings-scope
# list, the one-object JSON reader, the self-contained SHA-256 hashers and the printable-name check.
# Sourced by config-integrity.sh (listed by name there, never globbed). Defines functions only and runs
# nothing at source time. The surface table every reader here rests on is config-integrity.sh's header.
#
# Bash 3.2 / BSD-safe: no namerefs, mapfile, associative arrays or GNU-only flags.

# ci_jq_defs — the jq definitions every leg shares. `tok` is the printable-name check: a name read from
# user config reaches an item, the log or a park message only as itself when it is a short printable
# token, else as the placeholder `<unprintable-name>` (the ci_repo_requested idiom).
ci_jq_defs() {
  printf '%s' 'def tok: if type == "string" and test("^[A-Za-z0-9._@:+-]{1,128}$") then . else "<unprintable-name>" end;'
}

# ci_name_tok <name> — the same check in the shell.
ci_name_tok() {
  if [[ "$1" =~ ^[A-Za-z0-9._@:+-]{1,128}$ ]]; then printf '%s' "$1"; else printf '%s' '<unprintable-name>'; fi
}

# ci_json_obj <file> — sets CI_JSON to the file's ONE object document (compact) and returns 0. Returns 3
# when there is no such path (CI_JSON `{}`), 1 when it exists but is not a readable regular file (a
# dangling symlink included), 2 when it is malformed (zero or several documents, or not an object).
CI_JSON="{}"
ci_json_obj() {
  local f="$1" v
  CI_JSON="{}"
  if [ ! -e "$f" ] && [ ! -L "$f" ]; then return 3; fi
  { [ -f "$f" ] && [ -r "$f" ]; } || return 1
  v="$(jq -c -s 'if length == 1 and (.[0] | type) == "object" then .[0] else empty end' "$f" 2>/dev/null)" || v=""
  [ -n "$v" ] || return 2
  CI_JSON="$v"
  return 0
}

# ci_managed_dir — the file-based managed-settings directory the settings docs name (macOS
# `/Library/Application Support/ClaudeCode`, else `/etc/claude-code`). Under HERMETIC_TEST_ENV=1 it is
# CONFIG_INTEGRITY_MANAGED_DIR_SEAM (empty ⇒ none), so a self-test never reads the host's policy.
ci_managed_dir() {
  if [ "${HERMETIC_TEST_ENV:-}" = 1 ]; then printf '%s' "${CONFIG_INTEGRITY_MANAGED_DIR_SEAM:-}"; return 0; fi
  case "$(uname -s 2>/dev/null)" in
    Darwin) printf '%s' '/Library/Application Support/ClaudeCode' ;;
    *) printf '%s' '/etc/claude-code' ;;
  esac
}

# ci_settings_files <root> — `<source>\t<path>` per settings file a session of <root> reads, LOWEST
# precedence first (user, project, project-local, managed: managed-settings.json, then
# managed-settings.d/*.json in C order, hidden files skipped). Paths need not exist.
ci_settings_files() {
  local root="$1" md
  [ -n "${HOME:-}" ] && printf 'claude_user_settings\t%s\n' "$HOME/.claude/settings.json"
  if [ -n "$root" ]; then
    printf 'claude_project_settings\t%s\n' "$root/.claude/settings.json"
    printf 'claude_local_settings\t%s\n' "$root/.claude/settings.local.json"
  fi
  md="$(ci_managed_dir)"
  [ -n "$md" ] || return 0
  printf 'claude_managed_settings\t%s\n' "$md/managed-settings.json"
  [ -d "$md/managed-settings.d" ] || return 0
  find "$md/managed-settings.d" -mindepth 1 -maxdepth 1 -name '*.json' ! -name '.*' -print 2>/dev/null \
    | env LC_ALL=C sort | while IFS= read -r f; do printf 'claude_managed_settings\t%s\n' "$f"; done
}

# ci_read_settings <root> — reads every settings file ONCE per root. Sets CI_SETTINGS (a JSON array of
# `{source, doc}`, present and well-formed files only, lowest precedence first) and CI_SETTINGS_BAD
# (`<source>\t<malformed|unreadable>` lines). An absent file is no settings, never an error.
CI_SETTINGS="[]"; CI_SETTINGS_BAD=""; CI_SETTINGS_ROOT=""; CI_SETTINGS_READ=0
ci_read_settings() {
  local root="$1" src f rc arr="" list
  [ "$CI_SETTINGS_READ" = 1 ] && [ "$CI_SETTINGS_ROOT" = "$root" ] && return 0
  CI_SETTINGS_READ=1; CI_SETTINGS_ROOT="$root"; CI_SETTINGS_BAD=""
  list="$(ci_settings_files "$root")"
  while IFS="$CI_TAB" read -r src f; do
    [ -n "$src" ] || continue
    ci_json_obj "$f"; rc=$?
    case "$rc" in
      0) arr="${arr:+$arr,}{\"source\":\"$src\",\"doc\":$CI_JSON}" ;;
      3) ;;
      1) CI_SETTINGS_BAD="${CI_SETTINGS_BAD}${src}${CI_TAB}unreadable
" ;;
      *) CI_SETTINGS_BAD="${CI_SETTINGS_BAD}${src}${CI_TAB}malformed
" ;;
    esac
  done <<CI_EOF
$list
CI_EOF
  CI_SETTINGS="[$arr]"
  return 0
}

# ---- SHA-256, self-contained (Design: the gate keeps its own hasher, as rules-check.sh does) ----------
# The chain is shasum -a 256 -> sha256sum -> openssl dgst -sha256. No hasher ⇒ nothing printed + 1, and
# the caller's item reads `unreadable`.
_ci_sha_raw() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 2>/dev/null | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then sha256sum 2>/dev/null | awk '{print $1}'
  elif command -v openssl >/dev/null 2>&1; then openssl dgst -sha256 2>/dev/null | awk '{print $NF}'
  fi
}

# ci_sha256_stdin — the hex SHA-256 of stdin's bytes, else nothing + 1.
ci_sha256_stdin() {
  local h
  h="$(_ci_sha_raw)"
  [[ "$h" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s' "$h"
}

# ci_sha256_file <file> — the hex SHA-256 of <file>'s bytes, else nothing + 1 (unreadable, no hasher).
ci_sha256_file() {
  { [ -f "$1" ] && [ -r "$1" ]; } || return 1
  ci_sha256_stdin < "$1"
}

# ci_sha256_list <nul-separated list file> — `<sha256>  <path>` per listed file, in list order, from
# ONE batched hasher run (xargs splits only past the argument limit). Returns 1 when any file could not
# be hashed or no hasher exists. A path holding a newline or a backslash is refused by the caller.
ci_sha256_list() {
  local list="$1" rc=0
  [ -s "$list" ] || return 0
  if command -v shasum >/dev/null 2>&1; then
    xargs -0 shasum -a 256 < "$list" 2>/dev/null || rc=1
  elif command -v sha256sum >/dev/null 2>&1; then
    xargs -0 sha256sum < "$list" 2>/dev/null || rc=1
  elif command -v openssl >/dev/null 2>&1; then
    # `SHA256(<path>)= <hex>` (or `SHA2-256(...)`) -> `<hex>  <path>`
    { xargs -0 openssl dgst -sha256 < "$list" 2>/dev/null || rc=1; } \
      | sed -n 's/^[A-Za-z0-9-]*(\(.*\))= \([0-9a-f]\{64\}\)$/\2  \1/p'
  else
    return 1
  fi
  return "$rc"
}
