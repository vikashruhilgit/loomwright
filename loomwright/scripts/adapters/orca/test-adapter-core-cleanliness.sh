#!/usr/bin/env bash
# test-adapter-core-cleanliness.sh — the core-cleanliness guard for the Orca adapter directory:
# no non-doc file under loomwright/ outside an adapters/ directory names the orca CLI. The guard
# (legs L and L2) moved here verbatim from the suite of the former Orca status-mirror adapter when
# that dead adapter and its suite were removed; this directory now holds only this guard (the usage
# budget moved to core scripts/usage-budget.sh), so the guard keeps its home under adapters/orca/ and
# the adapters/*/test-*.sh glob still runs it.
#
# Covers:
#   L.  core-cleanliness on this repo: no non-doc file under loomwright/ outside adapters/ names
#       orca. Files are what CI sees (git ls-files: tracked + untracked-unignored), never
#       .gitignore'd ones. The v1 claim marker kind `orca-bot` (a format constant the core claim
#       helper, its suite and its fixtures read, never CLI use) is a known token like orca-derived.
#   L2. the enumeration on a fixture repo: an ignored hit is NOT reported (L2a), the same hit in a
#       tracked file IS (L2b), and in an untracked-but-not-ignored file IS (L2c).
#   L3. mutation control: on a fixture repo whose leg-L verdict is PASS, planting a non-doc file
#       naming orca outside adapters/ turns the verdict FAIL — the guard is proven able to go red.
#
# Exit 0 = all pass, 1 = any failure.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$HERE/../../../.." && pwd)"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then ok "$label"; else no "$label (expected [$expected] got [$actual])"; fi
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "==== L: core-cleanliness ===="
# KNOWN false-positive class: the requirements QUEUE several shipped items were derived from is
# itself named `orca-derived` (.supervisor/requirements/orca-derived/), and those items cite that
# source-requirement path in header comments/prose/budget-table keys — e.g.
# "orca-derived/03-worker-checkpoints.md", "orca-03". That is a coincidental substring collision
# with the CLI tool name, not Orca coupling. Documented in ARCHITECTURE_CONTRACTS.md §"Portability".
# The second known token is the PR claim's v1 marker kind `orca-bot` (docs/PR_CLAIM.md "Marker format"):
# core's scripts/pr-claim.sh counts markers of that kind, so it, its suite and its fixtures carry the
# string as a format constant, never as a use of the CLI.
# The check below asserts the TRUE contract (core names no REAL orca CLI usage): a
# `loomwright/docs/*` file is always allowed to mention orca (documentation); any OTHER file is
# allowed ONLY if every "orca" occurrence in it is accounted for by the known
# orca-derived/orca-03 collision or the orca-bot marker kind.
#
# ENUMERATION = what CI sees. In a git work tree the candidate files come from `git ls-files`
# under loomwright/, tracked plus untracked-but-not-ignored, never a recursive grep of the disk:
# a CI checkout has no .gitignore'd files, so a recursive grep failed locally on
# loomwright/sdk-spike/node_modules/ (an `npm ci` output) where CI was green. Untracked-unignored
# files stay in, so a new offender is caught before it is staged. A root that is not a work-tree
# top level (an unpacked tarball) falls back to the recursive grep.
# core_orca_hits <root> - stdout: one non-doc file per line naming the real orca CLI.
core_orca_hits() {
  local root="$1" top raw f residue known
  top="$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" || top=""
  if [ -n "$top" ] && [ "$(cd "$top" && pwd -P)" = "$(cd "$root" && pwd -P)" ]; then
    raw="$(git -C "$root" -c core.quotePath=false ls-files -z --cached --others --exclude-standard -- loomwright 2>/dev/null \
      | tr '\0' '\n' | while IFS= read -r f; do
          case "/$f/" in (*/adapters/*) continue ;; esac  # leading paren: bash 3.2 misparses a bare case pattern inside a command substitution
          [ -f "$root/$f" ] && [ ! -L "$root/$f" ] && grep -q orca "$root/$f" 2>/dev/null && printf '%s\n' "$root/$f"
        done)"
  else
    raw="$(grep -rl orca "$root/loomwright" --exclude-dir=adapters 2>/dev/null || true)"
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in
      */loomwright/docs/*) continue ;;  # documentation -- always allowed
    esac
    residue="$(grep -o 'orca' "$f" 2>/dev/null | wc -l | tr -d '[:space:]')"
    known="$(grep -oE 'orca-derived|orca-03|orca-bot' "$f" 2>/dev/null | wc -l | tr -d '[:space:]')"
    case "$residue" in ''|*[!0-9]*) residue=0 ;; esac
    case "$known" in ''|*[!0-9]*) known=0 ;; esac
    if [ "$residue" -gt "$known" ]; then printf '%s\n' "$f"; fi
  done <<< "$raw"
}
# leg_l_verdict <root> - stdout: PASS when core_orca_hits reports nothing, else FAIL.
leg_l_verdict() {
  if [ -z "$(core_orca_hits "$1")" ]; then printf 'PASS'; else printf 'FAIL'; fi
}
REAL_HITS="$(core_orca_hits "$REPO_ROOT")"
assert_eq "L: no non-doc file outside adapters/ names the real orca CLI (known orca-derived/orca-03 citations and the orca-bot marker kind excluded)" "" "$REAL_HITS"

# L2: the enumeration on a fixture repo. Goes red if leg L reverts to a disk walk (L2a) or narrows
# to tracked-only (L2c).
if command -v git >/dev/null 2>&1; then
  FXL="$TMP/core-fixture"
  mkdir -p "$FXL/loomwright/sdk-spike/node_modules/pkg" "$FXL/loomwright/scripts/adapters/orca" "$FXL/loomwright/docs"
  printf 'node_modules/\n' > "$FXL/loomwright/sdk-spike/.gitignore"
  printf 'run orca status\n' > "$FXL/loomwright/sdk-spike/node_modules/pkg/index.js"
  printf 'orca status\n' > "$FXL/loomwright/scripts/adapters/orca/mirror.sh"
  printf 'see orca docs\n' > "$FXL/loomwright/docs/notes.md"
  printf 'from orca-derived/03\n' > "$FXL/loomwright/scripts/cites.sh"
  git -C "$FXL" init -q && git -C "$FXL" add -A
  assert_eq "L2a: an orca hit under a .gitignore'd path (sdk-spike/node_modules) is not reported" "" "$(core_orca_hits "$FXL")"
  printf 'orca worktree set\n' > "$FXL/loomwright/scripts/tracked.sh"; git -C "$FXL" add loomwright/scripts/tracked.sh
  assert_eq "L2b: control -- the same hit in a tracked file IS reported (and only it)" "$FXL/loomwright/scripts/tracked.sh" "$(core_orca_hits "$FXL")"
  git -C "$FXL" rm -q --cached loomwright/scripts/tracked.sh
  assert_eq "L2c: control -- an untracked-but-not-ignored file IS reported before it is staged" "$FXL/loomwright/scripts/tracked.sh" "$(core_orca_hits "$FXL")"
else
  no "L2: git is not on PATH -- cannot exercise the enumeration"
fi

echo ""
echo "==== L3: mutation control -- a planted offender turns the leg-L verdict red ===="
# A fresh fixture carrying every allowed shape (adapters/ hit, doc hit, orca-derived citation, the
# orca-bot marker kind):
# its verdict is PASS. Planting one non-doc file outside adapters/ that names the real CLI must
# flip it to FAIL, so a guard that can no longer report an offender is caught here.
if command -v git >/dev/null 2>&1; then
  FX3="$TMP/mutation-fixture"
  mkdir -p "$FX3/loomwright/scripts/adapters/orca" "$FX3/loomwright/docs"
  printf 'orca status\n' > "$FX3/loomwright/scripts/adapters/orca/claim.sh"
  printf 'see orca docs\n' > "$FX3/loomwright/docs/notes.md"
  printf 'from orca-derived/03 and orca-03\n' > "$FX3/loomwright/scripts/cites.sh"
  printf 'kind=orca-bot\n' > "$FX3/loomwright/scripts/marker.sh"
  git -C "$FX3" init -q && git -C "$FX3" add -A
  assert_eq "L3 pre: the unplanted fixture's leg-L verdict is PASS" "PASS" "$(leg_l_verdict "$FX3")"
  printf 'orca worktree set\n' > "$FX3/loomwright/scripts/planted.sh"
  assert_eq "L3: planting loomwright/scripts/planted.sh naming orca makes the leg-L verdict FAIL" "FAIL" "$(leg_l_verdict "$FX3")"
else
  no "L3: git is not on PATH -- cannot exercise the mutation control"
fi

echo ""
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] && exit 0 || exit 1
