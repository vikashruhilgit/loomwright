#!/usr/bin/env bash
# run-self-tests: early
# test-park-plain.sh — self-test for park-plain.sh and its sentence list skills/plain-language/park-reasons.json.
#
# LEGS
#   A  completeness — the park codes are harvested from the SCRIPTS, never from the list: every
#      `PARK: <code>` literal in a non-test *.sh / *.py under loomwright/scripts/ (recursive; test-*, fixtures/
#      and test-*.d/ excluded — comments count, they name real codes) plus every `ns_mp_due <code>` call (the
#      --merge-parked guard prints `PARK: $reason` from it) plus every `_ge_park <code>` call (the trusted-merge
#      gate's shared condition functions in automate-helpers.sh set their park text through `_ge_park`, and its
#      runner `_ge_run` prints `PARK: $_GE_REASON` from it — the same gate code backs gate-eval and the read-only
#      merge-verdict, so the codes live at the call, not in a `PARK:` literal). A harvested code with no
#      `.reasons` entry fails, named; a `.reasons` entry no script prints fails too (a stale sentence). The
#      harvest must find at least HARVEST_FLOOR codes and each arm's anchor (ctx_carries_gate_owned_key for
#      `_ge_park`, ready_stale_feedback for `ns_mp_due`), so an empty or broken harvest cannot pass. Honest
#      limit: a code built at run time outside those three shapes (`PARK: $var` fed from elsewhere) is not
#      harvested; the generic sentence still shows for it.
#   B  each harvested code renders its own sentence (line 1) and the input after it.
#   C  detail after the code (and a code mid-message, and stdin input) stays underneath, verbatim.
#   D  an unknown code / malformed input ⇒ the generic sentence, then the raw input — with the list readable,
#      and with the list missing (the script's own generic sentence).
#   E  a missing / unreadable / non-JSON / wrongly shaped list (PARK_PLAIN_REASONS), or no jq ⇒ the generic
#      sentence + the raw input, exit 0.
#   F  the list's shape: schema_version 1, `.generic` is the documented sentence, every sentence is non-empty and
#      one line, and none carries a park code, a snake_case id or a glossary.json term (whole word) — the
#      plain-language rule's internal words (skills/plain-language/SKILL.md).
#   M  mutation controls — each leg turns red under its own one-line mutant (the brief's Pin mutations): the list
#      without "high_risk_diff" / without "ready_stale_feedback" ⇒ A; one sentence emptied ⇒ F; park-plain.sh with
#      `.reasons[$c]` flipped to `.generic` ⇒ B; the raw-input `printf` line deleted ⇒ C; the generic literal
#      flipped to `XX` ⇒ D (list missing); the unreadable-list fallback line `[ -n "$s" ] || s="$GENERIC"`
#      deleted ⇒ E; a scratch scripts/ dir gaining a new `PARK:` literal, a new `ns_mp_due` code and a new
#      `_ge_park` code ⇒ A names all three.
#
# Hermetic (no network, scratch files under one mktemp -d). Exit 0 = all pass, 1 = any failure.
# UNCOUNTED by the doc-currency gate.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
export LC_ALL=C

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PP="$HERE/park-plain.sh"
LIST="$HERE/../skills/plain-language/park-reasons.json"
GLOSS="$HERE/../skills/plain-language/glossary.json"
GENERIC="stopped for a reason Loomwright doesn't have a plain explanation for yet"
HARVEST_FLOOR=20

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq required"; exit 1; }
[ -f "$PP" ] && [ -f "$LIST" ] || { echo "FAIL: park-plain.sh or park-reasons.json missing"; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/test-park-plain.XXXXXX")" || exit 1
trap 'chmod -R u+rw "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

PASS=0; FAIL=0; LEG_MSG=""
ok() { PASS=$((PASS + 1)); echo "  ok: $1"; }
no() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }

echo "== test-park-plain.sh"

# harvest <scripts dir> — every park code the scripts can print, sorted, one per line
harvest() {
  {
    find "$1" -type f \( -name '*.sh' -o -name '*.py' \) ! -name 'test-*' ! -path '*/fixtures/*' ! -path '*/test-*.d/*' -print0 \
      | xargs -0 grep -ohE 'PARK: [a-z_][a-z0-9_]*' 2>/dev/null | sed 's/^PARK: //'
    find "$1" -type f -name '*.sh' ! -name 'test-*' ! -path '*/fixtures/*' ! -path '*/test-*.d/*' -print0 \
      | xargs -0 grep -ohE 'ns_mp_due [a-z_][a-z0-9_]*' 2>/dev/null | sed 's/^ns_mp_due //'
    # the gate's condition functions: `_ge_park <code> …` / `_ge_park "<code> (…)"` (see LEGS A for why)
    find "$1" -type f -name '*.sh' ! -name 'test-*' ! -path '*/fixtures/*' ! -path '*/test-*.d/*' -print0 \
      | xargs -0 grep -ohE '_ge_park "?[a-z_][a-z0-9_]*' 2>/dev/null | sed 's/^_ge_park "*//'
  } | sort -u
}

# render <script> <text> [env assignment…] — park-plain.sh's stdout + its exit code in RC
render() {
  local s="$1" t="$2"; shift 2
  OUT="$(env "$@" bash "$s" "$t" 2>/dev/null; printf '\037%s' "$?")"
  RC="${OUT##*$'\037'}"; OUT="${OUT%$'\037'*}"
}
# rendered_as <want line 1> <input> — OUT is exactly "<want>\n<input>\n"
rendered_as() { [ "$OUT" = "$1"$'\n'"$2"$'\n' ]; }

# leg_complete <codes> <list> — every code has a sentence, every sentence a code
leg_complete() {
  local codes="$1" list="$2" c missing="" extra=""
  for c in $codes; do
    jq -e --arg c "$c" '.reasons | type == "object" and has($c)' "$list" >/dev/null 2>&1 || missing="$missing $c"
  done
  for c in $(jq -r '.reasons | keys[]' "$list" 2>/dev/null); do
    case " $(echo $codes) " in *" $c "*) ;; *) extra="$extra $c" ;; esac
  done
  [ -z "$missing$extra" ] && return 0
  LEG_MSG="${missing:+no sentence for:$missing}${missing:+${extra:+; }}${extra:+a sentence no script prints:$extra}"
  return 1
}
# leg_own <script> <codes> <list> — each code renders its own sentence, then the input
leg_own() {
  local c want
  for c in $2; do
    want="$(jq -r --arg c "$c" '.reasons[$c] // empty' "$3")"
    render "$1" "PARK: $c" PARK_PLAIN_REASONS="$3"
    [ "$RC" = 0 ] && [ -n "$want" ] && rendered_as "$want" "PARK: $c" || { LEG_MSG="PARK: $c rendered '${OUT%%$'\n'*}'"; return 1; }
  done
}
# leg_detail <script> — the detail after the code, a mid-message code, stdin input
leg_detail() {
  local t c want
  while IFS='|' read -r c t; do
    want="$(jq -r --arg c "$c" '.reasons[$c]' "$LIST")"
    render "$1" "$t" PARK_PLAIN_REASONS="$LIST"
    [ "$RC" = 0 ] && rendered_as "$want" "$t" || { LEG_MSG="'$t' rendered '$OUT'"; return 1; }
  done <<'CASES'
token_ceiling|PARK: token_ceiling total=1200 max=1000
checks_not_green|PARK: checks_not_green — ci, e2e
rules_check_failed|PARK: rules_check_failed (r-one; r-two)
high_risk_diff|PARK: high_risk_diff (trusted-root instruction surface; hooks)
token_ceiling|token ceiling 1000: PARK: token_ceiling total=1200 max=1000 — parked token_ceiling
merge_overlap|PARK: merge_overlap (complex conflict — L2 https://example.invalid/pull/7: complex, a.sh)
CASES
  t="PARK: base_not_current (main is 2 commit(s) ahead of the PR head 0123456789ab; the PR goes back through the base re-pass)"
  want="$(jq -r '.reasons.base_not_current' "$LIST")"
  OUT="$(printf '%s' "$t" | PARK_PLAIN_REASONS="$LIST" bash "$1" 2>/dev/null; printf '\037%s' "$?")"
  RC="${OUT##*$'\037'}"; OUT="${OUT%$'\037'*}"
  [ "$RC" = 0 ] && rendered_as "$want" "$t" || { LEG_MSG="stdin input rendered '$OUT'"; return 1; }
}
# leg_generic <script> <list path> — unknown / malformed input ⇒ the generic sentence + the raw input
leg_generic() {
  local t
  for t in "PARK: zz_not_a_code" "" "PARK:" "PARK: " "PARK: Upper_case" "no park code in this text" "PARK : spaced"; do
    render "$1" "$t" PARK_PLAIN_REASONS="$2"
    [ "$RC" = 0 ] && rendered_as "$GENERIC" "$t" || { LEG_MSG="'$t' with list $2 rendered '$OUT' (exit $RC)"; return 1; }
  done
}
# leg_badlist <script> — a list that cannot be used ⇒ generic + raw input, exit 0
leg_badlist() {
  local t="PARK: high_risk_diff (hooks)" f
  mkdir -p "$WORK/bad"; printf 'not json {' > "$WORK/bad/invalid.json"; : > "$WORK/bad/empty.json"
  printf '{"reasons": ["high_risk_diff"], "generic": 7}\n' > "$WORK/bad/shape.json"
  printf '{"reasons": {"high_risk_diff": 7}}\n' > "$WORK/bad/nonstring.json"
  for f in "$WORK/bad/missing.json" "$WORK/bad" "$WORK/bad/invalid.json" "$WORK/bad/empty.json" "$WORK/bad/shape.json" "$WORK/bad/nonstring.json"; do
    render "$1" "$t" PARK_PLAIN_REASONS="$f"
    [ "$RC" = 0 ] && rendered_as "$GENERIC" "$t" || { LEG_MSG="list $f: rendered '$OUT' (exit $RC)"; return 1; }
  done
  if [ "$(id -u)" != 0 ]; then
    cp "$LIST" "$WORK/bad/unreadable.json"; chmod 000 "$WORK/bad/unreadable.json"
    render "$1" "$t" PARK_PLAIN_REASONS="$WORK/bad/unreadable.json"
    [ "$RC" = 0 ] && rendered_as "$GENERIC" "$t" || { LEG_MSG="unreadable list: rendered '$OUT' (exit $RC)"; return 1; }
  fi
  render "$1" "$t" PARK_PLAIN_REASONS="$LIST" JQ="$WORK/no-such-jq"
  [ "$RC" = 0 ] && rendered_as "$GENERIC" "$t" || { LEG_MSG="no jq: rendered '$OUT' (exit $RC)"; return 1; }
}
# leg_shape <list> — schema, the generic sentence, one non-empty plain line per code
leg_shape() {
  local bad
  jq -e --arg g "$GENERIC" '.schema_version == 1 and .generic == $g and (.reasons | type == "object" and length > 0)' "$1" >/dev/null 2>&1 \
    || { LEG_MSG="schema_version / generic / reasons shape wrong"; return 1; }
  bad="$(jq -r '.reasons | to_entries[] | select((.value | type) != "string" or .value == "" or (.value | test("\n"))) | .key' "$1")"
  [ -z "$bad" ] || { LEG_MSG="not a non-empty one-line sentence: $(echo $bad)"; return 1; }
  bad="$(jq -r '.reasons | to_entries[] | select(.value | test("PARK:|[a-z0-9]_[a-z0-9]")) | .key' "$1")"
  [ -z "$bad" ] || { LEG_MSG="a sentence carries a park code or a snake_case id: $(echo $bad)"; return 1; }
  # a glossary term as a whole word (plural / past / -ing forms too); case-insensitive unless case_sensitive
  bad="$(jq -r --slurpfile g "$GLOSS" '
    ($g[0].terms | map({re: ("\\b" + .term + "(s|ed|ing)?\\b"), cs: (.case_sensitive == true)})) as $t
    | .reasons | to_entries[] | .key as $k | .value as $v
    | select(any($t[]; . as $x | if $x.cs then ($v | test($x.re)) else ($v | test($x.re; "i")) end)) | $k' "$1")"
  [ -z "$bad" ] || { LEG_MSG="a sentence uses a glossary term instead of its plain phrase: $(echo $bad)"; return 1; }
}

CODES="$(harvest "$HERE")"
NCODES="$(printf '%s\n' "$CODES" | grep -c .)"

# ---- A ----
if [ "$NCODES" -ge "$HARVEST_FLOOR" ] && grep -qx ctx_carries_gate_owned_key <<<"$CODES" \
   && grep -qx ready_stale_feedback <<<"$CODES"; then
  ok "A0: the harvest found $NCODES park codes (floor $HARVEST_FLOOR), every arm included"
else no "A0: the harvest found $NCODES codes (floor $HARVEST_FLOOR) or missed an arm's anchor"; fi
LEG_MSG=""
if leg_complete "$CODES" "$LIST"; then ok "A: every harvested park code has a sentence in park-reasons.json, and every sentence a code"
else no "A: $LEG_MSG"; fi

# ---- B ----
LEG_MSG=""
if leg_own "$PP" "$CODES" "$LIST"; then ok "B: each harvested code renders its own sentence, then the input"
else no "B: $LEG_MSG"; fi

# ---- C ----
LEG_MSG=""
if leg_detail "$PP"; then ok "C: detail after the code, a code mid-message and stdin input stay underneath, verbatim"
else no "C: $LEG_MSG"; fi

# ---- D ----
LEG_MSG=""
if leg_generic "$PP" "$LIST"; then ok "D: an unknown code / malformed input ⇒ the generic sentence, then the raw input"
else no "D: $LEG_MSG"; fi
LEG_MSG=""
if leg_generic "$PP" "$WORK/no-list.json"; then ok "D': the same with no list ⇒ the script's own generic sentence, then the raw input"
else no "D': $LEG_MSG"; fi

# ---- E ----
LEG_MSG=""
if leg_badlist "$PP"; then ok "E: a missing / unreadable / non-JSON / wrongly shaped list, or no jq ⇒ generic + raw input, exit 0"
else no "E: $LEG_MSG"; fi

# ---- F ----
LEG_MSG=""
if leg_shape "$LIST"; then ok "F: schema_version 1, the documented generic sentence, one plain non-empty line per code"
else no "F: $LEG_MSG"; fi

# ---- M: mutation controls ----
echo "-- M. each leg red under its own mutant"
mut_list() { # <name> <jq program> — a mutated copy of the list; prints its path
  local f="$WORK/list-$1.json"
  jq "$2" "$LIST" > "$f" && ! cmp -s "$LIST" "$f" && printf '%s' "$f"
}
mut_pp() { # <name> <fixed anchor> <replacement> — a mutated copy of park-plain.sh; prints its path
  local f="$WORK/pp-$1.sh" c
  c="$(grep -cF -- "$2" "$PP")"; [ "$c" = 1 ] || return 1
  AN="$2" RE="$3" awk 'BEGIN { a = ENVIRON["AN"]; r = ENVIRON["RE"] }
    { i = index($0, a); if (i > 0 && !d) { $0 = substr($0, 1, i - 1) r substr($0, i + length(a)); d = 1 } print }' "$PP" > "$f" \
    && ! cmp -s "$PP" "$f" && bash -n "$f" && printf '%s' "$f"
}
expect_red() { # <label> <command…> — the leg must fail
  local l="$1"; shift; LEG_MSG=""
  if "$@"; then no "M $l: the leg stayed green"; else ok "M $l ⇒ red (${LEG_MSG:0:110})"; fi
}
if m="$(mut_list nohr 'del(.reasons.high_risk_diff)')"; then expect_red "list without high_risk_diff ⇒ A" leg_complete "$CODES" "$m"
else no "M: list mutant nohr not built"; fi
if m="$(mut_list nostale 'del(.reasons.ready_stale_feedback)')"; then expect_red "list without ready_stale_feedback (an ns_mp_due code) ⇒ A" leg_complete "$CODES" "$m"
else no "M: list mutant nostale not built"; fi
if m="$(mut_list empty '.reasons.base_unreadable = ""')"; then expect_red "one sentence emptied ⇒ F" leg_shape "$m"
else no "M: list mutant empty not built"; fi
if m="$(mut_pp own '.reasons[$c]' '.generic')"; then expect_red ".reasons[\$c] flipped to .generic ⇒ B" leg_own "$m" "$CODES" "$LIST"
else no "M: park-plain mutant own not built"; fi
if m="$(mut_pp raw "printf '%s\\n' \"\$text\"" ':')"; then expect_red "the raw-input printf deleted ⇒ C" leg_detail "$m"
else no "M: park-plain mutant raw not built"; fi
if m="$(mut_pp lit "doesn't have a plain explanation for yet" 'XX')"; then expect_red "the generic literal flipped to XX ⇒ D' (no list)" leg_generic "$m" "$WORK/no-list.json"
else no "M: park-plain mutant lit not built"; fi
if m="$(mut_pp fallback '[ -n "$s" ] || s="$GENERIC"' ':')"; then expect_red "the unreadable-list fallback deleted ⇒ E" leg_badlist "$m"
else no "M: park-plain mutant fallback not built"; fi
# a scripts/ dir that gains a new literal code and a new --merge-parked guard code
mkdir -p "$WORK/scripts/sub"
printf '#!/usr/bin/env bash\necho "PARK: zz_brand_new_literal"\n' > "$WORK/scripts/sub/x.sh"
printf '#!/usr/bin/env bash\nns_mp_due zz_brand_new_guard "d" "m"\n' > "$WORK/scripts/automate-next-step.sh"
printf '#!/usr/bin/env bash\necho "PARK: zz_test_only"\n' > "$WORK/scripts/test-y.sh"
printf '#!/usr/bin/env bash\n_gec_x() { _ge_park "zz_brand_new_gate (detail)" unreadable; }\n' > "$WORK/scripts/sub/g.sh"
NEW="$(harvest "$WORK/scripts")"
LEG_MSG=""
if [ "$NEW" = $'zz_brand_new_gate\nzz_brand_new_guard\nzz_brand_new_literal' ] && ! leg_complete "$CODES"$'\n'"$NEW" "$LIST" \
   && case "$LEG_MSG" in *zz_brand_new_literal*) true ;; *) false ;; esac \
   && case "$LEG_MSG" in *zz_brand_new_guard*) true ;; *) false ;; esac \
   && case "$LEG_MSG" in *zz_brand_new_gate*) true ;; *) false ;; esac; then
  ok "M a new PARK: literal, a new ns_mp_due code and a new _ge_park code (a test file's code ignored) ⇒ A fails naming all three"
else no "M new codes: harvest '$(echo $NEW)', leg message '$LEG_MSG'"; fi

echo "PASS: $PASS FAIL: $FAIL"
[ "$FAIL" -eq 0 ]
