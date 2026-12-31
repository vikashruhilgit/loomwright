declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# ---- AF: fleet-closeout — the stepwise, idempotent wave close (A2) -----------------------------------
# Two lanes; the owner merges L1's PR, then L2's. Real helpers / closeout / finalize / run-lock; gh is a
# stub keyed per PR (AF_MERGED / AF_CLOSED / AF_NOHEAD) that also answers the `ci` check-runs read.
cat > "$T/af-gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$T_AFGH"
case "$1" in
  auth) exit 0 ;;
  pr) if [ "$2" = list ] && [ "$3" = --head ]; then   # lane-status's adoptable-PR read (AF_ADOPT="<branch>=<pr>")
        if [ -n "${AF_ADOPT:-}" ] && [ "$4" = "${AF_ADOPT%%=*}" ]; then printf '[{"url":"%s","createdAt":"2026-12-01T00:00:01Z"}]\n' "${AF_ADOPT#*=}"; else echo '[]'; fi
        exit 0
      fi
      if [ "$2" = list ]; then   # the dry sweep's read: `pr list --state all --head <B> --json …`
        if [ -n "${AF_SWEPT_OID:-}" ] && [ "$6" = feature/af-swept ]; then
          printf '[{"number":7,"state":"MERGED","headRefOid":"%s","mergedAt":"2026-10-10T00:00:00Z"}]\n' "$AF_SWEPT_OID"
        else echo '[]'; fi
        exit 0
      fi
      [ "$2" = view ] || exit 1
      # AF_HEADFAIL="<pr> …": the merged-head read (`pr view <pr> --json headRefName,headRefOid`) fails (HO2)
      case " ${AF_HEADFAIL:-} " in *" $3 "*) [ "${5:-}" = headRefName,headRefOid ] && exit 1 ;; esac
      st=OPEN; case " ${AF_MERGED:-} " in *" $3 "*) st=MERGED ;; esac; case " ${AF_CLOSED:-} " in *" $3 "*) st=CLOSED ;; esac
      ma=null; [ "$st" = MERGED ] && ma='"2026-10-10T00:00:00Z"'
      n="${3##*/}"; oid="$(printf '%040d' "$n")"; case " ${AF_NOHEAD:-} " in *" $3 "*) oid="" ;; esac
      ref="feature/af$n"   # AF_HEADS="<pr>=<ref>@<oid> …": a real head branch + merged head (the hand-merged HM cases)
      for h in ${AF_HEADS:-}; do case "$h" in "$3="*) v="${h#*=}"; ref="${v%@*}"; oid="${v#*@}" ;; esac; done
      printf '{"state":"%s","mergedAt":%s,"headRefName":"%s","headRefOid":"%s"}\n' "$st" "$ma" "$ref" "$oid" ;;
  api) case "$2" in
         */check-runs*) printf '{"check_runs":[{"name":"ci","conclusion":"%s","started_at":"2026-10-10T00:00:00Z"}]}\n' "${AF_CI:-success}" ;;
         *) exit 1 ;;
       esac ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$T/af-gh"; export T_AFGH="$T/af-gh.calls"; mkdir -p "$T/remote-af"
af() { REMOTE11="$T/remote-af" LOOMWRIGHT_LANES_META_SYNC="$T/meta-f11.sh" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" \
  LOOMWRIGHT_LANES_TRAIL="$T/ab-spy.sh" LOOMWRIGHT_GH_BIN="$T/af-gh" bash "$S" "$@" 2>&1; }
PARENT10=automate-2026-10-10-120000; RF10="$P/.supervisor/automate/$PARENT10.md"; LR10="$T/work/primary-lanes/$PARENT10"
printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- parallel: 2\n\n## Queue\n- [ ] reqs/a.md\n- [ ] reqs/b.md\n\n## Current\n- item: null | status: null\n- wave: 1 | items: reqs/a.md, reqs/b.md\n\n## Progress\n' "$PARENT10" > "$RF10"
af lane-status "$RF10" --leaks --snapshot >/dev/null
bash "$HERE/run-lock.sh" acquire --owner "automate-lanes:$PARENT10" --root "$P" >/dev/null 2>&1
PR101="https://github.com/o/r/pull/101"; PR102="https://github.com/o/r/pull/102"
ae_lane "$RF10" "$LR10" 1 ".supervisor/requirements/t/af1.md" "$PR101" awaiting_merge; L101="$ABL"; RF101="$ABRF"
ae_lane "$RF10" "$LR10" 2 ".supervisor/requirements/t/af2.md" "$PR102" awaiting_merge reqs/b.md; L102="$ABL"
# a new commit on origin/main, so the primary sync has something to pull
git clone -q "$ORIGIN" "$T/af-other" 2>/dev/null; echo c > "$T/af-other/c.txt"; git -C "$T/af-other" add c.txt
git -C "$T/af-other" commit -qm c; git -C "$T/af-other" push -q origin main 2>/dev/null
out="$(AF_MERGED="$PR101" af fleet-closeout "$RF10")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "AF1 first call (L1 merged, L2 open): exit 0" "$rc" 0
check "AF1b … step 1 pulled the metadata branch first" "$(printf '%s\n' "$out" | head -1)" "fleet-closeout: pull — pulled test-meta"
has "AF1c … L1 backstop: lane-convert-ready closed it out and finalized it" "$out" "fleet-closeout: backstop — L1 lane-convert-ready (exit 0) — lane-convert-ready: finalize — finalize-empty: finalized"
has "AF1d … L2 waits for its merge" "$out" "fleet-closeout: waiting — L2 awaiting_merge"
has "AF1e … L1 checked off in the parent Queue" "$out" "fleet-closeout: check-off — L1 reqs/a.md"
check "AF1f parent Queue: reqs/a.md checked, reqs/b.md not" "$(grep -c '^- \[x\] reqs/a.md$' "$RF10" | tr -d ' '):$(grep -c '^- \[ \] reqs/b.md$' "$RF10" | tr -d ' ')" "1:1"
check "AF1g one parent Progress line for it, naming the PR" "$(grep -cxF -- "- fleet closeout: L1 reqs/a.md done (PR $PR101)" "$RF10" | tr -d ' ')" 1
check "AF1g2 … and one closeout record with the version of the text it built (what another run needs to skip the item)" \
  "$(grep -c -- "Z closeout record: reqs/a.md — PR 101 — requirement version $(bash "$HERE/automate-helpers.sh" requirement-version "$P/reqs/a.md")\$" "$RF10" | tr -d ' ')" 1
has "AF1h step 4 pulled the primary onto origin/main" "$out" "fleet-closeout: sync — pulled main"
check "AF1i … the primary now has the new commit" "$(git -C "$P" rev-parse HEAD)" "$(git -C "$T/af-other" rev-parse HEAD)"
has "AF1j step 5 removed L1" "$out" "fleet-closeout: remove — L1 removed"
check "AF1k … L1 gone, L2 still there" "$([ -d "$L101" ] && echo kept || echo removed):$([ -d "$L102" ] && echo kept || echo removed)" "removed:kept"
check "AF1l step 6 waits on L2 (last line), lock still held" \
  "$(printf '%s\n' "$out" | tail -n1):$(bash "$HERE/run-lock.sh" status --root "$P" | cut -c1-6)" \
  "fleet-closeout: waiting — lane(s) not removed yet: L2 (re-run fleet-closeout on the next --resume):LOCKED"
hasnt "AF1m … no wave-end step ran" "$out" "lanes-dir"
SRF10="$(cksum < "$RF10")"
out="$(AF_MERGED="$PR101" af fleet-closeout "$RF10")"; rc=$?
check "AF2 a re-run with nothing new is idempotent (exit 0, parent run file byte-unchanged)" "$rc:$(cksum < "$RF10")" "0:$SRF10"
has "AF2b … it reads L1 removed" "$out" "fleet-closeout: lane — L1 removed"
has "AF2c … and the primary already synced" "$out" "fleet-closeout: sync — skipped — already synced (main at origin/main)"
# AF2d a closed-out lane whose removal is refused waits (never --stop, never an in-session wait)
echo junk > "$L102/junk.txt"
out="$(AF_MERGED="$PR101 $PR102" af fleet-closeout "$RF10")"; rc=$?
check "AF2d the owner merged L2 but its lane is dirty: closed out + checked off, removal waits (exit 0)" \
  "$rc:$(printf '%s\n' "$out" | grep -cxF 'fleet-closeout: waiting — L2 dirty working tree' | tr -d ' '):$([ -d "$L102" ] && echo kept)" "0:1:kept"
check "AF2e … and the wave end waits on it" "$(printf '%s\n' "$out" | tail -n1)" \
  "fleet-closeout: waiting — lane(s) not removed yet: L2 (re-run fleet-closeout on the next --resume)"
rm -f "$L102/junk.txt"
# a local branch in the primary whose newest PR merged at its tip — the dry sweep's would-remove candidate
git -C "$P" branch feature/af-swept 2>/dev/null; AFSW_OID="$(git -C "$P" rev-parse feature/af-swept)"
# lane-status's live-PR cache (phase.sh _lanes_live_pr) survives lane-remove beside the stream logs: kept, no leak (AF3f)
printf 'feature/x\t2001-01-01T00:00:00Z\t1\t\t\n' > "$LR10/L2.live-pr"
out="$(AF_SWEPT_OID="$AFSW_OID" AF_MERGED="$PR101 $PR102" AF_CI=failure af fleet-closeout "$RF10")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "AF3 the next call removes it: exit 0" "$rc" 0
has "AF3b … L2 closed out, checked off and removed" "$out" "fleet-closeout: remove — L2 removed"
check "AF3c parent Queue fully checked off" "$(grep -c '^- \[ \] ' "$RF10" | tr -d ' ')" 0
has "AF3d the lanes dir is kept, naming its contents (salvage + logs kept by design)" "$out" "fleet-closeout: lanes-dir — kept $LR10 — contents: "
has "AF3e … salvage among them" "$(printf '%s\n' "$out" | grep 'lanes-dir — kept')" "salvage"
has "AF3f leaks vs the wave-start snapshot: none" "$out" "fleet-closeout: leaks — leaks: none (vs snapshot <primary>/.supervisor/automate/$PARENT10.leaks-snapshot)"
check "AF3g … its first line is in the parent Progress, with no absolute path" \
  "$(grep -c '^- fleet closeout leaks: leaks: none' "$RF10" | tr -d ' '):$(grep -c "$P" "$RF10" | tr -d ' ')" "1:0"
has "AF3h the wave end runs a DRY sweep of the primary: its summary line is printed" "$out" "fleet-closeout: sweep — sweep: summary — dry run: 1 would-remove, "
check "AF3h2 … appended once to the parent Progress, and the dry run removed nothing" \
  "$(grep -c '^- fleet closeout sweep (dry run): sweep: summary — dry run: 1 would-remove, ' "$RF10" | tr -d ' '):$(git -C "$P" rev-parse -q --verify refs/heads/feature/af-swept)" "1:$AFSW_OID"
MSHA="$(git -C "$P" rev-parse origin/main)"
has "AF3i main health: a red ci check on origin/main HEAD pauses the wave (printed)" "$out" "fleet-closeout: wave_paused: main_red after $MSHA"
check "AF3j … and appended once to the parent Progress (no revert, no block)" "$(grep -cxF -- "- wave_paused: main_red after $MSHA" "$RF10" | tr -d ' ')" 1
check "AF3k the Queue is empty ⇒ the wave lock is released (last line)" \
  "$(printf '%s\n' "$out" | tail -n1):$(bash "$HERE/run-lock.sh" status --root "$P")" "fleet-closeout: wave closed — lock released:UNLOCKED"
check "AF3l the gh calls were reads only (pr view / the sweep's pr list / the check-runs api)" "$(grep -vE '^gh (pr view|pr list --state all --head [^ ]+ --json number,state,headRefOid,mergedAt$|api repos/\{owner\}/\{repo\}/commits/[0-9a-f]+/check-runs\?check_name=ci|auth status)' "$T_AFGH" | wc -l | tr -d ' ')" 0
# AF3m-r the Queue emptied ⇒ the PARENT is finalized as §6 "Termination" ends a sequential run (W3 left
# it `## Status: running` with its wave line, and the coordinator hand-wrote done + its trail)
check "AF3m the parent run file reads ## Status: done (no running left)" \
  "$(grep -c '^## Status: done$' "$RF10" | tr -d ' '):$(grep -c '^## Status: running' "$RF10" | tr -d ' ')" "1:0"
check "AF3n … ## Current carries pause_reason: null and no wave line" \
  "$(awk '/^## Current/ { c = 1; next } /^## / { c = 0 } c' "$RF10" | grep -cxF -- '- pause_reason: null' | tr -d ' '):$(grep -c '^- wave:' "$RF10" | tr -d ' ')" "1:0"
check "AF3o … ONE finalize Progress line" "$(grep -cE '^- [0-9TZ:-]+ wave closed — Queue empty, run finalized$' "$RF10" | tr -d ' ')" 1
check "AF3p … trail-pr --reason done ran ONCE on the parent (through the trail seam), its line printed and appended" \
  "$(grep -cxF -- "trail-pr $RF10 --reason done" "$T_ABSPY" | tr -d ' '):$(printf '%s\n' "$out" | grep -cxF 'fleet-closeout: finalize — trail-pr: meta-pushed test-meta' | tr -d ' '):$(grep -cE '^- [0-9TZ:-]+ trail-pr: meta-pushed test-meta$' "$RF10" | tr -d ' ')" "1:1:1"
check "AF3q … the finalize ran BEFORE the release (under the wave lock), and branch mode on ⇒ no trail-unstage" \
  "$(printf '%s\n' "$out" | tail -n3 | head -1):$(grep -c "^trail-unstage $RF10" "$T_ABSPY" | tr -d ' ')" \
  "fleet-closeout: finalize — finalized (## Status: done, pause_reason: null, wave line cleared):0"
check "AF3r … the pushed parent run file carries ## Status: done (the trail ran after the write)" \
  "$(grep -c '^## Status: done$' "$T/remote-af/.supervisor/automate/$PARENT10.md" 2>/dev/null | tr -d ' ')" 1
SRF10="$(cksum < "$RF10")"
out="$(AF_MERGED="$PR101 $PR102" AF_CI=failure af fleet-closeout "$RF10")"; rc=$?
check "AF4 a re-run after the close: exit 0, the parent run file byte-unchanged (no duplicate lines)" "$rc:$(cksum < "$RF10")" "0:$SRF10"
check "AF4b … still ends wave closed (release is idempotent)" "$(printf '%s\n' "$out" | tail -n1)" "fleet-closeout: wave closed — lock released"
check "AF4d … the finalize is skipped (already done) and no second trail-pr runs" \
  "$(printf '%s\n' "$out" | grep -cxF 'fleet-closeout: finalize — skipped (already done)' | tr -d ' '):$(grep -cxF -- "trail-pr $RF10 --reason done" "$T_ABSPY" | tr -d ' ')" "1:1"
SRF10="$(cksum < "$RF10")"
out="$(LOOMWRIGHT_LANES_SWEEP="$T/no-such-sweep.sh" AF_MERGED="$PR101 $PR102" af fleet-closeout "$RF10")"; rc=$?
check "AF4f a failed sweep is reported, never an exit change, and its line is not appended twice" \
  "$rc:$(printf '%s\n' "$out" | grep -cxF 'fleet-closeout: sweep — sweep: summary — skipped: no summary line (sweep failed or printed nothing)' | tr -d ' '):$(cksum < "$RF10")" "0:1:$SRF10"
# AF4c the next wave's item is still unchecked ⇒ the lock is kept (the next wave runs under it)
printf '%s\n' "- [ ] reqs/next.md" > "$T/af.q"; awk -v f="$T/af.q" '{ print } /^## Queue$/ { while ((getline l < f) > 0) print l }' "$RF10" > "$T/af.rf" && mv "$T/af.rf" "$RF10"
bash "$HERE/run-lock.sh" acquire --owner "automate-lanes:$PARENT10" --root "$P" >/dev/null 2>&1
out="$(AF_MERGED="$PR101 $PR102" af fleet-closeout "$RF10")"
check "AF4c a Queue item left for the next wave keeps the wave lock" \
  "$(printf '%s\n' "$out" | tail -n1):$(bash "$HERE/run-lock.sh" status --root "$P" | cut -c1-6)" \
  "fleet-closeout: lock kept — 1 Queue item(s) remain unchecked (the next wave runs under it):LOCKED"
hasnt "AF4e … and no finalize runs while a Queue item remains" "$out" "finalize"
bash "$HERE/run-lock.sh" release --owner "automate-lanes:$PARENT10" --root "$P" >/dev/null 2>&1
# human cases + the pull failure, on a fresh one-lane parent
PARENT11=automate-2026-10-10-130000; RF11="$P/.supervisor/automate/$PARENT11.md"; LR11="$T/work/primary-lanes/$PARENT11"
printf '# Automate Run: %s\n\n## Queue\n- [ ] reqs/a.md\n\n## Progress\n' "$PARENT11" > "$RF11"
PR111="https://github.com/o/r/pull/111"
ae_lane "$RF11" "$LR11" 1 ".supervisor/requirements/t/af11.md" "$PR111" awaiting_merge; L111="$ABL"
out="$(AF_CLOSED="$PR111" af fleet-closeout "$RF11")"; rc=$?
has "AF5 a gone lane (PR closed unmerged) is the human's: never auto-abandoned" "$out" "fleet-closeout: human — L1 gone (PR closed unmerged): lane-remove $L111 --abandon"
check "AF5b … the lane is kept and its run file untouched" "$rc:$([ -d "$L111" ] && echo kept):$(grep -c '^## Status: paused' "$L111/.supervisor/automate/$PARENT11-L1.md" | tr -d ' ')" "0:kept:1"
echo "push_failed — rejected 5 times" > "$L111/.supervisor/automate/$PARENT11-L1.meta-push-failed"
out="$(AF_MERGED="$PR111" af fleet-closeout "$RF11")"
has "AF6 a meta-push-failed marker is the human's (no backstop runs)" "$out" "fleet-closeout: human — L1 meta-push-failed: push_failed — rejected 5 times"
hasnt "AF6b … no backstop" "$out" "backstop"
rm -f "$L111/.supervisor/automate/$PARENT11-L1.meta-push-failed"
S11="$(cksum < "$RF11")"
out="$(STUB_META_FAIL=1 AF_MERGED="$PR111" REMOTE11="$T/remote-af" LOOMWRIGHT_LANES_META_SYNC="$T/meta-sync.sh" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" \
  LOOMWRIGHT_LANES_TRAIL="$T/ab-spy.sh" LOOMWRIGHT_GH_BIN="$T/af-gh" bash "$S" fleet-closeout "$RF11" 2>&1)"; rc=$?
check "AF7 a failed metadata pull: exit 2, ONE line, nothing else runs" "$rc:$(printf '%s\n' "$out" | wc -l | tr -d ' '):$out" \
  "2:1:fleet-closeout: pull FAILED — (meta-sync exit 1)"
check "AF7b … the parent run file and the lane are untouched" "$(cksum < "$RF11"):$([ -d "$L111" ] && echo kept)" "$S11:kept"
out="$(af fleet-closeout "$T/nowhere/x.md")"; rc=$?
check "AF8 a bad parent run file is refused (exit 1)" "$rc:$(printf '%s' "$out" | grep -c '^fleet-closeout: refused — ' | tr -d ' ')" "1:1"
printf '# Automate Run: automate-2026-10-10-140000\n\n## Progress\n' > "$P/.supervisor/automate/automate-2026-10-10-140000.md"
check "AF9 no lane table ⇒ one skipped line, exit 0" "$(af fleet-closeout "$P/.supervisor/automate/automate-2026-10-10-140000.md"; echo "rc=$?")" \
  "fleet-closeout: skipped — no lane table (automate-2026-10-10-140000.lanes): no lane to close out
rc=0"
# AF6c a lane blocked by a SCRUB refusal that no longer hits (the 2026-12-15 L16 case: a done brief quoting the
# owner/repo fixture origin, refused before FORGE_PLACEHOLDER_SLUGS) is retried through the backstop, never left
# to the owner; a path that still hits keeps today's human line and runs no backstop.
PARENT14=automate-2026-10-10-160000; RF14="$P/.supervisor/automate/$PARENT14.md"; LR14="$T/work/primary-lanes/$PARENT14"
printf '# Automate Run: %s\n\n## Status: running\n\n## Queue\n- [ ] reqs/a.md\n\n## Progress\n' "$PARENT14" > "$RF14"
PR141="https://github.com/o/r/pull/141"
ae_lane "$RF14" "$LR14" 1 ".supervisor/requirements/t/af14.md" "$PR141" awaiting_merge; L141="$ABL"
MK14="$L141/.supervisor/automate/$PARENT14-L1.meta-push-failed"; BR14=".supervisor/jobs/done/2026-10-10-$PARENT14-L1.md"
printf '%s\n' "2026-12-15T00:00:00Z scrub $BR14: forge_slug" "meta_sync: scrub $BR14: forge_slug" \
  "meta_sync: aborted — scrub hit(s) above in 1 of 3 file(s); nothing was changed" > "$MK14"
out="$(STUB_SCRUB_HIT="$BR14" AF_MERGED="$PR141" af fleet-closeout "$RF14")"
has "AF6c a scrub refusal whose path still hits stays the owner's" "$out" "fleet-closeout: human — L1 meta-push-failed: 2026-12-15T00:00:00Z scrub $BR14: forge_slug"
check "AF6d … no backstop ran, the marker and the lane are kept" \
  "$(printf '%s\n' "$out" | grep -c 'backstop\|retry' | tr -d ' '):$([ -f "$MK14" ] && echo marker):$([ -d "$L141" ] && echo kept)" "0:marker:kept"
out="$(AF_MERGED="$PR141" af fleet-closeout "$RF14")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
has "AF6e the same refusal reading clean now: the backstop retried the push" "$out" \
  "fleet-closeout: retry — L1 meta-push retried (the scrub now reads 1 path(s) clean): lane-convert-ready (exit 0) — lane-convert-ready: finalize — finalize-empty: finalized"
check "AF6f … the landed push removed the marker, and the lane was checked off and removed (exit 0)" \
  "$rc:$([ -f "$MK14" ] && echo marker || echo none):$(grep -c '^- \[x\] reqs/a.md$' "$RF14" | tr -d ' '):$([ -d "$L141" ] && echo kept || echo removed)" "0:none:1:removed"
hasnt "AF6g … and no human line was printed" "$out" "fleet-closeout: human — "
# AF6h the retried push lands but the lane is still not closed out (here closeout-settle gives no verdict, so
# finalize is skipped and no leftover marker is written): ONE lane-convert-ready per pass — the retry's — and its
# outcome is reported like the backstop's (`human — … not finalized`), never a second call in the same pass.
cat > "$T/af6h-helpers.sh" <<EOF
#!/usr/bin/env bash
if [ "\$1" = closeout-settle ]; then echo settle >> "$T/af6h.settles"; cat >/dev/null; exit 0; fi
exec bash "$SC/automate-helpers.sh" "\$@"
EOF
chmod +x "$T/af6h-helpers.sh"; : > "$T/af6h.settles"
PARENT6H=automate-2026-10-10-170000; RF6H="$P/.supervisor/automate/$PARENT6H.md"; LR6H="$T/work/primary-lanes/$PARENT6H"
printf '# Automate Run: %s\n\n## Queue\n- [ ] reqs/a.md\n\n## Progress\n' "$PARENT6H" > "$RF6H"
PR6H1="https://github.com/o/r/pull/161"
ae_lane "$RF6H" "$LR6H" 1 ".supervisor/requirements/t/af6h.md" "$PR6H1" awaiting_merge; L6H1="$ABL"
MK6H="$L6H1/.supervisor/automate/$PARENT6H-L1.meta-push-failed"; BR6H=".supervisor/jobs/done/2026-10-10-$PARENT6H-L1.md"
printf '%s\n' "2026-12-15T00:00:00Z scrub $BR6H: forge_slug" "meta_sync: scrub $BR6H: forge_slug" > "$MK6H"
out="$(AF_MERGED="$PR6H1" REMOTE11="$T/remote-af" LOOMWRIGHT_LANES_META_SYNC="$T/meta-f11.sh" LOOMWRIGHT_LANES_HELPERS="$T/af6h-helpers.sh" \
  LOOMWRIGHT_LANES_TRAIL="$T/ab-spy.sh" LOOMWRIGHT_GH_BIN="$T/af-gh" bash "$S" fleet-closeout "$RF6H" 2>&1)"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "AF6h a retry that lands on a lane still not closed out: exit 0, marker gone, ONE lane-convert-ready (one settle) this pass" \
  "$rc:$([ -f "$MK6H" ] && echo marker || echo none):$(awk 'END { print NR }' "$T/af6h.settles")" "0:none:1"
has "AF6i … the retry line, then the backstop's not-finalized line for it" "$out" \
  "fleet-closeout: human — L1 not finalized (exit 0): lane-convert-ready: finalize skipped — closeout-settle gave no verdict; re-run lane-convert-ready to settle the close-out again"
check "AF6j … no backstop line, the lane kept and not checked off" \
  "$(printf '%s\n' "$out" | grep -c 'fleet-closeout: backstop — ' | tr -d ' '):$([ -d "$L6H1" ] && echo kept):$(grep -c '^- \[ \] reqs/a.md$' "$RF6H" | tr -d ' ')" "0:kept:1"

# AF6k the 2026-12-18 L1 case: the lane's push was refused (home_path) for a ## Progress line an older release
# wrote naming its closeout-leftover marker by the absolute $HOME path. On an idle lane fleet-closeout rewrites
# that prefix `~/` (progress-tidy-home), the re-scan reads clean and the backstop retries the push; a lane whose
# file still holds ANOTHER user's home path stays the owner's (the scrub is unchanged).
FH="$T/fakehome-af6k"; mkdir -p "$FH"
PARENT6K=automate-2026-10-10-180000; RF6K="$P/.supervisor/automate/$PARENT6K.md"; LR6K="$T/work/primary-lanes/$PARENT6K"
printf '# Automate Run: %s\n\n## Status: running\n\n## Queue\n- [ ] reqs/a.md\n\n## Progress\n' "$PARENT6K" > "$RF6K"
PR6K1="https://github.com/o/r/pull/171"
ae_lane "$RF6K" "$LR6K" 1 ".supervisor/requirements/t/af6k.md" "$PR6K1" awaiting_merge; L6K1="$ABL"
LRF6K="$L6K1/.supervisor/automate/$PARENT6K-L1.md"; MK6K="$L6K1/.supervisor/automate/$PARENT6K-L1.meta-push-failed"
printf -- '- 2026-12-18T08:52:11Z merge-watch: closeout leftover for %s: branch — skipped [safe] would run: git branch -D feature/x; marker written — %s/studio-work/L1/.supervisor/automate/%s-L1.closeout-leftover\n' \
  "$PR6K1" "$FH" "$PARENT6K" >> "$LRF6K"
printf '%s\n' "2026-12-18T12:37:41Z scrub .supervisor/automate/$PARENT6K-L1.md: home_path" \
  "meta_sync: scrub .supervisor/automate/$PARENT6K-L1.md: home_path" "meta_sync: aborted — scrub hit(s) above" > "$MK6K"
check "AF6k precondition: the lane run file's ## Progress holds the absolute home path" \
  "$(awk '/^## /{ s = ($0 == "## Progress") } s' "$LRF6K" | grep -cF "$FH/studio-work/" | tr -d ' ')" 1
out="$(STUB_SCRUB_HOME="$FH" LOOMWRIGHT_TIDY_HOME="$FH" AF_MERGED="$PR6K1" af fleet-closeout "$RF6K")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
has "AF6k a home_path refusal of the lane's own Loomwright-written line: tidied, re-scanned clean, the push retried" "$out" \
  "fleet-closeout: retry — L1 meta-push retried (the scrub now reads 1 path(s) clean): lane-convert-ready (exit 0) — lane-convert-ready: finalize — finalize-empty: finalized"
check "AF6l … the marker is gone, the lane checked off and removed, no human line" \
  "$rc:$([ -f "$MK6K" ] && echo marker || echo none):$(grep -c '^- \[x\] reqs/a.md$' "$RF6K" | tr -d ' '):$([ -d "$L6K1" ] && echo kept || echo removed):$(printf '%s\n' "$out" | grep -c 'fleet-closeout: human — ' | tr -d ' ')" "0:none:1:removed:0"
check "AF6l2 … the pushed lane run file names the marker ~/…, never the absolute home" \
  "$(grep -cF "marker written — ~/studio-work/L1/" "$T/remote-af/.supervisor/automate/$PARENT6K-L1.md" 2>/dev/null | tr -d ' '):$(grep -cF "$FH/" "$T/remote-af/.supervisor/automate/$PARENT6K-L1.md" 2>/dev/null | tr -d ' ')" "1:0"
PARENT6M=automate-2026-10-10-190000; RF6M="$P/.supervisor/automate/$PARENT6M.md"; LR6M="$T/work/primary-lanes/$PARENT6M"
printf '# Automate Run: %s\n\n## Status: running\n\n## Queue\n- [ ] reqs/a.md\n\n## Progress\n' "$PARENT6M" > "$RF6M"
PR6M1="https://github.com/o/r/pull/181"
ae_lane "$RF6M" "$LR6M" 1 ".supervisor/requirements/t/af6m.md" "$PR6M1" awaiting_merge; L6M1="$ABL"
LRF6M="$L6M1/.supervisor/automate/$PARENT6M-L1.md"; MK6M="$L6M1/.supervisor/automate/$PARENT6M-L1.meta-push-failed"
printf -- '- 2026-12-18T08:52:11Z note — %s/notes.txt\n' "$FH" >> "$LRF6M"
printf '%s\n' "2026-12-18T12:37:41Z scrub .supervisor/automate/$PARENT6M-L1.md: home_path" \
  "meta_sync: scrub .supervisor/automate/$PARENT6M-L1.md: home_path" > "$MK6M"
S6M="$(cksum < "$LRF6M")"
out="$(STUB_SCRUB_HOME="$FH" LOOMWRIGHT_TIDY_HOME="$T/another-home" AF_MERGED="$PR6M1" af fleet-closeout "$RF6M")"
has "AF6m a home path that is NOT this user's stays the owner's (no tidy, no backstop)" "$out" \
  "fleet-closeout: human — L1 meta-push-failed: 2026-12-18T12:37:41Z scrub .supervisor/automate/$PARENT6M-L1.md: home_path"
check "AF6m2 … the lane run file byte-unchanged, the marker and the lane kept" \
  "$(cksum < "$LRF6M"):$([ -f "$MK6M" ] && echo marker):$([ -d "$L6M1" ] && echo kept)" "$S6M:marker:kept"

# AF10-AF13 the parent finalize's edges, on a parent whose only lane is already removed (the table row
# reads `removed`), so a call goes straight to the wave end. A helpers wrapper in front of the real copy
# can refuse runfile-write (FC_REFUSE); mode off runs through the no-op trail stub (records its calls).
cat > "$T/fc-helpers.sh" <<EOF
#!/usr/bin/env bash
if [ "\$1" = runfile-write ] && [ -n "\${FC_REFUSE:-}" ]; then echo "runfile-write: refused — forced by the test [runfile_write_refused]" >&2; exit 1; fi
exec bash "$SC/automate-helpers.sh" "\$@"
EOF
chmod +x "$T/fc-helpers.sh"
fc_parent() { # <parent_id> — a running parent with an empty Queue, a wave line and one removed lane
  FCRF="$P/.supervisor/automate/$1.md"
  printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- parallel: 2\n\n## Queue\n- [x] reqs/a.md\n\n## Current\n- item: null | status: null\n- wave: 1 | items: reqs/a.md\n\n## Progress\n' "$1" > "$FCRF"
  printf 'L1\t%s\treqs/a.md\t%s-L1\t-\t-\t-\tremoved\t-\t-\n' "$T/work/primary-lanes/$1/L1" "$1" > "$P/.supervisor/automate/$1.lanes"
  bash "$HERE/run-lock.sh" acquire --owner "automate-lanes:$1" --root "$P" >/dev/null 2>&1
}
fc() { REMOTE11="$T/remote-af" LOOMWRIGHT_LANES_META_SYNC="$T/meta-f11.sh" LOOMWRIGHT_LANES_HELPERS="$T/fc-helpers.sh" \
  LOOMWRIGHT_LANES_TRAIL="${FC_TRAIL:-$T/ab-spy.sh}" LOOMWRIGHT_GH_BIN="$T/af-gh" bash "${FC_S:-$S}" "$@" 2>&1; }
lockst() { bash "$HERE/run-lock.sh" status --root "$P" | cut -c1-6; }
fc_parent automate-2026-10-11-100000; RF13="$FCRF"
out="$(FC_REFUSE=1 fc fleet-closeout "$RF13")"; rc=$?
check "AF10 a refused runfile-write ⇒ finalize FAILED naming why, exit unchanged (0)" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^fleet-closeout: finalize FAILED — runfile-write: refused — forced by the test' | tr -d ' ')" "0:1"
check "AF10b … the finalize wrote nothing (still running, wave line kept, no finalize line; no stray staging file) and no trail-pr ran" \
  "$(grep -c '^## Status: running$' "$RF13" | tr -d ' '):$(grep -c '^- wave: 1' "$RF13" | tr -d ' '):$(grep -c 'run finalized' "$RF13" | tr -d ' '):$(ls "$P/.supervisor/automate/" | grep -c 'automate-2026-10-11-100000\.md\.' | tr -d ' '):$(grep -c "^trail-pr $RF13" "$T_ABSPY" | tr -d ' ')" "1:1:0:0:0"
check "AF10c … and the wave lock is STILL released (never stranded)" \
  "$(printf '%s\n' "$out" | tail -n1):$(lockst)" "fleet-closeout: wave closed — lock released:UNLOCK"
out="$(fc fleet-closeout "$RF13")"; rc=$?
check "AF10d the next call (lock already free: taken for the write) finalizes it: done, wave line gone, lock released" \
  "$rc:$(grep -c '^## Status: done$' "$RF13" | tr -d ' '):$(grep -c '^- wave:' "$RF13" | tr -d ' '):$(lockst)" "0:1:0:UNLOCK"
fc_parent automate-2026-10-11-110000; RF14="$FCRF"; : > "$T_TRAIL_LOG"
out="$(STUB_MODE_LINE=off FC_TRAIL="$T/trail-stub.sh" fc fleet-closeout "$RF14")"; rc=$?
check "AF11 branch mode OFF: finalized, trail-pr --reason done then trail-unstage, in that order" \
  "$rc:$(grep -c '^## Status: done$' "$RF14" | tr -d ' '):$(cat "$T_TRAIL_LOG" | tr '\n' '|')" \
  "0:1:trail trail-pr $RF14 --reason done|trail trail-unstage $RF14|"
has "AF11b … each printed as a finalize line" "$out" "fleet-closeout: finalize — trail-pr: skipped — meta no_changes"
# AF14 a TWO-wave run: each wave end prints its own dry sweep, but the parent Progress records the
# sweep ONLY at the parent finalize — so the one line at `## Status: done` is the FINAL wave's summary,
# never a frozen wave-1 snapshot (af/39a review). A stub sweep prints a per-call summary.
cat > "$T/sw-stub.sh" <<'EOF'
#!/usr/bin/env bash
echo "sweep: summary — dry run: ${SW_STUB_N:-0} would-remove, 0 kept (0 worktree(s), ${SW_STUB_N:-0} branch(es) examined)"
EOF
chmod +x "$T/sw-stub.sh"
fc_parent automate-2026-10-11-140000; RF17="$FCRF"
printf '%s\n' "- [ ] reqs/af14b.md" > "$T/af.q"; awk -v f="$T/af.q" '{ print } /^## Queue$/ { while ((getline l < f) > 0) print l }' "$RF17" > "$T/af.rf" && mv "$T/af.rf" "$RF17"
out="$(SW_STUB_N=1 LOOMWRIGHT_PROC_REGISTRY_DIR="$T/af14-procs" LOOMWRIGHT_LANES_SWEEP="$T/sw-stub.sh" fc fleet-closeout "$RF17")"
check "AF14 wave 1 (a Queue item remains): its sweep is printed, NOT recorded (nor a registry line), and the lock is kept" \
  "$(printf '%s\n' "$out" | grep -cxF 'fleet-closeout: sweep — sweep: summary — dry run: 1 would-remove, 0 kept (0 worktree(s), 1 branch(es) examined)' | tr -d ' '):$(grep -c '^- fleet closeout sweep (dry run): ' "$RF17" | tr -d ' '):$(grep -c '^- fleet closeout registry: ' "$RF17" | tr -d ' '):$(lockst)" "1:0:0:LOCKED"
sed 's/^- \[ \] reqs\/af14b.md$/- [x] reqs\/af14b.md/' "$RF17" > "$T/af.rf" && mv "$T/af.rf" "$RF17"
out="$(SW_STUB_N=2 LOOMWRIGHT_PROC_REGISTRY_DIR="$T/af14-procs" LOOMWRIGHT_LANES_SWEEP="$T/sw-stub.sh" fc fleet-closeout "$RF17")"
check "AF14b wave 2 finalizes: exactly ONE recorded sweep line, and it is the final wave's summary" \
  "$(grep -c '^## Status: done$' "$RF17" | tr -d ' '):$(grep -c '^- fleet closeout sweep (dry run): ' "$RF17" | tr -d ' '):$(grep -cxF -- '- fleet closeout sweep (dry run): sweep: summary — dry run: 2 would-remove, 0 kept (0 worktree(s), 2 branch(es) examined)' "$RF17" | tr -d ' ')" "1:1:1"
af14_fin="$(grep -n 'wave closed — Queue empty, run finalized$' "$RF17" | head -n1 | cut -d: -f1)"
af14_sw="$(grep -n '^- fleet closeout sweep (dry run): ' "$RF17" | head -n1 | cut -d: -f1)"
check "AF14c … recorded by the finalize, after its finalized line, as the run file's last line" \
  "$([ -n "$af14_fin" ] && [ -n "$af14_sw" ] && [ "$af14_sw" -gt "$af14_fin" ] && echo after):$(tail -n1 "$RF17" | cut -c1-34)" \
  "after:- fleet closeout sweep (dry run): "
out="$(SW_STUB_N=3 LOOMWRIGHT_PROC_REGISTRY_DIR="$T/af14-procs" LOOMWRIGHT_LANES_SWEEP="$T/sw-stub.sh" fc fleet-closeout "$RF17")"
# af/39g AC5: ONE `fleet closeout registry: <proc-registry.sh summary line>` line (the registry pinned to an absent
# dir ⇒ the 0-entry summary), directly BEFORE the sweep line — which AF14c keeps last
af14_rg="$(grep -n '^- fleet closeout registry: ' "$RF17" | cut -d: -f1)"
check "AF14e … the finalize records exactly ONE registry summary line, directly before the sweep line" \
  "$(printf '%s\n' "$af14_rg" | grep -c . | tr -d ' '):$([ -n "$af14_rg" ] && [ -n "$af14_sw" ] && [ "$af14_rg" = "$((af14_sw - 1))" ] && echo before):$(grep -cxF -- '- fleet closeout registry: proc-registry: summary — 0 entries: 0 running, 0 overdue, 0 orphaned, 0 finished' "$RF17" | tr -d ' ')" \
  "1:before:1"
check "AF14d a re-run on the done parent records no second sweep line" "$(grep -c '^- fleet closeout sweep (dry run): ' "$RF17" | tr -d ' ')" "1"
check "AF14f … and no second registry line" "$(grep -c '^- fleet closeout registry: ' "$RF17" | tr -d ' ')" "1"
# AF14g a silent proc-registry.sh summary (a stub beside a bundle copy; every other entry symlinked) ⇒ the pinned
# skipped form, still ONE line directly before the sweep line
RGD="$T/fc-regsilent"; rm -rf "$RGD"; mkdir -p "$RGD"
_ln=(); for e in "$HERE"/*; do case "${e##*/}" in automate-lanes.sh|proc-registry.sh) ;; *) _ln+=("$e") ;; esac; done; [ "${#_ln[@]}" -eq 0 ] || ln -s "${_ln[@]}" "$RGD/"
cp "$SB" "$RGD/automate-lanes.sh"; printf '#!/usr/bin/env bash\nexit 0\n' > "$RGD/proc-registry.sh"
fc_parent automate-2026-10-11-160000; RF18="$FCRF"
out="$(FC_S="$RGD/automate-lanes.sh" LOOMWRIGHT_LANES_SWEEP="$T/sw-stub.sh" fc fleet-closeout "$RF18")"
af14_rg="$(grep -n '^- fleet closeout registry: ' "$RF18" | cut -d: -f1)"
af14_sw="$(grep -n '^- fleet closeout sweep (dry run): ' "$RF18" | cut -d: -f1)"
check "AF14g a silent proc-registry.sh summary ⇒ ONE 'fleet closeout registry: proc-registry: summary — skipped: no output' line, directly before the sweep line" \
  "$(grep -c '^## Status: done$' "$RF18" | tr -d ' '):$([ -n "$af14_rg" ] && [ -n "$af14_sw" ] && [ "$af14_rg" = "$((af14_sw - 1))" ] && echo before):$(grep -cxF -- '- fleet closeout registry: proc-registry: summary — skipped: no output' "$RF18" | tr -d ' '):$(lockst)" \
  "1:before:1:UNLOCK"
# AF13 the run lock held by ANOTHER owner ⇒ nothing written under it, and it is never stolen
fc_parent automate-2026-10-11-130000; RF16="$FCRF"
bash "$HERE/run-lock.sh" release --owner "automate-lanes:automate-2026-10-11-130000" --root "$P" >/dev/null 2>&1
bash "$HERE/run-lock.sh" acquire --owner "automate-pick:someone-else" --root "$P" >/dev/null 2>&1
out="$(fc fleet-closeout "$RF16")"; rc=$?
check "AF13 a foreign run lock ⇒ finalize FAILED naming its holder, parent still running, the lock still theirs" \
  "$rc:$(printf '%s\n' "$out" | grep -cxF 'fleet-closeout: finalize FAILED — the run lock is held by automate-pick:someone-else, not automate-lanes:automate-2026-10-11-130000 (nothing written)' | tr -d ' '):$(grep -c '^## Status: running$' "$RF16" | tr -d ' '):$(bash "$HERE/run-lock.sh" status --root "$P" | cut -d' ' -f1-2)" \
  "0:1:1:LOCKED owner=automate-pick:someone-else"
bash "$HERE/run-lock.sh" release --owner "automate-pick:someone-else" --root "$P" >/dev/null 2>&1
# AF12 mutation control: with the finalize call deleted, the Queue-empty close leaves the parent running
mkdir -p "$MUT"; FCM="$SC/automate-lanes-nofinalize.sh"
# (#618: the call's output is captured to report a FAILED finalize — the mutation empties the capture)
awk '{ if ($0 == "    local fo; fo=\"$(_lanes_fc_finalize \"$rf\" \"$primary\" \"$mb\" \"$1\")\"") print "    local fo=\"\""; else print }' "$SB" > "$FCM"
fc_parent automate-2026-10-11-120000; RF15="$FCRF"
if ! cmp -s "$SB" "$FCM" && bash -n "$FCM"; then
  out="$(FC_S="$FCM" fc fleet-closeout "$RF15")"
  check "AF12 mutation (finalize call deleted) fails the done assertion — the parent stays running" \
    "$(grep -c '^## Status: done$' "$RF15" | tr -d ' '):$(grep -c '^## Status: running$' "$RF15" | tr -d ' '):$(printf '%s\n' "$out" | tail -n1)" \
    "0:1:fleet-closeout: wave closed — lock released"
else bad "AF12 mutation control not built"; fi
rm -f "$FCM"

# ---- SL: single-lane mode `--parallel 1` (twin-remediation/08b) ---------------------------------------
# lane.json marker (FIRST leg: the requirement's mutation control) · lane-park seam · fresh lane numbers
# (1..99, never reused) · whole-run token ceiling · lane-remove / fleet-closeout tokens line · drain guard
# (lane-drain-check) · current-set's single_lane refusal · the merge watcher outlives its launcher (AC 8).
cat > "$T/sl-ledger.sh" <<'EOF'
#!/usr/bin/env bash
root=""; prev=""; for a in "$@"; do [ "$prev" = --root ] && root="$a"; prev="$a"; done
f="$root/.supervisor/sl-tokens"
if [ -f "$f" ]; then echo "INPUT=0 OUTPUT=0 CACHE_READ=0 CACHE_CREATE=0 TOTAL=$(cat "$f") EVENTS=1"
else echo "INPUT=0 OUTPUT=0 CACHE_READ=0 CACHE_CREATE=0 TOTAL=0 EVENTS=0 LEDGER_UNREADABLE=1"; fi
EOF
chmod +x "$T/sl-ledger.sh"
sl() { [ "$1" != lane-create ] || [ -n "${TAL_SOLO:-}" ] || { TAL_SOLO=1 tal_solo "$2" sl "$@"; return; }
  LOOMWRIGHT_LANES_TOKEN_LEDGER="$T/sl-ledger.sh" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" bash "$S" "$@" 2>&1; }
sl_parent() { # <parent_id> <N> — a running parent run file with `- parallel: <N>` and the two items queued
  printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- parallel: %s\n\n## Queue\n- [ ] reqs/a.md\n- [ ] reqs/b.md\n\n## Current\n- item: null | status: null\n- pause_reason: null\n\n## Progress\n- 2026-10-14T00:00:00Z run created\n' "$1" "$2" > "$P/.supervisor/automate/$1.md"
}
PARS=automate-2026-10-14-120000; RFS="$P/.supervisor/automate/$PARS.md"; LRS="$T/work/primary-lanes/$PARS"; TBS="$P/.supervisor/automate/$PARS.lanes"
PARN=automate-2026-10-14-130000; RFN="$P/.supervisor/automate/$PARN.md"; LRN="$T/work/primary-lanes/$PARN"
sl_parent "$PARS" 1; sl_parent "$PARN" 2
SL_KEYS='["schema_version","lane","run_id","parent_run_id","primary","parallel","max_tokens","created","policy"]'
# SL1 (FIRST LEG — the requirement's mutation control): an explicit --parallel 1 writes single_lane: true
out="$(sl lane-create "$RFS" "$(tal_item 1)" 1 --parallel 1)"; rc=$?
check "SL1 lane-create --parallel 1 ⇒ exit 0 and lane.json carries single_lane: true" "$rc:$(jq -c '.single_lane' "$LRS/L1/.supervisor/lane.json")" "0:true"
check "SL1b … appended LAST — every other key in today's order" "$(jq -c 'keys_unsorted' "$LRS/L1/.supervisor/lane.json")" \
  "${SL_KEYS%]},\"single_lane\"]"
check "SL1c lane-park --root <single lane> ⇒ awaiting_merge (exit 0)" "$(sl lane-park --root "$LRS/L1"; echo "rc=$?")" "awaiting_merge
rc=0"
# SL2 no --parallel (par defaults to n, here 1) and --parallel 2 ⇒ NO key; lane-park ⇒ ready_for_release
sl lane-create "$RFN" "$(tal_item 1)" 1 >/dev/null; sl lane-create "$RFN" "$(tal_item 2)" 2 --parallel 2 >/dev/null
check "SL2 lane-create without --parallel (n = 1 ⇒ parallel 1) ⇒ no single_lane key, today's keys and order" \
  "$(jq -c 'keys_unsorted' "$LRN/L1/.supervisor/lane.json"):$(jq -c '.parallel' "$LRN/L1/.supervisor/lane.json")" "$SL_KEYS:1"
check "SL2b lane-create --parallel 2 ⇒ no single_lane key" "$(jq -c 'has("single_lane")' "$LRN/L2/.supervisor/lane.json")" false
check "SL2c lane-park on both ⇒ ready_for_release" "$(sl lane-park --root "$LRN/L1"):$(sl lane-park --root "$LRN/L2")" "ready_for_release:ready_for_release"
# SL3 lane-park edge cases: no lane.json (not a lane) ⇒ the sequential park; unreadable / not an object /
# single_lane false ⇒ ready_for_release (the park that arms no watcher)
mkdir -p "$T/park/none" "$T/park/bad/.supervisor" "$T/park/arr/.supervisor" "$T/park/false/.supervisor" "$T/park/empty/.supervisor"
printf '{"lane": "L1", ' > "$T/park/bad/.supervisor/lane.json"; printf '[{"single_lane": true}]\n' > "$T/park/arr/.supervisor/lane.json"
printf '{"schema_version": 1, "single_lane": false}\n' > "$T/park/false/.supervisor/lane.json"; : > "$T/park/empty/.supervisor/lane.json"
check "SL3 lane-park with NO lane.json (not a lane) ⇒ awaiting_merge" "$(sl lane-park --root "$T/park/none")" awaiting_merge
check "SL3b lane-park on a malformed lane.json ⇒ ready_for_release" "$(sl lane-park --root "$T/park/bad")" ready_for_release
check "SL3c … a JSON array, single_lane false, an empty file ⇒ ready_for_release" \
  "$(sl lane-park --root "$T/park/arr"):$(sl lane-park --root "$T/park/false"):$(sl lane-park --root "$T/park/empty")" "ready_for_release:ready_for_release:ready_for_release"
check "SL3d lane-park defaults to the current checkout's top level" "$(cd "$LRS/L1" && bash "$S" lane-park)" awaiting_merge
# SL4 fresh lane numbers: a number already in the table is refused, nothing created
SL_TB0="$(cksum < "$TBS")"
out="$(bash "$S" lane-create "$RFS" "$(tal_item 1)" 1 --parallel 1 2>&1 >/dev/null)"; rc=$?
check "SL4 L1 reused under --parallel 1 ⇒ refused on stderr, exit 1" "$rc:$out" \
  "1:lane-create: refused — lane L1 already used in this run (each lane takes a fresh number)"
check "SL4b … nothing created (table byte-unchanged, no salvage, L1 untouched)" \
  "$(cksum < "$TBS"):$([ -e "$LRS/salvage" ] && echo salvage || echo none):$(cat "$LRS/L1/.supervisor/lane-backlog.md")" "$SL_TB0:none:- [ ] reqs/a.md"
# SL5 lane numbers 1..99 for every caller: the number is the lane's identity across the whole run, not N
out="$(sl lane-create "$RFS" "$(tal_item 11)" 11 --parallel 1)"; rc=$?
check "SL5 lane number 11 accepted under --parallel 1" "$rc:$([ -d "$LRS/L11" ] && echo created):$(jq -r .run_id "$LRS/L11/.supervisor/lane.json")" "0:created:$PARS-L11"
out="$(sl lane-create "$RFN" "$(tal_item 11)" 11)"; rc=$?
check "SL5b … refused WITHOUT --parallel (N defaults to n, and N is 1..10)" "$rc:$([ -e "$LRN/L11" ] && echo created || echo none)" "1:none"
has "SL5c … naming why" "$out" "lane-create: lane number 11 needs an explicit --parallel N (the default N is the lane number)"
out="$(sl lane-create "$RFS" reqs/b.md 100 --parallel 1)"; check "SL5d 100 refused even under --parallel 1" "$?" 1
# SL5e-SL5j (lane-number bound regression): a multi-wave `--parallel 4` run used L1..L10 and died
# `lane number must be 1..10 (got '11')` at wave 3. N > 1 takes the same fresh-number rule as N = 1.
PARW=automate-2026-10-17-110000; RFW="$P/.supervisor/automate/$PARW.md"; LRW="$T/work/primary-lanes/$PARW"; TBW="$P/.supervisor/automate/$PARW.lanes"
sl_parent "$PARW" 4
out="$(sl lane-create "$RFW" reqs/a.md 11 --parallel 4)"; rc=$?
check "SL5e lane number 11 accepted under --parallel 4 (run id, N and no single_lane key)" \
  "$rc:$([ -d "$LRW/L11" ] && echo created):$(jq -r '"\(.run_id):\(.parallel):\(has("single_lane"))"' "$LRW/L11/.supervisor/lane.json" 2>/dev/null)" \
  "0:created:$PARW-L11:4:false"
SL_TBW0="$(cksum < "$TBW")"
out="$(bash "$S" lane-create "$RFW" "$(tal_item 11)" 11 --parallel 4 2>&1 >/dev/null)"; rc=$?
check "SL5f L11 re-created under --parallel 4 ⇒ refused on stderr, exit 1" "$rc:$out" \
  "1:lane-create: refused — lane L11 already used in this run (each lane takes a fresh number)"
check "SL5g … nothing created (table byte-unchanged, no salvage, L11 keeps its item)" \
  "$(cksum < "$TBW"):$([ -e "$LRW/salvage" ] && echo salvage || echo none):$(cat "$LRW/L11/.supervisor/lane-backlog.md")" "$SL_TBW0:none:- [ ] reqs/a.md"
printf 'L3\t%s\treqs/z.md\t%s-L3\t-\t-\t-\tremoved\t-\t-\n' "$LRW/L3" "$PARW" >> "$TBW"   # a removed lane, directory gone
printf 'L4\t%s\treqs/z.md\t%s-L4\t-\t-\t-\tabandoned\t-\t-\n' "$LRW/L4" "$PARW" >> "$TBW"
out="$(bash "$S" lane-create "$RFW" "$(tal_item 3)" 3 --parallel 4 2>&1 >/dev/null)"; rc=$?
out2="$(bash "$S" lane-create "$RFW" "$(tal_item 4)" 4 --parallel 4 2>&1 >/dev/null)"; rc2=$?
check "SL5h a removed AND an abandoned number are refused under --parallel 4, nothing created" \
  "$rc:$rc2:$([ -e "$LRW/L3" ] || [ -e "$LRW/L4" ] && echo created || echo none):$(printf '%s\n%s' "$out" "$out2" | grep -c 'already used in this run')" "1:1:none:2"
out="$(sl lane-create "$RFW" reqs/b.md 100 --parallel 4)"; rc=$?
check "SL5i 100 refused under --parallel 4, naming the 1..99 bound" "$rc:$(printf '%s\n' "$out" | tail -n1)" "1:automate-lanes: lane-create: lane number must be 1..99 (got '100')"
out="$(sl lane-create "$RFW" "$(tal_item 12)" 12 --parallel 11)"; rc=$?
check "SL5j --parallel itself stays 1..10" "$rc:$([ -e "$LRW/L12" ] && echo created || echo none):$(printf '%s\n' "$out" | grep -c -- '--parallel must be 1..10')" "1:none:1"
# SL6 whole-run token ceiling: SPENT = live lanes' ledger TOTAL + removed lanes' parent tokens lines
echo 300 > "$LRS/L1/.supervisor/sl-tokens"; echo 200 > "$LRS/L11/.supervisor/sl-tokens"
printf 'L5\t%s\treqs/z.md\t%s-L5\t-\t-\t-\tremoved\t-\t-\n' "$LRS/L5" "$PARS" >> "$TBS"   # a removed lane, directory gone
out="$(sl lane-create "$RFS" "$(tal_item 12)" 12 --parallel 1 --max-tokens 1000)"; rc=$?
check "SL6 a gone lane with no tokens line ⇒ refused token_ceiling ledger_unreadable, nothing created" \
  "$rc:$(printf '%s\n' "$out" | tail -n1):$([ -e "$LRS/L12" ] && echo created || echo none)" "1:lane-create: refused — token_ceiling ledger_unreadable:none"
bash "$SC/automate-helpers.sh" progress-append "$RFS" "fleet closeout: L5 tokens TOTAL=100" >/dev/null 2>&1
out="$(sl lane-create "$RFS" "$(tal_item 12)" 12 --parallel 1 --max-tokens 600)"; rc=$?
check "SL6b SPENT (300 + 200 + gone 100) ≥ T ⇒ refused token_ceiling total=600 max=600, nothing created" \
  "$rc:$(printf '%s\n' "$out" | tail -n1):$([ -e "$LRS/L12" ] && echo created || echo none)" "1:lane-create: refused — token_ceiling total=600 max=600:none"
out="$(sl lane-create "$RFS" "$(tal_item 12)" 12 --parallel 1 --max-tokens 1000)"; rc=$?
check "SL6c SPENT < T ⇒ lane.json max_tokens = T − SPENT (1000 − 600), not T / parallel" "$rc:$(jq -c .max_tokens "$LRS/L12/.supervisor/lane.json")" "0:400"
echo 50 > "$LRS/L12/.supervisor/sl-tokens"; rm -f "$LRS/L11/.supervisor/sl-tokens"
out="$(sl lane-create "$RFS" "$(tal_item 13)" 13 --parallel 1 --max-tokens 5000)"; rc=$?
check "SL6d a live lane whose reader says LEDGER_UNREADABLE ⇒ refused token_ceiling ledger_unreadable" \
  "$rc:$(printf '%s\n' "$out" | tail -n1)" "1:lane-create: refused — token_ceiling ledger_unreadable"
echo 200 > "$LRS/L11/.supervisor/sl-tokens"
# SL7 lane-remove (plain AND --abandon) on a single-lane parent writes the tokens line before deleting
out="$(sl lane-remove "$LRS/L12")"; rc=$?
check "SL7 plain lane-remove on a single-lane parent: removed, ONE tokens line with the lane's TOTAL" \
  "$rc:$([ -d "$LRS/L12" ] && echo kept || echo removed):$(grep -cxF -- '- fleet closeout: L12 tokens TOTAL=50' "$RFS" | tr -d ' ')" "0:removed:1"
out="$(sl lane-remove "$LRS/L11" --abandon)"; rc=$?
check "SL7b lane-remove --abandon: removed, tokens line written before the abandon line" \
  "$rc:$([ -d "$LRS/L11" ] && echo kept || echo removed):$(awk '/^- fleet closeout: L11 tokens TOTAL=200$/ { t = NR } /^- lane abandoned: L11 / { a = NR } END { print (t && a && t < a) }' "$RFS")" "0:removed:1"
out="$(sl lane-create "$RFS" "$(tal_item 13)" 13 --parallel 1 --max-tokens 1000)"; rc=$?
check "SL7c … so the next lane-create still reads SPENT (300 + 100 + 50 + 200 = 650 ⇒ max_tokens 350)" "$rc:$(jq -c .max_tokens "$LRS/L13/.supervisor/lane.json" 2>/dev/null)" "0:350"
bash "$SC/automate-helpers.sh" progress-append "$RFS" "fleet closeout: L13 tokens TOTAL=7" >/dev/null 2>&1
out="$(sl lane-remove "$LRS/L13")"
check "SL7d a lane that already has its tokens line gets no second one" "$(grep -c '^- fleet closeout: L13 tokens TOTAL=' "$RFS" | tr -d ' ')" 1
out="$(sl lane-remove "$LRN/L2")"; rc=$?
check "SL7e lane-remove on an N>1 parent's lane writes NO tokens line" "$rc:$(grep -c 'tokens TOTAL=' "$RFN" | tr -d ' ')" "0:0"
# SL7f/g the tokens line is read after one OPTIONAL timestamp token (the run file's own convention), by
# both readers: the whole-run SPENT sum and lane-remove's "already has its line" skip
printf 'L7\t%s\treqs/y.md\t%s-L7\t-\t-\t-\tremoved\t-\t-\n' "$LRS/L7" "$PARS" >> "$TBS"   # a gone lane, timestamped line
bash "$SC/automate-helpers.sh" progress-append "$RFS" "t9 fleet closeout: L7 tokens TOTAL=1000" >/dev/null 2>&1
out="$(sl lane-create "$RFS" "$(tal_item 14)" 14 --parallel 1 --max-tokens 2000)"; rc=$?
check "SL7f a timestamped tokens line counts toward SPENT (300+100+50+200+7+1000 = 1657 ⇒ max_tokens 343)" \
  "$rc:$(jq -c .max_tokens "$LRS/L14/.supervisor/lane.json" 2>/dev/null)" "0:343"
bash "$SC/automate-helpers.sh" progress-append "$RFS" "t9 fleet closeout: L14 tokens TOTAL=3" >/dev/null 2>&1
out="$(sl lane-remove "$LRS/L14")"; rc=$?
check "SL7g a lane whose tokens line is timestamped gets no second one" "$rc:$(grep -c 'fleet closeout: L14 tokens TOTAL=' "$RFS" | tr -d ' ')" "0:1"
# SL8 lane-drain-check: markers, not prose — dispatch marker / owned-drain count after the LAST picked / config backup
SLD="$LRS/L1"; SLDR="$SLD/.supervisor/automate/$PARS-L1.md"; SLPR="https://github.com/o/r/pull/881"
sl_drf() { # <progress lines…> — the lane run file at its park with these ## Progress lines
  { printf '# Automate Run: %s-L1 — reqs/a.md\n\n## Status: paused\n\n## Queue\n- [ ] reqs/a.md\n\n## Current\n- item: reqs/a.md | status: awaiting_merge | pr: %s | branch: feature/sl\n- pause_reason: awaiting_merge\n\n## Progress\n' "$PARS" "$SLPR"
    for l in "$@"; do printf -- '- %s\n' "$l"; done; } > "$SLDR"
}
sl_drf "t0 picked reqs/z.md" "t1 owned drain started — /review-pr x --until-mergeable @ aaa" "t2 picked reqs/a.md" "t3 owned drain started — /review-pr y --until-mergeable @ bbb" "t4 drain READY"
check "SL8 one owned drain after the LAST picked (an earlier item's drain before it) ⇒ ok" "$(sl lane-drain-check "$SLD")" \
  "drain-guard: ok — 1 owned drain(s), no dispatch marker, no config backup"
sl_drf "t2 picked reqs/a.md" "t3 owned drain started — a @ b" "t4 owned drain started — a @ c"
check "SL8b two plain owned drains after the last picked ⇒ violation" "$(sl lane-drain-check "$SLD")" \
  "drain-guard: violation — 2 owned drain(s) after the last picked line (exactly 1 expected)"
sl_drf "t2 picked reqs/a.md" "t3 owned drain started — a @ b" "t4 owned drain started (fix-now re-drain) — a @ c"
check "SL8c one plain + one fix-now re-drain ⇒ ok (the forms are counted apart)" "$(sl lane-drain-check "$SLD")" \
  "drain-guard: ok — 2 owned drain(s), no dispatch marker, no config backup"
sl_drf "t2 picked reqs/a.md" "t3 owned drain started — a @ b" "t4 owned drain started (fix-now re-drain) — a @ c" "t5 owned drain started (fix-now re-drain) — a @ d"
has "SL8d two fix-now re-drains ⇒ violation" "$(sl lane-drain-check "$SLD")" "drain-guard: violation — 2 fix-now re-drains after the last picked line (at most 1)"
sl_drf "t2 picked reqs/a.md" "t4 drain READY"
has "SL8e no owned drain after the last picked ⇒ violation" "$(sl lane-drain-check "$SLD")" "drain-guard: violation — 0 owned drain(s) after the last picked line"
sl_drf "t2 picked reqs/a.md" "t3 owned drain started — a @ b" "t4 owned drain started (owner note) — a @ c" "t5 owned drain started (lane catch-up) — a @ d" "t6 owned drain started (base re-pass) — a @ e"
check "SL8e2 the same drain's next rounds (owner note, lane catch-up, base re-pass) are not second drains ⇒ ok" "$(sl lane-drain-check "$SLD")" \
  "drain-guard: ok — 1 owned drain(s), no dispatch marker, no config backup"
# SL8k-n the drain-start line is matched after one OPTIONAL timestamp token, colon form tolerated
sl_drf "t2 picked reqs/a.md" "t3 owned drain started: /review-pr x --until-mergeable @ b"
check "SL8k a colon-form drain start (legacy run files) ⇒ ok, 1 drain" "$(sl lane-drain-check "$SLD")" \
  "drain-guard: ok — 1 owned drain(s), no dispatch marker, no config backup"
sl_drf "picked reqs/a.md" "owned drain started — a @ b" "drain READY"
check "SL8l an untimestamped drain start is counted ⇒ ok, 1 drain" "$(sl lane-drain-check "$SLD")" \
  "drain-guard: ok — 1 owned drain(s), no dispatch marker, no config backup"
sl_drf "t2 picked reqs/a.md" "owned drain started — a @ b" "t4 owned drain started — a @ c"
check "SL8m one untimestamped + one timestamped plain drain ⇒ violation, 2 drains" "$(sl lane-drain-check "$SLD")" \
  "drain-guard: violation — 2 owned drain(s) after the last picked line (exactly 1 expected)"
sl_drf "t2 picked reqs/a.md" "t3 owned drain started: a @ b" "owned drain started (fix-now re-drain) — a @ c" "t5 owned drain started (fix-now re-drain) — a @ d"
check "SL8n fix-now re-drains still counted apart, timestamp optional (1 plain ok, 2 fix-now ⇒ violation)" "$(sl lane-drain-check "$SLD")" \
  "drain-guard: violation — 2 fix-now re-drains after the last picked line (at most 1)"
sl_drf "t2 picked reqs/a.md" "t3 owned drain started — a @ b"
# the marker is named by the DISPATCHER's own PR_HASH block (dispatch-pr-review.sh), run on the lane's PR URL
SL_HASHBLK="$(awk '/^PR_HASH=""$/ { on = 1 } on && /^MARKER=/ { exit } on' "$HERE/dispatch-pr-review.sh")"
SL_HASH="$(PR_URL="$SLPR" bash -c "$SL_HASHBLK"'
printf "%s" "$PR_HASH"')"
mkdir -p "$SLD/.supervisor/review-dispatch"; : > "$SLD/.supervisor/review-dispatch/$SL_HASH"
check "SL8f the dispatcher's marker for the lane PR (hash from dispatch-pr-review.sh's own block) ⇒ violation" \
  "$([ -n "$SL_HASHBLK" ] && echo blk):$(sl lane-drain-check "$SLD")" \
  "blk:drain-guard: violation — review-dispatch marker for $SLPR (a detached default drain was dispatched)"
rm -f "$SLD/.supervisor/review-dispatch/$SL_HASH"; : > "$SLD/.supervisor/review-dispatch/0123456789abcdef0123456789abcdef01234567"
: > "$SLD/.supervisor/automate/$PARS-L1.config-backup.json"
check "SL8g a config backup ⇒ violation (another PR's dispatch file is not this lane's marker)" "$(sl lane-drain-check "$SLD")" \
  "drain-guard: violation — config backup $PARS-L1.config-backup.json present (auto_review never restored)"
rm -f "$SLD/.supervisor/automate/$PARS-L1.config-backup.json"; rm -rf "$SLD/.supervisor/review-dispatch"
rm -f "$SLDR"
out="$(sl lane-drain-check "$SLD")"; rc=$?
check "SL8h an unreadable (absent) lane run file ⇒ unknown, exit 0 (fail SAFE, never ok)" "$rc:$out" "0:drain-guard: unknown — lane run file unreadable ($PARS-L1.md)"
check "SL8i not a lane ⇒ unknown" "$(sl lane-drain-check "$T/park/none")" "drain-guard: unknown — not a lane: $T/park/none"
sl_drf "t3 owned drain started — a @ b"
has "SL8j no picked line ⇒ unknown" "$(sl lane-drain-check "$SLD")" "drain-guard: unknown — no picked line"
rm -f "$SLDR"
# SL9 current-set refuses the ready_for_release park in a single_lane checkout (file byte-unchanged)
sl_crf() { printf '# Automate Run: %s\n\n## Status: running\n\n## Queue\n- [ ] reqs/a.md\n\n## Current\n- item: reqs/a.md | status: running | pr: null | branch: null\n- pause_reason: null\n\n## Progress\n- t0 picked reqs/a.md\n' "$2" > "$1"; }
SLC="$SLD/.supervisor/automate/$PARS-L1.md"; sl_crf "$SLC" "$PARS-L1"; SLC0="$(cksum < "$SLC")"
out="$(bash "$SC/automate-helpers.sh" current-set "$SLC" --item reqs/a.md --status ready_for_release --pr "$SLPR" 2>&1 >/dev/null)"; rc=$?
check "SL9 current-set --status ready_for_release in a single_lane lane ⇒ exit 1, file byte-unchanged, ONE stderr line naming single_lane" \
  "$rc:$(cksum < "$SLC"):$(printf '%s\n' "$out" | grep -c . | tr -d ' '):$(printf '%s' "$out" | grep -c 'single_lane' | tr -d ' ')" "1:$SLC0:1:1"
bash "$SC/automate-helpers.sh" current-set "$SLC" --pause-reason ready_for_release >/dev/null 2>&1; rc=$?
check "SL9b … --pause-reason ready_for_release (run-level form) refused too" "$rc:$(cksum < "$SLC")" "1:$SLC0"
out="$(bash "$SC/automate-helpers.sh" current-set "$SLC" --item reqs/a.md --status awaiting_merge --pr "$SLPR" --pause-reason awaiting_merge 2>&1)"; rc=$?
check "SL9c … the awaiting_merge park is written" "$rc:$out:$(grep -c "^- item: reqs/a.md | status: awaiting_merge | pr: $SLPR" "$SLC" | tr -d ' ')" "0:current-set: written:1"
SLN="$LRN/L1/.supervisor/automate/$PARN-L1.md"; sl_crf "$SLN" "$PARN-L1"
out="$(bash "$SC/automate-helpers.sh" current-set "$SLN" --item reqs/a.md --status ready_for_release --pause-reason ready_for_release 2>&1)"; rc=$?
check "SL9d an N>1 lane (no single_lane key) still writes ready_for_release" "$rc:$out" "0:current-set: written"
rm -f "$SLC" "$SLN"
# SL10 fleet-closeout on a `- parallel: 1` parent writes `fleet closeout: <lane> tokens TOTAL=<n>` BEFORE lane-remove
PARF=automate-2026-10-14-140000; RFF="$P/.supervisor/automate/$PARF.md"; LRF="$T/work/primary-lanes/$PARF"; sl_parent "$PARF" 1
PRF1="https://github.com/o/r/pull/141"
sl_lane() { # <parent_rf> <lanes_root> <n> <req> <pr> <status> — ae_lane, created as a SINGLE lane
  local id="$(basename "$1" .md)-L$3"
  run lane-create "$1" "$(tal_item "$3")" "$3" --parallel 1 >/dev/null; ABL="$2/L$3"; ABRF="$ABL/.supervisor/automate/$id.md"
  LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$ABL" --owner-command '/automate --parallel 1' >/dev/null; wait_gone "$ABL"
  mkdir -p "$ABL/$(dirname "$4")" "$ABL/.supervisor/jobs/done"
  printf '# req\n\n## Status: pending\n' > "$ABL/$4"
  printf '# brief\n- **Source requirement:** %s\n\n## Outcome\n- **PR:** %s\n' "$4" "$5" > "$ABL/.supervisor/jobs/done/2026-10-14-$id.md"
  printf '# Automate Run: %s\n\n## Status: paused\n\n## Source\n- backlog: lane\n\n## Run Config\n- limit: 1\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: %s | pr: %s | branch: feature/sl\n- pause_reason: %s\n\n## Progress\n- 2026-10-14T00:00:00Z drain READY\n' \
    "$id" "$4" "$4" "$6" "$5" "$6" > "$ABRF"
}
sl_lane "$RFF" "$LRF" 1 ".supervisor/requirements/t/sl1.md" "$PRF1" awaiting_merge; LF1="$ABL"
echo 4242 > "$LF1/.supervisor/sl-tokens"
out="$(AF_MERGED="$PRF1" LOOMWRIGHT_LANES_TOKEN_LEDGER="$T/sl-ledger.sh" tal_solo "$RFF" af fleet-closeout "$RFF")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "SL10 single-lane parent: the merged lane is closed out, checked off and removed (exit 0)" \
  "$rc:$([ -d "$LF1" ] && echo kept || echo removed):$(grep -c '^- \[x\] reqs/a.md$' "$RFF" | tr -d ' ')" "0:removed:1"
check "SL10b … the tokens line printed BEFORE the lane-remove line" \
  "$(printf '%s\n' "$out" | awk '$0 == "fleet-closeout: tokens — L1 TOTAL=4242" { t = NR } $0 ~ /^fleet-closeout: remove — L1 removed/ { r = NR } END { print (t && r && t < r) }')" 1
check "SL10c … and ONE parent ## Progress line carrying the lane's real TOTAL (read while its directory existed)" \
  "$(grep -cxF -- '- fleet closeout: L1 tokens TOTAL=4242' "$RFF" | tr -d ' ')" 1
check "SL10d … the next item stays queued under the kept lock" "$(printf '%s\n' "$out" | tail -n2 | head -n1)" \
  "fleet-closeout: lock kept — 1 Queue item(s) remain unchecked (the next wave runs under it)"
# single-lane mode frees its one slot at every close-out: the last line is the refill the same --resume owes
check "SL10d2 … and the LAST line names the refill of reqs/b.md (lanes.md \"Per-PR mode\" Refill)" \
  "$(printf '%s\n' "$out" | tail -n1 | sed 's/ — this --resume.*//')" "fleet-closeout: refill — 1 item(s) can start now and hold no lane: reqs/b.md"
check "SL10e fleet-closeout on the N>1 parent (AF above) wrote NO tokens line" "$(grep -c 'tokens TOTAL=' "$RF10" | tr -d ' ')" 0
# SL11 the merge watcher outlives the process that launched it (AC 8, owner decision 2). The launch line
# is READ from automate-merge-watch.sh's header (its documented source), never typed here; the leg runs it
# from a short-lived `bash -c` parent against a stub gh that reports OPEN, waits for that parent to exit,
# then delivers the hang-up a host's exit sends, and asserts the marker pid is alive and is the watcher.
cat > "$T/ws-gh" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in "pr view") [ -z "${WS_GH_LOG:-}" ] || echo poll >> "$WS_GH_LOG"
  echo '{"state":"OPEN","headRefOid":"abc","statusCheckRollup":[]}' ;; *) exit 1 ;; esac
EOF
chmod +x "$T/ws-gh"
ws_calls() { # <gh call log> — how many `gh pr view` polls the watcher has made (0 before the first)
  if [ -f "$1" ]; then wc -l < "$1" | tr -d ' '; else echo 0; fi
}
_ws_settled() { # <pid> <gh call log> <n> — the watcher is gone, or it has made <n> polls
  ! kill -0 "$1" 2>/dev/null || [ "$(ws_calls "$2")" -ge "$3" ]
}
ws_line() { # <merge-watch file> — the documented launch line (header + its continuation), placeholders kept
  awk 'index($0, "#   env -u CLAUDE_PID -u CLAUDECODE ") == 1 && / automate-merge-watch\.sh \\$/ {
         l = $0; sub(/^#   /, "", l); sub(/ \\$/, "", l); getline n; sub(/^#[ ]+/, "", n); print l " " n; exit }' "$1"
}
ws_sub() { # <text> <from> <to> — literal replace-all (values via ENVIRON, never awk -v)
  WS_T="$1" WS_F="$2" WS_R="$3" awk 'BEGIN { t = ENVIRON["WS_T"]; f = ENVIRON["WS_F"]; r = ENVIRON["WS_R"]; o = ""
    while ((i = index(t, f)) > 0) { o = o substr(t, 1, i - 1) r; t = substr(t, i + length(f)) } print o t }'
}
ws_leg() { # <merge-watch file the line is read from> <tag> — prints `alive` | `dead` | `parent-blocked` | `no-line` | `no-marker` | `unsettled`
  local src="$1" tag="$2" d rf cmd p i wp gl c0
  cmd="$(ws_line "$src")"; [ -n "$cmd" ] || { echo no-line; return 0; }
  d="$T/ws-$tag"; mkdir -p "$d/.supervisor/automate"; rf="$d/.supervisor/automate/ws-$tag.md"
  printf '# Automate Run: ws-%s\n\n## Current\n- item: reqs/a.md | status: awaiting_merge | pr: %s\n\n## Progress\n' "$tag" "$SLPR" > "$rf"
  cmd="$(ws_sub "$cmd" '"<runfile dir>/<run_id>.merge-watch.log"' "'$d/.supervisor/automate/ws-$tag.merge-watch.log'")"
  cmd="$(ws_sub "$cmd" '<runfile> <item> <pr_url>' "'$rf' reqs/a.md '$SLPR'")"
  cmd="$(ws_sub "$cmd" ' automate-merge-watch.sh ' " '$HERE/automate-merge-watch.sh' ")"
  gl="$d/gh-calls"
  # The host is launched with SIGHUP at its DEFAULT disposition (perl resets it, then execs): a shell cannot
  # un-ignore a signal it inherited ignored, so a suite started under nohup (or any HUP-ignoring parent)
  # passed that on to the watcher, the line WITHOUT nohup survived the hang-up too, and SL11c read `alive`.
  LOOMWRIGHT_GH_BIN="$T/ws-gh" WS_GH_LOG="$gl" LOOMWRIGHT_MERGE_WATCH_INTERVAL=1 \
    perl -e '$SIG{HUP} = "DEFAULT"; exec @ARGV or die "exec: $!"' bash -c "$cmd" </dev/null >/dev/null 2>&1 & p=$!
  # Condition waits with bounds that only a broken line reaches (5 s ones read `parent-blocked` / `no-marker`
  # on a loaded machine, where a fork and a file write can take seconds).
  WAIT_LIB_WHAT="the launch host to return" wait_for_cmd 30 eval '! kill -0 "$p"' 2>/dev/null
  if kill -0 "$p" 2>/dev/null; then pkill -TERM -P "$p" 2>/dev/null; kill -TERM "$p" 2>/dev/null; wait "$p" 2>/dev/null; echo parent-blocked; return 0; fi
  wait "$p" 2>/dev/null
  WAIT_LIB_WHAT="the watcher's marker" wait_for_cmd 30 test -s "$d/.supervisor/automate/ws-$tag.merge-watch" 2>/dev/null
  wp="$(awk -F'\t' '$1 == "pid" { print $2 }' "$d/.supervisor/automate/ws-$tag.merge-watch" 2>/dev/null)"
  [ -n "$wp" ] || { echo no-marker; return 0; }
  kill -HUP "$wp" 2>/dev/null   # the hang-up a host's exit delivers to what it started
  # Wait on a CONDITION, never a fixed time: the watcher dies (the hang-up took) or makes two more polls
  # counted AFTER the kill — a command boundary and a full interruptible nap lie between them, where its
  # `trap 'exit 0' HUP` would already have run — so `alive` below cannot pass before the signal acted.
  # A deadline miss with the watcher alive but not polling is `unsettled`, red for both SL11b and SL11c.
  c0="$(ws_calls "$gl")"
  if ! wait_for_cmd 20 _ws_settled "$wp" "$gl" "$((c0 + 2))" 2>/dev/null; then
    echo unsettled
  elif kill -0 "$wp" 2>/dev/null && case "$(ps -ww -p "$wp" -o command= 2>/dev/null)" in *automate-merge-watch.sh*" $SLPR"*) true ;; *) false ;; esac; then
    echo alive
  else echo dead; fi
  kill -TERM "$wp" 2>/dev/null   # stop it (its trap removes the marker) — nothing may leak into the piped suite
  i=0; while kill -0 "$wp" 2>/dev/null && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
  kill -KILL "$wp" 2>/dev/null; return 0
}
check "SL11 the documented launch line is found in the automate-merge-watch.sh header" \
  "$(ws_line "$HERE/automate-merge-watch.sh" | grep -c '^env -u CLAUDE_PID -u CLAUDECODE nohup bash automate-merge-watch.sh <runfile> <item> <pr_url> </dev/null >"<runfile dir>/<run_id>.merge-watch.log" 2>&1 &$' | tr -d ' ')" 1
check "SL11b a watcher launched with that line outlives its parent and the hang-up (marker pid alive, ps shows the watcher + pr_url)" \
  "$(ws_leg "$HERE/automate-merge-watch.sh" real)" alive
# mutation control: the same leg on a header whose launch line lost `nohup` must report the watcher dead
sed 's/^#   env -u CLAUDE_PID -u CLAUDECODE nohup bash automate-merge-watch.sh \\$/#   env -u CLAUDE_PID -u CLAUDECODE bash automate-merge-watch.sh \\/' "$HERE/automate-merge-watch.sh" > "$T/ws-nonohup.sh"
if cmp -s "$HERE/automate-merge-watch.sh" "$T/ws-nonohup.sh"; then bad "SL11c mutant (nohup removed) not built"
else check "SL11c mutation control: the line without nohup ⇒ the watcher dies with the hang-up (SL11b would be red)" "$(ws_leg "$T/ws-nonohup.sh" nonohup)" dead; fi

# ---- AG: wave-plan is READ-ONLY (A4) + the no-new-merge-path guards (A3) + mutation control ----------
PARENT12=automate-2026-10-10-150000; RF12P="$P/.supervisor/automate/$PARENT12.md"; LR12="$T/work/primary-lanes/$PARENT12"
printf '# Automate Run: %s\n\n## Queue\n- [ ] reqs/a.md\n- [ ] reqs/b.md\n\n## Current\n- item: null | status: null\n- wave: 2 | items: reqs/b.md, reqs/a.md\n\n## Progress\n' "$PARENT12" > "$RF12P"
PR121="https://github.com/o/r/pull/121"; PR122="https://github.com/o/r/pull/122"
ae_lane "$RF12P" "$LR12" 1 ".supervisor/requirements/t/ag1.md" "$PR121" ready_for_release; L121="$ABL"
run lane-create "$RF12P" "$(tal_item 2)" 2 >/dev/null; L122="$LR12/L2"
printf '# Automate Run: %s-L2\n\n## Status: paused\n\n## Queue\n- [ ] reqs/b.md\n\n## Current\n- item: reqs/b.md | status: ready_for_release | pr: %s | branch: feature/b\n- pause_reason: ready_for_release\n\n## Progress\n' \
  "$PARENT12" "$PR122" > "$L122/.supervisor/automate/$PARENT12-L2.md"
ag_state() { # every ref + the working tree (status + content checksums) of the primary and both lanes
  local d; for d in "$P" "$L121" "$L122"; do git -C "$d" for-each-ref; git -C "$d" status --porcelain --untracked-files=all; lane_sum "$d"; done 2>&1 | cksum
}
: > "$T_AFGH"; AG0="$(ag_state)"
out="$(AF_NOHEAD="$PR121" af wave-plan "$RF12P")"; rc=$?
SHA122="$(printf '%040d' 122)"
check "AG1 wave-plan prints the operator's commands in planner order (exit 0)" "$rc
$out" "0
# wave-plan: $PARENT12 wave 2 (from ## Current) — READ-ONLY: nothing below was run; the operator runs it
git fetch origin
git checkout -b wave/$PARENT12-w2 origin/main
git merge --no-ff $SHA122 -m \"Merge lane L2 (reqs/b.md) PR #122\"
# L1: head unreadable — resolve before integrating
bash scripts/ci-local.sh
# run this project's release step
git push -u origin wave/$PARENT12-w2
gh pr create --base main --head wave/$PARENT12-w2
# overlap — NOT-RUN — L2 PR #122 diff unreadable
# Conflict rules (Part S):
#   - a marker-only conflict is resolved in the merge commit itself (wave-build: edit its conflict pack, then --resolved)
#   - a conflict on a generated file is regenerated, never hand-resolved:
#     re-run its generator on the merged tree and commit the result
#   - anything larger (the two sides contradict) is the owner's ONE AUT-CONFLICT question
#   - never rewrite or push a lane branch
#   - a lane broken on the wave branch is fixed on its own PR, and its new head is re-merged"
check "AG2 GUARD: every ref and the working tree of the primary and the lanes are byte-identical after it" "$(ag_state)" "$AG0"
check "AG2b … and its only gh calls were pr view / pr diff reads" "$(grep -vcE '^gh pr (view|diff) ' "$T_AFGH" | tr -d ' ')" 0
mkdir -p "$P/scripts"; printf '#!/usr/bin/env bash\n' > "$P/scripts/bump-version.sh"
out="$(af wave-plan "$RF12P" --wave-branch release/w2)"
has "AG3 a repo with scripts/bump-version.sh gets it as the release step" "$out" "
bash scripts/bump-version.sh
"
has "AG3b --wave-branch names the branch" "$out" "git checkout -b release/w2 origin/main"
has "AG3c … both lanes merged by their exact head sha" "$out" "git merge --no-ff $(printf '%040d' 121) -m \"Merge lane L1 (reqs/a.md) PR #121\""
rm -rf "$P/scripts"
out="$(af wave-plan "$RF11")"
check "AG3d no ## Current wave line ⇒ the lane table order, wave 1" "$(printf '%s\n' "$out" | sed -n '1p;3,4p')" \
  "# wave-plan: $PARENT11 wave 1 (no ## Current wave items — lane table order) — READ-ONLY: nothing below was run; the operator runs it
git checkout -b wave/$PARENT11-w1 origin/main
git merge --no-ff $(printf '%040d' 111) -m \"Merge lane L1 (reqs/a.md) PR #111\""
sed 's/^- wave: 2 | items: reqs\/b.md, reqs\/a.md$/- wave: 3 | items: reqs\/zzz.md/' "$RF12P" > "$T/ag.rf"; cp "$RF12P" "$T/ag.rf.keep"; mv "$T/ag.rf" "$RF12P"
check "AG3e a wave item with no lane is named and skipped" "$(af wave-plan "$RF12P" | sed -n 4p)" "# reqs/zzz.md: no lane in $PARENT12.lanes — skipped"
mv "$T/ag.rf.keep" "$RF12P"
out="$(af wave-plan "$RF12P" --wave-branch 'bad..name')"; rc=$?
check "AG4 an invalid wave branch name is refused (exit 1)" "$rc:$(printf '%s' "$out" | grep -c "^wave-plan: refused — 'bad..name' is not a valid branch name" | tr -d ' ')" "1:1"
check "AG4b helpers dispatches wave-plan and fleet-closeout to automate-lanes.sh" \
  "$(bash "$HERE/automate-helpers.sh" wave-plan 2>&1 | grep -c '^wave-plan: refused — ' | tr -d ' '):$(bash "$HERE/automate-helpers.sh" fleet-closeout 2>&1 | grep -cxF 'automate-lanes: usage: fleet-closeout <parent_runfile>' | tr -d ' ')" \
  "1:1"
# AG5 mutation control: a wave-plan that writes ONE ref (the wave branch) must fail the AG2 guard.
sed 's|^  echo "git checkout -b \$wb origin/\$base"$|&; git -C "$primary" branch "$wb" "refs/remotes/origin/$base" >/dev/null 2>\&1|' "$SB" > "$MUT/automate-lanes.sh"
if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then ok "AG5a mutant valid (non-empty, differs, bash -n)"; else bad "AG5a mutant invalid"; fi
AF_NOHEAD="$PR121" REMOTE11="$T/remote-af" LOOMWRIGHT_GH_BIN="$T/af-gh" bash "$MUT/automate-lanes.sh" wave-plan "$RF12P" >/dev/null 2>&1
if [ "$(ag_state)" != "$AG0" ]; then ok "AG5b mutation (wave-plan writes a ref) fails the read-only guard"; else bad "AG5b mutation control did not trip"; fi
git -C "$P" branch -D "wave/$PARENT12-w2" >/dev/null 2>&1
check "AG5c … the mutant's ref removed again" "$(ag_state)" "$AG0"
# AG6 A3/A4 static guards: no executable merge / push / gate-eval in automate-lanes.sh — the only hits
# are comments, the deny-list lines that NAME the tokens, and wave-plan's printed strings.
ag_exec_hits() { grep -nE 'gh pr merge|gate-eval|git( -C [^ ]+)? (merge|push)( |$)' "$1" \
  | grep -vE '^[0-9]+:[[:space:]]*#' | grep -vE 'LANE_DISALLOWED_FIXED=|disallow="|echo "git |printf .git merge'; }
check "AG6 automate-lanes.sh has no executable gh pr merge / gate-eval / git merge / git push" "$(ag_exec_hits "$SB")" ""
awk '{ print } /^lanes_wave_plan\(\) \{$/ { print "  git -C \"$LP_PRIMARY\" push origin HEAD >/dev/null 2>&1" }' "$SB" > "$MUT/automate-lanes.sh"
if [ -s "$MUT/automate-lanes.sh" ] && ! cmp -s "$SB" "$MUT/automate-lanes.sh" && bash -n "$MUT/automate-lanes.sh"; then ok "AG6a mutant valid (non-empty, differs, bash -n)"; else bad "AG6a mutant invalid"; fi
check "AG6b mutation (an executable git push) is caught by the static guard" "$(ag_exec_hits "$MUT/automate-lanes.sh" | wc -l | tr -d ' ')" 1
# ag7_callers <scripts dir> — how many sequential-loop files name fleet-closeout / wave-plan; reads
# automate-trail.sh AND its automate-trail.d/ modules (the trail code moved there, automate-speed/19)
ag7_callers() { grep -lE 'fleet-closeout|wave-plan' "$1"/automate-helpers.d/*.sh "$1/automate-trail.sh" "$1"/automate-trail.d/*.sh "$1/automate-dismissed.sh" 2>/dev/null | wc -l | tr -d ' '; }
check "AG7 A5: no sequential-loop script calls fleet-closeout or wave-plan (only the helpers dispatch arm)" \
  "$(ag7_callers "$HERE"):$(grep -cE '^ +fleet-closeout\|wave-plan\|lane-base-check\) exec bash "\$\(dirname "\$0"\)/automate-lanes.sh"' "$HERE/automate-helpers.sh" | tr -d ' ')" "0:1"
# AG7a planted violation: a fleet-closeout call in one automate-trail.d/ MODULE (scratch copy) is counted
mkdir -p "$MUT/ag7"; cp -R "$HERE/automate-helpers.d" "$HERE/automate-trail.d" "$HERE/automate-trail.sh" "$HERE/automate-dismissed.sh" "$MUT/ag7/"
printf '%s\n' '  bash "$HERE/automate-lanes.sh" fleet-closeout "$rf"' >> "$MUT/ag7/automate-trail.d/sweep.sh"
if ! cmp -s "$HERE/automate-trail.d/sweep.sh" "$MUT/ag7/automate-trail.d/sweep.sh"; then ok "AG7a module mutant valid (differs)"; else bad "AG7a module mutant invalid"; fi
check "AG7b mutation (a fleet-closeout call in automate-trail.d/sweep.sh) is caught by AG7's input" "$(ag7_callers "$MUT/ag7")" "1"

# ---- AI: gate opt-out carry (lane-guardrails part 3) ---------------------------------------------------
# A lane launched WITH the test-integrity guard's opt-out inherits it; a resume run from an environment
# that lacks it would silently have the guard block the lane. The FACT is recorded coordinator-side at
# first launch; every resume path refuses (exit 3, no spawn, nothing in the lane) until the owner re-runs
# with it set or passes --without-gate-optout. The opt-out is never ADDED to a resume's environment.
PARENT6=automate-2026-10-11-150000; RF6="$P/.supervisor/automate/$PARENT6.md"; LR6="$T/work/primary-lanes/$PARENT6"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT6" > "$RF6"
for n in 1 2 3; do run lane-create "$RF6" "$(tal_item "$n")" "$n" --parallel 3 >/dev/null; done
L61="$LR6/L1"; L62="$LR6/L2"; L63="$LR6/L3"; TABLE6="$P/.supervisor/automate/$PARENT6.lanes"
OF61="$P/.supervisor/automate/$PARENT6.L1.gate-optout"; OF63="$P/.supervisor/automate/$PARENT6.L3.gate-optout"
OPT_ON="LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1"
lenv() { grep '^ENV' "$STUB_LOG" | tail -1 | sed 's/.* OPTOUT=//'; }
LJ61="$(cat "$L61/.supervisor/lane.json")"
n6="$(claude_calls)"
out="$(env "$OPT_ON" LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-launch "$L61" --owner-command "$OWN" 2>&1)"; rc=$?
wait_gone "$L61"
check "AI1 first launch with the opt-out set launches (and the lane inherits it)" "$rc:$(( $(claude_calls) - n6 )):$(lenv)" "0:1:1"
check "AI1b the FACT is recorded coordinator-side (no value)" "$(cut -f1 "$OF61" 2>/dev/null):$(grep -c 'LOOMWRIGHT\|=1' "$OF61" 2>/dev/null | tr -d ' ')" "gate_optout_at_launch:0"
check "AI1c … never in the lane: lane.json byte-identical, no opt-out file under the lane" \
  "$([ "$(cat "$L61/.supervisor/lane.json")" = "$LJ61" ] && echo same):$(find "$L61" -name '*optout*' | wc -l | tr -d ' ')" "same:0"
mkdir -p "$L61/.supervisor/automate"; printf '# Automate Run: %s-L1 — reqs/a.md\n' "$PARENT6" > "$L61/.supervisor/automate/$PARENT6-L1.md"
ai_blocked="lane-launch: BLOCKED — L1 — launched with the test-integrity guard's opt-out; this resume's environment lacks it — re-run the same command with it set, or add --without-gate-optout to resume without it — need the owner"
n6="$(claude_calls)"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$L61" --owner-command "/automate --resume $PARENT6" --continue)"; rc=$?
check "AI2 --continue without the opt-out ⇒ BLOCKED exit 3, the exact line, no spawn" "$rc:$(printf '%s\n' "$out" | head -1):$(( $(claude_calls) - n6 ))" "3:$ai_blocked:0"
check "AI2b … the table reads blocked_launch with the reason; the fact is kept" \
  "$(awk -F'\t' '$1 == "L1" { print $8 "|" $10 }' "$TABLE6"):$([ -e "$OF61" ] && echo kept)" \
  "blocked_launch|launched with the test-integrity guard's opt-out; this resume's environment lacks it:kept"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$L61" --owner-command "/automate --resume $PARENT6" --resume-run "$PARENT6-L1")"; rc=$?
check "AI3 --resume-run without the opt-out ⇒ BLOCKED exit 3, no spawn" "$rc:$(( $(claude_calls) - n6 ))" "3:0"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=true run lane-launch "$L61" --owner-command "/automate --resume $PARENT6" --continue)"; rc=$?
check "AI3b a value other than 1 is the guard's 'unset' too ⇒ BLOCKED" "$rc:$(( $(claude_calls) - n6 ))" "3:0"
out="$(env "$OPT_ON" LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-launch "$L61" --owner-command "/automate --resume $PARENT6" --continue 2>&1)"; rc=$?
wait_gone "$L61"
check "AI4 the same resume WITH the opt-out set ⇒ resumes, the lane runs with it (inherited)" "$rc:$(( $(claude_calls) - n6 )):$(lenv)" "0:1:1"
check "AI4b … and the fact stays recorded" "$([ -e "$OF61" ] && echo kept || echo gone)" kept
n6="$(claude_calls)"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$L61" --owner-command "/automate --resume $PARENT6" --continue --without-gate-optout)"; rc=$?
wait_gone "$L61"
check "AI5 --without-gate-optout resumes without it (never added)" "$rc:$(( $(claude_calls) - n6 )):$(lenv)" "0:1:unset"
check "AI5b … and clears the recorded fact" "$([ -e "$OF61" ] && echo kept || echo gone)" gone
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$L61" --owner-command "/automate --resume $PARENT6" --continue)"; rc=$?
wait_gone "$L61"
check "AI6 fact cleared ⇒ a resume without the opt-out is unchanged (launches)" "$rc:$(( $(claude_calls) - n6 ))" "0:2"
# AI7 --without-gate-optout given while the environment HAS it: dropped from the spawn, nothing recorded.
n6="$(claude_calls)"
out="$(env "$OPT_ON" LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-launch "$L62" --owner-command "$OWN" --without-gate-optout 2>&1)"; rc=$?
wait_gone "$L62"
check "AI7 a first launch with --without-gate-optout drops it from the lane's env and records nothing" \
  "$rc:$(lenv):$([ -e "$P/.supervisor/automate/$PARENT6.L2.gate-optout" ] && echo recorded || echo none)" "0:unset:none"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-launch "$L62" --owner-command "/automate --resume $PARENT6" --continue)"; rc=$?
wait_gone "$L62"
check "AI7b recorded = unset ⇒ resumes exactly as before" "$rc" 0
# AI8 lane-answer: the refusal keeps the owner's validated answer pending (never lost), like HELD.
out="$(env "$OPT_ON" LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-launch "$L63" --owner-command "$OWN" 2>&1)"; wait_gone "$L63"
zq "$L63" toolu_ai1 sess-ai1
PF63="$P/.supervisor/automate/$PARENT6.L3.answer-pending.json"; AF63="$L63/.supervisor/inbox/answers/toolu_ai1.json"
n6="$(claude_calls)"
out="$(printf '%s' '{"answers":{"0":"Red","1":"A,B"}}' | LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-answer "$L63" toolu_ai1 --owner-command "$OWN" --via test --answered-by "manager;x" 2>&1)"; rc=$?
check "AI7c a malformed --answered-by on a lane question ⇒ refused exit 1, nothing pending or written" \
  "$rc:$([ -e "$PF63" ] && echo pending || echo none):$([ -e "$AF63" ] && echo written || echo none):$(( $(claude_calls) - n6 ))" "1:none:none:0"
out="$(printf '%s' '{"answers":{"0":"Red","1":"A,B"},"note":"keep it small"}' | LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-answer "$L63" toolu_ai1 --owner-command "$OWN" --via test 2>&1)"; rc=$?
check "AI8 lane-answer without the opt-out ⇒ BLOCKED exit 3, no spawn, nothing written into the lane" \
  "$rc:$(printf '%s\n' "$out" | head -1):$(( $(claude_calls) - n6 )):$([ -e "$AF63" ] && echo written || echo none)" \
  "3:${ai_blocked/— L1 —/— L3 —}:0:none"
check "AI8b … the validated answer is KEPT pending (answers, note, via)" \
  "$(jq -c '[.tool_use_id, .answers["0"], .answers["1"], .note, .via]' "$PF63" 2>/dev/null)" '["toolu_ai1","Red","A,B","keep it small","test"]'
has "AI8c … and the line says how to deliver it" "$out" "deliver it with the opt-out set, or with --without-gate-optout"
check "AI8d lane-status shows the lane as answer_pending" "$(bash "$S" lane-status "$RF6" --json 2>/dev/null | jq -r '.lanes[] | select(.lane == "L3") | .state')" answer_pending
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-answer "$L63" --deliver-pending --owner-command "/automate --resume $PARENT6" --answered-by manager 2>&1)"; rc=$?
check "AI8e --deliver-pending with --answered-by ⇒ refused exit 1, the answer still pending, nothing in the lane" \
  "$rc:$([ -s "$PF63" ] && echo kept || echo gone):$([ -e "$AF63" ] && echo written || echo none):$(( $(claude_calls) - n6 ))" "1:kept:none:0"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-answer "$L63" --deliver-pending --owner-command "/automate --resume $PARENT6")"; rc=$?
check "AI9 --deliver-pending without the opt-out ⇒ BLOCKED, the answer still pending, nothing in the lane" \
  "$rc:$([ -s "$PF63" ] && echo kept || echo gone):$([ -e "$AF63" ] && echo written || echo none):$(( $(claude_calls) - n6 ))" "3:kept:none:0"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 run lane-answer "$L63" --deliver-pending --owner-command "/automate --resume $PARENT6" --without-gate-optout)"; rc=$?
wait_gone "$L63"
check "AI9b --deliver-pending --without-gate-optout delivers: answer file written, pending gone, fact cleared, env unset" \
  "$rc:$(jq -c '[.answers["Which color?"], .note]' "$AF63" 2>/dev/null):$([ -e "$PF63" ] && echo kept || echo gone):$([ -e "$OF63" ] && echo kept || echo gone):$(lenv)" \
  '0:["Red","keep it small"]:gone:gone:unset'
check "AI9c … one spawn, resuming the deferred session" "$(( $(claude_calls) - n6 )):$(grep '^ARGS' "$STUB_LOG" | tail -1 | grep -c '\[--resume\] \[sess-ai1\]' | tr -d ' ')" "1:1"
check "AI10 the opt-out's name never reaches a lane file (lane.json, inbox, settings)" \
  "$(grep -rl 'ALLOW_GATE_CONFIG_EDITS\|gate-optout\|gate_optout' "$L61/.supervisor" "$L63/.supervisor" "$L61/.claude" 2>/dev/null | wc -l | tr -d ' ')" 0

# ---- AO: AUT-OPTOUT, the owner-only gate opt-out question (live case: run automate-2026-12-17-202218, lane L7) ----
# The lane's driver asks AUT-OPTOUT before its Supervisor phase when the item names a guarded file and the launch
# lacks the opt-out. lane-answer carries out `Relaunch with the opt-out` itself: the delivering resume gets
# LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 in THAT child's environment only (never the launcher's, never a file), so the
# next resume runs without it and is not BLOCKED for lacking it. No one but the owner answers it.
PARENT7=automate-2026-12-19-120000; RF7="$P/.supervisor/automate/$PARENT7.md"; LR7="$T/work/primary-lanes/$PARENT7"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENT7" > "$RF7"
for n in 1 2; do run lane-create "$RF7" "$(tal_item "$n")" "$n" --parallel 2 >/dev/null; done
L71="$LR7/L1"; L72="$LR7/L2"
OQ='[{"question":"This item has to edit files the test-integrity guard protects (loomwright/hooks/hooks.json)…","header":"AUT-OPTOUT","multiSelect":false,"options":[{"label":"Relaunch with the opt-out","description":"x"},{"label":"Go on without it","description":"y"},{"label":"Abort the item","description":"z"}]}]'
oq() { # <lane_dir> <tool_use_id> <session> — the lane parked on its driver's AUT-OPTOUT ask (deferred)
  jq -n -c --argjson q "$OQ" --arg id "$2" '{id: $id, asked_at: "2026-12-19T03:55:49Z", questions: $q}' > "$1/.supervisor/inbox/questions/$2.json"
  jq -n -c --argjson q "$OQ" --arg id "$2" --arg s "$3" '{type: "result", subtype: "success", stop_reason: "tool_deferred", session_id: $s, deferred_tool_use: {id: $id, input: {questions: $q}}}' >> "$(dirname "$1")/$(basename "$1").stream.log"
}
for l in "$L71" "$L72"; do out="$(LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-launch "$l" --owner-command "$OWN" 2>&1)"; wait_gone "$l"; done
oq "$L71" toolu_ao1 sess-ao1; oq "$L72" toolu_ao2 sess-ao2
AF71="$L71/.supervisor/inbox/answers/toolu_ao1.json"; AF72="$L72/.supervisor/inbox/answers/toolu_ao2.json"
OF71="$P/.supervisor/automate/$PARENT7.L1.gate-optout"
# AO1 the inbox carries the code, the owner-only marks and the fixed option ids (a host never matches label text)
check "AO1 --inbox --json: AUT-OPTOUT with owner_only = every option and option_ids in options order" \
  "$(bash "$S" lane-status "$RF7" --inbox --json 2>/dev/null | jq -c '[.questions[] | select(.tool_use_id == "toolu_ao1") | [.header, .owner_only, .option_ids]][0]')" \
  '["AUT-OPTOUT",["Relaunch with the opt-out","Go on without it","Abort the item"],["relaunch_with_optout","go_on_without","abort_item"]]'
# AO2 auto-answer paths refuse it: --answered-by anyone but the owner, or a typed answer
n7="$(claude_calls)"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-answer "$L71" toolu_ao1 --owner-command "$OWN" --via studio --answered-by "manager, auto mode" --answer "Go on without it" 2>&1)"; rc=$?
check "AO2 --answered-by a host's agent on AUT-OPTOUT ⇒ refused exit 1 (owner-only), nothing written, no spawn" \
  "$rc:$(printf '%s\n' "$out" | grep -c 'AUT-OPTOUT is owner-only' | tr -d ' '):$([ -e "$AF71" ] && echo written || echo none):$(( $(claude_calls) - n7 ))" "1:1:none:0"
out="$(printf '%s' '{"other":{"0":"stop here"}}' | LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-answer "$L71" toolu_ao1 --owner-command "$OWN" --via studio --answered-by owner 2>&1)"; rc=$?
check "AO2b a typed answer on AUT-OPTOUT ⇒ refused exit 1, nothing written" \
  "$rc:$([ -e "$AF71" ] && echo written || echo none):$(( $(claude_calls) - n7 ))" "1:none:0"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-answer "$L71" toolu_ao1 --owner-command "$OWN" --answered-by owner --answer "Relaunch with the opt-out" --without-gate-optout 2>&1)"; rc=$?
check "AO2c Relaunch with the opt-out together with --without-gate-optout ⇒ refused exit 1, nothing written" \
  "$rc:$([ -e "$AF71" ] && echo written || echo none):$(( $(claude_calls) - n7 ))" "1:none:0"
out="$(LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-answer "$L71" toolu_ao1 --owner-command "$OWN" --via studio-manager --answer "Go on without it" 2>&1)"; rc=$?
check "AO2d an answer on AUT-OPTOUT that does not say who chose ⇒ refused exit 1 (never taken as the owner's), nothing written, no spawn" \
  "$rc:$(printf '%s\n' "$out" | grep -c 'add --answered-by owner when the owner chose' | tr -d ' '):$([ -e "$AF71" ] && echo written || echo none):$(( $(claude_calls) - n7 ))" "1:1:none:0"
# AO2e/AO2f an answer KEPT for later (the machine was busy) is held to the same rule when it is delivered: one that
# does not say the owner gave it (kept by an older version, or another's) is thrown away and the question asked again
PF71="$P/.supervisor/automate/$PARENT7.L1.answer-pending.json"
ao_kept() { # <jq edit of the kept answer> — keep the owner's answer, edit who gave it, deliver
  local kept
  STUB_LOAD=busy bash "$S" lane-answer "$L71" toolu_ao1 --owner-command "$OWN" --answered-by owner --answer "Relaunch with the opt-out" >/dev/null 2>&1
  kept="$(jq -r '.answered_by' "$PF71" 2>/dev/null)"
  jq -c "$1" "$PF71" > "$T/ao-kept.json" && cp "$T/ao-kept.json" "$PF71"
  out="$(LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-answer "$L71" --deliver-pending --owner-command "$OWN" 2>&1)"; rc=$?
  wait_gone "$L71"
  printf '%s:%s:%s:%s:%s:%s:%s' "$kept" "$rc" "$(printf '%s\n' "$out" | grep -c 'the kept answer does not say the owner gave it' | tr -d ' ')" \
    "$([ -e "$PF71" ] && echo kept || echo gone)" "$([ -e "$AF71" ] && echo written || echo none)" "$(( $(claude_calls) - n7 ))" \
    "$(bash "$S" lane-status "$RF7" --inbox --json 2>/dev/null | jq '[.questions[] | select(.tool_use_id == "toolu_ao1")] | length')"
}
check "AO2e a kept answer that does not say who gave it ⇒ --deliver-pending refuses, discards it, writes and starts nothing, the question is asked again" \
  "$(ao_kept 'del(.answered_by)')" "owner:1:1:gone:none:0:1"
check "AO2f a kept answer another gave ⇒ the same" \
  "$(ao_kept '.answered_by = "manager, auto mode"')" "owner:1:1:gone:none:0:1"
# AO3 the relaunch answer: ONE spawn resuming the parked session, the opt-out in that child's env only
out="$(env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-answer "$L71" toolu_ao1 --owner-command "$OWN" --via test --answered-by owner --answer "Relaunch with the opt-out" 2>&1)"; rc=$?
wait_gone "$L71"
check "AO3 Relaunch with the opt-out ⇒ one resume of the parked session with the opt-out set in the child" \
  "$rc:$(( $(claude_calls) - n7 )):$(lenv):$(grep '^ARGS' "$STUB_LOG" | tail -1 | grep -c '\[--resume\] \[sess-ao1\]' | tr -d ' '):$(jq -r '.answers[]' "$AF71" 2>/dev/null)" \
  "0:1:1:1:Relaunch with the opt-out"
check "AO3b … not stored: no .gate-optout fact, nothing under the lane names the variable" \
  "$([ -e "$OF71" ] && echo recorded || echo none):$(grep -rl 'ALLOW_GATE_CONFIG_EDITS\|gate-optout\|gate_optout' "$L71/.supervisor/lane.json" "$L71/.supervisor/inbox/answers" 2>/dev/null | wc -l | tr -d ' ')" "none:0"
check "AO3c … one progress-append on the coordinator run file says it was set for that launch only" \
  "$(grep -F "helpers progress-append $RF7 " "$HELPERS_LOG" | grep -c "gate opt-out: L1 relaunched once with the opt-out (owner answered AUT-OPTOUT via test); not stored" | tr -d ' ')" 1
# AO4 a later resume of the same lane does not carry it, and is not BLOCKED for lacking it
n7="$(claude_calls)"
out="$(env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-launch "$L71" --owner-command "/automate --resume $PARENT7" --continue 2>&1)"; rc=$?
wait_gone "$L71"
check "AO4 a later --continue resume ⇒ launches without the opt-out (not carried, not BLOCKED)" "$rc:$(( $(claude_calls) - n7 )):$(lenv)" "0:1:unset"
# AO5 the other answers carry nothing: Go on without it resumes without the opt-out
out="$(env -u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS LOOMWRIGHT_LANE_RECHECK_S=0 bash "$S" lane-answer "$L72" toolu_ao2 --owner-command "$OWN" --via test --answered-by owner --answer "Go on without it" 2>&1)"; rc=$?
wait_gone "$L72"
check "AO5 Go on without it ⇒ the resume runs without the opt-out, no gate opt-out line" \
  "$rc:$(lenv):$(grep -c 'gate opt-out: L2' "$HELPERS_LOG" | tr -d ' ')" "0:unset:0"

# ---- AF15-AF19: dismissed follow-ups (close-out leftover marker, mode-off finalize, lock read-back,
# wave-branch character class, the regenerate rule) -----------------------------------------------------
# AF15 a merged lane whose re-run closeout left a step undone (its requirement unwritable ⇒ the done stamp
# is skipped) is the human's: the marker is written, fleet-closeout never checks it off nor removes it, and
# lane-remove refuses it; once the owner fixes it by hand and removes the marker, the next call removes it.
PARENT19=automate-2026-10-12-100000; RF19="$P/.supervisor/automate/$PARENT19.md"; LR19="$T/work/primary-lanes/$PARENT19"
printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- parallel: 2\n\n## Queue\n- [ ] reqs/a.md\n\n## Current\n- item: null | status: null\n- wave: 1 | items: reqs/a.md\n\n## Progress\n' "$PARENT19" > "$RF19"
bash "$HERE/run-lock.sh" acquire --owner "automate-lanes:$PARENT19" --root "$P" >/dev/null 2>&1
PR191="https://github.com/o/r/pull/191"; RQ191=".supervisor/requirements/t/af19.md"
ae_lane "$RF19" "$LR19" 1 "$RQ191" "$PR191" awaiting_merge; L191="$ABL"
LO191="$L191/.supervisor/automate/$PARENT19-L1.closeout-leftover"
chmod 444 "$L191/$RQ191"
out="$(AF_MERGED="$PR191" af fleet-closeout "$RF19")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
# line 1 is closeout-settle's human summary (cut at 200 chars); fleet-closeout's line names the whole salvage
# command from the marker's first row.
AF15_L1="stamp $RQ191 — the requirement is not stamped done; to salvage: bash automate-helpers.sh closeout"
AF15_RF="$L191/.supervisor/automate/$PARENT19-L1.md"
check "AF15 a close-out leftover in the backstop ⇒ the marker exists, line 1 settle's summary (kind, why, salvage command)" \
  "$([ -f "$LO191" ] && case "$(head -1 "$LO191")" in "$AF15_L1 "*) echo "line 1 starts: $AF15_L1" ;; *) head -1 "$LO191" ;; esac):$(awk -F'\t' 'NR == 2 { print $5 ":" $6 }' "$LO191" 2>/dev/null)" \
  "line 1 starts: $AF15_L1:stamp:skipped — requirement not writable"
has "AF15b … fleet-closeout reports it as the human's, naming the leftover, why, the whole salvage command and the marker" "$out" \
  "fleet-closeout: human — L1 closeout leftover: $AF15_L1 $AF15_RF $RQ191 $PR191 — fix it by hand, then remove the marker $LO191"
check "AF15c … exit 0, the item NOT checked off, the lane kept, no backstop/closed-out line" \
  "$rc:$(grep -c '^- \[ \] reqs/a.md$' "$RF19" | tr -d ' '):$([ -d "$L191" ] && echo kept):$(printf '%s\n' "$out" | grep -c 'fleet-closeout: backstop — L1\|check-off — L1\|remove — L1' | tr -d ' ')" "0:1:kept:0"
out="$(AF_MERGED="$PR191" af fleet-closeout "$RF19")"; rc=$?
check "AF15d a re-run (the lane now finalized) still reports the marker first and checks nothing off" \
  "$rc:$(printf '%s\n' "$out" | grep -cF "fleet-closeout: human — L1 closeout leftover: $AF15_L1" | tr -d ' '):$(grep -c '^- \[ \] reqs/a.md$' "$RF19" | tr -d ' '):$([ -d "$L191" ] && echo kept)" "0:1:1:kept"
# AF15d2: the 200-char cut landing INSIDE "; to salvage: " (line 1 ends "…; to sa") ⇒ the partial literal is
# dropped and the whole command appended once — never "…; to sa; to salvage: <cmd>".
cp "$LO191" "$LO191.bak"
AF15E_C8="$(awk -F'\t' 'NR == 2 { print $8 }' "$LO191")"
AF15E_P="stamp x — $(printf 'y%.0s' $(seq 1 183))"
{ printf '%s; to salvage: %s\n' "$AF15E_P" "$AF15E_C8"; tail -n +2 "$LO191.bak"; } > "$LO191"
out="$(AF_MERGED="$PR191" af fleet-closeout "$RF19")"; rc=$?
check "AF15d2 a cut inside the salvage literal ⇒ the partial prefix dropped, the whole command named once" \
  "$rc:$(printf '%s\n' "$out" | grep -cF "fleet-closeout: human — L1 closeout leftover: $AF15E_P; to salvage: $AF15E_C8 — fix it by hand" | tr -d ' '):$(printf '%s\n' "$out" | grep -c '; to sa; to salvage' | tr -d ' ')" "0:1:0"
mv "$LO191.bak" "$LO191"
out="$(af lane-remove "$L191")"; rc=$?
check "AF15e lane-remove refuses while the marker exists, naming it" "$rc:$(printf '%s\n' "$out" | head -1):$([ -d "$L191" ] && echo kept)" \
  "1:lane-remove: refused — L1 — closeout leftover marker is set:kept"
chmod 644 "$L191/$RQ191"; rm -f "$LO191"   # the owner's hand fix, then the marker removed by hand
out="$(AF_MERGED="$PR191" af fleet-closeout "$RF19")"; rc=$?
check "AF15f marker removed by hand ⇒ the next call checks the item off and removes the lane" \
  "$rc:$(printf '%s\n' "$out" | grep -c '^fleet-closeout: remove — L1 removed' | tr -d ' '):$(grep -c '^- \[x\] reqs/a.md$' "$RF19" | tr -d ' '):$([ -d "$L191" ] && echo kept || echo removed)" "0:1:1:removed"
bash "$HERE/run-lock.sh" release --owner "automate-lanes:$PARENT19" --root "$P" >/dev/null 2>&1
# AF15g the backstop reads the repo profile's `cleanup` (lanes.md §backstop). Live case: lane L4 of run
# automate-2026-12-17-202218 recorded a SAFE branch leftover under ask (its tip an ancestor of the merged head),
# the profile then read `cleanup: auto`, and every fleet-closeout pass still reported the lane as the human's.
# Under ask (the first pass) the marker is written and reported; under auto (the next pass) the backstop
# re-settles it — the branch deleted, the marker removed — and the lane is checked off and removed.
PARENT19G=automate-2026-10-12-105000; RF19G="$P/.supervisor/automate/$PARENT19G.md"; LR19G="$T/work/primary-lanes/$PARENT19G"
printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- parallel: 2\n\n## Queue\n- [ ] reqs/a.md\n\n## Current\n- item: null | status: null\n- wave: 1 | items: reqs/a.md\n\n## Progress\n' "$PARENT19G" > "$RF19G"
bash "$HERE/run-lock.sh" acquire --owner "automate-lanes:$PARENT19G" --root "$P" >/dev/null 2>&1
PR19G="https://github.com/o/r/pull/192"
ae_lane "$RF19G" "$LR19G" 1 ".supervisor/requirements/t/af19g.md" "$PR19G" awaiting_merge; L19G="$ABL"
LO19G="$L19G/.supervisor/automate/$PARENT19G-L1.closeout-leftover"
# the PR's head branch: a local branch whose tip is an ancestor of the merged head (a commit the clone holds)
git -C "$L19G" branch feature/af19g HEAD
AF19G_OID="$(git -C "$L19G" commit-tree "HEAD^{tree}" -p HEAD -m merged)"; git -C "$L19G" update-ref refs/af19g/merged "$AF19G_OID"
cat > "$T/af19g-profile.sh" <<'EOF'
#!/usr/bin/env bash
[ "$1 $3 $4" = "get cleanup --value" ] && [ -n "${AF19G_CLEANUP:-}" ] && { echo "$AF19G_CLEANUP"; exit 0; }
exit 2
EOF
chmod +x "$T/af19g-profile.sh"
af19g() { AF19G_CLEANUP="$1" LOOMWRIGHT_LANES_PROFILE="$T/af19g-profile.sh" AF_MERGED="$PR19G" AF_HEADS="$PR19G=feature/af19g@$AF19G_OID" af fleet-closeout "$RF19G"; }
out="$(af19g ask)"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "AF15g profile cleanup: ask ⇒ the safe branch is recorded in the marker and reported as the human's, the lane kept" \
  "$rc:$(awk -F'\t' 'NR == 2 { print $5 ":" $7 }' "$LO19G" 2>/dev/null):$(printf '%s\n' "$out" | grep -c '^fleet-closeout: human — L1 closeout leftover: branch feature/af19g' | tr -d ' '):$([ -d "$L19G" ] && echo kept)" \
  "0:branch:safe:1:kept"
out="$(af19g auto)"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "AF15h profile cleanup: auto ⇒ the backstop re-settles the marker: branch deleted, marker removed, item checked off, lane removed" \
  "$rc:$(git -C "$L19G" rev-parse -q --verify refs/heads/feature/af19g >/dev/null 2>&1 && echo kept || echo gone):$([ -e "$LO19G" ] && echo set || echo none):$(grep -c '^- \[x\] reqs/a.md$' "$RF19G" | tr -d ' '):$(printf '%s\n' "$out" | grep -c '^fleet-closeout: remove — L1 removed' | tr -d ' ')" \
  "0:gone:none:1:1"
bash "$HERE/run-lock.sh" release --owner "automate-lanes:$PARENT19G" --root "$P" >/dev/null 2>&1
# AF16 metadata mode off: the merged lane finalizes WITHOUT a trail (finalize-empty --no-trail), so
# fleet-closeout closes it out, checks the item off and removes it (before, the lane stayed paused and
# the wave could never close in mode off).
PARENT20=automate-2026-10-12-110000; RF20="$P/.supervisor/automate/$PARENT20.md"; LR20="$T/work/primary-lanes/$PARENT20"
printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- parallel: 2\n\n## Queue\n- [ ] reqs/a.md\n- [ ] reqs/next.md\n\n## Current\n- item: null | status: null\n- wave: 1 | items: reqs/a.md\n\n## Progress\n' "$PARENT20" > "$RF20"
bash "$HERE/run-lock.sh" acquire --owner "automate-lanes:$PARENT20" --root "$P" >/dev/null 2>&1
PR201="https://github.com/o/r/pull/201"
ae_lane "$RF20" "$LR20" 1 ".supervisor/requirements/t/af20.md" "$PR201" awaiting_merge; L201="$ABL"; RF201="$ABRF"
out="$(STUB_MODE_LINE=off AF_MERGED="$PR201" af fleet-closeout "$RF20")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
has "AF16 mode off: the backstop finalizes the lane (finalize-empty, no trail)" "$out" \
  "fleet-closeout: backstop — L1 lane-convert-ready (exit 0) — lane-convert-ready: finalize — finalize-empty: finalized"
has "AF16b … its trail step was skipped (--no-trail)" "$out" "trail-pr: skipped — --no-trail; now ## Status: done"
check "AF16c … checked off and removed, exit 0, no human line" \
  "$rc:$(grep -c '^- \[x\] reqs/a.md$' "$RF20" | tr -d ' '):$(printf '%s\n' "$out" | grep -c '^fleet-closeout: remove — L1 removed' | tr -d ' '):$([ -d "$L201" ] && echo kept || echo removed):$(printf '%s\n' "$out" | grep -c 'fleet-closeout: human' | tr -d ' ')" "0:1:1:removed:0"
bash "$HERE/run-lock.sh" release --owner "automate-lanes:$PARENT20" --root "$P" >/dev/null 2>&1
# AF17 the wave lock held by ANOTHER owner at wave end: release is idempotent (exit 0 on a not-ours lock),
# so the lock is read back — the last line says it is still held, and it is never stolen.
fc_parent automate-2026-10-12-120000; RF21="$FCRF"
bash "$HERE/run-lock.sh" release --owner "automate-lanes:automate-2026-10-12-120000" --root "$P" >/dev/null 2>&1
bash "$HERE/run-lock.sh" acquire --owner "automate-pick:someone-else" --root "$P" >/dev/null 2>&1
out="$(fc fleet-closeout "$RF21")"; rc=$?
has "AF17 a foreign lock at wave end ⇒ the last line says it is still held, naming the status line" "$(printf '%s\n' "$out" | tail -n1)" \
  "fleet-closeout: wave closed — lock still held by another owner (LOCKED owner=automate-pick:someone-else "
check "AF17b … exit 0, and run-lock.sh status still reads LOCKED by its owner" "$rc:$(bash "$HERE/run-lock.sh" status --root "$P" | cut -d' ' -f1-2)" \
  "0:LOCKED owner=automate-pick:someone-else"
hasnt "AF17c … and never claims the lock released" "$out" "wave closed — lock released"
bash "$HERE/run-lock.sh" release --owner "automate-pick:someone-else" --root "$P" >/dev/null 2>&1
# AF18 a wave branch name with a shell metacharacter is refused (the plan prints it into commands) — git
# itself accepts `a$(id)b` and `x&&y` as branch names; release/w2 still plans (AG3b)
for afb in 'a$(id)b' 'x&&y'; do
  out="$(af wave-plan "$RF12P" --wave-branch "$afb")"; rc=$?
  check "AF18 --wave-branch '$afb' ⇒ refused naming the character class, ONE line, exit 1" "$rc:$out" \
    "1:wave-plan: refused — '$afb' holds a character outside [A-Za-z0-9._/-]"
done
check "AF18b … git itself accepts both names (the class check is the only refusal)" \
  "$(git check-ref-format --branch 'a$(id)b' >/dev/null 2>&1 && git check-ref-format --branch 'x&&y' >/dev/null 2>&1 && echo legal)" legal
has "AF18c --wave-branch release/w2 still plans" "$(af wave-plan "$RF12P" --wave-branch release/w2)" "git checkout -b release/w2 origin/main"
# AF19 the printed conflict rules carry the regenerate-a-generated-file rule (AG1 pins the whole block).
# A host project with no .agent/generated-files.tsv gets the generic rule only, never Loomwright's own paths;
# a repo whose table declares loomwright/capabilities.json gets that row named as the concrete example.
[ ! -e "$P/loomwright" ] || bad "AF19 fixture precondition: $P must not carry a loomwright/ dir"
out="$(af wave-plan "$RF12P")"
has "AF19 wave-plan's conflict rules: a generated file's conflict is regenerated by its generator" "$out" \
  "#   - a conflict on a generated file is regenerated, never hand-resolved:
#     re-run its generator on the merged tree and commit the result"
hasnt "AF19b … a host with no generated-files table never sees capabilities.json" "$out" "capabilities.json"
hasnt "AF19c … nor the plugin's generator path" "$out" "build-capabilities.sh"
[ ! -e "$P/.agent/generated-files.tsv" ] || bad "AF19 fixture precondition: $P must not carry .agent/generated-files.tsv"
mkdir -p "$P/.agent"; printf '# generated files\nloomwright/capabilities.json\tbash loomwright/scripts/build-capabilities.sh\n' > "$P/.agent/generated-files.tsv"
has "AF19d a repo whose .agent/generated-files.tsv declares it gets it as the concrete example" "$(af wave-plan "$RF12P")" \
  "#     re-run its generator on the merged tree and commit the result
#     (here: loomwright/capabilities.json — bash loomwright/scripts/build-capabilities.sh)
#   - anything larger (the two sides contradict) is the owner's ONE AUT-CONFLICT question"
rm -f "$P/.agent/generated-files.tsv"; rmdir "$P/.agent" 2>/dev/null || true

# ---- HM: a lane whose PR the owner merged by hand closes out (hand-merged lane close-out) --------------
# Parent HM: L1 escalated / L2 failed / L3 drain_died parks, L4 died mid-phase (PR in its run file), L5
# stalled (PR adopted from its branch), L6 escalated with two lane commits the merged head leaves out — every
# PR MERGED. Parent HN: today's outputs (OPEN, CLOSED, a meta-push-failed marker, a closeout leftover) and the
# owner's `keep`. Same real helpers / closeout / finalize / run-lock and af-gh stub as AF.
bash "$HERE/run-lock.sh" release --owner "automate-lanes:$PARENT10" --root "$P" >/dev/null 2>&1
PARHM=automate-2026-12-14-100000; RFHM="$P/.supervisor/automate/$PARHM.md"; LRHM="$T/work/primary-lanes/$PARHM"
printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- parallel: 6\n\n## Queue\n- [ ] reqs/a.md\n- [ ] reqs/b.md\n\n## Current\n- item: null | status: null\n- wave: 1 | items: reqs/a.md, reqs/b.md\n\n## Progress\n' "$PARHM" > "$RFHM"
bash "$HERE/run-lock.sh" acquire --owner "automate-lanes:$PARHM" --root "$P" >/dev/null 2>&1
HMP="https://github.com/o/r/pull"
af lane-status "$RFHM" --leaks --snapshot >/dev/null 2>&1   # wave start: the leak baseline (HM5d)
ae_lane "$RFHM" "$LRHM" 1 ".supervisor/requirements/t/hm1.md" "$HMP/201" escalated; LHM1="$ABL"
printf 'draft-a.md\tdrop\t2026-12-01T00:00:00Z\ndraft-b.md\tfollow-up\t2026-12-01T00:00:00Z\nsummary-member\tabcd1234\tsum.md\ndraft-a.md\tdrop\t2026-12-01T00:00:01Z\n' \
  > "$LHM1/.supervisor/automate/$PARHM-L1.dismissed-decisions"
ae_lane "$RFHM" "$LRHM" 2 ".supervisor/requirements/t/hm2.md" "$HMP/202" failed
ae_lane "$RFHM" "$LRHM" 3 ".supervisor/requirements/t/hm3.md" "$HMP/203" drain_died
# hm_dead <runfile> <req> <pr|null> <branch> — a dead lane's run file: still `## Status: running`, no pause_reason
hm_dead() {
  printf '# Automate Run: %s\n\n## Status: running\n\n## Source\n- backlog: lane\n\n## Run Config\n- limit: 1\n\n## Queue\n- [ ] %s\n\n## Current\n- item: %s | status: running | pr: %s | branch: %s\n- pause_reason: null\n\n## Progress\n- 2026-12-01T00:00:00Z picked %s\n' \
    "$(basename "$1" .md)" "$2" "$2" "$3" "$4" "$2" > "$1"
}
ae_lane "$RFHM" "$LRHM" 4 ".supervisor/requirements/t/hm4.md" "$HMP/204" escalated; LHM4="$ABL"
hm_dead "$ABRF" ".supervisor/requirements/t/hm4.md" "$HMP/204" feature/hm4; printf 'died_at\t2026-12-01T00:00:00Z\n' > "$LRHM/L4.died"
ae_lane "$RFHM" "$LRHM" 5 ".supervisor/requirements/t/hm5.md" "$HMP/205" escalated; LHM5="$ABL"
hm_dead "$ABRF" ".supervisor/requirements/t/hm5.md" null feature/hm5
ae_lane "$RFHM" "$LRHM" 6 ".supervisor/requirements/t/hm6.md" "$HMP/206" escalated reqs/f.md; LHM6="$ABL"
# L1-L5 hold ONE item, L6 the other — a lane table written before lane-create refused a second live lane on one item
# (the live run's L18/L19 rows): created on distinct items, then their table rows rewritten (tal_share_item)
tal_share_item "$P/.supervisor/automate/$PARHM.lanes" reqs/a.md L1 L2 L3 L4 L5; tal_share_item "$P/.supervisor/automate/$PARHM.lanes" reqs/b.md L6
# L6's head branch: two commits past the merged head (its clone's HEAD), never pushed
HM6OID="$(git -C "$LHM6" rev-parse HEAD)"; HM6T="$(git -C "$LHM6" rev-parse 'HEAD^{tree}')"
HM6C1="$(git -C "$LHM6" commit-tree "$HM6T" -p "$HM6OID" -m hm6-1)"; HM6C2="$(git -C "$LHM6" commit-tree "$HM6T" -p "$HM6C1" -m hm6-2)"
git -C "$LHM6" branch feature/hm6 "$HM6C2"
hm() { AF_MERGED="$HMP/201 $HMP/202 $HMP/203 $HMP/204 $HMP/205 $HMP/206" AF_ADOPT="feature/hm5=$HMP/205" \
  AF_HEADS="$HMP/206=feature/hm6@$HM6OID" af "$@"; }
hm_salv() { local d b=""; for d in "$1/salvage/$2-removed-"*; do [ -d "$d/supervisor" ] && b="$d"; done; printf '%s' "$b"; }   # the newest salvage copy of <lane>
hm_field() { awk -F'\t' -v k="$2" 'NR > 1 && $1 == k { print $2; exit }' "$1" 2>/dev/null; }   # a `<key>\t<value>` marker row
hm_read() { hm lane-status "$1" --json 2>/dev/null | jq -r --arg l "$2" '.lanes[] | select(.lane == $l) | "\(.state)|\(.pr_state // "null")|\(.reason)"'; }
# HM1 lane-status (AC4): each reads merged, the old "a human checks it" reason gone
for n in 1 2 3; do pk="$(sed -n "${n}p" <<<"escalated
failed
drain_died")"
  check "HM1 L$n parked $pk + PR merged by hand ⇒ merged, reason names the park and the next fleet-closeout" "$(hm_read "$RFHM" "L$n")" \
    "merged|merged|PR merged outside the run while parked $pk — the next fleet-closeout closes the lane out"
done
check "HM1b L4 died mid-phase, its recorded PR merged ⇒ merged, reason names the dead state" "$(hm_read "$RFHM" L4)" \
  "merged|merged|PR merged outside the run while the lane was died — the next fleet-closeout closes the lane out"
check "HM1c L5 stalled, the PR adopted from its branch merged ⇒ merged" "$(hm_read "$RFHM" L5)" \
  "merged|merged|PR merged outside the run while the lane was stalled — the next fleet-closeout closes the lane out"
hasnt "HM1d no lane reads 'a human checks it'" "$(hm lane-status "$RFHM" --json)" "a human checks it"
check "HM1e hand_merged: closing for every hand-merged lane before the gate runs" \
  "$(hm lane-status "$RFHM" --json | jq -r '[.lanes[] | "\(.lane)=\(.hand_merged)"] | join(" ")')" "L1=closing L2=closing L3=closing L4=closing L5=closing L6=closing"
out="$(hm fleet-closeout "$RFHM")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
check "HM2 exit 0" "$rc" 0
check "HM2b L1 (AC1): ONE hand-merged line naming the park, the PR and the dismissed findings recorded" \
  "$(printf '%s\n' "$out" | grep -c '^fleet-closeout: hand-merged — L1 ' | tr -d ' '):$(printf '%s\n' "$out" | grep '^fleet-closeout: hand-merged — L1 ')" \
  "1:fleet-closeout: hand-merged — L1 was parked escalated; the owner merged $HMP/201 outside the run — closing it out; dismissed findings recorded: 2"
has "HM2c L2 failed" "$out" "fleet-closeout: hand-merged — L2 was parked failed; the owner merged $HMP/202 outside the run — closing it out
fleet-closeout: backstop — L2 lane-convert-ready (exit 0) — lane-convert-ready: finalize — finalize-empty: finalized"
has "HM2d L3 drain_died" "$out" "fleet-closeout: hand-merged — L3 was parked drain_died; the owner merged $HMP/203 outside the run — closing it out"
has "HM2e L4 died (AC2): the line names the dead state, and its running run file ends ## Status: done" "$out" \
  "fleet-closeout: hand-merged — L4 was died; the owner merged $HMP/204 outside the run — closing it out"
has "HM2f … L4's backstop finalized it" "$(printf '%s\n' "$out" | grep '^fleet-closeout: backstop — L4 ')" "now ## Status: done"
has "HM2g L5 stalled: the adopted PR closes it out" "$out" "fleet-closeout: hand-merged — L5 was stalled; the owner merged $HMP/205 outside the run — closing it out"
has "HM2h … L5's backstop finalized it" "$(printf '%s\n' "$out" | grep '^fleet-closeout: backstop — L5 ')" "now ## Status: done"
for n in 1 2 3 4 5; do has "HM2i L$n removed" "$out" "fleet-closeout: remove — L$n removed"; done
check "HM2j the adopted PR was recorded in L5's run file (its salvage) through current-set --pr" \
  "$(grep -c "^- item: .supervisor/requirements/t/hm5.md | status: done | pr: $HMP/205 | branch: feature/hm5$" "$(hm_salv "$LRHM" L5)/supervisor/automate/$PARHM-L5.md" | tr -d ' ')" 1
check "HM2k L4's salvaged run file reads ## Status: done" "$(grep -c '^## Status: done' "$(hm_salv "$LRHM" L4)/supervisor/automate/$PARHM-L4.md" | tr -d ' ')" 1
# HM3 (AC5 + AC7): L6's merged head leaves two lane commits out ⇒ not closed; the hold names them
HMH="fleet-closeout: human — L6 AUT-MERGED: $HMP/206 merged at ${HM6OID:0:12} leaves out 2 commit(s) of feature/hm6 (${HM6C2:0:7} ${HM6C1:0:7}) — ask the owner: lane-handmerge-decide $LHM6 close|keep"
check "HM3 L6 held: the AUT-MERGED human line" "$(printf '%s\n' "$out" | grep '^fleet-closeout: human — L6 ')" "$HMH"
hasnt "HM3b … no hand-merged line, no backstop for L6" "$out" "— L6 was parked"
check "HM3c … L6 kept, its Queue row unchecked, the hold marker in the lanes root (never the lane)" \
  "$([ -d "$LHM6" ] && echo kept):$(grep -c '^- \[ \] reqs/b.md$' "$RFHM" | tr -d ' '):$([ -f "$LRHM/L6.handmerge-hold" ] && echo held):$(ls "$LHM6/.supervisor/automate" | grep -c handmerge | tr -d ' ')" "kept:1:held:0"
check "HM3d reqs/a.md checked off once, the lock kept for L6" \
  "$(grep -c '^- \[x\] reqs/a.md$' "$RFHM" | tr -d ' '):$(bash "$HERE/run-lock.sh" status --root "$P" | cut -c1-6)" "1:LOCKED"
check "HM3e lane-status (a run that cannot ask): merged, the reason is the hold's" "$(hm_read "$RFHM" L6)" "merged|merged|${HMH#fleet-closeout: human — L6 }"
check "HM3g … its hand_merged reads held (not landed)" "$(hm lane-status "$RFHM" --json | jq -r '.lanes[] | select(.lane == "L6") | .hand_merged')" held
out="$(hm fleet-closeout "$RFHM")"
check "HM3f a re-run asks again, still closes nothing" "$(printf '%s\n' "$out" | grep '^fleet-closeout: human — L6 '):$([ -d "$LHM6" ] && echo kept)" "$HMH:kept"
# HM4 the owner's `close`: a verified bundle of exactly the left-out commits, then the next call closes L6 out
out="$(hm lane-handmerge-decide "$LHM6" close)"; rc=$?
HMB="$(hm_field "$LRHM/L6.handmerge-decision" bundle)"
check "HM4 lane-handmerge-decide close: exit 0, the salvage line, the hold cleared" \
  "$rc:$out:$([ -f "$LRHM/L6.handmerge-hold" ] && echo held || echo cleared)" \
  "0:lane-handmerge-decide: L6 close — salvaged 2 commit(s) of feature/hm6 to $HMB (verified); the next fleet-closeout closes the lane out:cleared"
check "HM4b … the bundle sits under <primary>-lanes/<parent>/salvage/, verifies, and holds the left-out tip" \
  "$(dirname "$HMB"):$(git -C "$LHM6" bundle verify -q "$HMB" >/dev/null 2>&1 && echo verified):$(git bundle list-heads "$HMB" | cut -d' ' -f1)" "$LRHM/salvage:verified:$HM6C2"
has "HM4c … one parent Progress line records the decision (no absolute path)" "$(cat "$RFHM")" \
  "- lane hand-merged: L6 ($PARHM-L6) — owner AUT-MERGED close for $HMP/206; salvage kept at <primary>-lanes/$PARHM/salvage/${HMB##*/}"
out="$(hm fleet-closeout "$RFHM")"; rc=$?
printf '%s\n' "$out" | sed 's/^/       | /'
has "HM4d L6 closes out" "$out" "fleet-closeout: hand-merged — L6 was parked escalated; the owner merged $HMP/206 outside the run — closing it out"
has "HM4e … its backstop finalized it" "$(printf '%s\n' "$out" | grep '^fleet-closeout: backstop — L6 ')" "now ## Status: done"
has "HM4f … checked off and removed" "$out" "fleet-closeout: check-off — L6 reqs/b.md
fleet-closeout: sync — "
has "HM4g … removed" "$out" "fleet-closeout: remove — L6 removed"
check "HM4h … closeout kept feature/hm6, so it was dropped (its commits in the verified bundle) and closeout ran once more" \
  "$(grep -c "^closeout $LRHM/L6/.supervisor/automate/$PARHM-L6.md " "$T_ABSPY" | tr -d ' ')" 2
# HM5 (AC3) every lane closed out ⇒ the parent finalizes and the wave lock is released
check "HM5 wave end: Queue empty, parent done, lock released" \
  "$(grep -c '^- \[ \] ' "$RFHM" | tr -d ' '):$(grep -c '^## Status: done$' "$RFHM" | tr -d ' '):$(printf '%s\n' "$out" | tail -n1):$(bash "$HERE/run-lock.sh" status --root "$P")" \
  "0:1:fleet-closeout: wave closed — lock released:UNLOCKED"
check "HM5b the bundle outlives the lane" "$([ -s "$HMB" ] && echo kept)" kept
check "HM5d the AUT-MERGED markers left in the lanes root are kept artifacts, not leaks" \
  "$([ -f "$LRHM/L6.handmerge-decision" ] && echo decision):$(printf '%s\n' "$out" | grep '^fleet-closeout: leaks — ' | cut -d' ' -f1-5)" "decision:fleet-closeout: leaks — leaks: none"
check "HM5c (AC9) the gh calls were reads only" \
  "$(grep -E '^gh pr (merge|close|edit|ready)|^gh api .*(-X|--method) ' "$T_AFGH" | wc -l | tr -d ' ')" 0

# HN: today's outputs on a parent whose lanes are not closable (AC6, AC8), and the owner's `keep`
PARHN=automate-2026-12-14-110000; RFHN="$P/.supervisor/automate/$PARHN.md"; LRHN="$T/work/primary-lanes/$PARHN"
printf '# Automate Run: %s\n\n## Queue\n- [ ] reqs/a.md\n\n## Progress\n' "$PARHN" > "$RFHN"
for n in 1 2 3 4 5; do ae_lane "$RFHN" "$LRHN" "$n" ".supervisor/requirements/t/hn$n.md" "$HMP/30$n" escalated; done
tal_share_item "$P/.supervisor/automate/$PARHN.lanes" reqs/a.md L1 L2 L3 L4 L5   # a pre-fix table: five lanes, one item
echo "push_failed — rejected 5 times" > "$LRHN/L3/.supervisor/automate/$PARHN-L3.meta-push-failed"
printf 'gate pr — not merged; to salvage: gh pr view x\nleftover\t-\t-\t-\tgate\tpr\tunsafe\tgh pr view x\n' > "$LRHN/L4/.supervisor/automate/$PARHN-L4.closeout-leftover"
HN5OID="$(git -C "$LRHN/L5" rev-parse HEAD)"; HN5C="$(git -C "$LRHN/L5" commit-tree "$(git -C "$LRHN/L5" rev-parse 'HEAD^{tree}')" -p "$HN5OID" -m hn5)"
git -C "$LRHN/L5" branch feature/hn5 "$HN5C"
hn() { AF_MERGED="$HMP/303 $HMP/304 $HMP/305" AF_CLOSED="$HMP/302" AF_HEADS="$HMP/305=feature/hn5@$HN5OID" af "$@"; }
out="$(hn fleet-closeout "$RFHN")"; rc=$?
check "HN1 (AC8) escalated + PR OPEN ⇒ today's waiting line" "$(printf '%s\n' "$out" | grep -- ' — L1 ')" "fleet-closeout: waiting — L1 escalated"
check "HN2 (AC8) escalated + PR CLOSED unmerged ⇒ today's gone line" "$(printf '%s\n' "$out" | grep -- ' — L2 ')" \
  "fleet-closeout: human — L2 gone (PR closed unmerged): lane-remove $LRHN/L2 --abandon"
check "HN3 (AC6) a meta-push-failed marker beats the MERGED PR" "$(printf '%s\n' "$out" | grep -- ' — L3 ')" \
  "fleet-closeout: human — L3 meta-push-failed: push_failed — rejected 5 times"
check "HN4 (AC6) a closeout leftover marker beats the MERGED PR" "$(printf '%s\n' "$out" | grep -c -- '^fleet-closeout: human — L4 closeout leftover: ' | tr -d ' '):$(printf '%s\n' "$out" | grep -c 'hand-merged — L4' | tr -d ' ')" "1:0"
check "HN5 every lane kept, nothing checked off" "$(for n in 1 2 3 4 5; do [ -d "$LRHN/L$n" ] && printf k; done):$(grep -c '^- \[ \] reqs/a.md$' "$RFHN" | tr -d ' ')" "kkkkk:1"
has "HN6 L5 held (one commit left out)" "$out" "fleet-closeout: human — L5 AUT-MERGED: $HMP/305 merged at ${HN5OID:0:12} leaves out 1 commit(s) of feature/hn5 (${HN5C:0:7})"
out="$(hn lane-handmerge-decide "$LRHN/L5" keep)"; rc=$?
check "HN7 lane-handmerge-decide keep: exit 0, no bundle" "$rc:$out:$(ls "$LRHN/salvage" 2>/dev/null | grep -c bundle | tr -d ' ')" \
  "0:lane-handmerge-decide: L5 keep — the lane stays open; fleet-closeout waits on it (AUT-MERGED):0"
out="$(hn fleet-closeout "$RFHN")"
check "HN8 a kept lane waits" "$(printf '%s\n' "$out" | grep -- ' — L5 ')" "fleet-closeout: waiting — L5 kept open by the owner (AUT-MERGED)"
check "HN9 lane-status names the keep" "$(hn lane-status "$RFHN" --json | jq -r '.lanes[] | select(.lane == "L5") | "\(.state)|\(.reason)"')" \
  "merged|kept open by the owner (AUT-MERGED); to close it out after all: lane-handmerge-decide $LRHN/L5 close"
printf '%s\n' "- 2026-12-14T11:00:00Z wave built: wave/hn-w1 — PR $HMP/399 (lanes: L5 PR #305; ci pass)" >> "$RFHN"
check "HN9b a kept lane reads hand_merged kept and its wave stays open (not landed)" \
  "$(hn lane-status "$RFHN" --json | jq -r '"\(.lanes[] | select(.lane == "L5") | .hand_merged)|\(.waves[0].state)"')" "kept|open"
check "HN10 lane-handmerge-decide with no hold to answer is refused, nothing written" \
  "$(hn lane-handmerge-decide "$LRHN/L1" close; echo "rc=$?"):$(ls "$LRHN" | grep -c 'L1.handmerge' | tr -d ' ')" \
  "lane-handmerge-decide: refused — L1 — no AUT-MERGED hold to answer (fleet-closeout writes it when a hand-merged PR leaves lane commits out)
rc=1:0"
check "HN11 lane-convert-ready without --hand-merged still refuses an escalated lane (not ready_for_release)" \
  "$(hn lane-convert-ready "$LRHN/L1" | tail -n1)" "lane-convert-ready: refused — L1 — run file reads status escalated / pause_reason escalated, not ready_for_release"
check "HN12 lane-convert-ready --hand-merged on an OPEN PR refuses (fail CLOSED), the run file untouched" \
  "$(hn lane-convert-ready "$LRHN/L1" --hand-merged | tail -n1):$(grep -c '^## Status: paused' "$LRHN/L1/.supervisor/automate/$PARHN-L1.md" | tr -d ' ')" \
  "lane-convert-ready: refused — L1 — hand-merged: $HMP/301 reads awaiting_merge, not merged:1"

# HO: the hand-merged fail-closed / data-safety branches (handmerge.sh, remove.sh's hand-merged phase). L1 a
# merged head the lane clone does not hold (`unreadable`), L2 the merged-head read failing then the owner's
# keep-then-close, L3 a PR view with no merged head, L4 / L5 a `close` whose branch tip moves / bundle breaks
# between the gate and closeout (the race _lanes_hm_drop re-checks). Same af-gh stub; TRAIL is ho-spy.sh, which
# runs a lane's $HO_RACE row (move a branch / corrupt a bundle) right before that lane's closeout, then ab-spy.
cat > "$T/ho-spy.sh" <<HOEOF
#!/usr/bin/env bash
if [ "\$1" = closeout ] && [ -n "\${HO_RACE:-}" ] && [ -f "\$HO_RACE" ]; then
  while IFS="\$(printf '\t')" read -r rf act a b c; do
    [ "\$rf" = "\$2" ] || continue
    case "\$act" in tip) git -C "\$a" branch -f "\$b" "\$c" >/dev/null 2>&1 ;; bundle) printf x >> "\$a" ;; esac
  done < "\$HO_RACE"
fi
exec "$T/ab-spy.sh" "\$@"
HOEOF
chmod +x "$T/ho-spy.sh"
PARHO=automate-2026-12-14-120000; RFHO="$P/.supervisor/automate/$PARHO.md"; LRHO="$T/work/primary-lanes/$PARHO"
printf '# Automate Run: %s\n\n## Queue\n- [ ] reqs/a.md\n\n## Progress\n' "$PARHO" > "$RFHO"
for n in 1 2 3 4 5; do ae_lane "$RFHO" "$LRHO" "$n" ".supervisor/requirements/t/ho$n.md" "$HMP/40$n" escalated; done
tal_share_item "$P/.supervisor/automate/$PARHO.lanes" reqs/a.md L1 L2 L3 L4 L5   # a pre-fix table: five lanes, one item
ho_commit() { git -C "$1" commit-tree "$(git -C "$1" rev-parse "$2^{tree}")" -p "$2" -m "$3"; }   # <lane_dir> <parent> <msg>, never pushed
ho_rf() { printf '%s/L%s/.supervisor/automate/%s-L%s.md' "$LRHO" "$1" "$PARHO" "$1"; }
ho_co() { grep -c "^closeout $(ho_rf "$1") " "$T_ABSPY" | tr -d ' '; }   # closeout calls for L<n>
HOABS=abcdef0123456789abcdef0123456789abcdef01   # a merged head no lane clone holds
HO1C="$(ho_commit "$LRHO/L1" HEAD ho1)"; git -C "$LRHO/L1" branch feature/ho1 "$HO1C"; git -C "$LRHO/L1" branch ho1-copy "$HO1C"
for n in 2 4 5; do eval "HO${n}OID=\"\$(git -C \"\$LRHO/L$n\" rev-parse HEAD)\""; eval "HO${n}C=\"\$(ho_commit \"\$LRHO/L$n\" HEAD ho$n)\""
  eval "git -C \"\$LRHO/L$n\" branch feature/ho$n \"\$HO${n}C\""; done
HO4M="$(ho_commit "$LRHO/L4" "$HO4C" ho4-moved)"
HO_MERGED="$HMP/401 $HMP/402 $HMP/403 $HMP/404 $HMP/405"; HO_HEADFAIL="$HMP/402"; HO_RACE=""
ho() { AF_MERGED="$HO_MERGED" AF_HEADFAIL="$HO_HEADFAIL" AF_NOHEAD="$HMP/403" HO_RACE="$HO_RACE" \
  AF_HEADS="$HMP/401=feature/ho1@$HOABS $HMP/402=feature/ho2@$HO2OID $HMP/404=feature/ho4@$HO4OID $HMP/405=feature/ho5@$HO5OID" \
  REMOTE11="$T/remote-af" LOOMWRIGHT_LANES_META_SYNC="$T/meta-f11.sh" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" \
  LOOMWRIGHT_LANES_TRAIL="$T/ho-spy.sh" LOOMWRIGHT_GH_BIN="$T/af-gh" bash "$S" "$@" 2>&1; }
out="$(ho fleet-closeout "$RFHO")"
printf '%s\n' "$out" | sed 's/^/       | /'
HOH1="fleet-closeout: human — L1 AUT-MERGED: $HMP/401 merged at ${HOABS:0:12}, which could not be compared with the lane branch, so the commits of feature/ho1 it leaves out cannot be counted — ask the owner: lane-handmerge-decide $LRHO/L1 close|keep"
check "HO1 a merged head the lane clone does not hold ⇒ the second AUT-MERGED hold wording" "$(printf '%s\n' "$out" | grep -- ' — L1 ')" "$HOH1"
check "HO1b … the hold marker written, nothing decided, the lane kept" \
  "$([ -f "$LRHO/L1.handmerge-hold" ] && echo held):$([ -f "$LRHO/L1.handmerge-decision" ] && echo decided || echo none):$([ -d "$LRHO/L1" ] && echo kept)" "held:none:kept"
check "HO1c … lane-status hand_merged reads held" "$(ho lane-status "$RFHO" --json | jq -r '.lanes[] | select(.lane == "L1") | .hand_merged')" held
check "HO2 the merged-head read fails ⇒ waiting — <lane> hand-merged: <why>, no hold written" \
  "$(printf '%s\n' "$out" | grep -- ' — L2 '):$([ -f "$LRHO/L2.handmerge-hold" ] && echo held || echo none)" \
  "fleet-closeout: waiting — L2 hand-merged: gh pr view $HMP/402 failed, so the merged head is unknown:none"
check "HO3 a PR view with no merged head ⇒ waiting — <lane> hand-merged: <why>" "$(printf '%s\n' "$out" | grep -- ' — L3 ')" \
  "fleet-closeout: waiting — L3 hand-merged: gh pr view $HMP/403 gave no head branch / merged head"
HOS1="$(cksum < "$(ho_rf 1)")"
check "HO4 lane-convert-ready --hand-merged on a held lane refuses with the hold reason, the run file untouched" \
  "$(ho lane-convert-ready "$LRHO/L1" --hand-merged | tail -n1):$(cksum < "$(ho_rf 1)")" \
  "lane-convert-ready: refused — L1 — hand-merged: ${HOH1#fleet-closeout: human — L1 }:$HOS1"
out="$(ho lane-handmerge-decide "$LRHO/L1" close)"; rc=$?
HOB1="$(hm_field "$LRHO/L1.handmerge-decision" bundle)"
check "HO5 close on an unreadable head: the branch's commits not on origin are salvaged, verified" \
  "$rc:$out:$(hm_field "$LRHO/L1.handmerge-decision" commits)" \
  "0:lane-handmerge-decide: L1 close — salvaged 1 commit(s) of feature/ho1 to $HOB1 (verified); the next fleet-closeout closes the lane out:$HO1C"
check "HO5b … the bundle holds refs/heads/feature/ho1 at its tip and verifies in the lane clone" \
  "$(git bundle list-heads "$HOB1"):$(git -C "$LRHO/L1" bundle verify -q "$HOB1" >/dev/null 2>&1 && echo verified)" "$HO1C refs/heads/feature/ho1:verified"
# HO6 the bundle changes after the decision ⇒ the close no longer covers the head: held again (fail CLOSED)
cp "$HOB1" "$T/ho1.bundle.bak"; printf x >> "$HOB1"; HO_HEADFAIL=""
out="$(ho fleet-closeout "$RFHO")"
printf '%s\n' "$out" | sed 's/^/       | /'
check "HO6 a changed salvage bundle ⇒ L1 held again, kept" "$(printf '%s\n' "$out" | grep -- ' — L1 '):$([ -d "$LRHO/L1" ] && echo kept)" "$HOH1:kept"
cp "$T/ho1.bundle.bak" "$HOB1"
has "HO6b L2's merged-head read back ⇒ held (one commit left out)" "$out" "fleet-closeout: human — L2 AUT-MERGED: $HMP/402 merged at ${HO2OID:0:12} leaves out 1 commit(s) of feature/ho2 (${HO2C:0:7})"
# HO7 the owner answers while the PR no longer reads MERGED ⇒ refused, nothing recorded
HO_MERGED="$HMP/401 $HMP/403 $HMP/404 $HMP/405"
check "HO7 lane-handmerge-decide when the PR no longer reads MERGED is refused, nothing recorded" \
  "$(ho lane-handmerge-decide "$LRHO/L2" close; echo "rc=$?"):$([ -f "$LRHO/L2.handmerge-decision" ] && echo decided || echo none)" \
  "lane-handmerge-decide: refused — L2 — $HMP/402 reads awaiting_merge, not merged — re-run once it reads
rc=1:none"
HO_MERGED="$HMP/401 $HMP/402 $HMP/403 $HMP/404 $HMP/405"
check "HO8 keep" "$(ho lane-handmerge-decide "$LRHO/L2" keep)" "lane-handmerge-decide: L2 keep — the lane stays open; fleet-closeout waits on it (AUT-MERGED)"
for n in 4 5; do ho lane-handmerge-decide "$LRHO/L$n" close >/dev/null; done
HOB5="$(hm_field "$LRHO/L5.handmerge-decision" bundle)"
# HO9 one fleet-closeout: L1's close-out drops feature/ho1 but lane-remove refuses an unpushed commit no bundle
# holds; L2 kept waits; L4's tip moves / L5's bundle breaks between the gate and closeout ⇒ the branch is kept
git -C "$LRHO/L1" branch ho1-extra "$(ho_commit "$LRHO/L1" "$HO1C" ho1-extra)"
printf '%s\ttip\t%s\tfeature/ho4\t%s\n%s\tbundle\t%s\n' "$(ho_rf 4)" "$LRHO/L4" "$HO4M" "$(ho_rf 5)" "$HOB5" > "$T/ho-race"; HO_RACE="$T/ho-race"
out="$(ho fleet-closeout "$RFHO")"
printf '%s\n' "$out" | sed 's/^/       | /'
HO_RACE=""
has "HO9 L1 closes out (its close covers the unreadable head)" "$out" "fleet-closeout: hand-merged — L1 was parked escalated; the owner merged $HMP/401 outside the run — closing it out"
check "HO9b … feature/ho1 dropped (closeout ran twice), ho1-copy kept" \
  "$(ho_co 1):$(git -C "$LRHO/L1" rev-parse -q --verify refs/heads/feature/ho1 >/dev/null && echo kept || echo dropped):$(git -C "$LRHO/L1" rev-parse -q --verify refs/heads/ho1-copy >/dev/null && echo kept)" "2:dropped:kept"
check "HO9c … lane-remove refuses ho1-extra's commit the salvage bundle does not hold" "$(printf '%s\n' "$out" | grep -- '^fleet-closeout: waiting — L1 ')" \
  "fleet-closeout: waiting — L1 branch ho1-extra has 2 commit(s) not on origin"
check "HO10 keep ⇒ L2 waits, kept" "$(printf '%s\n' "$out" | grep -- ' — L2 '):$([ -d "$LRHO/L2" ] && echo kept)" "fleet-closeout: waiting — L2 kept open by the owner (AUT-MERGED):kept"
check "HO11 the tip moved after the gate ⇒ closeout ran once, feature/ho4 kept at the moved tip, L4 kept" \
  "$(ho_co 4):$(git -C "$LRHO/L4" rev-parse -q --verify refs/heads/feature/ho4):$([ -d "$LRHO/L4" ] && echo kept)" "1:$HO4M:kept"
check "HO12 the bundle broke after the gate ⇒ closeout ran once, feature/ho5 kept, L5 kept" \
  "$(ho_co 5):$(git -C "$LRHO/L5" rev-parse -q --verify refs/heads/feature/ho5):$([ -d "$LRHO/L5" ] && echo kept)" "1:$HO5C:kept"
has "HO11b … closeout-settle recorded the kept branch as a leftover the owner fixes by hand" "$out" \
  "fleet-closeout: human — L4 closeout leftover: branch feature/ho4 — tip ${HO4M:0:12} is not reachable from the merged head ${HO4OID:0:12}"
hasnt "HO12b … L4 is not removed" "$out" "remove — L4 removed"
hasnt "HO12c … L5 is not removed" "$out" "remove — L5 removed"
# HO13 the extra branch gone: L1's remaining unpushed branch (ho1-copy) is all in the bundle ⇒ removed; L2 keep → close
git -C "$LRHO/L1" branch -D ho1-extra >/dev/null
out="$(ho lane-handmerge-decide "$LRHO/L2" close)"
check "HO13 keep then close: the salvage is written" "$out" \
  "lane-handmerge-decide: L2 close — salvaged 1 commit(s) of feature/ho2 to $(hm_field "$LRHO/L2.handmerge-decision" bundle) (verified); the next fleet-closeout closes the lane out"
out="$(ho fleet-closeout "$RFHO")"
printf '%s\n' "$out" | sed 's/^/       | /'
has "HO13b … L1 removed: ho1-copy's commit not on origin is held by the verified bundle" "$out" "fleet-closeout: remove — L1 removed"
has "HO13c … L2 closes out after the keep" "$out" "fleet-closeout: hand-merged — L2 was parked escalated; the owner merged $HMP/402 outside the run — closing it out"
has "HO13d … and is removed" "$out" "fleet-closeout: remove — L2 removed"
