#!/usr/bin/env bash
# push-log-lib.sh — the ONE push-logging git stub and the ONE push-to-base matcher the "no push to the base" legs
# share (test-automate-next-step.d/16-pr-claim.sh P1/P2, test-wave-build.sh W1z). Sourced, never run: deliberately
# not named test-*.sh (the pool glob would run it as a test). Two hand-copied matchers had already diverged (one
# let the directory after `-C` count as a refspec, so a bare `git -C <dir> push` from a checkout on the base went
# unseen), so both suites now read these.
#
#   pl_git_stub <stub path> <log> <pass|refuse> [<real git>]
#       writes an executable `git` at <stub path>. A `push` (after any leading `-C <dir>` / `-c <k=v>` /
#       `--opt[=v]` global options) appends ONE line `<argv> | branch=<b>` to <log>, <b> being the branch the
#       checkout the push runs in (the `-C` dir when given, else the working directory) is on — empty when
#       detached. `pass` then runs the real push; `refuse` exits 1 (nothing leaves the sandbox). Every other git
#       call is the real git (<real git>, default `command -v git` at stub-write time).
#   pl_base_pushes <log> <base>
#       prints each logged line whose push names <base> as a destination (`<base>`, `+<base>`, `HEAD:<base>`,
#       `refs/heads/<base>`, `<src>:<base>`, `<src>:refs/heads/<base>`), pushes everything (`--all` / `--mirror`)
#       from a checkout on <base>, or is BARE (no refspec: at most the remote) from a checkout on <base>. Options
#       (a token starting `-`, e.g. `--force-with-lease=refs/heads/<base>:<sha>`) are not destinations. Tokens are
#       split on spaces, so a `-C` dir holding a space is not supported (mktemp dirs hold none).
#   pl_matcher_control <base> <scratch file>
#       runs pl_base_pushes over fixed control lines (every flagged form, plus forms that must stay clean, among
#       them `-C main push origin wave/x` whose -C dir is literally the base name) and prints `<right>/<total>`;
#       a caller asserts right == total, so a vacuous or over-eager matcher fails its leg.
#
# Bash 3.2 / BSD safe; no state outside the pl_-prefixed functions and their locals.

pl_git_stub() {
  local stub="$1" log="$2" mode="$3" real="${4:-}"
  [ -n "$real" ] || real="$(command -v git)"
  case "$mode" in pass|refuse) ;; *) echo "pl_git_stub: mode must be pass or refuse (got '$mode')" >&2; return 1 ;; esac
  {
    printf '#!/usr/bin/env bash\nREAL=%q; LOG=%q; MODE=%q\n' "$real" "$log" "$mode"
    cat <<'STUB'
c=""; i=1; v=""
while [ "$i" -le "$#" ]; do
  t="${!i}"
  case "$t" in
    -C) j=$((i + 1)); c="${!j}"; i=$((i + 2)) ;;
    -c) i=$((i + 2)) ;;
    -*) i=$((i + 1)) ;;
    *) v="$t"; break ;;
  esac
done
if [ "$v" = push ]; then
  printf '%s | branch=%s\n' "$*" "$("$REAL" ${c:+-C "$c"} symbolic-ref --short -q HEAD 2>/dev/null)" >> "$LOG"
  [ "$MODE" = refuse ] && exit 1
fi
exec "$REAL" "$@"
STUB
  } > "$stub" && chmod +x "$stub"
}

pl_base_pushes() {
  awk -v base="$2" -F' [|] branch=' '{
      n = split($1, a, " "); i = 1
      while (i <= n && a[i] != "push") { if (a[i] == "-C" || a[i] == "-c") i += 2; else i++ }
      if (i > n) next
      pos = 0; all = 0
      for (i = i + 1; i <= n; i++) {
        t = a[i]
        if (t == "--all" || t == "--mirror") { all = 1; continue }
        if (t ~ /^-/) continue
        pos++
        d = t; sub(/^\+/, "", d)
        if (d == base || d == "HEAD:" base || d == "refs/heads/" base || substr(d, length(d) - length(base)) == ":" base \
            || substr(d, length(d) - length(base) - 11) == ":refs/heads/" base) { print; next }
      }
      if ($2 == base && (all || pos <= 1)) print }' "$1"
}

pl_matcher_control() {
  local base="$1" f="$2" bad right=0 total=0 l want
  # <want: 1 flagged | 0 clean><TAB><line>
  printf '%s\n' \
    "1	push origin HEAD:$base | branch=feature/x" \
    "1	push -u origin refs/heads/$base | branch=feature/x" \
    "1	push origin $base | branch=feature/x" \
    "1	push origin +$base | branch=feature/x" \
    "1	push -q origin abc:refs/heads/$base | branch=wave/x" \
    "1	push | branch=$base" \
    "1	push -q origin | branch=$base" \
    "1	-C /x push | branch=$base" \
    "1	-C /x push -q origin | branch=$base" \
    "1	-C /x push --all origin | branch=$base" \
    "0	push origin feature/x | branch=feature/x" \
    "0	push | branch=feature/x" \
    "0	-C $base push origin wave/x | branch=wave/x" \
    "0	-C /x push -q --force-with-lease=refs/heads/loomwright-meta:abc origin abc:refs/heads/loomwright-meta | branch=$base" \
    "0	push origin x$base | branch=feature/x" > "$f.want"
  cut -f2- "$f.want" > "$f"
  bad="$(pl_base_pushes "$f" "$base")"
  while IFS='	' read -r want l; do
    total=$((total + 1))
    if grep -qxF -- "$l" <<<"$bad"; then [ "$want" = 1 ] && right=$((right + 1)); else [ "$want" = 0 ] && right=$((right + 1)); fi
  done < "$f.want"
  rm -f "$f.want"
  printf '%s/%s\n' "$right" "$total"
}
