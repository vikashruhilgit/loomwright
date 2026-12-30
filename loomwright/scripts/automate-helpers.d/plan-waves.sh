# --help usage (the `#:  ` lines): this family's segment of automate-helpers.sh --help, assembled
# by the dispatcher's _ah_usage in _AH_HELP_SEGMENTS order; fixture: fixtures/automate-helpers-help/plan-waves.golden.
#:  plan-waves       <runfile|dir|item-list> --max N [--explain] [--verbose] [--root <checkout>]  # parallel-automate/04: READ-ONLY wave planner — `## Depends on` / `## Touches` (strict grammar) + <root>/.agent/companions.json expansion ⇒ `wave <k>: …` + `blocked <item>: …` lines (`--explain`, parallel-automate/10: then one `explain <item> (wave <k>):` block per placed item not in wave 1 or small — parallel-automate/18b: every placed item, wave 1 included, whose companion-expanded Touches count is <= right_size_small gets a `small (<N> files): run right-size <item> for merge candidates` line); exit 1 + empty stdout on usage / item not found / unknown dependency / cycle / companions_malformed; the planner is called ONLY by `--parallel N>1` (item 05), never by the sequential loop (right-size reuses the read-only `--touches` read in every mode); `--verbose` (any mode) is a no-op — every mode already prints one line per wave, item or path
#:  plan-waves       <item|dir|runfile|item-list> --lint [--verbose] [--root <checkout>]  # parallel-automate/10: READ-ONLY lint of both sections with the planner's OWN parser — one `<item>: Touches <verdict>; Depends on <verdict>` line per item + two count lines; exit 1 when any section is missing/unparsable (a sole `unknown` Touches is `ok (declared unknown)`); never needs --max
#:  plan-waves       <item> --touches [--verbose] [--root <checkout>]  # READ-ONLY: ONE item's Touches set exactly as the planner reserves it (its OWN parser + <root>/.agent/companions.json expansion) ⇒ `known` then one normalized path per line, or the one line `unknown <why>`; exit 1 + empty stdout on usage (incl. an input that does not exist or is not *.md) / companions_malformed; lane-readiness's scope fence reads it
#:  plan-waves       <runfile|dir|item-list> --max N --fill [--running <i1,i2,…>] [--deferred <i1,i2,…>] [--each] [--verbose] [--root <checkout>]  # READ-ONLY, rolling-pool item 3: ONE fill against the running items (they hold their slots) ⇒ `fill <K> <N>`, one `run <item>` (or `run-unplanned <entry>`) per running item, then per other item in input order `start <item>` or `wait <item><TAB><kind><TAB>…` — its FIRST reason (`depends`, `depends_missing`, `blocked`, `full`, `alone`, `alone_other`, `deferred` (a --deferred item: it holds no slot and blocks nothing), `conflict <member> <path> <provenance> <n paths> <n declared> <dir entry|->`); with nothing running the starts are wave 1 of `--max N`; lane-fill (automate-lanes.sh) turns it into the per-slot reasons; exit 1 + empty stdout as `--max`

# --------------------------------------------------------------------------- #
# plan-waves — read-only wave planner (parallel-automate/04). Its ONLY planning caller is the
# `--parallel N>1` coordinator (item 05); the sequential loop never calls it, and it is
# never called when N = 1 (`--max 1` is NOT queue order once an item depends on a
# later-numbered one, so the guarantee is by not calling it). Product Owner also runs a
# planning pass on the stories it just wrote, to shape them for a wave (its output is only
# read, never acted on by the engine); `--lint` / `--touches` plan nothing. right-size
# (automate-helpers.d/right-size.sh) reuses the `--touches` read (_pw_touches + _pw_expand),
# read-only, in every mode — that is a Touches read, not a plan.
# --------------------------------------------------------------------------- #
#
# plan-waves <runfile|dir|item-list> --max N [--root <checkout>]
# Input: a run file (is_run_file) ⇒ the plan set is its unchecked `- [ ]` Queue rows, and its
# checked rows say which dependencies are merged-done; a directory ⇒ resolve_folder's output;
# any other regular file ⇒ one item path per non-blank, non-`#` line. Queue rows and item-list
# lines are resolved against --root (default `git rev-parse --show-toplevel`, else $PWD).
#
# Grammar (outside ``` fences; a section runs to the next `# `/`## ` heading; blank lines ignored):
#   `## Touches`    — one repo-relative path per line, chars [A-Za-z0-9._/@+-] only, no leading
#                     `/`, no `.` or `..` segment, no `//`; trailing `/` = directory; the sole line
#                     `unknown` = not known. Missing, empty, duplicated, `unknown`-mixed or ANY
#                     bad line ⇒ the WHOLE section is unknown ⇒ the item runs ALONE.
#   `## Depends on` — `none` (sole line), a 1-3 digit id (resolved to the single `NN-*.md` in the
#                     dependent's own directory, numeric equality), or a `*.md` path relative to
#                     the dependent's directory. A section that does not parse = a MISSING one ⇒
#                     the item depends on EVERY earlier plan-set item (input order).
# Every comparison (plan-set membership, Queue lookup, cycles) uses the PHYSICAL absolute path.
# A dependency outside the plan set must be merged-done: a plain `- [x]` Queue row (run-file
# input) or a done `## Status:` line on ANY heading (is_done) — an ABANDONED stamp, and a
# `# skipped:` / `# abandoned:` Queue row mark, win over a done stamp (historically Phase 4.5
# stamped before merge; a legacy/hand-edited stamp can still predate a PR's merge —
# automate-followups/37).
# Companion expansion: <root>/.agent/companions.json (strict shape, read with jq) adds paths to
# an item's Touches set — ONE pass, added paths are not re-expanded; `when` is an unquoted,
# case-sensitive bash `case` pattern for a FILE entry (a `"new": true` rule only when the file is
# absent under <root>; `when` and `add` obey the Touches path rules — no leading `/`, no `//`, no
# `.`/`..` segment — so a literal comparison never misses a non-canonical spelling); a DIRECTORY entry `D/` fires a rule when the rule's literal prefix (the
# `when` text before its first glob character) starts with `D/` or `D/` starts with it. Absent ⇒
# one stderr note, no expansion; malformed (or jq missing) ⇒ exit 1 `companions_malformed`.
# Intersection is literal prefix on normalized entries (trailing `/` stripped): a == b, or one
# starts with the other plus `/`. APPEND FILES (per-PR runs only): when the input is a run file whose
# `## Run Config` records `- wave_mode: off`, the files the owner lists in the automation profile's
# `append_files` (automation-profile.sh, user scope, read for --root's repo) are left out of every item's
# set BEFORE the intersection — files many items append to (a contract index, capabilities.json), so two
# items that share only such files may run at once; a real conflict there surfaces when the second PR
# merges (the lane catch-up / lane-base-check re-pass), never here. Every other shared file still
# conflicts. A directory list, an item list, a wave run, an unset or unreadable profile ⇒ no exemption.
# The exemption changes only the intersection: --touches, --lint and right-size's counts read the full set.
# One stderr note names the listed files the run exempts. Waves fill greedily in input order, at most N items, no two
# intersecting, an unknown-Touches item alone in its wave.
# Output (stdout, only after the WHOLE plan is computed): `wave <k>: <item> …` lines then one
# `blocked <item>: <why>` per unplaced item; exit 0. Exit 1 with NOTHING on stdout on usage
# errors, `item not found: <item>` (a plan-set entry — Queue row, item-list line or resolve-folder
# result — names no file on disk), an unknown dependency, a dependency cycle, or companions_malformed.
# READ-ONLY: writes only its own `mktemp -d` dir (trap-removed); the only git call is
# `rev-parse --show-toplevel`; never `gh`.
#
# --explain (parallel-automate/10) — same inputs, same `wave`/`blocked` lines and exit codes; then,
# for every PLACED item (wave order, then input order) that is not in wave 1 or is small,
# `explain <item> (wave <k>):`, then one indented line per distinct reason it stayed out of an
# earlier wave, then — when it is small — `  small (<N> files): run right-size <item> for merge
# candidates` (<N> = right-size's _rsz_count on the planner's own expanded set; small = <N> <=
# right_size_small, config.sh's reader; a Touches-unknown item is never small; a wave-1 item's
# block holds just that line). The reasons are recorded where the wave loop made the decision: `conflicts with <item> on <path> (declared)` /
# `conflicts with <item> on <path> (companion: <when>)` (the contained path of the intersecting
# pair; companion when either side's entry came from a companion rule), `depends on <item>`,
# `runs alone: Touches unknown (missing)` / `(unparsable line <N>: "<text>")` / `(declared unknown)`,
# `runs alone: Depends on missing ⇒ depends on every earlier item`, `wave <w> full (--max <N>)`,
# `wave <w> runs <item> alone (Touches unknown)`. A decision that has two reasons records both: an
# item held out of a full wave also names each conflict it has with that wave's members, and an
# item held by an unmet dependency also names its unknown Touches. A blocked item's reason is its
# `blocked` line.
# --lint (parallel-automate/10) — `<item|dir|runfile|item-list> --lint`: a directory ⇒
# resolve_folder's output; a run file ⇒ its unchecked Queue rows; any other `*.md` ⇒ that ONE item;
# any other file ⇒ an item list. `--max` is not needed (ignored when given). Per item ONE line
# `<item>: Touches <v>; Depends on <v>`, <v> = `ok` | `ok (declared unknown)` (Touches only) |
# `missing section` | `line <N>: "<text>" — <reason>` [` (+<k> more)`], N = 1-based line in the
# item file; then `<k> of <n> items will run alone: <items|none>` (Touches not known) and
# `<m> of <n> items depend on every earlier item: <items|none>` (Depends on missing). Exit 1 when
# ANY section of ANY item is missing or unparsable, else 0; exit 1 + empty stdout on usage /
# item not found. The verdict is a by-product of the SAME awk pass the planner reads
# (_pw_touches / _pw_depends with a diag file), so lint `ok` ⇔ the planner reads the section as known.
# --touches — `<item> --touches`: ONE `*.md` item's Touches set as the planner reserves it for that
# item in a wave: the SAME _pw_touches pass, then the SAME _pw_expand (one pass of
# <root>/.agent/companions.json; absent ⇒ the planner's one stderr note). Stdout: `known` then one
# normalized entry per line (trailing `/` stripped, sorted, unique — the planner's intersection
# input: a path is inside an entry when it equals it or starts with it plus `/`), or the ONE line
# `unknown <why>` (<why> as in `runs alone: Touches unknown (<why>)`: `missing`, `declared unknown`,
# `unparsable line <N>: "<text>"`), exit 0. Exit 1 + empty stdout on usage (an input that does not
# exist, or is not a `*.md` file) or companions_malformed. `--max` is not needed (ignored when given). Its reader is lane-readiness's
# scope fence (automate-lanes.d/readiness.sh), so the fence and the planner cannot read one Touches
# section two ways.
# --fill [--running <i1,i2,…>] (rolling-pool item 3) — same inputs, same exit-1 cases as `--max N`. ONE fill, not
# a plan: the --running items (a comma list, resolved like Queue rows; "" or absent = none) hold their slots,
# and every other item, in input order, gets `start` or its FIRST reason against the running items plus the
# items started before it — the wave loop's own rules for one set (an unplaced in-set dependency waits; at
# --max every later item reads `full`; an unknown-Touches item starts only into an empty set, and a set
# holding one starts nothing else; no intersection). Output: `fill <K> <N>` (K = running entries), `run <item>`
# per running plan-set item (`run-unplanned <entry>` for one outside it: it holds a slot, nothing is checked
# against it), then `start <item>` | `wait <item>\t<kind>\t<fields>` with <kind> `depends <dep>` (an in-set
# dependency not merged), `depends_missing <first earlier item>`, `blocked <the blocked line's reason>`,
# `alone_other <the running/started item with unknown Touches>` (read before --max, as the wave loop does), `full
# <N>`, `alone <touches why>`, `conflict <member>
# <path> <provenance> <n paths> <n declared> <dir entry|->` (_pw_fill_conflict: a path both declare first, its
# declared directory when one entry holds the other's path). With nothing running, the starts are exactly wave 1
# of `--max N`. Its one caller is `automate-lanes.sh lane-fill`, which maps items to lanes and writes the reasons.
# --deferred <i1,i2,…> (only with --fill) — items lane-fill read as deferred by a scope re-gate while the lane they
# shared files with still holds its slot (_lanes_defer_holds): each prints `wait <item>\tdeferred`, before any other
# reason, holds no slot and adds nothing to the held set. Resolved like --running; an entry outside the plan set is ignored.
# --each (only with --fill; lane-fill --json's second reading) — every non-running item is checked ON ITS OWN
# against the --running items only: no `full` (no --max is read for the reasons), and a `start` adds nothing to
# the held set, so no item's reason names another item that would only start in the same reading. A `start`
# here means "nothing but a free slot keeps it", never "it starts now".
# --verbose (automate-speed/24) — accepted in every mode and changes nothing: `--max` / `--lint` /
# `--touches` already print one line per wave, item or path (`--touches` stays byte-identical for
# lane-readiness), and `--explain` stays the opt-in detail. The plugin's terse-default rule gives the
# other scripts a `--verbose` for their full output; here the default already is the full output.

_PW_TMP=""
_PW_EXPLAIN=0

# _pw_load_append <input> <root> — writes $_PW_TMP/append: the owner's append_files, one path per line, when
# <input> is a run file recording `- wave_mode: off`; empty otherwise (fail-SAFE: no list = today's rule).
_pw_load_append() {
  local ap out
  : > "$_PW_TMP/append"
  is_run_file "$1" 2>/dev/null || return 0
  # the per-PR test is automate-lanes.d/wave-mode.sh _lanes_wave_mode's rule, byte for byte in effect: the FIRST
  # `wave_mode:` line of `## Run Config`, its first word compared whole to `off` (13-plan-waves W-APPEND P pins parity)
  awk '/^## / { c = ($0 ~ /^## Run Config[[:space:]]*$/); next }
       c && /^-[[:space:]]*wave_mode:/ { v = $0; sub(/^-[[:space:]]*wave_mode:[[:space:]]*/, "", v); sub(/[[:space:]].*/, "", v)
         f = (v == "off"); exit } END { exit !f }' "$1" 2>/dev/null || return 0
  ap="$(dirname "$0")/automation-profile.sh"
  [ -r "$ap" ] || return 0
  out="$(bash "$ap" get "$2" append_files --value 2>/dev/null </dev/null)" || return 0
  printf '%s' "$out" | "$JQ" -r 'if type == "array" then .[] | select(type == "string" and length > 0) else empty end' \
    > "$_PW_TMP/append" 2>/dev/null || : > "$_PW_TMP/append"
  if [ -s "$_PW_TMP/append" ]; then
    echo "plan-waves: append_files — this per-PR run lets items share $(paste -sd ',' "$_PW_TMP/append" | sed 's/,/, /g') (the owner's automation profile)" >&2
  fi
}

# _pw_exempt <set> — drop the append files (exact entries) from a set and its .why before the intersection; the
# full set is kept as <set>.all for the counts that judge an item's size.
_pw_exempt() {
  [ -s "$_PW_TMP/append" ] || return 0
  cp "$1" "$1.all"
  env LC_ALL=C awk 'NR == FNR { X[$0] = 1; next } !($0 in X)' "$_PW_TMP/append" "$1.all" > "$1"
  if [ -f "$1.why" ]; then
    env LC_ALL=C awk -F '\t' 'NR == FNR { X[$0] = 1; next } !($1 in X)' "$_PW_TMP/append" "$1.why" > "$1.why.x" && mv -f "$1.why.x" "$1.why"
  fi
}
_pw_fail()  { echo "plan-waves: $*" >&2; exit 1; }
_pw_usage() { echo "plan-waves: ${1:-bad usage}" >&2; echo "usage: automate-helpers.sh plan-waves <runfile|dir|item-list> --max N [--explain | --fill [--running <i1,i2,…>] [--deferred <i1,i2,…>] [--each]] [--root <checkout>]" >&2; echo "       automate-helpers.sh plan-waves <item|dir|runfile|item-list> --lint [--root <checkout>]" >&2; echo "       automate-helpers.sh plan-waves <item> --touches [--root <checkout>]" >&2; exit 1; }

# _pw_abs <path> — "<physical dir>/<basename>"; non-zero when the directory does not exist.
_pw_abs() {
  local d
  d="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || return 1
  printf '%s/%s\n' "$d" "$(basename "$1")"
}

# The section parsers. ONE awk pass per section yields BOTH the planner's verdict (stdout, byte-for-
# byte what the planner has always read) and — only when a diag file is given — its diagnosis
# (the --lint / --explain view): `ok`, `declared` (Touches: the sole `unknown`), `missing`, or one
# `bad<TAB><line N><TAB><reason><TAB><text>` row per offending line in line order. Every verdict
# that is not `known`/`none`/ids and not missing/declared carries at least one `bad` row, so the
# lint verdict and the planner's verdict cannot disagree (there is no second grammar to drift).
# Shared awk helpers: _pw_diag records a row; _pw_flush sorts rows by line and writes them.
# A section ends at the next `# `/`## ` heading OR at the close-out sentinel line that
# automate-trail.d/closeout.sh writes right above its appended `## Status: done` block. When
# `## Touches` (or `## Depends on`) is a file's last section, that sentinel is the first line after
# it; read as a path it made the whole section unknown, so a done item ran alone.
_PW_AWK_DIAG='
  function _pw_diag(ln, r, s) { if (DG == "") return; gsub(/\t/, " ", s); nd++; DL[nd] = ln; DR[nd] = r; DT[nd] = s }
  function _pw_flush(   a, b, t) {
    for (a = 2; a <= nd; a++) for (b = a; b > 1 && DL[b - 1] > DL[b]; b--) {
      t = DL[b]; DL[b] = DL[b - 1]; DL[b - 1] = t; t = DR[b]; DR[b] = DR[b - 1]; DR[b - 1] = t
      t = DT[b]; DT[b] = DT[b - 1]; DT[b - 1] = t }
    for (a = 1; a <= nd; a++) printf "bad\t%d\t%s\t%s\n", DL[a], DR[a], DT[a] > DG
  }'

# _pw_touches <file> [diag file] — prints `unknown`, or `known` then one RAW entry per line.
# The Touches path grammar on its PW_TOUCHES_GRAMMAR line (charset [A-Za-z0-9._/@+-], no leading `/`,
# no `//`, no `.`/`..` segment) is hand-copied, sharing no code, in automate-dismissed.sh (the
# PATH_TOK / BAD_SEG regexes beside touches_of) and propose-from-verify.sh (vt_touches); change all
# three together — test-automate-helpers.sh §X7 feeds one token set through all three and fails on drift.
_pw_touches() {
  PW_DG="${2:-}" env LC_ALL=C awk "$_PW_AWK_DIAG"'
    # _pw_why — the lint reason for a line the grammar below rejects (diagnosis only; the
    # accept/reject decision is the single PW_TOUCHES_GRAMMAR line, never this function).
    function _pw_why(s,   t) {
      if (s ~ /^- /) return "\"- \" bullet"
      if (index(s, "`")) return "backticks"
      if (s ~ /[()]/) return "parenthetical/prose"
      if (index(s, ",")) return "comma list"
      t = s; sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
      if (t != s && t !~ /[ \t]/) return "leading/trailing whitespace"
      if (s ~ /[ \t]/) return "parenthetical/prose"
      if (s ~ /^\//) return "leading /"
      if (s ~ /\/\//) return "//"
      if (s ~ /(^|\/)\.\.?(\/|$)/) return ". or .. segment"
      return "character outside [A-Za-z0-9._/@+-]"
    }
    BEGIN { DG = ENVIRON["PW_DG"]; fence = 0; insec = 0; count = 0; n = 0; bad = 0; unk = 0; nd = 0 }
    /^```/ { fence = !fence; if (insec) { bad = 1; _pw_diag(NR, "fenced block inside the section", $0) }; next }
    !fence && (/^# / || /^## /) { insec = 0; if ($0 == "## Touches") { count++; insec = 1; if (count == 1) hl = NR; else _pw_diag(NR, "duplicated section", $0) }; next }
    !fence && $0 == "<!-- loomwright:requirement-closeout -->" { insec = 0; next }
    !insec { next }
    /^[ \t]*$/ { next }
    $0 == "unknown" { unk = 1; if (!ul) ul = NR; next }
    !/^[A-Za-z0-9._\/@+-]+$/ || /^\// || /\/\// || /(^|\/)\.\.?(\/|$)/ { bad = 1; _pw_diag(NR, _pw_why($0), $0); next }   # PW_TOUCHES_GRAMMAR
    { E[++n] = $0 }
    END {
      if (count == 0) { if (DG != "") print "missing" > DG; print "unknown"; exit }   # PW_MISSING_TOUCHES: a missing section runs alone, never an empty set
      if (count > 1 || bad || unk || n == 0) {
        if (DG != "") {
          if (count == 1 && !bad && n == 0 && unk) print "declared" > DG
          else {
            if (unk && n > 0) _pw_diag(ul, "unknown mixed with paths", "unknown")
            if (count == 1 && !bad && n == 0 && !unk) _pw_diag(hl, "empty section", "## Touches")
            _pw_flush()
          }
        }
        print "unknown"; exit
      }
      if (DG != "") print "ok" > DG
      print "known"; for (i = 1; i <= n; i++) print E[i]
    }' "$1"
}

# _pw_depends <file> [diag file] — prints `missing` (absent or unparseable), `none`, or one id/path per line.
_pw_depends() {
  PW_DG="${2:-}" env LC_ALL=C awk "$_PW_AWK_DIAG"'
    BEGIN { DG = ENVIRON["PW_DG"]; fence = 0; insec = 0; count = 0; n = 0; nn = 0; bad = 0; nd = 0 }
    /^```/ { fence = !fence; if (insec) { bad = 1; _pw_diag(NR, "fenced block inside the section", $0) }; next }
    !fence && (/^# / || /^## /) { insec = 0; if ($0 == "## Depends on") { count++; insec = 1; if (count == 1) hl = NR; else _pw_diag(NR, "duplicated section", $0) }; next }
    !fence && $0 == "<!-- loomwright:requirement-closeout -->" { insec = 0; next }
    !insec { next }
    /^[ \t]*$/ { next }
    $0 == "none" { nn++; if (nn == 1) n1 = NR; if (nn == 2) n2 = NR; next }
    /^[0-9][0-9]?[0-9]?$/ { D[++n] = $0; next }
    /^[A-Za-z0-9._\/@+-]+\.md$/ && !/^\// && !/\/\// { D[++n] = $0; next }
    { bad = 1; _pw_diag(NR, "not an id or *.md path", $0) }
    END {
      if (count != 1 || bad || (nn && (n || nn > 1)) || (!nn && !n)) {
        if (DG != "") {
          if (count == 0) print "missing" > DG
          else {
            if (count == 1 && !bad && !nn && !n) _pw_diag(hl, "empty section", "## Depends on")
            if (nn > 1) _pw_diag(n2, "none repeated", "none")
            if (nn && n) _pw_diag(n1, "none mixed with ids", "none")
            _pw_flush()
          }
        }
        print "missing"; exit
      }
      if (DG != "") print "ok" > DG
      if (nn) { print "none"; exit }
      for (i = 1; i <= n; i++) print D[i]
    }' "$1"
}

# _pw_verdict <diag file> — the lint verdict text for one section; exit 0 when it is
# `ok` / `ok (declared unknown)`, 1 when the section is missing or unparsable.
_pw_verdict() {
  local first
  first="$(head -n1 "$1" 2>/dev/null)"
  case "$first" in
    ok) echo ok; return 0 ;;
    declared) echo "ok (declared unknown)"; return 0 ;;
    missing) echo "missing section"; return 1 ;;
  esac
  env LC_ALL=C awk -F '\t' 'NR == 1 { printf "line %s: \"%s\" — %s", $2, $4, $3 }
    END { if (NR > 1) printf " (+%d more)", NR - 1; printf "\n" }' "$1"
  return 1
}

# _pw_touches_why <diag file> — the parenthesised reason in `runs alone: Touches unknown (<why>)`.
_pw_touches_why() {
  case "$(head -n1 "$1" 2>/dev/null)" in
    missing) echo missing ;;
    declared) echo "declared unknown" ;;
    *) env LC_ALL=C awk -F '\t' 'NR == 1 { printf "unparsable line %s: \"%s\"\n", $2, $4; exit }' "$1" ;;
  esac
}

# _pw_resolve_dep <dependent abs path> <id> — prints the dependency's physical absolute path;
# non-zero unless it names exactly one existing regular *.md file.
_pw_resolve_dep() {
  local dir id="$2" f b p hit="" n=0
  dir="$(dirname "$1")"
  case "$id" in
    *.md) f="$dir/$id"; [ -f "$f" ] || return 1; _pw_abs "$f"; return $? ;;
  esac
  for f in "$dir"/*.md; do
    [ -f "$f" ] || continue
    b="$(basename "$f")"; p="${b%%-*}"
    [ "$p" != "$b" ] || continue
    case "$p" in ""|*[!0-9]*) continue ;; esac
    [ "${#p}" -le 9 ] || continue
    [ "$((10#$p))" -eq "$((10#$id))" ] || continue
    n=$((n+1)); hit="$f"
  done
  [ "$n" -eq 1 ] || return 1
  _pw_abs "$hit"
}

# _pw_abandoned <file> — true when ANY `## Status:` line carries the ABANDONED close-out stamp.
_pw_abandoned() {
  awk 'index($0, "## Status:") == 1 && index($0, "done_with_escalation — ABANDONED") { f = 1 } END { exit f ? 0 : 1 }' "$1" 2>/dev/null
}

# _pw_elsewhere <display> — `<done|building>\t<reason>` when another run finished or is building the item (2b).
_pw_elsewhere() { PW_K="$1" awk -F '\t' '$1 == ENVIRON["PW_K"] { print $2 "\t" $3; exit }' "$_PW_TMP/elsewhere"; }

# _pw_dep_state <abs path> — `done` | `never <skipped|abandoned>` | `notready <parked|proposed>` | `pending`.
_pw_dep_state() {
  local f="$1" row
  row="$(PW_K="$f" awk -F '\t' '$2 == ENVIRON["PW_K"] { print $1; exit }' "$_PW_TMP/checked")"
  if _pw_abandoned "$f"; then echo "never abandoned"; return 0; fi
  # The owner's Queue row mark outranks the (gitignored) file stamp: Phase 4.5 writes
  # done / done_with_escalation BEFORE any merge, so a `# skipped:` / `# abandoned:` row over a
  # done stamp still never landed.
  case "$row" in skipped|abandoned) echo "never $row"; return 0 ;; esac
  if [ "$row" = done ] || is_done "$f"; then echo done; return 0; fi
  if is_not_ready "$f"; then
    if grep -qE '^## Status:[[:space:]]*parked\b' "$f"; then echo "notready parked"; else echo "notready proposed"; fi
    return 0
  fi
  echo pending
}

# _pw_load_companions <root> — writes $_PW_TMP/rules: `<when>\t<0|1 new>\t<add path>` per add path.
_pw_load_companions() {
  local cf="$1/.agent/companions.json"
  : > "$_PW_TMP/rules"
  if [ ! -e "$cf" ]; then
    echo "plan-waves: no $cf — no companion expansion" >&2
    return 0
  fi
  command -v "$JQ" >/dev/null 2>&1 || _pw_fail "companions_malformed jq not found (needed to read $cf)"
  # `-s` slurps every JSON document into one array and the shape check demands EXACTLY one:
  # `jq -e` alone exits on the LAST document only, so a malformed first document followed by a
  # valid one would pass and have its rules loaded.
  "$JQ" -se '
    length == 1 and (.[0] |
    type == "object" and ((keys - ["companions", "schema_version"]) | length) == 0
    and .schema_version == 1 and (.companions | type) == "array"
    and all(.companions[];
      type == "object" and ((keys - ["add", "new", "when"]) | length) == 0
      and (.when | type) == "string" and (.when | test("^[A-Za-z0-9._/@+*?\\[\\]!-]+$"))
      and (.when | test("^/|//|(^|/)\\.\\.?(/|$)") | not)
      and (.add | type) == "array" and (.add | length) > 0
      and all(.add[]; type == "string" and test("^[A-Za-z0-9._/@+-]+$")
        and (test("^/|//|(^|/)\\.\\.?(/|$)") | not))
      and ((has("new") | not) or .new == true)))' "$cf" >/dev/null 2>&1 \
    || _pw_fail "companions_malformed $cf is not {\"schema_version\":1,\"companions\":[{\"when\":<glob>,[\"new\":true,]\"add\":[<path>,…]},…]}"
  "$JQ" -sr '.[0].companions[] | . as $r | .add[] | [$r.when, (if $r.new then "1" else "0" end), .] | @tsv' "$cf" > "$_PW_TMP/rules" 2>/dev/null \
    || _pw_fail "companions_malformed $cf could not be read"
}

# _pw_expand <raw entries file> <root> <out> — normalized (trailing `/` stripped), sorted, unique
# Touches set plus ONE pass of companion additions.
# Under --explain it also writes <out>.why: `<entry>\t<declared | companion: <when>>` per entry of
# <out> (declared wins when an entry is both), so a conflict can name the rule that added it.
_pw_expand() {
  local e d w nw a pfx tab
  tab="$(printf '\t')"
  : > "$3.raw"; : > "$3.prov"
  while IFS= read -r e; do
    d="${e%/}"
    printf '%s\n' "$d" >> "$3.raw"
    if [ "$_PW_EXPLAIN" = 1 ]; then printf '%s\tdeclared\n' "$d" >> "$3.prov"; fi
    while IFS="$tab" read -r w nw a; do
      if [ "$d" != "$e" ]; then
        pfx="${w%%[*?[]*}"
        case "$pfx" in
          "$d/"*) ;;
          *) case "$d/" in "$pfx"*) ;; *) continue ;; esac ;;
        esac
      else
        # shellcheck disable=SC2254 # unquoted on purpose: `when` is a glob
        case "$e" in $w) ;; *) continue ;; esac
        if [ "$nw" = 1 ] && [ -e "$2/$e" ]; then continue; fi
      fi
      printf '%s\n' "${a%/}" >> "$3.raw"
      if [ "$_PW_EXPLAIN" = 1 ]; then printf '%s\tcompanion: %s\n' "${a%/}" "$w" >> "$3.prov"; fi
    done < "$_PW_TMP/rules"
  done < "$1"
  env LC_ALL=C sort -u "$3.raw" > "$3"
  if [ "$_PW_EXPLAIN" = 1 ]; then
    env LC_ALL=C awk -F '\t' '!($1 in P) || $2 == "declared" { P[$1] = $2 } END { for (p in P) print p "\t" P[p] }' "$3.prov" \
      | env LC_ALL=C sort > "$3.why"
  fi
}

# _pw_conflicts <A.why> <B.why> — one `<path>\t<provenance>` per intersecting pair (the contained,
# i.e. longer, path; `companion: <when>` when either side's entry came from a companion rule, A's first).
_pw_conflicts() {
  env LC_ALL=C awk -F '\t' 'NR == FNR { A[++na] = $1; PA[na] = $2; next }
    { for (i = 1; i <= na; i++) { a = A[i]; b = $1
        if (a == b || index(a, b "/") == 1 || index(b, a "/") == 1) {
          p = (length(b) > length(a)) ? b : a
          v = (PA[i] != "declared") ? PA[i] : $2
          print p "\t" v } } }' "$1" "$2" | env LC_ALL=C sort -u
}

# _pw_intersect <setA> <setB> — true when an entry of A equals, contains or is contained by one of B.
_pw_intersect() {
  [ -s "$1" ] && [ -s "$2" ] || return 1
  awk 'NR == FNR { A[++na] = $0; next }
       { for (i = 1; i <= na; i++) { a = A[i]; b = $0
           if (a == b || index(a, b "/") == 1 || index(b, a "/") == 1) { hit = 1; exit } } }
       END { exit hit ? 0 : 1 }' "$1" "$2"
}

# _pw_fill_conflict <A.why> <B.why> — the ONE conflict a fill reports between two items, as
# `<path>\t<provenance>\t<n paths>\t<n declared>\t<dir entry | ->`, nothing when they do not intersect (the
# _pw_conflicts / _pw_intersect rule). A path both sides DECLARE is named first (no companion rule can be
# narrowed to free it); <dir entry> is the declared entry that holds the other side's path as a directory
# prefix (`changelog.d` holding `changelog.d/x.md`) — the usual over-claim — else `-`.
_pw_fill_conflict() {
  env LC_ALL=C awk -F '\t' 'NR == FNR { A[++na] = $1; PA[na] = $2; next }
    { for (i = 1; i <= na; i++) { a = A[i]; b = $1
        if (a == b || index(a, b "/") == 1 || index(b, a "/") == 1) {
          p = (length(b) > length(a)) ? b : a
          if (p in seen) continue
          seen[p] = 1; np++
          dec = (PA[i] == "declared" && $2 == "declared")
          v = (PA[i] != "declared") ? PA[i] : $2
          d = "-"; if (a != b) d = (length(a) < length(b)) ? a : b
          if (dec) { nd++; if (fd == "") { fd = p; fdir = d } }
          else if (fc == "") { fc = p; fv = v; fcdir = d } } } }
    END { if (!np) exit
      if (fd != "") printf "%s\tdeclared\t%d\t%d\t%s\n", fd, np, nd, fdir
      else printf "%s\t%s\t%d\t%d\t%s\n", fc, fv, np, nd, (fcdir == "" ? "-" : fcdir) }' "$1" "$2"
}

# _pw_fill <running comma list> — the --fill step, run inside plan_waves after step 6 (it reads plan_waves'
# own arrays and files: n, DISP, ABS, TS, DEPJ, BLK, the s.<i> / s.<i>.why sets, max, root). ONE fill, not a
# wave plan: the running items hold their slots; every other item, in input order, either starts (`start`)
# or gets the FIRST reason it cannot (`wait`), against the running items plus the ones started before it —
# the wave loop's own rules (deps, --max, unknown Touches alone, no intersection) read for one set. With
# nothing running this is exactly wave 1 of the plan (same order, same rules).
_pw_fill() {
  local list="$1" each="${2:-0}" dlist="${3:-}" e a i j m occ=0 cnt alone_m="" hit cf rl=() dl=() tab
  local DEF=()
  tab="$(printf '\t')"
  : > "$_PW_TMP/fout"; : > "$_PW_TMP/fset"; : > "$_PW_TMP/fmem"
  i=0; while [ "$i" -lt "$n" ]; do RUN[i]=0; DEF[i]=0; i=$((i+1)); done
  # --deferred: items a scope re-gate deferred while the overlap that deferred them still holds (lane-fill reads
  # the hold, _lanes_defer_holds). Each waits (`deferred`), holds no slot and adds nothing to the held set, so no
  # later item's reason names it as starting in this fill.
  if [ -n "$dlist" ]; then IFS=',' read -r -a dl <<<"$dlist"; fi
  for e in ${dl[@]+"${dl[@]}"}; do
    e="$(printf '%s' "$e" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    [ -n "$e" ] || continue
    case "$e" in /*) a="$e" ;; *) a="$root/$e" ;; esac
    a="$(_pw_abs "$a" 2>/dev/null)" || continue
    j=0; while [ "$j" -lt "$n" ]; do [ "${ABS[j]}" = "$a" ] && DEF[j]=1; j=$((j+1)); done
  done
  if [ -n "$list" ]; then IFS=',' read -r -a rl <<<"$list"; fi
  for e in ${rl[@]+"${rl[@]}"}; do
    e="$(printf '%s' "$e" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    [ -n "$e" ] || continue
    case "$e" in /*) a="$e" ;; *) a="$root/$e" ;; esac
    a="$(_pw_abs "$a" 2>/dev/null)" || a=""
    hit=""; j=0
    while [ "$j" -lt "$n" ]; do [ -n "$a" ] && [ "${ABS[j]}" = "$a" ] && { hit=$j; break; }; j=$((j+1)); done
    if [ -z "$hit" ]; then
      # a running item outside the plan set (checked off, or not a Queue row): it holds a slot, but has no
      # Touches the planner read, so nothing is checked against it
      occ=$((occ+1)); printf 'run-unplanned %s\n' "$e" >> "$_PW_TMP/fout"; continue
    fi
    [ "${RUN[hit]}" -eq 0 ] || continue
    RUN[hit]=1
  done
  i=0
  while [ "$i" -lt "$n" ]; do
    if [ "${RUN[i]}" -eq 1 ]; then
      occ=$((occ+1)); printf 'run %s\n' "${DISP[i]}" >> "$_PW_TMP/fout"
      if [ "${TS[i]}" = known ]; then
        [ -f "$_PW_TMP/s.$i" ] || { _pw_expand "$_PW_TMP/raw.$i" "$root" "$_PW_TMP/s.$i"; _pw_exempt "$_PW_TMP/s.$i"; }
        cat "$_PW_TMP/s.$i" >> "$_PW_TMP/fset"; printf '%s\n' "$i" >> "$_PW_TMP/fmem"
      elif [ -z "$alone_m" ]; then alone_m=$i
      fi
    fi
    i=$((i+1))
  done
  cnt=$occ
  i=0
  while [ "$i" -lt "$n" ]; do
    if [ "${RUN[i]}" -eq 1 ]; then i=$((i+1)); continue; fi
    if [ "${DEF[i]}" -eq 1 ]; then printf 'wait %s\tdeferred\n' "${DISP[i]}" >> "$_PW_TMP/fout"; i=$((i+1)); continue; fi
    if [ -n "${BLK[i]}" ]; then printf 'wait %s\tblocked\t%s\n' "${DISP[i]}" "${BLK[i]}" >> "$_PW_TMP/fout"; i=$((i+1)); continue; fi
    j=""; for m in ${DEPJ[i]}; do j=$m; break; done
    if [ -n "$j" ]; then
      if [ "$(head -n1 "$_PW_TMP/d.$i")" = missing ]; then printf 'wait %s\tdepends_missing\t%s\n' "${DISP[i]}" "${DISP[j]}" >> "$_PW_TMP/fout"
      else printf 'wait %s\tdepends\t%s\n' "${DISP[i]}" "${DISP[j]}" >> "$_PW_TMP/fout"; fi
    # the wave loop's priority: a set that holds an unknown-Touches item runs it alone before --max is read
    elif [ -n "$alone_m" ]; then printf 'wait %s\talone_other\t%s\n' "${DISP[i]}" "${DISP[alone_m]}" >> "$_PW_TMP/fout"
    elif [ "$each" = 0 ] && [ "$cnt" -ge "$max" ]; then printf 'wait %s\tfull\t%s\n' "${DISP[i]}" "$max" >> "$_PW_TMP/fout"
    elif [ "${TS[i]}" != known ]; then
      if [ "$cnt" -eq 0 ]; then [ "$each" = 1 ] || { alone_m=$i; cnt=1; }; printf 'start %s\n' "${DISP[i]}" >> "$_PW_TMP/fout"
      else printf 'wait %s\talone\t%s\n' "${DISP[i]}" "$(_pw_touches_why "$_PW_TMP/tdiag.$i")" >> "$_PW_TMP/fout"; fi
    elif [ "$cnt" -gt 0 ] && _pw_intersect "$_PW_TMP/s.$i" "$_PW_TMP/fset"; then
      cf=""
      while IFS= read -r m; do
        cf="$(_pw_fill_conflict "$_PW_TMP/s.$i.why" "$_PW_TMP/s.$m.why")"
        [ -z "$cf" ] || { printf 'wait %s\tconflict\t%s\t%s\n' "${DISP[i]}" "${DISP[m]}" "$cf" >> "$_PW_TMP/fout"; break; }
      done < "$_PW_TMP/fmem"
      [ -n "$cf" ] || printf 'wait %s\tconflict\t-\t-\t-\t0\t0\t-\n' "${DISP[i]}" >> "$_PW_TMP/fout"
    else
      printf 'start %s\n' "${DISP[i]}" >> "$_PW_TMP/fout"
      [ "$each" = 1 ] || { cnt=$((cnt+1)); cat "$_PW_TMP/s.$i" >> "$_PW_TMP/fset"; printf '%s\n' "$i" >> "$_PW_TMP/fmem"; }
    fi
    i=$((i+1))
  done
  printf 'fill %s %s\n' "$occ" "$max"
  cat "$_PW_TMP/fout"
}

plan_waves() {
  local input="" max="" root="" mode="plan" line p f a i j k n=0 st id ds placed total cnt alone ready changed left msg
  local waitj alonei members m w tv dv rc ka kd la ld tab rs sz running="" hasrun=0 each=0 deferred="" hasdef=0 e occ fw
  local DISP=() ABS=() TS=() DEPJ=() BLK=() W=() OK=() RUN=()
  tab="$(printf '\t')"
  _PW_EXPLAIN=0   # reset per call: a prior --explain in the same shell must not leak into a default run
  while [ $# -gt 0 ]; do
    case "$1" in
      --max) [ $# -ge 2 ] || _pw_usage "--max requires a value"; max="$2"; shift 2 ;;
      --root)
        case "${2:-}" in ""|-*) _pw_usage "--root requires a checkout path (got '${2:-}')" ;; esac
        root="$2"; shift 2 ;;
      --explain) case "$mode" in lint) _pw_usage "--explain and --lint are separate modes" ;; touches) _pw_usage "--touches is a separate mode" ;; fill) _pw_usage "--fill is a separate mode" ;; esac; mode=explain; shift ;;
      --lint) case "$mode" in explain) _pw_usage "--explain and --lint are separate modes" ;; touches) _pw_usage "--touches is a separate mode" ;; fill) _pw_usage "--fill is a separate mode" ;; esac; mode=lint; shift ;;
      --touches) case "$mode" in explain|lint|fill) _pw_usage "--touches is a separate mode" ;; esac; mode=touches; shift ;;
      --fill) case "$mode" in explain|lint|touches) _pw_usage "--fill is a separate mode" ;; esac; mode=fill; shift ;;
      --running)
        [ $# -ge 2 ] || _pw_usage "--running requires a value (a comma list of items, or \"\" for none)"
        case "$2" in *$'\n'*) _pw_usage "--running holds a newline" ;; esac
        running="$2"; hasrun=1; shift 2 ;;
      --each) each=1; shift ;;
      --deferred)
        [ $# -ge 2 ] || _pw_usage "--deferred requires a value (a comma list of items, or \"\" for none)"
        case "$2" in *$'\n'*) _pw_usage "--deferred holds a newline" ;; esac
        deferred="$2"; hasdef=1; shift 2 ;;
      --verbose) shift ;;   # automate-speed/24: accepted, a no-op — every mode's stdout is already one line per wave / item / path
      -*) _pw_usage "unknown option $1" ;;
      *) [ -z "$input" ] || _pw_usage "more than one input ($input, $1)"; input="$1"; shift ;;
    esac
  done
  [ -n "$input" ] || _pw_usage "missing <runfile|dir|item-list>"
  [ -e "$input" ] || _pw_usage "input not found: $input"
  [ "$hasrun" = 0 ] || [ "$mode" = fill ] || _pw_usage "--running is read only with --fill"
  [ "$each" = 0 ] || [ "$mode" = fill ] || _pw_usage "--each is read only with --fill"
  [ "$hasdef" = 0 ] || [ "$mode" = fill ] || _pw_usage "--deferred is read only with --fill"
  if [ "$mode" = plan ] || [ "$mode" = explain ] || [ "$mode" = fill ]; then
    case "$max" in ""|*[!0-9]*) _pw_usage "--max must be a positive integer (got '$max')" ;; esac
    [ "${#max}" -le 6 ] && [ "$((10#$max))" -ge 1 ] || _pw_usage "--max must be a positive integer (got '$max')"
    max=$((10#$max))
  fi
  # --fill reads the same provenance --explain records (which rule added a conflicting path)
  [ "$mode" != explain ] && [ "$mode" != fill ] || _PW_EXPLAIN=1
  if [ -z "$root" ]; then
    root="$(git rev-parse --show-toplevel 2>/dev/null)" || root=""
    [ -n "$root" ] || root="$PWD"
  fi
  root="$(cd "$root" 2>/dev/null && pwd -P)" || _pw_usage "--root is not a directory"

  _PW_TMP="$(mktemp -d)" || _pw_fail "mktemp -d failed"
  trap 'rm -rf "$_PW_TMP"' EXIT
  : > "$_PW_TMP/checked"; : > "$_PW_TMP/plan"

  # 0. --touches: ONE item, no plan set, no dependency resolution, no waves.
  if [ "$mode" = touches ]; then
    case "$input" in *.md) [ -f "$input" ] || _pw_fail "item not found: $input" ;; *) _pw_usage "--touches reads ONE *.md item (got $input)" ;; esac
    _pw_touches "$input" "$_PW_TMP/tdiag" > "$_PW_TMP/t"
    if [ "$(head -n1 "$_PW_TMP/t")" != known ]; then echo "unknown $(_pw_touches_why "$_PW_TMP/tdiag")"; return 0; fi
    _pw_load_companions "$root"
    sed '1d' "$_PW_TMP/t" > "$_PW_TMP/raw"
    _pw_expand "$_PW_TMP/raw" "$root" "$_PW_TMP/set"
    echo known; cat "$_PW_TMP/set"
    return 0
  fi

  # 1. The plan set, as `<display>\t<path to open>` lines.
  if [ -d "$input" ]; then
    resolve_folder "${input%/}" | while IFS= read -r line; do printf '%s\t%s\n' "$line" "$line"; done > "$_PW_TMP/plan"
  elif is_run_file "$input"; then
    env LC_ALL=C awk '
      /^## Queue[ \t]*$/ { q = 1; next }
      /^## / { q = 0 }
      !q { next }
      /^- \[ \] / { p = substr($0, 7); sub(/[ \t]+#.*$/, "", p); sub(/[ \t]+$/, "", p); print "U\t" p; next }
      /^- \[x\] / { p = substr($0, 7); m = "done"
        if (index(p, "# skipped:")) m = (p ~ /# skipped: (done in [A-Za-z0-9._-]+|stamped done)(, PR [0-9]+)?$/) ? "done" : "skipped"; else if (index(p, "# abandoned:")) m = "abandoned"
        sub(/[ \t]+#.*$/, "", p); sub(/[ \t]+$/, "", p); print "X\t" m "\t" p }
    ' "$input" > "$_PW_TMP/queue"
    while IFS="$(printf '\t')" read -r st a p; do
      if [ "$st" = U ]; then
        case "$a" in /*) f="$a" ;; *) f="$root/$a" ;; esac
        printf '%s\t%s\n' "$a" "$f" >> "$_PW_TMP/plan"
      else
        case "$p" in /*) f="$p" ;; *) f="$root/$p" ;; esac
        f="$(_pw_abs "$f")" || continue
        printf '%s\t%s\n' "$a" "$f" >> "$_PW_TMP/checked"
      fi
    done < "$_PW_TMP/queue"
  elif [ "$mode" = lint ] && [ -f "$input" ] && case "$input" in *.md) true ;; *) false ;; esac; then
    # --lint only: a `*.md` that is not a run file is ONE item (the planner reads any non-run file
    # as an item list, unchanged).
    printf '%s\t%s\n' "$input" "$input" > "$_PW_TMP/plan"
  elif [ -f "$input" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line="$(printf '%s' "$line" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
      case "$line" in ""|"#"*) continue ;; esac
      case "$line" in /*) f="$line" ;; *) f="$root/$line" ;; esac
      printf '%s\t%s\n' "$line" "$f" >> "$_PW_TMP/plan"
    done < "$input"
  else
    _pw_usage "input is neither a run file, a directory nor an item list: $input"
  fi

  # 1b. --lint: per item, the SAME parsers with a diag file; no dependency resolution, no waves.
  if [ "$mode" = lint ]; then
    rc=0; ka=0; kd=0; la=""; ld=""
    : > "$_PW_TMP/out"
    while IFS="$tab" read -r p f; do
      [ -f "$f" ] || _pw_fail "item not found: $p"
      _pw_touches "$f" "$_PW_TMP/tdiag.$n" > "$_PW_TMP/t.$n"
      _pw_depends "$f" "$_PW_TMP/ddiag.$n" > /dev/null
      tv="$(_pw_verdict "$_PW_TMP/tdiag.$n")" || rc=1
      dv="$(_pw_verdict "$_PW_TMP/ddiag.$n")" || rc=1
      if [ "$(head -n1 "$_PW_TMP/t.$n")" != known ]; then ka=$((ka+1)); la="${la:+$la }$p"; fi
      if [ "$(head -n1 "$_PW_TMP/ddiag.$n")" != ok ]; then kd=$((kd+1)); ld="${ld:+$ld }$p"; fi
      printf '%s: Touches %s; Depends on %s\n' "$p" "$tv" "$dv" >> "$_PW_TMP/out"
      n=$((n+1))
    done < "$_PW_TMP/plan"
    printf '%s of %s items will run alone: %s\n' "$ka" "$n" "${la:-none}" >> "$_PW_TMP/out"
    printf '%s of %s items depend on every earlier item: %s\n' "$kd" "$n" "${ld:-none}" >> "$_PW_TMP/out"
    cat "$_PW_TMP/out"
    return "$rc"
  fi

  # 2. Per item: physical path, Touches, Depends.
  while IFS="$(printf '\t')" read -r p f; do
    [ -f "$f" ] || _pw_fail "item not found: $p"
    DISP[n]="$p"; ABS[n]="$(_pw_abs "$f")"
    if [ "$_PW_EXPLAIN" = 1 ]; then _pw_touches "$f" "$_PW_TMP/tdiag.$n" > "$_PW_TMP/t.$n"; else _pw_touches "$f" > "$_PW_TMP/t.$n"; fi
    TS[n]="$(head -n1 "$_PW_TMP/t.$n")"
    sed '1d' "$_PW_TMP/t.$n" > "$_PW_TMP/raw.$n"
    _pw_depends "$f" > "$_PW_TMP/d.$n"
    n=$((n+1))
  done < "$_PW_TMP/plan"

  # 2b. A run file in its own checkout: the items another run of this checkout finished or is building
  #     (elsewhere.sh), as `<display>\t<done|building>\t<reason>`. A copy elsewhere (a dry fill) has no identity to
  #     compare, so nothing is read. Items `waits` holds are left to the dependency rule below.
  : > "$_PW_TMP/elsewhere"
  if is_run_file "$input" && [ "$(_ew_run_root "$input")" = "$root" ]; then
    mkdir "$_PW_TMP/ew"; cut -f1 "$_PW_TMP/plan" > "$_PW_TMP/ew/items"   # mkdir-ok: inside this call's own mktemp dir
    [ ! -s "$_PW_TMP/ew/items" ] || _ew_judge "$root" "$(_pw_abs "$input")" "$_PW_TMP/ew/items" "$_PW_TMP/ew" \
      | awk -F'\t' -v OFS='\t' '$1 == "done" || $1 == "building" { print $2, $1, $5 }' > "$_PW_TMP/elsewhere"
  fi

  # 3. Dependencies: in-set edges (DEPJ, " j " list; ids in e.<i>) and out-of-set states (x.<i>).
  i=0
  while [ "$i" -lt "$n" ]; do
    DEPJ[i]=" "; : > "$_PW_TMP/e.$i"; : > "$_PW_TMP/x.$i"
    ds="$(head -n1 "$_PW_TMP/d.$i")"
    if [ "$ds" = missing ]; then
      j=0
      while [ "$j" -lt "$i" ]; do
        DEPJ[i]="${DEPJ[i]}$j "; printf '%s\t%s\n' "$j" "${DISP[j]}" >> "$_PW_TMP/e.$i"; j=$((j+1))
      done
    elif [ "$ds" != none ]; then
      while IFS= read -r id; do
        a="$(_pw_resolve_dep "${ABS[i]}" "$id")" || _pw_fail "unknown dependency $id in ${DISP[i]}"
        j=0; k=-1
        while [ "$j" -lt "$n" ]; do [ "${ABS[j]}" = "$a" ] && { k=$j; break; }; j=$((j+1)); done
        if [ "$k" -ge 0 ] && [ "$(_pw_elsewhere "${DISP[k]}" | cut -f1)" = done ]; then
          printf 'done\t%s\n' "$id" >> "$_PW_TMP/x.$i"
        elif [ "$k" -ge 0 ]; then
          DEPJ[i]="${DEPJ[i]}$k "; printf '%s\t%s\n' "$k" "$id" >> "$_PW_TMP/e.$i"
        else
          printf '%s\t%s\n' "$(_pw_dep_state "$a")" "$id" >> "$_PW_TMP/x.$i"
        fi
      done < "$_PW_TMP/d.$i"
    fi
    i=$((i+1))
  done

  # 4. Cycles (Kahn): an item resolves once every in-set dependency has; what is left is pruned of
  #    items nothing left depends on, so only the items on (or between) cycles are named.
  i=0; while [ "$i" -lt "$n" ]; do OK[i]=0; i=$((i+1)); done
  : > "$_PW_TMP/order"
  changed=1
  while [ "$changed" -eq 1 ]; do
    changed=0; i=0
    while [ "$i" -lt "$n" ]; do
      if [ "${OK[i]}" -eq 0 ]; then
        ready=1
        for j in ${DEPJ[i]}; do [ "${OK[j]}" -eq 1 ] || ready=0; done
        if [ "$ready" -eq 1 ]; then OK[i]=1; changed=1; echo "$i" >> "$_PW_TMP/order"; fi
      fi
      i=$((i+1))
    done
  done
  left=0; i=0; while [ "$i" -lt "$n" ]; do [ "${OK[i]}" -eq 1 ] || left=$((left+1)); i=$((i+1)); done
  if [ "$left" -gt 0 ]; then
    changed=1
    while [ "$changed" -eq 1 ]; do
      changed=0; i=0
      while [ "$i" -lt "$n" ]; do
        if [ "${OK[i]}" -eq 0 ]; then
          ready=0; j=0
          while [ "$j" -lt "$n" ]; do
            if [ "${OK[j]}" -eq 0 ]; then case "${DEPJ[j]}" in *" $i "*) ready=1 ;; esac; fi
            j=$((j+1))
          done
          [ "$ready" -eq 1 ] || { OK[i]=2; changed=1; }
        fi
        i=$((i+1))
      done
    done
    msg=""; i=0
    while [ "$i" -lt "$n" ]; do [ "${OK[i]}" -eq 0 ] && msg="$msg ${DISP[i]}"; i=$((i+1)); done
    _pw_fail "dependency cycle:$msg"
  fi

  # 5. Blocked (dependency order): an out-of-set dependency not merged-done, or a blocked in-set one.
  #    An item another run finished or is building (2b) is blocked with that reason, first.
  i=0; while [ "$i" -lt "$n" ]; do BLK[i]="$(_pw_elsewhere "${DISP[i]}" | cut -f2)"; W[i]=0; i=$((i+1)); done
  while IFS= read -r i; do
    while IFS="$(printf '\t')" read -r st id; do
      [ -z "${BLK[i]}" ] || break
      case "$st" in
        done) ;;
        "never "*) BLK[i]="waits on $id (${st#never } — never landed)" ;;
        "notready "*) BLK[i]="depends on ${st#notready } $id" ;;
        *) BLK[i]="waits on $id" ;;
      esac
    done < "$_PW_TMP/x.$i"
    while IFS="$(printf '\t')" read -r j id; do
      [ -z "${BLK[i]}" ] || break
      [ -z "${BLK[j]}" ] || BLK[i]="waits on $id"
    done < "$_PW_TMP/e.$i"
  done < "$_PW_TMP/order"

  # 6. Companion-expanded Touches sets for every placeable known-Touches item (a per-PR run's append files left
  #    out of the intersection: _pw_load_append / _pw_exempt).
  _pw_load_companions "$root"
  _pw_load_append "$input" "$root"
  total=0; i=0
  while [ "$i" -lt "$n" ]; do
    if [ -z "${BLK[i]}" ]; then
      total=$((total+1))
      [ "${TS[i]}" = known ] && { _pw_expand "$_PW_TMP/raw.$i" "$root" "$_PW_TMP/s.$i"; _pw_exempt "$_PW_TMP/s.$i"; }
    fi
    i=$((i+1))
  done

  # 6b. --fill: ONE fill against the items already running (see the header's --fill paragraph).
  if [ "$mode" = fill ]; then
    _pw_fill "$running" "$each" "$deferred"
    return 0
  fi

  # 7. Waves: greedy, input order, deps in earlier waves, <= max items, no intersection, unknown alone.
  #    Under --explain the scan does not stop at a full / alone wave (nothing more can be placed in
  #    it either way) so every unplaced item gets its reason recorded where the decision is made.
  : > "$_PW_TMP/out"
  placed=0; k=0
  while [ "$placed" -lt "$total" ]; do
    k=$((k+1)); cnt=0; alone=0; alonei=""; members=""; line=""; : > "$_PW_TMP/wave"
    i=0
    while [ "$i" -lt "$n" ]; do
      if [ -z "${BLK[i]}" ] && [ "${W[i]}" -eq 0 ]; then
        ready=1; waitj=""
        for j in ${DEPJ[i]}; do { [ "${W[j]}" -ge 1 ] && [ "${W[j]}" -lt "$k" ]; } || { ready=0; waitj="$waitj $j"; }; done
        if [ "$ready" -eq 1 ]; then
          if [ "$alone" -ne 0 ] || [ "$cnt" -ge "$max" ]; then
            [ "$_PW_EXPLAIN" = 1 ] || break
            if [ "$alone" -ne 0 ]; then
              printf 'wave %s runs %s alone (Touches unknown)\n' "$k" "${DISP[alonei]}" >> "$_PW_TMP/why.$i"
            else
              printf 'wave %s full (--max %s)\n' "$k" "$max" >> "$_PW_TMP/why.$i"
              # a full wave can hide a co-existing Touches conflict with one of its members: name it too
              if [ "${TS[i]}" = known ]; then
                for m in $members; do
                  _pw_conflicts "$_PW_TMP/s.$i.why" "$_PW_TMP/s.$m.why" | while IFS="$tab" read -r p a; do
                    printf 'conflicts with %s on %s (%s)\n' "${DISP[m]}" "$p" "$a"
                  done >> "$_PW_TMP/why.$i"
                done
              fi
            fi
          elif [ "${TS[i]}" != known ]; then
            if [ "$cnt" -eq 0 ]; then
              W[i]=$k; alone=1; alonei=$i; cnt=1; line="${DISP[i]}"
            elif [ "$_PW_EXPLAIN" = 1 ]; then
              printf 'runs alone: Touches unknown (%s)\n' "$(_pw_touches_why "$_PW_TMP/tdiag.$i")" >> "$_PW_TMP/why.$i"
            fi
          elif [ "$cnt" -eq 0 ] || ! _pw_intersect "$_PW_TMP/s.$i" "$_PW_TMP/wave"; then
            W[i]=$k; cnt=$((cnt+1)); line="${line:+$line }${DISP[i]}"; members="$members $i"
            cat "$_PW_TMP/s.$i" >> "$_PW_TMP/wave"
          elif [ "$_PW_EXPLAIN" = 1 ]; then
            for m in $members; do
              _pw_conflicts "$_PW_TMP/s.$i.why" "$_PW_TMP/s.$m.why" | while IFS="$tab" read -r p a; do
                printf 'conflicts with %s on %s (%s)\n' "${DISP[m]}" "$p" "$a"
              done >> "$_PW_TMP/why.$i"
            done
          fi
        elif [ "$_PW_EXPLAIN" = 1 ]; then
          if [ "$(head -n1 "$_PW_TMP/d.$i")" = missing ]; then
            printf 'runs alone: Depends on missing ⇒ depends on every earlier item\n' >> "$_PW_TMP/why.$i"
          else
            for j in $waitj; do printf 'depends on %s\n' "${DISP[j]}" >> "$_PW_TMP/why.$i"; done
          fi
          # an unmet dependency can hide a co-existing unknown Touches: name it too
          if [ "${TS[i]}" != known ]; then
            printf 'runs alone: Touches unknown (%s)\n' "$(_pw_touches_why "$_PW_TMP/tdiag.$i")" >> "$_PW_TMP/why.$i"
          fi
        fi
      fi
      i=$((i+1))
    done
    [ "$cnt" -gt 0 ] || _pw_fail "internal: no placeable item for wave $k"
    placed=$((placed+cnt))
    printf 'wave %s: %s\n' "$k" "$line" >> "$_PW_TMP/out"
  done
  i=0
  while [ "$i" -lt "$n" ]; do
    [ -z "${BLK[i]}" ] || printf 'blocked %s: %s\n' "${DISP[i]}" "${BLK[i]}" >> "$_PW_TMP/out"
    i=$((i+1))
  done
  # 8. --explain: one block per placed item (wave order, then input order) — each distinct reason
  #    once, in the order first recorded, then the small note when the item is small: right-size's
  #    OWN count rule (_rsz_count) on the planner's OWN expanded set s.<i> (never a second
  #    `## Touches` parse) is <= right_size_small (config.sh's reader). A wave-1 item has no reason,
  #    so it gets a block only when it is small; a Touches-unknown item is never small.
  if [ "$_PW_EXPLAIN" = 1 ]; then
    rs="$(right_size_small "$root")"
    w=1
    while [ "$w" -le "$k" ]; do
      i=0
      while [ "$i" -lt "$n" ]; do
        if [ -z "${BLK[i]}" ] && [ "${W[i]}" -eq "$w" ]; then
          : > "$_PW_TMP/note.$i"
          if [ "${TS[i]}" = known ]; then
            sz="$(_rsz_count "$_PW_TMP/s.$i$([ -f "$_PW_TMP/s.$i.all" ] && echo .all)" "$root")"
            if [ "$sz" -le "$rs" ]; then printf 'small (%s files): run right-size %s for merge candidates\n' "$sz" "${DISP[i]}" > "$_PW_TMP/note.$i"; fi   # PW_SMALL_NOTE
          fi
          if [ "$w" -gt 1 ] || [ -s "$_PW_TMP/note.$i" ]; then
            printf 'explain %s (wave %s):\n' "${DISP[i]}" "$w" >> "$_PW_TMP/out"
            if [ -f "$_PW_TMP/why.$i" ]; then
              awk '!seen[$0]++ { print "  " $0 }' "$_PW_TMP/why.$i" >> "$_PW_TMP/out"
            fi
            awk '{ print "  " $0 }' "$_PW_TMP/note.$i" >> "$_PW_TMP/out"
          fi
        fi
        i=$((i+1))
      done
      w=$((w+1))
    done
  fi
  cat "$_PW_TMP/out"
}

