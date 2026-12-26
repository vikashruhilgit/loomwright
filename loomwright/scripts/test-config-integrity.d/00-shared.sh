# test-config-integrity.d/00-shared.sh — the fixture setup and helpers more than one part of
declare -F new_case >/dev/null && [ -n "${TMP:-}" ] && [ -d "$TMP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh, never standalone (it shares that runner's helpers and counters)" >&2; exit 2; }
# test-config-integrity.sh uses. The runner sources it in every pool group, before the group's own parts, so a
# group never depends on a part of another one. It judges nothing and runs no case. Never run standalone.

FX="$HERE/fixtures/config-integrity"
DOC="$PLUGIN/docs/result-schemas/config-integrity.md"

# sha_hex — a SHA-256 hasher for the test's own recomputation (independent of sources.sh).
sha_hex() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 | cut -d' ' -f1; else sha256sum | cut -d' ' -f1; fi; }
# recompute <dir> — the schema doc's recipe, written out again here (never through the script).
recompute() {
  ( cd "$1" && {
      find . -name .git -prune -o -type f -print | while IFS= read -r f; do
        printf '%s  %s\n' "$(sha_hex < "$f")" "${f#./}"
      done
      find . -name .git -prune -o -type l -print | while IFS= read -r f; do
        printf '%s  %s\n' "$(printf '%s' "$(readlink "$f")" | sha_hex)" "${f#./}"
      done
    } | env LC_ALL=C sort | sha_hex )
}

# The own root: a copy of the scripts the check needs, plus a fixture manifest.
FX_OWN="$TMP/own-root"
mkdir -p "$FX_OWN/scripts" "$FX_OWN/docs" "$FX_OWN/.claude-plugin"
for f in config-integrity.sh run-root.sh guard-backstop.sh resolve-egress-config.sh classify-risk.sh; do cp "$HERE/$f" "$FX_OWN/scripts/$f"; done
cp -R "$HERE/config-integrity.d" "$FX_OWN/scripts/config-integrity.d"
cp "$FLOOR_FILE" "$FX_OWN/docs/cli-floor.json"
printf '{"name":"loomwright","version":"fixture"}\n' > "$FX_OWN/.claude-plugin/plugin.json"
FX_OWNP="$(cd "$FX_OWN" && pwd -P)"

# fx_case — new_case plus the fixture HOME: two installed + enabled plugin roots (P1 fixplug, P2 other),
# a known marketplace (MK), the user settings; P1 gets a symlink, a copy of data.txt, a link out of the
# root and a `.git/` dir.
fx_case() {
  new_case; mark
  P1="$TMP/plugins$N/fixplug"; P2="$TMP/plugins$N/other"; MK="$TMP/mkt$N"; OUTSIDE="$TMP/outside$N"
  mkdir -p "$TMP/plugins$N" "$OUTSIDE" "$H/.claude/plugins"
  cp -R "$FX/plugin-root" "$P1"; cp -R "$FX/plugin-root" "$P2"; cp -R "$FX/marketplace" "$MK"
  cp "$P1/nested/dir/data.txt" "$P1/nested/dir/copy.txt"
  ln -s nested/dir/data.txt "$P1/link"
  printf 'outside\n' > "$OUTSIDE/o.txt"; ln -s "$OUTSIDE" "$P1/ext"
  mkdir -p "$P1/.git"; printf 'ref: refs/heads/main\n' > "$P1/.git/HEAD"
  sed -e "s|@FIXPLUG_ROOT@|$P1|g" -e "s|@OTHER_ROOT@|$P2|g" "$FX/home/dot-claude/plugins/installed_plugins.json" > "$H/.claude/plugins/installed_plugins.json"
  sed -e "s|@MARKETPLACE_ROOT@|$MK|g" "$FX/home/dot-claude/plugins/known_marketplaces.json" > "$H/.claude/plugins/known_marketplaces.json"
  cp "$FX/home/dot-claude/settings.json" "$H/.claude/settings.json"
}
IP() { printf '%s' "$H/.claude/plugins/installed_plugins.json"; }
KM() { printf '%s' "$H/.claude/plugins/known_marketplaces.json"; }
US() { printf '%s' "$H/.claude/settings.json"; }
jedit() { local f="$1"; shift; jq "$@" "$f" > "$TMP/jedit.json" && cp "$TMP/jedit.json" "$f"; } # <file> <jq args...>
fx_approve() { EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"; ci "$FLOOR" approve "$@"; EXTRA_ENV=""; }
fx_check() { ci "$FLOOR" check --session-id "$S" --json; }
item() { printf '%s' "$OUT" | jq -c --arg k "$1" --arg n "$2" 'first(.items[] | select(.kind == $k and .name == $n) | {kind, name, why}) // empty'; }
argv_only_version() { eq "$1 (R2a: the stub claude logged only --version)" "" "$(grep -vx -- '--version' "$ARGV")"; }
AF() { APPROVED; }
# repo_key — the key of $R under `repos`.
repo_key() { (cd "$R" && bash "$HERE/resolve-egress-config.sh" 2>/dev/null | sed -n 's/^REPO_SLUG=//p'); }

# ---- mutations: a copy of the own root with one edit, and the probe that must fail on it ----
REAL_CI="$FX_OWN/scripts/config-integrity.sh"
NL='
'
# mutant <id> <path under scripts/> <old> <new> [<old> <new>]… — a copy of the own-root tree with each
# <old> (first occurrence, in order) replaced by <new> in that one file. Sets MCI (empty on failure).
mutant() {
  local id="$1" rel="$2" d f s; shift 2
  MCI=""; d="$TMP/mut-$id"; rm -rf "$d"; cp -R "$FX_OWN" "$d"; f="$d/scripts/$rel"
  s="$(cat "$f")"
  while [ $# -ge 2 ]; do
    case "$s" in *"$1"*) ;; *) no "R2 mutant $id: anchor not found in $rel — re-anchor this mutation: ${1%%"$NL"*}"; return 1 ;; esac
    s="${s/"$1"/"$2"}"
    case "$s" in *"$2"*) ;; *) no "R2 mutant $id: the replacement did not land in $rel"; return 1 ;; esac
    shift 2
  done
  printf '%s\n' "$s" > "$f"
  MCI="$d/scripts/config-integrity.sh"
}
# mut_kill <label> <probe fn> <verdict on the real parts> — the probe sets PV.
mut_kill() {
  local before="$CI"
  CI="$REAL_CI"; PV=""; "$2"; CI="$before"
  eq "R2 $1: the probe passes on the real parts" "$3" "$PV"
  [ -n "$MCI" ] || return 0
  CI="$MCI"; PV=""; "$2"; CI="$before"
  if [ "$PV" != "$3" ]; then ok "R2 $1: the mutant fails the probe ($PV)"; else no "R2 $1: the mutant SURVIVED (the probe still reads $PV)"; fi
}
