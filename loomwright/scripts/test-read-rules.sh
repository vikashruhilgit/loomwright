#!/usr/bin/env bash
# test-read-rules.sh — self-tests for read-rules.sh, the fail-safe ADVISORY reader for the committed
# .agent/rules/ house-rules substrate (Subtask 3 of the rules-substrate job). Runs the reader inside
# ISOLATED temp git repos via `mktemp -d` + `git init` so it NEVER touches the real .agent/rules/
# (which ships ONLY README.md and no live *.json — this test must not leave any fixture *.json there).
# The reader does `git rev-parse --show-toplevel` then cd's there and globs .agent/rules/*.json, so we
# `cd` into each temp repo to point it at that repo's fixture store. Mirrors the test-build-handoff.sh
# harness convention. Exit 0 = all pass, 1 = any failure (auto-registered by ci.yml's test-*.sh glob).
#
# Covers cases (a)–(h):
#   (a) absent .agent/rules/                  → no output, exit 0
#   (b) populated valid fixture (must+advisory)→ banner present, must flagged, advisory unflagged
#   (c) malformed *.json sibling              → fail-safe (no crash, exit 0), valid sibling still emitted
#   (d) jq-absent simulation                  → emit nothing, exit 0
#   (e) THE INVARIANT — check is DATA not EXEC → marker file NOT created; check string IS in stdout
#   (f) empty / all-invalid                    → EMPTY stdout (no banner), exit 0
#   (g) object validation skip-cases          → (g1) missing field, (g2) bad enforcement, (g3) dup id,
#                                                (g4) missing required `check` key, (g5) explicit
#                                                check:null still valid; invalid SKIPPED, valid emit; exit 0
#   (h) deterministic ordering                 → multi-rule fixture run twice ⇒ byte-identical stdout
#   (i) SUPERSESSION incl. GENERALIZED cycle detection (bot-review HIGH-1) → (i1)-(i6) single-hop/
#                                                malformed/self-ref/dangling/mutual-2-cycle/one-way-chain;
#                                                (i7) n=3 cycle ⇒ all 3 VISIBLE, (i8) n=4 cycle ⇒ all 4
#                                                VISIBLE, (i9) cycle-plus-tail (external D supersedes a
#                                                cycle member) ⇒ D hides that member normally, the
#                                                cycle's OWN 3 members otherwise stay visible
#   (j) PATH ROUTING (`applies_to`) → (j1) match EMITS / non-match ABSENT-from-stdout, (j2) null and
#                                                absent-key are repo-wide, (j3) fail OPEN on every
#                                                malformed shape (non-array / non-string element /
#                                                empty array) with the rule emitted anyway + exit 0 +
#                                                nothing extra on stdout, (j4) THE NO-ARG CALL
#                                                (session-resume.sh rules_nudge()'s shape) stays
#                                                repo-wide,
#                                                (j5) all-routed-out ⇒ EMPTY stdout (no banner),
#                                                (j6) `case`-glob semantics: `*`/`**` both CROSS `/`
#                                                (the documented .gitignore contrast), (j7) ONE
#                                                EMPTY-STRING arg (the degenerate shape a future
#                                                caller quoting a possibly-empty command substitution
#                                                could produce) is repo-wide too, exactly like (j4),
#                                                (j8) a PARTIALLY-empty array (`["", "docs/*"]`) drops
#                                                the empties and routes on the survivors — EMITTED for
#                                                a docs path, ABSENT for a non-docs path, and SILENT
#                                                (no WARN; the fail-open WARN only trips when the WHOLE
#                                                cell neutralizes to "") — the reader's one documented
#                                                routing DECISION, previously claimed but unchecked,
#                                                (j9) an EMPTY-STRING arg MIXED with a REAL path
#                                                behaves exactly like the real path alone (the empty
#                                                is filtered, routing still happens) — the one
#                                                combination of the filter-then-count logic that
#                                                (j4)/(j7)/(j1) leave unasserted
#   (k) ROUTING x SUPERSESSION ORDER → a rule ROUTED OUT of this call must NOT resurrect the rule it
#                                                supersedes (supersession is resolved BEFORE routing)
#   (l) MUTATION CONTROL for (j1) → the SAME non-match fixture is re-run against a copy of the reader
#                                                whose routing predicate is BYPASSED; the absence
#                                                assertion MUST fail there. Without this, a test that
#                                                only asserts emission would pass identically against
#                                                the pre-routing no-op reader (job Risk R3).

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
READER="$SCRIPT_DIR/read-rules.sh"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

# All temp dirs live under ONE root so a single trap reliably cleans everything (incl. invariant marker).
ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT" 2>/dev/null' EXIT

# Allocate a fresh temp subdir UNDER $ROOT and echo its path.
mktmp() { mktemp -d "$ROOT/d.XXXXXX"; }

# Create an isolated temp git repo (so the reader's `git rev-parse --show-toplevel` resolves to it).
new_repo() {
  local r; r="$(mktmp)"
  ( cd "$r" && git init -q && git config user.email t@t && git config user.name t \
      && echo init > f && git add f && git commit -qm init ) >/dev/null 2>&1
  printf '%s' "$r"
}

# Write a *.json rule file under a repo's .agent/rules/. $1 repo  $2 filename  $3 JSON content.
seed_rules_file() {
  local repo="$1" fname="$2" content="$3"
  mkdir -p "$repo/.agent/rules"
  printf '%s' "$content" > "$repo/.agent/rules/$fname"
}

# Run the reader inside a temp repo; capture stdout only (cd so --show-toplevel = the temp repo).
run_reader() { ( cd "$1" && bash "$READER" ); }

# Run the reader inside a temp repo WITH touched paths as positional args — the routing call shape.
# $1 repo, $2.. touched paths. Zero extra args reproduces the SessionStart no-arg shape exactly.
run_reader_args() { local repo="$1"; shift; ( cd "$repo" && bash "$READER" "$@" ); }

if ! command -v jq >/dev/null 2>&1; then
  echo "test-read-rules: jq absent on this host — read-rules.sh no-ops (exit 0). Skipping data assertions."
  echo "RESULT: 0 passed, 0 failed (jq absent, vacuous)"
  exit 0
fi

BANNER="## Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)"

# ============================================================================
echo "== (a) absent .agent/rules/ → no output, exit 0 =="
RA="$(new_repo)"   # bare repo: no .agent/ at all
outA="$(run_reader "$RA")"; rcA=$?
[ "$rcA" -eq 0 ] && ok "exits 0 with no .agent/rules/" || no "expected exit 0, got $rcA"
[ -z "$outA" ] && ok "emits no output when .agent/rules/ absent" || no "expected empty output; got: $outA"

# ============================================================================
echo "== (b) populated valid fixture (must + advisory) → banner, must flagged, advisory unflagged =="
RB="$(new_repo)"
seed_rules_file "$RB" "core.json" '[
  {"id":"r-must","category":"safety","statement":"Always verify before asserting state","enforcement":"must","check":"echo verify","provenance":{"source":"test"}},
  {"id":"r-adv","category":"style","statement":"Prefer descriptive anchors","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outB="$(run_reader "$RB")"; rcB=$?
[ "$rcB" -eq 0 ] && ok "exits 0" || no "expected exit 0, got $rcB"
grep -qF "$BANNER" < <(echo "$outB") && ok "advisory banner present" || no "banner missing"
# `must` rule is flagged with the [MUST] marker on its statement line.
grep -qF -- "- [MUST] Always verify before asserting state" < <(echo "$outB") \
  && ok "must rule flagged with [MUST]" || no "must rule not flagged with [MUST]"
# advisory rule statement line carries NO [MUST] flag.
if grep -qF -- "- Prefer descriptive anchors" < <(echo "$outB") \
   && ! grep -qF "[MUST] Prefer descriptive anchors" < <(echo "$outB"); then
  ok "advisory rule unflagged (no [MUST])"
else
  no "advisory rule flagging incorrect"
fi
# category + check-data lines render (using the reader's EXACT prefixes).
grep -qF "  - category: safety" < <(echo "$outB") && ok "category line renders" || no "category line missing"
grep -qF "  - check (data only, NOT executed by this reader): echo verify" < <(echo "$outB") \
  && ok "check-as-data line renders verbatim" || no "check-as-data line missing"

# ============================================================================
echo "== (c) malformed *.json sibling alongside a valid file → fail-safe, valid sibling still emitted =="
RC="$(new_repo)"
seed_rules_file "$RC" "good.json" '[
  {"id":"c-good","category":"safety","statement":"This valid rule survives","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
seed_rules_file "$RC" "bad.json" '{ this is not valid json at all ]['
outC="$(run_reader "$RC")"; rcC=$?
[ "$rcC" -eq 0 ] && ok "exits 0 despite malformed sibling (fail-safe)" || no "expected exit 0, got $rcC"
grep -qF -- "- This valid rule survives" < <(echo "$outC") \
  && ok "valid sibling still emitted past the malformed file" || no "valid sibling not emitted"

# (c2) valid JSON but NOT an array (a bare object / scalar) → skipped with diagnostic, NOT crash; a
# valid-array sibling still emits. The schema requires each *.json be a JSON ARRAY ("never a bare
# object"); this exercises the reader's `if type=="array" … else empty` non-array branch, distinct
# from (c)'s truly-malformed-JSON case.
RC2="$(new_repo)"
seed_rules_file "$RC2" "good.json" '[
  {"id":"c2-good","category":"safety","statement":"Array sibling survives the non-array file","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
seed_rules_file "$RC2" "object.json" '{"id":"not-an-array","category":"safety","statement":"bare object, not an array","enforcement":"advisory","check":null,"provenance":{"source":"test"}}'
seed_rules_file "$RC2" "scalar.json" '42'
outC2="$(run_reader "$RC2")"; rcC2=$?
[ "$rcC2" -eq 0 ] && ok "(c2 valid-JSON non-array) exits 0" || no "expected exit 0, got $rcC2"
if grep -qF -- "- Array sibling survives the non-array file" < <(echo "$outC2") \
   && ! grep -qF "bare object, not an array" < <(echo "$outC2"); then
  ok "(c2) non-array JSON file SKIPPED, array sibling still emitted"
else
  no "(c2) non-array JSON file must be skipped while the array sibling emits"
fi

# ============================================================================
echo "== (d) jq-absent simulation → emit nothing, exit 0 =="
RD="$(new_repo)"
seed_rules_file "$RD" "core.json" '[
  {"id":"d-1","category":"safety","statement":"Would render if jq present","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
# Robust jq-absent simulation: run with a PATH that contains ONLY a coreutils dir but NO jq. We point
# PATH at a temp bin holding symlinks to the binaries the reader needs (git/find/sort/date/mkdir/...)
# but deliberately OMIT jq, so the reader's `command -v jq` fails. Confirm the simulation actually
# hides jq before trusting the assertion.
STUBBIN="$(mktmp)/bin"; mkdir -p "$STUBBIN"
for b in git find sort date mkdir dirname rm cat sed grep env bash sh; do
  src="$(command -v "$b" 2>/dev/null)"
  [ -n "$src" ] && ln -sf "$src" "$STUBBIN/$b"
done
# Sanity: jq must NOT be resolvable on this stub PATH.
if PATH="$STUBBIN" command -v jq >/dev/null 2>&1; then
  no "jq-absent simulation failed — jq still resolvable on stub PATH"
else
  ok "jq-absent simulation effective — jq not resolvable on stub PATH"
  outD="$( cd "$RD" && PATH="$STUBBIN" bash "$READER" )"; rcD=$?
  [ "$rcD" -eq 0 ] && ok "exits 0 with jq unavailable" || no "expected exit 0, got $rcD"
  [ -z "$outD" ] && ok "emits nothing when jq unavailable" || no "expected empty output; got: $outD"
fi

# ============================================================================
echo "== (e) THE INVARIANT — check is emitted as DATA but NEVER executed =="
RE="$(new_repo)"
MARKER="$ROOT/INVARIANT_MARKER_$$_should_not_exist"
rm -f "$MARKER" 2>/dev/null
# A rule whose `check` would CREATE the marker file IF (and only if) the reader ever executed it.
seed_rules_file "$RE" "danger.json" "[
  {\"id\":\"e-evil\",\"category\":\"safety\",\"statement\":\"Side-effecting check must stay inert\",\"enforcement\":\"must\",\"check\":\"touch $MARKER\",\"provenance\":{\"source\":\"test\"}}
]"
outE="$(run_reader "$RE")"; rcE=$?
[ "$rcE" -eq 0 ] && ok "exits 0" || no "expected exit 0, got $rcE"
# Load-bearing: the marker file must NOT exist — the check was NOT executed.
[ ! -e "$MARKER" ] && ok "INVARIANT: check NOT executed (marker file absent)" \
  || no "SECURITY REGRESSION: check WAS executed (marker file created at $MARKER)"
# The check string must appear in stdout as data.
grep -qF "  - check (data only, NOT executed by this reader): touch $MARKER" < <(echo "$outE") \
  && ok "INVARIANT: check string emitted verbatim as data in stdout" || no "check string not emitted as data"

# ============================================================================
echo "== (f) empty / all-invalid → EMPTY stdout (no banner), exit 0 =="
# (f1) a *.json that is a valid-but-EMPTY array.
RF="$(new_repo)"
seed_rules_file "$RF" "empty.json" '[]'
outF="$(run_reader "$RF")"; rcF=$?
[ "$rcF" -eq 0 ] && ok "(empty array) exits 0" || no "expected exit 0, got $rcF"
[ -z "$outF" ] && ok "(empty array) EMPTY stdout (no banner)" || no "expected empty output; got: $outF"
# (f2) a *.json whose only object is invalid (all rules dropped) ⇒ no banner.
RF2="$(new_repo)"
seed_rules_file "$RF2" "allbad.json" '[
  {"id":"f-bad","category":"safety","statement":"missing enforcement field","check":null,"provenance":{"source":"test"}}
]'
outF2="$(run_reader "$RF2")"; rcF2=$?
[ "$rcF2" -eq 0 ] && ok "(all-invalid) exits 0" || no "expected exit 0, got $rcF2"
[ -z "$outF2" ] && ok "(all-invalid) EMPTY stdout (no banner)" || no "expected empty output; got: $outF2"

# ============================================================================
echo "== (g) object validation skip-cases: missing field / bad enforcement / duplicate id =="
# (g1) missing-required-field object dropped; valid sibling survives.
RG1="$(new_repo)"
seed_rules_file "$RG1" "g1.json" '[
  {"id":"g1-bad","category":"safety","enforcement":"advisory","check":null,"provenance":{"source":"test"}},
  {"id":"g1-good","category":"safety","statement":"Valid sibling g1 survives","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outG1="$(run_reader "$RG1")"; rcG1=$?
[ "$rcG1" -eq 0 ] && ok "(g1 missing field) exits 0" || no "expected exit 0, got $rcG1"
if grep -qF -- "- Valid sibling g1 survives" < <(echo "$outG1") \
   && ! grep -qF "g1-bad" < <(echo "$outG1"); then
  ok "(g1) missing-field object SKIPPED, valid sibling emitted"
else
  no "(g1) missing-field skip incorrect"
fi
# (g2) unknown enforcement value dropped; valid sibling survives.
RG2="$(new_repo)"
seed_rules_file "$RG2" "g2.json" '[
  {"id":"g2-bad","category":"safety","statement":"unknown enforcement","enforcement":"mandatory","check":null,"provenance":{"source":"test"}},
  {"id":"g2-good","category":"safety","statement":"Valid sibling g2 survives","enforcement":"must","check":null,"provenance":{"source":"test"}}
]'
outG2="$(run_reader "$RG2")"; rcG2=$?
[ "$rcG2" -eq 0 ] && ok "(g2 bad enforcement) exits 0" || no "expected exit 0, got $rcG2"
if grep -qF -- "- [MUST] Valid sibling g2 survives" < <(echo "$outG2") \
   && ! grep -qF "unknown enforcement" < <(echo "$outG2"); then
  ok "(g2) unknown-enforcement object SKIPPED, valid sibling emitted"
else
  no "(g2) unknown-enforcement skip incorrect"
fi
# (g3) duplicate id — first-seen wins, the later duplicate is dropped.
RG3="$(new_repo)"
seed_rules_file "$RG3" "g3.json" '[
  {"id":"dup","category":"safety","statement":"First seen dup wins","enforcement":"advisory","check":null,"provenance":{"source":"test"}},
  {"id":"dup","category":"safety","statement":"Second dup is dropped","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outG3="$(run_reader "$RG3")"; rcG3=$?
[ "$rcG3" -eq 0 ] && ok "(g3 duplicate id) exits 0" || no "expected exit 0, got $rcG3"
if grep -qF -- "- First seen dup wins" < <(echo "$outG3") \
   && ! grep -qF "Second dup is dropped" < <(echo "$outG3"); then
  ok "(g3) duplicate id: first-seen wins, later duplicate SKIPPED"
else
  no "(g3) duplicate-id handling incorrect"
fi

# (g4) missing `check` key entirely — `check` is a REQUIRED field (schema: string OR null),
# so an object with NO `check` key is SKIPPED, just like a missing id/statement/etc. Guards the
# spec-vs-impl gap where a missing key (jq null) slipped past the present-but-wrong-type guard.
RG4="$(new_repo)"
seed_rules_file "$RG4" "g4.json" '[
  {"id":"g4-bad","category":"safety","statement":"missing the required check key","enforcement":"advisory","provenance":{"source":"test"}},
  {"id":"g4-good","category":"safety","statement":"Valid sibling g4 survives","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outG4="$(run_reader "$RG4")"; rcG4=$?
[ "$rcG4" -eq 0 ] && ok "(g4 missing check key) exits 0" || no "expected exit 0, got $rcG4"
if grep -qF -- "- Valid sibling g4 survives" < <(echo "$outG4") \
   && ! grep -qF "missing the required check key" < <(echo "$outG4"); then
  ok "(g4) missing-check object SKIPPED, valid sibling emitted"
else
  no "(g4) missing-check skip incorrect — a rule with no check key must be dropped"
fi

# (g5) explicit "check": null is STILL valid (present key, null value) — guards against the g4
# fix over-correcting into rejecting legitimate null checks.
RG5="$(new_repo)"
seed_rules_file "$RG5" "g5.json" '[
  {"id":"g5-nullcheck","category":"safety","statement":"Explicit null check is valid","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outG5="$(run_reader "$RG5")"; rcG5=$?
[ "$rcG5" -eq 0 ] && ok "(g5 explicit null check) exits 0" || no "expected exit 0, got $rcG5"
grep -qF -- "- Explicit null check is valid" < <(echo "$outG5") \
  && ok "(g5) explicit check:null rule still emitted" \
  || no "(g5) explicit check:null rule should remain valid"
# (g5b) and a null check renders as the literal "(none)" sentinel (the `(.check // "(none)")` branch).
grep -qF -- "check (data only, NOT executed by this reader): (none)" < <(echo "$outG5") \
  && ok "(g5b) null check renders as (none)" \
  || no "(g5b) null check should render as (none)"

# (g6) bad-category: non-string `category` → SKIPPED; valid sibling survives. (validation branch)
RG6="$(new_repo)"
seed_rules_file "$RG6" "g6.json" '[
  {"id":"g6-bad","category":123,"statement":"non-string category","enforcement":"advisory","check":null,"provenance":{"source":"test"}},
  {"id":"g6-good","category":"safety","statement":"Valid sibling g6 survives","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outG6="$(run_reader "$RG6")"; rcG6=$?
[ "$rcG6" -eq 0 ] && ok "(g6 bad category) exits 0" || no "expected exit 0, got $rcG6"
grep -qF -- "- Valid sibling g6 survives" < <(echo "$outG6") && ! grep -qF "non-string category" < <(echo "$outG6") \
  && ok "(g6) non-string-category object SKIPPED, valid sibling emitted" \
  || no "(g6) bad-category skip incorrect"

# (g7) bad-provenance: non-object `provenance` → SKIPPED; valid sibling survives. (validation branch)
RG7="$(new_repo)"
seed_rules_file "$RG7" "g7.json" '[
  {"id":"g7-bad","category":"safety","statement":"string provenance not object","enforcement":"advisory","check":null,"provenance":"oops"},
  {"id":"g7-good","category":"safety","statement":"Valid sibling g7 survives","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outG7="$(run_reader "$RG7")"; rcG7=$?
[ "$rcG7" -eq 0 ] && ok "(g7 bad provenance) exits 0" || no "expected exit 0, got $rcG7"
grep -qF -- "- Valid sibling g7 survives" < <(echo "$outG7") && ! grep -qF "string provenance not object" < <(echo "$outG7") \
  && ok "(g7) non-object-provenance object SKIPPED, valid sibling emitted" \
  || no "(g7) bad-provenance skip incorrect"

# (g8) present-but-non-string `check` (e.g. a number) → SKIPPED via the bad-check elif. Distinct from
# g4 (missing key) and g5 (explicit null): here the key is present but neither string nor null.
RG8="$(new_repo)"
seed_rules_file "$RG8" "g8.json" '[
  {"id":"g8-bad","category":"safety","statement":"numeric check is invalid","enforcement":"advisory","check":123,"provenance":{"source":"test"}},
  {"id":"g8-good","category":"safety","statement":"Valid sibling g8 survives","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outG8="$(run_reader "$RG8")"; rcG8=$?
[ "$rcG8" -eq 0 ] && ok "(g8 non-string check) exits 0" || no "expected exit 0, got $rcG8"
grep -qF -- "- Valid sibling g8 survives" < <(echo "$outG8") && ! grep -qF "numeric check is invalid" < <(echo "$outG8") \
  && ok "(g8) non-string-check object SKIPPED, valid sibling emitted" \
  || no "(g8) bad-check (non-string) skip incorrect"

# (g9) non-object array element (null / scalar inside the array) → SKIPPED via the not-an-object
# branch; a valid object sibling in the same array still emits.
RG9="$(new_repo)"
seed_rules_file "$RG9" "g9.json" '[
  null,
  42,
  {"id":"g9-good","category":"safety","statement":"Valid object among non-object elements","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outG9="$(run_reader "$RG9")"; rcG9=$?
[ "$rcG9" -eq 0 ] && ok "(g9 non-object element) exits 0" || no "expected exit 0, got $rcG9"
grep -qF -- "- Valid object among non-object elements" < <(echo "$outG9") \
  && ok "(g9) non-object array elements SKIPPED, valid object sibling emitted" \
  || no "(g9) not-an-object handling incorrect"

# (g10) CROSS-FILE first-seen-id dedup: the SAME id appears in two files; LC_ALL=C path-sort means the
# alphabetically-earlier filename wins. "aaa.json" sorts before "zzz.json", so aaa's statement emits
# and zzz's same-id statement is dropped — proving the dedup spans files, not just within one array.
RG10="$(new_repo)"
seed_rules_file "$RG10" "zzz.json" '[
  {"id":"crossdup","category":"safety","statement":"From zzz — should be DROPPED (later in path sort)","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
seed_rules_file "$RG10" "aaa.json" '[
  {"id":"crossdup","category":"safety","statement":"From aaa — first-seen across files WINS","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outG10="$(run_reader "$RG10")"; rcG10=$?
[ "$rcG10" -eq 0 ] && ok "(g10 cross-file dup) exits 0" || no "expected exit 0, got $rcG10"
if grep -qF -- "- From aaa — first-seen across files WINS" < <(echo "$outG10") \
   && ! grep -qF "From zzz" < <(echo "$outG10"); then
  ok "(g10) cross-file duplicate id: LC_ALL=C path-sort first-file wins, later file's dup SKIPPED"
else
  no "(g10) cross-file dedup incorrect — earlier-path file must win"
fi

# ============================================================================
echo "== (h) deterministic ordering: multi-rule fixture run twice ⇒ byte-identical stdout =="
RH="$(new_repo)"
# Spread across multiple files + unsorted categories/ids to exercise the sort_by([category,id]) path.
seed_rules_file "$RH" "z-file.json" '[
  {"id":"zeta","category":"zoning","statement":"Zeta rule","enforcement":"advisory","check":null,"provenance":{"source":"test"}},
  {"id":"alpha","category":"access","statement":"Alpha rule","enforcement":"must","check":"echo a","provenance":{"source":"test"}}
]'
seed_rules_file "$RH" "a-file.json" '[
  {"id":"mid","category":"middleware","statement":"Mid rule","enforcement":"advisory","check":null,"provenance":{"source":"test"}},
  {"id":"beta","category":"access","statement":"Beta rule","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outH1="$(run_reader "$RH")"; rcH1=$?
outH2="$(run_reader "$RH")"; rcH2=$?
[ "$rcH1" -eq 0 ] && [ "$rcH2" -eq 0 ] && ok "(ordering) both runs exit 0" || no "expected exit 0 on both runs ($rcH1/$rcH2)"
if [ "$outH1" = "$outH2" ]; then
  ok "stdout byte-identical across two runs (deterministic order)"
else
  no "stdout differs across runs (non-deterministic ordering)"
fi
# Sanity: all four valid rules are present in the deterministic output.
n_rules="$(printf '%s\n' "$outH1" | grep -cE '^- ')"
[ "$n_rules" -eq 4 ] && ok "(ordering) all 4 valid rules rendered" || no "(ordering) expected 4 rules, got $n_rules"
# Assert the EXPECTED sort_by([category,id]) order, not just determinism: categories access(alpha,beta),
# middleware(mid), zoning(zeta) → alpha, beta, mid, zeta. Extract the statement-bearing rule lines
# (the "- <statement>" header line of each rule; the [MUST] flag prefixes alpha) in order.
order="$(printf '%s\n' "$outH1" | grep -E '^- ' | sed -E 's/^- (\[MUST\] )?//' | tr '\n' '|')"
[ "$order" = "Alpha rule|Beta rule|Mid rule|Zeta rule|" ] \
  && ok "(ordering) rules emitted in sort_by([category,id]) order (alpha,beta,mid,zeta)" \
  || no "(ordering) wrong order: got [$order], expected [Alpha rule|Beta rule|Mid rule|Zeta rule|]"

# ============================================================================
echo "== (i) SUPERSESSION (curation/anti-rot ST-1) — single-hop, non-transitive, demote-never-crash =="

# (i1) a live rule's `supersedes` hides the rule it names (acceptance criterion #1, mechanical test).
RI1="$(new_repo)"
seed_rules_file "$RI1" "core.json" '[
  {"id":"i1-new","category":"safety","statement":"New replaces old","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i1-old"},
  {"id":"i1-old","category":"safety","statement":"Old rule hidden","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outI1="$(run_reader "$RI1")"; rcI1=$?
[ "$rcI1" -eq 0 ] && ok "(i1 supersession) exits 0" || no "(i1) expected exit 0, got $rcI1"
if grep -qF -- "- New replaces old" < <(echo "$outI1") && ! grep -qF "Old rule hidden" < <(echo "$outI1"); then
  ok "(i1) superseding rule visible, superseded target HIDDEN from reader output"
else
  no "(i1) supersession not honored: $outI1"
fi

# (i2) malformed `supersedes` shapes (non-string / wrong type / empty) are IGNORED — the carrying
# entry is still emitted, and (since the field is invalid) nothing is hidden by it.
RI2="$(new_repo)"
seed_rules_file "$RI2" "core.json" '[
  {"id":"i2-numeric","category":"safety","statement":"Numeric supersedes is ignored","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":42},
  {"id":"i2-object","category":"safety","statement":"Object supersedes is ignored","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":{"x":1}},
  {"id":"i2-empty","category":"safety","statement":"Empty-string supersedes is ignored","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":""},
  {"id":"i2-null","category":"safety","statement":"Explicit null supersedes is ignored","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":null}
]'
outI2="$(run_reader "$RI2")"; rcI2=$?
[ "$rcI2" -eq 0 ] && ok "(i2 malformed supersedes) exits 0" || no "(i2) expected exit 0, got $rcI2"
if grep -qF -- "- Numeric supersedes is ignored" < <(echo "$outI2") \
   && grep -qF -- "- Object supersedes is ignored" < <(echo "$outI2") \
   && grep -qF -- "- Empty-string supersedes is ignored" < <(echo "$outI2") \
   && grep -qF -- "- Explicit null supersedes is ignored" < <(echo "$outI2"); then
  ok "(i2) malformed supersedes (numeric/object/empty-string/null) all IGNORED — every carrier still emitted"
else
  no "(i2) a malformed-supersedes carrier was wrongly hidden/dropped: $outI2"
fi

# (i3) self-referential `supersedes` (an entry naming its own id) is IGNORED — still emitted.
RI3="$(new_repo)"
seed_rules_file "$RI3" "core.json" '[
  {"id":"i3-self","category":"safety","statement":"Self-referential supersedes is ignored","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i3-self"}
]'
outI3="$(run_reader "$RI3")"; rcI3=$?
[ "$rcI3" -eq 0 ] && ok "(i3 self-referential) exits 0" || no "(i3) expected exit 0, got $rcI3"
grep -qF -- "- Self-referential supersedes is ignored" < <(echo "$outI3") \
  && ok "(i3) self-referential supersedes IGNORED — entry still emitted, does not hide itself" \
  || no "(i3) self-referential supersedes wrongly hid its own entry: $outI3"

# (i4) dangling `supersedes` (names an id absent from the store entirely) is IGNORED — still emitted.
RI4="$(new_repo)"
seed_rules_file "$RI4" "core.json" '[
  {"id":"i4-dangling","category":"safety","statement":"Dangling supersedes is ignored","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"no-such-rule-id-anywhere"}
]'
outI4="$(run_reader "$RI4")"; rcI4=$?
[ "$rcI4" -eq 0 ] && ok "(i4 dangling target) exits 0" || no "(i4) expected exit 0, got $rcI4"
grep -qF -- "- Dangling supersedes is ignored" < <(echo "$outI4") \
  && ok "(i4) dangling supersedes IGNORED — carrying entry still emitted" \
  || no "(i4) dangling supersedes wrongly suppressed its carrier: $outI4"

# (i4b) dangling supersedes where the "target" is a REAL id but only inside a SKIPped/invalid object
# (never validation-survived) — still counts as dangling (target never entered the OK set), so the
# carrier is unaffected and still emitted; the invalid sibling stays dropped for its own reasons.
RI4B="$(new_repo)"
seed_rules_file "$RI4B" "core.json" '[
  {"id":"i4b-carrier","category":"safety","statement":"Points at an invalid, never-OK sibling","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i4b-invalid"},
  {"id":"i4b-invalid","category":"safety","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outI4B="$(run_reader "$RI4B")"; rcI4B=$?
[ "$rcI4B" -eq 0 ] && ok "(i4b dangling-via-invalid-target) exits 0" || no "(i4b) expected exit 0, got $rcI4B"
grep -qF -- "- Points at an invalid, never-OK sibling" < <(echo "$outI4B") \
  && ok "(i4b) supersedes targeting a never-OK (SKIPped) sibling is dangling — carrier still emitted" \
  || no "(i4b) carrier wrongly suppressed when its target never validation-survived: $outI4B"

# (i5) mutually-cyclic supersedes (A supersedes B AND B supersedes A) is IGNORED on BOTH sides — BOTH
# entries stay visible. Proves single-hop non-transitivity: hiding both halves of a 2-cycle would
# silently drop two rules from one misconfiguration, contradicting the fail-safe "read it anyway,
# never hide it" default (the pinned contract explicitly lists "cyclic" alongside malformed/self-ref/
# dangling as an IGNORED shape).
RI5="$(new_repo)"
seed_rules_file "$RI5" "core.json" '[
  {"id":"i5-a","category":"safety","statement":"Cycle member A stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i5-b"},
  {"id":"i5-b","category":"safety","statement":"Cycle member B stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i5-a"}
]'
outI5="$(run_reader "$RI5")"; rcI5=$?
[ "$rcI5" -eq 0 ] && ok "(i5 mutual cycle) exits 0" || no "(i5) expected exit 0, got $rcI5"
if grep -qF -- "- Cycle member A stays visible" < <(echo "$outI5") \
   && grep -qF -- "- Cycle member B stays visible" < <(echo "$outI5"); then
  ok "(i5) mutually-cyclic supersedes IGNORED on both sides — BOTH entries remain visible (single-hop, non-transitive)"
else
  no "(i5) a mutual-cycle member was wrongly hidden: $outI5"
fi

# (i6) non-cyclic one-way chain (A supersedes B, and B — independently — supersedes C) hides BOTH B
# and C: each live rule's own supersedes is applied independently (no transitive "chase" needed for
# this to happen — it falls out of evaluating every live rule's own edge once, not from A reaching
# through B to C).
RI6="$(new_repo)"
seed_rules_file "$RI6" "core.json" '[
  {"id":"i6-a","category":"safety","statement":"Chain head A stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i6-b"},
  {"id":"i6-b","category":"safety","statement":"Chain middle B is hidden by A","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i6-c"},
  {"id":"i6-c","category":"safety","statement":"Chain tail C is hidden by B","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outI6="$(run_reader "$RI6")"; rcI6=$?
[ "$rcI6" -eq 0 ] && ok "(i6 one-way chain) exits 0" || no "(i6) expected exit 0, got $rcI6"
if grep -qF -- "- Chain head A stays visible" < <(echo "$outI6") \
   && ! grep -qF "Chain middle B is hidden by A" < <(echo "$outI6") \
   && ! grep -qF "Chain tail C is hidden by B" < <(echo "$outI6"); then
  ok "(i6) chain head A visible; B (hidden by A) and C (hidden by B) both absent"
else
  no "(i6) one-way chain hiding incorrect: $outI6"
fi

# (i7) n=3 cycle (A supersedes B, B supersedes C, C supersedes A) — bot-review HIGH-1 regression:
# the pre-fix pairwise-mutual-only check special-cased ONLY a 2-node A<->B cycle, so every member of
# a 3-node cycle had a live "incoming hider" and ALL THREE were silently hidden (0 visible). The fix
# generalizes to a full-graph (functional-graph walk) cycle detection: ALL THREE must stay VISIBLE.
RI7="$(new_repo)"
seed_rules_file "$RI7" "core.json" '[
  {"id":"i7-a","category":"safety","statement":"3-cycle member A stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i7-b"},
  {"id":"i7-b","category":"safety","statement":"3-cycle member B stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i7-c"},
  {"id":"i7-c","category":"safety","statement":"3-cycle member C stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i7-a"}
]'
outI7="$(run_reader "$RI7")"; rcI7=$?
[ "$rcI7" -eq 0 ] && ok "(i7 n=3 cycle) exits 0" || no "(i7) expected exit 0, got $rcI7"
if grep -qF -- "- 3-cycle member A stays visible" < <(echo "$outI7") \
   && grep -qF -- "- 3-cycle member B stays visible" < <(echo "$outI7") \
   && grep -qF -- "- 3-cycle member C stays visible" < <(echo "$outI7"); then
  ok "(i7) n=3 cycle: ALL THREE members stay VISIBLE (generalized cycle detection, not pairwise-only)"
else
  no "(i7) n=3 cycle wrongly hid one or more members (0-visible regression): $outI7"
fi

# (i8) n=4 cycle (A->B->C->D->A) — same generalization, one size up.
RI8="$(new_repo)"
seed_rules_file "$RI8" "core.json" '[
  {"id":"i8-a","category":"safety","statement":"4-cycle member A stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i8-b"},
  {"id":"i8-b","category":"safety","statement":"4-cycle member B stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i8-c"},
  {"id":"i8-c","category":"safety","statement":"4-cycle member C stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i8-d"},
  {"id":"i8-d","category":"safety","statement":"4-cycle member D stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i8-a"}
]'
outI8="$(run_reader "$RI8")"; rcI8=$?
[ "$rcI8" -eq 0 ] && ok "(i8 n=4 cycle) exits 0" || no "(i8) expected exit 0, got $rcI8"
if grep -qF -- "- 4-cycle member A stays visible" < <(echo "$outI8") \
   && grep -qF -- "- 4-cycle member B stays visible" < <(echo "$outI8") \
   && grep -qF -- "- 4-cycle member C stays visible" < <(echo "$outI8") \
   && grep -qF -- "- 4-cycle member D stays visible" < <(echo "$outI8"); then
  ok "(i8) n=4 cycle: ALL FOUR members stay VISIBLE (generalized cycle detection)"
else
  no "(i8) n=4 cycle wrongly hid one or more members: $outI8"
fi

# (i9) cycle-plus-tail: D supersedes A, where A->B->C->A is itself a 3-cycle. D is OUTSIDE the
# cycle (nothing points back to D), so D's edge is an ORDINARY live single-hop hider — D still
# hides A exactly as a normal supersession would. Only the cycle's OWN internal edges (A->B, B->C,
# C->A) are dropped, so B and C (which have no OTHER live hider) remain visible, while A is hidden
# by D specifically (not by the cycle) and D itself is visible (nothing supersedes D).
RI9="$(new_repo)"
seed_rules_file "$RI9" "core.json" '[
  {"id":"i9-a","category":"safety","statement":"Cycle-plus-tail member A hidden by external D","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i9-b"},
  {"id":"i9-b","category":"safety","statement":"Cycle-plus-tail member B stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i9-c"},
  {"id":"i9-c","category":"safety","statement":"Cycle-plus-tail member C stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i9-a"},
  {"id":"i9-d","category":"safety","statement":"Cycle-plus-tail external D stays visible","enforcement":"advisory","check":null,"provenance":{"source":"test"},"supersedes":"i9-a"}
]'
outI9="$(run_reader "$RI9")"; rcI9=$?
[ "$rcI9" -eq 0 ] && ok "(i9 cycle-plus-tail) exits 0" || no "(i9) expected exit 0, got $rcI9"
if ! grep -qF "Cycle-plus-tail member A hidden by external D" < <(echo "$outI9") \
   && grep -qF -- "- Cycle-plus-tail member B stays visible" < <(echo "$outI9") \
   && grep -qF -- "- Cycle-plus-tail member C stays visible" < <(echo "$outI9") \
   && grep -qF -- "- Cycle-plus-tail external D stays visible" < <(echo "$outI9"); then
  ok "(i9) cycle-plus-tail: A hidden by external D (ordinary single-hop); B, C, D all visible"
else
  no "(i9) cycle-plus-tail behaved insanely: $outI9"
fi

# ============================================================================
echo "== (j) PATH ROUTING (applies_to) — the positional args are a REAL filter =="

# One fixture store exercising every routing shape at once. Categories are prefixed a-/b-/... only to
# make the sort_by([category,id]) order predictable while reading failures.
seed_routing_store() {
  seed_rules_file "$1" "routing.json" '[
    {"id":"j-scoped","category":"a-scoped","statement":"Scoped to the scripts dir","enforcement":"must","check":"echo s","provenance":{"source":"test"},"applies_to":["loomwright/scripts/*"]},
    {"id":"j-null","category":"b-null","statement":"Explicit null applies_to is repo-wide","enforcement":"advisory","check":null,"provenance":{"source":"test"},"applies_to":null},
    {"id":"j-absent","category":"c-absent","statement":"Absent applies_to key is repo-wide","enforcement":"advisory","check":null,"provenance":{"source":"test"}},
    {"id":"j-nonarray","category":"d-nonarray","statement":"Non-array applies_to fails open","enforcement":"advisory","check":null,"provenance":{"source":"test"},"applies_to":"loomwright/scripts/*"},
    {"id":"j-emptyarr","category":"e-emptyarr","statement":"Empty-array applies_to fails open","enforcement":"advisory","check":null,"provenance":{"source":"test"},"applies_to":[]},
    {"id":"j-nonstr","category":"f-nonstr","statement":"Non-string element fails open","enforcement":"advisory","check":null,"provenance":{"source":"test"},"applies_to":["loomwright/scripts/*",42]},
    {"id":"j-docs","category":"g-docs","statement":"Scoped to docs and markdown","enforcement":"advisory","check":null,"provenance":{"source":"test"},"applies_to":["docs/**","*.md"]}
  ]'
}
RJ="$(new_repo)"; seed_routing_store "$RJ"

# (j1) MATCH emits; NON-MATCH is ABSENT from stdout. The absence half is the load-bearing assertion —
# it is the ONLY one that can distinguish real routing from the pre-routing "emit everything" reader.
# (Case (l) below proves that empirically by mutation.)
outJ1a="$(run_reader_args "$RJ" loomwright/scripts/read-rules.sh)"; rcJ1a=$?
[ "$rcJ1a" -eq 0 ] && ok "(j1 match) exits 0" || no "(j1) expected exit 0, got $rcJ1a"
grep -qF -- "- [MUST] Scoped to the scripts dir" < <(echo "$outJ1a") \
  && ok "(j1) MATCH: a rule scoped to loomwright/scripts/* IS emitted for a script path" \
  || no "(j1) matching rule was not emitted: $outJ1a"
if grep -qF "Scoped to docs and markdown" < <(echo "$outJ1a"); then
  no "(j1) NON-MATCH: a docs-scoped rule leaked into a scripts-only call"
else
  ok "(j1) NON-MATCH: the docs-scoped rule is ABSENT from stdout (asserted by absence)"
fi
# ...and the mirror direction, so neither result is an artifact of one particular path set.
outJ1b="$(run_reader_args "$RJ" docs/architecture.md)"
if grep -qF -- "- Scoped to docs and markdown" < <(echo "$outJ1b") \
   && ! grep -qF "Scoped to the scripts dir" < <(echo "$outJ1b"); then
  ok "(j1 mirror) docs path emits the docs-scoped rule and the scripts-scoped rule is ABSENT"
else
  no "(j1 mirror) routing is not symmetric: $outJ1b"
fi

# (j2) `applies_to: null` AND an absent key are BOTH repo-wide — emitted for any path set. This is the
# no-regression guard for the store's repo-wide rule (applies_to: null in .agent/rules/process.json).
for want in "Explicit null applies_to is repo-wide" "Absent applies_to key is repo-wide"; do
  if grep -qF -- "- $want" < <(echo "$outJ1a") && grep -qF -- "- $want" < <(echo "$outJ1b"); then
    ok "(j2) repo-wide rule emitted for BOTH unrelated path sets: $want"
  else
    no "(j2) repo-wide rule was wrongly filtered: $want"
  fi
done

# (j3) FAIL OPEN on every malformed shape — the rule is emitted ANYWAY for a path set it could never
# have matched, exit stays 0, and the diagnostics do NOT reach stdout (they go to stderr + memory.log).
outJ3="$(run_reader_args "$RJ" totally/unrelated/path.txt)"; rcJ3=$?
[ "$rcJ3" -eq 0 ] && ok "(j3 fail-open) exits 0" || no "(j3) expected exit 0, got $rcJ3"
for want in "Non-array applies_to fails open" "Empty-array applies_to fails open" "Non-string element fails open"; do
  grep -qF -- "- $want" < <(echo "$outJ3") \
    && ok "(j3) malformed applies_to fails OPEN (rule still emitted): $want" \
    || no "(j3) malformed applies_to failed CLOSED (rule suppressed): $want"
done
# Both well-formed scoped rules must be gone for this unrelated path — proving (j3) is not just
# "everything is emitted".
if grep -qF "Scoped to the scripts dir" < <(echo "$outJ3") || grep -qF "Scoped to docs and markdown" < <(echo "$outJ3"); then
  no "(j3) a well-formed scoped rule leaked into an unrelated-path call"
else
  ok "(j3) both well-formed scoped rules ABSENT for an unrelated path (fail-open is not blanket-emit)"
fi
# The fail-open diagnostic must NOT be on stdout. stdout carries only the banner + rule bullets.
if grep -qiE 'fail-OPEN|malformed or empty applies_to' < <(echo "$outJ3"); then
  no "(j3) a fail-open diagnostic leaked onto STDOUT"
else
  ok "(j3) no fail-open diagnostic on stdout (diagnostics are stderr + memory.log only)"
fi
# ...and it IS present on stderr (so the fail-open is observable, not silent).
errJ3="$( ( cd "$RJ" && bash "$READER" totally/unrelated/path.txt ) 2>&1 >/dev/null )"
grep -qF "malformed or empty applies_to on id=j-nonarray" < <(echo "$errJ3") \
  && ok "(j3) fail-open diagnostic IS emitted on stderr (observable, not silent)" \
  || no "(j3) fail-open diagnostic missing from stderr: $errJ3"

# (j4) THE NO-ARG CALL — the exact shape rules_nudge() uses at scripts/session-resume.sh:1033
# [pins: `bash "$reader"`] (zero positional args; the pin is verified by
# test-citation-drift.sh, which re-derives the line from the file rather than trusting the
# number). Zero touched paths is an ABSENCE OF SCOPE, not a negative match, so EVERY valid
# rule must still be emitted. If this ever regressed, rules_nudge() would start telling repos that HAVE
# house rules that they have none — a CLAUDE.md-pinned firing surface (job Risk R1 / AC4).
outJ4="$(run_reader "$RJ")"; rcJ4=$?
[ "$rcJ4" -eq 0 ] && ok "(j4 no-arg) exits 0" || no "(j4) expected exit 0, got $rcJ4"
nJ4="$(printf '%s\n' "$outJ4" | grep -cE '^- ')"
[ "$nJ4" -eq 7 ] \
  && ok "(j4) NO-ARG call stays REPO-WIDE: all 7 valid rules emitted (session-resume nudge stays quiet)" \
  || no "(j4) no-arg call emitted $nJ4 rules, expected all 7 — session-resume.sh's nudge would misfire"
[ -n "$outJ4" ] \
  && ok "(j4) NO-ARG stdout is NON-EMPTY for a store that has rules (the nudge gates on emptiness)" \
  || no "(j4) NO-ARG stdout was EMPTY — rules_nudge would fire on a repo that HAS rules"

# (j4b) CITATION-DRIFT GUARD — RETIRED HERE, GENERALISED into scripts/test-citation-drift.sh.
#
# The narrow version policed exactly one shape: `session-resume.sh:<N>` citations under
# loomwright/scripts that also said "no-arg" on the same line. That scoping is why it MISSED the
# sibling instance in the same PR — add-rule.sh's `--applies-to` comment cited the `category`
# traversal reject as `(:245+)` when the guard was at :274 — and it could say nothing at all
# about the ~35 other numeric citations elsewhere in the repo. Twelve of those turned out to
# have already rotted; the generalised guard found them on its first run and they were all
# corrected in the same change (the CHANGELOG entry lists them, with their old and new lines).
#
# Coverage is not lost by deleting it: the citation this file and read-rules.sh make of the
# no-arg call now carries an explicit `[pins: \`bash "$reader"\`]` anchor, which
# test-citation-drift.sh check (B) verifies by re-deriving the line from session-resume.sh —
# the same mechanism, applied to every live surface instead of one file and one keyword.

# (j7) THE ONE-EMPTY-STRING CALL — not a shape any current seam produces (the live callers pass paths
# as SEPARATE positional arguments, or make the no-arg call), but the degenerate shape a future caller
# quoting a possibly-empty command substitution could easily produce: e.g.
# `bash read-rules.sh "$(git diff --name-only "$BASE"...HEAD)"` yields exactly ONE EMPTY
# argument on an empty (or failed) diff. `$# = 1`, but the scope is still ABSENT, so this must behave
# IDENTICALLY to (j4): every valid rule emitted. Guarding on `$#` instead of the non-empty count
# routed every scoped rule out and falsified skills/self-heal-advisory/SKILL.md's promise that "an
# EMPTY path set ... emits repo-wide — so a degraded/empty diff can never silently suppress the house
# rules."
outJ7="$(run_reader_args "$RJ" "")"; rcJ7=$?
[ "$rcJ7" -eq 0 ] && ok "(j7 empty-string arg) exits 0" || no "(j7) expected exit 0, got $rcJ7"
nJ7="$(printf '%s\n' "$outJ7" | grep -cE '^- ')"
[ "$nJ7" -eq 7 ] \
  && ok "(j7) ONE EMPTY-STRING arg stays REPO-WIDE: all 7 valid rules emitted (same as the no-arg call)" \
  || no "(j7) empty-string arg emitted $nJ7 rules, expected all 7 — a degraded diff silently suppressed the scoped rules"
[ -n "$outJ7" ] \
  && ok "(j7) EMPTY-STRING-arg stdout is NON-EMPTY for a store that has rules" \
  || no "(j7) EMPTY-STRING-arg stdout was EMPTY — rules_nudge would fire on a repo that HAS rules"

# (j5) EVERY rule routed out ⇒ EMPTY stdout: no banner, no sentinel, exit 0 — identical to the
# "no valid rules" shape, so machine consumers can keep gating on non-empty stdout (AC6).
RJ5="$(new_repo)"
seed_rules_file "$RJ5" "only-scoped.json" '[
  {"id":"j5-only","category":"z","statement":"The only rule, scoped to src","enforcement":"advisory","check":null,"provenance":{"source":"test"},"applies_to":["src/*"]}
]'
outJ5="$(run_reader_args "$RJ5" docs/readme.md)"; rcJ5=$?
[ "$rcJ5" -eq 0 ] && ok "(j5 all-routed-out) exits 0" || no "(j5) expected exit 0, got $rcJ5"
[ -z "$outJ5" ] \
  && ok "(j5) all-routed-out ⇒ EMPTY stdout (no banner, no sentinel)" \
  || no "(j5) expected empty stdout when nothing routes in; got: $outJ5"
# ...and the SAME store with no args still emits it (the two halves of the same contract).
outJ5b="$(run_reader "$RJ5")"
grep -qF -- "- The only rule, scoped to src" < <(echo "$outJ5b") \
  && ok "(j5) the same scoped-only store is NON-EMPTY on the no-arg call" \
  || no "(j5) scoped-only store went empty on the no-arg call — nudge regression"

# (j6) `case`-glob semantics, pinned because they are NOT .gitignore semantics (job Risk R2 / AC8):
# `*` and `**` are EQUIVALENT in a bash `case` and BOTH cross `/`.
outJ6a="$(run_reader_args "$RJ" loomwright/scripts/nested/deep/file.sh)"
grep -qF -- "- [MUST] Scoped to the scripts dir" < <(echo "$outJ6a") \
  && ok "(j6) a single \`*\` CROSSES \`/\` (loomwright/scripts/* matched a nested path — NOT gitignore semantics)" \
  || no "(j6) case-glob \`*\` failed to cross \`/\`; the documented semantics drifted"
outJ6b="$(run_reader_args "$RJ" docs/a/b/c.md)"
grep -qF -- "- Scoped to docs and markdown" < <(echo "$outJ6b") \
  && ok "(j6) \`**\` behaves as \`*\` and crosses \`/\` too (docs/** matched docs/a/b/c.md)" \
  || no "(j6) \`**\` did not match a nested docs path"

# (j8) PARTIALLY-EMPTY array (`["", "docs/*"]`) — the one routing branch the reader documents as an
# explicit DECISION rather than a fail-open: the empty entries are DROPPED, the rule routes on the
# SURVIVORS, and NO WARN fires (the fail-open WARN only trips when the WHOLE cell neutralizes to "").
# Pinned here because a doc-only claim is exactly the defect class this file exists to catch: without
# these three assertions, a future `route_spec` that fails the whole array OPEN on any empty entry
# (i.e. treats `["", "docs/*"]` like `[]`) would still pass every other (j) case. The no-WARN half is
# asserted explicitly — that is the half the docstring calls a decision, and silence is the claim.
# Reachable only by hand-editing a rule file: add-rule.sh rejects empty/whitespace-only patterns.
RJ8="$(new_repo)"
seed_rules_file "$RJ8" "mixed.json" '[
  {"id":"j8-mixed","category":"a","statement":"Mixed array routes on the surviving pattern","enforcement":"advisory","check":null,"provenance":{"source":"test"},"applies_to":["","docs/*"]},
  {"id":"j8-wide","category":"b","statement":"Mixed-case repo-wide control","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
# (j8a) EMITTED for a path matching the surviving pattern.
outJ8a="$(run_reader_args "$RJ8" docs/guide.md)"; rcJ8a=$?
[ "$rcJ8a" -eq 0 ] && ok "(j8 mixed-array) exits 0" || no "(j8) expected exit 0, got $rcJ8a"
grep -qF -- "- Mixed array routes on the surviving pattern" < <(echo "$outJ8a") \
  && ok "(j8) MIXED \`[\"\", \"docs/*\"]\`: EMITTED for a docs path (empties dropped, routes on survivors)" \
  || no "(j8) mixed-array rule was not emitted for a matching docs path: $outJ8a"
# (j8b) ABSENT for a non-matching path — i.e. the empty entry did NOT collapse the cell to fail-open.
outJ8b="$(run_reader_args "$RJ8" src/app.ts)"
grep -qF -- "- Mixed-case repo-wide control" < <(echo "$outJ8b") \
  && ok "(j8) the repo-wide control IS emitted for the non-docs path (reader is alive)" \
  || no "(j8) repo-wide control missing — the non-match assertion below would be vacuous: $outJ8b"
if grep -qF "Mixed array routes on the surviving pattern" < <(echo "$outJ8b"); then
  no "(j8) FAIL-OPEN REGRESSION: a partially-empty applies_to leaked repo-wide (should route like [\"docs/*\"])"
else
  ok "(j8) MIXED array: ABSENT for a non-docs path (partial emptiness does NOT fail the cell OPEN)"
fi
# (j8c) NO WARN — the documented-silence half. Checked on BOTH calls, since the WARN channel runs
# before routing and would fire regardless of which path set was passed.
errJ8a="$( ( cd "$RJ8" && bash "$READER" docs/guide.md ) 2>&1 >/dev/null )"
errJ8b="$( ( cd "$RJ8" && bash "$READER" src/app.ts   ) 2>&1 >/dev/null )"
if grep -qF "applies_to on id=j8-mixed" < <(printf '%s\n%s\n' "$errJ8a" "$errJ8b"); then
  no "(j8) a WARN diagnostic fired for the partially-empty array — the docstring calls this SILENT"
else
  ok "(j8) NO WARN diagnostic for the partially-empty array (silence is the documented decision)"
fi

# (j9) EMPTY-STRING arg MIXED WITH A REAL PATH — the one combination of the reader's filter-then-count
# logic that nothing else asserts: (j4) is zero args, (j7) is one empty arg, (j1) is real paths only.
# The contract is that the empty is FILTERED and the surviving real path still ROUTES — i.e. `'' +
# docs/architecture.md` must be indistinguishable from `docs/architecture.md` alone. A guard that
# bailed to fail-OPEN whenever ANY arg was empty (instead of filtering then counting) would leak every
# scoped rule here while still passing (j1), (j4) and (j7).
outJ9="$(run_reader_args "$RJ" "" docs/architecture.md)"; rcJ9=$?
[ "$rcJ9" -eq 0 ] && ok "(j9 mixed empty+real arg) exits 0" || no "(j9) expected exit 0, got $rcJ9"
# LIVENESS CONTROL — the docs-scoped rule must be PRESENT, so the absence assertion below cannot pass
# vacuously on an empty/broken stdout.
grep -qF -- "- Scoped to docs and markdown" < <(echo "$outJ9") \
  && ok "(j9) LIVENESS: the docs-scoped rule IS emitted (the empty arg was filtered, routing still ran)" \
  || no "(j9) docs-scoped rule missing — the absence assertion below would be vacuous: $outJ9"
if grep -qF "Scoped to the scripts dir" < <(echo "$outJ9"); then
  no "(j9) FAIL-OPEN REGRESSION: a scripts-scoped rule leaked when '' was mixed with a docs path"
else
  ok "(j9) a rule scoped ELSEWHERE stays ABSENT (mixing '' in does not degrade to a repo-wide call)"
fi
# ...and byte-identical to the same call WITHOUT the empty arg — the strongest form of the claim.
outJ9b="$(run_reader_args "$RJ" docs/architecture.md)"
[ "$outJ9" = "$outJ9b" ] \
  && ok "(j9) output is IDENTICAL to passing the real path alone (empty args are inert)" \
  || no "(j9) '' + docs/architecture.md differed from docs/architecture.md alone"

# ============================================================================
echo "== (k) ROUTING x SUPERSESSION ORDER — a routed-out rule must not resurrect its predecessor =="
# k-new supersedes k-old, but k-new is scoped to src/ while k-old is repo-wide. Calling with a DOCS
# path routes k-new out. The pinned order is validate/dedup -> SUPERSESSION -> ROUTING, so k-old stays
# retired: supersession is a property of the STORE, not of the caller's diff. Reversing the order
# would make a retired rule reappear on exactly the calls its replacement does not cover.
RK="$(new_repo)"
seed_rules_file "$RK" "order.json" '[
  {"id":"k-new","category":"k","statement":"NEW rule, scoped to src","enforcement":"advisory","check":null,"provenance":{"source":"test"},"applies_to":["src/*"],"supersedes":"k-old"},
  {"id":"k-old","category":"k","statement":"OLD retired rule must stay retired","enforcement":"advisory","check":null,"provenance":{"source":"test"}}
]'
outK1="$(run_reader_args "$RK" docs/guide.md)"; rcK1=$?
[ "$rcK1" -eq 0 ] && ok "(k) exits 0" || no "(k) expected exit 0, got $rcK1"
if grep -qF "OLD retired rule must stay retired" < <(echo "$outK1"); then
  no "(k) ORDER REGRESSION: routing ran before supersession — the retired rule RESURRECTED"
else
  ok "(k) a rule routed out of this call does NOT resurrect the rule it supersedes"
fi
[ -z "$outK1" ] && ok "(k) both rules absent for the docs path (new routed out, old still superseded)" \
                || no "(k) unexpected output for the docs path: $outK1"
# Sanity in the other two directions: the replacement IS emitted for an in-scope path and for no-args,
# and in BOTH cases the superseded rule stays hidden.
outK2="$(run_reader_args "$RK" src/main.ts)"
if grep -qF -- "- NEW rule, scoped to src" < <(echo "$outK2") && ! grep -qF "OLD retired" < <(echo "$outK2"); then
  ok "(k) in-scope path: replacement emitted, superseded rule still hidden"
else
  no "(k) in-scope path behaved unexpectedly: $outK2"
fi
outK3="$(run_reader "$RK")"
if grep -qF -- "- NEW rule, scoped to src" < <(echo "$outK3") && ! grep -qF "OLD retired" < <(echo "$outK3"); then
  ok "(k) no-arg call: replacement emitted repo-wide, superseded rule still hidden"
else
  no "(k) no-arg call behaved unexpectedly: $outK3"
fi

# ============================================================================
echo "== (l) MUTATION CONTROL — (j1)'s absence assertion must FAIL against a bypassed filter =="
# Job Risk R3: "a test asserting only 'rule is emitted' passes identically against today's no-op
# reader." Emission assertions are therefore not evidence; only the ABSENCE assertion in (j1) is. This
# case proves that absence assertion is load-bearing by MUTATING the reader — replacing the routing
# predicate call with `true` (which ignores its args and always succeeds) — and showing that (j1)'s
# assertion then fails. No `sed -i` (BSD needs `-i ''`, GNU does not); we sed to a NEW file.
MUTANT="$ROOT/read-rules.mutant.sh"
sed 's/rule_applies "$route_spec_cell"/true "$route_spec_cell"/' "$READER" > "$MUTANT" 2>/dev/null
# Guard against a VACUOUS mutation control: if the sed matched nothing (the call site was renamed),
# the mutant would be byte-identical to the reader and the "control" would prove nothing.
if [ -s "$MUTANT" ] && ! cmp -s "$MUTANT" "$READER"; then
  ok "(l) mutation applied — the mutant differs from the reader (control is not vacuous)"
  mut_out="$( cd "$RJ" && bash "$MUTANT" loomwright/scripts/read-rules.sh 2>/dev/null )"
  # THE CONTROL: under the bypassed filter the docs-scoped rule leaks in, so (j1)'s absence assertion
  # ("Scoped to docs and markdown" NOT in stdout) is FALSE here. If it were still true, (j1) would be
  # passing for some reason other than the routing filter.
  if grep -qF "Scoped to docs and markdown" < <(echo "$mut_out"); then
    ok "(l) CONTROL HELD: with routing bypassed the non-match rule LEAKS IN ⇒ (j1)'s absence assertion FAILS as required"
  else
    no "(l) CONTROL BROKEN: (j1)'s absence assertion still passes with routing bypassed — (j1) is VACUOUS"
  fi
  # And the mutant must still emit the matching rule, i.e. the mutation disabled ONLY the filter.
  grep -qF -- "- [MUST] Scoped to the scripts dir" < <(echo "$mut_out") \
    && ok "(l) the mutation disabled only the routing filter (the reader otherwise still works)" \
    || no "(l) the mutant is broken beyond the filter — the control would be meaningless"
else
  no "(l) mutation control could not be applied (sed matched nothing?) — routing tests are UNPROVEN"
fi

# ---------------------------------------------------------------------------------------------------
# (w) --with-ids (plan-time-rule-routing AC1). The flag adds `  - id:` + `  - enforcement:` lines per
#     rendered rule; WITHOUT it the output is BYTE-IDENTICAL to the pre-flag reader. The golden
#     baseline below is a HAND-WRITTEN heredoc of the pre-change reader's rendering (the flag-less
#     output shape as of origin/main) for this exact store + args, verified against that reader when
#     it was authored — it is not re-derived at test time, so a deliberate change to the flag-less
#     shape must update it by hand.
# ---------------------------------------------------------------------------------------------------
echo "== (w) --with-ids: opt-in id/enforcement lines; default output byte-identical to the hand-written pre-change baseline =="
RW="$(new_repo)"
seed_rules_file "$RW" "a.json" "[
  {\"id\":\"b-must\",\"category\":\"style\",\"statement\":\"Must thing\",\"enforcement\":\"must\",\"check\":\"true\",\"provenance\":{\"source\":\"t\"},\"applies_to\":[\"src/*\"]},
  {\"id\":\"a-adv\",\"category\":\"docs\",\"statement\":\"Advisory thing\",\"enforcement\":\"advisory\",\"check\":null,\"provenance\":{\"source\":\"t\"}}
]"
W_BASELINE="$ROOT/w-baseline.txt"
cat > "$W_BASELINE" <<'BASELINE_EOF'
## Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- Advisory thing
  - category: docs
  - check (data only, NOT executed by this reader): (none)
- [MUST] Must thing
  - category: style
  - check (data only, NOT executed by this reader): true
BASELINE_EOF
W_PLAIN="$ROOT/w-plain.txt"
run_reader_args "$RW" src/x.sh > "$W_PLAIN" 2>/dev/null; rcW=$?
[ "$rcW" -eq 0 ] && [ -s "$W_PLAIN" ] && ok "(w1) the flag-less reader still emits and exits 0" \
  || no "(w1) flag-less reader rc=$rcW or empty"
if diff "$W_BASELINE" "$W_PLAIN" >/dev/null 2>&1; then
  ok "(w2) flag-less output is BYTE-IDENTICAL to the hand-written pre-change baseline (diff clean)"
else
  no "(w2) flag-less output drifted from the pre-change baseline: $(diff "$W_BASELINE" "$W_PLAIN" 2>&1 | head -5)"
fi
W_IDS="$(run_reader_args "$RW" --with-ids src/x.sh 2>/dev/null)"; rcWI=$?
[ "$rcWI" -eq 0 ] && ok "(w3) --with-ids exits 0" || no "(w3) --with-ids rc=$rcWI"
grep -qxF -- "  - id: b-must" < <(printf '%s\n' "$W_IDS") \
  && grep -qxF -- "  - enforcement: must" < <(printf '%s\n' "$W_IDS") \
  && grep -qxF -- "  - id: a-adv" < <(printf '%s\n' "$W_IDS") \
  && grep -qxF -- "  - enforcement: advisory" < <(printf '%s\n' "$W_IDS") \
  && ok "(w4) --with-ids renders '  - id: <id>' and '  - enforcement: <enf>' for every routed rule" \
  || no "(w4) --with-ids missing id/enforcement lines; got: $W_IDS"
# Stripping exactly the two added line shapes must give back the flag-less output: the flag ADDS lines,
# it never alters or reorders an existing one.
W_STRIPPED="$(printf '%s\n' "$W_IDS" | grep -vE '^  - (id|enforcement): ')"
[ "$W_STRIPPED" = "$(cat "$W_PLAIN")" ] \
  && ok "(w5) --with-ids output minus the id/enforcement lines == the flag-less output" \
  || no "(w5) --with-ids altered more than the two added lines"
# The flag is an exact token anywhere in argv; routing on the remaining paths is unchanged.
W_IDS_AFTER="$(run_reader_args "$RW" src/x.sh --with-ids 2>/dev/null)"
[ "$W_IDS_AFTER" = "$W_IDS" ] && ok "(w6) --with-ids is position-independent (after the path == before it)" \
  || no "(w6) --with-ids position changed the output"
W_ROUTED_OUT="$(run_reader_args "$RW" --with-ids docs/readme.md 2>/dev/null)"
if grep -qxF -- "  - id: a-adv" < <(printf '%s\n' "$W_ROUTED_OUT") \
   && ! grep -qF -- "b-must" < <(printf '%s\n' "$W_ROUTED_OUT"); then
  ok "(w7) --with-ids does not change routing: the src/*-scoped rule is still routed out for docs/readme.md"
else
  no "(w7) routing changed under --with-ids; got: $W_ROUTED_OUT"
fi
# A look-alike token is NOT the flag — it stays a touched path (so no id lines appear).
W_LOOK="$(run_reader_args "$RW" --with-ids=1 2>/dev/null)"
grep -qE '^  - id: ' < <(printf '%s\n' "$W_LOOK") \
  && no "(w8) '--with-ids=1' was treated as the flag" \
  || ok "(w8) only the exact '--with-ids' token is the flag ('--with-ids=1' is a path)"
# Empty / absent store: both forms print nothing.
RWE="$(new_repo)"
W_E1="$(run_reader_args "$RWE" --with-ids src/x.sh 2>/dev/null)"; W_E2="$(run_reader_args "$RWE" src/x.sh 2>/dev/null)"
mkdir -p "$RWE/.agent/rules"
W_E3="$(run_reader_args "$RWE" --with-ids 2>/dev/null)"; W_E4="$(run_reader_args "$RWE" 2>/dev/null)"
[ -z "$W_E1$W_E2$W_E3$W_E4" ] && ok "(w9) absent AND empty store: both forms (with/without --with-ids) print nothing" \
  || no "(w9) empty/absent store printed output: '$W_E1$W_E2$W_E3$W_E4'"

# ============================================================================
# (r) --ref <git-ref>: the rules come from the ref's git objects ONLY, never the working tree.
#     The fixture commits rule A, points refs/remotes/origin/main at it (the seams' `--ref origin/<base>`
#     shape), then rewrites the working tree to rule B — the PR-edits-its-own-rules case.
# ============================================================================
echo "== (r) --ref: rules read from the ref's git objects, never the working tree =="
r_rule() { printf '[{"id":"%s","category":"c","statement":"%s","enforcement":"advisory","check":null,"provenance":{"source":"t"}%s}]' "$1" "$2" "${3:-}"; }
RR="$(new_repo)"
seed_rules_file "$RR" "a.json" "$(r_rule rule-a "BASE RULE A")"
seed_rules_file "$RR" "s.json" "$(r_rule scoped-a "BASE SCOPED" ',"applies_to":["src/*"]')"
seed_rules_file "$RR" "bad.json" '{not json'
mkdir -p "$RR/.agent/rules/sub"; printf '%s' "$(r_rule sub-rule "SUBDIR RULE")" > "$RR/.agent/rules/sub/x.json"
ln -s a.json "$RR/.agent/rules/link.json"
( cd "$RR" && git add -A && git commit -qm base && git update-ref refs/remotes/origin/main HEAD ) >/dev/null 2>&1
seed_rules_file "$RR" "a.json" "$(r_rule rule-b "WORKTREE RULE B")"
seed_rules_file "$RR" "new.json" "$(r_rule rule-c "WORKTREE RULE C")"
R_WT="$(run_reader_args "$RR" src/x.sh 2>/dev/null)"
grep -qF "WORKTREE RULE B" <<<"$R_WT" && ok "(r0) fixture discriminates: the working-tree read sees rule B" \
  || no "(r0) fixture broken — the working-tree read does not see rule B; got: $R_WT"
R_REF="$(run_reader_args "$RR" src/x.sh --ref origin/main 2>"$ROOT/r1.err")"; rcR=$?
if [ "$rcR" -eq 0 ] && grep -qF "BASE RULE A" <<<"$R_REF" \
   && ! grep -qF "WORKTREE RULE" <<<"$R_REF"; then
  ok "(r1) --ref origin/main emits base rule A and neither working-tree rule (B edited, C added)"
else
  no "(r1) --ref read the wrong source (rc=$rcR); got: $R_REF"
fi
grep -qF "BASE SCOPED" <<<"$R_REF" && ok "(r2) --ref keeps routing: the src/*-scoped base rule routes in for src/x.sh" \
  || no "(r2) scoped base rule missing for src/x.sh"
R_REF_DOCS="$(run_reader_args "$RR" --ref origin/main docs/a.md 2>/dev/null)"
grep -qF "BASE SCOPED" <<<"$R_REF_DOCS" && no "(r2b) the src/*-scoped base rule was not routed out for docs/a.md" \
  || ok "(r2b) --ref keeps routing: the scoped base rule is routed out for docs/a.md"
grep -qF "malformed or non-array rule file: origin/main:.agent/rules/bad.json" "$ROOT/r1.err" \
  && ok "(r3) --ref keeps validation: the malformed base file is skipped and named by ref:path" \
  || no "(r3) malformed base file diagnostic missing; stderr: $(cat "$ROOT/r1.err")"
grep -qF "SUBDIR RULE" <<<"$R_REF" && no "(r4) --ref read a subdirectory rule file" \
  || ok "(r4) --ref reads depth-1 regular blobs only (subdir file ignored)"
[ "$(grep -c "BASE RULE A" <<<"$R_REF")" -eq 1 ] && ok "(r4b) the symlinked base entry is not read (rule A appears once)" \
  || no "(r4b) rule A appeared other than once — the symlink blob was read"
R_IDS="$(run_reader_args "$RR" --with-ids src/x.sh --ref origin/main 2>/dev/null)"
grep -qxF -- "  - id: rule-a" <<<"$R_IDS" && ok "(r5) --ref composes with --with-ids in any position" \
  || no "(r5) --with-ids lost under --ref; got: $R_IDS"
# (r6) parity: when the working tree equals the ref, --ref HEAD output is byte-identical to the plain read.
RP="$(new_repo)"
seed_rules_file "$RP" "z.json" "$(r_rule z-rule "ZED" ',"applies_to":["src/*"]')"
seed_rules_file "$RP" "a.json" "$(r_rule a-rule "AYE")"
( cd "$RP" && git add -A && git commit -qm r ) >/dev/null 2>&1
[ "$(run_reader_args "$RP" --with-ids src/q.sh 2>/dev/null)" = "$(run_reader_args "$RP" --with-ids src/q.sh --ref HEAD 2>/dev/null)" ] \
  && [ -n "$(run_reader_args "$RP" --ref HEAD 2>/dev/null)" ] \
  && ok "(r6) --ref HEAD on a clean tree is byte-identical to the working-tree read" \
  || no "(r6) --ref HEAD output differs from the working-tree read"
# (r7) unreadable ref shapes: each emits NOTHING (never rule B), exits 0, and names a reason on stderr.
for spec in "--ref origin/nope" "--ref" "--ref=origin/main" "--ref -p" "--ref origin/main --ref HEAD" "--ref "; do
  # shellcheck disable=SC2086 — word-split on purpose: each spec is a list of argv tokens.
  if [ "$spec" = "--ref " ]; then set -- --ref ""; else set -- $spec; fi
  r_out="$(cd "$RR" && bash "$READER" src/x.sh "$@" </dev/null 2>"$ROOT/r7.err")"; r_rc=$?
  if [ "$r_rc" -eq 0 ] && [ -z "$r_out" ] && grep -qF "never the working tree" "$ROOT/r7.err"; then
    ok "(r7) unreadable [$spec] ⇒ empty stdout, exit 0, reason on stderr (never the working tree)"
  else
    no "(r7) unreadable [$spec] rc=$r_rc out='$r_out' err='$(cat "$ROOT/r7.err")'"
  fi
done
set --
# (r8) an absent .agent/rules/ at the ref means no rules, even though the working tree has some.
RA="$(new_repo)"; seed_rules_file "$RA" "a.json" "$(r_rule wt-only "WT ONLY")"
R_ABS="$(run_reader_args "$RA" --ref HEAD 2>"$ROOT/r8.err")"; rcA=$?
[ "$rcA" -eq 0 ] && [ -z "$R_ABS" ] && [ ! -s "$ROOT/r8.err" ] \
  && ok "(r8) absent .agent/rules/ at the ref ⇒ no rules, silently (the working-tree rule is not read)" \
  || no "(r8) absent-at-ref rc=$rcA out='$R_ABS' err='$(cat "$ROOT/r8.err")'"
# (r9) MUTATION CONTROLS (## Pin mutations): each mutant MUST make its pin fail. A mutant identical to
#      the reader proves nothing, so that is a FAILURE, never a skip.
MUT_R1="$ROOT/read-rules.ref-wt.sh"   # --ref reads the working tree (the find branch)
sed 's/^if \[ "\$REF_MODE" -eq 1 \]; then$/if false; then/' "$READER" > "$MUT_R1"
MUT_R2="$ROOT/read-rules.ref-fallback.sh"   # an unreadable ref falls back to the working tree
awk '{ if (index($0, "# --ref unreadable: emit nothing, never the working tree")) print "    env LC_ALL=C find \"$RULES_DIR\" -maxdepth 1 -type f -name \"*.json\" | env LC_ALL=C sort > \"$files_list\""; else print }' "$READER" > "$MUT_R2"
for m in "$MUT_R1" "$MUT_R2"; do
  if [ ! -s "$m" ] || cmp -s "$m" "$READER"; then no "(r9) INVALID mutant $(basename "$m"): empty or identical to the reader"; fi
done
m1_out="$(cd "$RR" && bash "$MUT_R1" src/x.sh --ref origin/main 2>/dev/null)"
grep -qF "WORKTREE RULE B" <<<"$m1_out" && ok "(r9a) mutant '--ref reads the working tree' is caught by (r1)" \
  || no "(r9a) REFUTED: the working-tree mutant still passes (r1); got: $m1_out"
m2_out="$(cd "$RR" && bash "$MUT_R2" src/x.sh --ref origin/nope 2>/dev/null)"
grep -qF "WORKTREE RULE B" <<<"$m2_out" && ok "(r9b) mutant 'unreadable ref falls back to the working tree' is caught by (r7)" \
  || no "(r9b) REFUTED: the fallback mutant still passes (r7); got: $m2_out"
# (r10) PROMPT PIN: both review seams read the house rules from the base. Every read-rules.sh call line
#       with a path placeholder in either prompt carries `--ref origin/<base>`, and each prompt has one.
PLUGIN_DIR_R="$SCRIPT_DIR/.."
ref_pin() {   # $1 file → 0 iff ≥1 placeholder call line and every such line carries --ref origin/<base>
  local calls bare
  calls="$(grep -cE 'read-rules\.sh" <[^<>]{0,40}>' "$1")"
  bare="$(grep -E 'read-rules\.sh" <[^<>]{0,40}>' "$1" | grep -cvF -- '--ref origin/<base>')"
  [ "$calls" -ge 1 ] && [ "$bare" -eq 0 ]
}
for rel in agents/code-reviewer.md skills/self-heal-advisory/on-entry.md; do
  ref_pin "$PLUGIN_DIR_R/$rel" && ok "(r10) $rel: every house-rules read carries --ref origin/<base>" \
    || no "(r10) $rel: a house-rules read lacks --ref origin/<base>"
done
MUT_P="$ROOT/on-entry.mutant.md"
sed 's#--ref origin/##g' "$PLUGIN_DIR_R/skills/self-heal-advisory/on-entry.md" > "$MUT_P"
if [ ! -s "$MUT_P" ] || cmp -s "$MUT_P" "$PLUGIN_DIR_R/skills/self-heal-advisory/on-entry.md"; then
  no "(r10-mut) INVALID mutant: deleting '--ref origin/' changed nothing in on-entry.md"
elif ref_pin "$MUT_P"; then
  no "(r10-mut) REFUTED: on-entry.md without '--ref origin/' still passes (r10)"
else
  ok "(r10-mut) deleting '--ref origin/' in on-entry.md makes (r10) fail"
fi

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
exit 0
