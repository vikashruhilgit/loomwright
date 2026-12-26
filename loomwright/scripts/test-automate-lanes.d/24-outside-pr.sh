declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/24-outside-pr.sh — sourced by test-automate-lanes.sh (its own parent run, lanes and gh
# stand-in; needs only 00-shared's helpers).
#
# OP — a lane whose PR was opened outside its own driver closes out once the owner merges it. Run
# automate-2026-12-17-202218 L31 (2026-12-24): the driver stopped at an adjudication, a later session built the
# item in the lane and opened PR #1313 itself, so the run file kept `pr: null | branch: null`; the owner clicked
# "Update branch" and merged, and the lane read `stalled` for good, holding every item that waits on it. The
# fixture is that shape: the lane clone on the item's feature branch, its commits pushed, the merged head one
# merge commit past the lane's tip and present only on the remote (its refs/pull/<n>/head), never in the clone.
echo "-- OP. a PR opened outside the lane's driver (the L31 shape)"
mkdir -p "$T/op/remote"; OPP="https://github.com/o/r/pull"; export T_OPGH="$T/op/gh.calls"; : > "$T_OPGH"
# gh stand-in. OP_PRS: `<pr>=<head branch>@<merged head>@<createdAt>@<state>` words; `pr list --head <b>` lists the
# PRs of exactly that branch, `pr view <pr>` answers from its word; anything else fails.
cat > "$T/op/gh" <<'GHEOF'
#!/usr/bin/env bash
echo "gh $*" >> "$T_OPGH"
f() { printf '%s' "$1" | cut -d@ -f"$2"; }
case "$1 $2" in
  "auth status") exit 0 ;;
  "pr list") [ "$3" = --head ] || { echo '[]'; exit 0; }
    out=""; for w in ${OP_PRS:-}; do v="${w#*=}"
      [ "$(f "$v" 1)" = "$4" ] && out="$out${out:+,}{\"url\":\"${w%%=*}\",\"createdAt\":\"$(f "$v" 3)\"}"; done
    printf '[%s]\n' "$out"; exit 0 ;;
  "pr view") for w in ${OP_PRS:-}; do [ "${w%%=*}" = "$3" ] || continue; v="${w#*=}"; st="$(f "$v" 4)"
      ma=null; [ "$st" = MERGED ] && ma='"2026-12-25T03:54:01Z"'
      printf '{"state":"%s","mergedAt":%s,"headRefName":"%s","headRefOid":"%s"}\n' "$st" "$ma" "$(f "$v" 1)" "$(f "$v" 2)"; exit 0; done ;;
  "api "*/compare/*) [ -n "${OP_CMP:-}" ] && { printf '%s\n' "$OP_CMP"; exit 0; } ;;
esac
exit 1
GHEOF
printf '#!/usr/bin/env bash\n[ "$1 $3" = "get cleanup" ] && echo auto\nexit 0\n' > "$T/op/profile.sh"   # L31's repo profile: cleanup auto
chmod +x "$T/op/gh" "$T/op/profile.sh"
OPAR=automate-2026-12-17-202219; OPRF="$P/.supervisor/automate/$OPAR.md"; OPLR="$T/work/primary-lanes/$OPAR"
OPI1="$(tal_item 1)"; OPI2="$(tal_item 2)"
printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- parallel: 2\n\n## Queue\n- [ ] %s\n- [ ] %s\n\n## Current\n- item: null | status: null\n\n## Progress\n' \
  "$OPAR" "$OPI1" "$OPI2" > "$OPRF"
op() { REMOTE11="$T/op/remote" LOOMWRIGHT_LANES_META_SYNC="$T/meta-f11.sh" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" \
  LOOMWRIGHT_LANES_TRAIL="$T/ab-spy.sh" LOOMWRIGHT_LANES_PROFILE="$T/op/profile.sh" LOOMWRIGHT_LANES_LIVE_PR_TTL_S=0 \
  LOOMWRIGHT_GH_BIN="$T/op/gh" bash "${OPS:-$S}" "$@" 2>&1; }
# op_lane <n> <item> — a stalled lane as L31 stood: a `running` run file naming neither PR nor branch, the clone on
# feature/op<n> with two commits, both pushed. Sets OPD, OPT (its tip).
op_lane() {
  ae_lane "$OPRF" "$OPLR" "$1" ".supervisor/requirements/t/op$1.md" "$OPP/60$1" escalated "$2"; OPD="$ABL"
  printf '# Automate Run: %s\n\n## Status: running\n\n## Source\n- backlog: lane\n\n## Run Config\n- limit: 1\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: running | pr: null | branch: null\n- pause_reason: null\n\n## Progress\n- 2026-12-24T09:33:46Z picked %s\n- 2026-12-24T10:39:01Z ran /autonomous — no PR: adjudication_required_non_interactive\n- 2026-12-24T10:41:30Z picked %s\n' \
    "$OPAR-L$1" ".supervisor/requirements/t/op$1.md" ".supervisor/requirements/t/op$1.md" ".supervisor/requirements/t/op$1.md" ".supervisor/requirements/t/op$1.md" > "$ABRF"
  git -C "$OPD" checkout -q -b "feature/op$1"
  git -C "$OPD" commit -q --allow-empty -m "op$1 a"; git -C "$OPD" commit -q --allow-empty -m "op$1 b"
  git -C "$OPD" push -q -u origin "feature/op$1" 2>/dev/null; OPT="$(git -C "$OPD" rev-parse HEAD)"
}
# op_update_branch <n> <pr number> — GitHub's "Update branch" on the pushed feature/op<n>: a merge commit of a newer
# main, made in another clone and kept only at the remote's refs/pull/<number>/head. Prints the merged head.
op_update_branch() {
  local c="$T/op/other$1" o; o="$(git -C "$OPLR/L$1" remote get-url origin)"
  git clone -q "$o" "$c" 2>/dev/null; git -C "$c" checkout -q -b newer origin/main; git -C "$c" commit -q --allow-empty -m "newer main"
  git -C "$c" checkout -q -b up "origin/feature/op$1"; git -C "$c" merge -q --no-ff -m "Merge branch 'main'" newer
  git -C "$c" push -q origin "HEAD:refs/pull/$2/head" 2>/dev/null; git -C "$c" rev-parse HEAD
}
op_read() { op lane-status "$OPRF" --json 2>/dev/null | jq -r --arg l "$1" '.lanes[] | select(.lane == $l) | "\(.state)|\(.pr_state)|\(.hand_merged)"'; }
op_line() { printf '%s\n' "$1" | grep -- " — $2 " | grep -E "^fleet-closeout: (human|waiting|hand-merged) " | head -1; }
OPOK="2026-12-24T12:31:01Z"
op_lane 1 "$OPI1"; OPD1="$OPD"; OPT1="$OPT"; OPH1="$(op_update_branch 1 601)"
op_lane 2 "$OPI2"; OPD2="$OPD"; OPH2="$(op_update_branch 2 602)"
git -C "$OPD2" commit -q --allow-empty -m "op2 never pushed"; OPC2="$(git -C "$OPD2" rev-parse HEAD)"
check "OP0 the fixture is L31's: no PR or branch in the run file, the merged head past the tip and not in the clone" \
  "$(grep -c 'status: running | pr: null | branch: null$' "$OPD1/.supervisor/automate/$OPAR-L1.md" | tr -d ' '):$(git -C "$OPD1" cat-file -e "$OPH1^{commit}" 2>/dev/null && echo held || echo absent):$(git -C "$T/op/other1" rev-parse "$OPH1^1")" \
  "1:absent:$OPT1"

# ---- never a guess: each shape keeps today's `stalled` ----
export OP_PRS="$OPP/601=feature/op1@$OPH1@2026-12-24T10:41:29Z@MERGED"
check "OP1 a merged PR opened before the last pick is not the lane's: stalled" "$(op_read L1)" "stalled|null|null"
export OP_PRS="$OPP/601=feature/other@$OPH1@$OPOK@MERGED"
check "OP2 a merged PR of another branch is not the lane's: stalled" "$(op_read L1)" "stalled|null|null"
export OP_PRS="$OPP/601=feature/op1@$OPH1@$OPOK@OPEN"
check "OP3 the branch's PR still open: stalled" "$(op_read L1)" "stalled|null|null"
export OP_PRS="$OPP/601=main@$OPH1@$OPOK@MERGED $OPP/602=HEAD@$OPH1@$OPOK@MERGED"; rm -f "$OPLR/L1.live-pr"
git -C "$OPD1" checkout -q main; : > "$T_OPGH"
check "OP4 the clone on main: stalled, main's PRs never asked for" "$(op_read L1):$(grep -c -- '--head main ' "$T_OPGH" | tr -d ' ')" "stalled|null|null:0"
git -C "$OPD1" checkout -q --detach "$OPT1"
check "OP5 a detached HEAD names no branch: stalled" "$(op_read L1)" "stalled|null|null"
git -C "$OPD1" checkout -q feature/op1
OPBASE="$T/op/base-is-op1.sh"; printf '#!/usr/bin/env bash\necho feature/op1\n' > "$OPBASE"; chmod +x "$OPBASE"
export OP_PRS="$OPP/601=feature/op1@$OPH1@$OPOK@MERGED"; rm -f "$OPLR/L1.live-pr"
check "OP6 the clone on the project's own base branch: stalled" "$(LOOMWRIGHT_LANES_RESOLVE_BASE="$OPBASE" op_read L1)" "stalled|null|null"

# ---- the L31 case: found, verified against the fetched merged head, closed out ----
export OP_PRS="$OPP/601=feature/op1@$OPH1@$OPOK@MERGED $OPP/602=feature/op2@$OPH2@$OPOK@MERGED"
check "OP7 the owner merged the PR of the lane's checked-out branch: merged, hand_merged closing" "$(op_read L1)" "merged|merged|closing"
check "OP7b … lane-status fetches nothing into the clone" "$(git -C "$OPD1" cat-file -e "$OPH1^{commit}" 2>/dev/null && echo held || echo absent)" absent
# mutation controls: without the checked-out-branch lookup the lane stays stalled; without the containment check it is held
OPM="$MUT/op"; mkdir -p "$OPM"
sed 's/|| br="\$(_lanes_checked_out_branch "\$1")"/|| br=""/' "$SB" > "$OPM/nobranch.sh"
sed 's/^  merged_head_judge "\$path" .*$/  MH_STATE=unknown/' "$SB" > "$OPM/nocheck.sh"
for m in nobranch nocheck; do
  if [ -s "$OPM/$m.sh" ] && ! cmp -s "$SB" "$OPM/$m.sh" && bash -n "$OPM/$m.sh"; then ok "OP8 mutant $m valid (non-empty, differs, bash -n)"; else bad "OP8 mutant $m invalid"; fi
done
check "OP8b mutation (no checked-out-branch lookup) leaves the lane stalled" "$(OPS="$OPM/nobranch.sh" op_read L1)" "stalled|null|null"
check "OP8c mutation (no containment check) refuses the close-out: the merged head cannot be read" \
  "$(OPS="$OPM/nocheck.sh" op lane-convert-ready "$OPD1" --hand-merged | tail -n1 | grep -c 'which could not be compared with the lane branch' | tr -d ' '):$(grep -c 'pr: null' "$OPD1/.supervisor/automate/$OPAR-L1.md" | tr -d ' ')" "1:1"

out="$(op fleet-closeout "$OPRF")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "OP9 fleet-closeout: exit 0, the lane is closed out by itself" "$rc:$(op_line "$out" L1)" \
  "0:fleet-closeout: hand-merged — L1 was stalled; the owner merged $OPP/601 outside the run — closing it out"
has "OP9b … its item is checked off" "$out" "fleet-closeout: check-off — L1 $OPI1"
check "OP9c … the parent names the PR" "$(grep -cxF -- "- fleet closeout: L1 $OPI1 done (PR $OPP/601)" "$OPRF" | tr -d ' ')" 1
check "OP9d … the lane is removed, no hold and no leftover asked of the owner" \
  "$([ -d "$OPD1" ] && echo kept || echo removed):$([ -f "$OPLR/L1.handmerge-hold" ] && echo held || echo none):$(printf '%s\n' "$out" | grep -c 'human — L1' | tr -d ' ')" "removed:none:0"
# ---- a commit really left out still holds, and is now counted against the fetched head ----
check "OP10 L2's merged head leaves one commit out: the AUT-MERGED hold names it" "$(op_line "$out" L2)" \
  "fleet-closeout: human — L2 AUT-MERGED: $OPP/602 merged at ${OPH2:0:12} leaves out 1 commit(s) of feature/op2 (${OPC2:0:7}) — ask the owner: lane-handmerge-decide $OPD2 close|keep"
check "OP10b … L2 kept, its item still open, its run file untouched" \
  "$([ -d "$OPD2" ] && echo kept):$(grep -cxF -- "- [ ] $OPI2" "$OPRF" | tr -d ' '):$(grep -c 'pr: null | branch: null$' "$OPD2/.supervisor/automate/$OPAR-L2.md" | tr -d ' ')" "kept:1:1"
# ---- OP12 a READY lane closed out while the merged head could not be read (the L34 shape): the wave waits on its marker;
# once the head can be fetched, the next fleet-closeout clears the marker by itself and removes the lane ----
OPI3="$(tal_item 3)"; sed "s|^- \[ \] $OPI2\$|&\\
- [ ] $OPI3|" "$OPRF" > "$T/op/rf3" && cat "$T/op/rf3" > "$OPRF"
ae_lane "$OPRF" "$OPLR" 3 ".supervisor/requirements/t/op3.md" "$OPP/603" awaiting_merge "$OPI3"; OPD3="$ABL"
git -C "$OPD3" checkout -q -b feature/op3; git -C "$OPD3" commit -q --allow-empty -m "op3 a"; git -C "$OPD3" push -q origin feature/op3 2>/dev/null
OPH3="$(op_update_branch 3 603)"; OPR3="$(git -C "$OPD3" remote get-url origin)"
git -C "$OPR3" update-ref -d refs/pull/603/head   # GitHub not answering: the PR's ref cannot be fetched
export OP_PRS="$OP_PRS $OPP/603=feature/op3@$OPH3@$OPOK@MERGED"; OPMK="$OPD3/.supervisor/automate/$OPAR-L3.closeout-leftover"
out="$(op fleet-closeout "$OPRF")"
check "OP12 the merged head cannot be read ⇒ the branch and lane kept, the marker set, the owner told" \
  "$([ -f "$OPMK" ] && echo set):$(git -C "$OPD3" rev-parse -q --verify refs/heads/feature/op3 >/dev/null && echo kept):$(printf '%s\n' "$out" | grep -c '^fleet-closeout: human — L3 closeout leftover: branch feature/op3' | tr -d ' ')" "set:kept:1"
git -C "$T/op/other3" push -q origin "$OPH3:refs/pull/603/head" 2>/dev/null
out="$(op fleet-closeout "$OPRF")"; printf '%s\n' "$out" | sed 's/^/       | /'
check "OP12b … readable again ⇒ no question: the marker gone, the item checked off, the lane removed" \
  "$([ -d "$OPD3" ] && echo kept || echo removed):$(grep -cxF -- "- [x] $OPI3" "$OPRF" | tr -d ' '):$(printf '%s\n' "$out" | grep -c 'human — L3' | tr -d ' ')" "removed:1:0"
# ---- OP13 a hand-merged lane whose merged head no fetch can bring in: GitHub's compare alone proves it, and it closes out ----
OPI4="$(tal_item 4)"; sed "s|^- \[x\] $OPI3\$|&\\
- [ ] $OPI4|" "$OPRF" > "$T/op/rf4" && cat "$T/op/rf4" > "$OPRF"
op_lane 4 "$OPI4"; OPD4="$OPD"; OPH4="$(op_update_branch 4 604)"; git -C "$(git -C "$OPD4" remote get-url origin)" update-ref -d refs/pull/604/head
export OP_PRS="$OP_PRS $OPP/604=feature/op4@$OPH4@$OPOK@MERGED"
export OP_CMP="{\"ahead_by\":0,\"base_commit\":{\"sha\":\"$OPH4\"},\"merge_base_commit\":{\"sha\":\"$OPT\"}}"
out="$(op fleet-closeout "$OPRF")"; printf '%s\n' "$out" | sed 's/^/       | /'
check "OP13 proven by GitHub's compare alone: hand-merged, checked off, removed, no question" \
  "$([ -d "$OPD4" ] && echo kept || echo removed):$(grep -cxF -- "- [x] $OPI4" "$OPRF" | tr -d ' '):$(printf '%s\n' "$out" | grep -c 'human — L4' | tr -d ' ')" "removed:1:0"
unset OP_CMP
check "OP11 the gh calls were reads only" "$(grep -vcE '^gh (pr (view|list)|auth status|api repos/)' "$T_OPGH" | tr -d ' ')" 0
unset OP_PRS T_OPGH
