#!/usr/bin/env bash
# test-checks-rollup.sh — self-test for checks-rollup.sh, the one whole-rollup judgement and `ignore_checks`
# reader (ready-means-every-check-green). Hermetic: a stub `gh` (LOOMWRIGHT_GH_BIN) and a mktemp -d root.
#   J  checks_rollup_judge: the state table (pending / green / red per CheckRun and StatusContext shape), red >
#      pending > green, the never-ignore set, de-duplication (one red entry makes the name red), the superseded-run
#      rule (same workflowName + name, strictly sequential — never a distinct check or an overlapping run), unreadable input.
#   I  checks_rollup_ignore_list: absent / valid / malformed (fail toward judging: `[]`, the advisory, rc 1).
#   L  checks_rollup_lines: the verdict is always the last line, also when every list is empty.
#   C  the CLI form `head <pr> [--sha] [--root] [--never-ignore]`: each verdict's exit code, a moved head and an
#      unreadable read are `verdict: unreadable` (exit 3, never green), the malformed advisory line, usage errors exit 2.
#   R  the CLI's never-ignore set: --never-ignore keeps a required check out of ignore_checks; without it the CLI
#      discovers the required set (protection ∪ rulesets, a named set where no list) and an unreadable set ignores
#      nothing (the `ignore_checks_unapplied` advisory); mutation controls for both.
# Exit 0 = all pass, 1 = any failure. Bash 3.2 / BSD safe.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$HERE/checks-rollup.sh"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass + 1)); }
no() { echo "  FAIL: $1"; fail=$((fail + 1)); }
WORK="$(mktemp -d)" || { echo "FAIL: mktemp -d"; exit 1; }
trap 'rm -rf "$WORK"' EXIT
# shellcheck source=checks-rollup.sh
. "$LIB" || { echo "FAIL: cannot source $LIB"; exit 1; }

echo "== J. checks_rollup_judge =="
j() { J_OUT="$(checks_rollup_judge jq "$1" "$2" "${3:-[]}")"; J_RC=$?; }
jf() { printf '%s' "$J_OUT" | jq -c "$1"; }
j '[{"name":"a","status":"COMPLETED","conclusion":"SUCCESS"},{"name":"b","status":"COMPLETED","conclusion":"NEUTRAL"},{"name":"c","status":"COMPLETED","conclusion":"SKIPPED"},{"context":"d","state":"SUCCESS"}]' '[]'
[ "$J_RC" = 0 ] && [ "$(jf .verdict)" = '"green"' ] && [ "$(jf .judged)" = '["a","b","c","d"]' ] \
  && ok "SUCCESS / NEUTRAL / SKIPPED / a SUCCESS status ⇒ green, exit 0" || no "green: rc $J_RC $J_OUT"
for p in '{"name":"p","status":"QUEUED"}' '{"name":"p","status":"IN_PROGRESS","conclusion":""}' '{"name":"p","status":"WAITING"}' \
         '{"context":"p","state":"PENDING"}' '{"context":"p","state":"EXPECTED"}' '{"name":"p"}'; do
  j "[$p]" '[]'
  [ "$J_RC" = 2 ] && [ "$(jf .pending)" = '["p"]' ] && ok "pending: $p" || no "pending $p: rc $J_RC $J_OUT"
done
for r in '{"name":"r","status":"COMPLETED","conclusion":"FAILURE"}' '{"name":"r","status":"COMPLETED","conclusion":"TIMED_OUT"}' \
         '{"name":"r","status":"COMPLETED","conclusion":"CANCELLED"}' '{"name":"r","status":"COMPLETED","conclusion":"ACTION_REQUIRED"}' \
         '{"name":"r","status":"COMPLETED","conclusion":"STARTUP_FAILURE"}' '{"context":"r","state":"ERROR"}' \
         '{"name":"r","status":"COMPLETED","conclusion":""}' '{"name":"r","conclusion":"SUCCESS","state":"FAILURE"}'; do
  j "[$r]" '[]'
  [ "$J_RC" = 1 ] && [ "$(jf '.red | map(.name)')" = '["r"]' ] && ok "red: $r" || no "red $r: rc $J_RC $J_OUT"
done
j '[{"name":"p","status":"QUEUED"},{"name":"r","status":"COMPLETED","conclusion":"FAILURE","detailsUrl":"https://x/actions/runs/5/job/6"}]' '[]'
[ "$J_RC" = 1 ] && [ "$(jf .red)" = '[{"name":"r","detailsUrl":"https://x/actions/runs/5/job/6"}]' ] && [ "$(jf .pending)" = '["p"]' ] \
  && ok "red outranks pending; red carries its detailsUrl" || no "precedence: rc $J_RC $J_OUT"
j '[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"},{"name":"ci","status":"COMPLETED","conclusion":"FAILURE"}]' '[]'
[ "$J_RC" = 1 ] && [ "$(jf .judged)" = '["ci"]' ] && ok "one red entry of a duplicated name makes it red, judged once" || no "dedup: $J_OUT"
# a re-run: with every entry of a name timestamped, the LATEST entry decides (startedAt, else completedAt; gh's
# zero time 0001-… is no timestamp); any untimed entry of the name falls back to "one red entry makes it red"
j '[{"name":"e2e","status":"COMPLETED","conclusion":"CANCELLED","startedAt":"2026-12-01T10:00:00Z","completedAt":"2026-12-01T10:05:00Z"},{"name":"e2e","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-01T11:00:00Z","completedAt":"2026-12-01T11:05:00Z"}]' '[]'
[ "$J_RC" = 0 ] && [ "$(jf .judged)" = '["e2e"]' ] && ok "a superseded CANCELLED run + a newer SUCCESS run of the same name ⇒ green (the latest decides)" || no "latest green: rc $J_RC $J_OUT"
j '[{"name":"e2e","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-01T10:00:00Z"},{"name":"e2e","status":"COMPLETED","conclusion":"FAILURE","startedAt":"2026-12-01T11:00:00Z"}]' '[]'
[ "$J_RC" = 1 ] && ok "an older SUCCESS + a newer FAILURE ⇒ red" || no "latest red: rc $J_RC $J_OUT"
j '[{"name":"e2e","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-01T10:00:00Z"},{"name":"e2e","status":"IN_PROGRESS","startedAt":"2026-12-01T11:00:00Z","completedAt":"0001-01-01T00:00:00Z"}]' '[]'
[ "$J_RC" = 2 ] && [ "$(jf .pending)" = '["e2e"]' ] && ok "an older SUCCESS + a newer running re-run ⇒ pending" || no "latest pending: rc $J_RC $J_OUT"
j '[{"name":"e2e","status":"COMPLETED","conclusion":"CANCELLED"},{"name":"e2e","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-01T11:00:00Z"}]' '[]'
[ "$J_RC" = 1 ] && ok "an untimed entry of the name ⇒ every entry counts (the red one wins)" || no "untimed fallback: rc $J_RC $J_OUT"
# a superseding entry must share the (workflowName, name) pair and start at or after the other COMPLETED: a distinct
# check sharing the name, or an overlapping run of the same workflow, is never superseded (one red ⇒ red)
j '[{"name":"build","workflowName":"CI","status":"COMPLETED","conclusion":"FAILURE","startedAt":"2026-12-01T10:00:00Z","completedAt":"2026-12-01T10:05:00Z"},{"name":"build","workflowName":"Docs","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-01T10:06:00Z","completedAt":"2026-12-01T10:07:00Z"}]' '[]'
[ "$J_RC" = 1 ] && [ "$(jf '.red | map(.name)')" = '["build"]' ] && ok "CI/build FAILURE + a later Docs/build SUCCESS (two workflows, one name) ⇒ red" || no "two workflows: rc $J_RC $J_OUT"
j '[{"name":"build","workflowName":"CI","status":"COMPLETED","conclusion":"FAILURE","startedAt":"2026-12-01T10:00:00Z","completedAt":"2026-12-01T10:05:00Z"},{"name":"build","workflowName":"CI","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-01T10:01:00Z","completedAt":"2026-12-01T10:06:00Z"}]' '[]'
[ "$J_RC" = 1 ] && ok "overlapping push + pull_request runs of CI/build, FAILURE + SUCCESS ⇒ red" || no "overlapping runs: rc $J_RC $J_OUT"
j '[{"name":"build","workflowName":"CI","status":"COMPLETED","conclusion":"FAILURE","startedAt":"2026-12-01T10:00:00Z","completedAt":"2026-12-01T10:05:00Z"},{"name":"build","workflowName":"CI","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-01T10:05:00Z","completedAt":"2026-12-01T10:09:00Z"}]' '[]'
[ "$J_RC" = 0 ] && [ "$(jf .judged)" = '["build"]' ] && ok "a sequential re-run of CI/build (FAILURE completed, then SUCCESS started) ⇒ green" || no "sequential re-run: rc $J_RC $J_OUT"
j '[{"name":"x","status":"COMPLETED","conclusion":"FAILURE","startedAt":"2026-12-01T10:00:00Z","completedAt":"2026-12-01T10:00:00Z"},{"name":"x","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-12-01T10:00:00Z","completedAt":"2026-12-01T10:00:00Z"}]' '[]'
[ "$J_RC" = 1 ] && [ "$(jf .judged)" = '["x"]' ] && ok "two instant entries at one time never supersede each other (the name stays judged, red)" || no "instant tie: rc $J_RC $J_OUT"
j '[{"name":"ci","status":"COMPLETED","conclusion":"FAILURE"},{"context":"Vercel","state":"FAILURE"}]' '["Vercel","ci","absent"]' '["ci"]'
[ "$J_RC" = 1 ] && [ "$(jf .ignored)" = '["Vercel"]' ] && [ "$(jf '.red | map(.name)')" = '["ci"]' ] \
  && ok "ignore list honoured, but never for a never-ignore (required) name; an absent name is not reported" || no "ignore: $J_OUT"
j '[{"context":"Vercel","state":"FAILURE"}]' '["Vercel"]'
[ "$J_RC" = 0 ] && [ "$(jf .verdict)" = '"green"' ] && ok "every red check ignored ⇒ green" || no "all ignored: $J_OUT"
for bad in 'not json' '{"a":1}' 'null'; do
  j "$bad" '[]'
  [ "$J_RC" = 3 ] && [ "$(jf .verdict)" = '"unreadable"' ] && ok "rollup '$bad' ⇒ unreadable, exit 3" || no "unreadable '$bad': rc $J_RC $J_OUT"
done
j '[]' 'garbage'
[ "$J_RC" = 3 ] && ok "an ignore list that is not JSON ⇒ unreadable (never a silent green)" || no "bad ignore json: rc $J_RC $J_OUT"
j '[{"name":"","status":"COMPLETED","conclusion":"FAILURE"}]' '[]'
[ "$J_RC" = 0 ] && ok "an entry with no name is not judged" || no "unnamed: $J_OUT"

echo "== I. checks_rollup_ignore_list =="
R="$WORK/root"; mkdir -p "$R/.supervisor"
il() { I_ERR="$WORK/il.err"; I_OUT="$(checks_rollup_ignore_list jq "$R" 2>"$I_ERR")"; I_RC=$?; }
rm -f "$R/.supervisor/config.json"; il
[ "$I_OUT" = '[]' ] && [ "$I_RC" = 0 ] && [ ! -s "$I_ERR" ] && ok "no config ⇒ [], rc 0, silent" || no "no config: '$I_OUT' rc $I_RC"
echo '{"auto_review": true}' > "$R/.supervisor/config.json"; il
[ "$I_OUT" = '[]' ] && [ "$I_RC" = 0 ] && ok "no key ⇒ []" || no "no key: '$I_OUT' rc $I_RC"
echo '{"ignore_checks": ["e2e", "Vercel – widgets", "e2e"]}' > "$R/.supervisor/config.json"; il
[ "$I_OUT" = '["e2e","Vercel – widgets"]' ] && [ "$I_RC" = 0 ] && ok "valid ⇒ de-duplicated, first kept" || no "valid: '$I_OUT' rc $I_RC"
echo '{"ignore_checks": []}' > "$R/.supervisor/config.json"; il
[ "$I_OUT" = '[]' ] && [ "$I_RC" = 0 ] && [ ! -s "$I_ERR" ] && ok "an empty list is valid (nothing ignored, no advisory)" || no "empty list: '$I_OUT' rc $I_RC"
for bad in '"e2e"' '[1]' '[""]' '["  "]' 'null' '{"a":1}' '["a\u0007b"]'; do
  printf '{"ignore_checks": %s}\n' "$bad" > "$R/.supervisor/config.json"; il
  [ "$I_OUT" = '[]' ] && [ "$I_RC" = 1 ] && [ "$(cat "$I_ERR")" = "$CHECKS_ROLLUP_IGNORE_MALFORMED" ] \
    && ok "malformed $bad ⇒ [] (nothing ignored), the advisory, rc 1" || no "malformed $bad: '$I_OUT' rc $I_RC err '$(cat "$I_ERR")'"
done
case "$CHECKS_ROLLUP_IGNORE_MALFORMED" in "ignore_checks_malformed — .supervisor/config.json ignore_checks must be an array of non-empty check names; nothing ignored") ok "the advisory text" ;; *) no "advisory text: $CHECKS_ROLLUP_IGNORE_MALFORMED" ;; esac

echo "== L. checks_rollup_lines =="
L_OUT="$(printf '%s' '{"verdict":"green","red":[],"pending":[],"ignored":[],"judged":["ci"]}' | checks_rollup_lines jq)"
[ "$L_OUT" = "verdict: green" ] && ok "empty lists ⇒ just the verdict line" || no "lines empty: '$L_OUT'"
L_OUT="$(printf '%s' '{"verdict":"red","red":[{"name":"r","detailsUrl":""}],"pending":["p"],"ignored":["i"],"judged":[]}' | checks_rollup_lines jq)"
[ "$L_OUT" = "ignored: i
red: r
pending: p
verdict: red" ] && ok "ignored, red, pending, then the verdict last" || no "lines: '$L_OUT'"

echo "== C. the CLI form =="
cat > "$WORK/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
cat "$GH_OUT" 2>/dev/null; exit "${GH_RC:-0}"
EOF
chmod +x "$WORK/gh"
cli() { # <view json> <args…>
  printf '%s' "$1" > "$WORK/view.json"; shift
  C_OUT="$(cd "$WORK" && LOOMWRIGHT_GH_BIN="$WORK/gh" GH_OUT="$WORK/view.json" GH_LOG="$WORK/gh.log" bash "$LIB" head https://github.com/a/b/pull/1 "$@" 2>/dev/null)"; C_RC=$?
}
echo '{"ignore_checks": ["Vercel"]}' > "$R/.supervisor/config.json"; : > "$WORK/gh.log"
cli '{"headRefOid":"abc","statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"},{"context":"Vercel","state":"FAILURE"}]}' --sha abc --root "$R" --never-ignore '["ci"]'
[ "$C_RC" = 0 ] && [ "$C_OUT" = "ignored: Vercel
verdict: green" ] && grep -qx 'pr view https://github.com/a/b/pull/1 --json headRefOid,statusCheckRollup' "$WORK/gh.log" \
  && [ "$(wc -l < "$WORK/gh.log" | tr -d ' ')" = 1 ] \
  && ok "green with an ignored red status (not required) ⇒ exit 0, the ignored line, one gh read" || no "cli green: rc $C_RC '$C_OUT'"
cli '{"headRefOid":"abc","statusCheckRollup":[{"name":"e2e","status":"COMPLETED","conclusion":"FAILURE"}]}' --sha abc --root "$R"
[ "$C_RC" = 1 ] && [ "$(printf '%s\n' "$C_OUT" | tail -n 1)" = "verdict: red" ] && grep -qx 'red: e2e' <<<"$C_OUT" \
  && ok "red ⇒ exit 1, named" || no "cli red: rc $C_RC '$C_OUT'"
cli '{"headRefOid":"abc","statusCheckRollup":[{"name":"e2e","status":"IN_PROGRESS"}]}' --root "$R"
[ "$C_RC" = 2 ] && grep -qx 'pending: e2e' <<<"$C_OUT" && ok "pending ⇒ exit 2, named (no --sha: the live head)" || no "cli pending: rc $C_RC '$C_OUT'"
cli '{"headRefOid":"zzz","statusCheckRollup":[]}' --sha abc --root "$R"
[ "$C_RC" = 3 ] && [ "$C_OUT" = "reason: sha_mismatch head=zzz
verdict: unreadable" ] && ok "a head other than --sha ⇒ unreadable, exit 3 (never green)" || no "cli sha: rc $C_RC '$C_OUT'"
cli '{"headRefOid":"abc"}' --sha abc --root "$R"
[ "$C_RC" = 3 ] && [ "$(printf '%s\n' "$C_OUT" | tail -n 1)" = "verdict: unreadable" ] && ok "no rollup ⇒ unreadable, exit 3" || no "cli no rollup: rc $C_RC '$C_OUT'"
C_OUT="$(cd "$WORK" && LOOMWRIGHT_GH_BIN="$WORK/gh" GH_OUT=/dev/null GH_RC=1 GH_LOG="$WORK/gh.log" bash "$LIB" head https://github.com/a/b/pull/1 --root "$R" 2>/dev/null)"; C_RC=$?
[ "$C_RC" = 3 ] && [ "$C_OUT" = "reason: gh pr view failed
verdict: unreadable" ] && ok "a failed gh read ⇒ unreadable, exit 3" || no "cli gh fail: rc $C_RC '$C_OUT'"
echo '{"ignore_checks": "Vercel"}' > "$R/.supervisor/config.json"
cli '{"headRefOid":"abc","statusCheckRollup":[{"context":"Vercel","state":"FAILURE"}]}' --root "$R"
[ "$C_RC" = 1 ] && [ "$(printf '%s\n' "$C_OUT" | head -n 1)" = "$CHECKS_ROLLUP_IGNORE_MALFORMED" ] && grep -qx 'red: Vercel' <<<"$C_OUT" \
  && ok "malformed key ⇒ the advisory line first, nothing ignored (red)" || no "cli malformed: rc $C_RC '$C_OUT'"
# an ARRAY-shaped malformed key: nothing ignored in the CLI either — also when the reader's stdout on rc 1 is
# not `[]` (a mutant library printing the raw value): the CLI itself uses `[]` on any non-zero read
echo '{"ignore_checks": ["Vercel", 1]}' > "$R/.supervisor/config.json"
cli '{"headRefOid":"abc","statusCheckRollup":[{"context":"Vercel","state":"FAILURE"}]}' --root "$R"
[ "$C_RC" = 1 ] && grep -qx 'red: Vercel' <<<"$C_OUT" && ! grep -q '^ignored:' <<<"$C_OUT" \
  && ok "malformed [\"Vercel\", 1] ⇒ nothing ignored (red Vercel)" || no "cli malformed array: rc $C_RC '$C_OUT'"
MUT="$WORK/mut"; mkdir -p "$MUT"
awk '$0 == "    printf '"'"'[]\\n'"'"'" { print "    \"$1\" -c .ignore_checks \"$2/.supervisor/config.json\""; next } { print }' "$LIB" > "$MUT/checks-rollup.sh"
if cmp -s "$LIB" "$MUT/checks-rollup.sh"; then no "mutation control: the malformed-branch mutation did not apply"
else
  M_OUT="$(cd "$WORK" && LOOMWRIGHT_GH_BIN="$WORK/gh" GH_OUT="$WORK/view.json" GH_LOG="$WORK/gh.log" bash "$MUT/checks-rollup.sh" head https://github.com/a/b/pull/1 --root "$R" 2>/dev/null)"; M_RC=$?
  [ "$M_RC" = 1 ] && grep -qx 'red: Vercel' <<<"$M_OUT" \
    && ok "mutation control: a library printing the raw malformed value on rc 1 still ignores nothing through the CLI" \
    || no "mutation control: the CLI kept the reader's stdout on rc 1: rc $M_RC '$M_OUT'"
fi
echo "== R. the CLI's never-ignore set =="
# a routing stub: the head rollup, the PR's base, classic protection and the rulesets — each its own answer
cat > "$WORK/gh2" <<'EOF2'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
case "$*" in
  "pr view "*" --json headRefOid,statusCheckRollup") cat "$GH_OUT"; exit 0 ;;
  "pr view "*" --json baseRefName,url") [ "${GH_BASE_RC:-0}" = 0 ] || exit 1
    printf '{"baseRefName":"main","url":"https://github.com/a/b/pull/1"}\n'; exit 0 ;;
  "api --method GET repos/a/b/branches/main/protection/required_status_checks")
    [ "${GH_PROT_RC:-0}" = 0 ] || { printf '%s\n' "$GH_PROT_ERR" >&2; exit "$GH_PROT_RC"; }
    printf '%s\n' "${GH_PROT:-{\"contexts\":[]\}}"; exit 0 ;;
  "api --method GET repos/a/b/rules/branches/main?per_page=100 --paginate") printf '[]\n'; exit 0 ;;
esac
echo "gh2: unmatched: $*" >&2; exit 1
EOF2
chmod +x "$WORK/gh2"
RED_UT='{"headRefOid":"abc","statusCheckRollup":[{"name":"ci","status":"COMPLETED","conclusion":"SUCCESS"},{"name":"Unit Tests","status":"COMPLETED","conclusion":"FAILURE"}]}'
printf '%s' "$RED_UT" > "$WORK/view.json"
echo '{"ignore_checks": ["Unit Tests"]}' > "$R/.supervisor/config.json"
cli2() { # <lib> <args…> — env GH_PROT / GH_PROT_RC / GH_PROT_ERR / GH_BASE_RC pass through
  local lib="$1"; shift; : > "$WORK/gh.log"
  C_OUT="$(cd "$WORK" && LOOMWRIGHT_GH_BIN="$WORK/gh2" GH_OUT="$WORK/view.json" GH_LOG="$WORK/gh.log" bash "$lib" head https://github.com/a/b/pull/1 --root "$R" "$@" 2>/dev/null)"; C_RC=$?
}
red_kept() { [ "$C_RC" = 1 ] && grep -qx 'red: Unit Tests' <<<"$C_OUT" && ! grep -q '^ignored:' <<<"$C_OUT" && [ "$(printf '%s\n' "$C_OUT" | tail -n 1)" = "verdict: red" ]; }
cli2 "$LIB" --never-ignore '["Unit Tests"]'
red_kept && [ "$(wc -l < "$WORK/gh.log" | tr -d ' ')" = 1 ] \
  && ok "--never-ignore [\"Unit Tests\"] + ignore_checks [\"Unit Tests\"] + red Unit Tests ⇒ red, exit 1, no 'ignored:' line, no discovery read" \
  || no "never-ignore: rc $C_RC '$C_OUT'"
GH_PROT='{"contexts":["Unit Tests"]}' cli2 "$LIB"
red_kept && grep -q 'required_status_checks' "$WORK/gh.log" \
  && ok "no --never-ignore: discovered protection-required 'Unit Tests' ⇒ never ignored (red, exit 1)" || no "discovered required: rc $C_RC '$C_OUT'"
GH_PROT='{"contexts":["ci"]}' cli2 "$LIB"
[ "$C_RC" = 0 ] && [ "$C_OUT" = "ignored: Unit Tests
verdict: green" ] && ok "control: discovered required set without 'Unit Tests' ⇒ the exception holds (ignored, green)" \
  || no "discovered not-required: rc $C_RC '$C_OUT'"
GH_PROT_RC=1 GH_PROT_ERR='gh: Branch not protected (HTTP 404)' cli2 "$LIB"
[ "$C_RC" = 0 ] && grep -qx 'ignored: Unit Tests' <<<"$C_OUT" && ok "a verified 404 (no list, no named set) ⇒ nothing required, the exception holds" \
  || no "verified 404: rc $C_RC '$C_OUT'"
echo '{"ignore_checks": ["Unit Tests"], "required_checks": ["Unit Tests"]}' > "$R/.supervisor/config.json"
GH_PROT_RC=1 GH_PROT_ERR='gh: Branch not protected (HTTP 404)' cli2 "$LIB"
red_kept && ok "no protection list + config required_checks [\"Unit Tests\"] (the drain's named mode) ⇒ never ignored" || no "named set: rc $C_RC '$C_OUT'"
echo '{"ignore_checks": ["Unit Tests"]}' > "$R/.supervisor/config.json"
GH_PROT_RC=1 GH_PROT_ERR='gh: Server Error (HTTP 502)' cli2 "$LIB"
red_kept && [ "$(printf '%s\n' "$C_OUT" | head -n 1)" = "$CHECKS_ROLLUP_REQUIRED_UNREAD (required-checks read failed)" ] \
  && ok "an unreadable protection read ⇒ nothing ignored (red), the ignore_checks_unapplied advisory first — fail CLOSED" || no "unreadable required: rc $C_RC '$C_OUT'"
GH_BASE_RC=1 cli2 "$LIB"
red_kept && grep -q '^ignore_checks_unapplied — ' <<<"$C_OUT" && ok "an unreadable PR base ⇒ nothing ignored (red) — fail CLOSED" || no "base unreadable: rc $C_RC '$C_OUT'"
# R MUTATION CONTROLS: a CLI that drops the explicit --never-ignore set, and one whose discovery always answers
# `[]` (the pre-fix CLI), must each turn a leg above red
sed 's/cr_j="\$(checks_rollup_judge "\$cr_jq" "\$cr_roll" "\$cr_ig" "\$cr_keep")"; cr_rc=\$?$/cr_j="$(checks_rollup_judge "$cr_jq" "$cr_roll" "$cr_ig")"; cr_rc=$?/' "$LIB" > "$MUT/checks-rollup.sh"
if cmp -s "$LIB" "$MUT/checks-rollup.sh"; then no "R mutation control (never-ignore dropped): the mutation did not apply"
else
  cli2 "$MUT/checks-rollup.sh" --never-ignore '["Unit Tests"]'
  red_kept && no "R mutation control: the leg passed with --never-ignore dropped" || ok "R mutation control (never-ignore dropped): the --never-ignore leg fails on the mutant"
fi
sed 's/^  cr_required() {$/  cr_required() { printf "[]\\n"; return 0;/' "$LIB" > "$MUT/checks-rollup.sh"
if cmp -s "$LIB" "$MUT/checks-rollup.sh"; then no "R mutation control (discovery stubbed): the mutation did not apply"
else
  GH_PROT='{"contexts":["Unit Tests"]}' cli2 "$MUT/checks-rollup.sh"
  red_kept && no "R mutation control: the leg passed with discovery answering []" || ok "R mutation control (discovery answers []): the discovered-required leg fails on the mutant"
fi

for u in '' 'nope https://github.com/a/b/pull/1' 'head' 'head https://github.com/a/b/pull/1 --bogus' 'head https://github.com/a/b/pull/1 --sha' \
         'head https://github.com/a/b/pull/1 --never-ignore' 'head https://github.com/a/b/pull/1 --never-ignore {}'; do
  # shellcheck disable=SC2086
  u_out="$(LOOMWRIGHT_GH_BIN="$WORK/gh" bash "$LIB" $u 2>/dev/null)"; u_rc=$?
  [ "$u_rc" = 2 ] && [ -z "$u_out" ] && ok "usage '$u' ⇒ exit 2, nothing on stdout" || no "usage '$u': rc $u_rc '$u_out'"
done

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
