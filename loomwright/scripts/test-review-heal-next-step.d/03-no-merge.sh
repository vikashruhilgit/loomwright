declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# S — no merge, no force
# --------------------------------------------------------------------------------------
echo "S: no merge / no force"
if leg_s "$DRIVER" "$EMITTED"; then ok "S: no instruction / driver line carries a merge command or --force; no new invariant surface"
else no "S: $LEG_MSG"; fi
if grep -qx 'git push origin HEAD:feature/widget-config' < <(grep -h '"what":"fix worker"' "$EMITTED" | jq -r '.push[-1]'); then
  ok "S: the fix worker's push is the regular explicit-refspec push"
else no "S: the fix worker's push line is not git push origin HEAD:<head_ref>"; fi
