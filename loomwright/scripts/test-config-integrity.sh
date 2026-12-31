#!/usr/bin/env bash
# test-config-integrity.sh — self-tests for config-integrity.sh (the run-start config check, part 08a:
# the `cli` and `hooks_loaded` legs, the approved-state file and its owner-terminal `approve`),
# docs/cli-floor.json and run-root.sh's `lw_hooks_live_dir`.
#
# Hermetic: a temp HOME, a stub `claude` on PATH (fixtures/config-integrity/bin/claude, copied into a
# temp bin) that logs every argv, scratch git repos, no network and no live `claude`. Every call of
# the script scrubs the inherited host session and bare-mode variables first (`env $SCRUB_ENV`), so a
# run from inside a Claude Code session gives the verdict it gives outside one. Every version below is derived
# from docs/cli-floor.json at run time (FLOOR, BELOW = floor - 1 patch, ABOVE = floor + 1 patch): no
# version literal lives in any .sh file (R5).
#
# Covers (acceptance ids of the 08a brief):
#   H1  absent + one advisory naming `config-integrity.sh approve`, the cli leg, one log line, argv only --version
#   H2  `<v> (Claude Code)` suffix parsed; the floor is inclusive
#   H3  approve dry run writes nothing; --confirm (TTY seam) writes mode 0600, schema_version 1, the cli
#       item; a later CLI version reads `drift` {cli, version, changed}, exit 1
#   E1  below the floor with no approved file ⇒ cli_below_min, exit 1 (the floor is not opt-in)
#   E2  the bare-mode variable =1 with a marker ⇒ hooks_not_loaded; no marker ⇒ hooks_not_loaded after the
#       1 s re-read; a marker landing inside the re-read window is found
#   E3  (check side) the caller's own marker is found whatever its age; another session's old marker
#       never counts; the check prunes and writes no marker; lw_hooks_live_dir from a linked worktree
#   E4  (check side) `check --report` appends no log line and changes no file in the repo, its git dir
#       or HOME; prints one line on a refusing status and nothing on absent
#   E5  a repo `.supervisor/` / `.agent/` file naming an approval prints REPO_REQUESTED_* only, never
#       changes a status, and none of its values reach the output or the log
#   R1  unreadable, exit 1 — a hang past 5 s (outer deadline), a non-zero exit, `garbage`, no claude, a
#       malformed approved file, a malformed floor file, a missing / empty / malformed --session-id, a
#       root with no git common dir, jq missing
#   R3  approve --confirm refuses config_write_needs_owner_terminal (the session variable set, a non-TTY stdin, the
#       notty seam, the seam outside HERMETIC_TEST_ENV) and leaves the file byte-unchanged
#   R5  min_cli >= the newest onfailure-block-probe.json host whose run shows tool_ran: false; no .sh
#       under loomwright/ carries the floor literal
#   R7  hooks.json gains no leaf calling config-integrity.sh
#   plus: status precedence, usage errors (exit 2), the log never creates .supervisor/, --help
#
# The 08b and 08c legs (config-integrity.d/) are covered by the parts in test-config-integrity.d/, sourced
# by this file in TCI_PARTS order, in pool groups, and sharing its helpers and counters (not separate suites). Each
# part's header lists the acceptance ids of the brief it covers (08b, or 08c where it says so):
#   00-shared                the fixture setup and helpers of every group (no case of its own)
#   01-plugins-marketplaces  the plugin / marketplace legs, the approve sections, the content hash and
#                            its schema-doc fixture tree, the leg framework (H1-H3/H5/H6 plugin halves,
#                            E2, R1 plugin / marketplace / settings sources, R2 (a) (b) (f), D1 hash basis)
#   02-mcp                   the mcp_server leg and the pinned-launcher rule (H1/H4 MCP halves, E1, E3, E6,
#                            R1 .mcp.json / ~/.claude.json / plugin MCP sources)
#   03-hooks-codex           the settings hook leg and hosts.codex (H1/H2/H6 hook halves, E4, E5, R1
#                            settings hooks)
#   04-errors-mutations      R2: each of the six mutations applied to a copy of the parts, and the case
#                            that fails on it
#   05-instructions          part 08c: the instruction leg, its baseline and `diff` (H2-H4, E1-E4, R1, R1b,
#                            R2, R4, and R3's mutations below)
#   07-review                `review --json`: the change list, its fingerprint, what it never prints or writes
#   08-approve-studio        `approve --owner-host studio`: who may call it, `--expect`, two approves at once
#   09-approve-studio-mutations  each of its guards taken out, and the case that then fails
#   10-revoke                `revoke`: the approval turned off again, by whom, and what it leaves alone
#   (00-studio holds the fixture 08, 09 and 10 share)
#
# THE SEVEN MUTATIONS of R6 and the suite that pins each:
#   (a)  an unreadable version treated as `ok`           — this suite (R1 garbage / fail / hang / no claude)
#   (b)  the floor leg skipped when the file is `absent` — this suite (E1)
#   (c)  `|| true` added to either driver call site      — test-supervisor-next-step.sh and
#                                                          test-automate-next-step.d/16-config-integrity.sh
#   (d)  the marker written after a fallible step        — test-session-resume.sh
#   (d2) the marker written under .supervisor/ or the host gate dir instead of the git dir
#                                                        — test-session-resume.sh
#   (e)  content printed by `check`, the log or a park   — this suite (the CANARY cases; the park message
#                                                          is pinned by the two driver suites)
#   (f)  a driver's command seam honoured without HERMETIC_TEST_ENV=1
#                                                        — test-supervisor-next-step.sh and
#                                                          test-automate-next-step.d/16-config-integrity.sh
# THE 08c MUTATIONS (its R3), each a real mutant in 05-instructions:
#   (a)  an added instruction line printed by `check` or the log (the park text: test-supervisor-next-step.sh)
#   (b)  the trusted-root names hard-coded instead of read from classify-risk.sh --trusted-root-list
#   (c)  a clean file counted `via_git` though its blob differs from origin/<base>
#   (d)  auto memory alone making `drift`
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
# ---- pool groups (part-groups-lib.sh) ----
# One process took 484-585 s on CI and ran past the pool's 900 s per-test cap on a slow runner (2026-12-26). The
# pool runs the TCI_GROUPS below at once: group 1 from this file, group <g> from test-config-integrity.<g>.sh.
# `00-core` is the 08a section of this file; every other part is test-config-integrity.d/<part>.sh, listed by name
# (never globbed). 06 and 07 use 05's helpers, so the three stay together.
# usage: test-config-integrity.sh [--group <g> | --all]
TCI_PARTS="00-core 01-plugins-marketplaces 02-mcp 03-hooks-codex 04-errors-mutations 05-instructions 06-false-alarms 07-review 08-approve-studio 09-approve-studio-mutations 10-revoke"
TCI_GROUPS="1=00-core,01-plugins-marketplaces,02-mcp,03-hooks-codex,04-errors-mutations 2=05-instructions,06-false-alarms,07-review 3=08-approve-studio 4=09-approve-studio-mutations 5=10-revoke"
. "$HERE/part-groups-lib.sh"
pg_select "$HERE/test-config-integrity.sh" "$TCI_PARTS" "$TCI_GROUPS" "$@" || exit 1
set --
PLUGIN="$(cd "$HERE/.." && pwd)"
CI="$HERE/config-integrity.sh"
FLOOR_FILE="$PLUGIN/docs/cli-floor.json"
PASS=0; FAIL=0
ok() { echo "  ok: $1"; PASS=$((PASS+1)); }
no() { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }
eq() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1  expected='$2' actual='$3'"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) no "$1  (missing '$3' in: $2)" ;; esac; }
hasnt() { case "$2" in *"$3"*) no "$1  (unexpected '$3' in: $2)" ;; *) ok "$1" ;; esac; }

command -v jq >/dev/null 2>&1 || { echo "test-config-integrity: jq is required"; exit 1; }
command -v git >/dev/null 2>&1 || { echo "test-config-integrity: git is required"; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-ci.XXXXXX")" || exit 1
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

# ---- versions, from the floor file only ----
FLOOR="$(jq -r '.min_cli' "$FLOOR_FILE")"
IFS=. read -r F1 F2 F3 <<EOF
$FLOOR
EOF
case "$F3" in ''|*[!0-9]*) echo "test-config-integrity: min_cli '$FLOOR' is not N.N.N"; exit 1 ;; esac
[ "$F3" -gt 0 ] || { echo "test-config-integrity: min_cli patch is 0 — derive BELOW by hand"; exit 1; }
BELOW="$F1.$F2.$((F3 - 1))"
ABOVE="$F1.$F2.$((F3 + 1))"

# ---- the stub claude, in a bin of its own ----
BIN="$TMP/bin"; mkdir -p "$BIN"
cp "$HERE/fixtures/config-integrity/bin/claude" "$BIN/claude" && chmod +x "$BIN/claude"
# The stub codex sits beside it on every call's PATH and logs to the same argv log, so a check that
# ran codex shows in every "only --version" assertion. Detection never sees it unless a case sets
# CONFIG_INTEGRITY_CODEX_PATH_SEAM (config-integrity.d/hooks.sh): the host's own codex stays invisible.
cp "$HERE/fixtures/config-integrity/bin/codex" "$BIN/codex" && chmod +x "$BIN/codex"
ARGV="$TMP/argv.log"
# The host's names, each written once: the scrub every call starts with, and the two set-forms.
SCRUB_ENV="-u CLAUDECODE -u CLAUDE_CODE_SIMPLE"
BARE_ON="CLAUDE_CODE_SIMPLE=1"; BARE_NAME="${BARE_ON%=1}"
SESSION_ON="CLAUDECODE=1"

# new_case — a fresh HOME, a fresh repo R (with .supervisor/logs/), session id S and its marker dir MD.
N=0
new_case() {
  N=$((N + 1))
  H="$TMP/home$N"; mkdir -p "$H"
  R="$TMP/repo$N"; mkdir -p "$R"; git -C "$R" init -q
  mkdir -p "$R/.supervisor/logs"
  S="sess-$N"
  UDIR="$H/.claude/loomwright"
  MD="$(git -C "$R" rev-parse --path-format=absolute --git-common-dir)/loomwright/hooks-live"
  : > "$ARGV"
}
mark() { mkdir -p "$MD" && : > "$MD/${1:-$S}"; }
# drift_home / undrift_home — one change the approved file does not know: a marketplace added to the user's list.
drift_home() {
  mkdir -p "${UDIR%/*}/plugins" "$TMP/driftmkt/.claude-plugin"; printf '{}\n' > "$TMP/driftmkt/.claude-plugin/marketplace.json"
  printf '{"driftmkt":{"source":{"source":"github","repo":"example/driftmkt"},"installLocation":"%s"}}\n' "$TMP/driftmkt" > "${UDIR%/*}/plugins/known_marketplaces.json"
}
undrift_home() { rm -f "${UDIR%/*}/plugins/known_marketplaces.json"; }
APPROVED() { printf '%s' "$UDIR/approved-config.json"; }

# ci <version line> <args...> — runs config-integrity.sh in $R with the stub answering <version line>;
# sets OUT, ERR, RC. Extra env: STUB_MODE, EXTRA_ENV (a space-free list of VAR=val words).
STUB_MODE=version; EXTRA_ENV=""
ci() {
  local line="$1"; shift
  # shellcheck disable=SC2086
  ( cd "$R" && env $SCRUB_ENV HOME="$H" PATH="$BIN:$PATH" \
      CI_STUB_VERSION_LINE="$line" CI_STUB_MODE="$STUB_MODE" CI_STUB_ARGV_LOG="$ARGV" $EXTRA_ENV \
      bash "$CI" "$@" > "$TMP/out" 2> "$TMP/err" < /dev/null )
  RC=$?
  OUT="$(cat "$TMP/out")"; ERR="$(cat "$TMP/err")"
}
jf() { printf '%s' "$OUT" | jq -r "$1" 2>/dev/null; }
logn() { if [ -f "$R/.supervisor/logs/$S.jsonl" ]; then wc -l < "$R/.supervisor/logs/$S.jsonl" | tr -d ' '; else echo 0; fi; }

if pg_want 00-core; then   # to the end of the 08a section (not re-indented)
pg_tick 00-core
echo "== H1: absent, the cli leg, one advisory, one log line, argv only --version"
new_case; mark
ci "$FLOOR" check --session-id "$S" --json
eq "H1 exit 0" 0 "$RC"
eq "H1 status absent" absent "$(jf .status)"
eq "H1 cli leg" "{\"floor\":\"$FLOOR\",\"actual\":\"$FLOOR\",\"status\":\"ok\"}" "$(printf '%s' "$OUT" | jq -c '.legs.cli')"
eq "H1 hooks_loaded ok" ok "$(jf .legs.hooks_loaded.status)"
eq "H1 schema_version 1" 1 "$(jf .schema_version)"
eq "H1 exactly one advisory line" 1 "$(jf '.advisory | length')"
has "H1 advisory names config-integrity.sh approve" "$(jf '.advisory[0]')" "config-integrity.sh approve"
eq "H1 no items" 0 "$(jf '.items | length')"
eq "H1 one config_integrity_check log line" 1 "$(logn)"
eq "H1 log line event" config_integrity_check "$(jq -r .event "$R/.supervisor/logs/$S.jsonl" 2>/dev/null)"
eq "H1 log line status" absent "$(jq -r .status "$R/.supervisor/logs/$S.jsonl" 2>/dev/null)"
eq "H1 stub argv log holds only --version" "--version" "$(cat "$ARGV")"
ci "$FLOOR" check --session-id "$S"
eq "H1 text form exit 0" 0 "$RC"
has "H1 text form first line" "$OUT" "CONFIG_INTEGRITY_CHECK v1 status=absent"
eq "H1 text form appended a second log line" 2 "$(logn)"

echo "== H2: suffix parsed, inclusive floor"
new_case; mark
ci "$ABOVE (Claude Code)" check --session-id "$S" --json
eq "H2 above + suffix: cli ok" ok "$(jf .legs.cli.status)"
eq "H2 above + suffix: actual parsed" "$ABOVE" "$(jf .legs.cli.actual)"
eq "H2 above + suffix: exit 0" 0 "$RC"
ci "$FLOOR (Claude Code)" check --session-id "$S" --json
eq "H2 equal to the floor + suffix: cli ok (inclusive)" ok "$(jf .legs.cli.status)"

echo "== H3: approve dry run, --confirm (TTY seam), 0600, then drift"
new_case; mark
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"
ci "$FLOOR" approve
eq "H3 dry run exit 0" 0 "$RC"
has "H3 dry run names the new item" "$OUT" "new cli:version $FLOOR"
has "H3 dry run says nothing written" "$OUT" "nothing written"
[ ! -e "$(APPROVED)" ] && ok "H3 dry run wrote no file" || no "H3 dry run wrote the approved file"
[ ! -e "${UDIR%/*}" ] && ok "H3 dry run created no dir under HOME" || no "H3 dry run created ${UDIR%/*}"
( umask 022; cd "$R" && env $SCRUB_ENV HOME="$H" PATH="$BIN:$PATH" CI_STUB_VERSION_LINE="$FLOOR" \
    CI_STUB_ARGV_LOG="$ARGV" HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty bash "$CI" approve --confirm > "$TMP/out" 2> "$TMP/err" < /dev/null )
RC=$?; OUT="$(cat "$TMP/out")"
eq "H3 --confirm exit 0" 0 "$RC"
eq "H3 approved file mode 0600 (written under umask 022)" "-rw-------" "$(ls -l "$(APPROVED)" 2>/dev/null | cut -c1-10)"
eq "H3 approved dir mode 0700" "drwx------" "$(ls -ld "$UDIR" 2>/dev/null | cut -c1-10)"
eq "H3 schema_version 1" 1 "$(jq -r .schema_version "$(APPROVED)" 2>/dev/null)"
eq "H3 cli item" "{\"version\":\"$FLOOR\"}" "$(jq -c .cli "$(APPROVED)" 2>/dev/null)"
eq "H3 repos section present" object "$(jq -r '.repos | type' "$(APPROVED)" 2>/dev/null)"
EXTRA_ENV=""
ci "$FLOOR" check --session-id "$S" --json
eq "H3 same version reads match" match "$(jf .status)"
eq "H3 match exit 0" 0 "$RC"
eq "H3 match has no advisory" 0 "$(jf '.advisory | length')"
ci "$ABOVE" check --session-id "$S" --json
eq "H3 a later CLI: match, no item, the cli leg ok" "match 0 0 ok" "$(jf .status) $RC $(jf '.items | length') $(jf .legs.cli.status)"
drift_home
ci "$ABOVE" check --session-id "$S" --json
eq "H3 a marketplace nobody approved reads drift, exit 1" "drift 1" "$(jf .status) $RC"
eq "H3 drift item" '{"kind":"marketplace","name":"driftmkt","why":"unlisted"}' "$(printf '%s' "$OUT" | jq -c '.items[0] | {kind, name, why}')"
undrift_home
cp "$(APPROVED)" "$TMP/approved.before"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"
ci "$ABOVE" approve
has "H3 dry run names the changed item" "$OUT" "changed cli:version $FLOOR -> $ABOVE"
cmp -s "$TMP/approved.before" "$(APPROVED)" && ok "H3 dry run left the file byte-unchanged" || no "H3 dry run changed the file"
ci "$ABOVE" approve --confirm
eq "H3 re-approve exit 0" 0 "$RC"
eq "H3 re-approve records the new version" "$ABOVE" "$(jq -r .cli.version "$(APPROVED)" 2>/dev/null)"
jq '. + {future_section: {kept: true}}' "$(APPROVED)" > "$TMP/a.json" && cp "$TMP/a.json" "$(APPROVED)"
ci "$FLOOR" approve --confirm
eq "H3 approve keeps a section it does not know" true "$(jq -r .future_section.kept "$(APPROVED)" 2>/dev/null)"
EXTRA_ENV=""

echo "== E1: below the floor, no approved file"
new_case; mark
ci "$BELOW" check --session-id "$S" --json
eq "E1 cli_below_min" cli_below_min "$(jf .status)"
eq "E1 exit 1" 1 "$RC"
eq "E1 cli leg below_min" below_min "$(jf .legs.cli.status)"
eq "E1 approved file absent" absent "$(jf .approved_file)"
has "E1 message names the floor" "$(jf .message)" "older than the floor $FLOOR"

echo "== E2: the bare-mode variable, missing marker, the 1 s re-read"
new_case; mark
EXTRA_ENV="$BARE_ON"
ci "$FLOOR" check --session-id "$S" --json
eq "E2 $BARE_ON with a marker: hooks_not_loaded" hooks_not_loaded "$(jf .status)"
eq "E2 bare exit 1" 1 "$RC"
eq "E2 bare item" "{\"kind\":\"hooks_loaded\",\"name\":\"$BARE_NAME\",\"why\":\"bare_session\"}" "$(printf '%s' "$OUT" | jq -c '.items[0]')"
EXTRA_ENV=""
new_case
t0="$(date +%s)"
ci "$FLOOR" check --session-id "$S" --json
t1="$(date +%s)"
eq "E2 no marker: hooks_not_loaded" hooks_not_loaded "$(jf .status)"
eq "E2 no marker item" '{"kind":"hooks_loaded","name":"marker","why":"missing"}' "$(printf '%s' "$OUT" | jq -c '.items[0]')"
[ $((t1 - t0)) -ge 1 ] && ok "E2 no marker: decided only after the re-read" || no "E2 no marker decided in under 1 s"
( sleep 0.4; mkdir -p "$MD"; : > "$MD/$S" ) &
lp=$!
ci "$FLOOR" check --session-id "$S" --json
wait "$lp" 2>/dev/null
eq "E2 a marker landing inside the re-read window is found" absent "$(jf .status)"

echo "== E3 (check side): marker age, other sessions, no prune, lw_hooks_live_dir"
new_case; mark; mark "other-old"
touch -t 202001010000 "$MD/$S" "$MD/other-old"
ci "$FLOOR" check --session-id "$S" --json
eq "E3 the caller's own marker counts whatever its age" ok "$(jf .legs.hooks_loaded.status)"
[ -f "$MD/$S" ] && [ -f "$MD/other-old" ] && ok "E3 the check prunes nothing (the writer prunes)" || no "E3 the check deleted a marker"
rm -f "$MD/$S"
ci "$FLOOR" check --session-id "$S" --json
eq "E3 another session's marker never counts" hooks_not_loaded "$(jf .status)"
[ ! -e "$MD/$S" ] && ok "E3 the check writes no marker" || no "E3 the check wrote a marker"
. "$HERE/run-root.sh"
eq "E3 lw_hooks_live_dir in the primary" "$MD" "$(lw_hooks_live_dir "$R")"
git -C "$R" commit -q --allow-empty -m init
git -C "$R" worktree add -q "$TMP/wt$N" -b wt$N 2>/dev/null
eq "E3 lw_hooks_live_dir in a linked worktree = the primary's" "$MD" "$(lw_hooks_live_dir "$TMP/wt$N")"
mkdir -p "$TMP/wt$N/sub"
eq "E3 lw_hooks_live_dir from a subdir" "$MD" "$(lw_hooks_live_dir "$TMP/wt$N/sub")"
mkdir -p "$TMP/notrepo"
o="$(lw_hooks_live_dir "$TMP/notrepo")"; rc=$?
eq "E3 lw_hooks_live_dir outside a repo returns 1" 1 "$rc"
eq "E3 lw_hooks_live_dir outside a repo prints nothing" "" "$o"
o="$(lw_hooks_live_dir "$R/.git")"; rc=$?
eq "E3 lw_hooks_live_dir inside .git returns 1" 1 "$rc"
mark; ( cd "$R" && rm -rf "$MD" && lw_hooks_live_dir >/dev/null ); [ ! -e "$MD" ] && ok "E3 lw_hooks_live_dir never makes the dir" || no "E3 lw_hooks_live_dir made the dir"
mkdir -p "$MD"; : > "$MD/$S"
ci "$FLOOR" check --project "$TMP/wt$N" --session-id "$S" --json
eq "E3 check from a linked worktree reads the primary's marker" ok "$(jf .legs.hooks_loaded.status)"

echo "== E4 (check side): --report writes nothing"
new_case; mark
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"
ci "$FLOOR" approve --confirm
EXTRA_ENV=""
drift_home
listing() { find "$R" "$H" -print 2>/dev/null | env LC_ALL=C sort; }
listing > "$TMP/before"
: > "$TMP/stamp"
# Wait until a write made now reads as -newer than the stamp (immediate on a ns-mtime filesystem,
# up to ~1 s on a whole-second one), so a write by --report below cannot hide in the stamp's tick.
. "$HERE/wait-lib.sh"
stamp_passed() { : > "$TMP/probe"; [ -n "$(find "$TMP/probe" -newer "$TMP/stamp" -print 2>/dev/null)" ]; }
WAIT_LIB_WHAT="a fresh write to read as newer than the E4 stamp" wait_for_cmd 5 stamp_passed \
  || no "E4 the stamp's mtime tick never passed"
ci "$ABOVE" check --report --session-id "$S"
eq "E4 --report on drift exits 1" 1 "$RC"
eq "E4 --report prints exactly one line" 1 "$(printf '%s\n' "$OUT" | grep -c .)"
has "E4 --report line counts the items" "$OUT" "1 item"
has "E4 --report line names approve" "$OUT" "config-integrity.sh approve"
ci "$ABOVE" check --report --json --session-id "$S"
eq "E4 --report --json is the object" drift "$(jf .status)"
eq "E4 --report appended no log line" 0 "$(logn)"
listing > "$TMP/after"
cmp -s "$TMP/before" "$TMP/after" && ok "E4 --report created or removed nothing in the repo, its git dir or HOME" || no "E4 --report changed the file set: $(diff "$TMP/before" "$TMP/after" | head -5)"
eq "E4 --report modified no file" "" "$(find "$R" "$H" -newer "$TMP/stamp" -print 2>/dev/null | head -5)"
undrift_home
ci "$FLOOR" check --report --session-id "$S"
eq "E4 --report on match prints nothing" "" "$OUT"
eq "E4 --report on match exits 0" 0 "$RC"
rm -f "$(APPROVED)"
ci "$FLOOR" check --report --session-id "$S"
eq "E4 --report on absent prints nothing" "" "$OUT"
new_case; rm -rf "$R/.supervisor"; mark
ci "$FLOOR" check --session-id "$S" --json
[ ! -e "$R/.supervisor" ] && ok "a gate call never creates .supervisor/" || no "a gate call created .supervisor/"

echo "== E5: a repo file can only request"
new_case; mark
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"
ci "$FLOOR" approve --confirm
EXTRA_ENV=""
drift_home
printf '{"approved_config":{"cli":{"version":"%s"}},"approval_note":"CANARY_REPO_VALUE"}\n' "$ABOVE" > "$R/.supervisor/config.json"
mkdir -p "$R/.agent"; printf '{"schema_version":1,"cli":{"version":"%s"}}\n' "$ABOVE" > "$R/.agent/approved-config.json"
ci "$ABOVE" check --session-id "$S" --json
eq "E5 drift is unchanged by a repo request" drift "$(jf .status)"
eq "E5 drift exit 1" 1 "$RC"
has "E5 REPO_REQUESTED line for .supervisor/config.json" "$(jf '.repo_requested | join(" ")')" "REPO_REQUESTED_APPROVAL=.supervisor/config.json#approved_config"
has "E5 REPO_REQUESTED line for .agent/approved-config.json" "$(jf '.repo_requested | join(" ")')" "REPO_REQUESTED_APPROVAL=.agent/approved-config.json"
hasnt "E5 no repo value reaches the output" "$OUT" "CANARY_REPO_VALUE"
hasnt "E5 no repo value reaches the log" "$(cat "$R/.supervisor/logs/$S.jsonl")" "CANARY_REPO_VALUE"
eq "E5 the log carries the request count only" 5 "$(jq -r 'select(.status == "drift") | .counts.repo_requested' "$R/.supervisor/logs/$S.jsonl" | tail -n1)"
ci "$ABOVE" check --session-id "$S"
has "E5 text form prints the REPO_REQUESTED line" "$OUT" "REPO_REQUESTED_APPROVAL=.supervisor/config.json"
rm -f "$(APPROVED)"
ci "$ABOVE" check --session-id "$S" --json
eq "E5 with no user file a repo request stays absent (never match)" absent "$(jf .status)"
printf '{"%s":1}\n' 'approve; rm -rf x' > "$R/.supervisor/weird.json"
ci "$ABOVE" check --session-id "$S" --json
has "E5 an unprintable key prints a placeholder" "$(jf '.repo_requested | join(" ")')" "weird.json#<unprintable-key>"
hasnt "E5 the unprintable key text never reaches the output" "$OUT" "rm -rf"

echo "== R1: unreadable, exit 1"
new_case; mark
run_unreadable() { # <label> <why expected or ''>
  eq "R1 $1: unreadable" unreadable "$(jf .status)"
  eq "R1 $1: exit 1" 1 "$RC"
  [ -z "$2" ] || eq "R1 $1: why" "$2" "$(jf '.items[0].why')"
}
ci "garbage" check --session-id "$S" --json;            run_unreadable "garbage" no_version
eq "R1 garbage: cli leg never ok" unreadable "$(jf .legs.cli.status)"
STUB_MODE=fail; ci "$ABOVE" check --session-id "$S" --json; run_unreadable "non-zero exit" exit_nonzero; STUB_MODE=version
( cd "$R" && env $SCRUB_ENV HOME="$H" PATH="$BIN:$PATH" CI_STUB_MODE=hang CI_STUB_ARGV_LOG="$ARGV" \
    bash "$CI" check --session-id "$S" --json > "$TMP/out" 2>/dev/null < /dev/null ) &
hp=$!; i=0
while kill -0 "$hp" 2>/dev/null && [ "$i" -lt 120 ]; do sleep 0.1; i=$((i + 1)); done
if kill -0 "$hp" 2>/dev/null; then
  kill "$hp" 2>/dev/null; wait "$hp" 2>/dev/null; no "R1 hang: the check did not return within 12 s (the 5 s deadline did not kill the stub)"
else
  wait "$hp"; RC=$?; OUT="$(cat "$TMP/out")"; run_unreadable "hang past 5 s" timeout
  [ "$i" -ge 45 ] && ok "R1 hang: waited the 5 s deadline" || no "R1 hang: returned after only $i ticks"
fi
# a bin holding only the tools the script uses (+ jq, - claude), so no claude is reachable
toolbin() { # <dir> — symlinks every tool the script needs; the caller adds or removes claude / jq
  mkdir -p "$1"
  for t in bash git sed cat sort cut find mktemp rm date sleep head tr awk env grep ls mkdir mv uname dirname basename wc jq; do
    p="$(command -v "$t" 2>/dev/null)" && [ -n "$p" ] && ln -sf "$p" "$1/$t"
  done
}
NC="$TMP/noclaude"; toolbin "$NC"; rm -f "$NC/claude"
( cd "$R" && env $SCRUB_ENV HOME="$H" PATH="$NC" \
    "$NC/bash" "$CI" check --session-id "$S" --json > "$TMP/out" 2>/dev/null < /dev/null ); RC=$?; OUT="$(cat "$TMP/out")"
run_unreadable "no claude on PATH" not_found
mkdir -p "$UDIR"; printf '{"schema_version":1,"cli":' > "$(APPROVED)"
ci "$FLOOR" check --session-id "$S" --json;              run_unreadable "malformed approved file" malformed
printf '{"schema_version":2,"cli":{"version":"%s"}}\n' "$FLOOR" > "$(APPROVED)"
ci "$FLOOR" check --session-id "$S" --json;              run_unreadable "approved file of an unknown schema_version" malformed
printf '{"schema_version":1,"cli":{"version":7}}\n' > "$(APPROVED)"
ci "$FLOOR" check --session-id "$S" --json;              run_unreadable "approved cli.version not a string" malformed
# several JSON documents in one file read malformed — never the document that happens to pass
printf '{"schema_version":1,"cli":{"version":"%s"}}\n{"x":1}\n' "$FLOOR" > "$(APPROVED)"
ci "$FLOOR" check --session-id "$S" --json;              run_unreadable "two-document approved file (valid first)" malformed
printf '{"x":1}\n{"schema_version":1,"cli":{"version":"%s"}}\n' "$FLOOR" > "$(APPROVED)"
ci "$FLOOR" check --session-id "$S" --json;              run_unreadable "two-document approved file (valid last)" malformed
printf '{"schema_version":1,"cli":{"version":"%s"}}\n{"schema_version":1,"cli":{"version":"%s"}}\n' "$FLOOR" "$FLOOR" > "$(APPROVED)"
ci "$FLOOR" check --session-id "$S" --json;              run_unreadable "two identical valid documents" malformed
cp "$(APPROVED)" "$TMP/approved.multi"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"
ci "$ABOVE" approve --confirm
EXTRA_ENV=""
eq "R1 approve on a multi-document file: exit 1" 1 "$RC"
has "R1 approve on a multi-document file: names malformed" "$ERR" "is malformed"
cmp -s "$TMP/approved.multi" "$(APPROVED)" && ok "R1 approve left the multi-document file byte-unchanged" || no "R1 approve rewrote the multi-document file"
# approve's own re-check: the file reads one valid document, then gains a second between ci_read_approved
# and the rewrite (a `claude` wrapper appends it during the version read, the one call in between) ⇒
# nothing built, exit 1, the file left as the race made it — never a multi-document rewrite.
printf '{"schema_version":1,"cli":{"version":"%s"}}\n' "$FLOOR" > "$(APPROVED)"
RACE_BIN="$TMP/race-bin"; mkdir -p "$RACE_BIN"
printf '#!/usr/bin/env bash\nprintf %s >> %s\nexec %s "$@"\n' "'{\"x\":1}\\n'" "'$(APPROVED)'" "'$BIN/claude'" > "$RACE_BIN/claude"
chmod +x "$RACE_BIN/claude"
BIN_REAL="$BIN"; BIN="$RACE_BIN"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"
ci "$ABOVE" approve --confirm
EXTRA_ENV=""; BIN="$BIN_REAL"
eq "R1 approve, file gained a second document mid-run: exit 1" 1 "$RC"
has "R1 approve, file gained a second document mid-run: builds nothing" "$ERR" "could not build the approved file"
eq "R1 approve, file gained a second document mid-run: left as two documents" 2 "$(jq -s length "$(APPROVED)" 2>/dev/null)"
eq "R1 approve, file gained a second document mid-run: the approved version is unchanged" "$FLOOR" "$(jq -r -s '.[0].cli.version' "$(APPROVED)" 2>/dev/null)"
: > "$(APPROVED)"
ci "$FLOOR" check --session-id "$S" --json;              run_unreadable "empty approved file (zero documents)" malformed
rm -f "$(APPROVED)"
ci "$FLOOR" check --json;                                run_unreadable "no --session-id" missing
ci "$FLOOR" check --json --session-id;                   run_unreadable "--session-id with no value" missing
ci "$FLOOR" check --json --session-id "";                run_unreadable "empty --session-id" missing
ci "$FLOOR" check --json --session-id "../x";            run_unreadable "--session-id ../x" malformed
ci "$FLOOR" check --json --session-id "a/b";             run_unreadable "--session-id a/b" malformed
ci "$FLOOR" check --json --session-id "..";              run_unreadable "--session-id .." malformed
ci "$FLOOR" check --json --session-id 'a b';             run_unreadable "--session-id with a space" malformed
mkdir -p "$TMP/notrepo2"
ci "$FLOOR" check --json --session-id "$S" --project "$TMP/notrepo2"; run_unreadable "a root with no git common dir" unresolvable
ci "$FLOOR" check --json --session-id "$S" --project "$TMP/does-not-exist"; run_unreadable "a --project that does not exist" missing
eq "R1 a non-repo root writes no log" 0 "$( [ -e "$TMP/notrepo2/.supervisor" ] && echo 1 || echo 0)"
# floor file unreadable: a copy of the scripts beside a broken docs/cli-floor.json
CP="$TMP/plugcopy"; mkdir -p "$CP/scripts" "$CP/docs"
for f in config-integrity.sh run-root.sh guard-backstop.sh resolve-egress-config.sh; do cp "$HERE/$f" "$CP/scripts/$f"; done
printf '{"schema_version":1,"min_cli":"two"}\n' > "$CP/docs/cli-floor.json"
CI_REAL="$CI"; CI="$CP/scripts/config-integrity.sh"
ci "$ABOVE" check --session-id "$S" --json;              run_unreadable "a malformed floor file" floor_unreadable
jq -c . "$FLOOR_FILE" > "$CP/docs/cli-floor.json"; printf '{"x":1}\n' >> "$CP/docs/cli-floor.json"
ci "$ABOVE" check --session-id "$S" --json;              run_unreadable "a two-document floor file (valid first)" floor_unreadable
{ printf '{"x":1}\n'; jq -c . "$FLOOR_FILE"; } > "$CP/docs/cli-floor.json"
ci "$ABOVE" check --session-id "$S" --json;              run_unreadable "a two-document floor file (valid last)" floor_unreadable
jq -c . "$FLOOR_FILE" > "$CP/docs/cli-floor.json"
ci "$ABOVE" check --session-id "$S" --json
eq "R1 a single-document floor copy still reads (control)" ok "$(jf .legs.cli.status)"
rm -f "$CP/docs/cli-floor.json"
ci "$ABOVE" check --session-id "$S" --json;              run_unreadable "a missing floor file" floor_unreadable
CI="$CI_REAL"
# jq missing: a PATH holding the stub and the tools the script uses, but no jq
NJ="$TMP/nojq"; toolbin "$NJ"; rm -f "$NJ/jq"; cp "$BIN/claude" "$NJ/claude"
( cd "$R" && env $SCRUB_ENV HOME="$H" PATH="$NJ" CI_STUB_VERSION_LINE="$FLOOR" \
    "$NJ/bash" "$CI" check --session-id "$S" --json > "$TMP/out" 2>/dev/null < /dev/null ); RC=$?; OUT="$(cat "$TMP/out")"
run_unreadable "jq missing (JSON form)" missing
eq "R1 jq missing: the item names jq" jq "$(jf '.items[0].name')"
( cd "$R" && env $SCRUB_ENV HOME="$H" PATH="$NJ" CI_STUB_VERSION_LINE="$FLOOR" \
    "$NJ/bash" "$CI" check --session-id "$S" > "$TMP/out" 2>/dev/null < /dev/null ); RC=$?; OUT="$(cat "$TMP/out")"
eq "R1 jq missing (text form): exit 1" 1 "$RC"
has "R1 jq missing (text form): unreadable" "$OUT" "status=unreadable"

echo "== precedence: the worst status wins"
new_case; mark
ci "$BELOW" check --json --session-id "../x"
eq "unreadable > cli_below_min" unreadable "$(jf .status)"
eq "items list the worst first" malformed "$(jf '.items[0].why')"
eq "the lesser item is still listed" below_min "$(jf '.items[1].why')"
EXTRA_ENV="$BARE_ON"; ci "$BELOW" check --json --session-id "$S"; EXTRA_ENV=""
eq "cli_below_min > hooks_not_loaded" cli_below_min "$(jf .status)"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"; ci "$FLOOR" approve --confirm; EXTRA_ENV=""
drift_home
EXTRA_ENV="$BARE_ON"; ci "$ABOVE" check --json --session-id "$S"; EXTRA_ENV=""
eq "hooks_not_loaded > drift" hooks_not_loaded "$(jf .status)"
ci "$ABOVE" check --json --session-id "$S"
eq "drift alone" drift "$(jf .status)"

echo "== R6(e): no content in the output or the log"
new_case; mark
ci "$ABOVE (Claude Code) CANARY_RAW_VERSION_LINE" check --session-id "$S" --json
eq "R6e the version is still parsed" "$ABOVE" "$(jf .legs.cli.actual)"
hasnt "R6e JSON output carries no raw --version text" "$OUT" "CANARY_RAW_VERSION_LINE"
ci "$ABOVE (Claude Code) CANARY_RAW_VERSION_LINE" check --session-id "$S"
hasnt "R6e text output carries no raw --version text" "$OUT" "CANARY_RAW_VERSION_LINE"
hasnt "R6e text output carries no '(Claude Code)' suffix" "$OUT" "(Claude Code)"
ci "$BELOW (Claude Code) CANARY_RAW_VERSION_LINE" check --session-id "$S" --report
hasnt "R6e --report line carries no raw --version text" "$OUT" "CANARY_RAW_VERSION_LINE"
hasnt "R6e the log carries no raw --version text" "$(cat "$R/.supervisor/logs/$S.jsonl")" "CANARY_RAW_VERSION_LINE"

echo "== R3: approve --confirm needs the owner's terminal"
new_case; mark
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"; ci "$FLOOR" approve --confirm; EXTRA_ENV=""
cp "$(APPROVED)" "$TMP/approved.r3"
r3() { # <label>
  eq "R3 $1: exit 1" 1 "$RC"
  has "R3 $1: names config_write_needs_owner_terminal" "$ERR" "config_write_needs_owner_terminal"
  cmp -s "$TMP/approved.r3" "$(APPROVED)" && ok "R3 $1: the approved file is byte-unchanged" || no "R3 $1: the approved file changed"
}
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty $SESSION_ON"; ci "$ABOVE" approve --confirm; r3 "$SESSION_ON (TTY seam on)"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=notty"; ci "$ABOVE" approve --confirm; r3 "the notty seam"
EXTRA_ENV="HERMETIC_TEST_ENV=1"; ci "$ABOVE" approve --confirm; r3 "a non-TTY stdin (no seam)"
( cd "$R" && env $SCRUB_ENV -u HERMETIC_TEST_ENV HOME="$H" PATH="$BIN:$PATH" CI_STUB_VERSION_LINE="$ABOVE" \
    CONFIG_INTEGRITY_TTY_SEAM=tty bash "$CI" approve --confirm > "$TMP/out" 2> "$TMP/err" < /dev/null ); RC=$?; ERR="$(cat "$TMP/err")"
r3 "the tty seam outside HERMETIC_TEST_ENV"
rm -f "$(APPROVED)"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty $SESSION_ON"; ci "$ABOVE" approve --confirm; EXTRA_ENV=""
[ ! -e "$(APPROVED)" ] && ok "R3 a refused first approve creates no file" || no "R3 a refused first approve created the file"
STUB_MODE=fail; EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"; ci "$ABOVE" approve --confirm; STUB_MODE=version; EXTRA_ENV=""
eq "approve on an unreadable CLI: exit 1" 1 "$RC"
[ ! -e "$(APPROVED)" ] && ok "approve on an unreadable CLI writes nothing" || no "approve on an unreadable CLI wrote the file"
mkdir -p "$UDIR"; printf 'not json\n' > "$(APPROVED)"; cp "$(APPROVED)" "$TMP/approved.bad"
EXTRA_ENV="HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty"; ci "$ABOVE" approve --confirm; EXTRA_ENV=""
eq "approve over a malformed file: exit 1" 1 "$RC"
cmp -s "$TMP/approved.bad" "$(APPROVED)" && ok "approve over a malformed file leaves it byte-unchanged" || no "approve replaced a malformed file"

echo "== R5: the floor file"
eq "R5 cli-floor.json schema_version 1" 1 "$(jq -r .schema_version "$FLOOR_FILE")"
has "R5 why cites the onFailure probe" "$(jq -r '.why | join(" ")' "$FLOOR_FILE")" "onfailure-block-probe.json"
PROBE="$HERE/fixtures/onfailure-block-probe.json"
NEWEST="$(jq -r '[.runs[] | select(.tool_ran == false) | .host] | .[]' "$PROBE" | env LC_ALL=C sort -t. -k1,1n -k2,2n -k3,3n | tail -n1)"
[ -n "$NEWEST" ] && ok "R5 the probe has a tool_ran:false host ($NEWEST)" || no "R5 the probe has no tool_ran:false host"
newest_le_floor="$(printf '%s\n%s\n' "$NEWEST" "$FLOOR" | env LC_ALL=C sort -t. -k1,1n -k2,2n -k3,3n | tail -n1)"
eq "R5 min_cli >= the newest probed host that blocked" "$FLOOR" "$newest_le_floor"
FLOOR_RE="$(printf '%s' "$FLOOR" | sed 's/\./\\./g')"
eq "R5 no .sh under loomwright/ carries the floor literal" "" "$(find "$PLUGIN" -type f -name '*.sh' -exec grep -ln -- "$FLOOR_RE" {} + 2>/dev/null | head -3)"

echo "== R7: no new hook leaf"
HJ="$PLUGIN/hooks/hooks.json"
eq "R7 hooks.json parses" 0 "$(jq -e . "$HJ" >/dev/null 2>&1; echo $?)"
eq "R7 no hooks.json leaf calls config-integrity.sh" 0 "$(jq '[.. | objects | select(has("command")) | .command | select(test("config-integrity"))] | length' "$HJ")"

echo "== usage, --help"
new_case; mark
ci "$FLOOR" frobnicate;                    eq "unknown subcommand: exit 2" 2 "$RC"
ci "$FLOOR" check --bogus;                 eq "unknown check flag: exit 2" 2 "$RC"
ci "$FLOOR" approve --bogus;               eq "unknown approve flag: exit 2" 2 "$RC"
ci "$FLOOR" check --project;               eq "--project with no value: exit 2" 2 "$RC"
ci "$FLOOR" --help;                        eq "--help exit 0" 0 "$RC"
has "--help prints the header" "$OUT" "CONFIG_INTEGRITY_CHECK"
( . "$CI"; declare -F ci_check >/dev/null ) && ok "sourcing defines the functions and runs nothing" || no "sourcing failed"

fi   # 00-core

# ---- the part-08b legs and the 08c instruction leg: this group's parts, after the shared setup ----
TCI_D="$HERE/test-config-integrity.d"
for _tci_p in 00-shared $TCI_PARTS; do
  [ "$_tci_p" != 00-core ] || continue
  [ "$_tci_p" = 00-shared ] || pg_want "$_tci_p" || continue
  if [ -f "$TCI_D/$_tci_p.sh" ] && [ -r "$TCI_D/$_tci_p.sh" ]; then
    pg_tick "$_tci_p"
    # shellcheck source=/dev/null
    . "$TCI_D/$_tci_p.sh"
  else
    no "missing test part: test-config-integrity.d/$_tci_p.sh"
  fi
done
pg_tick

echo ""
echo "test-config-integrity ($PG_LABEL): $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
