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
  [ "$(mvj '[.conditions[] | select(.status != "pass") | "\(.id)=\(.status)"] | join(",")')" = "cond5_rubric=not_applicable,cond10_owner_notes=not_applicable" ] \
    || MV_WHY="$MV_WHY statuses=$(mvj '[.conditions[] | select(.status != "pass") | "\(.id)=\(.status)"] | join(",")')"
  [ "$(merges)" -eq 0 ] || MV_WHY="$MV_WHY merges=$(merges)"
  [ -s "$GH_STUB_DIR/gh-argv.log" ] && grep -q '^\["pr","view"' "$GH_STUB_DIR/gh-argv.log" && grep -q '^\["api","graphql"' "$GH_STUB_DIR/gh-argv.log" \
    || MV_WHY="$MV_WHY no-logged-reads"
  [ -z "$(mv_mutating)" ] || MV_WHY="$MV_WHY mutating=$(mv_mutating | tr '\n' ' ')"
  [ -z "$MV_WHY" ]
}
# MV_WHY is set before any `&&` chain that may skip the function setting it: a failure branch reads it under `set -u`.
reset_live; gate "$(pass_ctx)"; MV1_GATE="$RUN_OUT"; MV_WHY=""
if [ "$MV1_GATE" = MERGE ] && mv_ac1 "$GWD"; then
  ok "MV1 (AC1) all-pass fixture: gate-eval MERGEs; merge-verdict prints one object, would_merge true, park_reason null, every condition pass (rubric, and owner notes of no lane, not_applicable), 0 merges, only read gh calls (logged)"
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
      *) case "$id:$st" in ctx_refusal:not_applicable|cond10_owner_notes:not_applicable|*:pass) ;; *) MV_WHY="$MV_WHY $id=$st" ;; esac ;;
    esac
  done
  [ "$(mvj '.would_merge')" = false ] || MV_WHY="$MV_WHY would_merge=$(mvj '.would_merge')"
  for id in risk-called rules-called compare rulesets; do [ -f "$GH_STUB_DIR/$id.log" ] || MV_WHY="$MV_WHY no-$id-read"; done
  [ -z "$MV_WHY" ]
}
MV_WHY=""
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

# ---- AC12 — jq missing: the guard's own one stderr line, empty stdout, exit 1 ----------------------------------------------
# The fixture binary's path names no `jq`, and the guard's exact line is asserted, so bash's own "No such file" (127)
# for the missing binary cannot satisfy it; mutant (g) deletes the guard and must turn the check red.
mv_ac12() {  # mv_ac12 <gate dir> — 0 when merge-verdict with no jq prints exactly the guard's line; MV12_* set
  MV12_BIN="$WD/absent-bin/nothing-here"
  MV12_OUT="$( env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" LOOMWRIGHT_JQ_BIN="$MV12_BIN" bash "$1/automate-helpers.sh" merge-verdict "$PR" --root "$E_ROOT" 2>"$WD/mv12-err.txt" )"; MV12_RC=$?
  MV12_ERR="$(cat "$WD/mv12-err.txt")"
  [ -z "$MV12_OUT" ] && [ "$MV12_RC" -eq 1 ] \
    && [ "$MV12_ERR" = "automate-helpers: merge-verdict: jq not found ($MV12_BIN): no verdict" ]
}
mv_mut() {  # mv_mut <sed-expr> <marker> — a gated mutant copy of $GWD (non-empty, differs, bash -n, marker), or nothing
  local d; d="$(mktemp -d)"; cp -R "$GWD/." "$d/"
  sed "$1" "$GWD/automate-helpers.sh" > "$d/automate-helpers.sh"
  if [ -s "$d/automate-helpers.sh" ] && ! cmp -s "$GWD/automate-helpers.sh" "$d/automate-helpers.sh" \
     && bash -n "$d/automate-helpers.sh" 2>/dev/null && grep -qF -- "$2" "$d/automate-helpers.sh"; then printf '%s' "$d"; else rm -rf "$d"; fi
}
MV12=""
mv_ac12 "$GWD" || MV12="$MV12 [rc=$MV12_RC stdout='$MV12_OUT' stderr='$MV12_ERR']"
case "$MV12_BIN" in *jq*) MV12="$MV12 [the fixture path names jq: $MV12_BIN]" ;; esac
grep -q 'jq.* missing' "$MV_DOC" || MV12="$MV12 [the doc does not name the jq-missing exit]"
MG="$(mv_mut 's/^  command -v "\$JQ" >\/dev\/null 2>&1 || { echo "automate-helpers: merge-verdict: jq not found.*$/  : # MV12-MUT-G/' 'MV12-MUT-G')"
if [ -z "$MG" ]; then MV12="$MV12 [mutant (g) was not gated]"
else mv_ac12 "$MG" && MV12="$MV12 [(g) the jq guard deleted stayed green]"; fi
rm -rf "$MG"
if [ -z "$MV12" ]; then
  ok "MV12 (AC12) jq missing: exactly the guard's one stderr line, empty stdout, exit 1 (the doc says so); mutant (g), the guard deleted, turns it red"
else
  no "MV12 (AC12) wrong:$MV12"
fi

# ---- AC13 — gated mutants of the bundle ------------------------------------------------------------------------------
mv_pair() {  # mv_pair <gate dir> — 0 when gate-eval's PARK text equals merge-verdict's park_reason on a high-risk fixture
  reset_live; printf '%s\n' '{"high_risk": true, "reasons": ["r1"]}' > "$GH_STUB_DIR/risk.json"
  gate_in "$1" "$(pass_ctx)"; MV_PG="$RUN_OUT"
  reset_live; printf '%s\n' '{"high_risk": true, "reasons": ["r1"]}' > "$GH_STUB_DIR/risk.json"
  mv_run "$1" --ctx "$WD/mv-ctx.json" --root "$E_ROOT"
  [ "$MV_PG" = "PARK: high_risk_diff (r1)" ] && [ "PARK: $(mvj '.park_reason')" = "$MV_PG" ]
}
MV13=""
MA="$(mv_mut 's/^  _mv_emit "\$_mv_vrun"$/  _mv_emit "$_mv_vrun"; _ge_locked_merge "$url" "$owner" "$repo" "$live_base" "$live_head" # MV13-MUT-A/' 'MV13-MUT-A')"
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

# ---- MV15 — no gate code can tell the two modes apart (static) ---------------------------------------------------------
# A mode-dependent condition is exactly what the AC2 twin pairs cannot see for a condition no captured part reaches, so
# this check is structural, over every file a condition function can reach in-process: automate-helpers.sh, every family
# file but the merge-verdict assembler, and gate-ruleset-bypass.sh (cond 4 sources it). (1) The runner's mode variable
# `_ge_mode` is read only inside _ge_run. (2) Outside _ge_run and merge_verdict nothing reads the verdict side's state
# (`_mv_*` / `_MV_*`) or the call stack (`FUNCNAME`) — the condition functions AND every helper they call (`_ge_*`).
# (3) merge_verdict's locals, which a condition function sees by dynamic scope, are each either declared by gate_eval
# too (same name in both modes) or `_mv_`-prefixed, so (2) covers them. (4) Every function the assembler defines is
# `_mv_`-prefixed, so a condition calling into it is caught by (2). Mutants (c) through (f) each turn it red.
mv_static() {  # mv_static <file>… — every offending non-comment line, `<file>: <line>`; nothing when clean
  awk '
    FNR == 1 { inrun = 0; inmv = 0; asm = 0 }
    $0 == "# >>> automate-helpers.d/merge-verdict.sh" { asm = 1 }
    $0 == "# <<< automate-helpers.d/merge-verdict.sh" { asm = 0 }
    asm { next }
    /^_ge_run\(\) \{/ { inrun = 1 }
    /^merge_verdict\(\) \{/ { inmv = 1 }
    { code = $0; sub(/^[[:space:]]*#.*/, "", code) }
    !inrun && code ~ /_ge_mode/ { print FILENAME ": " $0 }
    !inrun && !inmv && code ~ /(_mv_|_MV_|FUNCNAME)/ { print FILENAME ": " $0 }
    (inrun || inmv) && /^}/ { inrun = 0; inmv = 0 }' "$@"
}
mv_locals() {  # mv_locals <automate-helpers.sh> — each merge_verdict local neither _mv_-prefixed nor a gate_eval local
  awk '
    function names(line, fn,   n, i, t, a) {
      sub(/^[[:space:]]*local[[:space:]]+/, "", line); n = split(line, a, /[[:space:]]+/)
      for (i = 1; i <= n; i++) { t = a[i]; sub(/=.*/, "", t); if (t ~ /^[A-Za-z_][A-Za-z0-9_]*$/) seen[fn, t] = 1; if (t ~ /^[A-Za-z_][A-Za-z0-9_]*$/ && fn == "mv") mv[t] = 1 }
    }
    /^gate_eval\(\) \{/ { f = "ge" } /^merge_verdict\(\) \{/ { f = "mv" }
    f != "" && /^[[:space:]]*local[[:space:]]/ { names($0, f) }
    f != "" && /^}/ { f = "" }
    END { for (t in mv) if (t !~ /^_mv_/ && !(("ge", t) in seen)) print "merge_verdict local: " t }' "$1"
}
mv_fam_fns() {  # mv_fam_fns <file> — each function the assembler defines that is not _mv_-prefixed (a bundle: its inlined part)
  awk -v whole="$2" '$0 == "# >>> automate-helpers.d/merge-verdict.sh" { on = 1 } $0 == "# <<< automate-helpers.d/merge-verdict.sh" { on = 0 }
    (on || whole) && /^[A-Za-z_][A-Za-z0-9_]*\(\) *\{/ { t = $0; sub(/\(.*/, "", t); if (t !~ /^_mv_/) print "assembler function: " t }' "$1"
}
# mv15_files <dir> — the scanned files: the dispatcher (source tree) or the bundle (a gate dir, $GWD: the families are
# inlined, the assembler's part skipped by its markers), every family file but the assembler, and the bypass reader.
mv15_files() {
  local f; printf '%s\n' "$1/automate-helpers.sh"
  for f in "$1"/automate-helpers.d/*.sh; do [ -f "$f" ] && [ "${f##*/}" != merge-verdict.sh ] && printf '%s\n' "$f"; done
  printf '%s\n' "$1/gate-ruleset-bypass.sh"
}
mv15_all() {  # mv15_all <dir> — every finding of (1)-(4) over <dir>'s files; nothing when clean
  local files=() f
  while IFS= read -r f; do files+=("$f"); done < <(mv15_files "$1")
  mv_static "${files[@]}"; mv_locals "$1/automate-helpers.sh"
  if [ -f "$1/automate-helpers.d/merge-verdict.sh" ]; then mv_fam_fns "$1/automate-helpers.d/merge-verdict.sh" 1
  else mv_fam_fns "$1/automate-helpers.sh" ""; fi
}
MV15=""
for MV15_F in $(mv15_files "$HERE"); do [ -f "$MV15_F" ] || MV15="$MV15 [scanned file missing: $MV15_F]"; done
MV15_REAL="$(mv15_all "$HERE")"
[ -z "$MV15_REAL" ] || MV15="$MV15 [the real code: $(printf '%s' "$MV15_REAL" | head -n 3 | tr '\n' ';')]"
grep -q '_ge_mode' <(awk '/^_ge_run\(\) \{/ { on = 1 } on { print } on && /^}/ { exit }' "$HERE/automate-helpers.sh") \
  || MV15="$MV15 [positive control: _ge_run or its _ge_mode not found — the check reads nothing]"
[ "$(mv_locals "$HERE/automate-helpers.sh" | grep -c .)$(awk '/^merge_verdict\(\) \{/ { on = 1 } on && /local .*_mv_vrun/ { print "y"; exit }' "$HERE/automate-helpers.sh")" = 0y ] \
  || MV15="$MV15 [positive control: merge_verdict's _mv_vrun local not read — the locals check reads nothing]"
# the mutants are scratch copies of the gate dir ($GWD: the bundle and gate-ruleset-bypass.sh), which must scan clean first
MV15_GWD="$(mv15_all "$GWD")"
[ -z "$MV15_GWD" ] || MV15="$MV15 [the un-mutated bundle: $(printf '%s' "$MV15_GWD" | head -n 3 | tr '\n' ';')]"
[ -n "$(mv_fam_fns "$GWD/automate-helpers.sh" "" ; awk '$0 == "# >>> automate-helpers.d/merge-verdict.sh" { on = 1 } on && /^_mv_emit\(\)/ { print "y"; exit }' "$GWD/automate-helpers.sh")" ] \
  || MV15="$MV15 [positive control: the bundle's inlined assembler part not found — (4) reads nothing there]"
MC="$(mv_mut 's/^    \[ -z "\$rr" \] && rr="no risk_reasons recorded"$/&; [ "${_ge_mode:-}" != verdict ] || rr="$rr [verdict]" # MV13-MUT-C/' 'MV13-MUT-C')"
MD="$(mv_mut 's/^        _ge_park "rules_cmd_disabled"; return 0 ;;$/        _ge_park "rules_cmd_disabled${_MV_ROWS:+ [verdict]}"; return 0 ;; # MV15-MUT-D/' 'MV15-MUT-D')"
ME="$(mv_mut 's/^  local url="\${1:-}" ctx="" root="\." _mv_vrun=""$/& vmode=v # MV15-MUT-E/;s/^        _ge_park "rules_cmd_disabled"; return 0 ;;$/        _ge_park "rules_cmd_disabled${vmode+ [verdict]}"; return 0 ;;/' 'MV15-MUT-E')"
MF="$(mv_mut 's/^_ge_merge_overlap() {$/& [ -z "${_MV_ROWS:-}" ] || return 0; # MV15-MUT-F/' 'MV15-MUT-F')"
if [ -z "$MC" ] || [ -z "$MD" ] || [ -z "$ME" ] || [ -z "$MF" ]; then MV15="$MV15 [a mutant was not gated: c='$MC' d='$MD' e='$ME' f='$MF']"
else
  grep -q 'vmode+' "$ME/automate-helpers.sh" || MV15="$MV15 [(e) the condition-7 half of the mutant did not apply]"
  [ -n "$(mv15_all "$MC")" ] || MV15="$MV15 [(c) a _ge_mode read in condition 6 stayed green]"
  [ -n "$(mv15_all "$MD")" ] || MV15="$MV15 [(d) a verdict-state read in condition 7 stayed green]"
  [ -n "$(mv15_all "$ME")" ] || MV15="$MV15 [(e) an unprefixed merge_verdict local read by condition 7 stayed green]"
  [ -n "$(mv15_all "$MF")" ] || MV15="$MV15 [(f) a verdict-state read in the gate helper _ge_merge_overlap stayed green]"
fi
rm -rf "$MC" "$MD" "$ME" "$MF"
if [ -z "$MV15" ]; then
  ok "MV15 no gate code reads the mode: _ge_mode only inside _ge_run; no _mv_/_MV_/FUNCNAME read outside _ge_run and merge_verdict across the dispatcher, its families and gate-ruleset-bypass.sh; every verdict-only local and assembler function _mv_-prefixed; mutants (c) cond 6 on _ge_mode, (d) cond 7 on _MV_ROWS, (e) cond 7 on an unprefixed merge_verdict local, (f) _ge_merge_overlap on _MV_ROWS each turn it red"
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

# ---- MV17 — the shared state is declared, never a bare global (static) ------------------------------------------------
# (1) every name _ge_run resets is in _GE_STATE_VARS, so gate_eval and merge_verdict each declare it `local`;
# (2) every name the assembler's `# mv-caller-scope:` line says it reads from merge_verdict's scope is a merge_verdict
# local or in _GE_STATE_VARS, and is read (`$name` / `${name`) in the assembler. Mutants (h) RSB_FLAGS dropped from
# _GE_STATE_VARS and (i) a caller-scope name merge_verdict does not declare each turn it red.
mv17_check() {  # mv17_check <automate-helpers.sh> <merge-verdict.sh> — each finding, one per line; nothing when clean
  local ah="$1" fam="$2" sv resets locals scope n
  sv=" $(sed -n 's/^_GE_STATE_VARS="\(.*\)"$/\1/p' "$ah") "
  resets="$(awk '/^_ge_run\(\) \{$/ { on = 1; next } on && /^  parts=/ { exit } on && !/^  local /' "$ah" \
    | grep -oE '(^|[; ])[A-Za-z_][A-Za-z0-9_]*=' | tr -d ' ;=' | grep -v '^_GE_' | sort -u)"
  [ -n "$resets" ] || echo "no reset assignment read from _ge_run"
  for n in $resets; do case "$sv" in *" $n "*) ;; *) echo "_ge_run resets $n, not in _GE_STATE_VARS" ;; esac; done
  locals=" $(awk '/^merge_verdict\(\) \{$/ { on = 1; next } on && /^}$/ { exit } on && /^  local / { sub(/^  local /, ""); print }' "$ah" \
    | tr ' ' '\n' | sed 's/=.*//' | grep -E '^[A-Za-z_][A-Za-z0-9_]*$' | tr '\n' ' ')$sv"
  scope="$(sed -n 's/^# mv-caller-scope: //p' "$fam")"
  [ -n "$scope" ] || echo "no # mv-caller-scope: line in the assembler"
  for n in $scope; do
    case "$locals" in *" $n "*) ;; *) echo "caller-scope $n is not declared by merge_verdict" ;; esac
    grep -qE "\\\$\{?$n([^A-Za-z0-9_]|$)" < <(grep -v '^[[:space:]]*#' "$fam") || echo "caller-scope $n is never read in the assembler"
  done
}
MV17=""
MV17_REAL="$(mv17_check "$HERE/automate-helpers.sh" "$HERE/automate-helpers.d/merge-verdict.sh")"
[ -z "$MV17_REAL" ] || MV17="$MV17 [the real code: $(tr '\n' ';' <<<"$MV17_REAL")]"
grep -q 'RSB_FLAGS=""' <(awk '/^_ge_run\(\) \{$/ { on = 1; next } on && /^  parts=/ { exit } on' "$HERE/automate-helpers.sh") \
  || MV17="$MV17 [positive control: _ge_run no longer resets RSB_FLAGS — (h) tests nothing]"
MV17_D="$(mktemp -d)"
sed 's/^\(_GE_STATE_VARS=".*\) RSB_FLAGS"$/\1"/' "$HERE/automate-helpers.sh" > "$MV17_D/h.sh"
sed 's/^# mv-caller-scope: \(.*\)$/# mv-caller-scope: \1 mv17_undeclared/' "$HERE/automate-helpers.d/merge-verdict.sh" > "$MV17_D/i.sh"
printf '%s\n' 'x="$mv17_undeclared"' >> "$MV17_D/i.sh"
if cmp -s "$HERE/automate-helpers.sh" "$MV17_D/h.sh" || cmp -s "$HERE/automate-helpers.d/merge-verdict.sh" "$MV17_D/i.sh"; then
  MV17="$MV17 [a mutant did not apply]"
else
  grep -q 'RSB_FLAGS, not in _GE_STATE_VARS' <<<"$(mv17_check "$MV17_D/h.sh" "$HERE/automate-helpers.d/merge-verdict.sh")" \
    || MV17="$MV17 [(h) RSB_FLAGS dropped from _GE_STATE_VARS stayed green]"
  grep -q 'mv17_undeclared is not declared' <<<"$(mv17_check "$HERE/automate-helpers.sh" "$MV17_D/i.sh")" \
    || MV17="$MV17 [(i) an undeclared caller-scope name stayed green]"
fi
rm -rf "$MV17_D"
if [ -z "$MV17" ]; then
  ok "MV17 every name _ge_run resets (RSB_FLAGS included) is in _GE_STATE_VARS; every name the assembler reads from merge_verdict's scope is declared there and read; mutants (h) and (i) turn it red"
else
  no "MV17 shared state wrong:$MV17"
fi

# ---- MV18 — a refused ctx is never read: drain-backed conditions unreadable with the refusal's reason ------------------
# A ctx carrying a gate-owned key AND trust_unprotected true, on an unprotected branch: every drain-backed condition is
# unreadable (ctx_carries_gate_owned_key) and condition 4 reads trust as false (unprotected_branch). The control (same
# ctx, no owned key) shows trust is honoured when the ctx passes. Mutant (j), ctx_ok set before the refusal, turns it red.
mv18_check() {  # mv18_check <gate dir> — 0 when right; MV_WHY otherwise
  local id
  MV_WHY=""
  reset_live
  printf '{"required_pull_request_reviews":{"required_approving_review_count":0},"required_status_checks":{"contexts":[]}}\n' > "$GH_STUB_DIR/protection.json"
  pass_ctx | jq -c '.trust_unprotected = true | .merge_overlap = false' > "$WD/mv18-owned.json"
  mv_run "$1" --ctx "$WD/mv18-owned.json" --root "$E_ROOT"
  [ "$(mv_st ctx_refusal)|$(mvj '.park_reason')" = "fail|ctx_carries_gate_owned_key" ] || MV_WHY="$MV_WHY refusal=$(mv_st ctx_refusal)/$(mvj '.park_reason')"
  for id in $MV_CODE_DRAIN; do
    [ "$(mv_st "$id")|$(mv_rs "$id")" = "unreadable|ctx_carries_gate_owned_key" ] || MV_WHY="$MV_WHY $id=$(mv_st "$id")/$(mv_rs "$id")"
  done
  [ "$(mv_st cond4_protection)|$(mv_rs cond4_protection)" = "fail|unprotected_branch" ] || MV_WHY="$MV_WHY cond4=$(mv_st cond4_protection)/$(mv_rs cond4_protection)"
  pass_ctx | jq -c '.trust_unprotected = true' > "$WD/mv18-ok.json"
  mv_run "$1" --ctx "$WD/mv18-ok.json" --root "$E_ROOT"
  [ "$(mv_st cond4_protection)|$(mv_st cond1_drain)" = "pass|pass" ] || MV_WHY="$MV_WHY control: cond4=$(mv_st cond4_protection) cond1=$(mv_st cond1_drain)"
  rm -f "$WD/mv18-owned.json" "$WD/mv18-ok.json"; reset_live
  [ -z "$MV_WHY" ]
}
MV18=""
mv18_check "$GWD" || MV18="$MV18 [the real code:$MV_WHY]"
MJ="$(mv_mut 's/^      _ge_park ctx_carries_gate_owned_key; return 0$/      ctx_ok=1; _ge_park ctx_carries_gate_owned_key; return 0 # MV18-MUT-J/' 'MV18-MUT-J')"
if [ -z "$MJ" ]; then MV18="$MV18 [mutant (j) was not gated]"
else mv18_check "$MJ" && MV18="$MV18 [(j) a refused ctx still read stayed green]"; fi
rm -rf "$MJ"
grep -qF 'carrying a gate-owned key makes every drain-backed condition' "$MV_DOC" || MV18="$MV18 [the doc does not say what a refused ctx does]"
if [ -z "$MV18" ]; then
  ok "MV18 a ctx carrying a gate-owned key is never read: every drain-backed condition unreadable ctx_carries_gate_owned_key, its trust_unprotected ignored (unprotected_branch); the passing ctx's trust is honoured; the doc says so; mutant (j) turns it red"
else
  no "MV18 refused ctx wrong:$MV18"
fi

# ---- MV19 — condition 2's ready_sha: missing / empty ⇒ ready_sha_missing, a different head ⇒ head_sha_moved ----------
mv19_check() {  # mv19_check <gate dir> — 0 when right; MV_WHY otherwise
  local spec want got
  MV_WHY=""
  for spec in 'del(.ready_sha)|ready_sha_missing' '.ready_sha = null|ready_sha_missing' '.ready_sha = ""|ready_sha_missing' \
              '.ready_sha = "0000000000000000000000000000000000000000"|head_sha_moved'; do
    want="fail|${spec##*|}"
    reset_live; pass_ctx | jq -c "${spec%|*}" > "$WD/mv19-ctx.json"
    mv_run "$1" --ctx "$WD/mv19-ctx.json" --root "$E_ROOT"
    got="$(mv_st cond2_ready_sha)|$(mv_rs cond2_ready_sha)"
    [ "$got" = "$want" ] || MV_WHY="$MV_WHY [${spec%|*}: $got]"
  done
  rm -f "$WD/mv19-ctx.json"; reset_live
  [ -z "$MV_WHY" ]
}
MV19=""
mv19_check "$GWD" || MV19="$MV19 [the real code:$MV_WHY]"
MK="$(mv_mut 's/^    _ge_park ready_sha_missing; return 0$/    : # MV19-MUT-K/' 'MV19-MUT-K')"
if [ -z "$MK" ]; then MV19="$MV19 [mutant (k) was not gated]"
else mv19_check "$MK" && MV19="$MV19 [(k) the ready_sha_missing branch removed stayed green]"; fi
rm -rf "$MK"
if [ -z "$MV19" ]; then
  ok "MV19 cond2_ready_sha: an absent, null or empty ready_sha is fail ready_sha_missing, a different one fail head_sha_moved; mutant (k), the ready_sha_missing branch removed, turns it red"
else
  no "MV19 ready_sha split wrong:$MV19"
fi

# ---- MV20 — the fail / unreadable split of conditions 5, 6 and 7, both sides of each ---------------------------------
# One fixture per side; each mutant removes one condition's unreadable branch (that side then reads fail) and must turn
# the check red.
mv20_fx() {  # mv20_fx <gate dir> <label> <condition id> <want status|reason> <setup> [<--root dir>]
  reset_live; "$5"
  mv_run "$1" --ctx "$WD/mv-ctx.json" --root "${6:-$E_ROOT}"
  [ "$(mv_st "$3")|$(mv_rs "$3")" = "$4" ] || MV_WHY="$MV_WHY [$2: $(mv_st "$3")|$(mv_rs "$3")]"
  "$5" undo
}
MV20_EMPTY="$WD/mv20-empty"; rm -rf "$MV20_EMPTY"; git init -q "$MV20_EMPTY"
MV20_ELSE="$WD/mv20-elsewhere"; mkdir -p "$MV20_ELSE"
fx20_none() { :; }
fx20_dirt() { if [ "${1:-}" = undo ]; then rm -f "$E_ROOT/mv20-dirt.txt"; else printf 'x\n' > "$E_ROOT/mv20-dirt.txt"; fi; }
fx20_worktree() { if [ "${1:-}" = undo ]; then git -C "$E_ROOT" config --unset core.worktree; else git -C "$E_ROOT" config core.worktree "$MV20_ELSE"; fi; }
fx20_red() { [ "${1:-}" = undo ] || printf '{"headRefOid":"%s","baseRefName":"main","statusCheckRollup":[{"name":"ci","conclusion":"FAILURE"}]}\n' "$E_PR_HEAD" > "$GH_STUB_DIR/pr-view.json"; }
fx20_protfail() { [ "${1:-}" = undo ] || touch "$GH_STUB_DIR/protection-fail"; }
fx20_hrtrue() { [ "${1:-}" = undo ] || printf '%s\n' '{"high_risk": true, "reasons": ["r1"]}' > "$GH_STUB_DIR/risk.json"; }
fx20_hrbad() { [ "${1:-}" = undo ] || printf '%s\n' '{"high_risk": "yes", "reasons": ["r1"]}' > "$GH_STUB_DIR/risk.json"; }
mv20_check() {  # mv20_check <gate dir> — 0 when every side is right; MV_WHY otherwise
  MV_WHY=""
  E_PR_HEAD="$E_TIP"; pass_ctx > "$WD/mv-ctx.json"
  mv20_fx "$1" head-fail cond7_rules "fail|rules_gate_head_mismatch" fx20_none
  E_PR_HEAD="$E_HEAD"; pass_ctx > "$WD/mv-ctx.json"
  mv20_fx "$1" head-unreadable cond7_rules "unreadable|rules_gate_head_mismatch" fx20_none "$MV20_EMPTY"
  mv20_fx "$1" dirty-fail cond7_rules "fail|rules_gate_dirty_tree" fx20_dirt
  mv20_fx "$1" dirty-unreadable cond7_rules "unreadable|rules_gate_dirty_tree" fx20_worktree
  mv20_fx "$1" checks-fail cond5_checks "fail|checks_not_green — ci" fx20_red
  mv20_fx "$1" checks-unreadable cond5_checks "unreadable|checks_not_green" fx20_protfail
  mv20_fx "$1" risk-fail cond6_risk "fail|high_risk_diff (r1)" fx20_hrtrue
  mv20_fx "$1" risk-unreadable cond6_risk "unreadable|high_risk_diff (r1)" fx20_hrbad
  reset_live
  [ -z "$MV_WHY" ]
}
MV20=""
mv20_check "$GWD" || MV20="$MV20 [the real code:$MV_WHY]"
ML="$(mv_mut 's/^    if \[ "\$root_head_rc" -ne 0 \] || \[ -z "\$root_head" \] || \[ -z "\$live_head" \]; then _ge_park rules_gate_head_mismatch unreadable; else .*$/    if false; then :; else _ge_park rules_gate_head_mismatch; fi; return 0 # MV20-MUT-L/' 'MV20-MUT-L')"
MM="$(mv_mut 's/^    _ge_park rules_gate_dirty_tree "\$(\[ "\$root_dirt_rc" -ne 0 \] \&\& echo unreadable || echo fail)"; return 0$/    _ge_park rules_gate_dirty_tree; return 0 # MV20-MUT-M/' 'MV20-MUT-M')"
MN="$(mv_mut 's/^  if \[ "\$pv_ok" != 1 \] || \[ "\$req_ok" != 1 \]; then _ge_park checks_not_green unreadable; return 0; fi$/  if [ "$pv_ok" != 1 ] || [ "$req_ok" != 1 ]; then _ge_park checks_not_green; return 0; fi # MV20-MUT-N/' 'MV20-MUT-N')"
MO="$(mv_mut 's/^    _ge_park "high_risk_diff (\$rr)" "\$(\[ "\$hr" = true \] \&\& echo fail || echo unreadable)"; return 0$/    _ge_park "high_risk_diff ($rr)"; return 0 # MV20-MUT-O/' 'MV20-MUT-O')"
if [ -z "$ML" ] || [ -z "$MM" ] || [ -z "$MN" ] || [ -z "$MO" ]; then
  MV20="$MV20 [a mutant was not gated: l='$ML' m='$MM' n='$MN' o='$MO']"
else
  mv20_check "$ML" && MV20="$MV20 [(l) the head-mismatch unreadable branch removed stayed green]"
  mv20_check "$MM" && MV20="$MV20 [(m) the dirty-tree unreadable branch removed stayed green]"
  mv20_check "$MN" && MV20="$MV20 [(n) the checks unreadable branch removed stayed green]"
  mv20_check "$MO" && MV20="$MV20 [(o) the risk unreadable branch removed stayed green]"
fi
rm -rf "$ML" "$MM" "$MN" "$MO" "$MV20_EMPTY" "$MV20_ELSE"
pass_ctx > "$WD/mv-ctx.json"
[ -z "$(git -C "$E_ROOT" status --porcelain -uall)" ] && [ -z "$(git -C "$E_ROOT" config --get core.worktree 2>/dev/null)" ] \
  || MV20="$MV20 [harness not restored]"
if [ -z "$MV20" ]; then
  ok "MV20 fail vs unreadable, both sides: rules_gate_head_mismatch (a --root off the head / with no HEAD), rules_gate_dirty_tree (untracked file / core.worktree elsewhere), checks_not_green (a red check / the required list unread), high_risk_diff (high_risk true / not a boolean); mutants (l)-(o), each removing one unreadable branch, turn it red"
else
  no "MV20 status splits wrong:$MV20"
fi
reset_live
