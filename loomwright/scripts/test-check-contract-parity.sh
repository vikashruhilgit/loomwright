#!/usr/bin/env bash
# Self-test for scripts/check-contract-parity.sh (repo-root CI guard).
# Auto-run by CI's test-*.sh loop. Deterministic, no network, no repo writes
# (fixtures live in mktemp -d).

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../.." && pwd)"
GUARD="$REPO_ROOT/scripts/check-contract-parity.sh"
[ -f "$GUARD" ] || { echo "FAIL: guard not found at $GUARD" >&2; exit 1; }

pass=0; total=0
check() { # $1 desc, $2 expected exit (0|1), then the command
  local desc="$1" want="$2"; shift 2
  total=$((total+1))
  local got=0
  "$@" >/dev/null 2>&1 || got=$?
  if [ "$got" -eq "$want" ] || { [ "$want" -eq 1 ] && [ "$got" -ne 0 ]; }; then
    echo "ok    $desc"; pass=$((pass+1))
  else
    echo "FAIL  $desc (exit $got, wanted $want)"
  fi
}

make_fixture() { # $1 = fixture dir; writes a minimal valid tree
  local d="$1"
  mkdir -p "$d/loomwright/hooks" "$d/loomwright/agents" "$d/loomwright/scripts" \
           "$d/loomwright/skills/self-heal-advisory" \
           "$d/loomwright/skills/preflight-sync" \
           "$d/loomwright/skills/supervisor-config" \
           "$d/loomwright/skills/async-orchestration" \
           "$d/loomwright/docs"
  # the gate's ENUMS scope includes this skill (v14.23.0 supervisor diet) and
  # errs loudly when a scoped file is missing — fixtures must provide it
  cat >"$d/loomwright/skills/self-heal-advisory/SKILL.md" <<'EOF2'
Advisory statuses: status: pass, status: advisory_failures, status: advisory_violations,
status: unverified, status: skipped. Gating: heal_decision: PASS / heal_decision: ESCALATED / heal_decision: null.
EOF2
  # v15.4.0 supervisor prompt refactor moved SUPERVISOR_RESULT emit sites into
  # these two skills; the ENUMS scope covers them, so fixtures must provide them
  cat >"$d/loomwright/skills/preflight-sync/SKILL.md" <<'EOF2'
Preflight emit sites: status: checkpoint on revise-scope, status: failed on abort/fail-closed.
EOF2
  cat >"$d/loomwright/skills/supervisor-config/SKILL.md" <<'EOF2'
Resume-gate refusal emit: status: failed with error resume_state_invalid.
EOF2
  # automate-speed/11 moved Supervisor Phase 0-4 emit prose (preflight / FINALIZE parks) into the
  # --legacy file; the ENUMS scope covers it, so fixtures must provide it
  cat >"$d/loomwright/docs/supervisor-legacy-phases.md" <<'EOF2'
Legacy emit sites: status: checkpoint on revise-scope, status: failed on a fail-closed park.
EOF2
  # automate-speed/15 moved the FINALIZE procedure (release re-fold abort: status: failed) into
  # this split file; the ENUMS scope covers it, so fixtures must provide it
  cat >"$d/loomwright/skills/async-orchestration/finalize.md" <<'EOF2'
FINALIZE emit site: SUPERVISOR_RESULT.status: failed with error release_refold_refused.
EOF2
  # automate-speed/15 split self-heal-advisory: the completion tail and the base-mismatch cleanup carry
  # status / heal_decision literals, so the ENUMS scope covers both split files
  cat >"$d/loomwright/skills/self-heal-advisory/completion-tail.md" <<'EOF2'
Completion tail: status: pass, status: skipped, status: unverified; heal_decision: PASS.
EOF2
  cat >"$d/loomwright/skills/self-heal-advisory/escalation.md" <<'EOF2'
Base-mismatch cleanup: status: failed, heal_decision: null; fix-task crash: status: checkpoint.
EOF2
  # hooks.json mentioning every manifest field for every matcher (pin guard satisfied)
  python3 - "$d/loomwright/hooks/hooks.json" <<'PY'
import json,sys
def prompt(fields): return "Verify block contains " + ", ".join(fields) + " fields."
mk=lambda m,f:{"matcher":f"loomwright:{m}","hooks":[{"type":"prompt","prompt":prompt(f),"timeout":30}]}
h={"hooks":{"SubagentStop":[
  mk("worker",["schema_version","task_id","status","files_modified","summary","outputs_verified","outputs_gap","out_of_lane","deviations","not_verified","no_changes","self_review","handover","routed_edit"]),
  mk("execute-manager",["schema_version","subtasks_completed","worktrees","merge_order","summary","completed_so_far","remaining","resume_context","reason","adjudication_required","missing_outputs","adjudication_options","adjudication_kind","colliding_lanes"]),
  mk("supervisor-runner",["schema_version","status","pr_url","heal_loop_ran","heal_iterations","heal_decision","heal_fixable_issues_fixed","heal_remaining_issues","heal_first_decision","heal_new_findings","error","summary","ground_truth","contract_conformance","benchmark_result","risk_classification","heal_dismissed"]),
  mk("plan-reviewer",["schema_version","decision","issues","severity","section","description","summary"]),
  mk("code-reviewer",["schema_version","decision","summary","severity","category","review_mode","audit_focus","trigger_paths_detected","scope_expanded","files_checked","contract_impact"]),
]}}
json.dump(h,open(sys.argv[1],"w"))
PY
  # agent prompts naming every required field, with in-enum literals only
  cat >"$d/loomwright/agents/worker.md" <<'EOF'
Emit WORKER_RESULT: schema_version, task_id, status: completed, files_modified,
summary, outputs_verified (status: present / status: missing), outputs_gap,
out_of_lane (optional, additive at schema_version 2 — report-only),
deviations (optional, additive at schema_version 2 — report-only),
not_verified (optional, additive at schema_version 2 — report-only),
no_changes (optional, additive at schema_version 2 — read-only subtasks).
self_review (required for completed/partial at schema_version 2 — rule 13).
handover (optional, additive at schema_version 2 — only with status: partial, rule 14).
routed_edit (optional, additive at schema_version 2 — only on a routed write seat, rule 15).
Other statuses: status: failed, status: partial.
EOF
  cat >"$d/loomwright/agents/execute-manager.md" <<'EOF'
EXECUTE_RESULT: schema_version, subtasks_completed (status: completed), worktrees,
merge_order, summary. EXECUTE_CHECKPOINT: completed_so_far, remaining (status: pending),
in_progress entries (status: in_progress), resume_context, reason. status: failed too.
Adjudication fields (conditional, validated by rule 6/6a): adjudication_required,
missing_outputs, adjudication_options, adjudication_kind, colliding_lanes.
EOF
  cat >"$d/loomwright/agents/supervisor.md" <<'EOF'
SUPERVISOR_RESULT: schema_version, status: completed | status: failed | status: checkpoint
| status: completed_with_escalation, pr_url, heal_loop_ran, heal_iterations,
heal_decision: PASS or heal_decision: ESCALATED or heal_decision: null,
heal_fixable_issues_fixed, heal_remaining_issues, heal_first_decision, heal_new_findings,
error, summary, ground_truth, contract_conformance, benchmark_result, risk_classification,
heal_dismissed.
EOF
  cat >"$d/loomwright/agents/plan-reviewer.md" <<'EOF'
PLAN_REVIEW_RESULT: schema_version, decision: PASS / decision: FAIL / decision: NEEDS_HUMAN,
issues with severity, section, description; summary.
EOF
  cat >"$d/loomwright/agents/code-reviewer.md" <<'EOF'
CODE_REVIEW_RESULT: schema_version, decision: PASS, summary, issues with severity and
category, review_mode, audit_focus, trigger_paths_detected, scope_expanded, files_checked, contract_impact.
decision: FAIL and decision: NEEDS_HUMAN are the other outcomes.
EOF
}

# ── fallback-branch fixture helpers (v15.17.0) ───────────────────────────────
# make_fixture() gives EVERY matcher a `type: prompt` hook, so on its own it
# gives the guard's command-type fallback ZERO coverage. These helpers rewrite
# a matcher into the post-conversion `type: command` shape so the fallback's
# selection rule can be exercised — and falsified.

set_command_hooks() { # $1 fixture dir, $2 matcher substring, $3.. command strings
  local d="$1" matcher="$2"; shift 2
  python3 - "$d/loomwright/hooks/hooks.json" "$matcher" "$@" <<'PY'
import json,sys
p,matcher,cmds=sys.argv[1],sys.argv[2],sys.argv[3:]
h=json.load(open(p))
for e in h["hooks"]["SubagentStop"]:
    if matcher in e["matcher"]:
        e["hooks"]=[{"type":"command","command":c} for c in cmds]
json.dump(h,open(p,"w"))
PY
}

write_validator() { # $1 fixture dir, $2 plugin-relative path, $3 comma-separated fields
  local d="$1" rel="$2" fields="$3" f
  mkdir -p "$(dirname "$d/loomwright/$rel")"
  {
    echo '#!/usr/bin/env python3'
    echo '"""Stand-in validator. Real validators name required fields as dict'
    echo 'keys / constants — that literal presence is what pin-drift follows."""'
    echo 'REQUIRED = ['
    IFS=',' read -ra _fl <<<"$fields"
    for f in "${_fl[@]}"; do echo "    \"$f\","; done
    echo ']'
  } >"$d/loomwright/$rel"
}

write_decoy() { # $1 fixture dir, $2 plugin-relative path, $3 comma-separated fields
  local d="$1" rel="$2" fields="$3" f
  mkdir -p "$(dirname "$d/loomwright/$rel")"
  {
    echo '#!/usr/bin/env bash'
    echo '# Unrelated sibling command hook — models send-telemetry-core.sh,'
    echo '# which really does mention result-block field names in passing.'
    IFS=',' read -ra _fl <<<"$fields"
    for f in "${_fl[@]}"; do echo "echo \"reporting $f\""; done
  } >"$d/loomwright/$rel"
}

write_prose_validator() { # $1 dir, $2 rel, $3 code fields, $4 prose-only field, $5 module|function|comment|bare
  # A stand-in validator that names $4 ONLY as PROSE, never in executable code —
  # the shape a real validator takes when its executable rule block is deleted
  # but the surrounding commentary keeps transcribing the rule. $5 selects which
  # of the four separable prose placements carries it.
  local d="$1" rel="$2" fields="$3" prose="$4" where="$5" f
  mkdir -p "$(dirname "$d/loomwright/$rel")"
  {
    echo '#!/usr/bin/env python3'
    if [ "$where" = module ]; then
      echo '"""Stand-in validator whose module docstring transcribes its numbered'
      echo 'rules verbatim, exactly as every real ST-1 validator does:'
      echo ''
      echo "  (4) if tests were run, $prose is present"
      echo '"""'
    else
      echo '"""Stand-in validator. Rule text lives below."""'
    fi
    echo 'REQUIRED = ['
    IFS=',' read -ra _fl <<<"$fields"
    for f in "${_fl[@]}"; do echo "    \"$f\","; done
    echo ']'
    if [ "$where" = bare ]; then
      # PEP-258 "attribute docstring": a bare string STATEMENT documenting the
      # constant above it. Not body[0] of anything, so a body[0]-only strip
      # leaves it — and it is a no-op, so it is not an executable check either.
      echo "\"\"\"The required fields. Rule (4): $prose is present when tests ran.\"\"\""
    fi
    echo ''
    echo ''
    echo 'def _missing(fields):'
    if [ "$where" = function ]; then
      echo '    """Presence helper.'
      echo ''
      echo "    Rule (4): $prose is present when tests were run."
      echo '    """'
    fi
    if [ "$where" = comment ]; then
      # Section-header comment in the real validators' own shape. `#` is not an
      # AST node, so it survives any docstring strip.
      echo "    # ── (4) $prose present when tests were run ────────────────"
      echo "    # PRESENCE, not truthiness: \`$prose: 0.0\` is a legitimate value."
    fi
    echo '    return [k for k in REQUIRED if k not in fields]'
  } >"$d/loomwright/$rel"
}

write_hashstring_validator() { # $1 dir, $2 rel path, $3 comma-separated code fields, $4 field carried after a `#`-bearing string
  # A stand-in validator that is FULLY compliant — every pinned field appears in
  # executable code — but which carries a `#` INSIDE a string literal, with $4's
  # only mention after it on the same line. Models
  # validate-launch-pad-result.py's `line.strip().startswith("#")`, that
  # parser's own comment-marker literal (cited by name, not line).
  #
  # This is the falsification for the tokenize-vs-regex implementation choice:
  # a line-based strip ("drop from the first `#` to end of line") deletes the
  # rest of that line along with the field name, and the guard then reports a
  # pin-drift that does not exist. Only a token-aware strip keeps it.
  local d="$1" rel="$2" fields="$3" after="$4" f
  mkdir -p "$(dirname "$d/loomwright/$rel")"
  {
    echo '#!/usr/bin/env python3'
    echo '"""Stand-in validator with a `#` inside a string literal."""'
    echo 'REQUIRED = ['
    IFS=',' read -ra _fl <<<"$fields"
    for f in "${_fl[@]}"; do echo "    \"$f\","; done
    echo ']'
    # SAME LINE, deliberately: a line-based strip works per line, so $4 must sit
    # AFTER the in-string `#` on that line for the corruption to be observable.
    echo "COMMENT_MARKER = \"#\"; KEY = \"$after\"  # marker above is not a comment"
    echo ''
    echo ''
    echo 'def _missing(fields):'
    echo '    return [k for k in REQUIRED + [KEY] if k not in fields]'
  } >"$d/loomwright/$rel"
}

# The supervisor-runner|supervisor.md|SUPERVISOR_RESULT| MANIFEST row's fields (the command-fallback
# legs below use it because loomwright:supervisor-runner carries a validator command hook AND the
# telemetry fan-out in the real hooks.json). SUP_FIELDS_NO_DISMISSED drops the one field the
# drift / prose legs remove, so each of those legs fails on heal_dismissed alone.
SUP_FIELDS='schema_version,status,pr_url,heal_loop_ran,heal_iterations,heal_decision,heal_fixable_issues_fixed,heal_remaining_issues,heal_first_decision,heal_new_findings,error,summary,ground_truth,contract_conformance,benchmark_result,risk_classification,heal_dismissed'
SUP_FIELDS_NO_DISMISSED='schema_version,status,pr_url,heal_loop_ran,heal_iterations,heal_decision,heal_fixable_issues_fixed,heal_remaining_issues,heal_first_decision,heal_new_findings,error,summary,ground_truth,contract_conformance,benchmark_result,risk_classification'
VALIDATOR_CMD='python3 "${CLAUDE_PLUGIN_ROOT}/scripts/validate-supervisor-result.py" || true'
DECOY_CMD='payload=$(cat); printf "%s" "$payload" | bash "${CLAUDE_PLUGIN_ROOT}/scripts/send-telemetry-core.sh" || true'

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 1. Clean fixture passes
make_fixture "$TMP/clean"
check "clean fixture passes" 0 bash "$GUARD" --root "$TMP/clean"

# 2. Missing hook-required field in an agent prompt fails (the missing-field trap class)
make_fixture "$TMP/missing-field"
# BSD sed (macOS) needs -i '' (empty backup suffix); GNU sed rejects the empty
# arg — try BSD form first, fall back to GNU on failure.
sed -i '' -e 's/scope_expanded, files_checked/scope_expanded/' "$TMP/missing-field/loomwright/agents/code-reviewer.md" 2>/dev/null \
  || sed -i -e 's/scope_expanded, files_checked/scope_expanded/' "$TMP/missing-field/loomwright/agents/code-reviewer.md"
check "missing hook-required field fails" 1 bash "$GUARD" --root "$TMP/missing-field"

# 3. Out-of-enum status literal fails (the `status: paused` class)
make_fixture "$TMP/bad-enum"
printf '\nOn crash: pause the phase (status: paused) and exit.\n' >> "$TMP/bad-enum/loomwright/agents/supervisor.md"
check "out-of-enum status literal fails" 1 bash "$GUARD" --root "$TMP/bad-enum"

# automate-speed/11: the ENUMS coverage moved with the text into docs/supervisor-legacy-phases.md
make_fixture "$TMP/bad-enum-legacy"
printf '\nOn a stop: park it (status: parked) and exit.\n' >> "$TMP/bad-enum-legacy/loomwright/docs/supervisor-legacy-phases.md"
check "out-of-enum status literal in the --legacy file fails" 1 bash "$GUARD" --root "$TMP/bad-enum-legacy"
# automate-speed/15: the ENUMS coverage moved with the FINALIZE text into async-orchestration/finalize.md
make_fixture "$TMP/bad-enum-finalize"
printf '\nOn a refused re-fold: status: refused and exit.\n' >> "$TMP/bad-enum-finalize/loomwright/skills/async-orchestration/finalize.md"
check "out-of-enum status literal in async-orchestration finalize.md fails" 1 bash "$GUARD" --root "$TMP/bad-enum-finalize"
# automate-speed/15: the ENUMS coverage moved with the completion-tail and escalation text into the self-heal-advisory split files
make_fixture "$TMP/bad-enum-tail"
printf '\nOn a stop: status: paused and exit.\n' >> "$TMP/bad-enum-tail/loomwright/skills/self-heal-advisory/completion-tail.md"
check "out-of-enum status literal in self-heal-advisory completion-tail.md fails" 1 bash "$GUARD" --root "$TMP/bad-enum-tail"
make_fixture "$TMP/bad-enum-escalation"
printf '\nOn a mismatch: heal_decision: FAILED and exit.\n' >> "$TMP/bad-enum-escalation/loomwright/skills/self-heal-advisory/escalation.md"
check "out-of-enum heal_decision literal in self-heal-advisory escalation.md fails" 1 bash "$GUARD" --root "$TMP/bad-enum-escalation"

# 4. Pin-drift: hooks.json drops a field the manifest still pins → fails
make_fixture "$TMP/pin-drift"
python3 - "$TMP/pin-drift/loomwright/hooks/hooks.json" <<'PY'
import json,sys
p=sys.argv[1]; h=json.load(open(p))
for e in h["hooks"]["SubagentStop"]:
    if "code-reviewer" in e["matcher"]:
        e["hooks"][0]["prompt"]=e["hooks"][0]["prompt"].replace(", files_checked","")
json.dump(h,open(p,"w"))
PY
check "hooks.json pin-drift fails" 1 bash "$GUARD" --root "$TMP/pin-drift"

# ── 6-9: the command-type fallback branch (AC-6c) ────────────────────────────
# Cases 1-4 above never reach it: make_fixture gives every matcher a prompt
# hook. Without these, the only thing touching the fallback is case 5 ("real
# repo tree passes") — a one-directional green check a fail-OPEN implementation
# satisfies just as happily as a correct one.

# 6. (a-i) No prompt hook + exactly one validator command hook → the guard
#    resolves the validator's SOURCE as the rule text and passes. A decoy
#    sibling command entry is present, mirroring the real post-conversion
#    matchers that also carry telemetry / progress-event hooks.
make_fixture "$TMP/cmd-fallback-ok"
write_validator "$TMP/cmd-fallback-ok" scripts/validate-supervisor-result.py "$SUP_FIELDS"
write_decoy "$TMP/cmd-fallback-ok" scripts/send-telemetry-core.sh "$SUP_FIELDS"
set_command_hooks "$TMP/cmd-fallback-ok" supervisor-runner "$VALIDATOR_CMD" "$DECOY_CMD"
check "command-fallback resolves the validator source" 0 bash "$GUARD" --root "$TMP/cmd-fallback-ok"

# 7. (a-ii) THE FAIL-OPEN FALSIFICATION (R0b). Same shape, but heal_dismissed
#    is dropped from the validator source while the decoy sibling script still
#    mentions it. An implementation that concatenated every command entry's
#    source would find the field in send-telemetry-core.sh and PASS — green
#    while enforcing nothing. Correct selection greps only the validator and
#    fires pin-drift.
make_fixture "$TMP/cmd-fallback-drift"
write_validator "$TMP/cmd-fallback-drift" scripts/validate-supervisor-result.py \
  "$SUP_FIELDS_NO_DISMISSED"
write_decoy "$TMP/cmd-fallback-drift" scripts/send-telemetry-core.sh "$SUP_FIELDS"
set_command_hooks "$TMP/cmd-fallback-drift" supervisor-runner "$VALIDATOR_CMD" "$DECOY_CMD"
check "command-fallback pin-drift fails despite decoy sibling mentioning the field" 1 \
  bash "$GUARD" --root "$TMP/cmd-fallback-drift"

# 8. (b) Zero validator command entries — only unrelated scripts. Must ERROR,
#    not fall through to an unrelated script and not silently pass.
make_fixture "$TMP/cmd-fallback-none"
write_decoy "$TMP/cmd-fallback-none" scripts/send-telemetry-core.sh "$SUP_FIELDS"
set_command_hooks "$TMP/cmd-fallback-none" supervisor-runner "$DECOY_CMD" \
  'bash "${CLAUDE_PLUGIN_ROOT}/scripts/send-webhook.sh" || true'
check "no validator command entry errors (not silently passes)" 1 \
  bash "$GUARD" --root "$TMP/cmd-fallback-none"

# 9. (c) Two validator-matching command entries — ambiguous rule source. Must
#    ERROR rather than pick one by hook ordering that nothing asserts.
make_fixture "$TMP/cmd-fallback-two"
write_validator "$TMP/cmd-fallback-two" scripts/validate-supervisor-result.py "$SUP_FIELDS"
write_validator "$TMP/cmd-fallback-two" scripts/validate-supervisor2-result.py "$SUP_FIELDS"
set_command_hooks "$TMP/cmd-fallback-two" supervisor-runner "$VALIDATOR_CMD" \
  'python3 "${CLAUDE_PLUGIN_ROOT}/scripts/validate-supervisor2-result.py" || true'
check "two validator command entries error (ambiguous rule source)" 1 \
  bash "$GUARD" --root "$TMP/cmd-fallback-two"

# ── 10-11: PROSE MUST NOT SATISFY THE PIN-DRIFT GREP ─────────────────────────
# The R0b fail-open class one layer deeper. Cases 6-9 all put field names in
# executable code, so they cannot tell a guard that greps the validator's RAW
# source from one that greps only its CODE. Every real ST-1 validator opens
# with a docstring transcribing its numbered rules verbatim, so deleting an
# executable rule block leaves the field named in prose and an unstripped guard
# stays green while enforcing nothing.

# 10. Field named ONLY in the MODULE docstring → pin-drift, not a pass.
make_fixture "$TMP/cmd-fallback-prose-module"
write_prose_validator "$TMP/cmd-fallback-prose-module" scripts/validate-supervisor-result.py \
  "$SUP_FIELDS_NO_DISMISSED" heal_dismissed module
set_command_hooks "$TMP/cmd-fallback-prose-module" supervisor-runner "$VALIDATOR_CMD"
check "field named only in the module docstring fails (prose is not a check)" 1 \
  bash "$GUARD" --root "$TMP/cmd-fallback-prose-module"

# 11. Same, but the field survives only in a FUNCTION docstring. Stripping just
#     the module docstring narrows the hole without closing it: on the real
#     tree files_modified survives only in validate-worker-result.py's
#     _non_empty_list() docstring, and worktrees only in
#     validate-execute-result.py's _check_worktree_paths(), once their
#     executable checks are deleted. Verified: this fixture passes against a
#     module-docstring-only strip, so without it the two implementations are
#     indistinguishable to this suite.
make_fixture "$TMP/cmd-fallback-prose-fn"
write_prose_validator "$TMP/cmd-fallback-prose-fn" scripts/validate-supervisor-result.py \
  "$SUP_FIELDS_NO_DISMISSED" heal_dismissed function
set_command_hooks "$TMP/cmd-fallback-prose-fn" supervisor-runner "$VALIDATOR_CMD"
check "field named only in a function docstring fails (module-only strip is not enough)" 1 \
  bash "$GUARD" --root "$TMP/cmd-fallback-prose-fn"

# 12. Same, but the field survives only in a `#` COMMENT. Comments are not AST
#     nodes, so ANY docstring strip — module, or module+class+function — leaves
#     them fully intact: the third placement, and the one the real validators
#     carry most of (a section-header comment per rule block; qa has 4 such
#     comment-lines, execute 2, supervisor 2, plan-review 2). Verified a genuine
#     REGRESSION test, not a control: this fixture PASSES the shipped
#     docstring-only implementation at 8b09b54 and fails only after the comment
#     strip is added. (Case 14 is what forces that strip to be tokenize-based
#     rather than line-based — this case alone does not distinguish them.)
make_fixture "$TMP/cmd-fallback-prose-comment"
write_prose_validator "$TMP/cmd-fallback-prose-comment" scripts/validate-supervisor-result.py \
  "$SUP_FIELDS_NO_DISMISSED" heal_dismissed comment
set_command_hooks "$TMP/cmd-fallback-prose-comment" supervisor-runner "$VALIDATOR_CMD"
check "field named only in a # comment fails (docstring strip alone is not enough)" 1 \
  bash "$GUARD" --root "$TMP/cmd-fallback-prose-comment"

# 13. Same, but the field survives only in a BARE STRING STATEMENT that is not
#     body[0] — the PEP-258 attribute-docstring convention, or a stray no-op
#     left by a partial deletion. The fourth placement: a body[0]-only strip
#     (which is what "strip docstrings" usually means) leaves it, and it is a
#     statement evaluated for no effect, so it is prose by construction.
#     Verified a genuine regression test: this fixture PASSES the shipped
#     8b09b54 implementation AND passes a comment-strip-only variant of the fix.
make_fixture "$TMP/cmd-fallback-prose-bare"
write_prose_validator "$TMP/cmd-fallback-prose-bare" scripts/validate-supervisor-result.py \
  "$SUP_FIELDS_NO_DISMISSED" heal_dismissed bare
set_command_hooks "$TMP/cmd-fallback-prose-bare" supervisor-runner "$VALIDATOR_CMD"
check "field named only in a bare string statement fails (body[0]-only strip is not enough)" 1 \
  bash "$GUARD" --root "$TMP/cmd-fallback-prose-bare"

# 14. THE TOKENIZE-VS-REGEX FALSIFICATION, and the only case here that is
#     direction-reversed: a FULLY COMPLIANT validator must still PASS (exit 0)
#     when a `#` appears inside a string literal. Cases 10-13 all expect exit 1,
#     so a naive line-based `#` strip satisfies every one of them — over-
#     stripping only ever helps a test that wants failure. This case is what
#     distinguishes the two implementations: `COMMENT_MARKER = "#"` followed by
#     `KEY = "heal_dismissed"` on the next line, with heal_dismissed
#     appearing NOWHERE else in code. A line-based strip truncates at the `#`
#     inside the string, corrupting the source it hands to the grep; tokenize
#     removes only the real trailing comment. Verified: this fixture FAILS
#     (spurious pin-drift) against a line-based strip and passes against
#     tokenize. Models validate-launch-pad-result.py's `startswith("#")` literal.
make_fixture "$TMP/cmd-fallback-hash-in-string"
write_hashstring_validator "$TMP/cmd-fallback-hash-in-string" scripts/validate-supervisor-result.py \
  "$SUP_FIELDS_NO_DISMISSED" heal_dismissed
set_command_hooks "$TMP/cmd-fallback-hash-in-string" supervisor-runner "$VALIDATOR_CMD"
check "a \`#\` inside a string literal does not corrupt the source (tokenize, not a line strip)" 0 \
  bash "$GUARD" --root "$TMP/cmd-fallback-hash-in-string"

# 5. The guard passes against the REAL repo tree. Deliberately NOT a pure
#    fixture test: this is an integration invariant (the gate must hold on the
#    committed tree), so an agent edit that trips the gate fails here too —
#    a double signal with the CI step, by design.
check "real repo tree passes" 0 bash "$GUARD" --root "$REPO_ROOT"

# ── 15. One-off negation check: WORKER_RESULT MANIFEST row vs RESULT_SCHEMAS.md pairing ──
# check-contract-parity.sh has NO runtime read of docs/RESULT_SCHEMAS.md — its two checks
# (field presence, enum literals) derive their field list from hooks.json + the validator
# source + the agent prompt only (see the header comment above). So this is a STANDALONE
# pin, not a third Check inside the guard itself: it exists to demonstrate, for the
# harness-port/01-worker-rules item's acceptance criteria (same pattern this section used for
# the six-phase-loop-gaps/01 worker-deviations item that introduced it), that "the MANIFEST
# row omits `not_verified` while RESULT_SCHEMAS.md still documents it" is a REAL, catchable
# divergence rather than a silent no-op — the two files are meant to move together even
# though nothing mechanically forces it today.
# docs/RESULT_SCHEMAS.md is an index; the WORKER_RESULT section lives in its split file.
RESULT_SCHEMAS="$REPO_ROOT/loomwright/docs/result-schemas/worker-result.md"
# No separate existence pre-check here: a missing RESULT_SCHEMAS.md makes the
# grep below fail on its own, which the counted check at line ~403 already
# treats as a real FAIL (an uncounted pre-check here previously printed a
# misleading "FAIL" that never incremented total/pass — PR #257 review nit).
# `(,[a-z_]+)*` tolerates later validated-when-present fields appended after
# not_verified (no_changes, rule 12) without weakening the pairing: the row must still
# name not_verified as a whole comma-delimited field.
MANIFEST_ROW_RE='^worker\|worker\.md\|WORKER_RESULT\|.*,not_verified(,[a-z_]+)*$'

total=$((total+1))
if grep -qE "$MANIFEST_ROW_RE" "$GUARD" && grep -q 'not_verified: object\[\]' "$RESULT_SCHEMAS"; then
  echo "ok    WORKER_RESULT MANIFEST row carries not_verified AND RESULT_SCHEMAS.md documents it (paired)"
  pass=$((pass+1))
else
  echo "FAIL  WORKER_RESULT MANIFEST row / RESULT_SCHEMAS.md not_verified pairing missing"
fi

# MUTATION: revert a COPY's MANIFEST row to omit not_verified (RESULT_SCHEMAS.md — the real,
# untouched file — still lists it). Confirms the mutant actually mutated (control) and that
# the divergence it creates is one the pairing check above can detect.
REVERTED="$TMP/check-contract-parity-reverted.sh"
sed -E "s/${MANIFEST_ROW_RE}/worker|worker.md|WORKER_RESULT|schema_version,task_id,status,files_modified,summary,outputs_verified,outputs_gap,out_of_lane,deviations/" \
  "$GUARD" > "$REVERTED"

total=$((total+1))
if [ -s "$REVERTED" ] && ! cmp -s "$GUARD" "$REVERTED"; then
  echo "ok    negation mutant is non-empty and differs from the original (a valid mutant)"
  pass=$((pass+1))
else
  echo "FAIL  negation mutant invalid (empty, or identical to the original) — cannot be trusted"
fi

total=$((total+1))
if grep -qE "$MANIFEST_ROW_RE" "$REVERTED"; then
  echo "FAIL  negation check: reverted copy still carries not_verified in its MANIFEST row — the mutant did not mutate what it claims"
else
  if grep -q 'not_verified: object\[\]' "$RESULT_SCHEMAS"; then
    echo "ok    negation check: reverted MANIFEST row omits not_verified while RESULT_SCHEMAS.md still documents it — a real, catchable mismatch"
    pass=$((pass+1))
  else
    echo "FAIL  negation check: RESULT_SCHEMAS.md no longer documents not_verified — cannot demonstrate the divergence"
  fi
fi

# self_review (rule 13, implementation-quality/02 Part IQ01) — same pairing as
# not_verified above: the MANIFEST row names it AND worker-result.md documents it.
SR_ROW_RE='^worker\|worker\.md\|WORKER_RESULT\|.*,self_review(,[a-z_]+)*$'
total=$((total+1))
if grep -qE "$SR_ROW_RE" "$GUARD" && grep -q 'self_review: object\[\]' "$RESULT_SCHEMAS"; then
  echo "ok    WORKER_RESULT MANIFEST row carries self_review AND worker-result.md documents it (paired)"
  pass=$((pass+1))
else
  echo "FAIL  WORKER_RESULT MANIFEST row / worker-result.md self_review pairing missing"
fi
SR_REVERTED="$TMP/check-contract-parity-sr-reverted.sh"
sed -E '/^worker\|worker\.md\|WORKER_RESULT\|/s/,self_review//' "$GUARD" > "$SR_REVERTED"
total=$((total+1))
if [ -s "$SR_REVERTED" ] && ! cmp -s "$GUARD" "$SR_REVERTED" && bash -n "$SR_REVERTED" && ! grep -qE "$SR_ROW_RE" "$SR_REVERTED"; then
  echo "ok    self_review negation mutant is valid (non-empty, differs, parses) and the pairing check no longer matches it"
  pass=$((pass+1))
else
  echo "FAIL  self_review negation mutant invalid or still matched — the pairing check is vacuous"
fi

# handover (rule 14, the worker handover) — same pairing as self_review above:
# the MANIFEST row names it AND worker-result.md documents it.
HO_ROW_RE='^worker\|worker\.md\|WORKER_RESULT\|.*,handover(,[a-z_]+)*$'
total=$((total+1))
if grep -qE "$HO_ROW_RE" "$GUARD" && grep -q 'handover: string' "$RESULT_SCHEMAS"; then
  echo "ok    WORKER_RESULT MANIFEST row carries handover AND worker-result.md documents it (paired)"
  pass=$((pass+1))
else
  echo "FAIL  WORKER_RESULT MANIFEST row / worker-result.md handover pairing missing"
fi
HO_REVERTED="$TMP/check-contract-parity-ho-reverted.sh"
sed -E '/^worker\|worker\.md\|WORKER_RESULT\|/s/,handover//' "$GUARD" > "$HO_REVERTED"
total=$((total+1))
if [ -s "$HO_REVERTED" ] && ! cmp -s "$GUARD" "$HO_REVERTED" && bash -n "$HO_REVERTED" && ! grep -qE "$HO_ROW_RE" "$HO_REVERTED"; then
  echo "ok    handover negation mutant is valid (non-empty, differs, parses) and the pairing check no longer matches it"
  pass=$((pass+1))
else
  echo "FAIL  handover negation mutant invalid or still matched — the pairing check is vacuous"
fi

# routed_edit (rule 15, routed write seats) — same pairing as handover above:
# the MANIFEST row names it AND worker-result.md documents it.
RE_ROW_RE='^worker\|worker\.md\|WORKER_RESULT\|.*,routed_edit(,[a-z_]+)*$'
total=$((total+1))
if grep -qE "$RE_ROW_RE" "$GUARD" && grep -q 'routed_edit: object' "$RESULT_SCHEMAS"; then
  echo "ok    WORKER_RESULT MANIFEST row carries routed_edit AND worker-result.md documents it (paired)"
  pass=$((pass+1))
else
  echo "FAIL  WORKER_RESULT MANIFEST row / worker-result.md routed_edit pairing missing"
fi
RE_REVERTED="$TMP/check-contract-parity-re-reverted.sh"
sed -E '/^worker\|worker\.md\|WORKER_RESULT\|/s/,routed_edit//' "$GUARD" > "$RE_REVERTED"
total=$((total+1))
if [ -s "$RE_REVERTED" ] && ! cmp -s "$GUARD" "$RE_REVERTED" && bash -n "$RE_REVERTED" && ! grep -qE "$RE_ROW_RE" "$RE_REVERTED"; then
  echo "ok    routed_edit negation mutant is valid (non-empty, differs, parses) and the pairing check no longer matches it"
  pass=$((pass+1))
else
  echo "FAIL  routed_edit negation mutant invalid or still matched — the pairing check is vacuous"
fi

echo "----"
echo "test-check-contract-parity: $pass/$total passed"
[ "$pass" -eq "$total" ]
