# =============================================================================
# =============================================================================
# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 21-merge-verdict-replay; fi
echo "== MR. merge-verdict --replay (merge-verdict-replay-mode): a merged PR's final head through the gate's own condition code, scored on the sha_fixed conditions only =="

# Section E's harness (05-gate-eval-harness: the stub gh in $BIN, reset_live, pass_ctx, e_git_env) and 20-merge-verdict's
# argv wrapper ($MV_BIN/gh writing $GH_STUB_DIR/gh-argv.log), mv_mutating, mvj, mv_one, mv_st, mv_rs and mv_doc_block.
# The gate copy here runs the REAL classify-risk.sh (and the siblings it reads), never the harness's stub: condition 6's
# answer on a merge-commit-merged PR depends on the real three-dot diff. Every fixture is a real commit in a local clone
# of $E_ROOT under $WD; $E_ROOT's HEAD, worktree and origin/main are never moved (later parts read them).
RP_GWD="$WD/rp-gate"; rm -rf "$RP_GWD"; mkdir -p "$RP_GWD"; cp -R "$GWD/." "$RP_GWD/"
for rp_f in classify-risk.sh guard-backstop.sh run-root.sh host-mode.sh automation-profile.sh resolve-egress-config.sh; do
  [ -f "$HERE/$rp_f" ] && cp "$HERE/$rp_f" "$RP_GWD/$rp_f"
done
RP_CO="$WD/rp-clone"; rm -rf "$RP_CO"
git clone -q "$E_ROOT" "$RP_CO" >/dev/null 2>&1
git -C "$RP_CO" config user.email t@t; git -C "$RP_CO" config user.name t; git -C "$RP_CO" config commit.gpgsign false
git -C "$RP_CO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
RP_B0="$(git -C "$RP_CO" rev-parse HEAD 2>/dev/null)"
# rp_commit <parent> <path> <content> — a child commit of <parent> with <path> set, built in a scratch index (no worktree write)
rp_commit() {
  local ix="$WD/rp-index" blob tree
  rm -f "$ix"
  GIT_INDEX_FILE="$ix" git -C "$RP_CO" read-tree "$1" || return 1
  blob="$(printf '%s\n' "$3" | git -C "$RP_CO" hash-object -w --stdin)" || return 1
  GIT_INDEX_FILE="$ix" git -C "$RP_CO" update-index --add --cacheinfo "100644,$blob,$2" || return 1
  tree="$(GIT_INDEX_FILE="$ix" git -C "$RP_CO" write-tree)" || return 1
  rm -f "$ix"; git -C "$RP_CO" commit-tree "$tree" -p "$1" -m "set $2"
}
RP_HLO="$(rp_commit "$RP_B0" sub/a 'a, one more line')"                         # a low-risk PR head
RP_HHI="$(rp_commit "$RP_B0" .agent/risk.json '{"replay": true}')"               # a high-risk PR head (a trusted-root path)
RP_HMC="$(rp_commit "$RP_B0" .agent/rules/replay.md 'merge commit')"             # high-risk, merged by a merge commit
RP_SLO="$(git -C "$RP_CO" commit-tree "$RP_HLO^{tree}" -p "$RP_B0" -m squash-lo)"   # the squash commits on the base
RP_SHI="$(git -C "$RP_CO" commit-tree "$RP_HHI^{tree}" -p "$RP_B0" -m squash-hi)"
RP_MMC="$(git -C "$RP_CO" commit-tree "$RP_HMC^{tree}" -p "$RP_B0" -p "$RP_HMC" -m merge-mc)"   # first parent: the base
RP_ABSENT="eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"                              # a merge commit not in the clone
if [ -n "$RP_B0" ] && [ -n "$RP_HLO" ] && [ -n "$RP_HHI" ] && [ -n "$RP_HMC" ] && [ -n "$RP_SLO" ] && [ -n "$RP_SHI" ] && [ -n "$RP_MMC" ] \
   && [ "$RP_B0" = "$E_HEAD" ] && [ -f "$RP_GWD/classify-risk.sh" ] && ! grep -q 'risk-called.log' "$RP_GWD/classify-risk.sh"; then
  ok "MR0 replay fixtures: a clone of E_ROOT with a low-risk and a high-risk squash-merged head and a merge-commit-merged one; the gate copy runs the real classify-risk.sh"
else
  no "MR0 replay fixtures not built (b0=$RP_B0 lo=$RP_HLO hi=$RP_HHI mc=$RP_HMC slo=$RP_SLO shi=$RP_SHI m=$RP_MMC)"
fi

# rp_fx <head> <merge oid> <origin/main> [<state>] [oid] — the clone checked out at <head> with origin/main at <origin/main>,
# the stub's live reads fully passing for <head>, and its merge-facts view answering <state> (default MERGED) with <merge
# oid> (a state other than MERGED carries mergeCommit null, unless the fifth argument `oid` keeps the oid)
rp_fx() {
  git -C "$RP_CO" update-ref refs/remotes/origin/main "$3"
  git -C "$RP_CO" checkout -q --detach "$1" 2>/dev/null
  E_PR_HEAD="$1"; reset_live
  jq -nc --arg h "$1" --arg m "$2" --arg s "${4:-MERGED}" --arg keep "${5:-}" '{state: $s,
    mergedAt: (if $s == "MERGED" then "2026-12-20T10:00:00Z" else null end),
    mergeCommit: (if $s == "MERGED" or $keep == "oid" then {oid: $m} else null end), headRefOid: $h, baseRefName: "main"}' > "$GH_STUB_DIR/pr-view-merge.json"
}
# rp_snap <dir> — HEAD, refs and status of <dir> (empty for a non-repo); read with no optional lock
rp_snap() {
  GIT_OPTIONAL_LOCKS=0 git -C "$1" rev-parse HEAD 2>/dev/null; GIT_OPTIONAL_LOCKS=0 git -C "$1" for-each-ref 2>/dev/null
  GIT_OPTIONAL_LOCKS=0 git -C "$1" status --porcelain -uall 2>/dev/null; return 0
}
rp_snap_all() { rp_snap "$PWD"; echo "--"; rp_snap "$E_ROOT"; echo "--"; rp_snap "${RP_ROOT:-$RP_CO}"; echo "--"; GIT_OPTIONAL_LOCKS=0 git -C "${RP_ROOT:-$RP_CO}" count-objects -v 2>/dev/null; }
# rp_run <gate dir> [merge-verdict args…] — merge-verdict "$PR" <args> --root "${RP_ROOT:-$RP_CO}" from <dir>'s gate copy, CI and
# GITHUB_ACTIONS unset, through the argv wrapper. MV_OUT / MV_RC / MV_ERR; RP_TOUCHED non-empty when any checkout moved.
rp_run() {
  local d="$1" b; shift
  rm -f "$GH_STUB_DIR/merge.log" "$GH_STUB_DIR/gh-argv.log"
  b="$(rp_snap_all)"
  MV_OUT="$( e_git_env env -u CI -u GITHUB_ACTIONS PATH="$MV_BIN:$BIN:$PATH" MV_REAL_GH="$BIN/gh" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$d/automate-helpers.sh" merge-verdict "$PR" "$@" --root "${RP_ROOT:-$RP_CO}" 2>"$WD/mv-stderr.txt" )"; MV_RC=$?
  MV_ERR="$(cat "$WD/mv-stderr.txt" 2>/dev/null)"
  RP_TOUCHED=""; [ "$b" = "$(rp_snap_all)" ] || RP_TOUCHED=1
  RP_ALL_UNTOUCHED="${RP_ALL_UNTOUCHED}${RP_TOUCHED}"
  return 0
}
RP_ALL_UNTOUCHED=""
rp_obs() { mvj --arg i "$1" '.conditions[] | select(.id == $i) | .observed_now | if . == null then "null" else "\(.status)|\(.reason)" end'; }
rp_merges() { grep -c '^\["pr","merge"' "$GH_STUB_DIR/gh-argv.log" 2>/dev/null || true; }
RP_FIXED="$(sed -n '/^_GE_REPLAY_CLASS="$/,/^"$/p' "$HERE/automate-helpers.sh" | awk 'NF == 3 && $2 == "sha_fixed" { print $1 }' | tr '\n' ' ')"
# rp_mut <sed-expr> <check> — a gated mutant copy of $RP_GWD (non-empty, differs, bash -n, `grep -qE <check>` holds), or nothing
rp_mut() {
  local d; d="$(mktemp -d)"; cp -R "$RP_GWD/." "$d/"
  sed "$1" "$RP_GWD/automate-helpers.sh" > "$d/automate-helpers.sh"
  if [ -s "$d/automate-helpers.sh" ] && ! cmp -s "$RP_GWD/automate-helpers.sh" "$d/automate-helpers.sh" \
     && bash -n "$d/automate-helpers.sh" 2>/dev/null && grep -qE -- "$2" "$d/automate-helpers.sh"; then printf '%s' "$d"; else rm -rf "$d"; fi
}

# ---- AC1 — the low-risk squash fixture: would_pass, every class reported, read-only -------------------------------------
rp_ac1() {  # rp_ac1 <gate dir> — 0 when right; MV_WHY otherwise
  MV_WHY=""
  rp_fx "$RP_HLO" "$RP_SLO" "$RP_SLO"; rp_run "$1" --replay
  mv_one || { MV_WHY="stdout is not one JSON object (rc=$MV_RC err='${MV_ERR:0:200}')"; return 1; }
  [ "$(mvj '"\(.mode)|\(.merged_at)|\(.merge_commit_sha)|\(.replay_base)|\(.replay_conclusion)|\(.would_merge)|\(.park_reason)|\(.head_sha)"')" \
    = "replay|2026-12-20T10:00:00Z|$RP_SLO|$RP_B0|would_pass|false|null|$RP_HLO" ] \
    || MV_WHY="$MV_WHY fields=$(mvj '"\(.mode)|\(.merged_at)|\(.merge_commit_sha)|\(.replay_base)|\(.replay_conclusion)|\(.would_merge)|\(.park_reason)"')"
  [ "$(mvj '[.conditions[] | select(.replay_class == "sha_fixed" and .status != "pass") | .id] | length')" = 0 ] \
    || MV_WHY="$MV_WHY sha_fixed-not-pass=$(mvj '[.conditions[] | select(.replay_class == "sha_fixed" and .status != "pass") | "\(.id)=\(.status)"] | join(",")')"
  [ "$(mvj '[.conditions[] | select(.replay_class == "live_state" and (.status != "not_replayable" or (.reason | type) != "string" or .reason == ""))] | length')" = 0 ] \
    || MV_WHY="$MV_WHY live_state-rows-wrong"
  [ "$(rp_merges)" = 0 ] && [ ! -s "$GH_STUB_DIR/merge.log" ] || MV_WHY="$MV_WHY merges=$(rp_merges)"
  grep -qF '["pr","view","'"$PR"'","--json","state,mergedAt,mergeCommit,headRefOid,baseRefName"]' "$GH_STUB_DIR/gh-argv.log" 2>/dev/null \
    && grep -q '^\["api","graphql"' "$GH_STUB_DIR/gh-argv.log" || MV_WHY="$MV_WHY no-logged-reads"
  [ -z "$(mv_mutating)" ] || MV_WHY="$MV_WHY mutating=$(mv_mutating | tr '\n' ' ')"
  [ -z "$RP_TOUCHED" ] || MV_WHY="$MV_WHY a-checkout-moved"
  [ -z "$MV_WHY" ]
}
if rp_ac1 "$RP_GWD"; then
  ok "MR1 (AC1) low-risk squash merge: one replay object (merged_at, merge_commit_sha, replay_base = the first parent), would_pass, every sha_fixed condition pass, every live_state one not_replayable with a reason, would_merge false, park_reason null; no merge and no writing gh call"
else
  no "MR1 (AC1) wrong:$MV_WHY"
fi
RP1_OUT="$MV_OUT"

# ---- AC2 — the high-risk squash fixture: park_reason is gate-eval's own PARK text for that head and base -------------------
rp_fx "$RP_HHI" "$RP_SHI" "$RP_B0"; pass_ctx > "$WD/rp-ctx.json"
RP2_GATE="$( e_git_env env -u CI -u GITHUB_ACTIONS PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$RP_GWD/automate-helpers.sh" gate-eval "$PR" "$WD/rp-ctx.json" --root "$RP_CO" 2>/dev/null )"
RP2_GPARK="$(sed -n '/^PARK: /{s///p;q;}' <<<"$RP2_GATE")"
rp_fx "$RP_HHI" "$RP_SHI" "$RP_SHI"; rp_run "$RP_GWD" --replay
RP2_REASON="$(mv_rs cond6_risk)"
if [ "$(mv_st cond6_risk)" = fail ] && [ -n "$RP2_GPARK" ] && [ "$(mvj '.park_reason')" = "$RP2_GPARK" ] && [ "$RP2_REASON" = "$RP2_GPARK" ] \
   && [ "$(mvj '.replay_conclusion')" = would_block ] && [ "$(merges)" -eq 0 ]; then
  ok "MR2 (AC2) high-risk squash merge: cond6_risk fail, park_reason byte-equal to gate-eval's 'PARK: ' text for that head with origin/main at the first parent ('$RP2_GPARK'), would_block"
else
  no "MR2 (AC2) wrong (gate='$RP2_GATE' replay cond6=$(mv_st cond6_risk) '$RP2_REASON' park='$(mvj '.park_reason')' conclusion=$(mvj '.replay_conclusion'))"
fi

# ---- AC3 — the merge-commit fixture: origin/main...head is empty, the replay judges the first parent ----------------------
rp_ac3() {  # rp_ac3 <gate dir>
  MV_WHY=""
  rp_fx "$RP_HMC" "$RP_MMC" "$RP_MMC"
  [ -z "$(git -C "$RP_CO" diff --name-only "origin/main...$RP_HMC")" ] || MV_WHY="$MV_WHY three-dot-not-empty"
  rp_run "$1" --replay
  [ "$(mv_st cond6_risk)|$(mvj '.replay_conclusion')|$(mvj '.replay_base')" = "fail|would_block|$RP_B0" ] \
    || MV_WHY="$MV_WHY got=$(mv_st cond6_risk)|$(mvj '.replay_conclusion')|$(mvj '.replay_base')"
  [ -z "$MV_WHY" ]
}
if rp_ac3 "$RP_GWD"; then
  ok "MR3 (AC3) merge-commit merge: git diff origin/main...<head> is empty, yet cond6_risk is fail and the replay would_block — judged against the merge commit's first parent"
else
  no "MR3 (AC3) wrong:$MV_WHY"
fi

# ---- AC4 — today's live reads show in observed_now and never move the conclusion -----------------------------------------
RP_LIVE_IDS="cond3_review_decision cond3_threads cond4_protection cond5_checks cond7_rules"
rp_var() {  # rp_var <n> — set the stub to variant <n> (0 = the would-pass fixture as is)
  case "$1" in
    1) printf '{"reviewDecision":"CHANGES_REQUESTED"}\n' > "$GH_STUB_DIR/pr-view-rd.json" ;;
    2) printf '%s\n' '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[{"isResolved":false,"comments":{"nodes":[{"author":{"login":"alice","__typename":"User"}}]}}]}}}}}' > "$GH_STUB_DIR/graphql.json" ;;
    3) touch "$GH_STUB_DIR/protection-404" ;;
    4) printf '{"headRefOid":"%s","baseRefName":"main","statusCheckRollup":[{"name":"ci","conclusion":"FAILURE"}]}\n' "$RP_HLO" > "$GH_STUB_DIR/pr-view.json" ;;
    5) jq -nc '{verdict:"fail", selected:["r-lint"], countable:["r-lint"], advisory:[], passed:[], failing:["r-lint"], unresolved:[], checks_passed:false}' > "$GH_STUB_DIR/rules.json" ;;
  esac
}
rp_ac4() {  # rp_ac4 <gate dir> — each variant's live read in observed_now (as the non-replay verdict reports it); one conclusion
  local n id base got want vid
  MV_WHY=""; base=""
  for n in 0 1 2 3 4 5; do
    rp_fx "$RP_HLO" "$RP_SLO" "$RP_SLO"; rp_var "$n"; rp_run "$1" --replay
    got="$(mvj '"\(.replay_conclusion)|\(.would_merge)|\(.park_reason)"')"
    [ -n "$base" ] || base="$got"
    [ "$got" = "$base" ] || MV_WHY="$MV_WHY [variant $n: $got != $base]"
    cp "$WD/mv-stderr.txt" "$WD/rp4-err.txt" 2>/dev/null; RP4_REPLAY="$MV_OUT"
    if [ "$n" = 0 ]; then  # the stub's baseline reviewDecision APPROVED (reset_live): today's approval read, kept unscored
      [ "$(rp_obs cond3_review_decision)" = "pass|null" ] && [ "$(mv_st cond3_review_decision)" = not_replayable ] \
        || MV_WHY="$MV_WHY [variant 0: cond3_review_decision observed '$(rp_obs cond3_review_decision)' status '$(mv_st cond3_review_decision)', want 'pass|null' not_replayable]"
      continue
    fi
    vid="$(printf '%s' "$RP_LIVE_IDS" | cut -d' ' -f"$n")"
    rp_run "$1"   # the non-replay verdict on the same reads: the function's own status and reason
    want="$(mvj --arg i "$vid" '.conditions[] | select(.id == $i) | "\(.status)|\(.reason)"')"
    MV_OUT="$RP4_REPLAY"
    case "$want" in pass\|*|'') MV_WHY="$MV_WHY [variant $n: $vid did not change ($want)]" ;; esac
    [ "$(rp_obs "$vid")" = "$want" ] && [ "$(mv_st "$vid")" = not_replayable ] || MV_WHY="$MV_WHY [variant $n: $vid observed '$(rp_obs "$vid")' want '$want']"
  done
  [ "$base" = "would_pass|false|null" ] || MV_WHY="$MV_WHY [baseline $base]"
  [ -z "$MV_WHY" ]
}
if rp_ac4 "$RP_GWD"; then
  ok "MR4 (AC4) the baseline APPROVED review decision (observed_now pass, status not_replayable), CHANGES_REQUESTED, an unresolved human thread, protection 404, a red required check and a failing rules verdict each show in that condition's observed_now (the function's status and reason); replay_conclusion, would_merge and park_reason identical across every variant"
else
  no "MR4 (AC4) wrong:$MV_WHY"
fi

# ---- AC5 — the class table: one class per id, the sha_fixed set, the doc points at it -------------------------------------
rp_ac5() {  # rp_ac5 <gate dir> — the ids of the replay output against the class table in <dir>'s gate copy
  local id cls n
  MV_WHY=""
  rp_fx "$RP_HLO" "$RP_SLO" "$RP_SLO"; rp_run "$1" --replay
  [ "$(mvj '[.conditions[].id] | join(" ")')" = "$MV_CODE_IDS" ] || MV_WHY="$MV_WHY [output ids differ from _GE_CONDITION_IDS]"
  for id in $MV_CODE_IDS; do
    cls="$(sed -n '/^_GE_REPLAY_CLASS="$/,/^"$/p' "$1/automate-helpers.sh" | awk -v i="$id" '$1 == i { print $2 }')"
    n="$(grep -c . <<<"$cls")"
    case "$n|$cls" in 1\|sha_fixed|1\|live_state) ;; *) MV_WHY="$MV_WHY [$id: table class '$cls']"; continue ;; esac
    [ "$(mvj --arg i "$id" '.conditions[] | select(.id == $i) | .replay_class')" = "$cls" ] || MV_WHY="$MV_WHY [$id: output class differs]"
    case "$id:$cls" in cond2_base:sha_fixed|cond6_risk:sha_fixed|*:live_state) ;; *) MV_WHY="$MV_WHY [$id is $cls]" ;; esac
    case "$id:$cls" in cond2_base:live_state|cond6_risk:live_state) MV_WHY="$MV_WHY [$id is $cls]" ;; esac
  done
  [ -z "$MV_WHY" ]
}
RP5=""
rp_ac5 "$RP_GWD" || RP5="$RP5$MV_WHY"
[ "$RP_FIXED" = "cond2_base cond6_risk " ] || RP5="$RP5 [table sha_fixed set '$RP_FIXED']"
grep -qF '_GE_REPLAY_CLASS' "$MV_DOC" || RP5="$RP5 [the doc does not point at _GE_REPLAY_CLASS]"
grep -qE 'sha_fixed|live_state' < <(awk '$0 == "<!-- condition-ids:start -->" { on = 1; next } $0 == "<!-- condition-ids:end -->" { on = 0 } on' "$MV_DOC") \
  && RP5="$RP5 [the condition-ids block carries a class token]"
grep -qF 'a different axis' "$MV_DOC" || RP5="$RP5 [the doc does not say the Reads column is a different axis]"
if [ -z "$RP5" ]; then
  ok "MR5 (AC5) every output id has exactly one class in _GE_REPLAY_CLASS (sha_fixed | live_state): cond2_base and cond6_risk sha_fixed, every other id live_state; the schema doc points at the table and its condition-ids block carries no class"
else
  no "MR5 (AC5) wrong:$RP5"
fi

# ---- AC6 — every key of a replay object is in the schema doc (its own replay blocks) -------------------------------------
RP6=""; mv_sorted2() { tr ' ' '\n' <<<"$1" | grep . | sort -u | tr '\n' ' ' | sed 's/ $//'; }
[ "$(printf '%s' "$RP1_OUT" | jq -r 'keys | join(" ")')" = "$(mv_sorted2 "$(mv_doc_block fields:top) $(mv_doc_block fields:replay-top)")" ] \
  || RP6="$RP6 [top: out '$(printf '%s' "$RP1_OUT" | jq -r 'keys | join(" ")')' doc '$(mv_doc_block fields:top) $(mv_doc_block fields:replay-top)']"
[ "$(printf '%s' "$RP1_OUT" | jq -r '[.conditions[] | keys | sort | join(" ")] | unique | join("|")')" = "$(mv_sorted2 "$(mv_doc_block fields:condition) $(mv_doc_block fields:replay-condition)")" ] \
  || RP6="$RP6 [conditions[] keys differ from the doc]"
[ "$(printf '%s' "$RP1_OUT" | jq -r '[.conditions[].observed_now | objects | keys | sort | join(" ")] | unique | join("|")')" = "reason status" ] \
  || RP6="$RP6 [observed_now keys]"
RP6_ST=" $(mv_doc_block condition-statuses) $(mv_doc_block replay-statuses) "
for st in $(printf '%s' "$RP1_OUT" | jq -r '.conditions[].status' | sort -u); do
  case "$RP6_ST" in *" $st "*) ;; *) RP6="$RP6 [status $st not in the doc]" ;; esac
done
[ "$(mv_doc_block replay-statuses)" = not_replayable ] || RP6="$RP6 [replay-statuses block '$(mv_doc_block replay-statuses)']"
[ "$(mv_doc_block replay-conclusions)" = "would_pass would_block unscorable" ] || RP6="$RP6 [replay-conclusions block]"
for r in pr_not_merged pr_state_unreadable replay_class_missing no_sha_fixed_condition sha_fixed_not_judged; do
  case " $(mv_doc_block replay-reasons) " in *" $r "*) ;; *) RP6="$RP6 [replay reason $r not in the doc]" ;; esac
done
grep -qF 'replay_base_unavailable' "$MV_DOC" || RP6="$RP6 [the doc does not name replay_base_unavailable]"
if [ -z "$RP6" ]; then
  ok "MR6 (AC6) every key of a replay object, top level and per condition (observed_now included), and every status, conclusion and replay reason is listed in the schema doc's blocks"
else
  no "MR6 (AC6) doc/output disagree:$RP6"
fi

# ---- AC7 / AC12 — not merged, unreadable merge facts: one unscorable object, no condition evaluated -----------------------
rp_pre() {  # rp_pre <want replay_reason> <want gh calls> — MV_WHY
  mv_one && [ "$MV_RC" -eq 0 ] || { MV_WHY="$MV_WHY [not one object, rc=$MV_RC]"; return 0; }
  [ "$(mvj '"\(.replay_conclusion)|\(.replay_reason)|\(.conditions | length)|\(.would_merge)"')" = "unscorable|$1|0|false" ] \
    || MV_WHY="$MV_WHY [$(mvj '"\(.replay_conclusion)|\(.replay_reason)|\(.conditions | length)"')]"
  [ "$(grep -c . "$GH_STUB_DIR/gh-argv.log" 2>/dev/null || true)" = "$2" ] || MV_WHY="$MV_WHY [gh calls $(grep -c . "$GH_STUB_DIR/gh-argv.log" 2>/dev/null)]"
  [ -z "$(grep -v 'state,mergedAt,mergeCommit,headRefOid,baseRefName' "$GH_STUB_DIR/gh-argv.log" 2>/dev/null)" ] || MV_WHY="$MV_WHY [a condition read ran]"
  [ ! -s "$GH_STUB_DIR/risk-called.log" ] && [ ! -s "$GH_STUB_DIR/rules-called.log" ] || MV_WHY="$MV_WHY [a sibling ran]"
}
MV_WHY=""
# the third shape, an OPEN state that still names a merge commit, pins the state test on its own (the oid test cannot)
for RP7_S in "OPEN" "CLOSED" "OPEN oid"; do rp_fx "$RP_HLO" "$RP_SLO" "$RP_SLO" ${RP7_S}; rp_run "$RP_GWD" --replay; rp_pre pr_not_merged 1; done
if [ -z "$MV_WHY" ]; then ok "MR7 (AC7) an open PR, a PR closed unmerged and an OPEN state naming a merge commit: one object, unscorable pr_not_merged, conditions [], only the merge-facts read logged, exit 0"
else no "MR7 (AC7) wrong:$MV_WHY"; fi
MV_WHY=""
rp_fx "$RP_HLO" "$RP_SLO" "$RP_SLO"
for m in pr-view-merge-fail pr-view-fail pr-view-rd-fail graphql-fail protection-fail rulesets-fail compare-fail; do touch "$GH_STUB_DIR/$m"; done
rp_run "$RP_GWD" --replay; rp_pre pr_state_unreadable 1
if [ -z "$MV_WHY" ]; then ok "MR12 (AC12) every gh read failing: one object, unscorable pr_state_unreadable, conditions [], exit 0"
else no "MR12 (AC12) wrong:$MV_WHY"; fi

# ---- AC8 — a merge commit not in --root's object store: replay_base_unavailable, nothing fetched -------------------------
rp_ac8() {  # rp_ac8 <gate dir>
  MV_WHY=""
  rp_fx "$RP_HLO" "$RP_ABSENT" "$RP_SLO"; rp_run "$1" --replay
  [ "$(mv_st cond6_risk)|$(mv_rs cond6_risk)|$(mvj '.replay_conclusion')|$(mvj '.replay_base')" = "unreadable|replay_base_unavailable|unscorable|null" ] \
    || MV_WHY="$MV_WHY got=$(mv_st cond6_risk)|$(mv_rs cond6_risk)|$(mvj '.replay_conclusion')|$(mvj '.replay_base')"
  [ -z "$RP_TOUCHED" ] || MV_WHY="$MV_WHY [refs/objects/HEAD/status of a checkout moved]"
  [ -z "$MV_WHY" ]
}
if rp_ac8 "$RP_GWD"; then
  ok "MR8 (AC8) a merge commit absent from --root: cond6_risk unreadable replay_base_unavailable, unscorable; --root's refs, object count, HEAD and status unchanged (no fetch)"
else
  no "MR8 (AC8) wrong:$MV_WHY"
fi

# ---- AC8b — a partial (blobless) clone as --root: a missing blob fails condition 6 closed, nothing is lazily fetched ------
# The src is a scratch bare repo under $WD holding the low-risk squash fixture (sent from $RP_CO by URL, so $RP_CO's refs
# never move), served over file:// with uploadpack.allowFilter. The clone has the head's blobs (its checkout) but not the
# base's old sub/a blob, so condition 6's three-dot diff needs a lazy fetch. Under the replay's GIT_NO_LAZY_FETCH=1 that
# read fails: cond6_risk is not pass, the replay is not would_pass, and --root's object count is unchanged. Mutant (f),
# the export dropped, must fetch (the object count moves) — the proof this case reaches a lazy fetch at all.
rp_ac8b() {  # rp_ac8b <gate dir> — 0 when no object was fetched and condition 6 failed closed; MV_WHY otherwise
  MV_WHY=""
  rp_fx "$RP_HLO" "$RP_SLO" "$RP_SLO"
  RP_ROOT="$RP_PC"; rp_run "$1" --replay; RP_ROOT=""
  [ -z "$RP_TOUCHED" ] || MV_WHY="$MV_WHY [the partial clone's objects, refs, HEAD or status moved (a lazy fetch)]"
  # condition 2 holds (the clone names its base), so condition 6 is the one the missing blob stops
  [ "$(mv_st cond2_base)" = pass ] || MV_WHY="$MV_WHY [cond2_base=$(mv_st cond2_base) $(mv_rs cond2_base)]"
  [ "$(mv_st cond6_risk)|$(mvj '.replay_conclusion')" = "unreadable|unscorable" ] \
    || MV_WHY="$MV_WHY [cond6_risk=$(mv_st cond6_risk) '$(mv_rs cond6_risk)' conclusion=$(mvj '.replay_conclusion')]"
  [ -z "$MV_WHY" ]
}
RP8B=""; RP_SRC="$WD/rp-src.git"; RP_PC="$WD/rp-partial"; rm -rf "$RP_SRC" "$RP_PC"
{ git init -q --bare "$RP_SRC" && git -C "$RP_SRC" config uploadpack.allowFilter true \
  && git -C "$RP_CO" push -q "$RP_SRC" "$RP_SLO:refs/heads/main" "$RP_HLO:refs/heads/pr" \
  && git -C "$RP_SRC" symbolic-ref HEAD refs/heads/main \
  && git clone -q --filter=blob:none "file://$RP_SRC" "$RP_PC" && git -C "$RP_PC" checkout -q --detach "$RP_HLO" \
  && git -C "$RP_PC" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main; } >/dev/null 2>&1 \
  || RP8B="$RP8B [the partial clone was not built]"
if [ -z "$RP8B" ]; then
  [ "$(git -C "$RP_PC" config remote.origin.promisor)" = true ] || RP8B="$RP8B [the clone is not a partial clone]"
  RP8B_BLOB="$(git -C "$RP_CO" rev-parse "$RP_B0:sub/a" 2>/dev/null)"
  GIT_NO_LAZY_FETCH=1 git -C "$RP_PC" cat-file -e "$RP8B_BLOB" 2>/dev/null && RP8B="$RP8B [the base's sub/a blob is present: nothing to fetch]"
  rp_ac8b "$RP_GWD" || RP8B="$RP8B$MV_WHY"
  RPF="$(rp_mut '/^    export GIT_NO_LAZY_FETCH=1$/d' '_mv_replay_facts')"
  if [ -z "$RPF" ] || grep -q '^    export GIT_NO_LAZY_FETCH=1$' "$RPF/automate-helpers.sh"; then RP8B="$RP8B [mutant (f) was not gated]"
  else  # the mutant's fetch is the expected red here, and the partial clone is removed below: keep it out of MR9's tally
    RP8B_ALL="$RP_ALL_UNTOUCHED"
    rp_ac8b "$RPF" && RP8B="$RP8B [(f) the export dropped stayed green: the case never reached a lazy fetch]"
    RP_ALL_UNTOUCHED="$RP8B_ALL"
  fi
  rm -rf "$RPF"
fi
rm -rf "$RP_SRC" "$RP_PC"
if [ -z "$RP8B" ]; then
  ok "MR8b (AC8) a blobless partial clone as --root: condition 6's diff needs a missing blob, so with cond2_base pass cond6_risk is unreadable (fails closed) and the replay unscorable; the clone's object count, refs, HEAD and status unchanged (no lazy fetch); mutant (f), the GIT_NO_LAZY_FETCH export dropped, fetches and turns it red"
else
  no "MR8b (AC8) partial clone wrong:$RP8B"
fi

# ---- AC10 / AC13 — refusals before any read ------------------------------------------------------------------------------
rp_refused() {  # rp_refused <label> — MV_WHY when the last run was not one stderr line, empty stdout, non-zero, no gh call
  [ "$MV_RC" -ne 0 ] && [ -z "$MV_OUT" ] && [ "$(grep -c . <<<"$MV_ERR")" -eq 1 ] && [ ! -s "$GH_STUB_DIR/gh-argv.log" ] \
    || MV_WHY="$MV_WHY [$1: rc=$MV_RC out='${MV_OUT:0:40}' err='${MV_ERR:0:120}' gh=$([ -s "$GH_STUB_DIR/gh-argv.log" ] && echo yes || echo no)]"
}
MV_WHY=""; rp_fx "$RP_HLO" "$RP_SLO" "$RP_SLO"; pass_ctx > "$WD/rp-ctx.json"; mkdir -p "$WD/rp-vrun"
rp_run "$RP_GWD" --replay --ctx "$WD/rp-ctx.json"; rp_refused 'replay ctx'
rp_run "$RP_GWD" --ctx "$WD/rp-ctx.json" --replay; rp_refused 'ctx replay'
rp_run "$RP_GWD" --replay --verify-run "$WD/rp-vrun"; rp_refused 'replay verify-run'
rp_run "$RP_GWD" --verify-run "$WD/rp-vrun" --replay; rp_refused 'verify-run replay'
if [ -z "$MV_WHY" ]; then ok "MR10 (AC10) --replay with --ctx or --verify-run, either order: one stderr line, empty stdout, non-zero exit, no gh call"
else no "MR10 (AC10) wrong:$MV_WHY"; fi
rp_ci() {  # rp_ci <VAR> — merge-verdict --replay with <VAR>=true and the other CI variable unset
  local other=GITHUB_ACTIONS; [ "$1" = CI ] || other=CI
  rm -f "$GH_STUB_DIR/gh-argv.log"
  MV_OUT="$( e_git_env env -u "$other" "$1=true" PATH="$MV_BIN:$BIN:$PATH" MV_REAL_GH="$BIN/gh" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$RP_GWD/automate-helpers.sh" merge-verdict "$PR" --replay --root "$RP_CO" 2>"$WD/mv-stderr.txt" )"; MV_RC=$?
  MV_ERR="$(cat "$WD/mv-stderr.txt" 2>/dev/null)"
}
MV_WHY=""
rp_ci CI; rp_refused CI=true
rp_ci GITHUB_ACTIONS; rp_refused GITHUB_ACTIONS=true
RP_WF="$HERE/../../.github/workflows"
[ -d "$RP_WF" ] || MV_WHY="$MV_WHY [no .github/workflows/ to scan]"
[ -z "$(grep -rl 'merge-verdict' "$RP_WF" 2>/dev/null)" ] || MV_WHY="$MV_WHY [a workflow names merge-verdict: $(grep -rl 'merge-verdict' "$RP_WF" | tr '\n' ' ')]"
if [ -z "$MV_WHY" ]; then ok "MR13 (AC13) --replay under CI=true and under GITHUB_ACTIONS=true: refused (one stderr line, empty stdout, non-zero exit, no gh call); no workflow names merge-verdict"
else no "MR13 (AC13) wrong:$MV_WHY"; fi

# ---- AC11 — same code, same answer: the non-replay verdict on an open variant at the first parent agrees on condition 6 ------
MV_WHY=""
for RP11 in "$RP_HLO $RP_SLO pass" "$RP_HHI $RP_SHI fail"; do
  set -- $RP11
  rp_fx "$1" "$2" "$2"; rp_run "$RP_GWD" --replay; RP11_R="$(mv_st cond6_risk)|$(mv_rs cond6_risk)"
  rp_fx "$1" "$2" "$RP_B0" OPEN; rp_run "$RP_GWD"; RP11_V="$(mv_st cond6_risk)|$(mv_rs cond6_risk)"
  [ "$RP11_R" = "$RP11_V" ] && [ "${RP11_R%%|*}" = "$3" ] || MV_WHY="$MV_WHY [$3 variant: replay '$RP11_R' non-replay '$RP11_V']"
done
set --
if [ -z "$MV_WHY" ]; then ok "MR11 (AC11) the low- and high-risk squash heads: the non-replay merge-verdict on the open variant (origin/main at the first parent) gives cond6_risk the replay's status and reason (pass; fail with the identical reason)"
else no "MR11 (AC11) wrong:$MV_WHY"; fi

# ---- AC9 — no case moved a checkout ---------------------------------------------------------------------------------------
if [ -z "$RP_ALL_UNTOUCHED" ]; then ok "MR9 (AC9) every case above: HEAD, refs and git status of the directory the leg runs from, of E_ROOT and of --root identical before and after"
else no "MR9 (AC9) a case moved a checkout (HEAD, refs, status or object count)"; fi

# ---- AC14 — gated mutants, each turning its own check red -----------------------------------------------------------------
RP14=""
RPA="$(rp_mut 's/^    (\$conditions | map(select(\.replay_class == "sha_fixed"))) as \$fx$/    ($conditions | map(.status = (.observed_now.status \/\/ .status))) as $fx # MR14-MUT-A/' 'MR14-MUT-A')"
RPB="$(rp_mut 's/ _gec_cond6_risk "\$_ge_rbase"$/ _gec_cond6_risk # MR14-MUT-B/' 'MR14-MUT-B')"
RPC="$(rp_mut '/^cond7_rules live_state machine_local_rules_stamp$/d' '^cond6_risk sha_fixed -$')"
RPD="$(rp_mut 's/^    _mv_emit_replay$/    _mv_emit_replay; _ge_locked_merge "$url" "$owner" "$repo" "$live_base" "$live_head" # MR14-MUT-D/' 'MR14-MUT-D')"
RPE="$(rp_mut 's/^       elif any(\$fx\[\]; \.status != "pass" and \.status != "not_applicable") then \["unscorable", "sha_fixed_not_judged"\]$/       elif any($fx[]; .status != "pass" and .status != "not_applicable" and .status != "unreadable") then ["unscorable", "sha_fixed_not_judged"] # MR14-MUT-E/' 'MR14-MUT-E')"
if [ -z "$RPA" ] || [ -z "$RPB" ] || [ -z "$RPC" ] || [ -z "$RPD" ] || [ -z "$RPE" ]; then
  RP14=" [a mutant was not gated: a='$RPA' b='$RPB' c='$RPC' d='$RPD' e='$RPE']"
else
  grep -q '^cond7_rules ' "$RPC/automate-helpers.sh" && RP14="$RP14 [(c) the cond7_rules line is still there]"
  rp_ac4 "$RPA" && RP14="$RP14 [(a) today's read scored stayed green]"
  rp_ac3 "$RPB" && RP14="$RP14 [(b) condition 6 on origin/<base> stayed green]"
  rp_ac5 "$RPC" && RP14="$RP14 [(c) an id missing from the class table stayed green]"
  rp_ac1 "$RPD" && RP14="$RP14 [(d) the replay path reaching the merge call stayed green]"
  rp_ac8 "$RPE" && RP14="$RP14 [(e) unreadable on a sha_fixed condition passing stayed green]"
  rp_ac1 "$RP_GWD" && rp_ac3 "$RP_GWD" && rp_ac8 "$RP_GWD" || RP14="$RP14 [positive control: the un-mutated gate copy is red:$MV_WHY]"
fi
rm -rf "$RPA" "$RPB" "$RPC" "$RPD" "$RPE"
if [ -z "$RP14" ]; then
  ok "MR14 (AC14) gated mutants — (a) today's read scored, (b) condition 6 on origin/<base>, (c) an id missing from the class table, (d) the replay path reaching the merge, (e) a sha_fixed unreadable read as passing — each turn their check red; the un-mutated copy stays green"
else
  no "MR14 (AC14) mutants wrong:$RP14"
fi

# restore the harness for the parts that follow: E_ROOT untouched, the stub at its passing baseline, no merge-facts file
E_PR_HEAD="$E_HEAD"; reset_live
rm -rf "$RP_GWD" "$RP_CO" "$WD/rp-vrun" "$WD/rp-ctx.json" "$WD/rp4-err.txt"
[ "$(git -C "$E_ROOT" rev-parse HEAD)|$(git -C "$E_ROOT" rev-parse refs/remotes/origin/main)|$(git -C "$E_ROOT" status --porcelain -uall)" = "$E_HEAD|$E_HEAD|" ] \
  && ok "MR15 the harness is restored: E_ROOT at E_HEAD, origin/main unmoved, clean" \
  || no "MR15 the harness was not restored (E_ROOT moved)"
