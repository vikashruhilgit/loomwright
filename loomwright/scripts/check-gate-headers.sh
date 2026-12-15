#!/usr/bin/env bash
# check-gate-headers.sh — fails when an engine ask drifts from the lane gate catalog
# (`lane-policy.sh catalog`, the ONE authority; docs/LANE_GATES.md mirrors it).
#
# Why: a lane relays each question its engine asks, and `lane-policy.sh decide` answers a routine one only
# when its `header` is the gate's catalog code and its options are the catalog's labels. Wave 7 (run
# automate-2026-10-15-163325) showed both drifting at the ask: Launch Pad brief-save asks arrived with
# header "Save brief", an empty header, or `LP-SAVE` with half its labels, so the owner's wave policy
# `LP-SAVE=Save and exit` never fired; AUT-WAIVE and dismissed-finding asks carried `header: ""`. The
# prose said "a human-only gate is asked with no code", which invited a blank or an improvised header.
#
# Surface: the engine prose (`agents/*.md`, `commands/*.md`, `skills/**/*.md`) and the next-step
# emitters (`scripts/*-next-step.sh`). A BLOCK is a run of non-blank lines (a paragraph, a list, a jq
# program); an ASK SITE is a block plus the block right after it (the "use the ask tool with header X:"
# line and its options list, a blank line apart). A label is QUOTED when it appears as `label` or
# "label" (a ` (Recommended)` marker allowed).
#   G1  no `header: ""` / `"header":""` anywhere in the surface (an ask always names its gate);
#   G2  every `header: "<CODE-shaped>"` names a catalog code (no typo or invented code); a header that IS a
#       catalog code counts whatever its shape (a one-word code such as BUDGET);
#   G3  a block carrying `header: "<code>"` quotes, in its ask site, every one of that gate's catalog
#       labels (`?` and `!` stripped; a free-text gate has none) — the catalog's options, not a paraphrase;
#   G4  a block that quotes every label of a gate names, in it or the block before it, one of the codes
#       that carry that label set (prose spelling out a gate's options says which gate it is) — maximal
#       sets only, so a block
#       quoting AUT-DISMISS's labels is not also asked to name AUT-PENDING (a subset of them);
#   G5  every catalog code has at least one `header: "<code>"` ask site in the surface, or — for a
#       supervisor gate — an `sn_ask <step> <code>` emitter call (sn_ask's header IS its gate code);
#   G6  every catalog code is named (`<code>`, in backticks) in `docs/ARCHITECTURE_CONTRACTS.md`
#       §"Question-gate inventory", which says what the gate does when nobody can answer it. A RATCHET: the
#       codes the inventory described by name only when G6 landed are grandfathered below; a new code must be
#       named, and a grandfathered code once named must leave the list (it cannot silently drop out again).
#       #1191 review: AUT-CONFLICT reached the catalog with no inventory row;
#   G7  an imperative re-ask in the prose (`ask again` / `ask ONE follow-up question`, opening its clause, a
#       `- ` / `* ` bullet or a `1. ` item; `Ask` capitalised too) names,
#       in that clause, the gate it asks (a catalog code) and, unless the gate is free text, quotes every one of
#       its catalog labels or says it offers `the same options` (`same <n> options`, <n> a number word up to twelve or digits; `same labels`). Why: the
#       G3 site of a gate already quotes its labels, so a bare "ask again" in it read clean while the re-ask was
#       left to the model — Studio card #188 (2026-12-14) re-asked LP-RULE-OVR with `honor-rule` dropped, the
#       Manager's catalog match refused it, and the card reached the owner.
#       HONEST LIMIT: the clause scan is per physical line, so a re-ask whose gate code is hard-wrapped onto the
#       next line reads as a false "names no gate code" (keep the code on the re-ask's own line).
#
# Usage: check-gate-headers.sh [--root <plugin dir>]   (default: this script's plugin, ../)
# Exit:  0 clean · 1 drift (one `check-gate-headers: <rule> <where> — <what>` line each) · 2 usage /
#        the catalog or python3 unavailable (fail CLOSED: a check that cannot run never reads clean).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$HERE/.."
while [ "$#" -gt 0 ]; do
  case "$1" in
    --root) [ "$#" -ge 2 ] || { echo "check-gate-headers: --root needs a value" >&2; exit 2; }; ROOT="$2"; shift 2 ;;
    -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
    *) echo "check-gate-headers: unknown argument '$1'" >&2; exit 2 ;;
  esac
done
[ -d "$ROOT" ] || { echo "check-gate-headers: no plugin dir at $ROOT" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "check-gate-headers: python3 unavailable — cannot check" >&2; exit 2; }
CAT="$(bash "$ROOT/scripts/lane-policy.sh" catalog 2>/dev/null)"
[ -n "$CAT" ] || { echo "check-gate-headers: lane-policy.sh catalog printed nothing — cannot check" >&2; exit 2; }
CAT="$CAT" python3 - "$ROOT" <<'PY'
import glob, os, re, sys
root = sys.argv[1]
rows = {}
for line in os.environ["CAT"].splitlines():
    # code, policy, labels, purpose, owner-only labels (lane-policy.sh); only the first three are read here
    code, policy, labels = line.split("\t")[:3]
    # `?` (optional) and `!` (an auto row's auto label) are markers, never part of the label
    labs = [] if labels == "(free text)" else [l[:-1] if l.endswith(("?", "!")) else l for l in labels.split("|")]
    rows[code] = labs
by_set = {}
for code, labs in rows.items():
    if labs:
        by_set.setdefault(frozenset(labs), []).append(code)
prose = sorted(set(glob.glob(os.path.join(root, "agents", "*.md")) + glob.glob(os.path.join(root, "commands", "*.md"))
                   + glob.glob(os.path.join(root, "skills", "**", "*.md"), recursive=True)))
emitters = sorted(glob.glob(os.path.join(root, "scripts", "*-next-step.sh")))
HDR = re.compile(r'header:\s*"([^"]*)"|"header":\s*"([^"]*)"')
SHAPE = re.compile(r'^[A-Z][A-Z0-9]*(-[A-Z0-9]+)+$')
bad = []
def say(rule, where, what):
    bad.append("check-gate-headers: %s %s — %s" % (rule, where, what))
def quoted(label, block):
    return re.search(r'[`"]' + re.escape(label) + r'(\s*\(Recommended\))?[`"]', block) is not None
def blocks(path):
    cur, start = [], 0
    with open(path, encoding="utf-8") as fh:
        lines = fh.read().split("\n")
    for i, line in enumerate(lines, 1):
        if line.strip():
            if not cur:
                start = i
            cur.append(line)
        elif cur:
            yield start, "\n".join(cur); cur = []
    if cur:
        yield start, "\n".join(cur)
anchored = set()
for path in prose + emitters:
    rel = os.path.relpath(path, root)
    bl = list(blocks(path))
    for i, (start, block) in enumerate(bl):
        where = "%s:%d" % (rel, start)
        site = block + ("\n" + bl[i + 1][1] if i + 1 < len(bl) else "")
        before = (bl[i - 1][1] + "\n" if i > 0 else "") + block
        if path in emitters:
            for m in re.finditer(r'\bsn_ask\s+\S+\s+"?([A-Z][A-Z0-9-]+)"?', block):
                if m.group(1) in rows:
                    anchored.add(m.group(1))
        heads = [m.group(1) if m.group(1) is not None else m.group(2) for m in HDR.finditer(block)]
        for m in re.finditer(r'header:\s*\((.*)', block):   # a jq `header: (if … then "A" else "B" end)`
            heads += [c for c in re.findall(r'"([^"]*)"', m.group(1)) if SHAPE.match(c) or c in rows or c == ""]
        for h in heads:
            if h == "":
                say("G1", where, 'an empty header (`header: ""`) — ask with the gate\'s catalog code')
                continue
            if h not in rows:
                if SHAPE.match(h):   # a plain-word header outside the catalog (e.g. /telemetry's "Target repo") passes
                    say("G2", where, 'header "%s" is not a catalog code (lane-policy.sh catalog)' % h)
                continue
            anchored.add(h)
            missing = [l for l in rows[h] if not quoted(l, site)]
            if missing:
                say("G3", where, 'the %s ask does not offer its catalog label(s) %s' % (h, ", ".join('"%s"' % l for l in missing)))
        matched = [s for s in by_set if all(quoted(l, block) for l in s)]
        for s in matched:
            if any(s < o for o in matched):
                continue
            codes = by_set[s]
            if not any(re.search(r'(?<![A-Z0-9-])' + re.escape(c) + r'(?![A-Z0-9-])', before) for c in codes):
                say("G4", where, 'spells out the options of %s without naming its code' % " / ".join(codes))
# G7 — the clause runs from the last `.`/`;`/`⇒` boundary before the re-ask to the next `;` or sentence end
# boundaries: line start (also after a `- ` / `* ` bullet or a `1. ` number), `:` `;` `,` `⇒`, a sentence end, `**`
REASK = re.compile(r'(?:^\s*(?:[-*]\s+|\d+\.\s+)?|[:;,\u21d2]\s*|\.\s+|\*\*\s*)([Aa]sk again|[Aa]sk ONE follow-up question)\b')
SAME = re.compile(r'\bsame (?:(?:two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|\d+) )?(?:options|labels)\b')
for path in prose:
    rel = os.path.relpath(path, root)
    with open(path, encoding="utf-8") as fh:
        for n, line in enumerate(fh, 1):
            for m in REASK.finditer(line):
                a = max(line.rfind(". ", 0, m.start(1)), line.rfind(";", 0, m.start(1)), line.rfind("\u21d2", 0, m.start(1)))
                b = [i for i in (line.find(". ", m.end(1)), line.find(";", m.end(1))) if i >= 0]
                clause = line[a + 1 if a >= 0 else 0:min(b) if b else len(line)]
                where = "%s:%d" % (rel, n)
                codes = [c for c in rows if re.search(r'(?<![A-Z0-9-])' + re.escape(c) + r'(?![A-Z0-9-])', clause)]
                if not codes:
                    say("G7", where, '"%s" names no gate code — say which gate it re-asks, with its labels' % m.group(1))
                    continue
                for c in codes:
                    if rows[c] and not SAME.search(clause) and not all(quoted(l, clause) for l in rows[c]):
                        say("G7", where, '"%s" offers neither every %s label nor "the same options"' % (m.group(1), c))
for code in rows:
    if code not in anchored:
        say("G5", "catalog", '%s has no `header: "%s"` ask site in agents/ commands/ skills/ or a next-step emitter' % (code, code))
# G6 — grandfathered at landing (described by name only); shrink-only
G6_OLD = set("""AUT-QUEUE AUT-SUMMARY LP-SAVE SUP-CHILDREN AUT-SOURCE AUT-PENDING AUT-DISMISS AUT-LEFTOVER AUT-BRIEF
PO-ASSUME LP-CLARIFY LP-NO-GO LP-NEEDHUMAN LP-EXEC-ACC LP-RULE-OVR LP-FAIL LP-MEMORY SUP-INIT SUP-OVERLAP
SUP-ADJ-GAP SUP-ADJ-LANE SUP-GH-RETRY AN-RUBRIC AN-NO-RUBRIC AN-MERGE-VFY AN-PR-BASE AN-ESCALATED""".split())
ac = os.path.join(root, "docs", "ARCHITECTURE_CONTRACTS.md")
inv = None
if os.path.isfile(ac):
    m = re.search(r'^## Question-gate inventory\n(.*?)(?=^## |\Z)', open(ac, encoding="utf-8").read(), re.S | re.M)
    inv = m.group(1) if m else None
if inv is None:
    say("G6", "docs/ARCHITECTURE_CONTRACTS.md", 'no "## Question-gate inventory" section to check the catalog against')
else:
    for code in rows:
        named = ("`%s`" % code) in inv
        if not named and code not in G6_OLD:
            say("G6", "docs/ARCHITECTURE_CONTRACTS.md", '%s has no Question-gate inventory row naming `%s` (what it does when nobody can answer)' % (code, code))
        elif named and code in G6_OLD:
            say("G6", "scripts/check-gate-headers.sh", '%s is now named in the inventory: drop it from G6_OLD' % code)
for line in bad:
    print(line)
sys.exit(1 if bad else 0)
PY
