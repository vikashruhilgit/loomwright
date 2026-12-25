declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# 00-shared — what more than one pool group reads: exports, stubs and helper definitions moved verbatim out
# of 01 / 02 / 03 (2026-12-11), so a group that does not run 01-create-to-wait still runs under the same
# environment those parts set up for it. Sourced by the runner before any part, in every group.
# ---- from 01-create-to-wait.sh ----
# af/39e: every lane / phase launch registers in proc-registry.sh — the suite's own registry under $T (sourced at
# top level, so it holds for every later part), never the real home
export LOOMWRIGHT_PROC_REGISTRY_DIR="$T/procs"
# Every base read of a bundle copy run from a scratch dir (the mutants below) needs the real resolver,
# which is not beside it — the seam points at it (fail CLOSED otherwise: no launch, no lane).
export LOOMWRIGHT_LANES_RESOLVE_BASE="$HERE/resolve-base-branch.sh"
# the mutants folder every part writes its mutants into
MUT="$T/mut"; mkdir -p "$MUT"
# the J question and its relay-hook input (J, K, AD, 05, 06)
Q2='[{"question":"Which color?","header":"Color","multiSelect":false,"options":[{"label":"Red","description":"r"},{"label":"Blue","description":"b"}]},{"question":"Which extras?","header":"Extras","multiSelect":true,"options":[{"label":"A","description":"a"},{"label":"B","description":"b"},{"label":"C","description":"c"}]}]'
hook_in() { jq -n -c --arg ev "$1" --arg cwd "$2" --arg id "$3" --argjson q "${4:-$Q2}" '{hook_event_name: $ev, cwd: $cwd, tool_use_id: $id, tool_name: "AskUserQuestion", tool_input: {questions: $q}}'; }
# the stub claude's deferred-question line (K onward)
export STUB_DEFER_LINE="$(jq -n -c --argjson q "$Q2" '{type: "result", subtype: "success", stop_reason: "tool_deferred", session_id: "sess-123", deferred_tool_use: {id: "toolu_q1", name: "AskUserQuestion", input: {questions: $q}}}')"
# the lane-status / keep-awake stubs (Q onward): no real pgrep, ci-slot, caffeinate or pmset is ever read
cat > "$T/pgrep-stub" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *caffeinate*) [ -n "${STUB_CAFF_HELD:-}" ] && { echo 777; exit 0; }; exit 1 ;;
  *) exit 1 ;;
esac
EOF
cat > "$T/ci-stub.sh" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = status ] && [ -n "${STUB_CI_JSON:-}" ] && printf '%s\n' "$STUB_CI_JSON"; exit 0
EOF
cat > "$T/caff-stub" <<'EOF'
#!/usr/bin/env bash
echo "caffeinate $*" >> "$CAFF_LOG"
EOF
chmod +x "$T/pgrep-stub" "$T/ci-stub.sh" "$T/caff-stub"
export LOOMWRIGHT_LANES_PGREP="$T/pgrep-stub" LOOMWRIGHT_LANES_CI_SLOT="$T/ci-stub.sh"
export LOOMWRIGHT_LANES_CAFFEINATE="$T/caff-stub" CAFF_LOG="$T/caff.log" LOOMWRIGHT_LANES_BOOT_EPOCH=1000000000
export LOOMWRIGHT_LANES_UNAME=Darwin LOOMWRIGHT_LANES_COORDINATOR_PID=4242
# the run-start config check seam (NEXT_STEP_CONFIG_CHECK_CMD, honoured only under HERMETIC_TEST_ENV=1): every
# part that drives the real automate-next-step.sh through PICK reads `match`, so no part needs a stub `claude`
# that answers --version or a hooks-live marker — the check's own legs are tested in test-config-integrity.sh
cat > "$T/config-check-match" <<'EOF'
#!/usr/bin/env bash
echo '{"schema_version":1,"status":"match","legs":{"cli":{"floor":null,"actual":null,"status":"ok"},"hooks_loaded":{"status":"ok"}},"items":[],"advisory":[],"repo_requested":[],"approved_file":"present","message":null}'
EOF
chmod +x "$T/config-check-match"
export NEXT_STEP_CONFIG_CHECK_CMD="$T/config-check-match"
# pmset stub: prints $PMSET_OUT's content (none by default), so the real Mac's power assertions — the
# Claude desktop app holds one while it works — never leak into keep_awake.
printf '%s\n' '#!/usr/bin/env bash' '[ "$*" = "-g assertions" ] && [ -s "${PMSET_OUT:-}" ] && cat "$PMSET_OUT"; exit 0' > "$T/pmset-stub"
chmod +x "$T/pmset-stub"; export LOOMWRIGHT_LANES_PMSET="$T/pmset-stub" PMSET_OUT="$T/pmset.out"
# ---- from 02-readiness-to-convert.sh ----
export LEDGER_CALLS="$T/ledger.calls"; : > "$LEDGER_CALLS"
hso() { jq -r -c ".hookSpecificOutput$1" <<<"$2" 2>/dev/null; }   # <field path> <hook output> — a field of the hook response
xdec() { hso .permissionDecision "$1"; }
cur_line() { awk '/^## Current/ { c = 1; next } /^## / { c = 0 } c && /^- (item|pause_reason):/' "$1" | tr '\n' '|'; }
# ---- from 03-fixes-to-finalize.sh (04-fleet-closeout-to-optout reads them too) ----
zq() { # <lane_dir> <tool_use_id> <session> — a recorded question the lane parked on (deferred)
  jq -n -c --argjson q "$Q2" --arg id "$2" '{id: $id, asked_at: "2026-10-08T00:00:00Z", questions: $q}' > "$1/.supervisor/inbox/questions/$2.json"
  jq -n -c --argjson q "$Q2" --arg id "$2" --arg s "$3" '{type: "result", subtype: "success", stop_reason: "tool_deferred", session_id: $s, deferred_tool_use: {id: $id, input: {questions: $q}}}' >> "$(dirname "$1")/$(basename "$1").stream.log"
}
SC="$T/scripts-copy"; cp -R "$HERE" "$SC"
printf '#!/usr/bin/env bash\necho "on test-meta"\n' > "$SC/setup-memory.sh"
export REMOTE11="$T/remote11"; mkdir -p "$REMOTE11"
cat > "$T/meta-f11.sh" <<'EOF'
#!/usr/bin/env bash
echo "meta-sync $*" >> "$META_LOG"
root=""; pf=""; prev=""
for a in "$@"; do case "$prev" in --root) root="$a" ;; --paths-from) pf="$a" ;; esac; prev="$a"; done
managed() { (cd "$root" && find .supervisor/requirements .supervisor/jobs/done .supervisor/jobs/failed .supervisor/automate .supervisor/postmortem \
  -type f \( -name '*.md' -o -name '*.dismissed-decisions' -o -name results.jsonl \) 2>/dev/null | env LC_ALL=C sort); }
case "$1" in
  push) echo "f11-paths: $(tr '\n' ' ' < "$pf")" >> "$META_LOG"
        while IFS= read -r p; do [ -n "$p" ] || continue
          if [ -f "$root/$p" ]; then mkdir -p "$REMOTE11/$(dirname "$p")"; cp "$root/$p" "$REMOTE11/$p"; else rm -f "$REMOTE11/$p"; fi
        done < "$pf"; echo "meta_sync: pushed abc"; exit 0 ;;
  status) n=0; ps=""; for p in $(managed); do cmp -s "$root/$p" "$REMOTE11/$p" || { n=$((n + 1)); ps="$ps  $p
"; }; done
          if [ "$n" = 0 ]; then echo "synced abc on test-meta"; else echo "local_ahead $n"; case " $* " in *" --paths "*) printf '%s' "$ps" ;; esac; fi; exit 0 ;;
  pull) exit 0 ;;
  # the read-only dry run: STUB_SCRUB_HIT=<path> names that path a forge_slug hit, else clean
  scrub) if [ -n "${STUB_SCRUB_HIT:-}" ] && grep -qxF -- "$STUB_SCRUB_HIT" "$pf"; then
           echo "meta_sync: scrub-hit $STUB_SCRUB_HIT:-: forge_slug" >&2; exit 2; fi
         # STUB_SCRUB_HOME=<dir>: a listed file holding `<dir>/` is a home_path hit (the real rule, narrowed)
         if [ -n "${STUB_SCRUB_HOME:-}" ]; then while IFS= read -r p; do
           [ -n "$p" ] && grep -qF -- "$STUB_SCRUB_HOME/" "$root/$p" 2>/dev/null && { echo "meta_sync: scrub-hit $p:1: home_path" >&2; exit 2; }
         done < "$pf"; fi
         echo "meta_sync: clean ($(awk 'END { print NR }' "$pf") file(s) scanned)"; exit 0 ;;
esac
EOF
cat > "$T/gh-f11" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$T_GH11"
case "$1 $2" in "pr view") printf '{"state":"%s","mergedAt":null}\n' "${STUB_PR_STATE:-OPEN}" ;; *) exit 1 ;; esac
EOF
chmod +x "$T/meta-f11.sh" "$T/gh-f11"; export T_GH11="$T/gh-f11.calls"
cat > "$T/ab-gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$T_ABGH"
st="${STUB_PR_STATE:-OPEN}"; ma=null; [ "$st" = MERGED ] && ma='"2026-10-10T00:00:00Z"'
case "$1 $2" in
  "auth status") exit 0 ;;
  "pr view") printf '{"state":"%s","mergedAt":%s,"headRefName":"feature/ab","headRefOid":"1111111111111111111111111111111111111111"}\n' "$st" "$ma" ;;
  *) exit 1 ;;
esac
EOF
cat > "$T/ab-spy.sh" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "\$T_ABSPY"
[ "\$1" = closeout ] && echo "CC=\${CLAUDECODE-unset} PID=\${CLAUDE_PID-unset}" >> "\$T_ABENV"
[ "\$1" = closeout ] && echo "closeout HOLDER=\${LOOMWRIGHT_HOLDER_PID-unset} SELF=\$\$" >> "\$T_ABHOLD"
exec bash "$SC/automate-helpers.sh" "\$@"
EOF
chmod +x "$T/ab-gh" "$T/ab-spy.sh"; export T_ABGH="$T/ab-gh.calls" T_ABSPY="$T/ab-spy.log" T_ABENV="$T/ab-spy.env"; mkdir -p "$T/remote-ab"
# The finalize-empty half of the holder pin (AC 9): a helpers shim that records LOOMWRIGHT_HOLDER_PID and
# its own pid for finalize-empty, then execs the real helper; setup-memory.sh beside it forwards (the
# lane reads finalize-empty's mode through `dirname "$HELPERS"`). Used only where AB_HELPERS names it.
export T_ABHOLD="$T/ab-spy.holder"; mkdir -p "$T/abh"
cat > "$T/abh/automate-helpers.sh" <<EOF
#!/usr/bin/env bash
[ "\$1" = finalize-empty ] && echo "finalize-empty HOLDER=\${LOOMWRIGHT_HOLDER_PID-unset} SELF=\$\$" >> "\$T_ABHOLD"
exec bash "$SC/automate-helpers.sh" "\$@"
EOF
printf '#!/usr/bin/env bash\nexec bash "%s/setup-memory.sh" "$@"\n' "$SC" > "$T/abh/setup-memory.sh"
chmod +x "$T/abh/automate-helpers.sh" "$T/abh/setup-memory.sh"
ae() { REMOTE11="$T/remote-ae" LOOMWRIGHT_LANES_META_SYNC="$T/meta-f11.sh" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" \
  LOOMWRIGHT_LANES_TRAIL="$T/ab-spy.sh" LOOMWRIGHT_GH_BIN="$T/ab-gh" bash "$S" "$@" 2>&1; }
ae_lane() { # <parent_rf> <lanes_root> <n> <req> <pr> <status> [<item>] — a launched-then-exited lane at <status>
  local id="$(basename "$1" .md)-L$3"
  run lane-create "$1" "${7:-$(tal_item "$3")}" "$3" >/dev/null; ABL="$2/L$3"; ABRF="$ABL/.supervisor/automate/$id.md"
  LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$ABL" --owner-command "$OWN" >/dev/null; wait_gone "$ABL"
  mkdir -p "$ABL/$(dirname "$4")" "$ABL/.supervisor/jobs/done"
  printf '# req\n\n## Status: pending\n' > "$ABL/$4"
  printf '# brief\n- **Source requirement:** %s\n\n## Outcome\n- **PR:** %s\n' "$4" "$5" > "$ABL/.supervisor/jobs/done/2026-10-10-$id.md"
  printf '# Automate Run: %s\n\n## Status: paused\n\n## Source\n- backlog: lane\n\n## Run Config\n- limit: 1\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: %s | pr: %s | branch: feature/ae\n- pause_reason: %s\n\n## Progress\n- 2026-10-10T00:00:00Z drain READY\n' \
    "$id" "$4" "$4" "$6" "$5" "$6" > "$ABRF"
}
