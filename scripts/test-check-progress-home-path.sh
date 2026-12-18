#!/usr/bin/env bash
# test-check-progress-home-path.sh — self-test for scripts/check-progress-home-path.sh. Offline fixtures
# under a temp root (each carries a copy of the REAL runfile.sh, so the wiring rule reads real code), plus
# mutation controls: the real runfile.sh with its tidy call removed, and with progress_append installing
# some other way, must both turn the gate red. Root scripts/test-*.sh are not globbed by run-self-tests.sh;
# CI runs this file explicitly beside the gate.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../loomwright/scripts/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
GATE="$HERE/check-progress-home-path.sh"
RUNFILE="$REPO/loomwright/scripts/automate-helpers.d/runfile.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/test-cphp.XXXXXX")"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass + 1)); }
no() { echo "  FAIL: $1"; fail=$((fail + 1)); }

fx() { # <name> <script body> — a fixture root with the real runfile.sh and one scanned script
  local d="$T/$1"
  mkdir -p "$d/loomwright/scripts/automate-helpers.d" "$d/loomwright/hooks"
  cp "$RUNFILE" "$d/loomwright/scripts/automate-helpers.d/runfile.sh"
  printf '%s\n' "$2" > "$d/loomwright/scripts/writer.sh"
  echo "$d"
}
run() { OUT="$(bash "$GATE" --root "$1" 2>&1)"; RC=$?; }
expect_ok()  { run "$2"; [ "$RC" -eq 0 ] && ok "$1" || no "$1 (rc=$RC) $OUT"; }
expect_hit() { run "$2"; if [ "$RC" -eq 1 ] && grep -qF -- "$3" <<<"$OUT"; then ok "$1"; else no "$1 (rc=$RC, want [$3]) $OUT"; fi; }

echo "== check-progress-home-path self-test =="
expect_ok "the real tree is clean" "$REPO"
expect_ok "a writer naming paths from the checkout root passes" \
  "$(fx clean 'bash "$H" progress-append "$rf_abs" "marker written — .supervisor/automate/$run.closeout-leftover"')"
expect_hit "progress-append whose LINE carries \$HOME is named file:line" \
  "$(fx home 'bash "$H" progress-append "$rf" "kept $HOME/wt"')" "callsite — loomwright/scripts/writer.sh:1:"
expect_hit "… \${HOME} too" "$(fx home2 'bash "$H" progress-append "$rf" "kept ${HOME}/wt"')" "callsite — "
expect_hit "… \$(pwd) too" "$(fx pwd 'bash "$H" progress-append "$rf" "at $(pwd)/x"')" "callsite — "
expect_hit "… a literal /Users/<name>/ too" "$(fx lit 'bash "$H" progress-append "$rf" "see /Users/jane/x"')" "callsite — "
expect_ok "the run-file (first) argument may be absolute: only the LINE counts" \
  "$(fx first 'bash "$H" progress-append "$rf_abs" "plain line"')"
expect_hit "a wrapper function's call is checked on all its arguments (derived, not listed)" \
  "$(fx wrap 'progress() { bash "$H" progress-append "$rf_abs" "$(iso) w: $1" >/dev/null; }
progress "salvage: bash x.sh closeout-settle $rf_abs item"')" "callsite — loomwright/scripts/writer.sh:2:"
expect_hit "a backslash-continued call is joined and named at its first line" \
  "$(fx cont 'x=1
bash "$H" progress-append "$rf" \
  "kept $HOME/wt"')" "callsite — loomwright/scripts/writer.sh:2:"
expect_ok "a comment line is ignored" "$(fx comment '# bash "$H" progress-append "$rf" "kept $HOME/wt"')"
expect_ok "a line carrying # progress-path-ok: <why> is exempt" \
  "$(fx exempt 'bash "$H" progress-append "$rf" "kept $HOME/wt"  # progress-path-ok: test fixture')"
d="$(fx tests 'true')"; mkdir -p "$d/loomwright/scripts/test-x.d" "$d/loomwright/scripts/fixtures"
printf '%s\n' 'bash "$H" progress-append "$rf" "kept $HOME/wt"' > "$d/loomwright/scripts/test-x.sh"
cp "$d/loomwright/scripts/test-x.sh" "$d/loomwright/scripts/test-x.d/a.sh"; cp "$d/loomwright/scripts/test-x.sh" "$d/loomwright/scripts/fixtures/b.sh"
expect_ok "tests and fixtures are not scanned" "$d"
mkdir -p "$T/empty"; expect_hit "zero scanned files fails closed" "$T/empty" "no files scanned"

# mutation controls on the REAL runfile.sh: the wiring rule is load-bearing
d="$(fx mut1 'true')"; m="$d/loomwright/scripts/automate-helpers.d/runfile.sh"
grep -v '^  _runfile_tidy_progress_home "\$staged"' "$RUNFILE" > "$m"
if cmp -s "$RUNFILE" "$m"; then no "mutation control 1: the patch changed nothing — inconclusive"
else expect_hit "mutation control 1: _runfile_install without the tidy call turns the gate red" "$d" "wiring — "; fi
d="$(fx mut2 'true')"; m="$d/loomwright/scripts/automate-helpers.d/runfile.sh"
sed 's/^  _runfile_install "\$tmp" "\$out" title progress-append$/  mv -f "$tmp" "$out"/' "$RUNFILE" > "$m"
if cmp -s "$RUNFILE" "$m"; then no "mutation control 2: the patch changed nothing — inconclusive"
else expect_hit "mutation control 2: progress_append installing around _runfile_install turns the gate red" "$d" "wiring — "; fi

echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
