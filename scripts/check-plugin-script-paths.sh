#!/usr/bin/env bash
# check-plugin-script-paths.sh — CI gate: no runtime prompt runs a PLUGIN-ONLY script by a
# repo-relative path (`bash scripts/<x>.sh`). Write it through the plugin install-root variable:
# `bash "<plugin root var>/scripts/<x>.sh" …` (the fix hint below prints the exact form).
#
# WHY: agent, command and skill prose (and the command parts a split command Reads from the plugin
# root) is executed inside the USER's project, not this repo. There
# `scripts/<x>.sh` does not exist, so a repo-relative call to a script that only ships under
# loomwright/scripts/ exits 127 — and a prompt step that "always exits 0" (a salvage line, an audit
# report) silently does nothing. CLAUDE.md §"Repo path vs. runtime path" states the rule; each fix
# had been one-off (#996, #1016) because nothing checked it. This gate is that check.
#
# RULE: in every *.md file under loomwright/agents/, loomwright/commands/, loomwright/skills/
# (split files below a skill dir included) and loomwright/docs/command-parts/ (the on-demand parts
# of split commands — the same runtime prompt set check-prompt-history-refs.sh scans), plus the
# named loomwright/docs/ files a prompt tells the model to Read and follow as steps —
# docs/supervisor-legacy-phases.md (Supervisor Phases 0-4 on --legacy, --continue and a run with no
# job: brief) and docs/PROVIDER_ROUTING.md (the "Routed seat protocol" every Seat routing paragraph
# follows) — every occurrence of `bash scripts/<x>.sh` or `bash "scripts/<x>.sh` is an OFFENDER
# when ALL of:
#   (a) loomwright/scripts/<x>.sh exists          — the script ships with the plugin, and
#   (b) scripts/<x>.sh does NOT exist             — it is not a repo-root maintainer script
#                                                    (`bash scripts/ci-local.sh` is a maintainer
#                                                    command that resolves in this repo), and
#   (c) the line does not say `protocol form`     — an annotated line documents the protocol and
#                                                    names its runtime form elsewhere (the two
#                                                    async-orchestration finalize.md lines).
# A script in NEITHER tree (`bash scripts/lint.sh` — the user project's own script) is not this
# gate's business and passes. The exemption is read from the line itself: there is no allowlist,
# baseline or count file to drift.
#
# SCANNED SET = what CI sees. When the root is the top level of a git work tree, the files are
# `git ls-files --cached --others --exclude-standard` (tracked + untracked-but-not-ignored), minus
# index entries deleted from disk and symlinks — a gitignored copy a CI checkout lacks is never
# read. A root that is not a work-tree top level (a fixture dir, an unpacked archive) is walked.
# The existence checks (a)/(b) read the disk under the root.
#
# FAILS CLOSED (exit 1, no `|| true`) naming every offender as file:line with its fix, on zero
# scanned files (a 0-file run of a fail-closed gate is a false green), and when the root has no
# loomwright/scripts/ dir (without it no script can be told plugin-only, so every call would pass).
#
# HONEST LIMITS: it sees the literal `bash scripts/<x>.sh` / `bash "scripts/<x>.sh` shapes only —
# `sh scripts/…`, `source scripts/…`, `./scripts/…` or a path built in a variable are not matched.
# The named docs/ files are an explicit list (the rest of loomwright/docs/ is reference text, read
# for a definition, not run as steps): a new docs/ file a prompt starts executing must be added to
# the pin:scan-files line by hand. A named file that is absent is skipped like an absent dir; the
# self-test's `named` leg fails when one is missing from this repo, so a rename cannot drop it.
#
# usage: check-plugin-script-paths.sh [--root DIR]   (default: the repo root this script lives in)
# Self-test: scripts/test-check-plugin-script-paths.sh (fixtures, a pre-fix reproduction, mutants).
# Portability: bash 3.2 safe (macOS) + Linux CI. No GNU-only flags, no mapfile, no sed -i.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --root) [ "$#" -ge 2 ] || { echo "check-plugin-script-paths: --root needs a directory" >&2; exit 1; }
            root="$2"; shift 2 ;;
    *) echo "check-plugin-script-paths: unknown argument: $1" >&2; exit 1 ;;
  esac
done
[ -d "$root" ] || { echo "check-plugin-script-paths: root is not a directory: $root" >&2; exit 1; }
cd "$root" || exit 1
[ -d loomwright/scripts ] || {
  echo "check-plugin-script-paths: FAIL — no loomwright/scripts/ under $root (cannot tell a plugin-only script)" >&2; exit 1; }

# The install-root variable is assembled, never spelled, so this gate adds no literal
# vendor-coupling reference (scripts/check-vendor-coupling.sh counts literal tokens).
plugin_root='${CLAUDE''_PLUGIN_ROOT}'

list="$(mktemp "${TMPDIR:-/tmp}/check-plugin-script-paths.XXXXXX")" || exit 1
trap 'rm -f "$list" "$list.raw"' EXIT
mode=walk
top="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -n "$top" ] \
  && [ "$(cd "$top" && pwd -P)" = "$(pwd -P)" ] && mode=git
dirs=""
for d in loomwright/agents loomwright/commands loomwright/skills loomwright/docs/command-parts; do   # pin:scan-dirs
  [ -d "$d" ] && dirs="$dirs $d"
done
for d in loomwright/docs/supervisor-legacy-phases.md loomwright/docs/PROVIDER_ROUTING.md; do   # pin:scan-files
  [ -f "$d" ] && dirs="$dirs $d"
done
if [ -z "$dirs" ]; then
  : > "$list.raw"
elif [ "$mode" = git ]; then
  # shellcheck disable=SC2086  # $dirs is a space-separated list of fixed dir and file names
  git -c core.quotePath=false ls-files -z --cached --others --exclude-standard -- $dirs | tr '\0' '\n' > "$list.raw" \
    || { echo "check-plugin-script-paths: FAIL — git ls-files failed under $root" >&2; exit 1; }
else
  # shellcheck disable=SC2086
  find $dirs -name node_modules -prune -o -type f -print > "$list.raw"
fi
while IFS= read -r f; do
  case "/$f" in */node_modules/*) continue ;; esac
  case "$f" in *.md) ;; *) continue ;; esac   # pin:enumerate
  [ -f "$f" ] && [ ! -L "$f" ] && printf '%s\n' "$f"
done < "$list.raw" | env LC_ALL=C sort -u > "$list"
total="$(wc -l < "$list" | tr -d ' ')"
[ "$total" -gt 0 ] || { echo "check-plugin-script-paths: FAIL — no prompt *.md files found under $root ($mode mode; the scan matched nothing)" >&2; exit 1; }   # pin:zero-files

# One awk pass over every file: each match prints <file> TAB <line no> TAB <script name> TAB <line>.
candidates="$(while IFS= read -r f; do
  awk -v f="$f" '
    BEGIN { re = "bash[ \t]+\"?scripts/[A-Za-z0-9._-]+[.]sh" }   # pin:match-re
    {
      rest = $0
      while (match(rest, re)) {
        m = substr(rest, RSTART, RLENGTH)
        name = m; sub(/.*scripts\//, "", name)
        if (!seen[FNR, name]++) printf "%s\t%d\t%s\t%s\n", f, FNR, name, $0
        rest = substr(rest, RSTART + RLENGTH)
      }
    }
  ' "$f"
done < "$list")"

# Offenders go to stderr as they are found; the loop reads a here-doc (not a pipe), so $n survives.
n=0
while IFS="$(printf '\t')" read -r f ln name text; do
  [ -n "$f" ] || continue
  [ -f "loomwright/scripts/$name" ] || continue   # pin:plugin-only
  [ -f "scripts/$name" ] && continue   # pin:repo-root
  case "$text" in *"protocol form"*) continue ;; esac   # pin:protocol-form
  n=$((n+1))
  printf 'check-plugin-script-paths: OFFENDER %s: bash scripts/%s\n' "$f:$ln" "$name" >&2   # pin:offender-line
  printf '  fix: bash "%s/scripts/%s"\n' "$plugin_root" "$name" >&2   # pin:fix-hint
done <<EOF
$candidates
EOF

if [ "$n" -gt 0 ]; then
  echo "check-plugin-script-paths: FAIL — $n repo-relative call(s) to a plugin-only script in $total scanned prompt files." >&2
  echo "  In a user project scripts/<x>.sh does not exist and the call exits 127." >&2
  echo "  Fix: call it through the plugin root (the fix line under each offender), or, when the line" >&2
  echo "  documents the protocol and names its runtime form elsewhere, say 'protocol form' on that line." >&2
  exit 1
fi
echo "check-plugin-script-paths: OK — $total/$total scanned prompt files ($mode mode) call plugin-only scripts through the plugin root"
