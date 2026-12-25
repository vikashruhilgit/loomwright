# config-integrity.d/mcp.sh — the `mcp_server` leg of config-integrity.sh and its pinned-launcher rule
# (`mcp_entry_unpinned`). Sourced by config-integrity.sh (listed by name there, never globbed); needs
# sources.sh and plugins.sh (`_ci_bad`, `_ci_settings_bad`) and runs after the plugin leg (CI_LEGS
# order), whose loaded roots it reads through `ci_leg_items_of plugins`. Defines functions only and
# runs nothing at source time. The leg contract is config-integrity.sh's header §LEGS; the sources it
# reads are its §SURFACE TABLE rows. It reads config files only: it never runs `claude mcp …` (`claude
# mcp get` health-checks, which starts the server it would judge) and never starts a server.
#
# Bash 3.2 / BSD-safe: no namerefs, mapfile, associative arrays or GNU-only flags.

# ci_mcp_jq_defs — the jq definitions of the MCP leg.
#   srvok / mapok  the shape a server entry / a server map must have (else its source reads malformed)
#   ident          the identity compared (with the command file's hash): transport, command, args, url,
#                  headersHelper. `env` and `headers` values are never read: only their key names are kept
#   unpinned       THE PINNED-LAUNCHER RULE: true when the command (its basename, lower-cased, a `.cmd` /
#                  `.exe` / `.bat` / `.ps1` suffix dropped) is a package runner — npx, pnpx, bunx, `bun x`,
#                  `npm exec`, `npm x`, `pnpm dlx`, `yarn dlx` (node) or uvx, `uv tool run`, `pipx run`
#                  (python), each subcommand found after any global flags (`after`) — and a package spec
#                  carries no exact version. The specs are every value of the runner's package flag (`-p` /
#                  `--package`; `--from` / `--spec`), else its first argument that is no flag and no known
#                  flag's value; for python every `--with` / `-w` spec too (comma lists split), and a
#                  `--with-requirements` file is never judged pinned. `uv run` is a runner only through its
#                  `--with` specs (each must be pinned). Exact = `pkg@N.N.N[-pre]` (node, scoped
#                  `@s/pkg@N.N.N` too) or `pkg==N[.N…]` / `pkg@N[.N…]` (python). A flag this list does not
#                  know reads as a boolean, so a misread spec refuses (fail closed), never records.
#   cmdpath        the command file hashed (`command_file_sha256`): the command with
#                  the plugin-root and project-dir variables and `${HOME}` expanded, when absolute
#   mcpinterp      a command that runs a script argument: sources.sh `isinterp` on the command's `lname`,
#                  plus bun, deno, uv and a versioned python / node / ruby / perl (`python3.12`). Wider for
#                  this leg only: the hook leg names its items through `isinterp`, and hashes every
#                  absolute word of a command anyway
#   scriptpath     for an interpreter command (`mcpinterp`), the script it runs, hashed
#                  (`script_file_sha256`): its first `scriptish` argument that expands to an absolute path
#   morepaths      for an interpreter command, every OTHER argument, or value of a `--flag=<value>`
#                  argument, that is `scriptish` and expands to an absolute path, in order, once each:
#                  `{w: <the word as configured>, p: <the path hashed>}`. A flag's value can come before
#                  the script (`node --require /p/preload.js /p/server.js`), so scriptpath alone may name
#                  the preload; these are hashed into `files`
ci_mcp_jq_defs() {
  printf '%s' '
def srvok: type == "object"
  and ((.command // "") | type) == "string" and ((.url // "") | type) == "string"
  and ((.type // "") | type) == "string" and ((.headersHelper // "") | type) == "string"
  and ((.args // []) | type) == "array" and ([(.args // [])[] | type == "string"] | all)
  and ((.env // {}) | type) == "object" and ((.headers // {}) | type) == "object";
def mapok: type == "object" and ([.[] | srvok] | all);
def ident: {transport: ((.type // (if (.url // null) != null then "http" else "stdio" end))
                        | if . == "streamable-http" then "http" else . end),
            command: (.command // null), args: (.args // []), url: (.url // null),
            headers_helper: (.headersHelper // null)};
def lname: split("/") | (last // "") | split("\\") | (last // "") | ascii_downcase | sub("\\.(cmd|exe|bat|ps1)$"; "");
def after($v; $seq): ($seq | length) as $n
  | first(range(1; ($v | length) - $n + 1) as $j | select($v[$j:$j + $n] == $seq)
          | select([range(1; $j) as $i | ($v[$i] | startswith("-")) or ($v[$i - 1] | startswith("-"))] | all)
          | $v[$j + $n:]) // null;
def runner: ([.command // ""] + (.args // [])) as $v | ($v[0] | lname) as $c
  | def rr($f; $r): if $r == null then null else {f: $f, r: $r} end;
    if $c == "npx" or $c == "bunx" or $c == "pnpx" then rr("node"; $v[1:])
    elif $c == "bun" then rr("node"; after($v; ["x"]))
    elif $c == "npm" then rr("node"; after($v; ["exec"]) // after($v; ["x"]))
    elif $c == "pnpm" or $c == "yarn" then rr("node"; after($v; ["dlx"]))
    elif $c == "uvx" then rr("py"; $v[1:])
    elif $c == "uv" then (after($v; ["tool", "run"]) as $t
      | if $t != null then rr("py"; $t) else rr("uvrun"; after($v; ["run"])) end)
    elif $c == "pipx" then rr("py"; after($v; ["run"]))
    else null end;
def specs($f): . as $a
  | (if $f == "node" then ["-p", "--package"] else ["--from", "--spec"] end) as $sf
  | (if $f == "node" then [] else ["--with", "-w"] end) as $wf
  | (if $f == "node" then ["-c", "--call", "--registry", "--cache", "--userconfig", "--prefix", "-w", "--workspace"]
     else ["--python", "-p", "--with-editable", "--index", "--index-url",
           "--default-index", "--extra-index-url", "-i", "--pip-args", "-c", "--constraints", "--overrides",
           "--python-preference", "--cache-dir", "--directory", "--project", "--config-file", "--env-file",
           "--suffix"] end) as $vf
  | reduce range(0; $a | length) as $i ({s: [], w: [], p: null, skip: false, bad: false};
      if .p != null then .
      elif .skip then .skip = false
      else $a[$i] as $w
        | if ($sf | any(. == $w)) then .s += [$a[$i + 1] // ""] | .skip = true
          elif ($sf | any(. as $x | $w | startswith($x + "="))) then .s += [$w | sub("^[^=]*="; "")]
          elif ($wf | any(. == $w)) then .w += [($a[$i + 1] // "") | split(",")[]] | .skip = true
          elif ($wf | any(. as $x | $w | startswith($x + "="))) then .w += [$w | sub("^[^=]*="; "") | split(",")[]]
          elif $f != "node" and ($w == "--with-requirements" or ($w | startswith("--with-requirements="))) then
            .bad = true | .skip = ($w == "--with-requirements")
          elif ($vf | any(. == $w)) then .skip = true
          elif ($w | startswith("-")) then .
          else .p = $w end end)
  | if .bad then null
    elif $f == "uvrun" then .w
    else ((if (.s | length) > 0 then .s elif .p != null then [.p] else [] end) + .w) end;
def pinned($f): if $f == "node"
  then test("^(@[A-Za-z0-9._-]+/)?[A-Za-z0-9._-]+@[0-9]+\\.[0-9]+\\.[0-9]+([-+][0-9A-Za-z.+-]+)?$")
  else test("^[A-Za-z0-9._-]+(\\[[A-Za-z0-9._,-]+\\])?(==|@)[0-9]+(\\.[0-9]+)*([A-Za-z0-9.+!_-]*)$") end;
def unpinned: runner as $r
  | if $r == null then false
    else ($r.r | specs($r.f)) as $s
      | if $s == null then true
        elif ($s | length) == 0 then $r.f != "uvrun"
        else ($s | any(pinned($r.f) | not)) end end;
def mexp($pr; $root; $home): (if $pr != "" then gsub("\\$\\{CLAUDE_PLUGIN_ROOT\\}"; $pr) else . end)
  | (if $root != "" then gsub("\\$\\{CLAUDE_PROJECT_DIR(:-[^}]*)?\\}"; $root) else . end)
  | (if $home != "" then gsub("\\$\\{HOME(:-[^}]*)?\\}"; $home) else . end);
def abspath: if startswith("/") | not then "" elif unsafe then "!" else . end;
def cmdpath($pr; $root; $home): (.command // "") | mexp($pr; $root; $home) | abspath;
def mcpinterp: lname | isinterp or . == "bun" or . == "deno" or . == "uv"
  or test("^(python|node|ruby|perl)[0-9]+(\\.[0-9]+)*$");
def scriptpath($pr; $root; $home): if (.command // "") | mcpinterp
  then (first((.args // [])[] | select(scriptish) | mexp($pr; $root; $home) | select(startswith("/"))) // "") | abspath
  else "" end;
def morepaths($pr; $root; $home): if (.command // "") | mcpinterp
  then scriptpath($pr; $root; $home) as $sp
    | reduce ((.args // [])[] | if startswith("-") then (select(contains("=")) | sub("^[^=]*="; "")) else . end
              | select(scriptish)) as $w ([];
        ($w | mexp($pr; $root; $home)) as $p
        | if ($p | startswith("/")) and $p != $sp and (any(.[]; .p == $p) | not) then . + [{w: $w, p: $p}] else . end)
  else [] end;
def smap: if type == "object" and has("mcpServers") then .mcpServers else . end;
'
}

# _ci_mcp_plugin_docs <plugin root> <name tok> — sets CI_MCP_DOCS to the comma-joined `{label, doc}` server-map candidates of a
# loaded plugin, in load order: `.mcp.json` at its root, then what `plugin.json` `mcpServers` declares
# (an inline map, or `./…json` files, alone or in an array). An `.mcpb` / `.dxt` bundle or a bundle URL
# is out of reach (a bundle file under the root is covered by the plugin's content hash). A file that
# is present but unreadable or malformed is a `source` finding named `<label>`.
CI_MCP_DOCS=""
_ci_mcp_plugin_docs() {
  local pr="$1" pn="$2" out="" rc rel f lbl decl body="" js
  CI_MCP_DOCS=""
  ci_json_obj "$pr/.mcp.json"; rc=$?
  case "$rc" in
    0) out="{\"label\":\".mcp.json\",\"doc\":$CI_JSON}" ;;
    3) ;;
    1) _ci_bad source "$(ci_name_tok "$pn:.mcp.json")" unreadable ;;
    *) _ci_bad source "$(ci_name_tok "$pn:.mcp.json")" malformed ;;
  esac
  [ -f "$pr/.claude-plugin/plugin.json" ] || { CI_MCP_DOCS="$out"; return 0; }
  # Only a manifest whose text names mcpServers is parsed (a builtin read: no process for the common
  # case, none). The plugin leg already read this manifest's readability through its content hash.
  IFS= read -r -d '' body < "$pr/.claude-plugin/plugin.json" 2>/dev/null
  case "$body" in *'"mcpServers"'*) ;; *) CI_MCP_DOCS="$out"; return 0 ;; esac
  ci_json_obj "$pr/.claude-plugin/plugin.json"; rc=$?
  [ "$rc" = 0 ] || { _ci_bad source "$(ci_name_tok "$pn:plugin.json")" malformed; CI_MCP_DOCS="$out"; return 0; }
  decl="$(printf '%s' "$CI_JSON" | jq -r "$(ci_jq_defs)"'.mcpServers as $m
    | if $m == null then empty
      elif ($m | type) == "object" then "I\t" + ({mcpServers: $m} | tojson)
      else (if ($m | type) == "array" then $m[] else $m end)
        | if type == "object" then "I\t" + ({mcpServers: .} | tojson)
          elif type == "string" and test("^\\./.*\\.json$") and (unsafe | not) and (test("(^|/)\\.\\.(/|$)") | not) then "F\t" + .
          elif type == "string" and test("(\\.mcpb|\\.dxt)$") then empty
          else "X\t" end end' 2>/dev/null)" || decl="X$CI_TAB"
  while IFS="$CI_TAB" read -r rc rel; do
    case "$rc" in
      I) out="${out:+$out,}{\"label\":\"plugin.json\",\"doc\":$rel}" ;;
      F) f="$pr/${rel#./}"; lbl="$(ci_name_tok "$pn:${rel##*/}")"
         ci_json_obj "$f"
         case $? in
           # The label is the file's basename (the finding's name), escaped: the path is user config.
           0) if js="$(ci_json_str "${rel##*/}")"; then out="${out:+$out,}{\"label\":$js,\"doc\":$CI_JSON}"
              else _ci_bad source "$lbl" unreadable; fi ;;
           2) _ci_bad source "$lbl" malformed ;;
           *) _ci_bad source "$lbl" unreadable ;;
         esac ;;
      X) _ci_bad source "$(ci_name_tok "$pn:plugin.json")" malformed ;;
    esac
  done <<CI_EOF
$decl
CI_EOF
  CI_MCP_DOCS="$out"
}

# ------------------------------------------------------------------------------------- mcp_server leg
# Configured set (config-integrity.sh §SURFACE TABLE): `~/.claude.json` `mcpServers` (user) and
# `projects[<root>].mcpServers` (local), the project `<root>/.mcp.json`, `managedMcpServers` in a
# managed settings file, and each loaded plugin's servers. The same name in several of the first four
# is ONE server, the highest-precedence definition (managed > local > project > user), as the MCP docs
# say; a plugin's server is its own item `plugin:<plugin id>:<server>`. `type: "sdk"` entries never
# load from config and are skipped. A server from the project `.mcp.json`, from `projects[<root>]`, or
# of a project-scoped plugin is project-scoped (`repos.<repo-key>.mcp_servers`). Honest limits: a
# `managed-mcp.json` (exclusive control) and `allowedMcpServers` / `deniedMcpServers` /
# `disabledMcpServers` are not applied, so the judged set is a superset of what loads (it can only add
# refusals); a relative `command` path is not resolved (no command file hash); an interpreter
# command's script is hashed only when its `scriptish` argument expands to an absolute path; its other
# `morepaths` files are hashed into `files: [{path, sha256}…]` (`path` the word as configured, so a lane
# clone's own project dir is no difference; a path naming no regular file left out; the key left out
# when none), but only the first CI_MCP_NP - 2 paths; a data file named there is hashed like a script,
# so it reads changed once the server writes it; a path glued to a short flag (`-r/p/x.rb`) is not read.
# Not covered, so a rewritten script still reads match: a relative script path (`uv --directory /p run
# server.py`), a script named by a URL (`file://` too), and any script run by a command outside
# `mcpinterp` (`tsx`, `java`, `env node …`), whose own file is hashed only when its path is absolute.
CI_MCP_NP=8
ci_leg_mcp_servers_collect() {
  local root="$1" rootp="" skip f rc cj="null" pj="null" plugs="" line pn ps pr js tmp rec out k n w
  CI_LEG_ITEMS=""; CI_LEG_BAD=""
  [ -n "$root" ] && rootp="$(cd "$root" 2>/dev/null && pwd -P)"
  ci_read_settings "$root"
  _ci_settings_bad "$(ci_jq_defs)$(ci_mcp_jq_defs) .source == \"claude_managed_settings\" and (.doc | has(\"managedMcpServers\")) and ((.doc.managedMcpServers | mapok) | not)"; skip="$CI_SKIP"
  # ~/.claude.json: one jq reads only the two keys judged (the file can be large).
  f="${HOME:-}/.claude.json"
  if [ -z "${HOME:-}" ]; then :
  elif [ ! -e "$f" ] && [ ! -L "$f" ]; then :
  elif [ -f "$f" ] && [ -r "$f" ]; then
    cj="$(jq -c -s --arg r "$root" --arg rp "$rootp" '
      if length == 1 and (.[0] | type) == "object" then .[0]
        | ((.projects // {}) | if type == "object" then (.[$r] // .[$rp] // {}) else null end) as $p
        | if $p == null or ($p | type) != "object" then empty
          else {user: (.mcpServers // {}), local: ($p.mcpServers // {})} end
      else empty end' "$f" 2>/dev/null)" || cj=""
    [ -n "$cj" ] || { _ci_bad source claude.json malformed; cj="null"; }
  else _ci_bad source claude.json unreadable; fi
  if [ -n "$root" ]; then
    ci_json_obj "$root/.mcp.json"; rc=$?
    case "$rc" in
      0) pj="$CI_JSON" ;; 3) ;;
      1) _ci_bad source .mcp.json unreadable ;;
      *) _ci_bad source .mcp.json malformed ;;
    esac
  fi
  # The loaded plugin roots (the plugin leg's items): `<i>\t<scope>\t<install_path>` (a path holding a
  # control character never reaches the shell: that plugin's servers read unreadable).
  # `<i>\t<scope>\t<name tok>\t<install_path>`; a path holding a control character never reaches the
  # shell (that plugin's servers read unreadable).
  while IFS="$CI_TAB" read -r k ps pn pr; do
    [ -n "$k" ] || continue
    if [ "$pr" = "!" ] || ! pr="$(cd "$pr" 2>/dev/null && pwd -P)" || ! js="$(ci_json_str "$pr")"; then
      _ci_bad source "$(ci_name_tok "$pn:.mcp.json")" unreadable; continue
    fi
    # Never in $( ): _ci_mcp_plugin_docs records its findings in CI_LEG_BAD.
    _ci_mcp_plugin_docs "$pr" "$pn"
    plugs="${plugs:+$plugs,}{\"i\":$k,\"scope\":\"$ps\",\"root\":$js,\"docs\":[$CI_MCP_DOCS]}"
  done <<CI_EOF
$(ci_leg_items_of plugins | jq -r "$(ci_jq_defs)"' to_entries[] | "\(.key)\t\(.value.scope)\t\(.value.name | tok)\t\(.value.record.install_path | if unsafe then "!" else . end)"' 2>/dev/null)
CI_EOF
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/ci-mcp.XXXXXX" 2>/dev/null)" || { _ci_bad tool mktemp failed; return 0; }
  rec="$tmp/rec"
  # One jq: validate every map, pick the effective definitions, emit the header record (bad findings +
  # entries) then, per entry, its identity text and its CI_MCP_NP paths: the command, the script, then
  # `morepaths` ("" padded), each CI_RS-terminated.
  if ! jq -j -n --argjson s "$CI_SETTINGS" --argjson skip "$skip" --argjson cj "$cj" --argjson pj "$pj" \
      --argjson plugs "[$plugs]" --argjson pitems "$(ci_leg_items_of plugins)" --arg root "$root" --arg home "${HOME:-}" \
      --argjson np "$CI_MCP_NP" "$(ci_jq_defs)$(ci_mcp_jq_defs)"'
    def ents($m; $src; $scope; $p; $pr): $m | to_entries[] | select((.value.type // "") != "sdk")
      | {name: .key, src: $src, scope: $scope, p: $p, pr: $pr, srv: .value};
    ([] + (if $cj != null and ($cj.user | mapok | not) then ["source\tclaude.json\tmalformed"] else [] end)
        + (if $cj != null and ($cj.local | mapok | not) then ["source\tclaude.json\tmalformed"] else [] end)
        + (if $pj != null and ($pj | smap | mapok | not) then ["source\t.mcp.json\tmalformed"] else [] end)
        + [$plugs[] | ($pitems[.i].name) as $pn | .docs[] | select(.doc | smap | mapok | not)
           | "source\t" + ("\($pn):\(.label)" | tok) + "\tmalformed"]) as $bad
    | ($s | map(select(.source == "claude_managed_settings" and (.source as $x | ($skip | any(. == $x)) | not)))
       | map(.doc.managedMcpServers // {}) | add // {}) as $mg
    | ([ (if $cj != null and ($cj.user | mapok) then ents($cj.user; "claude_user_mcp"; "global"; 1; "") else empty end),
         (if $pj != null and ($pj | smap | mapok) then ents($pj | smap; "project_mcp_json"; "repo"; 2; "") else empty end),
         (if $cj != null and ($cj.local | mapok) then ents($cj.local; "claude_local_mcp"; "repo"; 3; "") else empty end),
         ents($mg; "claude_managed_settings"; "global"; 4; "") ]
       | group_by(.name) | map(max_by(.p))) as $named
    | ([ $plugs[] | . as $pl | ($pitems[.i].name) as $pn
         | ([.docs[] | select(.doc | smap | mapok) | .doc | smap] | add // {}) as $m
         | ents($m; "plugin_mcp"; $pl.scope; 0; $pl.root) | .name = "plugin:\($pn):\(.name)" | . + {plugin: $pn} ]) as $pls
    | ($named + $pls | map(. as $e | .more = ($e.srv | morepaths($e.pr; $root; $home))[0:$np - 2])) as $all
    | ({bad: $bad,
        ents: [$all[] | {name, scope, more: [.more[].w],
                 refuse: (if .srv | unpinned then "mcp_entry_unpinned" else null end),
                 record: ({source: .src} + (if .plugin then {plugin: .plugin} else {} end) + (.srv | ident)
                          + {env_keys: ((.srv.env // {}) | keys), header_keys: ((.srv.headers // {}) | keys)})}]}
       | tojson + "\u001e"),
      ($all[] | (.srv | ident | tojson) + "\u001e", (.pr as $pr | .srv | cmdpath($pr; $root; $home), scriptpath($pr; $root; $home)) + "\u001e",
                (([.more[].p | abspath] + [range(0; $np) | ""])[0:$np - 2][] + "\u001e"))' \
      > "$rec" 2>/dev/null; then
    rm -rf "$tmp"; _ci_bad source mcp_servers malformed; return 0
  fi
  if ! ci_hash_stream "$rec" "$tmp" $((1 + CI_MCP_NP)) "$CI_MCP_NP"; then rm -rf "$tmp"; _ci_bad tool sha256 failed; return 0; fi
  rm -rf "$tmp"
  out="$(jq -r -n --argjson d "$CI_HS_HEAD" --argjson ih "$CI_HS_TEXT" --argjson fh "$CI_HS_FILE" \
      --argjson np "$CI_MCP_NP" "$(ci_jq_defs)"'
    ($d.bad[] | "B\t" + .),
    ($d.ents | to_entries[] | .key as $i | .value as $e
     | ($fh[$i * $np:($i + 1) * $np]) as $f | $f[0] as $cf | $f[1] as $sf
     | if $f | any(. == "!") then "B\tmcp_server\t" + ($e.name | tok) + "\tunreadable"
       else ([range(2; $np) as $j | select($f[$j] != null) | {path: $e.more[$j - 2], sha256: $f[$j]}]) as $more
       | "I\t" + ({name: $e.name, scope: $e.scope,
                      cmp: ["transport", "command", "args", "url", "headers_helper", "command_file_sha256",
                            "script_file_sha256", "files"],
                      hash_key: "identity_sha256", out: {source: $e.record.source},
                      record: ($e.record + {command_file_sha256: $cf, identity_sha256: $ih[$i]}
                               + (if $sf != null then {script_file_sha256: $sf} else {} end)
                               + (if ($more | length) > 0 then {files: $more} else {} end))}
                     + (if $e.refuse != null then {refuse: $e.refuse} else {} end) | tojson) end)' 2>/dev/null)" \
    || { _ci_bad tool jq failed; return 0; }
  while IFS="$CI_TAB" read -r k n w rc; do
    case "$k" in
      B) _ci_bad "$n" "$w" "$rc" ;;
      I) CI_LEG_ITEMS="${CI_LEG_ITEMS:+$CI_LEG_ITEMS,}$n" ;;
    esac
  done <<CI_EOF
$out
CI_EOF
  return 0
}
