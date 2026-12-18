#!/usr/bin/env bash
# check-progress-home-path.sh — CI gate: no ## Progress writer can put an absolute home path
# (/Users/<name>/, /home/<name>/) into a run file.
#
# WHY: meta-sync.sh's home_path scrub (a privacy gate that stays strict) refuses a run file holding an
# absolute home path anywhere. On 2026-12-18 one line the merge watcher itself wrote — its closeout
# leftover line, naming the `<run_id>.closeout-leftover` marker by its absolute path under $HOME — made the
# scrub refuse a lane's own run file: its meta-push failed and its fleet close-out stalled on the owner.
# The fix is at the writer: every run-file write goes through _runfile_install
# (loomwright/scripts/automate-helpers.d/runfile.sh), which writes the running user's $HOME prefix `~/`
# inside ## Progress; and the call sites name paths from the checkout root. This gate keeps both true.
#
# RULES (each hit is named as file:line; exit 1):
#   wiring   runfile.sh's `_runfile_install()` body calls `_runfile_tidy_progress_home "$staged"`, and
#            `progress_append()` installs through `_runfile_install "$tmp" "$out" title progress-append`.
#            Without them no call-site rule below would matter: any value could still carry $HOME.
#   callsite a Progress writer call's LINE argument must not interpolate an absolute-path source:
#            `$HOME`/`${HOME`, `$PWD`/`${PWD`, `$(pwd`, `$rf_abs`/`${rf_abs`, or a literal `/Users/` or
#            `/home/`. Writers are `progress-append` (its first argument, the run file, is skipped) and
#            every shell function whose one-line body calls progress-append (merge-watch `progress`,
#            next-step `ns_progress`, …; derived from the scanned files, never a hand list — all of
#            their arguments count). A backslash-continued call is joined first. Name a path from the
#            checkout root, or `~/…`. A line that genuinely must may carry `# progress-path-ok: <why>`.
#
# SCANNED SET: every *.sh under loomwright/scripts and loomwright/hooks except test-*.sh, test-*.d/ and
# fixtures/ (tests legitimately write such lines to prove the rule). Zero scanned files ⇒ FAIL (a 0-file
# run of a fail-closed gate is a false green).
#
# usage: check-progress-home-path.sh [--root DIR]   (default: the repo root this script lives in)
# Self-test: scripts/test-check-progress-home-path.sh (fixtures + a mutation control on the real tree).
# Portability: bash 3.2 safe (macOS) + Linux CI. No GNU-only flags, no mapfile, no sed -i.
set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --root) [ "$#" -ge 2 ] || { echo "check-progress-home-path: --root needs a directory" >&2; exit 1; }
            root="$2"; shift 2 ;;
    *) echo "check-progress-home-path: unknown argument: $1" >&2; exit 1 ;;
  esac
done
[ -d "$root" ] || { echo "check-progress-home-path: root is not a directory: $root" >&2; exit 1; }
cd "$root" || exit 1

files="$(find loomwright/scripts loomwright/hooks -type f -name '*.sh' 2>/dev/null \
  | grep -vE '(^|/)test-[^/]*(\.sh|\.d/)|/fixtures/' | env LC_ALL=C sort)"
n="$(printf '%s\n' "$files" | grep -c . | tr -d ' ')"
[ "$n" -gt 0 ] || { echo "check-progress-home-path: FAIL — no files scanned under $root (fail closed)"; exit 1; }

bad=0
hit() { echo "check-progress-home-path: $1"; bad=1; }

# --- wiring -------------------------------------------------------------------------------------
rf="loomwright/scripts/automate-helpers.d/runfile.sh"
body() { awk -v f="$1" '$0 ~ "^" f "\\(\\) *\\{" { s = 1; next } s && /^}/ { exit } s' "$rf" 2>/dev/null; }
if [ ! -f "$rf" ]; then hit "wiring — $rf is missing"
else
  grep -qF -- '_runfile_tidy_progress_home "$staged"' < <(body _runfile_install) \
    || hit "wiring — $rf: _runfile_install() no longer calls _runfile_tidy_progress_home \"\$staged\""
  grep -qF -- '_runfile_install "$tmp" "$out" title progress-append' < <(body progress_append) \
    || hit "wiring — $rf: progress_append() no longer installs through _runfile_install"
fi

# --- callsite -----------------------------------------------------------------------------------
# wrapper names: `name() { … progress-append …` on one line
wrappers="$(printf '%s\n' "$files" | while IFS= read -r f; do
  grep -hE '^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*\(\)[[:space:]]*\{.*progress-append' "$f" 2>/dev/null
done | sed -E 's/^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)\(\).*/\1/' | env LC_ALL=C sort -u | tr '\n' ' ')"
BAD_RE='\$\{?HOME|\$\{?PWD|\$\(pwd|\$\{?rf_abs|/Users/|/home/'
out="$(printf '%s\n' "$files" | while IFS= read -r f; do
  CPH_BAD="$BAD_RE" awk -v f="$f" -v wr=" $wrappers " '
    BEGIN { bad = ENVIRON["CPH_BAD"] }   # ENVIRON, not -v: awk -v eats the regex backslashes
    # join backslash continuations; remember the first line number
    { if (acc == "") ln = NR; line = $0
      if (line ~ /\\$/) { acc = acc substr(line, 1, length(line) - 1) " "; next }
      line = acc line; acc = "" }
    line ~ /^[[:space:]]*#/ { next }
    line ~ /# progress-path-ok: [^ ]/ { next }
    {
      arg = ""
      if ((i = index(line, "progress-append ")) > 0) {
        rest = substr(line, i + length("progress-append "))
        # drop the run-file argument: a "…" or bare word
        if (rest ~ /^"/) { sub(/^"[^"]*"[[:space:]]*/, "", rest) } else { sub(/^[^ ]+[[:space:]]*/, "", rest) }
        arg = rest
      } else {
        n = split(wr, w, " ")
        for (k = 1; k <= n; k++) {
          if (w[k] == "") continue
          if (match(line, "(^|[^A-Za-z0-9_-])" w[k] " ")) {
            # skip the wrapper definition line itself
            if (line ~ ("^[[:space:]]*" w[k] "\\(\\)")) continue
            arg = substr(line, RSTART + RLENGTH); break
          }
        }
      }
      if (arg != "" && arg ~ bad) print f ":" ln ": " line
    }' "$f" || echo "AWK_FAILED $f"
done)"
case "$out" in *"AWK_FAILED "*) hit "scan error — awk failed on: $(printf '%s\n' "$out" | sed -n 's/^AWK_FAILED //p' | tr '\n' ' ')(fail closed)"
  out="$(printf '%s\n' "$out" | grep -v '^AWK_FAILED ')" ;; esac
if [ -n "$out" ]; then
  while IFS= read -r l; do hit "callsite — $l"; done <<<"$out"
fi

if [ "$bad" -ne 0 ]; then
  echo "check-progress-home-path: FAIL — a ## Progress writer can put an absolute home path into a run file (meta-sync's home_path scrub would then refuse it); name the path from the checkout root or ~/, see the header"
  exit 1
fi
echo "check-progress-home-path: ok — $n file(s) scanned, writers: ${wrappers% }"
