# =============================================================================
# 18-backlog-fixture — the BL fixture that 18-backlog and 18b-backlog-stamp both read (TAH_PREREQ names it for
# each): the hermetic gh / lane-status / right-size stubs, the bl_* helpers, the README state table, tree T0
# and the BL1 board over it (BL_DOC, which BL1 and BL10 assert on). Moved verbatim out of 18-backlog.sh
# (2026-12-11) so its legs can run in two pool groups: the one part took 173 s on a quiet CI runner.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 18-backlog-fixture; fi
# Every tree is a fresh copy of fixtures/backlog-state/tree/ (README there: one row per item and the
# state it must read); no leg reads the live .supervisor/requirements/. `gh`, `lane-status --json`
# and (where named) `right-size --json` are stubs; nothing reaches GitHub.
BL="$(mktemp -d)"; BL="$(cd "$BL" && pwd -P)"
BL_FIX="$HERE/fixtures/backlog-state"
BL_MUT="$(dirname "$H")/bl-mutant.sh"
mkdir -p "$BL/bin"
cat > "$BL/bin/gh" <<'STUB'
#!/usr/bin/env bash
# gh stub: one line per call to $BL_GH_LOG; BL_GH_FAIL=1 fails every call; `pr list --state
# merged|open` prints the fixture lists; reconcile-status's `--search` gets [].
echo "$*" >> "$BL_GH_LOG"
[ "${BL_GH_FAIL:-0}" = 1 ] && exit 1
case " $* " in *" --search "*) printf '[]'; exit 0 ;; esac
case " $* " in
  *" pr list "*"--state merged"*) cat "$BL_FIXDIR/gh/merged.json" ;;
  *" pr list "*"--state open"*) cat "$BL_FIXDIR/gh/open.json" ;;
  *) exit 1 ;;
esac
STUB
printf '#!/usr/bin/env bash\ncat "$BL_FIXDIR/lane-status.json"\n' > "$BL/bin/lanes"
cat > "$BL/bin/rsize" <<'STUB'
#!/usr/bin/env bash
# right-size stub: one line per call to $BL_RS_LOG; BL_RS_FAIL=1 exits 1; else every listed item `ok`.
echo "call $(grep -c . "$1") $2 $3" >> "$BL_RS_LOG"
[ "${BL_RS_FAIL:-0}" = 1 ] && exit 1
jq -R -s 'split("\n") | map(select(length > 0) | sub("^\\.supervisor/requirements/"; "") | sub("\\.md$"; "") | {item: ., verdict: "ok"})' "$1"
STUB
chmod +x "$BL/bin/gh" "$BL/bin/lanes" "$BL/bin/rsize"
# bl_tree <name> — a fresh copy of the fixture tree; prints its root
bl_tree() { mkdir -p "$BL/$1" && cp -R "$BL_FIX/tree/dot-supervisor" "$BL/$1/.supervisor" && printf '%s' "$BL/$1"; }
# bl_run <helper> <args...> — stdout BL_OUT, stderr BL_ERR, exit BL_RC (gh + lane-status stubbed)
bl_run() {
  local h="$1"; shift
  BL_RC=0
  BL_OUT="$(BL_FIXDIR="${BL_FIXDIR_OVR:-$BL_FIX}" BL_GH_LOG="$BL/gh.log" BL_RS_LOG="$BL/rs.log" LOOMWRIGHT_GH_BIN="$BL/bin/gh" \
    LOOMWRIGHT_LANE_STATUS_BIN="$BL/bin/lanes" bash "$h" "$@" 2>"$BL/err")" || BL_RC=$?
  BL_ERR="$(cat "$BL/err")"
}
bl_is() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 — got '$(printf '%s' "$2" | tr '\n' '|')', want '$(printf '%s' "$3" | tr '\n' '|')'"; fi; }
bl_sum() { (cd "$1" || exit 1; find .supervisor -type f -exec cksum {} \; | sort); }
# bl_mut_check <label> <anchor> <replacement|__DELETE__> <scenario_fn> <expected> — a COPY of the bundle
# with the FIRST line containing <anchor> replaced (or deleted), trusted only when the anchor is unique,
# the mutant non-empty, different and `bash -n` clean; <scenario_fn> must then print something other
# than <expected> (its leg turns red).
bl_mut_check() {
  local got
  BL_A="$2" BL_R="$3" awk 'BEGIN { a = ENVIRON["BL_A"]; r = ENVIRON["BL_R"] }
    !d && index($0, a) { d = 1; if (r == "__DELETE__") next; print r; next } { print }' "$H" > "$BL_MUT"
  if [ "$(grep -cF -- "$2" "$H")" = 1 ] && [ -s "$BL_MUT" ] && ! cmp -s "$H" "$BL_MUT" && bash -n "$BL_MUT" 2>/dev/null; then
    got="$("$4" "$BL_MUT")"
    if [ "$got" != "$5" ]; then ok "BL mutant ($1) turns its leg red"; else no "BL mutant ($1) did NOT discriminate: '$got'"; fi
  else
    no "BL mutant ($1) not gated (anchor not unique, mutant empty, identical, or bash -n failed)"
  fi
  rm -f "$BL_MUT"
}

# The README's state table is the expected answer: `| <item> | <state> | …` rows.
BL_WANT="$(awk -F '|' '/^\| `[a-z]/ { i = $2; s = $3; gsub(/[ `]/, "", i); gsub(/[ `]/, "", s); print i "\t" s }' "$BL_FIX/README.md" | env LC_ALL=C sort)"
T0="$(bl_tree t0)"

# The BL1 board (BL1 below and BL10 in 18b-backlog-stamp assert on it).
bl_run "$H" backlog --json --root "$T0"
BL_DOC="$BL_OUT"
