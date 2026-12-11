declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# P — prose pins (automate-speed/12 AC6): every review-heal inventory row that stays in prose and names this
# test in its test cell has its rule text pinned here, literally (a q: row's anchor; an h: row's heading
# plus the first body line under it), so deleting the rule's text from its file turns this leg red. The
# table is this test's own copy — it does not read the inventory to decide what to check. A second
# check reads the inventory the other way: a prose/global row naming this test with no pin here is red
# (the inventory cannot claim a pin that does not exist). Rows homed on a driver step are pinned by the
# legs above (G/A/S/R/W/B), not here.
# --------------------------------------------------------------------------------------
echo "T: transient reads and restarts"
if leg_t_retry "$DRIVER"; then ok "T: one failed head read is retried; the drain reaches round 2 with no comment"
else no "T: one failed head read ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null), comments: $(head -n 1 "$C/comments.log")"; fi
# the same failure at the very first read, and on the base / head read at start
setup_case "$FIX/fix-round-pushed"; gh_fail_once() { { sed -n 1p "$C/gh.table"; printf '1\t1\t%s\t\n' "$1"; sed '1d' "$C/gh.table"; } > "$C/gh.t" && mv "$C/gh.t" "$C/gh.table"; }
gh_fail_once 'pr view * --json baseRefName,headRefName,isCrossRepository'; drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "validate findings" ] && ok "T: one failed base / head read at start is retried" \
  || no "T: start read ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
setup_case "$FIX/fix-round-pushed"; gh_fail_once 'api graphql *'; drv "$DRIVER" --start drain
[ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "validate findings" ] && ok "T: one failed channel read through drain-gh-read.sh is retried" \
  || no "T: channel read ⇒ $(printf '%s' "$OUT" | jq -c '{do, what, message}' 2>/dev/null)"
# a read that keeps failing still fails CLOSED, and the comment says why
setup_case "$FIX/fix-round-pushed"; t_insert_fail '*'
printf 'HTTP 502: Bad Gateway (https://api.github.com/graphql)\nsecond line\n' > "$C/gh.stderr"
t_r1 "$DRIVER"
T_READS="$(grep -c -- '--json headRefOid' "$C/calls.log")"
if [ "$(printf '%s' "$OUT" | jq -r '.decision')" = ESCALATED ] && [ "$(printf '%s' "$OUT" | jq -r '.message')" = pr_unreadable ] \
   && [ "$T_READS" = 4 ] && grep -qF 'could not read the PR head (last error: HTTP 502: Bad Gateway (https://api.github.com/graphql))' "$C/comments.log" \
   && ! grep -qF 'second line' "$C/comments.log"; then ok "T: a head read that keeps failing ends ESCALATED pr_unreadable after 3 tries, the comment naming gh's error"
else no "T: persistent failure ⇒ $(printf '%s' "$OUT" | jq -c '{decision, message}' 2>/dev/null), reads $T_READS, comment $(head -n 3 "$C/comments.log")"; fi
if leg_t_restart "$DRIVER"; then ok "T: a restart over a finished run carries its fix into the block, on a fresh ledger"
else no "T: restart block: $(printf '%s' "${T_BLOCK:-$OUT}" | grep -E 'decision|issues_fixed|fix_cycles|rounds:|prior_runs' | tr -s ' ' | tr '\n' ';')"; fi
printf '%s\n' "$T_BLOCK" > "$C/t.result.md"
T_SC="$(bash "$HERE/automate-helpers.sh" sidecar-check "$C/t.result.md" 2>/dev/null)"; case "$T_SC" in ok*) ok "T: a block with prior_runs passes sidecar-check" ;; *) no "T: a block with prior_runs: $T_SC" ;; esac
drv "$DRIVER" --start drain; drv "$DRIVER" --result "$T_DISMISS"
T_BLOCK="$(b_block)"
grep -qx '  prior_runs: 2' <<<"$T_BLOCK" && grep -qx '  fix_cycles: 1' <<<"$T_BLOCK" && grep -qx '  rounds: 3' <<<"$T_BLOCK" \
  && ok "T: a third run keeps adding up" || no "T: third run: $(printf '%s' "$T_BLOCK" | grep -E 'fix_cycles|rounds:|prior_runs' | tr -s ' ' | tr '\n' ';')"
