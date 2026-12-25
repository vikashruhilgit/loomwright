#!/usr/bin/env bash
# run-root.sh — THE run-root rule: where a run's `.supervisor/` lives. Sourceable AND executable.
#
# A run's state, logs, token ledger, identity rows and run lock live under ITS checkout (primary or
# linked), never under the repo's first listed worktree. A Supervisor worker worktree (or a review-drain
# worktree) is linked at creation to the checkout that created it, so its writers land in that run.
#
# lw_run_root [dir] — the run root for <dir> (default: the cwd). T = <dir>'s `--show-toplevel`; not a
#   repo => prints nothing, returns 1. When T's per-worktree git dir (`--absolute-git-dir`, never a
#   file inside the work tree) holds a `loomwright-run-root` file, its one line R is the run root: R
#   is printed (return 0) only when it is an absolute path to an existing directory whose own
#   `--show-toplevel` is R and whose absolute `--git-common-dir` equals T's; otherwise exactly one
#   stderr line `run_root_link_dangling: <R>`, nothing on stdout, return 3. No link file => prints T,
#   return 0. The primary checkout is never linked (`mark` refuses it), so there it prints its own
#   toplevel — the same path the old first-entry anchoring printed.
# lw_repo_main [dir] — repo IDENTITY, never a state location: the first `git worktree list
#   --porcelain` entry, accepted only when its own `--show-toplevel` equals it; else prints nothing,
#   returns 1. (loom-log-owner.sh's `loom_main_root` is a delegate to this.)
# lw_session_dir <payload> [fallback] — THE dir a HOOK resolves from: the hook payload's `.cwd` (the
#   directory the session is actually working in) when it is an absolute path to an existing directory
#   inside the SAME repository as <fallback> (equal absolute `--git-common-dir`); otherwise <fallback>
#   (default: the hook process's own cwd), unchanged. Claude Code runs a hook process in the session's
#   LAUNCH dir (`CLAUDE_PROJECT_DIR`), which for a session working in a linked worktree is a different
#   checkout from the one its Bash tool — and so the driver and every gate reader — uses; resolving
#   from the bare process cwd split writers from readers (2026-12-05, PR #1115). Every hook-invoked
#   script passes its payload through this before `lw_run_root`; never a bare process cwd or
#   `${CLAUDE_PROJECT_DIR:-$PWD}` (`test-hook-session-dir.sh` fails CI on either). A `.cwd` in another
#   repository, or a fallback outside any repo, keeps the fallback: nothing moves across repositories.
#   What it prints for an accepted `.cwd` is that checkout's `--show-toplevel` (a session in a subdir
#   resolves its checkout, never a `.supervisor/` inside the subdir). Always prints a dir and returns
#   0; jq missing or an unparseable payload ⇒ <fallback>.
# lw_session_run_root <payload> [fallback] — for a hook that moves into its run root (the cwd-relative
#   hooks): `lw_run_root` of an accepted `lw_session_dir`, so a marked worker
#   or review-drain worktree maps to its run root; when `.cwd` is not accepted, or its run root does
#   not resolve (a dangling link included), <fallback> unchanged. Always prints a dir, returns 0.
# lw_guard_alt_dir <payload> <project dir> — for the test-integrity GUARDS only, which judge a UNION:
#   the session's markers under the project dir's `.supervisor/guard` (unchanged) PLUS the ones under
#   the checkout the session works in. Prints `<root>/.supervisor/guard`, <root> being the payload
#   `.cwd`'s checkout (the nearest ancestor holding `.git`), or the run root its per-worktree link
#   names (one hop), when <root> is not the project dir; otherwise nothing (return 1). BUILTINS ONLY —
#   no jq, no git, no fork — because it runs on the guards' inert path. It does not validate the
#   repository: markers are keyed by session id, so a wrong extra dir can only make a session MORE
#   guarded, never less. A `.cwd` holding a JSON escape is not decoded (nothing printed).
# lw_repo_run_roots [dir] — every run root in the repo, one per line, deduplicated: `lw_run_root` of
#   each entry of the FULL `git worktree list --porcelain` (never the first entry alone). A listed path
#   that no longer exists (prunable), a bare entry and a dangling-link entry print nothing — none can
#   hold a live run. Not a repo => return 1; the list command failing inside a repo => return 4
#   ("cannot tell" — a fail-CLOSED caller must treat it as such).
# lw_hooks_live_dir [dir] — THE hooks-live marker dir for <dir>'s repo (default: the cwd): prints
#   `<abs git common dir>/loomwright/hooks-live` (`git -C <dir> rev-parse --path-format=absolute
#   --git-common-dir`), returns 0. Outside a git work tree (no repo, a bare repo, inside `.git/`) it
#   prints nothing and returns 1. Every linked worktree of a repo shares one common dir, so a session
#   in a worker worktree and a driver in the primary resolve the same dir; a lane clone has its own.
#   The dir is outside every worktree and `.supervisor/`, so no presence gate reads it. It creates
#   nothing — the writer (session-resume.sh) makes the dir; the reader (config-integrity.sh) only reads.
#
# Executed form:
#   run-root.sh resolve [dir]          lw_run_root, newline-terminated; exit = its return code
#   run-root.sh repo-main [dir]        lw_repo_main, newline-terminated
#   run-root.sh repo-run-roots [dir]   lw_repo_run_roots
#   run-root.sh session-dir [fallback] lw_session_dir of the hook payload on stdin, newline-terminated
#   run-root.sh mark <worktree> <dir>  write `lw_run_root <dir>` (always a RESOLVED root, so a link is one
#                                      hop, never a chain) as `loomwright-run-root` in <worktree>'s
#                                      per-worktree git dir (`.git/worktrees/<name>/`, which `git worktree
#                                      remove` / `prune` delete with the worktree). Refuses — exit 2,
#                                      nothing written, one stderr line `run-root: mark refused: <reason>`
#                                      — when <worktree> is not inside a work tree (`not_a_worktree`), is
#                                      the primary checkout (`primary_checkout`), equals the resolved
#                                      root (`worktree_is_run_root`), when <dir> does not resolve
#                                      (`dir_unresolvable`), or when the two are not worktrees of the same
#                                      repository (`different_repository`). A failed write exits 1.
#   Any other usage exits 2.
#
# Callers pick the failure direction (emitters write nothing and exit 0; the finalize-publish guard
# denies). Sourcing has no side effects beyond defining the functions: no output, no shell options set,
# no globals. bash 3.2 safe; git >= 2.31 (`rev-parse --path-format=absolute`).

lw_run_root() {
  local _d="${1:-.}" _out="" _t="" _gd="" _lf="" _r="" _rt="" _rc="" _tc=""
  _out="$(git -C "$_d" rev-parse --path-format=absolute --show-toplevel --absolute-git-dir 2>/dev/null)" || return 1
  _t="${_out%%$'\n'*}"
  _gd="${_out#*$'\n'}"
  [ -n "$_t" ] || return 1
  [ "$_gd" != "$_out" ] || _gd=""
  _lf="$_gd/loomwright-run-root"
  if [ -n "$_gd" ] && [ -f "$_lf" ]; then
    IFS= read -r _r 2>/dev/null < "$_lf" || [ -n "$_r" ] || _r=""
    case "$_r" in
      /*)
        if [ -d "$_r" ]; then
          _rt="$(git -C "$_r" rev-parse --path-format=absolute --show-toplevel 2>/dev/null)" || _rt=""
          _rc="$(git -C "$_r" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || _rc=""
          _tc="$(git -C "$_t" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || _tc=""
          if [ -n "$_rt" ] && [ "$_rt" = "$_r" ] && [ -n "$_rc" ] && [ "$_rc" = "$_tc" ]; then
            printf '%s' "$_r"
            return 0
          fi
        fi
        ;;
    esac
    printf 'run_root_link_dangling: %s\n' "$_r" >&2
    return 3
  fi
  printf '%s' "$_t"
  return 0
}

lw_session_dir() {
  local _p="${1:-}" _fb="${2:-$PWD}" _c="" _ct="" _cc="" _fc=""
  [ -n "$_p" ] && command -v jq >/dev/null 2>&1 \
    && _c="$(printf '%s' "$_p" | jq -r 'if type == "object" then ((.cwd // "") | tostring) else "" end' 2>/dev/null)" || _c=""
  case "$_c" in
    /*) ;;
    *) printf '%s' "$_fb"; return 0 ;;
  esac
  if [ "$_c" = "$_fb" ] || [ ! -d "$_c" ]; then printf '%s' "$_fb"; return 0; fi
  _ct="$(git -C "$_c" rev-parse --path-format=absolute --show-toplevel --git-common-dir 2>/dev/null)" || _ct=""
  _cc="${_ct#*$'\n'}"; _ct="${_ct%%$'\n'*}"
  _fc="$(git -C "$_fb" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || _fc=""
  if [ -n "$_ct" ] && [ -n "$_cc" ] && [ "$_cc" = "$_fc" ]; then printf '%s' "$_ct"; else printf '%s' "$_fb"; fi
  return 0
}

lw_session_run_root() {
  local _fb="${2:-$PWD}" _d="" _r=""
  _d="$(lw_session_dir "${1:-}" "$_fb")"
  if [ "$_d" != "$_fb" ] && _r="$(lw_run_root "$_d" 2>/dev/null)" && [ -n "$_r" ]; then printf '%s' "$_r"; else printf '%s' "$_fb"; fi
  return 0
}

lw_guard_alt_dir() {
  local _p="${1:-}" _proj="${2:-}" _c="" _d="" _g="" _l=""
  case "$_p" in
    *'"cwd":"'*) _c="${_p#*\"cwd\":\"}" ;;
    *'"cwd": "'*) _c="${_p#*\"cwd\": \"}" ;;
    *) return 1 ;;
  esac
  _c="${_c%%\"*}"
  case "$_c" in /*) ;; *) return 1 ;; esac
  case "$_c" in *\\*) return 1 ;; esac
  _d="${_c%/}"
  while [ -n "$_d" ] && [ ! -e "$_d/.git" ]; do _d="${_d%/*}"; done
  [ -n "$_d" ] && [ -d "$_d" ] || return 1
  if [ -f "$_d/.git" ]; then
    IFS= read -r _g < "$_d/.git" 2>/dev/null || [ -n "$_g" ] || _g=""
    _g="${_g#gitdir: }"
    case "$_g" in /*) ;; ?*) _g="$_d/$_g" ;; esac
    if [ -n "$_g" ] && [ -f "$_g/loomwright-run-root" ]; then
      IFS= read -r _l < "$_g/loomwright-run-root" 2>/dev/null || [ -n "$_l" ] || _l=""
      case "$_l" in /*) [ -d "$_l" ] && _d="${_l%/}" ;; esac
    fi
  fi
  [ "$_d" != "${_proj%/}" ] || return 1
  printf '%s/.supervisor/guard' "$_d"
}

lw_repo_main() {
  local _dir="${1:-.}" _m="" _top=""
  _m="$(git -C "$_dir" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')"
  [ -n "$_m" ] && [ -d "$_m" ] || return 1
  _top="$(git -C "$_m" rev-parse --path-format=absolute --show-toplevel 2>/dev/null)"
  [ "$_top" = "$_m" ] || return 1
  printf '%s' "$_m"
}

lw_repo_run_roots() {
  local _d="${1:-.}" _list="" _line="" _p="" _r="" _seen="
"
  git -C "$_d" rev-parse --git-dir >/dev/null 2>&1 || return 1
  _list="$(git -C "$_d" worktree list --porcelain 2>/dev/null)" || return 4
  while IFS= read -r _line; do
    case "$_line" in
      "worktree "*) _p="${_line#worktree }" ;;
      *) continue ;;
    esac
    [ -n "$_p" ] && [ -d "$_p" ] || continue
    _r="$(lw_run_root "$_p" 2>/dev/null)" || continue
    [ -n "$_r" ] || continue
    case "$_seen" in *"
$_r
"*) continue ;; esac
    _seen="$_seen$_r
"
    printf '%s\n' "$_r"
  done <<LW_RUN_ROOTS_EOF
$_list
LW_RUN_ROOTS_EOF
  return 0
}

lw_hooks_live_dir() {
  local _d="${1:-.}" _o="" _in="" _cd=""
  _o="$(git -C "$_d" rev-parse --is-inside-work-tree --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
  _in="${_o%%$'\n'*}"; _cd="${_o#*$'\n'}"
  [ "$_in" = true ] && [ -n "$_cd" ] && [ "$_cd" != "$_o" ] || return 1
  case "$_cd" in /*) ;; *) return 1 ;; esac
  printf '%s/loomwright/hooks-live' "$_cd"
}

_lw_run_root_refuse() { printf 'run-root: mark refused: %s\n' "$1" >&2; return 2; }

_lw_run_root_mark() {
  local _wt="${1:-}" _dir="${2:-}" _out="" _wtop="" _wgd="" _wcommon="" _r="" _rcommon="" _tmp=""
  _out="$(git -C "$_wt" rev-parse --path-format=absolute --show-toplevel --absolute-git-dir --git-common-dir 2>/dev/null)" \
    || { _lw_run_root_refuse "not_a_worktree: $_wt"; return 2; }
  _wtop="$(printf '%s\n' "$_out" | sed -n '1p')"
  _wgd="$(printf '%s\n' "$_out" | sed -n '2p')"
  _wcommon="$(printf '%s\n' "$_out" | sed -n '3p')"
  [ -n "$_wtop" ] && [ -n "$_wgd" ] && [ -n "$_wcommon" ] || { _lw_run_root_refuse "not_a_worktree: $_wt"; return 2; }
  [ "$_wgd" != "$_wcommon" ] || { _lw_run_root_refuse "primary_checkout: $_wtop"; return 2; }
  _r="$(lw_run_root "$_dir" 2>/dev/null)" && [ -n "$_r" ] || { _lw_run_root_refuse "dir_unresolvable: $_dir"; return 2; }
  [ "$_wtop" != "$_r" ] || { _lw_run_root_refuse "worktree_is_run_root: $_wtop"; return 2; }
  _rcommon="$(git -C "$_r" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || _rcommon=""
  [ -n "$_rcommon" ] && [ "$_rcommon" = "$_wcommon" ] || { _lw_run_root_refuse "different_repository: $_wtop vs $_r"; return 2; }
  _tmp="$_wgd/loomwright-run-root.tmp.$$"
  if printf '%s\n' "$_r" > "$_tmp" 2>/dev/null && mv -f "$_tmp" "$_wgd/loomwright-run-root" 2>/dev/null; then
    printf 'run_root_marked: %s -> %s\n' "$_wtop" "$_r"
    return 0
  fi
  rm -f "$_tmp" 2>/dev/null
  printf 'run-root: mark failed: cannot write %s\n' "$_wgd/loomwright-run-root" >&2
  return 1
}

_lw_run_root_main() {
  local _cmd="${1:-}" _o="" _rc=0
  case "$_cmd" in
    resolve|repo-main)
      [ "$#" -le 2 ] || { printf 'run-root: usage: run-root.sh %s [dir]\n' "$_cmd" >&2; return 2; }
      if [ "$_cmd" = resolve ]; then _o="$(lw_run_root "${2:-}")"; _rc=$?
      else _o="$(lw_repo_main "${2:-}")"; _rc=$?; fi
      [ "$_rc" -eq 0 ] && printf '%s\n' "$_o"
      return "$_rc"
      ;;
    session-dir)
      [ "$#" -le 2 ] || { printf 'run-root: usage: run-root.sh session-dir [fallback]\n' >&2; return 2; }
      _o="$(cat 2>/dev/null || true)"
      printf '%s\n' "$(lw_session_dir "$_o" "${2:-$PWD}")"
      return 0
      ;;
    repo-run-roots)
      [ "$#" -le 2 ] || { printf 'run-root: usage: run-root.sh repo-run-roots [dir]\n' >&2; return 2; }
      lw_repo_run_roots "${2:-}"
      ;;
    mark)
      [ "$#" -eq 3 ] && [ -n "$2" ] && [ -n "$3" ] || { printf 'run-root: usage: run-root.sh mark <worktree> <dir>\n' >&2; return 2; }
      _lw_run_root_mark "$2" "$3"
      ;;
    *)
      printf 'run-root: usage: run-root.sh resolve|repo-main|repo-run-roots [dir] | session-dir [fallback] | mark <worktree> <dir>\n' >&2
      return 2
      ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then _lw_run_root_main "$@"; exit $?; fi
