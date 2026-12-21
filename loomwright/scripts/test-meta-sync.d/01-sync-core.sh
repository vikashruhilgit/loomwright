# ---------------------------------------------------------------------------------------------
declare -F tms_part >/dev/null && [ -n "${TROOT:-}" ] && [ -d "$TROOT" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-meta-sync.sh, never standalone (its fixtures need the suite's \$TROOT)" >&2; exit 2; }
echo "== 1. missing branch / init =="
mkworld; clone A
ms A pull
{ [ "$RC" -ne 0 ] && grep -q 'meta_sync: no_remote_branch' < <(printf '%s' "$OUT") && grep -qi 'local path' < <(printf '%s' "$OUT"); }
check $? "pull without the branch exits non-zero with no_remote_branch naming a local-path origin (rc=$RC)"
ms A status
{ [ "$RC" -eq 0 ] && [ "$OUT" = "no_remote_branch" ]; }; check $? "status -> no_remote_branch, exit 0 (got '$OUT' rc=$RC)"
ms A init
{ [ "$RC" -eq 0 ] && [ -n "$(br_tip)" ] && [ -z "$(br_names)" ] && [ "$(git --git-dir="$W/origin.git" rev-list --parents -n1 "refs/heads/$BR" | awk '{print NF}')" = "1" ]; }
check $? "init creates an empty orphan commit on origin (rc=$RC)"
tip="$(br_tip)"; ms A init
{ [ "$RC" -ne 0 ] && [ "$(br_tip)" = "$tip" ]; }; check $? "second init refuses and leaves the branch unchanged (rc=$RC)"
ms A pull
{ [ "$RC" -eq 0 ] && [ -f "$W/A/.git/meta-base" ]; }; check $? "pull on an empty branch with no managed dirs succeeds and records meta-base (rc=$RC: $OUT)"

echo "== 2/3. round trip, code branch untouched, ignored files never published =="
# assert_ignored_clean — branch holds only .md + the ledger and none of the ignored fixtures.
assert_ignored_clean() {
  local extra
  extra="$(br_names | grep -vE '\.md$|(^|/)results\.jsonl$')"
  [ -z "$extra" ] || return 1
  grep -qE '/\.supervisor/|jobs/pending/|\.supervisor/logs/' < <(br_names) && return 1
  return 0
}
roundtrip_world() {
  mkworld; clone A; clone B
  ms A init
  put A "$RQ/x.md" "x v1"; put A "$RQ/sub/deep.md" "deep"
  put A ".supervisor/jobs/done/2026-01-01-brief.md" "brief"
  put A ".supervisor/automate/automate-2026-01-01-000000.md" "run"
  mkdir -p "$W/A/.supervisor/postmortem"; printf '%s\n' '{"repo":"owner/repo","n":1}' > "$W/A/.supervisor/postmortem/results.jsonl"
  # ignored / unmanaged fixtures
  put A "$RQ/notes.log" "log line"
  put A "$RQ/.supervisor/logs/telemetry.log" "nested log"
  put A "$RQ/.supervisor/logs/nested.md" "nested md"
  put A ".supervisor/requirements/.supervisor/logs/notifications.log" "nested log 2"
  put A ".supervisor/jobs/pending/2026-01-02-pending.md" "pending"
  put A ".supervisor/logs/session.jsonl" "{}"
  put A ".supervisor/postmortem/other.json" "{}"
  put A ".supervisor/automate/automate-x.config-backup.json" "{}"
}
roundtrip_world
# make A's code branch dirty + staged so "untouched" is meaningful
echo staged > "$W/A/staged.txt"; git -C "$W/A" add staged.txt; echo dirty >> "$W/A/app.txt"
before_status="$(porcelain A)"; before_head="$(git -C "$W/A" rev-parse HEAD)"; before_index="$(git -C "$W/A" ls-files -s | cksum)"
ms A push
{ [ "$RC" -eq 0 ] && grep -q 'meta_sync: pushed' < <(printf '%s' "$OUT"); }; check $? "push exits 0 (rc=$RC: $OUT)"
{ [ "$(porcelain A)" = "$before_status" ] && [ "$(git -C "$W/A" rev-parse HEAD)" = "$before_head" ] && [ "$(git -C "$W/A" ls-files -s | cksum)" = "$before_index" ] && [ "$(get A app.txt)" = "$(printf 'code\ndirty')" ]; }
check $? "push leaves the code branch's status, HEAD, index and working tree byte-identical"
git -C "$W/A" reset -q --hard; rm -f "$W/A/staged.txt"
[ -z "$(porcelain A)" ]; check $? "code-branch git status --porcelain empty after push"
assert_ignored_clean; check $? "ignored file: branch holds only .md + the ledger; no *.log, nested .supervisor/, pending or logs"
[ "$(br_show "$RQ/sub/deep.md")" = "deep" ]; check $? "nested requirement folder file published"
ms B pull
{ [ "$RC" -eq 0 ] && [ -z "$(porcelain B)" ]; }; check $? "pull in B exits 0 and B's code-branch status is empty (rc=$RC: $OUT)"
diff -r "$W/A/.supervisor/requirements/q/x.md" "$W/B/.supervisor/requirements/q/x.md" >/dev/null \
  && [ "$(get B .supervisor/postmortem/results.jsonl)" = '{"repo":"owner/repo","n":1}' ] \
  && [ "$(get B .supervisor/jobs/done/2026-01-01-brief.md)" = "brief" ] \
  && [ ! -e "$W/B/$RQ/notes.log" ] && [ ! -e "$W/B/.supervisor/jobs/failed" ]
check $? "B received the managed files (and only those); absent jobs/failed/ was not an error"
ms A status; { [ "$RC" -eq 0 ] && [ "$OUT" = "synced $(br_tip) on $BR" ]; }; check $? "status after push -> synced <tip> on <branch> (got '$OUT')"
ms B status; [ "$OUT" = "synced $(br_tip) on $BR" ]; check $? "status after pull -> synced <tip> on <branch> (got '$OUT')"

echo "== 4. stale copy =="
STALE_DETAIL=""
# scenario_stale — returns 0 when A's newer X survives B's push and reaches B by pull.
scenario_stale() {
  synced_pair
  put A "$RQ/x.md" "x v2 from A"; ms A push || true
  put B "$RQ/y.md" "y v2 from B"; ms B push
  local branch_x branch_y
  branch_x="$(br_show "$RQ/x.md")"; branch_y="$(br_show "$RQ/y.md")"
  STALE_DETAIL="branch x.md after B's push = '$branch_x' (A pushed 'x v2 from A')"
  [ "$branch_x" = "x v2 from A" ] || return 1
  [ "$branch_y" = "y v2 from B" ] || return 1
  ms B pull
  [ "$(get B "$RQ/x.md")" = "x v2 from A" ] || return 1
  return 0
}
scenario_stale; check $? "A's X stays on the branch after B's push, and B's next pull gets it"

echo "== 5. local edit survives pull =="
synced_pair
put B "$RQ/y.md" "y local edit in B"
put A "$RQ/z.md" "z new from A"; ms A push
ms B pull
{ [ "$RC" -eq 0 ] && [ "$(get B "$RQ/y.md")" = "y local edit in B" ] && [ "$(get B "$RQ/z.md")" = "z new from A" ]; }
check $? "B's unpushed edit to Y survives pull; A's Z arrives (rc=$RC)"
ms B status; [ "$OUT" = "local_ahead 1" ]; check $? "status -> local_ahead 1 (got '$OUT')"
# --paths names what local_ahead counts (lane-remove's refusal prints them — wave W4 needed a hand
# diff of list-managed against the branch to find one unpushed draft); a local deletion is marked.
ms B status --paths
want="$(printf 'local_ahead 1\n  %s' "$RQ/y.md")"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "$want" ]; }; check $? "status --paths -> local_ahead 1 + the one take-L path (got '$OUT')"
rm "$W/B/$RQ/d.md"
ms B status --paths
want="$(printf 'local_ahead 2\n  %s (deleted locally)\n  %s' "$RQ/d.md" "$RQ/y.md")"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "$want" ]; }; check $? "status --paths names a local deletion as such, sorted (got '$OUT')"
ms B status; [ "$OUT" = "local_ahead 2" ]; check $? "status without --paths still prints exactly one line (got '$OUT')"

echo "== 6. post-push base (agreed-state meta-base) =="
synced_pair
put A "$RQ/x.md" "x v2 from A"; put A "$RQ/z.md" "z sibling new"; ms A push
put B "$RQ/y.md" "y v2"; ms B push; rc1=$RC
put B "$RQ/y.md" "y v3"; ms B push; rc2=$RC
{ [ "$rc1" -eq 0 ] && [ "$rc2" -eq 0 ] && [ "$(br_show "$RQ/x.md")" = "x v2 from A" ] && [ "$(br_show "$RQ/z.md")" = "z sibling new" ] && [ "$(br_show "$RQ/y.md")" = "y v3" ]; }
check $? "B's two pushes neither revert A's X nor delete Z (rc1=$rc1 rc2=$rc2)"
ms B status; [ "$OUT" = "remote_ahead" ]; check $? "status in B -> remote_ahead (got '$OUT')"
ms B pull
{ [ "$(get B "$RQ/x.md")" = "x v2 from A" ] && [ "$(get B "$RQ/z.md")" = "z sibling new" ] && [ "$(get B "$RQ/y.md")" = "y v3" ]; }
check $? "B's next pull writes A's X and Z and keeps its own Y"

echo "== 7. deletion =="
synced_pair
rm "$W/A/$RQ/d.md"; ms A push
! br_has "$RQ/d.md"; check $? "A's deletion removes the path from the branch"
ms B pull; [ ! -e "$W/B/$RQ/d.md" ]; check $? "B's pull deletes it locally"
put B "$RQ/y.md" "y from B"; ms B push; ms A pull
{ ! br_has "$RQ/d.md" && [ ! -e "$W/A/$RQ/d.md" ] && [ ! -e "$W/B/$RQ/d.md" ]; }
check $? "the deleted path does not come back after further pushes/pulls"

echo "== 8. rename =="
synced_pair
mv "$W/A/$RQ/r1.md" "$W/A/$RQ/r2.md"; ms A push; ms B pull
{ ! br_has "$RQ/r1.md" && br_has "$RQ/r2.md" && [ ! -e "$W/A/$RQ/r1.md" ] && [ -e "$W/A/$RQ/r2.md" ] && [ ! -e "$W/B/$RQ/r1.md" ] && [ "$(get B "$RQ/r2.md")" = "rename me" ]; }
check $? "old path gone and new path present on the branch and in both clones"

echo "== 9. conflict =="
synced_pair
put A "$RQ/c.md" "c from A"; put A "$RQ/w.md" "w v2 from A"; ms A push
put B "$RQ/c.md" "c from B"
tip="$(br_tip)"; base_before="$(base_of B)"
ms B push
{ [ "$RC" -eq 1 ] && grep -q "meta_sync: conflict $RQ/c.md" < <(printf '%s' "$OUT") && [ "$(br_tip)" = "$tip" ] && [ "$(base_of B)" = "$base_before" ]; }
check $? "push: both-edited c.md -> exit 1 'meta_sync: conflict', branch tip and meta-base unchanged (rc=$RC)"
ms B pull
{ [ "$RC" -eq 1 ] && [ "$(get B "$RQ/c.md")" = "c from B" ] && [ "$(get B "$RQ/w.md")" = "w v1" ] && [ "$(base_of B)" = "$base_before" ]; }
check $? "pull: conflict -> exit 1 and NOTHING written (pending take-R w.md untouched), meta-base unchanged (rc=$RC)"
ms B status; [ "$OUT" = "conflict 1" ]; check $? "status -> conflict 1 (got '$OUT')"
ms B status --paths; [ "$OUT" = "$(printf 'conflict 1\n  %s' "$RQ/c.md")" ]; check $? "status --paths -> conflict 1 + the conflicting path only (got '$OUT')"

echo "== 10. results.jsonl both-append -> union =="
synced_pair
L="$(printf '%s' .supervisor/postmortem/results.jsonl)"
printf '%s\n' '{"repo":"owner/repo","n":3}' >> "$W/A/$L"; ms A push
printf '%s\n' '{"repo":"owner/repo","n":4}' '{"repo":"owner/repo","n":4}' >> "$W/B/$L"; ms B push
want="$(printf '%s\n' '{"repo":"owner/repo","n":1}' '{"repo":"owner/repo","n":2}' '{"repo":"owner/repo","n":3}' '{"repo":"owner/repo","n":4}')"
{ [ "$RC" -eq 0 ] && [ "$(br_show "$L")" = "$want" ]; }; check $? "branch ledger = R's lines then B's new lines, no duplicate (rc=$RC)"
ms A pull; ms B pull
{ [ "$(get A "$L")" = "$want" ] && [ "$(get B "$L")" = "$want" ] && [ -z "$(get B "$L" | sort | uniq -d)" ]; }
check $? "both clones converge on the union after pull"

echo "== 11. scrub positives (exit 2, branch unchanged, every path named) =="
synced_pair
put B "$RQ/s-email.md" "contact someone@acme-mail.io for access"
put B "$RQ/s-home.md" "see /Users/alice/project/notes"
put B "$RQ/s-home2.md" "see /home/bob/src"
put B "$RQ/s-slug.md" "upstream https://github.com/evilcorp/secret-repo/pull/3"
put B "$RQ/s-repofield.md" "repo: evilcorp/other"
put B "$RQ/s-ghp.md" "token ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghij"
put B "$RQ/s-pat.md" "token github_pat_ABCDEFGHIJKLMNOPQRSTUV_wxyz"
put B "$RQ/s-sk.md" "key sk-ABCDEFGHIJKLMNOPQRSTUVWX"
put B "$RQ/s-slack.md" "hook xoxb-1234567890-abc"
put B "$RQ/s-aws.md" "id AKIAABCDEFGHIJKLMNOP end"
printf '%s\n' '{"repo":"evilcorp/private","n":9}' >> "$W/B/.supervisor/postmortem/results.jsonl"
tip="$(br_tip)"; base_before="$(base_of B)"
ms B push
{ [ "$RC" -eq 2 ] && [ "$(br_tip)" = "$tip" ] && [ "$(base_of B)" = "$base_before" ]; }
check $? "scrub hit -> exit 2, branch tip and meta-base unchanged (rc=$RC)"
# 12 = ten prose files + the foreign ledger record, which hits BOTH ledger_repo and forge_slug ("repo": field)
{ [ "$(printf '%s\n' "$OUT" | grep -c '^meta_sync: scrub ')" -eq 12 ] && grep -q '^meta_sync: aborted' < <(printf '%s\n' "$OUT"); }
check $? "exactly one 'meta_sync: scrub <path>: <rule>' line per hit (12); the summary line starts 'meta_sync: aborted' (got: $(printf '%s\n' "$OUT" | grep '^meta_sync: scrub ' | tr '\n' '|'))"
for pr in "s-email.md: email" "s-home.md: home_path" "s-home2.md: home_path" "s-slug.md: forge_slug" \
          "s-repofield.md: forge_slug" "s-ghp.md: token_github" "s-pat.md: token_github_pat" \
          "s-sk.md: token_sk" "s-slack.md: token_slack" "s-aws.md: token_aws"; do
  grep -qF "meta_sync: scrub $RQ/$pr" < <(printf '%s' "$OUT")
  check $? "named in the same run: $pr"
done
grep -qF "meta_sync: scrub .supervisor/postmortem/results.jsonl: ledger_repo" < <(printf '%s' "$OUT")
check $? "named in the same run: foreign ledger record (ledger_repo)"

echo "== 12. scrub with an EMPTY allowlist =="
synced_pair
put B "$RQ/ok-slug.md" "see https://github.com/evilcorp/secret-repo/pull/1"
tip="$(br_tip)"
OUT="$(env -u LOOMWRIGHT_MEMORY_REPO_ALLOWLIST bash "$SCRIPT" push --root "$W/B" 2>&1)"; RC=$?
{ [ "$RC" -eq 2 ] && grep -qF "meta_sync: scrub $RQ/ok-slug.md: forge_slug" < <(printf '%s' "$OUT") && [ "$(br_tip)" = "$tip" ]; }
check $? "empty allowlist (local-path origin, no config) -> every forge slug is a hit (rc=$RC)"

echo "== 13. scrub negative =="
put B "$RQ/ok-slug.md" "$(printf '%s\n' 'A risk-based plan for the task-ledger and sk-short.' \
  'Merged at 0123456789abcdef0123456789abcdef01234567 (sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef).' \
  'See https://github.com/owner/repo/pull/1, https://github.com/apps/claude and github.com/.../pull.')"
ms B push
{ [ "$RC" -eq 0 ] && br_has "$RQ/ok-slug.md"; }; check $? "clean prose with risk-/task-, a 40-hex SHA, a sha256: stamp, an allowlisted URL, a reserved-word URL and a .../pull placeholder push (rc=$RC: $OUT)"

echo "== 13a. scrub placeholder tokens (a body that starts with 8 of one character) are not hits =="
# run automate-2026-12-17-202218, lane L8 (2026-12-21): its job record quoted the test fixture's bait key as an edit
# anchor and close-out's push was refused `token_sk`. The line below is that record's line, verbatim.
synced_pair
put B "$RQ/ok-tok.md" "$(printf '%s\n' \
  '  - `test-send-telemetry-core.sh` — the `SECRETS` list, anchor `("openai-key",      "sk-AAAAAAAAAAAAAAAAAAAAAAAA1234"),` — extend.' \
  'bait ghp_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx and github_pat_0000000000000000000000_x' \
  'hook xoxb-0000000000-placeholder and id AKIAXXXXXXXXXXXXXXXX end')"
ms B push
{ [ "$RC" -eq 0 ] && br_has "$RQ/ok-tok.md"; }; check $? "placeholder sk-/ghp_/github_pat_/xoxb-/AKIA tokens push clean (rc=$RC: $OUT)"
synced_pair
put B "$RQ/s-mixed.md" "$(printf '%s\n' 'bait sk-AAAAAAAAAAAAAAAAAAAAAAAA1234' 'real sk-Xk9qL2mR7vT4wZ8nB3cF6hJ1')"
tip="$(br_tip)"; ms B push
{ [ "$RC" -eq 2 ] && grep -qxF "meta_sync: scrub $RQ/s-mixed.md: token_sk" < <(printf '%s\n' "$OUT") && [ "$(br_tip)" = "$tip" ]; }
check $? "a real-looking key beside a placeholder still hits token_sk, nothing pushed (rc=$RC: $OUT)"
printf '%s\n' "$RQ/s-mixed.md" > "$W/mixed.paths"
OUT="$(bash "$SCRIPT" scrub --paths-from "$W/mixed.paths" --root "$W/B" 2>&1)"
grep -qF "meta_sync: scrub-hit $RQ/s-mixed.md:2: token_sk" < <(printf '%s' "$OUT")
check $? "the scrub subcommand names the real key's line (2), not the placeholder's (got: $OUT)"
# the PR #1264 review's case: a real key with text glued onto it (no delimiter) whose tail holds a run — grep -o takes
# key and tail as one match, so a run ANYWHERE in it would clear the key; only a run that starts the body is a placeholder
synced_pair
put B "$RQ/s-glued.md" "$(printf '%s\n' 'id sk-Xk9qL2mR7vT4wZ8nB3cF6hJ1_run00000000' 'id ghp_Xk9qL2mR7vT4wZ8nB3cF6hJ1pD5sG0yA2eU7AAAAAAAAAA')"
tip="$(br_tip)"; ms B push
{ [ "$RC" -eq 2 ] && grep -qxF "meta_sync: scrub $RQ/s-glued.md: token_sk" < <(printf '%s\n' "$OUT") \
  && grep -qxF "meta_sync: scrub $RQ/s-glued.md: token_github" < <(printf '%s\n' "$OUT") && [ "$(br_tip)" = "$tip" ]; }
check $? "a real key with a glued-on tail holding a run still hits token_sk and token_github, nothing pushed (rc=$RC: $OUT)"

echo "== 13b. scrub case / quoting variants =="
synced_pair
put B "$RQ/v-host-mixed.md" "upstream https://GitHub.com/evilcorp/secret-repo/pull/3"
put B "$RQ/v-host-upper.md" "see HTTPS://GITHUB.COM/evilcorp/x for details"
put B "$RQ/v-repo-sq.md" "repo: 'evilcorp/x'"
put B "$RQ/v-repo-cap.md" '{"Repo": "evilcorp/x"}'
put B "$RQ/v-repo-sqkey.md" "{'REPO': 'evilcorp/y'}"
put B "$RQ/v-home-lc.md" "see /users/alice/project"
tip="$(br_tip)"; base_before="$(base_of B)"
ms B push
{ [ "$RC" -eq 2 ] && [ "$(br_tip)" = "$tip" ] && [ "$(base_of B)" = "$base_before" ]; }
check $? "case / quoting variants -> exit 2, branch tip and meta-base unchanged (rc=$RC)"
for pr in "v-host-mixed.md: forge_slug" "v-host-upper.md: forge_slug" "v-repo-sq.md: forge_slug" \
          "v-repo-cap.md: forge_slug" "v-repo-sqkey.md: forge_slug" "v-home-lc.md: home_path"; do
  grep -qF "meta_sync: scrub $RQ/$pr" < <(printf '%s' "$OUT")
  check $? "named in the same run: $pr"
done
rm -f "$W/B/$RQ"/v-*.md
put B "$RQ/v-ok.md" "$(printf '%s\n' 'See https://GitHub.com/Owner/Repo/pull/1' "repo: 'owner/repo-old'" '{"Repo": "Owner/Repo"}')"
ms B push
{ [ "$RC" -eq 0 ] && br_has "$RQ/v-ok.md"; }
check $? "allowlisted slugs in mixed case / single quotes / a capitalised key still push (rc=$RC: $OUT)"

echo "== 14. fresh-clone deletion (no meta-base) =="
synced_pair
old_d="$(get A "$RQ/d.md")"; old_x="$(get A "$RQ/x.md")"
rm "$W/A/$RQ/d.md"; put A "$RQ/x.md" "x v2"; ms A push
clone C
put C "$RQ/d.md" "$old_d"; put C "$RQ/x.md" "$old_x"; put C "$RQ/newc.md" "brand new from C"
ms C status; [ "$OUT" = "never_synced" ]; check $? "status with no meta-base -> never_synced (got '$OUT')"
ms C push
{ [ "$RC" -eq 0 ] && ! br_has "$RQ/d.md" && [ "$(br_show "$RQ/x.md")" = "x v2" ] && [ "$(br_show "$RQ/newc.md")" = "brand new from C" ] && [ -f "$W/C/.git/meta-base" ]; }
check $? "fresh clone C: stale deleted d.md not re-added, stale older x.md not pushed, new file pushed, meta-base written (rc=$RC: $OUT)"
ms C pull
{ [ "$RC" -eq 0 ] && [ ! -e "$W/C/$RQ/d.md" ] && [ "$(get C "$RQ/x.md")" = "x v2" ]; }; check $? "C's pull deletes d.md and updates x.md (rc=$RC)"
put C "$RQ/y.md" "y from C"; ms C push
{ [ "$RC" -eq 0 ] && ! br_has "$RQ/d.md"; }; check $? "C's next push still does not re-add d.md"
clone D
put D "$RQ/d.md" "d edited away from every historical blob"
tip="$(br_tip)"; ms D push
{ [ "$RC" -eq 1 ] && grep -q "meta_sync: conflict $RQ/d.md" < <(printf '%s' "$OUT") && [ "$(br_tip)" = "$tip" ] && [ ! -e "$W/D/.git/meta-base" ]; }
check $? "fresh clone D with d.md edited away from history -> conflict, branch unchanged, no meta-base (rc=$RC)"
clone E
mkdir -p "$W/E/.supervisor/postmortem"
br_show .supervisor/postmortem/results.jsonl > "$W/E/.supervisor/postmortem/results.jsonl"
printf '%s\n' '{"repo":"owner/repo","n":77}' >> "$W/E/.supervisor/postmortem/results.jsonl"
ms E push
{ [ "$RC" -eq 0 ] && grep -q '"n":77' < <(br_show .supervisor/postmortem/results.jsonl) && grep -q '"n":1' < <(br_show .supervisor/postmortem/results.jsonl); }
check $? "fresh clone E whose ledger gained lines -> union, not conflict (rc=$RC: $OUT)"

echo "== 15. no meta-base + --paths-from: out-of-list conflict still aborts =="
synced_pair
clone F
put F "$RQ/x.md" "x edited away from every historical blob"
put F "$RQ/ynew.md" "listed new file"
printf '%s\n' "$RQ/ynew.md" > "$W/list.txt"
tip="$(br_tip)"; ms F push --paths-from "$W/list.txt"
{ [ "$RC" -ne 0 ] && grep -q "meta_sync: conflict $RQ/x.md" < <(printf '%s' "$OUT") && [ "$(br_tip)" = "$tip" ] && [ ! -e "$W/F/.git/meta-base" ]; }
check $? "no base: unlisted X conflict aborts the --paths-from push; branch and meta-base unchanged (rc=$RC)"
echo "-- with a base, --paths-from restricts the push --"
put A "$RQ/x.md" "x listed"; put A "$RQ/y.md" "y unlisted"
printf '%s\n' "$RQ/x.md" "loomwright/not-managed.md" > "$W/list2.txt"
ms A push --paths-from "$W/list2.txt"
{ [ "$RC" -eq 0 ] && [ "$(br_show "$RQ/x.md")" = "x listed" ] && [ "$(br_show "$RQ/y.md")" = "y v1" ]; }
check $? "with a base, only listed managed paths are pushed (rc=$RC)"
ms A push
[ "$(br_show "$RQ/y.md")" = "y unlisted" ]; check $? "the unlisted path is pushed by a later unrestricted push (meta-base kept its old B)"

echo "== 16. fetch failure =="
synced_pair
git -C "$W/B" remote set-url origin "$W/does-not-exist.git"
ms B pull; { [ "$RC" -ne 0 ] && grep -q 'fetch_failed' < <(printf '%s' "$OUT"); }; check $? "pull with an unreachable origin exits non-zero (rc=$RC)"
ms B status; { [ "$RC" -eq 0 ] && [ "$OUT" = "unreachable" ]; }; check $? "status -> unreachable, exit 0 (got '$OUT')"

echo "== 17. concurrent pushes =="
synced_pair
git --git-dir="$W/origin.git" config receive.denyNonFastForwards true
MARK="$W/race.mark"; touch "$MARK"
put B "$RQ/y.md" "y from B (raced in)"
cat > "$W/origin.git/hooks/pre-receive" <<HOOK
#!/bin/sh
# First invocation only: land B's push while A's push is in flight, so A's ref update is rejected.
if [ -f "$MARK" ]; then
  rm -f "$MARK"
  ( unset GIT_DIR GIT_QUARANTINE_PATH GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PUSH_OPTION_COUNT
    bash "$SCRIPT" push --root "$W/B" ) < /dev/null > "$W/race-b.log" 2>&1
fi
cat > /dev/null
exit 0
HOOK
chmod +x "$W/origin.git/hooks/pre-receive"
put A "$RQ/x.md" "x from A (loser)"
ms A push
rm -f "$W/origin.git/hooks/pre-receive"
{ [ "$RC" -eq 0 ] && grep -q 'rejected (attempt 1/5)' < <(printf '%s' "$OUT") && grep -q 'meta_sync: pushed' "$W/race-b.log" \
  && [ "$(br_show "$RQ/x.md")" = "x from A (loser)" ] && [ "$(br_show "$RQ/y.md")" = "y from B (raced in)" ]; }
check $? "the loser was rejected once, re-fetched, recomputed and landed; both changes on the branch (rc=$RC)"
{ [ -z "$(git --git-dir="$W/origin.git" rev-list --merges "refs/heads/$BR")" ] && [ "$(git --git-dir="$W/origin.git" rev-list --first-parent --count "refs/heads/$BR")" = "$(git --git-dir="$W/origin.git" rev-list --count "refs/heads/$BR")" ]; }
check $? "history is linear (fast-forward only; origin denies non-fast-forward)"
put A "$RQ/c.md" "c parallel A"; put B "$RQ/w.md" "w parallel B"
( bash "$SCRIPT" push --root "$W/A" > "$W/par-a.log" 2>&1; echo $? > "$W/par-a.rc" ) &
( bash "$SCRIPT" push --root "$W/B" > "$W/par-b.log" 2>&1; echo $? > "$W/par-b.rc" ) &
wait
{ [ "$(cat "$W/par-a.rc")" = "0" ] && [ "$(cat "$W/par-b.rc")" = "0" ] && [ "$(br_show "$RQ/c.md")" = "c parallel A" ] && [ "$(br_show "$RQ/w.md")" = "w parallel B" ]; }
check $? "a truly parallel pair of pushes both land (a=$(cat "$W/par-a.rc") b=$(cat "$W/par-b.rc"))"

echo "== 18. status vocabulary always exits 0 =="
synced_pair
ms A status; { [ "$RC" -eq 0 ] && [ "$OUT" = "synced $(br_tip) on $BR" ]; }; check $? "synced (got '$OUT')"
ms B push; ms A status; { [ "$RC" -eq 0 ] && [ "$OUT" = "synced $(br_tip) on $BR" ]; }; check $? "push with nothing to send -> still synced"
ms B push; grep -q 'meta_sync: no_changes' < <(printf '%s' "$OUT"); check $? "push with nothing to send -> meta_sync: no_changes, exit 0 (rc=$RC)"

echo "== 19. static: forbidden forms absent from meta-sync.sh =="
# The ONE exempt token is the push's lease pinned on R (leg 89): it only adds a refusal (the
# commit's parent is R), so it is masked before the grep; any other --force form still matches.
! sed 's#--force-with-lease="refs/heads/\$BRANCH:\$R"#LEASE_ON_R#g' "$SUTB" \
  | grep -nE 'git (checkout|switch|merge)|push .*--force|add -f [^"$]*/( |$)'
check $? "no branch switching, no forced push, no directory add (requirement grep returns nothing; the lease on R is the one masked token)"
grep -qF 'push -q --force-with-lease="refs/heads/$BRANCH:$R" origin "$commit:refs/heads/$BRANCH"' "$SUTB"
check $? "the publish push carries the lease pinned on R (refs/heads/\$BRANCH:\$R), so the mask above exempts exactly that form"

echo "== 22. same-root concurrency: a status racing a push =="
REAL_GIT="$(command -v git)"
# mkshim <dir> <mark> <action-sh> — a `git` shim that runs <action-sh> once, at the FIRST
# `git -C <root> update-index --add ...` (i.e. after the push's read-tree, before its first add).
mkshim() {
  mkdir -p "$1"
  cat > "$1/git" <<SHIM
#!/bin/sh
if [ -f "$2" ] && [ "\$3" = "update-index" ] && [ "\$4" = "--add" ]; then
  rm -f "$2"
  $3
fi
exec "$REAL_GIT" "\$@"
SHIM
  chmod +x "$1/git"
}
synced_pair
names_before="$(br_names | env LC_ALL=C sort)"
touch "$W/race1.mark"
mkshim "$W/shim1" "$W/race1.mark" "env -u GIT_INDEX_FILE PATH='$PATH' bash '$SUT' status --root '$W/A' > '$W/race-status.log' 2>&1"
put A "$RQ/x.md" "x raced"
OUT="$(PATH="$W/shim1:$PATH" bash "$SCRIPT" push --root "$W/A" 2>&1)"; RC=$?
{ [ ! -e "$W/race1.mark" ] && [ -s "$W/race-status.log" ]; }
check $? "the injected same-root status really ran mid-push (log: $(cat "$W/race-status.log" 2>/dev/null))"
{ [ "$RC" -eq 0 ] && [ "$(br_names | env LC_ALL=C sort)" = "$names_before" ] && [ "$(br_show "$RQ/x.md")" = "x raced" ]; }
check $? "push still publishes the full tree with only x.md changed (rc=$RC: $OUT; branch now: $(br_names | tr '\n' ' '))"
ms B pull
{ [ "$RC" -eq 0 ] && [ "$(get B "$RQ/y.md")" = "y v1" ] && [ "$(get B "$RQ/x.md")" = "x raced" ]; }
check $? "the sibling's pull writes x.md and deletes nothing (rc=$RC: $OUT)"
ms A status; [ "$OUT" = "synced $(br_tip) on $BR" ]; check $? "the pusher's own status -> synced (got '$OUT')"
echo "-- an index lost mid-push trips tree_guard --"
synced_pair
tip="$(br_tip)"; base_before="$(base_of A)"
touch "$W/race2.mark"
mkshim "$W/shim2" "$W/race2.mark" 'rm -f "$GIT_INDEX_FILE"'
put A "$RQ/x.md" "x after index loss"
OUT="$(PATH="$W/shim2:$PATH" bash "$SCRIPT" push --root "$W/A" 2>&1)"; RC=$?
{ [ ! -e "$W/race2.mark" ] && [ "$RC" -eq 1 ] && grep -q 'tree_guard' < <(printf '%s' "$OUT") && [ "$(br_tip)" = "$tip" ] && [ "$(base_of A)" = "$base_before" ]; }
check $? "tree_guard: the new tree would delete unplanned paths -> exit 1, branch tip and meta-base unchanged (rc=$RC: $OUT)"

echo "== 23. per-root lock =="
synced_pair
LOCK="$W/A/.git/meta-sync.lock"
sleep 60 & live_pid=$!
mkdir "$LOCK"; printf '%s\n' "$live_pid" > "$LOCK/pid"
put A "$RQ/x.md" "x while locked"
tip="$(br_tip)"; base_before="$(base_of A)"
OUT="$(META_SYNC_LOCK_WAIT_SECS=1 bash "$SCRIPT" push --root "$W/A" 2>&1)"; RC=$?
{ [ "$RC" -eq 1 ] && grep -q 'meta_sync: locked' < <(printf '%s' "$OUT") && [ "$(br_tip)" = "$tip" ] && [ "$(base_of A)" = "$base_before" ] && [ "$(cat "$LOCK/pid" 2>/dev/null)" = "$live_pid" ]; }
check $? "a live holder -> push exits 1 'locked', nothing changed, the holder's lock is not stolen (rc=$RC: $OUT)"
OUT="$(META_SYNC_LOCK_WAIT_SECS=1 bash "$SCRIPT" pull --root "$W/A" 2>&1)"; RC=$?
{ [ "$RC" -eq 1 ] && grep -q 'meta_sync: locked' < <(printf '%s' "$OUT"); }; check $? "a live holder -> pull exits 1 'locked' (rc=$RC)"
ms A status; { [ "$RC" -eq 0 ] && [ "$OUT" = "local_ahead 1" ]; }; check $? "status takes no lock (got '$OUT')"
kill "$live_pid" 2>/dev/null; wait "$live_pid" 2>/dev/null
( exit 0 ) & dead_pid=$!; wait "$dead_pid" 2>/dev/null
printf '%s\n' "$dead_pid" > "$LOCK/pid"
ms A push
{ [ "$RC" -eq 0 ] && grep -q 'reclaimed a stale lock' < <(printf '%s' "$OUT") && [ "$(br_show "$RQ/x.md")" = "x while locked" ] && [ ! -e "$LOCK" ]; }
check $? "a dead holder's lock is reclaimed, the push lands and the lock is released (rc=$RC: $OUT)"
no_leftovers() { [ ! -e "$W/$1/.git/meta-sync.lock" ] && [ ! -e "$W/$1/.git/meta-index" ] && [ ! -e "$W/$1/.git/meta-base-index" ] && [ -z "$(ls "$W/$1/.git" | grep -E '^meta-(base\.tmp|sync\.lock\.stale)')" ]; }
put B "$RQ/c.md" "c from B (conflict)"; put A "$RQ/c.md" "c from A"; ms A push; ms B push
{ [ "$RC" -eq 1 ] && no_leftovers B; }; check $? "after a conflict exit: no lock and no fixed-name scratch left in the gitdir (rc=$RC)"
put B "$RQ/c.md" "c v1"; ms B pull; put B "$RQ/s-mail.md" "mail someone@acme-mail.io"; ms B push
{ [ "$RC" -eq 2 ] && no_leftovers B; }; check $? "after a scrub exit: no lock and no fixed-name scratch left (rc=$RC)"
rm -f "$W/B/$RQ/s-mail.md"
put A "$RQ/w.md" "w same-root parallel"; put B "$RQ/z.md" "z for the same-root pull"; ms B push
( bash "$SUT" push --root "$W/A" > "$W/sr-push.log" 2>&1; echo $? > "$W/sr-push.rc" ) &
( bash "$SUT" pull --root "$W/A" > "$W/sr-pull.log" 2>&1; echo $? > "$W/sr-pull.rc" ) &
wait
{ [ "$(cat "$W/sr-push.rc")" = "0" ] && [ "$(cat "$W/sr-pull.rc")" = "0" ] && [ "$(br_show "$RQ/w.md")" = "w same-root parallel" ] && [ "$(get A "$RQ/z.md")" = "z for the same-root pull" ] && br_has "$RQ/y.md" && no_leftovers A; }
check $? "a same-root push + pull pair both succeed, serialised (push=$(cat "$W/sr-push.rc") pull=$(cat "$W/sr-pull.rc"))"
ms A pull; ms A status; [ "$OUT" = "synced $(br_tip) on $BR" ]; check $? "and the root converges to synced (got '$OUT')"

echo "== 24. untrusted tree paths (mktree '..' entries) =="
synced_pair
OG="$W/origin.git"
# the climb targets a TRACKED .md at the root (a .md, so the pre-fix requirements glob matched it)
printf 'readme\n' > "$W/B/README.md"; git -C "$W/B" add README.md; git -C "$W/B" commit -qm readme
# req1 = requirements + a '..'/'..'/README.md climb + legit.md (commit c1); req2 = without the climb (c2).
og() { git --git-dir="$OG" "$@"; }
tip0="$(br_tip)"
evil="$(printf 'pwned\n' | og hash-object -w --stdin)"
legit="$(printf 'legit\n' | og hash-object -w --stdin)"
t_app="$(printf '100644 blob %s\tREADME.md\n' "$evil" | og mktree)"
t_up="$(printf '040000 tree %s\t..\n' "$t_app" | og mktree)"
req0="$(og rev-parse "$tip0:.supervisor/requirements")"
req1="$({ og ls-tree "$req0"; printf '040000 tree %s\t..\n' "$t_up"; printf '100644 blob %s\tlegit.md\n' "$legit"; } | og mktree)"
req2="$({ og ls-tree "$req0"; printf '100644 blob %s\tlegit.md\n' "$legit"; } | og mktree)"
# swap_req <requirements-tree> — prints a root tree equal to tip0's with requirements replaced.
swap_req() {
  local sup1
  sup1="$({ og ls-tree "$tip0:.supervisor" | awk -F'\t' '$2 != "requirements"'; printf '040000 tree %s\trequirements\n' "$1"; } | og mktree)"
  { og ls-tree "$tip0^{tree}" | awk -F'\t' '$2 != ".supervisor"'; printf '040000 tree %s\t.supervisor\n' "$sup1"; } | og mktree
}
c1="$(printf 'hostile\n' | og commit-tree "$(swap_req "$req1")" -p "$tip0")"
og update-ref "refs/heads/$BR" "$c1"
grep -qF '.supervisor/requirements/../../README.md' < <(og ls-tree -r --name-only "$c1")
check $? "fixture: the branch tip really carries .supervisor/requirements/../../README.md"
ms B pull
{ [ "$RC" -eq 0 ] && [ "$(get B README.md)" = "readme" ] && [ -z "$(porcelain B)" ] && [ "$(get B "$RQ/../legit.md")" = "legit" ] && [ -z "$(ls "$W/B" | grep 'meta-sync')" ]; }
check $? "pull writes nothing outside .supervisor/: tracked README.md intact, the legit file arrives (rc=$RC: $OUT; README.md='$(get B README.md)')"
put B "$RQ/y.md" "y after hostile tip"; tip="$(br_tip)"; ms B push
{ [ "$RC" -ne 0 ] && [ "$(br_tip)" = "$tip" ] && [ "$(get B README.md)" = "readme" ]; }
check $? "push over a hostile tip fails closed, branch unchanged (rc=$RC)"
c2="$(printf 'cleanup\n' | og commit-tree "$(swap_req "$req2")" -p "$c1")"
og update-ref "refs/heads/$BR" "$c2"
ms B pull
{ [ "$RC" -eq 0 ] && [ "$(get B README.md)" = "readme" ] && [ -z "$(porcelain B)" ]; }
check $? "the '..' entry deleted on the branch: B's pull deletes nothing outside .supervisor/ (rc=$RC: $OUT)"
clone G
printf 'readme\n' > "$W/G/README.md"; git -C "$W/G" add README.md; git -C "$W/G" commit -qm readme
ms G pull
{ [ "$RC" -eq 0 ] && [ "$(get G README.md)" = "readme" ] && [ -z "$(porcelain G)" ] && ! grep -q 'conflict' < <(printf '%s' "$OUT"); }
check $? "fresh clone G (history-derived deletion leg): the '..' path in R's history is not managed — no conflict, README.md intact (rc=$RC: $OUT)"

echo "== 25. pull keeps a clone's UNPUSHED ledger lines (union reads L from the working file) =="
synced_pair
LG=".supervisor/postmortem/results.jsonl"
n1='{"repo":"owner/repo","n":1}'; n2='{"repo":"owner/repo","n":2}'
printf '%s\n' '{"repo":"owner/repo","n":5}' >> "$W/B/$LG"
printf '%s\n' '{"repo":"owner/repo","n":3}' >> "$W/A/$LG"; ms A push
ms B pull
want="$(printf '%s\n' "$n1" "$n2" '{"repo":"owner/repo","n":3}' '{"repo":"owner/repo","n":5}')"
{ [ "$RC" -eq 0 ] && [ "$(get B "$LG")" = "$want" ]; }
check $? "B's unpushed n:5 survives the pull of A's n:3 — ledger = R's lines then B's (rc=$RC: $OUT; ledger: $(get B "$LG" | tr '\n' ' '))"
: > "$W/B/.supervisor/postmortem/mode-ref"
[ "$(ls -l "$W/B/$LG" | cut -c1-10)" = "$(ls -l "$W/B/.supervisor/postmortem/mode-ref" | cut -c1-10)" ]
check $? "a pulled file gets the mode a plain redirect would give it (umask), not mktemp's 0600 ($(ls -l "$W/B/$LG" | cut -c1-10))"
rm -f "$W/B/.supervisor/postmortem/mode-ref"
ms B status; [ "$OUT" = "local_ahead 1" ]; check $? "after that pull status says local_ahead 1, never synced (got '$OUT')"
ms B push; { [ "$RC" -eq 0 ] && [ "$(br_show "$LG")" = "$want" ]; }; check $? "B's next push publishes the union (rc=$RC)"
clone H
mkdir -p "$W/H/.supervisor/postmortem"
printf '%s\n' '{"repo":"owner/repo","n":88}' "$n1" > "$W/H/$LG"
ms H pull
want_h="$(br_show "$LG"; printf '%s\n' '{"repo":"owner/repo","n":88}')"
{ [ "$RC" -eq 0 ] && [ "$(get H "$LG")" = "$want_h" ]; }
check $? "fresh no-base clone H: its first pull keeps its own pre-existing n:88 line (rc=$RC: $OUT; ledger: $(get H "$LG" | tr '\n' ' '))"

echo "== 26. symlinks where run history lives fail closed =="
synced_pair
OUTSIDE="$W/outside/reqdir"; mkdir -p "$OUTSIDE"
ln -s "$OUTSIDE" "$W/B/.supervisor/requirements/sub"
put A ".supervisor/requirements/sub/keep.md" "keep"; ms A push
tip="$(br_tip)"; base_before="$(base_of B)"
ms B pull
{ [ "$RC" -eq 1 ] && grep -q 'meta_sync: symlink .supervisor/requirements/sub' < <(printf '%s' "$OUT") && [ -z "$(ls -A "$OUTSIDE")" ] && [ "$(base_of B)" = "$base_before" ] && [ "$(get B "$RQ/x.md")" = "x v1" ]; }
check $? "pull with a symlinked requirements folder -> exit 1 naming it, nothing written outside .supervisor/, meta-base unchanged (rc=$RC: $OUT; outside: $(ls -A "$OUTSIDE" | tr '\n' ' '))"
put B "$RQ/y.md" "y v2 from B"; ms B push
{ [ "$RC" -eq 1 ] && [ "$(br_tip)" = "$tip" ] && [ "$(br_show .supervisor/requirements/sub/keep.md)" = "keep" ] && [ "$(base_of B)" = "$base_before" ]; }
check $? "push with the symlinked folder -> exit 1, branch unchanged (sub/keep.md NOT deleted), meta-base unchanged (rc=$RC: $OUT)"
rm -f "$W/B/.supervisor/requirements/sub"
ln -s "$OUTSIDE/victim.md" "$W/B/$RQ/link.md"
ms B push
{ [ "$RC" -eq 1 ] && grep -q "meta_sync: symlink $RQ/link.md" < <(printf '%s' "$OUT") && [ "$(br_tip)" = "$tip" ]; }
check $? "a symlinked managed FILE -> push exits 1 naming it, branch unchanged (rc=$RC)"
rm -f "$W/B/$RQ/link.md"
mv "$W/B/.supervisor" "$W/B-sup"; ln -s "$W/B-sup" "$W/B/.supervisor"
ms B push
{ [ "$RC" -eq 1 ] && [ "$(br_tip)" = "$tip" ]; }; check $? ".supervisor itself a symlink -> push exits 1, branch unchanged (rc=$RC)"
echo "-- no false refusal: unmanaged symlinks and a symlinked checkout path still sync --"
synced_pair
OUTSIDE="$W/outside/logdir"; mkdir -p "$OUTSIDE"
put A ".supervisor/requirements/sub/keep.md" "keep"; ms A push
mkdir -p "$W/B/.supervisor/logs"; ln -s "$OUTSIDE" "$W/B/.supervisor/logs/elsewhere"
ln -s "$W/B" "$W/B-link"
OUT="$(bash "$SCRIPT" pull --root "$W/B-link" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && [ "$(get B .supervisor/requirements/sub/keep.md)" = "keep" ] && [ -z "$(ls -A "$OUTSIDE")" ]; }
check $? "an unmanaged symlink under .supervisor/logs and a --root reached through a symlink still pull (rc=$RC: $OUT)"
put B "$RQ/y.md" "y via link"
OUT="$(bash "$SCRIPT" push --root "$W/B-link" 2>&1)"; RC=$?
{ [ "$RC" -eq 0 ] && [ "$(br_show "$RQ/y.md")" = "y via link" ]; }; check $? "... and push (rc=$RC: $OUT)"

echo "== 27. stale-lock reclaim under forced interleaving: never two holders =="
REAL_CAT="$(command -v cat)"; REAL_MV="$(command -v mv)"
# lock_race <script> — a dead holder plus three contenders, sequenced by condition (not by sleeps):
# P2 reads the dead pid, and its cat shim then blocks until P1 has reclaimed the lock and ENTERed;
# only then does P2 act on its stale read (the reviewer's interleaving). Any mv of the lock by P2
# then blocks until P3 has ENTERed, so a moved-aside live lock is visible to P3. P1 holds 6s.
# ENTER/LEAVE is logged at the first git call inside the lock (the remote probe). Sets LR_MAX (most
# simultaneous holders), LR_ENTERS, LR_RCS and LR_LOG.
lock_race() {
  local s="$1" d i
  synced_pair
  d="$W/lockrace"; mkdir -p "$d/common" "$d/p2"
  : > "$d/holders.log"
  cat > "$d/common/git" <<SHIM
#!/bin/sh
if [ "\$3" = "ls-remote" ]; then
  echo "ENTER \$MS_WHO" >> "$d/holders.log"; sleep "\$MS_HOLD"; echo "LEAVE \$MS_WHO" >> "$d/holders.log"
fi
exec "$REAL_GIT" "\$@"
SHIM
  cat > "$d/p2/cat" <<SHIM
#!/bin/sh
case "\$1" in
  */meta-sync.lock/pid)
    "$REAL_CAT" "\$@"; rc=\$?; : > "$d/p2.read"; i=0
    while ! grep -qx 'ENTER P1' "$d/holders.log" && [ \$i -lt 300 ]; do sleep 0.1; i=\$((i+1)); done
    exit \$rc ;;
esac
exec "$REAL_CAT" "\$@"
SHIM
  cat > "$d/p2/mv" <<SHIM
#!/bin/sh
case "\$1" in
  */meta-sync.lock)
    "$REAL_MV" "\$@"; rc=\$?; i=0
    while ! grep -qx 'ENTER P3' "$d/holders.log" && [ \$i -lt 100 ]; do sleep 0.1; i=\$((i+1)); done
    exit \$rc ;;
esac
exec "$REAL_MV" "\$@"
SHIM
  chmod +x "$d/common/git" "$d/p2/cat" "$d/p2/mv"
  ( exit 0 ) & local dead=$!; wait "$dead" 2>/dev/null
  mkdir "$W/A/.git/meta-sync.lock"; printf '%s\n' "$dead" > "$W/A/.git/meta-sync.lock/pid"
  ( MS_WHO=P2 MS_HOLD=1 PATH="$d/p2:$d/common:$PATH" bash "$s" pull --root "$W/A" > "$d/p2.out" 2>&1; echo $? > "$d/p2.rc" ) &
  i=0; while [ ! -e "$d/p2.read" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i+1)); done
  ( MS_WHO=P1 MS_HOLD=6 PATH="$d/common:$PATH" bash "$s" pull --root "$W/A" > "$d/p1.out" 2>&1; echo $? > "$d/p1.rc" ) &
  i=0; while ! grep -qx 'ENTER P1' "$d/holders.log" && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i+1)); done
  ( MS_WHO=P3 MS_HOLD=1 PATH="$d/common:$PATH" bash "$s" pull --root "$W/A" > "$d/p3.out" 2>&1; echo $? > "$d/p3.rc" ) &
  wait
  LR_RCS="$(cat "$d/p1.rc" "$d/p2.rc" "$d/p3.rc" | tr '\n' ' ')"
  LR_LOG="$(tr '\n' ' ' < "$d/holders.log")"
  LR_ENTERS="$(grep -c ENTER "$d/holders.log")"
  # the interleaving really happened: P2 read the dead pid, and P1 (not P2) reclaimed it
  LR_SEQ=0; [ -e "$d/p2.read" ] && grep -q 'reclaimed a stale lock' "$d/p1.out" && LR_SEQ=1
  LR_MAX="$(awk '$1 == "ENTER" { n++; if (n > m) m = n } $1 == "LEAVE" { n-- } END { print m + 0 }' "$d/holders.log")"
}
LR_MAX=""; LR_RCS=""; LR_LOG=""; LR_ENTERS=""; LR_SEQ=0
lock_race "$SUT"
[ "$LR_SEQ" = "1" ]; check $? "fixture: P2 held a stale read of the dead pid while P1 reclaimed the lock (forced interleaving happened)"
{ [ "$LR_MAX" = "1" ] && [ "$LR_RCS" = "0 0 0 " ] && [ "$LR_ENTERS" = "3" ] && [ ! -e "$W/A/.git/meta-sync.lock" ]; }
check $? "dead holder + 3 contenders, P2 stalled between reading the dead pid and acting: at most ONE holder at a time, all three pulls succeed, lock released (max=$LR_MAX rcs=$LR_RCS log: $LR_LOG)"

echo "== 28. a directory at a managed path never swallows or deletes the branch file =="
synced_pair
put A "$RQ/dir.md" "branch file"; put A "$RQ/x.md" "x v2 from A"; ms A push
mkdir -p "$W/B/$RQ/dir.md"
tip="$(br_tip)"; base_before="$(base_of B)"
ms B pull
{ [ "$RC" -eq 1 ] && grep -q "meta_sync: not_a_file $RQ/dir.md" < <(printf '%s' "$OUT") && [ -d "$W/B/$RQ/dir.md" ] && [ -z "$(ls -A "$W/B/$RQ/dir.md")" ] \
  && [ "$(get B "$RQ/x.md")" = "x v1" ] && [ "$(base_of B)" = "$base_before" ]; }
check $? "pull with a directory where the branch holds a file -> exit 1 not_a_file, nothing written into it or elsewhere, meta-base unchanged (rc=$RC: $OUT; inside: $(ls -A "$W/B/$RQ/dir.md" | tr '\n' ' '))"
put B "$RQ/y.md" "y v2 from B"; ms B push
{ [ "$RC" -eq 1 ] && [ "$(br_tip)" = "$tip" ] && [ "$(br_show "$RQ/dir.md")" = "branch file" ] && [ "$(base_of B)" = "$base_before" ]; }
check $? "the next push refuses too and the branch file is NOT deleted (rc=$RC: $OUT)"
rmdir "$W/B/$RQ/dir.md"; ms B pull
{ [ "$RC" -eq 0 ] && [ "$(get B "$RQ/dir.md")" = "branch file" ]; }; check $? "with the directory gone the pull lands (rc=$RC: $OUT)"
rm -f "$W/B/$RQ/dir.md"; mkdir -p "$W/B/$RQ/dir.md"
tip="$(br_tip)"; base_before="$(base_of B)"
ms B push
{ [ "$RC" -eq 1 ] && grep -q "meta_sync: not_a_file $RQ/dir.md" < <(printf '%s' "$OUT") && [ "$(br_tip)" = "$tip" ] && [ "$(br_show "$RQ/dir.md")" = "branch file" ] && [ "$(base_of B)" = "$base_before" ]; }
check $? "a synced file replaced by a directory -> push exits 1 not_a_file, the branch file is NOT deleted (rc=$RC: $OUT)"

echo "== 29. enumeration scope: unmanaged churn never blocks; managed roots stay fail-closed =="
if [ "$(id -u)" = "0" ]; then
  echo "  SKIP: chmod-000 legs (running as root, permissions are not enforced)"
else
  synced_pair
  mkdir -p "$W/B/.supervisor/logs/locked" "$W/B/.supervisor/worktrees/wt1/locked"
  chmod 000 "$W/B/.supervisor/logs/locked" "$W/B/.supervisor/worktrees/wt1/locked"
  put A "$RQ/x.md" "x v2 from A"; ms A push
  ms B pull
  { [ "$RC" -eq 0 ] && [ "$(get B "$RQ/x.md")" = "x v2 from A" ]; }
  check $? "an unreadable folder under .supervisor/logs and .supervisor/worktrees does not block a pull (rc=$RC: $OUT)"
  put B "$RQ/y.md" "y v2 from B"; ms B push
  { [ "$RC" -eq 0 ] && [ "$(br_show "$RQ/y.md")" = "y v2 from B" ]; }; check $? "... nor a push (rc=$RC: $OUT)"
  chmod 755 "$W/B/.supervisor/logs/locked" "$W/B/.supervisor/worktrees/wt1/locked"
  mkdir -p "$W/B/$RQ/locked"; chmod 000 "$W/B/$RQ/locked"
  put A "$RQ/x.md" "x v3 from A"; ms A push
  put B "$RQ/y.md" "y v3 from B"
  tip="$(br_tip)"; base_before="$(base_of B)"
  ms B pull; rc_pull=$RC; out_pull="$OUT"
  ms B push
  { [ "$rc_pull" -eq 1 ] && [ "$RC" -eq 1 ] && grep -q 'could not enumerate' < <(printf '%s' "$out_pull") && [ "$(get B "$RQ/x.md")" = "x v2 from A" ] \
    && [ "$(br_tip)" = "$tip" ] && [ "$(base_of B)" = "$base_before" ]; }
  check $? "an unreadable folder INSIDE requirements/ -> pull and push exit 1, nothing written, branch and meta-base unchanged (pull rc=$rc_pull push rc=$RC: $out_pull)"
  chmod 755 "$W/B/$RQ/locked"
  chmod 000 "$W/B/.supervisor/jobs"
  ms B push
  { [ "$RC" -eq 1 ] && [ "$(br_tip)" = "$tip" ] && [ "$(br_show .supervisor/jobs/done/2026-01-01-brief.md)" = "brief" ] && [ "$(base_of B)" = "$base_before" ]; }
  check $? "an unsearchable .supervisor/jobs (on the way to jobs/done) -> push exits 1, the done brief is NOT deleted (rc=$RC: $OUT)"
  chmod 755 "$W/B/.supervisor/jobs"
fi
synced_pair
CHURN="$W/B/.supervisor/worktrees/churn"; CHURN_ON="$W/churn.on"; : > "$CHURN_ON"
( while [ -e "$CHURN_ON" ]; do
    mkdir -p "$CHURN/a/b/c" "$CHURN/d/e/f" "$CHURN/g/h"; : > "$CHURN/a/b/c/f1"; : > "$CHURN/d/e/f/f2"
    rm -rf "$CHURN"
  done ) &
churn_pid=$!
churn_bad=0; churn_rcs=""
for i in 1 2 3 4 5 6; do
  put A "$RQ/x.md" "x churn $i"; ms A push
  ms B pull; churn_rcs="$churn_rcs pull=$RC"; [ "$RC" -eq 0 ] || churn_bad=1
  put B "$RQ/y.md" "y churn $i"; ms B push; churn_rcs="$churn_rcs push=$RC"; [ "$RC" -eq 0 ] || churn_bad=1
done
rm -f "$CHURN_ON"; wait "$churn_pid" 2>/dev/null
{ [ "$churn_bad" -eq 0 ] && [ "$(get B "$RQ/x.md")" = "x churn 6" ] && [ "$(br_show "$RQ/y.md")" = "y churn 6" ]; }
check $? "a folder tree churning under .supervisor/worktrees never blocks a pull or push (rcs:$churn_rcs)"

echo "== 89. a branch deleted between the fetch and the push is never re-created (the push is leased on R) =="
# lease_world — synced pair; B holds one local change, and B's origin is reached through a
# receive-pack wrapper (remote.origin.receivepack) that deletes refs/heads/$BR in origin.git
# BEFORE receive-pack advertises its refs. The deletion therefore lands after the SUT's fetch and
# before its push sees the remote — the window in which a plain refspec push creates the branch
# afresh. (A pre-push hook fires after the advertisement, where receive-pack's own old-value check
# already refuses the update, so it cannot reach this window.) Fetches and ls-remote go through
# upload-pack and are untouched.
lease_world() {
  synced_pair
  put B "$RQ/y.md" "y v2 (pushed into a deleted branch)"
  cp "$W/B/.git/meta-base" "$W/ls-base.before"
  : > "$W/ls-rp.log"
  cat > "$W/ls-rp.sh" <<RP
#!/bin/sh
echo invoked >> "$W/ls-rp.log"
"$REAL_GIT" --git-dir="$W/origin.git" update-ref -d "refs/heads/$BR"
exec "$REAL_GIT" receive-pack "\$@"
RP
  chmod +x "$W/ls-rp.sh"
  git -C "$W/B" config remote.origin.receivepack "$W/ls-rp.sh"
}
# lease_leg — 0 when the push is refused, ends no_remote_branch after its one re-fetch, the branch
# is still ABSENT on origin and B's meta-base is byte-unchanged. Detail in LS_DETAIL.
lease_leg() {
  lease_world
  ms B push
  LS_DETAIL="rc=$RC receive-pack runs=$(wc -l < "$W/ls-rp.log" | tr -d ' ') out=$(printf '%s' "$OUT" | tr '\n' '|')"
  [ -z "$(br_tip)" ] || { LS_DETAIL="$LS_DETAIL; branch RE-CREATED at $(br_tip)"; return 1; }
  cmp -s "$W/ls-base.before" "$W/B/.git/meta-base" || { LS_DETAIL="$LS_DETAIL; meta-base changed"; return 1; }
  [ "$RC" -eq 1 ] && [ -s "$W/ls-rp.log" ] \
    && grep -q 'rejected (attempt 1/' < <(printf '%s\n' "$OUT") \
    && grep -q 'meta_sync: no_remote_branch' < <(printf '%s\n' "$OUT")
}
lease_leg
check $? "a branch deleted after the fetch: the push is refused, the re-fetch ends no_remote_branch, the branch stays absent and meta-base is untouched ($LS_DETAIL)"

echo "== 90. a dead holder under a reclaim-marker chain past the depth bound: 'locked' names the hand fix =="
# deep_lock_world — synced pair; A's gitdir holds meta-sync.lock (dead pid P0) and a chain of five
# reclaim markers, each holding a dead pid (lock.reclaim.P0 -> P1, lock.reclaim.P0.reclaim.P1 ->
# P2, …): one level more than reclaim_lock's depth bound walks, so the lock can never be
# reclaimed and waiting cannot help. A has one change to push.
deep_lock_world() {
  local i p d
  synced_pair
  DL_LOCK="$W/A/.git/meta-sync.lock"; d="$DL_LOCK"
  for i in 0 1 2 3 4 5; do
    ( exit 0 ) & p=$!; wait "$p" 2>/dev/null
    mkdir "$d" && printf '%s\n' "$p" > "$d/pid"
    d="$d.reclaim.$p"
  done
  put A "$RQ/x.md" "x behind a deep marker chain"
  DL_TIP="$(br_tip)"; cp "$W/A/.git/meta-base" "$W/dl-base.before"
  DL_CHAIN="$(cd "$W/A/.git" && find . -path './meta-sync.lock*' | env LC_ALL=C sort | cksum)"
}
DL_HINT_RE='the holder is not running: remove [^ ]*/meta-sync\.lock \(and any [^ ]*/meta-sync\.lock\.reclaim\.\* markers\) by hand'
# deep_lock_leg — 0 when the push exits 1 `locked` carrying the hand-fix hint and nothing changed:
# branch tip, meta-base and the whole lock + marker chain. Detail in DL_DETAIL.
deep_lock_leg() {
  deep_lock_world
  OUT="$(META_SYNC_LOCK_WAIT_SECS=1 bash "$SCRIPT" push --root "$W/A" 2>&1)"; RC=$?
  DL_DETAIL="rc=$RC out=$(printf '%s' "$OUT" | tr '\n' '|')"
  [ "$RC" -eq 1 ] && grep -q 'meta_sync: locked' < <(printf '%s\n' "$OUT") \
    && grep -qE "$DL_HINT_RE" < <(printf '%s\n' "$OUT") \
    && [ "$(br_tip)" = "$DL_TIP" ] && cmp -s "$W/dl-base.before" "$W/A/.git/meta-base" \
    && [ "$(cd "$W/A/.git" && find . -path './meta-sync.lock*' | env LC_ALL=C sort | cksum)" = "$DL_CHAIN" ]
}
deep_lock_leg
check $? "a dead holder behind a 5-deep dead marker chain -> exit 1 'locked … the holder is not running: remove … by hand', nothing changed ($DL_DETAIL)"
# A LIVE holder's message carries no such hint: waiting for it is the right advice.
synced_pair
sleep 60 & dl_live=$!
mkdir "$W/A/.git/meta-sync.lock"; printf '%s\n' "$dl_live" > "$W/A/.git/meta-sync.lock/pid"
put A "$RQ/x.md" "x while a live holder holds the lock"
OUT="$(META_SYNC_LOCK_WAIT_SECS=1 bash "$SCRIPT" push --root "$W/A" 2>&1)"; RC=$?
kill "$dl_live" 2>/dev/null; wait "$dl_live" 2>/dev/null
{ [ "$RC" -eq 1 ] && grep -q 'meta_sync: locked' < <(printf '%s\n' "$OUT") && ! grep -q 'holder is not running' < <(printf '%s\n' "$OUT"); }
check $? "a live holder -> exit 1 'locked' with no hand-fix hint (rc=$RC: $OUT)"

