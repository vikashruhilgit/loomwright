#!/usr/bin/env bash
# run-self-tests: early
# (ci-local.sh early phase: static checks plus a stub replay, a few seconds — an unguarded part fails the run fast)
# test-split-part-guards.sh — every tracked split test part (`loomwright/scripts/test-*.d/*.sh`) refuses to run
# on its own, or re-execs its parent runner for itself, as its first command; and no fixture cd group in the
# next-step or setup-memory parts runs on after a failed cd.
#
# WHY: a part is meant to be sourced by its runner (`test-X.d/` -> `test-X.sh`), which sets up the fixture
# roots and counters its legs use. Run alone (`bash <part>`) it has none of that, and a `( cd "$X" && a; rm … )`
# group ran its rm in the caller's checkout (issue #994 deleted a live /automate run file). The guards were a
# convention no check enforced; this test enforces it for every runner at once.
#
# Nothing here is a hand list: the parts come from `git ls-files`, each part's runner from its directory
# name, the argument shape a re-exec guard must pass from that runner's own text, and the cd-group scan
# program from test-automate-trail.sh (its SG_SCAN assignment, read the way test-meta-sync.sh's
# sg_scan_of reads it). No real part or runner is ever run from here.
#
# Legs:
#   (G)  each tracked part's first command (non-blank, non-comment, within its first 15 lines) is an
#        accepted guard naming its own runner and its own stem:
#          - the one- or three-line re-exec form, exec'ing `bash` or `"${BASH:-bash}"` on
#            `"$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/<runner>.sh"` with `--part <stem>` when the
#            runner contains `"${1:-}" = --part`, and a bare `<stem>` otherwise;
#          - the refuse form `declare -F <fn> >/dev/null && [ -n "${<V>:-}" ] && [ -d "$<V>" ] || { echo
#            "${BASH_SOURCE[0]##*/}: run via <runner>.sh, never standalone (…)" >&2; exit 2; }`, with
#            `<fn>()` defined in that runner.
#   (G0) the check fails closed on a tree with no tracked parts.
#   (GC) control: a scratch copy of the tracked parts and runners passes; with planted mutants (no guard,
#        another runner, another stem, a command before the guard, the wrong argument shape for the runner,
#        a refuse-form function the runner does not define) it fails naming exactly the mutants.
#   (CD) the trail runner's cd-group scan, proven on that runner's own planted control lines first, finds no
#        hit in the next-step or setup-memory parts; it fails closed on an empty extraction or a control
#        mismatch. A runtime leg shows `( cd "${X:?}" || exit 1; … )` runs nothing for an empty or a missing X.
#   (R)  replay: in a scratch git checkout holding a sentinel run file, a copy of every tracked part beside a
#        stub runner per directory (all committed), each copy is run on its own from the checkout root. A
#        re-exec copy exits 0 with its stub's log exactly the argument its runner takes; a refuse copy exits
#        non-zero with one stderr line naming its runner and an empty stub log. Afterwards the sentinel is
#        byte-unchanged and the checkout is clean. A copy without an accepted guard is reported, never run.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
TAT="$HERE/test-automate-trail.sh"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass + 1)); }
no() { echo "FAIL: $1"; fail=$((fail + 1)); }

T="$(mktemp -d)" || { echo "FAIL: mktemp -d"; exit 1; }
T="$(cd "${T:?}" && pwd -P)" || { echo "FAIL: cannot resolve the scratch dir"; exit 1; }
trap 'rm -rf "$T"' EXIT
# Scratch git trees only: no global/system config, hooks, excludes or signing can reach them.
spg_git() {
  GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null git -c user.name=spg -c user.email=spg@example.invalid \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null -c core.excludesFile=/dev/null -c init.defaultBranch=main "$@"
}
SPG_PATHSPEC=':(glob)loomwright/scripts/test-*.d/*.sh'

# spg_verdict <part file> <stem> <runner name> <runner file> — one line:
#   reexec|<argument>   the first command is the accepted re-exec guard for that runner and stem
#   refuse|<runner>     the first command is the accepted refuse guard, its function defined in the runner
#   bad|<reason>        anything else
spg_verdict() {
  local f="$1" stem="$2" r="$3" rf="$4" n l l2 l3 arg b p iff re fn
  [ -f "$rf" ] || { echo "bad|its runner $r.sh is missing"; return 0; }
  n="$(awk 'NR > 15 { exit } /^[ \t]*(#|$)/ { next } { print NR; exit }' "$f")"
  [ -n "$n" ] || { echo "bad|no command within its first 15 lines"; return 0; }
  l="$(awk -v n="$n" 'NR == n { sub(/^[ \t]+/, ""); print; exit }' "$f")"
  l2="$(awk -v n="$n" 'NR == n + 1 { sub(/^[ \t]+/, ""); print; exit }' "$f")"
  l3="$(awk -v n="$n" 'NR == n + 2 { sub(/^[ \t]+/, ""); print; exit }' "$f")"
  if grep -qF '"${1:-}" = --part' "$rf"; then arg="--part $stem"; else arg="$stem"; fi
  p='"$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/'"$r"'.sh"'
  iff='if [ "${BASH_SOURCE[0]}" = "$0" ]; then'
  for b in bash '"${BASH:-bash}"'; do
    if [ "$l" = "$iff exec $b $p $arg; fi" ] || { [ "$l" = "$iff" ] && [ "$l2" = "exec $b $p $arg" ] && [ "$l3" = fi ]; }; then
      echo "reexec|$arg"; return 0
    fi
  done
  re='^declare -F ([A-Za-z_][A-Za-z0-9_]*) >/dev/null && [[] -n "[$][{]([A-Za-z_][A-Za-z0-9_]*):-[}]" []] && [[] -d "[$]([A-Za-z_][A-Za-z0-9_]*)" []] [|][|] [{] echo "[$][{]BASH_SOURCE[[]0[]]##[*]/[}]: run via ([A-Za-z0-9._-]+)[.]sh, never standalone [(][^)]*[)]" >&2; exit 2; [}]$'
  if [[ $l =~ $re ]]; then
    fn="${BASH_REMATCH[1]}"
    if [ "${BASH_REMATCH[2]}" != "${BASH_REMATCH[3]}" ]; then echo "bad|its refuse guard tests two different variables"; return 0; fi
    if [ "${BASH_REMATCH[4]}" != "$r" ]; then echo "bad|its refuse guard names ${BASH_REMATCH[4]}.sh, not its runner $r.sh"; return 0; fi
    if ! grep -qE "^[[:space:]]*${fn}[(][)][[:space:]]*[{]" "$rf"; then echo "bad|its refuse guard tests $fn(), which $r.sh does not define"; return 0; fi
    echo "refuse|$r"; return 0
  fi
  case "$l" in
    "$iff"*) echo "bad|line $n is a re-exec guard, but not the one for $r.sh with argument '$arg'" ;;
    'declare -F '*) echo "bad|line $n is not the accepted refuse guard naming $r.sh" ;;
    *) echo "bad|its first command (line $n) is not a standalone guard" ;;
  esac
  return 0
}

# spg_parts <root> — the tracked parts, one repo-relative path per line.
spg_parts() { git -C "$1" ls-files -- "$SPG_PATHSPEC" 2>/dev/null; }
# spg_runner_of <part path> — test-X.d/<stem>.sh -> test-X
spg_runner_of() { local d="${1%/*}"; d="${d##*/}"; printf '%s' "${d%.d}"; }

# spg_check <root> — prints `<part>: <reason>` per part without an accepted guard.
# Status: 0 all guarded, 1 at least one not, 2 no tracked part at all (fail closed).
spg_check() {
  local root="$1" list p r stem v rc=0
  list="$(spg_parts "$root")"
  if [ -z "$list" ]; then echo "no tracked part matches $SPG_PATHSPEC under $root"; return 2; fi
  while IFS= read -r p; do
    r="$(spg_runner_of "$p")"; stem="${p##*/}"; stem="${stem%.sh}"
    v="$(spg_verdict "$root/$p" "$stem" "$r" "$root/loomwright/scripts/$r.sh")"
    case "$v" in bad\|*) echo "$p: ${v#bad|}"; rc=1 ;; esac
  done <<EOF
$list
EOF
  return "$rc"
}

# ---- (G) the real tree ------------------------------------------------------------------------------------
echo "== G. every tracked part's first command is an accepted standalone guard =="
g_out="$(spg_check "$REPO")"; g_rc=$?
g_n="$(spg_parts "$REPO" | grep -c .)"
if [ "$g_rc" -eq 0 ] && [ -z "$g_out" ]; then
  ok "G all $g_n tracked parts open with the re-exec or refuse guard naming their own runner and stem"
else
  while IFS= read -r g_l; do [ -n "$g_l" ] && no "G $g_l"; done <<EOF
$g_out
EOF
  [ "$g_rc" -ne 0 ] || no "G the check printed failures but returned 0"
fi

# ---- (G0) fail closed on no parts -------------------------------------------------------------------------
G0="$T/empty-tree"; mkdir -p "$G0/loomwright/scripts" && spg_git init -q "$G0"
g0_out="$(spg_check "$G0")"; g0_rc=$?
[ "$g0_rc" -eq 2 ] && [ -n "$g0_out" ] && ok "G0 a tree with no tracked part fails closed (status 2, named)" \
  || no "G0 a tree with no tracked part read as status $g0_rc: $g0_out"

# ---- (GC) control: copies pass, planted mutants are named -------------------------------------------------
echo "== GC. control: planted unguarded parts are named, unmodified copies pass =="
GC="$T/control-tree"; mkdir -p "$GC" && spg_git init -q "$GC"
gc_list="$(spg_parts "$REPO")"
while IFS= read -r p; do
  [ -n "$p" ] || continue
  mkdir -p "$GC/${p%/*}" && cp "$REPO/$p" "$GC/$p"
  r="$(spg_runner_of "$p")"; [ -f "$GC/loomwright/scripts/$r.sh" ] || cp "$HERE/$r.sh" "$GC/loomwright/scripts/$r.sh"
done <<EOF
$gc_list
EOF
spg_git -C "$GC" add -A
gc_out="$(spg_check "$GC")"; gc_rc=$?
if [ -n "$gc_list" ] && [ "$gc_rc" -eq 0 ] && [ -z "$gc_out" ]; then ok "GC the unmodified copies pass"
else no "GC the unmodified copies read as status $gc_rc: $(printf '%s' "$gc_out" | tr '\n' '|')"; fi
# Each mutant rewrites one copy (or adds one part); spg_mut <path> <awk program> rewrites the copy in place.
spg_mut() { awk "$2" "$GC/$1" > "$GC/$1.tmp" && mv "$GC/$1.tmp" "$GC/$1"; }
NSD=loomwright/scripts/test-automate-next-step.d; TAHD=loomwright/scripts/test-automate-helpers.d
SMD=loomwright/scripts/test-setup-memory.d; TATD=loomwright/scripts/test-automate-trail.d
LND=loomwright/scripts/test-automate-lanes.d; MSD=loomwright/scripts/test-meta-sync.d
gc_want=""
gc_plant() { gc_want="$gc_want$1
"; }
# (a) no guard at all
printf '# a part with no guard\necho unguarded\n' > "$GC/$SMD/97-no-guard.sh"; gc_plant "$SMD/97-no-guard.sh"
# (b) another stem; another runner (re-exec and refuse forms)
spg_mut "$NSD/07-doc-mirror.sh" '!d && /--part 07-doc-mirror; fi$/ { sub(/--part 07-doc-mirror; fi$/, "--part 08-coordinator-model; fi"); d = 1 } { print }'
gc_plant "$NSD/07-doc-mirror.sh"
spg_mut "$TAHD/03-intake.sh" '!d && /test-automate-helpers[.]sh" 03-intake; fi$/ { sub(/test-automate-helpers[.]sh/, "test-automate-lanes.sh"); d = 1 } { print }'
gc_plant "$TAHD/03-intake.sh"
spg_mut "$MSD/02-guards-mode-base.sh" '!d && /run via test-meta-sync[.]sh, never standalone/ { sub(/run via test-meta-sync[.]sh/, "run via test-automate-trail.sh"); d = 1 } { print }'
gc_plant "$MSD/02-guards-mode-base.sh"
# (c) a command before the guard
spg_mut "$TATD/02-closeout.sh" '!d && /^declare -F / { print "echo early"; d = 1 } { print }'
gc_plant "$TATD/02-closeout.sh"
# (d) the wrong argument shape for the runner: a bare stem for next-step, --part <stem> for helpers
spg_mut "$NSD/12-dismissed-batch.sh" '!d && /--part 12-dismissed-batch$/ { sub(/--part 12-dismissed-batch$/, "12-dismissed-batch"); d = 1 } { print }'
gc_plant "$NSD/12-dismissed-batch.sh"
spg_mut "$TAHD/01-config.sh" '!d && / 01-config; fi$/ { sub(/ 01-config; fi$/, " --part 01-config; fi"); d = 1 } { print }'
gc_plant "$TAHD/01-config.sh"
# (e) a refuse guard testing a function its runner does not define
spg_mut "$LND/03-fixes-to-finalize.sh" '!d && /^declare -F tal_pgrep / { sub(/tal_pgrep/, "tal_nonesuch"); d = 1 } { print }'
gc_plant "$LND/03-fixes-to-finalize.sh"
spg_git -C "$GC" add -A
gc_out="$(spg_check "$GC")"; gc_rc=$?
gc_got="$(printf '%s\n' "$gc_out" | sed 's/: .*//' | grep . | env LC_ALL=C sort)"
gc_want="$(printf '%s' "$gc_want" | grep . | env LC_ALL=C sort)"
if [ "$gc_rc" -eq 1 ] && [ -n "$gc_want" ] && [ "$gc_got" = "$gc_want" ]; then
  ok "GC the check fails naming exactly the planted mutants: $(printf '%s' "$gc_got" | sed 's|.*/||' | tr '\n' ' ')"
else
  no "GC the check (status $gc_rc) named: $(printf '%s' "$gc_got" | tr '\n' ' ') — want: $(printf '%s' "$gc_want" | tr '\n' ' ')"
fi

# ---- (CD) fixture cd groups stop on a failed cd -----------------------------------------------------------
echo "== CD. no next-step or setup-memory fixture cd group runs on after a failed cd =="
# The scan program is test-automate-trail.sh's SG_SCAN, read as test-meta-sync.sh's sg_scan_of reads it (the
# text keeps its surrounding single quotes, stripped here), never a third copy. Proven on that runner's
# own planted control lines before it is trusted on the parts.
sg_scan_of() { awk '/^[ \t]*SG_SCAN=\047/ { f = 1; sub(/^[ \t]*SG_SCAN=/, "") } f { print } f && /\047$/ { exit }' "$1"; }
sg_span() {  # <file> <first-line prefix> <last-line suffix>: that span, leading whitespace stripped
  SGS_S="$2" SGS_E="$3" awk '{ sub(/^[ \t]+/, "") } !f && index($0, ENVIRON["SGS_S"]) == 1 { f = 1 }
    f { print; n = length($0); m = length(ENVIRON["SGS_E"]); if (n >= m && substr($0, n - m + 1) == ENVIRON["SGS_E"]) exit }' "$1"
}
cd_raw="$(sg_scan_of "$TAT")"
cd_prog=""
case "$cd_raw" in
  \'*\') cd_prog="${cd_raw#\'}"; cd_prog="${cd_prog%\'}" ;;
esac
cd_trust=0
if [ -z "$cd_prog" ]; then
  no "CD the SG_SCAN program read from test-automate-trail.sh is empty or not single-quoted — the scan is not trusted (fail closed)"
else
  ok "CD the SG_SCAN program was read from test-automate-trail.sh ($(printf '%s\n' "$cd_prog" | grep -c .) lines)"
  cd_ctl_src="$(sg_span "$TAT" "printf '%s\n' '( cd \"\$P\" && git checkout -q -- README; rm -f stray.txt )'" ' > "$SGC"')"
  mkdir -p "$T/cd-ctl"
  cd_ctl_out=""
  if [ -n "$cd_ctl_src" ]; then
    printf '%s\n' "$cd_ctl_src" > "$T/cd-ctl/gen.sh"
    ( cd "$T/cd-ctl" || exit 1; env -i PATH="$PATH" SGC="$T/cd-ctl/control.sh" "${BASH:-bash}" "$T/cd-ctl/gen.sh" </dev/null >/dev/null 2>&1 )
    [ -s "$T/cd-ctl/control.sh" ] && cd_ctl_out="$(awk -v F=control "$cd_prog" "$T/cd-ctl/control.sh" 2>&1)"
  fi
  if [ -n "$cd_ctl_out" ] && [ "$cd_ctl_out" = "$(printf 'control:1\ncontrol:2\ncontrol:3\ncontrol:4\ncontrol:8\ncontrol:12\ncontrol:14')" ]; then
    ok "CD control: the program flags exactly test-automate-trail.sh's planted unsafe shapes (control:1 2 3 4 8 12 14)"
    cd_trust=1
  else
    no "CD control: the program read test-automate-trail.sh's planted lines as '$(printf '%s' "$cd_ctl_out" | tr '\n' ' ')' (control span $( [ -n "$cd_ctl_src" ] && echo found || echo missing)) — the scan is not trusted (fail closed)"
  fi
fi
if [ "$cd_trust" = 1 ]; then
  cd_parts="$(spg_parts "$REPO" | grep -E '^loomwright/scripts/test-(automate-next-step|setup-memory)[.]d/')"
  cd_hits=""
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    cd_hits="$cd_hits$(awk -v F="$p" "$cd_prog" "$REPO/$p" 2>&1)
"
  done <<EOF
$cd_parts
EOF
  cd_hits="$(printf '%s' "$cd_hits" | grep -v '^$')"
  if [ -z "$cd_parts" ]; then no "CD no tracked next-step or setup-memory part to scan (fail closed)"
  elif [ -z "$cd_hits" ]; then ok "CD no next-step or setup-memory part opens a cd group that runs on after a failed cd ($(printf '%s\n' "$cd_parts" | grep -c .) parts)"
  else no "CD cd group(s) that run on after a failed cd: $(printf '%s' "$cd_hits" | tr '\n' ' ')"; fi
fi
# Runtime: ${X:?} stops the group on an empty operand (macOS /bin/bash 3.2's cd "" is a successful no-op),
# || exit 1 on a missing directory; a real directory still runs the group (the leg is not vacuous).
cd_m="$T/cd-marker"; cd_x=""
( cd "${cd_x:?}" || exit 1; : > "$cd_m" ) 2>/dev/null; cd_rc1=$?
cd_x="$T/no-such-dir"
( cd "${cd_x:?}" || exit 1; : >> "$cd_m" ) 2>/dev/null; cd_rc2=$?
cd_x="$T/cd-ctl"; mkdir -p "$cd_x"
( cd "${cd_x:?}" || exit 1; : > "$T/cd-ran" ) 2>/dev/null; cd_rc3=$?
if [ "$cd_rc1" -ne 0 ] && [ "$cd_rc2" -ne 0 ] && [ ! -e "$cd_m" ] && [ "$cd_rc3" -eq 0 ] && [ -f "$T/cd-ran" ]; then
  ok "CD ( cd \"\${X:?}\" || exit 1; … ) runs nothing when X is empty or missing, and runs for a real directory (${BASH_VERSION})"
else
  no "CD runtime: empty rc=$cd_rc1, missing rc=$cd_rc2, marker $( [ -e "$cd_m" ] && echo written || echo absent); real-dir rc=$cd_rc3"
fi

# ---- (R) replay: each copy run on its own from a scratch checkout -----------------------------------------
echo "== R. a copy of each part run on its own touches nothing (stub runners, scratch checkout) =="
RX="$T/replay"; RL="$T/replay-logs"; mkdir -p "$RX/.supervisor/automate" "$RL" && spg_git init -q "$RX"
printf 'sentinel run\n' > "$RX/.supervisor/automate/sentinel-run.md"
cp "$RX/.supervisor/automate/sentinel-run.md" "$T/sentinel.orig"
r_list="$(spg_parts "$REPO")"
while IFS= read -r p; do
  [ -n "$p" ] || continue
  mkdir -p "$RX/${p%/*}" && cp "$REPO/$p" "$RX/$p"
  r="$(spg_runner_of "$p")"
  [ -f "$RX/loomwright/scripts/$r.sh" ] || printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexit 0\n' "$RL/$r.log" > "$RX/loomwright/scripts/$r.sh"
done <<EOF
$r_list
EOF
spg_git -C "$RX" add -A && spg_git -C "$RX" commit -q -m replay-fixture
r_n=0
while IFS= read -r p; do
  [ -n "$p" ] || continue
  r="$(spg_runner_of "$p")"; stem="${p##*/}"; stem="${stem%.sh}"
  # The verdict reads the REAL runner (its --part support, its function), never the stub beside the copy.
  v="$(spg_verdict "$RX/$p" "$stem" "$r" "$HERE/$r.sh")"
  case "$v" in bad\|*) no "R $p: ${v#bad|} — not run standalone"; continue ;; esac
  rm -f "$RL/$r.log"
  ( cd "$RX" || exit 1; env -i PATH="$PATH" HOME="$T/home" "${BASH:-bash}" "$p" </dev/null >"$T/r.out" 2>"$T/r.err" ); r_rc=$?
  r_log="$(cat "$RL/$r.log" 2>/dev/null)"
  case "$v" in
    reexec\|*)
      if [ "$r_rc" -eq 0 ] && [ "$r_log" = "${v#reexec|}" ]; then r_n=$((r_n + 1))
      else no "R $p run standalone: rc=$r_rc, $r.sh stub got '$(printf '%s' "$r_log" | tr '\n' '|')' (want '${v#reexec|}')"; fi ;;
    refuse\|*)
      r_err="$(cat "$T/r.err")"
      if [ "$r_rc" -ne 0 ] && [ -z "$r_log" ] && [ "$(printf '%s\n' "$r_err" | grep -c .)" = 1 ] \
         && case "$r_err" in "$stem.sh: run via $r.sh, never standalone "*) true ;; *) false ;; esac; then r_n=$((r_n + 1))
      else no "R $p run standalone: rc=$r_rc, stub log '$(printf '%s' "$r_log" | tr '\n' '|')', stderr '$(printf '%s' "$r_err" | head -n 3 | tr '\n' '|')'"; fi ;;
  esac
done <<EOF
$r_list
EOF
r_total="$(printf '%s\n' "$r_list" | grep -c .)"
[ "$r_total" -gt 0 ] && [ "$r_n" = "$r_total" ] && ok "R all $r_total copies run standalone either re-exec their stub runner with their own argument (exit 0) or refuse naming their runner (stub untouched)" \
  || no "R $r_n of $r_total copies behaved"
cmp -s "$T/sentinel.orig" "$RX/.supervisor/automate/sentinel-run.md" && ok "R the sentinel run file is byte-unchanged" \
  || no "R the sentinel run file changed or is gone"
r_st="$(spg_git -C "$RX" status --porcelain --untracked-files=all 2>&1)"
if [ -z "$r_st" ] && spg_git -C "$RX" diff --quiet; then ok "R the scratch checkout is clean (git status --porcelain empty, git diff --quiet)"
else no "R the scratch checkout changed: $(printf '%s' "$r_st" | head -n 5 | tr '\n' '|')"; fi

echo
echo "test-split-part-guards: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
