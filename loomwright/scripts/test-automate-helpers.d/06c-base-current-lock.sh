# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 06c-base-current-lock; fi
echo "== W. gate-eval condition 9 — the PR head contains the current base, read and merged under the per-base merge lock =="
# Reuses Section E's harness ($GWD gate copy, the stub gh's compare branch, gate(), pass_ctx, merges, reset_live).
# Every case runs on an otherwise ALL-GREEN PR (conditions 1–8 hold), so the ONLY variables are the base compare and
# the merge lock. The lock lives under the gate's HOME ($WD/nohome, gate()'s HOME): one file per owner/repo/base.
W_LOCK="$WD/nohome/.claude/loomwright/merge-locks/acme__widgets__main.lock"
compares() { if [ -f "$GH_STUB_DIR/compare.log" ]; then grep -c '/compare/' "$GH_STUB_DIR/compare.log" || true; else echo 0; fi; }
# gate_bg <out file> [env…] — one gate-eval in the background on the shared stub dir (no merge.log reset), its
# verdict's last line to <out file>; W_BG is its pid. Run under `set -m` so it leads its own process group.
gate_bg() {
  local out="$1"; shift
  printf '%s' "$(pass_ctx)" > "$WD/ctx-bg.json"
  ( e_git_env env PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" "$@" \
      bash "$GWD/automate-helpers.sh" gate-eval "$PR" "$WD/ctx-bg.json" --root "$E_ROOT" 2>/dev/null | tail -n 1 > "$out" ) &
  W_BG=$!
}
# w_wait_for <file> <pattern> <tenths> — poll until <file> holds <pattern> (fixed string), at most <tenths>/10 s
w_wait_for() { local i=0; while [ "$i" -lt "$3" ]; do grep -qF -- "$2" "$1" 2>/dev/null && return 0; sleep 0.1; i=$((i + 1)); done; return 1; }

# W1 — a STALE head: the base is 3 commits ahead of the PR head ⇒ PARK: base_not_current, 0 merges; the gate read
# GitHub's compare of <base>...<live head> itself (no ctx key feeds it).
reset_live; printf '{"status":"diverged","ahead_by":2,"behind_by":3}\n' > "$GH_STUB_DIR/compare.json"
gate "$(pass_ctx)"
case "$RUN_OUT" in
  "PARK: base_not_current (main is 3 commit(s) ahead of the PR head "*) w1=1 ;; *) w1=0 ;;
esac
if [ "$w1" = 1 ] && [ "$(merges)" -eq 0 ] && grep -qx "repos/acme/widgets/compare/main...$E_PR_HEAD" "$GH_STUB_DIR/compare.log"; then
  ok "W1 cond 9: the base moved past the PR head (behind_by 3) ⇒ PARK: base_not_current naming the base and the count; 0 merges; compare main...<live head>"
else
  no "W1 cond-9 stale head wrong (out='$RUN_OUT' merges=$(merges) compare='$(cat "$GH_STUB_DIR/compare.log" 2>/dev/null)')"
fi

# W2 — the compare cannot be read ⇒ PARK: base_unreadable (fail CLOSED), 0 merges; a non-count behind_by likewise.
reset_live; : > "$GH_STUB_DIR/compare-fail"
gate "$(pass_ctx)"; w2a="$RUN_OUT|$(merges)"
reset_live; printf '{"status":"ahead","behind_by":"x"}\n' > "$GH_STUB_DIR/compare.json"
gate "$(pass_ctx)"; w2b="$RUN_OUT|$(merges)"
reset_live; printf '{"status":"ahead"}\n' > "$GH_STUB_DIR/compare.json"
gate "$(pass_ctx)"; w2c="$RUN_OUT|$(merges)"
if [ "$w2a" = "PARK: base_unreadable|0" ] && [ "$w2b" = "PARK: base_unreadable|0" ] && [ "$w2c" = "PARK: base_unreadable|0" ]; then
  ok "W2 cond 9: a failed compare, a non-count behind_by and a missing behind_by each ⇒ PARK: base_unreadable; 0 merges"
else
  no "W2 cond-9 unreadable wrong (fail='$w2a' noncount='$w2b' missing='$w2c')"
fi

# W3 — the head contains the base (behind_by 0) ⇒ MERGE, once; the lock is released afterwards (the file stays,
# no holder note is left behind, and a second gate takes the lock at once).
reset_live
gate "$(pass_ctx)"; w3a="$RUN_OUT|$(merges)|$(compares)"
gate "$(pass_ctx)"; w3b="$RUN_OUT|$(merges)"
if [ "$w3a" = "MERGE|1|1" ] && [ "$w3b" = "MERGE|1" ] && [ -f "$W_LOCK" ] && [ ! -e "$W_LOCK.holder" ]; then
  ok "W3 cond 9: behind_by 0 ⇒ MERGE once, after one compare; the lock is released (a second gate merges at once; no holder note left)"
else
  no "W3 cond-9 current head wrong (first='$w3a' second='$w3b' lock=$( [ -f "$W_LOCK" ] && echo present || echo absent ) holder=$( [ -e "$W_LOCK.holder" ] && echo left || echo none ))"
fi

# W4 — TWO lanes ready at once on the same base: both gates run concurrently; the base moves when the first merge
# lands (compare-moves). Under the lock the second gate reads the moved base and parks; without it both merge.
reset_live; : > "$GH_STUB_DIR/compare-moves"; echo 1 > "$GH_STUB_DIR/compare-sleep"; rm -f "$GH_STUB_DIR/merge.log"
set -m
gate_bg "$WD/w4-a.out"; w4a=$W_BG
gate_bg "$WD/w4-b.out"; w4b=$W_BG
set +m
wait "$w4a" 2>/dev/null; wait "$w4b" 2>/dev/null
w4="$(cat "$WD/w4-a.out" "$WD/w4-b.out" 2>/dev/null | env LC_ALL=C sort | tr '\n' '|')"
case "$w4" in
  "MERGE|PARK: base_not_current (main is 1 commit(s) ahead of the PR head "*"|") w4ok=1 ;; *) w4ok=0 ;;
esac
if [ "$w4ok" = 1 ] && [ "$(merges)" -eq 1 ] && [ "$(compares)" -eq 2 ]; then
  ok "W4 merge lock: two concurrent gates on one base ⇒ exactly ONE merge; the other read the moved base under the lock and parked base_not_current"
else
  no "W4 two lanes not serialised (verdicts='$w4' merges=$(merges) compares=$(compares))"
fi

# W5 — the lock is busy past the wait ⇒ PARK: merge_lock_busy naming the holder, 0 merges by the waiter.
reset_live; echo 4 > "$GH_STUB_DIR/compare-sleep"; rm -f "$GH_STUB_DIR/merge.log"
set -m; gate_bg "$WD/w5-a.out"; w5a=$W_BG; set +m
w_wait_for "$GH_STUB_DIR/compare.log" "/compare/" 50 || true
rm -f "$GH_STUB_DIR/compare-sleep"
gate_bg "$WD/w5-b.out" LOOMWRIGHT_MERGE_LOCK_WAIT=1; w5b=$W_BG
wait "$w5b" 2>/dev/null; w5bo="$(cat "$WD/w5-b.out" 2>/dev/null)"; w5m="$(merges)"
wait "$w5a" 2>/dev/null; w5ao="$(cat "$WD/w5-a.out" 2>/dev/null)"
case "$w5bo" in "PARK: merge_lock_busy (another merge into main is in progress — pid="*" pr=$PR since="*")") w5ok=1 ;; *) w5ok=0 ;; esac
if [ "$w5ok" = 1 ] && [ "$w5m" -eq 0 ] && [ "$w5ao" = MERGE ] && [ "$(merges)" -eq 1 ]; then
  ok "W5 merge lock: a waiter past LOOMWRIGHT_MERGE_LOCK_WAIT ⇒ PARK: merge_lock_busy naming the holder's pid and PR; the holder then merges alone"
else
  no "W5 busy lock wrong (waiter='$w5bo' merges-while-held=$w5m holder='$w5ao' merges=$(merges))"
fi

# W6 — a holder KILLED (-9, its whole process group, mid-compare) leaves the lock file and its stale holder note
# behind; the kernel dropped the lock with the process, so the next gate takes it at once and merges.
reset_live; echo 30 > "$GH_STUB_DIR/compare-sleep"; rm -f "$GH_STUB_DIR/merge.log"
set -m; gate_bg "$WD/w6-a.out"; w6a=$W_BG; set +m
w_wait_for "$GH_STUB_DIR/compare.log" "/compare/" 50 || true
w6note="$(cat "$W_LOCK.holder" 2>/dev/null)"
kill -9 -- "-$w6a" 2>/dev/null; wait "$w6a" 2>/dev/null
rm -f "$GH_STUB_DIR/compare-sleep"
w6t0="$(date +%s)"
gate "$(pass_ctx)" ; w6="$RUN_OUT|$(merges)"; w6dt=$(( $(date +%s) - w6t0 ))
case "$w6note" in "pid="*" pr=$PR since="*) w6n=1 ;; *) w6n=0 ;; esac
if [ "$w6n" = 1 ] && [ "$w6" = "MERGE|1" ] && [ "$w6dt" -lt 20 ]; then
  ok "W6 merge lock: a holder killed -9 mid-section left its lock file and note; the next gate took the lock at once (${w6dt}s) and merged once"
else
  no "W6 killed holder not recovered (note='$w6note' next='$w6' took=${w6dt}s)"
fi

# W7 — no HOME for the lock ⇒ PARK: merge_lock_unavailable (fail CLOSED), 0 merges, and no compare read.
reset_live; rm -f "$GH_STUB_DIR/merge.log"; printf '%s' "$(pass_ctx)" > "$WD/ctx.json"
w7="$( e_git_env env -u HOME -u XDG_CONFIG_HOME PATH="$BIN:$PATH" GH_STUB_DIR="$GH_STUB_DIR" GIT_CEILING_DIRECTORIES="$WD" bash "$GWD/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "$E_ROOT" 2>/dev/null | tail -n 1 )"
if [ "$w7" = "PARK: merge_lock_unavailable (no HOME for the merge lock)" ] && [ "$(merges)" -eq 0 ] && [ "$(compares)" -eq 0 ]; then
  ok "W7 merge lock: no HOME ⇒ PARK: merge_lock_unavailable; no compare, 0 merges"
else
  no "W7 no-HOME wrong (out='$w7' merges=$(merges) compares=$(compares))"
fi
reset_live

# W8 — the wait clamp: LOOMWRIGHT_MERGE_LOCK_WAIT is honoured only as a count in 0..999, by value (leading zeros
# dropped first, so 0999 is 999); 5000 (4+ digits), a
# non-numeric value and an empty one each fall back to the default 120 rather than being honoured. _ge_lock_wait is
# lifted out of the gate copy and run alone (no lock, no wait), so the case takes no time.
awk '/^_ge_lock_wait\(\) \{/ { on = 1 } on { print } on && /^}/ { exit }' "$GWD/automate-helpers.sh" > "$WD/w8-wait.sh"
w8_wait() { ( . "$WD/w8-wait.sh"; if [ "$#" -gt 0 ]; then LOOMWRIGHT_MERGE_LOCK_WAIT="$1" _ge_lock_wait; else unset LOOMWRIGHT_MERGE_LOCK_WAIT; _ge_lock_wait; fi ) 2>/dev/null; }
w8="$(w8_wait 5000)|$(w8_wait 1000)|$(w8_wait abc)|$(w8_wait 12x)|$(w8_wait '')|$(w8_wait)|$(w8_wait 999)|$(w8_wait 0)|$(w8_wait 7)|$(w8_wait 0999)|$(w8_wait 0007)|$(w8_wait 00000)|$(w8_wait 01000)"
if [ "$w8" = "120|120|120|120|120|120|999|0|7|999|7|0|120" ]; then
  ok "W8 merge-lock wait: 5000 and 1000 (outside 0..999), a non-numeric value, empty and unset ⇒ the default 120; 999, 0 and 7 are honoured, and so are zero-padded 0999, 0007 and 00000 (by value, not length), while 01000 is 1000 ⇒ 120"
else
  no "W8 merge-lock wait clamp wrong (5000|1000|abc|12x|empty|unset|999|0|7|0999|0007|00000|01000 ⇒ '$w8')"
fi
# W8b — the lock take reads its wait through that clamp, so the gate never polls longer than the resolved value.
w8b="$(awk '/^_ge_lock_take\(\) \{/ { on = 1 } on { print } on && /^}/ { exit }' "$GWD/automate-helpers.sh")"
case "$w8b" in *'w="$(_ge_lock_wait)"'*'"$w" 2>/dev/null'*) w8bok=1 ;; *) w8bok=0 ;; esac
case "$w8b" in *LOOMWRIGHT_MERGE_LOCK_WAIT*) w8bok=0 ;; esac
if [ "$w8bok" = 1 ]; then
  ok "W8b merge lock: _ge_lock_take takes its wait only from _ge_lock_wait and hands that value to the poll"
else
  no "W8b _ge_lock_take does not resolve its wait through _ge_lock_wait"
fi

# W9 — no python3 on PATH ⇒ the lock cannot be taken ⇒ PARK: merge_lock_unavailable (fail CLOSED), 0 merges, and
# no compare read. The gate runs on a PATH of links to every tool the harness PATH offers except python3*, so only
# _ge_lock_take's `command -v python3` route is exercised (HOME is set, the lock directory is writable).
mkdir -p "$WD/nopy"
( IFS=:; for d in $PATH; do [ -d "$d" ] || continue
    for t in "$d"/*; do n="${t##*/}"; case "$n" in python3*) continue ;; esac
      [ -x "$t" ] && [ ! -e "$WD/nopy/$n" ] && ln -s "$t" "$WD/nopy/$n" 2>/dev/null
    done
  done ) || true
reset_live; rm -f "$GH_STUB_DIR/merge.log"; printf '%s' "$(pass_ctx)" > "$WD/ctx.json"
if PATH="$BIN:$WD/nopy" command -v python3 >/dev/null 2>&1; then
  no "W9 precondition: python3 still resolves on the filtered PATH"
else
  w9="$( e_git_env env PATH="$BIN:$WD/nopy" GH_STUB_DIR="$GH_STUB_DIR" HOME="$WD/nohome" GIT_CEILING_DIRECTORIES="$WD" bash "$GWD/automate-helpers.sh" gate-eval "$PR" "$WD/ctx.json" --root "$E_ROOT" 2>/dev/null | tail -n 1 )"
  case "$w9" in "PARK: merge_lock_unavailable (could not take $WD/nohome/"*".lock)") w9ok=1 ;; *) w9ok=0 ;; esac
  if [ "$w9ok" = 1 ] && [ "$(merges)" -eq 0 ] && [ "$(compares)" -eq 0 ]; then
    ok "W9 merge lock: no python3 on PATH ⇒ PARK: merge_lock_unavailable; no compare, 0 merges"
  else
    no "W9 no-python3 wrong (out='$w9' merges=$(merges) compares=$(compares))"
  fi
fi
reset_live
