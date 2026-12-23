# =============================================================================
# =============================================================================
# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 05-gate-eval-harness; fi
echo "== E. auto-merge gate (SELF-RESOLVING, red-team-hardening/03): fail CLOSED on EACH condition; ctx-owned-key refusal; all-pass MERGE fires once =="

WD="$(mktemp -d)"; WD="$(cd "$WD" && pwd -P)"; BIN="$WD/bin"; make_stub_bin "$BIN"
export GH_STUB_DIR="$WD/ghstub"; mkdir -p "$GH_STUB_DIR"

# E_ROOT — the `--root` every gate case hands the gate: a REAL git checkout
# (automate-followups/16 — condition 7 now pins `--root` to the live PR head and a
# clean tree before it trusts the rules verdict). Its committed tree tracks one file
# under each engine-owned path (.supervisor/ and $E_MEM, the agent-memory store) plus a
# .gitignore, so Section R can dirty them. Every fixture file (ctx.json, stubs, result
# artifacts) lives in $WD OUTSIDE the checkout, so the harness never dirties it.
# E_PR_HEAD is the head the stubbed `gh pr view` reports AND pass_ctx's `ready_sha`
# (cond 2 holds); it defaults to the checkout's own HEAD (E_HEAD), so every
# pre-existing case reaches cond 7 on an at-head, clean checkout exactly as before.
# E_TIP is a real child commit the checkout is NOT on (built with commit-tree, so the
# working tree is untouched) — the "PR moved on, the checkout did not" head.
# gate() runs with GIT_CEILING_DIRECTORIES=$WD so a non-checkout root under $WD can
# never be resolved to some enclosing repo of the temp dir.
E_ROOT="$WD/checkout"
E_MEM=".claude/agent-memory"   # the gate's second engine-owned exclusion (repo-relative)
mkdir -p "$E_ROOT/sub" "$E_ROOT/.supervisor/automate" "$E_ROOT/$E_MEM/loomwright:code-reviewer"
( cd "$E_ROOT" && git init -q && git config user.email t@t && git config user.name t && git config commit.gpgsign false \
    && echo a > sub/a && echo run > .supervisor/automate/run.md \
    && echo mem > "$E_MEM/loomwright:code-reviewer/MEMORY.md" \
    && printf 'ignored.log\nignored-dir/\n' > .gitignore && git add -A && git commit -qm init \
    && git update-ref refs/remotes/origin/main HEAD \
    && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main ) >/dev/null 2>&1
# ^ origin/HEAD → origin/main, recorded as a clone records it: condition 2 resolves
# the base (condition 6 reuses it as its diff base) through the REAL sibling
# resolve-base-branch.sh in --root (copied beside the gate below), so the checkout
# names its base on disk — never a hardcoded `main` fallback, and no set-head / gh
# network step is reached.
E_HEAD="$(git -C "$E_ROOT" rev-parse --verify -q HEAD 2>/dev/null)" || E_HEAD=""
E_TIP="$(git -C "$E_ROOT" commit-tree "HEAD^{tree}" -p HEAD -m tip 2>/dev/null)" || E_TIP=""
E_PR_HEAD="$E_HEAD"
if [ -n "$E_HEAD" ] && [ -n "$E_TIP" ] && [ "$E_HEAD" != "$E_TIP" ] \
   && [ -z "$(git -C "$E_ROOT" status --porcelain -uall 2>/dev/null)" ]; then
  ok "E harness: a real, clean git checkout at E_HEAD plus a distinct child commit E_TIP"
else
  no "E harness: could not build the git checkout (head='$E_HEAD' tip='$E_TIP') — every gate case below is meaningless"
fi

# The gate now finds classify-risk.sh via a SIBLING lookup ($(dirname "$0")), so
# tests run against a scratch COPY of automate-helpers.sh alongside a STUBBED
# classify-risk.sh (never the real git-diffing script) — mirrors the brief_repair
# sibling-lookup precedent already used by Section G.
GWD="$WD/gharness"; mkdir -p "$GWD"
cp "$H" "$GWD/automate-helpers.sh"
cp "$HERE/resolve-base-branch.sh" "$GWD/resolve-base-branch.sh"   # cond 2's base: the REAL one resolver
cp "$HERE/required-checks-rulesets.sh" "$HERE/gate-ruleset-bypass.sh" "$HERE/protection-paid-plan.sh" "$GWD/"   # cond 4: the REAL ruleset reader + detail/bypass judge
cp "$HERE/checks-rollup.sh" "$GWD/"   # cond 5: the REAL whole-rollup judgement + ignore_checks reader
cat > "$GWD/classify-risk.sh" <<'RISK'
#!/usr/bin/env bash
set -u
# argv log: condition 6 must pass the RESOLVED remote-tracking base, never a bare `main`.
[ -n "${GH_STUB_DIR:-}" ] && printf '%s\n' "$*" >> "$GH_STUB_DIR/risk-called.log"
if [ -n "${GH_STUB_DIR:-}" ] && [ -f "$GH_STUB_DIR/risk.json" ]; then
  cat "$GH_STUB_DIR/risk.json"
else
  echo '{"high_risk": false, "reasons": [], "changed_files": 0, "changed_lines": 0, "source": "classify-risk.sh"}'
fi
RISK
chmod +x "$GWD/classify-risk.sh"
# Condition 7's sibling rules-gate-verdict.sh — likewise a STUB beside the gate copy
# (never the real checker): it logs its argv to rules-called.log (the call-log
# assertions prove cond 7 is gate-owned and self-resolved) and echoes rules.json.
# reset_live re-baselines rules.json to verdict `none` (nothing countable ⇒ the
# condition holds), so every PRE-EXISTING gate case MERGEs/PARKs exactly as before.
RULES_NONE='{"verdict":"none","selected":[],"countable":[],"advisory":[],"passed":[],"failing":[],"unresolved":[],"checks_passed":null}'
cat > "$GWD/rules-gate-verdict.sh" <<'RULES'
#!/usr/bin/env bash
set -u
if [ -n "${GH_STUB_DIR:-}" ]; then
  printf '%s\n' "$*" >> "$GH_STUB_DIR/rules-called.log"
  if [ -f "$GH_STUB_DIR/rules.json" ]; then cat "$GH_STUB_DIR/rules.json"; fi
  if [ -f "$GH_STUB_DIR/rules-exit" ]; then exit "$(cat "$GH_STUB_DIR/rules-exit")"; fi
fi
exit 0
RULES
chmod +x "$GWD/rules-gate-verdict.sh"

# Condition 8's sibling automate-lanes.sh (Studio D80) — likewise a STUB beside the gate
# copy: it logs its argv to overlap-called.log and echoes overlap.json for `merge-overlap`
# (policy.json for `merge-overlap-policy`); overlap-exit makes it fail. reset_live removes
# both, so the stub answers `no_live_wave` under `warn` and every PRE-EXISTING gate case
# MERGEs/PARKs exactly as before.
cat > "$GWD/automate-lanes.sh" <<'LANES'
#!/usr/bin/env bash
set -u
d="${GH_STUB_DIR:-/nonexistent}"
printf '%s\n' "$*" >> "$d/overlap-called.log" 2>/dev/null
[ -f "$d/overlap-exit" ] && exit "$(cat "$d/overlap-exit")"
case "${1:-}" in
  merge-overlap)
    if [ -f "$d/overlap.json" ]; then cat "$d/overlap.json"
    else printf '%s\n' '{"schema_version":1,"pr":1,"repo":"o/r","base":"main","state":"no_live_wave","check_failed":false,"why":null,"policy":{"mode":"warn","source":"default","note":null,"simple":{"max_files":2,"max_hunks":3,"max_hunk_lines":20}},"conflict_grade":null,"waves":[],"lanes":[],"unreadable":[],"stale":[]}'; fi ;;
  merge-overlap-policy)
    if [ -f "$d/policy.json" ]; then cat "$d/policy.json"; else printf '%s\n' '{"schema_version":1,"repo":"o/r","mode":"warn","source":"default","note":null}'; fi ;;
esac
exit 0
LANES
chmod +x "$GWD/automate-lanes.sh"

# Fixture artifact files the gate cross-checks/parses ITSELF (cond 1 cross-check,
# cond 5 rubric) — no longer caller-asserted ctx fields.
RHR="$WD/review-heal-result.md"
printf '## REVIEW_HEAL_RESULT\n- schema_version: 2\n- decision: READY\n- termination_reason: converged\n' > "$RHR"
RHR_ESCALATED="$WD/review-heal-result-escalated.md"
printf '## REVIEW_HEAL_RESULT\n- schema_version: 2\n- decision: ESCALATED\n- termination_reason: bound_hit\n' > "$RHR_ESCALATED"
SUP_NA="$WD/supervisor-result-na.md"
printf '## SUPERVISOR_RESULT\n- status: completed\n- heal_decision: PASS\n' > "$SUP_NA"
SUP_OK="$WD/supervisor-result-ok.md"
printf '## SUPERVISOR_RESULT\n- rubric_score: 7/7\n' > "$SUP_OK"
SUP_BAD="$WD/supervisor-result-bad.md"
printf '## SUPERVISOR_RESULT\n- rubric_score: 6/7\n' > "$SUP_BAD"

# GitHub's verbatim protection-read errors, for the stub's protection-error file (body line
# to stdout, `gh: ` line to stderr). E_PAID_403 is the paid-plan refusal on a private repo on
# GitHub Free, byte-compared with the live call in docs/evidence/trust-unprotected-private-free.md;
# E_BRANCH_404 is the genuine "no protection configured" read.
E_PROT_DOC='"documentation_url":"https://docs.github.com/rest/branches/branch-protection#get-branch-protection"'
E_PAID_MSG='Upgrade to GitHub Pro or make this repository public to enable this feature.'
E_PAID_403="$(printf '{"message":"%s",%s,"status":"403"}\ngh: %s (HTTP 403)' "$E_PAID_MSG" "$E_PROT_DOC" "$E_PAID_MSG")"
E_BRANCH_404="$(printf '{"message":"Branch not protected",%s,"status":"404"}\ngh: Branch not protected (HTTP 404)' "$E_PROT_DOC")"

# reset_live — re-baseline every LIVE gh/api/classify-risk fixture to a fully
# passing state (each test then mutates ONE fixture to its failing shape).
reset_live() {
  printf '{"headRefOid":"%s","baseRefName":"main","statusCheckRollup":[{"name":"ci","conclusion":"SUCCESS"}]}\n' "$E_PR_HEAD" > "$GH_STUB_DIR/pr-view.json"
  rm -f "$GH_STUB_DIR/pr-view-fail" "$GH_STUB_DIR/pr-view-merge.json" "$GH_STUB_DIR/pr-view-merge-fail"
  printf '{"reviewDecision":"APPROVED"}\n' > "$GH_STUB_DIR/pr-view-rd.json"
  rm -f "$GH_STUB_DIR/pr-view-rd-fail"
  printf '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[]}}}}}\n' > "$GH_STUB_DIR/graphql.json"
  rm -f "$GH_STUB_DIR/graphql-fail"
  printf '{"required_pull_request_reviews":{"required_approving_review_count":1},"required_status_checks":{"contexts":["ci"]}}\n' > "$GH_STUB_DIR/protection.json"
  rm -f "$GH_STUB_DIR/protection-404" "$GH_STUB_DIR/protection-fail" "$GH_STUB_DIR/protection-error"
  rm -f "$GH_STUB_DIR/rulesets.json" "$GH_STUB_DIR/rulesets-fail" "$GH_STUB_DIR/rulesets.log"
  rm -f "$GH_STUB_DIR/rulesets-error" "$GH_STUB_DIR/ruleset-detail.log" "$GH_STUB_DIR"/ruleset-detail-*
  printf '{"high_risk": false, "reasons": [], "changed_files": 0, "changed_lines": 0, "source": "classify-risk.sh"}\n' > "$GH_STUB_DIR/risk.json"
  rm -f "$GH_STUB_DIR/merge-fail" "$GH_STUB_DIR/merge-time-head" "$GH_STUB_DIR/risk-called.log"
  printf '%s\n' "$RULES_NONE" > "$GH_STUB_DIR/rules.json"
  rm -f "$GH_STUB_DIR/rules-exit" "$GH_STUB_DIR/rules-called.log"
  rm -f "$GH_STUB_DIR/overlap.json" "$GH_STUB_DIR/policy.json" "$GH_STUB_DIR/overlap-exit" "$GH_STUB_DIR/overlap-called.log"
  rm -f "$GH_STUB_DIR/compare.json" "$GH_STUB_DIR/compare-fail" "$GH_STUB_DIR/compare-sleep" "$GH_STUB_DIR/compare-moves" "$GH_STUB_DIR/compare.log"
}

# A fully-passing ctx (the SHRUNK shape — exactly the 6 allowed keys).
pass_ctx() {
  cat <<EOF
{
  "drain_result": "READY", "termination_reason": "converged",
  "ready_sha": "$E_PR_HEAD",
  "trust_unprotected": false,
  "review_heal_result_path": "$RHR",
  "supervisor_result_path": "$SUP_NA"
}
EOF
}

# e_git_env <cmd…> — run <cmd> with the git config the developer shell would otherwise leak in removed
# (dismissed-followups/05 F036). HOME is relocated per call, but an inherited XDG_CONFIG_HOME (its
# git/ignore is a user global ignore the gate honours) and the system git config would still reach the
# gate, so a developer shell ignoring `.idea/` turned R11h's "no global ignore ⇒ dirt" precondition
# green-for-the-wrong-reason. A var counts as SET BY THE LEG iff its set-ness or value differs from what
# this harness inherited (recorded once, below): a leg-set XDG_CONFIG_HOME / GIT_CONFIG_NOSYSTEM passes
# through unchanged; otherwise XDG_CONFIG_HOME is unset and GIT_CONFIG_NOSYSTEM=1 is set for the run.
E_INH_XDG_SET="${XDG_CONFIG_HOME+1}"; E_INH_XDG="${XDG_CONFIG_HOME-}"
E_INH_NOSYS_SET="${GIT_CONFIG_NOSYSTEM+1}"; E_INH_NOSYS="${GIT_CONFIG_NOSYSTEM-}"
e_git_env() {
  local keep_x="" keep_n=""
  { [ "${XDG_CONFIG_HOME+1}" != "$E_INH_XDG_SET" ] || [ "${XDG_CONFIG_HOME-}" != "$E_INH_XDG" ]; } && keep_x=1
  { [ "${GIT_CONFIG_NOSYSTEM+1}" != "$E_INH_NOSYS_SET" ] || [ "${GIT_CONFIG_NOSYSTEM-}" != "$E_INH_NOSYS" ]; } && keep_n=1
  if [ -n "$keep_x" ] && [ -n "$keep_n" ]; then "$@"
  elif [ -n "$keep_x" ]; then env GIT_CONFIG_NOSYSTEM=1 "$@"
  elif [ -n "$keep_n" ]; then env -u XDG_CONFIG_HOME "$@"
  else env -u XDG_CONFIG_HOME GIT_CONFIG_NOSYSTEM=1 "$@"; fi
}
# E-env: e_git_env's four cases, read back from a child shell against a stand-in inherited record
# (XDG inherited as /inh, GIT_CONFIG_NOSYSTEM inherited unset); run in a subshell so nothing leaks.
E_ENV_GOT="$(
  E_INH_XDG_SET=1; E_INH_XDG=/inh; E_INH_NOSYS_SET=""; E_INH_NOSYS=""
  e_env_probe() { e_git_env "${BASH:-bash}" -c 'printf "%s|%s\n" "${XDG_CONFIG_HOME-<unset>}" "${GIT_CONFIG_NOSYSTEM-<unset>}"'; }
  export XDG_CONFIG_HOME=/inh; unset GIT_CONFIG_NOSYSTEM; e_env_probe
  export XDG_CONFIG_HOME=/leg; e_env_probe
  export XDG_CONFIG_HOME=/inh GIT_CONFIG_NOSYSTEM=0; e_env_probe
  export XDG_CONFIG_HOME=/leg; e_env_probe
)"
if [ "$E_ENV_GOT" = "$(printf '<unset>|1\n/leg|1\n<unset>|0\n/leg|0')" ]; then
  ok "E-env e_git_env: an inherited XDG_CONFIG_HOME is unset and GIT_CONFIG_NOSYSTEM=1 is set; a leg-set value of either passes through"
else
  no "E-env e_git_env wrong (got: $(printf '%s' "$E_ENV_GOT" | tr '\n' ' '))"
fi

# mv_twin <gate dir> <gate-eval stdout> — the AC2 twin capture of 20-merge-verdict (gate-verdict-mode). Right after a
# gate-eval run on the UN-mutated gate copy ($GWD, never a mutant dir), and only while the part being sourced (the last
# word of the runner's $tah_done) is 05-gate-eval, 05d-gate-eval-bypass or 06-gate-eval-tail, it runs merge-verdict on
# the SAME ctx file, --root and env against a fresh copy of the stub dir, so the logs the verdict's reads append
# (risk-called.log, rules-called.log, overlap-called.log, compare.log, rulesets.log, ruleset-detail.log) never reach the
# directory those parts assert on. One JSON line per pair in $MV_TWIN_LOG. RUN_OUT / RUN_RC / RUN_FLAGS are untouched.
MV_TWIN_LOG="$WD/merge-verdict-twins.jsonl"; : > "$MV_TWIN_LOG"
mv_twin() {
  local part="${tah_done:-}" snap="$WD/mv-twin-stub" vout vrc=0
  part="${part##* }"
  [ "$1" = "$GWD" ] || return 0
  case "$part" in 05-gate-eval|05d-gate-eval-bypass|06-gate-eval-tail) ;; *) return 0 ;; esac
  rm -rf "$snap"; cp -R "$GH_STUB_DIR" "$snap" || return 0
  vout="$( e_git_env env PATH="$BIN:$PATH" GH_STUB_DIR="$snap" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$1/automate-helpers.sh" merge-verdict "$PR" --ctx "$WD/ctx.json" --root "${E_GATE_ROOT:-$E_ROOT}" 2>/dev/null )" || vrc=$?
  jq -nc --arg part "$part" --arg gate "$2" --arg verdict "$vout" --argjson rc "$vrc" \
    '{part: $part, gate: $gate, verdict: $verdict, rc: $rc}' >> "$MV_TWIN_LOG" 2>/dev/null
  rm -rf "$snap"
  return 0
}

gate() {  # gate <ctx-json-string> -> sets RUN_OUT/RUN_RC, isolates a fresh merge.log; --root = ${E_GATE_ROOT:-$E_ROOT}
  rm -f "$GH_STUB_DIR/merge.log"
  printf '%s' "$1" > "$WD/ctx.json"
  RUN_OUT="$( e_git_env env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$GWD/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "${E_GATE_ROOT:-$E_ROOT}" 2>/dev/null )"; RUN_RC=$?
  mv_twin "$GWD" "$RUN_OUT"
}
merges() { [ -f "$GH_STUB_DIR/merge.log" ] && grep -c MERGE_CALLED "$GH_STUB_DIR/merge.log" || echo 0; }
# gate_in <gate dir> <ctx-json-string> — gate() against the gate copy in <gate dir> (a mutant or a control),
# keeping its stderr: RUN_FLAGS = its `FLAG: ` lines (condition 4's bypass flags), in order.
gate_in() {
  rm -f "$GH_STUB_DIR/merge.log" "$WD/gate-stderr.txt"
  printf '%s' "$2" > "$WD/ctx.json"
  RUN_OUT="$( e_git_env env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$1/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "${E_GATE_ROOT:-$E_ROOT}" 2>"$WD/gate-stderr.txt" )"; RUN_RC=$?
  RUN_FLAGS="$(grep '^FLAG: ' "$WD/gate-stderr.txt" 2>/dev/null)" || RUN_FLAGS=""
  mv_twin "$1" "$RUN_OUT"
}

reset_live

