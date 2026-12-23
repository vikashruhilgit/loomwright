# --help usage (the `#:  ` lines): this family's segment of automate-helpers.sh --help, assembled
# by the dispatcher's _ah_usage in _AH_HELP_SEGMENTS order; fixture: fixtures/automate-helpers-help/intake.golden.
#:  resolve-folder   <dir>                              # §2 list *.md not done and not proposed|parked
#:  resolve-backlog  <backlog.md>                       # §2 dependency-ordered items honoring done/✅ markers AND the referenced file's own ## Status: done stamp (is_done); dir-fallback path also skips proposed|parked, per is_not_ready
#:  queue-confirm    [--cant-ask flag|no_ask_tool] <source> <n|--runfile <runfile>> <limit> | --lane-backlog  # §2 "--limit N" gate AUT-QUEUE: `skip — backlog queue <n> ≤ limit <limit>` for a backlog source whose Queue is not longer than --limit (owner decision D1), `skip — lane backlog …` with --lane-backlog (it wins over --cant-ask), `skip — cannot ask (<reason>), limit <limit> caps the run` with --cant-ask <reason> (a run that cannot ask: any source, any count; the flag anywhere among the arguments), else `ask` (folder/prompt, n > limit, a non-integer, an unknown source: fail toward asking); --runfile counts <n> from that run file's `- [ ]` Queue rows (an unreadable one reads as no count: ask); exit 0 (a missing argument, a missing or unknown --cant-ask value, or any positional beside --lane-backlog, 1)
#:  run-started      <runfile> [--source prompt|folder|backlog]  # §2/§3 the run's FIRST ## Progress line, every field but --source read from the run file (no --source: the source read from the ## Source line's shape): `<UTC ts> started run <run_id> from <source> (<n> items in the Queue, limit <L>[, parallel <P>])` — <n> = its `- [ ]` rows; refuses a file with no "# Automate Run:" title (exit 1); a run file that already holds its `started run <run_id>` line prints `run-started: skipped — already recorded` and writes nothing
#:  intake-lookup    "<prompt>"                         # §2 prompt source, before /product-owner: READ-ONLY lookup of the prompt's leftmost ticket key ([A-Z][A-Z0-9]+-[0-9]+, whole token) in the file names (case-insensitive) and first `# ` headings (case-sensitive) of .supervisor/requirements/*.md (never _BACKLOG-*) and .supervisor/jobs/{pending,in-progress,done,failed}/*.md; one `match: <kind> <state> heading|name <path>` line per match (`name` = the file name only), then ONE `intake-lookup: no key|none|reuse <path>|name_only <path>|in_flight <path>|done <path>|ambiguous|unreadable — <why>` verdict line (done is checked before reuse; a live requirement matched by name only is name_only, never reuse) (all but `no key` end ` (ticket <KEY>)`); writes nothing; exit 0 (a missing prompt or a 2nd argument, 1)

# resolve-folder <dir> — every *.md NOT marked "## Status: done" and not
# "## Status: proposed|parked" (sorted).
resolve_folder() {
  local dir="$1" f
  [ -d "$dir" ] || die "folder not found: $dir"
  for f in "$dir"/*.md; do
    [ -e "$f" ] || continue
    is_done "$f" && continue
    is_not_ready "$f" && continue
    echo "$f"
  done | env LC_ALL=C sort
}

# resolve-backlog <backlog.md> — emit items in DOCUMENTED build order, honoring
# done/✅ markers (SKILL §2 "Backlog-doc source"). We parse "- [ ] <path>" /
# "- [x] <path>" checklist lines (the documented order = file order) and emit
# only the not-done ones. Done is read from TWO places, either one excludes:
#   (1) the line — a checked "[x]" box, a "✅", or an inline "# Status: done";
#   (2) the file the line names — its own `## Status: done|done_with_escalation`
#       heading (`is_done`, the predicate resolve-folder and the dir fallback
#       use). This is the evidence-gated truth: `closeout` writes that stamp
#       after reading the PR MERGED, and the engine never ticks the backlog doc
#       (human-owned), so without (2) every merged item is re-queued by the next
#       `--backlog` run. Resolved by `_backlog_item_file`: an unresolvable path is
#       NOT read and the line stays listed (fail toward listing).
# _BACKLOG.md-absent ⇒ fall back to dir scan.
# SCOPE BOUNDARY (deliberate, not an oversight): a checklist line here names a
# path directly, which is a human's explicit inclusion decision for that line.
# So the NOT-READY stamp (`## Status: proposed|parked`, `is_not_ready`) is
# honoured ONLY on the dir-fallback path below (`resolve_backlog_dir`), never
# when a checklist line directly names an existing file. The DONE stamp is
# different — nobody includes merged work on purpose — so (2) applies here.
# _backlog_item_file <payload> <backlog.md> — the file a checklist payload names,
# for the read-only `is_done` check above, or nothing. Tried as written (relative
# to the cwd — the repo root the loop runs from — or absolute), then relative to
# the backlog doc's directory. Same safety rules as the dir fallback, which only
# ever reads `*.md` entries: the candidate must end in `.md` and be a regular
# file (`-f` follows a symlink to a regular file, exactly as the dir fallback's
# glob does). A leading `-` is defused with `./` so `grep` never takes it as an
# option. Anything else — empty, missing, a directory, a non-`*.md` — prints
# nothing, and the caller keeps the line listed.
_backlog_item_file() {
  local p="$1" doc="$2" c
  case "$p" in *.md) ;; *) return 0 ;; esac
  for c in "$p" "$(dirname "$doc")/$p"; do
    case "$c" in /*) ;; *) c="./$c" ;; esac
    if [ -f "$c" ]; then printf '%s\n' "$c"; return 0; fi
    case "$p" in /*) return 0 ;; esac   # absolute: no doc-relative retry
  done
  return 0
}

resolve_backlog() {
  local doc="$1"
  if [ ! -f "$doc" ]; then
    # Fallback: scan the directory the path points into by ## Status: stamp.
    local d; d="$(dirname "$doc")"
    [ -d "$d" ] && resolve_backlog_dir "$d"
    return 0
  fi
  # Preserve documented order; emit not-done checklist items.
  while IFS= read -r line; do
    case "$line" in
      "- [x] "*|"- [X] "*) continue ;;          # checked ⇒ done
      "- [ ] "*)
        # NOTE: '[' and ']' are glob metachars in parameter-expansion patterns,
        # so strip the fixed 6-char "- [ ] " prefix by offset, not by '#- [ ] '.
        local payload="${line:6}"
        case "$payload" in
          *"✅"*) continue ;;                    # explicit done marker
          *"# Status: done"*|*"## Status: done"*) continue ;;
        esac
        # strip any trailing inline comment / marker, keep the item token
        payload="${payload%%  #*}"
        local item_file
        item_file="$(_backlog_item_file "$payload" "$doc")"
        if [ -n "$item_file" ] && is_done "$item_file"; then continue; fi   # (2) file stamp
        echo "$payload"
        ;;
    esac
  done < "$doc"
}

# queue-confirm [--cant-ask <reason>] <source> <n> <limit> | --lane-backlog — SKILL §2 "`--limit N`" is the
# spec (owner decision D1, automate-speed/01): whether the engine asks gate `AUT-QUEUE`
# once the Queue is resolved. Pure logic, READ-ONLY, one line on stdout:
# - skip — backlog queue <n> ≤ limit <limit>   source `backlog` and n ≤ limit: the owner
#                                               wrote and ordered the doc, and --limit
#                                               already caps the run, so asking adds nothing
# - skip — lane backlog written by lane-create from the owner's --parallel command
#                                               --lane-backlog alone (with any positional
#                                               argument it is a usage error, exit 1):
#                                               the parallel-automate/21 B8 lane skip; its
#                                               text is the lane's `skipped AUT-QUEUE:`
#                                               Progress reason, byte for byte; it wins
#                                               over --cant-ask
# - skip — cannot ask (<reason>), limit <limit> caps the run
#                                               --cant-ask <reason> (`flag` for
#                                               --non-interactive-fallback, `no_ask_tool`
#                                               when the coordinator has no ask tool; the
#                                               flag and its value may sit anywhere among
#                                               the arguments): a run that cannot ask skips
#                                               at every source and count (a non-integer
#                                               or an unreadable --runfile included), and
#                                               --limit caps it; <reason> and <limit> are
#                                               printed as given. A missing, repeated or
#                                               unknown --cant-ask value is a usage error
# - ask                                        everything else — `folder` or `prompt` at any
#                                               count, n > limit, a non-integer n or limit
#                                               (only `0` or 1-9 digits without a leading
#                                               zero count, so no overflow and no sign), an
#                                               unknown source: fail toward asking.
# The engine writes the reason after `skip — ` as ONE `skipped AUT-QUEUE: <reason>`
# `## Progress` line. Without --lane-backlog, anything but exactly three positional
# arguments is a usage error (exit 1), as is any positional beside --lane-backlog; otherwise exit 0.
# `--runfile <runfile>` in place of <n> counts the run file's own `- [ ]` Queue rows (`remaining`), so the count is the
# Queue's, never one read off resolve-backlog's output by eye (run automate-2026-12-17-202218: `queue-confirm backlog
# 20 43` for a 21-row Queue); a missing or non-run file prints nothing for <n>, which reads as no count (ask).
# _qc_runfile_count <runfile> — the `- [ ]` row count of a run file, or nothing when it is not one.
_qc_runfile_count() { [ -f "$1" ] && is_run_file "$1" && remaining "$1"; }
# _qc_count <v> — true for `0` or 1-9 digits with no leading zero (a plain count `[ -le ]`
# compares safely: no sign, no whitespace, no overflow).
_qc_count() {
  case "$1" in ''|*[!0-9]*|0?*) return 1 ;; esac
  [ "${#1}" -le 9 ]
}
queue_confirm() {
  local a lane=0 src="" n="" limit="" k=0 rf=0 cv=0 ca=""
  for a in "$@"; do
    if [ "$cv" = 1 ]; then cv=2; ca="$a"; continue; fi
    if [ "$rf" = 1 ]; then rf=2; n="$(_qc_runfile_count "$a" || true)"; continue; fi
    case "$a" in
      --lane-backlog) lane=1 ;;
      --cant-ask) [ "$cv" = 0 ] || die "queue-confirm: usage: queue-confirm [--cant-ask flag|no_ask_tool] <source> <n|--runfile <runfile>> <limit> | --lane-backlog"; cv=1 ;;
      --runfile) [ "$k" -eq 1 ] && [ "$rf" = 0 ] || die "queue-confirm: usage: queue-confirm [--cant-ask flag|no_ask_tool] <source> <n|--runfile <runfile>> <limit> | --lane-backlog"
         rf=1; k=2 ;;
      *) k=$((k + 1))
         # a 4th+ positional is deliberately not stored: the `[ "$k" -eq 3 ]` check below rejects it (exit 1)
         case "$k" in 1) src="$a" ;; 2) n="$a" ;; 3) limit="$a" ;; esac ;;
    esac
  done
  [ "$rf" != 1 ] || die "queue-confirm: usage: queue-confirm [--cant-ask flag|no_ask_tool] <source> <n|--runfile <runfile>> <limit> | --lane-backlog"
  # cv: 0 = no --cant-ask, 1 = --cant-ask with no value after it, 2 = --cant-ask <ca>
  case "$cv:$ca" in
    0:|2:flag|2:no_ask_tool) ;;
    *) die "queue-confirm: --cant-ask takes flag or no_ask_tool; usage: queue-confirm [--cant-ask flag|no_ask_tool] <source> <n|--runfile <runfile>> <limit> | --lane-backlog" ;;
  esac
  if [ "$lane" = 1 ]; then
    [ "$k" -eq 0 ] || die "queue-confirm: usage: queue-confirm [--cant-ask flag|no_ask_tool] <source> <n|--runfile <runfile>> <limit> | --lane-backlog"
    echo "skip — lane backlog written by lane-create from the owner's --parallel command"; return 0
  fi
  [ "$k" -eq 3 ] || die "queue-confirm: usage: queue-confirm [--cant-ask flag|no_ask_tool] <source> <n|--runfile <runfile>> <limit> | --lane-backlog"
  # a run that cannot ask never asks: every source and count skips, --limit caps the run
  if [ "$cv" = 2 ]; then echo "skip — cannot ask ($ca), limit $limit caps the run"; return 0; fi
  [ "$src" = backlog ] || { echo "ask"; return 0; }
  { _qc_count "$n" && _qc_count "$limit"; } || { echo "ask"; return 0; }
  if [ "$n" -le "$limit" ]; then
    echo "skip — backlog queue $n ≤ limit $limit"
  else
    echo "ask"
  fi
}

# run-started <runfile> [--source prompt|folder|backlog] — the run's FIRST `## Progress` line, written by the engine right after the run file exists
# (intake.md "`--limit N`"): `<ts> started run <run_id> from <source> (<n> items in the Queue, limit <L>[, parallel
# <P>])`. Every field is read from the run file, never passed in: <run_id> its file name without `.md`, <source> the --source
# given (the source flag the engine resolved; it wins), else its
# `## Source` line's shape — `- backlog <one *.md path>`, `- folder <one existing dir of the checkout>`, else `prompt`
# (a prompt is free text that may itself begin with either word), <n> its `- [ ]` Queue rows
# (`remaining`, the count resume and PICK read), <L> / <P> its `## Run Config` `limit:` / `- parallel:` values (each left
# out when absent). <ts> is `date -u` — UTC, as every other `Z` stamp (run automate-2026-12-17-202218's hand-written
# line read `2026-12-17T20:22:18Z` for 14:52:18Z: the local-time run id with a `Z`, and "20 items" for 21 Queue rows).
# Appended through progress-append; a non-run file is refused (exit 1, nothing written). Idempotent: a run file that
# already holds a `started run <run_id>` Progress line prints `run-started: skipped — already recorded` (exit 0).
run_started() {
  local f="" id src="" n lim par line t a give=""
  for a in "$@"; do
    if [ "$give" = 1 ]; then give=2; case "$a" in prompt|folder|backlog) src="$a" ;; *) die "run-started: --source must be prompt, folder or backlog (got '$a')" ;; esac; continue; fi
    case "$a" in --source) [ -z "$give" ] || die "run-started: --source given twice"; give=1 ;; *) [ -z "$f" ] || die "run-started: usage: run-started <runfile> [--source prompt|folder|backlog]"; f="$a" ;; esac
  done
  { [ -n "$f" ] && [ "$give" != 1 ]; } || die "run-started: usage: run-started <runfile> [--source prompt|folder|backlog]"
  [ -f "$f" ] || die "run-started: run file not found: $f"
  is_run_file "$f" || die "run-started: refused — $f has no '# Automate Run:' title line (not a run file); left unchanged"
  id="$(basename "$f" .md)"
  # `started run` is a reserved Progress prefix (automate-next-step.sh NS_RESERVED_PREFIXES), so no progress_note forges it
  if _progress_block "$f" | grep -E '^- ([^ ]+ )?started run ' | awk -v id="$id" '$0 ~ (" started run " id "( |$)") { f = 1 } END { exit !f }'; then
    echo "run-started: skipped — already recorded"; return 0
  fi
  # --source (the engine's own record of the source flag) wins. Without it, the source by the line's whole shape, never
  # its first word: a prompt is free text that may begin "folder …". Honest limit: a prompt that IS exactly
  # `folder <existing dir>` or `backlog <x>.md` reads as that source — only --source tells them apart.
  [ -n "$src" ] || { src="$(awk '/^## / { c = ($0 ~ /^## Source[[:space:]]*$/); next } c && /^- / { print; exit }' "$f")"
  local root; root="$(cd "$(dirname "$f")/../.." 2>/dev/null && pwd)"
  case "$src" in
    "- backlog "*) t="${src#- backlog }"; case "$t" in *" "*|*[!A-Za-z0-9._/-]*|'') src=prompt ;; *.md) src=backlog ;; *) src=prompt ;; esac ;;
    "- folder "*) t="${src#- folder }"; case "$t" in *" "*|'') src=prompt ;; *) if [ -n "$root" ] && [ -d "$root/$t" ]; then src=folder; else src=prompt; fi ;; esac ;;
    *) src=prompt ;;
  esac; }
  n="$(remaining "$f")"
  lim="$(awk '/^## / { c = ($0 ~ /^## Run Config[[:space:]]*$/); next }
    c && /^- / && match($0, /(^-|\|)[[:space:]]*limit:[[:space:]]*[0-9]+/) { v = substr($0, RSTART, RLENGTH); sub(/.*limit:[[:space:]]*/, "", v); print v; exit }' "$f")"
  par="$(awk '/^## / { c = ($0 ~ /^## Run Config[[:space:]]*$/); next }
    c && /^-[[:space:]]*parallel:[[:space:]]*[0-9]+/ { v = $0; sub(/^-[[:space:]]*parallel:[[:space:]]*/, "", v); sub(/[^0-9].*/, "", v); print v; exit }' "$f")"
  line="$(date -u +%Y-%m-%dT%H:%M:%SZ) started run $id from $src ($n item$([ "$n" = 1 ] || echo s) in the Queue${lim:+, limit $lim}${par:+, parallel $par})"
  progress_append "$f" "$line" || return $?
  echo "run-started: $line"
}

# resolve_backlog_dir <dir> — fallback ordering by directory order over *.md,
# excluding ## Status: done files and ## Status: proposed|parked files.
resolve_backlog_dir() {
  local dir="$1" f
  for f in "$dir"/*.md; do
    [ -e "$f" ] || continue
    is_done "$f" && continue
    is_not_ready "$f" && continue
    echo "$f"
  done | env LC_ALL=C sort
}

# intake-lookup "<prompt>" — SKILL §2 prompt source: before /product-owner writes a story, does
# existing work already cover the prompt's ticket? READ-ONLY: it writes nothing anywhere.
# - The key is the FIRST (leftmost) `[A-Z][A-Z0-9]+-[0-9]+` token of the prompt, a URL included
#    (`…/browse/ENT-10442`). No key ⇒ `intake-lookup: no key` and nothing else; no fuzzy match.
# - Candidates (paths relative to the cwd, the repo root the engine runs from): the top-level
#    `*.md` of .supervisor/requirements/ (never `_BACKLOG-*`) and of .supervisor/jobs/<state>/ for
#    pending, in-progress, done, failed. An absent directory adds nothing (a fresh repo has no
#    jobs/done/), but only when its parents (.supervisor, .supervisor/jobs) are searchable
#    directories: a parent that cannot be searched makes every child look absent, so it is
#    `unreadable`, never `none` (`_il_dir_check`).
# - A candidate matches when the key is a whole token (not preceded or followed by [A-Za-z0-9], so
#    neither ENT-104 nor ENT-10442X matches ENT-10442) in its file NAME, case-insensitively, or in its first
#    `# ` heading line, case-sensitively. The body is never read for the key.
# - Each match prints `match: <kind> <state> <where> <path>`, sorted by path. A job's state is its
#    folder; a requirement's state is `_il_req_state`'s. <where> is `heading` when the first heading
#    holds the key, else `name` (the file name only). The leftmost key can be a technical token
#    (UTF-8, CVE-2024 from CVE-2024-12345) that a file name holds by chance, so a `name` match is
#    never reused silently (owner ruling 2026-12-15). The path is the LAST field of each internal
#    row, so a tab in a file name stays inside the path; a MATCHING name that holds a newline cannot
#    be printed on one line, so it is `unreadable` (a non-matching one is ignored).
# - Then ONE verdict line, the first rule that holds:
#     unreadable — <why>   a directory (or a parent of one) that exists but is not a listable
#                          directory, or a candidate that is not a readable regular file
#                          (never read as `none`)
#     ambiguous            two or more live jobs (pending / in-progress)
#     in_flight <path>     exactly one live job (live requirements beside it are listed only)
#     ambiguous            two or more live requirements, or one whose state is not
#                          pending / ready / none (an unrecognised stamp fails toward asking)
#     done <path>          the first done requirement or jobs/done brief, in path order —
#                          checked BEFORE reuse, so a done match beside a live requirement asks
#     name_only <path>     exactly one live requirement, matched by its file name only
#     reuse <path>         exactly one live requirement, state pending / ready / none, its
#                          first heading holding the key
#     none                 nothing else (jobs/failed briefs and proposed / parked
#                          requirements are listed as context only)
#    each followed by ` (ticket <KEY>)`. Exit 0 on every verdict; anything but exactly one
#    argument is a usage error (exit 1).
# _il_req_state <file> — `done` (is_done: done_with_escalation and suffixed stamps too), else
# `proposed` / `parked` (is_not_ready), else the leading word of the LAST unfenced `## Status:`
# line (`unknown` when that line has none), else `none` (no stamp at all).
_il_req_state() {
  local f="$1" l w
  if is_done "$f"; then echo done; return 0; fi
  l="$(status_unfenced "$f")" || l="$(cat "$f" 2>/dev/null)" || return 1   # cannot read ≠ no stamp
  if is_not_ready "$f"; then
    w="$(_il_status_word "$l" notready)"
    echo "${w:-proposed}"   # is_not_ready held, so one of its two words applies
    return 0
  fi
  w="$(_il_status_word "$l" any)"
  echo "${w:-none}"
}
# _il_status_word <text> <any|notready> — the leading word of the last `## Status:` line in <text>
# (`unknown` when it has none); with `notready`, of the last line whose word is proposed or parked.
_il_status_word() {
  env LC_ALL=C awk -v mode="$2" '
    /^## Status:/ {
      s = $0; sub(/^## Status:[[:space:]]*/, "", s)
      if (mode == "notready") {
        if (match(s, /^(proposed|parked)([^A-Za-z0-9_]|$)/)) { t = substr(s, 1, RLENGTH); sub(/[^A-Za-z0-9_]$/, "", t); last = t }
      } else last = match(s, /^[A-Za-z0-9_-]+/) ? substr(s, 1, RLENGTH) : "unknown"
    }
    END { if (last != "") print last }' <<<"$1"
}
# _il_dir_check <dir> — `absent` (nothing there: a fresh repo), `ok` (a listable directory), or the
# <why> of an `unreadable` verdict. A path only reads `absent` when nothing is there AND its parent is
# a searchable directory; an unsearchable parent makes every child look absent, so the caller checks
# the parents first (.supervisor, then .supervisor/jobs) and stops at the first that is not `ok`.
_il_dir_check() {
  if [ ! -e "$1" ] && [ ! -L "$1" ]; then echo absent
  elif [ ! -d "$1" ]; then echo "$1 is not a directory"
  elif [ ! -r "$1" ] || [ ! -x "$1" ]; then echo "$1 is not readable"
  else echo ok; fi
}
intake_lookup() {
  [ "$#" -eq 1 ] || die 'intake-lookup: usage: intake-lookup "<prompt>"'
  local key re d p c f base hd kind st wh why="" rows="" tab nl nlj=0 lj="" nlr=0 nlo=0 lr="" lrw="" dn=""
  tab="$(printf '\t')"; nl='
'
  key="$(env LC_ALL=C awk 'match($0, /[A-Z][A-Z0-9]+-[0-9]+/) { print substr($0, RSTART, RLENGTH); exit }' <<<"${1-}")"
  if [ -z "$key" ]; then echo "intake-lookup: no key"; return 0; fi
  re="(^|[^A-Za-z0-9])${key}($|[^A-Za-z0-9])"
  for d in .supervisor/requirements .supervisor/jobs/pending .supervisor/jobs/in-progress .supervisor/jobs/done .supervisor/jobs/failed; do
    c=ok
    for p in .supervisor .supervisor/jobs "$d"; do
      case "$d" in
        "$p"/*|"$p") ;;
        *) continue ;;   # .supervisor/jobs is no parent of .supervisor/requirements
      esac
      c="$(_il_dir_check "$p")"
      [ "$c" = ok ] || break
    done
    if [ "$c" = absent ]; then continue; fi
    if [ "$c" != ok ]; then [ -n "$why" ] || why="$c"; continue; fi
    for f in "$d"/*.md; do
      base="${f##*/}"
      if [ "$d" = .supervisor/requirements ]; then
        case "$base" in
          _BACKLOG-*) continue ;;
        esac
      fi
      if [ ! -f "$f" ]; then
        # nothing there (the unmatched glob itself) or a directory: not a candidate. Anything else
        # (a dangling symlink, a fifo, an entry stat cannot reach) cannot be looked at: unreadable.
        if { [ ! -e "$f" ] && [ ! -L "$f" ]; } || [ -d "$f" ]; then continue; fi
        [ -n "$why" ] || why="$f is not a regular file"; continue
      fi
      if [ ! -r "$f" ]; then [ -n "$why" ] || why="$f is not readable"; continue; fi
      hd="$(env LC_ALL=C awk '/^# / { print; exit }' "$f" 2>/dev/null)" \
        || { [ -n "$why" ] || why="$f is not readable"; continue; }
      if [ -n "$hd" ] && env LC_ALL=C grep -qE -- "$re" <<<"$hd"; then wh=heading
      elif env LC_ALL=C grep -qiE -- "$re" <<<"$base"; then wh=name
      else continue; fi
      case "$f" in
        *"$nl"*) [ -n "$why" ] || why="a matching file name in $d holds a newline"; continue ;;
      esac
      if [ "$d" = .supervisor/requirements ]; then
        kind=requirement
        st="$(_il_req_state "$f")" || { [ -n "$why" ] || why="$f is not readable"; continue; }
      else kind=job; st="${d##*/}"; fi
      # the path LAST: `read` gives its last name the rest of the line, tabs in a file name included
      rows="$rows$kind$tab$st$tab$wh$tab$f
"
    done
  done
  if [ -n "$rows" ]; then rows="$(printf '%s' "$rows" | env LC_ALL=C sort -t "$tab" -k4)"; fi
  while IFS="$tab" read -r kind st wh f; do
    [ -n "$f" ] || continue
    printf 'match: %s %s %s %s\n' "$kind" "$st" "$wh" "$f"
    case "$kind:$st" in
      job:pending|job:in-progress) nlj=$((nlj + 1)); [ -n "$lj" ] || lj="$f" ;;
      job:done|requirement:done) [ -n "$dn" ] || dn="$f" ;;
      job:failed|requirement:proposed|requirement:parked) ;;
      requirement:pending|requirement:ready|requirement:none) nlr=$((nlr + 1)); [ -n "$lr" ] || { lr="$f"; lrw="$wh"; } ;;
      requirement:*) nlr=$((nlr + 1)); nlo=$((nlo + 1)) ;;
    esac
  done <<<"$rows"
  if [ -n "$why" ]; then echo "intake-lookup: unreadable — $why (ticket $key)"
  elif [ "$nlj" -ge 2 ]; then echo "intake-lookup: ambiguous (ticket $key)"
  elif [ "$nlj" -eq 1 ]; then echo "intake-lookup: in_flight $lj (ticket $key)"
  elif [ "$nlr" -ge 2 ] || [ "$nlo" -ge 1 ]; then echo "intake-lookup: ambiguous (ticket $key)"
  elif [ -n "$dn" ]; then echo "intake-lookup: done $dn (ticket $key)"   # done before reuse (owner ruling 2026-12-15)
  elif [ "$nlr" -eq 1 ] && [ "$lrw" = name ]; then echo "intake-lookup: name_only $lr (ticket $key)"
  elif [ "$nlr" -eq 1 ]; then echo "intake-lookup: reuse $lr (ticket $key)"
  else echo "intake-lookup: none (ticket $key)"
  fi
}

