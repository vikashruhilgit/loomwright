# test-config-integrity.d/08-approve-studio.sh — `approve --confirm --owner-host studio --expect <review_id>`
declare -F new_case >/dev/null && [ -n "${TMP:-}" ] && [ -d "$TMP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh, never standalone (it shares that runner's helpers and counters)" >&2; exit 2; }
# (config-integrity.d/owner.sh). Sourced by test-config-integrity.sh in a pool group of its own; shares its helpers
# (00-shared.sh's fx_case / jedit / mutant / mut_kill) and counters. Never run standalone.
#
#   S1  the Studio kernel approves what the owner was shown: recorded, one JSON line, `check` then reads match
#   S2  every caller that is not the Studio kernel is refused, each WITH a matching review_id; nothing is written
#   S3  the shipped file, with the real process list: this test is not Studio, so it is refused
#   S4  a setup that is not the reviewed one approves nothing: a wrong id, a file moved after the review, a file
#       moved while it was being copied
#   S5  two approves at once both land; one that cannot get the lock refuses
#   S6  what `review` does not cover keeps its approved part; what cannot be approved is named
#   S7  usage, and the terminal approve is as strict as before
# The mutations (each guard taken out, and the case that then fails) are 09-approve-studio-mutations.sh.
. "$HERE/test-config-integrity.d/00-studio.sh"

echo "== studio S1: the owner's press, through the Studio kernel"
st_case; st_ok "$ID"
eq "S1 exit 0, one JSON line" "0 1" "$RC $(printf '%s\n' "$OUT" | grep -c .)"
eq "S1 the answer" "1 approved null true $(repo_key)" "$(jf '"\(.schema_version) \(.status) \(.why) \(.review_id == "'"$ID"'") \(.repo_key)"')"
eq "S1 it counts what it recorded" true "$(jf '.counts.new > 3 and .counts.changed == 0 and .cannot_approve == []')"
eq "S1 the record: who, by which path, which review" "owner studio $ID true" \
  "$(jq -r --arg k "$(repo_key)" '.approvals[$k] | "\(.by) \(.via) \(.review_id) \(.at | test("^20"))"' "$(AF)")"
eq "S1 mode 0600" "-rw-------" "$(ls -l "$(AF)" | cut -c1-10)"
fx_check; eq "S1 check then reads match" "match 0" "$(jf .status) $RC"
st_ok "$ID"; eq "S1 a second press: nothing to write" "0 unchanged null" "$RC $(jf '"\(.status) \(.approved_at)"')"
argv_only_version S1

echo "== studio S2: every other caller, each with a matching review_id"
# no2 <token> <label> — the call just made was refused for that reason and left every approved byte as it was.
no2() {
  eq "S2 $2: refused ($1)" "1 refused $1" "$RC $(jf '"\(.status) \(.why)"')"
  has "S2 $2: said on stderr" "$ERR" config_write_needs_owner_host
  eq "S2 $2: nothing written" "$U2" "$(ust)"
}
for first in yes no; do
  st_case; U2=""
  if [ "$first" = no ]; then st_ok "$ID"; printf 'one more\n' >> "$(UM)"; ID="$(review_id)"; U2="$(ust)"; fi
  l="first approval: $first,"
  EXTRA_ENV="$SESSION_ON"; st_ok "$ID"; no2 in_session "$l inside a session"
  EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty $SESSION_ON"; st_ok "$ID"; EXTRA_ENV=""; no2 in_session "$l ...the terminal seam opens nothing here"
  procs "$KL"'  600   500 /Users/o/.local/bin/claude\n  601   600 /bin/zsh\n@SELF@   601 bash\n' 600 'claude --resume x' 601 '/bin/zsh -c x'
  st_ok "$ID"; no2 claude_ancestor "$l a session the kernel started"
  procs "$KL"'  600   500 /opt/node/bin/node\n@SELF@   600 bash\n' 600 'node /opt/lib/node_modules/@x/claude-code/cli.js -p'
  st_ok "$ID"; no2 claude_ancestor "$l the CLI run by node"
  procs "    1     0 /sbin/launchd\n  700     1 /Applications/Claude.app/Contents/MacOS/Claude\n@SELF@   700 bash\n" 700 /Applications/Claude.app/Contents/MacOS/Claude
  st_ok "$ID"; no2 claude_ancestor "$l the desktop app"
  procs "    1     0 /sbin/launchd\n  700     1 /x/claude\n  500   700 /opt/node/bin/node\n@SELF@   500 bash\n" 700 '/x/claude -p'
  st_ok "$ID"; no2 claude_ancestor "$l a kernel that a session started"
  procs "$KL"'@SELF@     1 bash\n'; st_ok "$ID"; no2 not_studio "$l detached from whatever started it"
  procs "$KL"'  600   500 git\n@SELF@   600 bash\n' 600 'git commit'; st_ok "$ID"; no2 not_studio "$l a git hook under the kernel"
  procs "$KL"'  600     1 -zsh\n@SELF@   600 bash\n' 600 '-zsh'; st_ok "$ID"; no2 not_studio "$l a plain shell"
  procs_studio; : > "$SHAM/p/ps.fail"; st_ok "$ID"; no2 caller_unreadable "$l no process list"
  procs "    1     0 /sbin/launchd\n@SELF@   500 bash\n"; st_ok "$ID"; no2 caller_unreadable "$l a parent the list does not name"
  procs_studio; rm -f "$SHAM/p/args.500"; st_ok "$ID"; no2 caller_unreadable "$l a parent whose arguments cannot be read"
  procs_studio; rm -f "$SHAM/p/kernel"; st_ok "$ID"; no2 caller_unreadable "$l no Studio service"
  procs_studio; st_ok "$ID"; eq "S2 $l control: the kernel itself is not refused" "0 approved" "$RC $(jf .status)"
done

echo "== studio S3: the shipped file, the real process list"
st_case; CI="$FX_OWN_BEFORE/scripts/config-integrity.sh"; ID3="$(review_id)"; st_ok "$ID3"; CI="$REAL_CI"
[[ "$ID3" =~ ^[0-9a-f]{64}$ ]] && ok "S3 fixture: a real review_id" || no "S3 review_id is '$ID3'"
eq "S3 refused, nothing written" "1 refused " "$RC $(jf .status) $(ust)"
case "$(jf .why)" in claude_ancestor|not_studio|caller_unreadable) ok "S3 because of the caller ($(jf .why))" ;; *) no "S3 refused for another reason: $(jf .why)" ;; esac

echo "== studio S4: only the reviewed setup"
st_case; Z="$(printf '%064d' 0)"; st_ok "$Z"
eq "S4 another id: refused, nothing written" "1 review_moved " "$RC $(jf .why) $(ust)"
printf 'slipped in\n' >> "$(UM)"; st_ok "$ID"
eq "S4 an instruction file moved after the review" "1 review_moved " "$RC $(jf .why) $(ust)"
st_case; printf 'X' >> "$P1/nested/dir/data.txt"; st_ok "$ID"
eq "S4 a plugin file moved after the review" "1 review_moved " "$RC $(jf .why) $(ust)"
st_case; st_ok "$ID"; printf 'two\n' >> "$(UM)"; ID="$(review_id)"; U4="$(ust)"
moving_file; st_ok "$ID"; rm -f "${BIN:?}/cat"; OUT="$(cat "$TMP/st.one.out")"
eq "S4 a file that moved while it was copied: nothing approved" "1 file_moved" "$RC $(jf .why)"
eq "S4 ...and every approved byte is as it was" "$U4" "$(ust)"
st_ok "$ID"; eq "S4 control: the same id once it holds still" "0 approved" "$RC $(jf .status)"
R1="$R"; git init -q "$TMP/other$N"; R="$TMP/other$N"; st_ok "$ID"
eq "S4 the review of one project approves no other" "1 review_moved" "$RC $(jf .why)"; R="$R1"

echo "== studio S5: two at once"
both_at_once
eq "S5 both say approved" "approved approved " "$BOTH"
eq "S5 both projects are recorded, neither scope lost" "2 2" "$KEYS"
sed 's/^CI_LOCK_WAIT_S=60$/CI_LOCK_WAIT_S=1/' "$OWN" > "$TMP/owner.short" && cp "$OWN" "$TMP/owner.keep" && cp "$TMP/owner.short" "$OWN"
st_case; mkdir -p "$UDIR"
perl -e 'use Fcntl ":flock"; open(my $f, ">>", $ARGV[0]) or exit 1; flock($f, LOCK_EX) or exit 1; open(my $r, ">", $ARGV[1]); close $r; sleep 30' "$UDIR/.approved-config.lock" "$TMP/held" & HP=$!
. "$HERE/wait-lib.sh"; WAIT_LIB_WHAT="the lock holder" wait_for_cmd 10 test -e "$TMP/held" || no "S5 the lock holder never started"
ID="$(review_id)"; st_ok "$ID"; eq "S5 a lock that stays taken: refused, nothing written" "1 busy " "$RC $(jf .why) $(ust)"
fx_approve --confirm; eq "S5 ...the terminal approve waits on the same lock" "1 " "$RC $(ust)"
kill -9 "$HP" 2>/dev/null; wait "$HP" 2>/dev/null
st_ok "$ID"; eq "S5 a holder that was killed leaves no lock behind" "0 approved" "$RC $(jf .status)"
cp "$TMP/owner.keep" "$OWN"

echo "== studio S6: what the review leaves out"
st_case; fx_approve --confirm
eq "S6 the terminal approve records its path" "owner terminal null" "$(jq -r '.approvals[] | "\(.by) \(.via) \(.review_id)"' "$(AF)")"
M6="$(memrec)"; printf 'note two\n' >> "$(MEM)"; printf 'x\n' >> "$(UM)"; ID="$(review_id)"; st_ok "$ID"
eq "S6 auto memory is not in the review, so its record stays" "0 approved $M6" "$RC $(jf .status) $(memrec)"
[ "$M6" != "[]" ] && ok "S6 fixture: there was a record" || no "S6 no auto memory was recorded"
printf '{"mcpServers":{"loose":{"command":"npx","args":["-y","some-mcp"]}}}\n' > "$H/.claude.json"; printf 'y\n' >> "$(UM)"
ID="$(review_id)"; st_ok "$ID"
eq "S6 an unpinned server is named and not recorded" 'approved [{"name":"mcp_server:loose","why":"mcp_entry_unpinned"}] false' \
  "$(jf .status) $(printf '%s' "$OUT" | jq -c .cannot_approve) $(jq '.mcp_servers | has("loose")' "$(AF)")"

echo "== studio S7: usage"
st_case
u7() { local l="$1"; shift; st "$@"; eq "S7 $l: exit 2, nothing written" "2  " "$RC $OUT $(ust)"; }
u7 "no --expect" approve --confirm --owner-host studio
u7 "no --confirm" approve --owner-host studio --expect "$ID"
u7 "an id of another shape" approve --confirm --owner-host studio --expect "${ID%?}"
u7 "another host" approve --confirm --owner-host other --expect "$ID"
u7 "--expect without a host" approve --confirm --expect "$ID"
st approve --confirm; eq "S7 the kernel cannot use the terminal form" "1 " "$RC $(ust)"
has "S7 ...it still needs a terminal" "$ERR" config_write_needs_owner_terminal
studio_end
