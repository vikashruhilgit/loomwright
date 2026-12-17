#!/usr/bin/env bash
# lens-mutant-lib.sh — the shared mutant helpers for the reviewer-lens seam tests
# (test-reviewer-interaction-lens.sh, test-contract-impact-lens.sh). Sourced, never run: like
# logical-lines-lib.sh it is deliberately not named test-*.sh, so the run-self-tests.sh glob never
# runs it. A new lens seam test sources this file instead of copying the two functions.
#
#   mutate <out> <src> <python expr on s>
#       Reads <src> into `s`, evaluates the expression and writes the result to <out>. Prints
#       `changed`, or `same` when the mutation did not apply or left the file blank, so a mutant
#       can never pass vacuously. The expression is test-authored python, never external text.
#
#   lens_expect_fail <label> <check args...> <mutation status>
#       The LAST argument is mutate's printed status; everything between the label and it is passed
#       to the caller's `check` function unchanged. Counts a pass when the status is `changed` and
#       `check` prints anything but `ok`.
#
# The caller defines `check` (prints `ok` or its failure reasons, joined with `; `), the per-file
# `ok` / `no` counters, and its own one-line assertion helper that forwards here:
#     expect_fail() { lens_expect_fail "$@"; }
# The assertion helper stays in the suite file because test-suite-helpers-defined.sh requires every
# assertion-shaped name a suite calls to be defined in that file; it does not read sourced files.
# So this lib, like the other sourced libs, exports no assertion-shaped name. The caller also
# sources this file with `|| exit`, so a missing lib stops the suite instead of leaving every
# mutant call a silent 127.
# Needs python3. Bash 3.2 safe.

mutate() {
  python3 - "$1" "$2" "$3" <<'PY'
import sys
out, src, expr = sys.argv[1:4]
s = open(src, encoding="utf-8").read()
m = eval(expr)
open(out, "w", encoding="utf-8").write(m)
print("same" if (m == s or not m.strip()) else "changed")
PY
}

lens_expect_fail() {
  local label="$1" st="${*: -1}" out
  shift
  if [ "$st" != "changed" ]; then no "$label — INVALID mutant (did not apply)"; return; fi
  out="$(check "${@:1:$(($# - 1))}")"
  if [ "$out" != "ok" ]; then ok "$label (caught: ${out%%;*})"; else no "$label — mutant passed the check"; fi
}
