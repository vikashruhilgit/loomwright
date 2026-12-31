# test-config-integrity.d/00-studio.sh — the stand-in process list and helpers of the three `--owner-host studio`
declare -F new_case >/dev/null && [ -n "${TMP:-}" ] && [ -d "$TMP" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-config-integrity.sh, never standalone (it shares that runner's helpers and counters)" >&2; exit 2; }
# parts (08-approve-studio, 09-approve-studio-mutations, 10-revoke), which each source it and call `studio_end` when done.
# It judges only its own fixture. Never run standalone.
#
# The process list is faked in a COPY of the scripts, by editing the two tool paths owner.sh names: the shipped file
# has no environment seam for it.
STU="$TMP/studio-root"; cp -R "$FX_OWN" "$STU"
SHAM="$TMP/sham"; mkdir -p "$SHAM"
cat > "$SHAM/ps" <<'SH'
#!/bin/sh
# `-A …` prints $SHAM_DIR/rows with @SELF@ as the approve's own pid; `… -p <pid>` prints that pid's arguments.
[ ! -e "$SHAM_DIR/ps.fail" ] || exit 1
if [ "$1" = -A ]; then exec sed "s/@SELF@/$(cat "$SHAM_PID")/" "$SHAM_DIR/rows"; fi
for p in "$@"; do :; done
exec cat "$SHAM_DIR/args.$p"
SH
cat > "$SHAM/launchctl" <<'SH'
#!/bin/sh
[ "$*" = "list com.loomwright.studio.kernel" ] || exit 2
[ -e "$SHAM_DIR/kernel" ] || exit 113
printf '{\n\t"Label" = "com.loomwright.studio.kernel";\n\t"PID" = %s;\n\t"Program" = "/usr/bin/node";\n};\n' "$(cat "$SHAM_DIR/kernel")"
SH
chmod +x "$SHAM/ps" "$SHAM/launchctl"
OWN="$STU/scripts/config-integrity.d/owner.sh"
sed -e "s|^CI_OWNER_PS=/bin/ps |CI_OWNER_PS=$SHAM/ps |" -e "s|^CI_OWNER_LAUNCHCTL=/bin/launchctl|CI_OWNER_LAUNCHCTL=$SHAM/launchctl|" "$OWN" > "$TMP/owner.sh" && cp "$TMP/owner.sh" "$OWN"
eq "S0 fixture: the copy uses the stand-in process list" 2 "$(grep -c "^CI_OWNER_[A-Z]*=$SHAM/" "$OWN")"
FX_OWN_BEFORE="$FX_OWN"; REAL_CI_BEFORE="$REAL_CI"; CI_BEFORE_08="$CI"
FX_OWN="$STU"; REAL_CI="$STU/scripts/config-integrity.sh"; CI="$REAL_CI"

# procs_studio — the honest picture: launchd (1) > the kernel (500) > this approve.
procs_studio() {
  rm -rf "$SHAM/p"; mkdir -p "$SHAM/p"
  printf '    1     0 /sbin/launchd\n  500     1 /opt/node/bin/node\n@SELF@   500 bash\n' > "$SHAM/p/rows"
  printf '/opt/node/bin/node /Users/o/.loomwright-studio/app/dist/daemon.js --launchd\n' > "$SHAM/p/args.500"
  printf '500\n' > "$SHAM/p/kernel"
}
# procs <rows> [<pid> <arguments>]… — another picture, the kernel still running as 500.
procs() { local r="$1"; shift; procs_studio; printf "$r" > "$SHAM/p/rows"; while [ $# -ge 2 ]; do printf '%s\n' "$2" > "$SHAM/p/args.$1"; shift 2; done; }
# st_run <tag> <repo> <args…> — one call as the kernel makes it, its own pid known to the stand-in; output in $TMP/st.<tag>.*
st_run() {
  local t="$1" repo="$2"; shift 2
  # shellcheck disable=SC2086
  ( cd "$repo" && exec env $SCRUB_ENV HOME="$H" PATH="$BIN:$PATH" CI_STUB_VERSION_LINE="$FLOOR" CI_STUB_ARGV_LOG="$ARGV" \
      SHAM_DIR="$SHAM/p" SHAM_PID="$TMP/st.$t.pid" $EXTRA_ENV \
      bash -c 'echo $$ > "$SHAM_PID"; exec bash "$@"' _ "$CI" "$@" > "$TMP/st.$t.out" 2> "$TMP/st.$t.err" < /dev/null )
}
st() { st_run one "$R" "$@"; RC=$?; OUT="$(cat "$TMP/st.one.out")"; ERR="$(cat "$TMP/st.one.err")"; }
st_ok() { st approve --confirm --owner-host studio --expect "$1"; }
review_id() { ci "$FLOOR" review --json; jf '.review_id // "none"'; }
UM() { printf '%s' "${UDIR%/*}/CLAUDE.md"; }   # the user's own instruction file
MEM() { printf '%s' "${UDIR%/*}/projects/$(cd "$R" && pwd -P | env LC_ALL=C tr -c 'A-Za-z0-9\n' '-')/memory/MEMORY.md"; }
# st_case — the fixture setup plus an instruction file and an auto memory, the honest process picture, and ID.
st_case() {
  fx_case; printf 'Answer in plain words.\n' > "$(UM)"
  mkdir -p "$(dirname "$(MEM)")"; printf 'note one\n' > "$(MEM)"
  procs_studio; ID="$(review_id)"
}
ust() { find "$UDIR" -type f ! -name '.approved-config.lock' -print 2>/dev/null | env LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$(sha_hex < "$f")" "$f"; done; }


# The rows of launchd and the kernel, for `procs`.
KL='    1     0 /sbin/launchd\n  500     1 /opt/node/bin/node\n'
RCAT="$(command -v cat)"
# moving_file — a `cat` that answers for any CLAUDE.md with other bytes, as if it changed while being copied.
moving_file() { printf '#!/bin/sh\ncase "$1" in */CLAUDE.md) echo other ;; *) exec "%s" "$@" ;; esac\n' "$RCAT" > "$BIN/cat"; chmod +x "$BIN/cat"; }
# both_at_once — two projects approved at the same moment. The copy step is slowed, so without the lock both
# would have read the approved file before either replaced it. Sets KEYS, the number of projects then recorded.
both_at_once() {
  local a b ida idb pa
  st_case; a="$R"; b="$TMP/second$N"; git init -q "$b"
  git -C "$a" remote add origin https://example.invalid/o/first.git; git -C "$b" remote add origin https://example.invalid/o/second.git
  printf 'a\n' > "$a/CLAUDE.md"; printf 'b\n' > "$b/CLAUDE.md"
  ida="$(review_id)"; R="$b"; idb="$(review_id)"; R="$a"
  printf '#!/bin/sh\ncase "$1" in */CLAUDE.md) sleep 1 ;; esac\nexec "%s" "$@"\n' "$RCAT" > "$BIN/cat"; chmod +x "$BIN/cat"
  st_run a "$a" approve --confirm --owner-host studio --expect "$ida" & pa=$!
  st_run b "$b" approve --confirm --owner-host studio --expect "$idb"
  wait "$pa"; rm -f "${BIN:?}/cat"
  BOTH="$(jq -r .status "$TMP/st.a.out" "$TMP/st.b.out" | tr '\n' ' ')"
  KEYS="$(jq -r '"\(.approvals | length) \([.instruction_baseline | keys[] | select(startswith("repo:") and contains("@checkout-"))] | length)"' "$(AF)")"
}
# memrec — the recorded auto-memory hashes.
memrec() { jq -c '[.instruction_baseline["user:claude"].files | to_entries[] | select(.key | startswith("projects/")) | .value]' "$(AF)"; }
studio_end() { FX_OWN="$FX_OWN_BEFORE"; REAL_CI="$REAL_CI_BEFORE"; CI="$CI_BEFORE_08"; }
