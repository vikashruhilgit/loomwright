# config-integrity.d/sources.sh — the shared readers of config-integrity.sh's legs: the settings-scope
# list, the one-object JSON reader, the self-contained SHA-256 hashers and the printable-name check.
# Sourced by config-integrity.sh (listed by name there, never globbed). Defines functions only and runs
# nothing at source time. The surface table every reader here rests on is config-integrity.sh's header.
#
# Bash 3.2 / BSD-safe: no namerefs, mapfile, associative arrays or GNU-only flags.

# ci_jq_defs — the jq definitions every leg shares. `tok` is the printable-name check: a name read from
# user config reaches an item, the log or a park message only as itself when it is a short printable
# token, else as the placeholder `<unprintable-name>` (the ci_repo_requested idiom). `unsafe` is true for a
# path the shell line basis cannot carry (a control character or a backslash): a codepoint test, since
# jq's regex engine reads no `\uHHHH` escape. The hook and MCP legs share `isinterp`, true for a command
# word (its basename) that runs a script argument (bash sh zsh dash ksh python python3 node ruby perl).
# `scriptish` (the MCP leg's) is true for an argument word that can name that script — no flag, and
# holding a `/` or ending in a script extension — so a flag's bare VALUE (`--api-key K`, `-W ignore`) is
# never taken for the script; the hook leg reads options through hooks.sh `operand` instead.
ci_jq_defs() {
  printf '%s' 'def tok: if type == "string" and test("^[A-Za-z0-9._@:+-]{1,128}$") then . else "<unprintable-name>" end;
def unsafe: type != "string" or (explode | any(. < 32 or . == 92));
def isinterp: (if type == "string" then (split("/") | last) else null end) as $b
  | ["bash", "sh", "zsh", "dash", "ksh", "python", "python3", "node", "ruby", "perl"] | any(. == $b);
def scriptish: type == "string" and (startswith("-") | not)
  and (contains("/") or test("\\.(sh|bash|zsh|ksh|py|js|mjs|cjs|ts|rb|pl)$"));'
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
# The chain is sha256sum -> shasum -a 256 -> openssl dgst -sha256: the same three tools as rules-check.sh,
# the native binary first because `shasum` is a Perl script whose start-up, paid once per batch, was most
# of the SessionStart `--report` time. The two print the same `<hex>  <path>` lines and the same digest
# bytes, so the order changes no hash. No hasher ⇒ nothing printed + 1, and the caller's item reads
# `unreadable`.
_ci_sha_raw() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum 2>/dev/null | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 2>/dev/null | awk '{print $1}'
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
  if command -v sha256sum >/dev/null 2>&1; then
    xargs -0 sha256sum < "$list" 2>/dev/null || rc=1
  elif command -v shasum >/dev/null 2>&1; then
    xargs -0 shasum -a 256 < "$list" 2>/dev/null || rc=1
  elif command -v openssl >/dev/null 2>&1; then
    # `SHA256(<path>)= <hex>` (or `SHA2-256(...)`) -> `<hex>  <path>`
    { xargs -0 openssl dgst -sha256 < "$list" 2>/dev/null || rc=1; } \
      | sed -n 's/^[A-Za-z0-9-]*(\(.*\))= \([0-9a-f]\{64\}\)$/\2  \1/p'
  else
    return 1
  fi
  return "$rc"
}

# ci_sha256_hexes <nul-separated list file> <count> — the hex SHA-256 of each listed file, one per line
# in list order, from ONE batched hasher run (ci_sha256_list); nothing + 1 unless exactly <count>
# hashes came back (an unreadable file, a path the hasher escapes, no hasher). The parse is builtins only.
ci_sha256_hexes() {
  local out l n=0 hx=""
  [ "$2" -gt 0 ] || return 0
  out="$(ci_sha256_list "$1")" || return 1
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    [[ "$l" =~ ^([0-9a-f]{64})\ \  ]] || return 1
    n=$((n + 1)); hx="${hx}${BASH_REMATCH[1]}
"
  done <<CI_EOF
$out
CI_EOF
  [ "$n" = "$2" ] || return 1
  printf '%s' "$hx"
}

# CI_RS — the record separator of a leg's `jq -j` stream (read back with `read -d`), so a raw string
# that holds a newline (a hook command) reaches the hasher byte-exact. A leg's jq marks a string that
# holds CI_RS or NUL unreadable instead of emitting it.
CI_RS=$'\036'

# ci_json_str <s> — <s> as a JSON string literal (backslash and double quote escaped; builtins only),
# or nothing + 1 when it holds a control character (the caller reads its item unreadable).
ci_json_str() {
  local s="$1"
  case "$s" in *[[:cntrl:]]*) return 1 ;; esac
  s="${s//\\/\\\\}"; s="${s//\"/\\\"}"
  printf '"%s"' "$s"
}

# ci_hash_stream <records file> <scratch dir> <per> [<np>] — the shared tail of the MCP and hook legs.
# The records file is a `jq -j` stream of CI_RS-terminated records: one header record (the leg's JSON),
# then <per> records per entry, the last <np> (default 1) of each group paths to hash ("" = none, "!" =
# a path the line basis cannot carry) and the others raw texts to hash. Sets CI_HS_HEAD (the header),
# CI_HS_TEXT (ONE JSON array of the texts' hex hashes in stream order: entry i's text slot k, of
# per - np, is index i * (per - np) + k) and CI_HS_FILE (ONE JSON array, entry i's path slot j at index
# i * np + j: hex, null for no path or a path that names no regular file — a directory, a device, a
# fifo or a socket — and "!" for a present-but-unreadable file, a dangling link or a bad path).
# ONE batched hasher run covers every text and file. Returns 1 when the stream or the hasher failed.
CI_HS_HEAD=""; CI_HS_TEXT="[]"; CI_HS_FILE="[]"
ci_hash_stream() {
  local rec="$1" d="$2" per="$3" np="${4:-1}" r i=0 e=0 k=0 nt=0 nf=0 hx l fl="" tl="" st="" fj=""
  CI_HS_HEAD=""; CI_HS_TEXT="[]"; CI_HS_FILE="[]"
  mkdir -p "$d/t" || return 1
  : > "$d/list"
  { IFS= read -r -d "$CI_RS" CI_HS_HEAD || return 1
    while IFS= read -r -d "$CI_RS" r; do
      i=$((i + 1)); k=$(( (i - 1) % per + 1 ))
      if [ "$k" -le $((per - np)) ]; then
        nt=$((nt + 1)); printf '%s' "$r" > "$d/t/$nt" || return 1
        tl="${tl}$d/t/$nt
"
        continue
      fi
      e=$((e + 1))
      if [ -z "$r" ]; then st="${st}n"
      elif [ "$r" = "!" ]; then st="${st}b"
      elif [ -f "$r" ] && [ -r "$r" ]; then st="${st}f"; nf=$((nf + 1)); fl="${fl}$r
"
      elif [ -e "$r" ] || [ -L "$r" ]; then
        # present but not a readable regular file: a directory, device, fifo or socket names no
        # script (`/dev/null` as an argument); anything else (a dangling link, a mode-000 file) is
        # unreadable.
        if [ -d "$r" ] || [ -c "$r" ] || [ -b "$r" ] || [ -p "$r" ] || [ -S "$r" ]; then st="${st}n"
        else st="${st}b"; fi
      else st="${st}n"; fi
    done
  } < "$rec"
  [ $((i % per)) = 0 ] || return 1
  # The NUL list: every text file, then every hashed path, in order.
  while IFS= read -r l; do [ -n "$l" ] && printf '%s\0' "$l" >> "$d/list"; done <<CI_EOF
$tl
CI_EOF
  while IFS= read -r l; do [ -n "$l" ] && printf '%s\0' "$l" >> "$d/list"; done <<CI_EOF
$fl
CI_EOF
  hx="$(ci_sha256_hexes "$d/list" $((nt + nf)))" || return 1
  i=0; CI_HS_TEXT=""
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    i=$((i + 1))
    if [ "$i" -le "$nt" ]; then CI_HS_TEXT="${CI_HS_TEXT:+$CI_HS_TEXT,}\"$l\""; else fj="${fj}$l
"; fi
  done <<CI_EOF
$hx
CI_EOF
  CI_HS_TEXT="[$CI_HS_TEXT]"
  # Per entry: hex | null | "!" (the file hashes are consumed in order).
  CI_HS_FILE=""; i=0
  while [ "$i" -lt "${#st}" ]; do
    case "${st:$i:1}" in
      f) l="${fj%%
*}"; fj="${fj#*
}"; CI_HS_FILE="${CI_HS_FILE:+$CI_HS_FILE,}\"$l\"" ;;
      b) CI_HS_FILE="${CI_HS_FILE:+$CI_HS_FILE,}\"!\"" ;;
      *) CI_HS_FILE="${CI_HS_FILE:+$CI_HS_FILE,}null" ;;
    esac
    i=$((i + 1))
  done
  CI_HS_FILE="[$CI_HS_FILE]"
  return 0
}
