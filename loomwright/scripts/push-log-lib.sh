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
#       prints each logged line whose push LANDS on <base>, worked out per refspec rather than from a list of
#       spellings: the destination is the part after the colon, or the whole refspec without one (`+` and
#       `refs/heads/` stripped; `HEAD` / `@` mean the logged branch; a `*` pattern counts when it can match <base>).
#       No refspec (at most the remote) pushes the logged branch; `:`, `--all`, `--branches` and `--mirror` push
#       every branch, so they count from any checkout. Options are not refspecs (`-o` / `--push-option` / `--repo`
#       / `--receive-pack` / `--exec` consume their next token). Tokens are split on spaces, so a `-C` dir holding a
#       space is not supported (mktemp dirs hold none).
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
  # Resolves each push's destination(s) rather than matching a list of spellings: positional 1 is the remote, every
  # later positional a refspec. A refspec's destination is the part after its colon, or the whole refspec when it
  # has none (`+` and `refs/heads/` stripped); `HEAD` / `@` resolve to the logged branch; a `*` destination is a
  # pattern, flagged when it can match <base>; `:` alone (matching push) and `--all` / `--branches` / `--mirror`
  # push every branch, so they are flagged from any checkout; no refspec pushes the logged branch.
  awk -v base="$2" -F' [|] branch=' '
    function lands(d, br,   k, pre, suf) {
      if (d == "HEAD" || d == "@") d = br
      sub(/^refs\/heads\//, "", d)
      k = index(d, "*")
      if (!k) return d == base
      pre = substr(d, 1, k - 1); suf = substr(d, k + 1)
      return length(base) >= length(pre) + length(suf) && substr(base, 1, length(pre)) == pre \
             && substr(base, length(base) - length(suf) + 1) == suf
    }
    {
      n = split($1, a, " "); i = 1
      while (i <= n && a[i] != "push") { if (a[i] == "-C" || a[i] == "-c") i += 2; else i++ }
      if (i > n) next
      pos = 0; hit = 0
      for (i = i + 1; i <= n; i++) {
        t = a[i]
        if (t == "--all" || t == "--branches" || t == "--mirror") { hit = 1; continue }
        if (t == "-o" || t == "--push-option" || t == "--repo" || t == "--receive-pack" || t == "--exec") { i++; continue }
        if (t ~ /^-/) continue
        if (++pos == 1) continue
        r = t; sub(/^\+/, "", r)
        c = index(r, ":")
        if (r == ":") hit = 1
        else if (c) { if (lands(substr(r, c + 1), $2)) hit = 1 }
        else if (lands(r, $2)) hit = 1
      }
      if (hit || (pos <= 1 && $2 == base)) print }' "$1"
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
    "1	push origin :$base | branch=feature/x" \
    "1	push origin feature/x +HEAD:refs/heads/$base | branch=feature/x" \
    "1	push origin HEAD | branch=$base" \
    "1	push -q origin HEAD | branch=$base" \
    "1	push origin @ | branch=$base" \
    "1	push origin +HEAD | branch=$base" \
    "1	push --all origin | branch=feature/x" \
    "1	push --mirror origin | branch=feature/x" \
    "1	push --branches origin | branch=feature/x" \
    "1	push origin : | branch=feature/x" \
    "1	push origin refs/heads/*:refs/heads/* | branch=feature/x" \
    "1	push | branch=$base" \
    "1	push -q origin | branch=$base" \
    "1	push -o ci.skip origin | branch=$base" \
    "1	-C /x push | branch=$base" \
    "1	-C /x push -q origin | branch=$base" \
    "1	-C /x push --all origin | branch=$base" \
    "0	push origin feature/x | branch=feature/x" \
    "0	push origin HEAD | branch=feature/x" \
    "0	push origin @ | branch=wave/x" \
    "0	push origin HEAD | branch=" \
    "0	push | branch=feature/x" \
    "0	push origin refs/heads/wave/*:refs/heads/wave/* | branch=$base" \
    "0	-C $base push origin wave/x | branch=wave/x" \
    "0	-C /x push -q --force-with-lease=refs/heads/loomwright-meta:abc origin abc:refs/heads/loomwright-meta | branch=$base" \
    "0	-C /x push -q origin HEAD:refs/heads/loomwright-meta | branch=$base" \
    "0	push origin $base:feature/x | branch=$base" \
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
