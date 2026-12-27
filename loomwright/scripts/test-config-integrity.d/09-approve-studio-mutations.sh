# test-config-integrity.d/09-approve-studio-mutations.sh — each guard of `approve --owner-host studio` taken out of a
declare -F new_case >/dev/null && [ -n "${TMP:-}" ] && [ -d "$TMP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh, never standalone (it shares that runner's helpers and counters)" >&2; exit 2; }
# copy, and the case of 08-approve-studio.sh that then fails. Sourced by test-config-integrity.sh in a pool group of its
# own; shares its helpers and counters. Never run standalone.
. "$HERE/test-config-integrity.d/00-studio.sh"

echo "== studio mutations"
# refused_or — PV for a call that must be refused: `kept` when nothing was approved.
refused_or() { st_ok "$ID"; if [ "$RC" = 1 ] && [ ! -e "$(AF)" ]; then PV=kept; else PV=approved; fi; }
p_session() { st_case; EXTRA_ENV="$SESSION_ON"; refused_or; EXTRA_ENV=""; }
p_claude() { st_case; procs "    1     0 /sbin/launchd\n  700     1 /x/claude\n  500   700 /opt/node/bin/node\n@SELF@   500 bash\n" 700 '/x/claude -p'; refused_or; }
p_detached() { st_case; procs "$KL"'@SELF@     1 bash\n'; refused_or; }
p_unread() { st_case; rm -f "$SHAM/p/args.500"; refused_or; }
p_nokernel() { st_case; rm -f "$SHAM/p/kernel"; refused_or; }
p_after() { st_case; printf 'slipped in\n' >> "$(UM)"; refused_or; }
p_copy() { st_case; moving_file; refused_or; rm -f "${BIN:?}/cat"; }
p_both() { both_at_once; PV="$KEYS"; }
p_memory() { st_case; fx_approve --confirm; M6="$(memrec)"; printf 'n\n' >> "$(MEM)"; printf 'x\n' >> "$(UM)"; ID="$(review_id)"; st_ok "$ID"; [ "$M6" = "$(memrec)" ] && PV=kept || PV=moved; }
OP=config-integrity.d/owner.sh
mutant s-session "$OP" 'if [ -n "${!CI_SESSION_ENV:-}" ]; then' 'if false; then'
mut_kill "the session variable not looked at" p_session kept
mutant s-claude "$OP" 'if _ci_owner_is_claude "$name" "$args"; then' 'if false; then'
mut_kill "a Claude process above not looked for" p_claude kept
mutant s-parent "$OP" 'if [ "$parent" != "$kernel" ]; then' 'if false; then'
mut_kill "any parent accepted" p_detached kept
mutant s-unread "$OP" '&& [ -n "$args" ] || return 1' '|| :'
mut_kill "an unreadable process read as harmless" p_unread kept
mutant s-nokernel "$OP" 'no running Studio service was found"; return 1 ;;' 'no running Studio service was found"; kernel="$parent" ;;'
mut_kill "no Studio service read as fine" p_nokernel kept
mutant s-expect config-integrity.sh 'ci_expect_ok "$expect" "$root" "$key" ||' 'true ||'
mut_kill "the fingerprint not compared" p_after kept
mutant s-copy config-integrity.d/instructions.sh 'cmp -s "$T/bs" "$T/bh"' 'true'
mut_kill "the copied bytes not checked" p_copy kept
mutant s-lock config-integrity.sh '    ci_approve_lock
' '    true
'
mut_kill "no lock" p_both "2 2"
mutant s-memory config-integrity.sh 'ci_instr_drop_unreviewed ||' 'true ||'
mut_kill "auto memory approved unseen" p_memory kept
studio_end
