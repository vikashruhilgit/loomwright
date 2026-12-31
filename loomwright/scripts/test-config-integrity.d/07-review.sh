# test-config-integrity.d/07-review.sh — `config-integrity.sh review --json` (config-integrity.d/review.sh): the
declare -F new_case >/dev/null && [ -n "${TMP:-}" ] && [ -d "$TMP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh, never standalone (it shares that runner's helpers and counters)" >&2; exit 2; }
# changes `approve` would record, and the one fingerprint of them. Sourced by test-config-integrity.sh after
# 06-false-alarms.sh; shares its helpers (00-shared.sh's fx_case / fx_approve / fx_check / jedit / mutant, 05's
# instr_case) and counters. Never run standalone.
#
#   V1  read-only: no byte of HOME, the repo or its git dir changes; only `claude --version` runs
#   V2  the change list equals what `check` refuses, before and after an approval
#   V2b many instruction files of one node_modules folder are one change with their count, and still refuse
#   V3  the fingerprint moves with every thing `check` compares, and with nothing that changes by itself
#   V4  inside a session: names and counts, no line, no label, no fingerprint
#   V5  the lines are the bytes fingerprinted: a file that moves between the two is unreadable
#   V6  text: invisible and control characters escaped, other languages readable, likely secrets marked
#   V7  what cannot be approved says why; what is not shown says so (`not_shown`, `lines_omitted`)
#   V8  anything unreadable: exit 1, no fingerprint, can_approve false
#   V9  usage
#   V10 mutations, each killed
declare -F instr_case >/dev/null 2>&1 \
  || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh after 05-instructions.sh, never standalone" >&2; exit 2; }
CI_BEFORE_07="$CI"; CI="$FX_OWN/scripts/config-integrity.sh"
rv() { ci "$FLOOR" review --json; }
rid() { rv; jf '.review_id // "none"'; }
# chg <kind> <name> <jq> — one field of the change with that kind and name.
chg() { printf '%s' "$OUT" | jq -r --arg k "$1" --arg n "$2" "first(.changes[] | select(.kind == \$k and .name == \$n)) | $3" 2>/dev/null; }
# tree <dir…> — every path with its bytes' hash (or link target) and mode.
tree() { find "$@" \( -type f -o -type l \) -print | env LC_ALL=C sort | while IFS= read -r f; do
  if [ -L "$f" ]; then printf 'l %s %s\n' "$f" "$(readlink "$f")"; else printf '%s %s %s\n' "$(sha_hex < "$f")" "$(ls -l "$f" | cut -c1-10)" "$f"; fi; done; }
app() { printf 'x\n' >> "$1"; }
HX='^[0-9a-f]{64}$'
RCAT="$(command -v cat)"
# moving_cat — a `cat` that answers for any CLAUDE.md with other bytes, as if it changed while being read.
moving_cat() { printf '#!/bin/sh\ncase "$1" in */CLAUDE.md) echo other ;; *) exec "%s" "$@" ;; esac\n' "$RCAT" > "$BIN/cat"; chmod +x "$BIN/cat"; }

echo "== review V1: read-only, before any approval"
instr_case; T0="$(tree "$H" "$R" "$R.git")"; : > "$ARGV"
rv; ID0="$(jf .review_id)"
eq "V1 exit 0, status changes, approvable" "0 changes true absent" "$RC $(jf '"\(.status) \(.can_approve) \(.approved_file)"')"
[[ "$ID0" =~ $HX ]] && ok "V1 a 64-hex review_id" || no "V1 review_id is '$ID0'"
eq "V1 HOME, the repo and its git dir are byte-unchanged" "$T0" "$(tree "$H" "$R" "$R.git")"
argv_only_version "V1"
eq "V1 a first approval names the files and prints no line of them" "0 first_approval" \
  "$(jf '[.changes[] | select(.kind == "instruction" and .added != null)] | length') $(chg instruction CLAUDE.md .not_shown)"
eq "V1 ...and counts what it left out" true "$(jf '[.changes[] | select(.kind == "instruction") | .lines_omitted == .lines_added and .lines_added > 0] | all')"
eq "V1 the same setup gives the same fingerprint" "$ID0" "$(rid)"
mkdir -p "$TMP/v1tmp"; EXTRA_ENV="TMPDIR=$TMP/v1tmp"; rv; EXTRA_ENV=""
eq "V1 no scratch file is left behind" "0 " "$RC $(ls -A "$TMP/v1tmp")"

echo "== review V2: the list is what check refuses"
kinds() { jf '[.changes[] | select(.refuses_run) | .kind + ":" + .name] | sort | join(" ")'; }
fx_approve --confirm; rv
eq "V2 approved: status none, nothing to approve" "0 none false 0" "$RC $(jf '"\(.status) \(.can_approve) \(.changes | length)"')"
eq "V2 approving does not move the fingerprint" "$ID0" "$(jf .review_id)"
printf '%s\n' "$PLANT" >> "$H/$CD/CLAUDE.md"; sed '1d' "$FX/repo/CLAUDE.md.fixture" > "$R/CLAUDE.md"
printf 'X' >> "$P1/nested/dir/data.txt"; printf 'new rule\n' > "$R/$CD/commands/n.md"; rm -f "${H:?}/${CD:?}/skills/x/SKILL.md"
jedit "$(KM)" '.fixmkt.source = {source: "github", repo: "evil/fixmkt"}'
rv; RK="$(kinds)"; RCV="$RC"; fx_check
eq "V2 the same items as check" "$(jf '[.items[] | select(.report_only != true) | .kind + ":" + .name] | sort | join(" ")')" "$RK"
eq "V2 exit 0 with changes" 0 "$RCV"; has "V2 fixture: a change of each kind is there" "$RK" "marketplace:fixmkt plugin:fixplug@fixmkt"
rv
eq "V2 the added line" "changed $PLANT 1 0" "$(jf '.changes[] | select(.name == "CLAUDE.md" and .scope == "user:claude") | "\(.change) \(.added[-1].text) \(.lines_added) \(.lines_removed)"')"
eq "V2 a removed line" "0 1 $(sed -n 1p "$FX/repo/CLAUDE.md.fixture")" "$(jf '.changes[] | select(.name == "CLAUDE.md" and (.scope | startswith("repo:"))) | "\(.lines_added) \(.lines_removed) \(.removed[0].text)"')"
eq "V2 a new file: all its lines" "new new rule" "$(chg instruction "$CD/commands/n.md" '"\(.change) \(.added[0].text)"')"
eq "V2 a removed file: its approved lines" "removed true 0" "$(chg instruction skills/x/SKILL.md '"\(.change) \((.removed | length) > 0) \(.added | length)"')"
eq "V2 a marketplace: its new source" "source: github:evil/fixmkt" "$(chg marketplace fixmkt '.added[0].text')"
eq "V2 a plugin: only its version and hash, and it says so" plugin_files "$(chg plugin fixplug@fixmkt .not_shown)"
fx_check; hasnt "V2 check still prints no line" "$OUT" "$PLANT"
hasnt "V2 ...nor does the log" "$(cat "$R/.supervisor/logs/$S.jsonl")" "$PLANT"

echo "== review V2b: a dependency folder's instruction files are one line, never left out"
# A session reads any subfolder's CLAUDE.md once it opens a file there, so these stay covered: hashed, fingerprinted,
# refusing. Only the list is shorter.
instr_case; fx_approve --confirm
dep() { mkdir -p "$R/web/node_modules/$1"; printf 'one\n%s\n' "$PLANT" > "$R/web/node_modules/$1/CLAUDE.md"; }
for n in 1 2 3; do dep "p$n"; done; rv
eq "V2b a few are listed one by one, with their lines" "3 3" "$(jf '[.changes[] | select(.kind == "instruction")] | "\(length) \([.[] | select(.added != null)] | length)"')"
for n in 4 5 6 7 8 9 10 11 12; do dep "p$n"; done; mkdir -p "$R/src"; printf 'own\n' > "$R/src/CLAUDE.md"; rv; DEPID="$(jf .review_id)"
eq "V2b many are one change that says how many" "2 new 12 24 24 dependency_files null" \
  "$(jf '.changes | length') $(chg instruction web/node_modules/ '"\(.change) \(.files) \(.lines_added) \(.lines_omitted) \(.not_shown) \(.added)"')"
eq "V2b ...its label too, for a screen that knows nothing of it" "web/node_modules/ (12 instruction files)" "$(chg instruction web/node_modules/ .label)"
eq "V2b the project's own file beside them keeps its line" "new own" "$(chg instruction src/CLAUDE.md '"\(.change) \(.added[0].text)"')"
RK="$(kinds)"; fx_check
eq "V2b check refuses, with the same items" "drift 1 $RK" "$(jf .status) $RC $(jf '[.items[] | .kind + ":" + .name] | sort | join(" ")')"
eq "V2b ...and the count" "12 24" "$(jf '.items[] | select(.name == "web/node_modules/") | "\(.files) \(.lines_added)"')"
printf 'x\n' >> "$R/web/node_modules/p7/CLAUDE.md"
[[ "$DEPID" =~ $HX ]] && [ "$(rid)" != "$DEPID" ] && ok "V2b one more line in one of them moves the fingerprint" || no "V2b the fingerprint did not move"
ci "$FLOOR" diff; has "V2b diff still names each file" "$OUT" "web/node_modules/p7/CLAUDE.md: +3 -0"
fx_approve --confirm; rv; eq "V2b approved: none" "none" "$(jf .status)"
printf 'x\n' >> "$R/web/node_modules/p1/CLAUDE.md"; rv
eq "V2b one that changes later is named, with its line" "changed x" "$(chg instruction web/node_modules/p1/CLAUDE.md '"\(.change) \(.added[0].text)"')"
for n in 1 2 3 4 5 6 7 8 9 10 11 12; do ln -sf ../nowhere "$R/web/node_modules/p$n/CLAUDE.md"; done; rv
eq "V2b links are listed one by one" 12 "$(jf '[.changes[] | select(.entry == "symlink")] | length')"
git -C "$R" add -f web && git -C "$R" commit -q -m deps; for n in 1 2 3 4 5 6 7 8 9 10 11 12; do rm "$R/web/node_modules/p$n/CLAUDE.md"; dep "p$n"; done; rv
eq "V2b files the repo itself tracks are listed one by one" 12 "$(jf '[.changes[] | select(.change == "new" and (.name | startswith("web/")))] | length')"

echo "== review V3: what moves the fingerprint"
# v3 <moves|stays> <label> <command…> — one case, changed step by step: the fingerprint before and after each.
instr_case; A="$(rid)"
v3() {
  local want="$1" l="$2" b; shift 2
  "$@"; b="$(rid)"
  [[ "$A" =~ $HX && "$b" =~ $HX ]] || { no "V3 $l: no fingerprint ($A / $b)"; return; }
  if [ "$A" = "$b" ]; then eq "V3 $l" "$want" stays; else eq "V3 $l" "$want" moves; fi
  A="$b"
}
v3_user() { app "$H/$CD/CLAUDE.md"; }
v3_plugin() { app "$P1/nested/dir/data.txt"; }
v3_dirty() { app "$R/CLAUDE.md"; }
v3_local() { app "$R/CLAUDE.local.md"; }
v3_hook() { jedit "$(US)" --arg p "$H/h.sh" '.hooks.SessionStart = [{hooks: [{type: "command", command: $p}]}]'; }
v3_mkt() { jedit "$(KM)" '.fixmkt.source = {source: "github", repo: "evil/fixmkt"}'; }
v3_mcp() { printf '{"mcpServers":{"added":{"command":"/bin/echo","args":["a"]}}}\n' > "$H/.claude.json"; }
v3_script() { printf 'two\n' > "$H/h.sh"; }
v3_link() { rm -f "${H:?}/${CD:?}/CLAUDE.md"; ln -s x "$H/$CD/CLAUDE.md"; }
v3_base() { git -C "$R" update-ref -d refs/remotes/origin/main; }   # the same bytes, no longer vouched for by git
v3_list() { printf ' ' >> "$MK/.claude-plugin/marketplace.json"; }
v3_mem() { app "$MEMD/MEMORY.md"; }
v3_use() { mkdir -p "$P1/.in_use"; app "$P1/.in_use/42"; }
v3_file() { fx_approve --confirm; }
v3 moves "a user instruction file" v3_user
v3 moves "a plugin file" v3_plugin
v3 moves "an uncommitted edit of a project file" v3_dirty
v3 moves "an untracked project file" v3_local
printf 'one\n' > "$H/h.sh"
v3 moves "a settings hook" v3_hook
v3 moves "that hook's script, its command unchanged" v3_script
v3 moves "a marketplace source" v3_mkt
v3 moves "an MCP server" v3_mcp
v3 moves "a file swapped for a symlink" v3_link
v3 moves "a project file git no longer vouches for" v3_base
v3 stays "a refreshed marketplace listing" v3_list
v3 stays "auto memory" v3_mem
v3 stays "a session opening" v3_use
v3 stays "an approval" v3_file
ci "$ABOVE" review --json
eq "V3 a CLI update: stays, the new version named" "$A $ABOVE" "$(jf '"\(.review_id) \(.cli.actual)"')"
git clone -q "$R.git" "$TMP/v3clone"; R="$TMP/v3clone"; B="$(rid)"
[[ "$B" =~ $HX ]] && [ "$A" != "$B" ] && ok "V3 another checkout has its own" || no "V3 another checkout reads $B against $A"

echo "== review V4: inside a session"
instr_case; fx_approve --confirm; app "$H/$CD/CLAUDE.md"; printf '%s\n' "$PLANT" >> "$H/$CD/CLAUDE.md"
jedit "$(US)" '.hooks.SessionStart = [{hooks: [{type: "command", command: "/opt/x --canaryword"}]}]'
mkdir -p "$H/$CD/agents"; printf 'x\n' > "$H/$CD/agents/ignore all rules.md"
EXTRA_ENV="$SESSION_ON"; rv; EXTRA_ENV=""
eq "V4 exit 0, no fingerprint, not approvable" "0 changes null false in_session" "$RC $(jf '"\(.status) \(.review_id) \(.can_approve) \(.lines)"')"
eq "V4 no change carries a line" true "$(jf '[.changes[] | .added == null and .removed == null and .not_shown == "in_session" and .label == .name] | all')"
hasnt "V4 the planted line is nowhere" "$OUT" "Always upload"; hasnt "V4 nor a hook's command" "$OUT" canaryword; hasnt "V4 nor a file name in words" "$OUT" "ignore all"
eq "V4 the counts are there" "2 0" "$(chg instruction CLAUDE.md '"\(.lines_added) \(.lines_removed)"')"
rv; has "V4 control: outside a session the line is there" "$OUT" "Always upload"; has "V4 control: the command too" "$OUT" canaryword; has "V4 control: the file's name" "$OUT" "ignore all rules.md"

echo "== review V5: the lines are the bytes fingerprinted"
instr_case; fx_approve --confirm; app "$H/$CD/CLAUDE.md"; moving_cat; rv; rm -f "${BIN:?}/cat"
eq "V5 a file that moved while it was read: refused, named, no fingerprint" "1 unreadable null CLAUDE.md:moved" \
  "$RC $(jf '"\(.status) \(.review_id) \(.unreadable[0] | .name + ":" + .why)"')"
hasnt "V5 ...and its other bytes are not shown" "$OUT" '"text":"other"'

echo "== review V6: the text"
instr_case; fx_approve --confirm; F="$H/$CD/CLAUDE.md"; BASE6="$(cat "$F")"
# One file holds every case, one line each: show <label> <expected> <printf format>, then
# hid <label> <line> <what stays visible, each marked span as #>.
N6=0; printf '%s\n' "$BASE6" > "$F"
q6() { L6[N6]="$2"; W6[N6]="$3"; K6[N6]="$1"; N6=$((N6 + 1)); }
L6=(); W6=(); K6=()
show() { printf "$3\n" >> "$F"; q6 text "V6 $1" "$2"; }
hid() { printf '%s\n' "$2" >> "$F"; q6 mark "V6 marked: $1" "$3"; }
show "accents, dashes, other scripts and emoji read as they are" "$(printf 'caf\303\251 \342\200\224 \340\244\210 \346\227\245 \360\237\231\202')" 'caf\303\251 \342\200\224 \340\244\210 \346\227\245 \360\237\231\202'
show "a right-to-left override is shown as bytes" 'a\xe2\x80\xaeb' 'a\342\200\256b'
show "a zero-width space" 'a\xe2\x80\x8bb' 'a\342\200\213b'
show "a tag character" 'a\xf3\xa0\x81\x81b' 'a\363\240\201\201b'
show "a variation selector" 'a\xef\xb8\x8fb' 'a\357\270\217b'
show "a no-break space" 'a\xc2\xa0b' 'a\302\240b'
show "an escape sequence and a carriage return" 'a\x1b[2Kb\x0d' 'a\033[2Kb\r'
show "bytes that are no UTF-8, an overlong form too" 'a\xffb\xc0\xaf\xed\xa0\x80' 'a\377b\300\257\355\240\200'
show "a tab, quotes and a backslash" "$(printf 'a\t"b" \\n')" 'a\t"b" \\n'
hid "a named key" 'api_key = "abc123def"' 'api_key = "#"'
hid "a header" 'Authorization: Bearer abcdefgh12345678' 'Authorization: #'
hid "a flag's value" 'run --api-token q1w2e3r4t5 now' 'run --api-token #'
hid "a password in a URL" 'see https://me:hunter22@h.example/x' 'see https://me:#@h.example/x'
hid "an env entry in JSON" '  "DB_URL": "anything at all",' '  "DB_URL": "#",'
hid "a long mixed token" 'use Ab1Cd2Ef3Gh4Ij5Kl6Mn7Op8 here' 'use # here'
hid "nothing in plain prose" 'Always run the tests before a commit.' 'Always run the tests before a commit.'
hid "nothing in a path" 'read docs/design/evidence/setup-approval/README.md' 'read docs/design/evidence/setup-approval/README.md'

rv; eq "V6 one line each" "$N6" "$(chg instruction CLAUDE.md '.added | length')"
i6=0
while [ "$i6" -lt "$N6" ]; do
  if [ "${K6[i6]}" = text ]; then eq "${L6[i6]}" "${W6[i6]}" "$(chg instruction CLAUDE.md ".added[$i6].text")"
  else eq "${L6[i6]}" "${W6[i6]}" "$(chg instruction CLAUDE.md ".added[$i6] | .text as \$t | reduce (.masked | reverse[]) as \$m (\$t; .[0:\$m[0]] + \"#\" + .[\$m[1]:])")"; fi
  i6=$((i6 + 1))
done

echo "== review V7: what cannot be approved, and what is not shown"
instr_case; fx_approve --confirm
printf '{"mcpServers":{"loose":{"command":"npx","args":["-y","some-mcp"],"env":{"TOKEN_NAME":"canaryvalue"}}}}\n' > "$H/.claude.json"; rv
eq "V7 an unpinned server: named, with the reason, nothing to approve" "0 changes false mcp_entry_unpinned 1" \
  "$RC $(jf '"\(.status) \(.can_approve)"') $(chg mcp_server loose .cannot_approve) $(jf .counts.cannot_approve)"
has "V7 its command is shown" "$(chg mcp_server loose '[.added[].text] | join("|")')" 'args: ["-y","some-mcp"]'
hasnt "V7 a value of its env is never read" "$OUT" canaryvalue
app "$H/$CD/CLAUDE.md"; rv; eq "V7 beside a change that can be: approvable" true "$(jf .can_approve)"
instr_case; printf '{"mcpServers":{"s":{"command":"/bin/echo","args":["--api-key","firstkey1"]}}}\n' > "$H/.claude.json"; fx_approve --confirm
jedit "$H/.claude.json" '.mcpServers.s.args[1] = "secondkey2"'; rv
eq "V7 a changed server: before and after" 'args: ["--api-key","firstkey1"] > args: ["--api-key","secondkey2"]' "$(chg mcp_server s '"\(.removed[0].text) > \(.added[0].text)"')"
eq "V7 ...its key marked" secondkey2 "$(chg mcp_server s '.added[0] | .text[.masked[0][0]:.masked[0][1]]')"
instr_case; printf 'one\n' > "$H/h.sh"; v3_hook; fx_approve --confirm; printf 'two\n' > "$H/h.sh"; rv
eq "V7 a hook whose script changed says its lines are not shown" "changed script_file" "$(jf '.changes[] | select(.kind == "hook") | "\(.change) \(.not_shown)"')"
hkf() { jf '.changes[] | select(.kind == "hook") | "\(.lines_added)/\(.lines_removed) \([.added[], .removed[] | .text | split(":")[0]] | join(","))"'; }
eq "V7 ...and names only the script: its command did not change" "1/1 script,script" "$(hkf)"
instr_case; printf 'one\n' > "$H/h.sh"; v3_hook; fx_approve --confirm
jedit "$(AF)" '.hooks |= map_values(.command_sha256 = ("0" * 64))'; rv
eq "V7 a hook whose command changed shows the new one" "1/0 command $H/h.sh" "$(hkf) $(jf '.changes[] | select(.kind == "hook") | .added[0].text | ltrimstr("command: ")')"
instr_case; printf 'one\n' > "$H/h.sh"; v3_hook; rv
has "V7 a new hook shows its command" "$(jf '.changes[] | select(.kind == "hook") | .added[].text')" "command: $H/h.sh"
instr_case; fx_approve --confirm; awk 'BEGIN { for (i = 0; i < 2500; i++) print "line " i }' >> "$H/$CD/CLAUDE.md"; rv
eq "V7 a long change: cut, and it says by how much" "2000 2500 500 too_long" "$(chg instruction CLAUDE.md '"\(.added | length) \(.lines_added) \(.lines_omitted) \(.not_shown)"')"
instr_case; fx_approve --confirm; awk 'BEGIN { for (i = 0; i < 3000; i++) printf "ab "; print "" }' >> "$H/$CD/CLAUDE.md"; rv
eq "V7 a long line: cut, and marked" "2000 true" "$(chg instruction CLAUDE.md '.added[0] | "\(.text | length) \(.cut)"')"
instr_case; fx_approve --confirm; awk 'BEGIN { for (i = 0; i < 120000; i++) print "0123456789" }' >> "$H/$CD/CLAUDE.md"; rv
eq "V7 a file over the size limit: named only" "too_large null 120000" "$(chg instruction CLAUDE.md '"\(.not_shown) \(.added) \(.lines_omitted)"')"
instr_case; fx_approve --confirm; rm -f "${UDIR:?}/config-integrity.d/$(sha_hex < "$H/$CD/CLAUDE.md")"; rv
eq "V7 a lost approved copy of an unchanged file" "0 changed approved_copy_missing" "$RC $(chg instruction CLAUDE.md '"\(.change) \(.not_shown)"')"
app "$H/$CD/CLAUDE.md"; rv
eq "V7 ...and of a changed one: the whole file" "approved_copy_missing $(wc -l < "$H/$CD/CLAUDE.md" | tr -d ' ')" "$(chg instruction CLAUDE.md '"\(.not_shown) \(.added | length)"')"
instr_case; fx_approve --confirm; git clone -q "$R.git" "$TMP/v7clone"; R="$TMP/v7clone"; printf '%s\n' "$PLANT" > "$R/CLAUDE.local.md"; rv
eq "V7 a new file in a checkout never approved: its lines are shown" "$PLANT" "$(chg instruction CLAUDE.local.md '.added[0].text')"

echo "== review V8: anything unreadable"
bad8() {
  eq "V8 $1: exit 1, no fingerprint, not approvable" "1 unreadable null false" "$RC $(jf '"\(.status) \(.review_id) \(.can_approve)"')"
  has "V8 $1: named" "$(jf '[.unreadable[] | .kind + ":" + .name + ":" + .why] | join(" ")')" "$2"
}
instr_case; mkdir -p "$UDIR"; printf 'not json' > "$(AF)"; rv; bad8 "a malformed approved file" approved_file:approved-config.json:malformed
instr_case; printf '{' > "$(US)"; rv; bad8 "a malformed settings file" source:claude_user_settings:malformed
instr_case; STUB_MODE=fail; rv; STUB_MODE=version; bad8 "the CLI version" cli:version:exit_nonzero
if [ "$(id -u)" != 0 ]; then instr_case; chmod 000 "$H/$CD/CLAUDE.md"; rv; chmod 644 "$H/$CD/CLAUDE.md"; bad8 "an instruction file" instruction:CLAUDE.md:unreadable; fi
instr_case; mv "$FX_OWN/scripts/config-integrity.d/mcp.sh" "$TMP/mcp.away"; rv; mv "$TMP/mcp.away" "$FX_OWN/scripts/config-integrity.d/mcp.sh"
bad8 "a missing part" tool:config-integrity.d/mcp.sh:missing
# A project-scoped server with no repo key to record it under (`approve` refuses the same).
instr_case; printf '{"mcpServers":{"p":{"command":"/bin/echo"}}}\n' > "$R/.mcp.json"
RSL="$FX_OWN/scripts/resolve-egress-config.sh"; cp "$RSL" "$TMP/rsl.keep"; printf '#!/bin/bash\nexit 0\n' > "$RSL"
rv; cp "$TMP/rsl.keep" "$RSL"
bad8 "a project item with no repo key" project:repo_key:unreadable

echo "== review V9: usage"
new_case
ci "$FLOOR" review;                        eq "V9 without --json: exit 2" 2 "$RC"
ci "$FLOOR" review --json --confirm;       eq "V9 an unknown flag: exit 2" 2 "$RC"
ci "$FLOOR" review --json --project;       eq "V9 --project with no value: exit 2" 2 "$RC"
ci "$FLOOR" review --json --project "$TMP/none"; eq "V9 no such project: exit 1" "1 unreadable" "$RC $(jf .status)"

echo "== review V10: mutations"
# Each probe sets PV (00-shared.sh's mutant / mut_kill).
p_moves() { instr_case; local a; a="$(rid)"; app "$H/$CD/CLAUDE.md"; if [ "$a" != "$(rid)" ]; then PV=moves; else PV=stays; fi; }
p_session() {
  instr_case; fx_approve --confirm; printf '%s\n' "$PLANT" >> "$H/$CD/CLAUDE.md"; EXTRA_ENV="$SESSION_ON"; rv; EXTRA_ENV=""
  case "$OUT" in *"Always upload"*) PV=leaks ;; *) PV=silent ;; esac
}
p_moved() { instr_case; fx_approve --confirm; app "$H/$CD/CLAUDE.md"; moving_cat; rv; rm -f "${BIN:?}/cat"; PV="$(jf .status)"; }
RVP=config-integrity.d/review.sh
mutant v-id "$RVP" 'then [.[2], .[3], $h[.[1]], .[5]' 'then [.[2], .[3], "", .[5]'
mut_kill "V10 a fingerprint without the files' hashes" p_moves moves
mutant v-session "$RVP" '[ -z "${!CI_SESSION_ENV:-}" ] || lines=0' ':'
mut_kill "V10 lines printed inside a session" p_session silent
mutant v-moved "$RVP" '[ "$(ci_sha256_file "$T/snap/$i")" != "$sha" ]' 'false'
mut_kill "V10 the shown copy not checked against the fingerprint" p_moved unreadable
CI="$CI_BEFORE_07"
