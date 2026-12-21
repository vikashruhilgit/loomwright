# ---- scrub ----
ALLOW_FILE=""
load_allowlist() {
  ALLOW_FILE="$WORK/allow.lst"
  bash "$HERE/setup-memory.sh" --root "$ROOT" allowlist 2>/dev/null \
    | tr 'A-Z' 'a-z' | awk 'NF && $0 !~ /^#/' > "$ALLOW_FILE" || : > "$ALLOW_FILE"
}

# FORGE_PLACEHOLDER_SLUGS — the WHOLE owner/repo pairs (lowercase, matched exactly) that are
# documentation placeholders, never a real repository: owner/repo, org/repo, user/repo,
# example/repo, your-org/your-repo. Briefs, requirements and acceptance criteria quote them as
# fixture origins (`https://github.com/owner/repo.git`, the 2026-12-15 L16 trail push), and they
# name no one's repository, so they leak nothing. The match is the exact PAIR, never the owner
# alone: owner/secret-repo, owner/repo-internal and example/payroll still need the allowlist. A
# placeholder in angle brackets (`github.com/<owner>/<repo>`) never reaches this list — `<` is
# outside the slug class, so it is never extracted. See the SCRUB header, rule forge_slug.
FORGE_PLACEHOLDER_SLUGS=' owner/repo org/repo user/repo example/repo your-org/your-repo '

RESERVED_OWNERS=' about apps blog collections contact enterprise events explore features issues login logout marketplace new notifications organizations orgs pricing pulls readme search security settings site sponsors topics trending users '

# scrub_report <path> <rule> <line|-> <with-line:0|1> — ONE hit line: push's `meta_sync: scrub
# <path>: <rule>` (with-line 0, byte-for-byte the pre-existing contract) or the scrub subcommand's
# `meta_sync: scrub-hit <path>:<line>: <rule>` (with-line 1).
scrub_report() {
  if [ "$4" = "1" ]; then echo "meta_sync: scrub-hit $1:$3: $2"; else echo "meta_sync: scrub $1: $2"; fi
}

# EMAIL_FORGE_EXEMPT — one of the TWO email-rule match shapes that are not a hit: the `git` SSH
# user at a forge host in the scp-style remote form (git@github.com:owner/repo). A whole `grep -o`
# match must equal it exactly — lowercase, the trailing `:` included — so any other user, host,
# case or shape still hits. See the SCRUB header, rule email.
EMAIL_FORGE_EXEMPT='git@(github\.com|gitlab\.com|bitbucket\.org):'

# EMAIL_RESERVED_EXEMPT — the other: an address whose WHOLE host is a name reserved so it can never
# receive mail (RFC 2606 / RFC 6761): example.com, example.org, example.net or any subdomain of
# them, or any name ending in the .test, .example, .invalid or .localhost TLD. These are fixture and
# documentation addresses (`jane.doe@example.test`), never a person's. Any letter case (DNS names
# are). Anchored at both ends of the `grep -o` match, so `x@example.com.evil.io` and `x@test.com`
# still hit. See the SCRUB header, rule email.
EMAIL_RESERVED_EXEMPT='[a-z0-9._%+-]+@([a-z0-9-]+\.)*(example\.(com|org|net)|example|test|invalid|localhost):?'

# email_matches <ERE> <file> — every match of the email rule's <ERE> in <file>, one `<line>:<match>`
# per match, MINUS the exact forge SSH-remote exemption and the reserved-name exemption above. Exit
# 0 = at least one real hit, 1 = none, >1 = a scan error (the caller reports scan_error(email): fail
# closed). The two filters go through a file, never a pipe: a pipe would hand the second grep an
# empty input when the first failed, turning a scan error into "none" (fail open). The -o pass
# appends an optional `:` so the exemption can see the remote's colon; `:` is in neither the
# local-part nor the host class, so this never changes which addresses match. A match starts at
# the leftmost local-part character, so `xgit@github.com:` is one match `xgit@…` and is NOT exempt.
email_matches() {
  local all="$WORK/email.all" rc
  env LC_ALL=C grep -a -i -n -o -E -e "$1:?" "$2" > "$all" 2>/dev/null; rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  env LC_ALL=C grep -v -E -e "^[0-9]+:${EMAIL_FORGE_EXEMPT}\$" "$all" > "$all.1" 2>/dev/null; rc=$?
  [ "$rc" -le 1 ] || return "$rc"
  env LC_ALL=C grep -v -i -E -e "^[0-9]+:${EMAIL_RESERVED_EXEMPT}\$" "$all.1" 2>/dev/null
}

# TOKEN_PLACEHOLDER_RUN — a token rule match whose body (the characters right after its prefix: `sk-`,
# `ghp_`, `github_pat_`, `xoxb-`, `AKIA`) STARTS with a run of this many of ONE character is a
# placeholder, not a hit: test fixtures and briefs quote bait keys such as
# `sk-AAAAAAAAAAAAAAAAAAAAAAAA1234` or `ghp_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx`, and a job record that
# names one as an edit anchor (run automate-2026-12-17-202218, lane L8, 2026-12-21: `scrub …: token_sk`
# on `("openai-key", "sk-AAAA…1234")`) leaks nothing. An issued key is random over 36+ symbols, so 8 of
# one symbol at the start of its body is one in 10^11 or rarer: no real key is waved through. The run
# must START the body: four of the rules have no right boundary, so `grep -o` also takes any text glued
# onto a real key, and a run inside that tail must never clear the key in front of it. Every other
# match on the file still decides — one real-looking key beside a placeholder still hits.
TOKEN_PLACEHOLDER_RUN=8

# token_matches <ERE> <file> — every match of a token rule's <ERE> in <file>, one `<line>:<match>` per
# match, MINUS placeholders (TOKEN_PLACEHOLDER_RUN). Exit 0 = at least one real hit, 1 = none, >1 = a
# scan error (fail closed, like email_matches). The filter reads a file, never a pipe, for the same
# reason: a failed first grep must not read as "none".
token_matches() {
  local all="$WORK/token.all" rc
  env LC_ALL=C grep -a -n -o -E -e "$1" "$2" > "$all" 2>/dev/null; rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  env LC_ALL=C awk -v n="$TOKEN_PLACEHOLDER_RUN" '{
      m = $0; sub(/^[0-9]+:/, "", m); sub(/^[^A-Za-z0-9_]/, "", m)   # the line number, the left boundary
      if (!sub(/^(gh[pousr]_|github_pat_|sk-|xox[abp]-|AKIA)/, "", m)) { print; hit = 1; next }   # no known prefix: a hit
      b = substr(m, 1, n); ph = (length(b) == n)
      for (i = 2; ph && i <= n; i++) if (substr(b, i, 1) != substr(b, 1, 1)) ph = 0
      if (!ph) { print; hit = 1 }
    } END { exit hit ? 0 : 1 }' "$all"
}

# first_match_line <i|s|e|t> <ERE> <file> — the 1-based number of the first line matching <ERE> (i = any
# letter case; e = the email rule: the first line holding a NON-exempt email_matches match; t = a token
# rule: the first line holding a non-placeholder token_matches match), or `-`
# when none can be read back. Only ever called AFTER the decision grep matched, so it never decides
# a hit — it only locates one. -a: a NUL byte would otherwise make grep print "Binary file …
# matches" instead of a numbered line; only the number leaves the pipe.
first_match_line() {
  local n
  if [ "$1" = "e" ]; then
    n="$(email_matches "$2" "$3" | head -n 1 | cut -d: -f1)"
  elif [ "$1" = "t" ]; then
    n="$(token_matches "$2" "$3" | head -n 1 | cut -d: -f1)"
  elif [ "$1" = "i" ]; then
    n="$(env LC_ALL=C grep -a -i -n -m 1 -E -e "$2" "$3" 2>/dev/null | cut -d: -f1)"
  else
    n="$(env LC_ALL=C grep -a -n -m 1 -E -e "$2" "$3" 2>/dev/null | cut -d: -f1)"
  fi
  case "$n" in ''|*[!0-9]*) n="-" ;; esac
  printf '%s' "$n"
}

# scan_file <file> <path> [with-line:0|1] — prints one hit line per hit (scrub_report: push's
# `meta_sync: scrub <path>: <rule>` by default; with-line 1 = the scrub subcommand's `scrub-hit`
# line carrying the first matching line, `-` for whole-file rules); returns 1 when any hit. The
# hit/no-hit DECISION is the same `grep -q` in both modes — with-line only adds the line lookup.
scan_file() {
  local f="$1" p="$2" wl="${3:-0}" hits=0 L='(^|[^A-Za-z0-9_])' rule re rc icase ln
  # rule<TAB>case(i = any letter case, s = exact, e = email: any letter case minus the exact forge
  # SSH-remote exemption and the reserved-host exemption, decided by email_matches; t = exact, minus
  # placeholders, decided by token_matches)<TAB>ERE
  while IFS="$TAB" read -r rule icase re; do
    case "$icase" in
      e) email_matches "$re" "$f" >/dev/null; rc=$? ;;
      t) token_matches "$re" "$f" >/dev/null; rc=$? ;;
      i) env LC_ALL=C grep -i -E -q -e "$re" "$f" 2>/dev/null; rc=$? ;;
      *) env LC_ALL=C grep -E -q -e "$re" "$f" 2>/dev/null; rc=$? ;;
    esac
    if [ "$rc" -eq 0 ]; then
      ln="-"; [ "$wl" = "1" ] && ln="$(first_match_line "$icase" "$re" "$f")"
      scrub_report "$p" "$rule" "$ln" "$wl"; hits=1
    elif [ "$rc" -gt 1 ]; then scrub_report "$p" "scan_error($rule)" - "$wl"; hits=1
    fi
  done <<EOF
email${TAB}e${TAB}[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}
home_path${TAB}i${TAB}(^|[^A-Za-z0-9_-])/(Users|home)/[A-Za-z0-9._-]+/
token_github${TAB}t${TAB}${L}gh[pousr]_[A-Za-z0-9]{36,}
token_github_pat${TAB}t${TAB}${L}github_pat_[A-Za-z0-9_]{22,}
token_sk${TAB}t${TAB}${L}sk-[A-Za-z0-9_-]{20,}
token_slack${TAB}t${TAB}${L}xox[abp]-[A-Za-z0-9-]{10,}
token_aws${TAB}t${TAB}${L}AKIA[0-9A-Z]{16}([^A-Za-z0-9_]|\$)
EOF
  # forge slugs — URL contexts and repo fields only (see header: a bare a/b is not a slug). Both
  # extractions are case-INSENSITIVE (a host or key in any case is the same context) and the output
  # is lowercased BEFORE the sed strip, so the strip patterns only ever see lowercase. The repo key
  # and its value may be bare or wrapped in double, single or back quotes.
  local slugs="$WORK/slugs" s owner rest bad=0 q="[\"'\`]?"
  {
    env LC_ALL=C grep -ioE '(github\.com|gitlab\.com|bitbucket\.org)[/:](repos/)?[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+' "$f" 2>/dev/null \
      | tr 'A-Z' 'a-z' | sed -E 's#^[^/:]+[/:]##; s#^repos/##'
    env LC_ALL=C grep -ioE "${L}${q}repo${q}[[:space:]]*:[[:space:]]*${q}[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+" "$f" 2>/dev/null \
      | tr 'A-Z' 'a-z' | sed -E "s#^.*repo${q}[[:space:]]*:[[:space:]]*${q}##"
  } | sed -E 's#\.+$##; s#\.git$##' | tr 'A-Z' 'a-z' | env LC_ALL=C sort -u > "$slugs"
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    case "$FORGE_PLACEHOLDER_SLUGS" in *" $s "*) continue ;; # placeholder pair (header above)
    esac
    owner="${s%%/*}"; rest="${s#*/}"
    # orgs/<owner>, users/<owner> and sponsors/<owner> name an owner in their NEXT segment; the
    # other reserved first segments are forge pages, never an owner.
    case "$RESERVED_OWNERS" in
      *" $owner "*)
        case "$owner" in orgs|users|sponsors) owner="$rest"; rest="" ;; *) continue ;; esac ;;
    esac
    # an all-dot (or empty) owner is a placeholder ellipsis (github.com/.../pull), never an owner
    case "$owner" in *[!.]*) : ;; *) continue ;; esac
    case "$rest" in
      *[!.]*) grep -F -x -q -e "$s" "$ALLOW_FILE" 2>/dev/null || { bad=1; break; } ;;
      # no repo named (a reserved-segment owner, or an all-dot placeholder repo): the owner alone
      # passes only when some allowlisted slug starts with <owner>/.
      *) awk -v o="$owner/" 'index($0, o) == 1 { f = 1; exit } END { exit !f }' "$ALLOW_FILE" 2>/dev/null \
           || { bad=1; break; } ;;
    esac
  done < "$slugs"
  [ "$bad" -eq 1 ] && { scrub_report "$p" forge_slug - "$wl"; hits=1; }
  # project deny patterns — tracked DATA, handed to grep -E, never executed.
  if [ -f "$ROOT/$DENY_CONFIG" ]; then
    local n=0 pat
    while IFS= read -r pat || [ -n "$pat" ]; do
      n=$((n + 1))
      pat="${pat%$'\r'}"
      case "$pat" in ''|'#'*) continue ;; esac
      env LC_ALL=C grep -E -q -e "$pat" "$f" 2>/dev/null; rc=$?
      if [ "$rc" -eq 0 ]; then
        ln="-"; [ "$wl" = "1" ] && ln="$(first_match_line s "$pat" "$f")"
        scrub_report "$p" "deny_pattern:$n" "$ln" "$wl"; hits=1
      elif [ "$rc" -gt 1 ]; then scrub_report "$p" "deny_pattern_invalid:$n" - "$wl"; hits=1
      fi
    done < "$ROOT/$DENY_CONFIG"
  fi
  # ledger: every record's .repo must be allowlisted.
  if [ "$p" = "$LEDGER_PATH" ]; then
    local out
    if ! command -v jq >/dev/null 2>&1; then
      scrub_report "$p" "ledger_unverifiable(jq missing)" - "$wl"; hits=1
    else
      out="$(jq -R -r --arg allow "$(cat "$ALLOW_FILE")" '
              ($allow | split("\n") | map(select(length > 0))) as $a
              | select(test("^\\s*$") | not)
              | (try fromjson catch null) as $o
              | if ($o | type) == "object" and ($o.repo | type) == "string"
                   and (($o.repo | ascii_downcase) as $r | $a | any(.[]; . == $r))
                then empty else "hit" end' "$f" 2>/dev/null)"; rc=$?
      if [ "$rc" -ne 0 ]; then scrub_report "$p" ledger_unverifiable - "$wl"; hits=1
      elif [ -n "$out" ]; then scrub_report "$p" ledger_repo - "$wl"; hits=1
      fi
    fi
  fi
  [ "$hits" -eq 0 ]
}

# scrub_candidates <list: path<TAB>blob> — scans every candidate, prints every hit; 0 = clean.
scrub_candidates() {
  local p s any=0
  load_allowlist
  while IFS="$TAB" read -r p s; do
    [ -n "$p" ] || continue
    g cat-file blob "$s" > "$WORK/scan.blob" 2>/dev/null || { scrub_report "$p" unreadable - 0; any=1; continue; }
    scan_file "$WORK/scan.blob" "$p" || any=1
  done < "$1"
  [ "$any" -eq 0 ]
}

