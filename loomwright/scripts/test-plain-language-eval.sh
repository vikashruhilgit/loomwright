#!/usr/bin/env bash
# test-plain-language-eval.sh — CI wiring for the plain-language-reports eval's model-free selftest.
#
# CI's self-test loop globs loomwright/scripts/test-*.sh, so the scorer's pins
# (loomwright/evals/plain-language-reports/lib/selftest.sh: 4/4, 1/4, 3/4, the three NOT_SCORED
# reasons, NOT_SCORED rows left out of the average) only run in CI through this file. It runs that
# selftest in place and passes its exit code through. The scorer itself is advisory and never a merge
# gate; this test only proves the scorer still scores the way its README says. It also pins the
# pointer to skills/plain-language/SKILL.md in every command doc (a glob over commands/*.md, so a
# command added later is covered with no list edit; exempt list below) and in agent-output, so a file
# that silently loses its pointer, or never got one, fails here and names itself.
# Exit 0 = all pass, 1 = any failure. UNCOUNTED by the doc-currency gate.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELFTEST="$HERE/../evals/plain-language-reports/lib/selftest.sh"

[ -f "$SELFTEST" ] || { echo "FAIL: selftest not found: $SELFTEST"; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq required (the scorer reads glossary.json with it)"; exit 1; }

echo "== test-plain-language-eval.sh"
PLUGIN="$(cd "$HERE/.." && pwd)"
ptr_fail=0
for path in "$PLUGIN"/commands/*.md "$PLUGIN/skills/agent-output/SKILL.md"; do
  f="${path#"$PLUGIN"/}"
  case "$(basename "$f" .md)" in
    # agent-help prints a static command listing: no outcome, nothing left undone, no owner decision.
    agent-help) echo "  skip: $f is exempt (no report to the owner)"; continue ;;
  esac
  if grep -qF '/skills/plain-language/SKILL.md' "$PLUGIN/$f" 2>/dev/null; then
    echo "  ok: $f points at skills/plain-language/SKILL.md"
  else
    echo "FAIL: loomwright/$f lost its reference to skills/plain-language/SKILL.md"
    ptr_fail=1
  fi
done
bash "$SELFTEST"; rc=$?
[ "$ptr_fail" -eq 0 ] || exit 1
exit "$rc"
