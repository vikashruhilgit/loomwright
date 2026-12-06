# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 06b-gate-profile; fi
echo "== EP. gate-eval reads the repo's automation profile itself (merge never, required_reviews, trust_unprotected) =="
# Every leg runs the gate copy in $GWD (its sibling automation-profile.sh is the REAL reader) with
# HOME=$E_HOME, so the profile lives in the directory `automation-profile.sh path` names under it. The
# PR is acme/widgets#42 (the harness's $PR); its head is $E_PR_HEAD.

E_HOME="$WD/ephome"
EP_DIR="$(HOME="$E_HOME" bash "$HERE/automation-profile.sh" path)"
ep_reset() { rm -rf "$E_HOME"; mkdir -p "$E_HOME"; reset_live; }
ep_set() { HOME="$E_HOME" bash "$HERE/automation-profile.sh" set --repo "$1" --key "$2" --value "$3" --by owner >/dev/null 2>&1; }
ep_raw() { mkdir -p "$EP_DIR"; printf '%s\n' "$1" > "$EP_DIR/automation.json"; }
ep_case() {  # ep_case <expected out> <expected merges> <label>
  if [ "$RUN_OUT" = "$1" ] && [ "$(merges)" -eq "$2" ]; then ok "EP $3"
  else no "EP $3 (out='$RUN_OUT' merges=$(merges), want '$1'/$2)"; fi
}
ep_review() {  # ep_review <login> <state> <commit> <submitted_at> [type] — one review object
  printf '{"user":{"login":"%s","type":"%s"},"state":"%s","commit_id":"%s","submitted_at":"%s"}' "$1" "${5:-User}" "$2" "$3" "$4"
}

# EP1 — no profile file at all: the gate is unchanged (MERGE).
ep_reset; gate "$(pass_ctx)"; ep_case MERGE 1 "no profile file ⇒ defaults (ask/0/false) ⇒ MERGE as before"

# EP2 — merge: never (written by the REAL writer, mixed-case slug normalised) ⇒ park before condition 1.
ep_reset; ep_set Acme/Widgets merge never
gate "$(pass_ctx)"; ep_case "PARK: merge_disabled_by_profile" 0 "merge: never (set as Acme/Widgets) ⇒ PARK: merge_disabled_by_profile, no merge"
[ ! -s "$GH_STUB_DIR/risk-called.log" ] && ok "EP2 merge: never parks before any live read (classify-risk never ran)" || no "EP2 classify-risk ran under merge: never"

# EP3 — the profile is keyed by slug: another repo's `never` does not touch acme/widgets.
ep_reset; ep_set acme/other merge never
gate "$(pass_ctx)"; ep_case MERGE 1 "merge: never on acme/other only ⇒ acme/widgets still MERGEs"

# EP4 — merge: ask and a stored auto both leave the gate to its conditions.
ep_reset; ep_set acme/widgets merge ask; gate "$(pass_ctx)"; ep_case MERGE 1 "merge: ask ⇒ MERGE through the gate (the --merge-parked path)"
ep_reset; ep_raw '{"schema_version":1,"repos":{"acme/widgets":{"merge":"auto"}}}'; gate "$(pass_ctx)"; ep_case MERGE 1 "stored merge: auto ⇒ the gate still decides on its conditions"

# EP5 — every unreadable shape fails CLOSED with profile_unreadable.
for EP_BAD in 'not json' '[]' '{"repos":{}}' '{"schema_version":"1","repos":{}}' '{"schema_version":1,"repos":[]}' \
              '{"schema_version":2,"repos":{}}' '{"schema_version":1,"repos":{"acme/widgets":{"merge":"yes"}}}' \
              '{"schema_version":1,"repos":{"acme/widgets":{"required_reviews":-1}}}' \
              '{"schema_version":1,"repos":{"acme/widgets":{"required_reviews":11}}}' \
              '{"schema_version":1,"repos":{"acme/widgets":{"trust_unprotected":"true"}}}' \
              '{"schema_version":1,"repos":{"acme/widgets":"never"}}' \
              '{"schema_version":1,"repos":{}} {"schema_version":1,"repos":{}}'; do
  ep_reset; ep_raw "$EP_BAD"; gate "$(pass_ctx)"; ep_case "PARK: profile_unreadable" 0 "unreadable profile ($EP_BAD) ⇒ PARK: profile_unreadable"
done
# An unknown key is tolerated (a later version's additive key), never a park.
ep_reset; ep_raw '{"schema_version":1,"repos":{"acme/widgets":{"merge":"ask","after_merge":"continue"}}}'; gate "$(pass_ctx)"
ep_case MERGE 1 "an unknown key in the entry is ignored ⇒ MERGE"
# HOME unset: there is no user scope, so no profile can exist ⇒ the defaults, the gate as before (R11o relies on it).
ep_reset; rm -f "$GH_STUB_DIR/merge.log"; printf '%s' "$(pass_ctx)" > "$WD/ctx.json"
RUN_OUT="$( e_git_env env -u HOME PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" GIT_CEILING_DIRECTORIES="$WD" bash "$GWD/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "$E_ROOT" 2>/dev/null )"
ep_case MERGE 1 "HOME unset ⇒ no profile ⇒ MERGE as before"
# The sibling reader absent ⇒ profile_unreadable (never a default).
EP_NOSIB="$(mktemp -d)"; cp "$GWD/automate-helpers.sh" "$GWD/classify-risk.sh" "$GWD/rules-gate-verdict.sh" "$GWD/resolve-base-branch.sh" "$GWD/required-checks-rulesets.sh" "$GWD/protection-paid-plan.sh" "$EP_NOSIB/"
ep_reset; rm -f "$GH_STUB_DIR/merge.log"
RUN_OUT="$( e_git_env env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$E_HOME" GIT_CEILING_DIRECTORIES="$WD" bash "$EP_NOSIB/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "$E_ROOT" 2>/dev/null )"
ep_case "PARK: profile_unreadable" 0 "sibling automation-profile.sh absent ⇒ PARK: profile_unreadable"
rm -rf "$EP_NOSIB"

# EP6 — required_reviews is gate-owned: a ctx carrying it is refused before anything else.
ep_reset; gate "$(pass_ctx | jq '.required_reviews=0')"; ep_case "PARK: ctx_carries_gate_owned_key" 0 "ctx carrying required_reviews ⇒ PARK: ctx_carries_gate_owned_key"

# EP7 — required_reviews: 2.
H1="$E_PR_HEAD"; HOLD="0000000000000000000000000000000000000001"
ep_reset; ep_set acme/widgets required_reviews 2
printf '[%s]\n' "$(ep_review alice APPROVED "$H1" 2026-12-01T00:00:00Z)" > "$GH_STUB_DIR/reviews.json"
gate "$(pass_ctx)"; ep_case "PARK: required_reviews_unmet 1/2" 0 "required_reviews 2, one approval ⇒ PARK: required_reviews_unmet 1/2"
grep -q 'pulls/42/reviews' "$GH_STUB_DIR/reviews.log" 2>/dev/null && ok "EP7 the gate read the PR's reviews itself" || no "EP7 the reviews endpoint was never read"
printf '[%s,%s]\n' "$(ep_review alice APPROVED "$H1" 2026-12-01T00:00:00Z)" "$(ep_review bob APPROVED "$H1" 2026-12-01T00:01:00Z)" > "$GH_STUB_DIR/reviews.json"
gate "$(pass_ctx)"; ep_case MERGE 1 "required_reviews 2, two distinct non-author approvals at the head ⇒ MERGE"
# paginated output (gh --paginate prints one array per page) is read whole
printf '[%s]\n[%s]\n' "$(ep_review alice APPROVED "$H1" 2026-12-01T00:00:00Z)" "$(ep_review bob APPROVED "$H1" 2026-12-01T00:01:00Z)" > "$GH_STUB_DIR/reviews.json"
gate "$(pass_ctx)"; ep_case MERGE 1 "required_reviews 2 across two pages ⇒ MERGE"
# an approver whose LATEST review requests changes does not count
printf '[%s,%s,%s]\n' "$(ep_review alice APPROVED "$H1" 2026-12-01T00:00:00Z)" "$(ep_review bob APPROVED "$H1" 2026-12-01T00:01:00Z)" "$(ep_review bob CHANGES_REQUESTED "$H1" 2026-12-01T00:02:00Z)" > "$GH_STUB_DIR/reviews.json"
gate "$(pass_ctx)"; ep_case "PARK: required_reviews_unmet 1/2" 0 "an approver whose latest review is CHANGES_REQUESTED is not counted"
# a later COMMENTED review does not cancel an approval
printf '[%s,%s,%s]\n' "$(ep_review alice APPROVED "$H1" 2026-12-01T00:00:00Z)" "$(ep_review bob APPROVED "$H1" 2026-12-01T00:01:00Z)" "$(ep_review bob COMMENTED "$H1" 2026-12-01T00:02:00Z)" > "$GH_STUB_DIR/reviews.json"
gate "$(pass_ctx)"; ep_case MERGE 1 "a later COMMENTED review keeps the approval ⇒ MERGE"
# an approval on an older commit, the author's own and a bot's do not count
printf '[%s,%s,%s,%s]\n' "$(ep_review alice APPROVED "$H1" 2026-12-01T00:00:00Z)" "$(ep_review bob APPROVED "$HOLD" 2026-12-01T00:01:00Z)" \
  "$(ep_review author APPROVED "$H1" 2026-12-01T00:02:00Z)" "$(ep_review 'claude[bot]' APPROVED "$H1" 2026-12-01T00:03:00Z Bot)" > "$GH_STUB_DIR/reviews.json"
gate "$(pass_ctx)"; ep_case "PARK: required_reviews_unmet 1/2" 0 "a stale-commit approval, the author's own and a Bot's are not counted"
# unreadable reads fail CLOSED
touch "$GH_STUB_DIR/reviews-fail"; gate "$(pass_ctx)"; ep_case "PARK: reviews_unreadable" 0 "reviews read fails ⇒ PARK: reviews_unreadable"
rm -f "$GH_STUB_DIR/reviews-fail"; touch "$GH_STUB_DIR/pull-fail"; gate "$(pass_ctx)"; ep_case "PARK: reviews_unreadable" 0 "PR author unreadable ⇒ PARK: reviews_unreadable"
rm -f "$GH_STUB_DIR/pull-fail"; echo '{"message":"oops"}' > "$GH_STUB_DIR/reviews.json"; gate "$(pass_ctx)"; ep_case "PARK: reviews_unreadable" 0 "a review list that is not an array ⇒ PARK: reviews_unreadable"
# required_reviews 0 reads nothing
ep_reset; ep_set acme/widgets required_reviews 0; touch "$GH_STUB_DIR/reviews-fail"; gate "$(pass_ctx)"
ep_case MERGE 1 "required_reviews 0 ⇒ no review read at all (a failing endpoint is never touched) ⇒ MERGE"

# EP8 — trust_unprotected from the profile covers condition 4, and ONLY condition 4.
ep_reset; touch "$GH_STUB_DIR/protection-404"; gate "$(pass_ctx)"
ep_case "PARK: unprotected_branch" 0 "404 protection, no flag, no profile ⇒ PARK: unprotected_branch"
ep_reset; ep_set acme/widgets trust_unprotected true; touch "$GH_STUB_DIR/protection-404"; gate "$(pass_ctx)"
ep_case MERGE 1 "404 protection + profile trust_unprotected: true ⇒ MERGE (condition 4 covered)"
ep_reset; ep_set acme/widgets trust_unprotected true; touch "$GH_STUB_DIR/protection-404"
printf '{"high_risk": true, "reasons": ["hooks.json"], "source": "classify-risk.sh"}\n' > "$GH_STUB_DIR/risk.json"; gate "$(pass_ctx)"
ep_case "PARK: high_risk_diff (hooks.json)" 0 "profile trust_unprotected: true never overrides condition 6 (high-risk still parks)"
ep_reset; ep_set acme/widgets trust_unprotected false; touch "$GH_STUB_DIR/protection-404"; gate "$(pass_ctx | jq '.trust_unprotected=true')"
ep_case MERGE 1 "profile trust_unprotected: false does not remove the --trust-unprotected flag's effect"

# EP9 — mutants, each gated (non-empty, differs, parses, the target line removed), plus the un-mutated control.
ep_mutant() {  # ep_mutant <sed expr> <grep that must be gone> <label> <setup fn> <want-out> — runs the mutant gate
  local m; m="$(mktemp -d)"
  sed "$1" "$GWD/automate-helpers.sh" > "$m/automate-helpers.sh"
  cp "$GWD/classify-risk.sh" "$GWD/rules-gate-verdict.sh" "$GWD/resolve-base-branch.sh" "$GWD/required-checks-rulesets.sh" "$GWD/protection-paid-plan.sh" "$GWD/automation-profile.sh" "$m/"
  if [ -s "$m/automate-helpers.sh" ] && ! cmp -s "$GWD/automate-helpers.sh" "$m/automate-helpers.sh" && bash -n "$m/automate-helpers.sh" 2>/dev/null \
     && ! grep -q "$2" "$m/automate-helpers.sh"; then
    ep_reset; "$4"; rm -f "$GH_STUB_DIR/merge.log"; printf '%s' "$(pass_ctx)" > "$WD/ctx.json"
    RUN_OUT="$( e_git_env env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$E_HOME" GIT_CEILING_DIRECTORIES="$WD" bash "$m/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "$E_ROOT" 2>/dev/null )"
    if [ "$RUN_OUT" = "$5" ]; then ok "EP9 mutant ($3) ⇒ '$5': the leg above depends on that line"
    else no "EP9 mutant ($3) did not discriminate (out='$RUN_OUT', want '$5')"; fi
  else no "EP9 mutant ($3) not gated (empty, identical, unparseable or the line survived)"; fi
  rm -rf "$m"
}
ep_never() { ep_set acme/widgets merge never; }
ep_two() { ep_set acme/widgets required_reviews 2; printf '[%s]\n' "$(ep_review alice APPROVED "$E_PR_HEAD" 2026-12-01T00:00:00Z)" > "$GH_STUB_DIR/reviews.json"; }
ep_trust() { ep_set acme/widgets trust_unprotected true; touch "$GH_STUB_DIR/protection-404"; }
ep_mutant 's/echo "PARK: merge_disabled_by_profile"; return 0/:/' 'echo "PARK: merge_disabled_by_profile"' "never-park deleted" ep_never MERGE
ep_mutant 's/if \[ "\$rq_have" -lt "\$prof_reviews" \]; then/if false; then/' 'rq_have" -lt' "required-reviews compare disabled" ep_two MERGE
ep_mutant '/\[ "\$prof_trust" = "true" \] && trust="true"/d' 'prof_trust" = "true" ] && trust' "profile trust dropped" ep_trust "PARK: unprotected_branch"
# control: the un-mutated gate on the same three setups
for EP_CTRL in "ep_never:PARK: merge_disabled_by_profile" "ep_two:PARK: required_reviews_unmet 1/2" "ep_trust:MERGE"; do
  ep_reset; "${EP_CTRL%%:*}"; gate "$(pass_ctx)"
  [ "$RUN_OUT" = "${EP_CTRL#*:}" ] && ok "EP9 control ${EP_CTRL%%:*} ⇒ '${EP_CTRL#*:}' on the real gate" || no "EP9 control ${EP_CTRL%%:*} out='$RUN_OUT'"
done
E_HOME=""; reset_live
