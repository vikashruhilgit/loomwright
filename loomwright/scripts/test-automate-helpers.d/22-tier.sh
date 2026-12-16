# =============================================================================
# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 22-tier; fi
echo "== TR. tier / tier-brief / tier-scope (automate-helpers.d/tier.sh; hermetic git trees under mktemp -d, --root = the tree) =="
# One scratch repo $TRR (branch `base`, `.supervisor/` ignored so items never enter a diff); items are written
# under its .supervisor/requirements/. A stub or mutated classify-risk.sh / helper runs from its own scripts dir
# (tr_dir: symlinks to every entry beside the $H bundle, so every sibling lookup still resolves).
TR="$(mktemp -d)"; TR="$(cd "$TR" && pwd -P)"
TRR="$TR/repo"; TRQ="$TRR/.supervisor/requirements"; TR_SRC="$(dirname "$H")"
mkdir -p "$TRR/src" "$TRR/tests" "$TRQ"
( cd "$TRR" || exit 1; git init -q . && git config user.email t@example.com && git config user.name t && git checkout -qb base \
  && printf '.supervisor/\n' > .gitignore && for f in a b c d; do printf '%s\n' "$f" > "src/$f.ts"; done \
  && printf 't\n' > tests/a.ts && git add -A && git commit -qm base ) >/dev/null 2>&1
tr_is() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 — got '$(printf '%s' "$2" | tr '\n' '|')', want '$(printf '%s' "$3" | tr '\n' '|')'"; fi; }
# tr_item <name> <Touches body (printf %b)> [extra body before Depends on] — a requirement in $TRQ
tr_item() {
  {
    echo "# $1"; echo; echo "## Status: pending"; echo
    echo "**As an** owner,"; echo "**I want** $1,"; echo "**so that** it ships."; echo
    echo "## Acceptance Criteria"; echo "- [ ] $1 works"; echo "- [ ] and keeps working"
    if [ -n "${3:-}" ]; then echo; printf '%b\n' "$3"; fi
    echo; echo "## Depends on"; echo "none"; echo; echo "## Touches"; printf '%b\n' "$2"
  } > "$TRQ/$1.md"
}
# tr_run <helper> <args...> — stdout TR_OUT, stderr TR_ERR, exit TR_RC (always --root $TRR)
tr_run() { local h="$1"; shift; TR_RC=0; TR_OUT="$(bash "$h" "$@" --root "$TRR" 2>"$TR/err")" || TR_RC=$?; TR_ERR="$(cat "$TR/err")"; }
tr_v() { tr_run "${TRH:-$H}" tier "$TRQ/$1.md" "${@:2}"; printf '%s' "$TR_OUT"; }
# tr_dir <name> <classify-risk.sh replacement: a file | real | none> — a scripts dir beside the bundle's entries
# with automate-helpers.sh a COPY of $H; prints that copy's path.
tr_dir() {
  local d="$TR/dir-$1" e
  mkdir -p "$d"
  for e in "$TR_SRC"/*; do case "${e##*/}" in automate-helpers.sh|classify-risk.sh) ;; *) ln -s "$e" "$d/${e##*/}" ;; esac; done
  cp "$H" "$d/automate-helpers.sh"
  case "$2" in real) ln -s "$TR_SRC/classify-risk.sh" "$d/classify-risk.sh" ;; none) ;; *) cp "$2" "$d/classify-risk.sh" ;; esac
  printf '%s\n' "$d/automate-helpers.sh"
}
# tr_mut <helper copy> <anchor> <replacement|__DELETE__> — the FIRST line of the copy holding <anchor> replaced;
# 0 only when the anchor occurs once in $H and the copy is non-empty, different and `bash -n` clean.
tr_mut() {
  local m="$1.m"
  TR_A="$2" TR_R="$3" awk 'BEGIN { a = ENVIRON["TR_A"]; r = ENVIRON["TR_R"] }
    !d && index($0, a) { d = 1; if (r == "__DELETE__") next; print r; next } { print }' "$1" > "$m"
  [ "$(grep -cF -- "$2" "$H")" = 1 ] && [ -s "$m" ] && ! cmp -s "$1" "$m" && bash -n "$m" 2>/dev/null && mv "$m" "$1"
}
# tr_red <label> <got> <real output> — a mutant leg: it must print something other than the real output
tr_red() { if [ -n "$2" ] && [ "$2" != "$3" ]; then ok "$1 (mutant prints: $(printf '%s' "$2" | cut -c1-110))"; else no "$1 — the mutant still prints '$2'"; fi; }

# ---- TR1 (AC4, AC2) a 3-source + 5-test low-risk item ⇒ trivial; the shared split's test forms.
tr_item triv 'src/a.ts\nsrc/b.ts\nsrc/c.ts\ntests/a.ts\nsrc/__tests__/b.ts\ne2e/flow.ts\nsrc/x.spec.ts\nscripts/test-x.sh'
E_TRIV='triv: trivial (3 source, 5 test, 8 total; low risk)'
tr_is "TR1 3 source + 5 test entries (tests/, __tests__/, e2e/, *.spec.*, test-*.sh), low risk ⇒ trivial, exit 0" "rc=0 $(tr_v triv)" "rc=0 $E_TRIV"
tr_item split 'a/test/x.ts\na/spec/y.ts\nb/z.test.js\nc/tests/k.py\nf/test-y.sh\nh/contest.spec.rb\nd/testdata.ts\ne/latest/x.ts\ng/test-y.py'
tr_is "TR1b the split's boundaries: test/ spec/ tests/ segments and *.test.* / *.spec.* / test-*.sh names are tests; testdata.ts, latest/, test-y.py are source" \
  "$(tr_v split)" 'split: trivial (3 source, 6 test, 9 total; low risk)'
# ---- TR2 (AC5) a 4-source item ⇒ standard, the failing condition named.
tr_item four 'src/a.ts\nsrc/b.ts\nsrc/c.ts\nsrc/d.ts'
tr_is "TR2 a 4-source item ⇒ standard (4 source > 3)" "$(tr_v four)" 'four: standard (4 source > 3)'
tr_item eleven 'src/a.ts\ntests/1.ts\ntests/2.ts\ntests/3.ts\ntests/4.ts\ntests/5.ts\ntests/6.ts\ntests/7.ts\ntests/8.ts\ntests/9.ts\ntests/10.ts'
tr_is "TR2b 1 source + 10 test = 11 entries ⇒ standard (11 total > 10)" "$(tr_v eleven)" 'eleven: standard (11 total > 10)'
# ---- TR3 / TR4 (AC3) risky only through classify-risk.sh --paths.
tr_item mig 'db/migrations/001.sql'
tr_is "TR3 a migrations/ entry ⇒ risky with every classify-risk reason, comma-joined" "$(tr_v mig)" \
  'mig: risky (classify-risk: path: db/migrations/001.sql matched migrations/, path: db/migrations/001.sql matched *migration*)'
tr_item auth 'src/oauth/login.ts'
tr_is "TR3b an *auth* path ⇒ risky" "$(tr_v auth)" 'auth: risky (classify-risk: path: src/oauth/login.ts matched *auth*)'
tr_item tf 'infra/terraform/main.tf'
E_TF='tf: risky (classify-risk: path: infra/terraform/main.tf matched terraform/)'
tr_is "TR4 a terraform/ entry ⇒ risky (classify-risk's new GENERIC_GLOBS word, no tier-side list)" "$(tr_v tf)" "$E_TF"
tr_item pc 'packages/contracts/api.ts'
tr_is "TR4b a packages/contracts/ entry ⇒ risky" "$(tr_v pc)" 'pc: risky (classify-risk: path: packages/contracts/api.ts matched packages/contracts/)'
tr_item many "$(for i in $(seq 1 22); do printf 'auth/f%s.ts\\n' "$i"; done)"
case "$(tr_v many)" in
  "many: risky (classify-risk: path: auth/f1.ts matched *auth*, "*", +2 more)") ok "TR3c 22 matches ⇒ classify-risk's 20 capped reasons AND its own +2 more entry, all named" ;;
  *) no "TR3c capped reasons — got '$(tr_v many)'" ;;
esac
# ---- TR5 (AC5) Touches unknown, an unreadable or missing item.
tr_item unk 'unknown'
tr_is "TR5 Touches unknown ⇒ standard (Touches unknown: declared unknown)" "$(tr_v unk)" 'unk: standard (Touches unknown: declared unknown)'
tr_run "$H" tier "$TRQ/nope.md"
tr_is "TR5b a missing item ⇒ its own standard (item unreadable) line, exit 0" "rc=$TR_RC $TR_OUT" "rc=0 $TRQ/nope.md: standard (item unreadable)"
# ---- TR6 (AC5) a classify-risk that fails or cannot classify never reads trivial.
printf '#!/usr/bin/env bash\necho "{\\"high_risk\\":false,\\"reasons\\":[]}"; exit 1\n' > "$TR/cr-exit1.sh"
printf '#!/usr/bin/env bash\necho "{\\"high_risk\\":null,\\"reasons\\":[\\"unclassifiable: git_failed\\"]}"\n' > "$TR/cr-null.sh"
printf '#!/usr/bin/env bash\necho "not json"\n' > "$TR/cr-junk.sh"
TRH_EXIT1="$(tr_dir exit1 "$TR/cr-exit1.sh")"
tr_is "TR6 a classify-risk that exits 1 (even printing high_risk false) ⇒ risky (classify-risk failed)" "$(TRH="$TRH_EXIT1" tr_v triv)" 'triv: risky (classify-risk failed)'
tr_is "TR6b high_risk null ⇒ standard (risk unclassifiable: <reason>), never trivial" "$(TRH="$(tr_dir null "$TR/cr-null.sh")" tr_v triv)" 'triv: standard (risk unclassifiable: git_failed)'
tr_is "TR6c no JSON object ⇒ risky (classify-risk failed)" "$(TRH="$(tr_dir junk "$TR/cr-junk.sh")" tr_v triv)" 'triv: risky (classify-risk failed)'
tr_is "TR6d classify-risk.sh missing ⇒ risky (classify-risk failed)" "$(TRH="$(tr_dir none none)" tr_v triv)" 'triv: risky (classify-risk failed)'
tr_item empty ''
tr_is "TR6e an empty ## Touches section is not a known set ⇒ standard, never trivial" "$(tr_v empty)" 'empty: standard (Touches unknown: unparsable line 16: "## Touches")'
# ---- TR7-TR9 (AC6, AC5) the two thresholds and the config shape.
printf '{"tier_trivial_source_files": 2}\n' > "$TRR/.supervisor/config.json"
tr_is "TR7 tier_trivial_source_files: 2 turns the 3-source item standard" "$(tr_v triv)" 'triv: standard (3 source > 2)'
printf '{"tier_trivial_source_files": "x", "tier_trivial_total_files": -1}\n' > "$TRR/.supervisor/config.json"
tr_is "TR8 a threshold \"x\" (and a negative one) reads the default ⇒ trivial again" "$(tr_v triv)" "$E_TRIV"
printf '{"tier_trivial_total_files": 7}\n' > "$TRR/.supervisor/config.json"
tr_is "TR8b tier_trivial_total_files: 7 turns the 8-entry item standard" "$(tr_v triv)" 'triv: standard (8 total > 7)'
printf '[1, 2]\n' > "$TRR/.supervisor/config.json"
tr_is "TR9 a config.json that is not a JSON object ⇒ standard (config malformed)" "$(tr_v triv)" 'triv: standard (config malformed)'
printf '{} {}\n' > "$TRR/.supervisor/config.json"
tr_is "TR9b two JSON documents ⇒ standard (config malformed)" "$(tr_v triv)" 'triv: standard (config malformed)'
tr_is "TR9c a risky item stays risky with a malformed config (risk is read first)" "$(tr_v tf)" "$E_TF"
rm -f "$TRR/.supervisor/config.json"
# ---- TR10 (AC4) a `## Part ` heading or a Rule conflicts section blocks trivial; fenced ones do not.
tr_item parted 'src/a.ts' '## Part A — one\ntext\n\n## Part B — two\ntext'
tr_is "TR10 two ## Part headings ⇒ standard (2 Part headings)" "$(tr_v parted)" 'parted: standard (2 Part headings)'
tr_item conflicts 'src/a.ts' '## Rule conflicts (open decisions)\n- rule x vs y'
tr_is "TR10b a ## Rule conflicts (open decisions) section ⇒ standard" "$(tr_v conflicts)" 'conflicts: standard (Rule conflicts section)'
tr_item fenced 'src/a.ts' '```\n## Part A — quoted\n## Rule conflicts (open decisions)\n```'
tr_is "TR10c the same headings inside a fence do not count ⇒ trivial" "$(tr_v fenced)" 'fenced: trivial (1 source, 0 test, 1 total; low risk)'
# ---- TR11 (AC7) --override: raise and standard <-> trivial honoured, lowering risky refused.
tr_is "TR11 --override trivial on a risky item ⇒ risky (tier_override_refused: <reasons>)" "$(tr_v tf --override trivial)" \
  'tf: risky (tier_override_refused: classify-risk: path: infra/terraform/main.tf matched terraform/)'
tr_is "TR11b --override standard on a risky item ⇒ refused too" "$(tr_v tf --override standard)" \
  'tf: risky (tier_override_refused: classify-risk: path: infra/terraform/main.tf matched terraform/)'
tr_is "TR11c --override risky on a standard item ⇒ risky (raising is honoured)" "$(tr_v four --override risky)" 'four: risky (--tier risky; helper: standard (4 source > 3))'
tr_is "TR11d --override trivial on a standard item ⇒ honoured" "$(tr_v four --override trivial)" 'four: trivial (--tier trivial; helper: standard (4 source > 3))'
tr_is "TR11e --override standard on a trivial item ⇒ honoured" "$(tr_v triv --override standard)" "triv: standard (--tier standard; helper: trivial (3 source, 5 test, 8 total; low risk))"
tr_run "$H" tier "$TRQ/triv.md" --override bogus
tr_is "TR11f an unknown --override value ⇒ usage, exit 1, empty stdout" "rc=$TR_RC out=$TR_OUT" "rc=1 out="
# ---- TR12 (AC1) several inputs: one line per item in input order; a directory; an item list; read-only.
printf '%s\n' "# a list" ".supervisor/requirements/four.md" "" ".supervisor/requirements/nope.md" ".supervisor/requirements/triv.md" > "$TR/list.txt"
tr_run "$H" tier "$TRQ/tf.md" "$TR/list.txt"
tr_is "TR12 an item, then an item list (relative to --root, # and blank lines skipped, a missing entry its own line) ⇒ input order" \
  "rc=$TR_RC $TR_OUT" "rc=0 tf: risky (classify-risk: path: infra/terraform/main.tf matched terraform/)
four: standard (4 source > 3)
.supervisor/requirements/nope.md: standard (item unreadable)
$E_TRIV"
TRD="$TR/dirq"; mkdir -p "$TRD"; cp "$TRQ/four.md" "$TRQ/triv.md" "$TRD/"
tr_run "$H" tier "$TRD"
tr_is "TR12b a directory ⇒ one line per item (resolve-folder's order)" "rc=$TR_RC $(printf '%s' "$TR_OUT" | sed 's#.*/##')" \
  "rc=0 four.md: standard (4 source > 3)
triv.md: trivial (3 source, 5 test, 8 total; low risk)"
tr_snap() { ( cd "$TRR" || exit 1; find . -path ./.git -prune -o -print | env LC_ALL=C sort | cksum; git status --porcelain | cksum ); }
TR_S0="$(tr_snap)"; tr_v triv >/dev/null; tr_v tf --override trivial >/dev/null
tr_is "TR12c tier writes nothing in the tree (file list and git status unchanged)" "$(tr_snap)" "$TR_S0"
tr_run "$H" tier
tr_is "TR12d no item ⇒ usage, exit 1, empty stdout" "rc=$TR_RC out=$TR_OUT" "rc=1 out="
tr_run "$H" tier ""
tr_is "TR12e an empty <item> operand ⇒ usage, exit 1, empty stdout (never a nameless verdict line)" "rc=$TR_RC out=$TR_OUT" "rc=1 out="

# ---- TB (AC8) tier-brief: ONE Supervisor-Ready brief from the requirement.
tr_item brief 'src/a.ts\nsrc/new.ts\ntests' '## Outcomes Rubric\n- under 20 minutes from picked to PR\n- no scope widening'
TB_OUT="$TRR/.supervisor/jobs/pending/2026-12-15-brief-trivial.md"
TB_SHA="$(git -C "$TRR" rev-parse HEAD)"
tr_run "$H" tier-brief "$TRQ/brief.md" --out "$TB_OUT" --date 2026-12-15 --base-branch main
tr_is "TB1 tier-brief writes the brief and says so, exit 0" "rc=$TR_RC $TR_OUT" "rc=0 tier-brief: wrote .supervisor/jobs/pending/2026-12-15-brief-trivial.md"
TB_VP="$(bash "$HERE/verify-provides.sh" "$TB_OUT" 1 --parse-only 2>/dev/null)"
tr_is "TB1b verify-provides.sh --parse-only finds subtask 1's contract (provides = the one entry that is a file at the base)" \
  "$TB_VP" '{"subtask_id":"1","status":"parsed","provides_count":1,"source":"verify-provides.sh"}'
tb_sec() { awk -v h="$2" '$0 == h { on = 1; next } on && /^## / { exit } on' "$1"; }
tr_is "TB1c the Outcomes Rubric is kept verbatim" "$(tb_sec "$TB_OUT" '## Outcomes Rubric')" "$(tb_sec "$TRQ/brief.md" '## Outcomes Rubric')"
tr_is "TB1d the Acceptance Criteria are the requirement's, verbatim" "$(tb_sec "$TB_OUT" '## Acceptance Criteria' | sed '/^$/d')" "$(tb_sec "$TRQ/brief.md" '## Acceptance Criteria' | sed '/^$/d')"
tr_is "TB1e the 9 required sections, in template order" \
  "$(grep -E '^## (Environment|Task|Acceptance Criteria|Subtask Structure|Parallelism Analysis|Skill References|Risk Assessment|Configuration|Handoff)$' "$TB_OUT" | tr '\n' '|')" \
  '## Environment|## Task|## Acceptance Criteria|## Subtask Structure|## Parallelism Analysis|## Skill References|## Risk Assessment|## Configuration|## Handoff|'
tr_is "TB1f Environment names the Source requirement (root-relative) and the Base commit" \
  "$(tb_sec "$TB_OUT" '## Environment' | grep -E 'Source requirement|Base commit')" \
  "- **Source requirement:** .supervisor/requirements/brief.md
- **Base commit:** $TB_SHA"
tr_is "TB1g Configuration: Workers 1, Mode single-agent, Tier trivial, Base Branch main" "$(tb_sec "$TB_OUT" '## Configuration' | sed '/^$/d')" \
  '- **Workers:** 1
- **Mode:** single-agent
- **Tier:** trivial
- **Base Branch:** main'
tr_is "TB1h lanes = the companion-expanded Touches (a directory as <dir>/**, an absent file kept); provides only the base file" \
  "$(awk '/^provides:/,/^external_requires:/' "$TB_OUT" | tr '\n' '|')" \
  'provides:|  - {kind: "file", path: "src/a.ts"}|requires: []|lanes:|  - "src/a.ts"|  - "src/new.ts"|  - "tests/**"|external_requires: []|'
tr_is "TB1i the driver's rubric test (ns_has_rubric's awk) passes on the brief" \
  "$(awk '/^## Outcomes Rubric/ {f=1; next} f && /^## / {f=0} f && /^[[:space:]]*[-*][[:space:]]/ {found=1} END {exit (found ? 0 : 1)}' "$TB_OUT" && echo yes)" yes
tr_is "TB1j the Task tells the worker to commit a changelog.d/ fragment unfolded and never run scripts/bump-version.sh (TS8: a bump commit reads over)" \
  "$(tb_sec "$TB_OUT" '## Task' | grep -cF 'write ONE fragment and commit it unfolded; never run `scripts/bump-version.sh` or edit CHANGELOG.md or a version file on this branch')" 1
TB_SUM="$(cksum < "$TB_OUT")"
tr_run "$H" tier-brief "$TRQ/brief.md" --out "$TB_OUT" --base-branch main
tr_is "TB2 an existing --out ⇒ refused, exit 1, the file byte-unchanged" "rc=$TR_RC out=$TR_OUT $(cksum < "$TB_OUT")" "rc=1 out= $TB_SUM"
TB_DIR="$TRR/.supervisor/jobs/pending"
tr_run "$H" tier-brief "$TRQ/unk.md" --out "$TB_DIR/unk-brief.md" --base-branch main
tr_is "TB3 Touches unknown ⇒ exit 1, nothing written" "rc=$TR_RC $([ -e "$TB_DIR/unk-brief.md" ] && echo written)" "rc=1 "
printf '{"base_branch": "develop"}\n' > "$TRR/.supervisor/config.json"
tr_run "$H" tier-brief "$TRQ/triv.md" --out "$TB_DIR/dev-brief.md"
tr_is "TB4 no --base-branch ⇒ resolve-base-branch.sh's answer (config base_branch develop)" "rc=$TR_RC $(grep -F 'Base Branch' "$TB_DIR/dev-brief.md" 2>/dev/null)" "rc=0 - **Base Branch:** develop"
rm -f "$TRR/.supervisor/config.json"
tr_item homey 'src/a.ts' "## Notes\nsee /Us""ers/someone/notes.md"
sed -i.bak 's#^- \[ \] homey works#- [ ] homey works (see /Us''ers/someone/x)#' "$TRQ/homey.md" && rm -f "$TRQ/homey.md.bak"
tr_run "$H" tier-brief "$TRQ/homey.md" --out "$TB_DIR/homey-brief.md" --base-branch main
tr_is "TB5 a criterion carrying an absolute home path ⇒ refused, exit 1, nothing written (no stage file left)" \
  "rc=$TR_RC $([ -e "$TB_DIR/homey-brief.md" ] && echo written)$(ls -a "$TB_DIR" | grep -c '^\.tier-brief')" "rc=1 0"
tr_run "$H" tier-brief "$TRQ/triv.md" --base-branch main
tr_is "TB6 no --out ⇒ usage, exit 1, empty stdout" "rc=$TR_RC out=$TR_OUT" "rc=1 out="

# ---- TS (AC9) tier-scope: scope-diff's answer + the source-count limit, on a local work branch.
tr_item scope 'src/a.ts\nsrc/b.ts\nsrc/c.ts\nsrc/d.ts\ntests'
ts_work() { ( cd "$TRR" && git checkout -q -B work base && eval "$1" && git add -A && git commit -qm work ) >/dev/null 2>&1; }
ts() { tr_run "${TRH:-$H}" tier-scope "$TRQ/scope.md" --base base; printf '%s' "$TR_OUT"; }
ts_work 'printf "x\n" >> src/a.ts && printf "t\n" > tests/b.ts'
tr_is "TS1 an in-Touches diff ⇒ ok (1 source, 2 files changed)" "$(ts)" 'tier-scope: ok (1 source, 2 files changed)'
ts_work 'printf "x\n" >> src/a.ts && mkdir -p changelog.d && printf "c\n" > changelog.d/x.md'
tr_is "TS2 the same plus a changelog.d/x.md fragment ⇒ still ok (the fragment counted, never source)" "$(ts)" 'tier-scope: ok (1 source, 2 files changed)'
ts_work 'printf "x\n" >> src/a.ts && printf "o\n" > other.ts'
E_TS3='tier-scope: over — outside Touches: other.ts'
tr_is "TS3 an out-of-Touches path ⇒ over, naming it" "$(ts)" "$E_TS3"
ts_work 'for f in a b c d; do printf "x\n" >> "src/$f.ts"; done'
E_TS4='tier-scope: over — 4 source files > 3'
tr_is "TS4 4 changed source files (all in Touches) ⇒ over" "$(ts)" "$E_TS4"
( cd "$TRR" && git checkout -q -B work base ) >/dev/null 2>&1
tr_is "TS5 an empty diff ⇒ over" "$(ts)" 'tier-scope: over — empty diff (base...HEAD changes nothing)'
tr_run "$H" tier-scope "$TRQ/scope.md" --base no-such-ref
tr_is "TS6 an unreadable diff ⇒ over — scope-diff unreadable, exit 0" "rc=$TR_RC $TR_OUT" 'rc=0 tier-scope: over — scope-diff unreadable: git diff no-such-ref...HEAD failed'
# a bump-version.sh-shaped commit (CHANGELOG.md + a manifest beside the fragment) is outside every Touches: the
# tier-brief's "never run scripts/bump-version.sh" (TB1j) is what keeps a trivial branch off tier_exceeded
ts_work 'printf "x\n" >> src/a.ts && mkdir -p changelog.d .claude-plugin && printf "c\n" > changelog.d/x.md && printf "## 1.0.1\n" > CHANGELOG.md && printf "{}\n" > .claude-plugin/plugin.json'
tr_is "TS8 a bump commit (CHANGELOG.md, .claude-plugin/plugin.json) beside the fragment ⇒ over, naming both" "$(ts)" \
  'tier-scope: over — outside Touches: .claude-plugin/plugin.json, CHANGELOG.md'
tr_run "$H" tier-scope "$TRQ/scope.md"
tr_is "TS7 no --base ⇒ usage, exit 1, empty stdout" "rc=$TR_RC out=$TR_OUT" "rc=1 out="

# ---- TRM: the brief's Pin mutations — each one-line edit (gated: anchor once in $H, non-empty, differs,
# bash -n) turns its pin red.
M="$(tr_dir m-default real)"
if tr_mut "$M" 'tier_trivial_source_files() { _cfg_nonneg_int "${1:-.}" tier_trivial_source_files 3; }' \
     'tier_trivial_source_files() { _cfg_nonneg_int "${1:-.}" tier_trivial_source_files 2; }'; then
  tr_red "TRM1 the tier_trivial_source_files default 3 → 2 turns TR1 red" "$(TRH="$M" tr_v triv)" "$E_TRIV"
else no "TRM1 mutant not gated"; fi
M="$(tr_dir m-split real)"
if tr_mut "$M" 'if (("/" p "/") ~ /\/(__tests__|test|tests|e2e|spec)\// ||' "    print \$0 > so }' \"\$1\""; then
  tr_red "TRM2 the split's test branch deleted (every entry source) turns TR1 red" "$(TRH="$M" tr_v triv)" "$E_TRIV"
else no "TRM2 mutant not gated"; fi
M="$(tr_dir m-failstd "$TR/cr-exit1.sh")"
if tr_mut "$M" "printf 'risky\\tclassify-risk failed\\n'" "    *)     printf 'standard\\tclassify-risk failed\\n' > \"\$3\" ;;"; then
  tr_red "TRM3 a failed classify-risk mapped to standard turns TR6 red" "$(TRH="$M" tr_v triv)" 'triv: risky (classify-risk failed)'
else no "TRM3 mutant not gated"; fi
sed 's#^GENERIC_GLOBS=\(.*\) terraform/ #GENERIC_GLOBS=\1 #' "$HERE/classify-risk.sh" > "$TR/cr-noterraform.sh"
if [ -s "$TR/cr-noterraform.sh" ] && ! cmp -s "$HERE/classify-risk.sh" "$TR/cr-noterraform.sh" && bash -n "$TR/cr-noterraform.sh"; then
  tr_red "TRM4 terraform/ removed from classify-risk.sh's GENERIC_GLOBS turns TR4 red" "$(TRH="$(tr_dir m-tf "$TR/cr-noterraform.sh")" tr_v tf)" "$E_TF"
else no "TRM4 mutant not gated"; fi
M="$(tr_dir m-refuse real)"
if tr_mut "$M" 'elif [ "$v" = risky ] && [ "$ov" != risky ]; then line=' __DELETE__; then
  tr_red "TRM5 the risky-lowering refusal deleted turns TR11 red" "$(TRH="$M" tr_v tf --override trivial)" \
    'tf: risky (tier_override_refused: classify-risk: path: infra/terraform/main.tf matched terraform/)'
else no "TRM5 mutant not gated"; fi
M="$(tr_dir m-outside real)"
if tr_mut "$M" '"scope-diff: outside — "*) echo "tier-scope: over — outside Touches:' '    "scope-diff: outside — "*) ;;'; then
  ts_work 'printf "x\n" >> src/a.ts && printf "o\n" > other.ts'
  tr_red "TRM6 tier-scope ignoring scope-diff's outside answer (count only) turns TS3 red" "$(TRH="$M" ts)" "$E_TS3"
else no "TRM6 mutant not gated"; fi
( cd "$TRR" && git checkout -q base ) >/dev/null 2>&1
rm -rf "$TR"
