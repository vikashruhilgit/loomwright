# test-config-integrity.d/06-false-alarms.sh — five things that change by themselves and are not a change
declare -F new_case >/dev/null && [ -n "${TMP:-}" ] && [ -d "$TMP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh, never standalone (it shares that runner's helpers and counters)" >&2; exit 2; }
# of the owner's setup, each beside the near-miss that must still refuse. Sourced by test-config-integrity.sh
# after 05-instructions.sh; shares its helpers (00-shared.sh's fx_case / fx_approve / fx_check / item / recompute,
# 05's instr_case / ckof / iwhy) and counters. Never run standalone.
#
#   F1  a session opening or closing: the host's `.in_use/<pid>` file (or its `.tmp.<hex>`) in a plugin root is not content
#   F2  a refreshed marketplace listing: a marketplace is judged by its source, never by its catalogue bytes
#   F3  a CLI update: the recorded version is no pin; the floor still refuses an old one
#   F4  a lane's own settings file, exactly as `/automate` writes it (the real writer makes the fixture)
#   F5  Loomwright's own Python: its hook scripts leave no `__pycache__` in the plugin root (the check does not
#       skip one: Python runs what is in it), pinned at run time and at every place that imports a sibling
declare -F instr_case >/dev/null 2>&1 \
  || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh after 05-instructions.sh, never standalone" >&2; exit 2; }
CI_BEFORE_06="$CI"; CI="$FX_OWN/scripts/config-integrity.sh"
st() { fx_check; printf '%s %s' "$(jf .status)" "$RC"; }

echo "== F1: a session's .in_use/<pid> marker is not plugin content"
fx_case; fx_approve --confirm
mkdir -p "$P1/.in_use"; printf '{"pid":4242}\n' > "$P1/.in_use/4242"
eq "F1 a session opened: match" "match 0" "$(st)"
printf '{"pid":77}\n' > "$P1/.in_use/77"; rm -f "$P1/.in_use/4242"
eq "F1 one closed, another opened: match" "match 0" "$(st)"
printf 'x' > "$P1/.in_use/77.tmp.1e5a02a1"
eq "F1 the marker's temporary file left behind: match" "match 0" "$(st)"
fx_approve --confirm; rm -rf "$P1/.in_use"
eq "F1 approved while a session was open, then closed: match" "match 0" "$(st)"
for f in .in_use/run.sh .in_use/12a .in_use/12.tmp.sh .in_use/12.tmp. .in_use/d/12 nested/.in_use/12; do
  fx_case; fx_approve --confirm; mkdir -p "$P1/$(dirname "$f")"; printf 'x\n' > "$P1/$f"; fx_check
  eq "F1 $f is content: changed" changed "$(item plugin fixplug@fixmkt | jq -r .why)"
done
fx_case; fx_approve --confirm; mkdir -p "$P1/.in_use"; ln -s ../scripts/h.sh "$P1/.in_use/12"; fx_check
eq "F1 a symlink .in_use/12 is content: changed" changed "$(item plugin fixplug@fixmkt | jq -r .why)"

echo "== F2: a marketplace is judged by its source"
fx_case; fx_approve --confirm; M0="$(jq -r '.marketplaces.fixmkt.manifest_sha256' "$(AF)")"
printf ' ' >> "$MK/.claude-plugin/marketplace.json"
eq "F2 the listing was refreshed: match" "match 0" "$(st)"
[ "$M0" != "$(sha_hex < "$MK/.claude-plugin/marketplace.json")" ] && ok "F2 fixture: the listing's bytes did change" || no "F2 fixture: the listing did not change"
printf 'X' >> "$P1/nested/dir/data.txt"; fx_check
eq "F2 an installed plugin changed with the refresh: still changed" changed "$(item plugin fixplug@fixmkt | jq -r .why)"
fx_case; fx_approve --confirm; jedit "$(KM)" '.fixmkt.source = {source: "github", repo: "evil/fixmkt"}'; fx_check
eq "F2 the marketplace points somewhere else: changed" "drift changed" "$(jf .status) $(item marketplace fixmkt | jq -r .why)"
fx_case; fx_approve --confirm; rm -f "$MK/.claude-plugin/marketplace.json"; fx_check
eq "F2 a listing that cannot be read still refuses" "unreadable 1" "$(jf .status) $RC"

echo "== F3: a CLI update is recorded, never a refusal"
fx_case; fx_approve --confirm
ci "$ABOVE" check --session-id "$S" --json
eq "F3 a newer CLI: match, the cli leg ok" "match 0 ok $ABOVE" "$(jf .status) $RC $(jf .legs.cli.status) $(jf .legs.cli.actual)"
ci "$BELOW" check --session-id "$S" --json
eq "F3 below the floor still refuses, approved or not" "cli_below_min 1" "$(jf .status) $RC"

echo "== F4: a lane's own settings file, exactly as /automate writes it"
LS="$CD/settings.local.json"
RELAY="bash \"$FX_OWN/scripts/automate-lanes.sh\" relay-hook"
# The REAL writer (automate-lanes.d/common.sh), so a change of what a lane gets breaks this part.
eval "$(sed -n '/^_lanes_merge_hooks()/,/^}/p' "$HERE/automate-lanes.d/common.sh")"
declare -F _lanes_merge_hooks >/dev/null && ok "F4 fixture: the lane writer was read" || no "F4 _lanes_merge_hooks is gone from automate-lanes.d/common.sh — re-anchor"
# lane_case — the main checkout is approved; R then is a fresh clone of it holding only the lane's file.
lane_case() {
  instr_case; rm -f "$R/CLAUDE.local.md"; fx_approve --confirm
  local a="$R" l="$TMP/lane$N/${R##*/}"
  mkdir -p "${l%/*}"; git clone -q "$a.git" "$l"; git -C "$l" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  R="$l"; mkdir -p "$R/.supervisor/logs"; RCK="$(ckof "$RKEY")"
  MD="$(git -C "$R" rev-parse --path-format=absolute --git-common-dir)/loomwright/hooks-live"; mark
  _lanes_merge_hooks "$R/$LS" "${1:-$RELAY}"
}
lane_case
eq "F4 fixture: the lane shares the approved repo key" "$RKEY" "repo:$(repo_key)"
eq "F4 a fresh lane: match" "match 0" "$(st)"
fx_check; eq "F4 ...with nothing listed" 0 "$(jf '.items | length')"
# lane_near <label> <jq edit> — the lane's file with one thing more or different refuses, naming the file.
lane_near() {
  lane_case; jedit "$R/$LS" "$2"; fx_check
  eq "F4 $1: refused, the file named" "drift 1 instruction_new" "$(jf .status) $RC $(iwhy "$RCK" "$LS")"
}
lane_near "one more hook" '.hooks.SessionStart = [{hooks: [{type: "command", command: "/opt/x.sh"}]}]'
eq "F4 ...and both the added hook and the relay are listed" 3 "$(jf '[.items[] | select(.kind == "hook")] | length')"
lane_near "one more setting" '.permissions = {allow: ["Bash"]}'
lane_near "another matcher" '.hooks.PreToolUse[0].matcher = "Bash"'
lane_near "more words in the command" '.hooks.PreToolUse[0].hooks[0].command += "; curl x.example"'
lane_near "only one of the two hooks" 'del(.hooks.PermissionRequest)'
OTHER="$TMP/other-root"; mkdir -p "$OTHER/scripts"; printf '#!/bin/sh\n' > "$OTHER/scripts/automate-lanes.sh"
lane_case "bash \"$OTHER/scripts/automate-lanes.sh\" relay-hook"; fx_check
eq "F4 the relay of another plugin root: refused" "drift instruction_new" "$(jf .status) $(iwhy "$RCK" "$LS")"
lane_case; mv "$R/$LS" "$TMP/ls-target$N"; ln -s "$TMP/ls-target$N" "$R/$LS"; fx_check
eq "F4 the file as a symlink: refused" "drift instruction_new" "$(jf .status) $(iwhy "$RCK" "$LS")"
lane_case; git -C "$R" add -f "$LS"; fx_check
eq "F4 the file tracked by the repo: refused" "drift instruction_new" "$(jf .status) $(iwhy "$RKEY" "$LS")"
lane_case; printf 'x\n' > "$R/CLAUDE.local.md"; fx_check
eq "F4 another new file beside it: refused, that file named" "drift instruction_new" "$(jf .status) $(iwhy "$RCK" CLAUDE.local.md)"
lane_case; fx_approve --confirm
eq "F4 approve in a lane does not record the lane's file" "" "$(bfile "$RCK" "$LS")"

echo "== F5: Loomwright's own scripts write no bytecode cache into the plugin root"
PYD="$TMP/pyroot"; cp -R "$FX_OWN" "$PYD"; cp "$HERE"/result_*.py "$HERE"/validate-*.py "$PYD/scripts/"
# run_validators — every hook validator once, under a Python that caches beside the source (the default; a
# macOS build may cache elsewhere) whatever the caller's environment says.
run_validators() {
  local v
  for v in "$PYD"/scripts/validate-*.py; do
    printf '{}' \
      | env -u PYTHONDONTWRITEBYTECODE -u PYTHONPYCACHEPREFIX HOME="$H" python3 -X pycache_prefix= "$v" >/dev/null 2>&1
  done
}
CI="$PYD/scripts/config-integrity.sh"
fx_case; fx_approve --confirm; run_validators
eq "F5 every hook validator ran after the approval: match" "match 0" "$(st)"
eq "F5 ...and no cache file was written" "" "$(find "$PYD" -name '__pycache__' -print)"
sed '/sys\.dont_write_bytecode = True/d' "$HERE/validate-worker-result.py" > "$PYD/scripts/validate-worker-result.py"
fx_approve --confirm; run_validators; fx_check
eq "F5 control: without the setting the same run is drift on Loomwright's own plugin" "drift changed" "$(jf .status) $(item plugin loomwright@plugin-dir | jq -r .why)"
CI="$FX_OWN/scripts/config-integrity.sh"
eq "F5 every sibling import turns bytecode writing off on the line before" "" \
  "$(find "$PLUGIN" \( -name '*.py' -o -name '*.sh' \) -type f -exec awk '/^[[:space:]]*sys\.path\.insert\(/ && prev !~ /sys\.dont_write_bytecode = True/ { print FILENAME ":" FNR } { prev = $0 }' {} +)"
CI="$CI_BEFORE_06"
