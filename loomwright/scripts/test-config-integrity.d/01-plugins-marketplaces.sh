# test-config-integrity.d/01-plugins-marketplaces.sh — the `plugin` and `marketplace` legs of
declare -F new_case >/dev/null && [ -n "${TMP:-}" ] && [ -d "$TMP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh, never standalone (it shares that runner's helpers and counters)" >&2; exit 2; }
# config-integrity.sh (config-integrity.d/plugins.sh), the leg framework, the approve sections and the
# plugin content hash. Sourced by test-config-integrity.sh after its own legs; shares its helpers
# (new_case, mark, ci, jf, ok/no/eq/has/hasnt) and counters. Never run standalone.
#
# Own root: the check runs from a COPY of the scripts under $FX_OWN (with a fixture plugin.json), so
# Loomwright's own plugin root is a small tree this part controls. The fixture HOME, plugin roots and
# marketplace are copied from fixtures/config-integrity/ per case (`dot-` names become dotted paths;
# the symlink and the `.git/` dir are made here, since git cannot commit a nested `.git/`).
#
# Covers (acceptance ids of the 08b brief):
#   H1 (plugin / marketplace half)  approve records one plugin item per loaded root (content_hash = the
#        schema doc's recomputation) and the marketplaces; the next check is match, argv only --version
#   H2 (plugin half)  a new plugin in installed_plugins.json + enabledPlugins ⇒ drift unlisted, exit 1
#   H3  a nested byte ⇒ changed with both hashes; `.git/` changed ⇒ match; a symlink retargeted (same
#       content behind it) ⇒ drift; a symlink into a changed outside dir ⇒ match (never followed)
#   H5  a new known_marketplaces.json entry or extraKnownMarketplaces entry ⇒ marketplace unlisted
#   H6 (plugin half)  one byte of the plugin's scripts/h.sh ⇒ plugin changed
#   E2  an approved non-Loomwright plugin removed ⇒ advisory `missing`, exit 0; Loomwright's own root
#       (approved by its store id) gone from the loaded set ⇒ drift {plugin, <id>, missing}, exit 1
#   R1  malformed installed_plugins.json / known_marketplaces.json / settings.json / managed settings, a
#       wrong-shaped key, an unreadable plugin file, a missing installLocation ⇒ unreadable, exit 1;
#       approve refuses and writes nothing
#   R2  (a) argv only --version across the part; (b) symlinks are never followed (H3); (f) an unreadable
#       source is never treated as absent (R1)
#   D1  ci_content_hash and the doc's recipe both equal the doc's fixture-tree hash (also under a UTF-8
#       collation when the host has one)
#   plus: the pre-08b approved file fails closed, project-scoped marketplaces live in repos.<key>,
#       an unprintable plugin id prints a placeholder, a missing part reads unreadable, approve's plan lines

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
CI_BEFORE_PART="$CI"; CI="$FX_OWN/scripts/config-integrity.sh"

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

echo "== 08b D1: the content-hash basis equals the schema doc's fixture-tree hash"
HB="$TMP/hash-basis"; cp -R "$FX/hash-basis" "$HB"; ln -s a.txt "$HB/link"; mkdir -p "$HB/.git"; printf 'ref\n' > "$HB/.git/HEAD"
DOC_HASH="$(sed -n 's/^Fixture-tree content_hash: `\([0-9a-f]\{64\}\)`$/\1/p' "$DOC")"
[ -n "$DOC_HASH" ] && ok "D1 the schema doc states the fixture-tree content_hash" || no "D1 no 'Fixture-tree content_hash:' line in $DOC"
FN_HASH="$(CI_TAB="$(printf '\t')"; . "$HERE/config-integrity.d/sources.sh"; . "$HERE/config-integrity.d/plugins.sh"; ci_content_hash "$HB")"
eq "D1 ci_content_hash = the doc's hash" "$DOC_HASH" "$FN_HASH"
eq "D1 the doc's recipe recomputed here = the doc's hash" "$DOC_HASH" "$(recompute "$HB")"
UTF8="$(locale -a 2>/dev/null | grep -iE -m1 '^en_US\.(UTF-8|utf8)$')"
if [ -n "$UTF8" ]; then
  eq "D1 ci_content_hash under LC_ALL=$UTF8 is unchanged (the sort is C order)" "$DOC_HASH" \
    "$(env LC_ALL="$UTF8" bash -c 'CI_TAB="$(printf "\t")"; . "$1/sources.sh"; . "$1/plugins.sh"; ci_content_hash "$2"' _ "$HERE/config-integrity.d" "$HB")"
else
  ok "D1 no en_US UTF-8 locale on this host: the C-order case is covered by the doc hash alone"
fi
printf 'ref2\n' > "$HB/.git/HEAD"; mkdir -p "$HB/sub/.git"; printf 'x\n' > "$HB/sub/.git/config"
eq "D1 entries named .git at any depth are left out" "$DOC_HASH" "$(CI_TAB="$(printf '\t')"; . "$HERE/config-integrity.d/sources.sh"; . "$HERE/config-integrity.d/plugins.sh"; ci_content_hash "$HB")"

echo "== 08b H1: approve records the plugin and marketplace legs; the next check is match"
fx_case
fx_approve
eq "H1 dry run exit 0" 0 "$RC"
has "H1 dry run names the new plugin" "$OUT" "approve: new plugin:fixplug@fixmkt"
has "H1 dry run names the new marketplace" "$OUT" "approve: new marketplace:fixmkt"
has "H1 dry run names Loomwright's own root" "$OUT" "approve: new plugin:loomwright@plugin-dir"
[ ! -e "$(AF)" ] && ok "H1 dry run wrote nothing" || no "H1 dry run wrote the approved file"
fx_approve --confirm
eq "H1 --confirm exit 0" 0 "$RC"
eq "H1 approved plugin ids (enabled AND installed; own root added)" '["fixplug@fixmkt","loomwright@plugin-dir","other@fixmkt"]' "$(jq -c '.plugins | keys' "$(AF)")"
eq "H1 fixplug content_hash = the doc recipe's recomputation" "$(recompute "$P1")" "$(jq -r '.plugins["fixplug@fixmkt"].content_hash' "$(AF)")"
eq "H1 own root content_hash = the recomputation" "$(recompute "$FX_OWN")" "$(jq -r '.plugins["loomwright@plugin-dir"].content_hash' "$(AF)")"
eq "H1 the own root is recorded own: true, the others not" '[true,null,null]' "$(jq -c '[.plugins["loomwright@plugin-dir"].own, .plugins["fixplug@fixmkt"].own, .plugins["other@fixmkt"].own]' "$(AF)")"
eq "H1 the plugin record" "{\"version\":\"1.0.0\",\"source\":\"installed_plugins\",\"installed_scope\":\"user\",\"install_path\":\"$P1\"}" \
  "$(jq -c '.plugins["fixplug@fixmkt"] | del(.content_hash)' "$(AF)")"
eq "H1 the marketplace record" "{\"source\":\"github:example/fixmkt\",\"install_location\":\"$MK\",\"manifest_sha256\":\"$(sha_hex < "$MK/.claude-plugin/marketplace.json")\"}" \
  "$(jq -c '.marketplaces.fixmkt' "$(AF)")"
fx_check
eq "H1 check after approve: match" match "$(jf .status)"
eq "H1 check exit 0" 0 "$RC"
eq "H1 legs.plugins ok" ok "$(jf .legs.plugins.status)"
eq "H1 legs.marketplaces ok" ok "$(jf .legs.marketplaces.status)"
eq "H1 hosts is {}" '{}' "$(printf '%s' "$OUT" | jq -c .hosts)"
eq "H1 no advisory" 0 "$(jf '.advisory | length')"
has "H1 the log line carries the new legs" "$(tail -n1 "$R/.supervisor/logs/$S.jsonl")" '"plugins":{"status":"ok"}'
hasnt "H1 the log carries no install path" "$(cat "$R/.supervisor/logs/$S.jsonl")" "$P1"
hasnt "H1 the output carries no install path" "$OUT" "$TMP"
ci "$FLOOR" check --session-id "$S"
has "H1 text form: one line per new leg" "$OUT" "plugins: status=ok"
has "H1 text form: marketplaces line" "$OUT" "marketplaces: status=ok"
fx_approve --confirm
has "H1 re-approve with nothing new writes nothing" "$OUT" "nothing changed; nothing written"
argv_only_version "H1"

echo "== 08b H2 (plugin half): a new plugin installed and enabled ⇒ unlisted"
jedit "$(IP)" --arg p "$P2" '.plugins["vendor@vendormkt"] = [{scope: "user", installPath: $p, version: "9.9.9", gitCommitSha: "x", installedAt: "x", lastUpdated: "x"}]'
fx_check
eq "H2 installed but not enabled: still match" match "$(jf .status)"
jedit "$(US)" '.enabledPlugins["vendor@vendormkt"] = true'
fx_check
eq "H2 installed + enabled: drift" drift "$(jf .status)"
eq "H2 exit 1" 1 "$RC"
eq "H2 the plugin item is unlisted" '{"kind":"plugin","name":"vendor@vendormkt","why":"unlisted"}' "$(item plugin vendor@vendormkt)"
eq "H2 legs.plugins drift" drift "$(jf .legs.plugins.status)"
has "H2 the message names the item" "$(jf .message)" "plugin:vendor@vendormkt unlisted"
has "H2 the log names the item" "$(tail -n1 "$R/.supervisor/logs/$S.jsonl")" '"name":"vendor@vendormkt","why":"unlisted"'
argv_only_version "H2"

echo "== 08b H3: nested byte, .git/, symlinks"
fx_case; fx_approve --confirm
H0="$(jq -r '.plugins["fixplug@fixmkt"].content_hash' "$(AF)")"
printf 'X' >> "$P1/nested/dir/data.txt"
fx_check
eq "H3 one nested byte: drift" drift "$(jf .status)"
eq "H3 the plugin is changed" '{"kind":"plugin","name":"fixplug@fixmkt","why":"changed"}' "$(item plugin fixplug@fixmkt)"
eq "H3 changed carries the approved hash" "$H0" "$(jf '.items[0].approved_hash')"
eq "H3 changed carries the actual hash" "$(recompute "$P1")" "$(jf '.items[0].actual_hash')"
cp "$P1/nested/dir/copy.txt" "$P1/nested/dir/data.txt"
fx_check; eq "H3 the byte reverted: match" match "$(jf .status)"
printf 'ref: refs/heads/other\n' > "$P1/.git/HEAD"; printf 'obj\n' > "$P1/.git/new-object"
fx_check; eq "H3 the plugin's .git/ changed: match" match "$(jf .status)"
printf 'changed outside\n' > "$OUTSIDE/o.txt"; printf 'new\n' > "$OUTSIDE/n.txt"
fx_check; eq "H3 R2b a symlink to a dir outside the root is never followed: match" match "$(jf .status)"
rm -f "$P1/link"; ln -s nested/dir/copy.txt "$P1/link"
cmp -s "$P1/nested/dir/data.txt" "$P1/nested/dir/copy.txt" && ok "H3 fixture: the new link target has the same bytes" || no "H3 fixture: targets differ"
fx_check
eq "H3 R2b a symlink retargeted (same content behind it): drift" drift "$(jf .status)"
eq "H3 the retargeted link reads changed" changed "$(printf '%s' "$OUT" | jq -r '.items[] | select(.name == "fixplug@fixmkt") | .why')"
argv_only_version "H3"

echo "== 08b H5: a new marketplace ⇒ unlisted"
fx_case; fx_approve --confirm
MK2="$TMP/mkt2-$N"; cp -R "$FX/marketplace" "$MK2"
jedit "$(KM)" --arg l "$MK2" '.newmkt = {source: {source: "git", url: "https://example.invalid/newmkt.git"}, installLocation: $l, lastUpdated: "x"}'
fx_check
eq "H5 a new known_marketplaces.json entry: drift" drift "$(jf .status)"
eq "H5 the marketplace is unlisted" '{"kind":"marketplace","name":"newmkt","why":"unlisted"}' "$(item marketplace newmkt)"
eq "H5 legs.marketplaces drift" drift "$(jf .legs.marketplaces.status)"
fx_case; fx_approve --confirm
jedit "$(US)" '.extraKnownMarketplaces.extramkt = {source: {source: "github", repo: "example/extramkt"}}'
fx_check
eq "H5 a new extraKnownMarketplaces entry: drift" drift "$(jf .status)"
eq "H5 that marketplace is unlisted" '{"kind":"marketplace","name":"extramkt","why":"unlisted"}' "$(item marketplace extramkt)"
fx_approve --confirm
eq "H5 a declared, unfetched marketplace records manifest_sha256 null" null "$(jq -r '.marketplaces.extramkt.manifest_sha256' "$(AF)")"
fx_check; eq "H5 after re-approve: match" match "$(jf .status)"
printf ' ' >> "$MK/.claude-plugin/marketplace.json"
fx_check
eq "H5 the marketplace manifest changed: changed" '{"kind":"marketplace","name":"fixmkt","why":"changed"}' "$(item marketplace fixmkt)"
argv_only_version "H5"

echo "== 08b H6 (plugin half): one byte of the plugin's hook script ⇒ the plugin is changed"
fx_case; fx_approve --confirm
printf '# one more byte\n' >> "$P2/scripts/h.sh"
fx_check
eq "H6 drift" drift "$(jf .status)"
eq "H6 the plugin carrying the hook is changed" '{"kind":"plugin","name":"other@fixmkt","why":"changed"}' "$(item plugin other@fixmkt)"
eq "H6 hooks/hooks.json itself unchanged (the content hash caught it)" "$(cat "$FX/plugin-root/hooks/hooks.json")" "$(cat "$P2/hooks/hooks.json")"

echo "== 08b E2: missing — advisory for others, a refusal for Loomwright's own root"
fx_case; fx_approve --confirm
jedit "$(IP)" 'del(.plugins["other@fixmkt"])'
fx_check
eq "E2 an approved non-Loomwright plugin removed: match" match "$(jf .status)"
eq "E2 exit 0" 0 "$RC"
eq "E2 no item" 0 "$(jf '.items | length')"
has "E2 one advisory line names it missing" "$(jf '.advisory | join(" ")')" "plugin:other@fixmkt is no longer loaded (missing)"
fx_approve
has "E2 approve's plan keeps a global item this project does not load" "$OUT" "approve: kept plugin:other@fixmkt"
hasnt "E2 ...and never names it removed" "$OUT" "approve: removed plugin:other@fixmkt"
echo "== 08b approve merges the global sections: approving in repo B keeps what repo A loads"
fx_case; fx_approve --confirm
fx_check; eq "merge control: repo A match" match "$(jf .status)"
R_A="$R"; R="$TMP/repoB$N"; mkdir -p "$R/.supervisor/logs" "$R/.claude"; git -C "$R" init -q
MD="$(git -C "$R" rev-parse --path-format=absolute --git-common-dir)/loomwright/hooks-live"; mark
printf '{"enabledPlugins":{"other@fixmkt":false}}\n' > "$R/.claude/settings.json"
fx_approve --confirm
eq "merge: approve in repo B (other@fixmkt disabled there) exit 0" 0 "$RC"
has "merge: repo B's plan keeps other@fixmkt" "$OUT" "approve: kept plugin:other@fixmkt"
eq "merge: the global plugins section still holds other@fixmkt" true "$(jq '.plugins | has("other@fixmkt")' "$(AF)")"
fx_check; eq "merge: repo B check: match" match "$(jf .status)"
R="$R_A"
fx_check
eq "merge: back in repo A: still match (nothing A loads was dropped)" match "$(jf .status)"
eq "merge: ...other@fixmkt is not unlisted in repo A" "" "$(item plugin other@fixmkt)"
# Loomwright's own root approved by its store id (de-duplicated against the install record), then gone.
fx_case
jedit "$(IP)" --arg p "$FX_OWN" '.plugins["loomwright@fixmkt"] = [{scope: "user", installPath: $p, version: "fixture"}]'
jedit "$(US)" '.enabledPlugins["loomwright@fixmkt"] = true'
fx_approve --confirm
eq "E2 the own root de-duplicates against its install record" '["fixplug@fixmkt","loomwright@fixmkt","other@fixmkt"]' "$(jq -c '.plugins | keys' "$(AF)")"
eq "E2 the store id carries own: true" true "$(jq -r '.plugins["loomwright@fixmkt"].own' "$(AF)")"
fx_check; eq "E2 control: match" match "$(jf .status)"
jedit "$(US)" '.enabledPlugins["loomwright@fixmkt"] = false'
fx_check
eq "E2 Loomwright's own root gone from the loaded set: drift" drift "$(jf .status)"
eq "E2 exit 1" 1 "$RC"
eq "E2 the own root's approved id is a missing ITEM (a refusal, not an advisory)" '{"kind":"plugin","name":"loomwright@fixmkt","why":"missing"}' "$(item plugin loomwright@fixmkt)"
hasnt "E2 ...and not an advisory line" "$(jf '.advisory | join(" ")')" "plugin:loomwright@fixmkt is no longer loaded"

echo "== 08b R1: an unreadable source is unreadable, exit 1 — never match or absent (R2f)"
r1() { # <label> <kind> <name> <why>
  eq "R1 $1: unreadable" unreadable "$(jf .status)"
  eq "R1 $1: exit 1" 1 "$RC"
  eq "R1 $1: the item" "{\"kind\":\"$2\",\"name\":\"$3\",\"why\":\"$4\"}" "$(item "$2" "$3")"
}
r1_approve() { # <label> — approve refuses and leaves the file byte-unchanged
  cp "$(AF)" "$TMP/r1.before"; fx_approve --confirm
  eq "R1 $1: approve exit 1" 1 "$RC"
  has "R1 $1: approve says nothing written" "$ERR" "nothing written"
  cmp -s "$TMP/r1.before" "$(AF)" && ok "R1 $1: approve left the file byte-unchanged" || no "R1 $1: approve changed the file"
}
fx_case; fx_approve --confirm
cp "$(IP)" "$TMP/ip.good"
printf '{"version":2,"plugins":' > "$(IP)"
fx_check; r1 "malformed installed_plugins.json" source installed_plugins.json malformed
eq "R1 malformed installed_plugins.json: legs.plugins unreadable" unreadable "$(jf .legs.plugins.status)"
r1_approve "malformed installed_plugins.json"
jq '.version = 1' "$TMP/ip.good" > "$(IP)"
fx_check; r1 "installed_plugins.json of an unknown version" source installed_plugins.json malformed
jq '.plugins["fixplug@fixmkt"] = {installPath: "x"}' "$TMP/ip.good" > "$(IP)"
fx_check; r1 "an install record that is not an array" source installed_plugins.json malformed
cp "$TMP/ip.good" "$(IP)"
rm -f "$(IP)"; ln -s "$TMP/nowhere.json" "$(IP)"
fx_check; r1 "a dangling installed_plugins.json symlink" source installed_plugins.json unreadable
rm -f "$(IP)"; cp "$TMP/ip.good" "$(IP)"
fx_check; eq "R1 control: restored ⇒ match" match "$(jf .status)"
cp "$(KM)" "$TMP/km.good"; printf 'not json\n' > "$(KM)"
fx_check; r1 "malformed known_marketplaces.json" source known_marketplaces.json malformed
eq "R1 malformed known_marketplaces.json: legs.marketplaces unreadable" unreadable "$(jf .legs.marketplaces.status)"
r1_approve "malformed known_marketplaces.json"
jq --arg l "$TMP/no-such-marketplace" '.fixmkt.installLocation = $l' "$TMP/km.good" > "$(KM)"
fx_check; r1 "a marketplace installLocation that does not exist" marketplace fixmkt unreadable
cp "$TMP/km.good" "$(KM)"
cp "$(US)" "$TMP/us.good"; printf '{"enabledPlugins":{}}\n{"x":1}\n' > "$(US)"
fx_check; r1 "a two-document settings.json" source claude_user_settings malformed
eq "R1 a bad settings file makes both legs that read it unreadable" "unreadable unreadable" "$(jf '"\(.legs.plugins.status) \(.legs.marketplaces.status)"')"
eq "R1 ...and is ONE item, not one per leg" 1 "$(printf '%s' "$OUT" | jq '[.items[] | select(.kind == "source" and .name == "claude_user_settings")] | length')"
jq '.enabledPlugins = ["fixplug@fixmkt"]' "$TMP/us.good" > "$(US)"
fx_check; r1 "enabledPlugins not an object" source claude_user_settings malformed
jq '.enabledPlugins["fixplug@fixmkt"] = "yes"' "$TMP/us.good" > "$(US)"
fx_check; r1 "an enabledPlugins value not a boolean" source claude_user_settings malformed
jq '.extraKnownMarketplaces.fixmkt = "github"' "$TMP/us.good" > "$(US)"
fx_check; r1 "an extraKnownMarketplaces entry not an object" source claude_user_settings malformed
cp "$TMP/us.good" "$(US)"
mkdir -p "$R/.claude"; printf '{' > "$R/.claude/settings.local.json"
fx_check; r1 "a malformed project-local settings file" source claude_local_settings malformed
rm -f "$R/.claude/settings.local.json"
MGD="$TMP/managed$N"; mkdir -p "$MGD"; printf '[1]\n' > "$MGD/managed-settings.json"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_MANAGED_DIR_SEAM=$MGD"; fx_check; EXTRA_ENV=""
r1 "a managed-settings.json that is not an object" source claude_managed_settings malformed
printf '{"enabledPlugins":{"other@fixmkt":false}}\n' > "$MGD/managed-settings.json"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_MANAGED_DIR_SEAM=$MGD"; fx_check; EXTRA_ENV=""
eq "R1 control: a managed false (highest precedence) unloads the plugin ⇒ match + missing advisory" "match" "$(jf .status)"
has "R1 control: the managed-blocked plugin is the missing advisory" "$(jf '.advisory | join(" ")')" "plugin:other@fixmkt"
mkdir -p "$MGD/managed-settings.d"; printf '{"enabledPlugins":{"other@fixmkt":true}}\n' > "$MGD/managed-settings.d/10-a.json"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_MANAGED_DIR_SEAM=$MGD"; fx_check; EXTRA_ENV=""
eq "R1 control: a managed-settings.d drop-in merges after managed-settings.json" 0 "$(jf '.advisory | length')"
fx_check; eq "R1 control: without the seam no managed file is read" match "$(jf .status)"
if chmod 000 "$P1/nested/dir/data.txt" 2>/dev/null && ! [ -r "$P1/nested/dir/data.txt" ]; then
  fx_check; r1 "an unreadable plugin file" plugin fixplug@fixmkt unreadable
  chmod 644 "$P1/nested/dir/data.txt"
else
  chmod 644 "$P1/nested/dir/data.txt" 2>/dev/null; ok "R1 an unreadable plugin file: skipped (this user reads mode-000 files)"
fi
rm -rf "$P2"
fx_check; r1 "an install path that no longer exists" plugin other@fixmkt unreadable
# opt-in: with no approved file the legs read nothing, so a broken store is not checked (status absent)
rm -f "$(AF)"; printf 'garbage' > "$(IP)"
fx_check
eq "R1 no approved file: the legs are not_checked" "not_checked not_checked" "$(jf '"\(.legs.plugins.status) \(.legs.marketplaces.status)"')"
eq "R1 no approved file: status absent (the legs are opt-in)" absent "$(jf .status)"
fx_approve
eq "R1 approve (even a dry run) refuses on an unreadable source" 1 "$RC"
has "R1 approve names the source" "$ERR" "source:installed_plugins.json is malformed"
[ ! -e "$(AF)" ] && ok "R1 approve wrote nothing" || no "R1 approve wrote the approved file"
argv_only_version "R1"

echo "== 08b: the approved file's leg sections"
fx_case; fx_approve --confirm
cp "$(AF)" "$TMP/af.good"
jq '.plugins = []' "$TMP/af.good" > "$(AF)"
fx_check; eq "a plugins section that is not an object: unreadable (malformed)" malformed "$(jf '.items[0].why')"
jq '.plugins["fixplug@fixmkt"] = "x"' "$TMP/af.good" > "$(AF)"
fx_check; eq "a plugin record that is not an object: malformed" malformed "$(jf '.items[0].why')"
jq '.repos = {"k": {"marketplaces": 1}}' "$TMP/af.good" > "$(AF)"
fx_check; eq "a repos.<key> section that is not an object: malformed" malformed "$(jf '.items[0].why')"
jq '{schema_version, approved_at, cli, repos}' "$TMP/af.good" > "$(AF)"
fx_check
eq "a pre-08b approved file (cli only) fails closed: drift" drift "$(jf .status)"
eq "...every loaded plugin is unlisted" '["fixplug@fixmkt","loomwright@plugin-dir","other@fixmkt"]' "$(printf '%s' "$OUT" | jq -c '[.items[] | select(.kind == "plugin" and .why == "unlisted") | .name] | sort')"
eq "...and the marketplace" '{"kind":"marketplace","name":"fixmkt","why":"unlisted"}' "$(item marketplace fixmkt)"
jq '. + {future_section: {kept: true}}' "$TMP/af.good" > "$(AF)"
printf 'Y' >> "$P1/nested/dir/data.txt"
fx_approve --confirm
eq "approve keeps a section it does not know" true "$(jq -r .future_section.kept "$(AF)")"
eq "approve records the changed hash" "$(recompute "$P1")" "$(jq -r '.plugins["fixplug@fixmkt"].content_hash' "$(AF)")"

echo "== 08b: project-scoped marketplaces live in repos.<repo-key>"
fx_case
mkdir -p "$R/.claude"; cp "$FX/repo/dot-claude/settings.json" "$R/.claude/settings.json"
fx_approve --confirm
KEY="$(cd "$R" && bash "$HERE/resolve-egress-config.sh" 2>/dev/null | sed -n 's/^REPO_SLUG=//p')"
eq "a marketplace declared only in project settings is recorded under repos.<key>" "github:example/projmkt" "$(jq -r --arg k "$KEY" '.repos[$k].marketplaces.projmkt.source' "$(AF)")"
eq "...and not globally" null "$(jq -r '.marketplaces.projmkt' "$(AF)")"
fx_check; eq "in that repo: match" match "$(jf .status)"
jedit "$(IP)" --arg p "$P2" --arg r "$TMP/some-other-project" '.plugins["projonly@fixmkt"] = [{scope: "user", installPath: $p, version: "1"}]
  | .plugins["elsewhere@fixmkt"] = [{scope: "project", projectPath: $r, installPath: $p, version: "1"}]'
jedit "$R/.claude/settings.json" '.enabledPlugins = {"projonly@fixmkt": true, "elsewhere@fixmkt": true}'
fx_approve --confirm
eq "a plugin enabled only in project settings is recorded under repos.<key>" '"1"' "$(jq -c --arg k "$KEY" '.repos[$k].plugins["projonly@fixmkt"].version' "$(AF)")"
eq "...and not globally" null "$(jq -r '.plugins["projonly@fixmkt"]' "$(AF)")"
eq "a project-scope install whose projectPath names another project is not loaded" null "$(jq -r --arg k "$KEY" '.repos[$k].plugins["elsewhere@fixmkt"] // .plugins["elsewhere@fixmkt"]' "$(AF)")"
fx_check; eq "after approving the project-scoped plugin: match" match "$(jf .status)"
jedit "$(IP)" --arg r "$R" '.plugins["elsewhere@fixmkt"][0].projectPath = $r'
fx_check
eq "the same install record naming THIS project: loaded, unlisted" '{"kind":"plugin","name":"elsewhere@fixmkt","why":"unlisted"}' "$(item plugin elsewhere@fixmkt)"
R_A="$R"; R="$TMP/repoB$N"; mkdir -p "$R/.supervisor/logs" "$R/.claude"; git -C "$R" init -q
cp "$FX/repo/dot-claude/settings.json" "$R/.claude/settings.json"; MD="$(git -C "$R" rev-parse --path-format=absolute --git-common-dir)/loomwright/hooks-live"; mark
fx_check
eq "the same project settings in another repo: unlisted there" '{"kind":"marketplace","name":"projmkt","why":"unlisted"}' "$(item marketplace projmkt)"
R="$R_A"

echo "== 08b: names, parts, the plan"
fx_case; fx_approve --confirm
jedit "$(IP)" --arg p "$P2" '.plugins["bad name;$(x)@fixmkt"] = [{scope: "user", installPath: $p, version: "1"}]'
jedit "$(US)" '.enabledPlugins["bad name;$(x)@fixmkt"] = true'
fx_check
eq "an unprintable plugin id: a placeholder item" '{"kind":"plugin","name":"<unprintable-name>","why":"unlisted"}' "$(item plugin '<unprintable-name>')"
hasnt "...whose text never reaches the output" "$OUT" 'bad name'
hasnt "...or the log" "$(cat "$R/.supervisor/logs/$S.jsonl")" 'bad name'
fx_approve
has "...nor approve's plan" "$OUT" "approve: new plugin:<unprintable-name>"
hasnt "...nor approve's plan text" "$OUT" 'bad name'
rm -f "$FX_OWN/scripts/config-integrity.d/plugins.sh"
fx_check
eq "a missing config-integrity.d part: unreadable" '{"kind":"tool","name":"config-integrity.d/plugins.sh","why":"missing"}' "$(item tool config-integrity.d/plugins.sh)"
eq "...exit 1" 1 "$RC"
fx_approve --confirm
eq "...and approve refuses" 1 "$RC"
cp "$HERE/config-integrity.d/plugins.sh" "$FX_OWN/scripts/config-integrity.d/plugins.sh"
( . "$CI"; declare -F ci_leg_plugins_collect >/dev/null && declare -F ci_sha256_stdin >/dev/null ) \
  && ok "sourcing config-integrity.sh loads its parts and runs nothing" || no "the parts did not load on source"
NJ2="$TMP/nojq-08b"; toolbin "$NJ2"; rm -f "$NJ2/jq"; cp "$BIN/claude" "$NJ2/claude"
( cd "$R" && env $SCRUB_ENV HOME="$H" PATH="$NJ2" CI_STUB_VERSION_LINE="$FLOOR" \
    "$NJ2/bash" "$CI" check --session-id "$S" --json > "$TMP/out" 2>/dev/null < /dev/null ); OUT="$(cat "$TMP/out")"
eq "jq missing: every leg not_checked and hosts {}" '{"plugins":"not_checked","marketplaces":"not_checked","hosts":{}}' \
  "$(printf '%s' "$OUT" | jq -c '{plugins: .legs.plugins.status, marketplaces: .legs.marketplaces.status, hosts}')"
argv_only_version "names, parts"

CI="$CI_BEFORE_PART"
