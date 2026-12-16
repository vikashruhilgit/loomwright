# --help usage (the `#:  ` lines): this family's segment of automate-helpers.sh --help, assembled
# by the dispatcher's _ah_usage in _AH_HELP_SEGMENTS order; fixture: fixtures/automate-helpers-help/tier.golden.
#:  tier             <item|dir|item-list>... [--override trivial|standard|risky] [--root <checkout>]  # READ-ONLY routing verdict, one line per item in input order — `<item>: trivial|standard|risky (<reasons>)`: risky = classify-risk.sh --paths over the companion-expanded Touches set says high_risk true (or classify-risk failed); trivial = low risk, source entries <= tier_trivial_source_files, all entries <= tier_trivial_total_files, no `## Part ` heading, no `## Rule conflicts (open decisions)` section; anything else standard with the failing condition named (Touches unknown, risk unclassifiable, item unreadable and config malformed all read standard, never trivial); --override prints `<item>: <t> (--tier <t>; helper: <v> (<reasons>))`, but a risky verdict is never lowered (`risky (tier_override_refused: <reasons>)`); exit 1 + empty stdout only on usage, every verdict exits 0
#:  tier-brief       <item> --out <path> [--date YYYY-MM-DD] [--base-branch <b>] [--root <checkout>]  # writes ONE single-subtask Supervisor-Ready brief for a trivial item at <path> (nothing else; refuses an existing <path>): Source requirement + Base commit, the item's title / story / Acceptance Criteria (and Outcomes Rubric) verbatim, one `# Subtask 1` contract whose lanes are the companion-expanded Touches and whose provides are only the entries that are files at the base, `- **Tier:** trivial` + `- **Mode:** single-agent` + the resolved Base Branch; exit 1 with nothing written on usage, an unreadable item, Touches unknown, no base commit / branch, a home path in the text
#:  tier-scope       <item> --base <ref> [--root <checkout>]  # READ-ONLY stop for a trivial branch before publish: `tier-scope: ok (<S> source, <N> files changed)` only when automate-lanes.sh scope-diff says inside AND the changed non-changelog.d/ source files (the shared split) are <= tier_trivial_source_files; else `tier-scope: over — <why>` (outside paths, too many source files, scope-diff unreadable, an empty diff); exit 1 only on usage, every verdict exits 0

# --------------------------------------------------------------------------- #
# tier — which phases an /automate Queue item needs, decided by a script, never a model.
# The Touches set is right-size's own read (_rsz_set: the plan-waves parser + ONE companion pass, never a
# second `## Touches` parse) and its source/test split is right-size.sh's _rsz_split; the risk read is
# classify-risk.sh --paths, run ONCE over the whole set, so this family keeps no risk list of its own (the
# merge gate's condition 6 and the Phase 4.5 lens read the same script). The two thresholds are config.sh's
# tier_trivial_* readers — their defaults live only there. Fail toward the fuller route: nothing that
# cannot be read ever prints trivial.
# --------------------------------------------------------------------------- #
#
# tier <item|dir|item-list>... [--override trivial|standard|risky] [--root <checkout>]
# Inputs exactly as right-size takes them (_rsz_add: a directory ⇒ resolve_folder, a `*.md` file ⇒ one item
# or a plan doc's not-done checklist items, any other file ⇒ an item list; the display name is right-size's).
# A plan doc gets no line of its own. An input that names no readable file is that item's own
# `standard (item unreadable)` line, not a usage error. Verdict per item, first match wins:
# - standard (item unreadable)                  the file is missing or unreadable
# - standard (Touches unknown: <why>)           <why> as plan-waves --touches prints it, or companions_malformed
# - risky (classify-risk failed)                classify-risk.sh missing, non-zero, or no JSON object / no
#                                               true|false|null high_risk
# - risky (classify-risk: <reasons, ", ">)      high_risk true — every reason it returns (its own +N more too)
# - standard (risk unclassifiable: <reason>)    high_risk null (<reason> without its `unclassifiable: ` prefix)
# - standard (config malformed)                 <root>/.supervisor/config.json exists and is not ONE JSON object
# - standard (<causes, "; ">)                   `<S> source > <limit>`, `<N> total > <limit>`, `<P> Part
#                                               headings`, `Rule conflicts section` — every cause that holds
# - trivial (<S> source, <T> test, <N> total; low risk)
# Entries are counted as the set lists them (a directory entry is one entry); tier-scope counts the files.
# READ-ONLY: writes only its own mktemp -d dir (trap-removed); git only through classify-risk.sh.
#
# tier-brief <item> --out <path> [--date YYYY-MM-DD] [--base-branch <b>] [--root <checkout>]
# The trivial route's brief, written from the requirement file alone (no Launch Pad, no Plan Review). <item>
# must lie under the root and is written root-relative. Base commit = HEAD; Base Branch = --base-branch,
# else resolve-base-branch.sh --repo <root> (its failure refuses). A provides entry is a Touches entry that
# is a blob at the base commit; a directory entry is written to lanes as `<dir>/**`; an entry absent at the
# base stays in lanes only (an entry the change deletes is a blob at the base, so it is still listed —
# honest limit: the requirement does not say which entries a change removes). The text is staged in <path>'s
# directory (created when absent) and put in place with a hard link, so a <path> that appears meanwhile is
# never overwritten. Prints `tier-brief: wrote <path>`. The Task text tells the worker to commit a changelog.d/
# fragment unfolded and never run scripts/bump-version.sh: tier-scope exempts changelog.d/ only, so a bump commit
# (CHANGELOG.md, the manifests) would read `over` and re-plan every trivial item of a fragment-convention repo.
#
# tier-scope <item> --base <ref> [--root <checkout>]
# <item> repo-relative or absolute under the root (scope-diff resolves it). The changed files are the same
# `git diff --name-only --no-renames <ref>...HEAD` scope-diff reads; the count excludes changelog.d/.

_TIER_TMP=""
_tier_fail()  { echo "$1: $2" >&2; exit 1; }
_tier_usage() {
  echo "$1: ${2:-bad usage}" >&2
  case "$1" in
    tier) echo "usage: automate-helpers.sh tier <item|dir|item-list>... [--override trivial|standard|risky] [--root <checkout>]" >&2 ;;
    tier-brief) echo "usage: automate-helpers.sh tier-brief <item> --out <path> [--date YYYY-MM-DD] [--base-branch <b>] [--root <checkout>]" >&2 ;;
    *) echo "usage: automate-helpers.sh tier-scope <item> --base <ref> [--root <checkout>]" >&2 ;;
  esac
  exit 1
}
# _tier_phys <dir> — <dir> with its deepest existing ancestor resolved physically, the rest kept as written.
_tier_phys() {
  local p="$1" rest=""
  while [ ! -d "$p" ] && [ "$p" != / ] && [ "$p" != . ]; do rest="/$(basename "$p")$rest"; p="$(dirname "$p")"; done
  printf '%s%s\n' "$(cd "$p" 2>/dev/null && pwd -P)" "$rest"
}
_tier_count() { env LC_ALL=C awk 'NF { n++ } END { print n + 0 }' "$1"; }

# _tier_rc_section <file> — 0 when an unfenced `## Rule conflicts (open decisions)` heading is present.
_tier_rc_section() {
  env LC_ALL=C awk '/^```/ { f = !f; next } !f && index($0, "## Rule conflicts (open decisions)") == 1 { hit = 1 } END { exit hit ? 0 : 1 }' "$1" 2>/dev/null
}

# _tier_risk <set file> <root> <out> — writes `risky\t<why>`, `standard\t<why>` or `low\t` to <out>.
_tier_risk() {
  local cr rc=0 hr
  cr="$(bash "$(dirname "$0")/classify-risk.sh" --paths "$1" --root "$2" 2>/dev/null)" || rc=$?
  hr="$(printf '%s' "$cr" | "$JQ" -r 'if type == "object" and (.high_risk == true or .high_risk == false or .high_risk == null) and has("high_risk") then (.high_risk | tostring) else "bad" end' 2>/dev/null)" || hr=bad
  [ "$rc" -eq 0 ] || hr=bad
  case "$hr" in
    true)  printf 'risky\tclassify-risk: %s\n' "$(printf '%s' "$cr" | "$JQ" -r '[.reasons[]? | tostring] | join(", ")' 2>/dev/null)" > "$3" ;;
    false) printf 'low\t\n' > "$3" ;;
    null)  printf 'standard\trisk unclassifiable: %s\n' "$(printf '%s' "$cr" | "$JQ" -r '[.reasons[]? | tostring | sub("^unclassifiable: "; "")] | join(", ")' 2>/dev/null)" > "$3" ;;
    *)     printf 'risky\tclassify-risk failed\n' > "$3" ;;
  esac
}

tier_verdict() {
  local root="" ov="" n=0 i=0 f e line kind disp tab st v why cfg cfgbad=0 compbad=0 SL TL S T N sc cr pa ms causes
  local IN=()
  tab="$(printf '\t')"
  while [ $# -gt 0 ]; do
    case "$1" in
      --override)
        case "${2:-}" in trivial|standard|risky) ov="$2"; shift 2 ;; *) _tier_usage tier "--override needs trivial|standard|risky (got '${2:-}')" ;; esac ;;
      --root)
        case "${2:-}" in ""|-*) _tier_usage tier "--root requires a checkout path (got '${2:-}')" ;; esac
        root="$2"; shift 2 ;;
      -*) _tier_usage tier "unknown option $1" ;;
      "") _tier_usage tier "an empty <item> operand" ;;
      *) IN[n]="$1"; n=$((n+1)); shift ;;
    esac
  done
  [ "$n" -gt 0 ] || _tier_usage tier "missing <item|dir|item-list>"
  _RSZ_ROOT="$(_rsz_root "$root")" || _tier_usage tier "--root is not a directory"
  [ -n "$_RSZ_ROOT" ] || _tier_usage tier "--root is not a directory"
  _RSZ_TMP="$(mktemp -d)" || _tier_fail tier "mktemp -d failed"
  trap 'rm -rf "$_RSZ_TMP"' EXIT
  _PW_TMP="$_RSZ_TMP"; _PW_EXPLAIN=0
  : > "$_RSZ_TMP/rows"; : > "$_RSZ_TMP/out"
  # 1. The item set, as right-size builds it; an input naming no file is kept as its own unreadable row.
  while [ "$i" -lt "$n" ]; do
    f="${IN[i]}"
    if [ -d "$f" ]; then
      resolve_folder "${f%/}" > "$_RSZ_TMP/dir"
      while IFS= read -r line; do ( _rsz_add "$line" "$line" ) 2>/dev/null || printf 'gone\t%s\t%s\n' "$line" "$line" >> "$_RSZ_TMP/rows"; done < "$_RSZ_TMP/dir"
    elif [ -f "$f" ] && [ -r "$f" ] && case "$f" in *.md) false ;; *) true ;; esac; then
      while IFS= read -r line || [ -n "$line" ]; do
        line="$(printf '%s' "$line" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
        case "$line" in ""|"#"*) continue ;; esac
        case "$line" in /*) e="$line" ;; *) e="$_RSZ_ROOT/$line" ;; esac
        ( _rsz_add "$line" "$e" ) 2>/dev/null || printf 'gone\t%s\t%s\n' "$line" "$e" >> "$_RSZ_TMP/rows"
      done < "$f"
    else
      ( _rsz_add "$f" "$f" ) 2>/dev/null || printf 'gone\t%s\t%s\n' "$f" "$f" >> "$_RSZ_TMP/rows"
    fi
    i=$((i+1))
  done
  # 2. Once per run: the companion rules, the config shape, the two thresholds.
  ( _pw_load_companions "$_RSZ_ROOT" ) 2>/dev/null || compbad=1
  cfg="$_RSZ_ROOT/.supervisor/config.json"
  if [ -e "$cfg" ]; then
    { [ -f "$cfg" ] && "$JQ" -se 'length == 1 and (.[0] | type) == "object"' "$cfg" >/dev/null 2>&1; } || cfgbad=1
  fi
  SL="$(tier_trivial_source_files "$_RSZ_ROOT")"; TL="$(tier_trivial_total_files "$_RSZ_ROOT")"
  # 3. One verdict per item row.
  i=0
  while IFS="$tab" read -r kind disp f; do
    [ "$kind" != doc ] || continue
    i=$((i+1))
    if [ "$kind" = gone ] || [ ! -f "$f" ] || [ ! -r "$f" ]; then v=standard; why="item unreadable"
    elif [ "$compbad" = 1 ]; then v=standard; why="Touches unknown: companions_malformed"
    else
      st="$(_rsz_set "$f" "$_RSZ_ROOT" "$_RSZ_TMP/s.$i")"
      if [ "$st" != known ]; then v=standard; why="Touches unknown: ${st#unknown }"
      else
        _tier_risk "$_RSZ_TMP/s.$i" "$_RSZ_ROOT" "$_RSZ_TMP/r.$i"
        IFS="$tab" read -r v why < "$_RSZ_TMP/r.$i"
        if [ "$v" = low ]; then
          if [ "$cfgbad" = 1 ]; then v=standard; why="config malformed"
          else
            _rsz_split "$_RSZ_TMP/s.$i" "$_RSZ_TMP/src.$i" "$_RSZ_TMP/tst.$i"
            S="$(_tier_count "$_RSZ_TMP/src.$i")"; T="$(_tier_count "$_RSZ_TMP/tst.$i")"; N=$((S + T))
            read -r sc cr pa ms <<EOF
$(env LC_ALL=C awk "$_RSZ_SECT_AWK" "$f")
EOF
            causes=""
            [ "$S" -le "$SL" ] || causes="$S source > $SL"
            [ "$N" -le "$TL" ] || causes="${causes:+$causes; }$N total > $TL"
            [ "${pa:-0}" -eq 0 ] || causes="${causes:+$causes; }$pa Part headings"
            if _tier_rc_section "$f"; then causes="${causes:+$causes; }Rule conflicts section"; fi
            if [ -z "$causes" ]; then v=trivial; why="$S source, $T test, $N total; low risk"
            else v=standard; why="$causes"; fi
          fi
        fi
      fi
    fi
    if [ -z "$ov" ]; then line="$disp: $v ($why)"
    elif [ "$v" = risky ] && [ "$ov" != risky ]; then line="$disp: risky (tier_override_refused: $why)"
    else line="$disp: $ov (--tier $ov; helper: $v ($why))"
    fi
    printf '%s\n' "$line" >> "$_RSZ_TMP/out"
  done < "$_RSZ_TMP/rows"
  cat "$_RSZ_TMP/out"
}

# _tier_section <file> <heading regex on the lower-cased H2 text> <1 = print the heading line too> — the body of
# the first unfenced H2 section whose text matches, to the next unfenced H1/H2, outer blank lines trimmed.
_tier_section() {
  env LC_ALL=C awk -v re="$2" -v wh="$3" '
    /^```/ { fence = !fence; if (on) B[++n] = $0; next }
    fence { if (on) B[++n] = $0; next }
    /^# / || /^## / {
      if (on) { on = 0; done = 1 }
      h = $0; sub(/^##?[ \t]+/, "", h)
      if (!done && index($0, "## ") == 1 && tolower(h) ~ re) { on = 1; if (wh) B[++n] = $0 }
      next
    }
    on { B[++n] = $0 }
    END {
      s = 1; while (s <= n && B[s] ~ /^[ \t]*$/) s++
      e = n; while (e >= s && B[e] ~ /^[ \t]*$/) e--
      for (k = s; k <= e; k++) print B[k]
    }' "$1"
}

tier_brief() {
  local item="" out="" date="" bb="" root="" abs rel orel tmp st sha e t d stg title story limit n
  while [ $# -gt 0 ]; do
    case "$1" in
      --out|--date|--base-branch|--root)
        case "${2:-}" in ""|-*) _tier_usage tier-brief "$1 needs a value (got '${2:-}')" ;; esac
        case "$1" in --out) out="$2" ;; --date) date="$2" ;; --base-branch) bb="$2" ;; *) root="$2" ;; esac
        shift 2 ;;
      -*) _tier_usage tier-brief "unknown option $1" ;;
      *) [ -z "$item" ] || _tier_usage tier-brief "unexpected argument $1"; item="$1"; shift ;;
    esac
  done
  { [ -n "$item" ] && [ -n "$out" ]; } || _tier_usage tier-brief "missing <item> or --out <path>"
  root="$(_rsz_root "$root")" && [ -n "$root" ] || _tier_usage tier-brief "--root is not a directory"
  if [ -z "$date" ]; then date="$(date -u +%Y-%m-%d)"; fi
  printf '%s' "$date" | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' || _tier_usage tier-brief "--date needs YYYY-MM-DD (got '$date')"
  case "$bb" in *[!A-Za-z0-9._/-]*) _tier_usage tier-brief "--base-branch is not a branch name: $bb" ;; esac
  [ ! -e "$out" ] && [ ! -L "$out" ] || _tier_fail tier-brief "refused — $out exists (nothing written)"
  case "$item" in /*) ;; *) [ -f "$item" ] || item="$root/$item" ;; esac
  { [ -f "$item" ] && [ -r "$item" ]; } || _tier_fail tier-brief "item unreadable: $item (nothing written)"
  abs="$(_pw_abs "$item")" || _tier_fail tier-brief "item unreadable: $item (nothing written)"
  case "$abs" in "$root"/*) rel="${abs#"$root"/}" ;; *) _tier_fail tier-brief "refused — the item is not under --root: $item (nothing written)" ;; esac
  _TIER_TMP="$(mktemp -d)" || _tier_fail tier-brief "mktemp -d failed"
  trap 'rm -rf "$_TIER_TMP"' EXIT
  tmp="$_TIER_TMP"
  _PW_TMP="$tmp"; _PW_EXPLAIN=0
  ( _pw_load_companions "$root" ) 2>/dev/null || _tier_fail tier-brief "companions_malformed (nothing written)"
  st="$(_rsz_set "$abs" "$root" "$tmp/set")"
  [ "$st" = known ] || _tier_fail tier-brief "Touches ${st#unknown } — a brief needs a known set (nothing written)"
  sha="$(git -C "$root" rev-parse --verify -q 'HEAD^{commit}' 2>/dev/null)" || sha=""
  [ -n "$sha" ] || _tier_fail tier-brief "no base commit (git rev-parse HEAD failed in $root; nothing written)"
  if [ -z "$bb" ]; then
    bb="$(bash "$(dirname "$0")/resolve-base-branch.sh" --repo "$root" 2>/dev/null)" || bb=""
    [ -n "$bb" ] || _tier_fail tier-brief "base branch unresolved (resolve-base-branch.sh; pass --base-branch; nothing written)"
  fi
  title="$(env LC_ALL=C awk '/^```/ { f = !f; next } !f && /^# / { sub(/^#[ \t]+/, ""); print; exit }' "$abs")"
  [ -n "$title" ] || title="$rel"
  story="$(env LC_ALL=C awk '/^```/ { f = !f; next } !f && /^\*\*(As an?|I want|[Ss]o that)\*\*/' "$abs")"
  _tier_section "$abs" '^acceptance criteria([^a-z]|$)' 0 > "$tmp/ac"
  [ -s "$tmp/ac" ] || _tier_fail tier-brief "the item has no ## Acceptance Criteria section (nothing written)"
  _tier_section "$abs" '^outcomes rubric' 1 > "$tmp/rubric"
  : > "$tmp/provides"; : > "$tmp/lanes"
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    t="$(git -C "$root" cat-file -t "$sha:$e" 2>/dev/null)" || t=""
    if [ "$t" = blob ]; then printf '  - {kind: "file", path: "%s"}\n' "$e" >> "$tmp/provides"; fi
    if [ "$t" = tree ] || { [ -z "$t" ] && [ -d "$root/$e" ]; }; then printf '  - "%s/**"\n' "$e" >> "$tmp/lanes"
    else printf '  - "%s"\n' "$e" >> "$tmp/lanes"; fi
  done < "$tmp/set"
  n="$(_tier_count "$tmp/set")"
  limit="$(tier_trivial_source_files "$root")"
  case "$out" in /*) orel="$out" ;; *) orel="$out"; out="$PWD/$out" ;; esac
  d="$(dirname "$out")"
  e="$(_tier_phys "$d")/$(basename "$out")"
  case "$e" in "$root"/*) orel="${e#"$root"/}" ;; esac
  {
    printf '# Supervisor Job: %s\n\n' "$title"
    printf '## Environment\n- **Source requirement:** %s\n- **Base commit:** %s\n' "$rel" "$sha"
    printf -- '- **Written:** %s by `automate-helpers.sh tier-brief` (tier: trivial — no Launch Pad, no Plan Review)\n\n' "$date"
    printf '## Task\n**Goal:** %s\n\n' "$title"
    if [ -n "$story" ]; then printf '%s\n\n' "$story"; fi
    printf 'One subtask, on the Single-Agent Path: meet the Acceptance Criteria below by changing only the paths in its `lanes:` (the item'"'"'s companion-expanded `## Touches`, plus a `changelog.d/` fragment). Release: when the project keeps `changelog.d/` fragments, write ONE fragment and commit it unfolded; never run `scripts/bump-version.sh` or edit CHANGELOG.md or a version file on this branch (an unfolded fragment is legal; the next bump folds it), because the bump changes paths outside the lanes. Before publish, `automate-helpers.sh tier-scope` stops the run (`tier_exceeded`) when the branch changes any other path or more than %s source files, and /automate re-plans the item as standard.\n\n' "$limit"
    printf '## Acceptance Criteria\n'; cat "$tmp/ac"; printf '\n'
    if [ -s "$tmp/rubric" ]; then cat "$tmp/rubric"; printf '\n'; fi
    printf '## Subtask Structure\n\n| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |\n'
    printf '|---|-------|---------------------------|---------------------------|--------|--------|\n'
    printf '| 1 | %s | all | %s | — | LAUNCHABLE |\n\n' "$(printf '%s' "$title" | sed 's/|/\\|/g')" "$n"
    printf '### Subtask Contracts\n\n```yaml\n# Subtask 1\n'
    if [ -s "$tmp/provides" ]; then printf 'provides:\n'; cat "$tmp/provides"; else printf 'provides: []\n'; fi
    printf 'requires: []\nlanes:\n'; cat "$tmp/lanes"
    printf 'external_requires: []\n```\n\n'
    printf '## Parallelism Analysis\n- **Batch 1:** Subtask 1\n- **Recommended workers:** 1\n- **Estimated batches:** 1\n\n'
    printf '## Skill References\n\n| Subtask | Skills |\n|---------|--------|\n| 1 | none named (trivial tier: the project'"'"'s CLAUDE.md conventions apply) |\n\n'
    printf '## Risk Assessment\n\n| Risk | Impact | Mitigation |\n|------|--------|------------|\n'
    printf '| The change is bigger than its Touches declares | LOW | `tier-scope` parks the job `failed` (`tier_exceeded`) before any push, and /automate re-plans it as standard |\n\n'
    printf '## Configuration\n- **Workers:** 1\n- **Mode:** single-agent\n- **Tier:** trivial\n- **Base Branch:** %s\n\n' "$bb"
    printf '## Handoff\n```\n/supervisor job: %s\n```\n' "$orel"
  } > "$tmp/brief"
  if grep -qiE '(^|[^A-Za-z0-9_-])/(users|home)/[A-Za-z0-9._-]' "$tmp/brief"; then
    _tier_fail tier-brief "refused — the brief would carry an absolute home path (nothing written)"
  fi
  mkdir -p "$d" 2>/dev/null || _tier_fail tier-brief "cannot create $d (nothing written)"
  stg="$(mktemp "$d/.tier-brief.XXXXXX" 2>/dev/null)" || _tier_fail tier-brief "cannot stage in $d (nothing written)"
  cat "$tmp/brief" > "$stg" || { rm -f "$stg"; _tier_fail tier-brief "cannot stage in $d (nothing written)"; }
  if ! ln "$stg" "$out" 2>/dev/null; then rm -f "$stg"; _tier_fail tier-brief "refused — $out exists (nothing written)"; fi
  rm -f "$stg"
  echo "tier-brief: wrote $orel"
}

tier_scope() {
  local item="" base="" root="" sd tmp n s limit
  while [ $# -gt 0 ]; do
    case "$1" in
      --base|--root)
        case "${2:-}" in ""|-*) _tier_usage tier-scope "$1 needs a value (got '${2:-}')" ;; esac
        if [ "$1" = --base ]; then base="$2"; else root="$2"; fi; shift 2 ;;
      -*) _tier_usage tier-scope "unknown option $1" ;;
      *) [ -z "$item" ] || _tier_usage tier-scope "unexpected argument $1"; item="$1"; shift ;;
    esac
  done
  { [ -n "$item" ] && [ -n "$base" ]; } || _tier_usage tier-scope "missing <item> or --base <ref>"
  root="$(_rsz_root "$root")" && [ -n "$root" ] || _tier_usage tier-scope "--root is not a directory"
  sd="$(bash "$(dirname "$0")/automate-lanes.sh" scope-diff "$item" --base "$base" --root "$root" 2>/dev/null)" || sd=""
  case "$sd" in
    "scope-diff: inside ("*) ;;
    "scope-diff: outside — "*) echo "tier-scope: over — outside Touches: ${sd#scope-diff: outside — }"; return 0 ;;
    "scope-diff: unreadable — "*) echo "tier-scope: over — scope-diff unreadable: ${sd#scope-diff: unreadable — }"; return 0 ;;
    *) echo "tier-scope: over — scope-diff unreadable: no verdict line"; return 0 ;;
  esac
  _TIER_TMP="$(mktemp -d)" || { echo "tier-scope: over — no temp dir"; return 0; }
  trap 'rm -rf "$_TIER_TMP"' EXIT
  tmp="$_TIER_TMP"
  if ! git -C "$root" diff --name-only --no-renames "$base...HEAD" > "$tmp/files" 2>/dev/null; then
    echo "tier-scope: over — git diff $base...HEAD failed"; return 0
  fi
  n="$(_tier_count "$tmp/files")"
  if [ "$n" -eq 0 ]; then echo "tier-scope: over — empty diff ($base...HEAD changes nothing)"; return 0; fi
  env LC_ALL=C awk '!/^changelog\.d\//' "$tmp/files" > "$tmp/nc"
  _rsz_split "$tmp/nc" "$tmp/src" "$tmp/tst"
  s="$(_tier_count "$tmp/src")"; limit="$(tier_trivial_source_files "$root")"
  if [ "$s" -gt "$limit" ]; then echo "tier-scope: over — $s source files > $limit"; return 0; fi
  echo "tier-scope: ok ($s source, $n files changed)"
}
