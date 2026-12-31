# config-integrity.d/review.sh — `config-integrity.sh review`: everything `approve` would change, as one JSON
# document a program shows the owner, plus one fingerprint (`review_id`) of what was reviewed. Sourced by
# config-integrity.sh (listed by name there, never globbed); needs every other part. Defines functions only
# and runs nothing at source time. The document's keys: docs/result-schemas/config-integrity.md
# §"The review document" (CONFIG_INTEGRITY_REVIEW v1).
#
# READ-ONLY: its only files are its own temp files under TMPDIR, removed before it exits. It approves nothing.
#
# THE RULES THIS FILE KEEPS
#   - A changed line is untrusted text. It is printed only outside a session (the CI_SESSION_ENV test `diff`
#     uses); inside one the document holds names and counts, and no `review_id`.
#   - The lines shown are the bytes fingerprinted: a file is copied first, the copy must hash to the value the
#     fingerprint holds, and the lines come from that copy. A file that moved meanwhile is `unreadable`.
#   - Nothing left out is silent: `not_shown` names the reason and `lines_omitted` the count.
#   - `ci_review_id` is the ONE definition of the fingerprint, so whoever approves by it recomputes it here.
#
# Bash 3.2 / BSD-safe: no namerefs, mapfile, associative arrays or GNU-only flags.

CI_REVIEW_MAX_BYTES=1048576   # a file larger than this is named, never printed
CI_REVIEW_MAX_LINES=2000      # added (and removed) lines printed per change
CI_REVIEW_MAX_CHARS=2000      # characters printed per line

# ci_review_id — the fingerprint, from the legs and instruction rows collected in this process: the SHA-256 of
# one canonical JSON document (sorted keys and arrays) of the project root, the repo key, every leg item
# (its record, and why approve would leave it out) and every covered instruction file (scope, path, hash,
# type, via_git). So it moves when anything `check` compares moves, whatever the approved file says.
# Left out, each because it changes by itself and no check compares it: the CLI version, a marketplace's
# `manifest_sha256` and this project's auto memory (report-only). Prints nothing + 1 on any failure.
ci_review_id() { # <root> <repo key>
  local rootp doc
  rootp="$(cd "$1" 2>/dev/null && pwd -P)" && [ -n "$rootp" ] || return 1
  [ -n "$CI_INSTR_T" ] && [ -f "$CI_INSTR_T/rows" ] || return 1
  doc="$({ sed -e '/^$/d' -e "s/^/L$CI_TAB/" <<<"$CI_LEG_ALL"; cat "$CI_INSTR_T/rows"; } \
    | jq -n -R -S -c --arg root "$rootp" --arg key "$2" '
      [inputs | split("\t")] as $L
      | (reduce ($L[] | select(.[0] == "H")) as $x ({}; .[$x[1]] = $x[2])) as $h
      | (reduce ($L[] | select(.[0] == "V")) as $x ({}; .[$x[1]] = $x[2])) as $v
      | {format: 1, project: $root, repo_key: $key,
         legs: ([$L[] | select(.[0] == "L") | .[1] as $leg | (.[3:] | join("\t") | fromjson)[]
                 | {leg: $leg, name, scope, refuse: (.refuse // null), record: (.record | del(.manifest_sha256))}]
                | sort_by(.leg, .scope, .name)),
         scopes: ([$L[] | select(.[0] == "S") | .[1:3]] | sort),
         files: ([$L[] | select(.[0] == "R" and .[6] != "r")
                  | if .[4] == "ok" and ($h[.[1]] | type) == "string" then [.[2], .[3], $h[.[1]], .[5], ($v[.[1]] // "-")]
                    else error("unread") end] | sort)}' 2>/dev/null)" && [ -n "$doc" ] || return 1
  printf '%s' "$doc" | ci_sha256_stdin
}

# _ci_review_jq_defs — the text rules, one place for file lines and config values.
#   shown     a string with every character that is no letter, mark, number, punctuation, symbol, space or
#             tab (controls, bidi and zero-width marks, odd spaces, blank fillers, variation selectors) as
#             its UTF-8 bytes `\xHH`: what the owner reads is what is there
#   unhex     a line of _ci_instr_esc (printable ASCII, `\xHH` for the rest) back to text, then `shown`; a byte
#             that is no valid UTF-8 stays `\xHH`
#   masks     the `[start, end)` character spans that may hold a key, a token or a password, merged. A hint for
#             the screen, never a promise: a secret in plain words is not found (the honest limit)
#   line      one printed line `{text, masked[, cut: true]}`
_ci_review_jq_defs() {
  printf '%s' '
def hex2: . as $n | "0123456789abcdef" as $d | $d[($n / 16 | floor):($n / 16 | floor) + 1] + $d[$n % 16:$n % 16 + 1];
def utf8: if . < 128 then [.]
  elif . < 2048 then [192 + (. / 64 | floor), 128 + . % 64]
  elif . < 65536 then [224 + (. / 4096 | floor), 128 + ((. / 64 | floor) % 64), 128 + . % 64]
  else [240 + (. / 262144 | floor), 128 + ((. / 4096 | floor) % 64), 128 + ((. / 64 | floor) % 64), 128 + . % 64] end;
def hexesc: explode | map(utf8[] | "\\x" + hex2) | join("");
def shown: gsub("(?<c>[^\\p{L}\\p{M}\\p{N}\\p{P}\\p{S} \\t]|[\u034f\u115f\u1160\u17b4\u17b5\u2800\u3164\ufe00-\ufe0f\uffa0\udb40\udd00-\udb40\uddef])"; .c | hexesc);
def unhex: if (contains("\\x") | not) then . else
  (def hv: if . > 96 then . - 87 else . - 48 end;
   def dec: . as $b | ($b | length) as $n
     | {i: 0, o: ""} | until(.i >= $n; .i as $i | $b[$i] as $x
         | (if $x >= 194 and $x < 224 then 2 elif $x >= 224 and $x < 240 then 3 elif $x >= 240 and $x < 245 then 4 else 1 end) as $w
         | $b[$i + 1:$i + $w] as $r
         | (if $w > 1 and ($r | length) == $w - 1 and ($r | all(. >= 128 and . < 192))
            then (reduce $r[] as $y ($x % ([0, 0, 32, 16, 8][$w]); . * 64 + $y % 64)) else null end) as $cp
         | if $cp != null and $cp >= [0, 0, 128, 2048, 65536][$w] and $cp <= 1114111 and ($cp < 55296 or $cp > 57343)
           then .o += ([$cp] | implode | shown) | .i += $w
           else .o += "\\x" + ($x | hex2) | .i += 1 end) | .o;
   gsub("(?<r>(\\\\x[89a-f][0-9a-f])+)"; .r | [scan("\\\\x(..)")[0] | explode | (.[0] | hv) * 16 + (.[1] | hv)] | dec)
   | gsub("\\\\x09"; "\t") | gsub("\\\\x5c"; "\\")) end;
def maskres: [
  "(?i)(?:api[_-]?key|access[_-]?key|private[_-]?key|token|secret|passw(?:or)?d|passphrase|credentials?|authorization|cookie|[_-]key|[_-]auth|[_-]pat)[A-Za-z0-9_-]*[\"\u0027]?(?:\\s*[:=]\\s*|\\s*,\\s*(?=[\"\u0027])|\\s+(?=[\"\u0027]?[^\\s\"\u0027]{8}))[\"\u0027]?(?<v>[^\\s\"\u0027,][^\"\u0027,]*)",
  "(?i)\\b(?:bearer|basic)\\s+(?<v>[A-Za-z0-9._~+/=-]{8,})",
  "(?<v>\\b(?:sk|pk|rk)[-_][A-Za-z0-9_-]{8,})",
  "(?<v>\\b(?:gh[a-z]_|github_pat_|glpat-|xox[a-z]-|npm_|hf_|AKIA|ASIA|AIza|eyJ)[A-Za-z0-9._-]{8,})",
  "://[^/\\s:@\"\u0027]*:(?<v>[^@/\\s\"\u0027]+)@",
  "\"[A-Z][A-Z0-9_]{2,}\"\\s*:\\s*\"(?<v>[^\"]+)\"",
  "\\b[A-Z][A-Z0-9_]{2,}=(?<v>[^\\s\"\u0027;]{8,}|\"[^\"]+\"|\u0027[^\u0027]+\u0027)",
  "(?<v>(?=[A-Za-z0-9+/_=-]*[0-9])(?=[A-Za-z0-9+/_=-]*[A-Z])(?=[A-Za-z0-9+/_=-]*[a-z])[A-Za-z0-9+_=-]{24,}(?:/[A-Za-z0-9+_=-]+)*)",
  "(?<v>\\b[0-9a-fA-F]{32,}\\b)",
  "^[+-]?\\s*(?<v>[A-Za-z0-9+/]{56,}={0,2})\\s*$"];
def masks: . as $t
  | [maskres[] as $r | $t | match($r; "g") | .captures[] | select(.name == "v" and .offset >= 0 and .length > 0) | [.offset, .offset + .length]]
  | sort | reduce .[] as $s ([]; if length > 0 and $s[0] <= .[-1][1] then .[-1][1] = ([.[-1][1], $s[1]] | max) else . + [$s] end);
def line($max): (if length > $max then {text: .[0:$max], cut: true} else {text: .} end) | . + {masked: (.text | masks)};
'
}

# _ci_review_lines <escaped lines file> <"> "|"< "|""> <key> — `"<key>":[…],"<key>_n":<count>` JSON members from a file of
# escaped lines (with a prefix: the lines of a `diff` that start with it), at most CI_REVIEW_MAX_LINES of them.
_ci_review_lines() {
  env LC_ALL=C awk -v p="$2" -v k="$3" -v max="$CI_REVIEW_MAX_LINES" '
    BEGIN { printf "\"%s\":[", k }
    p != "" { if (index($0, p) != 1) next; $0 = substr($0, length(p) + 1) }
    { n++; if (n > max) next
      gsub(/\\/, "&&"); gsub(/"/, "\\\""); printf "%s\"%s\"", (n > 1 ? "," : ""), $0 }
    END { printf "],\"%s_n\":%d", k, n + 0 }' "$1"
}

# _ci_review_files <lines: 1|0> — one JSON line per instruction file `approve` would record differently, from
# $CI_INSTR_T/findg (its `deps` row, many files of one dependency folder, is one line with their count).
# Every shown file comes from a verified copy ($T/snap/<n>); one that no longer hashes to its
# row, or cannot be copied, adds a finding to $T/moved. With no approved file at all, every file is new: they are
# named and counted (`first_approval`), never printed.
_ci_review_files() {
  local T="$CI_INSTR_T" v s n a ty ro src raw first via la lr o sha i=0 note body path chg many
  : > "$T/moved"
  # mkdir-ok: a subdirectory of this process's own scratch dir, not a lock
  mkdir -p "$T/snap" || return 1
  # The hash each row was fingerprinted with, joined on the file it was read from.
  awk -F'\t' -v OFS='\t' '
    FILENAME == ARGV[1] { if ($1 == "H") h[$2] = $3; else if ($1 == "R") k[$8] = $2; next }
    { print (($7 in k) ? h[k[$7]] : "-"), $0 }' "$T/rows" "$T/findg" > "$T/findh" || return 1
  while IFS="$CI_TAB" read -r sha v s n a ty ro src raw first via la lr o; do
    [ "$via" != via ] && [ "$ro" != r ] || continue
    case "$v" in new|changed|removed|noblob|deps) ;; *) continue ;; esac
    i=$((i + 1)); note=""; body=""; chg="$o"; many=""
    [ "$v" != deps ] || { many=",\"files\":$a"; [ "$o" != new ] || v=new; }
    [ "$o" = same ] && chg=changed
    path="$(printf '%s' "$raw" | _ci_instr_esc | sed -e 's/\\/&&/g' -e 's/"/\\"/g')" || return 1
    if [ "$1" = 0 ]; then note=in_session
    elif [ "$v" = new ] && [ "$first" = first ] && [ "$CI_APPROVED" = absent ]; then note=first_approval
    elif [ -n "$many" ]; then note=dependency_files
    elif [ "$v" = noblob ] && [ "$o" != changed ]; then note=approved_copy_missing
    else
      if [ "$chg" != removed ]; then
        if ! cat "$src" > "$T/snap/$i" 2>/dev/null < /dev/null || [ "$(ci_sha256_file "$T/snap/$i")" != "$sha" ]; then
          printf '%s\t%s\n' "$n" "$s" >> "$T/moved"; continue
        fi
      fi
      if [ "$chg" != new ] && [ "$v" != noblob ]; then
        if ! _ci_instr_blob "$a"; then printf '%s\t%s\n' "$n" "$s" >> "$T/moved"; continue; fi
      fi
      if { [ -f "$T/snap/$i" ] && [ "$(wc -c < "$T/snap/$i")" -gt "$CI_REVIEW_MAX_BYTES" ]; } \
        || { [ "$chg" != new ] && [ "$v" != noblob ] && [ "$(wc -c < "$CI_INSTR_BLOB")" -gt "$CI_REVIEW_MAX_BYTES" ]; }; then note=too_large
      elif [ "$v" = noblob ]; then
        # No approved copy to compare with: the whole file is what the owner must read.
        note=approved_copy_missing
        _ci_instr_esc < "$T/snap/$i" > "$T/ld" && body=",$(_ci_review_lines "$T/ld" "" added)" || return 1
      elif [ "$chg" = new ]; then
        _ci_instr_esc < "$T/snap/$i" > "$T/ld" && body=",$(_ci_review_lines "$T/ld" "" added),\"removed\":[],\"removed_n\":0" || return 1
      elif [ "$chg" = removed ]; then
        _ci_instr_esc < "$CI_INSTR_BLOB" > "$T/ld" && body=",\"added\":[],\"added_n\":0,$(_ci_review_lines "$T/ld" "" removed)" || return 1
      else
        _ci_instr_linediff "$CI_INSTR_BLOB" "$T/snap/$i" \
          && body=",$(_ci_review_lines "$T/ld" "> " added),$(_ci_review_lines "$T/ld" "< " removed)" || return 1
      fi
      rm -f "$T/snap/$i"
    fi
    case "$ty" in l) ty="symlink" ;; f) ty="file" ;; *) ty="" ;; esac
    printf '{"kind":"instruction","scope":"%s","name":"%s","path":"%s","change":"%s","entry":"%s","not_shown":"%s","lines_added":%s,"lines_removed":%s%s%s}\n' \
      "$s" "$n" "$path" "$chg" "$ty" "$note" "$la" "$lr" "$body" "$many"
  done < "$T/findh"
  return 0
}

# _ci_review_unreadable <why> <kind> <name> — the document of a review that could not start (no jq: printf only).
_ci_review_unreadable() {
  printf '{"schema_version":1,"status":"unreadable","review_id":null,"can_approve":false,"lines":"none","project":null,"repo_key":null,"approved_file":"%s","cli":{"approved":null,"actual":null},"changes":[],"counts":{"changes":0,"cannot_approve":0,"first_approval":0,"via_git":0},"unreadable":[{"kind":"%s","name":"%s","why":"%s"}]}\n' \
    "${CI_APPROVED:-not_checked}" "$2" "$3" "$1"
}

# ci_review --json [--project <root>] — prints ONE CONFIG_INTEGRITY_REVIEW v1 document. Exit 0 = everything was read
# (changes or not); 1 = something could not be read (`approve` would refuse too), or the document could not be
# built; 2 = a usage error. Needs no session id: it judges the setup, never a session.
ci_review() {
  local project="" json=0 root key="" lines=1 leg kind items d bad="" id="" T out k n w l e v s
  while [ $# -gt 0 ]; do
    case "$1" in
      --project) [ $# -ge 2 ] || { ci_usage; return 2; }; project="$2"; shift 2 ;;
      --json) json=1; shift ;;
      *) ci_usage; return 2 ;;
    esac
  done
  [ "$json" = 1 ] || { ci_usage; return 2; }
  command -v jq >/dev/null 2>&1 || { _ci_review_unreadable missing tool jq; return 1; }
  root="$(ci_project_root "$project")" && [ -n "$root" ] || { _ci_review_unreadable missing project root; return 1; }
  ci_read_approved
  case "$CI_APPROVED" in
    unset) _ci_review_unreadable unset approved_file HOME; return 1 ;;
    malformed|unreadable) _ci_review_unreadable "$CI_APPROVED" approved_file approved-config.json; return 1 ;;
  esac
  [ -z "${!CI_SESSION_ENV:-}" ] || lines=0
  ci_read_cli || bad="cli${CI_TAB}version${CI_TAB}$CI_CLI_WHY
"
  key="$(ci_repo_key "$root")"
  CI_WANT_TEXT="$lines"
  ci_legs_collect "$root"
  while IFS="$CI_TAB" read -r l k n w; do
    [ -n "$k" ] && bad="${bad}$k${CI_TAB}$n${CI_TAB}$w
"
  done <<CI_EOF
$CI_LEGS_BAD
CI_EOF
  if [ -n "$CI_PARTS_MISSING" ]; then _ci_review_unreadable missing tool "config-integrity.d/${CI_PARTS_MISSING##* }.sh"; return 1; fi
  ci_instr_collect "$root" "$key"
  while IFS="$CI_TAB" read -r k n w e; do
    [ -n "$k" ] && bad="${bad}$k${CI_TAB}$n${CI_TAB}$w
"
  done <<CI_EOF
$CI_INSTR_BAD
CI_EOF
  T="$CI_INSTR_T"
  [ -n "$T" ] || { _ci_review_unreadable failed tool mktemp; return 1; }
  while IFS="$CI_TAB" read -r v s n _ _ w _; do
    [ "$v" = unreadable ] && [ "$w" != r ] && bad="${bad}instruction${CI_TAB}$n${CI_TAB}unreadable
"
  done < "$T/find"
  # The change list of every leg, then of the instruction files: one JSON object per line.
  : > "$T/changes"
  while IFS="$CI_TAB" read -r leg kind items; do
    [ -n "$leg" ] || continue
    if ! d="$(ci_leg_diff review "$leg" "$kind" "$items" "$key")"; then bad="${bad}tool${CI_TAB}jq${CI_TAB}failed
"; continue; fi
    [ -z "$d" ] || printf '%s\n' "$d" >> "$T/changes"
    if [ -z "$key" ] && jq -e 'any(.[]; .scope == "repo")' <<<"$items" >/dev/null 2>&1; then
      bad="${bad}project${CI_TAB}repo_key${CI_TAB}unreadable
"
    fi
  done <<CI_EOF
$CI_LEG_ALL
CI_EOF
  _ci_review_files "$lines" >> "$T/changes" || bad="${bad}tool${CI_TAB}review${CI_TAB}failed
"
  [ ! -s "$T/moved" ] || while IFS="$CI_TAB" read -r n s; do bad="${bad}instruction${CI_TAB}$n${CI_TAB}moved
"; done < "$T/moved"
  if [ -z "$bad" ]; then
    id="$(ci_review_id "$root" "$key")" || { id=""; bad="tool${CI_TAB}review_id${CI_TAB}failed
"; }
  fi
  [ "$lines" = 1 ] || id=""
  printf '%s' "$bad" > "$T/bad"
  out="$(jq -n -R -c --arg id "$id" --arg lines "$lines" --arg root "$root" --arg key "$key" \
      --arg approved "$CI_APPROVED" --arg acli "$CI_APPROVED_CLI" --arg running "$CI_CLI_ACTUAL" \
      --argjson max "$CI_REVIEW_MAX_CHARS" --argjson maxl "$CI_REVIEW_MAX_LINES" --rawfile bad "$T/bad" \
      --argjson via "$(awk -F'\t' '$10 == "via" { n++ } END { print n + 0 }' "$T/find")" \
      "$(_ci_review_jq_defs)"'
    def val: if type == "string" then . else tojson end;
    # The printed fields of a leg record, as `[<field>, <value>]`; a null or empty one is left out.
    def fields($k; $r): if $r == null then [] else
      (if $k == "plugin" then ["version", "install_path", "content_hash"]
       elif $k == "marketplace" then ["source"]
       elif $k == "hook" then ["event", "matcher", "type", "command", "script", "files"]
       else ["transport", "command", "args", "url", "headers_helper", "env_keys", "header_keys",
             "command_file_sha256", "script_file_sha256", "files"] end)
      | map([., $r[.]] | select(.[1] != null and .[1] != [])) end;
    def flines: map(.[0] + ": " + (.[1] | val) | split("\n")[] | shown | line($max));
    def legchange: .kind as $k
      # The approved record holds a hook command as its hash only, so the text is a line of its own just when
      # that hash is new or moved; the old text is never known.
      | (if $k == "hook" and .show != null and .actual.command_sha256 != .approved.command_sha256
         then .actual.command = .show else . end)
      | fields($k; .approved) as $a | fields($k; .actual) as $b
      | (if .change == "changed" then [($b - $a), ($a - $b)] else [$b, $a] end) as [$add, $rem]
      | {kind, scope, name, label: (.raw | shown), change, refuses_run: .refuses, cannot_approve: .refuse,
         source: (.actual.source // .approved.source // null | if type == "string" then shown else . end),
         not_shown: (if $lines == "0" then "in_session" elif $k == "plugin" and .change != "removed" then "plugin_files"
                     elif [.actual | .script, .files, .command_file_sha256, .script_file_sha256] | any(. != null) then "script_file"
                     else null end)}
      | if $lines == "0" then . + {added: null, removed: null}
        else . + {added: ($add | flines), removed: ($rem | flines)} end
      | . + {lines_added: ($add | length), lines_removed: ($rem | length), lines_omitted: 0};
    def filechange: . as $c
      | {kind, scope, name, label: ((.path | unhex) + (if .files then " (\(.files) instruction files)" else "" end)), change, refuses_run: true, cannot_approve: null, source: null,
         entry: (if .entry == "" then null else .entry end),
         not_shown: (if .not_shown == "" then null else .not_shown end),
         added: (if .added == null then null else .added | map(unhex | line($max)) end),
         removed: (if .removed == null then null else .removed | map(unhex | line($max)) end),
         lines_added: (.added_n // .lines_added), lines_removed: (.removed_n // .lines_removed)}
      | .lines_omitted = (if .added == null and .removed == null then .lines_added + .lines_removed
                          else .lines_added + .lines_removed - ((.added // []) | length) - ((.removed // []) | length) end)
      | if .lines_omitted > 0 and .not_shown == null then .not_shown = "too_long" else . end
      | if $c.files then .files = $c.files else . end;
    [inputs | fromjson | if .kind == "instruction" then filechange else legchange end
     | if $lines == "0" then .label = .name | .source = null else . end] as $c
    | ($bad | split("\n") | map(select(. != "") | split("\t") | {kind: .[0], name: .[1], why: .[2]}) | unique) as $u
    | {schema_version: 1,
       status: (if ($u | length) > 0 then "unreadable" elif ($c | length) > 0 then "changes" else "none" end),
       review_id: (if $id == "" then null else $id end),
       can_approve: ($id != "" and ($c | any(.cannot_approve == null))),
       lines: (if $lines == "1" then "shown" else "in_session" end),
       project: ($root | shown), repo_key: (if $key == "" then null else $key | shown end),
       approved_file: $approved,
       cli: {approved: (if $acli == "" then null else $acli end), actual: (if $running == "" then null else $running end)},
       changes: $c,
       counts: {changes: ($c | length), cannot_approve: ([$c[] | select(.cannot_approve != null)] | length),
                first_approval: ([$c[] | select(.not_shown == "first_approval")] | length), via_git: $via},
       unreadable: $u}' < "$T/changes" 2>/dev/null)" || out=""
  ci_instr_cleanup
  [ -n "$out" ] || { _ci_review_unreadable failed tool jq; return 1; }
  printf '%s\n' "$out"
  [ -z "$bad" ]
}
