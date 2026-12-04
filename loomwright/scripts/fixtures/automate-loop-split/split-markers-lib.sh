# split-markers-lib.sh — the split-marker readers shared by the split self-tests
# (test-automate-loop-split.sh, test-command-parts.sh, test-launch-pad-split.sh). Sourced, never
# run; test support only, nothing at runtime reads it. One copy, so a change to the marker grammar
# that assemble.sh (beside this file) documents is made once:
#
#   <!-- split:begin <file> -->  …  <!-- split:end <file> -->
#   <!-- index-only:begin -->    …  <!-- index-only:end -->
#
# Every reader takes file operands, or reads stdin when given none.

# drop_index_only [<file>...] — the text without its index-only blocks (markers dropped).
drop_index_only() { awk '$0 == "<!-- index-only:begin -->" {s = 1; next} $0 == "<!-- index-only:end -->" {s = 0; next} !s' "$@"; }

# index_only [<file>...] — only the lines inside its index-only blocks.
index_only() { awk '$0 == "<!-- index-only:begin -->" {s = 1; next} $0 == "<!-- index-only:end -->" {s = 0; next} s' "$@"; }

# blocks [<index>...] — one "<file>\t<begin line>\t<end line>" row per split block.
blocks() { awk '/^<!-- split:begin [^ ]+ -->$/ {f = $3; b = NR} /^<!-- split:end [^ ]+ -->$/ {print f "\t" b "\t" NR}' "$@"; }

# physical <dir> <rel> — the physical absolute path of <dir>/<rel> (fails when its dir is missing).
physical() { local d; d="$(cd "$1/$(dirname "$2")" 2>/dev/null && pwd -P)" || return 1; echo "$d/$(basename "$2")"; }
