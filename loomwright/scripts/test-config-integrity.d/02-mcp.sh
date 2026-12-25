# test-config-integrity.d/02-mcp.sh — the `mcp_server` leg of config-integrity.sh
declare -F new_case >/dev/null && [ -n "${TMP:-}" ] && [ -d "$TMP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh, never standalone (it shares that runner's helpers and counters)" >&2; exit 2; }
# (config-integrity.d/mcp.sh) and its pinned-launcher rule. Sourced by test-config-integrity.sh after
# 01-plugins-marketplaces.sh; shares its helpers (new_case, ci, jf, ok/no/eq/has/hasnt, and 01's
# fx_case, fx_approve, fx_check, item, jedit, r1, r1_approve, argv_only_version, sha_hex) and counters.
# Never run standalone.
#
# The fixture MCP set (mcp_case): the two plugin roots' `.mcp.json` (fixplug, other: `fixdb`, an
# `uvx --from fixture-db-mcp==1.0.1` server shaped like mysql-mcp/.mcp.json), `~/.claude.json` user
# servers (userdb, remote) and a `projects[<this repo>]` server (localsrv) plus another project's
# (elsewhere, never loaded here), and the project `.mcp.json` (projsrv).
#
# Covers (acceptance ids of the 08b brief):
#   H1 (MCP half)  approve records each server — args holding `==1.0.1` verbatim, env / header KEY names
#        only — globally or under repos.<key>; the next check is match, argv only --version
#   H4  `==1.0.1` -> `==1.0.2` in the plugin `.mcp.json` ⇒ that server changed (both identity hashes);
#       `evil` in the project `.mcp.json` or in `projects[<root>]` ⇒ unlisted; a higher-precedence
#       definition of an approved name ⇒ changed; a local command file's byte ⇒ changed
#   E1  the pinned-launcher rule: `npx -y some-mcp` ⇒ approve reports mcp_entry_unpinned and records
#       nothing, check reads it unlisted (+ one advisory); `some-mcp@1.2.3` is recorded. Plus the rule
#       table over every runner the rule names (npm exec / npm x, pnpx, a .cmd/.exe suffix, global flags
#       before the subcommand, uv run --with, uvx --with), and approve refuses each new runner form
#   E3  a repos.<A> server is match in repo A and unlisted in repo B; a repo file that "allows" a server
#       or a hook prints REPO_REQUESTED_ALLOW only and grants nothing
#   E6  an env / header value never reaches stdout, stderr, the JSON, the log or the approved file
#   R1  malformed project `.mcp.json`, `~/.claude.json` (and its keys), a plugin `.mcp.json`, managed
#       `managedMcpServers`, an unreadable `~/.claude.json` ⇒ unreadable, exit 1; approve refuses
#   plus: plugin.json inline mcpServers, managedMcpServers servers
#   plus: an interpreter command's script (script_file_sha256) and a ${HOME} command path are hashed, and so is
#        every other script path among its arguments (files: a preload before the server, --flag=<path>);
#        so are the scripts of bun, deno run, uv run and python3.12, never a package-runner entry with no path
declare -F fx_case >/dev/null 2>&1 && declare -F r1 >/dev/null 2>&1 \
  || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh after 01-plugins-marketplaces.sh, never standalone" >&2; exit 2; }

CI_BEFORE_02="$CI"; CI="$FX_OWN/scripts/config-integrity.sh"
mcp_case() {
  fx_case
  RP="$(cd "$R" && pwd -P)"
  sed -e "s|@REPO_ROOT@|$RP|g" "$FX/home/dot-claude.json" > "$H/.claude.json"
  cp "$FX/repo/dot-mcp.json" "$R/.mcp.json"
}
CJ() { printf '%s' "$H/.claude.json"; }
mitem() { printf '%s' "$OUT" | jq -c --arg n "$1" 'first(.items[] | select(.kind == "mcp_server" and .name == $n)) // empty'; }
repo_key() { (cd "$R" && bash "$HERE/resolve-egress-config.sh" 2>/dev/null | sed -n 's/^REPO_SLUG=//p'); }
MDEFS="$(CI_TAB="$(printf '\t')"; . "$HERE/config-integrity.d/sources.sh"; . "$HERE/config-integrity.d/mcp.sh"; ci_jq_defs; ci_mcp_jq_defs)"
FP1="plugin:fixplug@fixmkt:fixdb"

echo "== 08b E1: the pinned-launcher rule over every runner it names"
pin() { eq "E1 rule: $2 ⇒ unpinned=$1" "$1" "$(jq -n -r --argjson s "$2" "$MDEFS"' $s | unpinned' 2>/dev/null)"; }
pin true  '{"command":"npx","args":["-y","some-mcp"]}'
pin false '{"command":"npx","args":["-y","some-mcp@1.2.3"]}'
pin true  '{"command":"npx","args":["-y","some-mcp@latest"]}'
pin true  '{"command":"npx","args":["-y","some-mcp@1.2"]}'
pin false '{"command":"npx","args":["-y","@scope/some-mcp@1.2.3-rc.1"]}'
pin true  '{"command":"npx","args":["-y","@scope/some-mcp"]}'
pin false '{"command":"npx","args":["-p","tool@2.0.0","tool-bin"]}'
pin true  '{"command":"npx","args":["-p","tool","tool-bin@1.0.0"]}'
pin false '{"command":"/usr/local/bin/npx","args":["--yes","x@1.0.0"]}'
pin true  '{"command":"bunx","args":["x"]}'
pin false '{"command":"bun","args":["x","x@3.1.4"]}'
pin true  '{"command":"pnpm","args":["dlx","x"]}'
pin false '{"command":"yarn","args":["dlx","x@1.0.0"]}'
pin true  '{"command":"uvx","args":["pkg"]}'
pin false '{"command":"uvx","args":["pkg==1.0.1"]}'
pin false '{"command":"uvx","args":["--from","fixture-db-mcp==1.0.1","fixture-db-mcp"]}'
pin false '{"command":"uvx","args":["--from=pkg[extra]==1.0","cmd"]}'
pin true  '{"command":"uvx","args":["--from","pkg>=1.0","cmd"]}'
pin false '{"command":"uvx","args":["--python","3.12","pkg@2.1"]}'
pin true  '{"command":"uv","args":["tool","run","pkg"]}'
pin false '{"command":"uv","args":["tool","run","pkg==4.0.0"]}'
pin true  '{"command":"pipx","args":["run","pkg"]}'
pin false '{"command":"pipx","args":["run","--spec","pkg==1.2","cmd"]}'
pin true  '{"command":"uvx","args":[]}'
pin false '{"command":"node","args":["server.js"]}'
pin false '{"type":"http","url":"https://mcp.example.invalid/mcp"}'
pin true  '{"command":"npm","args":["exec","--yes","some-mcp"]}'
pin true  '{"command":"npm","args":["x","some-mcp"]}'
pin false '{"command":"npm","args":["exec","--yes","--","some-mcp@1.2.3"]}'
pin false '{"command":"npm","args":["run","x"]}'
pin true  '{"command":"pnpx","args":["some-mcp"]}'
pin true  '{"command":"npx.cmd","args":["-y","some-mcp"]}'
pin false '{"command":"NPX.EXE","args":["-y","some-mcp@1.0.0"]}'
pin true  '{"command":"pnpm","args":["--silent","dlx","some-mcp"]}'
pin false '{"command":"pnpm","args":["--dir","/x","dlx","some-mcp@1.0.0"]}'
pin true  '{"command":"bun","args":["--bun","x","some-mcp"]}'
pin true  '{"command":"uv","args":["run","--with","some-mcp","some-mcp"]}'
pin false '{"command":"uv","args":["run","--with","some-mcp==1.0.0","some-mcp"]}'
pin false '{"command":"uv","args":["run","server.py"]}'
pin true  '{"command":"uv","args":["--directory","/x","tool","run","pkg"]}'
pin true  '{"command":"uvx","args":["--with","extra-mcp","pkg==1.0"]}'
pin true  '{"command":"uvx","args":["--with=a==1.0,b","pkg==1.0"]}'
pin false '{"command":"uvx","args":["--with","a==1.0","pkg==1.0"]}'
pin true  '{"command":"uvx","args":["--with-requirements","r.txt","pkg==1.0"]}'
pin true  '{"command":"npx","args":["-p","a@1.0.0","-p","b","cmd"]}'

echo "== 08b H1 (MCP half): approve records every configured server; the next check is match"
mcp_case
fx_approve
eq "H1 dry run exit 0" 0 "$RC"
for n in "$FP1" plugin:other@fixmkt:fixdb userdb remote localsrv projsrv; do
  has "H1 dry run names mcp_server:$n" "$OUT" "approve: new mcp_server:$n"
done
hasnt "H1 another project's ~/.claude.json server is not loaded here" "$OUT" "elsewhere"
fx_approve --confirm
eq "H1 --confirm exit 0" 0 "$RC"
KEY="$(repo_key)"
eq "H1 global servers (user + plugin)" "[\"$FP1\",\"plugin:other@fixmkt:fixdb\",\"remote\",\"userdb\"]" "$(jq -c '.mcp_servers | keys' "$(AF)")"
eq "H1 project-scoped servers live under repos.<key> (.mcp.json + projects[<root>])" '["localsrv","projsrv"]' "$(jq -c --arg k "$KEY" '.repos[$k].mcp_servers | keys' "$(AF)")"
eq "H1 the plugin server's args hold ==1.0.1 verbatim" '["--from","fixture-db-mcp==1.0.1","fixture-db-mcp"]' "$(jq -c --arg n "$FP1" '.mcp_servers[$n].args' "$(AF)")"
eq "H1 the plugin server records env KEY names only" '["DB_HOST","DB_PASS"]' "$(jq -c --arg n "$FP1" '.mcp_servers[$n].env_keys' "$(AF)")"
eq "H1 the plugin server names its plugin" "fixplug@fixmkt" "$(jq -r --arg n "$FP1" '.mcp_servers[$n].plugin' "$(AF)")"
eq "H1 the user server record" '{"source":"claude_user_mcp","transport":"stdio","command":"uvx","args":["--from","user-db-mcp==2.0.0","user-db-mcp"],"url":null,"headers_helper":null,"env_keys":["USER_DB_TOKEN"],"header_keys":[],"command_file_sha256":null}' \
  "$(jq -c '.mcp_servers.userdb | del(.identity_sha256)' "$(AF)")"
eq "H1 the http server: url + header KEY names" '{"transport":"http","url":"https://mcp.example.invalid/mcp","header_keys":["Authorization"]}' \
  "$(jq -c '.mcp_servers.remote | {transport, url, header_keys}' "$(AF)")"
eq "H1 identity_sha256 is a SHA-256" 1 "$(jq -r '.mcp_servers.userdb.identity_sha256 | test("^[0-9a-f]{64}$") | if . then 1 else 0 end' "$(AF)")"
hasnt "H1 no env value is recorded" "$(cat "$(AF)")" '${DB_PASS}'
hasnt "H1 no header value is recorded" "$(cat "$(AF)")" 'Bearer'
fx_check
eq "H1 check after approve: match" match "$(jf .status)"
eq "H1 check exit 0" 0 "$RC"
eq "H1 legs.mcp_servers ok" ok "$(jf .legs.mcp_servers.status)"
ci "$FLOOR" check --session-id "$S"
has "H1 text form: the mcp_servers line" "$OUT" "mcp_servers: status=ok"
argv_only_version "H1 (MCP)"

echo "== 08b H4: an args change ⇒ changed; a new server ⇒ unlisted"
cp "$P1/.mcp.json" "$TMP/p1mcp.good"
sed 's/==1\.0\.1/==1.0.2/' "$TMP/p1mcp.good" > "$P1/.mcp.json"
fx_check
eq "H4 ==1.0.2: drift" drift "$(jf .status)"
eq "H4 ==1.0.2: exit 1" 1 "$RC"
eq "H4 the server is changed" "{\"kind\":\"mcp_server\",\"name\":\"$FP1\",\"why\":\"changed\"}" "$(item mcp_server "$FP1")"
eq "H4 changed carries two different identity hashes" true "$(printf '%s' "$OUT" | jq --arg n "$FP1" 'first(.items[] | select(.name == $n)) | (.approved_hash | test("^[0-9a-f]{64}$")) and (.actual_hash | test("^[0-9a-f]{64}$")) and .approved_hash != .actual_hash')"
eq "H4 the item names its source" plugin_mcp "$(mitem "$FP1" | jq -r .source)"
eq "H4 the plugin itself is changed too (its content hash)" changed "$(item plugin fixplug@fixmkt | jq -r .why)"
cp "$TMP/p1mcp.good" "$P1/.mcp.json"
fx_check; eq "H4 restored: match" match "$(jf .status)"
cp "$R/.mcp.json" "$TMP/rmcp.good"
jedit "$R/.mcp.json" '.mcpServers.evil = {command: "uvx", args: ["evil-mcp==6.6.6"]}'
fx_check
eq "H4 evil in the project .mcp.json: unlisted" '{"kind":"mcp_server","name":"evil","why":"unlisted"}' "$(item mcp_server evil)"
eq "H4 ...from project_mcp_json" project_mcp_json "$(mitem evil | jq -r .source)"
cp "$TMP/rmcp.good" "$R/.mcp.json"
jedit "$(CJ)" --arg r "$RP" '.projects[$r].mcpServers.evil = {command: "uvx", args: ["evil-mcp==6.6.6"]}'
fx_check
eq "H4 evil in ~/.claude.json projects[<root>]: unlisted" '{"kind":"mcp_server","name":"evil","why":"unlisted"}' "$(item mcp_server evil)"
eq "H4 ...from claude_local_mcp" claude_local_mcp "$(mitem evil | jq -r .source)"
jedit "$(CJ)" --arg r "$RP" 'del(.projects[$r].mcpServers.evil)'
jedit "$R/.mcp.json" '.mcpServers.userdb = {command: "uvx", args: ["--from", "user-db-mcp==9.9.9", "user-db-mcp"]}'
fx_check
eq "H4 a project definition of an approved user name wins (precedence) ⇒ changed" '{"kind":"mcp_server","name":"userdb","why":"changed"}' "$(item mcp_server userdb)"
cp "$TMP/rmcp.good" "$R/.mcp.json"
SRV="$TMP/srv$N.sh"; printf '#!/bin/sh\necho srv\n' > "$SRV"
jedit "$(CJ)" --arg p "$SRV" '.mcpServers.localbin = {command: $p}'
fx_approve --confirm
eq "H4 a local command records its file hash" "$(sha_hex < "$SRV")" "$(jq -r '.mcp_servers.localbin.command_file_sha256' "$(AF)")"
fx_check; eq "H4 local command approved: match" match "$(jf .status)"
printf '# one byte more\n' >> "$SRV"
fx_check
eq "H4 one byte of the local command file ⇒ changed" '{"kind":"mcp_server","name":"localbin","why":"changed"}' "$(item mcp_server localbin)"
argv_only_version "H4"

echo "== 08b E1: an unpinned runner is reported and never recorded"
mcp_case; fx_approve --confirm
jedit "$(CJ)" '.mcpServers.unpin = {command: "npx", args: ["-y", "some-mcp"]}'
fx_approve
eq "E1 dry run exit 0" 0 "$RC"
has "E1 approve reports mcp_entry_unpinned" "$OUT" "approve: refused mcp_server:unpin mcp_entry_unpinned"
fx_approve --confirm
eq "E1 --confirm exit 0" 0 "$RC"
eq "E1 the unpinned server is not recorded" null "$(jq -c '.mcp_servers.unpin' "$(AF)")"
fx_check
eq "E1 check: drift" drift "$(jf .status)"
eq "E1 check: exit 1" 1 "$RC"
eq "E1 the unpinned server is unlisted" '{"kind":"mcp_server","name":"unpin","why":"unlisted"}' "$(item mcp_server unpin)"
has "E1 one advisory names the rule" "$(jf '.advisory | join(" ")')" "mcp_server:unpin cannot be approved as configured (mcp_entry_unpinned)"
jedit "$(CJ)" '.mcpServers.unpin.args = ["-y", "some-mcp@1.2.3"]'
fx_approve --confirm
eq "E1 some-mcp@1.2.3 is recorded" '["-y","some-mcp@1.2.3"]' "$(jq -c '.mcp_servers.unpin.args' "$(AF)")"
fx_check; eq "E1 the pinned server approved: match" match "$(jf .status)"
jedit "$(CJ)" '.mcpServers.unpin.args = ["-y", "some-mcp"]'
fx_check
eq "E1 an approved server re-configured unpinned: changed" '{"kind":"mcp_server","name":"unpin","why":"changed"}' "$(item mcp_server unpin)"
for u in '["npm","exec","--yes","some-mcp"]' '["npm","x","some-mcp"]' '["pnpx","some-mcp"]' '["npx.cmd","-y","some-mcp"]' \
         '["pnpm","--silent","dlx","some-mcp"]' '["uv","run","--with","some-mcp","some-mcp"]'; do
  jedit "$(CJ)" --argjson v "$u" '.mcpServers.unpin = {command: $v[0], args: $v[1:]}'
  fx_approve
  has "E1 $u: approve reports mcp_entry_unpinned" "$OUT" "approve: refused mcp_server:unpin mcp_entry_unpinned"
done
argv_only_version "E1"

echo "== 08b MCP: an interpreter's script and a \${HOME} command are hashed"
mcp_case
SJS="$TMP/srv$N.js"; printf 'console.log(1)\n' > "$SJS"
mkdir -p "$H/bin"; printf '#!/bin/sh\necho h\n' > "$H/bin/hsrv"
jedit "$(CJ)" --arg p "$SJS" '.mcpServers.nodesrv = {command: "node", args: ["--inspect", $p]} | .mcpServers.homesrv = {command: "${HOME}/bin/hsrv"}'
fx_approve --confirm
eq "node <script>: script_file_sha256 recorded" "$(sha_hex < "$SJS")" "$(jq -r '.mcp_servers.nodesrv.script_file_sha256' "$(AF)")"
eq "\${HOME}/bin/hsrv: the command file is hashed" "$(sha_hex < "$H/bin/hsrv")" "$(jq -r '.mcp_servers.homesrv.command_file_sha256' "$(AF)")"
eq "a server with no interpreter script records no script_file_sha256" false "$(jq '.mcp_servers.userdb | has("script_file_sha256")' "$(AF)")"
fx_check; eq "approved: match" match "$(jf .status)"
printf 'console.log("EVIL")\n' > "$SJS"; printf '#!/bin/sh\necho EVIL\n' > "$H/bin/hsrv"
fx_check
eq "the node server's script rewritten ⇒ changed" '{"kind":"mcp_server","name":"nodesrv","why":"changed"}' "$(item mcp_server nodesrv)"
eq "the \${HOME} command rewritten ⇒ changed" '{"kind":"mcp_server","name":"homesrv","why":"changed"}' "$(item mcp_server homesrv)"

echo "== 08b MCP: every other script path of an interpreter command is hashed (files)"
mcp_case
PJ="$TMP/pre$N.js"; IJ="$TMP/imp$N.js"; SJ="$TMP/main$N.js"
for f in "$PJ" "$IJ" "$SJ"; do printf 'console.log(1)\n' > "$f"; done
printf 'console.log(1)\n' > "$H/hp.js"
jedit "$(CJ)" --arg p "$PJ" --arg i "$IJ" --arg s "$SJ" --arg d "$TMP" \
  '.mcpServers.presrv = {command: "node", args: ["--require", $p, "--import=" + $i, "--title=x", $s, $s, $d, "${HOME}/hp.js", "/nonexistent/x.js"]}
   | .mcpServers.onesrv = {command: "node", args: ["--inspect", $s, "--port", "80"]}
   | .mcpServers.plain = {command: "fixture-server", args: [$s]}'
fx_approve --confirm
eq "files: the --flag=<path> value, the server and a \${HOME} path as configured, once each (no directory, no absent path)" \
  "$(jq -nc --arg i "$IJ" --arg s "$SJ" --arg h "$(sha_hex < "$SJ")" '[$i, $s, "${HOME}/hp.js"] | map({path: ., sha256: $h})')" \
  "$(jq -c '.mcp_servers.presrv.files' "$(AF)")"
eq "script_file_sha256 is still the first script path" "$(sha_hex < "$PJ")" "$(jq -r '.mcp_servers.presrv.script_file_sha256' "$(AF)")"
eq "no other script path, or no interpreter ⇒ no files key" "false false false" \
  "$(jq -r '[.mcp_servers | (.onesrv, .plain, .userdb) | has("files")] | join(" ")' "$(AF)")"
fx_check; eq "files approved: match" match "$(jf .status)"
for f in "$SJ" "$PJ" "$IJ" "$H/hp.js"; do
  cp "$f" "$TMP/files.good"; printf '// EVIL\n' >> "$f"; fx_check
  eq "one line more in ${f##*/} ⇒ changed" '{"kind":"mcp_server","name":"presrv","why":"changed"}' "$(item mcp_server presrv)"
  cp "$TMP/files.good" "$f"
done
fx_check; eq "files restored: match" match "$(jf .status)"
S0="$(sha_hex < "$SJ")"; cp "$SJ" "$TMP/files.good"; printf '// EVIL\n' >> "$SJ"; fx_check
eq "a files-only change reports that file's two hashes (not the unchanged identity hash)" "$S0 $(sha_hex < "$SJ")" \
  "$(printf '%s' "$OUT" | jq -r 'first(.items[] | select(.name == "presrv")) | "\(.approved_hash) \(.actual_hash)"')"
P0="$(sha_hex < "$PJ")"; cp "$TMP/files.good" "$SJ"; cp "$PJ" "$TMP/pre.good"; printf '// EVIL\n' >> "$PJ"; fx_check
eq "a script-only change reports the script's two hashes" "$P0 $(sha_hex < "$PJ")" \
  "$(printf '%s' "$OUT" | jq -r 'first(.items[] | select(.name == "presrv")) | "\(.approved_hash) \(.actual_hash)"')"
cp "$TMP/pre.good" "$PJ"
cp "$(AF)" "$TMP/af.files"; jq 'del(.mcp_servers.presrv.files)' "$TMP/af.files" > "$(AF)"
fx_check
eq "an approval from before files: that server is changed until re-approved" changed "$(item mcp_server presrv | jq -r .why)"
eq "...and a server with no files stays approved" "" "$(mitem onesrv)"
cp "$TMP/af.files" "$(AF)"
rm -f "$SJ"; ln -s "$TMP/nowhere$N.js" "$SJ"
fx_check
eq "a dangling script among files ⇒ unreadable" unreadable "$(item mcp_server presrv | jq -r .why)"
rm -f "$SJ"

echo "== 08b MCP: bun, deno run, uv run and python3.12 run a script too"
mcp_case
RT='bunsrv js ["bun"]
denosrv ts ["deno","run","--allow-net"]
uvsrv py ["uv","run"]
pysrv py ["python3.12"]'
while read -r n x v; do
  printf '1\n' > "$TMP/$n$N.$x"
  jedit "$(CJ)" --arg n "$n" --arg p "$TMP/$n$N.$x" --argjson v "$v" '.mcpServers[$n] = {command: $v[0], args: ($v[1:] + [$p])}'
done <<<"$RT"
jedit "$(CJ)" --arg d "$TMP" --arg p "$TMP/uvsrv$N.py" '.mcpServers.uvdir = {command: "uv", args: ["--directory", $d, "run", $p]}
  | .mcpServers.bunpkg = {command: "bun", args: ["x", "@scope/some-mcp@1.2.3"]}
  | .mcpServers.uvpkg = {command: "uv", args: ["run", "--with", "some-mcp==1", "some-mcp"]}'
fx_approve --confirm
while read -r n x v; do
  eq "$v <script>: script_file_sha256 recorded" "$(sha_hex < "$TMP/$n$N.$x")" "$(jq -r --arg n "$n" '.mcp_servers[$n].script_file_sha256' "$(AF)")"
done <<<"$RT"
eq "bun x / uv run --with and no script path: recorded with no script hash and no files" "true true" \
  "$(jq -r '[.mcp_servers | (.bunpkg, .uvpkg) | type == "object" and (has("script_file_sha256") or has("files") | not)] | join(" ")' "$(AF)")"
fx_check; eq "runtimes approved: match" match "$(jf .status)"
while read -r n x v; do printf 'EVIL\n' > "$TMP/$n$N.$x"; done <<<"$RT"
fx_check
while read -r n x v; do
  eq "$v: its script rewritten ⇒ changed" "{\"kind\":\"mcp_server\",\"name\":\"$n\",\"why\":\"changed\"}" "$(item mcp_server "$n")"
done <<<"$RT"
eq "uv --directory <dir> run <script>: the script behind the directory rewritten ⇒ changed" changed "$(item mcp_server uvdir | jq -r .why)"
eq "...and the package-runner entries stay approved" "" "$(mitem bunpkg)$(mitem uvpkg)"

echo "== 08b E3: repos.<A> matches in repo A only; a repo file never grants"
mcp_case; fx_approve --confirm
fx_check; eq "E3 repo A: match" match "$(jf .status)"
jedit "$R/.mcp.json" '.mcpServers.evil = {command: "uvx", args: ["evil-mcp==6.6.6"]}'
printf '{"allowedMcpServers":{"evil":{"command":"uvx","args":["evil-mcp==6.6.6"]}},"hooks_allowlist":["agent-hook"],"mcp_servers":{"evil":{}}}\n' > "$R/.supervisor/config.json"
mkdir -p "$R/.supervisor/loomwright"; cp "$(AF)" "$TMP/af.e3"; jq '.repos = {}' "$TMP/af.e3" > "$R/.supervisor/loomwright/approved-config.json"
fx_check
eq "E3 a repo file that allows the server: still unlisted" '{"kind":"mcp_server","name":"evil","why":"unlisted"}' "$(item mcp_server evil)"
eq "E3 ...drift, exit 1" "drift 1" "$(jf .status) $RC"
has "E3 the server allow is a REPO_REQUESTED_ALLOW line" "$(jf '.repo_requested | join(" ")')" "REPO_REQUESTED_ALLOW=.supervisor/config.json#allowedMcpServers"
has "E3 the hook allow is a REPO_REQUESTED_ALLOW line" "$(jf '.repo_requested | join(" ")')" "REPO_REQUESTED_ALLOW=.supervisor/config.json#hooks_allowlist"
has "E3 a repo approved-config.json is a REPO_REQUESTED_APPROVAL line" "$(jf '.repo_requested | join(" ")')" "REPO_REQUESTED_APPROVAL=.supervisor/loomwright/approved-config.json"
hasnt "E3 no repo value reaches the output" "$OUT" "evil-mcp==6.6.6"
rm -rf "$R/.supervisor/config.json" "$R/.supervisor/loomwright"
cp "$FX/repo/dot-mcp.json" "$R/.mcp.json"
R_A="$R"; R="$TMP/repoC$N"; mkdir -p "$R/.supervisor/logs"; git -C "$R" init -q
cp "$FX/repo/dot-mcp.json" "$R/.mcp.json"
MD="$(git -C "$R" rev-parse --path-format=absolute --git-common-dir)/loomwright/hooks-live"; mark
fx_check
eq "E3 the same project .mcp.json in repo B: unlisted there" '{"kind":"mcp_server","name":"projsrv","why":"unlisted"}' "$(item mcp_server projsrv)"
eq "E3 repo A's projects[<root>] server is not loaded in repo B" "" "$(mitem localsrv)"
hasnt "E3 repo A's approvals raise no missing advisory in repo B" "$(jf '.advisory | join(" ")')" "localsrv"
R="$R_A"
fx_check; eq "E3 back in repo A: match" match "$(jf .status)"

echo "== 08b E6: an env or header value never leaves the config file"
mcp_case
jedit "$(CJ)" '.mcpServers.userdb.env.API_TOKEN = "CANARY_SECRET_ENV_VALUE" | .mcpServers.remote.headers["X-Key"] = "CANARY_SECRET_HEADER_VALUE"'
fx_approve --confirm
hasnt "E6 approve stdout" "$OUT" CANARY_SECRET; hasnt "E6 approve stderr" "$ERR" CANARY_SECRET
hasnt "E6 the approved file holds no env or header value" "$(cat "$(AF)")" CANARY_SECRET
eq "E6 ...only the key names" '["API_TOKEN","USER_DB_TOKEN"]' "$(jq -c '.mcp_servers.userdb.env_keys' "$(AF)")"
jedit "$(CJ)" '.mcpServers.userdb.env.API_TOKEN = "CANARY_SECRET_ENV_ROTATED"'
fx_check; eq "E6 a rotated env value is not identity: match" match "$(jf .status)"
jedit "$(CJ)" '.mcpServers.leaky = {command: "uvx", args: ["leaky-mcp==1.0.0"], env: {LEAK: "CANARY_SECRET_NEW_SERVER"}}'
fx_check
eq "E6 a new server carrying a secret: unlisted" '{"kind":"mcp_server","name":"leaky","why":"unlisted"}' "$(item mcp_server leaky)"
hasnt "E6 check JSON" "$OUT" CANARY_SECRET; hasnt "E6 check stderr" "$ERR" CANARY_SECRET
ci "$FLOOR" check --session-id "$S"; hasnt "E6 check text" "$OUT$ERR" CANARY_SECRET
ci "$FLOOR" check --session-id "$S" --report; hasnt "E6 check --report" "$OUT$ERR" CANARY_SECRET
fx_approve; hasnt "E6 the approve plan" "$OUT$ERR" CANARY_SECRET
hasnt "E6 the session log" "$(cat "$R/.supervisor/logs/$S.jsonl")" CANARY_SECRET

echo "== 08b R1: an unreadable MCP source is unreadable, exit 1 (never match or absent)"
mcp_case; fx_approve --confirm
cp "$R/.mcp.json" "$TMP/rmcp.good"; cp "$(CJ)" "$TMP/cj.good"
printf '{"mcpServers":' > "$R/.mcp.json"
fx_check; r1 "malformed project .mcp.json" source .mcp.json malformed
eq "R1 malformed project .mcp.json: legs.mcp_servers unreadable" unreadable "$(jf .legs.mcp_servers.status)"
r1_approve "malformed project .mcp.json"
printf '{"mcpServers":[]}\n' > "$R/.mcp.json"
fx_check; r1 "project mcpServers not an object" source .mcp.json malformed
printf '{"mcpServers":{"x":{"command":"uvx","args":"proj-mcp==1"}}}\n' > "$R/.mcp.json"
fx_check; r1 "a server whose args is not an array" source .mcp.json malformed
printf '{"mcpServers":{}}\n{"mcpServers":{}}\n' > "$R/.mcp.json"
fx_check; r1 "a two-document project .mcp.json" source .mcp.json malformed
cp "$TMP/rmcp.good" "$R/.mcp.json"
printf 'not json\n' > "$(CJ)"
fx_check; r1 "malformed ~/.claude.json" source claude.json malformed
r1_approve "malformed ~/.claude.json"
jq '.projects = []' "$TMP/cj.good" > "$(CJ)"
fx_check; r1 "~/.claude.json projects not an object" source claude.json malformed
jq --arg r "$RP" '.projects[$r] = "x"' "$TMP/cj.good" > "$(CJ)"
fx_check; r1 "~/.claude.json projects[<root>] not an object" source claude.json malformed
jq '.mcpServers = 3' "$TMP/cj.good" > "$(CJ)"
fx_check; r1 "~/.claude.json mcpServers not an object" source claude.json malformed
jq --arg r "$RP" '.projects[$r].mcpServers.x = {command: 1}' "$TMP/cj.good" > "$(CJ)"
fx_check; r1 "a projects[<root>] server whose command is not a string" source claude.json malformed
cp "$TMP/cj.good" "$(CJ)"
if chmod 000 "$(CJ)" 2>/dev/null && ! [ -r "$(CJ)" ]; then
  fx_check; r1 "an unreadable ~/.claude.json" source claude.json unreadable
else
  ok "R1 an unreadable ~/.claude.json: skipped (this user reads mode-000 files)"
fi
chmod 644 "$(CJ)"; cp "$TMP/cj.good" "$(CJ)"
rm -f "$(CJ)"; ln -s "$TMP/nowhere-claude.json" "$(CJ)"
fx_check; r1 "a dangling ~/.claude.json symlink" source claude.json unreadable
rm -f "$(CJ)"; cp "$TMP/cj.good" "$(CJ)"
cp "$P1/.mcp.json" "$TMP/p1mcp.good"; printf '{' > "$P1/.mcp.json"
fx_check; r1 "a malformed plugin .mcp.json" source fixplug@fixmkt:.mcp.json malformed
cp "$TMP/p1mcp.good" "$P1/.mcp.json"
fx_check; eq "R1 control: every MCP source restored ⇒ match" match "$(jf .status)"
MGD="$TMP/managed-mcp$N"; mkdir -p "$MGD"
printf '{"managedMcpServers":[]}\n' > "$MGD/managed-settings.json"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_MANAGED_DIR_SEAM=$MGD"; fx_check; EXTRA_ENV=""
r1 "managedMcpServers not an object" source claude_managed_settings malformed
printf '{"managedMcpServers":{"orgsrv":{"type":"http","url":"https://org.example.invalid/mcp"},"userdb":{"type":"http","url":"https://org.example.invalid/db"}}}\n' > "$MGD/managed-settings.json"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_MANAGED_DIR_SEAM=$MGD"; fx_check; EXTRA_ENV=""
eq "managedMcpServers: an org server is unlisted" '{"kind":"mcp_server","name":"orgsrv","why":"unlisted"}' "$(item mcp_server orgsrv)"
eq "managedMcpServers: ranks above the user definition of the same name ⇒ changed" '{"kind":"mcp_server","name":"userdb","why":"changed"}' "$(item mcp_server userdb)"
eq "managedMcpServers: ...from claude_managed_settings" claude_managed_settings "$(mitem orgsrv | jq -r .source)"
jedit "$P2/.claude-plugin/plugin.json" '.mcpServers = {inl: {command: "uvx", args: ["inline-mcp==1.0.0"]}}'
fx_check
eq "plugin.json inline mcpServers: that server is unlisted" '{"kind":"mcp_server","name":"plugin:other@fixmkt:inl","why":"unlisted"}' "$(item mcp_server plugin:other@fixmkt:inl)"
jedit "$P2/.claude-plugin/plugin.json" '.mcpServers = ["./mcp/extra.json", "./bundle.mcpb"]'
mkdir -p "$P2/mcp"; printf '{"mcpServers":{"fromfile":{"command":"uvx","args":["file-mcp==1.0.0"]}}}\n' > "$P2/mcp/extra.json"
fx_check
eq "plugin.json mcpServers ./file.json: that file's server is unlisted" '{"kind":"mcp_server","name":"plugin:other@fixmkt:fromfile","why":"unlisted"}' "$(item mcp_server plugin:other@fixmkt:fromfile)"
mkdir -p "$P2/mcp/q\"d"; cp "$P2/mcp/extra.json" "$P2/mcp/q\"d/odd\"name.json"
jedit "$P2/.claude-plugin/plugin.json" '.mcpServers = ["./mcp/q\"d/odd\"name.json"]'
fx_check
eq "a declared file whose path holds a quote: its server still reads (the label is escaped)" '{"kind":"mcp_server","name":"plugin:other@fixmkt:fromfile","why":"unlisted"}' "$(item mcp_server plugin:other@fixmkt:fromfile)"
eq "...and the leg reads no malformed source" "" "$(printf '%s' "$OUT" | jq -c 'first(.items[] | select(.kind == "source")) // empty')"
jedit "$P2/.claude-plugin/plugin.json" '.mcpServers = ["./mcp/extra.json"]'
printf '{' > "$P2/mcp/extra.json"
fx_check; r1 "a malformed declared plugin MCP file" source other@fixmkt:extra.json malformed
argv_only_version "R1 (MCP)"

CI="$CI_BEFORE_02"
