# =============================================================================
# IL. intake-lookup — the prompt-source lookup of existing work, before /product-owner writes a story.
# Run alone (`bash <this file>`), this part re-runs the suite for itself and nothing else (see 01-config.sh).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 23-intake-lookup; fi
echo "== IL. intake-lookup: leftmost ticket key vs file names + first headings of requirements and job briefs; heading|name per match; one verdict =="
# Each leg builds a fresh fixture repo root in mktemp (il_reset), then runs the $H bundle's intake-lookup
# from inside it: the helper reads .supervisor/ relative to the cwd.
IL_T="$(mktemp -d)"; IL_T="$(cd "$IL_T" && pwd -P)"
IL_R="$IL_T/repo"
IL_REQ=".supervisor/requirements"; IL_J=".supervisor/jobs"
il_reset() { chmod -R u+rwx "$IL_R" 2>/dev/null; rm -rf "$IL_R"; mkdir -p "$IL_R/$IL_REQ"; }
# il_put <repo-relative path> <content> — one fixture file, its directory made first.
il_put() { mkdir -p "$IL_R/$(dirname "$1")"; printf '%b' "$2" > "$IL_R/$1"; }
il() { RUN_OUT="$(cd "$IL_R" && bash "$H" intake-lookup "$@" 2>/dev/null)"; RUN_RC=$?; }
# il_is <label> <expected stdout> <prompt> — exact stdout and exit 0.
il_is() {
  il "$3"
  if [ "$RUN_RC" -eq 0 ] && [ "$RUN_OUT" = "$2" ]; then ok "$1"
  else no "$1 (rc=$RUN_RC):\n$RUN_OUT\n-- want:\n$2"; fi
}
IL_ROOT=0; [ "$(id -u)" -eq 0 ] && IL_ROOT=1

# --- AC3: no key ⇒ exactly the no-key line, even with matching-looking files on disk.
il_reset
il_put "$IL_REQ/2026-12-04-add-a-footer-link.md" '# Add a footer link\n## Status: pending\n'
il_is "IL1 no key: exactly 'intake-lookup: no key', nothing else" "intake-lookup: no key" "add a footer link"

# --- AC2: the key inside a URL is found (the leftmost token).
il_reset
il_put "$IL_REQ/story.md" '# ENT-10442 Footer link\n## Status: pending\n'
il_is "IL2 key extracted from a URL prompt (…/browse/ENT-10442)" "match: requirement pending heading $IL_REQ/story.md
intake-lookup: reuse $IL_REQ/story.md (ticket ENT-10442)" "fix https://x.atlassian.net/browse/ENT-10442 please"
il_is "IL2b the FIRST (leftmost) key is taken: ABC-1 before ENT-10442 ⇒ ticket ABC-1" \
  "intake-lookup: none (ticket ABC-1)" "ABC-1 then ENT-10442"

# --- AC2: whole token — ENT-104 never matches ENT-10442 (name or heading).
il_reset
il_put "$IL_REQ/2026-12-04-ENT-10442-footer.md" '# ENT-10442 Footer link\n## Status: pending\n'
il_is "IL3 whole token: ENT-104 does not match ENT-10442" "intake-lookup: none (ticket ENT-104)" "ENT-104 footer"
# Not followed by [A-Za-z0-9] either: a trailing letter (either case, the name is case-insensitive)
# ends no token, while `-`, `_`, `.`, a space, `:` or the end still does.
il_reset
il_put "$IL_REQ/2026-12-04-ENT-10442X-footer.md" '# ENT-10442X Footer link\n## Status: pending\n'
il_put "$IL_REQ/2026-12-04-ent-10442x-footer.md" '# ent-10442x footer link\n## Status: pending\n'
il_put "$IL_REQ/story-x.md" '# ENT-10442x Footer link\n## Status: pending\n'
il_is "IL3b whole token: ENT-10442X / ent-10442x (name or heading) does not match ENT-10442" "intake-lookup: none (ticket ENT-10442)" "ENT-10442"
il_reset
il_put "$IL_REQ/ENT-10442-foo.md" '# Foo\n## Status: pending\n'
il_put "$IL_REQ/ENT-10442.md" '# Bar\n## Status: pending\n'
il_put "$IL_REQ/ent-10442_x.md" '# Baz\n## Status: pending\n'
il_put "$IL_REQ/story-h.md" '# ENT-10442: title\n## Status: pending\n'
il_is "IL3c positive control: ENT-10442-foo.md, ENT-10442.md, ent-10442_x.md and '# ENT-10442: title' still match" "match: requirement pending name $IL_REQ/ENT-10442-foo.md
match: requirement pending name $IL_REQ/ENT-10442.md
match: requirement pending name $IL_REQ/ent-10442_x.md
match: requirement pending heading $IL_REQ/story-h.md
intake-lookup: ambiguous (ticket ENT-10442)" "ENT-10442"

# --- AC2: the file NAME is compared case-insensitively (hub's PO stories are lower-case). A match by
# the name alone is `name`, and a live requirement found only that way is name_only, never reuse.
il_reset
il_put "$IL_REQ/2026-12-04-143405-ent-10442-add-footer.md" '# Add footer link\n## Status: pending\n'
il_is "IL4 lower-case file name …-ent-10442-…md matches ENT-10442 by name only ⇒ name_only" "match: requirement pending name $IL_REQ/2026-12-04-143405-ent-10442-add-footer.md
intake-lookup: name_only $IL_REQ/2026-12-04-143405-ent-10442-add-footer.md (ticket ENT-10442)" "ENT-10442"
il_put "$IL_REQ/2026-12-04-143405-ent-10442-add-footer.md" '# ENT-10442 Add footer link\n## Status: pending\n'
il_is "IL4b the same file with the key in its first heading too ⇒ heading, reuse" "match: requirement pending heading $IL_REQ/2026-12-04-143405-ent-10442-add-footer.md
intake-lookup: reuse $IL_REQ/2026-12-04-143405-ent-10442-add-footer.md (ticket ENT-10442)" "ENT-10442"

# --- AC2: the first heading is compared case-sensitively; a heading-only match counts.
il_reset
il_put "$IL_REQ/story-a.md" '# ENT-10442 Add footer link\n'
il_is "IL5 heading-only match ('# ENT-10442 …', no stamp ⇒ state none) ⇒ reuse" "match: requirement none heading $IL_REQ/story-a.md
intake-lookup: reuse $IL_REQ/story-a.md (ticket ENT-10442)" "ENT-10442"
il_reset
il_put "$IL_REQ/story-b.md" '# ent-10442 add footer link\n## Status: pending\n'
il_is "IL5b heading is case-sensitive: '# ent-10442 …' does not match" "intake-lookup: none (ticket ENT-10442)" "ENT-10442"

# --- AC2: the body is never read for the key; only the FIRST heading is.
il_reset
il_put "$IL_REQ/story-c.md" '# Add footer link\n## Status: pending\n\nTracks ENT-10442 in the body.\n# ENT-10442 a second heading\n'
il_is "IL6 a key only in the body (or a later heading) never matches" "intake-lookup: none (ticket ENT-10442)" "ENT-10442"

# --- AC2: _BACKLOG-* requirements are never matched.
il_reset
il_put "$IL_REQ/_BACKLOG-ENT-10442.md" '# ENT-10442 backlog\n'
il_is "IL7 _BACKLOG-* is never matched (no match line)" "intake-lookup: none (ticket ENT-10442)" "ENT-10442"

# --- AC2: no .supervisor/ at all (fresh repo) ⇒ none, exit 0.
il_reset; rm -rf "$IL_R/.supervisor"
il_is "IL8 absent directories add no matches (fresh repo) ⇒ none" "intake-lookup: none (ticket ENT-10442)" "ENT-10442"

# --- AC6: reuse — one live requirement stamped ready.
il_reset
il_put "$IL_REQ/ent-10442-ready.md" '# ENT-10442 Footer\n## Status: pending\n## Status: ready\n'
il_is "IL9 reuse: one requirement whose LAST stamp is ready" "match: requirement ready heading $IL_REQ/ent-10442-ready.md
intake-lookup: reuse $IL_REQ/ent-10442-ready.md (ticket ENT-10442)" "ENT-10442"

# --- AC7: in_flight — one in-progress job; a live requirement beside it is listed only.
il_reset
il_put "$IL_REQ/ent-10442-story.md" '# Footer\n## Status: pending\n'
il_put "$IL_J/in-progress/2026-12-14-footer.md" '# Supervisor Job: ENT-10442 footer\n'
il_is "IL10 in_flight: one in-progress job + a live requirement ⇒ in_flight (precedence over reuse)" "match: job in-progress heading $IL_J/in-progress/2026-12-14-footer.md
match: requirement pending name $IL_REQ/ent-10442-story.md
intake-lookup: in_flight $IL_J/in-progress/2026-12-14-footer.md (ticket ENT-10442)" "ENT-10442 footer"
il_reset
il_put "$IL_J/pending/ent-10442.md" '# Job\n'
il_is "IL10b in_flight: one pending job alone" "match: job pending name $IL_J/pending/ent-10442.md
intake-lookup: in_flight $IL_J/pending/ent-10442.md (ticket ENT-10442)" "ENT-10442"

# --- AC8: done — a jobs/done brief alone; a done_with_escalation requirement alone; both ⇒ the first by path.
il_reset
il_put "$IL_J/done/2026-12-01-ent-10442.md" '# Job\n'
il_is "IL11 done: a jobs/done brief alone" "match: job done name $IL_J/done/2026-12-01-ent-10442.md
intake-lookup: done $IL_J/done/2026-12-01-ent-10442.md (ticket ENT-10442)" "ENT-10442"
il_reset
il_put "$IL_REQ/ent-10442.md" '# Footer\n## Status: pending\n## Status: done_with_escalation (PR #3, merge abc1234)\n'
il_is "IL11b done: a requirement stamped done_with_escalation (suffixed) reads state done" "match: requirement done name $IL_REQ/ent-10442.md
intake-lookup: done $IL_REQ/ent-10442.md (ticket ENT-10442)" "ENT-10442"
il_put "$IL_J/done/ENT-10442-b.md" '# Job\n'
il_is "IL11c done: both listed, the verdict names the first in path order" "match: job done name $IL_J/done/ENT-10442-b.md
match: requirement done name $IL_REQ/ent-10442.md
intake-lookup: done $IL_J/done/ENT-10442-b.md (ticket ENT-10442)" "ENT-10442"

# --- AC9: ambiguous — two live requirements; two live jobs; one unrecognised stamp.
il_reset
il_put "$IL_REQ/a-ent-10442.md" '# A\n## Status: pending\n'
il_put "$IL_REQ/b-ent-10442.md" '# B\n## Status: ready\n'
il_is "IL12 ambiguous: two live requirements, both listed" "match: requirement pending name $IL_REQ/a-ent-10442.md
match: requirement ready name $IL_REQ/b-ent-10442.md
intake-lookup: ambiguous (ticket ENT-10442)" "ENT-10442"
il_reset
il_put "$IL_J/pending/a-ent-10442.md" '# A\n'
il_put "$IL_J/in-progress/b-ent-10442.md" '# B\n'
il_put "$IL_REQ/ent-10442.md" '# R\n## Status: pending\n'
il_is "IL12b ambiguous: two live jobs (precedence over in_flight and reuse)" "match: job in-progress name $IL_J/in-progress/b-ent-10442.md
match: job pending name $IL_J/pending/a-ent-10442.md
match: requirement pending name $IL_REQ/ent-10442.md
intake-lookup: ambiguous (ticket ENT-10442)" "ENT-10442"
il_reset
il_put "$IL_REQ/ent-10442.md" '# R\n## Status: in_progress\n'
il_is "IL12c ambiguous: one requirement with an unrecognised stamp (fails toward asking)" "match: requirement in_progress name $IL_REQ/ent-10442.md
intake-lookup: ambiguous (ticket ENT-10442)" "ENT-10442"

# --- AC10: jobs/failed alone ⇒ none, listed; proposed / parked requirements ⇒ listed, none.
il_reset
il_put "$IL_J/failed/ent-10442.md" '# Job\n'
il_is "IL13 jobs/failed brief alone ⇒ listed, verdict none" "match: job failed name $IL_J/failed/ent-10442.md
intake-lookup: none (ticket ENT-10442)" "ENT-10442"
il_reset
il_put "$IL_REQ/a-ent-10442.md" '# A\n## Status: proposed\n'
il_put "$IL_REQ/b-ent-10442.md" '# B\n## Status: pending\n## Status: parked (owner)\n'
il_is "IL14 proposed / parked requirements ⇒ listed with their word, verdict none" "match: requirement proposed name $IL_REQ/a-ent-10442.md
match: requirement parked name $IL_REQ/b-ent-10442.md
intake-lookup: none (ticket ENT-10442)" "ENT-10442"

# --- AC11: unreadable — never read as none; precedence over every other verdict.
il_reset
il_put "$IL_J/in-progress/ent-10442.md" '# Job\n'
printf 'not a dir\n' > "$IL_R/$IL_J/pending"
il_is "IL15 unreadable: jobs/pending exists but is not a directory (beats in_flight)" "match: job in-progress name $IL_J/in-progress/ent-10442.md
intake-lookup: unreadable — $IL_J/pending is not a directory (ticket ENT-10442)" "ENT-10442"
if [ "$IL_ROOT" = 1 ]; then
  echo "  SKIP: IL16 / IL16b unreadable — chmod 000 leaves it readable when running as root"
else
  il_reset
  il_put "$IL_J/done/ent-10442.md" '# Job\n'
  chmod 000 "$IL_R/$IL_J/done"
  il_is "IL16 unreadable: a chmod 000 jobs/done directory" "intake-lookup: unreadable — $IL_J/done is not readable (ticket ENT-10442)" "ENT-10442"
  il_reset
  il_put "$IL_REQ/other.md" '# Other\n'
  chmod 000 "$IL_R/$IL_REQ/other.md"
  il_is "IL16b unreadable: a candidate *.md that is not readable" "intake-lookup: unreadable — $IL_REQ/other.md is not readable (ticket ENT-10442)" "ENT-10442"
  chmod 644 "$IL_R/$IL_REQ/other.md"
fi

# --- AC11: a PARENT that cannot be searched makes every child look absent — still unreadable, never none.
il_reset
il_put "$IL_REQ/ent-10442.md" '# R\n## Status: pending\n'
printf 'not a dir\n' > "$IL_R/$IL_J"
il_is "IL19 unreadable: .supervisor/jobs is a regular file (beats reuse)" "match: requirement pending name $IL_REQ/ent-10442.md
intake-lookup: unreadable — $IL_J is not a directory (ticket ENT-10442)" "ENT-10442"
il_reset; rm -rf "$IL_R/.supervisor"; printf 'not a dir\n' > "$IL_R/.supervisor"
il_is "IL19b unreadable: .supervisor is a regular file" "intake-lookup: unreadable — .supervisor is not a directory (ticket ENT-10442)" "ENT-10442"
il_reset   # requirements/ only: no .supervisor/jobs at all
il_is "IL19c a fresh repo with requirements/ but no jobs/ dir still reads none" "intake-lookup: none (ticket ENT-10442)" "ENT-10442"
il_reset
ln -s "$IL_R/no-such-target.md" "$IL_R/$IL_REQ/ent-10442.md"
il_is "IL19d unreadable: a dangling *.md symlink candidate (cannot be looked at)" "intake-lookup: unreadable — $IL_REQ/ent-10442.md is not a regular file (ticket ENT-10442)" "ENT-10442"
il_reset
mkdir -p "$IL_R/$IL_REQ/sub.md"
il_is "IL19e a directory named *.md is not a candidate ⇒ none" "intake-lookup: none (ticket ENT-10442)" "ENT-10442"
if [ "$IL_ROOT" = 1 ]; then
  echo "  SKIP: IL20 / IL20b / IL20c unreadable parent — chmod leaves it searchable when running as root"
else
  il_reset
  il_put "$IL_J/in-progress/ent-10442.md" '# Job\n'
  chmod 000 "$IL_R/$IL_J"
  il_is "IL20 unreadable: a chmod 000 .supervisor/jobs (a live in-progress brief behind it)" "intake-lookup: unreadable — $IL_J is not readable (ticket ENT-10442)" "ENT-10442"
  il_reset
  il_put "$IL_J/in-progress/ent-10442.md" '# Job\n'
  chmod 600 "$IL_R/$IL_J"
  il_is "IL20b unreadable: a chmod 600 (listable, not searchable) .supervisor/jobs" "intake-lookup: unreadable — $IL_J is not readable (ticket ENT-10442)" "ENT-10442"
  il_reset
  il_put "$IL_J/in-progress/ent-10442.md" '# Job\n'
  chmod 000 "$IL_R/.supervisor"
  il_is "IL20c unreadable: a chmod 000 .supervisor" "intake-lookup: unreadable — .supervisor is not readable (ticket ENT-10442)" "ENT-10442"
fi

# --- owner ruling 2026-12-15: the leftmost key can be a technical token a file NAME holds by chance, so a
# live requirement matched by name only is name_only (the engine asks AUT-EXISTING), never reused silently.
il_reset
il_put "$IL_REQ/2026-11-02-utf-8-cleanup.md" '# Clean up the encoding\n## Status: pending\n'
il_is "IL21 technical token UTF-8 (leftmost, before ENT-10442) matching an unrelated story's name ⇒ name_only, not reuse" \
  "match: requirement pending name $IL_REQ/2026-11-02-utf-8-cleanup.md
intake-lookup: name_only $IL_REQ/2026-11-02-utf-8-cleanup.md (ticket UTF-8)" "fix UTF-8 output for ENT-10442"
il_reset
il_put "$IL_REQ/cve-2024-99999-patch.md" '# Patch the parser\n## Status: ready\n'
il_is "IL21b CVE-2024-12345 yields key CVE-2024; a name-only hit on cve-2024-99999-… ⇒ name_only" \
  "match: requirement ready name $IL_REQ/cve-2024-99999-patch.md
intake-lookup: name_only $IL_REQ/cve-2024-99999-patch.md (ticket CVE-2024)" "triage CVE-2024-12345"
il_reset
il_put "$IL_REQ/ent-10442-a.md" '# Footer\n## Status: pending\n'
il_put "$IL_J/failed/ent-10442.md" '# Job\n'
il_is "IL21c name_only beside a jobs/failed brief (context only) still names the requirement" \
  "match: job failed name $IL_J/failed/ent-10442.md
match: requirement pending name $IL_REQ/ent-10442-a.md
intake-lookup: name_only $IL_REQ/ent-10442-a.md (ticket ENT-10442)" "ENT-10442"

# --- owner ruling 2026-12-15: done is checked BEFORE reuse — a done match beside a live requirement asks.
il_reset
il_put "$IL_REQ/footer.md" '# ENT-10442 Footer link\n'
il_put "$IL_J/done/2026-12-01-footer.md" '# Supervisor Job: ENT-10442 footer\n**Source requirement:** .supervisor/requirements/footer.md\n'
il_is "IL22 a jobs/done brief beside its UNSTAMPED source requirement ⇒ done, not reuse" \
  "match: job done heading $IL_J/done/2026-12-01-footer.md
match: requirement none heading $IL_REQ/footer.md
intake-lookup: done $IL_J/done/2026-12-01-footer.md (ticket ENT-10442)" "ENT-10442"
il_reset
il_put "$IL_REQ/a.md" '# ENT-10442 old\n## Status: done (PR #9)\n'
il_put "$IL_REQ/b.md" '# ENT-10442 again\n## Status: pending\n'
il_is "IL22b a done requirement beside a live one (heading matches both) ⇒ done" \
  "match: requirement done heading $IL_REQ/a.md
match: requirement pending heading $IL_REQ/b.md
intake-lookup: done $IL_REQ/a.md (ticket ENT-10442)" "ENT-10442"
il_reset
il_put "$IL_REQ/ent-10442-x.md" '# X\n## Status: pending\n'
il_put "$IL_J/done/ent-10442.md" '# D\n'
il_is "IL22c done also beats name_only" \
  "match: job done name $IL_J/done/ent-10442.md
match: requirement pending name $IL_REQ/ent-10442-x.md
intake-lookup: done $IL_J/done/ent-10442.md (ticket ENT-10442)" "ENT-10442"

# --- a TAB in a candidate's file name stays inside the path (the path is each row's last field), so the
# match is kept and sorted with the rest; a matching name holding a NEWLINE cannot be printed on one line
# and fails closed as unreadable; a non-matching newline name is ignored.
IL_TABN="$IL_REQ/"$'ent-10442\tfooter.md'
il_reset
il_put "$IL_TABN" '# ENT-10442 Footer\n## Status: pending\n'
il_put "$IL_J/failed/ent-10442.md" '# F\n'
il_is "IL23 a tab in a matching file name keeps the match, the whole path intact (field and verdict)" \
  "match: job failed name $IL_J/failed/ent-10442.md
match: requirement pending heading $IL_TABN
intake-lookup: reuse $IL_TABN (ticket ENT-10442)" "ENT-10442"
il_reset
il_put "$IL_REQ/"$'ent-10442\nfooter.md' '# Footer\n## Status: pending\n'
il_put "$IL_REQ/b.md" '# ENT-10442 B\n## Status: pending\n'
il_is "IL23b a MATCHING file name holding a newline ⇒ unreadable (never dropped, never split into two lines)" \
  "match: requirement pending heading $IL_REQ/b.md
intake-lookup: unreadable — a matching file name in $IL_REQ holds a newline (ticket ENT-10442)" "ENT-10442"
il_reset
il_put "$IL_REQ/"$'other\nstory.md' '# Other\n## Status: pending\n'
il_is "IL23c a NON-matching file name holding a newline is ignored ⇒ none" \
  "intake-lookup: none (ticket ENT-10442)" "ENT-10442"

# --- the race-only branches after the `-r` check: a file that passes `-r` but cannot be read a moment
# later. Simulated with an awk / cat shim on PATH that fails only on the marker file: `il-race-heading`
# fails the first-heading read; `il-race-state` lets the heading read pass (its program holds `/^# /`) and
# fails the status read (status_unfenced's awk, then the cat fallback), so `_il_req_state` fails.
IL_SHIM="$IL_T/shim"; mkdir -p "$IL_SHIM"
IL_REAL_AWK="$(command -v awk)"; IL_REAL_CAT="$(command -v cat)"
printf '#!/bin/bash\nfor a in "$@"; do\n  case "$a" in\n    *il-race-heading*) exit 2 ;;\n    *il-race-state*) case "$1" in *"/^# /"*) ;; *) exit 2 ;; esac ;;\n  esac\ndone\nexec %s "$@"\n' "$IL_REAL_AWK" > "$IL_SHIM/awk"
printf '#!/bin/bash\nfor a in "$@"; do\n  case "$a" in *il-race-state*) exit 1 ;; esac\ndone\nexec %s "$@"\n' "$IL_REAL_CAT" > "$IL_SHIM/cat"
chmod +x "$IL_SHIM/awk" "$IL_SHIM/cat"
# il_shim_is <label> <expected stdout> <prompt> — il_is with the shim first on PATH.
il_shim_is() {
  RUN_OUT="$(cd "$IL_R" && env PATH="$IL_SHIM:$PATH" bash "$H" intake-lookup "$3" 2>/dev/null)"; RUN_RC=$?
  if [ "$RUN_RC" -eq 0 ] && [ "$RUN_OUT" = "$2" ]; then ok "$1"
  else no "$1 (rc=$RUN_RC):\n$RUN_OUT\n-- want:\n$2"; fi
}
il_reset
il_put "$IL_REQ/il-race-heading.md" '# ENT-10442 Footer\n## Status: pending\n'
il_is "IL24-ctl control: without the shim the same fixture reads reuse (the shim is what fails it)" \
  "match: requirement pending heading $IL_REQ/il-race-heading.md
intake-lookup: reuse $IL_REQ/il-race-heading.md (ticket ENT-10442)" "ENT-10442"
il_shim_is "IL24 race: the first-heading read fails after -r passed ⇒ unreadable, never none" \
  "intake-lookup: unreadable — $IL_REQ/il-race-heading.md is not readable (ticket ENT-10442)" "ENT-10442"
il_reset
il_put "$IL_REQ/il-race-state.md" '# ENT-10442 Footer\n## Status: pending\n'
il_shim_is "IL24b race: the status read (_il_req_state) fails after the heading matched ⇒ unreadable, no match line" \
  "intake-lookup: unreadable — $IL_REQ/il-race-state.md is not readable (ticket ENT-10442)" "ENT-10442"

# --- AC1: usage errors exit 1; every verdict exits 0 (asserted by il_is above).
il_reset
RUN_OUT="$(cd "$IL_R" && bash "$H" intake-lookup 2>/dev/null)"; IL_RC1=$?
RUN_OUT="$(cd "$IL_R" && bash "$H" intake-lookup "ENT-1" "extra" 2>/dev/null)"; IL_RC2=$?
if [ "$IL_RC1" -eq 1 ] && [ "$IL_RC2" -eq 1 ]; then ok "IL17 usage: no prompt ⇒ exit 1; a second argument ⇒ exit 1"
else no "IL17 usage exits wrong (no arg rc=$IL_RC1, two args rc=$IL_RC2)"; fi

# --- AC1: read-only — the fixture tree's listing is the same before and after a run over every kind.
il_reset
il_put "$IL_REQ/a-ent-10442.md" '# A\n## Status: pending\n'
il_put "$IL_REQ/_BACKLOG-x.md" '# Backlog\n'
il_put "$IL_J/pending/ent-10442.md" '# J\n'
il_put "$IL_J/in-progress/x.md" '# X\n'
il_put "$IL_J/done/ent-10442.md" '# D\n'
il_put "$IL_J/failed/ent-10442.md" '# F\n'
IL_BEFORE="$(cd "$IL_R" && find . -print | env LC_ALL=C sort)"
il "ENT-10442"
IL_AFTER="$(cd "$IL_R" && find . -print | env LC_ALL=C sort)"
if [ "$RUN_RC" -eq 0 ] && [ "$IL_BEFORE" = "$IL_AFTER" ] && [ -n "$RUN_OUT" ]; then
  ok "IL18 read-only: the fixture tree's listing is unchanged by a run"
else no "IL18 read-only broken (rc=$RUN_RC):\n--- before\n$IL_BEFORE\n--- after\n$IL_AFTER"; fi

# AC13's --help line is checked by the runner's every-run intake.golden check (test-automate-helpers.sh, after
# the gate_eval cksum), not here: a no-argument run selects group 1 only, which never sources this part.

chmod -R u+rwx "$IL_T" 2>/dev/null; rm -rf "$IL_T"
