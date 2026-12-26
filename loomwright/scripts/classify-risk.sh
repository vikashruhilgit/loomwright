#!/usr/bin/env bash
# classify-risk.sh — the ONE deterministic implementation of the high-risk-diff heuristic that
# `skills/self-heal-advisory/SKILL.md` §"Advisory red-team lens" used to carry as prompt pseudo-code
# and that `automate-helpers.sh gate-eval` now judges as its sixth fail-CLOSED condition. Read-only:
# it never writes, never `cd`s into --root (every git call is `git -C "$root"`), never executes any
# content it reads (no eval / source — project patterns are matched with `case` and `grep -F` only).
#
# Usage:
#   classify-risk.sh <base_ref> <head_ref> [--root <dir>] [--owner-policy]   # default --root .
#   classify-risk.sh --paths <file> [--root <dir>] [--owner-policy]          # classify a path LIST (no diff), see below
#   classify-risk.sh --kind-table                                            # print the heuristic as a markdown table
#   classify-risk.sh --trusted-root <base_ref> <head_ref> [--root <dir>]     # ONLY the trusted-root paths, see below
#   classify-risk.sh --trusted-root-list                                     # print the trusted-root names, see below
#
# --trusted-root-list (the run-start config check's name source): the two trusted-root data lists below, one entry
# per line, in list order — `anydepth <name>` per TRUSTED_ROOT_ANYDEPTH entry, then `rootonly <path>` per
# TRUSTED_ROOT_ROOTONLY entry. Like --kind-table it answers at argument parse and exits 0: no git, no jq, no diff.
# It prints names only; how an entry matches a path is the trusted-root rule below. A consumer reads empty stdout
# or a line of any other shape as unreadable, never as an empty list.
#
# --trusted-root mode (the review-and-heal drain's refusal read): the trusted-root branch below alone, over the
# same `--no-renames -z` diff and the same `trusted_root_hit` matcher — no generic class, no owner policy, no
# project extension, no reason cap. ONE jq-built line, always exit 0:
#   {"trusted_root": ["<lowercased path>", ...], "source": "classify-risk.sh"}   every hit, deduplicated, in diff order
#   {"trusted_root": [], "source": "classify-risk.sh"}                           the diff changes no trusted-root file
#   {"trusted_root": null, "reasons": ["unclassifiable: <reason>"], "source": "classify-risk.sh"}
# The failure line carries the same closed reason set as the refs mode can reach before its project read
# (bad_args, jq_missing, not_a_git_repo, bad_ref, git_failed), with the reason on stderr; `--paths` or
# `--owner-policy` beside it is bad_args. "Clean" is a positive answer: a consumer reads empty stdout, an
# unparseable line or `null` as unreadable, never as an empty list. A path holding a newline is listed whole;
# one whose text after a newline itself begins `trusted-root: ` is listed as two entries (still a non-empty list).
#
# --owner-policy (gate-eval condition 6 passes it; owner decision R5 as amended 2026-12-22) — the script reads the
# OWNER'S per-repo risk policy itself: the automation profile's `risk_paths` for --root's repo, through the sibling
# `automation-profile.sh get <root> risk_paths --value` (user scope, keyed by the origin slug; never a repo file,
# never the PR, never a caller argument — so a caller still cannot hand the gate a verdict or a policy). The
# object then carries one more key, `"policy": "owner"|"builtin"`. Without the flag the output is byte-for-byte
# what it always was.
#   * `[]` (the default), an unreadable / malformed / unavailable profile, an origin that is not owner/repo, or a
#     value that is not a non-empty array of strings ⇒ `"policy": "builtin"`: the built-in heuristic below,
#     unchanged (failing toward the stricter classifier). One `owner_policy_unset — …` stderr line says why.
#   * a non-empty list ⇒ `"policy": "owner"`. The list REPLACES classes (a), (b) and (c): a changed path is
#     high-risk when it matches a pattern (`owner-policy: <path> matched <pattern>`), and the (a)/(b) keywords
#     count only on the changed lines of those files (`content: N changed line(s) on a high-risk path matched
#     <pattern>`, refs mode only), never anywhere else in the diff. Size is not judged. A pattern is matched
#     lowercased against the lowercased path, at the path root or after any `/`: `hooks/` (a `/`-terminated
#     entry) matches a path under any `hooks/` directory; any other entry is a `case` glob on the rest of the
#     path (`*` and `?` match across `/`), so `scripts/guard-*` matches `loomwright/scripts/guard-arm.sh`.
#   * Whatever the list says, these still park (the owner cannot drop them, the list only names more):
#     trusted-root (below), the project `.agent/risk.json` extension (below), PROTECTED files — the
#     test-integrity guard's own predicate, `guard-backstop.sh`'s `bs_is_protected_rel` (sourced, never
#     copied: test and lint configs, the guard scripts, `hooks.json`, git-hook dirs, settings files, plus
#     LOOMWRIGHT_GUARD_EXTRA_GLOBS) — reason `protected: <path>`; and GATE-CONFIG (GATE_CONFIG_ROOTONLY /
#     GATE_CONFIG_ANYDEPTH below: the CI workflows the required checks run from, `.supervisor/config.json`,
#     and the merge gate's own scripts) — reason `gate-config: <lowercased path>`. Both match either side of
#     a rename. A sourcing failure of guard-backstop.sh ⇒ `unclassifiable: protected_predicate_missing` (null).
#
# --paths mode (gate-auto.sh's risk read for a Launch Pad brief, which has a File Impact Map but no
# diff): <file> holds one repo-relative path per line. The path branches of (a) and (b), trusted-root and the project `.agent/risk.json` `paths[]`
# (read at HEAD — the committed tree, never the working tree) run over the listed paths; content and
# size cannot be judged from a path list and emit no reason (`changed_lines` is 0, `changed_files` the
# number of distinct listed paths). Same object shape and `source`. An unreadable list ⇒
# `unclassifiable: paths_unreadable`, an empty one ⇒ `unclassifiable: paths_empty`, a line holding any
# byte outside the allow-list [A-Za-z0-9._/+@-] (a decorated cell such as "`CLAUDE.md` (40)",
# "**CLAUDE.md**", a `:<line>` suffix, a markdown link or a `|` cell — not a bare path), a leading `/`,
# an empty `//` or `.`/`..` segment, or a line wrapped in `_…_` emphasis ⇒
# `unclassifiable: paths_malformed` (null all three: a list that cannot be read is never low-risk).
# A real path with another legal byte (`,` `=` `~` `%` space, non-ASCII) also reads null: the
# consumer then asks, the safe direction (this repo's `git ls-files` has none). It adds no exclude, flag or config to lower risk. The refs
# mode above is untouched by it: same code path, same output, byte for byte.
#
# Output (ONE JSON object on stdout, always exit 0):
#   {"high_risk": true|false|null,
#    "reasons": ["path: <file> matched <pattern>", "content: N changed line(s) matched <pattern>",
#                "size: changed_lines N > 400", "trusted-root: <file>",
#                "project: <file> matched <glob>", ...],
#    "changed_files": N, "changed_lines": N, "source": "classify-risk.sh"}
#   Reasons are prefixed `path:` / `content:` / `size:` / `trusted-root:` / `project:`, name the
#   matched pattern (a `trusted-root:` reason names the lowercased changed path itself), are
#   deduplicated, and are capped at 20 followed by one `+N more` entry.
#
# The heuristic (verbatim from the lens; `--kind-table` prints it from the SAME data lists below):
#   (a) security / financial / migration surfaces — path OR content, case-insensitive:
#       *auth*, *authz*, *security*, *crypto*, *secret*, *token*, *payment*, migrations/, terraform/,
#       packages/contracts/, *migration*
#       A changed PATH matches as a substring. A changed LINE matches a word pattern only when one of
#       its forms (the CONTENT_WORD_FORMS data list below — the one copy) is a WHOLE identifier part:
#       the line is split at camelCase humps, lowercased, and every byte outside a-z is a boundary
#       (`_`, `-`, `.`, `/`, digits, punctuation), so `AUTH_TOKEN`, `authToken` and `OAuth2` match
#       while "Authority" and "author" do not. A trailing `*` on a form means any lowercase letters
#       may follow. The slash entries (migrations/, terraform/, packages/contracts/) have no forms and
#       keep the substring content match.
#   (b) workflow-automation / orchestration / cross-agent prompt surfaces —
#       any changed path under .github/workflows/, hooks/, agents/, commands/, command-parts/, skills/
#       (the directory at the path root or anywhere below it — `command-parts/` is where the split
#       command docs' moved text lives, `docs/command-parts/<cmd>/`, so a parts-only edit to /setup,
#       /dreaming or /agent-help is as high-risk as the same edit to its router), OR path/content
#       matching (case-insensitive substring, content included):
#       workflow, automation, orchestration
#   (c) sheer size — changed_lines > 400 OR changed_files > 15, where changed_lines is the count of
#       `+`/`-` lines of `git diff <base>...<head>` (the `+++`/`---` file headers excluded) and
#       changed_files is the line count of `git diff <base>...<head> --name-only`. Three-dot, as the
#       lens always diffed.
#   "content" means the ADDED and REMOVED lines of that diff (not context lines and not the diff
#   headers — otherwise every path match would double as a content match).
#   trusted-root — the instruction / config files a PR is judged by. The names live ONLY in the two
#       data lists below: TRUSTED_ROOT_ANYDEPTH (exact basename at any depth — a
#       `/`-terminated directory also everything under it: the host loads a nested config dir's rules,
#       CLAUDE.md and skills when a file beside it is read) and
#       TRUSTED_ROOT_ROOTONLY (repo root only: exact path — a `/`-terminated directory also as its
#       bare `/`-less path — under a `/`-terminated directory, or an ANCESTOR of an entry, so a
#       symlink replacing the root config directory, or `.agent -> agentcfg`, cannot install
#       new config unseen).
#       Matched case-insensitively against BOTH sides of a rename (`git diff --name-only
#       --no-renames -z <base>...<head>`), never as a substring. One `trusted-root: <lowercased
#       path>` reason per matching path.
#
# Project extension — `.agent/risk.json` at `<base_ref>` (committed, ADD-ONLY; owner decision R5):
#   {"schema_version": 1, "paths": ["billing/**"], "content": ["stripe"]}
#   `paths[]` are shell `case` patterns matched against each changed path lowercased (so `*` and
#   `**` BOTH match across `/`, `?` matches one character, `[..]` is a class); `content[]` are
#   LITERAL words matched case-insensitively (`grep -iF`) against the changed lines. Both only ADD
#   surfaces: there is NO `exclude` key, NO flag, NO config key and NO way to mark a diff low-risk —
#   an `exclude` key present is ignored with `risk_json_exclude_ignored` on stderr, never honoured.
#   Malformed file (invalid JSON, non-object root, `paths`/`content` not an array of strings,
#   `schema_version` present but not 1) ⇒ generic-only result + `risk_json_malformed` on stderr —
#   never a failure and never `null`. Absent at `<base_ref>` (`git ls-tree --full-tree <base>
#   -- .agent .agent/risk.json` succeeds and lists no `.agent/risk.json` entry) ⇒ silent
#   generic-only; a FAILED probe (non-zero exit) ⇒ `unclassifiable: git_failed` (null), never
#   read as absence. The file is
#   read ONLY from `<base_ref>` (`git -C <root> show`), never from the working tree
#   or `<head_ref>`, so a PR cannot drop an entry and change the guarded path in one diff; `--root`
#   picks the repository only. A present blob that `git show` cannot read ⇒
#   `unclassifiable: git_failed` (null), never a silent drop of the project's entries. A base
#   `.agent` or `.agent/risk.json` that is a SYMLINK (tree mode 120000) ⇒
#   `unclassifiable: risk_json_symlink` (null): git reads never follow an in-tree link, and
#   following it could resolve into the PR's own working tree, so the owner's entries are
#   unreadable — fail CLOSED rather than silently absent. A base `.agent` that is a SUBMODULE
#   (gitlink, mode 160000) ⇒ `unclassifiable: risk_json_gitlink` (null) for the same reason. Only
#   the exact paths `.agent` and `.agent/risk.json` are judged; another symlink under `.agent/` is
#   not.
#
# Failure-mode split (CLAUDE.md §"Failure-Mode Invariants"): this script is a fail-SAFE EMITTER —
# it always exits 0. `high_risk: null` + `reasons: ["unclassifiable: <reason>"]` + the reason on
# stderr is emitted when the diff cannot be classified (bad_args, jq_missing, not_a_git_repo,
# bad_ref, git_failed, risk_json_symlink, risk_json_gitlink; --paths adds paths_unreadable,
# paths_empty and paths_malformed). Its CONSUMERS fail CLOSED: `gate-eval` parks on
# anything but an explicit `false` (`PARK: high_risk_diff`) with no override of any kind, and the
# Phase 4.5 lens treats `null` as "spawn the advisory pass" (the safe direction for an advisory lens is to run it).
# The jq-less `jq_missing` object (and a `bad_args` seen before jq is known) is the ONE
# shell-templated object in this file (emit_templated, in the --trusted-root mode's shape when that
# flag is given) — fixed literals only, no caller text; every other object is built with `jq --arg` /
# `--argjson`.
#
# HONEST LIMITS: the match is pattern-based, not semantic — a comment or a variable whose identifier
# part IS a form (`token`, `secret`) trips (a), and prose holding the whole word trips it too, by
# design: no file, path or flag skips content matching (changelog, docs and evidence lines are read
# like code). The whole-word rule also MISSES credential names the old substring rule caught:
# lower-case joined names (`csrftoken`, `accesstoken`, `authtoken`, `apitoken`), suffixed forms not
# listed (`tokenizer`, `tokenized`) and any unlisted prefix (`preauth`, `reauthenticate`); a path
# under an `*auth*` / `*secret*` / `*token*` name still matches, and a form is one word of data.
# The --owner-policy keyword count (`on a high-risk path matched`) is still a substring match: it
# only adds a reason to a path that already parks, so it cannot change a verdict.
# A path under `skills/` trips (b) however small the change. An ADDED line whose
# own content begins with `++` (or a REMOVED one beginning `--`) diffs as `+++…`/`---…`, is
# indistinguishable from a file header, and is not counted (nor content-matched). In an
# agent-orchestration repo (this one) nearly every PR touches agents/, commands/ or skills/, so
# nearly every PR is high-risk by construction — that is the owner's intent (R5), not a bug. The
# same holds for trusted-root: any PR touching a CLAUDE.md (at any depth) parks the merge gate.
# Trusted-root matching is by name only — an instruction file under any other name (an `@`-import
# target, a skill file outside the listed paths) is caught only if a generic branch catches it.
# A project that deliberately commits `.agent` (or `.agent/risk.json`) as a symlink gets
# `unclassifiable: risk_json_symlink` on EVERY diff — the gate parks until the file is a regular blob.
# Likewise a project whose `.agent` is a submodule gets `unclassifiable: risk_json_gitlink` on EVERY
# diff — the gate parks until `.agent` is a regular directory in the repository itself.
#
# Co-located static suite: test-classify-risk.sh.
#
# `set -f` (noglob) is LOAD-BEARING: the heuristic lists below are glob-SHAPED words (`*auth*`,
# `*token*`, `migrations/`, ...) iterated by unquoted word-split, and without `-f` every one of them
# pathname-expands against the CALLER'S cwd — an untracked `oauth2-proxy.yml` or a top-level
# `payments/` in the project silently replaced the pattern with the filename and turned an honest
# `true` into `false` (fail-OPEN — the gate cannot see it). No intentional pathname expansion exists
# in this file; `case` patterns (the `.agent/risk.json` `paths[]` match) are unaffected by `-f`.
# The suite's cwd-seeded case + its mutation control (delete the `-f`) keep this true.

set -fuo pipefail

SELF="classify-risk.sh"

# ---------------------------------------------------------------------------
# The heuristic as DATA — the classifier, --kind-table and --trusted-root-list all read these lists (no second copy).
# ---------------------------------------------------------------------------
GENERIC_GLOBS='*auth* *authz* *security* *crypto* *secret* *token* *payment* migrations/ terraform/ packages/contracts/ *migration*'
# Class-(a) content forms: one `<pattern>=<forms>` line per GENERIC_GLOBS word pattern. A changed line counts
# for <pattern> only when one form is a whole identifier part (content_word_hits); a trailing `*` = any
# lowercase letters follow. Forms are fixed lowercase [a-z*] data, never caller text, iterated under noglob.
# A pattern with no line here (the slash entries, the GENERIC_WORDS) keeps the substring match.
CONTENT_WORD_FORMS='*auth*=auth auths authn authz authenticat* authoriz* authoris* oauth unauthoriz* unauthenticat* unauthoris*
*authz*=authz
*security*=security
*crypto*=crypto*
*secret*=secret secrets
*token*=token tokens
*payment*=payment payments
*migration*=migration migrations'
GENERIC_DIRS='.github/workflows/ hooks/ agents/ commands/ command-parts/ skills/'
GENERIC_WORDS='workflow automation orchestration'
# Trusted-root surfaces — the files that carry the rules a PR is judged by. PLAIN words (no `*`, `?`
# or `[`), so noglob never touches them: the any-depth rule is a `case` on `*/<name>` built in code.
TRUSTED_ROOT_ANYDEPTH='CLAUDE.md AGENTS.md REVIEW.md CLAUDE.local.md .claude/'
TRUSTED_ROOT_ROOTONLY='.mcp.json .agent/rules/ .agent/risk.json selvedge.json'
SIZE_LINES=400
SIZE_FILES=15
# Gate-config surfaces (--owner-policy only; they park whatever the owner's list says): the CI workflows the
# gate's required checks run from and the config the drain and gate read (repo root only), and the trusted merge
# gate's own scripts (exact basename at any depth). PLAIN words, like the trusted-root lists.
GATE_CONFIG_ROOTONLY='.github/workflows/ .supervisor/config.json'
GATE_CONFIG_ANYDEPTH='classify-risk.sh automate-helpers.sh rules-gate-verdict.sh automation-profile.sh'
REASON_CAP=20

# ---------------------------------------------------------------------------
# --kind-table — the single source of the heuristic table. docs/RESULT_SCHEMAS.md carries the ONE
# committed copy between <!-- risk-table:begin --> / <!-- risk-table:end --> (byte-for-byte, gated
# by the test suite); the lens and the loop point here instead of restating. Builtins only.
# ---------------------------------------------------------------------------
list_as_code() {  # "a b c" -> "`a`, `b`, `c`"
  local out="" w
  for w in $1; do out="${out:+$out, }\`$w\`"; done
  printf '%s' "$out"
}
forms_as_code() {  # CONTENT_WORD_FORMS -> "`*auth*`: `auth`, `auths`, …; `*authz*`: `authz`; …"
  local out="" l
  while IFS= read -r l; do
    [ -z "$l" ] && continue
    out="${out:+$out; }\`${l%%=*}\`: $(list_as_code "${l#*=}")"
  done <<< "$CONTENT_WORD_FORMS"
  printf '%s' "$out"
}
print_kind_table() {
  printf '%s\n' \
    '| Branch | Rule | Scope | Reason prefix |' \
    '|--------|------|-------|---------------|' \
    "| (a) security / financial / migration | $(list_as_code "$GENERIC_GLOBS") | changed path, case-insensitive substring; OR changed line, where a word pattern counts a line only when one of its forms is a whole identifier part (camelCase split, lowercased, every byte outside \`a-z\` a boundary; a trailing \`*\` = any lowercase letters follow) — $(forms_as_code); the slash entries match a changed line as a case-insensitive substring | \`path:\` / \`content:\` |" \
    "| (b) workflow / orchestration surfaces | $(list_as_code "$GENERIC_DIRS") | changed path under that directory (at the root or anywhere below) | \`path:\` |" \
    "| (b) workflow / orchestration words | $(list_as_code "$GENERIC_WORDS") | changed path OR changed line, case-insensitive substring | \`path:\` / \`content:\` |" \
    "| (c) size | \`changed_lines > $SIZE_LINES\` | added+removed lines of \`git diff <base>...<head>\` (\`+++\`/\`---\` headers excluded) | \`size:\` |" \
    "| (c) size | \`changed_files > $SIZE_FILES\` | line count of \`git diff <base>...<head> --name-only\` | \`size:\` |" \
    "| trusted-root (instruction / config) | any depth: $(list_as_code "$TRUSTED_ROOT_ANYDEPTH"); repo root only: $(list_as_code "$TRUSTED_ROOT_ROOTONLY") | changed path on either side of a rename (\`--no-renames\`), case-insensitive: exact path (a \`/\`-terminated entry also without its \`/\`), under a \`/\`-terminated directory, an ancestor of a root-only entry, or exact basename for the any-depth names (a \`/\`-terminated one also covers everything under it) — never a substring | \`trusted-root:\` |" \
    '| project (add-only) | `.agent/risk.json` at `<base_ref>` `paths[]` (`case` globs — `*`/`**` match across `/`) and `content[]` (literal words, case-insensitive) | changed path / changed line; read from `<base_ref>` only, never the working tree; NO `exclude` key (R5) | `project:` |' \
    '| owner policy (`--owner-policy`, a non-empty `risk_paths`) | the automation profile'"'"'s `risk_paths` (user scope; R5 as amended 2026-12-22) — REPLACES (a), (b) and (c) | changed path, lowercased, at the root or after any `/` (`dir/` entry: under that directory; else a `case` glob); the (a)/(b) keywords only on those files'"'"' changed lines | `owner-policy:` / `content:` |' \
    "| protected (owner policy only) | the test-integrity guard's \`bs_is_protected_rel\` (guard-backstop.sh, sourced) | changed path on either side of a rename | \`protected:\` |" \
    "| gate-config (owner policy only) | repo root only: $(list_as_code "$GATE_CONFIG_ROOTONLY"); any depth: $(list_as_code "$GATE_CONFIG_ANYDEPTH") | changed path on either side of a rename, case-insensitive, matched like trusted-root | \`gate-config:\` |"
}
print_trusted_root_list() {  # --trusted-root-list: `anydepth <name>` / `rootonly <path>`, one line per list entry
  local w
  for w in $TRUSTED_ROOT_ANYDEPTH; do printf 'anydepth %s\n' "$w"; done
  for w in $TRUSTED_ROOT_ROOTONLY; do printf 'rootonly %s\n' "$w"; done
}

# ---------------------------------------------------------------------------
# Arg parse
# ---------------------------------------------------------------------------
base=""
head=""
root="."
npos=0
bad_args=""
paths_mode=""   # non-empty ⇒ --paths mode (D6): classify a path LIST, not a diff
paths_file=""
owner_flag=""   # non-empty ⇒ --owner-policy: read the owner's risk_paths (see the header)
# non-empty ⇒ --trusted-root mode. Read from the whole argv before the parse, so a bad_args seen before the
# flag still answers in this mode's shape.
tr_mode=""
for a in "$@"; do [ "$a" = "--trusted-root" ] && tr_mode=1; done
while [ $# -gt 0 ]; do
  case "$1" in
    --kind-table) print_kind_table; exit 0 ;;
    --trusted-root-list) print_trusted_root_list; exit 0 ;;
    --root)
      if [ $# -lt 2 ]; then bad_args="--root needs a directory argument"; break; fi
      root="$2"; shift 2 ;;
    --root=*) root="${1#--root=}"; shift ;;
    --paths)
      if [ $# -lt 2 ]; then bad_args="--paths needs a file argument"; break; fi
      paths_mode=1; paths_file="$2"; shift 2 ;;
    --paths=*) paths_mode=1; paths_file="${1#--paths=}"; shift ;;
    --owner-policy) owner_flag=1; shift ;;
    --trusted-root) tr_mode=1; shift ;;
    -h|--help)
      printf 'usage: %s <base_ref> <head_ref> [--root <dir>] [--owner-policy] | --paths <file> [--root <dir>] [--owner-policy] | --trusted-root <base_ref> <head_ref> [--root <dir>] | --trusted-root-list | --kind-table\n' "$SELF" >&2
      exit 0 ;;
    --*) bad_args="unknown option $1"; break ;;
    *)
      if [ "$npos" -eq 0 ]; then base="$1"; npos=1
      elif [ "$npos" -eq 1 ]; then head="$1"; npos=2
      else bad_args="unexpected argument"; break
      fi
      shift ;;
  esac
done
if [ -n "$paths_mode" ]; then
  [ -z "$bad_args" ] && [ "$npos" -gt 0 ] && bad_args="--paths takes no <base_ref> <head_ref>"
  [ -z "$bad_args" ] && [ -z "$paths_file" ] && bad_args="--paths must not be empty"
else
  [ -z "$bad_args" ] && [ "$npos" -lt 2 ] && bad_args="need <base_ref> and <head_ref>"
fi
[ -z "$bad_args" ] && [ -n "$tr_mode" ] && [ -n "$paths_mode" ] && bad_args="--trusted-root takes refs, not --paths"
[ -z "$bad_args" ] && [ -n "$tr_mode" ] && [ -n "$owner_flag" ] && bad_args="--trusted-root takes no --owner-policy"
[ -z "$bad_args" ] && [ -z "$root" ] && bad_args="--root must not be empty"
[ -z "$bad_args" ] && [ -z "$paths_mode" ] && { [ -z "$base" ] || [ -z "$head" ]; } && bad_args="refs must not be empty"
root="${root%/}"
[ -z "$root" ] && root="/"

# ---------------------------------------------------------------------------
# The ONE shell-templated object shape (used only when jq may be absent). Fixed literals only.
# ---------------------------------------------------------------------------
emit_templated() {
  # $1 = reason token (a fixed literal from this file, never caller text)
  if [ -n "$tr_mode" ]; then
    printf '{"trusted_root":null,"reasons":["unclassifiable: %s"],"source":"%s"}\n' "$1" "$SELF"
    exit 0
  fi
  printf '{"high_risk":null,"reasons":["unclassifiable: %s"],"changed_files":0,"changed_lines":0,"source":"%s"}\n' "$1" "$SELF"
  exit 0
}

if [ -n "$bad_args" ]; then
  printf '%s: unclassifiable — bad_args (%s)\n' "$SELF" "$bad_args" >&2
  if command -v jq >/dev/null 2>&1; then
    if [ -n "$tr_mode" ]; then
      jq -n -c --arg s "$SELF" '{trusted_root: null, reasons: ["unclassifiable: bad_args"], source: $s}'
      exit 0
    fi
    jq -n -c --arg s "$SELF" \
      '{high_risk: null, reasons: ["unclassifiable: bad_args"], changed_files: 0, changed_lines: 0, source: $s}'
    exit 0
  fi
  emit_templated "bad_args"
fi

if ! command -v jq >/dev/null 2>&1; then
  printf '%s: unclassifiable — jq_missing (jq is required to build the result object)\n' "$SELF" >&2
  emit_templated "jq_missing"
fi

emit_unclassifiable() {
  # $1 = reason token, $2 = detail (stderr only — never reaches the JSON)
  printf '%s: unclassifiable — %s (%s)\n' "$SELF" "$1" "$2" >&2
  if [ -n "$tr_mode" ]; then
    jq -n -c --arg r "unclassifiable: $1" --arg s "$SELF" '{trusted_root: null, reasons: [$r], source: $s}'
    exit 0
  fi
  jq -n -c --arg r "unclassifiable: $1" --arg s "$SELF" \
    '{high_risk: null, reasons: [$r], changed_files: 0, changed_lines: 0, source: $s}'
  exit 0
}

# ---------------------------------------------------------------------------
# The diff (read-only, git -C — never cd)
# ---------------------------------------------------------------------------
# --paths mode (D6) reads `.agent/risk.json` at HEAD: the project extension below reads it at "$base",
# so the path list is judged against the committed HEAD tree, never the working tree.
[ -n "$paths_mode" ] && { base="HEAD"; head="HEAD"; }
if ! git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  emit_unclassifiable "not_a_git_repo" "root=$root"
fi
for ref in "$base" "$head"; do
  if ! git -C "$root" rev-parse --verify --quiet "$ref^{commit}" >/dev/null 2>&1; then
    emit_unclassifiable "bad_ref" "ref=$ref root=$root"
  fi
done

tmp="$(mktemp -d 2>/dev/null)" || emit_unclassifiable "git_failed" "mktemp failed"
trap 'rm -rf "$tmp"' EXIT
# Reasons accumulate one per line in $tmp/reasons; dedupe + cap at the end.
reason() { printf '%s\n' "$1" >> "$tmp/reasons"; }
: > "$tmp/reasons"
# --trusted-root skips every class but trusted-root: the region down to the trusted-root block is refs/--paths only.
if [ -z "$tr_mode" ]; then
# The refs-mode lines inside the two `if [ -z "$paths_mode" ]` blocks keep their top-level indentation:
# test-classify-risk.sh's mutation controls anchor on it.
if [ -z "$paths_mode" ]; then
if ! git -C "$root" diff --name-only "$base...$head" > "$tmp/paths" 2>"$tmp/err"; then
  emit_unclassifiable "git_failed" "$(head -c 200 "$tmp/err" | tr '\n' ' ')"
fi
if ! git -C "$root" diff "$base...$head" > "$tmp/diff" 2>"$tmp/err"; then
  emit_unclassifiable "git_failed" "$(head -c 200 "$tmp/err" | tr '\n' ' ')"
fi
# Changed lines: `+`/`-` lines minus the `+++`/`---` file headers.
grep -E '^[+-]' "$tmp/diff" | grep -vE '^(\+\+\+|---)' > "$tmp/lines" || true
else
  # --paths: one repo-relative path per line (CR, surrounding blanks and a leading `./` dropped, blank
  # lines and duplicates skipped). No diff, so no changed lines: the content and size classes are not
  # applicable and emit no reason. An unreadable or empty list cannot be classified ⇒ null.
  [ -f "$paths_file" ] && [ -r "$paths_file" ] || emit_unclassifiable "paths_unreadable" "paths=$paths_file"
  PATHS_NOT_BARE_ERE='[^A-Za-z0-9._/+@-]|^/|//|(^|/)\.\.?(/|$)|^_.*_$'
  sed -e 's/\r$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's|^\./||' "$paths_file" 2>/dev/null \
    | awk 'length($0) > 0 && !seen[$0]++' > "$tmp/paths"
  [ -s "$tmp/paths" ] || emit_unclassifiable "paths_empty" "paths=$paths_file lists no path"
  # ALLOW-LIST, not a denylist of decorations: a line holding any byte outside [A-Za-z0-9._/+@-] (a
  # copied map cell's ` (40)`, backticks, `**bold**`, quotes, `:40`, a markdown link, a `|` cell, a
  # `- ` bullet, non-ASCII) is not a bare path and could hide a high-risk basename from every class
  # ⇒ null. Allowed bytes can still make a non-bare path, so those shapes are refused too: a leading
  # `/` (not repo-relative), an empty `//`, a `.` or `..` segment (`docs/../.mcp.json` would dodge the
  # root-only trusted-root match) and `_…_` emphasis wrapping the whole line. A real path using another legal byte
  # (`,` `=` `~` `%` space) also reads null: the gate then asks, the safe direction. env LC_ALL=C keeps
  # the ranges bytewise in every locale.
  if env LC_ALL=C grep -qE "$PATHS_NOT_BARE_ERE" "$tmp/paths"; then
    emit_unclassifiable "paths_malformed" "paths=$paths_file: $(env LC_ALL=C grep -m1 -E "$PATHS_NOT_BARE_ERE" "$tmp/paths" | head -c 120)"
  fi
  : > "$tmp/lines"
fi
# Word-normalized changed lines, one per changed line (empty under --paths, whose $tmp/lines is empty): camelCase
# humps split, lowercased, every byte outside a-z made a space. `env LC_ALL=C` keeps [A-Z] / [a-z] bytewise.
env LC_ALL=C sed -E -e 's/([A-Z]+)([A-Z][a-z])/\1 \2/g' -e 's/([a-z0-9])([A-Z])/\1 \2/g' "$tmp/lines" \
  | env LC_ALL=C tr '[:upper:]' '[:lower:]' | env LC_ALL=C tr -c 'a-z\n' ' ' > "$tmp/wlines"
changed_files="$(grep -c . "$tmp/paths" || true)"; changed_files="${changed_files:-0}"
changed_lines="$(grep -c . "$tmp/lines" || true)"; changed_lines="${changed_lines:-0}"
tr '[:upper:]' '[:lower:]' < "$tmp/paths" > "$tmp/lpaths"

# ---------------------------------------------------------------------------
# Matching helpers.
# ---------------------------------------------------------------------------
# content_hits <literal> -> number of changed lines containing it, case-insensitive (0 on empty)
content_hits() {
  [ -z "$1" ] && { echo 0; return; }
  local n; n="$(grep -icF -- "$1" "$tmp/lines" || true)"; echo "${n:-0}"
}

# content_forms_for <pattern> -> its CONTENT_WORD_FORMS forms on stdout; exit 1 when it has no forms line
content_forms_for() {
  local l
  while IFS= read -r l; do
    case "$l" in "$1="*) printf '%s' "${l#"$1="}"; return 0 ;; esac
  done <<< "$CONTENT_WORD_FORMS"
  return 1
}

# content_word_hits <pattern> -> number of word-normalized changed lines holding one of its forms as a whole
# word (0 when none). The ERE is built from the fixed forms data only (`*` -> `[a-z]*`), never caller text.
content_word_hits() {
  local forms f ere="" n
  forms="$(content_forms_for "$1")" || { echo 0; return; }
  for f in $forms; do ere="${ere:+$ere|}${f//\*/[a-z]*}"; done
  [ -z "$ere" ] && { echo 0; return; }
  n="$(env LC_ALL=C grep -cE -- "(^| )($ere)( |\$)" "$tmp/wlines" || true)"; echo "${n:-0}"
}

# content_hits_for <pattern> <literal> — the class-(a) content count: whole identifier parts for a pattern with a
# CONTENT_WORD_FORMS line, else the substring count of content_hits (slash entries, the (b) words).
content_hits_for() {
  if content_forms_for "$1" >/dev/null; then content_word_hits "$1"; else content_hits "$2"; fi
}

# strip_stars — `*auth*` -> `auth` (the literal the substring match uses)
strip_stars() { local s="$1"; s="${s#"${s%%[!*]*}"}"; s="${s%"${s##*[!*]}"}"; printf '%s' "$s"; }

# ---------------------------------------------------------------------------
# --owner-policy: the owner's risk_paths (automation profile, user scope). Empty / unreadable ⇒ the built-in
# classes below, unchanged. Patterns are read with jq and matched with `case` only — never eval.
# ---------------------------------------------------------------------------
owner_mode=""
policy=""
if [ -n "$owner_flag" ]; then
  policy="builtin"
  HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)"
  ap_out=""
  if [ -n "$HERE" ] && [ -r "$HERE/automation-profile.sh" ]; then
    ap_out="$(bash "$HERE/automation-profile.sh" get "$root" risk_paths --value 2>"$tmp/aperr" </dev/null)" || ap_out=""
  fi
  if [ -s "$tmp/aperr" ]; then
    printf '%s: owner_policy_unset — the profile read gave an advisory (%s); built-in heuristic\n' "$SELF" "$(head -n 1 "$tmp/aperr" | head -c 200)" >&2
  elif printf '%s' "$ap_out" | jq -e 'type == "array" and length > 0 and all(.[]; type == "string" and length > 0)' >/dev/null 2>&1; then
    printf '%s' "$ap_out" | jq -r '.[]' > "$tmp/policy"
    owner_mode=1; policy="owner"
  else
    printf '%s: owner_policy_unset — no risk_paths for this repo; built-in heuristic\n' "$SELF" >&2
  fi
fi

if [ -z "$owner_mode" ]; then
# (a) + (b)-words: path (case-insensitive substring) OR content (content_hits_for: whole identifier parts for a
# CONTENT_WORD_FORMS pattern, else a case-insensitive substring).
for pat in $GENERIC_GLOBS $GENERIC_WORDS; do
  lit="$(strip_stars "$pat" | tr '[:upper:]' '[:lower:]')"
  [ -z "$lit" ] && continue
  while IFS= read -r p; do
    [ -z "$p" ] && continue
    case "$p" in *"$lit"*) reason "path: $p matched $pat" ;; esac
  done < "$tmp/lpaths"
  n="$(content_hits_for "$pat" "$lit")"
  [ "$n" -gt 0 ] && reason "content: $n changed line(s) matched $pat"
done

# (b)-dirs: the directory at the path root or anywhere below.
for d in $GENERIC_DIRS; do
  ld="$(printf '%s' "$d" | tr '[:upper:]' '[:lower:]')"
  while IFS= read -r p; do
    [ -z "$p" ] && continue
    case "$p" in "$ld"*|*"/$ld"*) reason "path: $p matched $d" ;; esac
  done < "$tmp/lpaths"
done

# (c) size — refs mode only (a path list has no diff to measure).
[ -z "$paths_mode" ] && [ "$changed_lines" -gt "$SIZE_LINES" ] && reason "size: changed_lines $changed_lines > $SIZE_LINES"
[ -z "$paths_mode" ] && [ "$changed_files" -gt "$SIZE_FILES" ] && reason "size: changed_files $changed_files > $SIZE_FILES"
else
  # owner policy: a changed path matching a pattern, at the path root or after any `/`.
  : > "$tmp/opaths"
  while IFS= read -r g; do
    [ -z "$g" ] && continue
    lg="$(printf '%s' "$g" | tr '[:upper:]' '[:lower:]')"
    n=0
    while IFS= read -r p; do
      n=$((n + 1))
      [ -z "$p" ] && continue
      hit=""
      # shellcheck disable=SC2254 # unquoted on purpose: the owner's entry is a `case` glob
      case "$lg" in
        */) case "$p" in $lg*|*/$lg*) hit=1 ;; esac ;;
        *) case "$p" in $lg|*/$lg) hit=1 ;; esac ;;
      esac
      if [ -n "$hit" ]; then
        reason "owner-policy: $p matched $g"
        sed -n "${n}p" "$tmp/paths" >> "$tmp/opaths"   # the original-case path, for the content read
      fi
    done < "$tmp/lpaths"
  done < "$tmp/policy"
  # keywords count only on the changed lines of a high-risk path (refs mode: a path list has no lines).
  if [ -z "$paths_mode" ] && [ -s "$tmp/opaths" ]; then
    awk '!seen[$0]++ { print ":(literal)" $0 }' "$tmp/opaths" > "$tmp/ospecs"
    ospecs=()
    while IFS= read -r p; do ospecs+=("$p"); done < "$tmp/ospecs"
    if ! git -C "$root" diff "$base...$head" -- "${ospecs[@]}" > "$tmp/odiff" 2>"$tmp/err"; then
      emit_unclassifiable "git_failed" "$(head -c 200 "$tmp/err" | tr '\n' ' ')"
    fi
    grep -E '^[+-]' "$tmp/odiff" | grep -vE '^(\+\+\+|---)' > "$tmp/olines" || true
    for pat in $GENERIC_GLOBS $GENERIC_WORDS; do
      lit="$(strip_stars "$pat" | tr '[:upper:]' '[:lower:]')"
      [ -z "$lit" ] && continue
      on="$(grep -icF -- "$lit" "$tmp/olines" || true)"; on="${on:-0}"
      [ "$on" -gt 0 ] && reason "content: $on changed line(s) on a high-risk path matched $pat"
    done
  fi
fi
fi   # end of the refs/--paths-only region (--trusted-root resumes below)

# ---------------------------------------------------------------------------
# trusted-root — instruction / config surfaces. Its own path list: `--no-renames` reports BOTH
# sides of a rename (a root-only `.mcp.json` moved to `config/mcp.json` must still be seen), and
# `-z` keeps paths verbatim (no core.quotePath quoting that would hide a basename).
# ---------------------------------------------------------------------------
if [ -z "$paths_mode" ]; then
if ! git -C "$root" diff --name-only --no-renames -z "$base...$head" > "$tmp/trpaths" 2>"$tmp/err"; then
  emit_unclassifiable "git_failed" "$(head -c 200 "$tmp/err" | tr '\n' ' ')"
fi
else
  tr '\n' '\000' < "$tmp/paths" > "$tmp/trpaths"   # --paths: the listed paths, NUL-separated like -z
fi
tr '[:upper:]' '[:lower:]' < "$tmp/trpaths" > "$tmp/ltrpaths"
TR_ANY_L="$(printf '%s' "$TRUSTED_ROOT_ANYDEPTH" | tr '[:upper:]' '[:lower:]')"
TR_ROOT_L="$(printf '%s' "$TRUSTED_ROOT_ROOTONLY" | tr '[:upper:]' '[:lower:]')"

# trusted_root_hit <lowercased path> — 0 when it is a trusted-root surface. Exact / prefix / basename
# / ancestor `case` arms only, never a substring. The exact and ancestor arms close the symlink
# shape: a PR adding `cfg/settings.json` plus a symlink from the root config directory to `cfg`
# diffs as the bare, `/`-less directory path (mode 120000), never as a path under it.
trusted_root_hit() {
  local n m
  for n in $TR_ANY_L; do
    m="${n%/}"
    # exact basename — for a `/`-terminated directory entry its bare form (a symlink or file)
    case "$1" in "$m"|*/"$m") return 0 ;; esac
    # under a `/`-terminated directory entry, at any depth
    case "$n" in */) case "$1" in "$n"*|*/"$n"*) return 0 ;; esac ;; esac
  done
  for n in $TR_ROOT_L; do
    m="${n%/}"
    # exact path — also the bare `/`-less form of a directory entry (a symlink or file)
    case "$1" in "$m") return 0 ;; esac
    # an ANCESTOR of an entry (a `.agent` symlink replaces `.agent/rules/`, `.agent/risk.json`, ...)
    case "$m" in "$1"/*) return 0 ;; esac
    # under a `/`-terminated directory entry
    case "$n" in */) case "$1" in "$n"*) return 0 ;; esac ;; esac
  done
  return 1
}
while IFS= read -r -d '' p; do
  [ -z "$p" ] && continue
  trusted_root_hit "$p" && reason "trusted-root: $p"
done < "$tmp/ltrpaths"

# --trusted-root: the hits alone (the only reasons this mode records) — uncapped, deduplicated, in diff order.
# A line without the prefix continues the previous path (a path holding a newline), so no part of one is dropped.
if [ -n "$tr_mode" ]; then
  jq -R -s -c --arg s "$SELF" '
    reduce (rtrimstr("\n") | split("\n")[]) as $l ([];
      if ($l | startswith("trusted-root: ")) then . + [$l | ltrimstr("trusted-root: ")]
      elif length > 0 then .[length - 1] += "\n" + $l else . end)
    | reduce .[] as $p ([]; if any(.[]; . == $p) then . else . + [$p] end)
    | {trusted_root: ., source: $s}' "$tmp/reasons"
  exit 0
fi

# ---------------------------------------------------------------------------
# --owner-policy only: protected files and gate-config park whatever the owner's list says. Protected is the
# test-integrity guard's OWN predicate (guard-backstop.sh, sourced — its sourced form only defines tables and
# functions), judged on the original-case path of either rename side. Its extra-globs helper toggles `set +f`,
# so noglob is re-asserted after every call (load-bearing, see the `set -f` note at the top).
# ---------------------------------------------------------------------------
gate_config_hit() {
  local n m
  for n in $GC_ANY_L; do
    case "$1" in "$n"|*/"$n") return 0 ;; esac
  done
  for n in $GC_ROOT_L; do
    m="${n%/}"
    case "$1" in "$m") return 0 ;; esac
    case "$m" in "$1"/*) return 0 ;; esac
    case "$n" in */) case "$1" in "$n"*) return 0 ;; esac ;; esac
  done
  return 1
}
if [ -n "$owner_mode" ]; then
  # shellcheck source=guard-backstop.sh
  if ! . "$HERE/guard-backstop.sh" 2>/dev/null || ! declare -F bs_is_protected_rel >/dev/null 2>&1; then
    emit_unclassifiable "protected_predicate_missing" "$HERE/guard-backstop.sh could not be sourced"
  fi
  set -f
  GC_ANY_L="$(printf '%s' "$GATE_CONFIG_ANYDEPTH" | tr '[:upper:]' '[:lower:]')"
  GC_ROOT_L="$(printf '%s' "$GATE_CONFIG_ROOTONLY" | tr '[:upper:]' '[:lower:]')"
  while IFS= read -r -d '' p; do
    [ -z "$p" ] && continue
    if bs_is_protected_rel "$root" "$p"; then set -f; reason "protected: $p"; fi
    set -f
  done < "$tmp/trpaths"
  while IFS= read -r -d '' p; do
    [ -z "$p" ] && continue
    gate_config_hit "$p" && reason "gate-config: $p"
  done < "$tmp/ltrpaths"
fi

# ---------------------------------------------------------------------------
# Project extension — .agent/risk.json at <base_ref> (add-only; strict shape; never trusted as code).
# Read from the BASE ref only — the working tree and <head_ref> are the PR's own and never read.
# ---------------------------------------------------------------------------
# Presence probe: `ls-tree` reads trees only, so it separates "absent" (exit 0, empty output) from
# "git failed" (non-zero ⇒ unclassifiable) — a failed probe is never read as absence. When `.agent`
# is a directory the probe lists its direct children (not `.agent` itself); when it is a single
# entry (link, gitlink, file) it lists `.agent` alone. Only the records whose path is EXACTLY
# `.agent` or `.agent/risk.json` are judged — any other child (an unrelated `.agent/notes-link`
# symlink) is ignored. Per mode on those two paths:
#   120000 symlink on either path ⇒ `unclassifiable: risk_json_symlink` (null): `ls-tree` and
#          `git show <base>:<path>` never follow an in-tree link, and following it could resolve
#          into the PR's working tree, so the owner's entries are unreadable — fail CLOSED.
#   160000 gitlink on `.agent` ⇒ `unclassifiable: risk_json_gitlink` (null): a submodule's contents
#          are not in this repository's base tree, so the entries are unreadable — fail CLOSED.
#          A gitlink at `.agent/risk.json` is "present" and its `git show` read fails ⇒ git_failed.
#   040000 tree on `.agent` ⇒ the normal directory case; at `.agent/risk.json` ⇒ present, and the
#          read tree listing is not JSON ⇒ risk_json_malformed (generic-only, stderr).
#   100644/100755 on `.agent` (a regular file) ⇒ no risk.json can exist ⇒ silent generic-only.
rj_label="$base:.agent/risk.json"
if ! git -C "$root" ls-tree -z --full-tree "$base" -- .agent .agent/risk.json > "$tmp/rjls" 2>"$tmp/err"; then
  emit_unclassifiable "git_failed" "base risk.json probe failed: $(head -c 200 "$tmp/err" | tr '\n' ' ')"
fi
rj_present=""
while IFS= read -r -d '' rec; do   # one record per entry: "<mode> <type> <oid>\t<path>"
  rp="${rec#*$'\t'}"
  case "$rp" in .agent|.agent/risk.json) ;; *) continue ;; esac
  case "$rec" in
    120000\ *)
      emit_unclassifiable "risk_json_symlink" "base $rp is a symlink (mode 120000); the committed project entries cannot be read without following it" ;;
  esac
  case "$rp:$rec" in
    .agent:160000\ *)
      emit_unclassifiable "risk_json_gitlink" "base $rp is a submodule (mode 160000); the committed project entries are not in this repository's base tree" ;;
  esac
  [ "$rp" = ".agent/risk.json" ] && rj_present=1
done < "$tmp/rjls"
if [ -n "$rj_present" ]; then
  rj="$tmp/base-risk.json"
  if ! git -C "$root" show "$base:.agent/risk.json" > "$rj" 2>"$tmp/err"; then
    emit_unclassifiable "git_failed" "base risk.json unreadable: $(head -c 200 "$tmp/err" | tr '\n' ' ')"
  fi
  shape="$(jq -r '
    if type != "object" then "malformed"
    elif (has("schema_version") and .schema_version != 1) then "malformed"
    elif (has("paths") and ((.paths|type) != "array" or any(.paths[]; type != "string"))) then "malformed"
    elif (has("content") and ((.content|type) != "array" or any(.content[]; type != "string"))) then "malformed"
    else "ok" end' "$rj" 2>/dev/null || echo malformed)"
  if [ "$shape" != "ok" ]; then
    printf '%s: risk_json_malformed — %s ignored (expected {"schema_version":1,"paths":[..],"content":[..]}); generic heuristic only\n' "$SELF" "$rj_label" >&2
  else
    if jq -e 'has("exclude")' "$rj" >/dev/null 2>&1; then
      printf '%s: risk_json_exclude_ignored — %s carries an "exclude" key; projects may only ADD surfaces (R5), the key is ignored\n' "$SELF" "$rj_label" >&2
    fi
    # paths[]: case patterns against the lowercased changed path — matched with `case`, never eval.
    while IFS= read -r g; do
      [ -z "$g" ] && continue
      lg="$(printf '%s' "$g" | tr '[:upper:]' '[:lower:]')"
      while IFS= read -r p; do
        [ -z "$p" ] && continue
        # shellcheck disable=SC2254
        case "$p" in $lg) reason "project: $p matched $g" ;; esac
      done < "$tmp/lpaths"
    done < <(jq -r '.paths // [] | .[]' "$rj")
    # content[]: literal words, case-insensitive (grep -iF — never a regex).
    while IFS= read -r w; do
      [ -z "$w" ] && continue
      n="$(content_hits "$w")"
      [ "$n" -gt 0 ] && reason "project: $n changed line(s) matched $w"
    done < <(jq -r '.content // [] | .[]' "$rj")
  fi
fi

# ---------------------------------------------------------------------------
# Dedupe, cap, emit.
# ---------------------------------------------------------------------------
awk '!seen[$0]++' "$tmp/reasons" > "$tmp/uniq"
total="$(grep -c . "$tmp/uniq" || true)"; total="${total:-0}"
if [ "$total" -gt "$REASON_CAP" ]; then
  head -n "$REASON_CAP" "$tmp/uniq" > "$tmp/capped"
  printf '+%s more\n' "$((total - REASON_CAP))" >> "$tmp/capped"
else
  cp "$tmp/uniq" "$tmp/capped"
fi
if [ "$total" -gt 0 ]; then hr=true; else hr=false; fi

jq -n -c --argjson hr "$hr" --arg raw "$(cat "$tmp/capped")" \
  --argjson cf "$changed_files" --argjson cl "$changed_lines" --arg s "$SELF" --arg pol "$policy" \
  '{high_risk: $hr, reasons: ($raw | split("\n") | map(select(length > 0))), changed_files: $cf, changed_lines: $cl, source: $s}
   + (if $pol == "" then {} else {policy: $pol} end)'
exit 0
