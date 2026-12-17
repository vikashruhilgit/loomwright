#!/usr/bin/env bash
# test-lane-catchup.sh — automate-lanes.sh `lane-catchup`, the catch-up check a lane's GATE runs before its
# READY park (skills/automate-loop/lanes.md "Catch up before the READY park"; the driver's route is pinned by
# test-automate-next-step.d/26-lane-catchup.sh).
#
# WHY THIS EXISTS (run automate-2026-12-09-005520, wave 7, 2026-12-16): lane L19 parked ready with loop-inventory
# id AL-660 while main took its own AL-660. Each branch was green alone and the merge was textually clean, so the
# duplicate id surfaced only in the wave build's full local CI, about 70 minutes in, twice. The lane can see it in
# seconds: merge the latest base into a throwaway tree and run the project's cheap checks there.
#
# Fixture: a scratch repo with a bare origin. Its `scripts/ci-local.sh --list` prints `early:` entries the way the
# real one does; one entry (scripts/check-ids.sh) fails on a duplicate `AL-<n>` id in inventory.md, like
# test-loop-inventory.sh. The lane branch L and origin/main each add a row with the SAME next id (AL-661), in
# different sections, so the merge is textually clean.
#
# CHECKED:
#   (A) the clash: L alone is green, main alone is green, and lane-catchup on L reads `red — the merge with
#       origin/main (…): scripts/check-ids.sh — FAIL AL-661: duplicate id …`.
#       MUTATION CONTROL (AM): main's row renumbered to AL-662 ⇒ `behind — 1 commit(s) behind origin/main …; the
#       merge is clean; cheap checks green (2 early entries)`, so (A)'s red is the clash and nothing else.
#   (B) a conflict: main and L edit the same line ⇒ `conflict — merging origin/main (…) conflicts in notes.md`.
#   (C) current: L already contains origin/main ⇒ `current — HEAD contains origin/main …; cheap checks green`.
#   (D) a red check on L's own tree (no base move) ⇒ `red — HEAD: …`.
#   (E) read-only on the lane: after every call L's HEAD, branch, index and working tree are as they were, and
#       no worktree is left registered.
#   (F) fail CLOSED: no origin ⇒ `unknown — git fetch origin main failed`; not a checkout ⇒ `unknown — …`.
#   (G) no scripts/ci-local.sh ⇒ `…; cheap checks: none (no scripts/ci-local.sh)`.
#   (H) a merge that fails with no conflicting file (a failing pre-merge-commit hook standing in for a lock or an
#       internal error) ⇒ `unknown — merging origin/main (…) failed with no conflicting file: <git's message>`,
#       never `conflict — … unknown files`; the lane checkout untouched.
# NOT CHECKED: the driver's routing of each verdict (26-lane-catchup); the real early set (ci-local.sh --list).
# usage: test-lane-catchup.sh. bash 3.2 + BSD userland; git only (local, no network). Exit 0 = pass, 1 = fail.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LANES="$HERE/automate-lanes.sh"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
finish() { echo "RESULT: $pass/$((pass+fail)) passed"; [ "$fail" -eq 0 ]; exit $?; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP" 2>/dev/null' EXIT
export HOME="$TMP/home"; mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid \
  GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
catchup() { bash "$LANES" lane-catchup "$@" 2>/dev/null; }

# fixture <name> — $TMP/<name>/w (the lane checkout, on branch L) with $TMP/<name>/origin.git; the base commit
# holds inventory.md (two sections, AL-659 and AL-660), notes.md and the two scripts
fixture() {
  local d="$TMP/$1"
  W="$d/w"; mkdir -p "$W/scripts" || return 1
  git init -q --bare "$d/origin.git" && git -C "$W" init -q && git -C "$W" remote add origin "$d/origin.git" || return 1
  cat > "$W/scripts/ci-local.sh" <<'CI'
#!/usr/bin/env bash
# the fixture's stand-in: --list prints the early set the way scripts/ci-local.sh does
case "${1:-}" in --list) printf 'gate: scripts/check-ids.sh\nearly: scripts/check-ids.sh\nearly: scripts/check-notes.sh\nphases: 2 early, 0 in the pool\n' ;; *) exit 1 ;; esac
CI
  cat > "$W/scripts/check-ids.sh" <<'CK'
#!/usr/bin/env bash
# every `| AL-<n> |` row id once (the loop-inventory checker's duplicate-id rule)
d="$(grep -oE '^\| AL-[0-9]+ \|' inventory.md | sort | uniq -d)"
[ -z "$d" ] && { echo "ids: ok"; exit 0; }
printf '%s\n' "$d" | while read -r _ id _; do echo "FAIL $id: duplicate id (inventory and inventory)"; done; exit 1
CK
  printf '#!/usr/bin/env bash\ngrep -q "^notes" notes.md\n' > "$W/scripts/check-notes.sh"
  printf '## One\n| AL-659 | one |\n\n## Two\n| AL-660 | two |\n' > "$W/inventory.md"
  printf 'notes\nline two\n' > "$W/notes.md"
  ( cd "$W" && git add -A && git commit -qm O && git push -q origin HEAD:main && git checkout -q -b L ) >/dev/null 2>&1
}
# on_main <cmd…> — one commit on origin/main (a temp clone), never in the lane checkout
on_main() {
  local c="$TMP/main.$$.$RANDOM"
  git clone -q "$(git -C "$W" remote get-url origin)" "$c" >/dev/null 2>&1 || return 1
  ( cd "$c" && git checkout -q main && eval "$1" && git commit -qam M && git push -q origin HEAD:main ) >/dev/null 2>&1
  local rc=$?; rm -rf "$c"; return "$rc"
}
snap() { printf '%s|%s|%s|%s' "$(git -C "$W" rev-parse HEAD)" "$(git -C "$W" symbolic-ref -q --short HEAD)" \
  "$(git -C "$W" status --porcelain)" "$(git -C "$W" worktree list --porcelain | grep -c '^worktree ')"; }
green_alone() { ( cd "$1" && bash scripts/check-ids.sh >/dev/null 2>&1 ); }

echo "== (A) two branches take the same next id"
fixture clash || { no "(A) fixture"; finish; }
( cd "$W" && awk '{ print } /AL-659/ { print "| AL-661 | lane row |" }' inventory.md > i.t && mv i.t inventory.md && git commit -qam "L: AL-661" ) >/dev/null 2>&1
on_main 'awk '"'"'{ print } /AL-660/ { print "| AL-661 | main row |" }'"'"' inventory.md > i.t && mv i.t inventory.md' || { no "(A) main commit"; finish; }
before="$(snap)"
if green_alone "$W"; then ok "(A0) the lane branch alone is green"; else no "(A0) the lane branch alone is red"; fi
c="$TMP/mainco"; git clone -q -b main "$TMP/clash/origin.git" "$c" >/dev/null 2>&1
if green_alone "$c"; then ok "(A0) origin/main alone is green"; else no "(A0) origin/main alone is red"; fi
out="$(catchup "$W" --base main)"
case "$out" in
  "lane-catchup: red — the merge with origin/main ("*"): scripts/check-ids.sh — FAIL AL-661: duplicate id (inventory and inventory)")
    ok "(A) the second branch's catch-up reads red, naming the clash: $out" ;;
  *) no "(A) want red naming AL-661, got: $out" ;;
esac
[ "$(snap)" = "$before" ] && ok "(E) the lane checkout is untouched after (A)" || no "(E) after (A): $(snap) vs $before"
echo "== (AM) mutation control: main's row renumbered"
on_main 'sed "s/| AL-661 | main row |/| AL-662 | main row |/" inventory.md > i.t && mv i.t inventory.md' || no "(AM) renumber commit"
out="$(catchup "$W" --base main)"
case "$out" in
  "lane-catchup: behind — 2 commit(s) behind origin/main ("*"); the merge is clean; cheap checks green (2 early entries)")
    ok "(AM) renumbered ⇒ behind, the merge clean and green: (A)'s red was the clash" ;;
  *) no "(AM) want behind + green, got: $out" ;;
esac

echo "== (B) a merge conflict"
fixture conflict || { no "(B) fixture"; finish; }
( cd "$W" && printf 'notes\nlane edit\n' > notes.md && git commit -qam "L: notes" ) >/dev/null 2>&1
on_main 'printf "notes\nmain edit\n" > notes.md' || no "(B) main commit"
before="$(snap)"
out="$(catchup "$W" --base main)"
case "$out" in
  "lane-catchup: conflict — merging origin/main ("*") conflicts in notes.md") ok "(B) conflict named: $out" ;;
  *) no "(B) want the conflict on notes.md, got: $out" ;;
esac
[ "$(snap)" = "$before" ] && [ ! -e "$W/.git/MERGE_HEAD" ] && ok "(E) the lane checkout is untouched after (B)" || no "(E) after (B): $(snap) vs $before"

echo "== (C) current, (D) red on the lane's own tree"
fixture current || { no "(C) fixture"; finish; }
( cd "$W" && printf 'notes\nlane\n' > notes.md && git commit -qam "L: notes" ) >/dev/null 2>&1
out="$(catchup "$W" --base main)"
case "$out" in
  "lane-catchup: current — HEAD contains origin/main ("*"); cheap checks green (2 early entries)") ok "(C) current: $out" ;;
  *) no "(C) want current + green, got: $out" ;;
esac
( cd "$W" && printf 'broken\n' > notes.md && git commit -qam "L: break notes" ) >/dev/null 2>&1
out="$(catchup "$W" --base main)"
case "$out" in "lane-catchup: red — HEAD: scripts/check-notes.sh — "*) ok "(D) red on HEAD: $out" ;; *) no "(D) want red on HEAD, got: $out" ;; esac
[ "$(git -C "$W" worktree list --porcelain | grep -c '^worktree ')" = 1 ] && ok "(E) no worktree left registered" || no "(E) worktrees left: $(git -C "$W" worktree list)"

echo "== (F) fail CLOSED, (G) no cheap checks"
git -C "$W" remote remove origin
out="$(catchup "$W" --base main)"
[ "$out" = "lane-catchup: unknown — git fetch origin main failed" ] && ok "(F) no origin ⇒ $out" || no "(F) no origin ⇒ $out"
mkdir -p "$TMP/plain"
out="$(catchup "$TMP/plain" --base main)"
case "$out" in "lane-catchup: unknown — not a git checkout: "*) ok "(F) not a checkout ⇒ unknown" ;; *) no "(F) not a checkout ⇒ $out" ;; esac
fixture nochecks || { no "(G) fixture"; finish; }
( cd "$W" && git rm -q scripts/ci-local.sh && git commit -qm "L: no ci-local" ) >/dev/null 2>&1
out="$(catchup "$W" --base main)"
case "$out" in "lane-catchup: current — HEAD contains origin/main ("*"); cheap checks: none (no scripts/ci-local.sh)") ok "(G) $out" ;; *) no "(G) got: $out" ;; esac

echo "== (H) a merge failure that is not a conflict"
fixture mergefail || { no "(H) fixture"; finish; }
( cd "$W" && printf 'notes\nlane edit\n' > notes.md && git commit -qam "L: notes" ) >/dev/null 2>&1
on_main 'printf "## Three\n| AL-700 | three |\n" >> inventory.md' || no "(H) main commit"
mkdir -p "$TMP/hooks"; printf '#!/bin/sh\necho "simulated index lock held" >&2\nexit 1\n' > "$TMP/hooks/pre-merge-commit"
chmod +x "$TMP/hooks/pre-merge-commit"; git -C "$W" config core.hooksPath "$TMP/hooks"
before="$(snap)"
out="$(catchup "$W" --base main)"
case "$out" in
  "lane-catchup: unknown — merging origin/main ("*") failed with no conflicting file: "*"simulated index lock held"*)
    ok "(H) not a conflict: $out" ;;
  *) no "(H) want unknown with git's message, got: $out" ;;
esac
[ "$(snap)" = "$before" ] && ok "(E) the lane checkout is untouched after (H)" || no "(E) after (H): $(snap) vs $before"
finish
