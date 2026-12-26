#!/usr/bin/env bash
# test-classify-risk.sh — static self-tests for classify-risk.sh (the ONE high-risk-diff
# heuristic behind `automate-helpers.sh gate-eval` condition 6 and the Phase 4.5 red-team lens).
# Builds a fixture git repo in `mktemp -d` and runs the script from a DIFFERENT cwd with --root,
# proving the read-only / never-cd contract. No network, nothing outside the temp dir is touched.
# Exit 0 = all pass, 1 = any failure. Mirrors test-verify-provides.sh. UNCOUNTED by the doc-currency
# gate (a plain script, not an agent/command/skill/hook).
#
# Covers (AC3 / AC4 / AC5 / AC8 of brief 2026-09-13-high-risk-park-in-trusted-merge-gate):
#   A. output contract — one JSON object, always exit 0, fixed key set, source field
#   B. generic branches: (a) path match, (a) content-only match on an innocuous path, (a) a terraform/ and a
#      packages/contracts/ path (B6b/B6c), (b) workflow
#      directory (incl. a parts-only docs/command-parts/ edit), (b) word, (c) size by lines (>400), (c) size by files (>15); a clean small diff ⇒
#      false with reasons []; reasons are prefixed + name the pattern; case-insensitive
#   C. .agent/risk.json committed on a per-variant base branch (`base-rj-*`) — `paths` glob (`**`
#      across `/`) and `content` literal extend; malformed (string `paths`, non-object root, invalid
#      JSON) ⇒ generic-only + `risk_json_malformed` on stderr, never null; `exclude` ⇒ ignored +
#      `risk_json_exclude_ignored`, never honoured; absent at the base ⇒ silent; a cwd file is unread
#   D. unclassifiable ⇒ null + `unclassifiable: <reason>` + stderr, exit 0: bad ref, not a git
#      repo, bad args (missing refs, --root with no value, empty --root, unknown option); jq off
#      PATH ⇒ the ONE shell-templated object is still valid JSON
#   E. --kind-table == the docs/RESULT_SCHEMAS.md `<!-- risk-table:begin/end -->` block byte-for-byte
#   F. validate-supervisor-result.py accepts a SUPERVISOR_RESULT carrying the nested
#      `risk_classification` object (additive, schema_version stays 1)
#   G. read-only: the fixture repo's worktree and index are unchanged after every run
#   H. mutation control (LESSONS fa32a308): delete the content-match branch from a COPY of the
#      script (gated on non-empty + differs + `bash -n`) ⇒ the content-only case goes red while
#      the path case stays green — the case tests the branch, not the harness
#   I. cwd-independence (PR #219 review): the glob-SHAPED heuristic words (`*auth*`, `*token*`,
#      `migrations/`, ...) are word-split unquoted, so without `set -f` they pathname-expand against
#      the CALLER'S cwd. Run the auth diff from a cwd seeded with `oauth2-proxy.yml`, `tokens.css`,
#      `migrations/`, `payments/` ⇒ still true with the `*auth*` reason, and `--kind-table` is
#      byte-identical to the clean-cwd output; independent mutation control deletes the `-f` from a
#      COPY (gated on non-empty + differs + `bash -n`) ⇒ the seeded-cwd case goes red
#   J. trusted-root branch: one case per surface (reason form `trusted-root: <lowercased path>`);
#      add / edit / delete / rename (both sides, incl. a root-only `.mcp.json` rename under forced
#      rename detection); any-depth names vs repo-root-only entries; look-alike names never match
#      (no substring); a cwd seeded with trusted-root names changes nothing; symlink shapes — the
#      bare root config dir, an `.agent` ancestor, `.agent/rules` — are caught (exact / ancestor)
#   K. `.agent/risk.json` is read from `<base_ref>` only: a head that drops an entry is still judged
#      by the base's entry; an uncommitted working-tree file and a head-only file are unread; an
#      invalid base file is generic-only and trusted-root still applies; a present base blob whose
#      `git show` fails (PATH-stub git), a failed `ls-tree` presence probe, or a base blob missing
#      from the object store ⇒ null + `unclassifiable: git_failed`, never read as absent; a base
#      whose `.agent` (or `.agent/risk.json`) is a symlink ⇒ null + `unclassifiable: risk_json_symlink`;
#      an unrelated symlink under a real `.agent/` is not judged (true + project:); a base whose
#      `.agent` is a submodule (gitlink) ⇒ null + `unclassifiable: risk_json_gitlink`
#   L. mutation controls for J/K, one per pinned rule (reason line deleted, working-tree read,
#      `--no-renames` dropped, root-only arm made any-depth, exact arm made a substring, failed
#      `git show` falls through, exact arm deleted, ancestor arm deleted, failed `ls-tree` presence
#      probe falls through, symlink probe deleted, exact-path filter dropped, gitlink arm deleted),
#      each gated on non-empty + differs + `bash -n`
#   M. `--paths <file>` mode: a listed path under agents/ or matching *auth* ⇒ true with a `path:`
#      reason (a terraform/ and a packages/contracts/ path too, M2b/M2c, each with a mutation control M15/M16);
#      only low-risk paths ⇒ false (blank / `./` / duplicate lines normalised, no size class);
#      an unreadable list or a directory ⇒ null `paths_unreadable`, an empty one ⇒ null `paths_empty`;
#      trusted-root applies; the project `.agent/risk.json` `paths[]` is read at HEAD, never the working
#      tree; refs given with --paths ⇒ bad_args; mutation controls (true unconditionally, the
#      unreadable-list line deleted, the class (b) directory match deleted). The refs-mode legs A–L are
#      the byte-identical half: A1 pins the exact key set, B–L the reasons
#   O. `--owner-policy` (owner decision R5 as amended 2026-12-22): the owner's `risk_paths` read from the
#      user-scope automation profile. Live case (run automate-2026-12-17-202218) replayed from
#      fixtures/risk-policy-live-case/: the replay reproduces the live built-in verdicts exactly (O1); with no
#      policy the verdict is the built-in one and a flag-less call has no `policy` key (O2); under a policy
#      without `skills/`, #1267 reads false (O3) and #1266 still parks (O4), even under a policy that drops
#      `hooks/` (protected files, O5); keywords count only on a listed path (O6); gate-config, trusted-root,
#      protected test configs and `.agent/risk.json` park whatever the list says (O7-O9, O11); a malformed
#      profile reads built-in (O10); size is not judged (O12); pattern matching (O13); mutation controls
#      OM1-OM4 (protected line, gate-config line, keyword scoping, the no-policy fallback); the two fail-CLOSED
#      reads under a policy: a protected-file predicate that cannot be loaded (O14) and a scoped content diff
#      that git refuses (O15) each read null + unclassifiable, never a silent false, with mutants OM5/OM6
#   P. `--trusted-root <base> <head>` (brief 2026-12-23-drain-refuses-trusted-root-change AC1/AC2): one line,
#      exact key set; a clean diff ⇒ [] (P1); lowercased hits (P2); a hit the refs mode's 20-reason cap hides is
#      still listed (P3); more than 20 hits all listed in diff order (P4); deduplicated (P5); a path holding a
#      newline kept whole (P5b); rename / delete /
#      symlink shapes (P6); the list equals the refs mode's own trusted-root: reasons (P7, one matcher); a diff
#      that cannot be read ⇒ null + unclassifiable: <reason>, exit 0, never [] (P8); read-only (P9); refs /
#      --paths / --kind-table byte-identical to the base commit (P10/P11); mutation controls PM1-PM4 (cap
#      applied, refs object printed first, every path listed, failure branch prints [])
#   Q. class-(a) content is whole-word (brief 2026-12-24-risk-classifier-whole-word-content): a MUST / MUST-NOT
#      table, one fixture per token on src/app/handler.ts — MUST tokens (AUTH_TOKEN, authToken, csrfToken,
#      UnauthorizedException, …) each yield the exact `content:` reason of every pattern they name, MUST-NOT
#      tokens (Authority, author, authored, Authorship, secretary, insecurity, noncryptographic, immigration) read
#      false with no `content:` reason; a
#      changelog "Authority" line reads false (Q2), AUTH_TOKEN on changelog.d/ and docs/evidence/ still matches
#      (no path skips content, Q3), the path rule (Q4), project content[] (Q5) and the (b) words (Q6) keep their
#      substring match; mutation controls QM1-QM17, one per ## Pin mutations row (QM17 serves both
#      `grep -icwF` rows), plus QM18/QM19 for the British `authoris*` / `unauthoris*` forms and
#      QM20-QM33 for every remaining CONTENT_WORD_FORMS form, each gated on
#      the literal occurring once + non-empty + differs + `bash -n`
#   R. `--trusted-root-list` (brief 2026-12-26-config-check-instruction-files H1): one `anydepth <name>` /
#      `rootonly <path>` line per entry of the script's two trusted-root lists, exit 0 (R1); same answer with
#      nothing on PATH, outside a git repo, from a cwd seeded with files (R2); a name added to either list of a
#      COPY is printed with no other edit (R3 / R4); mutation controls RM1 (the rootonly print line deleted ⇒ R1 red) and RM2
#      (the any-depth read replaced by the literal names ⇒ R3 red while R1 stays green)
#   S. the project config dir at any depth: every kind of file in a nested one is listed (S1), in both modes (S1b);
#      delete / rename (S2), case (S3) and symlink (S4) shapes; a risk.json in the PR cannot switch it off (S5);
#      look-alikes are not listed (S6); the root one still is (S7); --trusted-root-list prints the entry (S8), which
#      config-integrity.sh reads; mutation controls SM1 (no nested files) and SM2 (no bare path)

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="$HERE/classify-risk.sh"
# docs/RESULT_SCHEMAS.md is an index; the risk table lives in the SUPERVISOR_RESULT split
# file. E2's one-copy count runs over the index AND every split file (the whole schema doc).
SCHEMAS="$HERE/../docs/result-schemas/supervisor-result.md"
SCHEMAS_ALL_DOC="$HERE/../docs/RESULT_SCHEMAS.md $(ls "$HERE"/../docs/result-schemas/*.md "$HERE"/../docs/result-schemas/automate-run/*.md 2>/dev/null | tr '\n' ' ')"
VALIDATOR="$HERE/validate-supervisor-result.py"
BASH_BIN="$(command -v bash)"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

if ! command -v jq >/dev/null 2>&1; then
  echo "test-classify-risk.sh: jq is required to run this suite"; echo "RESULT: 0 passed, 1 failed"; exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
ELSEWHERE="$TMP/elsewhere"; mkdir -p "$ELSEWHERE"

# --- fixture repo -------------------------------------------------------------------------
# main: README.md + src/utils/format.ts; one branch per case, each ONE commit off main.
R="$TMP/repo"; mkdir -p "$R"
( cd "$R" && git init -q . && git config user.email t@example.com && git config user.name t \
  && git checkout -qb main && mkdir -p src/utils billing docs \
  && printf 'hello\n' > README.md && printf 'export const a = 1;\n' > src/utils/format.ts \
  && printf 'x\n' > billing/base.ts && git add -A && git commit -qm base )

mk_from() {  # mk_from <base branch> <name> <shell snippet run inside the repo>  — commits everything
  ( cd "$R" && git checkout -q "$1" && git checkout -qb "$2" && eval "$3" && git add -A && git commit -qm "$2" ) >/dev/null 2>&1
}
mk_branch() { mk_from main "$@"; }  # mk_branch <name> <snippet> — one commit off main
mk_branch clean       'printf "one\ntwo\nthree\n" >> README.md'
mk_branch path-auth   'mkdir -p src/Auth && printf "x\n" > src/Auth/login.ts'
mk_branch content-tok 'printf "const token = \"abc\";\n" >> src/utils/format.ts'
mk_branch wf-dir      'mkdir -p .github/workflows && printf "on: push\n" > .github/workflows/ci.yml'
mk_branch skills-dir  'mkdir -p loomwright/skills/x && printf "y\n" > loomwright/skills/x/SKILL.md'
mk_branch parts-dir   'mkdir -p loomwright/docs/command-parts/setup && printf "y\n" > loomwright/docs/command-parts/setup/memory.md'
mk_branch word-path   'mkdir -p docs; printf "z\n" > docs/Orchestration.md'
mk_branch big-lines   'i=0; while [ $i -lt 401 ]; do printf "line %s\n" $i >> README.md; i=$((i+1)); done'
mk_branch many-files  'mkdir -p docs; i=0; while [ $i -lt 16 ]; do printf "f\n" > "docs/f$i.md"; i=$((i+1)); done'
mk_branch billing     'printf "charge()\n" > billing/x.ts'
mk_branch tf-dir      'mkdir -p infra/terraform && printf "x\n" > infra/terraform/main.tf'
mk_branch contracts   'mkdir -p packages/contracts && printf "x\n" > packages/contracts/api.ts'
mk_branch stripe      'printf "call Stripe here\n" >> README.md'
mk_branch stub-header 'printf "++x\n" >> README.md'
# .agent/risk.json is read from the BASE ref's tip, so each risk.json variant is its own base branch
# (main itself carries none). The generic heads above are cut from main, so `<base-rj-*>...<head>`
# diffs from the merge base (main) and never includes the risk.json commit.
mk_branch base-rj-ok           'mkdir -p .agent && printf "{\"schema_version\":1,\"paths\":[\"billing/**\"],\"content\":[\"stripe\"]}\n" > .agent/risk.json'
mk_branch base-rj-str          'mkdir -p .agent && printf "{\"schema_version\":1,\"paths\":\"billing/**\"}\n" > .agent/risk.json'
mk_branch base-rj-nonobj       'mkdir -p .agent && printf "[1,2]\n" > .agent/risk.json'
mk_branch base-rj-invalid      'mkdir -p .agent && printf "{not json\n" > .agent/risk.json'
mk_branch base-rj-exclude      'mkdir -p .agent && printf "{\"schema_version\":1,\"paths\":[\"billing/**\"],\"exclude\":[\"billing/**\"]}\n" > .agent/risk.json'
mk_branch base-rj-exclude-only 'mkdir -p .agent && printf "{\"schema_version\":1,\"exclude\":[\"*\"]}\n" > .agent/risk.json'
# Symlinked bases (review iteration 2): git reads never follow an in-tree link (mode 120000).
mk_branch base-rj-agentlink 'mkdir -p agentcfg && printf "{\"schema_version\":1,\"paths\":[\"billing/**\"]}\n" > agentcfg/risk.json && ln -s agentcfg .agent'
mk_branch base-rj-filelink  'mkdir -p .agent rjcfg && printf "{\"schema_version\":1,\"paths\":[\"billing/**\"]}\n" > rjcfg/risk.json && ln -s ../rjcfg/risk.json .agent/risk.json'
# Review iteration 3: an UNRELATED symlink under a real `.agent/` dir must not be judged; a base whose
# `.agent` is a submodule (gitlink, mode 160000) — built with update-index, since `git add -A` would
# stage the missing work-tree dir as a deletion.
mk_branch base-rj-notelink 'mkdir -p .agent && printf "{\"schema_version\":1,\"paths\":[\"billing/**\"]}\n" > .agent/risk.json && ln -s ../x.txt .agent/notes-link'
( cd "$R" && git checkout -q main && git checkout -qb base-rj-gitlink \
  && git update-index --add --cacheinfo "160000,$(git rev-parse main),.agent" && git commit -qm base-rj-gitlink \
  && git checkout -q main ) >/dev/null 2>&1
# Heads cut FROM base-rj-ok (a PR against a base that has the project extension).
mk_from base-rj-ok rj-drop 'printf "{\"schema_version\":1,\"paths\":[],\"content\":[\"stripe\"]}\n" > .agent/risk.json && printf "y\n" > billing/x.txt'
mk_from base-rj-ok rj-keep 'printf "y\n" > billing/x.txt'
# Trusted-root fixtures: base-tr carries the root-only files so heads can edit / delete / rename them.
mk_branch base-tr 'printf "rules v1\n" > CLAUDE.md && printf "{\"mcpServers\":{}}\n" > .mcp.json && mkdir -p .agent/rules && printf "{\"r\":1}\n" > .agent/rules/process.json && printf "{\"v\":1}\n" > .agent/verify.json && printf "{\"v\":1}\n" > selvedge.json'
mk_from base-tr tr-claude-edit  'printf "rules v2\n" >> CLAUDE.md'
mk_from base-tr tr-rules-del    'git rm -q .agent/rules/process.json'
mk_from base-tr tr-claude-mv    'mkdir -p docs && git mv CLAUDE.md docs/CLAUDE.md'
mk_from base-tr tr-mcp-mv       'mkdir -p config && git mv .mcp.json config/mcp.json'
mk_from base-tr tr-verify-edit  'printf "{\"v\":2}\n" > .agent/verify.json'
mk_from base-tr tr-verify-del   'git rm -q .agent/verify.json'
mk_from base-tr tr-selvedge-edit 'printf "{\"v\":2}\n" > selvedge.json'
mk_from base-tr tr-selvedge-del  'git rm -q selvedge.json'
mk_branch tr-claude-new    'printf "rules v1\n" > CLAUDE.md'
mk_branch tr-agents        'printf "rules\n" > AGENTS.md'
mk_branch tr-mcp           'printf "{\"mcpServers\":{}}\n" > .mcp.json'
TR_CDIR_FILE='.claude/settings.json'   # the root-only config-dir fixture, named once (vendor-coupling: reuse)
mk_branch tr-claude-dir    "mkdir -p \"\$(dirname $TR_CDIR_FILE)\" && printf '{}\n' > $TR_CDIR_FILE"
mk_branch tr-rules         'mkdir -p .agent/rules && printf "{\"r\":1}\n" > .agent/rules/process.json'
mk_branch tr-riskjson      'mkdir -p .agent && printf "{\"schema_version\":1,\"paths\":[\"*\"]}\n" > .agent/risk.json'
mk_branch tr-verify        'mkdir -p .agent && printf "{\"v\":1}\n" > .agent/verify.json'
mk_branch tr-selvedge      'printf "{\"v\":1}\n" > selvedge.json'
mk_branch tr-review        'printf "rules\n" > REVIEW.md'
mk_branch tr-claude-local  'printf "rules\n" > CLAUDE.local.md'
mk_branch tr-nested-claude 'mkdir -p sub/dir && printf "rules\n" > sub/dir/CLAUDE.md'
mk_branch tr-nested-agents 'mkdir -p sub && printf "rules\n" > sub/AGENTS.md'
mk_branch tr-nested-mcp    'mkdir -p sub && printf "{}\n" > sub/.mcp.json'
mk_branch tr-nested-verify 'mkdir -p sub/.agent && printf "{}\n" > sub/.agent/verify.json'
mk_branch tr-nested-selvedge 'mkdir -p sub && printf "{}\n" > sub/selvedge.json'
# Symlink shapes: the diff names only the link itself (mode 120000), never a path under it.
# The config dir at depth (S): the host loads a nested one's rules, CLAUDE.md and skills when a file beside it is read,
# and everything in it (settings, hooks, commands, agents) in a session started there.
TR_CDIR="$(dirname "$TR_CDIR_FILE")"
mk_branch base-ncd "mkdir -p docs/arch/$TR_CDIR/rules && printf 'v1\n' > docs/arch/$TR_CDIR/rules/x.md"
mk_branch tr-ncd-files "for f in rules/x.md rules/sub/y.md skills/s/SKILL.md commands/c.md agents/a.md settings.json settings.local.json output-styles/o.md; do mkdir -p \"docs/arch/$TR_CDIR/\$(dirname \$f)\" && printf 'x\n' > \"docs/arch/$TR_CDIR/\$f\"; done; git add -f docs/arch"   # -f: a user-level gitignore may hide settings.local.json
mk_branch tr-ncd-case  "d=docs/arch/$(printf '%s' "$TR_CDIR" | tr '[:lower:]' '[:upper:]')/Rules && mkdir -p \"\$d\" && printf 'x\n' > \"\$d/X.md\""
mk_branch tr-ncd-link  "mkdir -p docs/arch cfg/rules && printf 'x\n' > cfg/rules/x.md && ln -s ../../cfg docs/arch/$TR_CDIR"
mk_branch tr-ncd-off   "mkdir -p docs/arch/$TR_CDIR/rules .agent && printf 'x\n' > docs/arch/$TR_CDIR/rules/x.md && printf '{\"schema_version\":1,\"paths\":[],\"exclude\":[\"docs/**\"]}\n' > .agent/risk.json"
mk_from base-ncd tr-ncd-del "git rm -q docs/arch/$TR_CDIR/rules/x.md"
mk_from base-ncd tr-ncd-mv  "git mv docs/arch/$TR_CDIR/rules/x.md docs/arch/x.md"
mk_branch tr-ncd-lookalike "for d in docs/dot-claude/rules docs/my$TR_CDIR/rules docs/$TR_CDIR-notes/rules docs/claude/rules docs/rules; do mkdir -p \"\$d\" && printf 'x\n' > \"\$d/x.md\"; done; printf 'x\n' > docs/x$TR_CDIR"
mk_branch tr-cdir-symlink  'mkdir -p cfg && printf "{}\n" > cfg/settings.json && ln -s cfg "$(dirname '"$TR_CDIR_FILE"')"'
mk_branch tr-agent-symlink 'mkdir -p agentcfg/rules && printf "{}\n" > agentcfg/rules/p.json && printf "{}\n" > agentcfg/verify.json && ln -s agentcfg .agent'
mk_branch tr-rules-symlink 'mkdir -p .agent rulescfg && printf "{}\n" > rulescfg/p.json && ln -s ../rulescfg .agent/rules'
# Names that merely CONTAIN a trusted-root name (as a substring, or at the wrong depth / boundary).
mk_branch tr-lookalike     'mkdir -p docs src .agent && for f in docs/claude-md-notes.md src/mcp.json.ts docs/verify.json.md src/.mcp.json.ts docs/old-claude.md .agent/verify.json.md .claude-notes.md .agent/rules-old.json selvedge.json.md my-selvedge.json; do printf "x\n" > "$f"; done'
# --trusted-root mode (P): 21 agents/ files put 22 reasons ahead of the CLAUDE.md one, past the 20-reason cap;
# 21 nested CLAUDE.md files under A00..A20 (bytewise before the root one) make 22 trusted-root hits.
mk_branch tr-over-cap 'mkdir -p agents && i=10; while [ $i -le 30 ]; do printf "x\n" > "agents/a$i.md"; i=$((i+1)); done; printf "rules\n" > CLAUDE.md'
mk_branch tr-many     'i=10; while [ $i -le 30 ]; do mkdir -p "A$i" && printf "x\n" > "A$i/CLAUDE.md"; i=$((i+1)); done; printf "rules\n" > CLAUDE.md'
# Two paths that lowercase to the same name (CLAUDE.md + Claude.md), committed through a scratch index so a
# case-insensitive checkout never has to hold both.
( cd "$R" && blob="$(printf 'rules\n' | git hash-object -w --stdin)" && export GIT_INDEX_FILE="$TMP/case-dup.index" \
  && git read-tree main && git update-index --add --cacheinfo "100644,$blob,CLAUDE.md" --cacheinfo "100644,$blob,Claude.md" \
  && git branch tr-case-dup "$(git commit-tree "$(git write-tree)" -p main -m tr-case-dup)" ) >/dev/null 2>&1
( cd "$R" && blob="$(printf 'rules\n' | git hash-object -w --stdin)" && export GIT_INDEX_FILE="$TMP/newline.index" \
  && git read-tree main && git update-index --add --cacheinfo "100644,$blob,x
y/CLAUDE.md" && git branch tr-newline "$(git commit-tree "$(git write-tree)" -p main -m tr-newline)" ) >/dev/null 2>&1

run() {  # run <base> <head> [extra args...] — from ELSEWHERE; sets OUT / ERR / RC
  OUT="$(cd "$ELSEWHERE" && bash "$S" "$@" --root "$R" 2>"$TMP/err")"; RC=$?
  ERR="$(cat "$TMP/err")"
}
j() { printf '%s' "$OUT" | jq -r "$1"; }
jc() { printf '%s' "$OUT" | jq -c "$1"; }
one_json() { [ "$(printf '%s\n' "$OUT" | grep -c .)" -eq 1 ] && printf '%s' "$OUT" | jq -e . >/dev/null 2>&1; }
has_reason() { printf '%s' "$OUT" | jq -e --arg r "$1" '.reasons | index([$r]) != null' >/dev/null 2>&1; }
tr_count() { printf '%s' "$OUT" | jq -r '[.reasons[] | select(startswith("trusted-root:"))] | length'; }
at_head() { ( cd "$R" && git checkout -q "$1" ) >/dev/null 2>&1; }  # check the fixture repo out at a branch

# =============================================================================
echo "== A. output contract =="
run main clean
if [ "$RC" -eq 0 ] && one_json && [ "$(j '.source')" = "classify-risk.sh" ] \
   && [ "$(j 'keys|join(",")')" = "changed_files,changed_lines,high_risk,reasons,source" ]; then
  ok "A1 one JSON object, exit 0, fixed key set {high_risk,reasons,changed_files,changed_lines,source}"
else
  no "A1 output contract (rc=$RC out='$OUT')"
fi

# =============================================================================
echo "== B. generic heuristic branches =="
run main clean
if [ "$(j '.high_risk')" = "false" ] && [ "$(j '.reasons|length')" = "0" ] \
   && [ "$(j '.changed_files')" = "1" ] && [ "$(j '.changed_lines')" = "3" ]; then
  ok "B1 clean 3-line README change ⇒ high_risk=false, reasons=[], changed_files=1, changed_lines=3"
else
  no "B1 clean diff wrong ($OUT)"
fi

run main path-auth
if [ "$(j '.high_risk')" = "true" ] && [ "$(j '.reasons|index(["path: src/auth/login.ts matched *auth*"])')" != "null" ]; then
  ok "B2 (a) path match: src/Auth/login.ts ⇒ true with 'path: … matched *auth*' (case-insensitive)"
else
  no "B2 path-auth wrong ($OUT)"
fi

run main content-tok
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["content: 1 changed line(s) matched *token*"]')" ]; then
  ok "B3 (a) content-only match: 'const token' on an innocuous path ⇒ true with ONLY the content reason"
else
  no "B3 content-tok wrong ($OUT)"
fi

run main wf-dir
if [ "$(j '.high_risk')" = "true" ] && [ "$(j '.reasons|index(["path: .github/workflows/ci.yml matched .github/workflows/"])')" != "null" ]; then
  ok "B4 (b) workflow directory ⇒ true with the directory reason"
else
  no "B4 wf-dir wrong ($OUT)"
fi
# .github/workflows/ci.yml also contains the (b) word "workflow" as a path substring — both fire.
[ "$(j '.reasons|index(["path: .github/workflows/ci.yml matched workflow"])')" != "null" ] \
  && ok "B4b (b) word 'workflow' also matched on the same path (path OR content, verbatim)" \
  || no "B4b word match on workflow path missing ($OUT)"

run main skills-dir
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["path: loomwright/skills/x/skill.md matched skills/"]')" ]; then
  ok "B5 (b) skills/ anywhere below the root (loomwright/skills/…) ⇒ true, one-line change is enough"
else
  no "B5 skills-dir wrong ($OUT)"
fi

run main parts-dir
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["path: loomwright/docs/command-parts/setup/memory.md matched command-parts/"]')" ]; then
  ok "B5b (b) a parts-only edit under docs/command-parts/ (split command text) ⇒ true, same as its router"
else
  no "B5b parts-dir wrong — a split command part must classify like commands/ ($OUT)"
fi

run main word-path
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["path: docs/orchestration.md matched orchestration"]')" ]; then
  ok "B6 (b) word in path (Orchestration.md, case-insensitive) ⇒ true"
else
  no "B6 word-path wrong ($OUT)"
fi

# (a) infrastructure / shared-contract surfaces (automate tier routing): one data word each in GENERIC_GLOBS.
run main tf-dir
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["path: infra/terraform/main.tf matched terraform/"]')" ]; then
  ok "B6b (a) a path under terraform/ (anywhere below the root) ⇒ true with ONLY 'path: … matched terraform/'"
else
  no "B6b tf-dir wrong ($OUT)"
fi
run main contracts
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["path: packages/contracts/api.ts matched packages/contracts/"]')" ]; then
  ok "B6c (a) a path under packages/contracts/ ⇒ true with ONLY 'path: … matched packages/contracts/'"
else
  no "B6c contracts wrong ($OUT)"
fi

run main big-lines
if [ "$(j '.high_risk')" = "true" ] && [ "$(j '.changed_lines')" = "401" ] && [ "$(jc '.reasons')" = "$(jq -nc '["size: changed_lines 401 > 400"]')" ]; then
  ok "B7 (c) 401 added lines ⇒ true with 'size: changed_lines 401 > 400' (400 itself is not > 400)"
else
  no "B7 big-lines wrong ($OUT)"
fi

run main many-files
if [ "$(j '.high_risk')" = "true" ] && [ "$(j '.changed_files')" = "16" ] && [ "$(jc '.reasons')" = "$(jq -nc '["size: changed_files 16 > 15"]')" ]; then
  ok "B8 (c) 16 changed files ⇒ true with 'size: changed_files 16 > 15'"
else
  no "B8 many-files wrong ($OUT)"
fi

run main stub-header
if [ "$(j '.high_risk')" = "false" ] && [ "$(j '.changed_lines')" = "0" ]; then
  ok "B9 honest limit pinned: an added line beginning '++' diffs as '+++x', indistinguishable from a header, and is not counted"
else
  no "B9 header-lookalike wrong ($OUT)"
fi

# =============================================================================
echo "== C. .agent/risk.json project extension (add-only, committed on the base ref) =="
run base-rj-ok billing
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["project: billing/x.ts matched billing/**"]')" ] && [ -z "$ERR" ]; then
  ok "C1 base risk.json paths glob billing/** + billing/x.ts diff ⇒ true with a project: reason, no stderr"
else
  no "C1 billing wrong ($OUT err='$ERR')"
fi
run base-rj-ok stripe
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["project: 1 changed line(s) matched stripe"]')" ]; then
  ok "C2 content literal 'stripe' matches 'Stripe' in a changed line (case-insensitive) ⇒ project: reason"
else
  no "C2 stripe wrong ($OUT)"
fi
run base-rj-ok clean
[ "$(j '.high_risk')" = "false" ] && ok "C3 the extension only ADDS: the clean diff stays false with risk.json present" || no "C3 clean diff flipped by risk.json ($OUT)"

run base-rj-str billing
if [ "$(j '.high_risk')" = "false" ] && grep -q 'risk_json_malformed' < <(printf '%s' "$ERR"); then
  ok "C4 paths as a string (not array) ⇒ generic-only (false) + risk_json_malformed on stderr, never null"
else
  no "C4 malformed-string wrong ($OUT err='$ERR')"
fi
run base-rj-nonobj billing
[ "$(j '.high_risk')" = "false" ] && grep -q 'risk_json_malformed' < <(printf '%s' "$ERR") \
  && ok "C5 non-object root ⇒ generic-only + risk_json_malformed" || no "C5 non-object wrong ($OUT err='$ERR')"
run base-rj-invalid billing
[ "$(j '.high_risk')" = "false" ] && grep -q 'risk_json_malformed' < <(printf '%s' "$ERR") \
  && ok "C6 invalid JSON ⇒ generic-only + risk_json_malformed" || no "C6 invalid-json wrong ($OUT err='$ERR')"
run base-rj-exclude billing
if [ "$(j '.high_risk')" = "true" ] && grep -q 'risk_json_exclude_ignored' < <(printf '%s' "$ERR"); then
  ok "C7 exclude key is IGNORED (still true) + risk_json_exclude_ignored on stderr — never honoured (R5)"
else
  no "C7 exclude wrong ($OUT err='$ERR')"
fi
run base-rj-exclude-only path-auth
[ "$(j '.high_risk')" = "true" ] && ok "C8 an exclude-only file cannot lower a generic classification" || no "C8 exclude lowered generic ($OUT)"
run main billing
[ "$(j '.high_risk')" = "false" ] && [ -z "$ERR" ] && ok "C9 absent risk.json at the base ⇒ silent generic-only (billing diff is false)" || no "C9 absent wrong ($OUT err='$ERR')"
# --root picks the repository: a risk.json in the CWD must not be picked up.
mkdir -p "$ELSEWHERE/.agent"; printf '{"schema_version":1,"paths":["billing/**"]}\n' > "$ELSEWHERE/.agent/risk.json"
run main billing
[ "$(j '.high_risk')" = "false" ] && ok "C10 a .agent/risk.json in the caller's cwd is NOT read — only <base_ref> in --root's repo" || no "C10 cwd risk.json was read ($OUT)"
rm -rf "$ELSEWHERE/.agent"

# =============================================================================
echo "== D. unclassifiable ⇒ null, always exit 0 =="
unc() {  # unc <label> <reason> <args...>
  local label="$1" reason="$2"; shift 2
  OUT="$(cd "$ELSEWHERE" && bash "$S" "$@" 2>"$TMP/err")"; RC=$?; ERR="$(cat "$TMP/err")"
  if [ "$RC" -eq 0 ] && one_json && [ "$(j '.high_risk')" = "null" ] \
     && [ "$(jc '.reasons')" = "$(jq -nc --arg r "unclassifiable: $reason" '[$r]')" ] \
     && grep -q "$reason" < <(printf '%s' "$ERR"); then
    ok "$label ⇒ null + [\"unclassifiable: $reason\"] + stderr, exit 0"
  else
    no "$label wrong (rc=$RC out='$OUT' err='$ERR')"
  fi
}
unc "D1 bad head ref"           bad_ref         main no-such-branch --root "$R"
unc "D2 bad base ref"           bad_ref         no-such-branch clean --root "$R"
unc "D3 not a git repo"         not_a_git_repo  main clean --root "$ELSEWHERE"
unc "D4 missing refs"           bad_args        --root "$R"
unc "D5 --root with no value"   bad_args        main clean --root
unc "D6 empty --root"           bad_args        main clean --root=
unc "D7 unknown option"         bad_args        main clean --exclude x --root "$R"
OUT="$(cd "$ELSEWHERE" && PATH=/nonexistent "$BASH_BIN" "$S" main clean --root "$R" 2>"$TMP/err")"; RC=$?; ERR="$(cat "$TMP/err")"
if [ "$RC" -eq 0 ] && one_json && [ "$(j '.high_risk')" = "null" ] && [ "$(j '.reasons[0]')" = "unclassifiable: jq_missing" ] \
   && [ "$(j '.source')" = "classify-risk.sh" ] && grep -q jq_missing < <(printf '%s' "$ERR"); then
  ok "D8 jq off PATH ⇒ the ONE shell-templated object is valid JSON with null + unclassifiable: jq_missing"
else
  no "D8 jq-missing wrong (rc=$RC out='$OUT' err='$ERR')"
fi
OUT="$(cd "$ELSEWHERE" && PATH=/nonexistent "$BASH_BIN" "$S" --root 2>/dev/null)"; RC=$?
[ "$RC" -eq 0 ] && one_json && [ "$(j '.reasons[0]')" = "unclassifiable: bad_args" ] \
  && ok "D9 bad_args seen before jq is known ⇒ templated object, still valid JSON" || no "D9 templated bad_args wrong (out='$OUT')"

# =============================================================================
echo "== E. --kind-table is the single source; RESULT_SCHEMAS carries its ONE copy =="
bash "$S" --kind-table > "$TMP/table"; RC=$?
awk '$0=="<!-- risk-table:end -->"{p=0} p{print} $0=="<!-- risk-table:begin -->"{p=1}' "$SCHEMAS" > "$TMP/doc"
if [ "$RC" -eq 0 ] && [ -s "$TMP/table" ] && [ -s "$TMP/doc" ] && cmp -s "$TMP/table" "$TMP/doc"; then
  ok "E1 --kind-table output == RESULT_SCHEMAS <!-- risk-table:begin/end --> block byte-for-byte"
else
  no "E1 risk-table drift (regenerate the block from \`classify-risk.sh --kind-table\`):"; diff "$TMP/doc" "$TMP/table" | head -10
fi
# shellcheck disable=SC2086  # SCHEMAS_ALL_DOC is a space-separated path list (no spaces in any path)
[ "$(cat $SCHEMAS_ALL_DOC | grep -c '^<!-- risk-table:begin -->$')" -eq 1 ] && ok "E2 exactly ONE committed copy of the table" || no "E2 marker count != 1"
grep -q '`\*token\*`' "$TMP/table" && grep -q 'changed_lines > 400' "$TMP/table" && grep -q 'changed_files > 15' "$TMP/table" \
  && grep -q '`skills/`' "$TMP/table" && grep -q 'NO `exclude` key' "$TMP/table" \
  && grep -q '`migrations/`, `terraform/`, `packages/contracts/`' "$TMP/table" \
  && grep -q '^| trusted-root .*`CLAUDE.md`.*`selvedge.json`.*| `trusted-root:` |$' "$TMP/table" \
  && grep -q 'read from `<base_ref>` only' "$TMP/table" \
  && ok "E3 the table names every branch's data (a/b/c + trusted-root + project from <base_ref>, no exclude)" || no "E3 table content incomplete"
# The lens and the loop POINT at the table instead of restating the pattern list.
# automate-loop is a split index (parallel-automate/22): read its documented-order assembly (index
# segments + split files); a failed assembly leaves no file, so both greps below fail closed.
LENS="$HERE/../skills/self-heal-advisory/completion-tail.md"; LOOP="$TMP/automate-loop-skill.md"
bash "$HERE/fixtures/automate-loop-split/assemble.sh" "$HERE/../skills/automate-loop/SKILL.md" "$LOOP"
grep -q 'classify-risk.sh' "$LENS" && ! grep -q '\*authz\*' "$LENS" \
  && ok "E4 self-heal-advisory lens calls classify-risk.sh and no longer restates the pattern list" || no "E4 lens still restates the heuristic or lacks the call"
grep -q 'classify-risk.sh' "$LOOP" && ! grep -q '\*authz\*' "$LOOP" \
  && ok "E5 automate-loop §10 cond 6 calls classify-risk.sh and does not restate the pattern list" || no "E5 loop restates or lacks the call"

# =============================================================================
echo "== F. validate-supervisor-result.py accepts the nested risk_classification object =="
cat > "$TMP/block.md" <<'EOF'
Phase 4.5 completed.

```yaml
SUPERVISOR_RESULT:
  schema_version: 1
  task_id: 2026-09-13-example
  status: completed
  pr_url: https://github.com/owner/repo/pull/1
  branch: feature/example
  subtasks_completed: 1
  subtasks_failed: 0
  heal_loop_ran: true
  heal_iterations: 0
  heal_decision: PASS
  heal_fixable_issues_fixed: 0
  heal_remaining_issues: 0
  error: null
  summary: "1/1 subtasks completed. red_team_advisory: skipped_low_risk"
  risk_classification:
    high_risk: false
    reasons: []
```
EOF
python3 -c 'import json,sys
sys.stdout.write(json.dumps({"session_id":"test-classify-risk","hook_event_name":"SubagentStop","agent_type":"test","last_assistant_message":open(sys.argv[1]).read()}))' "$TMP/block.md" > "$TMP/payload.json"
# A validator PASS is `{}` — the documented SubagentStop shape carries no `decision` on allow
# (`{"decision":"block",…}` on reject); see result_block_parser.emit.
VOUT="$(cd "$ELSEWHERE" && python3 "$VALIDATOR" < "$TMP/payload.json" 2>/dev/null)"; VRC=$?
if [ "$VRC" -eq 0 ] && printf '%s' "$VOUT" | jq -e 'type == "object" and (has("decision") | not)' >/dev/null 2>&1; then
  ok "F1 a SUPERVISOR_RESULT carrying risk_classification {high_risk:false, reasons:[]} validates (additive, schema_version 1)"
else
  no "F1 validator rejected the nested object (rc=$VRC out='$VOUT')"
fi
sed -e 's/high_risk: false/high_risk: null/' -e 's/reasons: \[\]/reasons: ["unclassifiable: bad_ref"]/' "$TMP/block.md" > "$TMP/block2.md"
python3 -c 'import json,sys
sys.stdout.write(json.dumps({"session_id":"test-classify-risk","hook_event_name":"SubagentStop","agent_type":"test","last_assistant_message":open(sys.argv[1]).read()}))' "$TMP/block2.md" > "$TMP/payload2.json"
VOUT="$(cd "$ELSEWHERE" && python3 "$VALIDATOR" < "$TMP/payload2.json" 2>/dev/null)"; VRC=$?
[ "$VRC" -eq 0 ] && printf '%s' "$VOUT" | jq -e 'type == "object" and (has("decision") | not)' >/dev/null 2>&1 \
  && ok "F2 high_risk: null + an unclassifiable reason also validates" || no "F2 validator rejected null form (out='$VOUT')"

# =============================================================================
echo "== G. read-only =="
( cd "$R" && git checkout -q main ) 2>/dev/null
before="$(cd "$R" && git status --porcelain && git rev-parse HEAD && ls -a)"
run main path-auth; run main big-lines; run main no-such
after="$(cd "$R" && git status --porcelain && git rev-parse HEAD && ls -a)"
[ "$before" = "$after" ] && ok "G1 worktree, index, HEAD and directory listing unchanged after runs (incl. a failing one)" || no "G1 repo mutated: $(diff <(printf '%s' "$before") <(printf '%s' "$after"))"

# =============================================================================
echo "== H. mutation control — delete the content-match branch from a COPY =="
MUT="$TMP/mut"; mkdir -p "$MUT"
# Remove the two lines that record the content hit in the generic (a)/(b)-word loop.
awk '/^  n="\$\(content_hits_for "\$pat" "\$lit"\)"$/ {getline; next} {print}' "$S" > "$MUT/classify-risk.sh"
if [ -s "$MUT/classify-risk.sh" ] && ! cmp -s "$S" "$MUT/classify-risk.sh" && bash -n "$MUT/classify-risk.sh" 2>/dev/null \
   && ! grep -q 'content: \$n changed line(s) matched \$pat' "$MUT/classify-risk.sh"; then
  M_OUT="$(cd "$ELSEWHERE" && bash "$MUT/classify-risk.sh" main content-tok --root "$R" 2>/dev/null)"
  if [ "$(printf '%s' "$M_OUT" | jq -r '.high_risk')" = "false" ]; then
    ok "H1 (mutant) content branch deleted ⇒ the content-only case reads false — B3 is live, not vacuous"
  else
    no "H1 mutant not discriminated (out='$M_OUT')"
  fi
  M_OUT="$(cd "$ELSEWHERE" && bash "$MUT/classify-risk.sh" main path-auth --root "$R" 2>/dev/null)"
  [ "$(printf '%s' "$M_OUT" | jq -r '.high_risk')" = "true" ] \
    && ok "H2 (mutant) the path case stays green on the mutant" || no "H2 path case went red on the content mutant (out='$M_OUT')"
else
  no "H1 mutant not gated (empty, identical, bash -n failed, or the branch was not removed)"
fi

# =============================================================================
echo "== I. cwd-independence — glob-shaped heuristic words must not pathname-expand =="
# The Phase 4.5 lens runs with the default --root . from the project root and the /automate loop
# runs with cwd = the checkout, so any repo with a top-level oauth*/tokens*/payments/migrations
# entry would otherwise silently narrow rule (a) to the literal filename (fail-OPEN).
SEEDED="$TMP/seeded"; mkdir -p "$SEEDED/migrations" "$SEEDED/payments"
: > "$SEEDED/oauth2-proxy.yml"; : > "$SEEDED/tokens.css"
run_from() {  # run_from <cwd> <script> <args...> — sets OUT
  local cwd="$1" script="$2"; shift 2
  OUT="$(cd "$cwd" && bash "$script" "$@" 2>/dev/null)"
}
run_from "$SEEDED" "$S" main path-auth --root "$R"
if [ "$(j '.high_risk')" = "true" ] && [ "$(j '.reasons|index(["path: src/auth/login.ts matched *auth*"])')" != "null" ]; then
  ok "I1 auth diff from a cwd holding oauth2-proxy.yml/tokens.css/migrations//payments/ ⇒ still true with the *auth* reason"
else
  no "I1 seeded cwd changed the classification (out='$OUT')"
fi
run_from "$SEEDED" "$S" --kind-table; printf '%s\n' "$OUT" > "$TMP/table-seeded"
run_from "$ELSEWHERE" "$S" --kind-table; printf '%s\n' "$OUT" > "$TMP/table-clean"
if [ -s "$TMP/table-seeded" ] && cmp -s "$TMP/table-seeded" "$TMP/table-clean" && grep -q '`\*token\*`' "$TMP/table-seeded"; then
  ok "I2 --kind-table from the seeded cwd is byte-identical to the clean-cwd table (row (a) still names *token*)"
else
  no "I2 --kind-table differs by cwd:"; diff "$TMP/table-clean" "$TMP/table-seeded" | head -5
fi
# Mutation control (independent of H): drop the -f from `set -fuo pipefail` in a COPY.
MUTF="$TMP/mutf"; mkdir -p "$MUTF"
sed 's/^set -fuo pipefail$/set -uo pipefail/' "$S" > "$MUTF/classify-risk.sh"
if [ -s "$MUTF/classify-risk.sh" ] && ! cmp -s "$S" "$MUTF/classify-risk.sh" && bash -n "$MUTF/classify-risk.sh" 2>/dev/null \
   && ! grep -q '^set -f' "$MUTF/classify-risk.sh"; then
  run_from "$SEEDED" "$MUTF/classify-risk.sh" main path-auth --root "$R"
  if [ "$(j '.high_risk')" = "false" ]; then
    ok "I3 (mutant) without set -f the seeded cwd reads false — I1 is live, not vacuous"
  else
    no "I3 mutant not discriminated (out='$OUT')"
  fi
  run_from "$SEEDED" "$MUTF/classify-risk.sh" --kind-table
  printf '%s\n' "$OUT" | cmp -s - "$TMP/table-clean" \
    && no "I4 (mutant) --kind-table unchanged on the mutant — I2 is vacuous" \
    || ok "I4 (mutant) --kind-table from the seeded cwd differs without set -f — I2 is live"
  run_from "$ELSEWHERE" "$MUTF/classify-risk.sh" main path-auth --root "$R"
  [ "$(j '.high_risk')" = "true" ] \
    && ok "I5 (mutant) the clean-cwd path case stays green on the noglob mutant — the defect is cwd-shaped" \
    || no "I5 clean-cwd case went red on the noglob mutant (out='$OUT')"
else
  no "I3 mutant not gated (empty, identical, bash -n failed, or set -f survived)"
fi

# =============================================================================
echo "== J. trusted-root — instruction / config surfaces are high risk =="
# Reason form pinned: `trusted-root: <lowercased path>`.
tr_case() {  # tr_case <label> <base> <head> <expected reason>
  run "$2" "$3"
  if [ "$(j '.high_risk')" = "true" ] && has_reason "$4"; then
    ok "$1 ⇒ true with '$4'"
  else
    no "$1 wrong — expected '$4' ($OUT err='$ERR')"
  fi
}
run base-tr tr-claude-edit
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["trusted-root: claude.md"]')" ]; then
  ok "J1 one edited line in root CLAUDE.md ⇒ true with exactly ['trusted-root: claude.md'] (AC1)"
else
  no "J1 CLAUDE.md edit wrong ($OUT)"
fi
tr_case "J2a AGENTS.md (AC2)"                 main tr-agents        "trusted-root: agents.md"
tr_case "J2b .mcp.json (AC2)"                 main tr-mcp           "trusted-root: .mcp.json"
tr_case "J2c root config-dir settings (AC2)"  main tr-claude-dir    "trusted-root: $TR_CDIR_FILE"
tr_case "J2d .agent/rules/process.json (AC2)" main tr-rules         "trusted-root: .agent/rules/process.json"
tr_case "J2e .agent/risk.json (AC2)"          main tr-riskjson      "trusted-root: .agent/risk.json"
tr_case "J2f selvedge.json (AC2)"             main tr-selvedge      "trusted-root: selvedge.json"
tr_case "J2g REVIEW.md (AC2)"                 main tr-review        "trusted-root: review.md"
tr_case "J2h CLAUDE.local.md (AC2)"           main tr-claude-local  "trusted-root: claude.local.md"
tr_case "J3a selvedge.json added (AC3)"   main    tr-selvedge      "trusted-root: selvedge.json"
tr_case "J3b selvedge.json edited (AC3)"  base-tr tr-selvedge-edit "trusted-root: selvedge.json"
tr_case "J3c selvedge.json deleted (AC3)" base-tr tr-selvedge-del  "trusted-root: selvedge.json"
# J3d: the old `.agent/verify.json` path is no longer a trusted root — a diff that only adds, edits
# or deletes it carries no trusted-root: reason and is not high-risk.
while read -r vbase vhead vwhat; do
  run "$vbase" "$vhead"
  [ "$(tr_count)" = "0" ] && [ "$(j '.high_risk')" = "false" ] \
    && ok "J3d .agent/verify.json $vwhat alone ⇒ no trusted-root: reason, not high-risk" || no "J3d .agent/verify.json $vwhat still trusted ($OUT)"
done <<'VCASES'
main tr-verify added
base-tr tr-verify-edit edited
base-tr tr-verify-del deleted
VCASES
tr_case "J4a sub/dir/CLAUDE.md, any depth (AC4)" main tr-nested-claude "trusted-root: sub/dir/claude.md"
tr_case "J4b sub/AGENTS.md, any depth (AC4)"     main tr-nested-agents "trusted-root: sub/agents.md"
run main tr-nested-mcp
[ "$(tr_count)" = "0" ] && [ "$(j '.high_risk')" = "false" ] \
  && ok "J4c sub/.mcp.json ⇒ no trusted-root: reason (.mcp.json is repo-root only) (AC4)" || no "J4c sub/.mcp.json matched ($OUT)"
run main tr-nested-verify
[ "$(tr_count)" = "0" ] && [ "$(j '.high_risk')" = "false" ] \
  && ok "J4d sub/.agent/verify.json ⇒ no trusted-root: reason (repo-root only) (AC4)" || no "J4d sub/.agent/verify.json matched ($OUT)"
run main tr-nested-selvedge
[ "$(tr_count)" = "0" ] && [ "$(j '.high_risk')" = "false" ] \
  && ok "J4e sub/selvedge.json ⇒ no trusted-root: reason (selvedge.json is repo-root only) (AC4)" || no "J4e sub/selvedge.json matched ($OUT)"
tr_case "J5a .agent/rules/process.json deleted (AC5)" base-tr tr-rules-del "trusted-root: .agent/rules/process.json"
run base-tr tr-claude-mv
if [ "$(j '.high_risk')" = "true" ] && has_reason "trusted-root: claude.md" && has_reason "trusted-root: docs/claude.md"; then
  ok "J5b CLAUDE.md renamed to docs/CLAUDE.md ⇒ true, both sides named (AC5)"
else
  no "J5b CLAUDE.md rename wrong ($OUT)"
fi
# AC5b: rename detection FORCED on (env-level git config, git >= 2.31), so the case proves the
# trusted-root list uses --no-renames rather than relying on the caller's diff.renames setting.
RENAMES_ON=(env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.renames GIT_CONFIG_VALUE_0=true)
OUT="$(cd "$ELSEWHERE" && "${RENAMES_ON[@]}" bash "$S" base-tr tr-mcp-mv --root "$R" 2>/dev/null)"
if [ "$(j '.high_risk')" = "true" ] && has_reason "trusted-root: .mcp.json"; then
  ok "J5c root .mcp.json renamed to config/mcp.json (content unchanged) ⇒ true naming the OLD path (AC5b)"
else
  no "J5c root-only rename escaped ($OUT)"
fi
run main clean
[ "$(j '.high_risk')" = "false" ] && [ "$(tr_count)" = "0" ] \
  && ok "J6 a diff touching no trusted-root and no generic surface stays false (AC10)" || no "J6 clean diff flipped ($OUT)"
run main tr-lookalike
if [ "$(tr_count)" = "0" ] && [ "$(j '.high_risk')" = "false" ]; then
  ok "J7 names that merely contain a trusted-root name (claude-md-notes, mcp.json.ts, .mcp.json.ts, old-claude.md, verify.json.md, .claude-notes.md, rules-old.json, selvedge.json.md, my-selvedge.json) ⇒ no match, never a substring (AC11)"
else
  no "J7 substring look-alike matched ($OUT)"
fi
# Exact / ancestor path shapes (review iteration 1): a symlink in place of a root-only directory.
TR_CDIR="$(dirname "$TR_CDIR_FILE")"
tr_case "J10a symlink config dir -> cfg/ (bare path, mode 120000)" main tr-cdir-symlink  "trusted-root: $TR_CDIR"
tr_case "J10b symlink .agent -> agentcfg/ (ancestor of the .agent entries)" main tr-agent-symlink "trusted-root: .agent"
tr_case "J10c symlink .agent/rules -> ../rulescfg (bare path of .agent/rules/)" main tr-rules-symlink "trusted-root: .agent/rules"
# AC12: a cwd holding untracked files named like the trusted-root entries leaves the result unchanged.
TRSEED="$TMP/trseed"; mkdir -p "$TRSEED/.claude" "$TRSEED/.agent/rules"
: > "$TRSEED/CLAUDE.md"; : > "$TRSEED/.mcp.json"; : > "$TRSEED/AGENTS.md"
run_from "$TRSEED" "$S" base-tr tr-claude-edit --root "$R"
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["trusted-root: claude.md"]')" ]; then
  ok "J8 CLAUDE.md diff from a cwd holding untracked trusted-root names (files + the config dir) ⇒ unchanged (AC12)"
else
  no "J8 seeded cwd changed the trusted-root result ($OUT)"
fi
# The trusted-root data lists are plain words — nothing for noglob to protect (AC12's premise).
if ! grep -q '[][*?]' < <(grep -E "^TRUSTED_ROOT_(ANYDEPTH|ROOTONLY)=" "$S"); then
  ok "J9 TRUSTED_ROOT_* lists hold no glob character (*, ?, [) — the any-depth rule is built in code"
else
  no "J9 a TRUSTED_ROOT_* entry is glob-shaped — the seeded cwd in J8 must then hold a matching path"
fi

# =============================================================================
echo "== K. .agent/risk.json is read from <base_ref> only =="
at_head rj-drop
run base-rj-ok rj-drop
if [ "$(j '.high_risk')" = "true" ] && has_reason "project: billing/x.txt matched billing/**" && has_reason "trusted-root: .agent/risk.json"; then
  ok "K1 head drops billing/** AND changes billing/x.txt, --root at the head checkout ⇒ project: (from the base) + trusted-root: (AC6)"
else
  no "K1 base-ref read wrong ($OUT)"
fi
at_head rj-keep
printf '{}\n' > "$R/.agent/risk.json"   # uncommitted working-tree edit — must not be read
run base-rj-ok rj-keep
if [ "$(j '.high_risk')" = "true" ] && has_reason "project: billing/x.txt matched billing/**"; then
  ok "K2 working tree's uncommitted risk.json is {} ⇒ the base's project: reason is still present (AC7)"
else
  no "K2 working tree was read ($OUT)"
fi
( cd "$R" && git checkout -q -- .agent/risk.json ) >/dev/null 2>&1
at_head main
run main tr-riskjson
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["trusted-root: .agent/risk.json"]')" ]; then
  ok "K3 base has no risk.json, head ADDS one with paths [\"*\"] ⇒ trusted-root: only, no project: (AC9)"
else
  no "K3 head risk.json was read ($OUT)"
fi
run base-rj-invalid tr-claude-new
if [ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["trusted-root: claude.md"]')" ] \
   && grep -q 'risk_json_malformed' < <(printf '%s' "$ERR"); then
  ok "K4 base risk.json invalid ⇒ risk_json_malformed on stderr, and trusted-root: claude.md still applies (AC14)"
else
  no "K4 malformed base + CLAUDE.md wrong ($OUT err='$ERR')"
fi
unc "K5 bad base ref (AC13)" bad_ref no-such-branch tr-claude-new --root "$R"
# AC14b: a PATH stub `git` that delegates every call to the real git except `show`.
REAL_GIT="$(command -v git)"
GSTUB="$TMP/gitstub"; mkdir -p "$GSTUB"
printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = show ] && { echo "stub: git show refused" >&2; exit 1; }; done\nexec %q "$@"\n' "$REAL_GIT" > "$GSTUB/git"
chmod +x "$GSTUB/git"
SAVED_PATH="$PATH"; PATH="$GSTUB:$PATH"
unc "K6 base risk.json present but git show fails (AC14b)" git_failed base-rj-ok billing --root "$R"
run main billing
PATH="$SAVED_PATH"
[ "$(j '.high_risk')" = "false" ] && [ -z "$ERR" ] \
  && ok "K7 control: same git stub, base WITHOUT risk.json ⇒ normal false result (the stub delegates; only show fails)" \
  || no "K7 stub control wrong ($OUT err='$ERR')"
# The presence probe itself failing must never read as "absent": a stub whose `ls-tree` fails.
GSTUB_LT="$TMP/gitstub-lstree"; mkdir -p "$GSTUB_LT"
printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = ls-tree ] && { echo "stub: git ls-tree refused" >&2; exit 1; }; done\nexec %q "$@"\n' "$REAL_GIT" > "$GSTUB_LT/git"
chmod +x "$GSTUB_LT/git"
PATH="$GSTUB_LT:$SAVED_PATH"
unc "K8 risk.json presence probe (ls-tree) fails ⇒ never read as absent" git_failed base-rj-ok billing --root "$R"
PATH="$SAVED_PATH"
# The reviewer's real-repo shape: the base risk.json blob is missing from the object store.
RC_R="$TMP/repo-corrupt"; mkdir -p "$RC_R"
( cd "$RC_R" && git init -q . && git config user.email t@example.com && git config user.name t \
  && git checkout -qb main && mkdir -p .agent billing \
  && printf '{"schema_version":1,"paths":["billing/**"],"note":"corrupt-fixture"}\n' > .agent/risk.json \
  && printf 'x\n' > billing/base.ts && git add -A && git commit -qm base \
  && git checkout -qb head && printf 'y\n' > billing/x.txt && git add -A && git commit -qm head \
  && blob="$(git rev-parse main:.agent/risk.json)" && rm -f ".git/objects/${blob:0:2}/${blob:2}" ) >/dev/null 2>&1
OUT="$(cd "$ELSEWHERE" && bash "$S" main head --root "$RC_R" 2>"$TMP/err")"; ERR="$(cat "$TMP/err")"
[ "$(j '.high_risk')" = "null" ] && has_reason "unclassifiable: git_failed" \
  && ok "K9 base risk.json blob missing from the object store ⇒ null + unclassifiable: git_failed, never a silent false" \
  || no "K9 missing base blob read as absent ($OUT err='$ERR')"
# Symlinked base config: the owner's entries cannot be read without following a link ⇒ fail CLOSED.
unc "K10 base .agent is a symlink to a dir holding risk.json" risk_json_symlink base-rj-agentlink billing --root "$R"
unc "K11 base .agent/risk.json is itself a symlink" risk_json_symlink base-rj-filelink billing --root "$R"
run main clean
[ "$(j '.high_risk')" = "false" ] && [ -z "$ERR" ] \
  && ok "K12 control: base without .agent at all ⇒ silent false (the symlink probe does not fire on absence)" \
  || no "K12 absent-.agent control wrong ($OUT err='$ERR')"
run base-rj-notelink billing
if [ "$(j '.high_risk')" = "true" ] && has_reason "project: billing/x.ts matched billing/**" \
   && ! grep -q 'unclassifiable' <<<"$OUT"; then
  ok "K13 base .agent/ holds an unrelated symlink (notes-link) next to a regular risk.json ⇒ true with the project: reason, never unclassifiable"
else
  no "K13 unrelated .agent child symlink was judged ($OUT err='$ERR')"
fi
[ "$(git -C "$R" ls-tree base-rj-gitlink -- .agent | cut -c1-6)" = "160000" ] \
  && ok "K14a fixture: base-rj-gitlink's .agent is a gitlink (mode 160000)" || no "K14a gitlink fixture not built"
unc "K14 base .agent is a submodule (gitlink)" risk_json_gitlink base-rj-gitlink billing --root "$R"

# =============================================================================
echo "== L. mutation controls for J / K (each gated on non-empty + differs + bash -n) =="
mutant() {  # mutant <name> <sed-or-grep program applied via the remaining args> — writes $TMP/m-<name>/classify-risk.sh
  local name="$1"; shift
  mkdir -p "$TMP/m-$name"
  "$@" "$S" > "$TMP/m-$name/classify-risk.sh"
  MS="$TMP/m-$name/classify-risk.sh"
  [ -s "$MS" ] && ! cmp -s "$S" "$MS" && bash -n "$MS" 2>/dev/null
}
mrun() {  # mrun <args...> — run the current mutant $MS from ELSEWHERE; sets OUT
  OUT="$(cd "$ELSEWHERE" && bash "$MS" "$@" --root "$R" 2>/dev/null)"
}
# L1 — delete the trusted-root reason line ⇒ the AC1 case goes red.
if mutant no-tr grep -v '^  trusted_root_hit "\$p" && reason "trusted-root: \$p"$' && ! grep -q 'reason "trusted-root: ' "$MS"; then
  mrun base-tr tr-claude-edit
  [ "$(j '.high_risk')" = "false" ] && ok "L1 (mutant) trusted-root reason line deleted ⇒ J1 reads false — J1 is live" || no "L1 mutant not discriminated ($OUT)"
else
  no "L1 mutant not gated"
fi
# L2 — read risk.json from the working tree instead of the base ⇒ the AC6 case goes red.
if mutant wt-read sed 's|git -C "$root" show "$base:.agent/risk.json"|cat "$root/.agent/risk.json"|' && ! grep -q 'show "\$base:.agent/risk.json"' "$MS"; then
  at_head rj-drop
  mrun base-rj-ok rj-drop
  at_head main
  if [ "$(j '.high_risk')" = "true" ] && ! has_reason "project: billing/x.txt matched billing/**"; then
    ok "L2 (mutant) working-tree read ⇒ K1 loses the base's project: reason — K1 is live"
  else
    no "L2 mutant not discriminated ($OUT)"
  fi
else
  no "L2 mutant not gated"
fi
# L3 — drop --no-renames from the trusted-root path list ⇒ the AC5b case goes red.
if mutant renames sed 's/^\(if ! git -C "\$root" diff --name-only\) --no-renames -z /\1 -z /' && ! grep -q '^if ! git.*--no-renames' "$MS"; then
  OUT="$(cd "$ELSEWHERE" && "${RENAMES_ON[@]}" bash "$MS" base-tr tr-mcp-mv --root "$R" 2>/dev/null)"
  [ "$(j '.high_risk')" = "false" ] && ! has_reason "trusted-root: .mcp.json" \
    && ok "L3 (mutant) without --no-renames the .mcp.json → config/mcp.json rename escapes (false) — J5c is live" \
    || no "L3 mutant not discriminated ($OUT)"
else
  no "L3 mutant not gated"
fi
# L4 — root-only exact arm flipped to the any-depth form ⇒ the AC4 negative goes red.
if mutant rootonly-anydepth sed 's/^    case "\$1" in "\$m") return 0 ;; esac$/    case "$1" in "$m"|*\/"$m") return 0 ;; esac/'; then
  mrun main tr-nested-mcp
  [ "$(tr_count)" != "0" ] && ok "L4 (mutant) root-only arm made any-depth ⇒ sub/.mcp.json matches — J4c is live" || no "L4 mutant not discriminated ($OUT)"
else
  no "L4 mutant not gated"
fi
# L5 — exact arm flipped to a substring match ⇒ the AC11 look-alike case goes red.
if mutant substring sed 's/^    case "\$1" in "\$m") return 0 ;; esac$/    case "$1" in *"$m"*) return 0 ;; esac/'; then
  mrun main tr-lookalike
  [ "$(tr_count)" != "0" ] && ok "L5 (mutant) exact arm made a substring ⇒ src/.mcp.json.ts matches — J7 is live" || no "L5 mutant not discriminated ($OUT)"
else
  no "L5 mutant not gated"
fi
# L6 — silent fall-through after a failed `git show` of a present blob ⇒ the AC14b case goes red.
if mutant show-silent sed 's/^    emit_unclassifiable "git_failed" "base risk.json unreadable: .*$/    :/'; then
  PATH="$GSTUB:$SAVED_PATH"
  mrun base-rj-ok billing
  PATH="$SAVED_PATH"
  [ "$(j '.high_risk')" = "false" ] && ok "L6 (mutant) failed base read falls through ⇒ K6 reads a silent false — K6 is live" || no "L6 mutant not discriminated ($OUT)"
else
  no "L6 mutant not gated"
fi
# L7 — delete the root-only exact-path arm ⇒ the bare symlinked rules dir (J10c) escapes. (J10a's config dir is SM2's.)
if mutant no-exact grep -v '^    case "\$1" in "\$m") return 0 ;; esac$'; then
  mrun main tr-rules-symlink
  [ "$(j '.high_risk')" = "false" ] && ok "L7 (mutant) exact-path arm deleted ⇒ the .agent/rules symlink reads false — J10c is live" || no "L7 mutant not discriminated ($OUT)"
else
  no "L7 mutant not gated"
fi
# L8 — delete the ancestor arm ⇒ the `.agent -> agentcfg` symlink (J10b) escapes.
if mutant no-ancestor grep -v '^    case "\$m" in "\$1"/\*) return 0 ;; esac$'; then
  mrun main tr-agent-symlink
  [ "$(j '.high_risk')" = "false" ] && ok "L8 (mutant) ancestor arm deleted ⇒ the .agent symlink reads false — J10b is live" || no "L8 mutant not discriminated ($OUT)"
else
  no "L8 mutant not gated"
fi
# L9 — a failed presence probe falls through as "absent" ⇒ the K8 case goes red.
if mutant probe-silent sed 's/^  emit_unclassifiable "git_failed" "base risk.json probe failed: .*$/  :/'; then
  PATH="$GSTUB_LT:$SAVED_PATH"
  mrun base-rj-ok billing
  PATH="$SAVED_PATH"
  [ "$(j '.high_risk')" = "false" ] && ok "L9 (mutant) failed ls-tree probe falls through ⇒ K8 reads a silent false — K8 is live" || no "L9 mutant not discriminated ($OUT)"
else
  no "L9 mutant not gated"
fi
# L10 — delete the symlink probe's emit ⇒ the K10 `.agent -> agentcfg` base reads a silent false.
if mutant symlink-silent sed 's/^      emit_unclassifiable "risk_json_symlink" .*$/      : ;;/' && ! grep -q 'emit_unclassifiable "risk_json_symlink"' "$MS"; then
  OUT="$(cd "$ELSEWHERE" && bash "$MS" base-rj-agentlink billing --root "$R" 2>"$TMP/err")"; ERR="$(cat "$TMP/err")"
  [ "$(j '.high_risk')" = "false" ] && [ -z "$ERR" ] \
    && ok "L10 (mutant) symlink probe deleted ⇒ K10 reads a silent false with nothing on stderr — K10 is live" \
    || no "L10 mutant not discriminated ($OUT err='$ERR')"
else
  no "L10 mutant not gated"
fi
# L11 — restore the any-record mode check (drop the exact-path filter) ⇒ K13's unrelated child symlink reads null.
if mutant any-record grep -v '^  case "\$rp" in .agent|.agent/risk.json) ;; \*) continue ;; esac$' && ! grep -q 'continue ;; esac' "$MS"; then
  mrun base-rj-notelink billing
  [ "$(j '.high_risk')" = "null" ] && has_reason "unclassifiable: risk_json_symlink" \
    && ok "L11 (mutant) mode check on every record ⇒ K13 reads null risk_json_symlink — K13 is live" \
    || no "L11 mutant not discriminated ($OUT)"
else
  no "L11 mutant not gated"
fi
# L12 — delete the gitlink arm's emit ⇒ the K14 submodule base reads a silent false.
if mutant gitlink-silent sed 's/^      emit_unclassifiable "risk_json_gitlink" .*$/      : ;;/' && ! grep -q 'emit_unclassifiable "risk_json_gitlink"' "$MS"; then
  OUT="$(cd "$ELSEWHERE" && bash "$MS" base-rj-gitlink billing --root "$R" 2>"$TMP/err")"; ERR="$(cat "$TMP/err")"
  [ "$(j '.high_risk')" = "false" ] && [ -z "$ERR" ] \
    && ok "L12 (mutant) gitlink arm deleted ⇒ K14 reads a silent false with nothing on stderr — K14 is live" \
    || no "L12 mutant not discriminated ($OUT err='$ERR')"
else
  no "L12 mutant not gated"
fi

# =============================================================================
echo "== M. --paths mode — a path LIST, no diff (gate-auto.sh's brief risk read) =="
# The refs-mode legs above are untouched; these read their own list files and only check the fixture
# repo out (at_head) and back to main.
PL="$TMP/plists"; mkdir -p "$PL"
printf 'docs/guide.md\nloomwright/agents/worker.md\n' > "$PL/agents.txt"
printf 'src/oauth/login.ts\n' > "$PL/auth.txt"
printf 'README.md\n./src/utils/format.ts\n\nREADME.md\n  docs/notes.md  \n' > "$PL/low.txt"
printf 'CLAUDE.md\n' > "$PL/claude.txt"
printf 'docs/guide.md\nCLAUDE.md (40)\n' > "$PL/claude-count.txt"   # a File Impact Map cell copied with its line count
printf '`CLAUDE.md`\n' > "$PL/claude-tick.txt"                        # ... or with its backticks
printf -- '- CLAUDE.md\n' > "$PL/claude-bullet.txt"                    # ... or as a markdown bullet
# Iteration-2 forms: the guard is an allow-list, so every other decoration reads null too.
printf '**CLAUDE.md**\n' > "$PL/claude-bold.txt"
printf '"CLAUDE.md"\n' > "$PL/claude-dquote.txt"
printf "'.mcp.json'\n" > "$PL/mcp-squote.txt"
printf 'CLAUDE.md%s\n' ':40' > "$PL/claude-colon.txt"
printf 'CLAUDE.md(40)\n' > "$PL/claude-paren.txt"
printf '[CLAUDE.md](CLAUDE.md)\n' > "$PL/claude-link.txt"
printf '|CLAUDE.md|\n' > "$PL/claude-pipe.txt"
printf '*hooks/x.sh*\n' > "$PL/hooks-star.txt"
printf '_.mcp.json_\n' > "$PL/mcp-under.txt"
printf '/.mcp.json\n' > "$PL/mcp-abs.txt"
printf 'docs/../.mcp.json\n' > "$PL/mcp-dotdot.txt"
printf 'a/./.mcp.json\n' > "$PL/mcp-dot.txt"
printf 'docs//.mcp.json\n' > "$PL/mcp-dslash.txt"
printf 'src/__init__.py\n_config.yml\n' > "$PL/underscore-ok.txt"           # underscores inside a bare path stay bare
printf 'billing/x.ts\n' > "$PL/billing.txt"
printf 'docs/guide.md\ninfra/terraform/main.tf\n' > "$PL/terraform.txt"
printf 'packages/contracts/api.ts\n' > "$PL/contracts.txt"
: > "$PL/empty.txt"
i=0; : > "$PL/many.txt"; while [ $i -lt 16 ]; do printf 'docs/f%s.md\n' "$i" >> "$PL/many.txt"; i=$((i+1)); done
prun() { OUT="$(cd "$ELSEWHERE" && bash "${PS:-$S}" --paths "$@" --root "$R" 2>"$TMP/err")"; RC=$?; ERR="$(cat "$TMP/err")"; }
prun "$PL/agents.txt"
[ "$RC" -eq 0 ] && one_json && [ "$(j '.high_risk')" = "true" ] && has_reason "path: loomwright/agents/worker.md matched agents/" \
  && [ "$(j 'keys|join(",")')" = "changed_files,changed_lines,high_risk,reasons,source" ] && [ "$(j '.source')" = "classify-risk.sh" ] \
  && ok "M1 a listed path under agents/ ⇒ true with its path: reason, the same object shape and source" || no "M1 ($OUT)"
prun "$PL/auth.txt"
[ "$(j '.high_risk')" = "true" ] && has_reason "path: src/oauth/login.ts matched *auth*" \
  && ok "M2 a listed path matching *auth* ⇒ true with a path: reason" || no "M2 ($OUT)"
prun "$PL/terraform.txt"
[ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["path: infra/terraform/main.tf matched terraform/"]')" ] \
  && ok "M2b a listed path under terraform/ ⇒ true with its one path: reason" || no "M2b ($OUT)"
prun "$PL/contracts.txt"
[ "$(j '.high_risk')" = "true" ] && [ "$(jc '.reasons')" = "$(jq -nc '["path: packages/contracts/api.ts matched packages/contracts/"]')" ] \
  && ok "M2c a listed path under packages/contracts/ ⇒ true with its one path: reason" || no "M2c ($OUT)"
prun "$PL/low.txt"
[ "$RC" -eq 0 ] && [ "$(jc '[.high_risk, .reasons, .changed_files, .changed_lines]')" = '[false,[],3,0]' ] \
  && ok "M3 only low-risk paths ⇒ false, no reasons; blanks, ./ and duplicates dropped (3 distinct paths, 0 lines)" || no "M3 ($OUT)"
prun "$PL/many.txt"
[ "$(j '.high_risk')" = "false" ] && [ "$(j '.changed_files')" = "16" ] \
  && ok "M4 16 low-risk paths ⇒ false: the size class does not apply to a path list" || no "M4 ($OUT)"
prun "$PL/no-such.txt"
[ "$RC" -eq 0 ] && [ "$(j '.high_risk')" = "null" ] && has_reason "unclassifiable: paths_unreadable" && grep -q 'paths_unreadable' <<<"$ERR" \
  && ok "M5 an unreadable list ⇒ null + unclassifiable: paths_unreadable (stderr too), exit 0" || no "M5 rc=$RC ($OUT)"
prun "$PL"
[ "$(j '.high_risk')" = "null" ] && has_reason "unclassifiable: paths_unreadable" && ok "M5b a directory is not a readable list ⇒ null" || no "M5b ($OUT)"
prun "$PL/empty.txt"
[ "$(j '.high_risk')" = "null" ] && has_reason "unclassifiable: paths_empty" && ok "M6 an empty list ⇒ null + unclassifiable: paths_empty" || no "M6 ($OUT)"
prun "$PL/claude.txt"
[ "$(j '.high_risk')" = "true" ] && has_reason "trusted-root: claude.md" && ok "M7 a listed CLAUDE.md ⇒ true with a trusted-root: reason" || no "M7 ($OUT)"
at_head main
for pf in claude-count claude-tick claude-bullet claude-bold claude-dquote mcp-squote claude-colon claude-paren claude-link claude-pipe hooks-star mcp-under mcp-abs mcp-dotdot mcp-dot mcp-dslash; do
  prun "$PL/$pf.txt"
  [ "$RC" -eq 0 ] && [ "$(j '.high_risk')" = "null" ] && has_reason "unclassifiable: paths_malformed" && grep -q 'paths_malformed' <<<"$ERR" \
    && ok "M7-$pf a decorated line (not a bare path) ⇒ null + unclassifiable: paths_malformed, never a low-risk false" || no "M7-$pf rc=$RC ($OUT)"
done
prun "$PL/underscore-ok.txt"
[ "$RC" -eq 0 ] && [ "$(j '.high_risk')" = "false" ] && ! has_reason "unclassifiable: paths_malformed" \
  && ok "M7b bare paths holding underscores (src/__init__.py, _config.yml) stay classifiable (false), never paths_malformed" || no "M7b ($OUT)"
prun "$PL/billing.txt"
[ "$(j '.high_risk')" = "false" ] && ok "M8a premise: billing/x.ts is low-risk at main (no .agent/risk.json)" || no "M8a ($OUT)"
at_head base-rj-ok
prun "$PL/billing.txt"
at_head main
[ "$(j '.high_risk')" = "true" ] && has_reason "project: billing/x.ts matched billing/**" \
  && ok "M8 the project .agent/risk.json paths[] at HEAD applies to the list (true + project: reason)" || no "M8 ($OUT)"
mkdir -p "$R/.agent" && printf '{"schema_version":1,"paths":["billing/**"]}\n' > "$R/.agent/risk.json"
prun "$PL/billing.txt"
rm -rf "$R/.agent"
[ "$(j '.high_risk')" = "false" ] && ok "M9 an uncommitted working-tree .agent/risk.json is never read (HEAD only)" || no "M9 ($OUT)"
OUT="$(cd "$ELSEWHERE" && bash "$S" --paths "$PL/low.txt" main clean --root "$R" 2>/dev/null)"
[ "$(j '.high_risk')" = "null" ] && has_reason "unclassifiable: bad_args" && ok "M10 --paths with refs ⇒ null bad_args" || no "M10 ($OUT)"
OUT="$(cd "$ELSEWHERE" && bash "$S" --root "$R" --paths 2>/dev/null)"
[ "$(j '.high_risk')" = "null" ] && has_reason "unclassifiable: bad_args" && ok "M10b --paths with no file ⇒ null bad_args" || no "M10b ($OUT)"
# Mutation controls (the brief's pins), each gated on non-empty + differs + bash -n.
if mutant p-always awk '{ print } /^if \[ "\$total" -gt 0 \]; then hr=true; else hr=false; fi$/ { print "[ -n \"$paths_mode\" ] && hr=true" }'; then
  PS="$MS" prun "$PL/low.txt"
  [ "$(j '.high_risk')" = "true" ] && ok "M11 (mutant) --paths emits true unconditionally ⇒ M3 reads true — M3 is live" || no "M11 mutant not discriminated ($OUT)"
else
  no "M11 mutant not gated"
fi
if mutant p-unread grep -v '^  \[ -f "\$paths_file" \] && \[ -r "\$paths_file" \] || emit_unclassifiable "paths_unreadable"' \
   && ! grep -q 'emit_unclassifiable "paths_unreadable"' "$MS"; then
  PS="$MS" prun "$PL/no-such.txt"
  ! has_reason "unclassifiable: paths_unreadable" && ok "M12 (mutant) the unreadable-list line deleted ⇒ M5 loses paths_unreadable — M5 is live" || no "M12 mutant not discriminated ($OUT)"
else
  no "M12 mutant not gated"
fi
if mutant p-nodirs grep -v '^    case "\$p" in "\$ld"\*|\*"/\$ld"\*) reason "path: \$p matched \$d" ;; esac$'; then
  PS="$MS" prun "$PL/agents.txt"
  [ "$(j '.high_risk')" = "false" ] && ok "M13 (mutant) the class (b) directory match deleted ⇒ M1 reads false — M1 is live" || no "M13 mutant not discriminated ($OUT)"
else
  no "M13 mutant not gated"
fi
if mutant p-nomalformed awk '/^  if env LC_ALL=C grep -qE "\$PATHS_NOT_BARE_ERE" "\$tmp\/paths"; then$/ { sub(/env LC_ALL=C grep -qE .*; then$/, "false; then") } { print }' \
   && grep -q '^  if false; then$' "$MS"; then
  PS="$MS" prun "$PL/claude-count.txt"
  [ "$(j '.high_risk')" = "false" ] && ok "M14 (mutant) the decorated-line guard disarmed ⇒ 'CLAUDE.md (40)' reads false — M7-claude-count is live" || no "M14 mutant not discriminated ($OUT)"
else
  no "M14 mutant not gated"
fi
if mutant p-nocontracts sed 's#^GENERIC_GLOBS=\(.*\) packages/contracts/ #GENERIC_GLOBS=\1 #' && ! grep -q '^GENERIC_GLOBS=.*packages/contracts/' "$MS"; then
  PS="$MS" prun "$PL/contracts.txt"
  [ "$(j '.high_risk')" = "false" ] && ok "M15 (mutant) packages/contracts/ dropped from GENERIC_GLOBS ⇒ M2c reads false — M2c is live" || no "M15 mutant not discriminated ($OUT)"
else
  no "M15 mutant not gated"
fi
if mutant p-noterraform sed 's#^GENERIC_GLOBS=\(.*\) terraform/ #GENERIC_GLOBS=\1 #' && ! grep -q '^GENERIC_GLOBS=.*terraform/' "$MS"; then
  PS="$MS" prun "$PL/terraform.txt"
  [ "$(j '.high_risk')" = "false" ] && ok "M16 (mutant) terraform/ dropped from GENERIC_GLOBS ⇒ M2b reads false — M2b is live" || no "M16 mutant not discriminated ($OUT)"
else
  no "M16 mutant not gated"
fi

# =============================================================================
echo "== O. --owner-policy — the owner's risk_paths (R5 amended 2026-12-22), live case replayed =="
FIXD="$HERE/fixtures/risk-policy-live-case"
OPROF="$TMP/oprof"; mkdir -p "$OPROF"
OR="$TMP/orepo"; mkdir -p "$OR"
( cd "$OR" && git init -q . && git config user.email t@example.com && git config user.name t \
  && git checkout -qb main && git remote add origin https://github.com/acme/widgets.git \
  && printf 'hello\n' > README.md && git add -A && git commit -qm base ) >/dev/null 2>&1
# replay <fixture> <name> — branch b-<name> (pre-images: each path's removed lines) and h-<name> off it
# (post-images: the added lines). Keyword lines are the fixture's verbatim K lines; the rest is neutral filler.
replay() {
  local fx="$1" name="$2" side
  for side in b h; do
    ( cd "$OR" && if [ "$side" = b ]; then git checkout -q main && git checkout -qb "b-$name"; else git checkout -q "b-$name" && git checkout -qb "h-$name"; fi
      awk -F'\t' '$1 == "F" { print $2 "\t" $3 "\t" $4 }' "$fx" | while IFS="$(printf '\t')" read -r p add rem; do
        if [ "$side" = b ]; then want="$rem"; sg="-"; tag="base"; else want="$add"; sg="+"; tag="head"; fi
        rm -f "$p"
        if [ "$want" -gt 0 ]; then
          mkdir -p "$(dirname "$p")"
          FP="$p" SG="$sg" awk -F'\t' '$1 == "K" && $2 == ENVIRON["FP"] && $3 == ENVIRON["SG"] { sub(/^K\t[^\t]*\t[^\t]*\t/, ""); print }' "$fx" > "$p"
          k="$(grep -c '' "$p")"
          awk -v n="$((want - k))" -v t="$tag" 'BEGIN { for (i = 1; i <= n; i++) print t " filler " i }' >> "$p"
        fi
      done
      git add -A && git commit -qm "$side-$name" && git checkout -q main ) >/dev/null 2>&1
  done
}
replay "$FIXD/pr1267.tsv" 1267
replay "$FIXD/pr1266.tsv" 1266
orun() {  # orun <base> <head> [extra args...] — from ELSEWHERE against $OR with the test profile store
  OUT="$(cd "$ELSEWHERE" && LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$OPROF" bash "${OS:-$S}" "$1" "$2" --root "$OR" "${@:3}" 2>"$TMP/oerr")"; RC=$?; ERR="$(cat "$TMP/oerr")"
}
oset() {  # oset <risk_paths JSON> — the owner's set, through the ONE writer
  ( cd "$OR" && LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$OPROF" bash "$HERE/automation-profile.sh" set . "risk_paths=$1" --by owner ) >/dev/null 2>&1
}
# The live policy the owner asked for: keep hooks/, the CI workflows, agents/commands and the guard
# scripts; drop skills/.
LW_POLICY='[".github/workflows/","hooks/","agents/","commands/","command-parts/","scripts/guard-*"]'

# O1 — fidelity: the replay reproduces the LIVE built-in verdicts (classify-risk.sh on the real PR diffs,
# 2026-12-22) — the same reasons in the same order and the same sizes. The live verdicts were recorded under the
# substring content rule; #1267's live list also carried "content: 2 changed line(s) matched *auth*", whose two
# hits are both the prose "Protocol authority" — the whole-word rule (section Q) drops exactly that entry, and the
# 5 `*token*` hits (`check-token-budget`, where `token` is a whole identifier part) and every other entry stay.
orun b-1267 h-1267
if [ "$(jc '.reasons')" = '["content: 5 changed line(s) matched *token*","path: loomwright/skills/skills_index.md matched skills/","path: loomwright/skills/skill_template.md matched skills/","path: loomwright/skills/rules/skill.md matched skills/","size: changed_lines 560 > 400"]' ] \
   && [ "$(j '.high_risk')" = true ] && [ "$(j '.changed_lines')" = 560 ] && [ "$(j '.changed_files')" = 7 ]; then
  ok "O1a #1267 replay = the live built-in verdict less its prose *auth* hits (skills/ paths, token keyword, 560 lines)"
else no "O1a #1267 replay differs from the live verdict ($OUT)"; fi
orun b-1266 h-1266
if [ "$(jc '.reasons')" = '["content: 2 changed line(s) matched *token*","content: 2 changed line(s) matched orchestration","path: loomwright/hooks/hooks.json matched hooks/","size: changed_lines 1372 > 400","size: changed_files 21 > 15"]' ] \
   && [ "$(j '.high_risk')" = true ]; then
  ok "O1b #1266 replay = the live built-in verdict (hooks/hooks.json, token/orchestration, size)"
else no "O1b #1266 replay differs from the live verdict ($OUT)"; fi

# O2 — no policy: the flag-less object has no `policy` key (byte-for-byte today's shape), and --owner-policy
# with nothing set reads the built-in verdict unchanged, naming `policy: builtin` and saying why on stderr.
orun b-1267 h-1267; NOFLAG="$OUT"
orun b-1267 h-1267 --owner-policy
if [ "$(printf '%s' "$NOFLAG" | jq -c 'keys')" = '["changed_files","changed_lines","high_risk","reasons","source"]' ] \
   && [ "$(j '.policy')" = builtin ] && [ "$(jc 'del(.policy)')" = "$(printf '%s' "$NOFLAG" | jq -c .)" ] \
   && grep -q 'owner_policy_unset — no risk_paths for this repo' <<<"$ERR"; then
  ok "O2 no policy ⇒ the built-in verdict unchanged (policy: builtin + owner_policy_unset on stderr); no flag ⇒ no policy key"
else no "O2 no-policy fallback wrong (noflag=$NOFLAG out=$OUT err=$ERR)"; fi
oset '[]'
orun b-1267 h-1267 --owner-policy
[ "$(j '.policy')" = builtin ] && [ "$(j '.high_risk')" = true ] && ok "O2b risk_paths [] (the default, set explicitly) ⇒ built-in, #1267 still true" || no "O2b empty policy wrong ($OUT)"

# O3/O4 — the live case under the owner's policy.
oset "$LW_POLICY"
orun b-1267 h-1267 --owner-policy
if [ "$(j '.high_risk')" = false ] && [ "$(jc '.reasons')" = '[]' ] && [ "$(j '.policy')" = owner ]; then
  ok "O3 #1267 under a policy without skills/ ⇒ high_risk false (the gate's cond 6 passes)"
else no "O3 #1267 under the owner policy ($OUT)"; fi
orun b-1266 h-1266 --owner-policy
if [ "$(j '.high_risk')" = true ] && has_reason "owner-policy: loomwright/hooks/hooks.json matched hooks/" \
   && has_reason "protected: loomwright/hooks/hooks.json" && has_reason "protected: loomwright/scripts/guard-path-containment.sh"; then
  ok "O4 #1266 under the same policy ⇒ still high_risk (hooks/ listed; hooks.json + guard scripts protected)"
else no "O4 #1266 under the owner policy ($OUT)"; fi
# O5 — a policy that leaves hooks/ and the guard scripts OUT still parks #1266: protected beats the list.
oset '["agents/"]'
orun b-1266 h-1266 --owner-policy
if [ "$(j '.high_risk')" = true ] && has_reason "protected: loomwright/hooks/hooks.json" && has_reason "protected: loomwright/scripts/guard-backstop.sh" \
   && ! printf '%s' "$OUT" | jq -e '.reasons | any(startswith("owner-policy:"))' >/dev/null; then
  ok "O5 policy [\"agents/\"] ⇒ #1266 still parks on protected: hooks.json and the guard scripts"
else no "O5 protected-beats-policy wrong ($OUT)"; fi

# O6..O13 — small synthetic heads off main in the same repo.
omk() { ( cd "$OR" && git checkout -q main && git checkout -qb "$1" && eval "$2" && git add -A && git commit -qm "$1" && git checkout -q main ) >/dev/null 2>&1; }
omk o-tok-doc   'mkdir -p docs && printf "the token is rotated\n" > docs/notes.md'
omk o-tok-agent 'mkdir -p plug/agents && printf "the token is rotated\n" > plug/agents/x.md'
omk o-wf        'mkdir -p .github/workflows && printf "on: push\n" > .github/workflows/ci.yml'
omk o-cfg       'mkdir -p .supervisor && printf "{}\n" > .supervisor/config.json'
omk o-gate      'mkdir -p plug/scripts && printf "x\n" > plug/scripts/classify-risk.sh'
omk o-claude    'printf "rules\n" > CLAUDE.md'
omk o-jest      'printf "module.exports = {};\n" > jest.config.js'
omk o-big       'i=0; while [ $i -lt 450 ]; do printf "line %s\n" $i >> README.md; i=$((i+1)); done'
omk o-myhooks   'mkdir -p myhooks && printf "x\n" > myhooks/a.sh && mkdir -p a/b/scripts && printf "x\n" > a/b/scripts/guard-new.sh'
omk o-rj-base   'mkdir -p .agent && printf "{\"schema_version\":1,\"paths\":[\"billing/**\"]}\n" > .agent/risk.json'
( cd "$OR" && git checkout -q o-rj-base && git checkout -qb o-rj-head && mkdir -p billing && printf "x\n" > billing/a.ts && git add -A && git commit -qm h && git checkout -q main ) >/dev/null 2>&1
oset '["agents/"]'
orun main o-tok-doc --owner-policy
[ "$(j '.high_risk')" = false ] && ok "O6a a token keyword on an unlisted path ⇒ false under a policy" || no "O6a keyword off-policy ($OUT)"
orun main o-tok-agent --owner-policy
if [ "$(j '.high_risk')" = true ] && has_reason "owner-policy: plug/agents/x.md matched agents/" && has_reason "content: 1 changed line(s) on a high-risk path matched *token*"; then
  ok "O6b the same keyword on a listed path ⇒ true, the content reason scoped to the high-risk path"
else no "O6b keyword on-policy ($OUT)"; fi
orun main o-wf --owner-policy
[ "$(j '.high_risk')" = true ] && has_reason "gate-config: .github/workflows/ci.yml" && ok "O7a a CI workflow edit parks whatever the list says (gate-config)" || no "O7a workflow ($OUT)"
orun main o-cfg --owner-policy
[ "$(j '.high_risk')" = true ] && has_reason "gate-config: .supervisor/config.json" && ok "O7b .supervisor/config.json parks (gate-config)" || no "O7b config ($OUT)"
orun main o-gate --owner-policy
[ "$(j '.high_risk')" = true ] && has_reason "gate-config: plug/scripts/classify-risk.sh" && ok "O7c the gate's own classify-risk.sh at any depth parks (gate-config)" || no "O7c gate script ($OUT)"
orun main o-claude --owner-policy
[ "$(j '.high_risk')" = true ] && has_reason "trusted-root: claude.md" && ok "O8 trusted-root (CLAUDE.md) parks under a policy" || no "O8 trusted-root ($OUT)"
orun main o-jest --owner-policy
[ "$(j '.high_risk')" = true ] && has_reason "protected: jest.config.js" && ok "O9 a protected test config parks under a policy" || no "O9 protected jest ($OUT)"
printf '{not json\n' > "$OPROF/automation.json"
orun main o-tok-doc --owner-policy
if [ "$(j '.policy')" = builtin ] && [ "$(j '.high_risk')" = true ] && grep -q 'owner_policy_unset — the profile read gave an advisory (automation_profile_malformed' <<<"$ERR"; then
  ok "O10 a malformed profile ⇒ built-in (stricter), owner_policy_unset names the advisory"
else no "O10 malformed profile ($OUT err=$ERR)"; fi
rm -f "$OPROF/automation.json"; oset '["agents/"]'
orun o-rj-base o-rj-head --owner-policy
[ "$(j '.high_risk')" = true ] && has_reason "project: billing/a.ts matched billing/**" && ok "O11 the base's .agent/risk.json still adds surfaces under a policy" || no "O11 project ext ($OUT)"
orun main o-big --owner-policy
[ "$(j '.high_risk')" = false ] && [ "$(j '.changed_lines')" = 450 ] && ok "O12 size is not judged under a policy (450 lines ⇒ false)" || no "O12 size ($OUT)"
oset '["hooks/","scripts/guard-*"]'
orun main o-myhooks --owner-policy
if has_reason "owner-policy: a/b/scripts/guard-new.sh matched scripts/guard-*" && ! printf '%s' "$OUT" | jq -e '.reasons | any(contains("myhooks"))' >/dev/null; then
  ok "O13 matching: scripts/guard-* matches below any directory; hooks/ never matches myhooks/"
else no "O13 pattern matching ($OUT)"; fi

# Mutation controls — each gated on non-empty + differs + bash -n; the mutant runs with its real siblings.
omutant() {  # omutant <name> <program...> — $TMP/om-<name>/ holds the mutant beside symlinks to every sibling
  local name="$1" f; shift
  mkdir -p "$TMP/om-$name"
  for f in "$HERE"/*.sh; do ln -sf "$f" "$TMP/om-$name/$(basename "$f")"; done
  rm -f "$TMP/om-$name/classify-risk.sh"
  "$@" "$S" > "$TMP/om-$name/classify-risk.sh"
  OS="$TMP/om-$name/classify-risk.sh"
  [ -s "$OS" ] && ! cmp -s "$S" "$OS" && bash -n "$OS" 2>/dev/null
}
oset '["agents/"]'
if omutant no-protected sed 's/^    if bs_is_protected_rel "\$root" "\$p"; then set -f; reason "protected: \$p"; fi$/    :/'; then
  orun b-1266 h-1266 --owner-policy
  [ "$(j '.high_risk')" = false ] && ok "OM1 (mutant) protected reason deleted ⇒ O5 reads false — O5 is live" || no "OM1 mutant not discriminated ($OUT)"
else no "OM1 mutant not gated"; fi
if omutant no-gatecfg grep -v '^    gate_config_hit "\$p" && reason "gate-config: \$p"$'; then
  orun main o-wf --owner-policy
  [ "$(j '.high_risk')" = false ] && ok "OM2 (mutant) gate-config reason deleted ⇒ O7a reads false — O7a is live" || no "OM2 mutant not discriminated ($OUT)"
else no "OM2 mutant not gated"; fi
if omutant kw-anywhere sed -e 's/grep -icF -- "\$lit" "\$tmp\/olines"/grep -icF -- "$lit" "$tmp\/lines"/' \
     -e 's/^  if \[ -z "\$paths_mode" \] && \[ -s "\$tmp\/opaths" \]; then$/  if [ -z "$paths_mode" ] \&\& [ -s "$tmp\/lines" ]; then : > "$tmp\/ospecs"; printf "%s\\n" "$(head -n 1 "$tmp\/paths")" >> "$tmp\/opaths"/' \
   && grep -q 'tmp/lines" ]; then' "$OS"; then
  orun main o-tok-doc --owner-policy
  [ "$(j '.high_risk')" = true ] && ok "OM3 (mutant) keywords read over the whole diff ⇒ O6a reads true — O6a is live" || no "OM3 mutant not discriminated ($OUT)"
else no "OM3 mutant not gated"; fi
oset '[]'
if omutant empty-is-owner sed 's/jq -e .type == "array" and length > 0 and/jq -e '"'"'type == "array" and length >= 0 and/'; then
  orun b-1267 h-1267 --owner-policy
  [ "$(j '.high_risk')" = false ] && ok "OM4 (mutant) an empty list read as a policy ⇒ O2b reads false — the no-policy fallback is live" || no "OM4 mutant not discriminated ($OUT)"
else no "OM4 mutant not gated"; fi
# O14 — the protected-file predicate cannot be loaded under a policy (guard-backstop.sh missing, or sourced but
# without bs_is_protected_rel) ⇒ null + unclassifiable: protected_predicate_missing, never a verdict that skipped
# the protected check. Without --owner-policy the built-in check never reads it.
oset '["agents/"]'
onobs() {  # onobs <name> [stub body] — $TMP/ob-<name>/: the real script beside every sibling but guard-backstop.sh
  local d="$TMP/ob-$1" f
  rm -rf "$d"; mkdir -p "$d"
  for f in "$HERE"/*.sh; do [ "$(basename "$f")" = guard-backstop.sh ] || ln -sf "$f" "$d/$(basename "$f")"; done
  rm -f "$d/classify-risk.sh"; cp "$S" "$d/classify-risk.sh"
  [ $# -lt 2 ] || printf '%s\n' "$2" > "$d/guard-backstop.sh"
  OS="$d/classify-risk.sh"
}
onobs missing
orun b-1267 h-1267 --owner-policy
[ "$RC" -eq 0 ] && [ "$(j '.high_risk')" = null ] && has_reason "unclassifiable: protected_predicate_missing" \
  && grep -q 'protected_predicate_missing' <<<"$ERR" \
  && ok "O14a guard-backstop.sh missing under a policy ⇒ null + unclassifiable: protected_predicate_missing (stderr too), exit 0" \
  || no "O14a rc=$RC ($OUT) err=$ERR"
onobs nofn 'BS_X=1   # sourced, but defines no bs_is_protected_rel'
orun b-1267 h-1267 --owner-policy
[ "$(j '.high_risk')" = null ] && has_reason "unclassifiable: protected_predicate_missing" \
  && ok "O14b guard-backstop.sh without bs_is_protected_rel ⇒ null + unclassifiable: protected_predicate_missing" || no "O14b ($OUT)"
onobs missing
orun b-1267 h-1267
[ "$(j '.high_risk')" = true ] && ! has_reason "unclassifiable: protected_predicate_missing" \
  && ok "O14c the same tree without --owner-policy ⇒ the built-in verdict (the predicate is read only under a policy)" || no "O14c ($OUT)"
if omutant no-predicate-gate sed 's/^    emit_unclassifiable "protected_predicate_missing" .*$/    :/' && ! grep -q 'emit_unclassifiable "protected_predicate_missing"' "$OS"; then
  rm -f "$TMP/om-no-predicate-gate/guard-backstop.sh"
  orun b-1267 h-1267 --owner-policy
  [ "$(j '.high_risk')" != null ] && ok "OM5 (mutant) the predicate check deleted ⇒ O14a reads $(j '.high_risk') — O14a is live" || no "OM5 mutant not discriminated ($OUT)"
else no "OM5 mutant not gated"; fi
# O15 — git refuses the scoped content diff of the policy-listed paths ⇒ null + unclassifiable: git_failed, never
# a verdict that skipped the keyword read. A git shim on PATH fails only a `:(literal)` pathspec diff (the scoped
# read alone uses one), so every other git read still works.
OSHIM="$TMP/oshim"; mkdir -p "$OSHIM"; OGIT="$(command -v git)"
printf '#!/usr/bin/env bash\nfor a in "$@"; do case "$a" in ":(literal)"*) echo "fatal: shim refuses $a" >&2; exit 128 ;; esac; done\nexec "%s" "$@"\n' "$OGIT" > "$OSHIM/git"
chmod +x "$OSHIM/git"
oshim() { local p="$PATH"; PATH="$OSHIM:$PATH"; orun "$@"; PATH="$p"; }
OS=""
oset '["agents/"]'
oshim main o-tok-agent --owner-policy
[ "$RC" -eq 0 ] && [ "$(j '.high_risk')" = null ] && has_reason "unclassifiable: git_failed" && grep -q 'shim refuses' <<<"$ERR" \
  && ok "O15a the scoped content diff fails ⇒ null + unclassifiable: git_failed (git's message on stderr), exit 0" || no "O15a rc=$RC ($OUT) err=$ERR"
oshim main o-tok-doc --owner-policy
[ "$(j '.high_risk')" = false ] && ok "O15b the same shim, no policy-listed path changed ⇒ false (only the scoped read uses the pathspec)" || no "O15b ($OUT)"
if omutant no-scoped-gate sed 's/^      emit_unclassifiable "git_failed" "\$(head -c 200 "\$tmp\/err" | tr .\\n. . .)"$/      :/' \
   && [ "$(grep -c 'emit_unclassifiable "git_failed"' "$OS")" -lt "$(grep -c 'emit_unclassifiable "git_failed"' "$S")" ]; then
  oshim main o-tok-agent --owner-policy
  [ "$(j '.high_risk')" = true ] && ok "OM6 (mutant) the scoped-diff check deleted ⇒ O15a reads true — O15a is live" || no "OM6 mutant not discriminated ($OUT)"
else no "OM6 mutant not gated"; fi
OS=""

# =============================================================================
echo "== P. --trusted-root <base> <head> — the trusted-root hits alone, uncapped =="
at_head main
TR_KEYS_OK="source,trusted_root"; TR_KEYS_UNC="reasons,source,trusted_root"
trl() { printf '%s' "$OUT" | jq -c '.trusted_root'; }   # the list (or null) as compact JSON
tr_one() {  # tr_one — exit 0, exactly one JSON line with the success key set
  [ "$RC" -eq 0 ] && one_json && [ "$(j 'keys|join(",")')" = "$TR_KEYS_OK" ] && [ "$(j '.source')" = "classify-risk.sh" ]
}
run --trusted-root main clean
[ "$OUT" = '{"trusted_root":[],"source":"classify-risk.sh"}' ] && [ "$RC" -eq 0 ] && [ -z "$ERR" ] \
  && ok "P1 a clean diff ⇒ exactly {\"trusted_root\":[],\"source\":\"classify-risk.sh\"}, exit 0, nothing on stderr (AC1)" \
  || no "P1 clean diff wrong (rc=$RC out='$OUT' err='$ERR')"
for c in "main many-files" "main tr-lookalike" "main tr-nested-mcp" "main tr-verify" "main path-auth"; do
  # shellcheck disable=SC2086  # "<base> <head>" split on purpose
  run --trusted-root $c
  tr_one && [ "$(trl)" = "[]" ] \
    && ok "P1b $c (generic-only, look-alike or nested root-only names) ⇒ trusted_root [] (AC1)" \
    || no "P1b $c wrong (rc=$RC out='$OUT')"
done
run --trusted-root base-tr tr-claude-edit
[ "$OUT" = '{"trusted_root":["claude.md"],"source":"classify-risk.sh"}' ] && [ "$RC" -eq 0 ] \
  && ok "P2 one edited line in root CLAUDE.md ⇒ exactly {\"trusted_root\":[\"claude.md\"],…} (lowercased)" \
  || no "P2 CLAUDE.md edit wrong (rc=$RC out='$OUT')"
# P3 — the case the capped reasons array hides: 22 reasons sort ahead of the CLAUDE.md one.
run main tr-over-cap
if [ "$(j '.reasons|length')" = "21" ] && has_reason "+3 more" && ! has_reason "trusted-root: claude.md"; then
  ok "P3a control: the refs mode on 21 agents/ files + CLAUDE.md caps its reasons (+3 more) and hides trusted-root: claude.md"
else
  no "P3a control wrong — the cap no longer hides the hit, so P3b proves nothing ($OUT)"
fi
run --trusted-root main tr-over-cap
tr_one && [ "$(trl)" = '["claude.md"]' ] \
  && ok "P3b the same diff in --trusted-root mode ⇒ [\"claude.md\"] — never hidden behind the path: reasons (AC1)" \
  || no "P3b over-cap diff wrong (rc=$RC out='$OUT')"
# P4 — more than REASON_CAP trusted-root hits: every one listed, in diff order, the root CLAUDE.md last.
TR_MANY_WANT="$(i=10; while [ $i -le 30 ]; do printf 'a%s/claude.md\n' "$i"; i=$((i+1)); done; printf 'claude.md\n')"
TR_MANY_WANT="$(printf '%s' "$TR_MANY_WANT" | jq -R -s -c 'split("\n") | map(select(length > 0))')"
run --trusted-root main tr-many
tr_one && [ "$(trl)" = "$TR_MANY_WANT" ] && ! grep -q 'more' <<<"$OUT" \
  && ok "P4 22 trusted-root hits ⇒ all 22, uncapped, in diff order (a10/claude.md … claude.md), no '+N more'" \
  || no "P4 uncapped list wrong (rc=$RC out='$OUT')"
run --trusted-root main tr-case-dup
tr_one && [ "$(trl)" = '["claude.md"]' ] \
  && ok "P5 CLAUDE.md + Claude.md (both lowercase to claude.md) ⇒ listed once (deduplicated)" \
  || no "P5 dedupe wrong (rc=$RC out='$OUT')"
run --trusted-root main tr-newline
tr_one && [ "$(trl)" = "$(jq -nc '["x\ny/claude.md"]')" ] \
  && ok "P5b a path holding a newline (x<LF>y/CLAUDE.md) ⇒ listed whole, never split or dropped" \
  || no "P5b newline path wrong (rc=$RC out='$OUT')"
run --trusted-root base-tr tr-claude-mv
tr_one && [ "$(trl)" = '["claude.md","docs/claude.md"]' ] \
  && ok "P6a CLAUDE.md renamed to docs/CLAUDE.md ⇒ both sides, in diff order" || no "P6a rename wrong ($OUT)"
OUT="$(cd "$ELSEWHERE" && "${RENAMES_ON[@]}" bash "$S" --trusted-root base-tr tr-mcp-mv --root "$R" 2>/dev/null)"; RC=$?
tr_one && [ "$(trl)" = '[".mcp.json"]' ] \
  && ok "P6b root .mcp.json renamed under forced rename detection ⇒ [\".mcp.json\"] (the --no-renames diff)" || no "P6b forced-rename wrong ($OUT)"
run --trusted-root base-tr tr-rules-del
tr_one && [ "$(trl)" = '[".agent/rules/process.json"]' ] \
  && ok "P6c .agent/rules/process.json deleted ⇒ listed" || no "P6c delete wrong ($OUT)"
run --trusted-root main tr-cdir-symlink
tr_one && [ "$(trl)" = "$(jq -nc --arg p "$TR_CDIR" '[$p]')" ] \
  && ok "P6d the config dir replaced by a symlink ⇒ its bare path (the same trusted_root_hit exact arm)" || no "P6d symlink wrong ($OUT)"
run --trusted-root main tr-agent-symlink
tr_one && [ "$(trl)" = '[".agent"]' ] \
  && ok "P6e .agent -> agentcfg ⇒ [\".agent\"] (the ancestor arm)" || no "P6e ancestor wrong ($OUT)"
# The --trusted-root list equals the refs mode's own trusted-root: reasons wherever the refs mode is under the cap.
same=1
for c in "base-tr tr-claude-edit" "base-tr tr-claude-mv" "main tr-agents" "main tr-claude-dir" "main tr-riskjson" "main tr-nested-claude" "main tr-agent-symlink" "main clean"; do
  # shellcheck disable=SC2086
  run $c; want="$(printf '%s' "$OUT" | jq -c '[.reasons[] | select(startswith("trusted-root: ")) | ltrimstr("trusted-root: ")]')"
  # shellcheck disable=SC2086
  run --trusted-root $c
  [ "$(trl)" = "$want" ] || { same=""; no "P7 $c: --trusted-root $(trl) != refs-mode trusted-root reasons $want"; }
done
[ -n "$same" ] && ok "P7 on eight diffs the --trusted-root list equals the refs mode's trusted-root: reasons (one matcher)"

# P8 — AC2: a diff that cannot be read ⇒ null + unclassifiable: <reason> + stderr, exit 0, never [].
tr_unc() {  # tr_unc <label> <reason> <args...>
  local label="$1" reason="$2"; shift 2
  OUT="$(cd "$ELSEWHERE" && bash "$S" "$@" 2>"$TMP/err")"; RC=$?; ERR="$(cat "$TMP/err")"
  if [ "$RC" -eq 0 ] && one_json && [ "$(j 'keys|join(",")')" = "$TR_KEYS_UNC" ] && [ "$(trl)" = "null" ] \
     && [ "$(jc '.reasons')" = "$(jq -nc --arg r "unclassifiable: $reason" '[$r]')" ] && grep -q "$reason" <<<"$ERR"; then
    ok "$label ⇒ trusted_root null + [\"unclassifiable: $reason\"] + stderr, exit 0 (AC2)"
  else
    no "$label wrong (rc=$RC out='$OUT' err='$ERR')"
  fi
}
tr_unc "P8a bad head ref"                    bad_ref        --trusted-root main no-such-branch --root "$R"
tr_unc "P8b bad base ref"                    bad_ref        --trusted-root no-such-branch tr-claude-edit --root "$R"
tr_unc "P8c not a git repo"                  not_a_git_repo --trusted-root main clean --root "$ELSEWHERE"
tr_unc "P8d one ref only"                    bad_args       --trusted-root main --root "$R"
tr_unc "P8e unknown option before the flag"  bad_args       --exclude x --trusted-root main clean --root "$R"
tr_unc "P8f --paths beside it"               bad_args       --trusted-root --paths "$TMP/err" --root "$R"
tr_unc "P8g --owner-policy beside it"        bad_args       --trusted-root main clean --owner-policy --root "$R"
# git refuses the --no-renames diff (a PATH stub that fails only that read; every other git call delegates).
GSTUB_TR="$TMP/gitstub-tr"; mkdir -p "$GSTUB_TR"
printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = --no-renames ] && { echo "stub: diff --no-renames refused" >&2; exit 128; }; done\nexec %q "$@"\n' "$REAL_GIT" > "$GSTUB_TR/git"
chmod +x "$GSTUB_TR/git"
PATH="$GSTUB_TR:$SAVED_PATH"
tr_unc "P8h git diff --no-renames fails"     git_failed     --trusted-root base-tr tr-claude-edit --root "$R"
PATH="$SAVED_PATH"
OUT="$(cd "$ELSEWHERE" && PATH=/nonexistent "$BASH_BIN" "$S" --trusted-root main clean --root "$R" 2>"$TMP/err")"; RC=$?; ERR="$(cat "$TMP/err")"
[ "$RC" -eq 0 ] && [ "$OUT" = '{"trusted_root":null,"reasons":["unclassifiable: jq_missing"],"source":"classify-risk.sh"}' ] \
  && grep -q jq_missing <<<"$ERR" \
  && ok "P8i jq off PATH ⇒ the shell-templated line in this mode's shape (null + unclassifiable: jq_missing), exit 0 (AC2)" \
  || no "P8i jq-missing wrong (rc=$RC out='$OUT' err='$ERR')"
OUT="$(cd "$ELSEWHERE" && PATH=/nonexistent "$BASH_BIN" "$S" --trusted-root --root 2>/dev/null)"; RC=$?
[ "$RC" -eq 0 ] && [ "$OUT" = '{"trusted_root":null,"reasons":["unclassifiable: bad_args"],"source":"classify-risk.sh"}' ] \
  && ok "P8j bad_args with jq off PATH ⇒ the same templated shape" || no "P8j templated bad_args wrong (out='$OUT')"
( cd "$R" && git checkout -q main ) 2>/dev/null
before="$(cd "$R" && git status --porcelain && git rev-parse HEAD && ls -a)"
run --trusted-root base-tr tr-claude-edit; run --trusted-root main tr-many; run --trusted-root main no-such
after="$(cd "$R" && git status --porcelain && git rev-parse HEAD && ls -a)"
[ "$before" = "$after" ] && ok "P9 read-only: worktree, index, HEAD and listing unchanged after --trusted-root runs" || no "P9 repo mutated"

# P10 — the refs / --paths / --kind-table outputs stay byte-identical to the base commit (f7e5557a), whose
# lines below were captured by running that commit's classify-risk.sh on these same fixtures.
printf 'agents/x.md\nCLAUDE.md\nREADME.md\nsrc/auth/a.ts\n' > "$TMP/plist"
byte_same=1
while IFS='|' read -r args want; do
  # shellcheck disable=SC2086  # the args column is split on purpose
  run $args
  [ "$OUT" = "$want" ] || { byte_same=""; no "P10 '$args' differs from the base commit's output: $OUT"; }
done <<GOLD
main clean|{"high_risk":false,"reasons":[],"changed_files":1,"changed_lines":3,"source":"classify-risk.sh"}
base-tr tr-claude-edit|{"high_risk":true,"reasons":["trusted-root: claude.md"],"changed_files":1,"changed_lines":1,"source":"classify-risk.sh"}
main tr-over-cap|{"high_risk":true,"reasons":["path: agents/a10.md matched agents/","path: agents/a11.md matched agents/","path: agents/a12.md matched agents/","path: agents/a13.md matched agents/","path: agents/a14.md matched agents/","path: agents/a15.md matched agents/","path: agents/a16.md matched agents/","path: agents/a17.md matched agents/","path: agents/a18.md matched agents/","path: agents/a19.md matched agents/","path: agents/a20.md matched agents/","path: agents/a21.md matched agents/","path: agents/a22.md matched agents/","path: agents/a23.md matched agents/","path: agents/a24.md matched agents/","path: agents/a25.md matched agents/","path: agents/a26.md matched agents/","path: agents/a27.md matched agents/","path: agents/a28.md matched agents/","path: agents/a29.md matched agents/","+3 more"],"changed_files":22,"changed_lines":22,"source":"classify-risk.sh"}
main tr-many|{"high_risk":true,"reasons":["size: changed_files 22 > 15","trusted-root: a10/claude.md","trusted-root: a11/claude.md","trusted-root: a12/claude.md","trusted-root: a13/claude.md","trusted-root: a14/claude.md","trusted-root: a15/claude.md","trusted-root: a16/claude.md","trusted-root: a17/claude.md","trusted-root: a18/claude.md","trusted-root: a19/claude.md","trusted-root: a20/claude.md","trusted-root: a21/claude.md","trusted-root: a22/claude.md","trusted-root: a23/claude.md","trusted-root: a24/claude.md","trusted-root: a25/claude.md","trusted-root: a26/claude.md","trusted-root: a27/claude.md","trusted-root: a28/claude.md","+3 more"],"changed_files":22,"changed_lines":22,"source":"classify-risk.sh"}
main many-files|{"high_risk":true,"reasons":["size: changed_files 16 > 15"],"changed_files":16,"changed_lines":16,"source":"classify-risk.sh"}
base-rj-ok rj-keep|{"high_risk":true,"reasons":["project: billing/x.txt matched billing/**"],"changed_files":1,"changed_lines":1,"source":"classify-risk.sh"}
main tr-case-dup|{"high_risk":true,"reasons":["trusted-root: claude.md"],"changed_files":2,"changed_lines":2,"source":"classify-risk.sh"}
main no-such-branch|{"high_risk":null,"reasons":["unclassifiable: bad_ref"],"changed_files":0,"changed_lines":0,"source":"classify-risk.sh"}
--paths $TMP/plist|{"high_risk":true,"reasons":["path: src/auth/a.ts matched *auth*","path: agents/x.md matched agents/","trusted-root: claude.md"],"changed_files":4,"changed_lines":0,"source":"classify-risk.sh"}
GOLD
[ -n "$byte_same" ] && ok "P10 nine refs / --paths outputs are byte-identical to the base commit's (AC1)"
bash "$S" --kind-table > "$TMP/table-p"; bash "$S" --trusted-root --kind-table > "$TMP/table-p2"
cmp -s "$TMP/table-p" "$TMP/table" && cmp -s "$TMP/table-p2" "$TMP/table" \
  && ok "P11 --kind-table (with or without --trusted-root before it) is byte-identical to the E1-checked committed table (AC1)" \
  || no "P11 --kind-table changed"

# PM — mutation controls, one per ## Pin mutations row of this mode (each gated on non-empty + differs + bash -n).
cat > "$TMP/pm1.sed" <<'SED'
s/^    | {trusted_root: \., source: \$s}' "\$tmp\/reasons"$/    | .[:'"$REASON_CAP"'] | {trusted_root: ., source: $s}' "$tmp\/reasons"/
SED
if mutant tr-capped sed -f "$TMP/pm1.sed" && grep -q '| \.\[:.*REASON_CAP.*\] | {trusted_root' "$MS"; then
  mrun --trusted-root main tr-many
  printf '%s' "$OUT" | jq -e '.trusted_root | index("claude.md") == null' >/dev/null 2>&1 \
    && ok "PM1 (mutant) REASON_CAP applied to the list ⇒ P4 loses claude.md — P4 is live" || no "PM1 mutant not discriminated ($OUT)"
else no "PM1 mutant not gated"; fi
if mutant tr-after-refs awk '{print} /^if \[ -n "\$tr_mode" \]; then$/ {print "  jq -n -c '"'"'{high_risk: true, reasons: [], changed_files: 0, changed_lines: 0, source: \"classify-risk.sh\"}'"'"'"}' \
   && [ "$(grep -c 'high_risk: true, reasons: \[\]' "$MS")" -eq 1 ]; then
  mrun --trusted-root base-tr tr-claude-edit; RC=0
  ! tr_one && ok "PM2 (mutant) the refs-shaped object printed before the list ⇒ P2/P3b go red (two lines) — the one-line pin is live" \
    || no "PM2 mutant not discriminated ($OUT)"
else no "PM2 mutant not gated"; fi
if mutant tr-every-path sed 's/^  trusted_root_hit "\$p" && reason "trusted-root: \$p"$/  reason "trusted-root: $p"/' \
   && ! grep -q '^  trusted_root_hit "\$p" && reason' "$MS"; then
  mrun --trusted-root main clean
  [ "$(trl)" != "[]" ] && ok "PM3 (mutant) every changed path listed ⇒ P1 reads $(trl) — P1 is live" || no "PM3 mutant not discriminated ($OUT)"
else no "PM3 mutant not gated"; fi
if mutant tr-fail-empty sed "s/'{trusted_root: null, reasons: \[\$r\], source: \$s}'/'{trusted_root: []}'/" \
   && ! grep -q 'trusted_root: null, reasons: \[\$r\]' "$MS"; then
  OUT="$(cd "$ELSEWHERE" && bash "$MS" --trusted-root main no-such-branch --root "$R" 2>/dev/null)"
  [ "$(trl)" = "[]" ] && ok "PM4 (mutant) the failure branch prints {\"trusted_root\":[]} ⇒ P8a reads [] — P8a is live" || no "PM4 mutant not discriminated ($OUT)"
else no "PM4 mutant not gated"; fi

# =============================================================================
echo "== Q. class-(a) content matches whole identifier parts — the MUST / MUST-NOT table =="
# One branch per token, each ONE added line on an innocuous code path (no path rule fires on it).
QF="src/app/handler.ts"
qmk() {  # qmk <branch> <path> <line> — one commit off main appending <line> to <path>
  Q_PATH="$2"; Q_LINE="$3"
  mk_branch "$1" 'mkdir -p "$(dirname "$Q_PATH")" && printf "%s\n" "$Q_LINE" >> "$Q_PATH"' </dev/null
}
# MUST: <branch>|<changed line>|<every class-(a) pattern the token names, in GENERIC_GLOBS order>
Q_MUST='q-m-auth-token|const v = AUTH_TOKEN;|*auth* *token*
q-m-authtoken|const authToken = 1;|*auth* *token*
q-m-authenticate|authenticate(user);|*auth*
q-m-authorization|const authorization = 1;|*auth*
q-m-oauth|const oauth = 1;|*auth*
q-m-oauth2|const OAuth2 = 1;|*auth*
q-m-x-auth-header|h["x-auth-header"] = 1;|*auth*
q-m-access-token|const access_token = 1;|*token*
q-m-csrftoken|const csrfToken = 1;|*token*
q-m-client-secret|const client_secret = 1;|*secret*
q-m-payments|const payments = 1;|*payment*
q-m-unauthorized|throw new UnauthorizedException();|*auth*
q-m-unauthenticated|const unauthenticated = 1;|*auth*
q-m-jwttoken|const JWTToken = 1;|*token*
q-m-authorisation|const authorisation = 1;|*auth*
q-m-unauthorised|throw new UnauthorisedException();|*auth*
q-m-auths|const auths = 1;|*auth*
q-m-authn|const authn = 1;|*auth*
q-m-authz|const authz = 1;|*auth* *authz*
q-m-security|const security = 1;|*security*
q-m-cryptography|const cryptography = 1;|*crypto*
q-m-secrets|const secrets = 1;|*secret*
q-m-tokens|const tokens = 1;|*token*
q-m-payment|const payment = 1;|*payment*
q-m-migration|const migration = 1;|*migration*
q-m-migrations|const migrations = 1;|*migration*'
# MUST-NOT: <branch>|<changed line> — prose / identifiers that merely CONTAIN a pattern's letters.
Q_MUSTNOT='q-n-authority|const label = "Authority";
q-n-author|const author = 1;
q-n-authored|// authored by the team
q-n-authorship|const Authorship = 1;
q-n-secretary|const secretary = 1;
q-n-insecurity|const insecurity = 1;
q-n-noncryptographic|const noncryptographic = 1;
q-n-immigration|const immigration = 1;'
while IFS='|' read -r qb ql _; do qmk "$qb" "$QF" "$ql"; done <<<"$Q_MUST"
while IFS='|' read -r qb ql; do qmk "$qb" "$QF" "$ql"; done <<<"$Q_MUSTNOT"
qmk q-cl-authority changelog.d/x.md 'The Authority of the release notes, as before.'
qmk q-cl-token     changelog.d/y.md 'Set AUTH_TOKEN before the run.'
qmk q-ev-token     docs/evidence/y.md 'Set AUTH_TOKEN before the run.'
qmk q-path-authority docs/authority.md 'The Authority section.'
qmk q-path-auth-dir  src/auth/handler.ts 'export const a = 1;'
qmk q-pinstripes   "$QF" 'const pinstripes = 1;'
qmk q-subworkflows "$QF" 'const subworkflows = 1;'
at_head main
q_run() {  # q_run <script> <base> <head> — from ELSEWHERE; sets OUT
  OUT="$(cd "$ELSEWHERE" && bash "$1" "$2" "$3" --root "$R" 2>/dev/null)"
}
q_must() {  # q_must <script> <head> <patterns> — 0 iff true with exactly the named patterns' content: reasons
  local p want="[]" pats
  q_run "$1" main "$2"
  [ "$(j '.high_risk')" = true ] || return 1
  read -r -a pats <<<"$3"   # read, never an unquoted expansion: the patterns are glob-shaped
  for p in "${pats[@]}"; do
    has_reason "content: 1 changed line(s) matched $p" || return 1
    want="$(jq -nc --argjson w "$want" --arg r "content: 1 changed line(s) matched $p" '$w + [$r]')"
  done
  [ "$(jc '.reasons')" = "$want" ]
}
q_mustnot() {  # q_mustnot <script> <head> — 0 iff false with no content: reason
  q_run "$1" main "$2"
  [ "$(j '.high_risk')" = false ] && ! printf '%s' "$OUT" | jq -e '.reasons | any(startswith("content:"))' >/dev/null 2>&1
}
q_exact() {  # q_exact <script> <base> <head> <reasons JSON> — 0 iff the reasons are exactly that list
  q_run "$1" "$2" "$3"
  [ "$(jc '.reasons')" = "$(printf '%s' "$4" | jq -c .)" ]
}
while IFS='|' read -r qb ql qp; do
  q_must "$S" "$qb" "$qp" && ok "Q1 MUST '$ql' on $QF ⇒ true with exactly 'content: 1 changed line(s) matched' $qp" \
    || no "Q1 MUST '$ql' ($qb) wrong — expected content: reasons for $qp ($OUT)"
done <<<"$Q_MUST"
while IFS='|' read -r qb ql; do
  q_mustnot "$S" "$qb" && ok "Q1 MUST-NOT '$ql' on $QF ⇒ false, no content: reason" \
    || no "Q1 MUST-NOT '$ql' ($qb) matched ($OUT)"
done <<<"$Q_MUSTNOT"
q_exact "$S" main q-cl-authority '[]' && [ "$(j '.high_risk')" = false ] \
  && ok "Q2 a changelog.d/ line saying 'Authority' ⇒ false, no content: reason for *auth* (AC1)" || no "Q2 changelog Authority ($OUT)"
Q3_WANT='["content: 1 changed line(s) matched *auth*","content: 1 changed line(s) matched *token*"]'
q_exact "$S" main q-cl-token "$Q3_WANT" && ok "Q3a AUTH_TOKEN on a changelog.d/ line ⇒ still 'content: 1 changed line(s) matched *auth*' (no path skips content)" || no "Q3a ($OUT)"
q_exact "$S" main q-ev-token "$Q3_WANT" && ok "Q3b AUTH_TOKEN on a docs/evidence/ line ⇒ still 'content: 1 changed line(s) matched *auth*'" || no "Q3b ($OUT)"
q_exact "$S" main q-path-authority '["path: docs/authority.md matched *auth*"]' \
  && ok "Q4a docs/authority.md ⇒ 'path: docs/authority.md matched *auth*' unchanged (the path rule stays a substring)" || no "Q4a ($OUT)"
q_exact "$S" main q-path-auth-dir '["path: src/auth/handler.ts matched *auth*"]' \
  && ok "Q4b src/auth/handler.ts ⇒ 'path: src/auth/handler.ts matched *auth*'" || no "Q4b ($OUT)"
q_exact "$S" base-rj-ok q-pinstripes '["project: 1 changed line(s) matched stripe"]' \
  && ok "Q5 the project content[] word 'stripe' inside 'pinstripes' ⇒ 'project: 1 changed line(s) matched stripe' (still a substring)" || no "Q5 ($OUT)"
q_exact "$S" main q-subworkflows '["content: 1 changed line(s) matched workflow"]' \
  && ok "Q6 the (b) word 'workflow' inside 'subworkflows' ⇒ 'content: 1 changed line(s) matched workflow' (still a substring)" || no "Q6 ($OUT)"
grep -q '`\*auth\*`: `auth`, `auths`, ' "$TMP/table" && grep -q '`\*migration\*`: `migration`, `migrations`; the slash entries' "$TMP/table" \
  && ok "Q7 --kind-table row (a) prints the forms from CONTENT_WORD_FORMS" || no "Q7 --kind-table row (a) lacks the forms"

# QM — mutation controls, one per ## Pin mutations row of this brief (QM1-QM17) plus the British-spelling
# forms (QM18 `authoris*`, QM19 `unauthoris*`) and every other form (QM20-QM33), each applied to a
# COPY as a FIXED string and gated on the literal occurring exactly once + non-empty + differs + bash -n.
q_count() {  # q_count <literal> <file> — fixed-string occurrences
  QA="$1" awk 'BEGIN { a = ENVIRON["QA"] } { s = $0; while ((i = index(s, a)) > 0) { c++; s = substr(s, i + length(a)) } } END { print c + 0 }' "$2"
}
q_flip() {  # q_flip <A> <B> <file> — <file> with <A> replaced by <B> (stdout)
  QA="$1" QB="$2" awk 'BEGIN { a = ENVIRON["QA"]; b = ENVIRON["QB"] } { s = $0; o = ""; while ((i = index(s, a)) > 0) { o = o substr(s, 1, i - 1) b; s = substr(s, i + length(a)) } print o s }' "$3"
}
q_del() {  # q_del <literal> <file> — <file> without the line holding <literal> (stdout)
  QA="$1" awk 'BEGIN { a = ENVIRON["QA"] } index($0, a) == 0' "$2"
}
q_mutant() {  # q_mutant <name> flip <A> <B> | q_mutant <name> del <literal> — sets MS
  [ "$(q_count "$3" "$S")" = 1 ] || return 1
  if [ "$2" = flip ]; then mutant "$1" q_flip "$3" "$4"; else mutant "$1" q_del "$3"; fi
}
q_red_must() {  # q_red_must <label> <branch...> — every named MUST row fails on the mutant $MS
  local label="$1" qb qp red=1; shift
  for qb in "$@"; do
    qp="$(printf '%s\n' "$Q_MUST" | awk -F'|' -v b="$qb" '$1 == b { print $3 }')"
    q_must "$MS" "$qb" "$qp" && { red=""; no "$label (mutant) MUST row $qb still green — not discriminated ($OUT)"; }
  done
  [ -n "$red" ] && ok "$label (mutant) ⇒ MUST row(s) $* go red — live"
}
q_red_mustnot() {  # q_red_mustnot <label> <branch...> — every named MUST-NOT row fails on the mutant $MS
  local label="$1" qb red=1; shift
  for qb in "$@"; do
    q_mustnot "$MS" "$qb" && { red=""; no "$label (mutant) MUST-NOT row $qb still green — not discriminated ($OUT)"; }
  done
  [ -n "$red" ] && ok "$label (mutant) ⇒ MUST-NOT row(s) $* go red — live"
}
# shellcheck disable=SC2016  # the literals are the script's own text, matched verbatim
{
if q_mutant qm-author flip 'authenticat* authoriz*' 'authenticat* author*'; then
  q_red_mustnot QM1 q-n-authority q-n-author q-n-authored q-n-authorship
else no "QM1 mutant not gated"; fi
if q_mutant qm-secret flip 'secret secrets' 'secret*'; then q_red_mustnot QM2 q-n-secretary; else no "QM2 mutant not gated"; fi
if q_mutant qm-authoriz flip 'authoriz* authoris*' 'authorizx authoris*'; then q_red_must QM3 q-m-authorization; else no "QM3 mutant not gated"; fi
if q_mutant qm-authenticat flip 'authz authenticat*' 'authz authenticatx'; then q_red_must QM4 q-m-authenticate; else no "QM4 mutant not gated"; fi
if q_mutant qm-oauth flip 'authoris* oauth' 'authoris*'; then q_red_must QM5 q-m-oauth; else no "QM5 mutant not gated"; fi
if q_mutant qm-unauthoriz flip 'unauthoriz* unauthenticat*' 'unauthenticat*'; then q_red_must QM6 q-m-unauthorized; else no "QM6 mutant not gated"; fi
if q_mutant qm-unauthenticat flip 'unauthoriz* unauthenticat*' 'unauthoriz*'; then q_red_must QM7 q-m-unauthenticated; else no "QM7 mutant not gated"; fi
if q_mutant qm-payments flip 'payment payments' 'payment'; then q_red_must QM8 q-m-payments; else no "QM8 mutant not gated"; fi
if q_mutant qm-hump flip 's/([a-z0-9])([A-Z])/\1 \2/g' 's/([a-z0-9])([A-Z])/\1\2/g'; then q_red_must QM9 q-m-authtoken q-m-csrftoken; else no "QM9 mutant not gated"; fi
if q_mutant qm-caps flip 's/([A-Z]+)([A-Z][a-z])/\1 \2/g' 's/([A-Z]+)([A-Z][a-z])/\1\2/g'; then q_red_must QM10 q-m-jwttoken; else no "QM10 mutant not gated"; fi
if q_mutant qm-underscore flip "tr -c 'a-z\n' ' '" "tr -c 'a-z_\n' ' '"; then
  q_red_must QM11 q-m-auth-token q-m-access-token q-m-client-secret
  q_exact "$MS" main q-cl-token "$Q3_WANT" && no "QM11 (mutant) Q3a still green ($OUT)" || ok "QM11 (mutant) ⇒ Q3a (AUTH_TOKEN on changelog.d/) goes red — live"
  q_exact "$MS" main q-ev-token "$Q3_WANT" && no "QM11 (mutant) Q3b still green ($OUT)" || ok "QM11 (mutant) ⇒ Q3b (AUTH_TOKEN on docs/evidence/) goes red — live"
else no "QM11 mutant not gated"; fi
if q_mutant qm-dash flip "tr -c 'a-z\n' ' '" "tr -c 'a-z-\n' ' '"; then q_red_must QM12 q-m-x-auth-header; else no "QM12 mutant not gated"; fi
if q_mutant qm-digit flip "tr -c 'a-z\n' ' '" "tr -c 'a-z0-9\n' ' '"; then q_red_must QM13 q-m-oauth2; else no "QM13 mutant not gated"; fi
if q_mutant qm-substring flip 'n="$(content_hits_for "$pat" "$lit")"' 'n="$(content_hits "$lit")"'; then
  q_exact "$MS" main q-cl-authority '[]' && no "QM14 (mutant) Q2 still green ($OUT)" || ok "QM14 (mutant) substring content rule ⇒ Q2 (changelog 'Authority') goes red — live"
  q_red_mustnot QM14 q-n-insecurity q-n-noncryptographic q-n-immigration
  OS="$MS" orun b-1267 h-1267; OS=""
  has_reason "content: 2 changed line(s) matched *auth*" && ok "QM14 (mutant) ⇒ O1a's replay regains the prose *auth* entry — O1a's re-pin is live" \
    || no "QM14 (mutant) O1a not discriminated ($OUT)"
else no "QM14 mutant not gated"; fi
if q_mutant qm-noline del 'n="$(content_hits_for "$pat" "$lit")"'; then
  q_run "$MS" main content-tok
  ! has_reason "content: 1 changed line(s) matched *token*" && ok "QM15 (mutant) the content-count line deleted ⇒ B3 loses its content reason (H1's branch is live)" \
    || no "QM15 mutant not discriminated ($OUT)"
else no "QM15 mutant not gated"; fi
if q_mutant qm-nopath del 'case "$p" in *"$lit"*) reason "path: $p matched $pat" ;; esac'; then
  q_exact "$MS" main q-path-authority '["path: docs/authority.md matched *auth*"]' && no "QM16 (mutant) Q4a still green ($OUT)" \
    || ok "QM16 (mutant) the path match deleted ⇒ Q4a (docs/authority.md) goes red — live"
else no "QM16 mutant not gated"; fi
if q_mutant qm-wordgrep flip 'grep -icF -- "$1" "$tmp/lines"' 'grep -icwF -- "$1" "$tmp/lines"'; then
  q_exact "$MS" base-rj-ok q-pinstripes '["project: 1 changed line(s) matched stripe"]' && no "QM17 (mutant) Q5 still green ($OUT)" \
    || ok "QM17 (mutant) a whole-word content_hits ⇒ Q5 (project 'pinstripes') goes red — live"
  q_exact "$MS" main q-subworkflows '["content: 1 changed line(s) matched workflow"]' && no "QM17 (mutant) Q6 still green ($OUT)" \
    || ok "QM17 (mutant) a whole-word content_hits ⇒ Q6 ((b) 'subworkflows') goes red — live"
else no "QM17 mutant not gated"; fi
if q_mutant qm-authoris flip 'authoriz* authoris*' 'authoriz*'; then q_red_must QM18 q-m-authorisation; else no "QM18 mutant not gated"; fi
if q_mutant qm-unauthoris flip 'unauthenticat* unauthoris*' 'unauthenticat*'; then q_red_must QM19 q-m-unauthorised; else no "QM19 mutant not gated"; fi
# QM20-QM33 — the CONTENT_WORD_FORMS forms no control above removes. QM23 / QM24 break the `authz` form of
# the *auth* line and of the *authz* line separately; the q-m-authz row asserts both reasons.
if q_mutant qm-auth flip '*auth*=auth auths' '*auth*=auths'; then q_red_must QM20 q-m-auth-token q-m-x-auth-header q-m-oauth2; else no "QM20 mutant not gated"; fi
if q_mutant qm-auths flip 'auth auths authn' 'auth authn'; then q_red_must QM21 q-m-auths; else no "QM21 mutant not gated"; fi
if q_mutant qm-authn flip 'auths authn authz' 'auths authz'; then q_red_must QM22 q-m-authn; else no "QM22 mutant not gated"; fi
if q_mutant qm-auth-authz flip 'authn authz authenticat*' 'authn authenticat*'; then q_red_must QM23 q-m-authz; else no "QM23 mutant not gated"; fi
if q_mutant qm-authz flip '*authz*=authz' '*authz*=authzx'; then q_red_must QM24 q-m-authz; else no "QM24 mutant not gated"; fi
if q_mutant qm-security flip '*security*=security' '*security*=securityx'; then q_red_must QM25 q-m-security; else no "QM25 mutant not gated"; fi
if q_mutant qm-crypto flip '*crypto*=crypto*' '*crypto*=crypto'; then q_red_must QM26 q-m-cryptography; else no "QM26 mutant not gated"; fi
if q_mutant qm-secret-one flip '*secret*=secret secrets' '*secret*=secrets'; then q_red_must QM27 q-m-client-secret; else no "QM27 mutant not gated"; fi
if q_mutant qm-secrets flip '*secret*=secret secrets' '*secret*=secret'; then q_red_must QM28 q-m-secrets; else no "QM28 mutant not gated"; fi
if q_mutant qm-token-one flip '*token*=token tokens' '*token*=tokens'; then q_red_must QM29 q-m-access-token; else no "QM29 mutant not gated"; fi
if q_mutant qm-tokens flip '*token*=token tokens' '*token*=token'; then q_red_must QM30 q-m-tokens; else no "QM30 mutant not gated"; fi
if q_mutant qm-payment-one flip '*payment*=payment payments' '*payment*=payments'; then q_red_must QM31 q-m-payment; else no "QM31 mutant not gated"; fi
if q_mutant qm-migration-one flip '*migration*=migration migrations' '*migration*=migrations'; then q_red_must QM32 q-m-migration; else no "QM32 mutant not gated"; fi
if q_mutant qm-migrations flip '*migration*=migration migrations' '*migration*=migration'; then q_red_must QM33 q-m-migrations; else no "QM33 mutant not gated"; fi
}

# =============================================================================
echo "== R. --trusted-root-list — the trusted-root names, printed from the script's own data lists =="
r_want() {  # r_want <script> — the listing its two list assignments call for, read from the script text
  local list kind w
  for list in TRUSTED_ROOT_ANYDEPTH:anydepth TRUSTED_ROOT_ROOTONLY:rootonly; do
    kind="${list#*:}"
    sed -n "s/^${list%%:*}='\(.*\)'\$/\1/p" "$1" | tr ' ' '\n' | while IFS= read -r w; do printf '%s %s\n' "$kind" "$w"; done
  done
}
r_listing_ok() {  # r_listing_ok <script> — 0 iff it prints exactly r_want's lines, both kinds present, exit 0, silent stderr
  local want
  want="$(r_want "$1")"
  OUT="$(cd "$ELSEWHERE" && bash "$1" --trusted-root-list 2>"$TMP/r-err")" || return 1
  [ "$OUT" = "$want" ] && [ ! -s "$TMP/r-err" ] \
    && grep -q '^anydepth .' <<<"$want" && grep -q '^rootonly .' <<<"$want"
}
r_added() {  # r_added <script> <list var> <kind> — a name added to <list var> of a copy of <script> is the listing's one new line
  local copy="$TMP/r-added.sh" want
  [ "$(q_count "$2='" "$1")" = 1 ] || return 2
  q_flip "$2='" "$2='zz-added.md " "$1" > "$copy"
  bash -n "$copy" 2>/dev/null || return 2
  want="$( { bash "$1" --trusted-root-list; echo "$3 zz-added.md"; } | sort)"
  OUT="$(bash "$copy" --trusted-root-list)"
  [ "$(printf '%s\n' "$OUT" | sort)" = "$want" ]
}
r_listing_ok "$S" && ok "R1 one 'anydepth <name>' / 'rootonly <path>' line per list entry, in list order, exit 0" || no "R1 listing wrong ($OUT)"
R_CWD="$TMP/r-cwd"; mkdir -p "$R_CWD/.agent/rules"; : > "$R_CWD/selvedge.json"
OUT="$(cd "$R_CWD" && PATH=/nonexistent "$BASH_BIN" "$S" --trusted-root-list 2>&1)"; RC=$?
[ "$RC" -eq 0 ] && [ -n "$OUT" ] && [ "$OUT" = "$(r_want "$S")" ] \
  && ok "R2 nothing on PATH (no git, no jq), not a git repo, seeded cwd ⇒ the same listing" || no "R2 wrong (rc=$RC out='$OUT')"
r_added "$S" TRUSTED_ROOT_ANYDEPTH anydepth && ok "R3 a name added to TRUSTED_ROOT_ANYDEPTH is listed with no other edit" || no "R3 added any-depth name not listed ($OUT)"
r_added "$S" TRUSTED_ROOT_ROOTONLY rootonly && ok "R4 a path added to TRUSTED_ROOT_ROOTONLY is listed with no other edit" || no "R4 added root-only path not listed ($OUT)"
# shellcheck disable=SC2016  # the literals are the script's own text, matched verbatim
{
if q_mutant r-no-rootonly del "printf 'rootonly %s"; then
  r_listing_ok "$MS" && no "RM1 (mutant) R1 still green ($OUT)" || ok "RM1 (mutant) the rootonly print line deleted ⇒ R1 goes red — live"
else no "RM1 mutant not gated"; fi
if q_mutant r-literal flip 'for w in $TRUSTED_ROOT_ANYDEPTH; do printf' "for w in $(r_want "$S" | sed -n 's/^anydepth //p' | tr '\n' ' '); do printf"; then
  r_listing_ok "$MS" && ok "RM2 (mutant) a typed copy of today's names still passes R1 — only R3 can catch it" || no "RM2 mutant fails R1, so it does not isolate R3 ($OUT)"
  r_added "$MS" TRUSTED_ROOT_ANYDEPTH anydepth; RC=$?
  [ "$RC" -eq 1 ] && ok "RM2 (mutant) the any-depth read replaced by the literal names ⇒ R3 goes red — live" || no "RM2 (mutant) R3 not discriminated (rc=$RC $OUT)"
else no "RM2 mutant not gated"; fi
}

# =============================================================================
echo "== S. the config dir at any depth — a nested one is a trusted root like the root one =="
s_hits() {  # s_hits <script> <base> <head> — 0 iff --trusted-root prints exactly the paths on stdin (one per line, any order)
  local want; want="$(sort)"
  OUT="$(cd "$ELSEWHERE" && bash "$1" --trusted-root "$2" "$3" --root "$R" 2>/dev/null)"
  [ "$(printf '%s' "$OUT" | jq -r '.trusted_root[]' 2>/dev/null | sort)" = "$want" ]
}
S_N="docs/arch/$TR_CDIR"
s1() { s_hits "$1" main tr-ncd-files <<EOF
$S_N/agents/a.md
$S_N/commands/c.md
$S_N/output-styles/o.md
$S_N/rules/sub/y.md
$S_N/rules/x.md
$S_N/settings.json
$S_N/settings.local.json
$S_N/skills/s/skill.md
EOF
}
s4() { s_hits "$1" main tr-ncd-link <<<"$S_N"; }
s1 "$S" && ok "S1 rules, skills, commands, agents, settings and output styles in a nested config dir ⇒ each listed" || no "S1 ($OUT)"
tr_case "S1b the same rules file in the refs mode (merge gate)" main tr-ncd-off "trusted-root: $S_N/rules/x.md"
s_hits "$S" base-ncd tr-ncd-del <<<"$S_N/rules/x.md" && ok "S2 a nested rules file deleted ⇒ listed" || no "S2 ($OUT)"
s_hits "$S" base-ncd tr-ncd-mv <<<"$S_N/rules/x.md" && ok "S2b ...and renamed out of the config dir ⇒ its old path listed" || no "S2b ($OUT)"
s_hits "$S" main tr-ncd-case <<<"$S_N/rules/x.md" && ok "S3 an upper-case spelling ⇒ listed (a case-insensitive disk loads it)" || no "S3 ($OUT)"
s4 "$S" && ok "S4 a nested config dir that is a symlink ⇒ its bare path" || no "S4 ($OUT)"
s_hits "$S" main tr-ncd-off < <(printf '%s\n' .agent/risk.json "$S_N/rules/x.md") \
  && ok "S5 the PR also adds a risk.json with an exclude for that folder ⇒ still listed (nothing in a PR switches it off)" || no "S5 ($OUT)"
OUT="$(cd "$ELSEWHERE" && bash "$S" --trusted-root main tr-ncd-lookalike --root "$R" 2>/dev/null)"
[ "$(trl)" = "[]" ] && ok "S6 look-alike folders (dot-claude, a prefixed or suffixed name, claude, plain rules) ⇒ none listed" || no "S6 ($OUT)"
s_hits "$S" main tr-claude-dir <<<"$TR_CDIR_FILE" && s_hits "$S" main tr-cdir-symlink <<<"$TR_CDIR" \
  && ok "S7 the root config dir (a file in it, and a symlink replacing it) ⇒ still listed" || no "S7 ($OUT)"
S_LIST="$(cd "$ELSEWHERE" && bash "$S" --trusted-root-list)"
grep -qxF "anydepth $TR_CDIR/" <<<"$S_LIST" && ok "S8 --trusted-root-list prints the config dir as an any-depth entry" || no "S8 ($S_LIST)"
# shellcheck disable=SC2016  # the literals are the script's own text, matched verbatim
{
if q_mutant s-no-under flip '"$n"*|*/"$n"*) return 0' '"$n"*) return 0'; then
  s1 "$MS" && no "SM1 (mutant) S1 still green ($OUT)" || ok "SM1 (mutant) the any-depth directory arm cut to the root ⇒ S1 goes red — live"
else no "SM1 mutant not gated"; fi
if q_mutant s-no-bare flip '"$m"|*/"$m") return 0' '"$n"|*/"$n") return 0'; then
  s4 "$MS" && no "SM2 (mutant) S4 still green ($OUT)" || ok "SM2 (mutant) the bare form of an any-depth directory dropped ⇒ S4 goes red — live"
  s_hits "$MS" main tr-cdir-symlink <<<"$TR_CDIR" && no "SM2 (mutant) J10a still green ($OUT)" || ok "SM2 (mutant) ...and the root config-dir symlink (J10a, S7) goes red too — live"
else no "SM2 mutant not gated"; fi
}

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
exit 0
