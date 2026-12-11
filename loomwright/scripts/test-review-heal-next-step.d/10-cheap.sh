declare -F setup_case >/dev/null && [ -n "${WORK:-}" ] && [ -d "$WORK" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-review-heal-next-step.sh, never standalone (its cases need the suite's \$WORK)" >&2; exit 2; }
# --------------------------------------------------------------------------------------
# C — the cost profile (--cheap)
# --------------------------------------------------------------------------------------
echo "C: cost profile (--cheap)"
# B4: every instruction the no-flag legs above printed carries no model key
bad="$(jq -c 'select(has("model")) | {step, what}' "$EMITTED" 2>/dev/null | sort -u)"
[ -z "$bad" ] && ok "C: without --cheap no printed instruction carries a model key" || no "C: a no-flag instruction carries model: $bad"
leg_c "$DRIVER" || true
# B7: an unknown cost flag is refused by the existing unknown-option error; --cheap is a --start drain flag only
setup_case "$FIX/converged-ready"
drv "$DRIVER" --start drain --cheaper
[ "$RCV" = 2 ] && [ -z "$OUT" ] && grep -qxF "review-heal-next-step: unknown option '--cheaper'" <<<"$ERR" && [ ! -e "$C_ROOT/.supervisor" ] \
  && ok "C: --cheaper ⇒ exit 2 unknown option, nothing printed or written" || no "C: --cheaper ⇒ rc $RCV stderr '${ERR:0:100}'"
drv "$DRIVER" --cheap
[ "$RCV" = 2 ] && [ -z "$OUT" ] && grep -qF 'drain flags are taken by --start drain only' <<<"$ERR" && [ ! -e "$C_ROOT/.supervisor" ] \
  && ok "C: --cheap without --start drain ⇒ exit 2, nothing written" || no "C: --cheap alone ⇒ rc $RCV stderr '${ERR:0:100}'"
# the executor prose that passes the key on — one literal per surface (path relative to the plugin root)
CHEAP_PINS="$(cat <<'CHEAP_PINS_EOF'
skills/review-heal/SKILL.md	    model: @ALIAS@,                 # only under /review-pr --cheap (the reviewer); omit the key otherwise
skills/review-heal/SKILL.md	    model: @ALIAS@,                 # only under /review-pr --cheap (the fix worker); omit the key otherwise
skills/review-heal/SKILL.md	`--cheap` is N/A on the `lens-run.sh` path (a Bash shell-out, not a Task spawn).
skills/review-heal/SKILL.md	`--no-auto-postmortem`, `--postmortem-churn-threshold`, `--cheap`), then one awaited Bash call
skills/review-heal/SKILL.md	**Cost profile.** When the `fix worker` instruction carries `model` (`/review-pr --cheap`), pass it as the Task call's `model`
skills/review-heal/fallback-review.md	passing the instruction's `model` to every Task call this seat makes when the instruction carries one (`/review-pr --cheap`); the `lens-run.sh` path ignores it
commands/review-pr.md	| `--cheap` | No | off | Cost profile for BOTH loops
docs/result-schemas/review-heal-next-step.md	[--postmortem-churn-threshold N] [--cheap]
docs/ARCHITECTURE_CONTRACTS.md	A second entry point, `/review-pr --cheap`, covers the three `review-pr-*` rows
docs/ARCHITECTURE_CONTRACTS.md	| review-pr-reviewer (code-reviewer, default `/review-pr` loop) | inherit | **sonnet** under `/review-pr --cheap`
docs/ARCHITECTURE_CONTRACTS.md	| review-pr-fix-worker (general-purpose, default loop and `--until-mergeable` drain) | inherit | **sonnet** under `/review-pr --cheap`
docs/ARCHITECTURE_CONTRACTS.md	| review-pr-fallback-review (code-reviewer, the drain's Earned Fallback Review) | inherit | **sonnet** under `/review-pr --cheap`
CHEAP_PINS_EOF
)"
CHEAP_ALIAS='"sonnet"'   # the one model-alias literal of the pins (@ALIAS@ above)
cheap_pins_missing() { # <plugin root>
  local f lit
  while IFS='	' read -r f lit; do
    [ -n "$f" ] || continue
    lit="${lit//@ALIAS@/$CHEAP_ALIAS}"
    grep -qF -- "$lit" "$1/$f" 2>/dev/null || printf '%s: %s\n' "$f" "$lit"
  done <<<"$CHEAP_PINS"
}
miss="$(cheap_pins_missing "$REPO/loomwright")"
[ -z "$miss" ] && ok "C: all $(printf '%s\n' "$CHEAP_PINS" | grep -c .) --cheap prose pins present" || no "C: --cheap prose missing — $(printf '%s' "$miss" | head -n 3 | tr '\n' '|')"
# mutation control: the default loop's reviewer model line deleted from a scratch copy turns the pin red
d="$WORK/cheap-mut"; rm -rf "$d"; mkdir -p "$d"; cp -R "$REPO/loomwright/skills" "$REPO/loomwright/commands" "$REPO/loomwright/docs" "$d/"
grep -vF -- '# only under /review-pr --cheap (the reviewer)' "$REPO/loomwright/skills/review-heal/SKILL.md" > "$d/skills/review-heal/SKILL.md"
if [ ! -s "$d/skills/review-heal/SKILL.md" ] || cmp -s "$REPO/loomwright/skills/review-heal/SKILL.md" "$d/skills/review-heal/SKILL.md"; then
  no "C mutation: the reviewer-line mutant is empty or unchanged"
elif [ -n "$(cheap_pins_missing "$d")" ]; then ok "C mutation: deleting the default loop's reviewer model line turns the pin red"
else no "C mutation: deleting the default loop's reviewer model line left the pin green"; fi
