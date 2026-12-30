#!/usr/bin/env bash
# plugin-copy-lib.sh — a scratch copy of this plugin's scripts for a self-test that has to put a file
# BESIDE a script (a provider-table entry next to lens-run.sh). Sourced, never run; not named test-*.sh,
# so the runner's glob never picks it up.
#
#   plugin_scripts_copy <dest>   copies scripts/ (without its fixtures/) and .claude-plugin/ into the new
#                                folder <dest> and prints <dest>/scripts; returns 1, printing nothing,
#                                when <dest> exists or any copy fails.
#
# Why a copy: config-integrity.sh hashes the plugin root it runs from, and the suite runs its tests side by
# side in one checkout. A file a test adds to, or removes from, the checkout between another test's approve
# and its check reads there as a changed plugin. run-self-tests.sh fails a CI run in which that happens
# (its header, SELF_TEST_LIVE_TREE). Real files, never symlinks: a write through a link lands in the checkout.
# Bash 3.2 / BSD-safe.

_PLUGIN_COPY_SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

plugin_scripts_copy() {
  local dest="$1" f
  [ -n "$dest" ] && [ ! -e "$dest" ] || return 1
  mkdir -p "$dest/scripts" || return 1
  cp -R "$_PLUGIN_COPY_SRC/.claude-plugin" "$dest/" || return 1
  for f in "$_PLUGIN_COPY_SRC"/scripts/*; do
    case "${f##*/}" in fixtures|__pycache__) continue ;; esac
    cp -R "$f" "$dest/scripts/" || return 1
  done
  printf '%s' "$dest/scripts"
}
