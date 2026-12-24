declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
echo "K: the PR claim (pr-claim.sh take / renew / assert / release)"
# drive_case <case> [claim.tsv row…] — the case's drive, in scope through the pr-claim.sh stand-in (no row ⇒ a
# free PR whose session carries the holder); K_EXTRA is appended to the `--start drain` call
drive_case() {
  local cd_="$FIX/$1" line args r; shift
  setup_case "$cd_" || return 1
  : > "$C/claim.tsv"; for r in "$@"; do printf '%s\n' "$r" >> "$C/claim.tsv"; done
  # shellcheck disable=SC2034  # CASE is read by the eval'd call line
  CASE="$cd_"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "call: "*) ;; *) continue ;; esac
    args="${line#call: }"
    case "$args" in "--start drain"*) args="$args ${K_EXTRA:-}" ;; esac
    eval "drv \"\$DRIVER\" $args"
  done < "$cd_/drive"
}
claim_n() { grep -cE "	$1( |\$)" "$C/claim.log"; }   # calls of one pr-claim.sh subcommand in this case
k_field() { jq -r --arg k "$1" '.[$k] // empty' <<<"$OUT" 2>/dev/null; }
k_block() { cat "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md 2>/dev/null; }
# release on EVERY terminal path the run took the claim on (READY, the ESCALATED sites), exactly once
for kc in converged-ready fix-round-pushed bound-hit-escalated ci-untrusted-escalated fix-floor-invalid-escalated sub-floor-converged-ready; do
  drive_case "$kc"
  if [ "$(claim_n take)" = 1 ] && [ "$(claim_n release)" = 1 ] && [ "$(k_field do)" = done ] && grep -qx '  claim: held' <<<"$(k_block)"; then
    ok "K: $kc in scope ⇒ take once, $(k_field decision) $(k_field termination_reason), release exactly once, claim: held"
  else no "K: $kc ⇒ take $(claim_n take) release $(claim_n release) do $(k_field do) block claim '$(k_block | grep '^  claim:')'"; fi
done
# --claim-outer: the caller holds the claim — take (renews ours) but never release, claim: outer
for kc in converged-ready bound-hit-escalated; do
  K_EXTRA="--claim-outer --claim-holder loomwright@test/golden" drive_case "$kc"
  if [ "$(claim_n take)" = 1 ] && [ "$(claim_n release)" = 0 ] && grep -qx '  claim: outer' <<<"$(k_block)" \
     && [ "$(jq -r '.flag_claim_outer' "$C_ROOT"/.supervisor/review-heal/*.next-step.json)" = 1 ]; then
    ok "K: $kc --claim-outer ⇒ no release, claim: outer, the flag persisted in the sidecar"
  else no "K: $kc --claim-outer ⇒ take $(claim_n take) release $(claim_n release) claim '$(k_block | grep '^  claim:')'"; fi
done
# the run holds nothing on the claimed / claim_unreadable / claim_holder_not_in_session exits: no release
for kc in claimed-escalated claim-unreadable-escalated claim-holder-not-in-session; do
  if [ -f "$FIX/$kc/expected.claim" ] && ! grep -q '	release ' "$FIX/$kc/expected.claim"; then ok "K: $kc releases nothing (the run holds nothing)"
  else no "K: $kc's claim log carries a release"; fi
done
# renew: a full renew right before the fix spawn (one per spawn), renew-if-due on every advancing call only
drive_case fix-round-pushed
if [ "$(claim_n renew)" = 1 ] && [ "$(claim_n renew-if-due)" = 3 ]; then
  ok "K: fix-round-pushed ⇒ one full renew (its one fix spawn) and renew-if-due on each of the 3 --result calls"
else no "K: fix-round-pushed ⇒ renew $(claim_n renew) renew-if-due $(claim_n renew-if-due)"; fi
before="$(cksum < "$C/claim.log")"; drv "$DRIVER"; drv "$DRIVER"
[ "$(cksum < "$C/claim.log")" = "$before" ] && ok "K: a no-result re-print makes no claim call" || no "K: a re-print called pr-claim.sh"
# the fix worker's push list: refold, the pre-push assert, the plain push — no LOOMWRIGHT_CLAIM_HOLDER= prefix
setup_case "$FIX/converged-ready"; : > "$C/claim.tsv"
DRV_CLAIM_HOLDER=loomwright@test/k drv "$DRIVER" --start drain; DRV_CLAIM_HOLDER=loomwright@test/k drv "$DRIVER" --result "$GOOD"
KPUSH="$(jq -c '.push' <<<"$OUT" 2>/dev/null)"
if [ "$(jq -r '.what' <<<"$OUT")" = "fix worker" ] \
   && [ "$KPUSH" = "$(jq -cn --arg r "bash $HERE/release-refold.sh" --arg a "bash $HERE/pr-claim.sh assert $PR" '[$r, $a, "git push origin HEAD:feature/widget-config"]')" ] \
   && grep -qF 'claim_lost — <the assert line>' <<<"$(k_field then)"; then
  ok "K: in scope the fix worker's push list is refold, pr-claim.sh assert, the plain push (and then: names claim_lost)"
else no "K: in-scope push list $KPUSH"; fi
# the worker's assert refused ⇒ ESCALATED claim_lost, no ESCALATED PR comment, released once
DRV_CLAIM_HOLDER=loomwright@test/k drv "$DRIVER" --result '{"pushed": false, "push_failed": "claim_lost — held holder=other-bot@studio/pr-dev kind=other lease_until=2026-11-29T13:00:00Z"}'
if [ "$(k_field termination_reason)" = claim_lost ] && grep -qx '  claim: lost' <<<"$(k_block)" && [ "$(claim_n release)" = 1 ] \
   && ! grep -q 'review-heal drain ESCALATED' "$C/comments.log" && grep -q '^claim_lost — held holder=other-bot' <<<"$(k_field message)"; then
  ok "K: a push_failed claim_lost report ⇒ ESCALATED claim_lost, no ESCALATED comment, released once"
else no "K: push_failed claim_lost ⇒ $(jq -c '{termination_reason, message}' <<<"$OUT" 2>/dev/null) release $(claim_n release)"; fi
# the no-prefix / admit-rule leg: the guard's admit rule (session env == live holder), ONE test-local copy
guard_admits() { [ -n "$1" ] && [ "$1" = "$2" ]; }   # <session env holder> <live holder>
live="$(awk -F'\t' '$2 ~ /^take / {print $1; exit}' "$C/claim.log")"
kbad=""
K_PREFIX_RE='LOOMWRIGHT_CLAIM_HOLDER=[^[:space:]`"]*[[:space:]]+(git|gh|bash|claude|env|sh)[[:space:]]'
grep -hE "$K_PREFIX_RE" "$C/last.out" "$EMITTED" >/dev/null 2>&1 && kbad="$kbad emitted-prefix"
while IFS= read -r cmd; do
  [ -n "$cmd" ] || continue
  case "$cmd" in *LOOMWRIGHT_CLAIM_HOLDER=*) kbad="$kbad prefixed:$cmd" ;; esac
  guard_admits loomwright@test/k "$live" || kbad="$kbad refused:$cmd"
  guard_admits loomwright@other/k "$live" && kbad="$kbad other-admitted:$cmd"
done < <(jq -r '.push[]' <<<"$(grep -h '"what":"fix worker"' "$EMITTED" | tail -n 1)")
for kc in converged-ready; do
  setup_case "$FIX/$kc"; : > "$C/claim.tsv"; : > "$C/ghenv.log"
  DRV_CLAIM_HOLDER=loomwright@test/k RH_GH_ENV_LOG="$C/ghenv.log" drv "$DRIVER" --start drain
  DRV_CLAIM_HOLDER=loomwright@test/k RH_GH_ENV_LOG="$C/ghenv.log" drv "$DRIVER" --result-file "$FIX/$kc/report-1.json"
  live="$(awk -F'\t' '$2 ~ /^take / {print $1; exit}' "$C/claim.log")"
  grep -q '	pr comment ' "$C/ghenv.log" || kbad="$kbad no-comment-write-seen"
  while IFS='	' read -r env_ call_; do
    guard_admits "$env_" "$live" || kbad="$kbad refused-child:$call_"
    guard_admits loomwright@other/k "$live" && kbad="$kbad other-admitted-child"
  done < <(grep '	pr comment ' "$C/ghenv.log")
  [ "$live" = loomwright@test/k ] || kbad="$kbad live-holder:$live"
  grep -q . < <(awk -F'\t' '$1 != "loomwright@test/k" && $2 !~ /^(scope|holder|session-check) /' "$C/claim.log") && kbad="$kbad claim-child-env"
done
[ -z "$kbad" ] && ok "K: no emitted command carries a LOOMWRIGHT_CLAIM_HOLDER= prefix; the admit rule admits every write from the holder's session and refuses another holder's" \
  || no "K: no-prefix / admit rule:$kbad"
# a plain push failure (a publish-guard deny, a rejected push) ⇒ ESCALATED with escalation_cause push_failed — the
# precise cause /automate's resume keys its push retry on; a write-seat failure (no push was ever attempted) stays
# `other`, and so does a refold refusal
for kp in "push_failed|finalize_publish_guard: denied — children_unsettled" "other|write_seat_failed:provider_unavailable — no seat" \
          "other|write_seat_tampered — HEAD moved"; do
  setup_case "$FIX/converged-ready"
  drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
  drv "$DRIVER" --result "$(jq -cn --arg p "${kp#*|}" '{pushed: false, push_failed: $p}')"
  if grep -qx "  escalation_cause: ${kp%%|*}" <<<"$(k_block)" && grep -qx '  decision: ESCALATED' <<<"$(k_block)"; then
    ok "PF: push_failed '${kp#*|}' ⇒ ESCALATED, escalation_cause ${kp%%|*}"
  else no "PF: push_failed '${kp#*|}' ⇒ $(grep -E '^  (decision|escalation_cause):' <<<"$(k_block)" | tr '\n' ' ') (want ${kp%%|*})"; fi
done
# CR — a command the allowlist refused the fix worker (PR #1113: gh run view / ci-local.sh denied, nothing committed,
# misfiled as push_failed). `command_refused: <cmd> — <why>` ends ESCALATED command_refused with cause `other` (never
# push_failed: there is no commit for RECONCILE to push), the comment and the done message naming the command and
# why; the driver re-reads the PR head, so a moved head is named as not judged. <label>|<moved 0|1>|<comment text>
CR_PF='command_refused: gh run view 47542224215 --log-failed — needed the failing step of the red ci check'
cr_leg() { # <moved 0|1> — one drive to the refusal; CR_BAD empty when the shared assertions hold
  setup_case "$FIX/converged-ready"
  drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
  [ "$1" = 0 ] || { printf '0\t*\tpr view * --json headRefOid\t@../_common/head-b.json\n' | cat - "$C/gh.table" > "$C/gh.table.new" && mv "$C/gh.table.new" "$C/gh.table"; }
  drv "$DRIVER" --result "$(jq -cn --arg p "$CR_PF" '{pushed: false, push_failed: $p}')"
  CR_BAD=""
  [ "$(k_field do)" = done ] && [ "$(k_field decision)" = ESCALATED ] || CR_BAD="$CR_BAD decision:$(k_field decision)"
  grep -qxF "  escalation_cause: other" <<<"$(k_block)" || CR_BAD="$CR_BAD cause:$(k_block | grep '^  escalation_cause:')"
  grep -qF "$CR_PF (seen on head a1b2c3d4e5f60718293a4b5c6d7e8f9012345678" <<<"$(k_field message)" || CR_BAD="$CR_BAD message:$(k_field message)"
  grep -qF 'review-heal drain ESCALATED (command_refused)' "$C/comments.log" || CR_BAD="$CR_BAD no-comment"
  grep -qF "$CR_PF" "$C/comments.log" || CR_BAD="$CR_BAD comment-lacks-command"
  # AC3: the REVIEW_HEAL_RESULT block itself names the command and why (its report-only `summary`)
  grep -qF "  summary: \"$CR_PF (seen on head a1b2c3d4e5f60718293a4b5c6d7e8f9012345678" <<<"$(k_block)" || CR_BAD="$CR_BAD block-lacks-summary"
  return 0
}
cr_leg 0
grep -qF 'still the PR head' "$C/comments.log" || CR_BAD="$CR_BAD unmoved-not-said"
[ -z "$CR_BAD" ] && ok "CR: push_failed command_refused, head unmoved ⇒ ESCALATED command_refused, escalation_cause other, the command and the judged head in the comment and the done message" \
  || no "CR: command_refused, head unmoved ⇒$CR_BAD"
cr_leg 1
grep -qF 'the PR head has since moved to b2c3d4e5f60718293a4b5c6d7e8f901234567890, which this drain did not judge' "$C/comments.log" || CR_BAD="$CR_BAD moved-not-said"
[ -z "$CR_BAD" ] && ok "CR: push_failed command_refused, head moved ⇒ ESCALATED command_refused, cause other, the comment names the head it was seen on and says the live head was not judged" \
  || no "CR: command_refused, head moved ⇒$CR_BAD"
# the PR head unreadable at that re-read: fail CLOSED, ESCALATED pr_unreadable (never a judged-head claim it cannot back)
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
printf '1\t*\tpr view * --json headRefOid\t\n' | cat - "$C/gh.table" > "$C/gh.table.new" && mv "$C/gh.table.new" "$C/gh.table"
drv "$DRIVER" --result "$(jq -cn --arg p "$CR_PF" '{pushed: false, push_failed: $p}')"
[ "$(k_field decision)" = ESCALATED ] && [ "$(k_field message)" = pr_unreadable ] \
  && grep -qF "the fix worker reported ${CR_PF%% — *} and gh pr view could not read the PR head" "$C/comments.log" \
  && ok "CR: command_refused with the PR head unreadable ⇒ ESCALATED pr_unreadable, the refused command still named in the comment" \
  || no "CR: command_refused, head unreadable ⇒ $(jq -c '{do, decision, message}' <<<"$OUT" 2>/dev/null) $ERR"
# CRP — a refused push answered as command_refused (a guard-denied push of a committed fix) is still the push
# failure: escalation_cause push_failed, which RECONCILE's push retry keys on, the command kept in the detail
CRP_PF='command_refused: git push origin HEAD:feature/x — finalize_publish_guard: denied'
crp_leg() { # [<push_failed>] — default CRP_PF; CRP_BAD empty when it routed to push_failed with cause push
  local p="${1:-$CRP_PF}"
  setup_case "$FIX/converged-ready"
  drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
  drv "$DRIVER" --result "$(jq -cn --arg p "$p" '{pushed: false, push_failed: $p}')"
  CRP_BAD=""
  [ "$(k_field decision)" = ESCALATED ] || CRP_BAD="$CRP_BAD decision:$(k_field decision)"
  grep -qxF "  escalation_cause: push_failed" <<<"$(k_block)" || CRP_BAD="$CRP_BAD cause:$(k_block | grep '^  escalation_cause:')"
  grep -qF "push_failed — $p" "$C/comments.log" || CRP_BAD="$CRP_BAD comment-lacks-command"
  ! grep -q '^  summary:' <<<"$(k_block)" || CRP_BAD="$CRP_BAD summary-on-push-failure"
  return 0
}
crp_leg
[ -z "$CRP_BAD" ] && ok "CRP: command_refused naming a refused push ⇒ ESCALATED, escalation_cause push_failed, the command in the comment" \
  || no "CRP: command_refused push ⇒$CRP_BAD"
# CRPV — the push in a non-canonical spelling (a git global option, an env prefix, a tab or a double space, extra
# leading whitespace) is still a refused push: the parse skips env assignments and git's global options and
# matches `push` as a whole word. Each must route to push_failed, cause push, like the canonical form.
CRPV_FORMS=('command_refused: git -C /work push origin HEAD:feature/x — denied'
  'command_refused: GIT_TRACE=1 git push origin HEAD:feature/x — denied'
  $'command_refused: git\tpush origin HEAD:feature/x — denied'
  'command_refused:   git  -c core.askPass= --no-pager push origin HEAD:feature/x — denied')
crpv_all() { # CRPV_BAD empty when every non-canonical form routed to push_failed
  local f; CRPV_BAD=""
  for f in "${CRPV_FORMS[@]}"; do crp_leg "$f"; [ -z "$CRP_BAD" ] || CRPV_BAD="$CRPV_BAD [${f%% — *}:$CRP_BAD]"; done
  return 0
}
crpv_all
[ -z "$CRPV_BAD" ] && ok "CRPV: a refused push as git -C <p> push / an env prefix / a tab / extra spaces and global options ⇒ escalation_cause push_failed" \
  || no "CRPV: non-canonical refused push ⇒$CRPV_BAD"
# CRPN — a refused git command that is NOT a push (global options skipped, the subcommand `log`) stays command_refused
crpn_leg() {
  setup_case "$FIX/converged-ready"
  drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
  drv "$DRIVER" --result "$(jq -cn '{pushed: false, push_failed: "command_refused: git -C /work log --oneline -5 — needed the branch history"}')"
  CRPN_BAD=""
  [ "$(k_field decision)" = ESCALATED ] || CRPN_BAD="$CRPN_BAD decision:$(k_field decision)"
  grep -qxF "  escalation_cause: other" <<<"$(k_block)" || CRPN_BAD="$CRPN_BAD cause:$(k_block | grep '^  escalation_cause:')"
  grep -qF 'review-heal drain ESCALATED (command_refused)' "$C/comments.log" || CRPN_BAD="$CRPN_BAD not-command_refused"
  return 0
}
crpn_leg
[ -z "$CRPN_BAD" ] && ok "CRPN: a refused git -C /work log (not a push) ⇒ ESCALATED command_refused, escalation_cause other" \
  || no "CRPN: refused non-push git command ⇒$CRPN_BAD"
# CRN — the worker's why is free text: network words in it (`error connecting to api.github.com`) never make a
# refused head read (HTTP 401) a `network` cause, which RECONCILE would re-drain on its own. pr_unreadable is a
# network-capable reason, so its detail names the command and gh's error only; a readable head ends
# command_refused, which is never network-capable. <head read: 401|ok> — CRN_BAD empty when the leg holds
CRN_PF='command_refused: gh run view 47542224215 --log-failed — error connecting to api.github.com when I tried it with a pipe'
crn_leg() { # <head read: 401|ok> [<push_failed>]
  setup_case "$FIX/converged-ready"
  drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
  if [ "$1" = 401 ]; then
    printf '1\t*\tpr view * --json headRefOid\t\n' | cat - "$C/gh.table" > "$C/gh.table.new" && mv "$C/gh.table.new" "$C/gh.table"
    printf 'HTTP 401: Bad credentials (https://api.github.com/graphql)\n' > "$C/gh.stderr"
  fi
  drv "$DRIVER" --result "$(jq -cn --arg p "${2:-$CRN_PF}" '{pushed: false, push_failed: $p}')"
  CRN_BAD=""
  [ "$(k_field decision)" = ESCALATED ] || CRN_BAD="$CRN_BAD decision:$(k_field decision)"
  grep -qxF "  escalation_cause: other" <<<"$(k_block)" || CRN_BAD="$CRN_BAD cause:$(k_block | grep '^  escalation_cause:')"
  return 0
}
crn_leg 401
[ "$(k_field message)" = pr_unreadable ] || CRN_BAD="$CRN_BAD message:$(k_field message)"
grep -qF 'HTTP 401: Bad credentials' "$C/comments.log" || CRN_BAD="$CRN_BAD no-gh-error"
! grep -qF 'error connecting to' "$C/comments.log" || CRN_BAD="$CRN_BAD worker-why-in-detail"
[ -z "$CRN_BAD" ] && ok "CRN: command_refused whose why reads as network, head read refused (401) ⇒ pr_unreadable, escalation_cause other, the worker's why left out" \
  || no "CRN: network-worded command_refused + 401 ⇒$CRN_BAD"
crn_leg ok
[ -z "$CRN_BAD" ] && ok "CRN: command_refused whose why reads as network, head readable ⇒ escalation_cause other (command_refused is never network-capable)" \
  || no "CRN: network-worded command_refused, head readable ⇒$CRN_BAD"
crn_leg 401 'command_refused: curl https://x.test/error connecting to — a check page'
! grep -qF 'error connecting to' "$C/comments.log" || CRN_BAD="$CRN_BAD command-in-detail"
[ -z "$CRN_BAD" ] && ok "CRN: a refused command that itself reads as network, head read refused (401) ⇒ escalation_cause other, the command line left out" \
  || no "CRN: network-worded command + 401 ⇒$CRN_BAD"
# mutation controls (Pin mutations): a driver copy whose command_refused escalation lines are neutralised, or whose
# command_refused branch reads no live head, turns its leg red. <awk program> builds the copy beside symlinks to
# every other scripts/ entry (the driver runs its siblings from its own dirname), as 15-mutants.sh's build_mutant does.
cr_mutant() { # <name> <awk program> — prints the mutant's path; gated: differs, bash -n
  local d="$WORK/mut-cr-$1" e _ln=()
  mkdir -p "$d"; for e in "$HERE"/*; do [ "$e" = "$DRIVER" ] || _ln+=("$e"); done; [ "${#_ln[@]}" -eq 0 ] || ln -sf "${_ln[@]}" "$d/"
  awk "$2" "$DRIVER" > "$d/review-heal-next-step.sh"
  [ -s "$d/review-heal-next-step.sh" ] && ! cmp -s "$DRIVER" "$d/review-heal-next-step.sh" && bash -n "$d/review-heal-next-step.sh" 2>/dev/null || return 1
  printf '%s' "$d/review-heal-next-step.sh"
}
if [ "${RH_SKIP_MUTANTS:-0}" != 1 ]; then
  CR_DRIVER="$DRIVER"
  if CR_M="$(cr_mutant esc '/^ +rh_escalate_to command_refused other/ { sub(/rh_escalate_to command_refused/, ": rh_escalate_to command_refused") } { print }')"; then
    DRIVER="$CR_M"; cr_leg 0; DRIVER="$CR_DRIVER"
    [ -n "$CR_BAD" ] && ok "CR MUTATION CONTROL: the rh_escalate_to command_refused lines neutralised ⇒ red ($CR_BAD)" || no "CR MUTATION CONTROL (escalation line): stayed green"
  else no "CR MUTATION CONTROL (escalation line): mutant not built"; fi
  if CR_M="$(cr_mutant head '/elif \[ "\$\{pf#command_refused\}" != "\$pf" \]; then/ { f = 1 } f && !d && /live="\$\(rh_gh pr view/ { print "      live=\"$(st head_sha)\""; d = 1; next } { print }')"; then
    DRIVER="$CR_M"; cr_leg 1; grep -qF 'which this drain did not judge' "$C/comments.log" || CR_BAD="$CR_BAD moved-not-said"; DRIVER="$CR_DRIVER"
    [ -n "$CR_BAD" ] && ok "CR MUTATION CONTROL: the command_refused branch's live-head re-read deleted ⇒ the moved-head leg goes red ($CR_BAD)" || no "CR MUTATION CONTROL (head re-read): stayed green"
  else no "CR MUTATION CONTROL (head re-read): mutant not built"; fi
  if CR_M="$(cr_mutant why '/^ +cmd="\$\{pf%% — \*\}"; ! net_transient/ { print "        cmd=\"$pf\""; next } { print }')"; then
    DRIVER="$CR_M"; crn_leg 401; DRIVER="$CR_DRIVER"
    [ -n "$CRN_BAD" ] && ok "CRN MUTATION CONTROL: the worker's whole push_failed back in the pr_unreadable detail ⇒ red ($CRN_BAD)" || no "CRN MUTATION CONTROL: stayed green"
  else no "CRN MUTATION CONTROL: mutant not built"; fi
  if CR_M="$(cr_mutant sum '/^ +\(if \.esc_reason == "command_refused" then "  summary: "/ { next } /"  escalation_error: "/ { sub(/\),$/, ")") } { print }')"; then
    DRIVER="$CR_M"; cr_leg 0; DRIVER="$CR_DRIVER"
    [ -n "$CR_BAD" ] && ok "CR MUTATION CONTROL: the block's command_refused summary line deleted ⇒ red ($CR_BAD)" || no "CR MUTATION CONTROL (summary): stayed green"
  else no "CR MUTATION CONTROL (summary): mutant not built"; fi
  if CR_M="$(cr_mutant push '/rh_is_git_push "\$cmd"; then/ { sub(/rh_is_git_push "\$cmd"/, "false") } { print }')"; then
    DRIVER="$CR_M"; crp_leg; DRIVER="$CR_DRIVER"
    [ -n "$CRP_BAD" ] && ok "CRP MUTATION CONTROL: the refused-push routing disabled ⇒ red ($CRP_BAD)" || no "CRP MUTATION CONTROL: stayed green"
  else no "CRP MUTATION CONTROL: mutant not built"; fi
  # the old literal-prefix parse (`git push` right after `command_refused: `) back in place of rh_is_git_push: the
  # canonical leg stays green, so only the non-canonical legs prove the word-wise parse is load-bearing
  if CR_M="$(cr_mutant pushparse '/rh_is_git_push "\$cmd"; then/ { sub(/rh_is_git_push "\$cmd"/, "[ \"${cmd# git push}\" != \"$cmd\" ]") } { print }')"; then
    DRIVER="$CR_M"; crpv_all; crp_leg; DRIVER="$CR_DRIVER"
    [ -n "$CRPV_BAD" ] && [ -z "$CRP_BAD" ] && ok "CRPV MUTATION CONTROL: the literal \`git push\` prefix parse restored ⇒ the non-canonical legs go red, the canonical leg stays green ($CRPV_BAD)" \
      || no "CRPV MUTATION CONTROL: non-canonical legs '${CRPV_BAD:-green}', canonical leg '${CRP_BAD:-green}'"
  else no "CRPV MUTATION CONTROL: mutant not built"; fi
fi
# F — a fix worker that STOPPED without pushing (run automate-2026-12-09-005520 L1, PR #1130: the worker left
# its edit uncommitted and stopped; the lead then waited for its push with no bound). The report
# `{"pushed": false, "worker_stopped": …}` with the PR head unmoved is a failed fix: the driver re-prints the
# same fix-worker spawn ONCE (attempt 2), and a second stop ends the drain ESCALATED fix_worker_no_push
# (cause other, the worker's last line in the comment). A failure the worker REPORTED is never retried.
FW_STOP='{"pushed": false, "worker_stopped": "Three tests are still running, and the background wait will report when they finish."}'
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
fw_first="$OUT"
if [ "$(k_field what)" = "fix worker" ] && jq -e '.marker | startswith("loomwright-fix-worker: ")' <<<"$OUT" >/dev/null 2>&1 \
   && grep -q 'worker_stopped' < <(jq -r .then <<<"$OUT") && grep -qi 'foreground' < <(jq -r .then <<<"$OUT"); then
  ok "F: the fix-worker spawn carries the hook's marker line and its then: names the foreground run and the worker_stopped report"
else no "F: fix spawn marker / then ⇒ $(jq -c '{what, marker, then}' <<<"$OUT" 2>/dev/null)"; fi
drv "$DRIVER" --result "$(jq -c '. + {attempt: 1}' <<<"$FW_STOP")"
if [ "$RCV" = 0 ] && [ "$(k_field what)" = "fix worker" ] && [ "$(k_field attempt)" = 2 ] \
   && [ "$(jq -c 'del(.attempt, .then)' <<<"$OUT")" = "$(jq -c 'del(.attempt, .then)' <<<"$fw_first")" ]; then
  ok "F: a first worker_stopped with the head unmoved ⇒ the SAME fix-worker spawn again, attempt 2"
else no "F: first worker_stopped ⇒ rc $RCV $(jq -c '{do, what, attempt}' <<<"$OUT" 2>/dev/null) $ERR"; fi
drv "$DRIVER" --result "$(jq -c '. + {attempt: 1, worker_stopped: "a different last line"}' <<<"$FW_STOP")"
[ "$RCV" = 2 ] && [ -z "$OUT" ] && grep -q 'attempt' <<<"$ERR" && ok "F: a report for attempt 1 while attempt 2 is pending is refused (exit 2, nothing written)" \
  || no "F: stale-attempt report ⇒ rc $RCV $ERR"
drv "$DRIVER" --result "$(jq -c '. + {attempt: 2}' <<<"$FW_STOP")"
if [ "$(k_field do)" = done ] && [ "$(k_field decision)" = ESCALATED ] && [ "$(k_field message)" = fix_worker_no_push ] \
   && grep -qx '  escalation_cause: other' <<<"$(k_block)" && grep -q 'fix_worker_no_push' "$C/comments.log" \
   && grep -q 'background wait will report' "$C/comments.log"; then
  ok "F: a second stop without a push ⇒ ESCALATED fix_worker_no_push, cause other, the worker's last line in the comment — no third spawn"
else no "F: second worker_stopped ⇒ $(jq -c '{do, decision, message}' <<<"$OUT" 2>/dev/null) cause '$(grep '^  escalation_cause:' <<<"$(k_block)")'"; fi
# the retry is per spawn: a stop, a retry that pushes, then the next round's fix worker stops — it gets its own
# one retry (attempt 2 again), never an ESCALATED carried over from the earlier spawn
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
drv "$DRIVER" --result "$FW_STOP"
drv "$DRIVER" --result '{"pushed": true, "pushed_sha": "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", "self_review": "self_review: ordering — clean"}'
fw_r2="$(k_field what)/$(k_field round)"
[ "$(k_field what)" = "validate findings" ] && drv "$DRIVER" --result "${GOOD//r1-1/r2-1}"
if [ "$fw_r2" = "validate findings/2" ] && [ "$(k_field what)" = "fix worker" ] && [ -z "$(k_field attempt)" ]; then
  drv "$DRIVER" --result "$FW_STOP"
  [ "$(k_field what)" = "fix worker" ] && [ "$(k_field attempt)" = 2 ] \
    && ok "F: a retried worker that pushes resets the count — the next round's stopped worker gets its own retry" \
    || no "F: next-round stop ⇒ $(jq -c '{do, what, attempt, message}' <<<"$OUT" 2>/dev/null) $ERR"
else no "F: pushed retry ⇒ round-2 '$fw_r2' then $(jq -c '{do, what, attempt}' <<<"$OUT" 2>/dev/null) $ERR"; fi
# the head MOVED although the worker reports it stopped without pushing: never guessed — ESCALATED at once
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
printf '0\t*\tpr view * --json headRefOid\t@../_common/head-b.json\n' | cat - "$C/gh.table" > "$C/gh.table.new" && mv "$C/gh.table.new" "$C/gh.table"
drv "$DRIVER" --result "$FW_STOP"
[ "$(k_field decision)" = ESCALATED ] && [ "$(k_field message)" = fix_worker_unreported_push ] \
  && ok "F: worker_stopped but the PR head moved ⇒ ESCALATED fix_worker_unreported_push, no retry" \
  || no "F: moved head ⇒ $(jq -c '{do, what, decision, message}' <<<"$OUT" 2>/dev/null) $ERR"
# the PR head UNREADABLE while a worker_stopped report is taken: fail CLOSED, ESCALATED pr_unreadable (the read is
# retried first, as every PR read is), never a retry spawn
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
printf '1\t*\tpr view * --json headRefOid\t\n' | cat - "$C/gh.table" > "$C/gh.table.new" && mv "$C/gh.table.new" "$C/gh.table"
drv "$DRIVER" --result "$FW_STOP"
[ "$(k_field decision)" = ESCALATED ] && [ "$(k_field message)" = pr_unreadable ] \
  && grep -q 'stopped without a push report and gh pr view could not read the PR head' "$C/comments.log" \
  && ok "F: worker_stopped with the PR head unreadable ⇒ ESCALATED pr_unreadable, no retry spawn" \
  || no "F: unreadable head ⇒ $(jq -c '{do, what, decision, message}' <<<"$OUT" 2>/dev/null) $ERR"
# a REPORTED failure is terminal: push_failed ⇒ ESCALATED with no second fix spawn, and re-sending it changes nothing
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
drv "$DRIVER" --result '{"pushed": false, "push_failed": "remote rejected"}'
fw_n="$(grep -c '"what":"fix worker"' "$C/last.out")"
drv "$DRIVER" --result '{"pushed": false, "push_failed": "remote rejected"}'
if grep -qx '  decision: ESCALATED' <<<"$(k_block)" && [ "$fw_n" = 0 ] && ! grep -q '"what":"fix worker"' "$C/last.out"; then
  ok "F: a worker that REPORTS failure (push_failed) is not retried — ESCALATED, no further fix spawn"
else no "F: push_failed ⇒ block '$(grep '^  decision:' <<<"$(k_block)")' later spawn: $(cat "$C/last.out")"; fi
# report validation: worker_stopped must be one non-empty line
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
s1="$(snapshot)"
drv "$DRIVER" --result '{"pushed": false, "worker_stopped": ""}'
[ "$RCV" = 2 ] && [ -z "$OUT" ] && [ "$(snapshot)" = "$s1" ] && ok "F: an empty worker_stopped is refused, nothing written" \
  || no "F: empty worker_stopped ⇒ rc $RCV $ERR"
# renew answering expired (11): retaken ⇒ the spawn prints; retake refused ⇒ claim_lost before the spawn
setup_case "$FIX/converged-ready"; printf 'renew\t11\texpired holder=loomwright@test/golden\n' > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
[ "$(k_field what)" = "fix worker" ] && [ "$(claim_n take)" = 2 ] && ok "K: renew expired, retake taken ⇒ the fix spawn prints" \
  || no "K: renew expired + retake ⇒ $(jq -c '{do, what, termination_reason}' <<<"$OUT" 2>/dev/null)"
setup_case "$FIX/converged-ready"
printf 'renew\t11\tnot_held holder=loomwright@test/golden\ntake\t0\ttaken holder=loomwright@test/golden\ntake\t10\theld holder=other-bot@studio/pr-dev kind=other\n' > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
[ "$(k_field termination_reason)" = claim_lost ] && ! grep -q '"what":"fix worker"' "$C/last.out" && [ "$(claim_n release)" = 1 ] \
  && ok "K: renew not_held, retake held ⇒ ESCALATED claim_lost before the spawn, released once" \
  || no "K: renew not_held + refused retake ⇒ $(jq -c '{do, what, termination_reason}' <<<"$OUT" 2>/dev/null)"
# renew-if-due held by another on an advancing call ⇒ claim_lost
setup_case "$FIX/converged-ready"; printf 'renew-if-due\t10\theld holder=other-bot@studio/pr-dev kind=other\n' > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(k_field termination_reason)" = claim_lost ] && ok "K: renew-if-due answering held ⇒ ESCALATED claim_lost" \
  || no "K: renew-if-due held ⇒ $(jq -c '{do, termination_reason}' <<<"$OUT" 2>/dev/null)"
# claim_holder_not_in_session with the REAL pr-claim.sh, acme in scope (LOOMWRIGHT_CLAIM_OWNERS=acme — the
# scope is opt-in): an invalid env holder, env mismatch, an invalid flag holder — ESCALATED before any claim read
# or write: no gh call at all (no marker POST, no PR comment). No holder at all is generated (the legs below).
for kv in "invalid-env|other-bot@x/y|" "mismatch|loomwright@b/y|--claim-holder loomwright@a/x" "invalid||--claim-holder other-bot@x/y"; do
  kl="${kv%%|*}"; kr="${kv#*|}"; kh="${kr%%|*}"; kf="${kr#*|}"
  setup_case "$FIX/converged-ready"
  # shellcheck disable=SC2086
  DRV_CLAIM_OWNERS=acme DRV_CLAIM_HOLDER="$kh" drv "$DRIVER" --start drain $kf
  if [ "$(k_field termination_reason)" = claim_holder_not_in_session ] && [ ! -s "$C/calls.log" ] && [ ! -s "$C/comments.log" ] \
     && grep -qx '  claim: holder_not_in_session' <<<"$(k_block)" && grep -qF 'LOOMWRIGHT_CLAIM_HOLDER=loomwright@<host>/<label>' <<<"$(k_field message)" \
     && grep -qF 'dispatch-pr-review.sh' <<<"$(k_field message)"; then
    ok "K: real pr-claim.sh, holder $kl ⇒ ESCALATED claim_holder_not_in_session, no gh call, the message names the fix"
  else no "K: holder $kl ⇒ $(jq -c '{termination_reason, message}' <<<"$OUT" 2>/dev/null) gh calls $(grep -c . "$C/calls.log")"; fi
done
[ "$(jq -r '.flag_claim_holder' "$C_ROOT"/.supervisor/review-heal/*.next-step.json)" = other-bot@x/y ] \
  && ok "K: --claim-holder persists in the sidecar (flag_claim_holder)" || no "K: flag_claim_holder not persisted"
# an interactive session (no --claim-holder, no LOOMWRIGHT_CLAIM_HOLDER): the driver generates a holder for this
# run instead of refusing — no guard call (core has none), no session-check, take with the generated holder, and
# the fix worker's pre-push assert names it as a flag (it is in no env), never as a prefix
setup_case "$FIX/converged-ready"
printf 'holder\t2\tpr-claim: no holder\nholder\t0\tloomwright@test/review-7-a1b2c3\n' > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$GOOD"
KSC="$C_ROOT/.supervisor/review-heal/$(cd "$C_ROOT/.supervisor/review-heal" && ls ./*.next-step.json | head -1)"
if [ "$(jq -r '.what' <<<"$OUT")" = "fix worker" ] && [ "$(claim_n session-check)" = 0 ] && [ "$(claim_n take)" = 1 ] \
   && [ "$(claim_n guard)" = 0 ] && grep -qE "	holder --run-id review-7-[0-9a-f]{6}\$" "$C/claim.log" \
   && [ "$(jq -r '.claim_holder_source' "$KSC")" = generated ] && [ "$(jq -r '.claim_holder' "$KSC")" = loomwright@test/review-7-a1b2c3 ] \
   && [ "$(jq -r '.claim' "$KSC")" = held ] \
   && [ "$(jq -r '.push[1]' <<<"$OUT")" = "bash $HERE/pr-claim.sh assert $PR --holder loomwright@test/review-7-a1b2c3" ] \
   && ! grep -qF 'LOOMWRIGHT_CLAIM_HOLDER=' <<<"$OUT"; then
  ok "K: no holder anywhere ⇒ a generated per-run holder, no guard call: take, no session-check, the assert names it (--holder)"
else no "K: no holder ⇒ $(jq -c '{do, what, termination_reason, push}' <<<"$OUT" 2>/dev/null); claim log: $(cut -f2 "$C/claim.log" | tr '\n' ';')"; fi
# the generation itself failing (holder --run-id exit non-zero, or exit 0 with no line) ⇒ claim_unreadable (fail
# CLOSED), no take, no guard call — never an unclaimed drain
for kg in "holder	2	pr-claim: invalid run id" "holder	0	"; do
  setup_case "$FIX/converged-ready"
  printf 'holder\t2\tpr-claim: no holder\n%s\n' "$kg" > "$C/claim.tsv"
  drv "$DRIVER" --start drain
  if [ "$(k_field termination_reason)" = claim_unreadable ] && grep -qF 'pr-claim.sh holder --run-id exit' <<<"$(k_field message)" \
     && [ "$(claim_n take)" = 0 ] && [ "$(claim_n holder)" = 2 ] && [ "$(claim_n guard)" = 0 ]; then
    ok "K: no holder, generation answer '$(printf '%s' "$kg" | cut -f2- | tr '\t' ' ')' ⇒ claim_unreadable, no take, no guard call"
  else no "K: no holder, generation '$kg' ⇒ $(jq -c '{termination_reason, message}' <<<"$OUT" 2>/dev/null) take $(claim_n take) holder $(claim_n holder) guard $(claim_n guard)"; fi
done
# fail CLOSED on the claim prelude: a scope / holder / session-check / take answer with an exit code the
# contract does not name, or no line where one is owed, ends the run ESCALATED claim_unreadable — never an
# unclaimed drain. <label>|<claim.tsv row>|<expected take calls>|<expected release calls>
for kv in "scope-empty|scope	0	|0|0" "scope-rc126|scope	126	permission denied|0|0" \
          "holder-empty|holder	0	|0|0" "holder-rc127|holder	127	|0|0" \
          "session-check-rc1|session-check	1	denied|0|0" \
          "take-rc3|take	3	what|1|0" "take-empty|take	0	|1|1"; do
  kl="${kv%%|*}"; kr="${kv#*|}"; krow="${kr%%|*}"; kr="${kr#*|}"; kt="${kr%%|*}"; krel="${kr#*|}"
  drive_case claim-unreadable-escalated "$krow"
  if [ "$(k_field termination_reason)" = claim_unreadable ] && [ "$(k_field decision)" = ESCALATED ] \
     && grep -qx '  claim: unreadable' <<<"$(k_block)" && [ "$(claim_n take)" = "$kt" ] && [ "$(claim_n release)" = "$krel" ] \
     && [ ! -s "$C/comments.log" ] && grep -q '^claim_unreadable — ' <<<"$(k_field message)"; then
    ok "K: claim prelude $kl ⇒ ESCALATED claim_unreadable (fail CLOSED), take $kt, release $krel, no PR comment"
  else no "K: claim prelude $kl ⇒ $(jq -c '{decision, termination_reason, message}' <<<"$OUT" 2>/dev/null) take $(claim_n take) release $(claim_n release)"; fi
done
# the run's holder is resolved once and stored; --claim-holder alone (no --start drain) is refused
setup_case "$FIX/converged-ready"; : > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(claim_n holder)" = 1 ] && [ "$(jq -r '.claim_holder' "$C_ROOT"/.supervisor/review-heal/*.next-step.json)" = loomwright@test/golden ] \
  && ok "K: the holder is resolved once per run and stored in the sidecar" || no "K: holder resolved $(claim_n holder) times"
drv "$DRIVER" --claim-outer
[ "$RCV" = 2 ] && grep -qF 'drain flags are taken by --start drain only' <<<"$ERR" && ok "K: --claim-outer without --start drain ⇒ exit 2" \
  || no "K: --claim-outer alone ⇒ rc $RCV"
# the result blocks carrying `claim` pass sidecar-check (v2 here; v1 in test-automate-trail.d)
case "$(bash "$HERE/automate-helpers.sh" sidecar-check "$(ls "$C_ROOT"/.supervisor/review-heal/*.review-heal-result.md | head -n 1)" 2>/dev/null)" in
  ok*) ok "K: an in-scope block (claim: held) passes sidecar-check" ;; *) no "K: an in-scope block fails sidecar-check" ;; esac
# a NEW run over a finished in-scope one never inherits the finished run's holder: `holder` and
# `session-check` answer through the REAL pr-claim.sh (neither makes a GitHub call), the rest through the stub
K_REALCHK="$WORK/claim-realchk"
printf '#!/usr/bin/env bash\ncase "$1" in holder|session-check)\n  printf "%%s\\t%%s\\n" "${LOOMWRIGHT_CLAIM_HOLDER:-unset}" "$*" >> "$RH_CLAIM_LOG"\n  exec bash %q "$@" ;;\nesac\nexec "$K_STUB" "$@"\n' \
  "$HERE/pr-claim.sh" > "$K_REALCHK"; chmod +x "$K_REALCHK"
k_new_run() { # <run-2 session holder or empty> [run-2 drain flags…] — run 1 as loomwright@test/A, finished; then run 2
  local h2="$1"; shift
  setup_case "$FIX/converged-ready"; : > "$C/claim.tsv"
  K_STUB="$C_BIN/claim" DRV_CLAIM_CMD="$K_REALCHK" DRV_CLAIM_HOLDER=loomwright@test/A drv "$DRIVER" --start drain
  K_STUB="$C_BIN/claim" DRV_CLAIM_CMD="$K_REALCHK" DRV_CLAIM_HOLDER=loomwright@test/A drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
  K_RUN1="$(k_field do)"
  K_STUB="$C_BIN/claim" DRV_CLAIM_CMD="$K_REALCHK" DRV_CLAIM_HOLDER="$h2" drv "$DRIVER" --start drain "$@"
}
k_takes() { awk -F'\t' '$2 ~ /^take / {print $1}' "$C/claim.log" | tr '\n' ' '; }
k_new_run loomwright@test/B --claim-holder loomwright@test/B
if [ "$K_RUN1" = done ] && [ "$(k_takes)" = "loomwright@test/A loomwright@test/B " ] \
   && [ "$(jq -r '.claim_holder' "$C_ROOT"/.supervisor/review-heal/*.next-step.json)" = loomwright@test/B ] \
   && [ "$(k_field termination_reason)" != claim_holder_not_in_session ]; then
  ok "K: a new run (session + --claim-holder B) over a finished run of A takes as B, never as A"
else no "K: new run as B over A ⇒ run1 $K_RUN1 takes '$(k_takes)' $(jq -c '{do, termination_reason, message}' <<<"$OUT" 2>/dev/null)"; fi
k_new_run ""
K_GEN="$(jq -r '.claim_holder' "$C_ROOT"/.supervisor/review-heal/*.next-step.json 2>/dev/null)"
if [ "$K_RUN1" = done ] && grep -qE '^loomwright@[^/ ]+/review-7-[0-9a-f]{6}$' <<<"$K_GEN" \
   && [ "$(k_takes)" = "loomwright@test/A $K_GEN " ] \
   && [ "$(jq -r '.claim_holder_source' "$C_ROOT"/.supervisor/review-heal/*.next-step.json)" = generated ] \
   && [ "$(claim_n guard)" = 0 ] && [ "$(claim_n release)" = 1 ]; then
  ok "K: a new run with no session holder over a finished run of A ⇒ the real holder --run-id generates its own ($K_GEN) and takes as it, no guard call (never the stale A)"
else no "K: new run, env unset, over A ⇒ run1 $K_RUN1 takes '$(k_takes)' holder '$K_GEN' $(jq -c '{do, termination_reason}' <<<"$OUT" 2>/dev/null)"; fi
# the postmortem tail's precondition: a run that opened no drain round (a start refusal) requests no postmortem
# and makes no dispatcher call, whatever its decision; a run that opened a round keeps the churn gate unchanged.
# side.log carries one `postmortem <argv>` line per dispatcher call (RH_POSTMORTEM_CMD's recorder).
pm_calls() { grep -c '^postmortem ' "$C/side.log"; }
drive_case claim-holder-not-in-session "session-check	13	session_mismatch session=unset holder=loomwright@test/golden"
if [ "$(k_field decision)" = ESCALATED ] && [ "$(k_field termination_reason)" = claim_holder_not_in_session ] \
   && grep -qx '  rounds: 0' <<<"$(k_block)" && grep -qx '  postmortem_dispatched: false' <<<"$(k_block)" && [ "$(pm_calls)" = 0 ]; then
  ok "PM: a round-0 claim_holder_not_in_session escalation ⇒ postmortem_dispatched: false, no dispatcher call"
else no "PM: round-0 claim_holder_not_in_session ⇒ $(k_block | grep -E '^  (rounds|postmortem_dispatched):' | tr -d '\n') dispatcher calls $(pm_calls)"; fi
# a refusal on a NEW run over a finished one that carries fix cycles past the bar still dispatches nothing
drive_case fix-round-pushed; pm_before="$(pm_calls)"; pm_run1="$(k_field do)"
printf 'session-check\t13\tsession_mismatch session=unset holder=loomwright@test/golden\n' >> "$C/claim.tsv"
drv "$DRIVER" --start drain --postmortem-churn-threshold 0
if [ "$pm_run1" = done ] && [ "$pm_before" = 1 ] && [ "$(k_field termination_reason)" = claim_holder_not_in_session ] \
   && grep -qx '  fix_cycles: 1' <<<"$(k_block)" && grep -qx '  postmortem_dispatched: false' <<<"$(k_block)" && [ "$(pm_calls)" = 1 ]; then
  ok "PM: a refused new run carrying fix_cycles 1 > threshold 0 ⇒ postmortem_dispatched: false, no new dispatcher call"
else no "PM: carried-work refusal ⇒ run1 $pm_run1 calls before $pm_before after $(pm_calls) $(k_block | grep -E '^  (fix_cycles|postmortem_dispatched):' | tr -d '\n')"; fi
# controls: an ESCALATED run that opened a round still dispatches — churned (a fix cycle, bound hit) and 0-fix
for pc in bound-hit-escalated ci-untrusted-escalated; do
  drive_case "$pc"
  if [ "$(k_field decision)" = ESCALATED ] && grep -qx '  postmortem_dispatched: true' <<<"$(k_block)" \
     && [ "$(pm_calls)" = 1 ] && grep -q '^postmortem .* --decision ESCALATED ' "$C/side.log"; then
    ok "PM: control $pc (a round opened, ESCALATED $(k_field termination_reason)) ⇒ postmortem_dispatched: true, one dispatcher call"
  else no "PM: control $pc ⇒ $(k_block | grep '^  postmortem_dispatched:') dispatcher calls $(pm_calls)"; fi
done
# prompt lint (B4 / C1): the fix-worker pre-push assert sentence, the default loop's five calls, no command prefix
CLAIM_ASSERT_SENTENCE='CLAIM: immediately before the push run `bash <plugin root>/scripts/pr-claim.sh assert <pr_url>`; on a non-zero exit do NOT push — answer `{"pushed": false, "push_failed": "claim_lost — <the assert line>"}`.'
CLAIM_FAIL_CLOSED_SENTENCE='A `pr-claim.sh` scope, holder, session-check or take call that is denied, exits with a code not named here, or prints nothing where it owes a line ends the run `ESCALATED` `claim_unreadable` (fail CLOSED) — never an unclaimed loop.'
claim_lint() { # <plugin root> — prints each violation
  local sk="$1/skills/review-heal/SKILL.md" u4 dl c
  u4="$(awk '/^### Step U4 /{f=1} /^### Termination-only severity floor/{f=0} f' "$sk")"
  dl="$(awk '/^## Step 1 /{f=1} /^## Step 3 /{f=0} f' "$sk")"
  grep -qF -- "$CLAIM_ASSERT_SENTENCE" <<<"$u4" || echo "U4 fix-worker prompt lacks the assert sentence"
  grep -qF -- "$CLAIM_ASSERT_SENTENCE" <<<"$dl" || echo "default-loop fix-worker prompt lacks the assert sentence"
  for c in scope holder session-check take renew-if-due release; do
    grep -qF -- "pr-claim.sh $c" <<<"$dl" || echo "default loop lacks pr-claim.sh $c"
  done
  grep -qF -- "$CLAIM_FAIL_CLOSED_SENTENCE" <<<"$dl" || echo "default loop lacks the claim fail-CLOSED sentence"
  grep -qE '^ +termination_reason = claim_lost$' <<<"$dl" || echo "default loop's renew-if-due branch lacks an explicit termination_reason = claim_lost"
  grep -nE "$K_PREFIX_RE" \
    "$1"/skills/review-heal/*.md "$1/agents/review-pr.md" "$1/commands/review-pr.md" 2>/dev/null | sed 's/^/prefix: /'
}
kl="$(claim_lint "$REPO/loomwright")"
[ -z "$kl" ] && ok "K: prompt lint — the assert sentence in both fix-worker prompts, the default loop's claim calls, no LOOMWRIGHT_CLAIM_HOLDER= command prefix" \
  || no "K: prompt lint — $(printf '%s' "$kl" | tr '\n' '|')"
d="$WORK/claim-mut"; rm -rf "$d"; mkdir -p "$d"; cp -R "$REPO/loomwright/skills" "$REPO/loomwright/commands" "$REPO/loomwright/agents" "$d/"
sed 's#^\(.*\)git push origin HEAD:<head_ref> (REGULAR#\1LOOMWRIGHT_CLAIM_HOLDER=x git push origin HEAD:<head_ref> (REGULAR#' "$REPO/loomwright/skills/review-heal/SKILL.md" > "$d/skills/review-heal/SKILL.md"
if cmp -s "$REPO/loomwright/skills/review-heal/SKILL.md" "$d/skills/review-heal/SKILL.md"; then no "K mutation: the prefix mutant is unchanged"
elif grep -q '^prefix: ' <<<"$(claim_lint "$d")"; then ok "K mutation: a LOOMWRIGHT_CLAIM_HOLDER= push prefix in the skill turns the lint red"
else no "K mutation: a LOOMWRIGHT_CLAIM_HOLDER= push prefix left the lint green"; fi
awk '/^## Step 1 /{f=1} /^## Step 3 /{f=0} !(f && /pr-claim\.sh renew-if-due/)' "$REPO/loomwright/skills/review-heal/SKILL.md" > "$d/skills/review-heal/SKILL.md"
if grep -q 'lacks pr-claim.sh renew-if-due' <<<"$(claim_lint "$d")"; then ok "K mutation: deleting the default loop's renew-if-due line turns the lint red"
else no "K mutation: deleting the default loop's renew-if-due line left the lint green"; fi
sed 's/ or prints nothing where it owes a line ends the run / ends the run /' "$REPO/loomwright/skills/review-heal/SKILL.md" > "$d/skills/review-heal/SKILL.md"
if cmp -s "$REPO/loomwright/skills/review-heal/SKILL.md" "$d/skills/review-heal/SKILL.md"; then no "K mutation: the fail-CLOSED mutant is unchanged"
elif grep -q 'lacks the claim fail-CLOSED sentence' <<<"$(claim_lint "$d")"; then ok "K mutation: weakening the default loop's claim fail-CLOSED sentence turns the lint red"
else no "K mutation: weakening the claim fail-CLOSED sentence left the lint green"; fi
# NETWORK (automate-followups/41; run automate-2026-12-17-202218 lane L6, PR #1253). The adapter retries a transient
# GitHub error itself (the claim helper's suite test-pr-claim.sh, legs N1–N6); a renew still unreadable after that is the L6 case: the
# drain ends ESCALATED claim_lost as before, but its cause is `network`, the failing step and the error line named.
L6_LINE='unreadable reason=error connecting to api.github.com'
setup_case "$FIX/converged-ready"; printf 'renew-if-due\t12\t%s\n' "$L6_LINE" > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
if [ "$(k_field termination_reason)" = claim_lost ] && grep -qx '  escalation_cause: network' <<<"$(k_block)" \
   && grep -qx '  escalation_check: "pr-claim.sh renew-if-due"' <<<"$(k_block)" \
   && grep -qF "  escalation_error: \"claim_lost — pr-claim.sh renew-if-due exit 12: $L6_LINE; nothing more is pushed\"" <<<"$(k_block)" \
   && [ "$(claim_n release)" = 1 ] && ! grep -q 'review-heal drain ESCALATED' "$C/comments.log"; then
  ok "N: L6 — renew-if-due unreadable (error connecting to api.github.com) ⇒ claim_lost, escalation_cause network, step + error named, released once, no PR comment"
else no "N: L6 renew-if-due unreadable ⇒ $(jq -c '{termination_reason}' <<<"$OUT" 2>/dev/null) block: $(k_block | grep -E 'escalation_(cause|check|error)')"; fi
# a refusal that is NOT a network error keeps cause `other` (the mutation control for 'every exit 12 is network')
setup_case "$FIX/converged-ready"; printf 'renew-if-due\t12\tunreadable reason=gh: HTTP 403: Resource not accessible\n' > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
grep -qx '  escalation_cause: other' <<<"$(k_block)" && ! grep -q 'escalation_error' <<<"$(k_block)" \
  && ok "N: renew-if-due unreadable with HTTP 403 ⇒ cause other, no escalation_error line (byte-shape of today)" \
  || no "N: HTTP 403 unreadable ⇒ $(k_block | grep -E 'escalation_')"
# exit 10 (another holder) on a renew stays an immediate stop with cause other, whatever the line says
setup_case "$FIX/converged-ready"; printf 'renew-if-due\t10\theld holder=other-bot@studio/pr-dev kind=other reason=error connecting to x\n' > "$C/claim.tsv"
drv "$DRIVER" --start drain; drv "$DRIVER" --result-file "$FIX/converged-ready/report-1.json"
[ "$(k_field termination_reason)" = claim_lost ] && grep -qx '  escalation_cause: other' <<<"$(k_block)" \
  && ok "N: renew-if-due held by another (exit 10) ⇒ claim_lost, cause other, never network" \
  || no "N: exit 10 ⇒ $(k_block | grep -E 'termination|escalation_cause')"
# the fix worker's pre-push assert refused on the network ⇒ network too (its line is the worker's push_failed)
setup_case "$FIX/converged-ready"; : > "$C/claim.tsv"
DRV_CLAIM_HOLDER=loomwright@test/k drv "$DRIVER" --start drain; DRV_CLAIM_HOLDER=loomwright@test/k drv "$DRIVER" --result "$GOOD"
DRV_CLAIM_HOLDER=loomwright@test/k drv "$DRIVER" --result "{\"pushed\": false, \"push_failed\": \"claim_lost — $L6_LINE\"}"
grep -qx '  escalation_cause: network' <<<"$(k_block)" && grep -qx '  escalation_check: "pr-claim.sh assert"' <<<"$(k_block)" \
  && ok "N: the worker's assert unreadable on the network ⇒ cause network, step pr-claim.sh assert" \
  || no "N: worker assert network ⇒ $(k_block | grep -E 'escalation_')"
