# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 05d-gate-eval-bypass; fi
echo "== E4. gate-eval condition 4 — each ruleset's detail (enforcement + bypass_actors), the bypass judge, its parks and flags =="
# Section E's harness ($GWD gate copy with the REAL required-checks-rulesets.sh + gate-ruleset-bypass.sh, the gh
# stub's rules/branches and rulesets/<id> routes). Every case starts from reset_live (classic protection
# enforceable, rules [], every ruleset detail `enforcement: active`, `bypass_actors: []`) and changes only
# what it tests. Flags are read from the gate's stderr (gate_in keeps it); stdout stays the one verdict line.
b4() { gate_in "$GWD" "$1"; }
b4_detail() { printf '%s\n' "$2" > "$GH_STUB_DIR/ruleset-detail-$1.json"; }
b4_actor() { printf '{"id":%s,"enforcement":"active","bypass_actors":[%s]}' "$1" "$2"; }
b4_rollup() { printf '{"headRefOid":"%s","baseRefName":"main","statusCheckRollup":%s}\n' "$E_PR_HEAD" "$1" > "$GH_STUB_DIR/pr-view.json"; }
B4_PR='[{"type":"pull_request","ruleset_id":201,"parameters":{"required_approving_review_count":1}}]'
B4_CI='[{"type":"required_status_checks","ruleset_id":202,"parameters":{"required_status_checks":[{"context":"ci"}]}}]'
B4_COPILOT='{"actor_id":1143301,"actor_type":"Integration","bypass_mode":"always"}'
B4_ROLE='{"actor_id":5,"actor_type":"RepositoryRole","bypass_mode":"always"}'
B4_RULES_DOC='"documentation_url":"https://docs.github.com/rest/repos/rules#get-rules-for-a-branch"'
B4_PAID_MSG='Upgrade to GitHub Pro or make this repository public to enable this feature.'
B4_RULES_PAID_403="$(printf '{"message":"%s",%s,"status":"403"}\ngh: %s (HTTP 403)' "$B4_PAID_MSG" "$B4_RULES_DOC" "$B4_PAID_MSG")"
b4_ruleset_only() { touch "$GH_STUB_DIR/protection-404"; printf '%s\n' "$1" > "$GH_STUB_DIR/rulesets.json"; }

# AC1 — classic 404 + one active ruleset requiring 1 approving review ⇒ MERGE once, and the detail read happened
# (exactly once for the ruleset, whatever the number of its rules).
reset_live; b4_ruleset_only '[{"type":"pull_request","ruleset_id":201,"parameters":{"required_approving_review_count":1}},{"type":"deletion","ruleset_id":201}]'
b4 "$(pass_ctx)"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ] && [ -z "$RUN_FLAGS" ] \
   && [ "$(cat "$GH_STUB_DIR/ruleset-detail.log" 2>/dev/null)" = "repos/acme/widgets/rulesets/201" ]; then
  ok "E4 AC1: classic 404 + active ruleset (pull_request, 1 review) ⇒ MERGE once; rulesets/201 read once for its two rules; no flag"
else
  no "E4 AC1 wrong (out='$RUN_OUT' merges=$(merges) flags='$RUN_FLAGS' detail='$(cat "$GH_STUB_DIR/ruleset-detail.log" 2>/dev/null)')"
fi

# AC11 — rules [] + enforceable classic ⇒ MERGE as before, no detail read, no flag.
reset_live
b4 "$(pass_ctx)"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ] && [ -z "$RUN_FLAGS" ] && [ ! -f "$GH_STUB_DIR/ruleset-detail.log" ]; then
  ok "E4 AC11: rules [] + enforceable classic ⇒ MERGE, no ruleset detail read, no flag"
else
  no "E4 AC11 wrong (out='$RUN_OUT' merges=$(merges) flags='$RUN_FLAGS')"
fi

# AC2 — a ruleset-required context `ci` (classic 404): failing / green / absent from the rollup.
reset_live; b4_ruleset_only "$B4_CI"; b4_rollup '[{"name":"ci","conclusion":"FAILURE"}]'
b4 "$(pass_ctx)"; B4_A="$RUN_OUT|$(merges)"
b4_rollup '[{"name":"ci","conclusion":"SUCCESS"}]'
b4 "$(pass_ctx)"; B4_B="$RUN_OUT|$(merges)"
b4_rollup '[]'
b4 "$(pass_ctx)"; B4_C="$RUN_OUT|$(merges)"
if [ "$B4_A" = "PARK: checks_not_green — ci|0" ] && [ "$B4_B" = "MERGE|1" ] && [ "$B4_C" = "PARK: checks_not_green — ci|0" ]; then
  ok "E4 AC2: ruleset-required ci — failure ⇒ checks_not_green — ci; success ⇒ MERGE; absent ⇒ checks_not_green — ci"
else
  no "E4 AC2 wrong (failure='$B4_A' success='$B4_B' absent='$B4_C')"
fi

# AC3 — classic requires a, a ruleset requires b; a green, b missing ⇒ b parks (the union is required).
reset_live
printf '{"required_status_checks":{"contexts":["a"]}}\n' > "$GH_STUB_DIR/protection.json"
printf '%s\n' '[{"type":"required_status_checks","ruleset_id":203,"parameters":{"required_status_checks":[{"context":"b"}]}}]' > "$GH_STUB_DIR/rulesets.json"
b4_rollup '[{"name":"a","conclusion":"SUCCESS"}]'
b4 "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: checks_not_green — b" ] && [ "$(merges)" -eq 0 ]; then
  ok "E4 AC3: classic [a] ∪ ruleset [b], a green and b missing ⇒ PARK: checks_not_green — b"
else
  no "E4 AC3 wrong (out='$RUN_OUT' merges=$(merges))"
fi

# AC4 — a human bypass actor on a relied-on ruleset ⇒ MERGE (one stdout line) + its flag on stderr.
reset_live; b4_ruleset_only "$B4_PR"; b4_detail 201 "$(b4_actor 201 "$B4_ROLE")"
b4 "$(pass_ctx)"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ] && [ "$RUN_FLAGS" = "FLAG: bypass_actor RepositoryRole:5:always" ]; then
  ok "E4 AC4: RepositoryRole:5 always on the relied-on ruleset ⇒ stdout exactly MERGE, stderr 'FLAG: bypass_actor RepositoryRole:5:always', one merge"
else
  no "E4 AC4 wrong (out='$RUN_OUT' merges=$(merges) flags='$RUN_FLAGS')"
fi

# AC6 — the Copilot app on the only enforcing ruleset parks, and --trust-unprotected does not override it.
reset_live; b4_ruleset_only "$B4_PR"; b4_detail 201 "$(b4_actor 201 "$B4_COPILOT")"
b4 "$(pass_ctx)"; B4_A="$RUN_OUT|$(merges)"
b4 "$(pass_ctx | jq '.trust_unprotected=true')"; B4_B="$RUN_OUT|$(merges)"
if [ "$B4_A" = "PARK: protection_bypassable (copilot:always)|0" ] && [ "$B4_B" = "PARK: protection_bypassable (copilot:always)|0" ]; then
  ok "E4 AC6: Copilot (Integration 1143301, always) ⇒ PARK: protection_bypassable (copilot:always), no merge; the same with --trust-unprotected"
else
  no "E4 AC6 wrong (no-trust='$B4_A' trust='$B4_B')"
fi
# ...and the flags still print on a park: a human actor beside the app.
b4_detail 201 "$(b4_actor 201 "$B4_COPILOT,$B4_ROLE")"
b4 "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: protection_bypassable (copilot:always)" ] && [ "$RUN_FLAGS" = "FLAG: bypass_actor RepositoryRole:5:always" ]; then
  ok "E4 AC6: a human actor beside the parking app is still flagged on stderr when the gate parks"
else
  no "E4 AC6 flag-on-park wrong (out='$RUN_OUT' flags='$RUN_FLAGS')"
fi

# AC7 — the bypass judge, one actor per case: non-human outside pull_request mode parks; pull_request mode flags.
reset_live; b4_ruleset_only "$B4_PR"
B4_BAD=""
for B4_P in '{"actor_id":999,"actor_type":"Integration","bypass_mode":"always"}|PARK: protection_bypassable (Integration:999:always)|0|' \
            '{"actor_id":null,"actor_type":"DeployKey","bypass_mode":"always"}|PARK: protection_bypassable (DeployKey:none:always)|0|' \
            '{"actor_id":999,"actor_type":"Integration","bypass_mode":"exempt"}|PARK: protection_bypassable (Integration:999:exempt)|0|' \
            '{"actor_id":7,"actor_type":"Robot","bypass_mode":"always"}|PARK: protection_bypassable (Robot:7:always)|0|' \
            '{"actor_id":999,"actor_type":"Integration","bypass_mode":"sometimes"}|PARK: protection_bypassable (Integration:999:sometimes)|0|' \
            '{"actor_id":999,"actor_type":"Integration","bypass_mode":"pull_request"}|MERGE|1|FLAG: bypass_actor Integration:999:pull_request' \
            '{"actor_id":2,"actor_type":"OrganizationAdmin","bypass_mode":"always"}|MERGE|1|FLAG: bypass_actor OrganizationAdmin:2:always'; do
  B4_ACT="${B4_P%%|*}"; B4_R="${B4_P#*|}"; B4_WANT="${B4_R%%|*}"; B4_R="${B4_R#*|}"; B4_WM="${B4_R%%|*}"; B4_WF="${B4_R#*|}"
  b4_detail 201 "$(b4_actor 201 "$B4_ACT")"
  b4 "$(pass_ctx)"
  if [ "$RUN_OUT" != "$B4_WANT" ] || [ "$(merges)" -ne "$B4_WM" ] || [ "$RUN_FLAGS" != "$B4_WF" ]; then
    B4_BAD="$B4_BAD [$B4_ACT ⇒ out='$RUN_OUT' merges=$(merges) flags='$RUN_FLAGS']"
  fi
done
if [ -z "$B4_BAD" ]; then
  ok "E4 AC7: Integration/DeployKey/unknown type in always, exempt or an unknown mode ⇒ protection_bypassable naming it; pull_request mode or a human type ⇒ MERGE + its flag"
else
  no "E4 AC7 wrong:$B4_BAD"
fi
b4_detail 201 "$(b4_actor 201 '{"actor_id":1,"actor_type":"Integration","bypass_mode":"always"},{"actor_id":2,"actor_type":"DeployKey","bypass_mode":"always"},{"actor_id":3,"actor_type":"Integration","bypass_mode":"exempt"},{"actor_id":4,"actor_type":"Integration","bypass_mode":"always"}')"
b4 "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: protection_bypassable (Integration:1:always; DeployKey:2:always; Integration:3:exempt)" ] && [ "$(merges)" -eq 0 ]; then
  ok "E4 AC7: four parking actors ⇒ the park names the first 3 joined by '; '"
else
  no "E4 AC7 first-3 wrong (out='$RUN_OUT' merges=$(merges))"
fi

# AC8 — classic protection's own bypass: enforce_admins off flags, an app allowance parks, user/team allowances flag.
reset_live
printf '{"required_pull_request_reviews":{"required_approving_review_count":1},"required_status_checks":{"contexts":["ci"]},"enforce_admins":{"enabled":false}}\n' > "$GH_STUB_DIR/protection.json"
b4 "$(pass_ctx)"; B4_A="$RUN_OUT|$(merges)|$RUN_FLAGS"
printf '{"required_pull_request_reviews":{"required_approving_review_count":1,"bypass_pull_request_allowances":{"users":[],"teams":[],"apps":[{"slug":"renovate","id":2740}]}},"required_status_checks":{"contexts":["ci"]},"enforce_admins":{"enabled":true}}\n' > "$GH_STUB_DIR/protection.json"
b4 "$(pass_ctx)"; B4_B="$RUN_OUT|$(merges)"
printf '{"required_pull_request_reviews":{"required_approving_review_count":1,"bypass_pull_request_allowances":{"users":[{"login":"alice"}],"teams":[{"slug":"core"}],"apps":[]}},"required_status_checks":{"contexts":["ci"]},"enforce_admins":{"enabled":true}}\n' > "$GH_STUB_DIR/protection.json"
b4 "$(pass_ctx)"; B4_C="$RUN_OUT|$(merges)|$RUN_FLAGS"
if [ "$B4_A" = "MERGE|1|FLAG: bypass_actor RepositoryAdmin:admins:always" ] && [ "$B4_B" = "PARK: protection_bypassable (App:renovate:always)|0" ] \
   && [ "$B4_C" = "$(printf 'MERGE|1|FLAG: bypass_actor User:alice:pull_request\nFLAG: bypass_actor Team:core:pull_request')" ]; then
  ok "E4 AC8: classic enforce_admins off ⇒ MERGE + RepositoryAdmin flag; app allowance ⇒ protection_bypassable (App:renovate:always); user/team allowances ⇒ MERGE + a flag each"
else
  no "E4 AC8 wrong (admins='$B4_A' app='$B4_B' users-teams='$B4_C')"
fi
# A malformed classic allowance (a list that is not an array of objects, or an allowance that is not an object) is
# never read as empty: it is the classic read's fault and parks protection_unreadable, with or without
# --trust-unprotected, before the rules read. A null list is absent.
B4_BAD=""; rm -f "$GH_STUB_DIR/rulesets.log"
for B4_AL in '{"apps":{"slug":"renovate"}}' '{"apps":"renovate"}' '{"apps":["renovate"]}' '{"users":{"login":"x"}}' \
             '{"teams":[1]}' '"x"' '[]'; do
  printf '{"required_pull_request_reviews":{"required_approving_review_count":1,"bypass_pull_request_allowances":%s},"required_status_checks":{"contexts":["ci"]},"enforce_admins":{"enabled":true}}\n' "$B4_AL" > "$GH_STUB_DIR/protection.json"
  b4 "$(pass_ctx | jq '.trust_unprotected=true')"
  [ "$RUN_OUT" = "PARK: protection_unreadable" ] && [ "$(merges)" -eq 0 ] && [ ! -f "$GH_STUB_DIR/rulesets.log" ] \
    || B4_BAD="$B4_BAD [$B4_AL ⇒ '$RUN_OUT' merges=$(merges) rules read: $([ -f "$GH_STUB_DIR/rulesets.log" ] && echo yes || echo no)]"
  rm -f "$GH_STUB_DIR/rulesets.log"
done
printf '{"required_pull_request_reviews":{"required_approving_review_count":1,"bypass_pull_request_allowances":{"users":null,"teams":[],"apps":null}},"required_status_checks":{"contexts":["ci"]},"enforce_admins":{"enabled":true}}\n' > "$GH_STUB_DIR/protection.json"
b4 "$(pass_ctx)"
[ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ] && [ -z "$RUN_FLAGS" ] || B4_BAD="$B4_BAD [null lists ⇒ '$RUN_OUT' flags='$RUN_FLAGS']"
if [ -z "$B4_BAD" ]; then
  ok "E4 AC8: a malformed classic bypass allowance (an apps object / string / non-object entry, an allowance that is not an object) ⇒ PARK: protection_unreadable before the rules read, no merge; null lists read as absent ⇒ MERGE"
else
  no "E4 AC8 malformed allowance wrong:$B4_BAD"
fi
# A counted required_status_checks rule whose list is malformed (an entry with no string context, a non-array list)
# is never read as fewer checks: PARK: rulesets_unreadable. A rule of a ruleset that is not active is not judged.
reset_live
B4_BAD=""
for B4_L in '[{"context":"ci"},{"integration_id":1}]' '[{"context":"ci"},"e2e"]' '[{"context":""}]' '{"context":"ci"}' 'null'; do
  printf '[{"type":"required_status_checks","ruleset_id":202,"parameters":{"required_status_checks":%s}}]\n' "$B4_L" > "$GH_STUB_DIR/rulesets.json"
  b4 "$(pass_ctx | jq '.trust_unprotected=true')"
  [ "$RUN_OUT" = "PARK: rulesets_unreadable" ] && [ "$(merges)" -eq 0 ] || B4_BAD="$B4_BAD [$B4_L ⇒ '$RUN_OUT' merges=$(merges)]"
done
printf '%s\n' '[{"type":"required_status_checks","ruleset_id":202,"parameters":{"required_status_checks":[{"integration_id":1}]}}]' > "$GH_STUB_DIR/rulesets.json"
b4_detail 202 '{"id":202,"enforcement":"evaluate","bypass_actors":[]}'
b4 "$(pass_ctx)"
[ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ] || B4_BAD="$B4_BAD [evaluate malformed ⇒ '$RUN_OUT']"
rm -f "$GH_STUB_DIR/ruleset-detail-202.json"
# Its ruleset's enforcement unread (a failed or enforcement-less detail read): the malformed list is still judged,
# so it parks rulesets_unreadable rather than dropping to a flag beside enforceable classic protection.
for B4_D in FAIL '{"id":9,"bypass_actors":[]}'; do
  rm -f "$GH_STUB_DIR/ruleset-detail-9.json" "$GH_STUB_DIR/ruleset-detail-9-fail"
  if [ "$B4_D" = FAIL ]; then touch "$GH_STUB_DIR/ruleset-detail-9-fail"; else b4_detail 9 "$B4_D"; fi
  printf '%s\n' '[{"type":"required_status_checks","ruleset_id":9,"parameters":{"required_status_checks":[{"integration_id":1}]}}]' > "$GH_STUB_DIR/rulesets.json"
  b4 "$(pass_ctx | jq '.trust_unprotected=true')"
  [ "$RUN_OUT" = "PARK: rulesets_unreadable" ] && [ "$(merges)" -eq 0 ] || B4_BAD="$B4_BAD [unread $B4_D + malformed ⇒ '$RUN_OUT']"
done
rm -f "$GH_STUB_DIR/ruleset-detail-9.json" "$GH_STUB_DIR/ruleset-detail-9-fail"
if [ -z "$B4_BAD" ]; then
  ok "E4 AC13: a required_status_checks rule with a malformed check list on an active or unread-enforcement ruleset ⇒ PARK: rulesets_unreadable (even with --trust-unprotected); an evaluate ruleset's list is not judged"
else
  no "E4 AC13 malformed check list wrong:$B4_BAD"
fi

# AC9 — a ruleset in evaluate or disabled mode is not counted (classic 404 ⇒ unprotected_branch), and its bypass
# list is not judged: the Copilot app on an evaluate ruleset next to enforceable classic protection still merges.
reset_live; b4_ruleset_only "$B4_PR"
B4_BAD=""
for B4_E in evaluate disabled; do
  b4_detail 201 "{\"id\":201,\"enforcement\":\"$B4_E\",\"bypass_actors\":[]}"
  b4 "$(pass_ctx)"
  [ "$RUN_OUT" = "PARK: unprotected_branch" ] && [ "$(merges)" -eq 0 ] || B4_BAD="$B4_BAD [$B4_E ⇒ '$RUN_OUT']"
done
reset_live; printf '%s\n' "$B4_PR" > "$GH_STUB_DIR/rulesets.json"
b4_detail 201 "{\"id\":201,\"enforcement\":\"evaluate\",\"bypass_actors\":[$B4_COPILOT]}"
b4 "$(pass_ctx)"
[ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ] || B4_BAD="$B4_BAD [evaluate + copilot beside classic ⇒ '$RUN_OUT']"
if [ -z "$B4_BAD" ]; then
  ok "E4 AC9: evaluate / disabled ruleset not counted ⇒ PARK: unprotected_branch; its bypass list is not judged"
else
  no "E4 AC9 wrong:$B4_BAD"
fi

# AC10 — a relied-on ruleset whose detail cannot give its bypass list (no key, a failed read, non-JSON, no
# enforcement) parks ruleset_bypass_unreadable; a ruleset not relied on only flags `unreadable:<id>`.
reset_live; b4_ruleset_only "$B4_PR"
B4_BAD=""
for B4_D in '{"id":201,"enforcement":"active"}' 'FAIL' 'not json {' '{"id":201,"bypass_actors":[]}' '{"id":201,"enforcement":"active","bypass_actors":"x"}'; do
  rm -f "$GH_STUB_DIR/ruleset-detail-201.json" "$GH_STUB_DIR/ruleset-detail-201-fail"
  if [ "$B4_D" = FAIL ]; then touch "$GH_STUB_DIR/ruleset-detail-201-fail"; else b4_detail 201 "$B4_D"; fi
  b4 "$(pass_ctx | jq '.trust_unprotected=true')"
  [ "$RUN_OUT" = "PARK: ruleset_bypass_unreadable" ] && [ "$(merges)" -eq 0 ] && [ -z "$RUN_FLAGS" ] \
    || B4_BAD="$B4_BAD [$B4_D ⇒ '$RUN_OUT' flags='$RUN_FLAGS']"
done
rm -f "$GH_STUB_DIR/ruleset-detail-201.json" "$GH_STUB_DIR/ruleset-detail-201-fail"
if [ -z "$B4_BAD" ]; then
  ok "E4 AC10: relied-on ruleset detail with no bypass_actors / failed read / non-JSON / no enforcement / a non-array list ⇒ PARK: ruleset_bypass_unreadable (even with --trust-unprotected), no unreadable:<id> flag"
else
  no "E4 AC10 relied-on wrong:$B4_BAD"
fi
printf '%s\n' '[{"type":"pull_request","ruleset_id":201,"parameters":{"required_approving_review_count":1}},{"type":"deletion","ruleset_id":205}]' > "$GH_STUB_DIR/rulesets.json"
b4 "$(pass_ctx)"; B4_A="$RUN_OUT|$(merges)|$RUN_FLAGS"
touch "$GH_STUB_DIR/ruleset-detail-205-fail"
b4 "$(pass_ctx)"; B4_B="$RUN_OUT|$(merges)|$RUN_FLAGS"
if [ "$B4_A" = "MERGE|1|" ] && [ "$B4_B" = "MERGE|1|FLAG: bypass_actor unreadable:205" ]; then
  ok "E4 AC10: a ruleset NOT relied on (deletion rule only) with an unreadable detail ⇒ the decision is unchanged (MERGE) + 'FLAG: bypass_actor unreadable:205'"
else
  no "E4 AC10 not-relied-on wrong (readable='$B4_A' unreadable='$B4_B')"
fi

# AC12 — a ctx carrying bypass_actors or ruleset_enforceable is refused before any gh read.
reset_live
B4_SPY="$WD/b4spy"; mkdir -p "$B4_SPY"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s/gh-calls.log"\nexec "%s/gh" "$@"\n' "$WD" "$BIN" > "$B4_SPY/gh"; chmod +x "$B4_SPY/gh"
B4_BAD=""
for B4_K in bypass_actors ruleset_enforceable; do
  rm -f "$WD/gh-calls.log" "$GH_STUB_DIR/merge.log"
  pass_ctx | jq --arg k "$B4_K" '.[$k] = []' > "$WD/ctx.json"
  RUN_OUT="$( e_git_env env PATH="$B4_SPY:$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$GWD/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "$E_ROOT" 2>/dev/null )"
  [ "$RUN_OUT" = "PARK: ctx_carries_gate_owned_key" ] && [ ! -s "$WD/gh-calls.log" ] && [ "$(merges)" -eq 0 ] || B4_BAD="$B4_BAD [$B4_K ⇒ '$RUN_OUT' calls='$(tr '\n' ';' < "$WD/gh-calls.log" 2>/dev/null)']"
done
# the spy is live: the same gate with a clean ctx does reach gh
rm -f "$WD/gh-calls.log"; pass_ctx > "$WD/ctx.json"
e_git_env env PATH="$B4_SPY:$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$GWD/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "$E_ROOT" >/dev/null 2>&1
[ -s "$WD/gh-calls.log" ] || B4_BAD="$B4_BAD [spy control: a clean ctx logged no gh call]"
rm -rf "$B4_SPY" "$WD/gh-calls.log"
if [ -z "$B4_BAD" ]; then
  ok "E4 AC12: ctx bypass_actors / ruleset_enforceable ⇒ PARK: ctx_carries_gate_owned_key before any gh call (spy log empty; a clean ctx does call gh)"
else
  no "E4 AC12 wrong:$B4_BAD"
fi

# AC13 — the rules read failing (other 403, 500, non-JSON, an object, a rule without a numeric ruleset_id) parks
# rulesets_unreadable, and --trust-unprotected changes nothing.
B4_BAD=""
for B4_F in 'err|gh: Resource not accessible by integration (HTTP 403)' 'fail|' 'json|not json [' 'json|{"message":"x"}' \
            'json|[{"type":"pull_request","parameters":{"required_approving_review_count":1}}]' \
            'json|[{"type":"pull_request","ruleset_id":"201","parameters":{"required_approving_review_count":1}}]' \
            'json|[{"type":"pull_request","ruleset_id":2.5,"parameters":{"required_approving_review_count":1}}]'; do
  for B4_T in false true; do
    reset_live; touch "$GH_STUB_DIR/protection-404"
    case "$B4_F" in
      err\|*)  printf '%s\n' "${B4_F#*|}" > "$GH_STUB_DIR/rulesets-error" ;;
      fail\|*) touch "$GH_STUB_DIR/rulesets-fail" ;;
      json\|*) printf '%s\n' "${B4_F#*|}" > "$GH_STUB_DIR/rulesets.json" ;;
    esac
    b4 "$(pass_ctx | jq --argjson t "$B4_T" '.trust_unprotected=$t')"
    [ "$RUN_OUT" = "PARK: rulesets_unreadable" ] && [ "$(merges)" -eq 0 ] || B4_BAD="$B4_BAD [$B4_F trust=$B4_T ⇒ '$RUN_OUT']"
  done
done
if [ -z "$B4_BAD" ]; then
  ok "E4 AC13: rules read — other 403 / 500 / non-JSON / object / rule without a numeric ruleset_id ⇒ PARK: rulesets_unreadable, with or without --trust-unprotected"
else
  no "E4 AC13 wrong:$B4_BAD"
fi

# AC14 — the rules read answering 404 or GitHub's paid-plan 403 means no rulesets: classic 404 ⇒ unprotected_branch,
# MERGE only with --trust-unprotected (the private-Free-repo path).
B4_BAD=""
for B4_F in 'gh: Not Found (HTTP 404)' "$B4_RULES_PAID_403"; do
  reset_live; touch "$GH_STUB_DIR/protection-404"; printf '%s\n' "$B4_F" > "$GH_STUB_DIR/rulesets-error"
  b4 "$(pass_ctx)"; B4_A="$RUN_OUT|$(merges)"
  b4 "$(pass_ctx | jq '.trust_unprotected=true')"; B4_B="$RUN_OUT|$(merges)"
  [ "$B4_A" = "PARK: unprotected_branch|0" ] && [ "$B4_B" = "MERGE|1" ] || B4_BAD="$B4_BAD [${B4_F##*gh: } ⇒ '$B4_A' / trust '$B4_B']"
done
if [ -z "$B4_BAD" ]; then
  ok "E4 AC14: rules 404 / paid-plan 403 + classic 404 ⇒ PARK: unprotected_branch; --trust-unprotected ⇒ MERGE"
else
  no "E4 AC14 wrong:$B4_BAD"
fi

# AC15 — the order inside condition 4: each fixture carries the faults of two adjacent reasons and parks on the earlier.
B4_BAD=""
reset_live; touch "$GH_STUB_DIR/protection-fail" "$GH_STUB_DIR/rulesets-fail"
b4 "$(pass_ctx)"; [ "$RUN_OUT" = "PARK: protection_unreadable" ] || B4_BAD="$B4_BAD [protection_unreadable vs rulesets_unreadable ⇒ '$RUN_OUT']"
# A malformed classic allowance is protection_unreadable too: it beats a failed rules read and a relied-on
# ruleset's failed detail read.
B4_MAL='{"required_pull_request_reviews":{"required_approving_review_count":1,"bypass_pull_request_allowances":{"apps":"x"}},"required_status_checks":{"contexts":["ci"]},"enforce_admins":{"enabled":true}}'
reset_live; printf '%s\n' "$B4_MAL" > "$GH_STUB_DIR/protection.json"; touch "$GH_STUB_DIR/rulesets-fail"
b4 "$(pass_ctx)"; [ "$RUN_OUT" = "PARK: protection_unreadable" ] || B4_BAD="$B4_BAD [malformed allowance vs rulesets_unreadable ⇒ '$RUN_OUT']"
reset_live; printf '%s\n' "$B4_MAL" > "$GH_STUB_DIR/protection.json"; printf '%s\n' "$B4_PR" > "$GH_STUB_DIR/rulesets.json"
touch "$GH_STUB_DIR/ruleset-detail-201-fail"
b4 "$(pass_ctx)"; [ "$RUN_OUT" = "PARK: protection_unreadable" ] || B4_BAD="$B4_BAD [malformed allowance vs ruleset_bypass_unreadable ⇒ '$RUN_OUT']"
reset_live; b4_ruleset_only '[{"type":"pull_request","ruleset_id":201,"parameters":{"required_approving_review_count":1}},{"type":"deletion"}]'
touch "$GH_STUB_DIR/ruleset-detail-201-fail"
b4 "$(pass_ctx)"
{ [ "$RUN_OUT" = "PARK: rulesets_unreadable" ] && [ ! -f "$GH_STUB_DIR/ruleset-detail.log" ]; } || B4_BAD="$B4_BAD [rulesets_unreadable vs ruleset_bypass_unreadable ⇒ '$RUN_OUT', detail read: $([ -f "$GH_STUB_DIR/ruleset-detail.log" ] && echo yes || echo no)]"
reset_live; b4_ruleset_only "$B4_PR"; touch "$GH_STUB_DIR/ruleset-detail-201-fail"
b4 "$(pass_ctx)"; [ "$RUN_OUT" = "PARK: ruleset_bypass_unreadable" ] || B4_BAD="$B4_BAD [ruleset_bypass_unreadable vs unprotected_branch ⇒ '$RUN_OUT']"
reset_live; b4_ruleset_only "$(printf '%s' "$B4_PR" | jq -c '. + [{"type":"required_status_checks","ruleset_id":202,"parameters":{"required_status_checks":[{"context":"ci"}]}}]')"
b4_detail 201 "$(b4_actor 201 "$B4_COPILOT")"; b4_detail 202 '{"id":202,"enforcement":"active"}'
b4 "$(pass_ctx)"; [ "$RUN_OUT" = "PARK: ruleset_bypass_unreadable" ] || B4_BAD="$B4_BAD [ruleset_bypass_unreadable vs protection_bypassable ⇒ '$RUN_OUT']"
# unprotected_branch vs protection_bypassable: a bypass is judged only on protection that enforces, so the two never
# hold at once; the nearest fixture — the Copilot app on a ruleset that does not enforce (evaluate), classic 404 —
# parks unprotected_branch, never protection_bypassable.
reset_live; b4_ruleset_only "$B4_PR"; b4_detail 201 "{\"id\":201,\"enforcement\":\"evaluate\",\"bypass_actors\":[$B4_COPILOT]}"
b4 "$(pass_ctx)"; [ "$RUN_OUT" = "PARK: unprotected_branch" ] || B4_BAD="$B4_BAD [unprotected_branch vs protection_bypassable ⇒ '$RUN_OUT']"
if [ -z "$B4_BAD" ]; then
  ok "E4 AC15: condition 4 parks in order protection_unreadable → rulesets_unreadable → ruleset_bypass_unreadable → unprotected_branch → protection_bypassable"
else
  no "E4 AC15 order wrong:$B4_BAD"
fi

# Module load fails closed: a gate copy without gate-ruleset-bypass.sh parks rulesets_unreadable, even on rules [].
reset_live
B4_NOMOD="$(mktemp -d)"; cp -R "$GWD/." "$B4_NOMOD/"; rm -f "$B4_NOMOD/gate-ruleset-bypass.sh"
gate_in "$B4_NOMOD" "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "PARK: rulesets_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "E4 module load: gate-ruleset-bypass.sh missing beside the gate ⇒ PARK: rulesets_unreadable (fail closed), no merge"
else
  no "E4 module-missing wrong (out='$RUN_OUT' merges=$(merges))"
fi
rm -rf "$B4_NOMOD"
reset_live
