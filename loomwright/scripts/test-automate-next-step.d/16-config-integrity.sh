# test-automate-next-step.d/16-config-integrity.sh — part of test-automate-next-step.sh (TNS_PARTS / TNS_GROUPS / its
# `pg_want 16-config-integrity` line): the run-start config check at PICK — the driver step `config-integrity`
# (automate-next-step.sh `ns_config_integrity`, after `ceiling`, before `meta-push`), the RUN-level park
# `pause_reason: config_integrity_refused` with `## Current`'s `- config_integrity: <status>` line (current-set
# `--config-integrity`, automate-helpers.d/runfile.sh) and every restating copy of the new value. Sourced by the
# runner (its setup, helpers and counters); run directly — e.g. by run-pin-mutations.sh — it re-enters the runner for
# this part alone.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  exec "${BASH:-bash}" "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-next-step.sh" --part 16-config-integrity
fi
#
# THE SEAM: the runner's shared setup points NEXT_STEP_CONFIG_CHECK_CMD at a `match` stub for every part (so no golden
# changes); this part unsets it (an empty seams value) to run the REAL config-integrity.sh against the fixture stub
# `claude` (fixtures/config-integrity/bin/claude, copied into the case's bin, first on PATH) and a hooks-live marker it
# writes itself at run-root.sh `lw_hooks_live_dir`, or points it at its own answer stubs. Every version is derived from
# docs/cli-floor.json — no version literal here (the floor is read, one below it is computed) — and the host's
# bare-mode variable, scrubbed from every real-check call, is read by NAME from config-integrity.sh's own constant
# (CI_BARE_ENV, the one place it is spelled), so this file spells no host variable.
# LEGS (each names its acceptance criterion; PIN turns red under the brief's Pin mutations rows):
#   C1  (H7, PIN dispatch arm, PIN --config-integrity) two Queue items, the CLI at the floor, no hooks-live marker ⇒
#       PICK parks: do=park, step config-integrity, pause_reason config_integrity_refused, `## Status: paused`, one
#       `config-integrity: hooks_not_loaded (hooks_loaded:marker)` Progress line, `- config_integrity: hooks_not_loaded`
#       right after the pause_reason line, the lock released, nothing picked, the stub's argv only `--version`; the
#       marker written, `--resume` picks item 1 and its current-set drops the config_integrity line
#   C2  (R1) the real check reads an unreadable CLI (a non-zero exit; `garbage`) ⇒ the same park, `config_integrity:
#       unreadable`, nothing picked
#   C3  (R2, PIN empty answer) the seam answering nothing, `garbage`, or an unknown status (each exit 0) ⇒ the park with
#       `config_integrity: unreadable` (check:empty_answer / check:unrecognised_answer / check:unknown_status)
#   C4  (R6(c), PIN `|| true`) the seam answering `match` with exit 1 ⇒ the park, `unreadable (check:exit_1)`; a
#       refusing answer with exit 0 still parks with its own status (the decision reads the answer)
#   C5  (R6(f), PIN HERMETIC_TEST_ENV) the seam set to the `match` stub with HERMETIC_TEST_ENV unset and the stub
#       `claude` one patch below the floor ⇒ the real check ran (argv `--version`) and the driver parks cli_below_min
#   C6  (R4, PIN enum) current-set accepts `--pause-reason config_integrity_refused --config-integrity <status>`;
#       refuses --config-integrity without that reason, an unknown value and a passing status (exit 1, byte-unchanged);
#       another pause_reason removes the line
#   C7  (R4, PIN doc mirror) every restating copy of the enum names config_integrity_refused (one FAIL per copy)
#   C8  (the PICK order) ns_ceiling hands on to config-integrity on both pass paths, never straight to meta-push
#   C9  (E2 at PICK) the marker present but the bare-mode variable (its name read above) set ⇒ the park,
#       `hooks_not_loaded (hooks_loaded:<that variable>)` — so the name the scrub uses is the one the check reads
#   C10 (H7 of part 08b, PIN legs' items) the app-upgrade fixture (fixtures/config-integrity/app-upgrade.sh: a
#       HOME approved by the real owner-terminal `approve --confirm` under the TTY seam, a control check reading
#       match, then a vendor plugin + a SessionStart hook added) and the marker ⇒ the park with `config_integrity:
#       drift` and the ONE Progress line `config-integrity: drift (plugin:vendor@fixmkt)` naming the first item;
#       nothing in the run file or the instruction carries the hook's `--x`; the stub's argv only `--version`.
#       The host's session variable (unset for approve) is read by NAME from config-integrity.sh, like the bare one
#   C11 (part 08c) a drift on an instruction file at a nested path over 64 characters ⇒ the Progress line and the park
#       message name that path whole; a space and backticks in a name are still dropped
echo "-- CI. the run-start config check at PICK (config-integrity)"

P16CI_FLOOR="$(jq -r '.min_cli // empty' "$HERE/../docs/cli-floor.json" 2>/dev/null)"
P16CI_BELOW=""
if [[ "$P16CI_FLOOR" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] && [ "${BASH_REMATCH[3]}" -gt 0 ]; then
  P16CI_BELOW="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}.$((BASH_REMATCH[3] - 1))"
fi
P16CI_STUB="$HERE/fixtures/config-integrity/bin/claude"
P16CI_BARE_VAR="$(sed -n 's/^CI_BARE_ENV=\([A-Za-z_][A-Za-z0-9_]*\).*/\1/p' "$HERE/config-integrity.sh" | head -n 1)"
[ -n "$P16CI_BARE_VAR" ] || { no "CI: config-integrity.sh's CI_BARE_ENV constant not read — the bare-mode variable cannot be scrubbed"; P16CI_BARE_VAR=P16CI_NO_BARE_VAR; }
P16CI_SESSION_VAR="$(sed -n 's/^CI_SESSION_ENV=\([A-Za-z_][A-Za-z0-9_]*\).*/\1/p' "$HERE/config-integrity.sh" | head -n 1)"
[ -n "$P16CI_SESSION_VAR" ] || { no "CI: config-integrity.sh's CI_SESSION_ENV constant not read — approve cannot run"; P16CI_SESSION_VAR=P16CI_NO_SESSION_VAR; }
P16CI_A=.supervisor/requirements/p16ci/a.md; P16CI_B=.supervisor/requirements/p16ci/b.md

# p16ci_case — a run of two Queue items (a, b), an origin remote, the fixture `claude` in the case's bin and a seams
# file running the REAL check (P16CI_SF; the stub's argv log is P16CI_ARGV)
p16ci_case() {
  local n
  new_scratch "$FIX/pick-current-set-then-picked" || return 1
  mkdir -p "$CASE_ROOT/.supervisor/requirements/p16ci" || return 1
  for n in a b; do printf '# %s\n\nno touches section\n' "$n" > "$CASE_ROOT/.supervisor/requirements/p16ci/$n.md"; done
  printf '# Automate Run: p16ci config check\n## Status: running\n## Source\n- backlog p16ci\n## Run Config\n- mode: safe | limit: 5 | trust_unprotected: false\n## Queue\n- [ ] %s\n- [ ] %s\n## Current\n- item: null | status: null | pr: null | branch: null\n- pause_reason: null\n\n## Progress\n- 2026-12-24T00:00:00Z run created\n' \
    "$P16CI_A" "$P16CI_B" > "$CASE_RF"
  git -C "$CASE_ROOT" remote add origin https://github.com/acme/widgets.git >/dev/null 2>&1 || return 1
  printf '0\tpr list --state open *\t[]\n0\tpr list *\t[]\n0\tauth status*\t\n' >> "$CASE_GH"   # the trail gate reads clear
  cp "$P16CI_STUB" "$CASE_BIN/claude" && chmod +x "$CASE_BIN/claude" || return 1
  P16CI_ARGV="$CASE_DIR/claude-argv.log"; : > "$P16CI_ARGV"
  P16CI_SF="$CASE_DIR/seams.p16ci"
  printf '%s\n' NEXT_STEP_CONFIG_CHECK_CMD= "$P16CI_BARE_VAR=" "CI_STUB_ARGV_LOG=$P16CI_ARGV" CI_STUB_MODE=version \
    "CI_STUB_VERSION_LINE=$P16CI_FLOOR (Claude Code)" > "$P16CI_SF"
}
p16ci_seam() { printf '%s\n' "$1" >> "$P16CI_SF"; }   # a later line overrides an earlier one of the same name
p16ci_marker() { # writes this session's hooks-live marker where config-integrity.sh reads it
  local d
  d="$(bash -c '. "$1" && lw_hooks_live_dir "$2"' _ "$HERE/run-root.sh" "$CASE_ROOT")" && [ -n "$d" ] || return 1
  mkdir -p "$d" && : > "$d/$P_SID"
}
p16ci_pick() { p_seamed "$P16CI_SF" "$DRIVER" --start pick --non-interactive --session-id "$P_SID"; }
p16ci_answer() { # <name> <exit> <answer text> — a seam stub that prints the answer and exits; the seams file names it
  printf '#!/usr/bin/env bash\nprintf "%%s" %q\nexit %s\n' "$3" "$2" > "$CASE_BIN/$1" && chmod +x "$CASE_BIN/$1" || return 1
  p16ci_seam "NEXT_STEP_CONFIG_CHECK_CMD=$CASE_BIN/$1"
}
p16ci_json() { # <status> <kind> <name> — a CONFIG_INTEGRITY_CHECK v1 answer naming one item
  printf '{"schema_version":1,"status":"%s","legs":{"cli":{"floor":null,"actual":null,"status":"ok"},"hooks_loaded":{"status":"ok"}},"items":[{"kind":"%s","name":"%s","why":"x"}],"advisory":[],"repo_requested":[],"approved_file":"present","message":null}' "$1" "$2" "$3"
}
# p16ci_parked <status> <kind:name> — the park as C1 states it (the run file, the instruction, the lock)
p16ci_parked() {
  [ "$NC_RC" = 0 ] \
    && printf '%s' "$NC_OUT" | jq -e '.do == "park" and .step == "config-integrity" and .pause_reason == "config_integrity_refused"' >/dev/null 2>&1 \
    && grep -qx '## Status: paused' "$CASE_RF" && grep -qxF -- '- pause_reason: config_integrity_refused' "$CASE_RF" \
    && [ "$(awk '/^- pause_reason:/ { getline n; print n; exit }' "$CASE_RF")" = "- config_integrity: $1" ] \
    && [ "$(grep -cE "^- [0-9TZ:-]+ config-integrity: $1 \($2\)\$" "$CASE_RF")" = 1 ] \
    && ! grep -q ' picked ' "$CASE_RF" && grep -qxF -- '- item: null | status: null | pr: null | branch: null' "$CASE_RF" \
    && grep -q '^lock release' "$CASE_DIR/rec.log"
}
p16ci_msg() { LEG_MSG="$1: exit $NC_RC '${NC_OUT:0:240}' ${NC_ERR:0:200} $(sed -n '/^## Current/,$p' "$CASE_RF" | tr '\n' '|')"; }

# C1 — hooks_not_loaded ⇒ the park; the marker written ⇒ --resume picks item 1
leg_p16ci_park_resume() {
  p16ci_case || { LEG_MSG="scratch"; return 1; }
  p16ci_pick
  p16ci_parked hooks_not_loaded hooks_loaded:marker && [ "$(cat "$P16CI_ARGV")" = "--version" ] \
    || { p16ci_msg "park"; LEG_MSG="$LEG_MSG argv '$(tr '\n' '|' < "$P16CI_ARGV")'"; return 1; }
  p16ci_marker || { LEG_MSG="marker not written"; return 1; }
  NC_OUT="$(in_case "$DRIVER" "$P16CI_SF" bash "$DRIVER" --resume "$CASE_ROOT/.supervisor/automate" --run "$P_RUN" --non-interactive --session-id "$P_SID" 2>"$CASE_DIR/nc.err")"; NC_RC=$?
  NC_ERR="$(cat "$CASE_DIR/nc.err")"
  [ "$NC_RC" = 0 ] && grep -qE "^- [0-9TZ:-]+ picked $P16CI_A\$" "$CASE_RF" && ! grep -q '^- config_integrity:' "$CASE_RF" \
    && grep -qxF -- '- pause_reason: null' "$CASE_RF" \
    || { p16ci_msg "resume"; return 1; }
}
# C2 — the real check, an unreadable CLI
leg_p16ci_unreadable_cli() {
  local m
  for m in fail garbage; do
    p16ci_case || { LEG_MSG="scratch"; return 1; }
    p16ci_marker || { LEG_MSG="marker not written"; return 1; }
    case "$m" in fail) p16ci_seam CI_STUB_MODE=fail ;; garbage) p16ci_seam CI_STUB_VERSION_LINE=garbage ;; esac
    p16ci_pick
    p16ci_parked unreadable 'cli:version' || { p16ci_msg "$m"; return 1; }
  done
}
# C3 — empty / unrecognised / unknown-status answers (exit 0) read unreadable
leg_p16ci_empty() {
  local c ans want
  for c in empty garbage unknown; do
    case "$c" in
      empty) ans=""; want=check:empty_answer ;;
      garbage) ans="garbage"; want=check:unrecognised_answer ;;
      unknown) ans="$(p16ci_json bogus cli version)"; want=check:unknown_status ;;
    esac
    p16ci_case || { LEG_MSG="scratch"; return 1; }
    p16ci_answer "ci-$c" 0 "$ans" || { LEG_MSG="stub"; return 1; }
    p16ci_pick
    p16ci_parked unreadable "$want" || { p16ci_msg "$c"; return 1; }
  done
}
# C4 — the exit and the answer are both read: match + exit 1 parks; a refusal with exit 0 parks with its status
leg_p16ci_exit() {
  p16ci_case || { LEG_MSG="scratch"; return 1; }
  p16ci_answer ci-match-exit1 1 "$(p16ci_json match cli version)" || { LEG_MSG="stub"; return 1; }
  p16ci_pick
  p16ci_parked unreadable check:exit_1 || { p16ci_msg "match+exit 1"; return 1; }
  p16ci_case || { LEG_MSG="scratch"; return 1; }
  p16ci_answer ci-drift-exit0 0 "$(p16ci_json drift cli version)" || { LEG_MSG="stub"; return 1; }
  p16ci_pick
  p16ci_parked drift cli:version || { p16ci_msg "drift+exit 0"; return 1; }
}
# C11 — an instruction item's nested path reaches the line and the park whole; what no name token carries is dropped
leg_p16ci_path_name() {
  local p=.agent/skills/a-long-skill-name-for-the-cut/references/c++/notes-on-the-build.md
  p16ci_case || { LEG_MSG="scratch"; return 1; }
  p16ci_answer ci-drift-path 1 "$(p16ci_json drift instruction "$p \`x\`")" || { LEG_MSG="stub"; return 1; }
  p16ci_pick
  grep -qF -- "config-integrity: drift (instruction:${p}x)" "$CASE_RF" \
    && printf '%s' "$NC_OUT" | jq -e --arg p "instruction:${p}x)" '.do == "park" and (tostring | contains($p))' >/dev/null 2>&1 \
    || { p16ci_msg "nested path"; return 1; }
}
# C5 — the seam is honoured ONLY under HERMETIC_TEST_ENV=1
leg_p16ci_seam_gated() {
  [ -n "$P16CI_BELOW" ] || { LEG_MSG="no version below the floor '$P16CI_FLOOR' to derive"; return 1; }
  p16ci_case || { LEG_MSG="scratch"; return 1; }
  p16ci_marker || { LEG_MSG="marker not written"; return 1; }
  p16ci_seam "NEXT_STEP_CONFIG_CHECK_CMD=$TNS_CONFIG_MATCH"; p16ci_seam HERMETIC_TEST_ENV=
  p16ci_seam "CI_STUB_VERSION_LINE=$P16CI_BELOW"
  p16ci_pick
  p16ci_parked cli_below_min cli:version && grep -qx -- '--version' "$P16CI_ARGV" \
    || { p16ci_msg "seam without HERMETIC_TEST_ENV"; LEG_MSG="$LEG_MSG argv '$(tr '\n' '|' < "$P16CI_ARGV")'"; return 1; }
}
# C9 — a bare session parks even with a marker
leg_p16ci_bare() {
  p16ci_case || { LEG_MSG="scratch"; return 1; }
  p16ci_marker || { LEG_MSG="marker not written"; return 1; }
  p16ci_seam "$P16CI_BARE_VAR=1"
  p16ci_pick
  p16ci_parked hooks_not_loaded "hooks_loaded:$P16CI_BARE_VAR" || { p16ci_msg "bare"; return 1; }
}
# C10 — the app-upgrade case (part 08b): an approved HOME, then a vendor plugin + a SessionStart hook ⇒ drift
leg_p16ci_app_upgrade() {
  local up="$HERE/fixtures/config-integrity/app-upgrade.sh" af st out
  p16ci_case || { LEG_MSG="scratch"; return 1; }
  p16ci_marker || { LEG_MSG="marker not written"; return 1; }
  af="$CASE_DIR/seams.p16ci-approve"; cp "$P16CI_SF" "$af" || { LEG_MSG="seams copy"; return 1; }
  printf '%s\n' "$P16CI_SESSION_VAR=" HERMETIC_TEST_ENV=1 CONFIG_INTEGRITY_TTY_SEAM=tty >> "$af"
  bash "$up" home "$CASE_HOME" "$CASE_DIR/ci-up" >/dev/null 2>&1 || { LEG_MSG="fixture home"; return 1; }
  in_case "$DRIVER" "$af" bash "$HERE/config-integrity.sh" approve --project "$CASE_ROOT" --confirm >/dev/null 2>&1 \
    || { LEG_MSG="approve --confirm failed"; return 1; }
  out="$(in_case "$DRIVER" "$af" bash "$HERE/config-integrity.sh" check --project "$CASE_ROOT" --session-id "$P_SID" --json 2>"$CASE_DIR/control.err")"
  st="$(jq -r '.status' <<<"$out" 2>/dev/null)"
  # The plugin root judged here is this live checkout: name the items, and any file newer than the approval.
  [ "$st" = match ] || { LEG_MSG="the control check after approve read '$st', not match: items $(jq -c '.items' <<<"$out" 2>/dev/null) stderr '$(head -c 300 "$CASE_DIR/control.err")' newer than the approval: $(find "$HERE/.." -name .git -prune -o -newer "$af" -print 2>/dev/null | head -n 10 | tr '\n' ' ')"; return 1; }
  bash "$up" upgrade "$CASE_HOME" "$CASE_DIR/ci-up" >/dev/null 2>&1 || { LEG_MSG="the upgrade"; return 1; }
  p16ci_pick
  p16ci_parked drift 'plugin:vendor@fixmkt' && ! grep -qF -- '--x' "$CASE_RF" && ! grep -qF -- '--x' <<<"$NC_OUT$NC_ERR" \
    && [ -z "$(grep -vx -- '--version' "$P16CI_ARGV")" ] \
    || { p16ci_msg "app-upgrade"; LEG_MSG="$LEG_MSG argv '$(tr '\n' '|' < "$P16CI_ARGV")'"; return 1; }
}
# C6 — the writer: CURRENT_PAUSE_ENUM and --config-integrity
leg_p16ci_writer() {
  local b s
  p16ci_case || { LEG_MSG="scratch"; return 1; }
  in_case "$DRIVER" "$P16CI_SF" bash "$H" current-set "$CASE_RF" --pause-reason config_integrity_refused --config-integrity hooks_not_loaded >/dev/null 2>&1 \
    && grep -qxF -- '- pause_reason: config_integrity_refused' "$CASE_RF" \
    && [ "$(awk '/^- pause_reason:/ { getline n; print n; exit }' "$CASE_RF")" = '- config_integrity: hooks_not_loaded' ] \
    || { LEG_MSG="current-set refused config_integrity_refused --config-integrity hooks_not_loaded"; return 1; }
  b="$CASE_DIR/before.md"; cp "$CASE_RF" "$b"
  for s in "--pause-reason budget_deferred --config-integrity drift" "--config-integrity drift" \
           "--pause-reason config_integrity_refused --config-integrity bogus" "--pause-reason config_integrity_refused --config-integrity match"; do
    # shellcheck disable=SC2086
    if in_case "$DRIVER" "$P16CI_SF" bash "$H" current-set "$CASE_RF" $s >/dev/null 2>&1 || ! cmp -s "$b" "$CASE_RF"; then
      LEG_MSG="current-set $s was not refused byte-unchanged"; return 1
    fi
  done
  in_case "$DRIVER" "$P16CI_SF" bash "$H" current-set "$CASE_RF" --pause-reason null >/dev/null 2>&1 \
    && grep -qxF -- '- pause_reason: null' "$CASE_RF" && ! grep -q '^- config_integrity:' "$CASE_RF" \
    || { LEG_MSG="--pause-reason null did not remove the config_integrity line"; return 1; }
}
# C7 — every restating copy names the value (one FAIL line per missing copy)
p16ci_copy() { # <label> <file> <grep -E pattern>
  if grep -qE -- "$3" "$2" 2>/dev/null; then ok "CI-C7 (R4): $1 carries the new value / step"
  else no "CI-C7 (R4): $1 lacks the new value / step ($2)"; fi
}
P16CI_LW="$HERE/.."
# C8 — the PICK order: ceiling's two pass paths hand on to config-integrity
leg_p16ci_order() {
  local body
  body="$(sed -n '/^ns_ceiling() {/,/^}/p' "$DRIVER")"
  [ "$(grep -o 'NEXT=config-integrity' <<<"$body" | grep -c .)" = 2 ] && ! grep -q 'NEXT=meta-push' <<<"$body" \
    && grep -q 'NEXT=meta-push' < <(sed -n '/^ns_config_integrity() {/,/^}/p' "$DRIVER") \
    || { LEG_MSG="ns_ceiling does not hand on to config-integrity on both pass paths (or config-integrity not to meta-push)"; return 1; }
}

LEG_MSG=""; if leg_p16ci_park_resume; then ok "CI-C1 (H7): hooks_not_loaded ⇒ the config_integrity_refused park (step config-integrity, the Progress line, ## Current config_integrity: hooks_not_loaded, lock released, nothing picked, argv only --version); --resume after the marker picks item 1 and drops the line"; else no "CI-C1: $LEG_MSG"; fi
LEG_MSG=""; if leg_p16ci_unreadable_cli; then ok "CI-C2 (R1): the real check on a CLI that exits non-zero or prints garbage ⇒ the park, config_integrity: unreadable"; else no "CI-C2: $LEG_MSG"; fi
LEG_MSG=""; if leg_p16ci_empty; then ok "CI-C3 (R2): an empty, unrecognised or unknown-status answer ⇒ the park, config_integrity: unreadable"; else no "CI-C3: $LEG_MSG"; fi
LEG_MSG=""; if leg_p16ci_exit; then ok "CI-C4 (R6(c)): a match answer with exit 1 parks unreadable (check:exit_1); a drift answer with exit 0 parks drift"; else no "CI-C4: $LEG_MSG"; fi
LEG_MSG=""; if leg_p16ci_path_name; then ok "CI-C11 (08c): an instruction item's nested path keeps its slashes, its + and more than 64 characters in the Progress line and the park"; else no "CI-C11: $LEG_MSG"; fi
LEG_MSG=""; if leg_p16ci_seam_gated; then ok "CI-C5 (R6(f)): the seam set with HERMETIC_TEST_ENV unset is ignored — the real check ran and parked cli_below_min"; else no "CI-C5: $LEG_MSG"; fi
LEG_MSG=""; if leg_p16ci_writer; then ok "CI-C6 (R4): current-set accepts config_integrity_refused + --config-integrity, refuses it without that reason / an unknown or passing value byte-unchanged, and --pause-reason null removes the line"; else no "CI-C6: $LEG_MSG"; fi
p16ci_copy "runfile.sh CURRENT_PAUSE_ENUM" "$HERE/automate-helpers.d/runfile.sh" '^CURRENT_PAUSE_ENUM=".* config_integrity_refused '
p16ci_copy "automate-run.md template pause_reason line" "$P16CI_LW/docs/result-schemas/automate-run.md" '^- pause_reason: .*\|config_integrity_refused\|'
p16ci_copy "automate-run.md pause_reason field row" "$P16CI_LW/docs/result-schemas/automate-run.md" '^\| `pause_reason` \| .*`config_integrity_refused` \\\|'
p16ci_copy "sections-status-queue.md paused row" "$P16CI_LW/docs/result-schemas/automate-run/sections-status-queue.md" '^\| `paused` \|.*`config_integrity_refused`'
p16ci_copy "schema-versioning.md additive-values log" "$P16CI_LW/docs/result-schemas/schema-versioning.md" 'AUTOMATE_RUN additive `config_integrity_refused` value'
p16ci_copy "run-file.md template pause_reason line" "$P16CI_LW/skills/automate-loop/run-file.md" '^- pause_reason: .*\|config_integrity_refused\|'
p16ci_copy "run-file.md RUN-level parks row" "$P16CI_LW/skills/automate-loop/run-file.md" '^\| RUN-level parks — .*`config_integrity_refused`'
p16ci_copy "per-item-loop.md PICK step bullet" "$P16CI_LW/skills/automate-loop/per-item-loop.md" 'driver step `config-integrity`.*config_integrity_refused'
p16ci_copy "loop inventory row" "$P16CI_LW/docs/loop-inventory/automate-loop.md" '\| script:automate-next-step\.sh config-integrity \|'
p16ci_copy "driver STEPS header row" "$DRIVER" '^#   config-integrity '
p16ci_copy "driver dispatch arm" "$DRIVER" '^    config-integrity\) ns_config_integrity ;;'
LEG_MSG=""; if leg_p16ci_bare; then ok "CI-C9 (E2): a bare-mode session with a marker still parks hooks_not_loaded, naming the variable the scrub uses"; else no "CI-C9: $LEG_MSG"; fi
LEG_MSG=""; if leg_p16ci_app_upgrade; then ok "CI-C10 (H7, 08b): the app-upgrade fixture (an approved HOME, then a vendor plugin + a SessionStart hook) ⇒ the config_integrity_refused park, config_integrity: drift, the Progress line naming the first item plugin:vendor@fixmkt, no --x anywhere, argv only --version"; else no "CI-C10: $LEG_MSG"; fi
LEG_MSG=""; if leg_p16ci_order; then ok "CI-C8: ns_ceiling hands on to config-integrity on both pass paths, and config-integrity to meta-push"; else no "CI-C8: $LEG_MSG"; fi
