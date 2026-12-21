#!/usr/bin/env bash
# test-skill-frontmatter.sh — every plugin skill's frontmatter is well-formed and within the skills spec.
#
# WHY: a skill's directory name and its frontmatter `name` are two invocable ids for one skill. When
# they differ, the host lists both (`loomwright:commit (loomwright:commit-skill)`), a caller can bind
# to the stray one, and a later fix of the mismatch silently removes an id somebody used. Two skills
# had drifted (`commit` named `commit-skill`, stackpack's `nestjs-drizzle` named
# `nestjs-repository-patterns`; agnostic-phase1/05 item 6). Nothing checked it, so this does.
# The host lists and loads a skill by its frontmatter, so a description that is missing, too long
# or not one line, a malformed name, or a missing version is a defect too; scripts/check-skills-index-sync.sh
# skips a versionless skill, so nothing else catches that one.
#
# RULE, for every <plugin>/skills/<dir>/SKILL.md under the repo root:
#   - line 1 is `---` (the frontmatter LEADS the file — a block after a heading is not frontmatter);
#   - the frontmatter carries exactly one `name:` key and its value equals <dir>;
#   - `name` matches name_pattern and is at most name_max characters;
#   - every required_keys entry is present once and non-empty, and is a scalar YAML can load (the
#     same shape causes as `description`, less the non-string one); `version` matches version_pattern;
#   - `description` is a single-line scalar (no block scalar, no unclosed quote, no continuation line —
#     a blank line does not end one — no plain value holding `: ` or ending in `:`, opening with a
#     YAML indicator or loading as a non-string, and no text after a closing quote)
#     of at most description_max CHARACTERS after unquoting (counted by jq, so not bytes).
#   - A file over advisory_max_lines gets an ADVISORY line naming the hard size gate that does apply
#     (scripts/check-token-budget.sh for loomwright/, `none` elsewhere). An advisory never fails.
# Every limit is read with jq from loomwright/docs/skills-spec.json, which also cites each limit's
# source. This file restates none of them (case (4e) greps it for that). A missing or malformed spec,
# or one without a key, fails CLOSED with `skills-spec unreadable` — there are no built-in fallbacks.
# The template (loomwright/skills/SKILL_TEMPLATE.md) lives outside any <dir>, so it is checked
# separately: leading frontmatter with a `name:` and a `description:` key.
#
# Built-in mutants (fixture trees with one defect each) prove every rule fails when it should,
# so a regression that makes the checker vacuous turns this suite red instead of green.
#
# Usage: bash test-skill-frontmatter.sh                    — the suite
#        bash test-skill-frontmatter.sh --spec-probe <path> — load <path> as the spec, print
#          `skills-spec ok` and exit 0, or fail as the suite would (used by case (4d)).
#
# Exit 0 = all pass, 1 = any assertion failed, 2 = fixture setup broken.
# Portability: bash 3.2 safe (macOS) + Linux CI. No GNU-only flags, no mapfile, no sed -i.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
SELF="$HERE/$(basename "$0")"
SPEC="$REPO/loomwright/docs/skills-spec.json"
PROBE=0
if [ "${1:-}" = "--spec-probe" ]; then PROBE=1; SPEC="${2:-}"; fi

# ---- the spec: every limit, read once, fail CLOSED -------------------------------------------
spec_unreadable() { echo "skills-spec unreadable: ${SPEC:-<no path>}: $1" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || spec_unreadable "jq not found"
[ -n "$SPEC" ] && [ -f "$SPEC" ] || spec_unreadable "file missing"
jq -e 'type == "object"' "$SPEC" >/dev/null 2>&1 || spec_unreadable "not a JSON object"
jq -e '(.name_pattern | type == "string" and length > 0)
   and (.version_pattern | type == "string" and length > 0)
   and ([.name_max, .description_max, .advisory_max_lines]
        | all(type == "number" and . > 0 and . == floor))
   and ([.name_max, .description_max, .advisory_max_lines] | all(tostring | test("^[0-9]+$")))
   and (.required_keys | type == "array" and length > 0 and all(type == "string" and length > 0))
   and (.sources | type == "array" and length > 0)' "$SPEC" >/dev/null 2>&1 \
  || spec_unreadable "a key is missing or has the wrong type (need name_pattern, version_pattern, name_max, description_max, advisory_max_lines, required_keys, sources)"
NAME_PATTERN="$(jq -r '.name_pattern' "$SPEC")"
VERSION_PATTERN="$(jq -r '.version_pattern' "$SPEC")"
NAME_MAX="$(jq -r '.name_max' "$SPEC")"
DESC_MAX="$(jq -r '.description_max' "$SPEC")"
ADV_MAX="$(jq -r '.advisory_max_lines' "$SPEC")"
REQUIRED_KEYS="$(jq -r '.required_keys[]' "$SPEC")"
# The keys the required-keys loop checks: `name` always (exactly one `name:` is this suite's own rule,
# whatever the spec lists), then the spec's required_keys, each once.
CARD_KEYS="$(printf 'name\n%s\n' "$REQUIRED_KEYS" | awk 'NF && !seen[$0]++')"
if [ "$PROBE" -eq 1 ]; then echo "skills-spec ok"; exit 0; fi

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

SCRATCH="$(mktemp -d 2>/dev/null)"
[ -n "$SCRATCH" ] && [ -d "$SCRATCH" ] || { echo "SETUP FAILURE: mktemp -d failed" >&2; exit 2; }
trap '[ -n "${SCRATCH:-}" ] && rm -rf "$SCRATCH"' EXIT

# frontmatter <file> → the frontmatter body (between a LEADING `---` and the next `---`); empty when
# line 1 is not `---` or the block never closes.
frontmatter() {
  awk 'NR == 1 { if ($0 != "---") exit; next } $0 == "---" { closed = 1; exit } { buf = buf $0 "\n" }
       END { if (closed) printf "%s", buf }' "$1"
}

# fm_values <frontmatter> <key> [raw] → every value of a top-level `<key>:` line, unquoted, comment-stripped.
# A quoted value runs to its matching closing quote (a `#` inside the quotes is text, `\"` and `''` are
# escapes) and only what follows that quote is dropped; a plain value loses a `#` comment that starts
# it or follows whitespace (`key: # x` is empty, as YAML reads it). With `raw`, each value is printed
# still quoted and prefixed with its shape: Q = closed quote, U = quote that never closes on its line,
# J = closed quote followed by text that is not a comment (printed whole), P = plain — so a caller
# classifies the text as written, not the unquoted result.
fm_values() {
  awk -v k="$2" -v raw="${3:-}" 'BEGIN { q = sprintf("%c", 39) }
    index($0, k ":") == 1 {
      v = substr($0, length(k) + 2); sub(/^[ \t]+/, "", v); f = substr(v, 1, 1); s = "P"
      if (f == "\"" || f == q) {
        e = 0; i = 2
        while (i <= length(v)) {
          ch = substr(v, i, 1)
          if (f == "\"" && ch == "\\") { i += 2; continue }
          if (ch == f) { if (f == q && substr(v, i + 1, 1) == q) { i += 2; continue }; e = i; break }
          i++
        }
        if (e) {
          s = "Q"; b = substr(v, 2, e - 2); if (f == q) gsub(q q, q, b); t = substr(v, e + 1)
          if (t !~ /^[ \t]*$/ && t !~ /^[ \t]+#/) { s = "J"; sub(/[ \t]+$/, "", v) } else v = substr(v, 1, e)
          if (!raw) v = b
        }
        else { s = "U"; sub(/[ \t]+$/, "", v) }
      } else { sub(/(^|[ \t]+)#.*$/, "", v); sub(/[ \t]+$/, "", v) }
      print (raw ? s : "") v }' <<< "$1"
}

# scalar_cause <raw-value> [str] → the parenthesised cause when the fm_values `raw` value is not a
# single-line scalar YAML loads (block scalar, unclosed quote, text after a closing quote, a plain
# `: ` mapping indicator, a plain value opening with a YAML indicator); with `str`, also a plain value
# YAML loads as a non-string (bool/null/number). Prints nothing for a conforming value.
scalar_cause() {
  local pv="${1#P}" lc
  case "$1" in
    P\>* | P\|*) echo "(block scalar '$pv')"; return ;;
    U*) echo "(unclosed quote)"; return ;;
    J*) echo "(text after closing quote)"; return ;;
    P*": "* | P*":	"* | P*":") echo "(plain value contains ': ')"; return ;;
    P'['* | P']'* | P'{'* | P'}'* | P','* | P'*'* | P'&'* | P'!'* | P'@'* | P'`'* | P'%'* \
      | P'- '* | P'-	'* | P- | P'? '* | P'?	'* | P\?)
      echo "(plain value starts with a YAML indicator)"; return ;;
  esac
  [ -n "${2:-}" ] && [ "${1#P}" != "$1" ] || return 0
  lc="$(printf '%s' "$pv" | tr '[:upper:]' '[:lower:]')"
  case "$lc" in
    true | false | yes | no | on | off | y | n | null | '~' | .inf | -.inf | +.inf | .nan) echo "(plain value is not a string)"; return ;;
  esac
  [[ "$lc" =~ ^[-+]?([0-9][0-9_]*)?(\.[0-9_]*)?(e[-+]?[0-9]+)?$ && "$lc" =~ [0-9] ]] \
    || [[ "$lc" =~ ^[-+]?0(x[0-9a-f_]+|o?[0-7_]+|b[01_]+)$ ]] && echo "(plain value is not a string)"
  return 0
}

# chars <string> → its length in characters (code points), locale-independent: bash ${#v} and awk
# length() count bytes under the C locale, which would fail a multi-byte description at the limit.
chars() { jq -R length <<< "$1"; }

# check_root <root> → prints one line per violation (and one ADVISORY line per over-long file);
# prints no VIOLATION when every skill conforms.
# Also prints `COUNT <n>` last, so a caller can refuse a 0-file run (a vacuous green).
check_root() {
  local root="$1" f rel dir fm names n count=0 k c v d rv nl gate
  for f in "$root"/*/skills/*/SKILL.md; do
    [ -f "$f" ] || continue
    count=$((count + 1))
    rel="${f#"$root"/}"
    dir="$(basename "$(dirname "$f")")"
    nl="$(awk 'END { print NR }' "$f")"
    if [ "$nl" -gt "$ADV_MAX" ]; then
      case "$rel" in loomwright/*) gate="scripts/check-token-budget.sh" ;; *) gate="none" ;; esac
      echo "ADVISORY $rel: $nl lines > $ADV_MAX (hard size gate: $gate)"
    fi
    fm="$(frontmatter "$f")"
    if [ -z "$fm" ]; then echo "VIOLATION $rel: no leading frontmatter block"; continue; fi
    # Counted by piping fm_values straight into awk (one line per key, an empty value included), never
    # through `$(...)`, which strips trailing newlines and so hides a blank duplicate `name:`.
    n="$(fm_values "$fm" name | awk 'END { print NR }')"
    names="$(fm_values "$fm" name)"
    if [ "$n" -eq 1 ] && [ -n "$names" ]; then   # missing, empty or repeated: the required-keys loop below
      [ "$names" = "$dir" ] || echo "VIOLATION $rel: name '$names' != directory '$dir'"
      [[ "$names" =~ $NAME_PATTERN ]] || echo "VIOLATION $rel: name fails name_pattern: '$names'"
      c="$(chars "$names")"
      [ "$c" -le "$NAME_MAX" ] || echo "VIOLATION $rel: name longer than name_max: $c chars > $NAME_MAX"
    fi
    # Required keys (and `name`): present, once, non-empty — the one place each key's count is reported.
    while IFS= read -r k; do
      [ -n "$k" ] || continue
      c="$(fm_values "$fm" "$k" | awk 'END { print NR }')"
      if [ "$c" -eq 0 ]; then echo "VIOLATION $rel: missing required key $k"
      elif [ "$c" -gt 1 ]; then echo "VIOLATION $rel: $c '$k:' keys (want exactly 1)"
      elif [ -z "$(fm_values "$fm" "$k")" ]; then echo "VIOLATION $rel: empty required key $k"
      elif [ "$k" != description ]; then   # description's shape is checked (with its own text) below
        rv="$(scalar_cause "$(fm_values "$fm" "$k" raw)")"
        [ -z "$rv" ] || echo "VIOLATION $rel: $k is not a single-line scalar $rv"
      fi
    done <<< "$CARD_KEYS"
    v="$(fm_values "$fm" version)"
    case "$v" in
      '' | *"
"*) ;;   # missing, empty or repeated: reported by the required-keys loop above
      *) [[ "$v" =~ $VERSION_PATTERN ]] || echo "VIOLATION $rel: version fails version_pattern: '$v'" ;;
    esac
    c="$(fm_values "$fm" description | awk 'END { print NR }')"
    [ "$c" -eq 1 ] || continue
    d="$(fm_values "$fm" description)"
    # Not a single-line scalar: a block-scalar indicator (`>`, `|` and every variant — a plain scalar
    # cannot start with either), a quote that opens but does not close on its line, or an indented
    # continuation line after the `description:` line. Classified from the RAW value (fm_values `raw`),
    # so a quoted description whose text starts with `>` or `"` is not misread; comment-only lines
    # after `description:` are not continuations.
    # A plain value holding `: ` (or ending in `:`) is a nested mapping indicator, so YAML rejects the
    # whole frontmatter. Blank lines do not end a plain scalar, so they are skipped like comments.
    # Each cause names itself after the shared text, so case (4a) pins each one on its own.
    # Text after a closing quote, or a plain value opening with a YAML indicator, also makes YAML reject
    # the frontmatter; a plain true/123/null loads as a non-string. Every cause: scalar_cause.
    rv="$(scalar_cause "$(fm_values "$fm" description raw)" str)"
    if [ -n "$rv" ]; then echo "VIOLATION $rel: description is not a single-line scalar $rv"; continue; fi
    if awk 'index($0, "description:") == 1 { p = 1; next } p && /^[ \t]*(#.*)?$/ { next }
            p && /^[ \t]+[^ \t]/ { f = 1 } { p = 0 }
            END { exit !f }' <<< "$fm"; then
      echo "VIOLATION $rel: description is not a single-line scalar (continuation line)"; continue
    fi
    c="$(chars "$d")"
    [ "$c" -le "$DESC_MAX" ] || echo "VIOLATION $rel: description is $c chars > $DESC_MAX"
  done
  echo "COUNT $count"
}

echo "== (1) every plugin skill's frontmatter conforms to the skills spec =="
out="$(check_root "$REPO")"
count="$(sed -n 's/^COUNT //p' <<< "$out")"
viol="$(grep '^VIOLATION' <<< "$out" || true)"
adv="$(grep '^ADVISORY' <<< "$out" || true)"
[ "${count:-0}" -gt 0 ] && ok "(1) scanned $count SKILL.md files" || no "(1) scanned 0 SKILL.md files — a 0-file run would be a vacuous green"
if [ -z "$viol" ]; then ok "(1) no frontmatter violation: names equal directories, every SKILL.md leads with frontmatter, every key within the spec"
else no "(1) violations:"; printf '%s\n' "$viol" | sed 's/^/      /'; fi
# Advisories are printed, never counted as failures (case (4c) proves an advisory alone stays green).
[ -n "$adv" ] && printf '%s\n' "$adv" | sed 's/^/  /'

echo "== (2) SKILL_TEMPLATE.md leads with frontmatter carrying name + description =="
TPL="$REPO/loomwright/skills/SKILL_TEMPLATE.md"
if [ -f "$TPL" ]; then
  tfm="$(frontmatter "$TPL")"
  [ -n "$tfm" ] && ok "(2) the template's line 1 opens a closed frontmatter block" || no "(2) the template has no LEADING frontmatter block"
  [ -n "$(fm_values "$tfm" name)" ] && ok "(2) the template carries a name: placeholder" || no "(2) the template frontmatter has no name:"
  [ -n "$(fm_values "$tfm" description)" ] && ok "(2) the template carries a description: placeholder" || no "(2) the template frontmatter has no description:"
else
  no "(2) $TPL is missing"
fi

echo "== (3) mutation self-check: the checker fails on a renamed skill and on a trailing block =="
M="$SCRATCH/repo"
mkdir -p "$M/p/skills/alpha" "$M/p/skills/beta" "$M/q/skills/gamma" \
  || { echo "SETUP FAILURE: mkdir under $SCRATCH failed" >&2; exit 2; }
KEYS='version: "1.0.0"\nlastUpdated: "2026-10"\n'
printf -- "---\nname: alpha\ndescription: a\n$KEYS---\n# A\n" > "$M/p/skills/alpha/SKILL.md"
printf -- "---\nname: \"beta\"  # quoted, with a comment\ndescription: b\n$KEYS---\n# B\n" > "$M/p/skills/beta/SKILL.md"
printf -- "---\nname: gamma\ndescription: g\n$KEYS---\n# G\n" > "$M/q/skills/gamma/SKILL.md"
base="$(check_root "$M")"
[ -z "$(grep '^VIOLATION' <<< "$base" || true)" ] && ok "(3) the conforming fixture (incl. a quoted, commented name) passes" \
  || no "(3) the conforming fixture was rejected: $(grep '^VIOLATION' <<< "$base" | head -n1)"
# Mutant A — the defect this suite exists for: a name that differs from its directory.
printf -- "---\nname: gamma-skill\ndescription: g\n$KEYS---\n# G\n" > "$M/q/skills/gamma/SKILL.md"
mutA="$(check_root "$M")"
grep -q "^VIOLATION q/skills/gamma/SKILL.md: name 'gamma-skill' != directory 'gamma'" <<< "$mutA" \
  && ok "(3) a renamed skill (gamma-skill in gamma/) is reported" || no "(3) the renamed-skill mutant was NOT caught: $mutA"
# Mutant B — frontmatter after a heading (the old SKILL_TEMPLATE.md shape) is not frontmatter.
printf -- '# A\n\n---\nname: alpha\n---\n' > "$M/p/skills/alpha/SKILL.md"
mutB="$(check_root "$M")"
grep -q "^VIOLATION p/skills/alpha/SKILL.md: no leading frontmatter block" <<< "$mutB" \
  && ok "(3) a frontmatter block placed after a heading is reported" || no "(3) the trailing-block mutant was NOT caught: $mutB"

echo "== (4) the skills-spec rules: one fixture skill per case, each defect reported by its own line =="
# fixture <frontmatter-lines> [dir] [plugin] [extra-body-lines] → a fresh one-skill tree; prints its root.
fixture() {
  local t; t="$(mktemp -d "$SCRATCH/fx.XXXXXX" 2>/dev/null)" || { echo "SETUP FAILURE: mktemp under $SCRATCH failed" >&2; exit 2; }
  mkdir -p "$t/${3:-p}/skills/${2:-alpha}" || { echo "SETUP FAILURE: mkdir under $t failed" >&2; exit 2; }
  { printf -- '---\n%s\n---\n# T\n' "$1"; [ -z "${4:-}" ] || printf '%s\n' "$4"; } > "$t/${3:-p}/skills/${2:-alpha}/SKILL.md"
  echo "$t"
}
# expect <label> <root> <needle> → ok when check_root reports a VIOLATION line containing <needle>.
expect() {
  local r; r="$(check_root "$2")"
  grep -qF -- "$3" < <(grep '^VIOLATION' <<< "$r") && ok "(4) $1" || no "(4) $1 — no VIOLATION containing '$3' in: $(grep -v '^COUNT' <<< "$r" | head -n3)"
}
# expect_one <label> <root> <needle> → ok when check_root reports EXACTLY ONE VIOLATION line and it
# contains <needle> (one defect, one report — expect alone cannot see a second, contradicting line).
expect_one() {
  local r vl; r="$(check_root "$2")"; vl="$(grep '^VIOLATION' <<< "$r" || true)"
  [ "$(grep -c . <<< "$vl")" -eq 1 ] && grep -qF -- "$3" <<< "$vl" && ok "(4) $1" \
    || no "(4) $1 — want exactly one VIOLATION containing '$3', got: $(head -n3 <<< "$vl")"
}
# clean <label> <root> → ok when check_root reports no VIOLATION at all.
clean() {
  local r; r="$(check_root "$2")"
  [ -z "$(grep '^VIOLATION' <<< "$r" || true)" ] && ok "(4) $1" || no "(4) $1 — unexpected: $(grep '^VIOLATION' <<< "$r" | head -n3)"
}
D='description: "A conforming skill."'
V='version: "1.0.0"'
L='lastUpdated: "2026-10"'
str() { jq -rn --argjson n "$2" --arg s "$1" '$s * $n'; }   # str <s> <n> → <s> repeated <n> times

echo "-- (4a) conforming, length and block-scalar cases"
clean "a conforming skill (quoted single-line description, version, lastUpdated) has no VIOLATION" \
  "$(fixture "name: alpha
$D
$V
$L")"
at="$(str a "$DESC_MAX")"; over="$(str a $((DESC_MAX + 1)))"
mb="$(jq -rn --argjson n "$DESC_MAX" '("\u00e9\u2014" * 4) + ("a" * ($n - 8))')"
clean "a quoted description of exactly description_max characters passes (quotes not counted)" \
  "$(fixture "name: alpha
description: \"$at\"
$V
$L")"
expect "a description of description_max + 1 characters is reported" \
  "$(fixture "name: alpha
description: \"$over\"
$V
$L")" "description is $((DESC_MAX + 1)) chars > $DESC_MAX"
clean "a description_max-character description with multi-byte characters passes (characters, not bytes)" \
  "$(fixture "name: alpha
description: $mb
$V
$L")"
for ind in '>' '|' '>-' '|+' '|2'; do
  expect "a block-scalar description ('description: $ind') is reported" \
    "$(fixture "name: alpha
description: $ind
  folded text
  more text
$V
$L")" "description is not a single-line scalar (block scalar '$ind')"
done
expect "a quoted description that does not close on its line is reported" \
  "$(fixture "name: alpha
description: \"abc
$V
$L")" "description is not a single-line scalar (unclosed quote)"
expect "a plain description continued on an indented line is reported" \
  "$(fixture "name: alpha
description: first line
  continued line
$V
$L")" "description is not a single-line scalar (continuation line)"
expect "a plain description continued after a blank line is reported" \
  "$(fixture "name: alpha
description: first line

  continued line
$V
$L")" "description is not a single-line scalar (continuation line)"
expect "a plain description containing ': ' is reported" \
  "$(fixture "name: alpha
description: does a thing: and more
$V
$L")" "description is not a single-line scalar (plain value contains ': ')"
expect "a plain description ending in ':' is reported" \
  "$(fixture "name: alpha
description: does a thing:
$V
$L")" "description is not a single-line scalar (plain value contains ': ')"
for bad in '*x' '@foo bar' '`foo` bar' '- item' '? x' '%x' '[a, b]' '{a}' ', x' '!x' '&x' '-' ; do
  expect "a plain description opening with a YAML indicator ('$bad') is reported" \
    "$(fixture "name: alpha
description: $bad
$V
$L")" "description is not a single-line scalar (plain value starts with a YAML indicator)"
done
for bad in "'abc' junk" '"abc" junk' '"abc"#x'; do
  expect "a quoted description followed by text ($bad) is reported" \
    "$(fixture "name: alpha
description: $bad
$V
$L")" "description is not a single-line scalar (text after closing quote)"
done
for bad in true False null '~' 123 -1.5 0x1F yes; do
  expect "a plain description YAML loads as a non-string ('$bad') is reported" \
    "$(fixture "name: alpha
description: $bad
$V
$L")" "description is not a single-line scalar (plain value is not a string)"
done
clean "a quoted description followed by a comment passes" \
  "$(fixture "name: alpha
description: \"abc\"  # a comment
$V
$L")"
clean "a quoted 'true' description is a string and passes" \
  "$(fixture "name: alpha
description: \"true\"
$V
$L")"
clean "a plain description mid-text indicator (a-b, 1.0.0 release, 50% faster) passes" \
  "$(fixture "name: alpha
description: a-b 1.0.0 release, 50% faster & *bold* [x]
$V
$L")"
expect "a version with text after its closing quote is reported" "$(fixture "name: alpha
$D
version: \"1.0.0\" junk
$L")" "version is not a single-line scalar (text after closing quote)"
expect "a lastUpdated opening with a YAML indicator is reported" "$(fixture "name: alpha
$D
$V
lastUpdated: *x")" "lastUpdated is not a single-line scalar (plain value starts with a YAML indicator)"
expect "a name with text after its closing quote is reported" "$(fixture "name: 'alpha' junk
$D
$V
$L")" "name is not a single-line scalar (text after closing quote)"
clean "a quoted description containing ': ' passes" \
  "$(fixture "name: alpha
description: 'does a thing: and more'
$V
$L")"
clean "a plain description with a ':' not followed by a space passes (a URL, a::b)" \
  "$(fixture "name: alpha
description: see https://example.com and a::b
$V
$L")"
clean "a quoted description containing ' #123' passes (a # inside quotes is text)" \
  "$(fixture "name: alpha
description: \"Fixes issue #123 handling\"
$V
$L")"
clean "a single-quoted description whose text starts with a double quote passes" \
  "$(fixture "name: alpha
description: '\"Hello\" world'
$V
$L")"
clean "a quoted description whose text starts with '>' passes (not a block scalar)" \
  "$(fixture "name: alpha
description: \">= 2 inputs are needed\"
$V
$L")"
clean "a plain description followed by an indented comment-only line passes" \
  "$(fixture "name: alpha
description: a plain line
  # a comment
$V
$L")"

echo "-- (4b) description presence, name shape, required keys"
expect "a skill with no description: is reported" "$(fixture "name: alpha
$V
$L")" "missing required key description"
expect "an empty description is reported" "$(fixture "name: alpha
description: \"\"
$V
$L")" "empty required key description"
expect "two description: lines are reported" "$(fixture "name: alpha
$D
description: second
$V
$L")" "2 'description:' keys (want exactly 1)"
expect_one "a skill with no name: is reported once" "$(fixture "$D
$V
$L")" "missing required key name"
expect_one "an empty name: is reported once" "$(fixture "name:
$D
$V
$L")" "empty required key name"
expect_one "a valid name: followed by a trailing blank name: is reported once" "$(fixture "$D
$V
$L
name: alpha
name:")" "2 'name:' keys (want exactly 1)"
expect_one "a blank name: before the valid one is reported once" "$(fixture "name:
name: alpha
$D
$V
$L")" "2 'name:' keys (want exactly 1)"
r="$(fixture "name: Alpha_1
$D
$V
$L" Alpha_1)"
expect "a name 'Alpha_1' in Alpha_1/ fails name_pattern" "$r" "name fails name_pattern"
grep -q "!= directory" <<< "$(check_root "$r")" && no "(4) the Alpha_1 case also tripped the directory check" \
  || ok "(4) the Alpha_1 case passes the directory check"
expect "a name 'a--b' in a--b/ fails name_pattern" "$(fixture "name: a--b
$D
$V
$L" a--b)" "name fails name_pattern"
long="$(str a $((NAME_MAX + 1)))"
expect "a lowercase name of name_max + 1 characters equal to its directory is reported" \
  "$(fixture "name: $long
$D
$V
$L" "$long")" "name longer than name_max"
expect "a skill with no version: is reported" "$(fixture "name: alpha
$D
$L")" "missing required key version"
expect "a version 'v1.2' fails version_pattern" "$(fixture "name: alpha
$D
version: v1.2
$L")" "version fails version_pattern"
expect "two version: lines are reported" "$(fixture "name: alpha
$D
$V
version: \"2.0.0\"
$L")" "2 'version:' keys (want exactly 1)"
expect "a skill with no lastUpdated: is reported" "$(fixture "name: alpha
$D
$V")" "missing required key lastUpdated"
expect "an empty version: is reported" "$(fixture "name: alpha
$D
version:
$L")" "empty required key version"
expect "an empty lastUpdated: \"\" is reported" "$(fixture "name: alpha
$D
$V
lastUpdated: \"\"")" "empty required key lastUpdated"
expect "a comment-only description: # x is reported as empty" "$(fixture "name: alpha
description: # x
$V
$L")" "empty required key description"
expect "a comment-only lastUpdated: # x is reported as empty" "$(fixture "name: alpha
$D
$V
lastUpdated: # x")" "empty required key lastUpdated"

echo "-- (4c) the line-size advisory never fails"
filler="$(awk -v n="$ADV_MAX" 'BEGIN { for (i = 0; i < n; i++) print "x" }')"
r="$(fixture "name: alpha
$D
$V
$L" alpha stackpack "$filler")"
mkdir -p "$r/loomwright/skills/beta" \
  && sed 's/^name: alpha$/name: beta/' "$r/stackpack/skills/alpha/SKILL.md" > "$r/loomwright/skills/beta/SKILL.md" \
  || { echo "SETUP FAILURE: advisory fixture under $r failed" >&2; exit 2; }
ro="$(check_root "$r")"
grep -q "^ADVISORY stackpack/skills/alpha/SKILL.md: .* > $ADV_MAX (hard size gate: none)$" <<< "$ro" \
  && ok "(4) an over-length stackpack-shaped skill gets an ADVISORY naming 'none' as its hard size gate" \
  || no "(4) no stackpack ADVISORY naming 'none': $ro"
grep -q "^ADVISORY loomwright/skills/beta/SKILL.md: .* (hard size gate: scripts/check-token-budget.sh)$" <<< "$ro" \
  && ok "(4) an over-length loomwright skill gets an ADVISORY naming check-token-budget.sh" \
  || no "(4) no loomwright ADVISORY naming check-token-budget.sh: $ro"
[ -z "$(grep '^VIOLATION' <<< "$ro" || true)" ] && ok "(4) an over-length tree with no other defect has no VIOLATION (an advisory never fails)" \
  || no "(4) an advisory became a VIOLATION: $(grep '^VIOLATION' <<< "$ro" | head -n2)"

echo "-- (4d) a missing, malformed or incomplete spec fails CLOSED"
cp "$SPEC" "$SCRATCH/spec-good.json" || { echo "SETUP FAILURE: copy of $SPEC failed" >&2; exit 2; }
printf '{ "description_max": ' > "$SCRATCH/spec-malformed.json"
jq 'del(.description_max)' "$SPEC" > "$SCRATCH/spec-nodesc.json" || { echo "SETUP FAILURE: jq del failed" >&2; exit 2; }
# Float- and exponent-spelled integers (`N.0`, `5e2`): jq 1.7 prints them back as `N.0` / `5E+2`,
# which `[ -gt ]` rejects, so the advisory (or a limit check) would silently never run. Spelled by
# text edit of the committed spec, so no limit literal enters this file.
adv="$(jq -r '.advisory_max_lines' "$SPEC")"; am="$adv"; ae=0
while [ "${am%0}" != "$am" ]; do am="${am%0}"; ae=$((ae + 1)); done   # trailing zeros → exponent (N00 → Ne2)
sed "s/\"advisory_max_lines\": *$adv/\"advisory_max_lines\": $adv.0/" "$SPEC" > "$SCRATCH/spec-float.json" \
  && sed "s/\"advisory_max_lines\": *$adv/\"advisory_max_lines\": ${am}e$ae/" "$SPEC" > "$SCRATCH/spec-exponent.json" \
  || { echo "SETUP FAILURE: float/exponent spec edit failed" >&2; exit 2; }
grep -qF "$adv.0" "$SCRATCH/spec-float.json" && grep -qF "${am}e$ae" "$SCRATCH/spec-exponent.json" \
  || { echo "SETUP FAILURE: float/exponent spec edit did not apply" >&2; exit 2; }
po="$(bash "$SELF" --spec-probe "$SCRATCH/spec-good.json" 2>&1)"; prc=$?
[ "$prc" -eq 0 ] && grep -q '^skills-spec ok$' <<< "$po" && ok "(4) the committed spec loads (probe control)" || no "(4) the committed spec did not load (rc $prc): $po"
for c in missing malformed nodesc; do
  po="$(bash "$SELF" --spec-probe "$SCRATCH/spec-$c.json" 2>&1)"; prc=$?
  [ "$prc" -ne 0 ] && grep -q 'skills-spec unreadable' <<< "$po" \
    && ok "(4) a $c spec exits non-zero with 'skills-spec unreadable'" || no "(4) a $c spec: rc $prc, output: $po"
done
# A jq that normalises the spelling back to digits (jq 1.6) loads it safely; what must never happen
# is a spec that loads while jq prints a non-integer the suite then compares with `-gt`.
for c in float exponent; do
  po="$(bash "$SELF" --spec-probe "$SCRATCH/spec-$c.json" 2>&1)"; prc=$?
  pv="$(jq -r '.advisory_max_lines' "$SCRATCH/spec-$c.json")"
  if [ "$prc" -ne 0 ]; then
    grep -q 'skills-spec unreadable' <<< "$po" && ok "(4) a $c-spelled limit ('$pv') exits non-zero with 'skills-spec unreadable'" \
      || no "(4) a $c spec: rc $prc without 'skills-spec unreadable': $po"
  else
    [[ "$pv" =~ ^[0-9]+$ ]] && ok "(4) a $c-spelled limit loads only because jq prints it as digits ('$pv')" \
      || no "(4) a $c-spelled limit ('$pv') loaded although jq prints it as a non-integer"
  fi
done

echo "-- (4e) no limit is restated in this suite"
lit=""
for k in name_max description_max advisory_max_lines; do
  val="$(jq -r ".$k" "$SPEC")"
  grep -Eq "(^|[^0-9])$val([^0-9]|$)" "$SELF" && lit="$lit $k=$val"
done
for k in name_pattern version_pattern; do
  grep -qF -- "$(jq -r ".$k" "$SPEC")" "$SELF" && lit="$lit $k"
done
[ -z "$lit" ] && ok "(4) no spec limit appears as a literal in the suite" || no "(4) limit literal(s) in the suite:$lit"

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
