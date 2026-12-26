# config-integrity.d/plugins.sh — the `plugin` and `marketplace` legs of config-integrity.sh, and the
# plugin content hash. Sourced by config-integrity.sh (listed by name there, never globbed); needs
# sources.sh. Defines functions only and runs nothing at source time. The leg contract (what a
# `ci_leg_<leg>_collect` sets) is config-integrity.sh's header §LEGS; the sources it reads are its
# §SURFACE TABLE rows. It reads config files only: it never runs `claude plugin …` or any hook.
#
# Bash 3.2 / BSD-safe: no namerefs, mapfile, associative arrays or GNU-only flags.

# ci_content_hash <dir> — prints the plugin content hash of <dir>, else nothing + 1. The basis (pinned,
# with a fixture tree and its hash, in docs/result-schemas/config-integrity.md §"The plugin content
# hash"): one `<sha256>  <relpath>` line per regular file (the file's bytes) and per symlink (the bytes
# of its target string — never followed), every entry named `.git` and everything under it left out, and
# the host's session markers left out (a regular file `.in_use/<digits>` or
# `.in_use/<digits>.tmp.<hex>` at the root, and nothing else there),
# the lines sorted in C order, each ending in a newline; the hash is the SHA-256 of those lines. One
# `find` per entry type and one batched hasher run per type, never one process per file. Unreadable
# ⇒ 1: a dir find cannot list, a file the hasher cannot read, a link readlink cannot read, a name
# holding a newline or a backslash (the line basis cannot carry it), or no hasher.
ci_content_hash() {
  local dir="$1" tmp out=""
  [ -d "$dir" ] || return 1
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/ci-hash.XXXXXX" 2>/dev/null)" || return 1
  out="$(_ci_content_hash_in "$dir" "$tmp")" || out=""
  rm -rf "$tmp" 2>/dev/null
  [[ "$out" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s' "$out"
}
_ci_content_hash_in() { # <dir> <scratch dir> — runs in the caller's $( ), so its cd is its own
  local dir="$1" tmp="$2" nl n_files n_lines l t i=0 h rel
  nl='
'
  cd "$dir" 2>/dev/null || return 1
  [ -z "$(find . -name .git -prune -o \( -name '*\\*' -o -name "*$nl*" \) -print 2>/dev/null | head -n 1)" ] || return 1
  # `.in_use/<pid>` at the root, and its write-in-progress `<pid>.tmp.<hex>`, is the host's own "a session has
  # this open" marker (both seen in a real plugin cache, 2026-12-26).
  find . -name .git -prune -o -type f ! -regex '\./\.in_use/[0-9][0-9]*' \
    ! -regex '\./\.in_use/[0-9][0-9]*\.tmp\.[0-9a-f][0-9a-f]*' -print0 > "$tmp/files" 2>/dev/null || return 1
  find . -name .git -prune -o -type l -print0 > "$tmp/links" 2>/dev/null || return 1
  ci_sha256_list "$tmp/files" > "$tmp/fh" || return 1
  n_files="$(tr -cd '\000' < "$tmp/files" | wc -c | tr -d ' ')"
  n_lines="$(grep -c '^[0-9a-f]\{64\}  \./' "$tmp/fh" 2>/dev/null)" || n_lines=0
  [ "$n_files" = "$n_lines" ] && [ "$n_lines" = "$(wc -l < "$tmp/fh" | tr -d ' ')" ] || return 1
  sed 's/^\([0-9a-f]\{64\}\)  \.\//\1  /' "$tmp/fh" > "$tmp/lines" || return 1
  # Symlinks: each target string to its own scratch file, then ONE batched hasher run over them.
  mkdir -p "$tmp/l" || return 1
  : > "$tmp/lt"; : > "$tmp/lrel"
  while IFS= read -r -d '' l; do
    t="$(readlink "$l" 2>/dev/null)" || return 1
    i=$((i + 1))
    printf '%s' "$t" > "$tmp/l/$i" || return 1
    printf '%s\0' "$tmp/l/$i" >> "$tmp/lt"
    printf '%s\n' "${l#./}" >> "$tmp/lrel"
  done < "$tmp/links"
  if [ "$i" -gt 0 ]; then
    ci_sha256_list "$tmp/lt" > "$tmp/lh" || return 1
    [ "$(grep -c '^[0-9a-f]\{64\}  ' "$tmp/lh" 2>/dev/null)" = "$i" ] || return 1
    while IFS= read -r h <&3 && IFS= read -r rel <&4; do
      printf '%s  %s\n' "${h%% *}" "$rel" >> "$tmp/lines"
    done 3< "$tmp/lh" 4< "$tmp/lrel"
  fi
  env LC_ALL=C sort "$tmp/lines" | ci_sha256_stdin
}

# ci_plugin_store_file <name> — the user's CLI plugin store file (installed_plugins.json, known_marketplaces.json).
ci_plugin_store_file() { printf '%s' "$HOME/.claude/plugins/$1"; }

# _ci_bad <kind> <name> <why> — one unreadable finding of the running leg (the core turns each into an
# `unreadable` item, once per kind:name across legs).
_ci_bad() { CI_LEG_BAD="${CI_LEG_BAD}$1${CI_TAB}$2${CI_TAB}$3
"; }

# _ci_settings_bad [<jq filter selecting malformed sources>] — reports every unreadable / malformed
# settings file, and every source whose key the filter finds malformed; sets CI_SKIP to those sources
# as a JSON array (the leg skips them). Never call it in $( ): its findings live in CI_LEG_BAD.
CI_SKIP="[]"
_ci_settings_bad() {
  local src why bad
  CI_SKIP="[]"
  while IFS="$CI_TAB" read -r src why; do
    [ -n "$src" ] && _ci_bad source "$src" "$why"
  done <<CI_EOF
$CI_SETTINGS_BAD
CI_EOF
  [ -n "${1:-}" ] || return 0
  bad="$(printf '%s' "$CI_SETTINGS" | jq -r "[.[] | select($1) | .source] | unique | .[]" 2>/dev/null)" || bad=""
  while IFS= read -r src; do [ -n "$src" ] && _ci_bad source "$src" malformed; done <<CI_EOF
$bad
CI_EOF
  CI_SKIP="$(printf '%s' "$CI_SETTINGS" | jq -c "[.[] | select($1) | .source] | unique" 2>/dev/null)" || CI_SKIP="[]"
  [ -n "$CI_SKIP" ] || CI_SKIP="[]"
  return 0
}

# _ci_tokname <record line> — the record's `.name` through the printable-name check.
_ci_tokname() { printf '%s' "$1" | jq -r "$(ci_jq_defs)"' .name | tok' 2>/dev/null; }

# _ci_store_read <file name> <jq shape test> <empty doc> — reads a store file into CI_JSON; absent ⇒
# <empty doc>; unreadable / malformed / failing the shape test ⇒ a `source` finding and <empty doc>.
_ci_store_read() {
  local f rc
  f="$(ci_plugin_store_file "$1")"
  ci_json_obj "$f"; rc=$?
  case "$rc" in
    0) printf '%s' "$CI_JSON" | jq -e "$2" >/dev/null 2>&1 || { _ci_bad source "$1" malformed; CI_JSON="$3"; } ;;
    3) CI_JSON="$3" ;;
    1) _ci_bad source "$1" unreadable; CI_JSON="$3" ;;
    *) _ci_bad source "$1" malformed; CI_JSON="$3" ;;
  esac
}

# ---------------------------------------------------------------------------------------- plugin leg
# Loaded set = every plugin id `enabledPlugins` turns on (the settings scopes merged key by key, the
# highest-precedence source that names an id wins) that installed_plugins.json (v2) records, using the
# most specific install record that applies to this project (local > project > user; a project/local
# record whose projectPath names another project does not apply), PLUS Loomwright's own root
# (CI_HERE/.., the effective plugin root however it was loaded), de-duplicated against an install
# record with the same physical installPath (else named `<manifest name>@plugin-dir`, the manifest
# name falling back to the directory name as the plugin docs say). A plugin enabled at project /
# local scope, or installed at project / local scope, is project-scoped (`repos.<repo-key>.plugins`).
ci_leg_plugins_collect() {
  local root="$1" rootp="" skip inst lines line p pp name h own ownp own_seen=0 rec n="" mrc ppm pplist
  CI_LEG_ITEMS=""; CI_LEG_BAD=""
  [ -n "$root" ] && rootp="$(cd "$root" 2>/dev/null && pwd -P)"
  ci_read_settings "$root"
  _ci_settings_bad '(.doc | has("enabledPlugins")) and ((.doc.enabledPlugins | type) != "object" or ([.doc.enabledPlugins[] | type != "boolean"] | any))'; skip="$CI_SKIP"
  _ci_store_read installed_plugins.json \
    '.version == 2 and (.plugins | type) == "object" and ([.plugins[] | type == "array" and ([.[] | type == "object" and (.installPath | type) == "string" and ((.version // "") | type) == "string" and ((.scope // "user") | type) == "string"] | all)] | all)' \
    '{"version":2,"plugins":{}}'
  inst="$CI_JSON"
  # Each distinct projectPath, resolved to its physical path (a record may name this project through
  # a symlinked path, e.g. /var vs /private/var), so the compare below is physical on both sides.
  ppm="{}"
  pplist="$(printf '%s' "$inst" | jq -r '[.plugins[][] | .projectPath | select(type == "string")] | unique | .[]' 2>/dev/null)"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    pp="$(cd "$line" 2>/dev/null && pwd -P)" || continue
    ppm="$(jq -c -n --argjson m "$ppm" --arg k "$line" --arg v "$pp" '$m + {($k): $v}' 2>/dev/null)" || ppm="{}"
  done <<CI_EOF
$pplist
CI_EOF
  lines="$(jq -n -c --argjson s "$CI_SETTINGS" --argjson skip "$skip" --argjson inst "$inst" \
      --arg root "$root" --arg rootp "$rootp" --argjson ppm "$ppm" '
    ($s | map(select(.source as $x | ($skip | any(. == $x)) | not))) as $ok
    | (reduce $ok[] as $x ({}; . + (($x.doc.enabledPlugins // {}) | with_entries(.value = {on: .value, src: $x.source}))))
    | to_entries[] | select(.value.on == true) | .key as $k | .value.src as $src
    | [($inst.plugins[$k] // [])[]
        | select((.scope // "user") == "user" or .projectPath == null or .projectPath == $root
                 or ($ppm[.projectPath | tostring] // .projectPath) == $rootp)
        | . + {rank: ({"local": 3, "project": 2, "user": 1}[.scope // "user"] // 0)}]
    | sort_by(.rank) | last
    | select(. != null)
    | {name: $k, install_path: .installPath, version: (.version // null), installed_scope: (.scope // "user"),
       scope: (if ($src == "claude_project_settings" or $src == "claude_local_settings"
                   or (.scope // "user") == "project" or (.scope // "user") == "local") then "repo" else "global" end)}' 2>/dev/null)" \
    || { _ci_bad source installed_plugins.json malformed; lines=""; }
  ownp="$(cd "$CI_HERE/.." 2>/dev/null && pwd -P)" || ownp=""
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    name="$(_ci_tokname "$line")"
    p="$(printf '%s' "$line" | jq -r '.install_path' 2>/dev/null)" || p=""
    pp="$( [ -n "$p" ] && cd "$p" 2>/dev/null && pwd -P)" || pp=""
    if [ -z "$pp" ]; then _ci_bad plugin "${name:-<unprintable-name>}" unreadable; continue; fi
    own=false
    if [ -n "$ownp" ] && [ "$pp" = "$ownp" ]; then own=true; own_seen=1; fi
    if ! h="$(ci_content_hash "$pp")"; then _ci_bad plugin "${name:-<unprintable-name>}" unreadable; continue; fi
    rec="$(printf '%s' "$line" | jq -c --arg h "$h" --argjson own "$own" '
      {name, scope, cmp: ["content_hash", "version"], hash_key: "content_hash",
       record: ({version, source: "installed_plugins", installed_scope, install_path, content_hash: $h}
                + (if $own then {own: true} else {} end))}' 2>/dev/null)" || rec=""
    [ -n "$rec" ] && CI_LEG_ITEMS="${CI_LEG_ITEMS:+$CI_LEG_ITEMS,}$rec"
  done <<CI_EOF
$lines
CI_EOF
  [ "$own_seen" = 1 ] && return 0
  # Loomwright's own root, loaded outside the store (a --plugin-dir, or a copied root).
  if [ -z "$ownp" ]; then _ci_bad plugin own_root unreadable; return 0; fi
  ci_json_obj "$ownp/.claude-plugin/plugin.json"; mrc=$?
  case "$mrc" in
    0|3) n="$(printf '%s' "$CI_JSON" | jq -r 'if (.name | type) == "string" then .name else empty end' 2>/dev/null)" ;;
    *) _ci_bad plugin own_root unreadable; return 0 ;;
  esac
  [ -n "$n" ] || n="${ownp##*/}"
  if ! h="$(ci_content_hash "$ownp")"; then _ci_bad plugin "$(ci_name_tok "$n@plugin-dir")" unreadable; return 0; fi
  rec="$(jq -n -c --arg n "$n@plugin-dir" --arg p "$ownp" --arg h "$h" --argjson m "$CI_JSON" '
    {name: $n, scope: "global", cmp: ["content_hash", "version"], hash_key: "content_hash",
     record: {version: (if ($m.version | type) == "string" then $m.version else null end), source: "plugin_dir",
              install_path: $p, content_hash: $h, own: true}}' 2>/dev/null)" || rec=""
  [ -n "$rec" ] && CI_LEG_ITEMS="${CI_LEG_ITEMS:+$CI_LEG_ITEMS,}$rec"
  return 0
}

# ----------------------------------------------------------------------------------- marketplace leg
# Every entry of known_marketplaces.json (user scope; `manifest_sha256` = the SHA-256 of
# `<installLocation>/.claude-plugin/marketplace.json`) and of `extraKnownMarketplaces` in every settings
# scope (a declared marketplace not fetched yet records `manifest_sha256: null`). The identity is
# `source` alone: the manifest is a catalogue the host refreshes by itself and nothing in it runs (an
# installed plugin is judged by its own bytes), so its hash is recorded for the owner and never compared.
# `source` is `<source.source>:<repo | url | path | package>`. A marketplace
# declared only in project / local settings is project-scoped (`repos.<repo-key>.marketplaces`).
ci_leg_marketplaces_collect() {
  local root="$1" skip known lines line name loc h rec
  CI_LEG_ITEMS=""; CI_LEG_BAD=""
  ci_read_settings "$root"
  _ci_settings_bad '(.doc | has("extraKnownMarketplaces")) and ((.doc.extraKnownMarketplaces | type) != "object" or ([.doc.extraKnownMarketplaces[] | type != "object" or ((.source | type) != "object")] | any))'; skip="$CI_SKIP"
  _ci_store_read known_marketplaces.json \
    '[.[] | type == "object" and (.installLocation | type) == "string" and (.source | type) == "object"] | all' '{}'
  known="$CI_JSON"
  lines="$(jq -n -c --argjson s "$CI_SETTINGS" --argjson skip "$skip" --argjson known "$known" '
    def srcstr: ((.source // "?") | tostring) + ":" + ((.repo // .url // .path // .package // "?") | tostring);
    ($s | map(select(.source as $x | ($skip | any(. == $x)) | not))) as $ok
    | ([$known | to_entries[] | {name: .key, scope: "global", source: (.value.source | srcstr), install_location: .value.installLocation}]) as $k
    | ([$ok[] | .source as $src | (.doc.extraKnownMarketplaces // {}) | to_entries[]
        | {name: .key, source: (.value.source | srcstr),
           scope: (if $src == "claude_project_settings" or $src == "claude_local_settings" then "repo" else "global" end)}]
       | group_by(.name) | map(if any(.scope == "global") then (map(select(.scope == "global")) | last) else last end)) as $x
    | $k[], ($x[] | select(.name as $n | $k | any(.name == $n) | not) | . + {install_location: null})' 2>/dev/null)" \
    || { _ci_bad source known_marketplaces.json malformed; lines=""; }
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    name="$(_ci_tokname "$line")"
    h=""
    if [ "$(printf '%s' "$line" | jq -r '.install_location != null' 2>/dev/null)" = true ]; then
      loc="$(printf '%s' "$line" | jq -r '.install_location' 2>/dev/null)" || loc=""
      if [ -z "$loc" ] || [ ! -d "$loc" ] || ! h="$(ci_sha256_file "$loc/.claude-plugin/marketplace.json")"; then
        _ci_bad marketplace "${name:-<unprintable-name>}" unreadable; continue
      fi
    fi
    rec="$(printf '%s' "$line" | jq -c --arg h "$h" '
      {name, scope, cmp: ["source"], hash_key: "manifest_sha256",
       record: {source, install_location, manifest_sha256: (if $h == "" then null else $h end)}}' 2>/dev/null)" || rec=""
    [ -n "$rec" ] && CI_LEG_ITEMS="${CI_LEG_ITEMS:+$CI_LEG_ITEMS,}$rec"
  done <<CI_EOF
$lines
CI_EOF
  return 0
}
