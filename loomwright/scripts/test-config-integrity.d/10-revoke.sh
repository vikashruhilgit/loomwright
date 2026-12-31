# test-config-integrity.d/10-revoke.sh — `revoke`: the setup approval turned off again (config-integrity.d/owner.sh)
declare -F new_case >/dev/null && [ -n "${TMP:-}" ] && [ -d "$TMP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh, never standalone (it shares that runner's helpers and counters)" >&2; exit 2; }
# Sourced by test-config-integrity.sh; shares its helpers (00-shared.sh, 00-studio.sh) and counters. Never run standalone.
#
#   V1  the owner's press through the Studio kernel: one JSON line, the file moved whole, `check` reads absent, the
#       copies stay, and a new approve works
#   V2  every other caller is refused and the approval stays in force; the owner's terminal, a dry run
#   V3  nothing to revoke is an answer, not a failure
#   V4  anything else in the approved file's place is left alone (a symlink, a folder, a file that is no approval)
#   V5  a move that fails leaves the approval in force; an older revoked file is never written over
#   V6  the lock of `approve`, and a check that is running meanwhile
#   V7  usage
#   VM  each guard taken out, and the case that then fails
. "$HERE/test-config-integrity.d/00-studio.sh"

rv_studio() { st revoke --confirm --owner-host studio; }
rv_term() { EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"; ci "$FLOOR" revoke "$@"; EXTRA_ENV=""; }
OLD() { find "$UDIR" -maxdepth 1 -name 'approved-config.revoked-*' 2>/dev/null; }
# rv_case — an approved setup, the honest process picture; AF0 = the approved bytes, U0 = every file under the user dir.
rv_case() { fx_case; printf 'Answer in plain words.\n' > "$(UM)"; procs_studio; fx_approve --confirm; AF0="$(cat "$(AF)")"; U0="$(ust)"; }
# in_force <label> <why> — the call just made was refused for that reason and changed no file.
in_force() {
  eq "$1: refused ($2), one JSON line" "1 refused $2 null 1" "$RC $(jf '"\(.status) \(.why) \(.moved_to)"') $(printf '%s\n' "$OUT" | grep -c .)"
  eq "$1: the approval stays in force, byte for byte" "$U0" "$(ust)"
}

echo "== revoke V1: the owner's press, through the Studio kernel"
rv_case; COPIES="$(find "$UDIR/config-integrity.d" -type f | env LC_ALL=C sort)"; WHEN="$(jq -r .approved_at "$(AF)")"
fx_check; eq "V1 fixture: the approval is in force" "match 0" "$(jf .status) $RC"
rv_studio
eq "V1 exit 0, one JSON line" "0 1" "$RC $(printf '%s\n' "$OUT" | grep -c .)"
eq "V1 the answer" "1 revoked null $WHEN 1 true" "$(jf '"\(.schema_version) \(.status) \(.why) \(.approved_at) \(.projects) \(.revoked_at | test("^20"))"')"
eq "V1 it names where the old file is" "$(OLD)" "$(jf .moved_to)"
eq "V1 the old file is whole, still private" "$AF0 -rw-------" "$(cat "$(OLD)") $(ls -l "$(OLD)" | cut -c1-10)"
[ ! -e "$(AF)" ] && ok "V1 no approved file is left" || no "V1 the approved file is still there"
eq "V1 the text copies stay" "$COPIES" "$(find "$UDIR/config-integrity.d" -type f | env LC_ALL=C sort)"
[ -n "$COPIES" ] && ok "V1 fixture: there were copies" || no "V1 no copies were stored"
printf 'changed later\n' >> "$(UM)"; fx_check
eq "V1 check reads absent, a changed setup refuses nothing" "absent 0 absent" "$(jf .status) $RC $(jf .approved_file)"
ID="$(review_id)"; st_ok "$ID"; eq "V1 it can be approved again" "0 approved" "$RC $(jf .status)"
fx_check; eq "V1 ...and is in force again" "match 0" "$(jf .status) $RC"
argv_only_version V1

echo "== revoke V2: who may call it"
rv_case
EXTRA_ENV="$SESSION_ON"; rv_studio; in_force "V2 inside a session" in_session
has "V2 inside a session: said on stderr" "$ERR" config_write_needs_owner_host
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty $SESSION_ON"; ci "$FLOOR" revoke --confirm; EXTRA_ENV=""
in_force "V2 the terminal form inside a session" in_session
has "V2 the terminal form inside a session: said on stderr" "$ERR" config_write_needs_owner_terminal
ci "$FLOOR" revoke --confirm; in_force "V2 the terminal form without a terminal (a lane, a script)" not_owner_terminal
procs "$KL"'  600   500 /Users/o/.local/bin/claude\n  601   600 /bin/zsh\n@SELF@   601 bash\n' 600 'claude --resume x' 601 '/bin/zsh -c x'
rv_studio; in_force "V2 a session the kernel started" claude_ancestor
procs "$KL"'@SELF@     1 bash\n'; rv_studio; in_force "V2 detached from whatever started it" not_studio
procs "$KL"'  600   500 git\n@SELF@   600 bash\n' 600 'git commit'; rv_studio; in_force "V2 a git hook under the kernel" not_studio
procs_studio; rm -f "$SHAM/p/kernel"; rv_studio; in_force "V2 no Studio service" caller_unreadable
procs_studio; CI="$FX_OWN_BEFORE/scripts/config-integrity.sh"; rv_studio; CI="$REAL_CI"
eq "V2 the shipped file, the real process list: refused, still in force" "1 refused $U0" "$RC $(jf .status) $(ust)"
rv_term; eq "V2 the terminal form without --confirm says what it would do" "0 would_revoke null 1" "$RC $(jf '"\(.status) \(.moved_to) \(.projects)"')"
eq "V2 ...and changes nothing" "$U0" "$(ust)"
rv_term --confirm; eq "V2 the owner's own terminal" "0 revoked $(OLD)" "$RC $(jf '"\(.status) \(.moved_to)"')"
has "V2 ...it also says so in words" "$ERR" "every project"

echo "== revoke V3: nothing to revoke"
rv_studio; eq "V3 a second press" "0 nothing_to_revoke null null null" "$RC $(jf '"\(.status) \(.why) \(.moved_to) \(.projects)"')"
eq "V3 ...the first old file stays as it was" "$AF0" "$(cat "$(OLD)")"
new_case; procs_studio; rv_studio; eq "V3 a computer that never approved anything" "0 nothing_to_revoke " "$RC $(jf .status) $(ust)"
new_case; rv_term; eq "V3 ...without --confirm, and it creates nothing" "0 nothing_to_revoke none" "$RC $(jf .status) $([ -e "$UDIR" ] && echo made || echo none)"

echo "== revoke V4: something else in its place"
rv_case; mv "$(AF)" "$TMP/elsewhere$N.json"; ln -s "$TMP/elsewhere$N.json" "$(AF)"; U0="$(ust)"
rv_studio; in_force "V4 a symlink to a good approval" approved_file_not_regular
eq "V4 ...the link and what it points to are left alone" "$TMP/elsewhere$N.json $AF0" "$(readlink "$(AF)") $(cat "$TMP/elsewhere$N.json")"
rm "$(AF)"; ln -s "$TMP/nowhere$N" "$(AF)"; rv_studio; in_force "V4 a dangling symlink" approved_file_not_regular
rm "$(AF)"; mkdir "$(AF)"; rv_studio; in_force "V4 a folder" approved_file_not_regular
rmdir "$(AF)"
for bad in 'not json' '{"schema_version":2}' '[]' ''; do
  printf '%s' "$bad" > "$(AF)"; U0="$(ust)"; rv_studio; in_force "V4 a file that is no approval ($bad)" approved_file_unreadable
done

echo "== revoke V5: a move that fails, and an older revoked file"
rv_case; chmod 500 "$UDIR"
if [ "$(id -u)" = 0 ]; then ok "V5 skipped as root (a folder's mode binds nobody)"; else rv_studio; in_force "V5 the folder cannot be written" move_failed; fi
chmod 700 "$UDIR"; fx_check; eq "V5 ...and check still judges by it" "match 0" "$(jf .status) $RC"
# The clock is held still, so both revokes want one name; the second must take another.
printf '#!/bin/sh\necho 2027-01-01T00:00:00Z\n' > "$BIN/date"; chmod +x "$BIN/date"
rv_studio; A1="$(OLD)"; S1="$RC $(jf .status)"; fx_approve --confirm; AF1="$(cat "$(AF)")"; mkdir -p "$TMP/trap$N"
ln -s "$TMP/trap$N" "$UDIR/$(basename "$A1" .json)-1.json"   # …and a link to a folder sits on the name after it
rv_studio; rm -f "${BIN:?}/date"
eq "V5 two revokes in one second both land" "0 revoked 0 revoked" "$S1 $RC $(jf .status)"
eq "V5 ...the first old file is not written over" "$AF0" "$(cat "$A1")"
eq "V5 ...the second is a file of its own, beside it" "$AF1 $UDIR" "$(cat "$(jf .moved_to)") $(dirname "$(jf .moved_to)")"
eq "V5 ...and nothing went through the link" "" "$(ls "$TMP/trap$N")"

echo "== revoke V6: beside an approve, beside a check"
sed 's/^CI_LOCK_WAIT_S=60$/CI_LOCK_WAIT_S=1/' "$OWN" > "$TMP/owner.short" && cp "$OWN" "$TMP/owner.keep" && cp "$TMP/owner.short" "$OWN"
rv_case; rm -f "$TMP/held"
perl -e 'use Fcntl ":flock"; open(my $f, ">>", $ARGV[0]) or exit 1; flock($f, LOCK_EX) or exit 1; open(my $r, ">", $ARGV[1]); close $r; sleep 60' "$UDIR/.approved-config.lock" "$TMP/held" & HP=$!
. "$HERE/wait-lib.sh"; WAIT_LIB_WHAT="the lock holder" wait_for_cmd 10 test -e "$TMP/held" || no "V6 the lock holder never started"
rv_studio; in_force "V6 while an approve holds the lock" busy
kill -9 "$HP" 2>/dev/null; wait "$HP" 2>/dev/null
rv_studio; eq "V6 once it is free" "0 revoked" "$RC $(jf .status)"
cp "$TMP/owner.keep" "$OWN"
# check_meanwhile — the approval is moved aside after `check` has read it (its `claude --version` comes next).
check_meanwhile() {
  rv_case; printf 'changed\n' >> "$(UM)"; cp "$BIN/claude" "$TMP/claude.keep"
  printf '#!/bin/sh\n[ ! -e "%s" ] || mv "%s" "%s"\nexec bash "%s" "$@"\n' "$(AF)" "$(AF)" "$UDIR/gone.json" "$TMP/claude.keep" > "$BIN/claude"
  fx_check; cp "$TMP/claude.keep" "$BIN/claude"
}
check_meanwhile
eq "V6 a check that is running when it is revoked answers absent, no finding left over" "absent 0 absent 0 not_checked" \
  "$(jf .status) $RC $(jf '"\(.approved_file) \(.items | length) \(.legs.instructions.status)"')"
[ -e "$UDIR/gone.json" ] && ok "V6 fixture: it was moved while the check ran" || no "V6 fixture: nothing was moved"

echo "== revoke V7: usage"
rv_case
v7() { local l="$1"; shift; st "$@"; eq "V7 $l: exit 2, no document, nothing changed" "2  $U0" "$RC $OUT $(ust)"; }
v7 "the host form without --confirm" revoke --owner-host studio
v7 "another host" revoke --confirm --owner-host other
v7 "--project (it is never one project's)" revoke --confirm --owner-host studio --project "$R"
v7 "an unknown word" revoke now

echo "== revoke mutations"
OP=config-integrity.d/owner.sh
# PV = `kept` while the approval is in force and nothing else was touched.
kept_or() { rv_studio; [ "$(ust)" = "$U0" ] && [ "$RC" = 1 ] && PV=kept || PV=changed; }
q_caller() { rv_case; procs "$KL"'@SELF@     1 bash\n'; kept_or; }
q_term() { rv_case; ci "$FLOOR" revoke --confirm; [ "$(ust)" = "$U0" ] && PV=kept || PV=changed; }
q_link() { rv_case; mv "$(AF)" "$TMP/el$N.json"; ln -s "$TMP/el$N.json" "$(AF)"; rv_studio; [ -L "$(AF)" ] && PV=kept || PV=changed; }
q_bad() { rv_case; printf '{"schema_version":2}' > "$(AF)"; U0="$(ust)"; kept_or; }
q_lock() {
  rv_case; rm -f "$TMP/held"
  perl -e 'use Fcntl ":flock"; open(my $f, ">>", $ARGV[0]) or exit 1; flock($f, LOCK_EX) or exit 1; open(my $r, ">", $ARGV[1]); close $r; sleep 4' "$UDIR/.approved-config.lock" "$TMP/held" & HP=$!
  WAIT_LIB_WHAT="the lock holder" wait_for_cmd 10 test -e "$TMP/held"
  rv_studio; kill -0 "$HP" 2>/dev/null && PV=early || PV=waited; kill "$HP" 2>/dev/null; wait "$HP" 2>/dev/null
}
q_mid() { check_meanwhile; PV="$(jf .status)"; }
mutant v-caller "$OP" 'ci_owner_studio || { _ci_approve_no "$CI_OT_TOKEN" "config_write_needs_owner_host: revoke' 'true || { _ci_approve_no "$CI_OT_TOKEN" "config_write_needs_owner_host: revoke'
mut_kill "revoke: the caller not looked at" q_caller kept
mutant v-term "$OP" '[ "$confirm" = 1 ] && ! ci_owner_terminal' 'false'
mut_kill "revoke: no terminal needed" q_term kept
mutant v-link "$OP" '[ -L "$f" ] ||' 'false ||' 'exit 3 if -l $f;' ''
mut_kill "revoke: a symlink moved" q_link kept
mutant v-bad "$OP" 'malformed|unreadable) _ci_approve_no approved_file_unreadable "revoke' 'never) _ci_approve_no approved_file_unreadable "revoke'
mut_kill "revoke: a file it does not know moved" q_bad kept
mutant v-lock "$OP" '    ci_approve_lock; rc=$?' '    rc=0'
mut_kill "revoke: no lock" q_lock waited
mutant v-mid config-integrity.sh 'if [ "$CI_APPROVED" = present ] && [ ! -e "$CI_APPROVED_FILE" ]' 'if false && [ ! -e "$CI_APPROVED_FILE" ]'
mut_kill "a revoke during a check not seen" q_mid absent
studio_end
