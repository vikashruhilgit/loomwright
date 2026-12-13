# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 22-required-reviews; fi
echo "== AP. gate-eval and the per-repo automation profile — merge: never pre-check, cond 3b required_reviews, cond 4 profile trust =="
# Runs before 07-rules-gate, which tears the harness down. Reuses Section E's harness ($GWD gate copy, gate(),
# pass_ctx, merges, reset_live). For this part only, the REAL sibling automation-profile.sh (and the
# resolve-egress-config.sh it derives the slug with) sit beside the gate copy, the checkout gets a github.com
# origin so its slug resolves to acme/widgets (the PR url's repo), and the store is a scratch directory handed
# over by LOOMWRIGHT_AUTOMATION_PROFILE_DIR — never the developer's real profile. A gh wrapper answers
# `pr view <url> --json author,reviews` from reviews.json (logging each call to reviews.log) and hands every
# other call to the Section E stub. All three are removed at the end, so later parts see the harness as before.
# Every case runs on an otherwise ALL-GREEN PR, so the only variables are the profile and the reviews read.

cp "$HERE/automation-profile.sh" "$HERE/resolve-egress-config.sh" "$GWD/"
# The origin URL is set as CONFIG only (never `git remote add`/`remove`: removing a remote deletes its
# remote-tracking refs, and condition 2 resolves the base from refs/remotes/origin/HEAD in this checkout).
git -C "$E_ROOT" config remote.origin.url https://github.com/acme/widgets.git
AP_STORE="$WD/apstore"; mkdir -p "$AP_STORE"
AP_BIN="$WD/apbin"; mkdir -p "$AP_BIN"
cat > "$AP_BIN/gh" <<APGH
#!/usr/bin/env bash
set -u
if [ "\${1:-}" = pr ] && [ "\${2:-}" = view ] && [ "\${4:-}" = --json ] && [ "\${5:-}" = author,reviews ]; then
  printf '%s\n' "\$*" >> "\$GH_STUB_DIR/reviews.log"
  [ -f "\$GH_STUB_DIR/reviews-fail" ] && exit 1
  cat "\$GH_STUB_DIR/reviews.json"; exit 0
fi
exec "$BIN/gh" "\$@"
APGH
chmod +x "$AP_BIN/gh"

# ap_profile '<entry json>' — this repo's profile entry (the store file is written directly: the writer's own
# validation is test-automation-profile.sh's subject); ap_profile '' removes the store file (an unset repo).
ap_profile() {
  if [ -z "$1" ]; then rm -f "$AP_STORE/automation.json"; return 0; fi
  jq -n --argjson e "$1" '{schema_version: 1, repos: {"acme/widgets": $e}}' > "$AP_STORE/automation.json"
}
# rv <login> <state> <submittedAt seconds> <commit oid> [<authorAssociation>] — one review node, gh's `pr view
# --json reviews` shape (gh 2.102.0 carries `authorAssociation` beside `author`); the association defaults to MEMBER.
rv() { jq -nc --arg a "$1" --arg s "$2" --arg t "2026-12-01T00:00:$3Z" --arg c "$4" --arg as "${5:-MEMBER}" '{author: {login: $a}, authorAssociation: $as, state: $s, submittedAt: $t, commit: {oid: $c}}'; }
# ap_reviews <review node>… — the PR (author `pr-author`) and its reviews, in the order given.
ap_reviews() { printf '%s\n' "$@" | jq -s '{author: {login: "pr-author"}, reviews: .}' > "$GH_STUB_DIR/reviews.json"; }
ap_reset() { reset_live; rm -f "$GH_STUB_DIR/reviews.json" "$GH_STUB_DIR/reviews-fail" "$GH_STUB_DIR/reviews.log"; ap_profile ''; }
ap_gate() {  # ap_gate <ctx json> — gate() with the scratch profile store and the reviews-aware gh in its env
  export LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$AP_STORE" LOOMWRIGHT_GH_BIN="$AP_BIN/gh"
  gate "$1"
  unset LOOMWRIGHT_AUTOMATION_PROFILE_DIR LOOMWRIGHT_GH_BIN
}
ap_reads() { if [ -f "$GH_STUB_DIR/reviews.log" ]; then grep -c 'author,reviews' "$GH_STUB_DIR/reviews.log" || true; else echo 0; fi; }
OLD_SHA="0123456789abcdef0123456789abcdef01234567"

# AP0 — harness precondition: the real reader beside the gate resolves the checkout to acme/widgets.
ap_profile '{"merge":"never","required_reviews":3}'
AP0="$(LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$AP_STORE" bash "$GWD/automation-profile.sh" get "$E_ROOT" required_reviews 2>&1)"
if [ "$AP0" = "required_reviews: 3 (source: profile)" ]; then
  ok "AP0 harness: the sibling automation-profile.sh reads the checkout's acme/widgets entry from the scratch store"
else
  no "AP0 harness: the profile does not resolve (got '$AP0') — every AP case below is meaningless"
fi

# AP1 — an unset repo (reader present, no store file): MERGE exactly as before, and NO reviews read.
ap_reset
ap_gate "$(pass_ctx)"
if [ "$RUN_OUT" = MERGE ] && [ "$(merges)" -eq 1 ] && [ "$(ap_reads)" -eq 0 ]; then
  ok "AP1 unset profile: all-pass ⇒ MERGE (1 merge), no author/reviews read"
else
  no "AP1 unset profile wrong (out='$RUN_OUT' merges=$(merges) reads=$(ap_reads))"
fi

# AP2 — merge: never ⇒ PARK: merge_disabled_by_profile, before condition 1 (an ESCALATED drain still names it).
ap_reset; ap_profile '{"merge":"never"}'
ap_gate "$(pass_ctx)"
AP2A="$RUN_OUT|$(merges)"
ap_gate "$(pass_ctx | jq '.drain_result="ESCALATED"')"
if [ "$AP2A" = "PARK: merge_disabled_by_profile|0" ] && [ "$RUN_OUT" = "PARK: merge_disabled_by_profile" ] && [ "$(merges)" -eq 0 ]; then
  ok "AP2 profile merge: never ⇒ PARK: merge_disabled_by_profile, 0 merges, checked before condition 1"
else
  no "AP2 merge: never wrong (all-pass='$AP2A' escalated='$RUN_OUT')"
fi

# AP3 — the gate-owned key refusal stays FIRST: a ctx carrying required_reviews (any value) is refused, with or
# without a profile, and before the merge: never pre-check.
ap_reset
ap_gate "$(pass_ctx | jq '.required_reviews=0')"
AP3A="$RUN_OUT"
ap_profile '{"merge":"never"}'
ap_gate "$(pass_ctx | jq '.required_reviews=2')"
if [ "$AP3A" = "PARK: ctx_carries_gate_owned_key" ] && [ "$RUN_OUT" = "PARK: ctx_carries_gate_owned_key" ] && [ "$(merges)" -eq 0 ]; then
  ok "AP3 a ctx carrying required_reviews ⇒ PARK: ctx_carries_gate_owned_key (before the merge: never pre-check)"
else
  no "AP3 ctx required_reviews not refused (unset='$AP3A' never='$RUN_OUT')"
fi

# AP4 — required_reviews 2, one non-author approval on the live head ⇒ PARK: required_reviews_unmet 1/2.
ap_reset; ap_profile '{"required_reviews":2}'
ap_reviews "$(rv alice APPROVED 01 "$E_PR_HEAD")"
ap_gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: required_reviews_unmet 1/2" ] && [ "$(merges)" -eq 0 ] && [ "$(ap_reads)" -eq 1 ] \
   && grep -qx "pr view $PR --json author,reviews" "$GH_STUB_DIR/reviews.log"; then
  ok "AP4 required_reviews 2, 1 approval ⇒ PARK: required_reviews_unmet 1/2; the gate read '<url> --json author,reviews' itself"
else
  no "AP4 1-of-2 wrong (out='$RUN_OUT' reads=$(ap_reads) log='$(cat "$GH_STUB_DIR/reviews.log" 2>/dev/null)')"
fi

# AP5 — two distinct non-author approvals on the head hold (no park): MERGE.
ap_reset; ap_profile '{"required_reviews":2}'
ap_reviews "$(rv alice APPROVED 01 "$E_PR_HEAD")" "$(rv carol APPROVED 02 "$E_PR_HEAD")"
ap_gate "$(pass_ctx)"
if [ "$RUN_OUT" = MERGE ] && [ "$(merges)" -eq 1 ]; then
  ok "AP5 required_reviews 2, 2 distinct non-author approvals on the head ⇒ MERGE"
else
  no "AP5 2-of-2 wrong (out='$RUN_OUT' merges=$(merges))"
fi

# AP6 — the PR author's own approval is not counted; one account approving twice counts once.
ap_reset; ap_profile '{"required_reviews":1}'
ap_reviews "$(rv pr-author APPROVED 01 "$E_PR_HEAD")"
ap_gate "$(pass_ctx)"
AP6A="$RUN_OUT"
ap_profile '{"required_reviews":2}'
ap_reviews "$(rv alice APPROVED 01 "$E_PR_HEAD")" "$(rv alice APPROVED 02 "$E_PR_HEAD")"
ap_gate "$(pass_ctx)"
if [ "$AP6A" = "PARK: required_reviews_unmet 0/1" ] && [ "$RUN_OUT" = "PARK: required_reviews_unmet 1/2" ] && [ "$(merges)" -eq 0 ]; then
  ok "AP6 the author's own approval is not counted (0/1); two approvals by one account count once (1/2)"
else
  no "AP6 author/duplicate wrong (author='$AP6A' duplicate='$RUN_OUT')"
fi

# AP7 — the LATEST of APPROVED / CHANGES_REQUESTED / DISMISSED per account decides: approved-then-changes-requested
# and approved-then-dismissed do not count; changes-requested-then-approved does; a later COMMENTED changes nothing.
ap_reset; ap_profile '{"required_reviews":1}'
ap_reviews "$(rv alice APPROVED 01 "$E_PR_HEAD")" "$(rv alice CHANGES_REQUESTED 02 "$E_PR_HEAD")"
ap_gate "$(pass_ctx)"; AP7A="$RUN_OUT"
ap_reviews "$(rv alice APPROVED 01 "$E_PR_HEAD")" "$(rv alice DISMISSED 02 "$E_PR_HEAD")"
ap_gate "$(pass_ctx)"; AP7B="$RUN_OUT"
ap_reviews "$(rv alice CHANGES_REQUESTED 01 "$E_PR_HEAD")" "$(rv alice APPROVED 02 "$E_PR_HEAD")" "$(rv alice COMMENTED 03 "$E_PR_HEAD")"
ap_gate "$(pass_ctx)"
if [ "$AP7A" = "PARK: required_reviews_unmet 0/1" ] && [ "$AP7B" = "PARK: required_reviews_unmet 0/1" ] \
   && [ "$RUN_OUT" = MERGE ] && [ "$(merges)" -eq 1 ]; then
  ok "AP7 latest state per account: APPROVED then CHANGES_REQUESTED / DISMISSED ⇒ 0/1; CHANGES_REQUESTED then APPROVED (+ COMMENTED) ⇒ MERGE"
else
  no "AP7 latest-state wrong (cr-after='$AP7A' dismissed-after='$AP7B' approved-after='$RUN_OUT')"
fi

# AP8 — an approval on a commit other than the live head is not counted.
ap_reset; ap_profile '{"required_reviews":1}'
ap_reviews "$(rv alice APPROVED 01 "$OLD_SHA")"
ap_gate "$(pass_ctx)"
if [ "$RUN_OUT" = "PARK: required_reviews_unmet 0/1" ] && [ "$(merges)" -eq 0 ]; then
  ok "AP8 an approval on an older commit (not the live head) ⇒ PARK: required_reviews_unmet 0/1"
else
  no "AP8 stale-commit approval counted (out='$RUN_OUT')"
fi

# AP9 — an unreadable or malformed read ⇒ PARK: reviews_unreadable (fail CLOSED): gh fails, non-JSON, reviews not
# an array, no author login, a review that is not an object.
ap_reset; ap_profile '{"required_reviews":1}'
AP9=""
: > "$GH_STUB_DIR/reviews-fail"; ap_gate "$(pass_ctx)"; AP9="$AP9|$RUN_OUT"; rm -f "$GH_STUB_DIR/reviews-fail"
printf 'not json\n' > "$GH_STUB_DIR/reviews.json"; ap_gate "$(pass_ctx)"; AP9="$AP9|$RUN_OUT"
printf '{"author":{"login":"pr-author"},"reviews":{}}\n' > "$GH_STUB_DIR/reviews.json"; ap_gate "$(pass_ctx)"; AP9="$AP9|$RUN_OUT"
printf '{"reviews":[]}\n' > "$GH_STUB_DIR/reviews.json"; ap_gate "$(pass_ctx)"; AP9="$AP9|$RUN_OUT"
printf '{"author":{"login":"pr-author"},"reviews":["x"]}\n' > "$GH_STUB_DIR/reviews.json"; ap_gate "$(pass_ctx)"; AP9="$AP9|$RUN_OUT"
AP9_WANT="$(printf '|PARK: reviews_unreadable%.0s' 1 2 3 4 5)"
if [ "$AP9" = "$AP9_WANT" ] && [ "$(merges)" -eq 0 ]; then
  ok "AP9 reviews read failed / not JSON / reviews not an array / no author / a non-object review ⇒ PARK: reviews_unreadable"
else
  no "AP9 unreadable reviews not parked (got '$AP9')"
fi

# AP10 — required_reviews 0 reads nothing; the reviews check only ADDS (condition 3's reviewDecision still parks
# with the count met).
ap_reset; ap_profile '{"required_reviews":0}'
ap_gate "$(pass_ctx)"; AP10A="$RUN_OUT|$(ap_reads)"
ap_profile '{"required_reviews":1}'
ap_reviews "$(rv alice APPROVED 01 "$E_PR_HEAD")"
printf '{"reviewDecision":"REVIEW_REQUIRED"}\n' > "$GH_STUB_DIR/pr-view-rd.json"
ap_gate "$(pass_ctx)"
if [ "$AP10A" = "MERGE|0" ] && [ "$RUN_OUT" = "PARK: review_decision_blocking" ] && [ "$(merges)" -eq 0 ]; then
  ok "AP10 required_reviews 0 ⇒ no reviews read, MERGE; a met count never overrides condition 3's reviewDecision"
else
  no "AP10 wrong (zero='$AP10A' rd-blocking='$RUN_OUT')"
fi

# AP11 — profile trust_unprotected: true holds condition 4 on GitHub's paid-plan 403 (as --trust-unprotected does);
# condition 6 (high_risk_diff) still parks; false (or unset) keeps PARK: unprotected_branch; any other protection
# error still parks protection_unreadable.
ap_reset; ap_profile '{"trust_unprotected":true}'
printf '%s\n' "$E_PAID_403" > "$GH_STUB_DIR/protection-error"
ap_gate "$(pass_ctx)"; AP11A="$RUN_OUT|$(merges)"
printf '{"high_risk": true, "reasons": ["path: billing/x.ts matched billing/**"], "source":"classify-risk.sh"}\n' > "$GH_STUB_DIR/risk.json"
ap_gate "$(pass_ctx)"; AP11B="$RUN_OUT|$(merges)"
ap_reset; ap_profile '{"trust_unprotected":false}'
printf '%s\n' "$E_PAID_403" > "$GH_STUB_DIR/protection-error"
ap_gate "$(pass_ctx)"; AP11C="$RUN_OUT"
ap_profile '{"trust_unprotected":true}'
printf 'gh: Resource not accessible by integration (HTTP 403)\n' > "$GH_STUB_DIR/protection-error"
ap_gate "$(pass_ctx)"
if [ "$AP11A" = "MERGE|1" ] && [ "$AP11B" = "PARK: high_risk_diff (path: billing/x.ts matched billing/**)|0" ] \
   && [ "$AP11C" = "PARK: unprotected_branch" ] && [ "$RUN_OUT" = "PARK: protection_unreadable" ]; then
  ok "AP11 profile trust_unprotected: true + paid-plan 403 ⇒ MERGE; + high-risk diff ⇒ high_risk_diff; false ⇒ unprotected_branch; other 403 ⇒ protection_unreadable"
else
  no "AP11 profile trust wrong (trust='$AP11A' high-risk='$AP11B' false='$AP11C' other-403='$RUN_OUT')"
fi

# AP12 — the profile never turns the ctx flag OFF: trust_unprotected false in the profile + a ctx
# trust_unprotected true (the --trust-unprotected flag) on a classic 404 ⇒ MERGE.
ap_reset; ap_profile '{"trust_unprotected":false}'
printf '%s\n' "$E_BRANCH_404" > "$GH_STUB_DIR/protection-error"
ap_gate "$(pass_ctx | jq '.trust_unprotected=true')"
if [ "$RUN_OUT" = MERGE ] && [ "$(merges)" -eq 1 ]; then
  ok "AP12 --trust-unprotected keeps working: ctx true + profile false on a classic 404 ⇒ MERGE"
else
  no "AP12 profile false switched the ctx flag off (out='$RUN_OUT')"
fi

# AP13 — under merge: auto a gate PARK is the same PARK as without a profile (AC9): a red check parks
# checks_not_green naming it, byte-identical with the unset-profile run.
ap_reset
printf '{"headRefOid":"%s","baseRefName":"main","statusCheckRollup":[{"name":"ci","conclusion":"SUCCESS"},{"name":"lint","conclusion":"FAILURE"}]}\n' "$E_PR_HEAD" > "$GH_STUB_DIR/pr-view.json"
ap_gate "$(pass_ctx)"; AP13A="$RUN_OUT"
ap_profile '{"merge":"auto","after_merge":"continue","cleanup":"auto"}'
ap_gate "$(pass_ctx)"
if [ -n "$AP13A" ] && [ "${AP13A#PARK: checks_not_green}" != "$AP13A" ] && [ "$RUN_OUT" = "$AP13A" ] && [ "$(merges)" -eq 0 ]; then
  ok "AP13 merge: auto changes no gate condition: a red check parks the same '$AP13A' as an unset profile"
else
  no "AP13 merge: auto changed a PARK (unset='$AP13A' auto='$RUN_OUT')"
fi

# AP14 — a profile the reader cannot honour reads as defaults (its own fail-toward-default rule): an invalid
# value in the entry (merge: "yes") drops the whole entry, so required_reviews 5 reads 0 and nothing is read.
ap_reset; ap_profile '{"merge":"yes","required_reviews":5}'
ap_gate "$(pass_ctx)"
if [ "$RUN_OUT" = MERGE ] && [ "$(ap_reads)" -eq 0 ]; then
  ok "AP14 an invalid profile entry reads as every default (no reviews read, MERGE) — the profile never parks on its own malformation"
else
  no "AP14 invalid profile entry wrong (out='$RUN_OUT' reads=$(ap_reads))"
fi

# AP15 — AC19: the profile reader never merges (the gate stays the one executor).
if ! grep -q 'gh pr merge' "$HERE/automation-profile.sh"; then
  ok "AP15 automation-profile.sh never runs gh pr merge (the gate stays the one merge executor)"
else
  no "AP15 automation-profile.sh names gh pr merge"
fi

# AP16 — only OWNER / MEMBER / COLLABORATOR approvals count (on a public repo anyone can approve): two outside
# approvals (CONTRIBUTOR, NONE) on the head leave 0/2; one outside + one COLLABORATOR leave 1/2; OWNER + COLLABORATOR
# MERGE; a review with no authorAssociation fails CLOSED as reviews_unreadable.
ap_reset; ap_profile '{"required_reviews":2}'
ap_reviews "$(rv drive-by APPROVED 01 "$E_PR_HEAD" CONTRIBUTOR)" "$(rv stranger APPROVED 02 "$E_PR_HEAD" NONE)"
ap_gate "$(pass_ctx)"; AP16A="$RUN_OUT"
ap_reviews "$(rv drive-by APPROVED 01 "$E_PR_HEAD" CONTRIBUTOR)" "$(rv carol APPROVED 02 "$E_PR_HEAD" COLLABORATOR)"
ap_gate "$(pass_ctx)"; AP16B="$RUN_OUT"
ap_reviews "$(rv owner APPROVED 01 "$E_PR_HEAD" OWNER)" "$(rv carol APPROVED 02 "$E_PR_HEAD" COLLABORATOR)" "$(rv alice COMMENTED 03 "$E_PR_HEAD" | jq -c 'del(.authorAssociation)')"
ap_gate "$(pass_ctx)"; AP16C="$RUN_OUT"
ap_reviews "$(rv owner APPROVED 01 "$E_PR_HEAD" OWNER)" "$(rv carol APPROVED 02 "$E_PR_HEAD" COLLABORATOR)"
ap_gate "$(pass_ctx)"
if [ "$AP16A" = "PARK: required_reviews_unmet 0/2" ] && [ "$AP16B" = "PARK: required_reviews_unmet 1/2" ] \
   && [ "$AP16C" = "PARK: reviews_unreadable" ] && [ "$RUN_OUT" = MERGE ] && [ "$(merges)" -eq 1 ]; then
  ok "AP16 outside approvers (CONTRIBUTOR / NONE) are not counted (0/2, 1/2); OWNER + COLLABORATOR ⇒ MERGE; no authorAssociation ⇒ reviews_unreadable"
else
  no "AP16 association filter wrong (outside='$AP16A' mixed='$AP16B' missing='$AP16C' trusted='$RUN_OUT')"
fi

# AP17 — GitHub slugs are case-insensitive: an origin of Acme/Widgets reads the acme/widgets entry, so the gate
# still parks merge: never and counts required_reviews.
ap_reset; git -C "$E_ROOT" config remote.origin.url https://github.com/Acme/Widgets.git
ap_profile '{"merge":"never"}'
ap_gate "$(pass_ctx)"; AP17A="$RUN_OUT"
ap_profile '{"required_reviews":1}'
ap_gate "$(pass_ctx)"; AP17B="$RUN_OUT"
git -C "$E_ROOT" config remote.origin.url https://github.com/acme/widgets.git
if [ "$AP17A" = "PARK: merge_disabled_by_profile" ] && [ "$AP17B" = "PARK: reviews_unreadable" ] && [ "$(merges)" -eq 0 ]; then
  ok "AP17 origin Acme/Widgets reads the acme/widgets entry: merge: never parks, required_reviews 1 reads the reviews"
else
  no "AP17 mixed-case origin skipped the profile (never='$AP17A' reviews='$AP17B')"
fi

# Restore the harness for later parts: no profile reader beside the gate, no origin URL (config only — the
# remote-tracking refs condition 2 reads stay), no wrapper state; AP-end checks the base still resolves.
rm -f "$GWD/automation-profile.sh" "$GWD/resolve-egress-config.sh" "$GH_STUB_DIR/reviews.json" "$GH_STUB_DIR/reviews.log"
git -C "$E_ROOT" config --remove-section remote.origin 2>/dev/null || true
rm -rf "$AP_STORE" "$AP_BIN"
unset AP_STORE AP_BIN OLD_SHA AP0 AP2A AP3A AP6A AP7A AP7B AP9 AP9_WANT AP10A AP11A AP11B AP11C AP13A AP16A AP16B AP16C AP17A AP17B
reset_live
gate "$(pass_ctx)"
if [ "$RUN_OUT" = MERGE ] && [ -z "$(git -C "$E_ROOT" config --get remote.origin.url 2>/dev/null)" ] \
   && git -C "$E_ROOT" rev-parse -q --verify refs/remotes/origin/HEAD >/dev/null 2>&1; then
  ok "AP-end the harness is restored: no origin URL, origin/HEAD kept, an all-pass gate MERGEs without the profile reader"
else
  no "AP-end harness not restored (out='$RUN_OUT') — every later gate part reads a changed checkout"
fi
