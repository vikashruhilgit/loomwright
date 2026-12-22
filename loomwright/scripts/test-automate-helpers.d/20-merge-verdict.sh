# =============================================================================
# =============================================================================
# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 20-merge-verdict; fi
echo "== MV. merge-verdict (gate-verdict-mode): the gate's own condition functions on any PR head, ONE TRUSTED_MERGE_VERDICT object, never a merge =="

# Section E's harness (05-gate-eval-harness): $GWD's gate copy, the stub gh in $BIN, reset_live, pass_ctx, gate, gate_in,
# merges, e_git_env. The doc and the code are read for their lists (AC6), never restated here.
MV_DOC="$HERE/../docs/result-schemas/trusted-merge-verdict.md"
MV_CODE_IDS="$(sed -n 's/^_GE_CONDITION_IDS="\(.*\)"$/\1/p' "$HERE/automate-helpers.sh")"
MV_CODE_DRAIN="$(sed -n 's/^_GE_DRAIN_IDS="\(.*\)"$/\1/p' "$HERE/automate-helpers.sh")"
# mv_doc_block <marker> — the first backticked token of each `| \`…\` |` row between <!-- <marker>:start/end -->, space-joined
mv_doc_block() {
  awk -v s="<!-- $1:start -->" -v e="<!-- $1:end -->" '$0 == s { on = 1; next } $0 == e { on = 0 } on && /^\| `/ {
    t = $0; sub(/^\| `/, "", t); sub(/`.*$/, "", t); printf "%s%s", (n++ ? " " : ""), t }' "$MV_DOC"
}
MV_DOC_IDS="$(mv_doc_block condition-ids)"
MV_DOC_DRAIN="$(awk '$0 == "<!-- condition-ids:start -->" { on = 1; next } $0 == "<!-- condition-ids:end -->" { on = 0 }
  on && /^\| `/ && / drain-backed /{ t = $0; sub(/^\| `/, "", t); sub(/`.*$/, "", t); printf "%s%s", (n++ ? " " : ""), t }' "$MV_DOC")"

# A gh wrapper ahead of the stub that logs every call's argv (one JSON array per line) to $GH_STUB_DIR/gh-argv.log.
MV_BIN="$WD/mv-bin"; mkdir -p "$MV_BIN"
cat > "$MV_BIN/gh" <<'MVGH'
#!/usr/bin/env bash
# argv through stdin, NUL-separated: `jq --args` would read a `-f` / `--json` among them as its own option
printf '%s\0' "$@" | jq -Rsc 'split("\u0000") | .[:-1]' >> "${GH_STUB_DIR:-/nonexistent}/gh-argv.log" 2>/dev/null
exec "$MV_REAL_GH" "$@"
MVGH
chmod +x "$MV_BIN/gh"
MV_STATUSES="$WD/mv-statuses.txt"; : > "$MV_STATUSES"

# mv_run <gate dir> [merge-verdict args…] — merge-verdict from <dir>'s gate copy, gate()'s env; MV_OUT / MV_RC / MV_ERR
mv_run() {
  local d="$1"; shift
  rm -f "$GH_STUB_DIR/merge.log" "$GH_STUB_DIR/gh-argv.log"
  MV_OUT="$( e_git_env env PATH="$MV_BIN:$BIN:$PATH" MV_REAL_GH="$BIN/gh" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$d/automate-helpers.sh" merge-verdict "$PR" "$@" 2>"$WD/mv-stderr.txt" )"; MV_RC=$?
  MV_ERR="$(cat "$WD/mv-stderr.txt" 2>/dev/null)"
  printf '%s' "$MV_OUT" | jq -r '(.conditions[]?.status | "c " + .), ("v " + (.verify.status // ""))' >> "$MV_STATUSES" 2>/dev/null
  return 0
}
mvj() { printf '%s' "$MV_OUT" | jq -r "$@" 2>/dev/null; }
mv_one() { printf '%s' "$MV_OUT" | jq -se 'length == 1 and (.[0] | type) == "object"' >/dev/null 2>&1; }
mv_st() { mvj --arg i "$1" '.conditions[] | select(.id == $i) | .status'; }
mv_rs() { mvj --arg i "$1" '.conditions[] | select(.id == $i) | .reason'; }
# mv_mutating — every logged gh call that is not a read (the schema doc's read-only contract), one line each
mv_mutating() {
  [ -f "$GH_STUB_DIR/gh-argv.log" ] || return 0
  jq -c 'select(
      (.[0] == "pr" and ((.[1] // "") as $s | ["merge","edit","review","comment","close","ready","create","reopen"] | index($s)))
      or (.[0] == "api" and .[1] == "graphql" and ((map(select(startswith("query="))) | length) == 0 or any(.[]; test("mutation"))))
      or (.[0] == "api" and .[1] != "graphql" and (
            (. as $a | any(range(0; length); ($a[.] == "--method" or $a[.] == "-X") and (($a[. + 1] // "") | ascii_upcase) != "GET"))
            or any(.[]; . == "-f" or . == "-F" or . == "--input" or startswith("--field") or startswith("--raw-field")))))' \
    "$GH_STUB_DIR/gh-argv.log" 2>/dev/null
}
printf '%s' "$(pass_ctx)" > "$WD/mv-ctx.json"

# ---- AC1 (as a check over a gate dir, reused by mutant (a)) ------------------------------------------------------------
mv_ac1() {  # mv_ac1 <gate dir> — 0 when the all-pass verdict is right; MV_WHY otherwise
  reset_live; mv_run "$1" --ctx "$WD/mv-ctx.json" --root "$E_ROOT"
  MV_WHY=""
  mv_one || { MV_WHY="stdout is not one JSON object"; return 1; }
  [ "$MV_RC" -eq 0 ] || MV_WHY="$MV_WHY rc=$MV_RC"
  [ "$(mvj '.would_merge')" = true ] || MV_WHY="$MV_WHY would_merge=$(mvj '.would_merge')"
  [ "$(mvj '.park_reason')" = null ] || MV_WHY="$MV_WHY park_reason=$(mvj '.park_reason')"
  [ "$(mvj '[.conditions[] | select(.status != "pass") | "\(.id)=\(.status)"] | join(",")')" = "cond5_rubric=not_applicable" ] \
    || MV_WHY="$MV_WHY statuses=$(mvj '[.conditions[] | select(.status != "pass") | "\(.id)=\(.status)"] | join(",")')"
  [ "$(merges)" -eq 0 ] || MV_WHY="$MV_WHY merges=$(merges)"
  [ -s "$GH_STUB_DIR/gh-argv.log" ] && grep -q '^\["pr","view"' "$GH_STUB_DIR/gh-argv.log" && grep -q '^\["api","graphql"' "$GH_STUB_DIR/gh-argv.log" \
    || MV_WHY="$MV_WHY no-logged-reads"
  [ -z "$(mv_mutating)" ] || MV_WHY="$MV_WHY mutating=$(mv_mutating | tr '\n' ' ')"
  [ -z "$MV_WHY" ]
}
reset_live; gate "$(pass_ctx)"; MV1_GATE="$RUN_OUT"
if [ "$MV1_GATE" = MERGE ] && mv_ac1 "$GWD"; then
  ok "MV1 (AC1) all-pass fixture: gate-eval MERGEs; merge-verdict prints one object, would_merge true, park_reason null, every condition pass (rubric not_applicable), 0 merges, only read gh calls (logged)"
else
  no "MV1 (AC1) wrong (gate='$MV1_GATE'):$MV_WHY"
fi
MV1_OUT="$MV_OUT"

# ---- AC2 — the twin capture (05-gate-eval-harness's mv_twin) over 05-gate-eval / 05d / 06 -------------------------------
MV_EXEC='merge_command_failed merge_lock_busy merge_lock_unavailable'
MV_FLOOR="$(grep -ohE 'PARK: [^ )"]+' "$TAH_D/05-gate-eval.sh" "$TAH_D/05d-gate-eval-bypass.sh" "$TAH_D/06-gate-eval-tail.sh" \
  | sed 's/^PARK: //' | grep -E '^[a-z_]+$' | grep -vxE "$(printf '%s' "$MV_EXEC" | tr ' ' '|')" | sort -u | grep -c .)"
MV_PAIRS="$(jq -sc --arg ex "$MV_EXEC" '
  ($ex | split(" ")) as $exec
  | [ .[] | . as $r | ($r.gate | split("\n")) as $l
      | ([range(0; $l | length) | select($l[.] | startswith("PARK: "))] | first) as $i
      | ($r.verdict | try fromjson catch null) as $v
      | if $i != null then ($l[$i:] | join("\n") | ltrimstr("PARK: ")) as $p | ($p | capture("^(?<t>[^ )\"]+)").t) as $t
          | if ($exec | index($t)) then empty
            else {k: "park", t: $t, ok: ($r.rc == 0 and ($v | type) == "object" and $v.would_merge == false and $v.park_reason == $p),
                  why: "\($r.part): gate PARK: \($p) | verdict \($v.park_reason // "-") would_merge=\($v.would_merge // "-") rc=\($r.rc)"} end
        elif ($l | last) == "MERGE" then {k: "merge", ok: (($v | type) == "object" and $v.would_merge == true), why: "\($r.part): gate MERGE | verdict would_merge=\($v.would_merge // "-")"}
        else empty end ]
  | {parks: map(select(.k == "park")) | length, merges: map(select(.k == "merge")) | length,
     distinct: (map(select(.k == "park") | .t) | unique | length), bad: map(select(.ok | not) | .why)}' "$MV_TWIN_LOG" 2>/dev/null)"
MV_DISTINCT="$(printf '%s' "$MV_PAIRS" | jq -r '.distinct // 0')"
MV_BAD="$(printf '%s' "$MV_PAIRS" | jq -r '.bad // ["capture unreadable"] | .[]' 2>/dev/null | head -n 5)"
if [ -n "$MV_PAIRS" ] && [ -z "$MV_BAD" ] && [ "$MV_FLOOR" -ge 1 ] && [ "$MV_DISTINCT" -ge "$MV_FLOOR" ]; then
  ok "MV2 (AC2) every captured gate-eval/merge-verdict pair agrees: $(printf '%s' "$MV_PAIRS" | jq -r '"\(.parks) PARK pairs (park_reason byte-equal, would_merge false) over \(.distinct) distinct reasons, \(.merges) MERGE pairs (would_merge true)"') — floor $MV_FLOOR reasons grepped from the parts"
else
  no "MV2 (AC2) twin pairs wrong (floor=$MV_FLOOR distinct=$MV_DISTINCT): $(printf '%s' "$MV_BAD" | tr '\n' ';')"
fi

# ---- AC3 — two failing conditions: both fail, the earlier one is park_reason ------------------------------------------
reset_live
printf '%s\n' '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[{"isResolved":false,"comments":{"nodes":[{"author":{"login":"alice","__typename":"User"}}]}}]}}}}}' > "$GH_STUB_DIR/graphql.json"
printf '%s\n' '{"high_risk": true, "reasons": ["touches scripts/x.sh"]}' > "$GH_STUB_DIR/risk.json"
mv_run "$GWD" --ctx "$WD/mv-ctx.json" --root "$E_ROOT"
if mv_one && [ "$(mv_st cond3_threads)" = fail ] && [ "$(mv_st cond6_risk)" = fail ] \
   && [ "$(mvj '.park_reason')" = unresolved_human_thread ] && [ "$(mvj '.would_merge')" = false ]; then
  ok "MV3 (AC3) unresolved thread + high-risk diff: both fail, park_reason is the earlier one (unresolved_human_thread)"
else
  no "MV3 (AC3) wrong (threads=$(mv_st cond3_threads) risk=$(mv_st cond6_risk) park='$(mvj '.park_reason')')"
fi

# ---- AC4 (as a check, reused by mutant (b)) -----------------------------------------------------------------------------
mv_ac4() {  # mv_ac4 <gate dir> — no --ctx: drain-backed ids not_run naming the drain, live ids judged, would_merge false
  reset_live; mv_run "$1" --root "$E_ROOT"
  MV_WHY=""
  mv_one || { MV_WHY="stdout is not one JSON object"; return 1; }
  local id st
  for id in $MV_CODE_IDS; do
    st="$(mv_st "$id")"
    case " $MV_CODE_DRAIN " in
      *" $id "*) case "$st|$(mv_rs "$id")" in "not_run|"*'owned drain'*) ;; *) MV_WHY="$MV_WHY $id=$st" ;; esac ;;
      *) case "$id:$st" in ctx_refusal:not_applicable|*:pass) ;; *) MV_WHY="$MV_WHY $id=$st" ;; esac ;;
    esac
  done
  [ "$(mvj '.would_merge')" = false ] || MV_WHY="$MV_WHY would_merge=$(mvj '.would_merge')"
  for id in risk-called rules-called compare rulesets; do [ -f "$GH_STUB_DIR/$id.log" ] || MV_WHY="$MV_WHY no-$id-read"; done
  [ -z "$MV_WHY" ]
}
if [ "$MV_CODE_DRAIN" = "cond1_drain cond1b_termination cond1c_ci_untrusted cond1_drain_crosscheck cond2_ready_sha cond5_rubric" ] \
   && [ "$MV_DOC_DRAIN" = "$MV_CODE_DRAIN" ] && mv_ac4 "$GWD"; then
  ok "MV4 (AC4) no --ctx: conditions 1, 1b, 1c, the drain cross-check, cond 2's ready_sha check and the rubric are not_run naming the owned drain; every live condition was read and passes; would_merge false"
else
  no "MV4 (AC4) wrong (code drain='$MV_CODE_DRAIN' doc drain='$MV_DOC_DRAIN'):$MV_WHY"
fi

# ---- AC5 — the advisory /verify row ---------------------------------------------------------------------------------
MV_ROW='PASS: 3 · FAIL: 0 · BLOCKED: 0 · NOT_VERIFIABLE: 1 · total: 4'
mv_vrun() {  # mv_vrun <dir> <head> <mtime>
  mkdir -p "$1"
  printf '%s\n' '{"event":"env","step":"start"}' "{\"event\":\"run_start\",\"head_sha\":\"$2\"}" > "$1/evidence.jsonl"
  printf '# Verify summary\n\n%s\nPASS: 9 · FAIL: 9 · BLOCKED: 0 · NOT_VERIFIABLE: 0 · total: 18\n' "$MV_ROW" > "$1/summary.md"
  touch -t "$3" "$1"
}
MV_VD="$E_ROOT/.supervisor/verify"; rm -rf "$MV_VD"
mv_vrun "$MV_VD/r-old" 0000000000000000000000000000000000000000 202601010000
mv_vrun "$MV_VD/r-cur" "$E_PR_HEAD" 202601020000
reset_live; mv_run "$GWD" --ctx "$WD/mv-ctx.json" --root "$E_ROOT"
MV5A="$(mvj '"\(.verify.status)|\(.verify.run_dir | tostring | split("/") | last)|\(.verify.counts_row)|\(.would_merge)"')"
mv_vrun "$WD/vrun-cur" "$E_PR_HEAD" 202601030000
mv_run "$GWD" --ctx "$WD/mv-ctx.json" --root "$E_ROOT" --verify-run "$WD/vrun-cur"
MV5B="$(mvj '"\(.verify.status)|\(.verify.run_dir | tostring | split("/") | last)|\(.verify.counts_row)|\(.would_merge)"')"
rm -rf "$MV_VD/r-cur"
mv_run "$GWD" --ctx "$WD/mv-ctx.json" --root "$E_ROOT"
MV5C="$(mvj '"\(.verify.status)|\(.verify.run_dir | tostring | split("/") | last)|\(.verify.counts_row)|\(.would_merge)"')"
rm -rf "$MV_VD" "$WD/vrun-cur"
mv_run "$GWD" --ctx "$WD/mv-ctx.json" --root "$E_ROOT"
MV5D="$(mvj '"\(.verify.status)|\(.verify.run_dir)|\(.verify.counts_row)|\(.would_merge)"')"
if [ "$MV5A" = "current|r-cur|$MV_ROW|true" ] && [ "$MV5B" = "current|vrun-cur|$MV_ROW|true" ] \
   && [ "$MV5C" = "stale|r-old|$MV_ROW|true" ] && [ "$MV5D" = "not_run|null|null|true" ]; then
  ok "MV5 (AC5) /verify row: the run at the live head is current (newest under --root, and via --verify-run), its PASS row byte for byte; another head stale; none not_run; would_merge identical"
else
  no "MV5 (AC5) wrong: newest='$MV5A' --verify-run='$MV5B' stale='$MV5C' none='$MV5D'"
fi

# ---- AC6 — the doc's field lists, status sets and condition ids against the code and a real object ---------------------
mv_keys() { printf '%s' "$MV1_OUT" | jq -r "$1"' | keys_unsorted | sort | join(" ")' 2>/dev/null; }
mv_sorted() { tr ' ' '\n' <<<"$1" | grep . | sort | tr '\n' ' ' | sed 's/ $//'; }
MV6=""
[ "$(mv_keys '.')" = "$(mv_sorted "$(mv_doc_block fields:top)")" ] || MV6="$MV6 [top: out '$(mv_keys '.')' doc '$(mv_doc_block fields:top)']"
[ "$(printf '%s' "$MV1_OUT" | jq -r '[.conditions[] | keys | sort | join(" ")] | unique | join("|")')" = "$(mv_sorted "$(mv_doc_block fields:condition)")" ] \
  || MV6="$MV6 [conditions[] keys differ from the doc]"
[ "$(mv_keys '.verify')" = "$(mv_sorted "$(mv_doc_block fields:verify)")" ] || MV6="$MV6 [verify keys differ from the doc]"
[ -n "$MV_CODE_IDS" ] && [ "$MV_DOC_IDS" = "$MV_CODE_IDS" ] || MV6="$MV6 [doc ids '$MV_DOC_IDS' != code ids '$MV_CODE_IDS']"
[ "$(printf '%s' "$MV1_OUT" | jq -r '[.conditions[].id] | join(" ")')" = "$MV_CODE_IDS" ] || MV6="$MV6 [output id order differs from the code]"
MV6_CS=" $(mv_doc_block condition-statuses) "; MV6_VS=" $(mv_doc_block verify-statuses) "
while read -r k v; do
  case "$k" in
    c) case "$MV6_CS" in *" $v "*) ;; *) MV6="$MV6 [status '$v' not in the doc]" ;; esac ;;
    v) case "$MV6_VS" in *" $v "*) ;; *) MV6="$MV6 [verify status '$v' not in the doc]" ;; esac ;;
  esac
done < <(sort -u "$MV_STATUSES")
if [ -z "$MV6" ] && [ "$(mv_doc_block condition-statuses)" = "pass fail unreadable not_run not_applicable" ]; then
  ok "MV6 (AC6) the schema doc lists exactly the object's keys (top, conditions[], verify), its condition ids equal _GE_CONDITION_IDS in order, the output follows that order, and every status seen is in the doc's sets"
else
  no "MV6 (AC6) doc/code/output disagree:$MV6"
fi

# ---- AC7 — a gate-owned ctx key is refused as gate-eval refuses it ----------------------------------------------------
reset_live; pass_ctx | jq -c '.merge_overlap = false' > "$WD/mv-ctx-owned.json"
gate "$(cat "$WD/mv-ctx-owned.json")"; MV7_GATE="$RUN_OUT"
mv_run "$GWD" --ctx "$WD/mv-ctx-owned.json" --root "$E_ROOT"
if [ "$MV7_GATE" = "PARK: ctx_carries_gate_owned_key" ] && [ "$(mvj '.park_reason')" = ctx_carries_gate_owned_key ] \
   && [ "$(mvj '.would_merge')" = false ] && [ "$(mv_st ctx_refusal)" = fail ]; then
  ok "MV7 (AC7) a ctx carrying a gate-owned key: park_reason ctx_carries_gate_owned_key, would_merge false — gate-eval's refusal"
else
  no "MV7 (AC7) wrong (gate='$MV7_GATE' park='$(mvj '.park_reason')' ctx_refusal=$(mv_st ctx_refusal))"
fi

# ---- AC8 — a live base the resolver does not give ⇒ base_branch_mismatch --------------------------------------------------
reset_live
printf '{"headRefOid":"%s","baseRefName":"develop","statusCheckRollup":[{"name":"ci","conclusion":"SUCCESS"}]}\n' "$E_PR_HEAD" > "$GH_STUB_DIR/pr-view.json"
mv_run "$GWD" --ctx "$WD/mv-ctx.json" --root "$E_ROOT"
if [ "$(mv_st cond2_base)|$(mv_rs cond2_base)|$(mvj '.would_merge')" = "fail|base_branch_mismatch|false" ] \
   && [ "$(mv_st cond6_risk)|$(mv_rs cond6_risk)" = "unreadable|high_risk_diff (not classified: the base check did not hold)" ] \
   && [ ! -s "$GH_STUB_DIR/risk-called.log" ]; then
  ok "MV8 (AC8) a PR into develop on a checkout resolving main: cond2_base fail base_branch_mismatch, would_merge false; cond6_risk names the unheld base check (not a classifier failure) and classify-risk is never called"
else
  no "MV8 (AC8) wrong (cond2_base=$(mv_st cond2_base) '$(mv_rs cond2_base)' cond6=$(mv_st cond6_risk) '$(mv_rs cond6_risk)' would_merge=$(mvj '.would_merge'))"
fi

# ---- AC9 — a --root not at the live head: condition 7's pin, no helper call, the checkout untouched ------------------------
E_PR_HEAD="$E_TIP"; reset_live; pass_ctx > "$WD/mv-ctx-tip.json"
MV9_B="$(git -C "$E_ROOT" rev-parse HEAD)|$(git -C "$E_ROOT" status --porcelain -uall)"
mv_run "$GWD" --ctx "$WD/mv-ctx-tip.json" --root "$E_ROOT"
MV9_A="$(git -C "$E_ROOT" rev-parse HEAD)|$(git -C "$E_ROOT" status --porcelain -uall)"
if [ "$(mv_st cond7_rules)|$(mv_rs cond7_rules)" = "fail|rules_gate_head_mismatch" ] && [ ! -s "$GH_STUB_DIR/rules-called.log" ] \
   && [ "$MV9_B" = "$MV9_A" ] && [ "$(mvj '.would_merge')" = false ]; then
  ok "MV9 (AC9) --root not at the live head: cond7_rules fail rules_gate_head_mismatch, the rules helper never called, HEAD and git status unchanged"
else
  no "MV9 (AC9) wrong (cond7=$(mv_st cond7_rules) '$(mv_rs cond7_rules)' rules-log=$([ -s "$GH_STUB_DIR/rules-called.log" ] && echo yes || echo no) before='$MV9_B' after='$MV9_A')"
fi
E_PR_HEAD="$E_HEAD"; reset_live

# ---- AC10 — hostile reason text stays data ---------------------------------------------------------------------------
MV10_R="$(printf 'path a"b`c-->d\ne')"
jq -nc --arg r "$MV10_R" '{high_risk: true, reasons: [$r]}' > "$GH_STUB_DIR/risk.json"
mv_run "$GWD" --ctx "$WD/mv-ctx.json" --root "$E_ROOT"
if mv_one && [ "$(mv_rs cond6_risk)" = "high_risk_diff ($MV10_R)" ] && [ "$(mvj '.park_reason')" = "high_risk_diff ($MV10_R)" ]; then
  ok "MV10 (AC10) a classify-risk reason holding a quote, a backtick, --> and a newline: still one valid JSON object, the text carried literally"
else
  no "MV10 (AC10) wrong (one=$(mv_one && echo yes || echo no) reason='$(mv_rs cond6_risk)')"
fi

# ---- AC11 — every gh read failing: unreadable, exit 0 ---------------------------------------------------------------
reset_live
for m in pr-view-fail pr-view-rd-fail graphql-fail protection-fail rulesets-fail compare-fail; do touch "$GH_STUB_DIR/$m"; done
mv_run "$GWD" --ctx "$WD/mv-ctx.json" --root "$E_ROOT"
MV11=""
for id in cond2_ready_sha cond2_base cond3_review_decision cond3_threads cond4_protection cond5_checks cond6_risk cond7_rules cond9_base_current; do
  [ "$(mv_st "$id")" = unreadable ] || MV11="$MV11 $id=$(mv_st "$id")"
done
if mv_one && [ "$MV_RC" -eq 0 ] && [ -z "$MV11" ] && [ "$(mv_rs cond2_ready_sha)" = head_sha_moved ] \
   && [ "$(mvj '"\(.would_merge)|\(.head_sha)|\(.base)"')" = "false|null|null" ]; then
  ok "MV11 (AC11) every gh read failing: each condition on a failed read is unreadable (cond 2's head check keeps head_sha_moved), would_merge false, head/base null, exit 0"
else
  no "MV11 (AC11) wrong (rc=$MV_RC not-unreadable:$MV11 head-reason='$(mv_rs cond2_ready_sha)')"
fi
reset_live

# ---- AC12 — jq missing: one stderr line, empty stdout, non-zero --------------------------------------------------------
MV12_OUT="$( env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" LOOMWRIGHT_JQ_BIN="$WD/no-such-jq" bash "$GWD/automate-helpers.sh" merge-verdict "$PR" --root "$E_ROOT" 2>"$WD/mv12-err.txt" )"; MV12_RC=$?
if [ -z "$MV12_OUT" ] && [ "$MV12_RC" -ne 0 ] && [ "$(grep -c . "$WD/mv12-err.txt")" -eq 1 ] && grep -q 'jq' "$WD/mv12-err.txt" \
   && grep -q 'jq.* missing' "$MV_DOC"; then
  ok "MV12 (AC12) jq missing: exactly one stderr line naming jq, empty stdout, exit $MV12_RC (the doc says so)"
else
  no "MV12 (AC12) wrong (rc=$MV12_RC stdout='$MV12_OUT' stderr='$(cat "$WD/mv12-err.txt")')"
fi

# ---- AC13 — gated mutants of the bundle ------------------------------------------------------------------------------
mv_mut() {  # mv_mut <sed-expr> <marker> — a gated mutant copy of $GWD (non-empty, differs, bash -n, marker), or nothing
  local d; d="$(mktemp -d)"; cp -R "$GWD/." "$d/"
  sed "$1" "$GWD/automate-helpers.sh" > "$d/automate-helpers.sh"
  if [ -s "$d/automate-helpers.sh" ] && ! cmp -s "$GWD/automate-helpers.sh" "$d/automate-helpers.sh" \
     && bash -n "$d/automate-helpers.sh" 2>/dev/null && grep -qF -- "$2" "$d/automate-helpers.sh"; then printf '%s' "$d"; else rm -rf "$d"; fi
}
mv_pair() {  # mv_pair <gate dir> — 0 when gate-eval's PARK text equals merge-verdict's park_reason on a high-risk fixture
  reset_live; printf '%s\n' '{"high_risk": true, "reasons": ["r1"]}' > "$GH_STUB_DIR/risk.json"
  gate_in "$1" "$(pass_ctx)"; MV_PG="$RUN_OUT"
  reset_live; printf '%s\n' '{"high_risk": true, "reasons": ["r1"]}' > "$GH_STUB_DIR/risk.json"
  mv_run "$1" --ctx "$WD/mv-ctx.json" --root "$E_ROOT"
  [ "$MV_PG" = "PARK: high_risk_diff (r1)" ] && [ "PARK: $(mvj '.park_reason')" = "$MV_PG" ]
}
MV13=""
MA="$(mv_mut 's/^  _mv_emit "\$vrun"$/  _mv_emit "$vrun"; _ge_locked_merge "$url" "$owner" "$repo" "$live_base" "$live_head" # MV13-MUT-A/' 'MV13-MUT-A')"
MB="$(mv_mut 's/(\$conditions | map(select(\.status != "pass" and \.status != "not_applicable")))/($conditions | map(select(.status != "pass" and .status != "not_applicable" and .status != "not_run" and "MV13-MUT-B" != ""))/' 'MV13-MUT-B')"
MC="$(mv_mut 's/^    \[ -z "\$rr" \] && rr="no risk_reasons recorded"$/&; [ "${_ge_mode:-}" != verdict ] || rr="$rr [verdict]" # MV13-MUT-C/' 'MV13-MUT-C')"
if [ -z "$MA" ] || [ -z "$MB" ] || [ -z "$MC" ]; then
  MV13=" [a mutant was not gated: a='$MA' b='$MB' c='$MC']"
else
  mv_ac1 "$MA" && MV13="$MV13 [(a) the verdict path reaching the merge call stayed green]"
  mv_ac4 "$MB" && MV13="$MV13 [(b) not_run counted as passing stayed green]"
  mv_pair "$MC" && MV13="$MV13 [(c) a mode-dependent condition function stayed green]"
  mv_pair "$GWD" || MV13="$MV13 [(c) positive control: the un-mutated pair differs (gate='$MV_PG' verdict='$(mvj '.park_reason')')]"
fi
rm -rf "$MA" "$MB" "$MC"; reset_live
if [ -z "$MV13" ]; then
  ok "MV13 (AC13) gated mutants — (a) merge-verdict reaching _ge_locked_merge, (b) not_run read as passing, (c) one condition function differing under merge-verdict — each turn their check red; the un-mutated pair agrees"
else
  no "MV13 (AC13) mutants wrong:$MV13"
fi
reset_live

# ---- MV14 — a --ctx that parses as JSON but is not one object: a usage error (one stderr line, empty stdout, exit 1) --
MV14=""
for MV14_C in '[]' '42' 'null'; do
  printf '%s\n' "$MV14_C" > "$WD/mv-ctx-nonobj.json"
  reset_live; mv_run "$GWD" --ctx "$WD/mv-ctx-nonobj.json" --root "$E_ROOT"
  if [ "$MV_RC" -ne 1 ] || [ -n "$MV_OUT" ] || [ "$(grep -c . <<<"$MV_ERR")" -ne 1 ]; then
    MV14="$MV14 ['$MV14_C': rc=$MV_RC stdout='${MV_OUT:0:60}' stderr='${MV_ERR:0:120}']"
  else
    case "$MV_ERR" in *"not a JSON object"*) ;; *) MV14="$MV14 ['$MV14_C': stderr '$MV_ERR']" ;; esac
  fi
done
# control: text that does not parse is still a verdict, every drain-backed condition unreadable (ctx_unreadable)
printf 'not json\n' > "$WD/mv-ctx-nonobj.json"
reset_live; mv_run "$GWD" --ctx "$WD/mv-ctx-nonobj.json" --root "$E_ROOT"
mv_one && [ "$MV_RC" -eq 0 ] && [ "$(mv_st ctx_refusal)|$(mv_rs cond1_drain)" = "unreadable|ctx_unreadable" ] \
  || MV14="$MV14 [non-JSON control: rc=$MV_RC ctx_refusal=$(mv_st ctx_refusal) cond1='$(mv_rs cond1_drain)']"
grep -qF 'is not one JSON object' "$MV_DOC" || MV14="$MV14 [the doc does not name the non-object ctx usage error]"
rm -f "$WD/mv-ctx-nonobj.json"
if [ -z "$MV14" ]; then
  ok "MV14 a --ctx of [] / 42 / null: one stderr line naming the shape, empty stdout, exit 1 (the doc says so); a non-JSON ctx is still a verdict (ctx_unreadable)"
else
  no "MV14 non-object ctx wrong:$MV14"
fi

# ---- MV15 — no condition code can tell the two modes apart (static) ---------------------------------------------------
# A mode-dependent condition function is exactly what the AC2 twin pairs cannot see for a condition no captured part
# reaches, so this check is structural: in the bundle and its family files, the runner's mode variable `_ge_mode` is read
# only inside _ge_run itself, and nothing else in the gate's decision region (the id list through gate_eval()) reads the
# verdict side's state (`_mv_*` / `_MV_*`) or the call stack (`FUNCNAME`). Mutant (c) of MV13 must turn it red.
mv_static() {  # mv_static <file>… — every offending non-comment line, `<file>: <line>`; nothing when clean
  awk '
    FNR == 1 { inrun = 0; region = 0; g = 0 }
    /^_GE_CONDITION_IDS=/ { region = 1 }
    /^_ge_run\(\) \{/ { inrun = 1 }
    { code = $0; sub(/^[[:space:]]*#.*/, "", code) }
    !inrun && code ~ /_ge_mode/ { print FILENAME ": " $0 }
    region && !inrun && code ~ /(_mv_|_MV_|FUNCNAME)/ { print FILENAME ": " $0 }
    inrun && /^}/ { inrun = 0 }
    region && /^gate_eval\(\) \{/ { g = 1 }
    region && g && /^}/ { region = 0; g = 0 }' "$@"
}
MV15=""
MV15_REAL="$(mv_static "$HERE/automate-helpers.sh" "$HERE"/automate-helpers.d/*.sh)"
[ -z "$MV15_REAL" ] || MV15="$MV15 [the real code: $(printf '%s' "$MV15_REAL" | head -n 3 | tr '\n' ';')]"
grep -q '^_ge_run() {' "$HERE/automate-helpers.sh" && grep -q '_ge_mode' <(awk '/^_ge_run\(\) \{/ { on = 1 } on { print } on && /^}/ { exit }' "$HERE/automate-helpers.sh") \
  || MV15="$MV15 [positive control: _ge_run or its _ge_mode not found — the check reads nothing]"
MC="$(mv_mut 's/^    \[ -z "\$rr" \] && rr="no risk_reasons recorded"$/&; [ "${_ge_mode:-}" != verdict ] || rr="$rr [verdict]" # MV13-MUT-C/' 'MV13-MUT-C')"
MD="$(mv_mut 's/^        _ge_park "rules_cmd_disabled"; return 0 ;;$/        _ge_park "rules_cmd_disabled${_MV_ROWS:+ [verdict]}"; return 0 ;; # MV15-MUT-D/' 'MV15-MUT-D')"
if [ -z "$MC" ] || [ -z "$MD" ]; then MV15="$MV15 [a mutant was not gated: c='$MC' d='$MD']"
else
  [ -n "$(mv_static "$MC/automate-helpers.sh")" ] || MV15="$MV15 [(c) a _ge_mode read in condition 6 stayed green]"
  [ -n "$(mv_static "$MD/automate-helpers.sh")" ] || MV15="$MV15 [(d) a verdict-state read in condition 7 stayed green]"
fi
rm -rf "$MC" "$MD"
if [ -z "$MV15" ]; then
  ok "MV15 no condition function reads the mode: _ge_mode only inside _ge_run, no _mv_/_MV_/FUNCNAME read in the gate region; mutants (c) condition 6 on _ge_mode and (d) condition 7 on verdict state each turn it red"
else
  no "MV15 mode isolation wrong:$MV15"
fi

# ---- MV16 — direct gate-eval / merge-verdict pairs for the conditions the AC2 capture never reaches -------------------
# AC2's capture covers the 05 / 05d / 06 parts only; the pre-check profile_merge and conditions 3b, 7, 8 and 9 are driven
# by later parts. One fixture each: gate-eval's PARK line must equal `PARK: <park_reason>` byte for byte, would_merge is
# false, and the named condition carries that same reason.
mv_pair_fx() {  # mv_pair_fx <condition id> <gate PARK glob> <setup function>
  local g gp
  reset_live; "$3"; gate "$(pass_ctx)"; g="$RUN_OUT"
  gp="$(sed -n '/^PARK: /{p;q;}' <<<"$g")"
  reset_live; "$3"; mv_run "$GWD" --ctx "$WD/mv-ctx.json" --root "$E_ROOT"
  # shellcheck disable=SC2254
  case "$gp" in $2) ;; *) MV16="$MV16 [$1: gate '$g' is not '$2']"; return 0 ;; esac
  [ "PARK: $(mvj '.park_reason')" = "$gp" ] && [ "PARK: $(mv_rs "$1")" = "$gp" ] && [ "$(mvj '.would_merge')" = false ] \
    || MV16="$MV16 [$1: gate '$gp' | verdict park '$(mvj '.park_reason')' $1='$(mv_st "$1")/$(mv_rs "$1")' would_merge=$(mvj '.would_merge')]"
}
MV16=""
MV16_STORE="$WD/mv16-store"; mkdir -p "$MV16_STORE"
mv16_profile() { jq -n --argjson e "$1" '{schema_version: 1, repos: {"acme/widgets": $e}}' > "$MV16_STORE/automation.json"; }
fx_profile_never() { mv16_profile '{"merge":"never"}'; }
fx_required_reviews() { mv16_profile '{"required_reviews":2}'; }
fx_rules_cmd_disabled() {
  jq -nc '{verdict:"cmd_disabled", selected:["r-lint"], countable:["r-lint"], advisory:[], passed:[], failing:[], unresolved:[], checks_passed:null}' > "$GH_STUB_DIR/rules.json"
}
fx_overlap_refuse() {
  jq -nc '{schema_version:1, pr:7, repo:"o/r", base:"main", state:"unreadable", check_failed:true, why:"the budget ran out",
    policy:{mode:"refuse", source:"config", note:null, simple:{max_files:2,max_hunks:3,max_hunk_lines:20}},
    conflict_grade:null, waves:[], lanes:[], unreadable:[{run:"automate-x", lane:"L2", why:"no Touches"}], stale:[]}' > "$GH_STUB_DIR/overlap.json"
}
fx_base_behind() { printf '{"status":"diverged","ahead_by":2,"behind_by":3}\n' > "$GH_STUB_DIR/compare.json"; }
# the profile reader beside the gate copy, the checkout's origin as CONFIG only (22-required-reviews' setup), removed below
cp "$HERE/automation-profile.sh" "$HERE/resolve-egress-config.sh" "$GWD/"
git -C "$E_ROOT" config remote.origin.url https://github.com/acme/widgets.git
export LOOMWRIGHT_AUTOMATION_PROFILE_DIR="$MV16_STORE"
mv_pair_fx profile_merge 'PARK: merge_disabled_by_profile' fx_profile_never
mv_pair_fx cond3b_required_reviews 'PARK: re[qv]*' fx_required_reviews
rm -f "$MV16_STORE/automation.json"
unset LOOMWRIGHT_AUTOMATION_PROFILE_DIR
rm -f "$GWD/automation-profile.sh" "$GWD/resolve-egress-config.sh"; rm -rf "$MV16_STORE"
git -C "$E_ROOT" config --unset remote.origin.url
mv_pair_fx cond7_rules 'PARK: rules_cmd_disabled' fx_rules_cmd_disabled
mv_pair_fx cond8_merge_overlap 'PARK: merge_overlap (could not check: *' fx_overlap_refuse
mv_pair_fx cond9_base_current 'PARK: base_not_current (main is 3 commit(s) ahead of the PR head *' fx_base_behind
reset_live; gate "$(pass_ctx)"
[ "$RUN_OUT" = MERGE ] && [ -z "$(git -C "$E_ROOT" config --get remote.origin.url 2>/dev/null)" ] && [ ! -e "$GWD/automation-profile.sh" ] \
  || MV16="$MV16 [harness not restored: gate '$RUN_OUT']"
if [ -z "$MV16" ]; then
  ok "MV16 gate-eval and merge-verdict agree byte for byte on profile_merge, cond3b_required_reviews, cond7_rules (rules_cmd_disabled), cond8_merge_overlap and cond9_base_current; the harness is restored"
else
  no "MV16 uncaptured-condition pairs wrong:$MV16"
fi
reset_live
