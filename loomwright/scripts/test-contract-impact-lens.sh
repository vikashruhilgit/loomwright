#!/usr/bin/env bash
# test-contract-impact-lens.sh — seam test for the Code Reviewer's changed-contract consumers lens
# (Review Process step 4b) and the fixture that shows the break it exists to catch.
#
# Every other reviewer lens reads the changed code. This one reads what depends on it: for each
# contract a diff changes, find the consumers, read the ones outside the diff, and record the
# outcome in the required `contract_impact` field. The lens itself is prompt text, so a static read
# is the only thing that can hold its wiring. This test pins:
#   (position) step 4b sits between step 4 and step 5, once, under its title.
#   (phrases)  each rule a reviewer could silently skip is in step 4b exactly once, as a plain phrase.
#   (step1)    step 1 keeps type diagnostics and go-to-definition and points to step 4b; the old
#              consumer-search bullet is gone, so the search rule has one copy.
#   (pointers) step 4b binds `unverified` and severity by pointer (steps 5 and 6) without restating
#              either rule; the scope sentence names the step-4b exception; the checklist carries it.
#              It also states two precedences: a stacked iteration's DIFF-SCOPE OVERRIDE leaves the
#              consumer search and reads alone, and the MEDIUM cap covers only text that quotes
#              the old shape (a prompt that invokes it is a code consumer; an uncapped drift kind
#              keeps its own severity).
#   (example)  the prompt's own environment-blocked example block passes the real validator and
#              holds one `unverified` entry, never `none`.
#   (parity)   the entry keys, the search values and the verdict values are identical in the
#              validator, the reviewer prompt and the schema doc.
#   (producers) the fixture producer before and after differ only by the renamed field.
#   (consumer) a grep for the old field name in the reviewed tree finds the unchanged consumer and
#              nothing else, and the consumer really breaks: it works on the old output and fails on
#              the new one.
#   (expected) the expected CODE_REVIEW_RESULT passes the real validator, holds exactly one `broken`
#              entry and one HIGH `new` issue whose file is the consumer, and is blocked once that
#              issue is removed.
#   (m)        MUTANTS — each check runs on a mutated copy that MUST fail it.
#
# The validator's rule-by-rule cases for the field are test-validate-code-review-result.sh section P.
#
# EXPLICIT LIMIT: this proves the fixture is a real rename break and that the expected record is
# valid. It cannot prove a live reviewer produces that record on a real diff: that is prompt behaviour.
#
# Conventions: ok()/no()/expect_fail() defined here (test-suite-helpers-defined.sh scans every
# suite), mutate/lens_expect_fail from the sourced lens-mutant-lib.sh,
# "RESULT: N passed, M failed" tail, exit 1 on any failure,
# paths from $BASH_SOURCE (runs from any CWD and from a scratch copy of the tree), bash 3.2 / BSD
# userland safe. Needs python3 and jq (the consumer fixture reads JSON with jq).

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$HERE/.." && pwd)"

AGENT="$PLUGIN_ROOT/agents/code-reviewer.md"
SKILL="$PLUGIN_ROOT/skills/self-heal-advisory/SKILL.md"
SCHEMA="$PLUGIN_ROOT/docs/result-schemas/code-review-result.md"
VALIDATOR="$HERE/validate-code-review-result.py"
PARSER="$HERE/result_block_parser.py"
FIXDIR="$HERE/fixtures/contract-impact-rename"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

for f in "$AGENT" "$SKILL" "$SCHEMA" "$VALIDATOR" "$PARSER" "$FIXDIR/emit-status.before.sh" \
         "$FIXDIR/emit-status.after.sh" "$FIXDIR/read-status.sh" "$FIXDIR/expected-result.md"; do
  [ -f "$f" ] || no "MISSING surface: $f"
done
command -v jq >/dev/null 2>&1 || no "jq not found (the consumer fixture reads JSON with it)"
if [ "$fail" -ne 0 ]; then echo; echo "RESULT: $pass passed, $fail failed"; exit 1; fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT INT TERM

# check <name> <agent> <skill> <schema> <validator> <fixdir> — prints "ok" or the failure reasons.
# One python program for every check so the real files and every mutant take the identical path.
check() {
  python3 - "$TMP" "$@" <<'PY'
import json, os, re, shutil, subprocess, sys, tempfile

tmp, name, agent_p, skill_p, schema_p, validator_p, fixdir = sys.argv[1:8]
OLD_FIELD, NEW_FIELD = "state", "status"
STEP4 = "4. **Adversarial-Input Lens"
STEP4B = "4b. **Changed-contract consumers lens"
STEP5 = "5. **Execution-Grounded Verification"
STEP4B_PHRASES = [
    "Zero hits are not evidence of zero consumers",
    "name the command in reason",
    "never skip the lens for want of LSP",
    "a doc or prompt that quotes the old shape is a consumer",
    "read at most 10 consumers per contract",
    "run no consumer test without it",
    "a consumer test that errors for an environmental reason",
]
STEP1_PHRASE = "consumer search is step 4b"
OLD_BULLET = "find-references, and call-hierarchy analysis"
HEAL_PHRASE = "a broken changed-contract consumer finding"

bad = []


def need(cond, msg):
    if not cond:
        bad.append(msg)


def read(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def starts(text, marker):
    return [m.start() for m in re.finditer(r"(?m)^" + re.escape(marker), text)]


def step4b(text):
    a, b, c = starts(text, STEP4), starts(text, STEP4B), starts(text, STEP5)
    if len(a) == len(b) == len(c) == 1 and a[0] < b[0] < c[0]:
        return text[b[0]:c[0]]
    return None


def validate(text):
    """Run the real validator on `text`, a reviewer's report, through its `--raw` entry (the report
    itself on stdin, no host payload around it) -> (rc, decoded stdout)."""
    run = subprocess.run([sys.executable, validator_p, "--raw"], input=text, cwd=tmp,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
    try:
        return run.returncode, json.loads(run.stdout)
    except ValueError:
        return run.returncode, None


def parse(text):
    sys.dont_write_bytecode = True  # no __pycache__ in the plugin root: config-integrity.sh hashes it
    sys.path.insert(0, os.path.dirname(os.path.abspath(validator_p)))
    import result_block_parser as rbp
    block = rbp.find_last_block(text, "CODE_REVIEW_RESULT")
    if not block:
        return None
    fields, errors = rbp.parse_block(block)
    return None if errors else fields


def reviewed_tree():
    """The tree a reviewer sees after the diff: the renamed producer plus the unchanged consumer."""
    tree = tempfile.mkdtemp(dir=tmp)
    shutil.copy(os.path.join(fixdir, "emit-status.after.sh"), os.path.join(tree, "emit-status.sh"))
    shutil.copy(os.path.join(fixdir, "read-status.sh"), os.path.join(tree, "read-status.sh"))
    return tree


def grep_old_field(tree):
    """`grep -rn` for the old field name, as a reviewer without LSP would run it -> [(file, line)]."""
    run = subprocess.run(["grep", "-rnw", "--", OLD_FIELD, "."], cwd=tree, stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, universal_newlines=True,
                         env=dict(os.environ, LC_ALL="C"))
    hits = []
    for line in run.stdout.splitlines():
        parts = line.split(":", 2)
        if len(parts) == 3:
            hits.append((parts[0][2:] if parts[0].startswith("./") else parts[0], int(parts[1])))
    return hits


def pipe(producer, consumer):
    out = subprocess.run("bash %s | bash %s" % (producer, consumer), shell=True, cwd=fixdir,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
    return out.returncode, out.stdout.strip()


agent = read(agent_p)
lens = step4b(agent)

if name == "position":
    need(lens is not None, "step 4b is not exactly once between step 4 and step 5")
    need(agent.count("Changed-contract consumers lens") == 1, "the lens title is not exactly once")

elif name == "phrases":
    need(lens is not None, "step 4b not found")
    for phrase in STEP4B_PHRASES:
        need(agent.count(phrase) == 1, "%r is in the prompt %d times, want 1" % (phrase, agent.count(phrase)))
        need(lens is not None and phrase in lens, "%r is not inside step 4b" % phrase)
    for path, label in ((agent_p, "the reviewer prompt"), (skill_p, "the Phase 4.5 skill")):
        n = read(path).count(HEAL_PHRASE)
        need(n == 1, "%r is in %s %d times, want 1" % (HEAL_PHRASE, label, n))
    need(lens is not None and HEAL_PHRASE not in lens, "step 4b repeats the heal-scope phrase instead of pointing")

elif name == "step1":
    a, b = starts(agent, "1. **Understand Code Context**"), starts(agent, "2. **Check Quality Criteria**")
    step1 = agent[a[0]:b[0]] if len(a) == len(b) == 1 and a[0] < b[0] else ""
    need(step1, "Review Process step 1 not found")
    need(STEP1_PHRASE in step1 and agent.count(STEP1_PHRASE) == 1, "step 1 does not say %r exactly once" % STEP1_PHRASE)
    need("type diagnostics" in step1 and "go-to-definition" in step1, "step 1 lost type diagnostics / go-to-definition")
    need(OLD_BULLET not in agent, "the old consumer-search bullet %r is back" % OLD_BULLET)
    need("find-references" not in step1, "step 1 still names find-references")

elif name == "pointers":
    need(lens is not None, "step 4b not found")
    text = lens or ""
    need("step 5's `unverified`" in text, "step 4b does not bind unverified by pointer to step 5")
    need("step 6's severity-assignment rule" in text, "step 4b does not point at step 6's severity rule")
    need("NEEDS_HUMAN" not in text and "load-bearing" not in text, "step 4b restates step 5's unverified binding")
    need("BLOCKING" not in text, "step 4b restates step 6's severity rule")
    need("`contract_impact: none`" in text, "step 4b does not say a no-contract diff writes none")
    need("`search: grep`" in text and "`search: lsp`" in text and "`search: repo_map`" in text,
         "step 4b does not name the search value for each way of finding consumers")
    need("EXECUTION DIRECTIVE" in text, "step 4b does not gate consumer tests on the EXECUTION DIRECTIVE")
    need("`category: new` finding naming the consumer file" in text, "a broken code consumer is not an ordinary new finding")
    need("at MEDIUM or below, never HIGH" in text, "a stale doc or prompt is not capped at MEDIUM")
    need("inside or outside the diff" in text, "consumers_found does not count in-diff consumers")
    need("That cap covers only text that quotes or describes the shape" in text,
         "step 4b does not limit the MEDIUM cap to text that only quotes the old shape")
    need("is a caller: a code consumer, severity per step 6" in text,
         "a prompt that invokes the old shape is not treated as a code consumer")
    need("drift finding keeps its own severity" in text and "Severity Rules for Drift" in text,
         "step 4b does not say an uncapped drift kind keeps its own severity")
    need("it does not limit this step's consumer search and reads" in text and "DIFF-SCOPE OVERRIDE" in text,
         "step 4b does not say the stacked DIFF-SCOPE OVERRIDE leaves the consumer search and reads alone")
    need("Scope is only the current task's code, except that step 4b reads" in agent,
         "the scope sentence does not name the step-4b exception")
    a, b = agent.find("### Pre-Review Checklist"), agent.find("### Output Format")
    need(0 <= a < b and "`contract_impact`" in agent[a:b], "the Pre-Review Checklist has no contract_impact line")

elif name == "example":
    i = agent.find("Example blocked-run block:")
    m = re.search(r"```yaml\n(.*?)\n```", agent[i:], re.S) if i >= 0 else None
    need(m, "the environment-blocked example block was not found")
    if m:
        rc, out = validate(m.group(1))
        need(rc == 0 and out == {}, "the prompt's own example block fails the real validator: %r" % (out,))
        fields = parse(m.group(1)) or {}
        entries = fields.get("contract_impact")
        need(isinstance(entries, list) and len(entries) == 1 and isinstance(entries[0], dict)
             and entries[0].get("verdict") == "unverified" and entries[0].get("consumers_found") == "0"
             and entries[0].get("search") == "grep"
             and entries[0].get("contract") == "review environment-blocked",
             "a blocked review must record one unverified entry, never none: %r" % (entries,))

elif name == "parity":
    src = read(validator_p)

    def tup(const):
        m = re.search(r"(?m)^%s = \(([^)]*)\)" % const, src)
        return re.findall(r'"([a-z_]+)"', m.group(1)) if m else None

    v_keys, v_search, v_verdict = tup("CONTRACT_IMPACT_KEYS"), tup("CONTRACT_IMPACT_SEARCHES"), tup("CONTRACT_IMPACT_VERDICTS")
    need(v_keys and v_search and v_verdict, "a CONTRACT_IMPACT_* tuple is missing from the validator")

    def words(s):
        return [w.strip() for w in s.split(",") if w.strip()]

    m = re.search(r"each `contract_impact` entry \(step 4b\) exactly ((?:`[a-z_]+`(?:, )?)+), "
                  r"with `search` ∈ \{([^}]*)\} and `verdict` ∈ \{([^}]*)\}", agent)
    need(m, "the reviewer prompt's Output Format sentence does not name the entry keys and both value sets")
    if m:
        need(re.findall(r"`([a-z_]+)`", m.group(1)) == v_keys, "entry keys differ: prompt %r, validator %r"
             % (re.findall(r"`([a-z_]+)`", m.group(1)), v_keys))
        need(words(m.group(2)) == v_search, "search values differ: prompt %r, validator %r" % (words(m.group(2)), v_search))
        need(words(m.group(3)) == v_verdict, "verdict values differ: prompt %r, validator %r" % (words(m.group(3)), v_verdict))

    schema = read(schema_p)
    lines = schema.splitlines()
    try:
        i = next(n for n, l in enumerate(lines) if l.startswith("  contract_impact:"))
        j = next(n for n in range(i + 1, len(lines)) if lines[n].startswith("  summary:"))
    except StopIteration:
        i = j = -1
    need(i >= 0, "the schema block has no contract_impact field before summary")
    region = [l for l in lines[i + 1:j] if not l.lstrip().startswith("#")] if i >= 0 else []
    s_keys = [m2.group(1) for m2 in (re.match(r"\s{4,}(?:- )?([a-z_]+):", l) for l in region) if m2]
    need(s_keys == v_keys, "entry keys differ: schema doc %r, validator %r" % (s_keys, v_keys))
    for key, want in (("search", v_search), ("verdict", v_verdict)):
        got = [words(m3.group(1)) for m3 in (re.search(r"\b%s: enum \[([^\]]*)\]" % key, l) for l in region) if m3]
        need(got == [want], "%s values differ: schema block %r, validator %r" % (key, got, want))
        rule = re.search(r"- `contract_impact` is REQUIRED[^\n]*`%s` ∈ \{([^}]*)\}" % key, schema)
        need(rule and words(rule.group(1)) == want, "%s values differ in the schema doc's validation rule" % key)

elif name == "producers":
    before = read(os.path.join(fixdir, "emit-status.before.sh")).splitlines()
    after = read(os.path.join(fixdir, "emit-status.after.sh")).splitlines()
    diff = [(x, y) for x, y in zip(before, after) if x != y]
    need(len(before) == len(after) and len(diff) == 1,
         "the two producers must differ in exactly one line; %d differ" % len(diff))
    if len(diff) == 1:
        x, y = diff[0]
        need(x.count('"%s"' % OLD_FIELD) == 1 and y == x.replace('"%s"' % OLD_FIELD, '"%s"' % NEW_FIELD),
             "the one differing line is not the %s -> %s rename: %r / %r" % (OLD_FIELD, NEW_FIELD, x, y))

elif name == "consumer":
    hits = grep_old_field(reviewed_tree())
    need([h[0] for h in hits] == ["read-status.sh"],
         "grep for the old field name must hit the unchanged consumer and nothing else; hits: %r" % (hits,))
    rc, out = pipe("emit-status.before.sh", "read-status.sh")
    need(rc == 0 and out == "ready", "the consumer must work on the old output; rc=%s out=%r" % (rc, out))
    rc, out = pipe("emit-status.after.sh", "read-status.sh")
    need(rc != 0, "the consumer must FAIL on the renamed output (that is the break); rc=%s out=%r" % (rc, out))

elif name == "expected":
    text = read(os.path.join(fixdir, "expected-result.md"))
    rc, out = validate(text)
    need(rc == 0 and out == {}, "the expected block fails the real validator: rc=%s %r" % (rc, out))
    fields = parse(text) or {}
    entries = fields.get("contract_impact")
    entries = entries if isinstance(entries, list) else []
    hits = grep_old_field(reviewed_tree())
    need(len(entries) == 1 and isinstance(entries[0], dict) and entries[0].get("verdict") == "broken",
         "the expected block must hold exactly one broken entry: %r" % (entries,))
    if len(entries) == 1 and isinstance(entries[0], dict):
        need(entries[0].get("search") == "grep" and entries[0].get("consumers_found") == str(len(hits)),
             "the entry must record the grep and its %d hit(s): %r" % (len(hits), entries[0]))
    issues = [i for i in (fields.get("issues") or []) if isinstance(i, dict)]
    need(len(issues) == 1 and issues[0].get("severity") == "HIGH" and issues[0].get("category") == "new"
         and issues[0].get("file") == "read-status.sh",
         "the expected block must hold one HIGH new issue whose file is the consumer: %r" % (issues,))
    if len(issues) == 1 and len(hits) == 1:
        need(issues[0].get("line") == str(hits[0][1]), "the issue's line %r is not the grep hit's line %d"
             % (issues[0].get("line"), hits[0][1]))
    # The same block with the issue removed (decision moved to PASS so the issues-required rule for
    # a failing decision is not what answers): a broken entry with nothing behind it must be blocked.
    head, _, rest = text.partition("  issues:\n")
    tail = rest[rest.find("  contract_impact:"):] if "  contract_impact:" in rest else ""
    stripped = head.replace("decision: FAIL", "decision: PASS") + "  issues: []\n" + tail
    need(tail and stripped != text, "could not build the issue-removed variant of the expected block")
    rc, out = validate(stripped)
    need(rc == 0 and isinstance(out, dict) and out.get("decision") == "block"
         and "contract_impact[0] has verdict broken but the issues array is empty" in str(out.get("reason")),
         "the expected block with its issue removed must be blocked on the broken entry: rc=%s %r" % (rc, out))

else:
    bad.append("unknown check %r" % name)

print("ok" if not bad else "; ".join(bad))
PY
}

run_check() {
  local out; out="$(check "$2" "$AGENT" "$SKILL" "$SCHEMA" "$VALIDATOR" "$FIXDIR")"
  if [ "$out" = "ok" ]; then ok "$1"; else no "$1 — $out"; fi
}

echo "== the lens in the reviewer prompt =="
run_check "(position) step 4b sits once between step 4 and step 5, under its title" position
run_check "(phrases) every skippable rule is in step 4b exactly once; the heal-scope phrase once per file" phrases
run_check "(step1) step 1 points to step 4b and no longer carries the consumer-search bullet" step1
run_check "(pointers) unverified and severity bound by pointer; scope sentence and checklist carry the lens" pointers
run_check "(example) the environment-blocked example passes the real validator with one unverified entry" example

echo "== prompt <-> validator <-> schema doc =="
run_check "(parity) entry keys, search values and verdict values identical on all three surfaces" parity

echo "== the rename fixture =="
run_check "(producers) the before and after producers differ only by the renamed field" producers
run_check "(consumer) grep for the old field name finds the unchanged consumer, which really breaks" consumer
run_check "(expected) the expected block validates, holds one broken entry + its HIGH issue, and is blocked without the issue" expected

# The mutant helpers (mutate, lens_expect_fail) are shared with test-reviewer-interaction-lens.sh through the
# sourced lens-mutant-lib.sh: mutate prints "same" when a mutation did not apply, and expect_fail takes
# <label> <check args...> <mutation status>. A lib that cannot be sourced stops the suite here.
. "$HERE/lens-mutant-lib.sh" || { echo "FAIL: cannot source $HERE/lens-mutant-lib.sh" >&2; exit 1; }
expect_fail() { lens_expect_fail "$@"; }
# Here: expect_fail <label> <check> <agent> <skill> <schema> <validator> <fixdir> <mutation status>

echo "== mutants (each MUST fail its check) =="
MOVE='(lambda i, j: (s[:i] + s[j:]).replace("### Output Format\n", "### Output Format\n\n" + s[i:j], 1) if 0 <= i < j else s)(s.find("4b. **Changed-contract consumers lens"), s.find("5. **Execution-Grounded Verification"))'
st="$(mutate "$TMP/m1.md" "$AGENT" "$MOVE")"
expect_fail "(m1) step 4b moved below ### Output Format" position "$TMP/m1.md" "$SKILL" "$SCHEMA" "$VALIDATOR" "$FIXDIR" "$st"

st="$(mutate "$TMP/m2.md" "$AGENT" 's.replace("Zero hits are not evidence of zero consumers", "Zero hits mean no consumers")')"
expect_fail "(m2) the zero-hits rule reworded" phrases "$TMP/m2.md" "$SKILL" "$SCHEMA" "$VALIDATOR" "$FIXDIR" "$st"

st="$(mutate "$TMP/m3.md" "$AGENT" 's.replace("run no consumer test without it", "run consumer tests")')"
expect_fail "(m3) consumer tests no longer gated on the directive" phrases "$TMP/m3.md" "$SKILL" "$SCHEMA" "$VALIDATOR" "$FIXDIR" "$st"

st="$(mutate "$TMP/m4.md" "$SKILL" 's.replace("a broken changed-contract consumer finding", "a consumer finding")')"
expect_fail "(m4) the heal-scope phrase dropped from the Phase 4.5 skill" phrases "$AGENT" "$TMP/m4.md" "$SCHEMA" "$VALIDATOR" "$FIXDIR" "$st"

st="$(mutate "$TMP/m5.md" "$AGENT" 's.replace("   - Understand: New feature?", "   - Use LSP for find-references, and call-hierarchy analysis\n   - Understand: New feature?", 1)')"
expect_fail "(m5) the old consumer-search bullet re-added to step 1" step1 "$TMP/m5.md" "$SKILL" "$SCHEMA" "$VALIDATOR" "$FIXDIR" "$st"

st="$(mutate "$TMP/m6.md" "$AGENT" 's.replace("it binds to the verdict exactly as step 5'"'"'s `unverified` does", "an unverified load-bearing consumer returns NEEDS_HUMAN")')"
expect_fail "(m6) step 4b restates the unverified binding instead of pointing" pointers "$TMP/m6.md" "$SKILL" "$SCHEMA" "$VALIDATOR" "$FIXDIR" "$st"

st="$(mutate "$TMP/m7.md" "$AGENT" 's.replace("      verdict: unverified\n", "      verdict: ok\n", 1)')"
expect_fail "(m7) the blocked-run example claims ok for a review that checked nothing" example "$TMP/m7.md" "$SKILL" "$SCHEMA" "$VALIDATOR" "$FIXDIR" "$st"

mkdir -p "$TMP/v8" "$TMP/v12"
cp "$PARSER" "$TMP/v8/"; cp "$PARSER" "$TMP/v12/"
st="$(mutate "$TMP/v8/validate-code-review-result.py" "$VALIDATOR" 's.replace("\"search\", \"verdict\", \"reason\")", "\"search\", \"verdict\")")')"
expect_fail "(m8) an entry key dropped from the validator" parity "$AGENT" "$SKILL" "$SCHEMA" "$TMP/v8/validate-code-review-result.py" "$FIXDIR" "$st"

st="$(mutate "$TMP/m9.md" "$SCHEMA" 's.replace("verdict: enum [ok, broken, unverified]", "verdict: enum [ok, broken]")')"
expect_fail "(m9) a verdict value dropped from the schema block" parity "$AGENT" "$SKILL" "$TMP/m9.md" "$VALIDATOR" "$FIXDIR" "$st"

st="$(mutate "$TMP/m10.md" "$AGENT" 's.replace("`search` ∈ {lsp, grep, repo_map}", "`search` ∈ {lsp, grep}")')"
expect_fail "(m10) a search value dropped from the reviewer prompt" parity "$TMP/m10.md" "$SKILL" "$SCHEMA" "$VALIDATOR" "$FIXDIR" "$st"

for n in f11 f12 f13; do mkdir -p "$TMP/$n"; cp "$FIXDIR"/* "$TMP/$n/"; done
st="$(mutate "$TMP/f11/read-status.sh" "$FIXDIR/read-status.sh" 's.replace(".state", ".status")')"
expect_fail "(m11) the consumer already reads the new field (nothing to find)" consumer "$AGENT" "$SKILL" "$SCHEMA" "$VALIDATOR" "$TMP/f11" "$st"

st="$(mutate "$TMP/f12/emit-status.after.sh" "$FIXDIR/emit-status.after.sh" 's.replace("\"status\"", "\"state\"")')"
expect_fail "(m12) the after producer does not rename the field" producers "$AGENT" "$SKILL" "$SCHEMA" "$VALIDATOR" "$TMP/f12" "$st"

st="$(mutate "$TMP/f13/expected-result.md" "$FIXDIR/expected-result.md" 's.replace("      file: read-status.sh\n", "      file: emit-status.sh\n")')"
expect_fail "(m13) the expected issue names the producer, not the consumer" expected "$AGENT" "$SKILL" "$SCHEMA" "$VALIDATOR" "$TMP/f13" "$st"

st="$(mutate "$TMP/v12/validate-code-review-result.py" "$VALIDATOR" 's.replace("    if broken and not issues:\n", "    if False:\n")')"
expect_fail "(m14) a validator that lets a broken entry through with no issue" expected "$AGENT" "$SKILL" "$SCHEMA" "$TMP/v12/validate-code-review-result.py" "$FIXDIR" "$st"

st="$(mutate "$TMP/m15.md" "$AGENT" 's.replace("it does not limit this step'"'"'s consumer search and reads", "it also limits this step'"'"'s reads to the diff")')"
expect_fail "(m15) a stacked iteration keeps the consumer reads inside the diff" pointers "$TMP/m15.md" "$SKILL" "$SCHEMA" "$VALIDATOR" "$FIXDIR" "$st"

st="$(mutate "$TMP/m16.md" "$AGENT" 's.replace("drift finding keeps its own severity", "drift finding is capped at MEDIUM here")')"
expect_fail "(m16) step 4b caps an uncapped drift kind at MEDIUM" pointers "$TMP/m16.md" "$SKILL" "$SCHEMA" "$VALIDATOR" "$FIXDIR" "$st"

st="$(mutate "$TMP/m17.md" "$AGENT" 's.replace("is a caller: a code consumer, severity per step 6", "is still a doc, MEDIUM at most")')"
expect_fail "(m17) a prompt that invokes the old shape is capped like one that quotes it" pointers "$TMP/m17.md" "$SKILL" "$SCHEMA" "$VALIDATOR" "$FIXDIR" "$st"

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
