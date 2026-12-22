# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 05-gate-eval; fi
# --- ctx-owned-key REFUSAL (AC2, the single most important new behavior) ---
# A ctx that tries to hand the gate a pre-computed verdict for ANY now-gate-owned
# key is refused BEFORE anything else runs, regardless of the value it carries.
for K in high_risk risk_reasons head_sha base review_decision \
         unresolved_human_thread protection_enforceable checks_green rubric_satisfied; do
  gate "$(pass_ctx | jq --arg k "$K" '.[$k]=false')"
  if [ "$RUN_OUT" = "PARK: ctx_carries_gate_owned_key" ] && [ "$(merges)" -eq 0 ]; then
    ok "gate refuses gate-owned ctx key '$K' ⇒ PARK: ctx_carries_gate_owned_key, no merge"
  else
    no "gate did NOT refuse gate-owned ctx key '$K' (out='$RUN_OUT' merges=$(merges))"
  fi
done

# --- Condition 1 / 1b (unchanged ctx reads) ---
gate "$(pass_ctx | jq '.drain_result="ESCALATED"')"
if [ "$RUN_OUT" = "PARK: drain_not_ready" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: drain ESCALATED ⇒ PARK, no merge"
else
  no "gate drain wrong (out='$RUN_OUT' merges=$(merges))"
fi
# automate-followups/20: the two owned_drain_result values with no REVIEW_HEAL_RESULT behind
# them never reach the gate; if one is ever passed as drain_result, cond 1 parks it.
for DR in superseded_by_merge died; do
  gate "$(pass_ctx | jq --arg d "$DR" '.drain_result=$d')"
  if [ "$RUN_OUT" = "PARK: drain_not_ready" ] && [ "$(merges)" -eq 0 ]; then
    ok "gate fail-closed: drain_result $DR ⇒ PARK: drain_not_ready, no merge"
  else
    no "gate drain_result $DR not parked (out='$RUN_OUT' merges=$(merges))"
  fi
done
gate "$(pass_ctx | jq '.termination_reason="sub_floor_converged"')"
if [ "$RUN_OUT" = "PARK: sub_floor_not_merge_eligible" ] && [ "$(merges)" -eq 0 ]; then
  ok "AC9 fail-closed: sub_floor_converged READY ⇒ PARK, no merge"
else
  no "AC9 sub_floor_converged wrong (out='$RUN_OUT' merges=$(merges))"
fi
gate "$(pass_ctx | jq 'del(.termination_reason)')"
if [ "$RUN_OUT" = "PARK: sub_floor_not_merge_eligible" ] && [ "$(merges)" -eq 0 ]; then
  ok "AC9 fail-closed: MISSING termination_reason ⇒ PARK (no fail-open)"
else
  no "AC9 missing-termination_reason FAILED OPEN (out='$RUN_OUT' merges=$(merges))"
fi

# --- Condition 1c (ci-trust-probe-01) — `ci_untrusted` is NEVER merge-eligible.
# Two cases, both must PARK (brief AC): the well-formed shape a real drain
# actually emits (drain_result ESCALATED, since an untrusted_infra required
# check still blocks READY) AND, as a defense-in-depth mutation control, a
# deliberately-malformed drain_result READY + termination_reason ci_untrusted
# combination — proving even a hypothetically-corrupted ctx can't merge on
# this reason. ---
gate "$(pass_ctx | jq '.drain_result="ESCALATED" | .termination_reason="ci_untrusted"')"
if [ "$RUN_OUT" = "PARK: drain_not_ready" ] && [ "$(merges)" -eq 0 ]; then
  ok "ci-trust-probe-01: well-formed ci_untrusted (ESCALATED) ⇒ PARK: drain_not_ready, no merge"
else
  no "ci-trust-probe-01 well-formed ci_untrusted wrong (out='$RUN_OUT' merges=$(merges))"
fi
gate "$(pass_ctx | jq '.termination_reason="ci_untrusted"')"   # drain_result stays "READY" from pass_ctx — the mutation
if [ "$RUN_OUT" = "PARK: ci_untrusted_not_merge_eligible" ] && [ "$(merges)" -eq 0 ]; then
  ok "ci-trust-probe-01: mutation control — corrupted READY+ci_untrusted ctx still ⇒ PARK, no merge"
else
  no "ci-trust-probe-01 mutation-control ci_untrusted FAILED OPEN (out='$RUN_OUT' merges=$(merges))"
fi

# --- Condition 1 cross-check (NEW) — the drain's self-report must match the
# REVIEW_HEAL_RESULT artifact it actually wrote. ---
gate "$(pass_ctx | jq '.review_heal_result_path="/no/such/file"')"
if [ "$RUN_OUT" = "PARK: review_heal_result_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: unreadable review_heal_result_path ⇒ PARK, no merge"
else
  no "gate review_heal_result unreadable wrong (out='$RUN_OUT' merges=$(merges))"
fi
gate "$(pass_ctx | jq --arg p "$RHR_ESCALATED" '.review_heal_result_path=$p')"
if [ "$RUN_OUT" = "PARK: drain_result_mismatch" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: ctx drain_result disagrees with the REVIEW_HEAL_RESULT artifact ⇒ PARK, no merge (the drain's self-report is corroborated, never trusted blind)"
else
  no "gate drain_result_mismatch wrong (out='$RUN_OUT' merges=$(merges))"
fi

# --- Condition 2 — self-resolved via live `gh pr view` (headRefOid/baseRefName) ---
J_MOVE_SHA='{"headRefOid":"def456","baseRefName":"main","statusCheckRollup":[{"name":"ci","conclusion":"SUCCESS"}]}'
printf '%s\n' "$J_MOVE_SHA" > "$GH_STUB_DIR/pr-view.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: head_sha_moved" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: live headRefOid != ctx ready_sha ⇒ PARK: head_sha_moved, no merge (never caller-asserted)"
else
  no "gate moved-sha wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# A PR into a feature branch (`develop`) on a repo whose base resolves to `main` (the harness's
# origin/HEAD) is not the resolved base ⇒ base_branch_mismatch, in condition 2.
printf '{"headRefOid":"%s","baseRefName":"develop","statusCheckRollup":[{"name":"ci","conclusion":"SUCCESS"}]}\n' "$E_PR_HEAD" > "$GH_STUB_DIR/pr-view.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: base_branch_mismatch" ] && [ "$(merges)" -eq 0 ] && [ ! -f "$GH_STUB_DIR/risk-called.log" ]; then
  ok "gate fail-closed: PR into 'develop' on a repo resolving 'main' ⇒ PARK: base_branch_mismatch, classify-risk.sh never called, no merge"
else
  no "gate feature-branch base wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

touch "$GH_STUB_DIR/pr-view-fail"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: head_sha_moved" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: gh pr view (headRefOid read) fails entirely ⇒ PARK: head_sha_moved, no merge"
else
  no "gate pr-view-fail wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# An absent / null / "" ready_sha with the live head UNCHANGED is its own reason, ready_sha_missing —
# never head_sha_moved (no head moved; the drain never made the claim). `""` is the driver's own
# missing-value shape, the one `J`'s `// "__MISSING__"` default leaves as "".
for RS in absent null empty; do
  case "$RS" in
    absent) RS_CTX="$(pass_ctx | jq 'del(.ready_sha)')" ;;
    null)   RS_CTX="$(pass_ctx | jq '.ready_sha=null')" ;;
    empty)  RS_CTX="$(pass_ctx | jq '.ready_sha=""')" ;;
  esac
  gate "$RS_CTX"
  if [ "$RUN_OUT" = "PARK: ready_sha_missing" ] && [ "$(merges)" -eq 0 ]; then
    ok "gate fail-closed: $RS ready_sha, live head unchanged ⇒ PARK: ready_sha_missing (never head_sha_moved), no merge"
  else
    no "gate $RS ready_sha wrong — expected PARK: ready_sha_missing (out='$RUN_OUT' merges=$(merges))"
  fi
done
# … and a present ready_sha that differs from the unchanged live head still parks head_sha_moved
gate "$(pass_ctx | jq --arg s "$E_TIP" '.ready_sha=$s')"
if [ -n "$E_TIP" ] && [ "$E_TIP" != "$E_PR_HEAD" ] && [ "$RUN_OUT" = "PARK: head_sha_moved" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: a present ready_sha ≠ the live head still ⇒ PARK: head_sha_moved, no merge"
else
  no "gate ready_sha mismatch wrong — expected PARK: head_sha_moved (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# --- Condition 3 — self-resolved via a SEPARATE `gh pr view --json reviewDecision` ---
printf '{"reviewDecision":"CHANGES_REQUESTED"}\n' > "$GH_STUB_DIR/pr-view-rd.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: review_decision_blocking" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: live reviewDecision CHANGES_REQUESTED ⇒ PARK, no merge"
else
  no "gate changes-requested wrong (out='$RUN_OUT' merges=$(merges))"
fi
printf '{"reviewDecision":"REVIEW_REQUIRED"}\n' > "$GH_STUB_DIR/pr-view-rd.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: review_decision_blocking" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: live reviewDecision REVIEW_REQUIRED ⇒ PARK, no merge"
else
  no "gate review-required wrong (out='$RUN_OUT' merges=$(merges))"
fi
touch "$GH_STUB_DIR/pr-view-rd-fail"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: review_decision_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: gh pr view (reviewDecision read) fails ⇒ PARK: review_decision_unreadable (independently reachable — not masked by cond 2), no merge"
else
  no "gate review-decision-unreadable wrong (out='$RUN_OUT' merges=$(merges))"
fi
rm -f "$GH_STUB_DIR/pr-view-rd-fail"
# A read that succeeds but carries no reviewDecision key is not a decision ⇒ unreadable.
printf '{}\n' > "$GH_STUB_DIR/pr-view-rd.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: review_decision_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: reviewDecision key absent ⇒ PARK: review_decision_unreadable, no merge"
else
  no "gate review-decision-key-absent wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# gh's REAL output for a reviews-not-required branch: `gh pr view --json
# reviewDecision` prints `""` where GraphQL returns null (gh 2.102.0, issue
# #829). It must read as "none" and defer to cond 4 — the stub below used to
# feed only `null`, a shape gh never prints, so the gate parked on every such repo.
printf '{"reviewDecision":""}\n' > "$GH_STUB_DIR/pr-view-rd.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: empty-string reviewDecision (gh's real reviews-not-required output) + enforceable protection ⇒ MERGE (cond 4 reachable)"
else
  no "gate empty-rd+protected wrong (out='$RUN_OUT' merges=$(merges))"
fi
printf '{"required_pull_request_reviews":{"required_approving_review_count":0},"required_status_checks":{"contexts":[]}}\n' > "$GH_STUB_DIR/protection.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: unprotected_branch" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: empty-string reviewDecision + unprotected + no trust ⇒ PARK at cond 4, not cond 3"
else
  no "gate empty-rd+unprotected-no-trust wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# "none" reviewDecision (reviews-not-required — a successfully-read null) defers
# to cond 4 rather than parking here (the checks-only / --trust-unprotected
# reachability fix).
printf '{"reviewDecision":null}\n' > "$GH_STUB_DIR/pr-view-rd.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: null (successfully-read) reviewDecision + enforceable checks-only protection ⇒ MERGE (cond 4 reachable)"
else
  no "gate none+protected wrong (out='$RUN_OUT' merges=$(merges))"
fi
printf '{"required_pull_request_reviews":{"required_approving_review_count":0},"required_status_checks":{"contexts":[]}}\n' > "$GH_STUB_DIR/protection.json"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: null reviewDecision + unprotected + --trust-unprotected ⇒ MERGE (escape hatch reachable)"
else
  no "gate none+trust wrong (out='$RUN_OUT' merges=$(merges))"
fi
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: unprotected_branch" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: null reviewDecision + unprotected + no trust ⇒ PARK"
else
  no "gate none+unprotected-no-trust wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# unresolved human/untrusted-actor thread (GraphQL, self-computed).
printf '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[{"isResolved":false,"comments":{"nodes":[{"author":{"login":"someone","__typename":"User"}}]}}]}}}}}\n' > "$GH_STUB_DIR/graphql.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: unresolved_human_thread" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: unresolved thread whose actor is NOT in the trusted-actor set ⇒ PARK, no merge"
else
  no "gate human-thread wrong (out='$RUN_OUT' merges=$(merges))"
fi
# ...but an exact-listed trusted actor's unresolved thread does NOT block.
mkdir -p "$WD/trustedhome/.claude/loomwright"
printf '["someone"]\n' > "$WD/trustedhome/.claude/loomwright/trusted-actors.json"
rm -f "$GH_STUB_DIR/merge.log"
printf '%s' "$(pass_ctx)" > "$WD/ctx.json"
RUN_OUT="$( env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/trustedhome" bash "$GWD/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "${E_GATE_ROOT:-$E_ROOT}" 2>/dev/null )"; RUN_RC=$?
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: unresolved thread whose actor IS exact-listed in the trusted-actor set ⇒ NOT blocking (MERGE)"
else
  no "gate trusted-actor wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
# hasNextPage truncation (>100 threads) fails CLOSED even with zero visible nodes.
printf '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":true},"nodes":[]}}}}}\n' > "$GH_STUB_DIR/graphql.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: unresolved_human_thread" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: reviewThreads hasNextPage=true (truncated >100) ⇒ PARK, no merge"
else
  no "gate truncated-threads wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
touch "$GH_STUB_DIR/graphql-fail"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: unresolved_human_thread" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: GraphQL review-threads read errors ⇒ PARK, no merge"
else
  no "gate graphql-fail wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# --- Condition 4 — self-resolved via `gh api repos/.../branches/main/protection` ---
printf '{"required_pull_request_reviews":{"required_approving_review_count":0},"required_status_checks":{"contexts":[]}}\n' > "$GH_STUB_DIR/protection.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: unprotected_branch" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: toothless (no reviews, no checks) protection ⇒ PARK: unprotected_branch, no merge"
else
  no "gate unprotected wrong (out='$RUN_OUT' merges=$(merges))"
fi
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: --trust-unprotected overrides only the protection condition (MERGE)"
else
  no "trust-unprotected override wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
touch "$GH_STUB_DIR/protection-404"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: unprotected_branch" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: branches/main/protection 404 ⇒ unprotected (false), no trust ⇒ PARK, no merge"
else
  no "gate protection-404 wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
touch "$GH_STUB_DIR/protection-fail"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "PARK: protection_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: a NON-404 protection read error ⇒ PARK: protection_unreadable, NEVER treated as either protected or unprotected (not even with --trust-unprotected)"
else
  no "gate protection-unreadable wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# --- Condition 4/5 — rulesets (issue #874). Classic protection and repository rulesets are separate
# GitHub stores: a ruleset-only base answers the classic endpoint 404, so the gate also reads
# rules/branches/<base>. A ruleset requiring a check or an approving review is enforceable, its
# checks join cond 5's list (unioned with classic), and an unreadable ruleset read parks. ---
RS_CI='[{"type":"deletion","ruleset_id":101},{"type":"required_status_checks","ruleset_id":101,"parameters":{"strict_required_status_checks_policy":true,"required_status_checks":[{"context":"ci","integration_id":15368}]}}]'
RS_E2E='[{"type":"required_status_checks","ruleset_id":102,"parameters":{"required_status_checks":[{"context":"e2e"}]}}]'
RS_REVIEW='[{"type":"pull_request","ruleset_id":103,"parameters":{"required_approving_review_count":1,"dismiss_stale_reviews_on_push":false}}]'
RS_TOOTHLESS='[{"type":"deletion","ruleset_id":104},{"type":"non_fast_forward","ruleset_id":104}]'
touch "$GH_STUB_DIR/protection-404"; printf '%s\n' "$RS_CI" > "$GH_STUB_DIR/rulesets.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ] && grep -q '/rules/branches/main?per_page=100' "$GH_STUB_DIR/rulesets.log" 2>/dev/null; then
  ok "gate: classic 404 + ruleset requiring a green check ⇒ enforceable, MERGE (rules/branches/<live base> read)"
else
  no "gate ruleset-only protection wrong (out='$RUN_OUT' merges=$(merges) log='$(cat "$GH_STUB_DIR/rulesets.log" 2>/dev/null)')"
fi
reset_live
touch "$GH_STUB_DIR/protection-404"; printf '%s\n' "$RS_E2E" > "$GH_STUB_DIR/rulesets.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: checks_not_green — e2e" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: a ruleset-required check absent from the rollup ⇒ PARK: checks_not_green — e2e (its list feeds cond 5)"
else
  no "gate ruleset required-check wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
printf '%s\n' "$RS_E2E" > "$GH_STUB_DIR/rulesets.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: checks_not_green — e2e" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: classic [ci] ∪ ruleset [e2e] — e2e missing ⇒ PARK: checks_not_green — e2e (the union is required)"
else
  no "gate classic+ruleset union wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
touch "$GH_STUB_DIR/protection-404"; printf '%s\n' "$RS_REVIEW" > "$GH_STUB_DIR/rulesets.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: classic 404 + ruleset requiring 1 approving review ⇒ enforceable, MERGE"
else
  no "gate ruleset review-only wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
touch "$GH_STUB_DIR/protection-404"; printf '%s\n' "$RS_TOOTHLESS" > "$GH_STUB_DIR/rulesets.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: unprotected_branch" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: classic 404 + a ruleset with no check/review rule ⇒ PARK: unprotected_branch"
else
  no "gate toothless ruleset wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
touch "$GH_STUB_DIR/rulesets-fail"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "PARK: rulesets_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: an unreadable ruleset read ⇒ PARK: rulesets_unreadable, even with --trust-unprotected"
else
  no "gate ruleset-unreadable wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# --- Condition 4 — how a FAILED protection read is classified. GitHub's paid-plan 403 (a private
# repo on GitHub Free cannot have branch protection) reads as not enforceable, so only
# --trust-unprotected lets it merge; a 404 is matched by gh's `(HTTP 404)` status token, never a
# bare `404`; any other error, any other 403 included, parks protection_unreadable even with the
# flag. The stub replays GitHub's verbatim text (body to stdout, `gh:` line to stderr). ---
printf '%s\n' "$E_PAID_403" > "$GH_STUB_DIR/protection-error"
if grep -qF '(HTTP 403)' "$GH_STUB_DIR/protection-error" && grep -qF 'Upgrade to GitHub Pro' "$GH_STUB_DIR/protection-error"; then
  ok "gate cond 4 fixture: the stub replays a 403 carrying GitHub's paid-plan refusal message"
else
  no "gate cond 4 fixture: the paid-plan 403 text lost its status or message — every paid-plan case below is meaningless"
fi
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: paid-plan 403 (private repo on GitHub Free) + --trust-unprotected ⇒ not enforceable, overridden ⇒ MERGE"
else
  no "gate paid-plan-403+trust wrong (out='$RUN_OUT' merges=$(merges))"
fi
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: unprotected_branch" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: paid-plan 403, no trust ⇒ PARK: unprotected_branch, no merge"
else
  no "gate paid-plan-403 no-trust wrong (out='$RUN_OUT' merges=$(merges))"
fi
printf '{"high_risk": true, "reasons": ["path: billing/x.ts matched billing/**"], "source":"classify-risk.sh"}\n' > "$GH_STUB_DIR/risk.json"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "PARK: high_risk_diff (path: billing/x.ts matched billing/**)" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: paid-plan 403 + --trust-unprotected + high-risk diff ⇒ PARK: high_risk_diff (cond 6 has no override), no merge"
else
  no "gate paid-plan-403+trust+high-risk wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
printf 'gh: Resource not accessible by integration (HTTP 403)\n' > "$GH_STUB_DIR/protection-error"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "PARK: protection_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: a 403 WITHOUT the paid-plan message + --trust-unprotected ⇒ PARK: protection_unreadable, no merge"
else
  no "gate non-paid-plan-403 wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
# The paid-plan text only in the JSON body (which gh prints on the SAME line as its `gh:` line)
# does not count: the message is read from gh's own line.
printf '{"message":"%s","status":"403"}\ngh: Resource not accessible by integration (HTTP 403)\n' "$E_PAID_MSG" > "$GH_STUB_DIR/protection-error"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "PARK: protection_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: paid-plan text in the 403 body only, another message on gh's line + --trust-unprotected ⇒ PARK: protection_unreadable, no merge"
else
  no "gate paid-plan-in-body-only 403 wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
printf 'error connecting to api.github.com\n' > "$GH_STUB_DIR/protection-error"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "PARK: protection_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: a protection read error with no (HTTP NNN) status + --trust-unprotected ⇒ PARK: protection_unreadable, no merge"
else
  no "gate no-status-token error wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
printf 'gh: upstream returned 404 to the proxy (HTTP 500)\n' > "$GH_STUB_DIR/protection-error"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "PARK: protection_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: a 500 whose text contains '404' + --trust-unprotected ⇒ PARK: protection_unreadable (404 matched by status, not substring), no merge"
else
  no "gate 500-containing-404 wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
printf '%s\n' "$E_BRANCH_404" > "$GH_STUB_DIR/protection-error"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: genuine 'Branch not protected (HTTP 404)' + --trust-unprotected ⇒ MERGE (no regression)"
else
  no "gate branch-not-protected-404+trust wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# --- Condition 5 — checks (self-resolved from the SAME protection payload's
# required-context list, cross-referenced against statusCheckRollup) + rubric
# (now a FILE READ, never caller-asserted). ---
printf '{"headRefOid":"%s","baseRefName":"main","statusCheckRollup":[{"name":"ci","conclusion":"FAILURE"}]}\n' "$E_PR_HEAD" > "$GH_STUB_DIR/pr-view.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: checks_not_green — ci" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: required check 'ci' not green ⇒ PARK: checks_not_green — ci, no merge"
else
  no "gate checks-not-green wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live
gate "$(pass_ctx | jq --arg p "$SUP_OK" '.supervisor_result_path=$p')"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: rubric_score N==M (parsed from the file itself) ⇒ MERGE"
else
  no "gate rubric-true wrong (out='$RUN_OUT' merges=$(merges))"
fi
gate "$(pass_ctx | jq --arg p "$SUP_BAD" '.supervisor_result_path=$p')"
if [ "$RUN_OUT" = "PARK: rubric_unsatisfied" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: rubric_score 6/7 (parsed from the file) ⇒ PARK: rubric_unsatisfied, no merge"
else
  no "gate rubric-false wrong (out='$RUN_OUT' merges=$(merges))"
fi
gate "$(pass_ctx | jq '.supervisor_result_path="/no/such/supervisor-result.md"')"
if [ "$RUN_OUT" = "PARK: supervisor_result_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: unreadable supervisor_result_path ⇒ PARK: supervisor_result_unreadable, no merge"
else
  no "gate supervisor-result-unreadable wrong (out='$RUN_OUT' merges=$(merges))"
fi
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ]; then
  ok "gate: no rubric_score line in the file ⇒ 'na' (not a blocker) ⇒ MERGE"
else
  no "gate rubric-na wrong (out='$RUN_OUT' merges=$(merges))"
fi

# --- malformed ctx.json ---
gate 'this is not json {'
if [ "$RUN_OUT" = "PARK: ctx_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: malformed ctx.json ⇒ PARK: ctx_unreadable, no merge"
else
  no "gate ctx-unreadable wrong (out='$RUN_OUT' merges=$(merges))"
fi

# --- Condition 6 — the gate ITSELF invokes classify-risk.sh; NO ctx input feeds
# this condition any more (that is exactly what the ctx-owned-key loop above
# already proved is refused). ---
printf '{"high_risk": true, "reasons": ["path: src/auth/x.ts matched *auth*","content: 2 changed line(s) matched *token*","size: changed_lines 512 > 400","path: skills/x/SKILL.md matched skills/"], "source":"classify-risk.sh"}\n' > "$GH_STUB_DIR/risk.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: high_risk_diff (path: src/auth/x.ts matched *auth*; content: 2 changed line(s) matched *token*; size: changed_lines 512 > 400)" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: gate-computed high_risk=true ⇒ PARK: high_risk_diff (first 3 reasons quoted), no merge"
else
  no "gate high-risk-true wrong (out='$RUN_OUT' merges=$(merges))"
fi
printf '{"high_risk": null, "reasons": ["unclassifiable: bad_ref"], "source":"classify-risk.sh"}\n' > "$GH_STUB_DIR/risk.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: high_risk_diff (unclassifiable: bad_ref)" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: gate-computed high_risk=null (unclassifiable) ⇒ PARK, no merge"
else
  no "gate high-risk-null wrong (out='$RUN_OUT' merges=$(merges))"
fi
printf '{"high_risk": "false", "reasons": [], "source":"classify-risk.sh"}\n' > "$GH_STUB_DIR/risk.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: high_risk_diff (no risk_reasons recorded)" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: JSON STRING \"false\" high_risk ⇒ PARK (boolean false only — no type erasure), no merge"
else
  no "gate string-false-high-risk FAILED OPEN (out='$RUN_OUT' merges=$(merges))"
fi
# --trust-unprotected is cond 4 ONLY — it must NOT override cond 6.
printf '{"required_pull_request_reviews":{"required_approving_review_count":0},"required_status_checks":{"contexts":[]}}\n' > "$GH_STUB_DIR/protection.json"
printf '{"high_risk": true, "reasons": ["path: billing/x.ts matched billing/**"], "source":"classify-risk.sh"}\n' > "$GH_STUB_DIR/risk.json"
gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = "PARK: high_risk_diff (path: billing/x.ts matched billing/**)" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: trust_unprotected=true + gate-computed high_risk=true ⇒ PARK (the override is scoped to cond 4), no merge"
else
  no "gate trust-unprotected-vs-high-risk wrong (out='$RUN_OUT' merges=$(merges))"
fi
reset_live

# --- Condition 2 self-resolves the BASE through the sibling resolve-base-branch.sh (never a
# hardcoded `main`), once, and condition 6 reuses it as its diff base: the all-green case hands
# classify-risk.sh the remote-tracking `origin/<resolved base>`; an unresolved base, a missing
# resolver, or a resolved base that is not the PR's live baseRefName each PARK in condition 2
# (before condition 3, so before classify-risk.sh runs), with no merge. ---
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(head -n 1 "$GH_STUB_DIR/risk-called.log" 2>/dev/null)" = "origin/main $E_PR_HEAD --root $E_ROOT --owner-policy" ]; then
  ok "gate cond 6: classify-risk.sh gets the RESOLVED remote-tracking base (origin/main from origin/HEAD), not a bare local 'main', and --owner-policy (the owner's risk_paths, R5 amended 2026-12-22)"
else
  no "gate cond 6 base argv wrong (out='$RUN_OUT' argv='$(cat "$GH_STUB_DIR/risk-called.log" 2>/dev/null)')"
fi
reset_live
git -C "$E_ROOT" symbolic-ref --delete refs/remotes/origin/HEAD >/dev/null 2>&1
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: base_branch_unresolved" ] && [ "$(merges)" -eq 0 ] && [ ! -f "$GH_STUB_DIR/risk-called.log" ]; then
  ok "gate fail-closed: no config, no origin/HEAD, gh names nothing ⇒ PARK: base_branch_unresolved, classify-risk.sh never called, no merge (no 'main' guess)"
else
  no "gate base-unresolved wrong (out='$RUN_OUT' merges=$(merges) risk_called=$([ -f "$GH_STUB_DIR/risk-called.log" ] && echo yes || echo no))"
fi
git -C "$E_ROOT" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main >/dev/null 2>&1
reset_live
NORBB="$(mktemp -d)"; cp "$GWD/automate-helpers.sh" "$GWD/classify-risk.sh" "$GWD/rules-gate-verdict.sh" "$GWD/required-checks-rulesets.sh" "$GWD/gate-ruleset-bypass.sh" "$GWD/protection-paid-plan.sh" "$GWD/automate-lanes.sh" "$GWD/checks-rollup.sh" "$NORBB/"
printf '%s' "$(pass_ctx)" > "$WD/ctx.json"; rm -f "$GH_STUB_DIR/merge.log"
RUN_OUT="$( env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$NORBB/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "$E_ROOT" 2>/dev/null )"
if [ "$RUN_OUT" = "PARK: base_branch_unresolved" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: sibling resolve-base-branch.sh missing ⇒ PARK: base_branch_unresolved, no merge"
else
  no "gate missing-resolver wrong (out='$RUN_OUT' merges=$(merges))"
fi
rm -rf "$NORBB"
reset_live
printf '{"base_branch":"development"}\n' > "$E_ROOT/.supervisor/config.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: base_branch_mismatch" ] && [ "$(merges)" -eq 0 ] && [ ! -f "$GH_STUB_DIR/risk-called.log" ]; then
  ok "gate fail-closed: resolved base 'development' ≠ the PR's live baseRefName 'main' ⇒ PARK: base_branch_mismatch, no merge"
else
  no "gate base-mismatch wrong (out='$RUN_OUT' merges=$(merges))"
fi
printf '{"base_branch":"bad..name"}\n' > "$E_ROOT/.supervisor/config.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: base_branch_unresolved" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate fail-closed: an invalid configured base never falls through to origin/HEAD ⇒ PARK: base_branch_unresolved, no merge"
else
  no "gate base-invalid wrong (out='$RUN_OUT' merges=$(merges))"
fi
rm -f "$E_ROOT/.supervisor/config.json"
reset_live

# A repo whose base resolves to `development` (config + the remote-tracking ref present) and a
# PR into `development`: condition 2 holds and the gate MERGEs once, with classify-risk.sh
# handed `origin/development` — the base condition 2 resolved, reused by condition 6.
printf '{"base_branch":"development"}\n' > "$E_ROOT/.supervisor/config.json"
git -C "$E_ROOT" update-ref refs/remotes/origin/development refs/remotes/origin/main >/dev/null 2>&1
printf '{"headRefOid":"%s","baseRefName":"development","statusCheckRollup":[{"name":"ci","conclusion":"SUCCESS"}]}\n' "$E_PR_HEAD" > "$GH_STUB_DIR/pr-view.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "MERGE" ] && [ "$(merges)" -eq 1 ] \
   && [ "$(head -n 1 "$GH_STUB_DIR/risk-called.log" 2>/dev/null)" = "origin/development $E_PR_HEAD --root $E_ROOT --owner-policy" ]; then
  ok "gate cond 2: resolved 'development' + PR into 'development' ⇒ MERGE once, classify-risk.sh gets origin/development (no literal-main check)"
else
  no "gate development-base merge wrong (out='$RUN_OUT' merges=$(merges) argv='$(cat "$GH_STUB_DIR/risk-called.log" 2>/dev/null)')"
fi
reset_live
# The base check lives in condition 2, so it parks BEFORE condition 3 is read: a mismatched
# base with a blocking reviewDecision names the base, never review_decision_blocking.
printf '{"reviewDecision":"CHANGES_REQUESTED"}\n' > "$GH_STUB_DIR/pr-view-rd.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: base_branch_mismatch" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate cond 2 precedence: resolved 'development' ≠ live 'main' + CHANGES_REQUESTED ⇒ PARK: base_branch_mismatch (parks before cond 3), no merge"
else
  no "gate base-mismatch-before-cond-3 wrong (out='$RUN_OUT' merges=$(merges))"
fi
rm -f "$E_ROOT/.supervisor/config.json"
git -C "$E_ROOT" update-ref -d refs/remotes/origin/development >/dev/null 2>&1
reset_live
# The resolver runs AFTER the head checks: a moved head on a repo whose base cannot resolve
# still parks head_sha_moved, never base_branch_unresolved.
git -C "$E_ROOT" symbolic-ref --delete refs/remotes/origin/HEAD >/dev/null 2>&1
printf '%s\n' "$J_MOVE_SHA" > "$GH_STUB_DIR/pr-view.json"
gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: head_sha_moved" ] && [ "$(merges)" -eq 0 ]; then
  ok "gate cond 2 order: moved head + unresolvable base ⇒ PARK: head_sha_moved (the head checks run before the resolver)"
else
  no "gate head-before-base order wrong (out='$RUN_OUT' merges=$(merges))"
fi
git -C "$E_ROOT" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main >/dev/null 2>&1
reset_live

# One resolver, two consumers: the gate_eval() body (comments excluded) names the sibling
# resolve-base-branch.sh exactly once and invokes it exactly once, and condition 6 hands
# classify-risk.sh `origin/$base_b` — the value condition 2 resolved and checked.
GE_BODY_CODE="$(awk '/^gate_eval\(\) \{/ { on = 1 } on { print } on && /^}/ { exit }' "$HERE/automate-helpers.sh" | grep -v '^[[:space:]]*#')"
GE_RBB_NAMES="$(printf '%s\n' "$GE_BODY_CODE" | grep -c 'resolve-base-branch\.sh')"
GE_RBB_CALLS="$(printf '%s\n' "$GE_BODY_CODE" | grep -c 'bash "\$rbb_bin"')"
GE_RISK_BASE="$(printf '%s\n' "$GE_BODY_CODE" | grep -c 'bash "\$risk_bin" "origin/\$base_b" "\$live_head"')"
if [ "$GE_RBB_NAMES" = 1 ] && [ "$GE_RBB_CALLS" = 1 ] && [ "$GE_RISK_BASE" = 1 ]; then
  ok "gate_eval() resolves the base ONCE (one resolve-base-branch.sh name, one invocation) and cond 6 passes origin/\$base_b to classify-risk.sh"
else
  no "gate_eval() resolver count wrong (names=$GE_RBB_NAMES calls=$GE_RBB_CALLS risk-origin-base=$GE_RISK_BASE)"
fi

